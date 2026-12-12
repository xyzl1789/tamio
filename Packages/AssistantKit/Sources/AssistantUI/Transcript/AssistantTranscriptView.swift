//
//  AssistantTranscriptView.swift
//  AssistantUI
//
//  Unified FlowDown-style virtual-scrolled conversation transcript:
//  - Isolates settled historical rows from the live streaming tail so token
//    deltas keep settled rows cold at 0 Hz.
//  - Zero-reentrancy sticky-bottom scroll controller with floating pulsing
//    "Jump to Latest / Streaming" pill.
//  - Renders pruned-context banner, date separators, user bubbles, folded
//    `ActivitySummaryRow`, document-first `AssistantAssistantMessageRow`,
//    inline `AgentModeUpgradeCard`, compact `AssistantErrorRowView`,
//    live `AssistantTraceSheetView`, `AssistantRawMessageSheetView`, and
//    GPU Metal disintegration delete effects.
//

import AssistantKit
import Observation
import SwiftUI

/// Isolated sticky-bottom scroll state so sentinel visibility updates never re-enter
/// `LazyVStack` layout or invalidate the transcript body during streaming.
@MainActor
@Observable
private final class TranscriptScrollController {
    var isPinnedToBottom = true

    @ObservationIgnored private var pendingScrollTask: Task<Void, Never>?
    @ObservationIgnored private var sentinelTask: Task<Void, Never>?
    @ObservationIgnored private var lastStreamScrollAt: ContinuousClock.Instant = .now - .seconds(1)

    func setPinned(_ pinned: Bool) {
        guard isPinnedToBottom != pinned else {
            sentinelTask?.cancel()
            sentinelTask = nil
            return
        }
        sentinelTask?.cancel()
        sentinelTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, self.isPinnedToBottom != pinned else { return }
            self.isPinnedToBottom = pinned
            self.sentinelTask = nil
        }
    }

    func forcePin() {
        sentinelTask?.cancel()
        sentinelTask = nil
        if !isPinnedToBottom {
            isPinnedToBottom = true
        }
    }

    func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool, throttled: Bool) {
        if throttled {
            let elapsed = lastStreamScrollAt.duration(to: .now)
            if elapsed < .milliseconds(90) {
                if pendingScrollTask == nil {
                    pendingScrollTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled, let self, self.isPinnedToBottom else {
                            self?.pendingScrollTask = nil
                            return
                        }
                        self.lastStreamScrollAt = .now
                        proxy.scrollTo("assistant-transcript-bottom", anchor: .bottom)
                        self.pendingScrollTask = nil
                    }
                }
                return
            }
            lastStreamScrollAt = .now
        }
        pendingScrollTask?.cancel()
        pendingScrollTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            if animated {
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo("assistant-transcript-bottom", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("assistant-transcript-bottom", anchor: .bottom)
            }
            self?.pendingScrollTask = nil
        }
    }

    func cancel() {
        pendingScrollTask?.cancel()
        pendingScrollTask = nil
        sentinelTask?.cancel()
        sentinelTask = nil
    }
}

