//
//  TamioAssistantTests.swift
//  TamioAssistantTests
//
//  Covers the core FlowDown-inspired engine contracts:
//  - `AssistantToolReason` schema injection & clean stripping
//  - `AssistantToolArgumentOrder` wire JSON key order preservation
//  - `AssistantToolSet` frozen snapshot resolution, case fallback, and null cleanup
//  - `AssistantApprovalGate` decision flow & cancellation safety
//  - `ConversationContextBuilder` grouped parallel tool calls, orphan repair & pruning
//  - `AssistantTranscriptBuilder` ActivitySummary folding, TraceStep & ToolArgumentLabel
//  - Backward-compatible decoding of legacy Tamio JSON conversation records
//

import Foundation
import TamioAssistant
import TamioAssistantUI
import TamioModule
import Testing

// MARK: - Test Double

private final class StubTool: AssistantTool, @unchecked Sendable {
    let functionName: String
    let displayName: String
    let activeStatusText: String
    let systemImage = "wrench"
    let group: AssistantToolGroup = .observation
    var groupID: String { group.rawValue }
    let access: AssistantToolAccess = .readOnly
    let schema: LLMToolSchema
    let argumentOrder: [String]

    init(name: String, properties: [String: JSONValue], required: [String] = [], order: [String] = []) {
        self.functionName = name
        self.displayName = name
        self.activeStatusText = "Running \(name)…"
        self.argumentOrder = order
        self.schema = LLMToolSchema(
            name: name,
            description: "Stub tool",
            inputSchema: [
                "type": "object",
                "properties": .object(properties.mapValues(\.asAssistantJSONValue)),
                "required": .array(required.map { .string($0) }),
            ]
        )
    }

    func execute(_ arguments: AssistantToolArguments, context _: AssistantToolContext) async throws -> AssistantToolOutput {
        AssistantToolOutput(text: arguments.json)
    }
}

// MARK: - ToolReason & ToolSet Tests

@Test func toolReason_injectsRequiredReasonAndStripsBeforeExecution() {
    let tool = StubTool(
        name: "run_command",
        properties: [
            "command": ["type": "string"],
            "sudo": ["type": "boolean"],
        ],
        required: ["command"],
        order: ["reason", "command", "sudo"]
    )
    let toolSet = AssistantToolSet(tools: [tool], injectReason: true)
    let offered = toolSet.schemas[0].inputSchemaJSONValue()

    #expect(offered["properties"]?["reason"] != nil)
    #expect(offered["required"]?.strings.contains("reason") == true)

    let wire = #"{"reason":"Check disk usage","command":"df -h","sudo":null}"#
    let resolved = toolSet.resolve(LLMToolCall(id: "c1", name: "RUN_COMMAND", argumentsJSON: wire))
    #expect(resolved != nil)
    #expect(resolved?.reason == "Check disk usage")

    let cleanArgs = resolved?.arguments.decodedJSONValue()
    #expect(cleanArgs?["reason"] == nil)
    #expect(cleanArgs?["sudo"] == nil)
    #expect(cleanArgs?["command"]?.string == "df -h")
    #expect(resolved?.argumentOrder == ["reason", "command", "sudo"])
}

