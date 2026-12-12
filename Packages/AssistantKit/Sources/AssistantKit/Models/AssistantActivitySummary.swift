//
//  AssistantActivitySummary.swift
//  AssistantKit
//
//  Transcript folding, ActivitySummary, TraceStep, ToolCallDetail, and
//  ToolArgumentLabel models. Folds consecutive reasoning + tool calls between
//  prose blocks into one scannable ActivitySummary row that drills into a
//  live-updating Trace sheet.
//

import Foundation

// MARK: - Transcript Entries

public nonisolated enum AssistantTranscriptEntry: Identifiable, Hashable, Sendable {
    case dateSeparator(id: String, title: String)
    case userMessage(AssistantChatMessage)
    case activity(AssistantActivitySummary)
    case assistantMessage(AssistantChatMessage, isStreaming: Bool)
    case notice(AssistantChatMessage)
    case error(AssistantChatMessage)
    case activityReporting(String)

    public var id: String {
        switch self {
        case let .dateSeparator(id, _): "date.\(id)"
        case let .userMessage(msg): "user.\(msg.id.uuidString)"
        case let .activity(summary): summary.id
        case let .assistantMessage(msg, _): "ai.\(msg.id.uuidString)"
        case let .notice(msg): "notice.\(msg.id.uuidString)"
        case let .error(msg): "error.\(msg.id.uuidString)"
        case .activityReporting: "activity-reporting"
        }
    }
}

// MARK: - Activity Summary

