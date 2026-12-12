//
//  AssistantMessage.swift
//  AssistantKit
//
//  Persistent chat message & tool execution records with tool `reason`,
//  execution lifecycle, `thinkingDuration`, attachments, and grouped parallel
//  tool call turns.
//

import Foundation

// MARK: - Tool Call Wire Model

public nonisolated struct LLMToolCall: Equatable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let argumentsJSON: String
    /// Optional provider-specific extension fields received on the tool call
    /// (for example Gemini's `extra_content.google.thought_signature`) that must be echoed back.
    public let extraFields: [String: AssistantJSONValue]?

    public init(
        id: String,
        name: String,
        argumentsJSON: String,
        extraFields: [String: AssistantJSONValue]? = nil
    ) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
        self.extraFields = (extraFields?.isEmpty == true) ? nil : extraFields
    }

    public func decodedJSONValue() -> AssistantJSONValue {
        guard let data = argumentsJSON.data(using: .utf8),
              let value = try? JSONDecoder().decode(AssistantJSONValue.self, from: data)
        else {
            return [:]
        }
        return value
    }

    public func decodedDictionary() -> [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return [:]
        }
        return dict
    }
}

// MARK: - Tool Execution Status & Record

public nonisolated enum AssistantToolExecutionStatus: String, Codable, Equatable, Hashable, Sendable {
    case running
    case succeeded
    case failed
    case denied
    case cancelled
}

public nonisolated struct AssistantToolExecution: Codable, Equatable, Hashable, Sendable {
    public let callID: String
    public let toolName: String
    public let argumentsJSON: String
    /// Raw arguments including the model's `reason` for Trace/Replay display.
    public var rawArgumentsJSON: String?
    /// Model-supplied human-readable reason, shown in banners & Trace.
    public var reason: String?
    public var output: String
    public var isError: Bool
    public var status: AssistantToolExecutionStatus
    /// Optional target badges (e.g. file paths, host names, or entity names).
    public var targets: [String]
    public var durationMs: Int
    /// Groups parallel calls emitted in the same assistant turn so replay keeps them together.
    public var turnGroupID: UUID?
    /// Provider-specific extension fields preserved for multi-round tool replay.
    public var extraFields: [String: AssistantJSONValue]?

    public init(
        callID: String,
        toolName: String,
        argumentsJSON: String,
        rawArgumentsJSON: String? = nil,
        reason: String? = nil,
        output: String = "",
        isError: Bool = false,
        status: AssistantToolExecutionStatus? = nil,
        targets: [String] = [],
        durationMs: Int = 0,
        turnGroupID: UUID? = nil,
        extraFields: [String: AssistantJSONValue]? = nil
    ) {
        self.callID = callID
        self.toolName = toolName
        self.argumentsJSON = argumentsJSON
        self.rawArgumentsJSON = rawArgumentsJSON
        self.reason = reason
        self.output = output
        self.isError = isError
        self.status = status ?? (isError ? .failed : .succeeded)
        self.targets = targets
        self.durationMs = durationMs
        self.turnGroupID = turnGroupID
        self.extraFields = (extraFields?.isEmpty == true) ? nil : extraFields
    }

    private enum CodingKeys: String, CodingKey {
        case callID, toolName, argumentsJSON, rawArgumentsJSON, reason
        case output, isError, status, targets, targetHosts, durationMs, turnGroupID, extraFields
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        callID = try c.decode(String.self, forKey: .callID)
        toolName = try c.decode(String.self, forKey: .toolName)
        argumentsJSON = try c.decode(String.self, forKey: .argumentsJSON)
        rawArgumentsJSON = try c.decodeIfPresent(String.self, forKey: .rawArgumentsJSON)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? ""
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        status = try c.decodeIfPresent(AssistantToolExecutionStatus.self, forKey: .status)
            ?? (isError ? .failed : .succeeded)
        let decodedTargets = try c.decodeIfPresent([String].self, forKey: .targets)
        let legacyTargets = try c.decodeIfPresent([String].self, forKey: .targetHosts)
        targets = decodedTargets ?? legacyTargets ?? []
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs) ?? 0
        turnGroupID = try c.decodeIfPresent(UUID.self, forKey: .turnGroupID)
        let decodedExtras = try c.decodeIfPresent([String: AssistantJSONValue].self, forKey: .extraFields)
        extraFields = (decodedExtras?.isEmpty == true) ? nil : decodedExtras
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(callID, forKey: .callID)
        try c.encode(toolName, forKey: .toolName)
        try c.encode(argumentsJSON, forKey: .argumentsJSON)
        try c.encodeIfPresent(rawArgumentsJSON, forKey: .rawArgumentsJSON)
        try c.encodeIfPresent(reason, forKey: .reason)
        try c.encode(output, forKey: .output)
        try c.encode(isError, forKey: .isError)
        try c.encode(status, forKey: .status)
        try c.encode(targets, forKey: .targets)
        try c.encode(durationMs, forKey: .durationMs)
        try c.encodeIfPresent(turnGroupID, forKey: .turnGroupID)
        try c.encodeIfPresent(extraFields, forKey: .extraFields)
    }

    public var isRunning: Bool {
        status == .running
    }

    /// Best arguments string for Trace inspection (prefers raw JSON carrying `reason`).
    public var displayArgumentsJSON: String {
        if let raw = rawArgumentsJSON, !raw.isEmpty { return raw }
        return argumentsJSON
    }
}