public struct AssistantTranscriptView: View {
    @Bindable var assistant: AssistantManager
    let session: AssistantSession
    var codeActions: AssistantMarkdownCodeActions
    var zoomNamespace: Namespace.ID?
    var maxReadingWidth: CGFloat?
    var horizontalPadding: CGFloat
    var bottomInset: CGFloat
    var compact: Bool
    var defaultExpandOperations: Bool
    var onEditToComposer: ((String, [AssistantAttachment]) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var fallbackZoomNamespace
    @State private var activeTraceSummaryID: String?
    @State private var rawMessageText: String?
    @State private var scrollController = TranscriptScrollController()
    @State private var disintegration = AssistantDisintegrationController()

    private var effectiveZoomNamespace: Namespace.ID {
        zoomNamespace ?? fallbackZoomNamespace
    }

    public init(
        assistant: AssistantManager,
        session: AssistantSession,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions(),
        zoomNamespace: Namespace.ID? = nil,
        maxReadingWidth: CGFloat? = 820,
        horizontalPadding: CGFloat = 20,
        bottomInset: CGFloat = 16,
        compact: Bool = false,
        defaultExpandOperations: Bool = false,
        onEditToComposer: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        self.assistant = assistant
        self.session = session
        self.codeActions = codeActions
        self.zoomNamespace = zoomNamespace
        self.maxReadingWidth = maxReadingWidth
        self.horizontalPadding = horizontalPadding
        self.bottomInset = bottomInset
        self.compact = compact
        self.defaultExpandOperations = defaultExpandOperations
        self.onEditToComposer = onEditToComposer
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 10 : 14) {
                    TranscriptPrunedBanner(assistant: assistant, session: session)

                    SettledTranscriptForEach(
                        assistant: assistant,
                        session: session,
                        compact: compact,
                        defaultExpandOperations: defaultExpandOperations,
                        codeActions: codeActions,
                        zoomNamespace: effectiveZoomNamespace,
                        disintegration: disintegration,
                        onEditToComposer: onEditToComposer,
                        onOpenTrace: { activeTraceSummaryID = $0 },
                        onViewRaw: { rawMessageText = $0 }
                    )

                    LiveTranscriptTailView(
                        assistant: assistant,
                        session: session,
                        compact: compact,
                        defaultExpandOperations: defaultExpandOperations,
                        codeActions: codeActions,
                        zoomNamespace: effectiveZoomNamespace,
                        disintegration: disintegration,
                        onEditToComposer: onEditToComposer,
                        onOpenTrace: { activeTraceSummaryID = $0 },
                        onViewRaw: { rawMessageText = $0 }
                    )

                    Color.clear
                        .frame(height: 1)
                        .id("assistant-transcript-bottom")
                        .onAppear { scrollController.setPinned(true) }
                        .onDisappear { scrollController.setPinned(false) }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, compact ? 10 : 14)
                .padding(.bottom, bottomInset)
                .frame(maxWidth: maxReadingWidth ?? .infinity, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .background {
                LiveStreamScrollObserver(
                    session: session,
                    scrollController: scrollController,
                    proxy: proxy,
                    reduceMotion: reduceMotion
                )
            }
            .overlay(alignment: .bottom) {
                JumpToLatestOverlay(
                    session: session,
                    scrollController: scrollController,
                    onJump: {
                        scrollController.forcePin()
                        scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                    }
                )
            }
            .assistantDisintegrationHost(
                disintegration,
                toastAlignment: .bottom,
                toastBottomPadding: 14
            )
            .onDisappear {
                scrollController.cancel()
            }
        }
        .sheet(isPresented: Binding(
            get: { activeTraceSummaryID != nil },
            set: { if !$0 { activeTraceSummaryID = nil } }
        )) {
            if let summaryID = activeTraceSummaryID {
                AssistantTraceSheetView(
                    session: session,
                    summaryID: summaryID,
                    showsInlineSteps: assistant.inlineActivityStepsEnabled
                )
                .assistantZoomTransitionDestination(
                    id: "trace-\(summaryID)",
                    in: effectiveZoomNamespace
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { rawMessageText != nil },
            set: { if !$0 { rawMessageText = nil } }
        )) {
            if let raw = rawMessageText {
                AssistantRawMessageSheetView(text: raw)
            }
        }
    }
}

// MARK: - Isolated Subviews

private struct LiveStreamScrollObserver: View {
    let session: AssistantSession
    let scrollController: TranscriptScrollController
    let proxy: ScrollViewProxy
    let reduceMotion: Bool

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: session.conversationID) { _, _ in
                scrollController.forcePin()
                scrollController.scrollToBottom(proxy, animated: false, throttled: false)
            }
            .onChange(of: session.messages.count) { _, _ in
                if scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
            .onChange(of: session.isStreaming) { _, streaming in
                if streaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
            .onChange(of: session.streamText.count) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: false, throttled: true)
                }
            }
            .onChange(of: session.streamReasoning.count) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: false, throttled: true)
                }
            }
            .onChange(of: session.activeToolStatus) { _, _ in
                if session.isStreaming && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: true)
                }
            }
            .onChange(of: session.pendingAgentModeReason) { _, reason in
                if reason != nil && scrollController.isPinnedToBottom {
                    scrollController.scrollToBottom(proxy, animated: !reduceMotion, throttled: false)
                }
            }
    }
}