public nonisolated struct AssistantActivitySummary: Identifiable, Hashable, Sendable {
    public enum Step: Identifiable, Hashable, Sendable {
        case thought(id: String, text: String, duration: TimeInterval)
        case tool(id: String, title: String, execution: AssistantToolExecution)

        public var id: String {
            switch self {
            case let .thought(id, _, _): id
            case let .tool(id, _, _): id
            }
        }
    }

    /// Structured operation card projection for command-like tools (e.g. shell, SQL, API runner).
    public struct Operation: Identifiable, Equatable, Hashable, Sendable {
        public let id: String
        public let toolName: String
        public let title: String
        public let reason: String?
        public let command: String?
        public let elevated: Bool
        public let targets: [String]
        public let status: AssistantToolExecutionStatus
        public let durationMs: Int
        public let output: String
        public let isError: Bool
        /// Precomputed line count of trimmed `output` so collapsed cards never split megabyte logs per frame.
        public let outputLineCount: Int
        public let isProminentOperation: Bool

        public init(
            id: String,
            toolName: String,
            title: String,
            reason: String?,
            command: String?,
            elevated: Bool,
            targets: [String],
            status: AssistantToolExecutionStatus,
            durationMs: Int,
            output: String,
            isError: Bool,
            isProminentOperation: Bool = false
        ) {
            self.id = id
            self.toolName = toolName
            self.title = title
            self.reason = reason
            self.command = command
            self.elevated = elevated
            self.targets = targets
            self.status = status
            self.durationMs = durationMs
            self.output = output
            self.isError = isError
            self.outputLineCount = Self.countTrimmedOutputLines(output)
            self.isProminentOperation = isProminentOperation
        }

        public var hasOutput: Bool {
            outputLineCount > 0
        }

        public var outputLines: [String] {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            return trimmed.components(separatedBy: .newlines)
        }

        /// Lazily extracts at most `maxLines` lines from trimmed `output` without allocating an array
        /// for the remaining lines.
        public func outputPreview(maxLines: Int = 60) -> (text: String, remainingLines: Int) {
            guard outputLineCount > 0, let trimmed = Self.trimmedSlice(output) else {
                return ("", 0)
            }
            if outputLineCount <= maxLines {
                return (String(trimmed), 0)
            }
            let scalars = trimmed.unicodeScalars
            var idx = scalars.startIndex
            var linesSeen = 0
            while idx < scalars.endIndex {
                let scalar = scalars[idx]
                if Self.isNewlineScalar(scalar) {
                    linesSeen += 1
                    if linesSeen >= maxLines {
                        return (String(trimmed[..<idx]), max(0, outputLineCount - maxLines))
                    }
                    let next = scalars.index(after: idx)
                    if scalar == "\r", next < scalars.endIndex, scalars[next] == "\n" {
                        idx = scalars.index(after: next)
                        continue
                    }
                }
                idx = scalars.index(after: idx)
            }
            return (String(trimmed), 0)
        }

        private static func isNewlineScalar(_ scalar: UnicodeScalar) -> Bool {
            switch scalar.value {
            case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: true
            default: false
            }
        }

        private static func trimmedSlice(_ raw: String) -> Substring? {
            guard !raw.isEmpty else { return nil }
            let scalars = raw.unicodeScalars
            let ws = CharacterSet.whitespacesAndNewlines
            guard let start = scalars.firstIndex(where: { !ws.contains($0) }) else { return nil }
            var end = scalars.endIndex
            while end > start {
                let prev = scalars.index(before: end)
                if !ws.contains(scalars[prev]) { break }
                end = prev
            }
            return raw[start ..< end]
        }

        private static func countTrimmedOutputLines(_ raw: String) -> Int {
            guard let slice = trimmedSlice(raw) else { return 0 }
            let scalars = slice.unicodeScalars
            var idx = scalars.startIndex
            var breaks = 0
            while idx < scalars.endIndex {
                let scalar = scalars[idx]
                if isNewlineScalar(scalar) {
                    breaks += 1
                    let next = scalars.index(after: idx)
                    if scalar == "\r", next < scalars.endIndex, scalars[next] == "\n" {
                        idx = scalars.index(after: next)
                        continue
                    }
                }
                idx = scalars.index(after: idx)
            }
            return breaks + 1
        }

        public static func from(
            id: String,
            title: String,
            execution: AssistantToolExecution,
            operationToolNames: Set<String> = []
        ) -> Operation {
            let trimmedArgs = execution.displayArgumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = trimmedArgs.isEmpty
                ? nil
                : (try? JSONSerialization.jsonObject(with: Data(trimmedArgs.utf8), options: [.fragmentsAllowed])) as? [String: Any]

            let command: String? = {
                for key in ["command", "script", "query", "code"] {
                    if let val = decoded?[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return val.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                if let snippet = decoded?["snippet"] as? String, !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return String(localized: "snippet: \(snippet)", bundle: .module)
                }
                if let jobID = decoded?["job_id"] as? String, !jobID.isEmpty {
                    return "\(execution.toolName) \(jobID)"
                }
                return nil
            }()

            let elevated = (decoded?["sudo"] as? Bool) ?? false

            let targets: [String] = {
                if !execution.targets.isEmpty { return execution.targets }
                if let host = decoded?["host"] as? String, !host.isEmpty { return [host] }
                if let list = decoded?["hosts"] as? [String], !list.isEmpty { return list }
                if let target = decoded?["target"] as? String, !target.isEmpty { return [target] }
                if let targetsObj = decoded?["targets"] {
                    if let list = targetsObj as? [String], !list.isEmpty { return list }
                    if let dict = targetsObj as? [String: Any] {
                        if let list = dict["hosts"] as? [String], !list.isEmpty { return list }
                        if let group = dict["group"] as? String, !group.isEmpty { return ["#\(group)"] }
                        if let tag = dict["tag"] as? String, !tag.isEmpty { return ["@\(tag)"] }
                        if (dict["all"] as? Bool) == true { return [String(localized: "All", bundle: .module)] }
                    }
                }
                return []
            }()

            let isProminent = operationToolNames.contains(execution.toolName)

            return Operation(
                id: id,
                toolName: execution.toolName,
                title: title,
                reason: execution.reason?.trimmingCharacters(in: .whitespacesAndNewlines),
                command: command,
                elevated: elevated,
                targets: targets,
                status: execution.status,
                durationMs: execution.durationMs,
                output: execution.output,
                isError: execution.isError,
                isProminentOperation: isProminent
            )
        }
    }

    public struct InlineStep: Identifiable, Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            case thought
            case call(status: AssistantToolExecutionStatus, durationMs: Int, targets: [String])
        }

        public let id: String
        public let kind: Kind
        public let text: String
        public let operation: Operation?

        public init(id: String, kind: Kind, text: String, operation: Operation? = nil) {
            self.id = id
            self.kind = kind
            self.text = text
            self.operation = operation
        }
    }

    public let id: String
    public var steps: [Step] {
        didSet { recomputeDerived() }
    }
    public var thinkingDuration: TimeInterval {
        didSet { recomputeDerived() }
    }
    public var isRunning: Bool {
        didSet { recomputeDerived() }
    }
    public var showsSteps: Bool {
        didSet { recomputeDerived() }
    }
    public let operationToolNames: Set<String>

    public private(set) var toolCount: Int = 0
    public private(set) var runningToolCount: Int = 0
    public private(set) var failedToolCount: Int = 0
    public private(set) var hasThoughts: Bool = false
    /// Precomputed localized header title so UI never triggers ICU number formatting per frame.
    public private(set) var title: String = ""
    /// Precomputed structured operations matching `operationToolNames`.
    public private(set) var operations: [Operation] = []
    /// Precomputed structured inline steps for disclosure and operation cards.
    public private(set) var allInlineSteps: [InlineStep] = []

    public init(
        id: String,
        steps: [Step] = [],
        thinkingDuration: TimeInterval = 0,
        isRunning: Bool = false,
        showsSteps: Bool = false,
        operationToolNames: Set<String> = []
    ) {
        self.id = id
        self.steps = steps
        self.thinkingDuration = thinkingDuration
        self.isRunning = isRunning
        self.showsSteps = showsSteps
        self.operationToolNames = operationToolNames
        recomputeDerived()
    }

    private init(
        id: String,
        steps: [Step],
        thinkingDuration: TimeInterval,
        isRunning: Bool,
        showsSteps: Bool,
        operationToolNames: Set<String>,
        toolCount: Int,
        runningToolCount: Int,
        failedToolCount: Int,
        hasThoughts: Bool,
        operations: [Operation],
        allInlineSteps: [InlineStep]
    ) {
        self.id = id
        self.steps = steps
        self.thinkingDuration = thinkingDuration
        self.isRunning = isRunning
        self.showsSteps = showsSteps
        self.operationToolNames = operationToolNames
        self.toolCount = toolCount
        self.runningToolCount = runningToolCount
        self.failedToolCount = failedToolCount
        self.hasThoughts = hasThoughts
        self.operations = operations
        self.allInlineSteps = allInlineSteps
        self.title = Self.computeTitle(
            isRunning: isRunning,
            runningToolCount: runningToolCount,
            toolCount: toolCount,
            thinkingDuration: thinkingDuration,
            hasThoughts: hasThoughts
        )
    }

    /// Fast-path clone used during live streaming: reuses already-parsed tool operations
    /// from the settled trailing summary instead of re-running JSONSerialization on every token.
    internal func withLiveState(
        liveThought: Step?,
        extraThinkingDuration: TimeInterval,
        isRunning: Bool
    ) -> AssistantActivitySummary {
        var nextSteps = steps
        var nextInline = allInlineSteps
        var nextHasThoughts = hasThoughts
        if let liveThought {
            nextSteps.append(liveThought)
            if case let .thought(thoughtID, text, _) = liveThought {
                nextInline.append(InlineStep(id: thoughtID, kind: .thought, text: text))
                nextHasThoughts = true
            }
        }
        return AssistantActivitySummary(
            id: id,
            steps: nextSteps,
            thinkingDuration: thinkingDuration + extraThinkingDuration,
            isRunning: isRunning,
            showsSteps: showsSteps,
            operationToolNames: operationToolNames,
            toolCount: toolCount,
            runningToolCount: runningToolCount,
            failedToolCount: failedToolCount,
            hasThoughts: nextHasThoughts,
            operations: operations,
            allInlineSteps: nextInline
        )
    }

    private mutating func recomputeDerived() {
        var tools = 0
        var runningTools = 0
        var failedTools = 0
        var thoughts = false
        var ops: [Operation] = []
        var inline: [InlineStep] = []
        inline.reserveCapacity(steps.count)

        for step in steps {
            switch step {
            case let .thought(stepID, text, _):
                thoughts = true
                inline.append(InlineStep(id: stepID, kind: .thought, text: text))
            case let .tool(stepID, stepTitle, exec):
                tools += 1
                if exec.isRunning { runningTools += 1 }
                if exec.status == .failed || exec.status == .denied { failedTools += 1 }
                let label: String
                if let reason = exec.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    label = Self.singleLine(reason)
                } else {
                    label = Self.singleLine(stepTitle)
                }
                let operation = Operation.from(
                    id: stepID,
                    title: stepTitle,
                    execution: exec,
                    operationToolNames: operationToolNames
                )
                if operation.isProminentOperation {
                    ops.append(operation)
                }
                inline.append(InlineStep(
                    id: stepID,
                    kind: .call(status: exec.status, durationMs: exec.durationMs, targets: operation.targets),
                    text: label,
                    operation: operation
                ))
            }
        }

        toolCount = tools
        runningToolCount = runningTools
        failedToolCount = failedTools
        hasThoughts = thoughts
        operations = ops
        allInlineSteps = inline
        title = Self.computeTitle(
            isRunning: isRunning,
            runningToolCount: runningTools,
            toolCount: tools,
            thinkingDuration: thinkingDuration,
            hasThoughts: thoughts
        )
    }

    private static func computeTitle(
        isRunning: Bool,
        runningToolCount: Int,
        toolCount: Int,
        thinkingDuration: TimeInterval,
        hasThoughts: Bool
    ) -> String {
        if isRunning {
            guard runningToolCount > 0 else { return String(localized: "Thinking…", bundle: .module) }
            return runningToolCount == 1
                ? String(localized: "Executing tool…", bundle: .module)
                : String(localized: "Executing \(runningToolCount) tools…", bundle: .module)
        }
        let rounded = Int(thinkingDuration.rounded())
        let sec = hasThoughts ? max(1, rounded) : rounded
        if sec <= 0 {
            return toolCount == 1
                ? String(localized: "Called 1 tool", bundle: .module)
                : String(localized: "Called \(toolCount) tools", bundle: .module)
        }
        if toolCount <= 0 {
            return sec == 1
                ? String(localized: "Thought for 1 second", bundle: .module)
                : String(localized: "Thought for \(sec) seconds", bundle: .module)
        }
        if sec == 1 {
            return toolCount == 1
                ? String(localized: "Thought for 1 second and called 1 tool", bundle: .module)
                : String(localized: "Thought for 1 second and called \(toolCount) tools", bundle: .module)
        }
        return toolCount == 1
            ? String(localized: "Thought for \(sec) seconds and called 1 tool", bundle: .module)
            : String(localized: "Thought for \(sec) seconds and called \(toolCount) tools", bundle: .module)
    }

    public static func == (lhs: AssistantActivitySummary, rhs: AssistantActivitySummary) -> Bool {
        lhs.id == rhs.id
            && lhs.isRunning == rhs.isRunning
            && lhs.showsSteps == rhs.showsSteps
            && lhs.thinkingDuration == rhs.thinkingDuration
            && lhs.operationToolNames == rhs.operationToolNames
            && lhs.steps == rhs.steps
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(isRunning)
        hasher.combine(showsSteps)
        hasher.combine(thinkingDuration)
        hasher.combine(operationToolNames)
        hasher.combine(steps)
    }

    /// Whole seconds spent thinking; at least 1 once there is any thought.
    public var seconds: Int {
        let rounded = Int(thinkingDuration.rounded())
        return hasThoughts ? max(1, rounded) : rounded
    }

    public var banner: String? {
        guard isRunning, !showsSteps else { return nil }
        for step in steps.reversed() {
            switch step {
            case let .thought(_, text, _):
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return nil
                }
            case let .tool(_, title, exec):
                if let reason = exec.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    return Self.singleLine(reason)
                }
                if !exec.targets.isEmpty {
                    return Self.singleLine("\(title) · \(exec.targets.joined(separator: ", "))")
                }
                return Self.singleLine(title)
            }
        }
        return nil
    }

    public var liveReasoningTail: String? {
        guard isRunning else { return nil }
        for step in steps.reversed() {
            if case let .thought(_, text, _) = step {
                let start = text.index(text.endIndex, offsetBy: -320, limitedBy: text.startIndex) ?? text.startIndex
                let clippedPrefix = start > text.startIndex
                let flattened = Self.singleLine(String(text[start...]))
                guard !flattened.isEmpty else { continue }
                if clippedPrefix || flattened.count > 96 {
                    return "…" + String(flattened.suffix(96))
                }
                return flattened
            }
        }
        return nil
    }

    public var inlineSteps: [InlineStep] {
        guard showsSteps else { return [] }
        return allInlineSteps
    }

    public static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

