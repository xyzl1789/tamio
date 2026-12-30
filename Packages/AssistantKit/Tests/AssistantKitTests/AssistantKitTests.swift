@testable import AssistantKit
@testable import AssistantUI
import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers
import XCTest
#if os(macOS)
    import AppKit
    import SwiftUI
#endif

@MainActor
final class AssistantKitTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "AssistantKitTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AssistantKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testToolReasonInjectionAndStripping() {
        let schema = LLMToolSchema(
            name: "read_file",
            description: "Read a file",
            inputSchema: [
                "type": "object",
                "properties": [
                    "path": ["type": "string"],
                ],
                "required": ["path"],
            ]
        )

        let augmented = AssistantToolReason.adding(to: schema)
        XCTAssertNotNil(augmented)
        let jsonVal = augmented?.inputSchemaJSONValue()
        XCTAssertNotNil(jsonVal?["properties"]?["reason"])

        let split = AssistantToolReason.split(#"{"path":"/etc/hosts","reason":"Inspect host mapping"}"#)
        XCTAssertEqual(split.reason, "Inspect host mapping")
        XCTAssertFalse(split.arguments.contains("reason"))
        let cleaned = AssistantToolArguments(json: split.arguments).decodedJSONValue()
        XCTAssertEqual(cleaned["path"]?.string, "/etc/hosts")
    }

    func testToolArgumentOrderPreservesSchemaThenWireKeys() {
        let raw = #"{"extra_b":2,"path":"/tmp","extra_a":1,"reason":"Why"}"#
        let ordered = AssistantToolArgumentOrder.order(schema: ["reason", "path"], arguments: raw)
        XCTAssertEqual(ordered, ["reason", "path", "extra_b", "extra_a"])
    }

    func testToolSetSnapshotsAndStripsNullValues() {
        final class EchoTool: AssistantTool, @unchecked Sendable {
            let functionName = "echo"
            let displayName = "Echo"
            let activeStatusText = "Echoing…"
            let systemImage = "terminal"
            let groupID = "ops"
            let access: AssistantToolAccess = .readOnly
            let argumentOrder = ["reason", "text"]
            let schema = LLMToolSchema(
                name: "echo",
                description: "Echo text",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string"],
                        "flag": ["type": "string"],
                    ],
                    "required": ["text"],
                ]
            )
            func execute(_ arguments: AssistantToolArguments, context _: AssistantToolContext) async throws -> AssistantToolOutput {
                AssistantToolOutput(text: arguments.decodedJSONValue()["text"]?.string ?? "")
            }
        }

        let toolSet = AssistantToolSet(tools: [EchoTool()], injectReason: true)
        let call = LLMToolCall(id: "call_1", name: "echo", argumentsJSON: #"{"reason":"Verify","text":"hello","flag":null}"#)
        let resolved = toolSet.resolve(call)
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.reason, "Verify")
        XCTAssertEqual(resolved?.arguments.decodedJSONValue()["text"]?.string, "hello")
        XCTAssertNil(resolved?.arguments.decodedJSONValue()["flag"])
    }

    func testApprovalGateApproveAndCancellationDenial() async {
        let gate = AssistantApprovalGate()
        var resolvedEvents: [AssistantApprovalDecision] = []
        gate.onResolveDecision = { _, decision in
            resolvedEvents.append(decision)
        }

        let convID = UUID()
        let req = AssistantApprovalRequest(
            conversationID: convID,
            client: "TestApp",
            toolName: "run_script",
            title: "Run cleanup",
            detail: "rm -rf /tmp/cache",
            risk: AssistantRiskAssessment(level: .destructive, reasons: ["Deletes directory"])
        )

        let waitTask = Task { @MainActor in
            await gate.request(req)
        }
        await Task.yield()
        XCTAssertTrue(gate.hasPendingRequest)
        gate.resolve(req.id, with: .approve)
        let decision = await waitTask.value
        XCTAssertEqual(decision, .approve)
        XCTAssertEqual(resolvedEvents, [.approve])
        XCTAssertFalse(gate.hasPendingRequest)

        let cancelTask = Task { @MainActor in
            await gate.request(req)
        }
        await Task.yield()
        XCTAssertTrue(gate.hasPendingRequest)
        cancelTask.cancel()
        let cancelledDecision = await cancelTask.value
        XCTAssertEqual(cancelledDecision, .deny)
        XCTAssertFalse(gate.hasPendingRequest)
    }

    func testContextBuilderCompactionAndBudgetPruning() {
        let u1 = AssistantChatMessage(role: .user, text: "Old turn question")
        let a1 = AssistantChatMessage(role: .assistant, text: "Old turn answer")
        let u2 = AssistantChatMessage(role: .user, text: "Latest question")

        let prepared = ConversationContextBuilder.build(
            messages: [u1, a1, u2],
            baseSystemPrompt: "Base instructions",
            tools: [],
            tokenBudget: 8000,
            compactedSummary: "Earlier summary facts.",
            compactedUpToMessageID: a1.id
        )

        XCTAssertTrue(prepared.didCompact)
        XCTAssertTrue(prepared.systemPrompt.contains("Earlier summary facts."))
        XCTAssertEqual(prepared.turns.count, 1)
    }

    func testTranscriptBuilderOperationCardsAndOutputPreview() {
        let longOutput = (1 ... 100).map { "line \($0)" }.joined(separator: "\n")
        let exec = AssistantToolExecution(
            callID: "c1",
            toolName: "run_command",
            argumentsJSON: #"{"command":"uptime","sudo":true,"targets":["prod-1","prod-2"]}"#,
            reason: "Check load",
            output: longOutput,
            isError: false,
            status: .succeeded,
            targets: ["prod-1", "prod-2"],
            durationMs: 42
        )
        let msgs = [
            AssistantChatMessage(role: .user, text: "Check server load"),
            AssistantChatMessage(role: .toolCall, text: "Run command", toolExecution: exec),
            AssistantChatMessage(role: .assistant, text: "Load is healthy."),
        ]

        let settled = AssistantTranscriptBuilder.buildSettled(
            messages: msgs,
            showsInlineSteps: true,
            operationToolNames: ["run_command"]
        )
        let summaries = settled.entries.compactMap { entry -> AssistantActivitySummary? in
            if case let .activity(s) = entry { return s }
            return nil
        }
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].operations.count, 1)
        let op = summaries[0].operations[0]
        XCTAssertTrue(op.elevated)
        XCTAssertEqual(op.targets, ["prod-1", "prod-2"])
        let preview = op.outputPreview(maxLines: 10)
        XCTAssertEqual(preview.remainingLines, 90)
    }

    func testSkillMDParserAndStoreLifecycle() {
        let markdown = """
        ---
        name: Disk Check
        description: Check mounted filesystem free space
        version: 1.2.0
        category: storage
        ---

        Run `df -h` and verify usage stays under 85%.
        """
        let parsed = SkillMDParser.parse(markdown)
        XCTAssertEqual(parsed.name, "Disk Check")
        XCTAssertEqual(parsed.category, "storage")
        XCTAssertEqual(parsed.version, "1.2.0")
        XCTAssertTrue(parsed.body.contains("df -h"))

        let rawURL = SkillMDParser.resolveRawURL("https://github.com/owner/repo/blob/main/skills/disk/SKILL.md")
        XCTAssertEqual(rawURL?.absoluteString, "https://raw.githubusercontent.com/owner/repo/main/skills/disk/SKILL.md")

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AssistantSkillStore(
            storageNamespace: suite,
            builtInSkills: [],
            categories: [AssistantSkillCategoryDescriptor(id: "storage", displayName: "Storage")],
            defaults: defaults
        )
        let imported = store.importFromMarkdown(markdown)
        XCTAssertEqual(imported.category, "storage")
        XCTAssertEqual(store.enabledSkills.count, 1)
        store.toggleEnabled(id: imported.id)
        XCTAssertTrue(store.enabledSkills.isEmpty)
        store.deleteSkill(id: imported.id)
        XCTAssertTrue(store.skills.isEmpty)
    }

    func testLegacyJSONDecodingCompatibility() throws {
        let convJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "Legacy Chat",
          "targetScope": { "hosts": ["web-01"] }
        }
        """
        let conv = try JSONDecoder().decode(AssistantConversation.self, from: Data(convJSON.utf8))
        XCTAssertEqual(conv.customMetadata["targetScope"]?["hosts"]?.array?.first?.string, "web-01")

        let execJSON = """
        {
          "callID": "call_1",
          "toolName": "run_command",
          "argumentsJSON": "{}",
          "output": "ok",
          "isError": false,
          "status": "succeeded",
          "targetHosts": ["db-01"],
          "durationMs": 12
        }
        """
        let exec = try JSONDecoder().decode(AssistantToolExecution.self, from: Data(execJSON.utf8))
        XCTAssertEqual(exec.targets, ["db-01"])

        let attJSON = """
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "kind": "terminalSnapshot",
          "name": "session.log",
          "textContent": "hello"
        }
        """
        let att = try JSONDecoder().decode(AssistantAttachment.self, from: Data(attJSON.utf8))
        XCTAssertEqual(att.kind, .contextSnapshot)
    }

    func testAssistantManagerCRUDAndSearch() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = AssistantConfiguration(
            appName: "TestApp",
            assistantName: "Test AI",
            storageNamespace: suite,
            diskDirectoryName: "TestAssistant",
            diskDirectoryURL: tempDir
        )
        let manager = AssistantManager(configuration: config, defaults: defaults)
        let firstID = manager.activeConversationID

        manager.renameConversation(firstID, title: "Kubernetes Audit", icon: "☸️")
        manager.togglePin(firstID)
        XCTAssertTrue(manager.conversation(id: firstID)?.isPinned == true)

        let second = manager.createNewConversation(customMetadata: ["env": .string("staging")])
        XCTAssertEqual(manager.conversations.count, 2)
        XCTAssertEqual(manager.activeConversationID, second.id)

        let searchMatches = await manager.searchConversationIDs(query: "Kubernetes")
        XCTAssertEqual(searchMatches, [firstID])

        let copy = manager.duplicateConversation(firstID)
        XCTAssertNotNil(copy)
        XCTAssertEqual(manager.conversations.count, 3)

        manager.eraseAllConversations()
        XCTAssertEqual(manager.conversations.count, 1)
    }

    func testBalancedEmitterEmitsCompleteText() async {
        actor Collector {
            var pieces: [String] = []
            func append(_ s: String) { pieces.append(s) }
            func joined() -> String { pieces.joined() }
        }
        let collector = Collector()
        let emitter = BalancedEmitter(duration: 0.1, frequency: 20) { chunk in
            await collector.append(chunk)
        }
        await emitter.add("Hello ")
        await emitter.add("AssistantKit!")
        await emitter.flushAndWait()
        let full = await collector.joined()
        XCTAssertEqual(full, "Hello AssistantKit!")
    }

    func testAIProviderIconResolutionUsesBrandAssets() {
        let source = AIProviderIconSource.resolve(for: .openAI)
        if case let .brandAsset(name, _) = source {
            XCTAssertEqual(name, "ai-provider-openai")
        } else {
            XCTFail("Expected brand asset for OpenAI")
        }
    }

    func testDustMetalPipelinesCompileCleanly() {
        // Verifies runtime compilation of all fluid + particle Metal compute and render shaders.
        XCTAssertNotNil(AssistantDustMetalPipelines.shared)
    }

    #if os(macOS)
        func testBoundedScrollViewClampsLongMultiLineCommandsAndFitsShortOnes() {
            let shortCommand = "$ uptime"
            let longCommand = "$ cat > ~/probe.sh <<'EOF'\n" + (1 ... 120).map { "echo line \($0)" }.joined(separator: "\n") + "\nEOF"

            func measuredHeight(for text: String, maxHeight: CGFloat, width: CGFloat = 520) -> CGFloat {
                let view = AssistantBoundedScrollView(maxHeight: maxHeight) {
                    Text(text)
                        .font(.system(size: 11, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: width)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: width, height: 1200)
                host.layoutSubtreeIfNeeded()
                return host.fittingSize.height
            }

            let shortHeight = measuredHeight(for: shortCommand, maxHeight: 68)
            let longHeight = measuredHeight(for: longCommand, maxHeight: 68)

            XCTAssertGreaterThan(shortHeight, 8)
            XCTAssertLessThan(shortHeight, 36, "Short command should fit tightly without expanding to maxHeight")
            XCTAssertLessThanOrEqual(longHeight, 68.5, "Long multi-line command must stay clamped within maxHeight")
        }

        func testToolApprovalCardStaysBoundedForLongMultiLineCommands() {
            let shortReq = AssistantApprovalRequest(
                conversationID: UUID(),
                client: "Tamio AI",
                toolName: "run_command",
                title: "Run on 1 server",
                source: "Tamio Built-in",
                reason: "Restart nginx",
                detail: "systemctl restart nginx",
                targets: ["192.168.86.182"],
                risk: AssistantRiskAssessment(level: .modify, reasons: [])
            )
            let longScript = "cat > ~/dog_probe.sh <<'PROBE_EOF'\n"
                + (1 ... 120).map { "echo \"probe step \($0)\"" }.joined(separator: "\n")
                + "\nPROBE_EOF"
            let longReq = AssistantApprovalRequest(
                conversationID: UUID(),
                client: "Tamio AI",
                toolName: "run_command",
                title: "Run on 1 server",
                source: "Tamio Built-in",
                reason: "Create hardware probe script to detect chassis controller interfaces",
                detail: longScript,
                targets: ["192.168.86.182"],
                risk: AssistantRiskAssessment(level: .destructive, reasons: ["Writes directly to system configuration or device"])
            )

            func measuredCardHeight(for req: AssistantApprovalRequest, width: CGFloat = 560) -> CGFloat {
                let host = NSHostingView(rootView: ToolApprovalCardView(request: req, compact: false) { _ in }.frame(width: width))
                host.frame = NSRect(x: 0, y: 0, width: width, height: 1200)
                host.layoutSubtreeIfNeeded()
                return host.fittingSize.height
            }

            let shortCardHeight = measuredCardHeight(for: shortReq)
            let longCardHeight = measuredCardHeight(for: longReq)

            XCTAssertLessThan(shortCardHeight, 260, "Short approval card should not inflate to full scrollable maxHeight")
            XCTAssertLessThanOrEqual(longCardHeight, 440, "Long multi-line approval card must fit comfortably inside a 500pt window")
        }
    #endif

    func testPrivateCloudComputeEntitlementParsingAndMacProfilePath() throws {
        let grantedProfile = Data("""
        CMS-PREFIX<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.developer.private-cloud-compute</key><true/>
        </dict></dict></plist>CMS-SUFFIX
        """.utf8)
        let deniedProfile = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.developer.private-cloud-compute</key><false/>
        </dict></dict></plist>
        """.utf8)
        let missingProfile = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Entitlements</key><dict/></dict></plist>
        """.utf8)

        XCTAssertTrue(PrivateCloudComputeEntitlement.profileDataGrantsEntitlement(grantedProfile))
        XCTAssertFalse(PrivateCloudComputeEntitlement.profileDataGrantsEntitlement(deniedProfile))
        XCTAssertFalse(PrivateCloudComputeEntitlement.profileDataGrantsEntitlement(missingProfile))

        #if os(macOS)
            let tempDir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let appURL = tempDir.appendingPathComponent("Mock.app", isDirectory: true)
            let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
            let infoPlist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.mock</string></dict></plist>
            """
            try infoPlist.write(to: contentsURL.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
            try grantedProfile.write(to: contentsURL.appendingPathComponent("embedded.provisionprofile"))

            let mockBundle = try XCTUnwrap(Bundle(url: appURL))
            XCTAssertTrue(PrivateCloudComputeEntitlement.profileGrantsEntitlement(in: mockBundle))
        #endif
    }

    func testDraftTextEmitsObservationImmediatelyAndClearsCleanly() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = AssistantConfiguration(
            appName: "TestApp",
            assistantName: "Test AI",
            storageNamespace: suite,
            diskDirectoryName: "TestAssistant",
            diskDirectoryURL: tempDir
        )
        let manager = AssistantManager(configuration: config, defaults: defaults)
        let firstID = manager.activeConversationID

        final class FlagBox: @unchecked Sendable {
            var value = false
        }

        let observedDraftWrite = FlagBox()
        withObservationTracking {
            _ = manager.draftText
        } onChange: {
            observedDraftWrite.value = true
        }
        manager.draftText = "你好世界"
        XCTAssertTrue(observedDraftWrite.value, "Updating draftText must notify SwiftUI observers immediately")
        XCTAssertEqual(manager.draftText, "你好世界")

        let observedDraftClear = FlagBox()
        withObservationTracking {
            _ = manager.draftText
        } onChange: {
            observedDraftClear.value = true
        }
        manager.draftText = ""
        XCTAssertTrue(observedDraftClear.value, "Clearing draftText must notify SwiftUI observers immediately")
        manager.flushDraft()
        XCTAssertEqual(manager.draftText, "")
        XCTAssertEqual(manager.conversation(id: firstID)?.draftText, "")

        // Switching to a new conversation flushes the old draft and isolates the new draft.
        manager.draftText = "保留草稿"
        let second = manager.createNewConversation(customMetadata: ["k": .string("v")])
        XCTAssertEqual(manager.conversation(id: firstID)?.draftText, "保留草稿")
        XCTAssertEqual(manager.activeConversationID, second.id)
        XCTAssertEqual(manager.draftText, "")
        manager.selectConversation(firstID)
        XCTAssertEqual(manager.draftText, "保留草稿")
    }

    #if os(macOS)
        private func makeMacComposerHarness(
            initialText: String = "",
            maxLines: Int = 5,
            sendBehavior: AssistantComposerSendBehavior = .returnToSend,
            pasteLargeTextAsAttachment: Bool = true,
            largeTextPasteThreshold: Int = 1000,
            onPasteImageData: @escaping (Data) -> Void = { _ in },
            onPasteFileURLs: @escaping ([URL]) -> Void = { _ in },
            onPasteLargeText: @escaping (String) -> Void = { _ in },
            onSubmit: @escaping () -> Void = {}
        ) -> (
            window: NSWindow,
            scrollView: MacComposerScrollView,
            textView: MacComposerNSTextView,
            controller: MacComposerEditorController,
            coordinator: MacComposerTextView.Coordinator,
            getBoundText: () -> String,
            setBoundText: (String) -> Void
        ) {
            _ = NSApplication.shared
            var boundText = initialText
            let controller = MacComposerEditorController()
            let binding = Binding<String>(
                get: { boundText },
                set: { boundText = $0 }
            )
            let view = MacComposerTextView(
                text: binding,
                placeholder: "Ask anything…",
                compact: false,
                maxLines: maxLines,
                accentColor: .blue,
                conversationID: UUID(),
                requestedFocus: false,
                sendBehavior: sendBehavior,
                pasteLargeTextAsAttachment: pasteLargeTextAsAttachment,
                largeTextPasteThreshold: largeTextPasteThreshold,
                controller: controller,
                onFocusChanged: { _ in },
                onHasLiveTextChanged: { _ in },
                onPasteImageData: onPasteImageData,
                onPasteFileURLs: onPasteFileURLs,
                onPasteLargeText: onPasteLargeText,
                onSubmit: onSubmit
            )
            let coordinator = view.makeCoordinator()
            let scrollView = MacComposerScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            scrollView.maxLines = maxLines
            let textView = MacComposerNSTextView.makeEditor()
            textView.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
            textView.delegate = coordinator
            textView.sendBehavior = sendBehavior
            textView.pasteLargeTextAsAttachment = pasteLargeTextAsAttachment
            textView.largeTextPasteThreshold = largeTextPasteThreshold
            coordinator.scrollView = scrollView
            coordinator.textView = textView
            coordinator.lastSyncedText = initialText
            textView.onMarkedTextChanged = { [weak coordinator] in
                coordinator?.handleMarkedTextChanged()
            }
            textView.onSubmit = { [weak coordinator] in
                coordinator?.handleSubmit()
            }
            textView.onPasteImageData = onPasteImageData
            textView.onPasteFileURLs = onPasteFileURLs
            textView.onPasteLargeText = onPasteLargeText
            if !initialText.isEmpty {
                textView.string = initialText
            }
            scrollView.documentView = textView
            controller.attach(scrollView: scrollView, textView: textView, coordinator: coordinator)

            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView?.addSubview(scrollView)
            window.makeFirstResponder(textView)

            return (
                window,
                scrollView,
                textView,
                controller,
                coordinator,
                { boundText },
                { boundText = $0 }
            )
        }

        private func makeKeyDownEvent(
            keyCode: UInt16,
            characters: String = "\r",
            modifiers: NSEvent.ModifierFlags = [],
            windowNumber: Int = 0
        ) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: modifiers,
                    timestamp: 0,
                    windowNumber: windowNumber,
                    context: nil,
                    characters: characters,
                    charactersIgnoringModifiers: characters,
                    isARepeat: false,
                    keyCode: keyCode
                )
            )
        }

        func testMacComposerKeyPolicyMatrix() {
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [], hasMarkedText: false),
                .submit
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.numericPad, .capsLock], hasMarkedText: false),
                .submit
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [], hasMarkedText: true),
                .letIMEHandle
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.command], hasMarkedText: false),
                .insertNewline
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.command], hasMarkedText: true),
                .insertNewline
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.shift], hasMarkedText: false),
                .insertNewline
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.option], hasMarkedText: false),
                .insertNewline
            )
            XCTAssertEqual(
                MacComposerKeyPolicy.actionForReturnKey(modifiers: [.control], hasMarkedText: false),
                .insertNewline
            )
        }

        func testMacComposerIMECompositionPreventsEarlySubmitAndClearsOnSend() throws {
            var submitCount = 0
            let harness = makeMacComposerHarness(initialText: "帮我", onSubmit: {
                submitCount += 1
            })
            let textView = harness.textView
            let controller = harness.controller

            // Simulate Chinese IME: first 2 characters committed ("帮我"), rest still marked.
            textView.setSelectedRange(NSRange(location: 2, length: 0))
            textView.setMarkedText(
                "看一下这个bug",
                selectedRange: NSRange(location: 8, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            XCTAssertTrue(textView.hasMarkedText())
            XCTAssertEqual(textView.string, "帮我看一下这个bug")

            // Pressing plain Return while composing must NOT prematurely submit only "帮我".
            let returnDuringIME = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.returnKeyCode,
                modifiers: [],
                windowNumber: harness.window.windowNumber
            )
            textView.keyDown(with: returnDuringIME)
            XCTAssertEqual(submitCount, 0, "Plain Return during active IME composition must not submit")

            // Clicking Send while marked text is active must commit the full sentence and clear completely.
            let committed = controller.commitAndReadText()
            XCTAssertEqual(committed, "帮我看一下这个bug")
            XCTAssertFalse(textView.hasMarkedText())

            controller.clearText()
            XCTAssertEqual(textView.string, "")
            XCTAssertFalse(textView.hasMarkedText())
            XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 0))

            // After committing normal text with no marked text, plain Return and Keypad Enter submit.
            textView.string = "完整的一句话"
            let plainReturn = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.returnKeyCode,
                modifiers: [],
                windowNumber: harness.window.windowNumber
            )
            textView.keyDown(with: plainReturn)
            XCTAssertEqual(submitCount, 1)

            let keypadEnter = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.keypadEnterKeyCode,
                characters: "\u{03}",
                modifiers: [.numericPad],
                windowNumber: harness.window.windowNumber
            )
            textView.keyDown(with: keypadEnter)
            XCTAssertEqual(submitCount, 2)
        }

        func testMacComposerCommandReturnInsertsNewlineAndGrowsHeight() throws {
            var submitCount = 0
            let harness = makeMacComposerHarness(initialText: "第一行第二行", maxLines: 5, onSubmit: {
                submitCount += 1
            })
            let textView = harness.textView
            let scrollView = harness.scrollView
            let singleLineHeight = scrollView.preferredHeight(forWidth: 320)

            // Place caret between "第一行" and "第二行" and press Command+Return.
            textView.setSelectedRange(NSRange(location: 3, length: 0))
            let cmdReturn = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.returnKeyCode,
                modifiers: [.command],
                windowNumber: harness.window.windowNumber
            )
            let handled = textView.performKeyEquivalent(with: cmdReturn)
            XCTAssertTrue(handled, "Command+Return must be handled when composer is focused")
            XCTAssertEqual(submitCount, 0, "Command+Return must insert a newline instead of submitting")
            XCTAssertEqual(textView.string, "第一行\n第二行")
            XCTAssertEqual(textView.selectedRange(), NSRange(location: 4, length: 0))

            let twoLineHeight = scrollView.preferredHeight(forWidth: 320)
            XCTAssertGreaterThan(twoLineHeight, singleLineHeight)

            // Command+KeypadEnter also inserts a newline.
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            let cmdKeypadEnter = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.keypadEnterKeyCode,
                characters: "\u{03}",
                modifiers: [.command, .numericPad],
                windowNumber: harness.window.windowNumber
            )
            XCTAssertTrue(textView.performKeyEquivalent(with: cmdKeypadEnter))
            XCTAssertEqual(submitCount, 0)
            XCTAssertEqual(textView.string, "第一行\n第二行\n")
            XCTAssertGreaterThan(scrollView.preferredHeight(forWidth: 320), twoLineHeight)

            // Shift+Return, Option+Return, and Control+Return insert newlines without submitting.
            for mod: NSEvent.ModifierFlags in [[.shift], [.option], [.control]] {
                let before = textView.string
                let event = try makeKeyDownEvent(
                    keyCode: MacComposerKeyPolicy.returnKeyCode,
                    modifiers: mod,
                    windowNumber: harness.window.windowNumber
                )
                textView.keyDown(with: event)
                XCTAssertEqual(submitCount, 0)
                XCTAssertEqual(textView.string, before + "\n")
            }

            // Height caps at maxLines and shrinks back to one line on clearText().
            let cappedHeight = scrollView.preferredHeight(forWidth: 320)
            textView.string += "\n6\n7\n8\n9\n10"
            XCTAssertEqual(scrollView.preferredHeight(forWidth: 320), cappedHeight, accuracy: 0.5)

            harness.controller.clearText()
            XCTAssertEqual(textView.string, "")
            XCTAssertEqual(scrollView.preferredHeight(forWidth: 320), singleLineHeight, accuracy: 0.5)

            // Command+Return while composing commits marked text and inserts newline.
            textView.string = "前缀"
            textView.setSelectedRange(NSRange(location: 2, length: 0))
            textView.setMarkedText(
                "组字中",
                selectedRange: NSRange(location: 3, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            XCTAssertTrue(textView.performKeyEquivalent(with: cmdReturn))
            XCTAssertEqual(submitCount, 0)
            XCTAssertFalse(textView.hasMarkedText())
            XCTAssertEqual(textView.string, "前缀组字中\n")

            // When editor is NOT first responder, performKeyEquivalent must not hijack Command+Return.
            harness.window.makeFirstResponder(nil)
            XCTAssertFalse(textView.performKeyEquivalent(with: cmdReturn))
            XCTAssertEqual(textView.string, "前缀组字中\n")
        }

        func testMacComposerNarrowProbeDoesNotShrinkLiveTextContainer() {
            let harness = makeMacComposerHarness(
                initialText: "http://10.2.31.25:8011 首页帮我重新设计一下排版继续输入更多文字",
                maxLines: 7
            )
            let scrollView = harness.scrollView
            let textView = harness.textView
            scrollView.frame = NSRect(x: 0, y: 0, width: 750, height: 22)
            scrollView.layoutSubtreeIfNeeded()

            let liveWidth = scrollView.contentSize.width
            XCTAssertGreaterThan(liveWidth, 700)
            let liveHeight = scrollView.preferredHeight(forWidth: liveWidth)
            XCTAssertEqual(textView.textContainer?.containerSize.width ?? 0, liveWidth, accuracy: 0.5)

            // SwiftUI probing at a narrow width must not mutate the live container or cached height.
            let narrowHeight = scrollView.preferredHeight(forWidth: 240)
            XCTAssertGreaterThan(narrowHeight, liveHeight)
            XCTAssertEqual(textView.textContainer?.containerSize.width ?? 0, liveWidth, accuracy: 0.5)
            XCTAssertEqual(scrollView.intrinsicContentSize.height, liveHeight, accuracy: 0.5)
        }

        func testMacComposerSyncPolicyPreservesActiveIMEComposition() {
            // Unrelated SwiftUI update carrying stale draft must not clobber marked text.
            XCTAssertFalse(
                MacComposerSyncPolicy.shouldSyncText(
                    conversationChanged: false,
                    incomingText: "http://10.2.31.25:8011 首页帮我重新设计一下排",
                    lastSyncedText: "http://10.2.31.25:8011 首页帮我重新设计一下",
                    currentEditorText: "http://10.2.31.25:8011 首页帮我重新设计一下排ban",
                    hasMarkedText: true
                )
            )
            // Explicit clear on send still resets even during active IME composition.
            XCTAssertTrue(
                MacComposerSyncPolicy.shouldSyncText(
                    conversationChanged: false,
                    incomingText: "",
                    lastSyncedText: "http://10.2.31.25:8011 首页帮我重新设计一下排",
                    currentEditorText: "http://10.2.31.25:8011 首页帮我重新设计一下排ban",
                    hasMarkedText: true
                )
            )
            // External refill when not composing still syncs normally.
            XCTAssertTrue(
                MacComposerSyncPolicy.shouldSyncText(
                    conversationChanged: false,
                    incomingText: "重新填充文本",
                    lastSyncedText: "旧文本",
                    currentEditorText: "旧文本",
                    hasMarkedText: false
                )
            )
        }

        func testMacComposerLayoutMaintainsClickableHeightAndResetsAfterClear() {
            let harness = makeMacComposerHarness(initialText: "", maxLines: 5)
            let scrollView = harness.scrollView
            let textView = harness.textView
            textView.frame = .zero

            let singleLineHeight = scrollView.preferredHeight(forWidth: 320)
            scrollView.frame = NSRect(x: 0, y: 0, width: 320, height: singleLineHeight)
            scrollView.layoutSubtreeIfNeeded()
            XCTAssertEqual(textView.frame.width, scrollView.contentSize.width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(textView.frame.height, singleLineHeight - 0.5)

            textView.string = (1 ... 10).map { "line \($0)" }.joined(separator: "\n")
            let cappedHeight = scrollView.preferredHeight(forWidth: 320)
            scrollView.frame = NSRect(x: 0, y: 0, width: 320, height: cappedHeight)
            scrollView.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(textView.frame.height, cappedHeight)

            harness.controller.clearText()
            let resetHeight = scrollView.preferredHeight(forWidth: 320)
            scrollView.frame = NSRect(x: 0, y: 0, width: 320, height: resetHeight)
            scrollView.layoutSubtreeIfNeeded()
            XCTAssertEqual(resetHeight, singleLineHeight, accuracy: 0.5)
            XCTAssertEqual(textView.frame.height, singleLineHeight, accuracy: 0.5)
        }

        func testMacComposerCommandReturnToSendModeAndClipboardPaste() throws {
            var submitCount = 0
            var pastedImageBytes: Data?
            var pastedLargeStrings: [String] = []

            let harness = makeMacComposerHarness(
                initialText: "hello",
                sendBehavior: .commandReturnToSend,
                pasteLargeTextAsAttachment: true,
                largeTextPasteThreshold: 128,
                onPasteImageData: { pastedImageBytes = $0 },
                onPasteLargeText: { pastedLargeStrings.append($0) },
                onSubmit: { submitCount += 1 }
            )
            let textView = harness.textView
            textView.setSelectedRange(NSRange(location: 5, length: 0))

            // In `.commandReturnToSend` mode, plain Return inserts a newline instead of submitting.
            let plainReturn = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.returnKeyCode,
                modifiers: [],
                windowNumber: harness.window.windowNumber
            )
            textView.keyDown(with: plainReturn)
            XCTAssertEqual(submitCount, 0)
            XCTAssertEqual(textView.string, "hello\n")

            // Command+Return submits in `.commandReturnToSend` mode (even while composing).
            textView.setMarkedText(
                "世界",
                selectedRange: NSRange(location: 2, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            let cmdReturn = try makeKeyDownEvent(
                keyCode: MacComposerKeyPolicy.returnKeyCode,
                modifiers: [.command],
                windowNumber: harness.window.windowNumber
            )
            XCTAssertTrue(textView.performKeyEquivalent(with: cmdReturn))
            XCTAssertEqual(submitCount, 1)
            XCTAssertFalse(textView.hasMarkedText())
            XCTAssertEqual(textView.string, "hello\n世界")

            // Clipboard image & large-text attachment pasting using isolated pasteboard.
            let pb = NSPasteboard.withUniqueName()
            let samplePNG = try makeSyntheticImageData(width: 64, height: 64, alpha: 1.0, utType: .png, includeGPS: false)
            pb.clearContents()
            pb.setData(samplePNG, forType: .png)
            XCTAssertTrue(textView.handleAttachmentPaste(from: pb, forceAsAttachment: false))
            XCTAssertEqual(pastedImageBytes, samplePNG)

            let shortText = "short snippet"
            pb.clearContents()
            pb.setString(shortText, forType: .string)
            XCTAssertFalse(textView.handleAttachmentPaste(from: pb, forceAsAttachment: false))
            XCTAssertTrue(textView.handleAttachmentPaste(from: pb, forceAsAttachment: true))
            XCTAssertEqual(pastedLargeStrings.last, shortText)

            let longText = String(repeating: "A", count: 200)
            pb.clearContents()
            pb.setString(longText, forType: .string)
            XCTAssertTrue(textView.handleAttachmentPaste(from: pb, forceAsAttachment: false))
            XCTAssertEqual(pastedLargeStrings.last, longText)
        }
    #endif

    private func makeSyntheticImageData(
        width: Int,
        height: Int,
        alpha: CGFloat,
        utType: UTType,
        includeGPS: Bool
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.5, blue: 0.85, alpha: alpha))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())

        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, utType.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [:]
        if includeGPS {
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 37.3349,
                kCGImagePropertyGPSLongitude: -122.0090,
            ]
            props[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifUserComment: "Sensitive EXIF",
            ]
        }
        CGImageDestinationAddImage(dest, cgImage, props.isEmpty ? nil : (props as CFDictionary))
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func testImageProcessorDownscalesScrubsEXIFAndDetectsAlpha() throws {
        // Large opaque image with GPS + EXIF metadata -> downscaled to <= 2048, JPEG, metadata stripped.
        let largeOpaque = try makeSyntheticImageData(width: 2600, height: 1300, alpha: 1.0, utType: .jpeg, includeGPS: true)
        let processed = try XCTUnwrap(AssistantImageProcessor.process(data: largeOpaque))
        XCTAssertEqual(processed.mimeType, "image/jpeg")
        XCTAssertLessThanOrEqual(max(processed.pixelSize.width, processed.pixelSize.height), CGFloat(AssistantImageProcessor.maxPixelSize))

        let outSource = try XCTUnwrap(CGImageSourceCreateWithData(processed.data as CFData, nil))
        let outProps = CGImageSourceCopyPropertiesAtIndex(outSource, 0, nil) as? [CFString: Any]
        XCTAssertNil(outProps?[kCGImagePropertyGPSDictionary], "GPS metadata must be stripped")
        let outExif = outProps?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(outExif?[kCGImagePropertyExifUserComment], "Sensitive EXIF fields must be stripped")

        let preview = try XCTUnwrap(AssistantImageProcessor.previewData(for: processed.data))
        let previewSource = try XCTUnwrap(CGImageSourceCreateWithData(preview as CFData, nil))
        let previewProps = CGImageSourceCopyPropertiesAtIndex(previewSource, 0, nil) as? [CFString: Any]
        let previewW = (previewProps?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        XCTAssertLessThanOrEqual(previewW, AssistantImageProcessor.previewPixelSize)

        // Translucent PNG must remain PNG to preserve alpha.
        let translucent = try makeSyntheticImageData(width: 120, height: 120, alpha: 0.5, utType: .png, includeGPS: false)
        let processedAlpha = try XCTUnwrap(AssistantImageProcessor.process(data: translucent))
        XCTAssertEqual(processedAlpha.mimeType, "image/png")
    }

    func testPDFImportExtractsTextAndRendersPageImages() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let pdfURL = tempDir.appendingPathComponent("sample.pdf")

        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
        let consumer = try XCTUnwrap(CGDataConsumer(url: pdfURL as CFURL))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for pageIdx in 1 ... 2 {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: CGFloat(pageIdx) * 0.25, green: 0.4, blue: 0.7, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 20, width: 260, height: 360))
            ctx.endPDFPage()
        }
        ctx.closePDF()

        XCTAssertEqual(AssistantAttachmentBuilder.pdfPageCount(at: pdfURL), 2)
        let textAtt = try XCTUnwrap(AssistantAttachmentBuilder.buildPDFTextAttachment(from: pdfURL))
        XCTAssertEqual(textAtt.kind, .textFile)
        XCTAssertEqual(textAtt.name, "sample.pdf")

        let imageAtts = AssistantAttachmentBuilder.renderPDFPagesAsImageAttachments(from: pdfURL, maxPages: 2)
        XCTAssertEqual(imageAtts.count, 2)
        XCTAssertTrue(imageAtts.allSatisfy { $0.kind == .image && $0.imageData != nil && $0.previewImageData != nil })
    }

    func testModelCapabilitiesVisualGuardAndDraftAttachmentsPreservation() throws {
        XCTAssertTrue(AssistantModelCapabilities.inferred(modelID: "gpt-4o", providerKind: .openAI).contains(.visual))
        XCTAssertTrue(AssistantModelCapabilities.inferred(modelID: "claude-sonnet-4-20250514", providerKind: .anthropic).contains(.visual))
        XCTAssertFalse(AssistantModelCapabilities.inferred(modelID: "deepseek-reasoner", providerKind: .deepSeek).contains(.visual))
        XCTAssertTrue(AssistantModelCapabilities.inferred(modelID: "deepseek-reasoner", providerKind: .deepSeek).contains(.reasoning))
        XCTAssertFalse(AssistantModelCapabilities.resolved(for: .appleIntelligence, config: nil).contains(.visual))

        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = AssistantConfiguration(
            storageNamespace: suite,
            diskDirectoryName: "CapTest",
            diskDirectoryURL: tempDir
        )
        let manager = AssistantManager(configuration: config, defaults: defaults)
        let firstID = manager.activeConversationID

        let imgAtt = AssistantAttachment(kind: .image, name: "shot.jpg", imageData: Data([1, 2, 3]), mimeType: "image/jpeg")
        // Default Apple Intelligence selection has no visual capability -> flags unsupported visual input.
        XCTAssertTrue(manager.hasUnsupportedVisualAttachments([imgAtt]))

        // Draft attachments stay isolated per conversation across switches.
        manager.draftAttachments = [imgAtt]
        let second = manager.createNewConversation(customMetadata: ["tab": .string("2")])
        XCTAssertTrue(manager.draftAttachments.isEmpty)
        manager.selectConversation(firstID)
        XCTAssertEqual(manager.draftAttachments, [imgAtt])
        manager.selectConversation(second.id)
        XCTAssertTrue(manager.draftAttachments.isEmpty)

        // Prompt caching toggle & additional system prompt.
        manager.includeDynamicSystemInfo = false
        manager.additionalSystemPrompt = "Always answer in concise bullets."
        let staticPrompt = manager.buildInstructions(for: firstID, compactForOnDevice: false)
        XCTAssertTrue(staticPrompt.contains("Always answer in concise bullets."))
        XCTAssertFalse(staticPrompt.contains("Current date:"))

        manager.includeDynamicSystemInfo = true
        let dynamicPrompt = manager.buildInstructions(for: firstID, compactForOnDevice: false)
        XCTAssertTrue(dynamicPrompt.contains("Current date:"))
    }

    func testChatTemplatesAndMCPClientBridging() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let config = AssistantConfiguration(
            storageNamespace: suite,
            diskDirectoryName: "TemplateMCPTest",
            diskDirectoryURL: tempDir
        )
        let manager = AssistantManager(configuration: config, defaults: defaults)

        let customTemplate = AssistantChatTemplate(
            name: "Strict Translator",
            icon: "🌐",
            systemPrompt: "ONLY_TRANSLATE_PROMPT",
            inheritDefaultPrompt: false
        )
        manager.templateStore.upsert(customTemplate)
        XCTAssertNotNil(manager.templateStore.template(id: customTemplate.id))

        let conv = manager.createConversation(from: customTemplate)
        manager.includeDynamicSystemInfo = false
        let instructions = manager.buildInstructions(for: conv.id, compactForOnDevice: false)
        XCTAssertEqual(instructions, "ONLY_TRANSLATE_PROMPT")

        // MCP JSON-RPC direct + SSE parsing and schema normalization.
        let directJSON = Data(#"{"jsonrpc":"2.0","id":"1","result":{"tools":[{"name":"search_docs"}]}}"#.utf8)
        let parsedDirect = try AssistantMCPClient.extractJSONRPCResult(from: directJSON)
        XCTAssertEqual(parsedDirect["tools"]?.array?.first?["name"]?.string, "search_docs")

        let ssePayload = Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":\"1\",\"result\":{\"ok\":true}}\n\n".utf8)
        let parsedSSE = try AssistantMCPClient.extractJSONRPCResult(from: ssePayload)
        XCTAssertEqual(parsedSSE["ok"]?.bool, true)

        let normalized = AssistantMCPClient.normalizedObjectSchema(.object(["properties": .object(["q": .object(["type": .string("string")])])]))
        XCTAssertEqual(normalized["type"]?.string, "object")

        let server = AssistantMCPServerConfig(name: "Docs Hub", endpointURL: "https://example.com/mcp", requireApproval: true)
        let desc = AssistantMCPToolDescriptor(
            serverID: server.id,
            serverName: server.name,
            name: "search_docs",
            description: "Search internal docs",
            inputSchema: normalized
        )
        let tool = AssistantMCPTool(server: server, descriptor: desc)
        XCTAssertEqual(tool.functionName, "mcp_docs_hub__search_docs")
        XCTAssertEqual(tool.access, .approvalGated)
        XCTAssertEqual(tool.riskAssessment(for: AssistantToolArguments(json: "{}")).level, .modify)
    }

    func testConversationCaptureRendersValidPNG() throws {
        let messages = [
            AssistantChatMessage(role: .user, text: "How does ImageIO thumbnailing work?"),
            AssistantChatMessage(role: .assistant, text: "It decodes directly to a bounded bitmap.", modelLabel: "gpt-4o"),
        ]
        let png = try XCTUnwrap(
            AssistantConversationCapture.renderPNGData(
                title: "ImageIO Notes",
                subtitle: "gpt-4o",
                messages: messages,
                theme: .default,
                colorScheme: .light
            )
        )
        XCTAssertTrue(AssistantImageProcessor.isImageData(png))
    }

    func testModelCatalogFilteringPinningAndLegacyProviderDecoding() throws {
        // Legacy JSON missing `pinnedModels` must decode cleanly.
        let legacyJSON = """
        {
          "id": "prov-legacy",
          "name": "Legacy OpenRouter",
          "kind": "openRouter",
          "baseURL": "https://openrouter.ai/api/v1",
          "appendV1Suffix": false,
          "model": "anthropic/claude-sonnet-4",
          "availableModels": ["anthropic/claude-sonnet-4", "deepseek/deepseek-reasoner"],
          "isEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(AIProviderConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.pinnedModels, [])
        XCTAssertEqual(decoded.resolvedChatEndpointPreview, "https://openrouter.ai/api/v1/chat/completions")

        let anthropicCfg = AIProviderConfig(name: "Claude", kind: .anthropic)
        XCTAssertEqual(anthropicCfg.resolvedChatEndpointPreview, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(AIProviderKind.openAI.category, .cloud)
        XCTAssertEqual(AIProviderKind.ollama.category, .gatewayAndLocal)
        XCTAssertEqual(AIProviderKind.openAICompatible.category, .customCompatible)

        // Providers with explicit availableModels must not inject unrelated kind.recommendedModels.
        let mockOllama = AIProviderConfig(
            name: "Demo Vision (Mock)",
            kind: .ollama,
            model: "demo-vision-pro",
            availableModels: ["demo-vision-pro", "demo-reasoner-text"]
        )
        XCTAssertEqual(mockOllama.mergedModels, ["demo-vision-pro", "demo-reasoner-text"])
        let emptyOllama = AIProviderConfig(
            name: "Fresh Ollama",
            kind: .ollama,
            model: "qwen2.5:14b",
            availableModels: []
        )
        XCTAssertEqual(emptyOllama.mergedModels, AIProviderKind.ollama.recommendedModels)

        // Vendor detection & display splitting.
        let claudeInfo = AIModelDisplayInfo(
            modelID: "anthropic/claude-sonnet-4-6",
            providerKind: .openRouter,
            isRecommended: true,
            isPinned: true
        )
        XCTAssertEqual(claudeInfo.shortName, "claude-sonnet-4-6")
        XCTAssertEqual(claudeInfo.vendorPrefix, "anthropic")
        XCTAssertEqual(claudeInfo.vendor.key, "anthropic")
        XCTAssertEqual(claudeInfo.vendor.brandKind, .anthropic)
        XCTAssertTrue(claudeInfo.capabilities.contains(.visual))
        XCTAssertTrue(claudeInfo.capabilities.contains(.reasoning))
        XCTAssertEqual(AIModelVendor.detect(for: "glm-4-plus").key, "zhipu")
        XCTAssertEqual(AIModelVendor.detect(for: "kimi-k2").key, "moonshot")

        // Routed gateway IDs should resolve by leaf model family before falling back to prefix.
        XCTAssertEqual(AIModelVendor.detect(for: "auto/deepseek-v4.1-flash").brandKind, .deepSeek)
        XCTAssertEqual(AIModelVendor.detect(for: "github-copilot/gemini-4-hydrogen").brandKind, .gemini)
        XCTAssertEqual(AIModelVendor.detect(for: "openrouter/anthropic/claude-sonnet-4-6").brandKind, .anthropic)
        XCTAssertEqual(AIModelVendor.detect(for: "azure/gpt-5").brandKind, .openAI)
        XCTAssertEqual(AIModelVendor.detect(for: "openai/custom-ft").brandKind, .openAI)
        XCTAssertEqual(AIModelVendor.detect(for: "gemini/custom-preview").brandKind, .gemini)
        XCTAssertEqual(AIModelVendor.detect(for: "claude/custom-tuned").brandKind, .anthropic)
        XCTAssertEqual(AIModelVendor.detect(for: "openrouter/mystery-model").brandKind, .openRouter)

        // Partitioned ordering: pinned first, recommended before others, filters & multi-token query.
        let models = [
            "x-ai/grok-3",
            "deepseek/deepseek-reasoner",
            "openai/gpt-4.1-mini",
            "anthropic/claude-sonnet-4",
            "google/gemini-2.5-pro",
        ]
        let partitioned = AIModelCatalog.partitioned(
            models: models,
            pinnedModels: ["x-ai/grok-3"],
            recommendedModels: ["anthropic/claude-sonnet-4", "openai/gpt-4.1-mini"],
            providerKind: .openRouter
        )
        XCTAssertEqual(partitioned.pinned.map(\.id), ["x-ai/grok-3"])
        XCTAssertEqual(partitioned.others.prefix(2).map(\.id), ["anthropic/claude-sonnet-4", "openai/gpt-4.1-mini"])

        let reasoningOnly = AIModelCatalog.partitioned(
            models: models,
            pinnedModels: [],
            recommendedModels: [],
            providerKind: .openRouter,
            filter: .reasoning,
            query: "deepseek r"
        )
        XCTAssertEqual(reasoningOnly.all.map(\.id), ["deepseek/deepseek-reasoner"])

        // Store pinning & custom model helpers persist cleanly.
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AIProviderStore(storageNamespace: suite, defaults: defaults)
        try store.addProvider(decoded, apiKey: nil, makeActive: true)
        store.togglePinnedModel("deepseek/deepseek-reasoner", for: decoded.id)
        XCTAssertEqual(store.provider(id: decoded.id)?.pinnedModels, ["deepseek/deepseek-reasoner"])
        store.addCustomModel("openai/gpt-5", for: decoded.id, selectAsDefault: true)
        XCTAssertEqual(store.provider(id: decoded.id)?.model, "openai/gpt-5")
        XCTAssertTrue(store.provider(id: decoded.id)?.availableModels.contains("openai/gpt-5") == true)
        store.togglePinnedModel("deepseek/deepseek-reasoner", for: decoded.id)
        XCTAssertEqual(store.provider(id: decoded.id)?.pinnedModels, [])
    }

    func testHapticStrengthPersistenceAndToggleMemory() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AssistantKitHapticTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let config = AssistantConfiguration(
            storageNamespace: suite,
            diskDirectoryName: "Haptics",
            diskDirectoryURL: tempDir
        )

        let mgr1 = AssistantManager(configuration: config, defaults: defaults)
        XCTAssertEqual(mgr1.hapticStrength, .medium)
        XCTAssertTrue(mgr1.hapticsEnabled)

        mgr1.hapticStrength = .strong
        XCTAssertEqual(mgr1.lastActiveHapticStrength, .strong)

        mgr1.hapticsEnabled = false
        XCTAssertEqual(mgr1.hapticStrength, .off)
        XCTAssertFalse(mgr1.hapticsEnabled)
        XCTAssertEqual(mgr1.lastActiveHapticStrength, .strong)

        // Reload from UserDefaults: off state and remembered intensity both persist.
        let mgr2 = AssistantManager(configuration: config, defaults: defaults)
        XCTAssertEqual(mgr2.hapticStrength, .off)
        XCTAssertFalse(mgr2.hapticsEnabled)

        mgr2.hapticsEnabled = true
        XCTAssertEqual(mgr2.hapticStrength, .strong)
        XCTAssertTrue(mgr2.hapticsEnabled)

        mgr2.hapticStrength = .light
        let mgr3 = AssistantManager(configuration: config, defaults: defaults)
        XCTAssertEqual(mgr3.hapticStrength, .light)
    }
}