// MARK: - Reply Version Snapshot

/// Archived snapshot of a previous assistant reply preserved across regeneration/retries.
public nonisolated struct AssistantReplyVersion: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let maxCount = 10
    public static let maxEncodedBytes = 256 * 1024

    public let id: UUID
    public let text: String
    public let reasoning: String
    public let thinkingDuration: TimeInterval
    public let thinkingSignature: String?
    public let modelLabel: String?
    public let tokenUsage: LLMTokenUsage?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        text: String,
        reasoning: String = "",
        thinkingDuration: TimeInterval = 0,
        thinkingSignature: String? = nil,
        modelLabel: String? = nil,
        tokenUsage: LLMTokenUsage? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.reasoning = reasoning
        self.thinkingDuration = thinkingDuration
        self.thinkingSignature = thinkingSignature
        self.modelLabel = modelLabel
        self.tokenUsage = tokenUsage
        self.createdAt = createdAt
    }

    /// Trims history to `maxCount` entries and `maxEncodedBytes` total serialized size.
    public static func normalized(
        _ versions: [AssistantReplyVersion],
        maxCount: Int = Self.maxCount,
        maxEncodedBytes: Int = Self.maxEncodedBytes
    ) -> [AssistantReplyVersion] {
        guard maxCount > 0, maxEncodedBytes > 0 else { return [] }
        var kept = Array(
            versions
                .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .prefix(maxCount)
        )
        while kept.count > 1, encodedByteCount(of: kept) > maxEncodedBytes {
            kept.removeLast()
        }
        if kept.count == 1, encodedByteCount(of: kept) > maxEncodedBytes {
            kept[0] = trimmedToFit(kept[0], limit: maxEncodedBytes)
        }
        return kept
    }

    public static func encodedByteCount(of versions: [AssistantReplyVersion]) -> Int {
        (try? JSONEncoder().encode(versions).count) ?? Int.max
    }

    private static func trimmedToFit(_ version: AssistantReplyVersion, limit: Int) -> AssistantReplyVersion {
        func make(text: String) -> AssistantReplyVersion {
            AssistantReplyVersion(
                id: version.id,
                text: text,
                reasoning: "",
                thinkingDuration: version.thinkingDuration,
                thinkingSignature: nil,
                modelLabel: version.modelLabel,
                tokenUsage: version.tokenUsage,
                createdAt: version.createdAt
            )
        }
        let noReasoning = make(text: version.text)
        if encodedByteCount(of: [noReasoning]) <= limit {
            return noReasoning
        }
        let chars = Array(version.text)
        var low = 0
        var high = chars.count
        var best = ""
        while low <= high {
            let mid = (low + high) / 2
            let candidate = String(chars[..<mid])
            if encodedByteCount(of: [make(text: candidate)]) <= limit {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return make(text: best)
    }
}

// MARK: - Persistent Chat Message (Single Source of Truth)

public nonisolated struct AssistantChatMessage: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Role: String, Codable, Equatable, Hashable, Sendable {
        case user
        case assistant
        case toolCall
        case notice
        case error
    }

    public let id: UUID
    public let role: Role
    public var text: String
    public var reasoning: String
    /// Whole/fractional seconds spent thinking in this assistant turn (for ActivitySummary).
    public var thinkingDuration: TimeInterval
    /// Optional cryptographic signature emitted by providers such as Anthropic Extended Thinking.
    public var thinkingSignature: String?
    /// True when `text` is only an internal replay placeholder (e.g. interrupted reasoning)
    /// and should stay folded into ActivitySummary rather than rendering an AI prose row.
    public var isPlaceholderText: Bool
    /// Groups an intermediate assistant thought/reply with the parallel tool calls it emitted.
    public var turnGroupID: UUID?
    public var toolExecution: AssistantToolExecution?
    public var attachments: [AssistantAttachment]
    public var timestamp: Date
    /// Per-turn timestamp injected into the wire user message (`<context>`) rather than
    /// the system prompt, preserving prefix stability for provider Prompt Caching.
    public var promptTimestamp: String?
    public var modelLabel: String?
    /// Optional provider-reported token usage (prompt, completion, cached) for this assistant reply.
    public var tokenUsage: LLMTokenUsage?
    /// Prior versions of this assistant reply captured before regeneration or retry.
    public var previousVersions: [AssistantReplyVersion]

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        reasoning: String = "",
        thinkingDuration: TimeInterval = 0,
        thinkingSignature: String? = nil,
        isPlaceholderText: Bool = false,
        turnGroupID: UUID? = nil,
        toolExecution: AssistantToolExecution? = nil,
        attachments: [AssistantAttachment] = [],
        timestamp: Date = Date(),
        promptTimestamp: String? = nil,
        modelLabel: String? = nil,
        tokenUsage: LLMTokenUsage? = nil,
        previousVersions: [AssistantReplyVersion] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.thinkingDuration = thinkingDuration
        self.thinkingSignature = thinkingSignature
        self.isPlaceholderText = isPlaceholderText
        self.turnGroupID = turnGroupID
        self.toolExecution = toolExecution
        self.attachments = attachments
        self.timestamp = timestamp
        self.promptTimestamp = promptTimestamp
        self.modelLabel = modelLabel
        self.tokenUsage = tokenUsage
        self.previousVersions = previousVersions
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, text, reasoning, thinkingDuration, thinkingSignature, isPlaceholderText
        case turnGroupID, toolExecution, attachments, timestamp, promptTimestamp, modelLabel, tokenUsage, previousVersions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        role = try c.decode(Role.self, forKey: .role)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning) ?? ""
        thinkingDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .thinkingDuration) ?? 0
        thinkingSignature = try c.decodeIfPresent(String.self, forKey: .thinkingSignature)
        isPlaceholderText = try c.decodeIfPresent(Bool.self, forKey: .isPlaceholderText) ?? false
        turnGroupID = try c.decodeIfPresent(UUID.self, forKey: .turnGroupID)
        toolExecution = try c.decodeIfPresent(AssistantToolExecution.self, forKey: .toolExecution)
        attachments = try c.decodeIfPresent([AssistantAttachment].self, forKey: .attachments) ?? []
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        promptTimestamp = try c.decodeIfPresent(String.self, forKey: .promptTimestamp)
        modelLabel = try c.decodeIfPresent(String.self, forKey: .modelLabel)
        tokenUsage = try c.decodeIfPresent(LLMTokenUsage.self, forKey: .tokenUsage)
        previousVersions = try c.decodeIfPresent([AssistantReplyVersion].self, forKey: .previousVersions) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encode(text, forKey: .text)
        try c.encode(reasoning, forKey: .reasoning)
        try c.encode(thinkingDuration, forKey: .thinkingDuration)
        try c.encodeIfPresent(thinkingSignature, forKey: .thinkingSignature)
        try c.encode(isPlaceholderText, forKey: .isPlaceholderText)
        try c.encodeIfPresent(turnGroupID, forKey: .turnGroupID)
        try c.encodeIfPresent(toolExecution, forKey: .toolExecution)
        try c.encode(attachments, forKey: .attachments)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encodeIfPresent(promptTimestamp, forKey: .promptTimestamp)
        try c.encodeIfPresent(modelLabel, forKey: .modelLabel)
        try c.encodeIfPresent(tokenUsage, forKey: .tokenUsage)
        if !previousVersions.isEmpty {
            try c.encode(previousVersions, forKey: .previousVersions)
        }
    }

    public var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var trimmedReasoning: String {
        reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the message carries visible content worth rendering in the transcript.
    public var hasVisibleContent: Bool {
        switch role {
        case .user:
            !trimmedText.isEmpty || !attachments.isEmpty
        case .notice, .error:
            !trimmedText.isEmpty
        case .assistant:
            (!trimmedText.isEmpty && !isPlaceholderText) || !trimmedReasoning.isEmpty || !attachments.isEmpty
        case .toolCall:
            toolExecution != nil
        }
    }
}