private struct SettledTranscriptForEach: View {
    let assistant: AssistantManager
    let session: AssistantSession
    let compact: Bool
    let defaultExpandOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let zoomNamespace: Namespace.ID?
    let disintegration: AssistantDisintegrationController
    let onEditToComposer: ((String, [AssistantAttachment]) -> Void)?
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    var body: some View {
        let settled = session.settledSnapshot(showsInlineSteps: assistant.inlineActivityStepsEnabled)
        let lastNoticeID = settled.lastNoticeID
        let canContinue = !session.isStreaming && session.canContinueAfterToolLimit

        ForEach(settled.entries) { entry in
            TranscriptEntryRow(
                entry: entry,
                assistant: assistant,
                session: session,
                compact: compact,
                defaultExpandOperations: defaultExpandOperations,
                codeActions: codeActions,
                zoomNamespace: zoomNamespace,
                disintegration: disintegration,
                canContinueAfterToolLimit: canContinue,
                lastNoticeID: lastNoticeID,
                onEditToComposer: onEditToComposer,
                onOpenTrace: onOpenTrace,
                onViewRaw: onViewRaw
            )
            .id(entry.id)
        }
    }
}

private struct LiveTranscriptTailView: View {
    let assistant: AssistantManager
    let session: AssistantSession
    let compact: Bool
    let defaultExpandOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let zoomNamespace: Namespace.ID?
    let disintegration: AssistantDisintegrationController
    let onEditToComposer: ((String, [AssistantAttachment]) -> Void)?
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    var body: some View {
        let tailEntries = session.liveTailEntries(showsInlineSteps: assistant.inlineActivityStepsEnabled)

        ForEach(tailEntries) { entry in
            TranscriptEntryRow(
                entry: entry,
                assistant: assistant,
                session: session,
                compact: compact,
                defaultExpandOperations: defaultExpandOperations,
                codeActions: codeActions,
                zoomNamespace: zoomNamespace,
                disintegration: disintegration,
                canContinueAfterToolLimit: false,
                lastNoticeID: nil,
                onEditToComposer: onEditToComposer,
                onOpenTrace: onOpenTrace,
                onViewRaw: onViewRaw
            )
            .id(entry.id)
        }

        if let reason = session.pendingAgentModeReason {
            AgentModeUpgradeCard(session: session, reason: reason)
                .id("assistant-agent-mode-prompt")
        }
    }
}

private struct TranscriptEntryRow: View {
    let entry: AssistantTranscriptEntry
    let assistant: AssistantManager
    let session: AssistantSession
    let compact: Bool
    let defaultExpandOperations: Bool
    let codeActions: AssistantMarkdownCodeActions
    let zoomNamespace: Namespace.ID?
    let disintegration: AssistantDisintegrationController
    let canContinueAfterToolLimit: Bool
    let lastNoticeID: UUID?
    let onEditToComposer: ((String, [AssistantAttachment]) -> Void)?
    let onOpenTrace: (String) -> Void
    let onViewRaw: (String) -> Void