// MARK: - Transcript Entry Builder

public nonisolated enum AssistantTranscriptBuilder {
    public nonisolated struct SettledSnapshot: Sendable {
        public let entries: [AssistantTranscriptEntry]
        public let trailingSummary: AssistantActivitySummary?
        public let latestDay: Date?
        public let lastNoticeID: UUID?

        public init(
            entries: [AssistantTranscriptEntry],
            trailingSummary: AssistantActivitySummary?,
            latestDay: Date?,
            lastNoticeID: UUID? = nil
        ) {
            self.entries = entries
            self.trailingSummary = trailingSummary
            self.latestDay = latestDay
            self.lastNoticeID = lastNoticeID
        }
    }

    private struct PendingSummary {
        let id: String
        var steps: [AssistantActivitySummary.Step] = []
        var thinkingDuration: TimeInterval = 0
    }

    private static func formatDayKey(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func formatDateTitle(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d",
            comps.year ?? 0,
            comps.month ?? 0,
            comps.day ?? 0,
            comps.hour ?? 0,
            comps.minute ?? 0
        )
    }

    /// Projects persisted messages once so streaming ticks can reuse the settled prefix in O(1).
    public static func buildSettled(
        messages: [AssistantChatMessage],
        showsInlineSteps: Bool,
        operationToolNames: Set<String> = []
    ) -> SettledSnapshot {
        var entries: [AssistantTranscriptEntry] = []
        entries.reserveCapacity(messages.count + 4)
        var latestDay: Date?
        var lastNoticeID: UUID?

        func addDateSeparatorIfNeeded(_ date: Date) {
            if let latestDay, Calendar.current.isDate(date, inSameDayAs: latestDay) {
                return
            }
            latestDay = date
            entries.append(.dateSeparator(
                id: formatDayKey(date),
                title: formatDateTitle(date)
            ))
        }

        var pendingSummary: PendingSummary?

        func fold(step: AssistantActivitySummary.Step, at date: Date, anchorID: String, thinkingDuration: TimeInterval = 0) {
            if pendingSummary == nil {
                addDateSeparatorIfNeeded(date)
                pendingSummary = PendingSummary(id: "activity.\(anchorID)")
            }
            pendingSummary?.steps.append(step)
            pendingSummary?.thinkingDuration += thinkingDuration
        }

        func flushSummary(running: Bool = false) {
            guard let finished = pendingSummary else { return }
            entries.append(.activity(AssistantActivitySummary(
                id: finished.id,
                steps: finished.steps,
                thinkingDuration: finished.thinkingDuration,
                isRunning: running,
                showsSteps: showsInlineSteps,
                operationToolNames: operationToolNames
            )))
            pendingSummary = nil
        }

        for msg in messages {
            switch msg.role {
            case .user:
                guard msg.hasVisibleContent else { continue }
                flushSummary()
                addDateSeparatorIfNeeded(msg.timestamp)
                entries.append(.userMessage(msg))

            case .assistant:
                let reasoning = msg.trimmedReasoning
                let prose = msg.isPlaceholderText ? "" : msg.trimmedText
                if !reasoning.isEmpty {
                    fold(
                        step: .thought(
                            id: "thought.\(msg.id.uuidString)",
                            text: reasoning,
                            duration: msg.thinkingDuration
                        ),
                        at: msg.timestamp,
                        anchorID: msg.id.uuidString,
                        thinkingDuration: msg.thinkingDuration
                    )
                }
                if !prose.isEmpty || !msg.attachments.isEmpty {
                    flushSummary()
                    addDateSeparatorIfNeeded(msg.timestamp)
                    entries.append(.assistantMessage(msg, isStreaming: false))
                }

            case .toolCall:
                guard let exec = msg.toolExecution else { continue }
                fold(
                    step: .tool(
                        id: "tool.\(msg.id.uuidString)",
                        title: msg.text.isEmpty ? exec.toolName : msg.text,
                        execution: exec
                    ),
                    at: msg.timestamp,
                    anchorID: msg.id.uuidString
                )

            case .notice:
                lastNoticeID = msg.id
                guard msg.hasVisibleContent else { continue }
                flushSummary()
                addDateSeparatorIfNeeded(msg.timestamp)
                entries.append(.notice(msg))

            case .error:
                guard msg.hasVisibleContent else { continue }
                flushSummary()
                addDateSeparatorIfNeeded(msg.timestamp)
                entries.append(.error(msg))
            }
        }

        let trailing = pendingSummary.map {
            AssistantActivitySummary(
                id: $0.id,
                steps: $0.steps,
                thinkingDuration: $0.thinkingDuration,
                isRunning: false,
                showsSteps: showsInlineSteps,
                operationToolNames: operationToolNames
            )
        }
        return SettledSnapshot(
            entries: entries,
            trailingSummary: trailing,
            latestDay: latestDay,
            lastNoticeID: lastNoticeID
        )
    }

    /// Builds ONLY the dynamic tail entries (trailing activity + live stream) so SwiftUI
    /// can isolate live streaming updates from the settled historical transcript.
    public static func buildLiveTail(
        from settled: SettledSnapshot,
        isStreaming: Bool,
        streamText: String,
        streamReasoning: String,
        streamThinkingDuration: TimeInterval,
        activeToolStatus: String?,
        showsInlineSteps: Bool,
        operationToolNames: Set<String> = [],
        streamingMessageID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        streamingTimestamp: Date? = nil,
        streamAttachments: [AssistantAttachment] = []
    ) -> [AssistantTranscriptEntry] {
        var tail: [AssistantTranscriptEntry] = []
        var latestDay = settled.latestDay
        let now = streamingTimestamp ?? Date()

        func addDateSeparatorIfNeeded(_ date: Date) {
            if let latestDay, Calendar.current.isDate(date, inSameDayAs: latestDay) {
                return
            }
            latestDay = date
            tail.append(.dateSeparator(
                id: formatDayKey(date),
                title: formatDateTitle(date)
            ))
        }

        if isStreaming {
            let trimmedReasoning = streamReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedProse = streamText.trimmingCharacters(in: .whitespacesAndNewlines)
            let liveThoughtStep: AssistantActivitySummary.Step? = trimmedReasoning.isEmpty
                ? nil
                : .thought(id: "thought.live", text: trimmedReasoning, duration: streamThinkingDuration)

            let summaryIsRunning = trimmedProse.isEmpty && streamAttachments.isEmpty
            let activeSummary: AssistantActivitySummary?
            if let existing = settled.trailingSummary {
                activeSummary = existing.withLiveState(
                    liveThought: liveThoughtStep,
                    extraThinkingDuration: liveThoughtStep == nil ? 0 : streamThinkingDuration,
                    isRunning: summaryIsRunning
                )
            } else if let liveThoughtStep {
                addDateSeparatorIfNeeded(now)
                activeSummary = AssistantActivitySummary(
                    id: "activity.live",
                    steps: [liveThoughtStep],
                    thinkingDuration: streamThinkingDuration,
                    isRunning: summaryIsRunning,
                    showsSteps: showsInlineSteps,
                    operationToolNames: operationToolNames
                )
            } else {
                activeSummary = nil
            }

            if let activeSummary {
                tail.append(.activity(activeSummary))
            }

            if !trimmedProse.isEmpty || !streamAttachments.isEmpty {
                addDateSeparatorIfNeeded(now)
                let liveMessage = AssistantChatMessage(
                    id: streamingMessageID,
                    role: .assistant,
                    text: trimmedProse,
                    isPlaceholderText: trimmedProse.isEmpty,
                    attachments: streamAttachments,
                    timestamp: now
                )
                tail.append(.assistantMessage(liveMessage, isStreaming: true))
            } else if activeSummary == nil {
                let status = activeToolStatus?.trimmingCharacters(in: .whitespacesAndNewlines)
                tail.append(.activityReporting((status?.isEmpty == false ? status! : String(localized: "Thinking…", bundle: .module))))
            }
        } else if let trailing = settled.trailingSummary {
            tail.append(.activity(trailing))
        }

        return tail
    }

    public static func appendLive(
        to settled: SettledSnapshot,
        isStreaming: Bool,
        streamText: String,
        streamReasoning: String,
        streamThinkingDuration: TimeInterval,
        activeToolStatus: String?,
        showsInlineSteps: Bool,
        operationToolNames: Set<String> = [],
        streamingMessageID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        streamingTimestamp: Date? = nil,
        streamAttachments: [AssistantAttachment] = []
    ) -> [AssistantTranscriptEntry] {
        let tail = buildLiveTail(
            from: settled,
            isStreaming: isStreaming,
            streamText: streamText,
            streamReasoning: streamReasoning,
            streamThinkingDuration: streamThinkingDuration,
            activeToolStatus: activeToolStatus,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: operationToolNames,
            streamingMessageID: streamingMessageID,
            streamingTimestamp: streamingTimestamp,
            streamAttachments: streamAttachments
        )
        guard !tail.isEmpty else { return settled.entries }
        var entries = settled.entries
        entries.append(contentsOf: tail)
        return entries
    }

    public static func buildEntries(
        messages: [AssistantChatMessage],
        isStreaming: Bool,
        streamText: String,
        streamReasoning: String,
        streamThinkingDuration: TimeInterval,
        activeToolStatus: String?,
        showsInlineSteps: Bool,
        operationToolNames: Set<String> = [],
        streamingMessageID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    ) -> [AssistantTranscriptEntry] {
        let settled = buildSettled(
            messages: messages,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: operationToolNames
        )
        return appendLive(
            to: settled,
            isStreaming: isStreaming,
            streamText: streamText,
            streamReasoning: streamReasoning,
            streamThinkingDuration: streamThinkingDuration,
            activeToolStatus: activeToolStatus,
            showsInlineSteps: showsInlineSteps,
            operationToolNames: operationToolNames,
            streamingMessageID: streamingMessageID
        )
    }
}