@Test func toolReason_preservesNativeReasonParameter() {
    let tool = StubTool(
        name: "request_agent_mode",
        properties: ["reason": ["type": "string"]],
        required: ["reason"]
    )
    #expect(AssistantToolReason.adding(to: tool.schema) == nil)

    let toolSet = AssistantToolSet(tools: [tool], injectReason: true)
    let resolved = toolSet.resolve(LLMToolCall(id: "c2", name: "request_agent_mode", argumentsJSON: #"{"reason":"Need live CPU"}"#))
    #expect(resolved?.reason == "Need live CPU")
    // Native `reason` stays in the tool's own arguments.
    #expect(resolved?.arguments.decodedJSONValue()["reason"]?.string == "Need live CPU")
}

@Test func toolArgumentOrder_preservesWireOrderAfterSchemaOrder() {
    let raw = #"{"zeta":1,"alpha":"hello","nested":{"k":"v"},"beta":true}"#
    let order = AssistantToolArgumentOrder.order(schema: ["alpha"], arguments: raw)
    #expect(order == ["alpha", "zeta", "nested", "beta"])
}

// MARK: - ApprovalGate Tests

@Test @MainActor func approvalGate_resolvesDecisionAndClearsPending() async {
    let gate = AssistantApprovalGate()
    let req = AssistantApprovalRequest(
        conversationID: UUID(),
        client: "Tamio AI",
        toolName: "run_command",
        title: "Run on 1 server",
        reason: "Check disk space",
        detail: "df -h",
        hosts: ["prod-1"],
        risk: CommandRiskClassifier.classify(command: "df -h", sudo: false)
    )

    let task = Task { await gate.request(req) }
    await Task.yield()
    #expect(gate.pendingRequest?.id == req.id)

    gate.resolve(req.id, with: .approve)
    let decision = await task.value
    #expect(decision == .approve)
    #expect(gate.pendingRequest == nil)
}

@Test @MainActor func approvalGate_cancellationResolvesDeny() async {
    let gate = AssistantApprovalGate()
    let req = AssistantApprovalRequest(
        conversationID: UUID(),
        client: "Tamio AI",
        toolName: "run_command",
        title: "Delete temp files",
        detail: "rm -rf /tmp/x",
        hosts: ["prod-1"],
        risk: CommandRiskClassifier.classify(command: "rm -rf /tmp/x", sudo: false)
    )

    let task = Task { await gate.request(req) }
    await Task.yield()
    #expect(gate.hasPendingRequest)

    task.cancel()
    let decision = await task.value
    #expect(decision == .deny)
}

// MARK: - MessageNormalizer & Context Builder Tests

@Test func contextBuilder_groupsParallelToolCallsAndRepairsOrphans() {
    let groupID = UUID()
    let messages: [AssistantChatMessage] = [
        AssistantChatMessage(role: .user, text: "Check servers"),
        AssistantChatMessage(
            role: .assistant,
            text: ".",
            reasoning: "Let me check hosts and metrics together.",
            thinkingDuration: 3.2,
            isPlaceholderText: true,
            turnGroupID: groupID
        ),
        AssistantChatMessage(
            role: .toolCall,
            text: "List Servers",
            turnGroupID: groupID,
            toolExecution: AssistantToolExecution(
                callID: "call_1",
                toolName: "list_hosts",
                argumentsJSON: "{}",
                reason: "List servers",
                output: #"[{"name":"prod-1"}]"#,
                status: .succeeded,
                turnGroupID: groupID
            )
        ),
        AssistantChatMessage(
            role: .toolCall,
            text: "Live Metrics",
            turnGroupID: groupID,
            toolExecution: AssistantToolExecution(
                callID: "call_2",
                toolName: "get_metrics",
                argumentsJSON: "{}",
                reason: "Read CPU/MEM",
                output: #"{"prod-1":{"cpuPercent":12}}"#,
                status: .succeeded,
                turnGroupID: groupID
            )
        ),
        AssistantChatMessage(role: .assistant, text: "prod-1 is healthy (CPU 12%)."),
    ]

    let prepared = ConversationContextBuilder.build(
        messages: messages,
        baseSystemPrompt: "System",
        tools: [],
        tokenBudget: 64_000
    )

    // Expect: user -> ONE assistant(2 toolCalls) -> toolResult(call_1) -> toolResult(call_2) -> assistant(final)
    #expect(prepared.turns.count == 5)
    if case .assistant(let prose, let reasoning, let calls, _) = prepared.turns[1] {
        #expect(prose.isEmpty)
        #expect(reasoning == "Let me check hosts and metrics together.")
        #expect(calls.map(\.id) == ["call_1", "call_2"])
    } else {
        Issue.record("Expected grouped assistant tool_calls turn at index 1")
    }

    // Verify normalizer repairs missing tool_result with "."
    let broken: [LLMConversationTurn] = [
        .user(text: "Hi"),
        .assistant(text: "", toolCalls: [LLMToolCall(id: "orphan", name: "list_hosts", argumentsJSON: "{}")]),
        .user(text: "Continue"),
    ]
    let repaired = ConversationContextBuilder.normalizeTurns(broken)
    #expect(repaired.count == 4)
    if case .toolResult(let id, _, let content) = repaired[2] {
        #expect(id == "orphan")
        #expect(content == ".")
    } else {
        Issue.record("Expected repaired placeholder toolResult")
    }
}

// MARK: - ActivitySummary & Legacy JSON Migration Tests

@Test func transcriptBuilder_foldsConsecutiveThoughtsAndToolsIntoOneActivitySummary() {
    let groupID = UUID()
    let msgs: [AssistantChatMessage] = [
        AssistantChatMessage(role: .user, text: "Audit disk"),
        AssistantChatMessage(
            role: .assistant,
            text: ".",
            reasoning: "First check metrics",
            thinkingDuration: 4.4,
            isPlaceholderText: true,
            turnGroupID: groupID
        ),
        AssistantChatMessage(
            role: .toolCall,
            text: "Live Metrics",
            turnGroupID: groupID,
            toolExecution: AssistantToolExecution(
                callID: "c1",
                toolName: "get_metrics",
                argumentsJSON: "{}",
                reason: "Inspect root disk usage",
                output: "ok",
                status: .succeeded,
                durationMs: 120,
                turnGroupID: groupID
            )
        ),
        AssistantChatMessage(role: .assistant, text: "All disks are below 50%."),
    ]

    let entries = AssistantTranscriptBuilder.buildEntries(
        messages: msgs,
        isStreaming: false,
        streamText: "",
        streamReasoning: "",
        streamThinkingDuration: 0,
        activeToolStatus: nil,
        showsInlineSteps: false
    )

    let summaries = entries.compactMap { entry -> AssistantActivitySummary? in
        if case .activity(let s) = entry { return s }
        return nil
    }
    #expect(summaries.count == 1)
    #expect(summaries[0].steps.count == 2)
    #expect(summaries[0].seconds == 4)
    #expect(summaries[0].toolCount == 1)
    #expect(summaries[0].title.contains("4"))
    #expect(summaries[0].title.contains("1"))
}

@Test func legacyConversationJSON_decodesCleanlyWithDefaults() throws {
    let legacyMessageJSON = """
    [
      {
        "id": "11111111-1111-1111-1111-111111111111",
        "role": "toolCall",
        "text": "Run Command",
        "reasoning": "",
        "timestamp": "2026-10-01T12:00:00Z",
        "toolExecution": {
          "callID": "call_legacy",
          "toolName": "run_command",
          "argumentsJSON": "{\\"command\\":\\"uptime\\"}",
          "output": "up 10 days",
          "isError": false,
          "targetHosts": ["web-01"],
          "durationMs": 230
        }
      }
    ]
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let msgs = try decoder.decode([AssistantChatMessage].self, from: Data(legacyMessageJSON.utf8))
    #expect(msgs.count == 1)
    #expect(msgs[0].thinkingDuration == 0)
    #expect(msgs[0].attachments.isEmpty)
    #expect(msgs[0].toolExecution?.status == .succeeded)
    #expect(msgs[0].toolExecution?.reason == nil)
}

@Test func toolArgumentLabel_formatsSnakeAndCamelCaseWithAcronyms() {
    #expect(ToolArgumentLabel.words(of: "end_date") == "End date")
    #expect(ToolArgumentLabel.words(of: "repoURL") == "Repo URL")
    #expect(ToolArgumentLabel.text(for: "proxy_command") == String(localized: "ProxyCommand"))
}

@Test func sshOperation_extractsCommandHostsAndLiveTail() {
    let exec = AssistantToolExecution(
        callID: "c-ssh",
        toolName: "run_command",
        argumentsJSON: #"{"command":"df -h / && uptime","sudo":true,"targets":{"hosts":["iStore"]}}"#,
        reason: "Check router disk usage",
        output: "Filesystem Size Used\n/dev/root 2G 900M",
        status: .succeeded,
        targetHosts: ["iStore"],
        durationMs: 420
    )
    let op = AssistantActivitySummary.SSHOperation.from(
        id: "tool.1",
        title: "Run Command",
        execution: exec,
        operationToolNames: TamioAssistantConfig.sshToolNames
    )
    #expect(op.isShellCommand)
    #expect(op.command == "df -h / && uptime")
    #expect(op.sudo)
    #expect(op.hosts == ["iStore"])
    #expect(op.outputLines.count == 2)

    let summary = AssistantActivitySummary(
        id: "activity.live",
        steps: [
            .thought(id: "t1", text: "Line one\nChecking tailscale status on router", duration: 2),
            .tool(id: "tool.1", title: "Run Command", execution: exec),
        ],
        thinkingDuration: 2,
        isRunning: true,
        showsSteps: false,
        operationToolNames: TamioAssistantConfig.sshToolNames
    )
    #expect(summary.sshOperations.count == 1)
    #expect(summary.liveReasoningTail?.contains("Checking tailscale status") == true)
    #expect(summary.allInlineSteps.count == 2)
}

@Test func transcriptBuilder_settledPlusLiveMatchesBuildEntries() {
    let msgs: [AssistantChatMessage] = [
        AssistantChatMessage(role: .user, text: "Check nginx"),
        AssistantChatMessage(role: .assistant, text: "Nginx is active."),
    ]
    let full = AssistantTranscriptBuilder.buildEntries(
        messages: msgs,
        isStreaming: true,
        streamText: "Checking logs now",
        streamReasoning: "Let's inspect journalctl",
        streamThinkingDuration: 1.5,
        activeToolStatus: nil,
        showsInlineSteps: false
    )
    let settled = AssistantTranscriptBuilder.buildSettled(messages: msgs, showsInlineSteps: false)
    let incremental = AssistantTranscriptBuilder.appendLive(
        to: settled,
        isStreaming: true,
        streamText: "Checking logs now",
        streamReasoning: "Let's inspect journalctl",
        streamThinkingDuration: 1.5,
        activeToolStatus: nil,
        showsInlineSteps: false
    )
    #expect(full.count == incremental.count)
    #expect(full.map(\.id) == incremental.map(\.id))
}

@Test func contextBuilder_clipPreservingHeadAndTailKeepsBothEnds() {
    let head = String(repeating: "H", count: 400)
    let middle = String(repeating: "M", count: 1200)
    let tail = String(repeating: "T", count: 400)
    let clipped = ConversationContextBuilder.clipPreservingHeadAndTail(head + middle + tail, maxChars: 600)
    #expect(clipped.hasPrefix("HHHH"))
    #expect(clipped.hasSuffix("TTTT"))
    #expect(clipped.contains("omitted"))
    #expect(clipped.count <= 600)
}

@Test func contextBuilder_compactedBoundarySlicesEarlierMessagesAndInjectsSummary() {
    let m1 = AssistantChatMessage(role: .user, text: "Old question 1")
    let m2 = AssistantChatMessage(role: .assistant, text: "Old answer 1")
    let m3 = AssistantChatMessage(role: .user, text: "Latest follow-up")
    let prepared = ConversationContextBuilder.build(
        messages: [m1, m2, m3],
        baseSystemPrompt: "Base system",
        tools: [],
        tokenBudget: 200_000,
        compactedSummary: "Confirmed nginx runs on web-01.",
        compactedUpToMessageID: m2.id
    )
    #expect(prepared.didCompact)
    #expect(!prepared.didPrune)
    #expect(prepared.systemPrompt.contains("Confirmed nginx runs on web-01."))
    #expect(prepared.turns.count == 1)
    if case .user(let text, _, _) = prepared.turns[0] {
        #expect(text == "Latest follow-up")
    } else {
        Issue.record("Expected only post-compaction turn")
    }
}

@Test func contextBuilder_progressiveShrinkingRetainsMoreTurnsUnderTightBudget() {
    var msgs: [AssistantChatMessage] = []
    let bigOut = String(repeating: "line\n", count: 2_500)
    for idx in 0 ..< 4 {
        msgs.append(AssistantChatMessage(role: .user, text: "Run check \(idx)"))
        msgs.append(AssistantChatMessage(
            role: .toolCall,
            text: "Run Command",
            toolExecution: AssistantToolExecution(
                callID: "call_\(idx)",
                toolName: "run_command",
                argumentsJSON: "{}",
                output: bigOut,
                status: .succeeded
            )
        ))
        msgs.append(AssistantChatMessage(role: .assistant, text: "Done \(idx)"))
    }
    let prepared = ConversationContextBuilder.build(
        messages: msgs,
        baseSystemPrompt: "Base",
        tools: [],
        tokenBudget: 10_000
    )
    #expect(prepared.estimatedTokens <= 10_000)
    #expect(!prepared.didPrune)
    #expect(prepared.turns.count == 16)
}

@Test func conversationJSON_decodesWithoutCompactionFields() throws {
    let json = """
    {
      "id": "22222222-2222-2222-2222-222222222222",
      "title": "Prod audit",
      "messageCount": 3
    }
    """
    let conv = try JSONDecoder().decode(AssistantConversation.self, from: Data(json.utf8))
    #expect(conv.compactedSummary == nil)
    #expect(conv.compactedUpToMessageID == nil)
    #expect(conv.title == "Prod audit")
}

@Test func sshOperation_precomputesLineCountAndBoundedPreview() {
    let lines = (1 ... 120).map { "line-\($0)" }.joined(separator: "\n")
    let exec = AssistantToolExecution(
        callID: "c-big",
        toolName: "run_command",
        argumentsJSON: #"{"command":"journalctl -n 120"}"#,
        output: "\n\n" + lines + "\n\n",
        status: .succeeded
    )
    let op = AssistantActivitySummary.SSHOperation.from(id: "tool.big", title: "Run Command", execution: exec)
    #expect(op.hasOutput)
    #expect(op.outputLineCount == 120)
    let preview = op.outputPreview(maxLines: 60)
    #expect(preview.remainingLines == 60)
    #expect(preview.text.hasPrefix("line-1\n"))
    #expect(preview.text.hasSuffix("line-60"))
}

@Test func balancedEmitter_coalescesAndPreservesOrderUnderSlowConsumer() async {
    actor Collector {
        var chunks: [String] = []
        var active = 0
        var maxConcurrent = 0

        func receive(_ chunk: String) async {
            active += 1
            maxConcurrent = max(maxConcurrent, active)
            try? await Task.sleep(for: .milliseconds(20))
            chunks.append(chunk)
            active -= 1
        }

        func snapshot() -> (joined: String, maxConcurrent: Int, count: Int) {
            (chunks.joined(), maxConcurrent, chunks.count)
        }
    }

    let collector = Collector()
    let emitter = BalancedEmitter(duration: 0.12, frequency: 20, adaptiveToLength: true) { chunk in
        await collector.receive(chunk)
    }

    for i in 0 ..< 40 {
        await emitter.add("tok\(i) ")
    }
    await emitter.flushAndWait()

    let result = await collector.snapshot()
    let expected = (0 ..< 40).map { "tok\($0) " }.joined()
    #expect(result.joined == expected)
    #expect(result.maxConcurrent == 1)
    #expect(result.count < 40)
}

@Test func targetScope_roundTripsViaCustomMetadataAndLegacyJSON() throws {
    let hostID = UUID()
    var conv = AssistantConversation(title: "Prod")
    conv.targetScope = .hosts([hostID])
    let data = try JSONEncoder().encode(conv)
    let decoded = try JSONDecoder().decode(AssistantConversation.self, from: data)
    #expect(decoded.targetScope == .hosts([hostID]))

    let legacyJSON = """
    {
      "id": "33333333-3333-3333-3333-333333333333",
      "title": "Group Chat",
      "targetScope": { "group": { "_0": "production" } }
    }
    """
    let legacyConv = try JSONDecoder().decode(AssistantConversation.self, from: Data(legacyJSON.utf8))
    #expect(legacyConv.targetScope == .group("production"))
}

@Test @MainActor func tamioBuiltinToolsAndOpsSkillsCatalog() {
    let tools = TamioMCPBuiltinTool.allBuiltInMCPTools()
    #expect(!tools.isEmpty)
    #expect(tools.contains(where: { $0.functionName == "run_command" && $0.group == .remoteShell }))
    #expect(tools.contains(where: { $0.functionName == "list_hosts" && $0.group == .observation }))
    #expect(ServerOpsSkillsCatalog.builtInSkills.count == 14)

    #if canImport(FoundationModels)
    if #available(macOS 26.0, iOS 26.0, *) {
        let toolSet = AssistantToolSet(tools: tools, injectReason: true)
        let proxies = AssistantFoundationModelsToolProxy.makeProxies(from: toolSet) { _ in "{}" }
        #expect(proxies.count == tools.count)
        #expect(proxies.contains(where: { $0.name == "run_command" }))
        #expect(proxies.contains(where: { $0.name == "list_hosts" }))
        #expect(proxies.contains(where: { $0.name == "get_metrics" }))
    }
    #endif
}