    var body: some View {
        switch entry {
        case let .dateSeparator(_, title):
            HStack {
                Spacer()
                Text(title)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
                Spacer()
            }

        case let .userMessage(msg):
            AssistantUserMessageRow(
                message: msg,
                session: session,
                assistant: assistant,
                compact: compact,
                zoomNamespace: zoomNamespace,
                disintegration: disintegration,
                onEditToComposer: onEditToComposer
            )

        case let .activity(summary):
            ActivitySummaryRow(
                summary: summary,
                compact: compact,
                defaultExpandOperations: defaultExpandOperations,
                onInspectTrace: { onOpenTrace(summary.id) },
                onInsertCommand: codeActions.onInsertCommand,
                onRunCommand: codeActions.onRunCommand
            )
            .equatable()
            .assistantZoomTransitionSource(
                id: "trace-\(summary.id)",
                in: zoomNamespace
            )

        case let .assistantMessage(msg, streaming):
            AssistantAssistantMessageRow(
                message: msg,
                isStreaming: streaming,
                session: session,
                assistant: assistant,
                compact: compact,
                codeActions: codeActions,
                disintegration: disintegration,
                onViewRaw: onViewRaw
            )

        case let .notice(msg):
            AssistantNoticeRowView(
                msg.trimmedText,
                showContinue: canContinueAfterToolLimit && msg.id == lastNoticeID,
                onContinue: { session.continueExecution() }
            )
            .equatable()

        case let .error(msg):
            AssistantErrorRowView(
                message: msg,
                onRetry: session.isStreaming ? nil : { session.retryAfterError() }
            )

        case let .activityReporting(status):
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                ShimmerThinkingText(
                    status,
                    isActive: true,
                    font: compact ? .caption.weight(.medium) : .subheadline.weight(.medium)
                )
            }
            .padding(.vertical, 2)
        }
    }
}

private struct JumpToLatestOverlay: View {
    let session: AssistantSession
    let scrollController: TranscriptScrollController
    let onJump: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.assistantTheme) private var theme
    @State private var jumpPulse = false

    private var shouldShow: Bool {
        !scrollController.isPinnedToBottom && (session.hasVisibleMessages || session.isStreaming)
    }

    var body: some View {
        Group {
            if shouldShow {
                Button(action: onJump) {
                    HStack(spacing: 6) {
                        if session.isStreaming {
                            Circle()
                                .fill(theme.accentColor)
                                .frame(width: 6, height: 6)
                                .scaleEffect(jumpPulse && !reduceMotion && scenePhase == .active ? 1.25 : 0.85)
                                .opacity(jumpPulse && !reduceMotion && scenePhase == .active ? 1 : 0.45)
                                .onAppear {
                                    guard !reduceMotion, scenePhase == .active else { return }
                                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                        jumpPulse = true
                                    }
                                }
                                .onDisappear { jumpPulse = false }
                        }
                        Image(systemName: "arrow.down")
                            .font(.caption2.weight(.bold))
                        if session.isStreaming {
                            Text(String(localized: "Streaming", bundle: .module))
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                    )
                    .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: shouldShow)
    }
}

private struct TranscriptPrunedBanner: View {
    let assistant: AssistantManager
    let session: AssistantSession
    @Environment(\.assistantTheme) private var theme

    var body: some View {
        if session.didPruneContext {
            HStack(spacing: 8) {
                Image(systemName: "scissors")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(String(localized: "Earlier turns were condensed to fit the context window.", bundle: .module))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(String(localized: "Compact In-Place", bundle: .module)) {
                    session.compactContextNow()
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentColor)
                .disabled(session.isStreaming || session.isCompactingContext)
                Button(String(localized: "Compress", bundle: .module)) {
                    assistant.compressConversation(session.conversationID)
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentColor)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}

private struct AgentModeUpgradeCard: View {
    let session: AssistantSession
    let reason: String
    @Environment(\.assistantTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(String(localized: "Switch to Agent mode?", bundle: .module), systemImage: "bolt.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accentColor)
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(String(localized: "Switch & Retry", bundle: .module)) {
                    session.switchToAgentModeAndRetry()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(String(localized: "Stay in Ask", bundle: .module)) {
                    session.dismissAgentModePrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.accentColor.opacity(0.22), lineWidth: 0.5)
        )
    }
}