// MARK: - Trace Models

public nonisolated struct ToolCallDetail: Equatable, Hashable, Sendable {
    public struct Section: Identifiable, Equatable, Hashable, Sendable {
        public var id: String { "\(name ?? ""):\(value.prefix(32))" }
        public let name: String?
        public let value: String
        public let isMonospaced: Bool

        public init(name: String?, value: String, isMonospaced: Bool = false) {
            self.name = name
            self.value = value
            self.isMonospaced = isMonospaced
        }
    }

    public let sections: [Section]

    public init(arguments: String, result: String, title: String) {
        var built: [Section]
        let trimmedArgs = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let decoded = trimmedArgs.isEmpty
            ? [:]
            : (try? JSONSerialization.jsonObject(with: Data(trimmedArgs.utf8), options: [.fragmentsAllowed])) as? [String: Any]

        if let decoded {
            built = decoded
                .filter { name, value in !(name == "reason" && (value as? String) == title) }
                .map { name, value in
                    let formatted = Self.text(of: value)
                    let mono = ["command", "script", "code", "query", "proxy_command", "public_key", "path"].contains(name)
                    return Section(name: name, value: formatted, isMonospaced: mono)
                }
                .sorted(by: Self.precedes)
        } else {
            built = [Section(name: nil, value: trimmedArgs, isMonospaced: true)]
        }

        let trimmedResult = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedResult.isEmpty {
            built.append(Section(name: String(localized: "Result", bundle: .module), value: trimmedResult, isMonospaced: true))
        }
        sections = built
    }

    public var plainText: String {
        sections.map { section in
            section.name.map { "\($0)\n\(section.value)" } ?? section.value
        }.joined(separator: "\n\n")
    }

    public static func text(of value: Any) -> String {
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? String(localized: "Yes", bundle: .module) : String(localized: "No", bundle: .module)
        }
        guard JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
        else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func precedes(_ lhs: Section, _ rhs: Section) -> Bool {
        func rank(_ s: Section) -> Int {
            if s.name == "reason" { return 0 }
            if s.name == "task" { return 1 }
            if s.name == "targets" || s.name == "target" || s.name == "host" || s.name == "hosts" { return 2 }
            if s.name == "command" || s.name == "query" || s.name == "snippet" { return 3 }
            return s.value.contains("\n") ? 5 : 4
        }
        let r = (rank(lhs), rank(rhs))
        return r.0 == r.1 ? (lhs.name ?? "") < (rhs.name ?? "") : r.0 < r.1
    }
}

