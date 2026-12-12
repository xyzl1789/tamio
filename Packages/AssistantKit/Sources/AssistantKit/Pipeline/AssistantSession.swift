//
//  AssistantSession.swift
//  AssistantKit
//
//  Single-conversation runtime session managing message state, live streaming
//  via `BalancedEmitter`, thinking duration, `AssistantApprovalGate`, multi-round
//  tool execution, in-place rewrite/retry/fork, rolling context compaction,
//  and Apple FoundationModels on-device / PCC inference.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import Observation

// MARK: - On-Device FoundationModels Session Holders

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@MainActor
private final class OnDeviceAssistantSessionHolder {
    var session: LanguageModelSession
    let toolFingerprint: [String]

    init(instructions: String, tools: [any FoundationModels.Tool], toolFingerprint: [String]) {
        self.toolFingerprint = toolFingerprint
        self.session = LanguageModelSession(
            model: SystemLanguageModel.default,
            tools: tools,
            instructions: instructions
        )
    }
}

#if compiler(>=6.4)
@available(macOS 27.0, iOS 27.0, *)
@MainActor
private final class PrivateCloudComputeAssistantSessionHolder {
    var session: LanguageModelSession
    let toolFingerprint: [String]

    init(instructions: String, tools: [any FoundationModels.Tool], toolFingerprint: [String]) {
        self.toolFingerprint = toolFingerprint
        self.session = LanguageModelSession(
            model: PrivateCloudComputeLanguageModel(),
            tools: tools,
            instructions: instructions
        )
    }
}
#endif
#endif

// MARK: - Task-Local Execution Context

public enum AssistantTaskContext {
    @TaskLocal public static var conversationID: UUID?
    @TaskLocal public static var toolReason: String?
    @TaskLocal public static var toolArgumentsJSON: String?
    @TaskLocal public static var toolArgumentOrder: [String]?
}

// MARK: - Single Conversation Runtime Session

@MainActor
@Observable
public final class AssistantSession {
    public let conversationID: UUID
    public let approvalGate = AssistantApprovalGate()

    public private(set) var messages: [AssistantChatMessage] {
        didSet {
            messageRevision &+= 1
            refreshDerivedMessageState()
        }
    }

    /// Cached most-recent running prominent operation, updated only when `messages` changes.
    public private(set) var activeOperation: AssistantActivitySummary.Operation?
    /// Cached visibility flag so panel views do not scan `messages` on every render.
    public private(set) var hasVisibleMessages = false
    public private(set) var streamText = ""
    public private(set) var streamReasoning = ""
    public private(set) var streamThinkingDuration: TimeInterval = 0
    /// Live preview attachments generated mid-stream (e.g., streaming image generation).
    public private(set) var streamGeneratedImages: [AssistantAttachment] = []
    public private(set) var isStreaming = false
    public private(set) var activeToolStatus: String?
    public private(set) var didPruneContext = false
    public private(set) var lastEstimatedTokens: Int = 0
    /// Most recent provider-reported token usage (prompt, completion, cached) in this session.
    public private(set) var lastTokenUsage: LLMTokenUsage?
    public private(set) var isCompactingContext = false
    public private(set) var canContinueAfterToolLimit = false
    /// Set when the model in read-only Ask mode requests switching to Agent mode.
    public private(set) var pendingAgentModeReason: String?
    /// Non-nil while an in-place `AssistantRewriteAction` is streaming into a message.
    public private(set) var rewritingMessageID: UUID?
    /// True while historical messages for this conversation are loading asynchronously from disk.
    public private(set) var isLoadingMessages = false
    /// Session-scoped 1-based reference URL table used by `AssistantCitationResolver`
    /// to link `[^1]` / `[^1, 2]` citations returned by search/retrieval tools.
    public private(set) var linkedReferences: [Int: String] = [:]

    /// Stable message ID for the live streaming assistant prose row.
    public let liveStreamMessageID = UUID()

    private weak var manager: AssistantManager?
    private let remoteClient: RemoteLLMClient
    private var activeTask: Task<Void, Never>?
    private var thinkingStartInstant: ContinuousClock.Instant?
    @ObservationIgnored private var liveStreamStartDate = Date()
    private var onDeviceSessionBox: AnyObject?
    private var onDeviceExchangeCount = 0
    /// Reply versions captured before a regenerate/retry to carry onto the replacement reply.
    @ObservationIgnored private var pendingCarriedVersions: [AssistantReplyVersion] = []
    /// Fires a subtle "Waiting for response…" indicator if streaming stalls > 2.5s without progress.
    @ObservationIgnored private var streamSilenceTask: Task<Void, Never>?
    private static let streamSilenceDelay: Duration = .milliseconds(2_500)

    private static let promptTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    // Cached settled projection to avoid rescanning historical messages on every streaming token.
    @ObservationIgnored internal var messageRevision: Int = 0
    @ObservationIgnored private var cachedSettledRevision: Int = -1
    @ObservationIgnored private var cachedSettledShowsInlineSteps: Bool = false
    @ObservationIgnored private var cachedSettledOperationNames: Set<String> = []
    @ObservationIgnored private var cachedSettledSnapshot: AssistantTranscriptBuilder.SettledSnapshot?

    public init(
        conversationID: UUID,
        messages: [AssistantChatMessage],
        manager: AssistantManager,
        remoteClient: RemoteLLMClient = RemoteLLMClient(),
        isLoadingMessages: Bool = false
    ) {
        self.conversationID = conversationID
        let sanitized = Self.sanitizeInterruptedToolExecutions(messages)
        self.messages = sanitized.messages
        self.manager = manager
        self.remoteClient = remoteClient
        self.isLoadingMessages = isLoadingMessages
        refreshDerivedMessageState()
        if sanitized.didChange {
            persistMessages()
        }
    }

    internal func hydrateMessagesFromDisk(_ loaded: [AssistantChatMessage]) {
        isLoadingMessages = false
        if messages.isEmpty, !loaded.isEmpty {
            let sanitized = Self.sanitizeInterruptedToolExecutions(loaded)
            messages = sanitized.messages
            if sanitized.didChange {
                persistMessages()
            }
        }
    }

