//
//  MessageNormalizer.swift
//  AssistantKit
//
//  Message normalization, single-source-of-truth request reconstruction,
//  and atomic token-budget pruning.
//

import Foundation

public nonisolated enum ConversationContextBuilder {
    public struct PreparedContext: Sendable {
        public let systemPrompt: String
        public let turns: [LLMConversationTurn]
        public let didPrune: Bool
        public let didCompact: Bool
        public let estimatedTokens: Int
        public let tokenBudget: Int
    }

    /// Keeps both the head (headers/context) and tail (error lines/status)
    /// when clipping long tool outputs or logs.
    public static func clipPreservingHeadAndTail(_ text: String, maxChars: Int, headRatio: Double = 0.4) -> String {
        guard maxChars > 40, text.count > maxChars else {
            return text.count > maxChars ? String(text.prefix(maxChars)) : text
        }
        let omittedEstimate = 44
        let budget = max(20, maxChars - omittedEstimate)
        let clampedRatio = min(0.8, max(0.2, headRatio))
        let headCount = max(10, Int(Double(budget) * clampedRatio))
        let tailCount = max(10, budget - headCount)
        let omitted = max(0, text.count - headCount - tailCount)
        let head = String(text.prefix(headCount))
        let tail = String(text.suffix(tailCount))
        return "\(head)\n… [omitted \(omitted) chars from middle] …\n\(tail)"
    }

    public static let contextSectionOpening = "<context>"
    public static let contextSectionClosing = "</context>"

    /// Formats a user message with a per-turn `<context>` timestamp block so volatile
    /// timestamps stay out of the system prompt and never invalidate Prompt Caching.
    public static func formatUserMessage(_ text: String, promptTimestamp: String?) -> String {
        guard let ts = promptTimestamp?.trimmingCharacters(in: .whitespacesAndNewlines), !ts.isEmpty else {
            return text
        }
        return "\(contextSectionOpening)\nCurrent Time: \(ts)\n\(contextSectionClosing)\n\n\(text)"
    }

    /// Removes a leading `<context>...</context>` block injected by `formatUserMessage`.
    public static func strippingContextSection(from text: String) -> String {
        let closing = contextSectionClosing + "\n\n"
        guard text.hasPrefix(contextSectionOpening), let end = text.range(of: closing) else {
            return text
        }
        return String(text[end.upperBound...])
    }

    public static func build(
        messages: [AssistantChatMessage],
        baseSystemPrompt: String,
        tools: [LLMToolSchema],
        tokenBudget: Int,
        compactedSummary: String? = nil,
        compactedUpToMessageID: UUID? = nil,
        includeUserMessageTimestamps: Bool = true
    ) -> PreparedContext {
        let effectiveBudget = max(4_000, tokenBudget)

        var activeMessages = messages
        var effectiveSystemPrompt = baseSystemPrompt
        var didCompact = false

        if let summary = compactedSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty,
           let boundaryID = compactedUpToMessageID,
           let boundaryIndex = messages.firstIndex(where: { $0.id == boundaryID })
        {
            let afterIndex = messages.index(after: boundaryIndex)
            if afterIndex < messages.endIndex {
                activeMessages = Array(messages[afterIndex...])
                effectiveSystemPrompt += "\n\n[Compacted earlier conversation summary]\n\(summary)"
                didCompact = true
            }
        }

        let recentWindow = 24
        let recentCutoff = max(0, activeMessages.count - recentWindow)
        let toolsTokens = tools.reduce(0) { acc, tool in
            acc + estimateTokens(tool.name) + estimateTokens(tool.description) + (tool.inputSchemaJSON.count / 4)
        }

        func systemTokens(for prompt: String) -> Int {
            estimateTokens(prompt)
        }

        func totalTokens(system: String, turns: [LLMConversationTurn]) -> Int {
            systemTokens(for: system) + toolsTokens + turns.reduce(0) { $0 + estimateTurnTokens($1) }
        }

        let tier0RecentCap = min(64_000, max(28_000, effectiveBudget / 4))
        let tiers: [(recentCap: Int, olderCap: Int)] = [
            (tier0RecentCap, 10_000),
            (24_000, 3_000),
            (12_000, 1_500),
            (6_000, 800),
        ]

        var normalizedTurns: [LLMConversationTurn] = []
        var currentTotal = 0

        for tier in tiers {
            let raw = buildGroupedTurns(
                from: activeMessages,
                recentCutoff: recentCutoff,
                recentToolCap: tier.recentCap,
                olderToolCap: tier.olderCap,
                includeUserMessageTimestamps: includeUserMessageTimestamps
            )
            let normalized = normalizeTurns(raw)
            let total = totalTokens(system: effectiveSystemPrompt, turns: normalized)
            normalizedTurns = normalized
            currentTotal = total
            if total <= effectiveBudget {
                return PreparedContext(
                    systemPrompt: effectiveSystemPrompt,
                    turns: normalized,
                    didPrune: false,
                    didCompact: didCompact,
                    estimatedTokens: total,
                    tokenBudget: effectiveBudget
                )
            }
        }

        guard normalizedTurns.count > 1 else {
            return PreparedContext(
                systemPrompt: effectiveSystemPrompt,
                turns: normalizedTurns,
                didPrune: false,
                didCompact: didCompact,
                estimatedTokens: currentTotal,
                tokenBudget: effectiveBudget
            )
        }

        let upperBound = normalizedTurns.count - 1
        var evictEnd = 0
        var current = currentTotal

        while evictEnd < upperBound, current > effectiveBudget {
            current -= estimateTurnTokens(normalizedTurns[evictEnd])
            evictEnd += 1
        }

        // Atomic pairing: never leave an orphaned .toolResult after an evicted .assistant(toolCalls:).
        while evictEnd < upperBound {
            if case .toolResult = normalizedTurns[evictEnd] {
                current -= estimateTurnTokens(normalizedTurns[evictEnd])
                evictEnd += 1
            } else {
                break
            }
        }

        guard evictEnd > 0 else {
            return PreparedContext(
                systemPrompt: effectiveSystemPrompt,
                turns: normalizedTurns,
                didPrune: false,
                didCompact: didCompact,
                estimatedTokens: currentTotal,
                tokenBudget: effectiveBudget
            )
        }

        let evicted = Array(normalizedTurns[..<evictEnd])
        let remaining = Array(normalizedTurns[evictEnd...])
        let summaryBudget = max(400, effectiveBudget / 5)
        var summaryLines: [String] = []
        var summaryTokens = 0

        for turn in evicted {
            let line: String
            switch turn {
            case let .user(text, _, _):
                line = "user: \(condensedPreview(strippingContextSection(from: text), limit: 240))"
            case let .assistant(text, _, calls, _):
                if !text.isEmpty {
                    line = "assistant: \(condensedPreview(text, limit: 260))"
                } else if !calls.isEmpty {
                    line = "tool_calls: \(calls.map(\.name).joined(separator: ", "))"
                } else {
                    continue
                }
            case let .toolResult(_, name, content):
                line = "tool(\(name)): \(condensedPreview(content, limit: 200))"
            }
            let cost = estimateTokens(line)
            guard summaryTokens + cost <= summaryBudget else { break }
            summaryLines.append(line)
            summaryTokens += cost
        }

        var updatedSystemPrompt = effectiveSystemPrompt
        if !summaryLines.isEmpty {
            let digest = """
            [Earlier conversation turns condensed due to context limit]
            \(summaryLines.joined(separator: "\n"))
            """
            if current + estimateTokens(digest) <= effectiveBudget {
                updatedSystemPrompt += "\n\n" + digest
                current += estimateTokens(digest)
            }
        }

        return PreparedContext(
            systemPrompt: updatedSystemPrompt,
            turns: remaining,
            didPrune: true,
            didCompact: didCompact,
            estimatedTokens: current,
            tokenBudget: effectiveBudget
        )
    }

    static func buildGroupedTurns(
        from messages: [AssistantChatMessage],
        recentCutoff: Int,
        recentToolCap: Int = 28_000,
        olderToolCap: Int = 10_000,
        includeUserMessageTimestamps: Bool = true
    ) -> [LLMConversationTurn] {
        var turns: [LLMConversationTurn] = []
        var index = 0

        while index < messages.count {
            let msg = messages[index]
            switch msg.role {
            case .user:
                var textParts: [String] = []
                var images: [LLMImageAttachment] = []
                var audio: [LLMAudioAttachment] = []
                for attachment in msg.attachments {
                    switch attachment.kind {
                    case .contextSnapshot, .textFile:
                        let block = attachment.formattedPromptBlock()
                        if !block.isEmpty { textParts.append(block) }
                    case .image:
                        if let data = attachment.imageData {
                            images.append(LLMImageAttachment(data: data, mimeType: attachment.mimeType ?? "image/png"))
                        }
                    case .audio:
                        if let data = attachment.audioData {
                            let format = attachment.audioFormat
                                ?? attachment.mimeType.map(AssistantAudioProcessor.formatToken(fromMIMEType:))
                                ?? "wav"
                            audio.append(LLMAudioAttachment(data: data, format: format, mimeType: attachment.mimeType))
                        }
                        let block = attachment.formattedPromptBlock()
                        if !block.isEmpty { textParts.append(block) }
                    }
                }
                let trimmed = msg.trimmedText
                if !trimmed.isEmpty {
                    textParts.insert(trimmed, at: 0)
                }
                let rawCombined = textParts.joined(separator: "\n\n")
                let combinedText = includeUserMessageTimestamps
                    ? formatUserMessage(rawCombined, promptTimestamp: msg.promptTimestamp)
                    : rawCombined
                if !combinedText.isEmpty || !images.isEmpty || !audio.isEmpty {
                    turns.append(.user(text: combinedText, images: images, audio: audio))
                }
                index += 1

            case .assistant:
                let prose = msg.isPlaceholderText ? "" : msg.trimmedText
                let reasoning = msg.trimmedReasoning

                if let groupID = msg.turnGroupID {
                    var groupedCalls: [LLMToolCall] = []
                    var groupedResults: [(id: String, name: String, content: String)] = []
                    var toolImages: [LLMImageAttachment] = []
                    var toolAudio: [LLMAudioAttachment] = []
                    var cursor = index + 1
                    while cursor < messages.count,
                          messages[cursor].role == .toolCall,
                          let exec = messages[cursor].toolExecution,
                          exec.turnGroupID == groupID
                    {
                        let argsJSON = exec.displayArgumentsJSON.isEmpty ? "{}" : exec.displayArgumentsJSON
                        groupedCalls.append(
                            LLMToolCall(
                                id: exec.callID,
                                name: exec.toolName,
                                argumentsJSON: argsJSON,
                                extraFields: exec.extraFields
                            )
                        )
                        let cap = cursor >= recentCutoff ? recentToolCap : olderToolCap
                        groupedResults.append((exec.callID, exec.toolName, formattedToolOutput(exec, maxChars: cap)))
                        collectMultimodalAttachments(from: messages[cursor].attachments, images: &toolImages, audio: &toolAudio)
                        cursor += 1
                    }
                    if !groupedCalls.isEmpty {
                        turns.append(
                            .assistant(
                                text: prose,
                                reasoning: reasoning,
                                toolCalls: groupedCalls,
                                thinkingSignature: msg.thinkingSignature
                            )
                        )
                        for res in groupedResults {
                            turns.append(.toolResult(toolCallId: res.id, name: res.name, content: res.content))
                        }
                        if !toolImages.isEmpty || !toolAudio.isEmpty {
                            turns.append(.user(text: "[Attachments returned by tool]", images: toolImages, audio: toolAudio))
                        }
                        index = cursor
                        continue
                    }
                }

                if !prose.isEmpty {
                    turns.append(.assistant(text: prose, reasoning: reasoning, toolCalls: [], thinkingSignature: msg.thinkingSignature))
                } else if !reasoning.isEmpty {
                    turns.append(.assistant(text: ".", reasoning: reasoning, toolCalls: [], thinkingSignature: msg.thinkingSignature))
                }
                index += 1

            case .toolCall:
                guard let exec = msg.toolExecution else {
                    index += 1
                    continue
                }
                if let groupID = exec.turnGroupID {
                    var groupedCalls: [LLMToolCall] = []
                    var groupedResults: [(id: String, name: String, content: String)] = []
                    var toolImages: [LLMImageAttachment] = []
                    var toolAudio: [LLMAudioAttachment] = []
                    var cursor = index
                    while cursor < messages.count,
                          messages[cursor].role == .toolCall,
                          let nextExec = messages[cursor].toolExecution,
                          nextExec.turnGroupID == groupID
                    {
                        let argsJSON = nextExec.displayArgumentsJSON.isEmpty ? "{}" : nextExec.displayArgumentsJSON
                        groupedCalls.append(
                            LLMToolCall(
                                id: nextExec.callID,
                                name: nextExec.toolName,
                                argumentsJSON: argsJSON,
                                extraFields: nextExec.extraFields
                            )
                        )
                        let cap = cursor >= recentCutoff ? recentToolCap : olderToolCap
                        groupedResults.append((nextExec.callID, nextExec.toolName, formattedToolOutput(nextExec, maxChars: cap)))
                        collectMultimodalAttachments(from: messages[cursor].attachments, images: &toolImages, audio: &toolAudio)
                        cursor += 1
                    }
                    turns.append(.assistant(text: "", reasoning: "", toolCalls: groupedCalls))
                    for res in groupedResults {
                        turns.append(.toolResult(toolCallId: res.id, name: res.name, content: res.content))
                    }
                    if !toolImages.isEmpty || !toolAudio.isEmpty {
                        turns.append(.user(text: "[Attachments returned by tool]", images: toolImages, audio: toolAudio))
                    }
                    index = cursor
                    continue
                }

                let call = LLMToolCall(
                    id: exec.callID,
                    name: exec.toolName,
                    argumentsJSON: exec.displayArgumentsJSON.isEmpty ? "{}" : exec.displayArgumentsJSON,
                    extraFields: exec.extraFields
                )
                turns.append(.assistant(text: "", reasoning: "", toolCalls: [call]))
                let cap = index >= recentCutoff ? recentToolCap : olderToolCap
                turns.append(.toolResult(
                    toolCallId: exec.callID,
                    name: exec.toolName,
                    content: formattedToolOutput(exec, maxChars: cap)
                ))
                var singleImages: [LLMImageAttachment] = []
                var singleAudio: [LLMAudioAttachment] = []
                collectMultimodalAttachments(from: msg.attachments, images: &singleImages, audio: &singleAudio)
                if !singleImages.isEmpty || !singleAudio.isEmpty {
                    turns.append(.user(text: "[Attachments returned by tool]", images: singleImages, audio: singleAudio))
                }
                index += 1

            case .notice, .error:
                index += 1
            }
        }

        return turns
    }

    /// Normalizes turns so strict Anthropic & OpenAI role alternations always pass.
    public static func normalizeTurns(_ turns: [LLMConversationTurn]) -> [LLMConversationTurn] {
        var result: [LLMConversationTurn] = []
        var i = 0

        while i < turns.count {
            let turn = turns[i]
            switch turn {
            case let .user(text, images, audio):
                if case let .user(prevText, prevImages, prevAudio) = result.last {
                    let mergedText = [prevText, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    result[result.count - 1] = .user(
                        text: mergedText,
                        images: prevImages + images,
                        audio: prevAudio + audio
                    )
                } else {
                    result.append(turn)
                }
                i += 1

            case let .assistant(_, _, calls, _) where !calls.isEmpty:
                result.append(turn)
                i += 1
                var supplied: [String: LLMConversationTurn] = [:]
                while i < turns.count, case let .toolResult(cid, _, _) = turns[i] {
                    supplied[cid] = turns[i]
                    i += 1
                }
                for call in calls {
                    if let existing = supplied[call.id] {
                        result.append(existing)
                    } else {
                        result.append(.toolResult(toolCallId: call.id, name: call.name, content: "."))
                    }
                }

            case .assistant:
                result.append(turn)
                i += 1

            case .toolResult:
                i += 1
            }
        }

        return result
    }

    private static func collectMultimodalAttachments(
        from attachments: [AssistantAttachment],
        images: inout [LLMImageAttachment],
        audio: inout [LLMAudioAttachment]
    ) {
        for att in attachments {
            switch att.kind {
            case .image:
                if let data = att.imageData, !data.isEmpty {
                    images.append(LLMImageAttachment(data: data, mimeType: att.mimeType ?? "image/png"))
                }
            case .audio:
                if let data = att.audioData, !data.isEmpty {
                    let format = att.audioFormat
                        ?? att.mimeType.map(AssistantAudioProcessor.formatToken(fromMIMEType:))
                        ?? "wav"
                    audio.append(LLMAudioAttachment(data: data, format: format, mimeType: att.mimeType))
                }
            case .contextSnapshot, .textFile:
                break
            }
        }
    }

    private static func formattedToolOutput(_ exec: AssistantToolExecution, maxChars: Int) -> String {
        let cap = max(200, maxChars)
        let raw = exec.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            switch exec.status {
            case .denied:
                return "The user denied this call. Do not retry it unless asked."
            case .cancelled:
                return "Cancelled by user."
            case .failed:
                return "Tool failed with no output."
            case .running, .succeeded:
                return "Tool completed with no output."
            }
        }
        if raw.count > cap {
            return clipPreservingHeadAndTail(raw, maxChars: cap)
        }
        return raw
    }

    /// Compact conversation history digest for on-device Apple Intelligence (4096-token window).
    public static func buildOnDeviceHistoryDigest(from messages: [AssistantChatMessage], maxChars: Int = 2_400) -> String {
        let relevant = messages.filter {
            switch $0.role {
            case .user, .assistant:
                return !$0.trimmedText.isEmpty && !$0.isPlaceholderText
            case .toolCall:
                return $0.toolExecution != nil
            case .notice, .error:
                return false
            }
        }.suffix(12)
        guard !relevant.isEmpty else { return "" }
        var lines: [String] = []
        var used = 0
        for msg in relevant.reversed() {
            let entry: String
            switch msg.role {
            case .user:
                let text = msg.trimmedText.replacingOccurrences(of: "\n", with: " ")
                let clipped = text.count > 360 ? String(text.prefix(360)) + "…" : text
                entry = "User: \(clipped)"
            case .assistant:
                let text = msg.trimmedText.replacingOccurrences(of: "\n", with: " ")
                let clipped = text.count > 360 ? String(text.prefix(360)) + "…" : text
                entry = "Assistant: \(clipped)"
            case .toolCall:
                guard let exec = msg.toolExecution else { continue }
                let targets = exec.targets.isEmpty ? "" : "[\(exec.targets.joined(separator: ","))]"
                let out = exec.output.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                let shortOut = out.count > 160 ? String(out.prefix(160)) + "…" : out
                entry = "Tool(\(exec.toolName)\(targets), \(exec.status.rawValue)): \(shortOut)"
            case .notice, .error:
                continue
            }
            if used + entry.count > maxChars { break }
            lines.insert(entry, at: 0)
            used += entry.count
        }
        guard !lines.isEmpty else { return "" }
        return "Previous conversation context:\n" + lines.joined(separator: "\n")
    }

    /// CJK-aware lightweight token estimator (~1 token/CJK char, ~1 token/3.8 ASCII chars).
    public static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjkCount = 0
        var otherCount = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x2E80 {
                cjkCount += 1
            } else {
                otherCount += 1
            }
        }
        return cjkCount + max(1, (otherCount + 3) / 4)
    }

    private static func estimateTurnTokens(_ turn: LLMConversationTurn) -> Int {
        switch turn {
        case let .user(text, images, audio):
            return 6 + estimateTokens(text) + images.count * 768 + audio.count * 512
        case let .assistant(text, _, calls, _):
            let callsCost = calls.reduce(0) { $0 + 12 + estimateTokens($1.name) + estimateTokens($1.argumentsJSON) }
            return 6 + estimateTokens(text) + callsCost
        case let .toolResult(_, name, content):
            return 10 + estimateTokens(name) + estimateTokens(content)
        }
    }

    private static func condensedPreview(_ text: String, limit: Int) -> String {
        let compact = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: " | ")
        return compact.count > limit ? String(compact.prefix(limit)) + "…" : compact
    }

    /// Exports a conversation cleanly as a shareable Markdown transcript.
    public static func exportMarkdown(conversation: AssistantConversation, messages: [AssistantChatMessage]) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        var out: [String] = [
            "# \(conversation.icon) \(conversation.title)",
            "",
            "- Created: \(formatter.string(from: conversation.createdAt))",
            "- Updated: \(formatter.string(from: conversation.updatedAt))",
            "",
            "---",
            "",
        ]

        for msg in messages {
            switch msg.role {
            case .user:
                var section = "## User\n\n\(msg.text)"
                if !msg.attachments.isEmpty {
                    let names = msg.attachments.map(\.name).joined(separator: ", ")
                    section += "\n\n*Attachments: \(names)*"
                }
                out.append(section + "\n")
            case .assistant:
                if !msg.trimmedReasoning.isEmpty {
                    out.append("<details><summary>Thinking</summary>\n\n\(msg.trimmedReasoning)\n\n</details>\n")
                }
                if !msg.trimmedText.isEmpty, !msg.isPlaceholderText {
                    out.append("## Assistant\n\n\(msg.trimmedText)\n")
                }
            case .toolCall:
                if let exec = msg.toolExecution {
                    let targets = exec.targets.isEmpty ? "" : " (\(exec.targets.joined(separator: ", ")))"
                    let reason = exec.reason.map { " — \($0)" } ?? ""
                    out.append("> **Tool**: `\(exec.toolName)`\(targets)\(reason) · \(exec.status.rawValue) (\(exec.durationMs) ms)\n")
                    let snippet = exec.output.count > 1200 ? String(exec.output.prefix(1200)) + "\n…" : exec.output
                    if !snippet.isEmpty {
                        out.append("```\n\(snippet)\n```\n")
                    }
                }
            case .notice:
                out.append("*\(msg.text)*\n")
            case .error:
                out.append("> **Error**: \(msg.text)\n")
            }
        }
        return out.joined(separator: "\n")
    }
}