public nonisolated struct AssistantTraceStep: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case thought(String)
        case tool(execution: AssistantToolExecution, detail: ToolCallDetail)
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let kind: Kind
    public let hasDetail: Bool

    public static let excerptLength = 160

    public init(_ step: AssistantActivitySummary.Step) {
        id = step.id
        switch step {
        case let .thought(_, text, _):
            title = String(localized: "Thoughts", bundle: .module)
            subtitle = Self.excerpt(text)
            kind = .thought(text)
            hasDetail = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        case let .tool(_, label, exec):
            let detail = ToolCallDetail(
                arguments: exec.displayArgumentsJSON,
                result: exec.output,
                title: label
            )
            title = label
            let summaryLine = exec.reason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? exec.reason!
                : Self.callLine(detail)
            subtitle = Self.excerpt(summaryLine)
            kind = .tool(execution: exec, detail: detail)
            hasDetail = !detail.sections.isEmpty
        }
    }

    public static func excerpt(_ text: String) -> String {
        var line = ""
        var length = 0
        var spaced = false
        for character in text {
            guard !character.isWhitespace else {
                spaced = length > 0
                continue
            }
            let added = spaced ? 2 : 1
            guard length + added <= excerptLength else { return line + "…" }
            if spaced { line.append(" ") }
            line.append(character)
            length += added
            spaced = false
        }
        return line
    }

    private static func callLine(_ detail: ToolCallDetail) -> String {
        var values: [String: String] = [:]
        for section in detail.sections {
            if let name = section.name, values[name] == nil {
                values[name] = section.value
            }
        }
        let priority = ["reason", "task", "command", "query", "snippet", "target", "targets", "host", "hosts", "skill", String(localized: "Result", bundle: .module)]
        let named = priority.lazy.compactMap { values[$0] }.first { !$0.allSatisfy(\.isWhitespace) }
        return named ?? detail.sections.first?.value ?? ""
    }
}

