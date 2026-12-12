//
//  FlowDownOptimizationTests.swift
//  AssistantKitTests
//
//  Unit tests covering Batch 1 (MarkdownView 4.9.1 integration, RemoteLLMClient
//  protocol suite, Apple FoundationModels schema bridge) and Batch 2 (MCP session/
//  pagination/Keychain headers, Prompt Caching stabilization, reply version history,
//  native Markdown conversation capture, and externalized attachment storage).
//

import AssistantKit
import AssistantUI
import Foundation
import ImageIO
import SwiftUI
import XCTest

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Deterministic URLProtocol Stub for MCP & Streaming Tests

private final class MockHTTPURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class FlowDownOptimizationTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.assistantkit.opt.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AssistantKitOptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return data
    }

    // MARK: - 1. Inline <think> Reasoning Stream Splitter

    func testInlineReasoningSplitterHandlesFragmentedTagsAndBypass() {
        var splitter = InlineReasoningStreamSplitter()
        let chunks = ["Pre ", "<th", "ink>\nStep 1", " & Step 2</th", "ink>\nFinal ", "<this is prose>"]
        var reasoning = ""
        var text = ""
        for chunk in chunks {
            let out = splitter.consume(chunk)
            reasoning += out.reasoning
            text += out.text
        }
        let tail = splitter.flush()
        reasoning += tail.reasoning
        text += tail.text

        XCTAssertEqual(reasoning, "Step 1 & Step 2")
        XCTAssertEqual(text, "Pre Final <this is prose>")

        // Once structured reasoning arrives, inline tag splitting disables itself cleanly.
        var bypassed = InlineReasoningStreamSplitter()
        bypassed.disableForStructuredReasoning()
        let out = bypassed.consume("<think>literal</think>")
        XCTAssertEqual(out.reasoning, "")
        XCTAssertEqual(out.text, "<think>literal</think>")
    }

    // MARK: - 2. Streaming Tool Call Aggregator & JSON Argument Repair

    func testStreamingToolCallAggregatorHandlesProviderQuirksAndExtraFields() {
        var aggregator = StreamingToolCallAggregator()

        // llama.cpp style repeated full function name + Gemini extra_content signature
        aggregator.appendDelta([
            "index": 0,
            "id": "call_gem_1",
            "function": ["name": "get_weather", "arguments": "{\"city\":"],
            "extra_content": ["google": ["thought_signature": "sig_xyz_123"]],
        ])
        aggregator.appendDelta([
            "index": 0,
            "function": ["name": "get_weather", "arguments": "\"Tokyo\",}"],
        ])
        // Second call omitting `index` (Gemini quirk) with a new `id` and empty arguments
        aggregator.appendDelta([
            "id": "call_gem_2",
            "function": ["name": "ping_host", "arguments": ""],
        ])

        let pingSchema = LLMToolSchema(
            name: "ping_host",
            description: "Ping a host",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "host": .object(["type": .string("string"), "const": .string("localhost")]),
                    "count": .object(["type": .string("integer")]),
                ]),
                "required": .array([.string("host"), .string("count")]),
            ])
        )

        let calls = aggregator.finalize(tools: [pingSchema])
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].id, "call_gem_1")
        XCTAssertEqual(calls[0].name, "get_weather")
        XCTAssertEqual(calls[0].decodedJSONValue()["city"]?.string, "Tokyo")
        XCTAssertEqual(calls[0].extraFields?["extra_content"]?["google"]?["thought_signature"]?.string, "sig_xyz_123")

        XCTAssertEqual(calls[1].id, "call_gem_2")
        XCTAssertEqual(calls[1].name, "ping_host")
        XCTAssertEqual(calls[1].decodedJSONValue()["host"]?.string, "localhost")
        XCTAssertEqual(calls[1].decodedJSONValue()["count"]?.int, 0)

        // Markdown fenced + unclosed brace repair
        let repaired = ToolCallArgumentSanitizer.sanitize(
            arguments: "```json\n{\"path\": \"/tmp/a.txt\"\n```",
            toolName: "read_file",
            tools: []
        )
        let parsed = LLMToolCall(id: "c", name: "read_file", argumentsJSON: repaired).decodedJSONValue()
        XCTAssertEqual(parsed["path"]?.string, "/tmp/a.txt")
    }

    // MARK: - 3. OpenAI Chat / Responses & Anthropic Prompt Caching Payloads

    func testRemoteLLMClientPayloadsSupportDeveloperRolePreservedThinkingResponsesAndAnthropicCaching() {
        // OpenAI o4-mini: developer role + max_completion_tokens + preservedThinking + extraFields + additionalBodyFields
        let openAIConfig = AIProviderConfig(
            name: "OpenAI Reasoning",
            kind: .openAI,
            model: "o4-mini",
            additionalBodyFields: ["reasoning_effort": .string("high")],
            capabilitiesOverride: [.visual, .tools, .reasoning, .developerRole, .preservedThinking],
            temperature: 0.7,
            maxOutputTokens: 4096
        )
        let toolCall = LLMToolCall(
            id: "call_1",
            name: "lookup",
            argumentsJSON: "{\"q\":\"swift\"}",
            extraFields: ["extra_content": .object(["google": .object(["thought_signature": .string("sig_1")])])]
        )
        let turns: [LLMConversationTurn] = [
            .user(text: "Find docs"),
            .assistant(text: "", reasoning: "Need to query docs", toolCalls: [toolCall], thinkingSignature: "anth_sig_99"),
            .toolResult(toolCallId: "call_1", name: "lookup", content: "ok"),
            .user(text: "Summarize"),
        ]
        let schema = LLMToolSchema(name: "lookup", description: "Search docs", inputSchema: .object(["type": .string("object"), "properties": .object([:])]))

        let openAIPayload = RemoteLLMClient.buildOpenAIChatPayload(
            config: openAIConfig,
            model: "o4-mini",
            systemPrompt: "System rules",
            messages: turns,
            tools: [schema]
        )
        XCTAssertEqual(openAIPayload["max_completion_tokens"] as? Int, 4096)
        XCTAssertNil(openAIPayload["max_tokens"])
        XCTAssertNil(openAIPayload["temperature"])
        XCTAssertEqual(openAIPayload["reasoning_effort"] as? String, "high")

        let wireMessages = openAIPayload["messages"] as? [[String: Any]] ?? []
        XCTAssertEqual(wireMessages.first?["role"] as? String, "developer")
        let assistantMsg = wireMessages.first { ($0["role"] as? String) == "assistant" }
        XCTAssertEqual(assistantMsg?["reasoning_content"] as? String, "Need to query docs")
        let wireCalls = assistantMsg?["tool_calls"] as? [[String: Any]]
        let extra = wireCalls?.first?["extra_content"] as? [String: Any]
        XCTAssertNotNil(extra?["google"])

        // OpenAI Responses API payload + ResponsesToolCallAccumulator alias rebinding
        let responsesConfig = AIProviderConfig(
            name: "OpenAI Responses",
            kind: .openAI,
            model: "gpt-5",
            wireFormatOverride: .openAIResponses,
            maxOutputTokens: 2048
        )
        XCTAssertEqual(responsesConfig.resolvedWireFormat, .openAIResponses)
        XCTAssertTrue(responsesConfig.resolvedChatEndpointPreview.hasSuffix("/responses"))
        let respPayload = RemoteLLMClient.buildOpenAIResponsesPayload(
            config: responsesConfig,
            model: "gpt-5",
            systemPrompt: "Be crisp",
            messages: turns,
            tools: [schema]
        )
        XCTAssertEqual(respPayload["instructions"] as? String, "Be crisp")
        XCTAssertEqual(respPayload["max_output_tokens"] as? Int, 2048)
        let inputItems = respPayload["input"] as? [[String: Any]] ?? []
        XCTAssertTrue(inputItems.contains { ($0["type"] as? String) == "function_call" })
        XCTAssertTrue(inputItems.contains { ($0["type"] as? String) == "function_call_output" })

        var acc = ResponsesToolCallAccumulator()
        acc.update(itemID: "fc_1", name: "lookup", arguments: "{\"q\":", appendArguments: true)
        acc.update(itemID: "fc_1", callID: "call_real_7", name: "lookup", arguments: "{\"q\":\"swift\"}", appendArguments: false)
        let finalizedRespCalls = acc.finalize(tools: [schema])
        XCTAssertEqual(finalizedRespCalls.count, 1)
        XCTAssertEqual(finalizedRespCalls[0].id, "call_real_7")
        XCTAssertEqual(finalizedRespCalls[0].decodedJSONValue()["q"]?.string, "swift")

        // Anthropic Messages API: Prompt Caching breakpoints + signed thinking replay + thinking suppresses temperature
        let anthropicConfig = AIProviderConfig(
            name: "Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-20250514",
            additionalBodyFields: ["thinking": .object(["type": .string("enabled"), "budget_tokens": .number(4096)])],
            temperature: 0.5
        )
        let anthPayload = RemoteLLMClient.buildAnthropicPayload(
            config: anthropicConfig,
            model: anthropicConfig.model,
            systemPrompt: "Claude system prompt",
            messages: turns,
            tools: [schema],
            enablePromptCaching: true
        )
        XCTAssertNil(anthPayload["temperature"])
        let sysBlocks = anthPayload["system"] as? [[String: Any]]
        XCTAssertEqual((sysBlocks?.first?["cache_control"] as? [String: String])?["type"], "ephemeral")
        let anthTools = anthPayload["tools"] as? [[String: Any]]
        XCTAssertEqual((anthTools?.last?["cache_control"] as? [String: String])?["type"], "ephemeral")
        let anthMessages = anthPayload["messages"] as? [[String: Any]] ?? []
        let anthAssistant = anthMessages.first { ($0["role"] as? String) == "assistant" }
        let anthBlocks = anthAssistant?["content"] as? [[String: Any]] ?? []
        XCTAssertEqual(anthBlocks.first?["type"] as? String, "thinking")
        XCTAssertEqual(anthBlocks.first?["signature"] as? String, "anth_sig_99")

        // Recursive error extraction
        let nestedErr: [String: Any] = [
            "error": [
                "message": "Provider rate limited",
                "metadata": ["provider": "openrouter"],
            ],
        ]
        let extracted = AIProviderStore.extractStructuredErrorMessage(from: nestedErr)
        XCTAssertTrue(extracted?.contains("Provider rate limited") == true)
        XCTAssertTrue(extracted?.contains("openrouter") == true)
    }

    // MARK: - 4. FoundationModels JSON Schema Sanitizer & Bridge

    func testFoundationModelsSchemaSanitizerHandlesNullableUnionsAndDecodesGenerationSchema() throws {
        let rawMCPStyleSchema: [String: Any] = [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "type": "object",
            "properties": [
                "query": ["type": "string", "description": "Search term"],
                "includeArchived": ["type": ["boolean", "null"], "description": "Optional flag"],
                "limit": [
                    "description": "Max items",
                    "anyOf": [
                        ["type": "integer"],
                        ["type": "null"],
                    ],
                ],
                "mode": ["type": "string", "enum": ["fast", "deep", NSNull()]],
            ],
            "required": ["query", "includeArchived", "limit", "nonexistent"],
        ]

        let sanitized = AssistantFoundationModelsSchemaSanitizer.sanitize(rawMCPStyleSchema, rootTitle: "SearchArgs")
        XCTAssertNil(sanitized["$schema"])
        XCTAssertEqual(sanitized["type"] as? String, "object")
        XCTAssertEqual(sanitized["additionalProperties"] as? Bool, false)
        XCTAssertEqual(sanitized["x-order"] as? [String], ["includeArchived", "limit", "mode", "query"])
        // Nullable & nonexistent fields must be excluded from `required`.
        XCTAssertEqual(sanitized["required"] as? [String], ["query"])

        let props = sanitized["properties"] as? [String: Any]
        XCTAssertEqual((props?["includeArchived"] as? [String: Any])?["type"] as? String, "boolean")
        XCTAssertEqual((props?["limit"] as? [String: Any])?["type"] as? String, "integer")
        XCTAssertEqual((props?["mode"] as? [String: Any])?["enum"] as? [String], ["fast", "deep"])

        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let schemaData = try JSONSerialization.data(withJSONObject: rawMCPStyleSchema)
            let wireSchema = LLMToolSchema(name: "search_docs", description: "Search docs", inputSchemaJSON: schemaData)
            let genSchema = try AssistantFoundationModelsToolProxy.makeGenerationSchema(from: wireSchema)
            XCTAssertNotNil(genSchema)
        }
        #endif
    }

    // MARK: - 5. MCP Persistent Session, Pagination, SSE Resolution & Keychain Headers

    func testMCPSessionReusePaginationAndKeychainHeaderPartitioning() async throws {
        // 5a. Sensitive header partitioning & UserDefaults redaction
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let serverID = UUID()
        let service = AssistantMCPService(
            storageNamespace: suite,
            defaults: defaults,
            storeSensitiveHeadersInKeychain: true
        )
        defer { service.delete(id: serverID) }

        let config = AssistantMCPServerConfig(
            id: serverID,
            name: "Private MCP",
            endpointURL: "https://mcp.example.test/rpc",
            headers: [
                "Authorization": "Bearer super-secret-token",
                "X-API-Key": "secret-key-42",
                "X-Workspace": "prod-eu",
            ]
        )
        service.upsert(config)

        let rawSavedData = try XCTUnwrap(defaults.data(forKey: "\(suite).mcpServers.v1"))
        let rawSavedText = String(decoding: rawSavedData, as: UTF8.self)
        XCTAssertFalse(rawSavedText.contains("super-secret-token"))
        XCTAssertFalse(rawSavedText.contains("secret-key-42"))
        XCTAssertTrue(rawSavedText.contains("prod-eu"))

        // Reloading re-hydrates secret headers from Keychain cleanly.
        let reloaded = AssistantMCPService(
            storageNamespace: suite,
            defaults: defaults,
            storeSensitiveHeadersInKeychain: true
        )
        XCTAssertEqual(reloaded.servers.first?.headers["Authorization"], "Bearer super-secret-token")
        XCTAssertEqual(reloaded.servers.first?.headers["X-Workspace"], "prod-eu")

        // 5b. Relative SSE endpoint resolution & multimodal tool result parsing
        let baseSSE = URL(string: "https://mcp.example.test/v1/sse")!
        XCTAssertEqual(
            AssistantMCPClient.resolveSSEEndpoint("/v1/messages?session=abc", relativeTo: baseSSE)?.absoluteString,
            "https://mcp.example.test/v1/messages?session=abc"
        )
        let multimodalOut = AssistantMCPClient.parseToolCallResult(.object([
            "content": .array([
                .object(["type": .string("text"), "text": .string("Captured screen")]),
                .object(["type": .string("image"), "mimeType": .string("image/png"), "data": .string("AAAA")]),
            ]),
        ]))
        XCTAssertTrue(multimodalOut.text.contains("Captured screen"))
        XCTAssertTrue(multimodalOut.text.contains("MCP Image (image/png"))

        // 5c. Streamable HTTP handshake (`initialize` -> `notifications/initialized`), session reuse, & pagination
        let stateLock = NSLock()
        nonisolated(unsafe) var observedMethods: [String] = []
        nonisolated(unsafe) var observedSessionIDs: [String?] = []

        MockHTTPURLProtocol.handler = { request in
            let body = Self.readBody(from: request)
            let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let method = (json["method"] as? String) ?? ""
            let id = json["id"] as? String
            let params = json["params"] as? [String: Any] ?? [:]
            let incomingSession = request.value(forHTTPHeaderField: "Mcp-Session-Id")

            stateLock.lock()
            observedMethods.append(method)
            observedSessionIDs.append(incomingSession)
            stateLock.unlock()

            let url = request.url!
            switch method {
            case "initialize":
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json", "Mcp-Session-Id": "sess-999"]
                )!
                let payload = try JSONSerialization.data(withJSONObject: [
                    "jsonrpc": "2.0",
                    "id": id ?? "1",
                    "result": ["protocolVersion": "2025-03-26", "capabilities": [:]],
                ])
                return (resp, payload)
            case "notifications/initialized":
                let resp = HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            case "tools/list":
                let cursor = params["cursor"] as? String
                let result: [String: Any] = if cursor == nil {
                    [
                        "tools": [["name": "tool_a", "description": "Page 1"]],
                        "nextCursor": "page2",
                    ]
                } else {
                    [
                        "tools": [["name": "tool_b", "description": "Page 2"]],
                    ]
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                let payload = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id ?? "2", "result": result])
                return (resp, payload)
            case "tools/call":
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                let payload = try JSONSerialization.data(withJSONObject: [
                    "jsonrpc": "2.0",
                    "id": id ?? "3",
                    "result": ["content": [["type": "text", "text": "pong"]]],
                ])
                return (resp, payload)
            default:
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
        }
        defer { MockHTTPURLProtocol.handler = nil }

        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.protocolClasses = [MockHTTPURLProtocol.self]
        let mockSession = URLSession(configuration: urlConfig)
        let mcpClient = AssistantMCPClient(session: mockSession)
        let testServer = AssistantMCPServerConfig(name: "Mock", endpointURL: "https://mock.mcp.local/rpc")

        let tools = try await mcpClient.listTools(server: testServer)
        XCTAssertEqual(tools.map(\.name), ["tool_a", "tool_b"])

        let callOutput = try await mcpClient.callTool(server: testServer, toolName: "tool_a", arguments: [:])
        XCTAssertEqual(callOutput.text, "pong")

        // Verify initialize + notifications/initialized ran only ONCE across listTools + callTool,
        // and subsequent requests reused `Mcp-Session-Id: sess-999`.
        let (methods, sessionIDs) = stateLock.withLock {
            (observedMethods, observedSessionIDs)
        }

        XCTAssertEqual(methods, ["initialize", "notifications/initialized", "tools/list", "tools/list", "tools/call"])
        XCTAssertEqual(sessionIDs.dropFirst().compactMap { $0 }, ["sess-999", "sess-999", "sess-999", "sess-999"])
    }

    // MARK: - 6. Prompt Caching Stabilization, Reply Versions & Interrupted Tool Sanitization

    func testPromptCachingStabilizationReplyVersionsAndInterruptedToolSanitization() throws {
        // 6a. User message timestamp placement & stripping
        let stamped = ConversationContextBuilder.formatUserMessage("Check logs", promptTimestamp: "2026-12-12 02:45")
        XCTAssertTrue(stamped.hasPrefix("<context>\nCurrent Time: 2026-12-12 02:45\n</context>\n\nCheck logs"))
        XCTAssertEqual(ConversationContextBuilder.strippingContextSection(from: stamped), "Check logs")

        let userMsg = AssistantChatMessage(role: .user, text: "Deploy now", promptTimestamp: "2026-12-12 02:45")
        let built = ConversationContextBuilder.build(
            messages: [userMsg],
            baseSystemPrompt: "Static system prompt",
            tools: [],
            tokenBudget: 32_000
        )
        if case let .user(wireText, _, _) = built.turns.first {
            XCTAssertTrue(wireText.contains("Current Time: 2026-12-12 02:45"))
            XCTAssertTrue(wireText.hasSuffix("Deploy now"))
        } else {
            XCTFail("Expected user turn")
        }

        // 6b. Remote provider system prompt omits volatile date string
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let mgr = AssistantManager(
            configuration: AssistantConfiguration(storageNamespace: suite, diskDirectoryURL: tempDir),
            defaults: defaults
        )
        let remoteProvider = AIProviderConfig(name: "Remote OpenAI", kind: .openAI, model: "gpt-4.1-mini")
        try mgr.providerStore.addProvider(remoteProvider, apiKey: "sk-test", makeActive: true)
        mgr.includeDynamicSystemInfo = true
        let remoteSystemPrompt = mgr.buildInstructions(for: mgr.activeConversationID, compactForOnDevice: false)
        XCTAssertFalse(remoteSystemPrompt.contains("Current date:"))
        XCTAssertTrue(remoteSystemPrompt.contains("Active model: gpt-4.1-mini"))

        // 6c. Reply version normalization (count + byte limit) & non-destructive restore
        let oversized = AssistantReplyVersion(text: String(repeating: "A", count: 400_000), reasoning: "long")
        let normalizedOne = AssistantReplyVersion.normalized([oversized], maxCount: 10, maxEncodedBytes: 4096)
        XCTAssertEqual(normalizedOne.count, 1)
        XCTAssertLessThanOrEqual(AssistantReplyVersion.encodedByteCount(of: normalizedOne), 4096)

        let olderVersion = AssistantReplyVersion(
            text: "First draft answer",
            reasoning: "Initial reasoning",
            thinkingDuration: 3.0,
            modelLabel: "gpt-4.1"
        )
        let currentAssistant = AssistantChatMessage(
            role: .assistant,
            text: "Regenerated answer",
            reasoning: "Second reasoning",
            thinkingDuration: 5.0,
            modelLabel: "gpt-4.1",
            previousVersions: [olderVersion]
        )
        let staleRunningTool = AssistantChatMessage(
            role: .toolCall,
            text: "Shell",
            toolExecution: AssistantToolExecution(
                callID: "call_stale",
                toolName: "run_cmd",
                argumentsJSON: "{}",
                status: .running
            )
        )
        let session = AssistantSession(
            conversationID: mgr.activeConversationID,
            messages: [staleRunningTool, currentAssistant],
            manager: mgr
        )
        // Interrupted `.running` tool row was sanitized to `.failed` on init.
        XCTAssertEqual(session.messages.first?.toolExecution?.status, .failed)
        XCTAssertEqual(session.messages.first?.toolExecution?.isError, true)

        // Restoring olderVersion swaps it in and archives "Regenerated answer" into previousVersions.
        session.restorePreviousVersion(id: olderVersion.id, for: currentAssistant.id)
        let restoredMsg = try XCTUnwrap(session.messages.first { $0.id == currentAssistant.id })
        XCTAssertEqual(restoredMsg.text, "First draft answer")
        XCTAssertEqual(restoredMsg.reasoning, "Initial reasoning")
        XCTAssertEqual(restoredMsg.previousVersions.first?.text, "Regenerated answer")
    }

    // MARK: - 7. Externalized Binary Attachment Sidecars

    func testDiskStoreExternalizesBinaryAttachmentsAndHydratesOnReload() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AssistantConversationDiskStore(baseDirectory: tempDir, storageNamespace: "blob.test")
        let convID = UUID()
        let rawImage = Data(repeating: 0xAB, count: 64 * 1024)
        let rawPreview = Data(repeating: 0xCD, count: 4 * 1024)
        let attachment = AssistantAttachment(
            kind: .image,
            name: "architecture.png",
            imageData: rawImage,
            previewImageData: rawPreview,
            mimeType: "image/png"
        )
        let msg = AssistantChatMessage(role: .user, text: "Inspect this diagram", attachments: [attachment])
        let conv = AssistantConversation(id: convID, title: "Diagram Review", messageCount: 1)

        store.saveIndex([conv], immediate: true)
        store.saveMessages([msg], for: convID)
        store.flushPendingWrites()

        // Conversation JSON must stay lightweight (no 64KB Base64 blob embedded inside).
        let jsonData = try Data(contentsOf: store.conversationFileURL(for: convID))
        XCTAssertLessThan(jsonData.count, 4096)

        // Sidecar binary files exist on disk.
        let attFiles = try FileManager.default.contentsOfDirectory(atPath: store.attachmentsDirectoryURL(for: convID).path)
        XCTAssertEqual(attFiles.count, 2)

        // Reloading synchronously & asynchronously hydrates exact image bytes.
        let hydratedSync = store.loadMessages(for: convID)
        XCTAssertEqual(hydratedSync.first?.attachments.first?.imageData, rawImage)
        XCTAssertEqual(hydratedSync.first?.attachments.first?.previewImageData, rawPreview)

        let hydratedAsync = await store.loadMessagesAsync(for: convID)
        XCTAssertEqual(hydratedAsync.first?.attachments.first?.imageData, rawImage)

        // Full-text search matches message prose without loading binary blobs.
        let hits = await store.matchingConversationIDs(query: "diagram", in: [conv])
        XCTAssertTrue(hits.contains(convID))

        // Deleting conversation removes both JSON and sidecar attachments directory.
        store.deleteMessages(for: convID)
        store.flushPendingWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.attachmentsDirectoryURL(for: convID).path))
    }

    // MARK: - 8. Native Markdown Conversation Capture Presets

    func testConversationCaptureRendersRichMarkdownAcrossPresetsAndColorSchemes() throws {
        let richMarkdown = """
        # Architecture Overview

        Here is a summary table:

        | Layer | Responsibility |
        | --- | --- |
        | Kit | Streaming & Tools |
        | UI | Native Markdown |

        ```swift
        struct Demo {
            let value = 42
        }
        ```
        """
        let msgs = [
            AssistantChatMessage(role: .user, text: "Explain the architecture with code and a table."),
            AssistantChatMessage(role: .assistant, text: richMarkdown, modelLabel: "gpt-4.1"),
        ]

        let smallPNG = try XCTUnwrap(
            AssistantConversationCapture.renderPNGData(
                title: "Architecture",
                subtitle: "Snapshot",
                messages: msgs,
                colorScheme: .light,
                preset: .small,
                scale: 1.0
            )
        )
        let largePNG = try XCTUnwrap(
            AssistantConversationCapture.renderPNGData(
                title: "Architecture",
                subtitle: "Snapshot",
                messages: msgs,
                colorScheme: .dark,
                preset: .large,
                scale: 1.0
            )
        )

        func pngWidth(_ data: Data) -> Int {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return 0 }
            return image.width
        }

        XCTAssertEqual(pngWidth(smallPNG), Int(AssistantConversationCapture.LayoutPreset.small.rawValue))
        XCTAssertEqual(pngWidth(largePNG), Int(AssistantConversationCapture.LayoutPreset.large.rawValue))
        XCTAssertGreaterThan(largePNG.count, 2_000)
    }
}