    /// Marks any persisted `.toolCall` still stuck in `.running` (e.g. after an app crash)
    /// as `.failed` so stale spinners never persist across launches.
    public nonisolated static func sanitizeInterruptedToolExecutions(
        _ input: [AssistantChatMessage]
    ) -> (messages: [AssistantChatMessage], didChange: Bool) {
        var output = input
        var changed = false
        for idx in output.indices {
            if output[idx].role == .toolCall, output[idx].toolExecution?.isRunning == true {
                output[idx].toolExecution?.status = .failed
                output[idx].toolExecution?.isError = true
                if output[idx].toolExecution?.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                    output[idx].toolExecution?.output = String(localized: "Tool call was interrupted.", bundle: .module)
                }
                changed = true
            }
        }
        return (output, changed)
    }

    private func refreshDerivedMessageState() {
        let nextVisible = messages.contains(where: \.hasVisibleContent)
        if hasVisibleMessages != nextVisible {
            hasVisibleMessages = nextVisible
        }
        let opToolNames = manager?.configuration.operationToolNames ?? []
        var nextActiveOp: AssistantActivitySummary.Operation?
        for msg in messages.reversed() {
            guard msg.role == .toolCall,
                  let exec = msg.toolExecution,
                  exec.isRunning,
                  opToolNames.contains(exec.toolName)
            else { continue }
            nextActiveOp = AssistantActivitySummary.Operation.from(
                id: "tool.\(msg.id.uuidString)",
                title: msg.text.isEmpty ? exec.toolName : msg.text,
                execution: exec,
                operationToolNames: opToolNames
            )
            break
        }
        if activeOperation != nextActiveOp {
            activeOperation = nextActiveOp
        }
        let latestUsage = messages.last(where: { $0.role == .assistant && $0.tokenUsage != nil })?.tokenUsage
        if lastTokenUsage != latestUsage {
            lastTokenUsage = latestUsage
        }
    }

    // MARK: - Transcript View Model Projection

    /// Cached projection of persisted historical messages only. Never observes streaming state.
    public func settledSnapshot(showsInlineSteps: Bool) -> AssistantTranscriptBuilder.SettledSnapshot {
        let opNames = manager?.configuration.operationToolNames ?? []
        let currentMessages = messages
        if let cached = cachedSettledSnapshot,
           cachedSettledRevision == messageRevision,
           cachedSettledShowsInlineSteps == showsInlineSteps,
           cachedSettledOperationNames == opNames
        {
            return cached
        }
        let built = AssistantTranscriptBuilder.buildSettled(
            messages: currentMessages,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: opNames
        )
        cachedSettledSnapshot = built
        cachedSettledRevision = messageRevision
        cachedSettledShowsInlineSteps = showsInlineSteps
        cachedSettledOperationNames = opNames
        return built
    }

    /// Dynamic tail entries only (trailing activity + active stream) for isolated SwiftUI updates.
    public func liveTailEntries(showsInlineSteps: Bool) -> [AssistantTranscriptEntry] {
        let opNames = manager?.configuration.operationToolNames ?? []
        let settled = settledSnapshot(showsInlineSteps: showsInlineSteps)
        return AssistantTranscriptBuilder.buildLiveTail(
            from: settled,
            isStreaming: isStreaming,
            streamText: streamText,
            streamReasoning: streamReasoning,
            streamThinkingDuration: streamThinkingDuration,
            activeToolStatus: activeToolStatus,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: opNames,
            streamingMessageID: liveStreamMessageID,
            streamingTimestamp: liveStreamStartDate,
            streamAttachments: streamGeneratedImages
        )
    }

    public func transcriptEntries(showsInlineSteps: Bool) -> [AssistantTranscriptEntry] {
        let opNames = manager?.configuration.operationToolNames ?? []
        let settled = settledSnapshot(showsInlineSteps: showsInlineSteps)
        return AssistantTranscriptBuilder.appendLive(
            to: settled,
            isStreaming: isStreaming,
            streamText: streamText,
            streamReasoning: streamReasoning,
            streamThinkingDuration: streamThinkingDuration,
            activeToolStatus: activeToolStatus,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: opNames,
            streamingMessageID: liveStreamMessageID,
            streamingTimestamp: liveStreamStartDate,
            streamAttachments: streamGeneratedImages
        )
    }

    /// Recent prominent tool operations in this session (newest last).
    public func recentOperations(limit: Int = 6) -> [AssistantActivitySummary.Operation] {
        let opNames = manager?.configuration.operationToolNames ?? []
        var ops: [AssistantActivitySummary.Operation] = []
        for msg in messages.reversed() {
            guard msg.role == .toolCall, let exec = msg.toolExecution else { continue }
            let op = AssistantActivitySummary.Operation.from(
                id: "tool.\(msg.id.uuidString)",
                title: msg.text.isEmpty ? exec.toolName : msg.text,
                execution: exec,
                operationToolNames: opNames
            )
            if op.isProminentOperation {
                ops.append(op)
                if ops.count >= limit { break }
            }
        }
        return ops.reversed()
    }

    // MARK: - Reference URL Registry (Citations)

    /// Registers a reference URL in this session's citation table (deduplicating identical URLs)
    /// and returns its 1-based citation index.
    @discardableResult
    public func registerReferenceURL(_ urlString: String) -> Int {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = linkedReferences.first(where: { $0.value == trimmed })?.key {
            return existing
        }
        let nextIndex = (linkedReferences.keys.max() ?? 0) + 1
        linkedReferences[nextIndex] = trimmed
        return nextIndex
    }

    /// Registers multiple reference URLs and returns their assigned 1-based citation indices.
    @discardableResult
    public func registerReferenceURLs(_ urls: [String]) -> [Int] {
        urls.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return registerReferenceURL(trimmed)
        }
    }

    public func clearLinkedReferences() {
        linkedReferences.removeAll()
    }

    private func resolveCitationsIfNeeded(_ text: String) -> String {
        guard !text.isEmpty, !linkedReferences.isEmpty else { return text }
        return AssistantCitationResolver.resolve(in: text, references: linkedReferences)
    }

    // MARK: - Message Mutations

    public func send(_ rawText: String, attachments: [AssistantAttachment] = []) {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !attachments.isEmpty), !isStreaming else { return }
        if text.isEmpty, !attachments.isEmpty {
            text = String(localized: "Attached \(attachments.count) Documents", bundle: .module)
        }
        pendingAgentModeReason = nil
        pendingCarriedVersions = []
        manager?.freezeSystemPromptIfNeeded(for: conversationID)
        let promptTS: String? = (manager?.includeDynamicSystemInfo == true)
            ? Self.promptTimestampFormatter.string(from: Date())
            : nil
        appendMessage(
            AssistantChatMessage(
                role: .user,
                text: text,
                attachments: attachments,
                promptTimestamp: promptTS
            )
        )
        if let manager, manager.hasUnsupportedVisualAttachments(attachments, for: conversationID) {
            appendMessage(
                AssistantChatMessage(
                    role: .notice,
                    text: String(
                        localized: "The selected model does not support image inputs. Switch to a vision-capable model to analyze attached images.",
                        bundle: .module
                    )
                )
            )
        }
        if let manager, manager.hasUnsupportedAudioAttachments(attachments, for: conversationID) {
            appendMessage(
                AssistantChatMessage(
                    role: .notice,
                    text: String(
                        localized: "The selected model does not support audio inputs. Switch to an audio-capable model to analyze attached audio.",
                        bundle: .module
                    )
                )
            )
        }
        applyImmediateFallbackTitleIfNeeded(from: text.isEmpty ? (attachments.first?.name ?? "") : text)
        startInference()
    }

    public func switchToAgentModeAndRetry() {
        guard !isStreaming else { return }
        pendingAgentModeReason = nil
        manager?.setInteractionMode(.agent, for: conversationID)
        regenerateLastReply()
    }

    public func dismissAgentModePrompt() {
        pendingAgentModeReason = nil
    }

    public func regenerateLastReply() {
        guard !isStreaming else { return }
        guard let userIdx = messages.lastIndex(where: { $0.role == .user }) else { return }
        pendingCarriedVersions = capturePreviousVersions(afterUserIndex: userIdx, preferredTargetID: nil)
        if userIdx + 1 < messages.count {
            messages.removeSubrange((userIdx + 1)...)
        }
        onDeviceSessionBox = nil
        persistMessages()
        startInference()
    }

    public func retry(from messageID: UUID) {
        guard !isStreaming,
              let targetIdx = messages.firstIndex(where: { $0.id == messageID }),
              let userIdx = messages[...targetIdx].lastIndex(where: { $0.role == .user })
        else { return }
        pendingCarriedVersions = capturePreviousVersions(afterUserIndex: userIdx, preferredTargetID: messageID)
        if userIdx + 1 < messages.count {
            messages.removeSubrange((userIdx + 1)...)
        }
        invalidateCompactionIfBoundaryRemoved()
        onDeviceSessionBox = nil
        persistMessages()
        startInference()
    }

    /// Restores a previously saved version of an assistant reply, archiving the current
    /// version into `previousVersions` so switching is always non-destructive.
    public func restorePreviousVersion(id versionID: UUID, for messageID: UUID) {
        guard !isStreaming,
              let idx = messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }),
              let verIdx = messages[idx].previousVersions.firstIndex(where: { $0.id == versionID })
        else { return }

        var versions = messages[idx].previousVersions
        let selected = versions.remove(at: verIdx)
        if let currentSnapshot = makeReplyVersion(from: messages[idx]) {
            versions.insert(currentSnapshot, at: 0)
        }

        messages[idx].text = selected.text
        messages[idx].reasoning = selected.reasoning
        messages[idx].thinkingDuration = selected.thinkingDuration
        messages[idx].thinkingSignature = selected.thinkingSignature
        messages[idx].isPlaceholderText = false
        if let model = selected.modelLabel {
            messages[idx].modelLabel = model
        }
        messages[idx].tokenUsage = selected.tokenUsage
        messages[idx].timestamp = selected.createdAt
        messages[idx].previousVersions = AssistantReplyVersion.normalized(versions)

        onDeviceSessionBox = nil
        persistMessages()
    }

    private func makeReplyVersion(from message: AssistantChatMessage) -> AssistantReplyVersion? {
        guard message.role == .assistant,
              !message.isPlaceholderText,
              !message.trimmedText.isEmpty
        else { return nil }
        return AssistantReplyVersion(
            text: message.text,
            reasoning: message.reasoning,
            thinkingDuration: message.thinkingDuration,
            thinkingSignature: message.thinkingSignature,
            modelLabel: message.modelLabel,
            tokenUsage: message.tokenUsage,
            createdAt: message.timestamp
        )
    }

    private func capturePreviousVersions(afterUserIndex userIdx: Int, preferredTargetID: UUID?) -> [AssistantReplyVersion] {
        var replaced: AssistantChatMessage?
        if let preferredTargetID,
           let triggered = messages.first(where: { $0.id == preferredTargetID && $0.role == .assistant })
        {
            replaced = triggered
        } else if userIdx + 1 < messages.count {
            for msg in messages[(userIdx + 1)...] {
                if msg.role == .user { break }
                if msg.role == .assistant,
                   makeReplyVersion(from: msg) != nil || !msg.previousVersions.isEmpty
                {
                    replaced = msg
                }
            }
        }
        guard let replaced else { return [] }
        var versions = replaced.previousVersions
        if let current = makeReplyVersion(from: replaced) {
            versions.insert(current, at: 0)
        }
        return AssistantReplyVersion.normalized(versions)
    }

    private func consumeCarriedVersions() -> [AssistantReplyVersion] {
        guard !pendingCarriedVersions.isEmpty else { return [] }
        let carried = pendingCarriedVersions
        pendingCarriedVersions = []
        return carried
    }

    public func retryAfterError() {
        guard !isStreaming else { return }
        while let last = messages.last, last.role == .error {
            messages.removeLast()
        }
        guard !messages.isEmpty else { return }
        canContinueAfterToolLimit = false
        onDeviceSessionBox = nil
        persistMessages()
        startInference()
    }

    public func continueExecution() {
        guard !isStreaming else { return }
        canContinueAfterToolLimit = false
        while let last = messages.last, last.role == .notice {
            messages.removeLast()
        }
        guard !messages.isEmpty else { return }
        persistMessages()
        startInference()
    }

    public func editAndResend(messageID: UUID, newText: String, newAttachments: [AssistantAttachment]? = nil) {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming,
              let index = messages.firstIndex(where: { $0.id == messageID && $0.role == .user })
        else { return }
        messages[index].text = trimmed
        if let newAttachments {
            messages[index].attachments = newAttachments
        }
        messages[index].timestamp = Date()
        if index + 1 < messages.count {
            messages.removeSubrange((index + 1)...)
        }
        invalidateCompactionIfBoundaryRemoved()
        onDeviceSessionBox = nil
        persistMessages()
        startInference()
    }

    @discardableResult
    public func popForComposerEdit(messageID: UUID) -> (text: String, attachments: [AssistantAttachment])? {
        guard !isStreaming,
              let index = messages.firstIndex(where: { $0.id == messageID && $0.role == .user })
        else { return nil }
        let extracted = (messages[index].text, messages[index].attachments)
        messages.removeSubrange(index...)
        invalidateCompactionIfBoundaryRemoved()
        onDeviceSessionBox = nil
        persistMessages()
        return extracted
    }

    public func deleteMessage(_ id: UUID) {
        guard !isStreaming else { return }
        messages.removeAll { $0.id == id }
        invalidateCompactionIfBoundaryRemoved()
        onDeviceSessionBox = nil
        persistMessages()
    }

    public func deleteMessageAndAfter(_ id: UUID) {
        guard !isStreaming, let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages.removeSubrange(index...)
        invalidateCompactionIfBoundaryRemoved()
        onDeviceSessionBox = nil
        persistMessages()
    }

    private func invalidateCompactionIfBoundaryRemoved() {
        guard let boundaryID = manager?.conversation(id: conversationID)?.compactedUpToMessageID else { return }
        if !messages.contains(where: { $0.id == boundaryID }) {
            manager?.clearCompactedSummary(for: conversationID)
        }
    }

    public func rewriteMessage(_ id: UUID, action: AssistantRewriteAction) {
        guard !isStreaming,
              let manager,
              let index = messages.firstIndex(where: { $0.id == id }),
              case let .custom(providerId) = manager.effectiveSelection(for: conversationID),
              let config = manager.resolvedProviderConfig(for: conversationID, providerId: providerId)
        else { return }

        let originalText = messages[index].text
        guard !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        isStreaming = true
        rewritingMessageID = id
        manager.markExecuting(conversationID, running: true)

        activeTask = Task { [weak self] in
            guard let self else { return }
            let apiKey = await manager.providerStore.apiKeyAsync(for: config.id)
            var rewritten = ""
            do {
                let turn = try await self.remoteClient.streamCompletion(
                    config: config,
                    apiKey: apiKey,
                    systemPrompt: action.prompt,
                    messages: [.user(text: originalText)],
                    tools: [],
                    onReasoningDelta: nil,
                    onTextDelta: { @MainActor [weak self] delta in
                        guard let self, let idx = self.messages.firstIndex(where: { $0.id == id }) else { return }
                        rewritten += delta
                        self.messages[idx].text = rewritten
                    }
                )
                let final = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let idx = self.messages.firstIndex(where: { $0.id == id }) {
                    if !final.isEmpty, final != originalText {
                        let archived = AssistantReplyVersion(
                            text: originalText,
                            reasoning: self.messages[idx].reasoning,
                            thinkingDuration: self.messages[idx].thinkingDuration,
                            thinkingSignature: self.messages[idx].thinkingSignature,
                            modelLabel: self.messages[idx].modelLabel,
                            createdAt: self.messages[idx].timestamp
                        )
                        var updatedVersions = self.messages[idx].previousVersions
                        updatedVersions.insert(archived, at: 0)
                        self.messages[idx].previousVersions = AssistantReplyVersion.normalized(updatedVersions)
                        self.messages[idx].text = final
                        self.messages[idx].timestamp = Date()
                    } else {
                        self.messages[idx].text = originalText
                    }
                }
                self.persistMessages()
            } catch {
                if let idx = self.messages.firstIndex(where: { $0.id == id }) {
                    self.messages[idx].text = originalText
                }
                self.persistMessages()
            }
            self.rewritingMessageID = nil
            self.finishStreamingState()
        }
    }

    public func stopGenerating() {
        activeTask?.cancel()
        activeTask = nil
        approvalGate.denyPending()

        for idx in messages.indices {
            if messages[idx].role == .toolCall, messages[idx].toolExecution?.isRunning == true {
                messages[idx].toolExecution?.status = .cancelled
                messages[idx].toolExecution?.isError = true
                if messages[idx].toolExecution?.output.isEmpty == true {
                    messages[idx].toolExecution?.output = String(localized: "Cancelled by user.", bundle: .module)
                }
            }
        }

        let partial = streamText.trimmingCharacters(in: .whitespacesAndNewlines)
        let partialReasoning = streamReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = finalizeThinkingDuration()

        if !partial.isEmpty {
            appendMessage(
                AssistantChatMessage(
                    role: .assistant,
                    text: partial,
                    reasoning: partialReasoning,
                    thinkingDuration: duration,
                    modelLabel: manager?.activeModelLabel(for: conversationID)
                )
            )
            appendMessage(AssistantChatMessage(role: .notice, text: String(localized: "Generation stopped.", bundle: .module)))
        } else if !partialReasoning.isEmpty {
            appendMessage(
                AssistantChatMessage(
                    role: .assistant,
                    text: ".",
                    reasoning: partialReasoning,
                    thinkingDuration: duration,
                    isPlaceholderText: true,
                    modelLabel: manager?.activeModelLabel(for: conversationID)
                )
            )
            appendMessage(AssistantChatMessage(role: .notice, text: String(localized: "Generation stopped.", bundle: .module)))
        } else {
            persistMessages()
        }
        rewritingMessageID = nil
        finishStreamingState()
    }

    public func resetOnDeviceContext() {
        onDeviceSessionBox = nil
        onDeviceExchangeCount = 0
    }

    public func runCompressionStream(
        sourceTitle: String,
        sourceTranscript: String,
        config: AIProviderConfig,
        apiKey: String?
    ) {
        appendMessage(
            AssistantChatMessage(
                role: .notice,
                text: String(localized: "Compressed from \"\(sourceTitle)\"", bundle: .module)
            )
        )
        isStreaming = true
        streamText = ""
        streamReasoning = ""
        streamThinkingDuration = 0
        streamGeneratedImages = []
        thinkingStartInstant = nil
        manager?.markExecuting(conversationID, running: true)

        let systemPrompt = manager?.configuration.compressionSystemPrompt
            ?? AssistantConfiguration.default.compressionSystemPrompt

        let cid = conversationID
        activeTask = Task { [weak self] in
            await AssistantTaskContext.$conversationID.withValue(cid) {
                guard let self else { return }
                do {
                    let clipped = ConversationContextBuilder.clipPreservingHeadAndTail(sourceTranscript, maxChars: 160_000, headRatio: 0.35)
                    let turn = try await self.streamWithBalancedEmitter(
                        config: config,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        messages: [.user(text: "Please summarize and compress this conversation so we can continue seamlessly:\n\n\(clipped)")],
                        tools: []
                    )
                    let finalText = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalReasoning = turn.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !finalText.isEmpty {
                        self.appendMessage(
                            AssistantChatMessage(
                                role: .assistant,
                                text: finalText,
                                reasoning: finalReasoning,
                                thinkingDuration: self.finalizeThinkingDuration(),
                                modelLabel: config.model
                            )
                        )
                    }
                } catch is CancellationError {
                    // Handled by stopGenerating()
                } catch {
                    self.appendMessage(AssistantChatMessage(role: .error, text: error.localizedDescription))
                }
                self.finishStreamingState()
            }
        }
    }

    // MARK: - Inference Pipeline

    private func startInference() {
        guard let manager else { return }
        let selection = manager.effectiveSelection(for: conversationID)
        let cid = conversationID
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await AssistantTaskContext.$conversationID.withValue(cid) {
                guard let self else { return }
                switch selection {
                case .appleIntelligence:
                    await self.runAppleIntelligenceTurn()
                case .applePrivateCloudCompute:
                    await self.runPrivateCloudComputeTurn()
                case let .custom(providerId):
                    guard let config = manager.resolvedProviderConfig(for: cid, providerId: providerId) else {
                        self.appendMessage(
                            AssistantChatMessage(
                                role: .error,
                                text: String(localized: "Selected AI provider was not found. Choose one in AI Providers.", bundle: .module)
                            )
                        )
                        return
                    }
                    await self.runRemoteProviderLoop(config: config)
                }
            }
        }
    }

    private func runRemoteProviderLoop(config: AIProviderConfig) async {
        guard let manager else { return }
        isStreaming = true
        streamText = ""
        streamReasoning = ""
        streamThinkingDuration = 0
        streamGeneratedImages = []
        thinkingStartInstant = nil
        activeToolStatus = nil
        canContinueAfterToolLimit = false
        manager.markExecuting(conversationID, running: true)

        let apiKey = await manager.providerStore.apiKeyAsync(for: config.id)
        let toolSet = manager.makeToolSet(for: conversationID)
        let budget = manager.contextTokenBudget
        let maxRounds = manager.configuration.maxRemoteToolRounds
        var hasAutoCompactedThisTurn = false

        do {
            for round in 0 ..< maxRounds {
                try Task.checkCancellation()
                streamText = ""
                streamReasoning = ""
                streamThinkingDuration = 0
                streamGeneratedImages = []
                thinkingStartInstant = nil

                let baseSystem = manager.buildInstructions(for: conversationID, compactForOnDevice: false)
                var convMeta = manager.conversation(id: conversationID)
                let currentMessages = messages
                let toolSchemas = toolSet.schemas
                let initialSummary = convMeta?.compactedSummary
                let initialBoundary = convMeta?.compactedUpToMessageID
                var prepared = await Task.detached(priority: .userInitiated) {
                    ConversationContextBuilder.build(
                        messages: currentMessages,
                        baseSystemPrompt: baseSystem,
                        tools: toolSchemas,
                        tokenBudget: budget,
                        compactedSummary: initialSummary,
                        compactedUpToMessageID: initialBoundary
                    )
                }.value

                if !hasAutoCompactedThisTurn,
                   manager.autoCompactContextEnabled,
                   prepared.estimatedTokens >= Int(Double(budget) * 0.80) || prepared.didPrune
                {
                    hasAutoCompactedThisTurn = true
                    if await compactHistoryInPlace(config: config, apiKey: apiKey, announceNotice: true) {
                        convMeta = manager.conversation(id: conversationID)
                        let updatedMessages = messages
                        let updatedSummary = convMeta?.compactedSummary
                        let updatedBoundary = convMeta?.compactedUpToMessageID
                        prepared = await Task.detached(priority: .userInitiated) {
                            ConversationContextBuilder.build(
                                messages: updatedMessages,
                                baseSystemPrompt: baseSystem,
                                tools: toolSchemas,
                                tokenBudget: budget,
                                compactedSummary: updatedSummary,
                                compactedUpToMessageID: updatedBoundary
                            )
                        }.value
                    }
                }

                didPruneContext = prepared.didPrune
                lastEstimatedTokens = prepared.estimatedTokens

                let activeCaps = manager.activeModelCapabilities(for: conversationID)
                let supportsVisual = activeCaps.contains(.visual)
                let supportsAudio = activeCaps.contains(.auditory)
                let wireTurns: [LLMConversationTurn] = (supportsVisual && supportsAudio)
                    ? prepared.turns
                    : prepared.turns.map { turn in
                        if case let .user(text, images, audio) = turn {
                            return .user(
                                text: text,
                                images: supportsVisual ? images : [],
                                audio: supportsAudio ? audio : []
                            )
                        }
                        return turn
                    }

                let turn = try await streamCompletionWithRetry(
                    config: config,
                    apiKey: apiKey,
                    systemPrompt: prepared.systemPrompt,
                    messages: wireTurns,
                    tools: toolSet.schemas
                )

                let rawReplyText = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let replyText = resolveCitationsIfNeeded(rawReplyText)
                let replyReasoning = turn.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                let thinkingDuration = finalizeThinkingDuration()
                let generatedAttachments = Self.makeImageAttachments(
                    from: turn.generatedImages,
                    defaultNamePrefix: String(localized: "Generated Image", bundle: .module)
                )

                if turn.toolCalls.isEmpty {
                    if !replyText.isEmpty || !replyReasoning.isEmpty || !generatedAttachments.isEmpty {
                        appendMessage(
                            AssistantChatMessage(
                                role: .assistant,
                                text: replyText.isEmpty ? "." : replyText,
                                reasoning: replyReasoning,
                                thinkingDuration: thinkingDuration,
                                thinkingSignature: turn.thinkingSignature,
                                isPlaceholderText: replyText.isEmpty,
                                attachments: generatedAttachments,
                                modelLabel: config.model,
                                tokenUsage: turn.usage,
                                previousVersions: replyText.isEmpty ? [] : consumeCarriedVersions()
                            )
                        )
                    }
                    if let reportedUsage = turn.usage {
                        lastTokenUsage = reportedUsage
                        if reportedUsage.promptTokens > 0 {
                            lastEstimatedTokens = reportedUsage.promptTokens
                        }
                    }
                    break
                }

                let turnGroupID = UUID()
                if !replyText.isEmpty || !replyReasoning.isEmpty || !generatedAttachments.isEmpty {
                    appendMessage(
                        AssistantChatMessage(
                            role: .assistant,
                            text: replyText.isEmpty ? "." : replyText,
                            reasoning: replyReasoning,
                            thinkingDuration: thinkingDuration,
                            thinkingSignature: turn.thinkingSignature,
                            isPlaceholderText: replyText.isEmpty,
                            turnGroupID: turnGroupID,
                            attachments: generatedAttachments,
                            modelLabel: config.model,
                            tokenUsage: turn.usage
                        )
                    )
                }
                if let reportedUsage = turn.usage {
                    lastTokenUsage = reportedUsage
                }
                streamText = ""
                streamReasoning = ""
                streamThinkingDuration = 0
                streamGeneratedImages = []

                var requestedAgentUpgrade = false
                for call in turn.toolCalls {
                    try Task.checkCancellation()
                    if call.name.lowercased() == "request_agent_mode" {
                        let resolved = toolSet.resolve(call)
                        let args = (resolved?.arguments ?? AssistantToolArguments(json: call.argumentsJSON)).decodedJSONValue()
                        pendingAgentModeReason = args["reason"]?.string
                            ?? resolved?.reason
                            ?? String(localized: "This request needs Agent mode tools or live state inspection.", bundle: .module)
                        requestedAgentUpgrade = true
                        break
                    }
                    await executeToolCall(call, using: toolSet, turnGroupID: turnGroupID)
                }
                activeToolStatus = nil
                if requestedAgentUpgrade { break }

                if round == maxRounds - 1 {
                    streamText = ""
                    streamReasoning = ""
                    streamThinkingDuration = 0
                    thinkingStartInstant = nil
                    let wrapBase = manager.buildInstructions(for: conversationID, compactForOnDevice: false)
                    let wrapMeta = manager.conversation(id: conversationID)
                    let wrapMessages = messages
                    let wrapSummary = wrapMeta?.compactedSummary
                    let wrapBoundary = wrapMeta?.compactedUpToMessageID
                    let wrapPrepared = await Task.detached(priority: .userInitiated) {
                        ConversationContextBuilder.build(
                            messages: wrapMessages,
                            baseSystemPrompt: wrapBase,
                            tools: [],
                            tokenBudget: budget,
                            compactedSummary: wrapSummary,
                            compactedUpToMessageID: wrapBoundary
                        )
                    }.value
                    if let summaryTurn = try? await streamCompletionWithRetry(
                        config: config,
                        apiKey: apiKey,
                        systemPrompt: wrapPrepared.systemPrompt,
                        messages: wrapPrepared.turns,
                        tools: []
                    ) {
                        let summaryText = resolveCitationsIfNeeded(
                            summaryTurn.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        let summaryReasoning = summaryTurn.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                        let summaryAttachments = Self.makeImageAttachments(
                            from: summaryTurn.generatedImages,
                            defaultNamePrefix: String(localized: "Generated Image", bundle: .module)
                        )
                        if !summaryText.isEmpty || !summaryReasoning.isEmpty || !summaryAttachments.isEmpty {
                            appendMessage(
                                AssistantChatMessage(
                                    role: .assistant,
                                    text: summaryText.isEmpty ? "." : summaryText,
                                    reasoning: summaryReasoning,
                                    thinkingDuration: finalizeThinkingDuration(),
                                    isPlaceholderText: summaryText.isEmpty,
                                    attachments: summaryAttachments,
                                    modelLabel: config.model
                                )
                            )
                        }
                    }
                    canContinueAfterToolLimit = true
                    appendMessage(
                        AssistantChatMessage(
                            role: .notice,
                            text: String(localized: "Stopped after \(maxRounds) tool rounds. Continue to keep going.", bundle: .module)
                        )
                    )
                }
            }

            finishStreamingState()
            schedulePostActions(using: config, apiKey: apiKey)
        } catch is CancellationError {
            // Handled by stopGenerating()
        } catch {
            preservePartialStreamIfNeeded(modelLabel: config.model)
            appendMessage(AssistantChatMessage(role: .error, text: error.localizedDescription))
            finishStreamingState()
        }
    }

    // MARK: - Live Tool Execution

    @discardableResult
    private func executeToolCall(
        _ call: LLMToolCall,
        using toolSet: AssistantToolSet,
        turnGroupID: UUID
    ) async -> String {
        guard let resolved = toolSet.resolve(call) else {
            let unknownOutput = "No tool named \(call.name) is available. Call one of the provided tools instead."
            let execution = AssistantToolExecution(
                callID: call.id,
                toolName: call.name,
                argumentsJSON: call.argumentsJSON,
                rawArgumentsJSON: call.argumentsJSON,
                reason: AssistantToolReason.reason(in: call.argumentsJSON),
                output: unknownOutput,
                isError: true,
                status: .failed,
                targets: [],
                durationMs: 0,
                turnGroupID: turnGroupID,
                extraFields: call.extraFields
            )
            appendMessage(AssistantChatMessage(
                role: .toolCall,
                text: call.name,
                turnGroupID: turnGroupID,
                toolExecution: execution
            ))
            return unknownOutput
        }

        let tool = resolved.tool
        let targets = tool.targets(from: resolved.arguments)
        let rowID = UUID()

        let runningExec = AssistantToolExecution(
            callID: call.id,
            toolName: tool.functionName,
            argumentsJSON: resolved.arguments.json,
            rawArgumentsJSON: resolved.rawArgumentsJSON,
            reason: resolved.reason,
            output: "",
            isError: false,
            status: .running,
            targets: targets,
            durationMs: 0,
            turnGroupID: turnGroupID,
            extraFields: call.extraFields
        )
        appendMessage(AssistantChatMessage(
            id: rowID,
            role: .toolCall,
            text: tool.displayName,
            turnGroupID: turnGroupID,
            toolExecution: runningExec
        ))
        activeToolStatus = resolved.reason ?? tool.activeStatusText

        let start = ContinuousClock.now
        let clientName = manager?.configuration.defaultClientName ?? AssistantConfiguration.default.defaultClientName
        let context = AssistantToolContext(
            conversationID: conversationID,
            clientName: clientName,
            reason: resolved.reason,
            argumentOrder: resolved.argumentOrder,
            rawArgumentsJSON: resolved.rawArgumentsJSON,
            approvalGate: approvalGate
        )

        do {
            let output = try await tool.execute(resolved.arguments, context: context)
            let elapsed = elapsedMilliseconds(since: start)
            let wasDenied = output.isError && output.text.localizedCaseInsensitiveContains("declined by the user")
            let status: AssistantToolExecutionStatus = wasDenied ? .denied : (output.isError ? .failed : .succeeded)
            let finalText = wasDenied
                ? "The user denied this call. Do not retry it unless the user asks you to."
                : output.modelText
            if !output.references.isEmpty {
                registerReferenceURLs(output.references)
            }
            let toolAttachments = Self.makeToolOutputAttachments(
                images: output.images,
                audio: output.audio,
                toolName: tool.displayName
            )
            settleToolRow(
                rowID: rowID,
                output: finalText,
                isError: output.isError,
                status: status,
                targets: output.targets.isEmpty ? targets : output.targets,
                durationMs: elapsed,
                attachments: toolAttachments
            )
            return finalText
        } catch AssistantToolError.denied {
            let deniedText = "The user denied this call. Do not retry it unless the user asks you to."
            settleToolRow(
                rowID: rowID,
                output: deniedText,
                isError: true,
                status: .denied,
                targets: targets,
                durationMs: elapsedMilliseconds(since: start)
            )
            return deniedText
        } catch is CancellationError {
            let cancelText = String(localized: "Cancelled by user.", bundle: .module)
            settleToolRow(
                rowID: rowID,
                output: cancelText,
                isError: true,
                status: .cancelled,
                targets: targets,
                durationMs: elapsedMilliseconds(since: start)
            )
            return cancelText
        } catch {
            let failText = "Tool execution failed. Reason: \(error.localizedDescription)"
            settleToolRow(
                rowID: rowID,
                output: failText,
                isError: true,
                status: .failed,
                targets: targets,
                durationMs: elapsedMilliseconds(since: start)
            )
            return failText
        }
    }

    private func settleToolRow(
        rowID: UUID,
        output: String,
        isError: Bool,
        status: AssistantToolExecutionStatus,
        targets: [String],
        durationMs: Int,
        attachments: [AssistantAttachment] = []
    ) {
        guard let idx = messages.firstIndex(where: { $0.id == rowID }) else { return }
        messages[idx].toolExecution?.output = output
        messages[idx].toolExecution?.isError = isError
        messages[idx].toolExecution?.status = status
        messages[idx].toolExecution?.targets = targets
        messages[idx].toolExecution?.durationMs = durationMs
        if !attachments.isEmpty {
            messages[idx].attachments = attachments
        }
        persistMessages()
    }

    // MARK: - Streaming with Retry & BalancedEmitter

    private func streamCompletionWithRetry(
        config: AIProviderConfig,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema]
    ) async throws -> LLMResponseTurn {
        let maxRetries = 2
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let turn = try await streamWithBalancedEmitter(
                    config: config,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    tools: tools
                )
                activeToolStatus = nil
                return turn
            } catch {
                let receivedAnyOutput = !streamText.isEmpty || !streamReasoning.isEmpty
                guard attempt < maxRetries,
                      !receivedAnyOutput,
                      RemoteLLMClient.isRetryableError(error)
                else {
                    throw error
                }
                attempt += 1
                activeToolStatus = String(localized: "Connection interrupted, retrying (\(attempt)/\(maxRetries))…", bundle: .module)
                let delaySeconds: Double = attempt == 1 ? 1.5 : 3.5
                try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            }
        }
    }

    private func streamWithBalancedEmitter(
        config: AIProviderConfig,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema]
    ) async throws -> LLMResponseTurn {
        liveStreamStartDate = Date()

        let reasoningEmitter = BalancedEmitter(duration: 0.24, frequency: 16, adaptiveToLength: true) { @MainActor [weak self] chunk in
            guard let self, self.isStreaming else { return }
            self.recordStreamProgress()
            if self.thinkingStartInstant == nil {
                self.thinkingStartInstant = .now
            }
            self.streamReasoning += chunk
            self.updateThinkingDuration(wholeSecondsOnly: true)
        }

        let textEmitter = BalancedEmitter(duration: 0.28, frequency: 20, adaptiveToLength: true) { @MainActor [weak self] chunk in
            guard let self, self.isStreaming else { return }
            self.recordStreamProgress()
            if self.thinkingStartInstant != nil {
                _ = self.finalizeThinkingDuration()
            }
            self.streamText += chunk
        }

        armStreamSilenceTimer()
        defer { cancelStreamSilenceTimer() }

        do {
            let turn: LLMResponseTurn
            if let backendID = config.customBackendID {
                guard let customBackend = manager?.backend(id: backendID) else {
                    throw RemoteLLMError.decodingError(
                        String(localized: "Custom inference backend '\(backendID)' is not registered.", bundle: .module)
                    )
                }
                let capabilities = manager?.activeModelCapabilities(for: conversationID)
                    ?? customBackend.capabilities(for: config.model)
                let request = AssistantLLMBackendRequest(
                    providerConfig: config,
                    model: config.model,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    tools: tools,
                    maxTokens: config.maxOutputTokens,
                    temperature: config.temperature,
                    additionalBodyFields: config.additionalBodyFields,
                    capabilities: capabilities
                )
                let accumulator = BackendStreamAccumulator()
                try await customBackend.streamCompletion(request: request) { event in
                    switch event {
                    case let .reasoningDelta(delta):
                        await accumulator.appendReasoning(delta)
                        await reasoningEmitter.add(delta)
                    case let .textDelta(delta):
                        await accumulator.appendText(delta)
                        await reasoningEmitter.flushAndWait()
                        await textEmitter.add(delta)
                    case let .toolCall(call):
                        await accumulator.appendToolCall(call)
                    case let .imageGenerated(image):
                        await accumulator.appendImage(image)
                        let liveAtts = Self.makeImageAttachments(
                            from: [image],
                            defaultNamePrefix: String(localized: "Generated Image", bundle: .module)
                        )
                        await MainActor.run { [weak self] in
                            guard let self, self.isStreaming else { return }
                            self.recordStreamProgress()
                            self.streamGeneratedImages.append(contentsOf: liveAtts)
                        }
                    case let .thinkingSignature(sig):
                        await accumulator.appendSignature(sig)
                    case let .usage(usage):
                        await accumulator.setUsage(usage)
                    }
                }
                turn = await accumulator.buildResponseTurn()
            } else {
                turn = try await remoteClient.streamCompletion(
                    config: config,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    messages: messages,
                    tools: tools,
                    onReasoningDelta: { delta in
                        await reasoningEmitter.add(delta)
                    },
                    onImageGenerated: { image in
                        let liveAtts = Self.makeImageAttachments(
                            from: [image],
                            defaultNamePrefix: String(localized: "Generated Image", bundle: .module)
                        )
                        await MainActor.run { [weak self] in
                            guard let self, self.isStreaming else { return }
                            self.recordStreamProgress()
                            self.streamGeneratedImages.append(contentsOf: liveAtts)
                        }
                    },
                    onTextDelta: { delta in
                        await reasoningEmitter.flushAndWait()
                        await textEmitter.add(delta)
                    }
                )
            }
            await reasoningEmitter.flushAndWait()
            await textEmitter.flushAndWait()
            return turn
        } catch {
            await reasoningEmitter.cancel()
            await textEmitter.cancel()
            throw error
        }
    }

    private func recordStreamProgress() {
        if activeToolStatus != nil {
            activeToolStatus = nil
        }
        armStreamSilenceTimer()
    }

    private func armStreamSilenceTimer() {
        streamSilenceTask?.cancel()
        streamSilenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.streamSilenceDelay)
            guard !Task.isCancelled,
                  let self,
                  self.isStreaming,
                  self.activeToolStatus == nil,
                  !self.approvalGate.hasPendingRequest
            else { return }
            self.activeToolStatus = String(localized: "Waiting for response…", bundle: .module)
        }
    }

    private func cancelStreamSilenceTimer() {
        streamSilenceTask?.cancel()
        streamSilenceTask = nil
    }

    private func updateThinkingDuration(wholeSecondsOnly: Bool = false) {
        guard let start = thinkingStartInstant else { return }
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        if wholeSecondsOnly {
            let whole = floor(seconds)
            if whole > floor(streamThinkingDuration) {
                streamThinkingDuration = whole
            }
        } else {
            streamThinkingDuration = seconds
        }
    }

    private func finalizeThinkingDuration() -> TimeInterval {
        updateThinkingDuration(wholeSecondsOnly: false)
        let result = streamThinkingDuration
        thinkingStartInstant = nil
        return result
    }

    private func preservePartialStreamIfNeeded(modelLabel: String?) {
        let partialText = streamText.trimmingCharacters(in: .whitespacesAndNewlines)
        let partialReasoning = streamReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = finalizeThinkingDuration()
        guard !partialText.isEmpty || !partialReasoning.isEmpty else { return }
        appendMessage(
            AssistantChatMessage(
                role: .assistant,
                text: partialText.isEmpty ? "." : partialText,
                reasoning: partialReasoning,
                thinkingDuration: duration,
                isPlaceholderText: partialText.isEmpty,
                modelLabel: modelLabel
            )
        )
        streamText = ""
        streamReasoning = ""
        streamThinkingDuration = 0
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: .now)
        return Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - On-Device Apple Intelligence (macOS 26+ / iOS 26+)

    #if canImport(FoundationModels)
    @available(macOS 26.0, iOS 26.0, *)
    private func resolveBridgedFoundationModelsTools(
        manager: AssistantManager,
        toolSet: AssistantToolSet
    ) -> (tools: [any FoundationModels.Tool], fingerprint: [String]) {
        let nativeTools = manager.resolveOnDeviceTools(for: conversationID)
        let nativeNames = Set(nativeTools.map { $0.name.lowercased() })
        let bridged = AssistantFoundationModelsToolProxy.makeProxies(
            from: toolSet,
            excludingNames: nativeNames
        ) { [weak self] call in
            try await MainActor.run {
                guard let self else { throw CancellationError() }
                if call.name.lowercased() == "request_agent_mode" {
                    let resolved = toolSet.resolve(call)
                    let args = (resolved?.arguments ?? AssistantToolArguments(json: call.argumentsJSON)).decodedJSONValue()
                    let reason = args["reason"]?.string
                        ?? resolved?.reason
                        ?? String(localized: "This request needs Agent mode tools or live state inspection.", bundle: .module)
                    self.pendingAgentModeReason = reason
                    throw AssistantFoundationModelsBridgeError.agentModeUpgradeRequested(reason: reason)
                }
                return ()
            }
            guard let self else { throw CancellationError() }
            let turnGroupID = UUID()
            let output = await self.executeToolCall(call, using: toolSet, turnGroupID: turnGroupID)
            await MainActor.run {
                self.activeToolStatus = nil
            }
            return output
        }
        let combined = nativeTools + bridged
        let fingerprint = combined.map(\.name).sorted()
        return (combined, fingerprint)
    }

    @available(macOS 26.0, iOS 26.0, *)
    private static func isAgentModeUpgradeError(_ error: Error) -> Bool {
        if error is AssistantFoundationModelsBridgeError {
            return true
        }
        if let toolCallError = error as? LanguageModelSession.ToolCallError,
           toolCallError.underlyingError is AssistantFoundationModelsBridgeError
        {
            return true
        }
        return false
    }
    #endif

    private func runAppleIntelligenceTurn() async {
        guard let manager else { return }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let status = await AppleIntelligenceStatus.refresh()
            guard status == .available else {
                appendMessage(AssistantChatMessage(role: .error, text: status.localizedDescription))
                return
            }
            guard let prompt = messages.last(where: { $0.role == .user })?.text else { return }

            isStreaming = true
            streamText = ""
            streamReasoning = ""
            manager.markExecuting(conversationID, running: true)

            if onDeviceExchangeCount >= 8 {
                onDeviceSessionBox = nil
                onDeviceExchangeCount = 0
                appendMessage(
                    AssistantChatMessage(
                        role: .notice,
                        text: String(localized: "On-device context refreshed with recent summary.", bundle: .module)
                    )
                )
            }

            let toolSet = manager.makeToolSet(for: conversationID)
            let resolvedTools = resolveBridgedFoundationModelsTools(manager: manager, toolSet: toolSet)

            do {
                let holder: OnDeviceAssistantSessionHolder
                if let existing = onDeviceSessionBox as? OnDeviceAssistantSessionHolder,
                   existing.toolFingerprint == resolvedTools.fingerprint
                {
                    holder = existing
                } else {
                    var instructions = manager.buildInstructions(for: conversationID, compactForOnDevice: true)
                    let prior = Array(messages.dropLast())
                    let digest = ConversationContextBuilder.buildOnDeviceHistoryDigest(from: prior)
                    if !digest.isEmpty {
                        instructions += "\n\n" + digest
                    }
                    holder = OnDeviceAssistantSessionHolder(
                        instructions: instructions,
                        tools: resolvedTools.tools,
                        toolFingerprint: resolvedTools.fingerprint
                    )
                    onDeviceSessionBox = holder
                }

                for try await snapshot in holder.session.streamResponse(to: prompt) {
                    try Task.checkCancellation()
                    streamText = snapshot.content
                }
                let finalText = resolveCitationsIfNeeded(streamText.trimmingCharacters(in: .whitespacesAndNewlines))
                appendMessage(
                    AssistantChatMessage(
                        role: .assistant,
                        text: finalText.isEmpty ? String(localized: "(No response)", bundle: .module) : finalText,
                        modelLabel: String(localized: "Apple Intelligence", bundle: .module),
                        previousVersions: finalText.isEmpty ? [] : consumeCarriedVersions()
                    )
                )
                onDeviceExchangeCount += 1
            } catch is CancellationError {
                // Handled by stopGenerating()
            } catch where Self.isAgentModeUpgradeError(error) {
                onDeviceSessionBox = nil
            } catch {
                preservePartialStreamIfNeeded(modelLabel: String(localized: "Apple Intelligence", bundle: .module))
                appendMessage(AssistantChatMessage(role: .error, text: error.localizedDescription))
            }

            finishStreamingState()
            return
        }
        #endif
        appendMessage(AssistantChatMessage(role: .error, text: AppleIntelligenceStatus.current.localizedDescription))
    }

    // MARK: - Apple Intelligence Private Cloud Compute (macOS 27+ / iOS 27+)

    private func runPrivateCloudComputeTurn() async {
        guard let manager else { return }
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            let status = await ApplePrivateCloudComputeStatus.refresh()
            guard status == .available else {
                appendMessage(AssistantChatMessage(role: .error, text: status.localizedDescription))
                return
            }
            guard let prompt = messages.last(where: { $0.role == .user })?.text else { return }

            isStreaming = true
            streamText = ""
            streamReasoning = ""
            manager.markExecuting(conversationID, running: true)

            let toolSet = manager.makeToolSet(for: conversationID)
            let resolvedTools = resolveBridgedFoundationModelsTools(manager: manager, toolSet: toolSet)

            do {
                let holder: PrivateCloudComputeAssistantSessionHolder
                if let existing = onDeviceSessionBox as? PrivateCloudComputeAssistantSessionHolder,
                   existing.toolFingerprint == resolvedTools.fingerprint
                {
                    holder = existing
                } else {
                    var instructions = manager.buildInstructions(for: conversationID, compactForOnDevice: false)
                    let prior = Array(messages.dropLast())
                    let digest = ConversationContextBuilder.buildOnDeviceHistoryDigest(from: prior)
                    if !digest.isEmpty {
                        instructions += "\n\n" + digest
                    }
                    holder = PrivateCloudComputeAssistantSessionHolder(
                        instructions: instructions,
                        tools: resolvedTools.tools,
                        toolFingerprint: resolvedTools.fingerprint
                    )
                    onDeviceSessionBox = holder
                }

                for try await snapshot in holder.session.streamResponse(to: prompt) {
                    try Task.checkCancellation()
                    streamText = snapshot.content
                }
                let finalText = resolveCitationsIfNeeded(streamText.trimmingCharacters(in: .whitespacesAndNewlines))
                appendMessage(
                    AssistantChatMessage(
                        role: .assistant,
                        text: finalText.isEmpty ? String(localized: "(No response)", bundle: .module) : finalText,
                        modelLabel: String(localized: "Apple Intelligence (PCC)", bundle: .module),
                        previousVersions: finalText.isEmpty ? [] : consumeCarriedVersions()
                    )
                )
            } catch is CancellationError {
                // Handled by stopGenerating()
            } catch where Self.isAgentModeUpgradeError(error) {
                onDeviceSessionBox = nil
            } catch let pccError as PrivateCloudComputeLanguageModel.Error {
                preservePartialStreamIfNeeded(modelLabel: String(localized: "Apple Intelligence (PCC)", bundle: .module))
                let friendly: String
                switch pccError {
                case .networkFailure:
                    friendly = String(localized: "Unable to reach Apple Private Cloud Compute. Check your network connection and retry.", bundle: .module)
                case .quotaLimitReached:
                    friendly = String(localized: "Apple Private Cloud Compute usage limit reached. Try again later or switch to On-Device / another provider.", bundle: .module)
                case .serviceUnavailable:
                    friendly = String(localized: "Apple Private Cloud Compute is temporarily unavailable. Try again in a moment.", bundle: .module)
                @unknown default:
                    friendly = pccError.localizedDescription
                }
                appendMessage(AssistantChatMessage(role: .error, text: friendly))
            } catch {
                preservePartialStreamIfNeeded(modelLabel: String(localized: "Apple Intelligence (PCC)", bundle: .module))
                appendMessage(AssistantChatMessage(role: .error, text: error.localizedDescription))
            }

            finishStreamingState()
            return
        }
        #endif
        appendMessage(AssistantChatMessage(role: .error, text: ApplePrivateCloudComputeStatus.current.localizedDescription))
    }

    // MARK: - Post-Actions (Auto-Rename + Cross-Session Summary)

    private func applyImmediateFallbackTitleIfNeeded(from userPrompt: String) {
        guard let manager,
              let conv = manager.conversation(id: conversationID),
              conv.shouldAutoRename,
              conv.title == String(localized: "New Conversation", bundle: .module)
              || conv.title == "New Conversation"
              || conv.title.isEmpty
        else { return }

        let cleaned = userPrompt
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? userPrompt
        guard !cleaned.isEmpty else { return }
        let title = cleaned.count > 28 ? String(cleaned.prefix(28)) + "…" : cleaned
        manager.updateMetadata(conversationID) { item in
            item.title = title
        }
    }

    private func schedulePostActions(using config: AIProviderConfig, apiKey: String?) {
        guard let manager, let conv = manager.conversation(id: conversationID) else { return }
        // Skip background HTTP title/summary requests when running against a custom/local backend.
        if config.customBackendID != nil { return }

        if conv.shouldAutoRename {
            let sample = messages
                .filter { ($0.role == .user || $0.role == .assistant) && !$0.trimmedText.isEmpty && !$0.isPlaceholderText }
                .prefix(4)
                .map { "\($0.role == .user ? "User" : "Assistant"): \(String($0.trimmedText.prefix(260)))" }
                .joined(separator: "\n")

            if !sample.isEmpty {
                let cid = conversationID
                let titlePrompt = manager.configuration.titleGenerationSystemPrompt
                Task.detached(priority: .utility) { [remoteClient, weak manager] in
                    guard let raw = try? await remoteClient.completeText(
                        config: config,
                        apiKey: apiKey,
                        systemPrompt: titlePrompt,
                        userPrompt: sample,
                        maxTokens: 64
                    ) else { return }

                    var parsedEmoji = ""
                    var parsedTitle = ""
                    for line in raw.components(separatedBy: .newlines) {
                        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if t.uppercased().hasPrefix("EMOJI:") {
                            parsedEmoji = String(t.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                        } else if t.uppercased().hasPrefix("TITLE:") {
                            parsedTitle = String(t.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    guard !parsedTitle.isEmpty else { return }
                    await MainActor.run {
                        manager?.applyAutoTitle(
                            for: cid,
                            title: String(parsedTitle.prefix(40)),
                            emoji: parsedEmoji.first.map(String.init)
                        )
                    }
                }
            }
        }

        if manager.crossSessionMemoryEnabled {
            let userCount = messages.filter { $0.role == .user }.count
            let delta = messages.count - conv.summaryMessageCount
            if userCount >= 2, delta >= 2 {
                let digest = messages
                    .filter {
                        switch $0.role {
                        case .user, .assistant:
                            return !$0.trimmedText.isEmpty && !$0.isPlaceholderText
                        case .toolCall:
                            return $0.toolExecution != nil
                        case .notice, .error:
                            return false
                        }
                    }
                    .suffix(20)
                    .map { msg -> String in
                        switch msg.role {
                        case .user:
                            return "User: \(String(msg.trimmedText.prefix(500)))"
                        case .assistant:
                            return "Assistant: \(String(msg.trimmedText.prefix(600)))"
                        case .toolCall:
                            guard let exec = msg.toolExecution else { return "" }
                            let targets = exec.targets.isEmpty ? "" : " (\(exec.targets.joined(separator: ", ")))"
                            let out = exec.output.trimmingCharacters(in: .whitespacesAndNewlines)
                            return "Tool \(exec.toolName)\(targets) [\(exec.status.rawValue)]: \(String(out.prefix(240)))"
                        case .notice, .error:
                            return ""
                        }
                    }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                let msgCount = messages.count
                let cid = conversationID
                let memoryPrompt = manager.configuration.memorySummarySystemPrompt

                Task.detached(priority: .utility) { [remoteClient, weak manager] in
                    guard let summary = try? await remoteClient.completeText(
                        config: config,
                        apiKey: apiKey,
                        systemPrompt: memoryPrompt,
                        userPrompt: String(digest.prefix(10_000)),
                        maxTokens: 320
                    ), !summary.isEmpty else { return }

                    await MainActor.run {
                        manager?.saveSummary(summary, messageCount: msgCount, for: cid)
                    }
                }
            }
        }
    }

    // MARK: - In-Place Rolling Context Compaction

    public func compactContextNow() {
        guard !isStreaming, !isCompactingContext, let manager else { return }
        guard case let .custom(providerId) = manager.effectiveSelection(for: conversationID),
              let config = manager.resolvedProviderConfig(for: conversationID, providerId: providerId)
        else { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            let apiKey = await manager.providerStore.apiKeyAsync(for: config.id)
            _ = await self.compactHistoryInPlace(config: config, apiKey: apiKey, announceNotice: true)
            self.activeTask = nil
        }
    }

    @discardableResult
    private func compactHistoryInPlace(
        config: AIProviderConfig,
        apiKey: String?,
        announceNotice: Bool
    ) async -> Bool {
        guard let manager else { return false }
        let conv = manager.conversation(id: conversationID)
        let startIndex: Int = {
            if let boundaryID = conv?.compactedUpToMessageID,
               let idx = messages.firstIndex(where: { $0.id == boundaryID })
            {
                return messages.index(after: idx)
            }
            return 0
        }()

        let rawTailCount = 6
        let availableAfterBoundary = messages.count - startIndex
        guard availableAfterBoundary >= 10 else { return false }

        var boundaryIndex = messages.count - rawTailCount - 1
        while boundaryIndex > startIndex {
            let nextIdx = boundaryIndex + 1
            if nextIdx < messages.count {
                let currentGroup = messages[boundaryIndex].turnGroupID
                let nextGroup = messages[nextIdx].turnGroupID
                if let g1 = currentGroup, g1 == nextGroup {
                    boundaryIndex -= 1
                    continue
                }
                if messages[nextIdx].role == .toolCall {
                    boundaryIndex -= 1
                    continue
                }
            }
            break
        }
        guard boundaryIndex > startIndex else { return false }

        let boundaryMessageID = messages[boundaryIndex].id
        let sliceToCompact = Array(messages[startIndex ... boundaryIndex])
        let transcriptText = Self.formatMessagesForCompaction(sliceToCompact)
        guard !transcriptText.isEmpty else { return false }

        let priorSummary = conv?.compactedSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var combinedInput = ""
        if !priorSummary.isEmpty {
            combinedInput += "[Existing Earlier Summary]\n\(priorSummary)\n\n"
        }
        combinedInput += "[New Turns to Merge]\n\(transcriptText)"
        let clippedInput = ConversationContextBuilder.clipPreservingHeadAndTail(combinedInput, maxChars: 120_000, headRatio: 0.4)

        isCompactingContext = true
        let previousStatus = activeToolStatus
        activeToolStatus = String(localized: "Compacting earlier context…", bundle: .module)
        defer {
            isCompactingContext = false
            activeToolStatus = previousStatus
        }

        guard let compacted = try? await remoteClient.completeText(
            config: config,
            apiKey: apiKey,
            systemPrompt: manager.configuration.rollingCompactionSystemPrompt,
            userPrompt: clippedInput,
            maxTokens: 1_536
        ) else {
            return false
        }

        let trimmedSummary = compacted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSummary.isEmpty else { return false }

        manager.saveCompactedSummary(trimmedSummary, upToMessageID: boundaryMessageID, for: conversationID)
        didPruneContext = false
        if announceNotice {
            appendMessage(
                AssistantChatMessage(
                    role: .notice,
                    text: String(localized: "Earlier context compacted into rolling memory to keep the session running cleanly.", bundle: .module)
                )
            )
        }
        return true
    }

    private static func formatMessagesForCompaction(_ slice: [AssistantChatMessage]) -> String {
        var lines: [String] = []
        for msg in slice {
            switch msg.role {
            case .user:
                if !msg.trimmedText.isEmpty {
                    lines.append("User: \(msg.trimmedText)")
                }
                for att in msg.attachments where att.kind != .image && att.kind != .audio {
                    let preview = ConversationContextBuilder.clipPreservingHeadAndTail(att.textContent, maxChars: 1_200)
                    if !preview.isEmpty {
                        lines.append("[Attachment \(att.name)]:\n\(preview)")
                    }
                }
            case .assistant:
                if !msg.trimmedText.isEmpty, !msg.isPlaceholderText {
                    lines.append("Assistant: \(msg.trimmedText)")
                }
            case .toolCall:
                if let exec = msg.toolExecution {
                    let targets = exec.targets.isEmpty ? "" : " on [\(exec.targets.joined(separator: ", "))]"
                    let out = ConversationContextBuilder.clipPreservingHeadAndTail(
                        exec.output.trimmingCharacters(in: .whitespacesAndNewlines),
                        maxChars: 2_000
                    )
                    lines.append("Tool \(exec.toolName)\(targets) (\(exec.status.rawValue)): \(out)")
                }
            case .notice, .error:
                break
            }
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: - Helpers

    private nonisolated static func makeImageAttachments(
        from images: [LLMImageAttachment],
        defaultNamePrefix: String
    ) -> [AssistantAttachment] {
        guard !images.isEmpty else { return [] }
        return images.enumerated().map { idx, img in
            let ext = img.mimeType.lowercased().contains("jpeg") || img.mimeType.lowercased().contains("jpg")
                ? "jpg"
                : (img.mimeType.lowercased().contains("webp") ? "webp" : "png")
            let name = images.count > 1 ? "\(defaultNamePrefix) \(idx + 1).\(ext)" : "\(defaultNamePrefix).\(ext)"
            let preview = AssistantImageProcessor.previewData(for: img.data)
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(img.data.count), countStyle: .file)
            return AssistantAttachment(
                kind: .image,
                name: name,
                imageData: img.data,
                previewImageData: preview,
                mimeType: img.mimeType,
                subtitle: sizeText
            )
        }
    }

    private nonisolated static func makeToolOutputAttachments(
        images: [LLMImageAttachment],
        audio: [LLMAudioAttachment],
        toolName: String
    ) -> [AssistantAttachment] {
        var built = makeImageAttachments(from: images, defaultNamePrefix: "\(toolName) Image")
        for (idx, clip) in audio.enumerated() {
            let name = audio.count > 1 ? "\(toolName) Audio \(idx + 1).\(clip.format)" : "\(toolName) Audio.\(clip.format)"
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(clip.data.count), countStyle: .file)
            built.append(
                AssistantAttachment(
                    kind: .audio,
                    name: name,
                    audioData: clip.data,
                    audioFormat: clip.format,
                    mimeType: clip.mimeType,
                    subtitle: "\(clip.format.uppercased()) · \(sizeText)"
                )
            )
        }
        return built
    }

    private func appendMessage(_ message: AssistantChatMessage) {
        messages.append(message)
        persistMessages()
    }

    private func persistMessages() {
        manager?.persistMessages(messages, for: conversationID)
    }

    private func finishStreamingState() {
        cancelStreamSilenceTimer()
        activeToolStatus = nil
        streamText = ""
        streamReasoning = ""
        streamThinkingDuration = 0
        streamGeneratedImages = []
        thinkingStartInstant = nil
        isStreaming = false
        activeTask = nil
        pendingCarriedVersions = []
        manager?.markExecuting(conversationID, running: false)
    }
}

private actor BackendStreamAccumulator {
    private var fullText = ""
    private var fullReasoning = ""
    private var toolCalls: [LLMToolCall] = []
    private var generatedImages: [LLMImageAttachment] = []
    private var thinkingSignature = ""
    private var usage: LLMTokenUsage?

    func appendReasoning(_ delta: String) { fullReasoning += delta }
    func appendText(_ delta: String) { fullText += delta }
    func appendToolCall(_ call: LLMToolCall) { toolCalls.append(call) }
    func appendImage(_ image: LLMImageAttachment) { generatedImages.append(image) }
    func appendSignature(_ sig: String) { thinkingSignature += sig }
    func setUsage(_ usage: LLMTokenUsage) { self.usage = usage }

    func buildResponseTurn() -> LLMResponseTurn {
        LLMResponseTurn(
            text: fullText,
            reasoning: fullReasoning,
            toolCalls: toolCalls,
            thinkingSignature: thinkingSignature.isEmpty ? nil : thinkingSignature,
            usage: usage,
            generatedImages: generatedImages
        )
    }
}