// MARK: - Human-Readable Tool Argument Labels

public nonisolated enum ToolArgumentLabel {
    public struct Row: Identifiable, Equatable, Hashable, Sendable {
        public var id: String { "\(label ?? ""):\(value.prefix(32))" }
        public let label: String?
        public let value: String
        public let isMonospaced: Bool

        public init(label: String?, value: String, isMonospaced: Bool = false) {
            self.label = label
            self.value = value
            self.isMonospaced = isMonospaced
        }
    }

    public static func rows(of json: String, order: [String], title: String) -> [Row] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let decoded = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])) as? [String: Any] else {
            return [Row(label: nil, value: trimmed, isMonospaced: true)]
        }
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return decoded
            .filter { key, value in !(key == "reason" && (value as? String) == title) }
            .sorted { first, second in
                switch (position[first.key], position[second.key]) {
                case let (a?, b?): a < b
                case (.some, nil): true
                case (nil, .some): false
                case (nil, nil): first.key < second.key
                }
            }
            .map { key, value in
                let formatted = ToolCallDetail.text(of: value)
                let mono = ["command", "code", "query", "script", "proxy_command", "address", "target_host", "path"].contains(key)
                return Row(label: text(for: key), value: formatted, isMonospaced: mono)
            }
            .filter { !$0.value.isEmpty }
    }

    public static func text(for key: String) -> String {
        known(key) ?? words(of: key)
    }

    public static func known(_ key: String) -> String? {
        switch key {
        case "command": String(localized: "Command", bundle: .module)
        case "query": String(localized: "Query", bundle: .module)
        case "target": String(localized: "Target", bundle: .module)
        case "targets": String(localized: "Targets", bundle: .module)
        case "host": String(localized: "Host", bundle: .module)
        case "hosts": String(localized: "Hosts", bundle: .module)
        case "task": String(localized: "Task", bundle: .module)
        case "sudo": String(localized: "Run with sudo", bundle: .module)
        case "timeout": String(localized: "Timeout (s)", bundle: .module)
        case "concurrency": String(localized: "Concurrency", bundle: .module)
        case "snippet": String(localized: "Snippet", bundle: .module)
        case "job_id": String(localized: "Job ID", bundle: .module)
        case "address": String(localized: "Address", bundle: .module)
        case "port": String(localized: "Port", bundle: .module)
        case "username": String(localized: "Username", bundle: .module)
        case "group": String(localized: "Group", bundle: .module)
        case "tags": String(localized: "Tags", bundle: .module)
        case "proxy_command": String(localized: "ProxyCommand", bundle: .module)
        case "bind_port": String(localized: "Bind Port", bundle: .module)
        case "target_host": String(localized: "Target Host", bundle: .module)
        case "target_port": String(localized: "Target Port", bundle: .module)
        case "direction": String(localized: "Direction", bundle: .module)
        case "skill": String(localized: "Skill", bundle: .module)
        case "reason": String(localized: "Reason", bundle: .module)
        default: nil
        }
    }

    /// Converts snake_case, kebab-case, and camelCase keys to Title words while
    /// preserving acronyms like `URL` or `API`.
    public static func words(of key: String) -> String {
        let characters = Array(key)
        let isAllCaps = !characters.contains { $0.isLowercase }
        var words: [String] = []
        var current = ""
        for (index, character) in characters.enumerated() {
            if character == "_" || character == "-" || character == "." || character.isWhitespace {
                if !current.isEmpty { words.append(current) }
                current = ""
                continue
            }
            if !current.isEmpty, character.isUppercase {
                let previous = characters[index - 1]
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && next?.isLowercase == true) {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        guard !words.isEmpty else { return key }

        let sentence = words.map { word in
            let isAcronym = !isAllCaps && word.count > 1 && !word.contains { $0.isLowercase }
            return isAcronym ? word : word.lowercased()
        }.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}
