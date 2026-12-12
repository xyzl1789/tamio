//
//  P2OptimizationTests.swift
//  AssistantKitTests
//
//  Tests covering P2 multimodal support (audio attachments, generated image
//  outputs, multimodal MCP tool results), Markdown-aware citation resolution,
//  Config Exchange JSON bundles, pluggable AssistantLLMBackend +
//  AssistantLocalInferenceQueue, and advanced provider UI codecs.
//

@testable import AssistantKit
@testable import AssistantUI
import Foundation
import XCTest

final class P2OptimizationTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.assistantkit.p2tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assistantkit-p2tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Generates a valid minimal 16 kHz mono 16-bit PCM WAV buffer of `durationSeconds`.
    private func makeMinimalWAVData(durationSeconds: Double = 1.0, sampleRate: UInt32 = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(Double(byteRate) * durationSeconds)
        let riffSize = 36 + dataSize

        var data = Data()
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(riffSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(numChannels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }

    /// Minimal valid 1x1 PNG image bytes.
    private var minimalPNGData: Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")!
    }

    // MARK: - P2.1 Audio Processing, Sidecar Externalization & Wire Payloads

    func testAudioAttachmentProcessingSidecarAndWireEncoding() throws {
        let wavData = makeMinimalWAVData(durationSeconds: 1.0)
        XCTAssertTrue(AssistantAudioProcessor.isAudioData(wavData))
        let detected = AssistantAudioProcessor.detectFormat(data: wavData)
        XCTAssertEqual(detected?.format, "wav")
        XCTAssertEqual(detected?.mimeType, "audio/wav")

        let duration = AssistantAudioProcessor.parseWAVDuration(wavData)
        XCTAssertNotNil(duration)
        XCTAssertEqual(duration ?? 0, 1.0, accuracy: 0.01)

        let attachment = try XCTUnwrap(AssistantAudioProcessor.makeAttachment(from: wavData, name: "clip.wav"))
        XCTAssertEqual(attachment.kind, .audio)
        XCTAssertEqual(attachment.audioFormat, "wav")
        XCTAssertEqual(attachment.mimeType, "audio/wav")
        XCTAssertTrue(attachment.requiresAuditoryInput)
        XCTAssertTrue(attachment.subtitle?.contains("0:01") == true)
        XCTAssertTrue(attachment.subtitle?.contains("WAV") == true)

        // Sidecar externalization and re-hydration
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = AssistantConversationDiskStore(baseDirectory: tempDir)
        let convID = UUID()
        let userMsg = AssistantChatMessage(role: .user, text: "Transcribe this clip", attachments: [attachment])
        store.saveMessages([userMsg], for: convID)
        store.flushPendingWrites()

        let rawJSON = try String(contentsOf: store.conversationFileURL(for: convID), encoding: .utf8)
        XCTAssertTrue(rawJSON.contains(".audio.bin"))
        XCTAssertFalse(rawJSON.contains(wavData.base64EncodedString()))

        let hydrated = store.loadMessages(for: convID)
        XCTAssertEqual(hydrated.count, 1)
        XCTAssertEqual(hydrated[0].attachments.first?.audioData, wavData)

        // Capability inference
        XCTAssertTrue(AssistantModelCapabilities.inferred(modelID: "gpt-4o-audio-preview", providerKind: .openAI).contains(.auditory))
        XCTAssertTrue(AssistantModelCapabilities.inferred(modelID: "gemini-2.5-flash", providerKind: .gemini).contains(.auditory))
        XCTAssertFalse(AssistantModelCapabilities.inferred(modelID: "deepseek-chat", providerKind: .deepSeek).contains(.auditory))

        // OpenAI Chat Completions & Responses API `input_audio` payloads
        let audioTurn = LLMConversationTurn.user(
            text: "What did I say?",
            images: [],
            audio: [LLMAudioAttachment(data: wavData, format: "wav")]
        )
        let chatConfig = AIProviderConfig(name: "OpenAI", kind: .openAI, model: "gpt-4o-audio-preview")
        let chatPayload = RemoteLLMClient.buildOpenAIChatPayload(
            config: chatConfig,
            model: chatConfig.model,
            systemPrompt: "",
            messages: [audioTurn],
            tools: []
        )
        let wireMsgs = try XCTUnwrap(chatPayload["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(wireMsgs.first?["content"] as? [[String: Any]])
        let audioPart = try XCTUnwrap(parts.first(where: { ($0["type"] as? String) == "input_audio" }))
        let inputAudio = try XCTUnwrap(audioPart["input_audio"] as? [String: Any])
        XCTAssertEqual(inputAudio["format"] as? String, "wav")
        XCTAssertEqual(inputAudio["data"] as? String, wavData.base64EncodedString())

        let responsesPayload = RemoteLLMClient.buildOpenAIResponsesPayload(
            config: chatConfig,
            model: chatConfig.model,
            systemPrompt: "",
            messages: [audioTurn],
            tools: []
        )
        let inputItems = try XCTUnwrap(responsesPayload["input"] as? [[String: Any]])
        let respParts = try XCTUnwrap(inputItems.first?["content"] as? [[String: Any]])
        XCTAssertTrue(respParts.contains(where: { ($0["type"] as? String) == "input_audio" }))
    }

    // MARK: - P2.1 Generated Images & Multimodal MCP Tool Results

    func testGeneratedImageParsingAndMultimodalMCPToolOutput() throws {
        let png = minimalPNGData
        let b64 = png.base64EncodedString()

        // 1. OpenAI Chat Completions `delta.images` (data URL + b64_json)
        let chatDelta: [String: Any] = [
            "images": [
                ["image_url": ["url": "data:image/png;base64,\(b64)"]],
                ["b64_json": b64, "mime_type": "image/jpeg"],
            ],
        ]
        let chatImages = RemoteLLMClient.parseGeneratedImages(fromChatDelta: chatDelta)
        XCTAssertEqual(chatImages.count, 2)
        XCTAssertEqual(chatImages[0].data, png)
        XCTAssertEqual(chatImages[0].mimeType, "image/png")
        XCTAssertEqual(chatImages[1].mimeType, "image/jpeg")

        // 2. OpenAI Responses API `image_generation_call`
        let responsesItem: [String: Any] = [
            "type": "image_generation_call",
            "id": "ig_123",
            "output_format": "webp",
            "result": b64,
        ]
        let respImg = try XCTUnwrap(RemoteLLMClient.parseGeneratedImage(fromResponsesItem: responsesItem))
        XCTAssertEqual(respImg.data, png)
        XCTAssertEqual(respImg.mimeType, "image/webp")

        // 3. MCP multimodal tool result parsing
        let wavData = makeMinimalWAVData(durationSeconds: 0.25)
        let mcpResult: AssistantJSONValue = .object([
            "isError": .bool(false),
            "content": .array([
                .object(["type": .string("text"), "text": .string("Captured chart")]),
                .object(["type": .string("image"), "mimeType": .string("image/png"), "data": .string(b64)]),
                .object(["type": .string("audio"), "mimeType": .string("audio/wav"), "data": .string(wavData.base64EncodedString())]),
                .object(["type": .string("resource"), "resource": .object(["uri": .string("https://example.com/report"), "text": .string("Report")])]),
            ]),
        ])
        let toolOutput = AssistantMCPClient.parseToolCallResult(mcpResult)
        XCTAssertFalse(toolOutput.isError)
        XCTAssertEqual(toolOutput.images.count, 1)
        XCTAssertEqual(toolOutput.images[0].data, png)
        XCTAssertEqual(toolOutput.audio.count, 1)
        XCTAssertEqual(toolOutput.audio[0].format, "wav")
        XCTAssertEqual(toolOutput.references, ["https://example.com/report"])

        // 4. Multimodal tool attachment forwarding + Anthropic strict role merging
        let groupID = UUID()
        let toolAttachment = AssistantAttachment(kind: .image, name: "chart.png", imageData: png, mimeType: "image/png")
        let messages: [AssistantChatMessage] = [
            AssistantChatMessage(role: .user, text: "Render chart"),
            AssistantChatMessage(
                role: .toolCall,
                text: "render_chart",
                turnGroupID: groupID,
                toolExecution: AssistantToolExecution(
                    callID: "call_1",
                    toolName: "render_chart",
                    argumentsJSON: "{}",
                    output: "Done",
                    turnGroupID: groupID
                ),
                attachments: [toolAttachment]
            ),
        ]
        let prepared = ConversationContextBuilder.build(
            messages: messages,
            baseSystemPrompt: "System",
            tools: [],
            tokenBudget: 32_000,
            includeUserMessageTimestamps: false
        )
        let anthropicConfig = AIProviderConfig(name: "Claude", kind: .anthropic, model: "claude-sonnet-4-20250514")
        let anthropicPayload = RemoteLLMClient.buildAnthropicPayload(
            config: anthropicConfig,
            model: anthropicConfig.model,
            systemPrompt: "System",
            messages: prepared.turns,
            tools: [],
            enablePromptCaching: false
        )
        let wireMsgs = try XCTUnwrap(anthropicPayload["messages"] as? [[String: Any]])
        // Must NOT have two consecutive user turns after tool_result — merged into a single user message!
        XCTAssertEqual(wireMsgs.map { $0["role"] as? String }, ["user", "assistant", "user"])
        let lastBlocks = try XCTUnwrap(wireMsgs.last?["content"] as? [[String: Any]])
        XCTAssertTrue(lastBlocks.contains(where: { ($0["type"] as? String) == "tool_result" }))
        XCTAssertTrue(lastBlocks.contains(where: { ($0["type"] as? String) == "image" }))
    }

    // MARK: - P2.2 Markdown-Aware Citation Resolver

    func testCitationResolverSkipsCodeAndMathAndPreservesFootnotes() {
        let refs: [Int: String] = [
            1: "https://swift.org/docs",
            2: "https://developer.apple.com/documentation/swift(v6)",
        ]
        let input = """
        See official guide [^1] and combined refs [^1, 2] plus [^1, ^2].
        Already linked [^1](https://existing.example) stays intact.
        Hallucinated ref [^99] and [^src_ghost].
        Real footnote stays [^note].

        Inline code `[^1]` and math $a[^1] + b$ and \\(c[^2]\\) stay untouched.

        ```swift
        // Code block [^1] and [^99]
        ```

        $$
        x[^1] = y[^99]
        $$

        \\[
        z[^2]
        \\]

        [^note]: Real footnote definition stays intact.
        """

        let resolved = AssistantCitationResolver.resolve(in: input, references: refs)
        XCTAssertTrue(resolved.contains("See official guide [^1](https://swift.org/docs)"))
        XCTAssertTrue(resolved.contains("[^1](https://swift.org/docs) [^2](https://developer.apple.com/documentation/swift%28v6%29)"))
        XCTAssertTrue(resolved.contains("Already linked [^1](https://existing.example) stays intact."))
        XCTAssertFalse(resolved.contains("[^99]."))
        XCTAssertFalse(resolved.contains("[^src_ghost]"))
        XCTAssertTrue(resolved.contains("Real footnote stays [^note]."))
        XCTAssertTrue(resolved.contains("[^note]: Real footnote definition stays intact."))
        // Protected ranges untouched
        XCTAssertTrue(resolved.contains("`[^1]`"))
        XCTAssertTrue(resolved.contains("$a[^1] + b$"))
        XCTAssertTrue(resolved.contains("\\(c[^2]\\)"))
        XCTAssertTrue(resolved.contains("// Code block [^1] and [^99]"))
        XCTAssertTrue(resolved.contains("x[^1] = y[^99]"))
        XCTAssertTrue(resolved.contains("z[^2]"))
    }

    // MARK: - P2.3 Config Exchange Bundle

    @MainActor
    func testConfigExchangeBundleRedactionAndRoundTripImport() async throws {
        let tempDir1 = try makeTempDir()
        let tempDir2 = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: tempDir1)
            try? FileManager.default.removeItem(at: tempDir2)
        }
        let (defaults1, suite1) = makeIsolatedDefaults()
        let (defaults2, suite2) = makeIsolatedDefaults()
        defer {
            defaults1.removePersistentDomain(forName: suite1)
            defaults2.removePersistentDomain(forName: suite2)
        }

        let sourceManager = AssistantManager(
            configuration: AssistantConfiguration(storageNamespace: suite1, diskDirectoryURL: tempDir1),
            mcpService: AssistantMCPService(storageNamespace: suite1, defaults: defaults1, storeSensitiveHeadersInKeychain: false),
            defaults: defaults1
        )

        let provider = AIProviderConfig(
            id: "prov-exchange-1",
            name: "OpenAI Responses",
            kind: .openAI,
            model: "o4-mini",
            wireFormatOverride: .openAIResponses,
            customHeaders: [
                "HTTP-Referer": "https://example.app",
                "Authorization": "Bearer secret-header-value",
            ],
            additionalBodyFields: ["reasoning_effort": .string("high")],
            temperature: 0.7,
            maxOutputTokens: 4096
        )
        try sourceManager.providerStore.addProvider(provider, apiKey: "sk-super-secret", makeActive: true)

        let mcpServer = AssistantMCPServerConfig(
            id: UUID(),
            name: "Docs MCP",
            endpointURL: "https://mcp.example.com/rpc",
            transport: .streamableHTTP,
            headers: [
                "X-Client": "AssistantKit",
                "X-API-Key": "mcp-secret-key",
            ]
        )
        sourceManager.mcpService.upsert(mcpServer)

        let customTemplate = AssistantChatTemplate(
            name: "SQL Expert",
            icon: "🗄️",
            systemPrompt: "Write safe parameterized SQL."
        )
        sourceManager.templateStore.upsert(customTemplate)

        // 1. Default redacted export strips API keys & sensitive headers
        let redacted = await sourceManager.exportConfigBundle(includeSecrets: false)
        XCTAssertFalse(redacted.includesSecrets)
        XCTAssertTrue(redacted.providerAPIKeys.isEmpty)
        XCTAssertEqual(redacted.providers.count, 1)
        XCTAssertEqual(redacted.providers[0].wireFormatOverride, .openAIResponses)
        XCTAssertEqual(redacted.providers[0].customHeaders, ["HTTP-Referer": "https://example.app"])
        XCTAssertEqual(redacted.providers[0].additionalBodyFields, ["reasoning_effort": .string("high")])
        XCTAssertEqual(redacted.mcpServers.count, 1)
        XCTAssertEqual(redacted.mcpServers[0].headers, ["X-Client": "AssistantKit"])
        XCTAssertEqual(redacted.templates.count, 1)

        // 2. Opt-in export includes secrets and round-trips through JSON
        let withSecrets = await sourceManager.exportConfigBundle(includeSecrets: true)
        XCTAssertTrue(withSecrets.includesSecrets)
        XCTAssertEqual(withSecrets.providerAPIKeys["prov-exchange-1"], "sk-super-secret")
        XCTAssertEqual(withSecrets.providers[0].customHeaders["Authorization"], "Bearer secret-header-value")
        XCTAssertEqual(withSecrets.mcpServers[0].headers["X-API-Key"], "mcp-secret-key")

        let jsonString = try withSecrets.encodeJSONString()
        let decoded = try AssistantConfigExchangeBundle.decodeJSONString(jsonString)
        XCTAssertEqual(decoded.providers.first?.wireFormatOverride, .openAIResponses)
        XCTAssertEqual(decoded.providers.first?.temperature, 0.7)
        XCTAssertEqual(decoded.providers.first?.maxOutputTokens, 4096)
        XCTAssertEqual(decoded.providerAPIKeys["prov-exchange-1"], "sk-super-secret")

        // 3. Import into fresh manager
        let destManager = AssistantManager(
            configuration: AssistantConfiguration(storageNamespace: suite2, diskDirectoryURL: tempDir2),
            mcpService: AssistantMCPService(storageNamespace: suite2, defaults: defaults2, storeSensitiveHeadersInKeychain: false),
            defaults: defaults2
        )
        let summary = try destManager.importConfigBundle(decoded, replaceExisting: true)
        XCTAssertEqual(summary.importedProviders, 1)
        XCTAssertEqual(summary.importedMCPServers, 1)
        XCTAssertEqual(summary.importedTemplates, 1)

        // 4. Updating with a redacted bundle preserves existing local Keychain API key & secret headers
        var updatedRedacted = redacted
        updatedRedacted.providers[0].name = "OpenAI Responses Updated"
        let updateSummary = try destManager.importConfigBundle(updatedRedacted, replaceExisting: true)
        XCTAssertEqual(updateSummary.updatedProviders, 1)
        let updatedProvider = try XCTUnwrap(destManager.providerStore.provider(id: "prov-exchange-1"))
        XCTAssertEqual(updatedProvider.name, "OpenAI Responses Updated")
        XCTAssertEqual(updatedProvider.customHeaders["Authorization"], "Bearer secret-header-value")
        let preservedKey = await destManager.providerStore.apiKeyAsync(for: "prov-exchange-1")
        XCTAssertEqual(preservedKey, "sk-super-secret")

        // 5. Importing with replaceExisting: false clones instead of overwriting
        let cloneSummary = try destManager.importConfigBundle(redacted, replaceExisting: false)
        XCTAssertEqual(cloneSummary.importedProviders, 1)
        XCTAssertEqual(destManager.providerStore.providers.count, 2)

        // 6. Rejects future schemaVersion
        let futureJSON = #"{"schemaVersion": 99, "providers": []}"#
        XCTAssertThrowsError(try AssistantConfigExchangeBundle.decodeJSONString(futureJSON)) { err in
            XCTAssertEqual(err as? AssistantConfigExchangeError, .unsupportedSchemaVersion(99))
        }
    }

    // MARK: - P2.4 Local Inference Queue

    func testLocalInferenceQueueSerialOrderingCancellationAndOffload() async throws {
        let state = QueueProbe()
        let queue = AssistantLocalInferenceQueue {
            await state.recordOffload()
        }

        // Acquire first permit
        let p1 = try await queue.acquire()
        let busyNow = await queue.isBusy
        XCTAssertTrue(busyNow)

        // Queue waiter #2 (will be cancelled) and waiter #3 (must run after p1 releases)
        let cancelledTask = Task {
            try await queue.run {
                await state.appendOrder("waiter2")
            }
        }
        try await Task.sleep(for: .milliseconds(30))

        let thirdTask = Task {
            try await queue.run {
                await state.appendOrder("waiter3")
            }
        }
        try await Task.sleep(for: .milliseconds(30))
        let queuedBeforeCancel = await queue.queuedCount
        XCTAssertEqual(queuedBeforeCancel, 2)

        cancelledTask.cancel()
        do {
            try await cancelledTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }

        // Start cooperative offload while queue is still busy — must wait until p1 & waiter3 finish
        let offloadTask = Task {
            await queue.requestOffload()
        }
        try await Task.sleep(for: .milliseconds(30))
        let offloadedEarly = await state.didOffload
        XCTAssertFalse(offloadedEarly)

        await queue.release(p1)
        try await thirdTask.value
        await offloadTask.value

        let order = await state.order
        XCTAssertEqual(order, ["waiter3"])
        let offloadedAfter = await state.didOffload
        XCTAssertTrue(offloadedAfter)
    }

    // MARK: - P2.4 Custom Backend End-to-End Through Session (Tools + Citations + Generated Images)

    @MainActor
    func testCustomLLMBackendEndToEndThroughSessionWithCitationsAndGeneratedImage() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let searchTool = MockSearchTool()
        let manager = AssistantManager(
            configuration: AssistantConfiguration(storageNamespace: suite, diskDirectoryURL: tempDir),
            defaults: defaults
        )
        manager.dynamicToolsProvider = { _, _ in [searchTool] }

        let backend = MockLocalBackend(generatedImage: LLMImageAttachment(data: minimalPNGData, mimeType: "image/png"))
        manager.registerBackend(backend)

        let localProvider = AIProviderConfig(
            id: "local-mlx-test",
            name: "Local MLX",
            kind: .ollama,
            model: "qwen3-8b-local",
            customBackendID: backend.id
        )
        try manager.providerStore.addProvider(localProvider, apiKey: nil, makeActive: true)
        XCTAssertTrue(manager.activeModelCapabilities().contains(.visual))
        XCTAssertTrue(manager.activeModelCapabilities().contains(.auditory))

        let session = manager.activeSession
        session.send("Look up Swift concurrency docs and sketch an icon")

        // Wait for streaming turn to finish
        for _ in 0 ..< 100 {
            if !session.isStreaming, session.messages.contains(where: { $0.role == .assistant && !$0.attachments.isEmpty }) {
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }

        XCTAssertFalse(session.isStreaming)
        XCTAssertEqual(session.linkedReferences[1], "https://swift.org/concurrency")

        let finalAssistant = try XCTUnwrap(session.messages.last(where: { $0.role == .assistant }))
        XCTAssertTrue(finalAssistant.text.contains("[^1](https://swift.org/concurrency)"))
        XCTAssertFalse(finalAssistant.text.contains("[^99]"))
        XCTAssertEqual(finalAssistant.attachments.count, 1)
        XCTAssertEqual(finalAssistant.attachments[0].kind, .image)
        XCTAssertEqual(finalAssistant.attachments[0].imageData, minimalPNGData)
        XCTAssertEqual(finalAssistant.tokenUsage, LLMTokenUsage(promptTokens: 128, completionTokens: 24))
        XCTAssertEqual(session.lastTokenUsage, LLMTokenUsage(promptTokens: 128, completionTokens: 24))
        XCTAssertEqual(session.lastEstimatedTokens, 128)
    }

    // MARK: - Token Usage Formatting, Live Streaming Images & UI Helpers

    func testTokenUsageFormattingAndLiveStreamingImageTranscriptTail() throws {
        let usage = LLMTokenUsage(promptTokens: 12_000, completionTokens: 450, cachedTokens: 9_600)
        let summary = usage.compactSummaryText
        XCTAssertTrue(summary.contains("12.0K in"))
        XCTAssertTrue(summary.contains("450 out"))
        XCTAssertTrue(summary.contains("9.6K cached (80%)"))

        // Backward-compatible AssistantChatMessage decoding with and without tokenUsage
        let withUsage = AssistantChatMessage(role: .assistant, text: "Done", tokenUsage: usage)
        let encoded = try JSONEncoder().encode(withUsage)
        let decoded = try JSONDecoder().decode(AssistantChatMessage.self, from: encoded)
        XCTAssertEqual(decoded.tokenUsage, usage)

        // Live streaming image attachment renders immediately even before prose arrives
        let settled = AssistantTranscriptBuilder.buildSettled(messages: [], showsInlineSteps: false)
        let liveImg = AssistantAttachment(kind: .image, name: "gen.png", imageData: minimalPNGData, mimeType: "image/png")
        let tail = AssistantTranscriptBuilder.buildLiveTail(
            from: settled,
            isStreaming: true,
            streamText: "",
            streamReasoning: "",
            streamThinkingDuration: 0,
            activeToolStatus: nil,
            showsInlineSteps: false,
            streamAttachments: [liveImg]
        )
        let hasLiveAssistantImage = tail.contains { entry in
            if case let .assistantMessage(msg, isStreaming) = entry {
                return isStreaming && msg.attachments.count == 1 && msg.isPlaceholderText
            }
            return false
        }
        XCTAssertTrue(hasLiveAssistantImage)

        // LayoutPreset & MCP transport display helpers
        XCTAssertEqual(AssistantConversationCapture.LayoutPreset.small.widthBadgeText, "380pt")
        XCTAssertEqual(AssistantConversationCapture.LayoutPreset.medium.widthBadgeText, "680pt")
        XCTAssertEqual(AssistantConversationCapture.LayoutPreset.large.widthBadgeText, "1200pt")
        XCTAssertEqual(AssistantMCPTransport.streamableHTTP.shortBadgeText, "HTTP")
        XCTAssertEqual(AssistantMCPTransport.sse.shortBadgeText, "SSE")
    }

    // MARK: - Provider Settings UI Codecs

    func testProviderAdvancedConfigUICodecs() throws {
        let rows = AIProviderHeaderRow.from(["Z-Header": "two", "A-Header": "one"])
        XCTAssertEqual(rows.map(\.key), ["A-Header", "Z-Header"])

        let dict = AIProviderHeaderRow.toDictionary([
            AIProviderHeaderRow(key: "  HTTP-Referer ", value: " https://example.com "),
            AIProviderHeaderRow(key: "   ", value: "ignored"),
        ])
        XCTAssertEqual(dict, ["HTTP-Referer": "https://example.com"])

        // JSON codec
        let valid = AIProviderBodyFieldsJSONCodec.parse(#"{"reasoning_effort": "high", "seed": 42}"#)
        switch valid {
        case let .success(fields):
            XCTAssertEqual(fields["reasoning_effort"]?.string, "high")
            XCTAssertEqual(fields["seed"]?.int, 42)
            let encoded = AIProviderBodyFieldsJSONCodec.encode(fields)
            XCTAssertTrue(encoded.contains("reasoning_effort"))
        case let .failure(err):
            XCTFail("Expected valid JSON object, got: \(err)")
        }

        XCTAssertEqual(try AIProviderBodyFieldsJSONCodec.parse("   ").get(), [:])

        if case .success = AIProviderBodyFieldsJSONCodec.parse("[1, 2, 3]") {
            XCTFail("Arrays should be rejected as top-level body fields")
        }
        if case .success = AIProviderBodyFieldsJSONCodec.parse("{broken") {
            XCTFail("Malformed JSON should be rejected")
        }

        XCTAssertEqual(AIProviderBodyFieldsJSONCodec.parseOptionalDouble("2.9", clampedTo: 0.0 ... 2.0), 2.0)
        XCTAssertEqual(AIProviderBodyFieldsJSONCodec.parseOptionalDouble("0.5", clampedTo: 0.0 ... 2.0), 0.5)
        XCTAssertNil(AIProviderBodyFieldsJSONCodec.parseOptionalDouble("", clampedTo: 0.0 ... 2.0))
        XCTAssertEqual(AIProviderBodyFieldsJSONCodec.parseOptionalPositiveInt("4096"), 4096)
        XCTAssertNil(AIProviderBodyFieldsJSONCodec.parseOptionalPositiveInt("0"))
    }
}

// MARK: - Test Doubles

private actor QueueProbe {
    var order: [String] = []
    var didOffload = false

    func appendOrder(_ item: String) { order.append(item) }
    func recordOffload() { didOffload = true }
}

private final class MockSearchTool: AssistantTool {
    let functionName = "mock_web_search"
    let displayName = "Mock Search"
    let activeStatusText = "Searching…"
    let systemImage = "magnifyingglass"
    let groupID = "general"
    let access: AssistantToolAccess = .readOnly

    var schema: LLMToolSchema {
        LLMToolSchema(
            name: functionName,
            description: "Returns a Swift doc URL reference.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object(["query": .object(["type": .string("string")])]),
            ])
        )
    }

    func execute(
        _ arguments: AssistantToolArguments,
        context: AssistantToolContext
    ) async throws -> AssistantToolOutput {
        AssistantToolOutput(
            text: "Found Swift Concurrency documentation at reference [1].",
            references: ["https://swift.org/concurrency"]
        )
    }
}

