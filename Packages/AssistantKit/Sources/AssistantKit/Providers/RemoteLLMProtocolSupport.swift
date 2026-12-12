//
//  RemoteLLMProtocolSupport.swift
//  AssistantKit
//
//  Clean-room streaming protocol helpers:
//  - Chunk-boundary-safe inline `<think>...</think>` reasoning splitter
//  - Resilient OpenAI streaming `tool_calls` aggregator (handles missing indices,
//    repeated function names, and provider-specific `extraFields`)
//  - OpenAI Responses API `item_id`/`call_id` tool call accumulator
//  - Schema-aware tool call JSON argument sanitizer & default synthesizer
//  - Structured LLM token usage reporting
//

import Foundation

// MARK: - Token Usage Metadata

public nonisolated struct LLMTokenUsage: Equatable, Hashable, Codable, Sendable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let cachedTokens: Int

    public var totalTokens: Int {
        promptTokens + completionTokens
    }

    public init(promptTokens: Int, completionTokens: Int, cachedTokens: Int = 0) {
        self.promptTokens = max(0, promptTokens)
        self.completionTokens = max(0, completionTokens)
        self.cachedTokens = max(0, cachedTokens)
    }
}

// MARK: - Inline Reasoning Stream Splitter (<think>...</think>)

/// Splits inline reasoning delimiters (such as `<think>...</think>`) out of
/// streamed text deltas even when a tag is fragmented across chunk boundaries.
/// Automatically deactivates when structured reasoning fields arrive from the provider.
public nonisolated struct InlineReasoningStreamSplitter: Sendable {
    public struct Output: Equatable, Sendable {
        public var reasoning: String = ""
        public var text: String = ""
    }

    public let startTag: String
    public let endTag: String

    private var insideReasoning = false
    private var pending = ""
    private var bypassed = false

    public init(startTag: String = "<think>", endTag: String = "</think>") {
        self.startTag = startTag
        self.endTag = endTag
    }

    /// Disables inline tag splitting once the provider emits dedicated structured reasoning deltas.
    public mutating func disableForStructuredReasoning() {
        bypassed = true
    }

    public mutating func consume(_ chunk: String) -> Output {
        guard !chunk.isEmpty else { return Output() }
        if bypassed {
            if pending.isEmpty {
                return Output(reasoning: "", text: chunk)
            }
            let combined = pending + chunk
            pending = ""
            return Output(reasoning: "", text: combined)
        }

        pending += chunk
        var out = Output()

        while !pending.isEmpty {
            if insideReasoning {
                if let endRange = pending.range(of: endTag) {
                    let thought = String(pending[..<endRange.lowerBound])
                    if !thought.isEmpty {
                        out.reasoning += thought
                    }
                    pending = String(pending[endRange.upperBound...])
                    insideReasoning = false
                    // Strip leading newlines right after closing tag so prose starts cleanly.
                    while pending.first == "\n" || pending.first == "\r" {
                        pending.removeFirst()
                    }
                } else {
                    let hold = Self.trailingPrefixLength(of: pending, matching: endTag)
                    let emitCount = pending.count - hold
                    if emitCount > 0 {
                        let cut = pending.index(pending.startIndex, offsetBy: emitCount)
                        out.reasoning += String(pending[..<cut])
                        pending = String(pending[cut...])
                    }
                    break
                }
            } else {
                if let startRange = pending.range(of: startTag) {
                    let before = String(pending[..<startRange.lowerBound])
                    if !before.isEmpty {
                        out.text += before
                    }
                    pending = String(pending[startRange.upperBound...])
                    insideReasoning = true
                    while pending.first == "\n" || pending.first == "\r" {
                        pending.removeFirst()
                    }
                } else {
                    let hold = Self.trailingPrefixLength(of: pending, matching: startTag)
                    let emitCount = pending.count - hold
                    if emitCount > 0 {
                        let cut = pending.index(pending.startIndex, offsetBy: emitCount)
                        out.text += String(pending[..<cut])
                        pending = String(pending[cut...])
                    }
                    break
                }
            }
        }

        return out
    }

    public mutating func flush() -> Output {
        guard !pending.isEmpty else { return Output() }
        let leftover = pending
        pending = ""
        if bypassed || !insideReasoning {
            return Output(reasoning: "", text: leftover)
        }
        insideReasoning = false
        return Output(reasoning: leftover, text: "")
    }

    /// Returns the length of the longest suffix of `buffer` that is a proper prefix of `tag`.
    static func trailingPrefixLength(of buffer: String, matching tag: String) -> Int {
        let maxLen = min(buffer.count, max(0, tag.count - 1))
        guard maxLen > 0 else { return 0 }
        for length in stride(from: maxLen, through: 1, by: -1) {
            if buffer.suffix(length) == tag.prefix(length) {
                return length
            }
        }
        return 0
    }
}

