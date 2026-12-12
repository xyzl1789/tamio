//
//  RemoteLLMClient.swift
//  AssistantKit
//
//  Streaming SSE client supporting OpenAI Chat Completions, OpenAI Responses API,
//  and Anthropic Messages APIs with multi-round JSON Schema tool calling,
//  structured & inline `<think>` reasoning separation, `preservedThinking`,
//  provider `extraFields` passthrough, Anthropic Prompt Caching breakpoints,
//  and resilient retries.
//

import Foundation

// MARK: - Errors

public nonisolated enum RemoteLLMError: LocalizedError, Sendable {
    case invalidURL(String)
    case missingAPIKey(String)
    case missingModel
    case invalidResponse
    case httpError(statusCode: Int, message: String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidURL(url):
            return String(localized: "Invalid provider URL: \(url)", bundle: .module)
        case let .missingAPIKey(providerName):
            return String(localized: "Missing API key for \(providerName). Configure it in AI Providers.", bundle: .module)
        case .missingModel:
            return String(localized: "No model selected. Choose or enter a model in AI Providers.", bundle: .module)
        case .invalidResponse:
            return String(localized: "The AI provider returned an unreadable response.", bundle: .module)
        case let .httpError(code, message):
            if message.isEmpty {
                return String(localized: "AI request failed (HTTP \(code)).", bundle: .module)
            }
            return "HTTP \(code): \(message)"
        case let .decodingError(detail):
            return String(localized: "Failed to decode AI response: \(detail)", bundle: .module)
        }
    }
}

// MARK: - Wire Conversation Turns

public nonisolated struct LLMImageAttachment: Equatable, Hashable, Sendable {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String = "image/png") {
        self.data = data
        self.mimeType = mimeType
    }
}

public nonisolated struct LLMAudioAttachment: Equatable, Hashable, Sendable {
    public let data: Data
    /// Short wire format expected by multimodal `input_audio` payloads (e.g. `"wav"`, `"mp3"`).
    public let format: String
    public let mimeType: String

    public init(data: Data, format: String = "wav", mimeType: String? = nil) {
        self.data = data
        let cleaned = format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effective = cleaned.isEmpty ? "wav" : cleaned
        self.format = effective
        self.mimeType = mimeType ?? (effective == "mp3" ? "audio/mpeg" : "audio/\(effective)")
    }
}

public nonisolated enum LLMConversationTurn: Equatable, Sendable {
    case user(text: String, images: [LLMImageAttachment] = [], audio: [LLMAudioAttachment] = [])
    case assistant(
        text: String,
        reasoning: String = "",
        toolCalls: [LLMToolCall] = [],
        thinkingSignature: String? = nil
    )
    case toolResult(toolCallId: String, name: String, content: String)
}

public nonisolated struct LLMResponseTurn: Sendable {
    public let text: String
    public let reasoning: String
    public let toolCalls: [LLMToolCall]
    public let thinkingSignature: String?
    public let usage: LLMTokenUsage?
    public let generatedImages: [LLMImageAttachment]

    public init(
        text: String,
        reasoning: String,
        toolCalls: [LLMToolCall],
        thinkingSignature: String? = nil,
        usage: LLMTokenUsage? = nil,
        generatedImages: [LLMImageAttachment] = []
    ) {
        self.text = text
        self.reasoning = reasoning
        self.toolCalls = toolCalls
        self.thinkingSignature = thinkingSignature
        self.usage = usage
        self.generatedImages = generatedImages
    }
}

// MARK: - Streaming Client