private final class MockLocalBackend: AssistantLLMBackend, @unchecked Sendable {
    let id = "mock.local.mlx"
    let displayName = "Mock Local MLX"
    private let queue = AssistantLocalInferenceQueue()
    private let generatedImage: LLMImageAttachment
    private let roundLock = NSLock()
    private var roundCount = 0

    init(generatedImage: LLMImageAttachment) {
        self.generatedImage = generatedImage
    }

    func capabilities(for modelID: String) -> AssistantModelCapabilities {
        [.visual, .auditory, .tools, .reasoning]
    }

    func streamCompletion(
        request: AssistantLLMBackendRequest,
        onEvent: @escaping @Sendable (AssistantLLMBackendEvent) async -> Void
    ) async throws {
        try await queue.run {
            let currentRound: Int = self.roundLock.withLock {
                self.roundCount += 1
                return self.roundCount
            }
            if currentRound == 1 {
                await onEvent(.reasoningDelta("Need to check docs first."))
                await onEvent(.toolCall(LLMToolCall(
                    id: "call_local_1",
                    name: "mock_web_search",
                    argumentsJSON: #"{"query":"swift concurrency"}"#
                )))
            } else {
                await onEvent(.textDelta("Swift concurrency is covered in [^1] and ignore [^99]."))
                await onEvent(.imageGenerated(self.generatedImage))
                await onEvent(.usage(LLMTokenUsage(promptTokens: 128, completionTokens: 24)))
            }
        }
    }
}