// MARK: - OpenAI Streaming Tool Call Aggregator

/// Aggregates streamed OpenAI-compatible `delta.tool_calls` fragments while tolerating
/// provider quirks: omitted `index` (Gemini), repeated full function names (llama.cpp),
/// sequential calls sharing `index: 0`, and non-standard vendor fields (`extra_content`).
public nonisolated struct StreamingToolCallAggregator: Sendable {
    private static let standardKeys: Set<String> = ["index", "id", "type", "function"]

    private struct ActiveSlot {
        var index: Int?
        var id: String?
        var fallbackID: String?
        var name: String = ""
        var arguments: String = ""
        var extraFields: [String: AssistantJSONValue] = [:]

        mutating func resolvedID() -> String {
            if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return id
            }
            if let fallbackID { return fallbackID }
            let created = "call_\(UUID().uuidString.prefix(8))"
            fallbackID = created
            return created
        }
    }

    private var active: ActiveSlot?
    private var completed: [LLMToolCall] = []

    public init() {}

    public mutating func appendDelta(_ rawCall: [String: Any]) {
        let deltaIndex = rawCall["index"] as? Int
        let deltaID = (rawCall["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fn = rawCall["function"] as? [String: Any]
        let deltaName = (fn?["name"] as? String) ?? ""
        let deltaArgs = fn?["arguments"] as? String

        let extraFields = Self.extractExtraFields(from: rawCall)
        guard fn != nil || !extraFields.isEmpty || (deltaID?.isEmpty == false) else { return }

        if let current = active, shouldStartNewSlot(
            current: current,
            deltaIndex: deltaIndex,
            deltaID: deltaID,
            deltaName: deltaName
        ) {
            commitActive()
        }

        var slot = active ?? ActiveSlot(index: deltaIndex)
        if slot.index == nil {
            slot.index = deltaIndex
        }
        if let deltaID, !deltaID.isEmpty, (slot.id ?? "").isEmpty {
            slot.id = deltaID
        }
        for (key, value) in extraFields {
            slot.extraFields[key] = value
        }
        if !deltaName.isEmpty {
            if slot.name.isEmpty || deltaName.hasPrefix(slot.name) {
                // Covers both first arrival and llama.cpp repeating/growing the full name.
                slot.name = deltaName
            } else if slot.name != deltaName {
                slot.name += deltaName
            }
        }
        if let deltaArgs {
            slot.arguments += deltaArgs
        }
        active = slot
    }

    public mutating func finalize(tools: [LLMToolSchema] = []) -> [LLMToolCall] {
        commitActive()
        return completed.map { call in
            let repaired = ToolCallArgumentSanitizer.sanitize(
                arguments: call.argumentsJSON,
                toolName: call.name,
                tools: tools
            )
            return LLMToolCall(
                id: call.id,
                name: call.name,
                argumentsJSON: repaired,
                extraFields: call.extraFields
            )
        }
    }

    private mutating func commitActive() {
        guard var slot = active else { return }
        active = nil
        let trimmedName = slot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let extras: [String: AssistantJSONValue]? = slot.extraFields.isEmpty ? nil : slot.extraFields
        completed.append(
            LLMToolCall(
                id: slot.resolvedID(),
                name: trimmedName,
                argumentsJSON: slot.arguments,
                extraFields: extras
            )
        )
    }

    private func shouldStartNewSlot(
        current: ActiveSlot,
        deltaIndex: Int?,
        deltaID: String?,
        deltaName: String
    ) -> Bool {
        if let currentIdx = current.index, let deltaIndex, currentIdx != deltaIndex {
            return true
        }
        guard !current.name.isEmpty || !current.arguments.isEmpty else { return false }

        if let deltaID, !deltaID.isEmpty, let currentID = current.id, !currentID.isEmpty {
            if deltaID != currentID {
                // Avoid splitting if an unnamed fragment arrives while JSON is still open.
                return !(deltaName.isEmpty && !Self.isCompleteJSONObject(current.arguments))
            }
            return false
        }

        guard !deltaName.isEmpty, !current.name.isEmpty else { return false }
        if Self.isCompleteJSONObject(current.arguments) {
            return true
        }
        return !(deltaName == current.name || deltaName.hasPrefix(current.name) || current.arguments.isEmpty)
    }

    private static func isCompleteJSONObject(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    private static func extractExtraFields(from rawCall: [String: Any]) -> [String: AssistantJSONValue] {
        var extras: [String: AssistantJSONValue] = [:]
        for (key, value) in rawCall where !standardKeys.contains(key) {
            if let converted = AssistantJSONValue.fromFoundationObject(value) {
                extras[key] = converted
            }
        }
        return extras
    }
}

// MARK: - OpenAI Responses API Tool Call Accumulator

/// Accumulates Responses API `function_call` events, unifying `item_id` (e.g. `fc_1`)
/// with `call_id` (e.g. `call_abc`) as events arrive out of order.
public nonisolated struct ResponsesToolCallAccumulator: Sendable {
    private struct Slot {
        var id: String
        var name: String = ""
        var arguments: String = ""
    }

    private var slots: [String: Slot] = [:]
    private var order: [String] = []
    private var aliases: [String: String] = [:]

    public init() {}

    public mutating func update(
        itemID: String?,
        callID: String? = nil,
        name: String? = nil,
        arguments: String? = nil,
        appendArguments: Bool = false
    ) {
        let canonical = resolveCanonicalID(itemID: itemID, callID: callID)
        if let itemID, !itemID.isEmpty { aliases[itemID] = canonical }
        if let callID, !callID.isEmpty { aliases[callID] = canonical }

        var slot = slots[canonical] ?? Slot(id: canonical)
        if let itemID, itemID != canonical, let prior = slots.removeValue(forKey: itemID) {
            if slot.name.isEmpty { slot.name = prior.name }
            if slot.arguments.isEmpty { slot.arguments = prior.arguments }
            order.removeAll { $0 == itemID }
        }
        if let name, !name.isEmpty, !appendArguments || slot.name.isEmpty {
            slot.name = name
        }
        if let arguments {
            if appendArguments {
                slot.arguments += arguments
            } else {
                slot.arguments = arguments
            }
        }
        slots[canonical] = slot
        if !order.contains(canonical) {
            order.append(canonical)
        }
    }

    public func finalize(tools: [LLMToolSchema] = []) -> [LLMToolCall] {
        order.compactMap { key in
            guard let slot = slots[key], !slot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let repaired = ToolCallArgumentSanitizer.sanitize(
                arguments: slot.arguments,
                toolName: slot.name,
                tools: tools
            )
            return LLMToolCall(id: slot.id, name: slot.name, argumentsJSON: repaired)
        }
    }

    private func resolveCanonicalID(itemID: String?, callID: String?) -> String {
        if let callID, !callID.isEmpty {
            return aliases[callID] ?? callID
        }
        if let itemID, !itemID.isEmpty {
            return aliases[itemID] ?? itemID
        }
        return "call_\(UUID().uuidString.prefix(8))"
    }
}

// MARK: - Tool Call Argument Sanitizer & Default Synthesizer

/// Repairs lightly malformed JSON tool arguments (code fences, trailing commas, unclosed braces)
/// and synthesizes schema-compliant default JSON objects when a model emits empty arguments.
public nonisolated enum ToolCallArgumentSanitizer {
    public static func sanitize(
        arguments raw: String?,
        toolName: String,
        tools: [LLMToolSchema]
    ) -> String {
        var candidate = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip accidental Markdown code fences around JSON tool payloads.
        if candidate.hasPrefix("```") {
            let lines = candidate.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let inner = lines.dropFirst().drop(while: { _ in false })
                let trimmedLines = inner.last?.trimmingCharacters(in: .whitespaces) == "```"
                    ? Array(inner.dropLast())
                    : Array(inner)
                candidate = trimmedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if candidate.isEmpty {
            return synthesizeDefaultJSON(forToolNamed: toolName, tools: tools)
        }

        if isValidJSONObject(candidate) {
            return candidate
        }

        // Attempt lightweight structural repair (trailing commas / unclosed braces).
        if let repaired = repairSimpleJSON(candidate), isValidJSONObject(repaired) {
            return repaired
        }

        return candidate
    }

    private static func isValidJSONObject(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              parsed is [String: Any]
        else { return false }
        return true
    }

    private static func repairSimpleJSON(_ raw: String) -> String? {
        var text = raw.replacingOccurrences(
            of: #",\s*([}\]])"#,
            with: "$1",
            options: .regularExpression
        )
        var openBraces = 0
        var openBrackets = 0
        var inString = false
        var escaped = false

        for ch in text {
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inString {
                escaped = true
                continue
            }
            if ch == "\"" {
                inString.toggle()
                continue
            }
            guard !inString else { continue }
            switch ch {
            case "{": openBraces += 1
            case "}": openBraces = max(0, openBraces - 1)
            case "[": openBrackets += 1
            case "]": openBrackets = max(0, openBrackets - 1)
            default: break
            }
        }

        if inString { text.append("\"") }
        if openBrackets > 0 { text.append(String(repeating: "]", count: openBrackets)) }
        if openBraces > 0 { text.append(String(repeating: "}", count: openBraces)) }
        return text
    }

    private static func synthesizeDefaultJSON(forToolNamed name: String, tools: [LLMToolSchema]) -> String {
        guard let tool = tools.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            return "{}"
        }
        let synthesized = synthesizeObject(from: tool.inputSchemaJSONValue()) ?? [:]
        guard let data = try? JSONEncoder().encode(AssistantJSONValue.object(synthesized)),
              let encoded = String(data: data, encoding: .utf8)
        else { return "{}" }
        return encoded
    }

    private static func synthesizeObject(from schema: AssistantJSONValue) -> [String: AssistantJSONValue]? {
        guard case let .object(dict) = schema else { return nil }
        if case let .object(properties)? = dict["properties"] {
            let required = dict["required"]?.strings ?? []
            var result: [String: AssistantJSONValue] = [:]
            for key in required {
                if let propSchema = properties[key] {
                    result[key] = defaultValue(for: propSchema)
                }
            }
            return result
        }
        if primaryType(in: dict) == "object" {
            return [:]
        }
        if let branch = firstCompositeBranch(in: dict) {
            return synthesizeObject(from: branch)
        }
        return nil
    }

    private static func defaultValue(for schema: AssistantJSONValue) -> AssistantJSONValue {
        guard case let .object(dict) = schema else { return .string("") }
        if let constant = dict["const"] { return constant }
        if let firstEnum = dict["enum"]?.array?.first { return firstEnum }
        switch primaryType(in: dict) {
        case "boolean": return .bool(false)
        case "integer", "number": return .number(0)
        case "array": return .array([])
        case "object": return .object(synthesizeObject(from: schema) ?? [:])
        case "null": return .null
        default:
            if let branch = firstCompositeBranch(in: dict) {
                return defaultValue(for: branch)
            }
            return .string("")
        }
    }

    private static func primaryType(in dict: [String: AssistantJSONValue]) -> String? {
        if let single = dict["type"]?.string { return single }
        return dict["type"]?.array?.compactMap(\.string).first(where: { $0 != "null" })
    }

    private static func firstCompositeBranch(in dict: [String: AssistantJSONValue]) -> AssistantJSONValue? {
        for key in ["oneOf", "anyOf", "allOf"] {
            if let first = dict[key]?.array?.first {
                return first
            }
        }
        return nil
    }
}

// MARK: - JSONValue <-> Foundation Conversion Helpers

public extension AssistantJSONValue {
    /// Converts a loosely-typed Foundation JSON object into `AssistantJSONValue`.
    static func fromFoundationObject(_ raw: Any) -> AssistantJSONValue? {
        switch raw {
        case is NSNull:
            return .null
        case let value as String:
            return .string(value)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        case let array as [Any]:
            return .array(array.compactMap(fromFoundationObject))
        case let dict as [String: Any]:
            var converted: [String: AssistantJSONValue] = [:]
            for (k, v) in dict {
                if let item = fromFoundationObject(v) {
                    converted[k] = item
                }
            }
            return .object(converted)
        default:
            return nil
        }
    }

    /// Converts `AssistantJSONValue` into a Foundation object suitable for `JSONSerialization`.
    func toFoundationObject() -> Any {
        switch self {
        case .null:
            return NSNull()
        case let .bool(v):
            return v
        case let .number(v):
            if v.rounded() == v, abs(v) < 1e15 {
                return Int64(v)
            }
            return v
        case let .string(v):
            return v
        case let .array(items):
            return items.map { $0.toFoundationObject() }
        case let .object(dict):
            var result: [String: Any] = [:]
            for (k, v) in dict {
                result[k] = v.toFoundationObject()
            }
            return result
        }
    }
}