public nonisolated struct RemoteLLMClient: Sendable {
    /// Default streaming request timeout (15 minutes) to accommodate long reasoning turns.
    public static let defaultStreamingTimeout: TimeInterval = 15 * 60

    public static func makeStreamingSession(timeoutInterval: TimeInterval = defaultStreamingTimeout) -> URLSession {
        let clamped = max(30, timeoutInterval)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = clamped
        config.timeoutIntervalForResource = max(clamped * 2, 1800)
        config.waitsForConnectivity = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.httpShouldUsePipelining = false
        return URLSession(configuration: config)
    }

    public static let streamingSession: URLSession = makeStreamingSession()

    private let session: URLSession
    private let requestTimeout: TimeInterval

    public init(
        session: URLSession = RemoteLLMClient.streamingSession,
        requestTimeout: TimeInterval = RemoteLLMClient.defaultStreamingTimeout
    ) {
        self.session = session
        self.requestTimeout = max(30, requestTimeout)
    }

    public static func isRetryableError(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let llmError = error as? RemoteLLMError {
            switch llmError {
            case let .httpError(code, _):
                return code == 408 || code == 429 || (500 ... 599).contains(code)
            case .invalidResponse:
                return true
            default:
                return false
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorResourceUnavailable,
                 NSURLErrorSecureConnectionFailed:
                return true
            default:
                return false
            }
        }
        return false
    }

    public func streamCompletion(
        config: AIProviderConfig,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int? = nil,
        enablePromptCaching: Bool = true,
        onReasoningDelta: (@Sendable (String) async -> Void)? = nil,
        onImageGenerated: (@Sendable (LLMImageAttachment) async -> Void)? = nil,
        onTextDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> LLMResponseTurn {
        let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { throw RemoteLLMError.missingModel }

        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.kind.requiresAPIKey, (trimmedKey ?? "").isEmpty {
            throw RemoteLLMError.missingAPIKey(config.name)
        }

        switch config.resolvedWireFormat {
        case .openAIChatCompletions:
            return try await streamOpenAI(
                config: config,
                model: trimmedModel,
                apiKey: trimmedKey,
                systemPrompt: systemPrompt,
                messages: messages,
                tools: tools,
                maxTokens: maxTokens,
                onReasoningDelta: onReasoningDelta,
                onImageGenerated: onImageGenerated,
                onTextDelta: onTextDelta
            )
        case .openAIResponses:
            return try await streamOpenAIResponses(
                config: config,
                model: trimmedModel,
                apiKey: trimmedKey,
                systemPrompt: systemPrompt,
                messages: messages,
                tools: tools,
                maxTokens: maxTokens,
                onReasoningDelta: onReasoningDelta,
                onImageGenerated: onImageGenerated,
                onTextDelta: onTextDelta
            )
        case .anthropicMessages:
            return try await streamAnthropic(
                config: config,
                model: trimmedModel,
                apiKey: trimmedKey,
                systemPrompt: systemPrompt,
                messages: messages,
                tools: tools,
                maxTokens: maxTokens,
                enablePromptCaching: enablePromptCaching,
                onReasoningDelta: onReasoningDelta,
                onTextDelta: onTextDelta
            )
        }
    }

    /// Lightweight helper for background tasks (auto-titling, summaries).
    public func completeText(
        config: AIProviderConfig,
        apiKey: String?,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 256
    ) async throws -> String {
        let turn = try await streamCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            messages: [.user(text: userPrompt)],
            tools: [],
            maxTokens: maxTokens,
            enablePromptCaching: false,
            onReasoningDelta: nil,
            onTextDelta: { _ in }
        )
        return turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Payload Builders (Testable Pure Functions)

    public static func buildOpenAIChatPayload(
        config: AIProviderConfig,
        model: String,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int? = nil
    ) -> [String: Any] {
        let capabilities = AssistantModelCapabilities.resolved(for: .custom(providerId: config.id), config: config)
        let useDeveloperRole = capabilities.contains(.developerRole)
        let preserveReasoning = capabilities.contains(.preservedThinking)

        var wireMessages: [[String: Any]] = []
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            wireMessages.append([
                "role": useDeveloperRole ? "developer" : "system",
                "content": trimmedSystem,
            ])
        }

        for turn in messages {
            switch turn {
            case let .user(text, images, audio):
                if images.isEmpty && audio.isEmpty {
                    wireMessages.append(["role": "user", "content": text])
                } else {
                    var parts: [[String: Any]] = []
                    if !text.isEmpty {
                        parts.append(["type": "text", "text": text])
                    }
                    for img in images {
                        let dataURL = "data:\(img.mimeType);base64,\(img.data.base64EncodedString())"
                        parts.append([
                            "type": "image_url",
                            "image_url": ["url": dataURL],
                        ])
                    }
                    for aud in audio {
                        parts.append([
                            "type": "input_audio",
                            "input_audio": [
                                "data": aud.data.base64EncodedString(),
                                "format": aud.format,
                            ],
                        ])
                    }
                    wireMessages.append(["role": "user", "content": parts])
                }

            case let .assistant(text, reasoning, toolCalls, _):
                var dict: [String: Any] = ["role": "assistant"]
                if !text.isEmpty {
                    dict["content"] = text
                } else if toolCalls.isEmpty {
                    dict["content"] = ""
                }
                if preserveReasoning {
                    let trimmedReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedReasoning.isEmpty {
                        dict["reasoning_content"] = trimmedReasoning
                    }
                }
                if !toolCalls.isEmpty {
                    dict["tool_calls"] = toolCalls.map { call -> [String: Any] in
                        var item: [String: Any] = [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.argumentsJSON,
                            ],
                        ]
                        if let extras = call.extraFields {
                            for (k, v) in extras where !["id", "type", "function"].contains(k) {
                                item[k] = v.toFoundationObject()
                            }
                        }
                        return item
                    }
                }
                wireMessages.append(dict)

            case let .toolResult(toolCallId, name, content):
                wireMessages.append([
                    "role": "tool",
                    "tool_call_id": toolCallId,
                    "name": name,
                    "content": content,
                ])
            }
        }

        var payload: [String: Any] = [
            "model": model,
            "messages": wireMessages,
            "stream": true,
        ]
        if let effectiveMaxTokens = maxTokens ?? config.maxOutputTokens {
            if usesMaxCompletionTokens(model: model, kind: config.kind) {
                payload["max_completion_tokens"] = effectiveMaxTokens
            } else {
                payload["max_tokens"] = effectiveMaxTokens
            }
        }
        if let temp = config.temperature, supportsTemperatureParameter(model: model, wireFormat: .openAIChatCompletions) {
            payload["temperature"] = min(2.0, max(0.0, temp))
        }
        if !tools.isEmpty {
            payload["tools"] = tools.map { tool -> [String: Any] in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.inputSchemaObject(),
                    ],
                ]
            }
            payload["tool_choice"] = "auto"
        }
        applyAdditionalBodyFields(config.additionalBodyFields, to: &payload)
        return payload
    }

    public static func buildOpenAIResponsesPayload(
        config: AIProviderConfig,
        model: String,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int? = nil
    ) -> [String: Any] {
        var inputItems: [[String: Any]] = []

        for turn in messages {
            switch turn {
            case let .user(text, images, audio):
                if images.isEmpty && audio.isEmpty {
                    inputItems.append([
                        "type": "message",
                        "role": "user",
                        "content": [["type": "input_text", "text": text]],
                    ])
                } else {
                    var parts: [[String: Any]] = []
                    if !text.isEmpty {
                        parts.append(["type": "input_text", "text": text])
                    }
                    for img in images {
                        let dataURL = "data:\(img.mimeType);base64,\(img.data.base64EncodedString())"
                        parts.append([
                            "type": "input_image",
                            "image_url": dataURL,
                        ])
                    }
                    for aud in audio {
                        parts.append([
                            "type": "input_audio",
                            "input_audio": [
                                "data": aud.data.base64EncodedString(),
                                "format": aud.format,
                            ],
                        ])
                    }
                    inputItems.append([
                        "type": "message",
                        "role": "user",
                        "content": parts,
                    ])
                }

            case let .assistant(text, _, toolCalls, _):
                if !text.isEmpty {
                    inputItems.append([
                        "type": "message",
                        "role": "assistant",
                        "content": [["type": "output_text", "text": text]],
                    ])
                }
                for call in toolCalls {
                    inputItems.append([
                        "type": "function_call",
                        "call_id": call.id,
                        "name": call.name,
                        "arguments": call.argumentsJSON,
                    ])
                }

            case let .toolResult(toolCallId, _, content):
                inputItems.append([
                    "type": "function_call_output",
                    "call_id": toolCallId,
                    "output": content,
                ])
            }
        }

        var payload: [String: Any] = [
            "model": model,
            "input": inputItems,
            "stream": true,
        ]
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            payload["instructions"] = trimmedSystem
        }
        if let effectiveMaxTokens = maxTokens ?? config.maxOutputTokens {
            payload["max_output_tokens"] = effectiveMaxTokens
        }
        if let temp = config.temperature, supportsTemperatureParameter(model: model, wireFormat: .openAIResponses) {
            payload["temperature"] = min(2.0, max(0.0, temp))
        }
        if !tools.isEmpty {
            payload["tools"] = tools.map { tool -> [String: Any] in
                [
                    "type": "function",
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": tool.inputSchemaObject(),
                ]
            }
            payload["tool_choice"] = "auto"
        }
        applyAdditionalBodyFields(config.additionalBodyFields, to: &payload)
        return payload
    }

    public static func buildAnthropicPayload(
        config: AIProviderConfig,
        model: String,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int? = nil,
        enablePromptCaching: Bool = true
    ) -> [String: Any] {
        var wireMessages: [[String: Any]] = []
        var pendingToolResults: [[String: Any]] = []

        func flushToolResults() {
            guard !pendingToolResults.isEmpty else { return }
            wireMessages.append([
                "role": "user",
                "content": pendingToolResults,
            ])
            pendingToolResults.removeAll()
        }

        for turn in messages {
            switch turn {
            case let .user(text, images, _):
                if !pendingToolResults.isEmpty {
                    // Merge trailing user blocks (e.g. multimodal tool images) into the same
                    // `user` message as `tool_result` blocks so Anthropic strict role alternation holds.
                    for img in images {
                        pendingToolResults.append([
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": img.mimeType,
                                "data": img.data.base64EncodedString(),
                            ],
                        ])
                    }
                    if !text.isEmpty {
                        pendingToolResults.append(["type": "text", "text": text])
                    }
                    flushToolResults()
                } else if images.isEmpty {
                    wireMessages.append(["role": "user", "content": text])
                } else {
                    var blocks: [[String: Any]] = []
                    for img in images {
                        blocks.append([
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": img.mimeType,
                                "data": img.data.base64EncodedString(),
                            ],
                        ])
                    }
                    if !text.isEmpty {
                        blocks.append(["type": "text", "text": text])
                    }
                    wireMessages.append(["role": "user", "content": blocks])
                }

            case let .assistant(text, reasoning, toolCalls, thinkingSignature):
                flushToolResults()
                var blocks: [[String: Any]] = []
                let trimmedReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                if let sig = thinkingSignature, !sig.isEmpty, !trimmedReasoning.isEmpty {
                    blocks.append([
                        "type": "thinking",
                        "thinking": trimmedReasoning,
                        "signature": sig,
                    ])
                }
                if !text.isEmpty {
                    blocks.append(["type": "text", "text": text])
                }
                for call in toolCalls {
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": call.decodedDictionary(),
                    ])
                }
                if !blocks.isEmpty {
                    wireMessages.append(["role": "assistant", "content": blocks])
                }

            case let .toolResult(toolCallId, _, content):
                pendingToolResults.append([
                    "type": "tool_result",
                    "tool_use_id": toolCallId,
                    "content": content,
                ])
            }
        }
        flushToolResults()

        // Mark the penultimate turn as an Anthropic prompt-cache breakpoint so multi-turn
        // prefixes stay warm without invalidating on the brand-new final user turn.
        if enablePromptCaching, wireMessages.count >= 2 {
            let targetIndex = wireMessages.count - 2
            var targetMessage = wireMessages[targetIndex]
            if let text = targetMessage["content"] as? String, !text.isEmpty {
                targetMessage["content"] = [[
                    "type": "text",
                    "text": text,
                    "cache_control": ["type": "ephemeral"],
                ]]
                wireMessages[targetIndex] = targetMessage
            } else if var blocks = targetMessage["content"] as? [[String: Any]], !blocks.isEmpty {
                let lastIdx = blocks.count - 1
                if (blocks[lastIdx]["type"] as? String) != "thinking" {
                    blocks[lastIdx]["cache_control"] = ["type": "ephemeral"]
                    targetMessage["content"] = blocks
                    wireMessages[targetIndex] = targetMessage
                }
            }
        }

        let defaultMaxTokens = (model.lowercased().contains("3-5") || model.lowercased().contains("3.5")) ? 8192 : 16384
        var payload: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens ?? config.maxOutputTokens ?? defaultMaxTokens,
            "messages": wireMessages,
            "stream": true,
        ]
        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            if enablePromptCaching {
                payload["system"] = [[
                    "type": "text",
                    "text": trimmedSystem,
                    "cache_control": ["type": "ephemeral"],
                ]]
            } else {
                payload["system"] = trimmedSystem
            }
        }

        let hasExplicitThinking = config.additionalBodyFields["thinking"] != nil
        if let temp = config.temperature, !hasExplicitThinking {
            payload["temperature"] = min(1.0, max(0.0, temp))
        }
        if !tools.isEmpty {
            var encodedTools: [[String: Any]] = tools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "input_schema": tool.inputSchemaObject(),
                ]
            }
            if enablePromptCaching, !encodedTools.isEmpty {
                encodedTools[encodedTools.count - 1]["cache_control"] = ["type": "ephemeral"]
            }
            payload["tools"] = encodedTools
        }
        applyAdditionalBodyFields(config.additionalBodyFields, to: &payload)
        return payload
    }

    // MARK: - Generated Image Decoding Helpers

    /// Parses a `data:image/...;base64,...` URI into an `LLMImageAttachment`.
    public static func parseImageFromDataURL(_ raw: String) -> LLMImageAttachment? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("data:"),
              let commaIdx = trimmed.firstIndex(of: ",")
        else { return nil }
        let header = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 5) ..< commaIdx])
        let payload = String(trimmed[trimmed.index(after: commaIdx)...])
        guard header.lowercased().contains(";base64"),
              let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
              !data.isEmpty
        else { return nil }
        let mime = header.split(separator: ";").first.map(String.init) ?? "image/png"
        return LLMImageAttachment(data: data, mimeType: mime.isEmpty ? "image/png" : mime)
    }

    /// Extracts generated images from an OpenAI-compatible Chat Completions `delta` object
    /// (supports OpenRouter / Gemini `delta.images` with `image_url.url` or `b64_json`).
    public static func parseGeneratedImages(fromChatDelta delta: [String: Any]) -> [LLMImageAttachment] {
        guard let imageItems = delta["images"] as? [[String: Any]] else { return [] }
        var decoded: [LLMImageAttachment] = []
        for item in imageItems {
            if let imageURLObj = item["image_url"] as? [String: Any],
               let urlStr = imageURLObj["url"] as? String,
               let parsed = parseImageFromDataURL(urlStr)
            {
                decoded.append(parsed)
                continue
            }
            if let directURL = item["url"] as? String,
               let parsed = parseImageFromDataURL(directURL)
            {
                decoded.append(parsed)
                continue
            }
            if let b64 = (item["b64_json"] as? String) ?? (item["data"] as? String),
               let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
               !raw.isEmpty
            {
                let mime = (item["mime_type"] as? String) ?? (item["mimeType"] as? String) ?? "image/png"
                decoded.append(LLMImageAttachment(data: raw, mimeType: mime))
            }
        }
        return decoded
    }

    /// Extracts a generated image from a Responses API `image_generation_call` output item.
    public static func parseGeneratedImage(fromResponsesItem item: [String: Any]) -> LLMImageAttachment? {
        guard (item["type"] as? String) == "image_generation_call",
              let resultStr = item["result"] as? String,
              !resultStr.isEmpty
        else { return nil }
        if let parsed = parseImageFromDataURL(resultStr) {
            return parsed
        }
        guard let raw = Data(base64Encoded: resultStr, options: .ignoreUnknownCharacters),
              !raw.isEmpty
        else { return nil }
        let ext = (item["output_format"] as? String)?.lowercased() ?? "png"
        let mime: String
        switch ext {
        case "jpg", "jpeg": mime = "image/jpeg"
        case "webp": mime = "image/webp"
        default: mime = "image/png"
        }
        return LLMImageAttachment(data: raw, mimeType: mime)
    }

    // MARK: - OpenAI Chat Completions (SSE)

    private func streamOpenAI(
        config: AIProviderConfig,
        model: String,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int?,
        onReasoningDelta: (@Sendable (String) async -> Void)?,
        onImageGenerated: (@Sendable (LLMImageAttachment) async -> Void)?,
        onTextDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> LLMResponseTurn {
        guard let url = AIURLBuilder.endpointURL(
            baseURL: config.baseURL,
            appendV1: config.appendV1Suffix,
            path: "chat/completions"
        ) else {
            throw RemoteLLMError.invalidURL(config.baseURL)
        }

        let payload = Self.buildOpenAIChatPayload(
            config: config,
            model: model,
            systemPrompt: systemPrompt,
            messages: messages,
            tools: tools,
            maxTokens: maxTokens
        )

        var request = makeBaseRequest(url: url, config: config)
        let effectiveToken = (apiKey?.isEmpty == false) ? apiKey : config.kind.defaultAuthToken
        if let token = effectiveToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteLLMError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let errorBody = try await collectBody(from: bytes)
            throw RemoteLLMError.httpError(
                statusCode: http.statusCode,
                message: AIProviderStore.extractErrorMessage(from: errorBody)
            )
        }

        var fullText = ""
        var fullReasoning = ""
        var usage: LLMTokenUsage?
        var generatedImages: [LLMImageAttachment] = []
        var reasoningSplitter = InlineReasoningStreamSplitter()
        var toolAggregator = StreamingToolCallAggregator()

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let dataStr = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if dataStr == "[DONE]" { break }
            guard let data = dataStr.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }

            if let streamErr = AIProviderStore.extractStructuredErrorMessage(from: json) {
                throw RemoteLLMError.httpError(statusCode: 500, message: streamErr)
            }

            if let usageDict = json["usage"] as? [String: Any] {
                let prompt = (usageDict["prompt_tokens"] as? Int) ?? 0
                let completion = (usageDict["completion_tokens"] as? Int) ?? 0
                let details = usageDict["prompt_tokens_details"] as? [String: Any]
                let cached = (details?["cached_tokens"] as? Int) ?? 0
                if prompt > 0 || completion > 0 {
                    usage = LLMTokenUsage(promptTokens: prompt, completionTokens: completion, cachedTokens: cached)
                }
            }

            guard let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let delta = first["delta"] as? [String: Any]
            else {
                continue
            }

            if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String), !reasoning.isEmpty {
                reasoningSplitter.disableForStructuredReasoning()
                fullReasoning += reasoning
                await onReasoningDelta?(reasoning)
            }

            if let content = delta["content"] as? String, !content.isEmpty {
                let split = reasoningSplitter.consume(content)
                if !split.reasoning.isEmpty {
                    fullReasoning += split.reasoning
                    await onReasoningDelta?(split.reasoning)
                }
                if !split.text.isEmpty {
                    fullText += split.text
                    await onTextDelta(split.text)
                }
            }

            if let deltaCalls = delta["tool_calls"] as? [[String: Any]] {
                for call in deltaCalls {
                    toolAggregator.appendDelta(call)
                }
            }

            let deltaImages = Self.parseGeneratedImages(fromChatDelta: delta)
            if !deltaImages.isEmpty {
                for image in deltaImages {
                    generatedImages.append(image)
                    await onImageGenerated?(image)
                }
            }
        }

        let tail = reasoningSplitter.flush()
        if !tail.reasoning.isEmpty {
            fullReasoning += tail.reasoning
            await onReasoningDelta?(tail.reasoning)
        }
        if !tail.text.isEmpty {
            fullText += tail.text
            await onTextDelta(tail.text)
        }

        let orderedCalls = toolAggregator.finalize(tools: tools)
        return LLMResponseTurn(
            text: fullText,
            reasoning: fullReasoning,
            toolCalls: orderedCalls,
            usage: usage,
            generatedImages: generatedImages
        )
    }

    // MARK: - OpenAI Responses API (SSE)

    private func streamOpenAIResponses(
        config: AIProviderConfig,
        model: String,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int?,
        onReasoningDelta: (@Sendable (String) async -> Void)?,
        onImageGenerated: (@Sendable (LLMImageAttachment) async -> Void)?,
        onTextDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> LLMResponseTurn {
        guard let url = AIURLBuilder.endpointURL(
            baseURL: config.baseURL,
            appendV1: config.appendV1Suffix,
            path: "responses"
        ) else {
            throw RemoteLLMError.invalidURL(config.baseURL)
        }

        let payload = Self.buildOpenAIResponsesPayload(
            config: config,
            model: model,
            systemPrompt: systemPrompt,
            messages: messages,
            tools: tools,
            maxTokens: maxTokens
        )

        var request = makeBaseRequest(url: url, config: config)
        let effectiveToken = (apiKey?.isEmpty == false) ? apiKey : config.kind.defaultAuthToken
        if let token = effectiveToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteLLMError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let errorBody = try await collectBody(from: bytes)
            throw RemoteLLMError.httpError(
                statusCode: http.statusCode,
                message: AIProviderStore.extractErrorMessage(from: errorBody)
            )
        }

        var fullText = ""
        var fullReasoning = ""
        var usage: LLMTokenUsage?
        var generatedImages: [LLMImageAttachment] = []
        var emittedImageItemIDs: Set<String> = []
        var streamedDedupKeys: Set<String> = []
        var toolAccumulator = ResponsesToolCallAccumulator()

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let dataStr = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if dataStr == "[DONE]" { break }
            guard let data = dataStr.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }

            let eventType = (json["type"] as? String) ?? ""
            if eventType == "response.failed" || eventType == "error" {
                let errMsg = AIProviderStore.extractStructuredErrorMessage(from: json)
                    ?? ((json["response"] as? [String: Any]).flatMap { AIProviderStore.extractStructuredErrorMessage(from: $0) })
                    ?? "Responses stream failed."
                throw RemoteLLMError.httpError(statusCode: 500, message: errMsg)
            }
            if eventType.isEmpty, let streamErr = AIProviderStore.extractStructuredErrorMessage(from: json) {
                throw RemoteLLMError.httpError(statusCode: 500, message: streamErr)
            }

            let itemID = json["item_id"] as? String
            let summaryIdx = json["summary_index"] as? Int
            let dedupKey: String? = itemID.map { id in
                eventType.contains("summary") ? "\(id)_summary_\(summaryIdx ?? 0)" : id
            }

            switch eventType {
            case "response.output_text.delta":
                if let delta = json["delta"] as? String, !delta.isEmpty {
                    if let key = dedupKey { streamedDedupKeys.insert(key) }
                    fullText += delta
                    await onTextDelta(delta)
                }

            case "response.output_text.done":
                if let text = json["text"] as? String, !text.isEmpty {
                    if let key = dedupKey, !streamedDedupKeys.insert(key).inserted { break }
                    fullText += text
                    await onTextDelta(text)
                }

            case "response.reasoning_text.delta", "response.reasoning_summary_text.delta":
                if let delta = json["delta"] as? String, !delta.isEmpty {
                    if let key = dedupKey { streamedDedupKeys.insert(key) }
                    fullReasoning += delta
                    await onReasoningDelta?(delta)
                }

            case "response.reasoning_text.done", "response.reasoning_summary_text.done":
                if let text = json["text"] as? String, !text.isEmpty {
                    if let key = dedupKey, !streamedDedupKeys.insert(key).inserted { break }
                    fullReasoning += text
                    await onReasoningDelta?(text)
                }

            case "response.refusal.delta":
                if let delta = json["delta"] as? String, !delta.isEmpty {
                    fullText += delta
                    await onTextDelta(delta)
                }

            case "response.refusal.done":
                if let refusal = (json["refusal"] as? String) ?? (json["text"] as? String), !refusal.isEmpty, fullText.isEmpty {
                    fullText += refusal
                    await onTextDelta(refusal)
                }

            case "response.function_call_arguments.delta", "response.tool_call_arguments.delta":
                toolAccumulator.update(
                    itemID: itemID,
                    name: json["name"] as? String,
                    arguments: json["delta"] as? String,
                    appendArguments: true
                )

            case "response.function_call_arguments.done", "response.tool_call_arguments.done":
                toolAccumulator.update(
                    itemID: itemID,
                    name: json["name"] as? String,
                    arguments: json["arguments"] as? String,
                    appendArguments: false
                )

            case "response.output_item.added", "response.output_item.done":
                if let item = json["item"] as? [String: Any],
                   let itemType = item["type"] as? String
                {
                    if itemType == "function_call" || itemType == "tool_call" {
                        let fn = item["function"] as? [String: Any]
                        toolAccumulator.update(
                            itemID: item["id"] as? String,
                            callID: item["call_id"] as? String,
                            name: (item["name"] as? String) ?? (fn?["name"] as? String),
                            arguments: (item["arguments"] as? String) ?? (fn?["arguments"] as? String),
                            appendArguments: false
                        )
                    } else if eventType == "response.output_item.done",
                              itemType == "image_generation_call",
                              let img = Self.parseGeneratedImage(fromResponsesItem: item)
                    {
                        let imageKey = (item["id"] as? String) ?? UUID().uuidString
                        if emittedImageItemIDs.insert(imageKey).inserted {
                            generatedImages.append(img)
                            await onImageGenerated?(img)
                        }
                    }
                }

            case "response.completed":
                if let respObj = json["response"] as? [String: Any],
                   let usageDict = respObj["usage"] as? [String: Any]
                {
                    let inputTok = (usageDict["input_tokens"] as? Int) ?? 0
                    let outputTok = (usageDict["output_tokens"] as? Int) ?? 0
                    let details = usageDict["input_tokens_details"] as? [String: Any]
                    let cached = (details?["cached_tokens"] as? Int) ?? 0
                    if inputTok > 0 || outputTok > 0 {
                        usage = LLMTokenUsage(promptTokens: inputTok, completionTokens: outputTok, cachedTokens: cached)
                    }
                }

            default:
                break
            }
        }

        let orderedCalls = toolAccumulator.finalize(tools: tools)
        return LLMResponseTurn(
            text: fullText,
            reasoning: fullReasoning,
            toolCalls: orderedCalls,
            usage: usage,
            generatedImages: generatedImages
        )
    }

    // MARK: - Anthropic Messages (SSE)

    private func streamAnthropic(
        config: AIProviderConfig,
        model: String,
        apiKey: String?,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int?,
        enablePromptCaching: Bool,
        onReasoningDelta: (@Sendable (String) async -> Void)?,
        onTextDelta: @escaping @Sendable (String) async -> Void
    ) async throws -> LLMResponseTurn {
        guard let url = AIURLBuilder.endpointURL(
            baseURL: config.baseURL,
            appendV1: config.appendV1Suffix,
            path: "messages"
        ) else {
            throw RemoteLLMError.invalidURL(config.baseURL)
        }

        let payload = Self.buildAnthropicPayload(
            config: config,
            model: model,
            systemPrompt: systemPrompt,
            messages: messages,
            tools: tools,
            maxTokens: maxTokens,
            enablePromptCaching: enablePromptCaching
        )

        var request = makeBaseRequest(url: url, config: config)
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if let key = apiKey, !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteLLMError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let errorBody = try await collectBody(from: bytes)
            throw RemoteLLMError.httpError(
                statusCode: http.statusCode,
                message: AIProviderStore.extractErrorMessage(from: errorBody)
            )
        }

        var fullText = ""
        var fullReasoning = ""
        var thinkingSignature = ""
        var inputTokens = 0
        var outputTokens = 0
        var cachedTokens = 0
        var toolSlots: [Int: (id: String, name: String, args: String)] = [:]

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let dataStr = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = dataStr.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let eventType = json["type"] as? String
            else {
                continue
            }

            switch eventType {
            case "message_start":
                if let msg = json["message"] as? [String: Any],
                   let u = msg["usage"] as? [String: Any]
                {
                    inputTokens = (u["input_tokens"] as? Int) ?? inputTokens
                    cachedTokens = (u["cache_read_input_tokens"] as? Int) ?? cachedTokens
                }
            case "message_delta":
                if let u = json["usage"] as? [String: Any] {
                    outputTokens = (u["output_tokens"] as? Int) ?? outputTokens
                }
            case "content_block_start":
                if let index = json["index"] as? Int,
                   let block = json["content_block"] as? [String: Any],
                   (block["type"] as? String) == "tool_use"
                {
                    let id = (block["id"] as? String) ?? "toolu_\(UUID().uuidString.prefix(8))"
                    let name = (block["name"] as? String) ?? ""
                    toolSlots[index] = (id: id, name: name, args: "")
                }
            case "content_block_delta":
                if let delta = json["delta"] as? [String: Any],
                   let deltaType = delta["type"] as? String
                {
                    if deltaType == "text_delta", let text = delta["text"] as? String, !text.isEmpty {
                        fullText += text
                        await onTextDelta(text)
                    } else if deltaType == "thinking_delta", let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                        fullReasoning += thinking
                        await onReasoningDelta?(thinking)
                    } else if deltaType == "signature_delta", let sig = delta["signature"] as? String, !sig.isEmpty {
                        thinkingSignature += sig
                    } else if deltaType == "input_json_delta",
                              let index = json["index"] as? Int,
                              let partial = delta["partial_json"] as? String,
                              var slot = toolSlots[index]
                    {
                        slot.args += partial
                        toolSlots[index] = slot
                    }
                }
            case "error":
                let msg = AIProviderStore.extractStructuredErrorMessage(from: json) ?? "Anthropic stream error"
                throw RemoteLLMError.httpError(statusCode: 500, message: msg)
            default:
                break
            }
        }

        let orderedCalls = toolSlots.keys.sorted().compactMap { idx -> LLMToolCall? in
            guard let slot = toolSlots[idx], !slot.name.isEmpty else { return nil }
            let repaired = ToolCallArgumentSanitizer.sanitize(
                arguments: slot.args,
                toolName: slot.name,
                tools: tools
            )
            return LLMToolCall(id: slot.id, name: slot.name, argumentsJSON: repaired)
        }

        let usage: LLMTokenUsage? = (inputTokens > 0 || outputTokens > 0)
            ? LLMTokenUsage(promptTokens: inputTokens, completionTokens: outputTokens, cachedTokens: cachedTokens)
            : nil

        return LLMResponseTurn(
            text: fullText,
            reasoning: fullReasoning,
            toolCalls: orderedCalls,
            thinkingSignature: thinkingSignature.isEmpty ? nil : thinkingSignature,
            usage: usage
        )
    }

    // MARK: - Helpers

    private func makeBaseRequest(url: URL, config: AIProviderConfig) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let ua = config.customUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines), !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        for (headerKey, headerValue) in config.customHeaders where !headerKey.trimmingCharacters(in: .whitespaces).isEmpty {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }
        return request
    }

    private static func applyAdditionalBodyFields(_ extra: [String: AssistantJSONValue], to payload: inout [String: Any]) {
        guard !extra.isEmpty else { return }
        for (key, value) in extra where !key.isEmpty {
            payload[key] = value.toFoundationObject()
        }
    }

    private static func usesMaxCompletionTokens(model: String, kind: AIProviderKind) -> Bool {
        guard kind == .openAI else { return false }
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseName = lower.split(separator: "/").last.map(String.init) ?? lower
        return baseName == "o1" || baseName.hasPrefix("o1-")
            || baseName == "o3" || baseName.hasPrefix("o3-")
            || baseName == "o4" || baseName.hasPrefix("o4-")
            || baseName == "gpt-5" || baseName.hasPrefix("gpt-5")
    }

    private static func supportsTemperatureParameter(model: String, wireFormat: AIWireFormat) -> Bool {
        guard wireFormat == .openAIChatCompletions || wireFormat == .openAIResponses else { return true }
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseName = lower.split(separator: "/").last.map(String.init) ?? lower
        // OpenAI o-series reasoning endpoints reject custom temperature values.
        if baseName == "o1" || baseName.hasPrefix("o1-")
            || baseName == "o3" || baseName.hasPrefix("o3-")
            || baseName == "o4" || baseName.hasPrefix("o4-")
        {
            return false
        }
        return true
    }

    private func collectBody(from bytes: URLSession.AsyncBytes) async throws -> String {
        var collected = Data()
        for try await byte in bytes {
            collected.append(byte)
            if collected.count >= 8_192 { break }
        }
        return String(data: collected, encoding: .utf8) ?? ""
    }
}
