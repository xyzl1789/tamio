//
//  ServerAssistant+Tamio.swift
//  TamioAssistant
//
//  Tamio's preconfigured `AssistantManager` singleton (`ServerAssistant.shared`),
//  preserving full backward compatibility with `sb.moe.tamio.ai.*` storage,
//  server scoping, MCP tool groups, Ops Skills, and Live Activity hooks.
//

import AssistantKit
import Foundation
import MachineStatus
import MachineStatusView
import TamioModule

public enum TamioAssistantConfig {
    public static let storageNamespace = "sb.moe.tamio.ai"
    public static let keychainService = "sb.moe.tamio.ai.apikeys"
    public static let diskDirectoryName = "TamioAssistant"

    public static let sshToolNames: Set<String> = [
        "run_command",
        "start_command",
        "poll_command",
        "stop_command",
        "run_snippet",
    ]

    public static let askModePrompt = """
    You are Tamio AI, the built-in SSH & Infrastructure Assistant inside Tamio, currently in read-only Ask mode.

    Security & Behavior Rules:
    1. NEVER ask for, reveal, or inspect passwords, private keys, or passphrases. Secrets stay in Tamio's encrypted Keychain.
    2. In Ask mode you cannot invoke live SSH commands or MCP tools directly. Answer clearly from the user's question, attached terminal captures/logs, and saved host context below.
    3. If answering accurately requires running SSH commands, inspecting live metrics, or modifying server inventory, call `request_agent_mode` with a concise explanation so the user can approve switching to Agent mode.
    4. Reply in the same language the user writes in. Format shell commands in fenced code blocks and lead with clear conclusions.
    """

    public static let agentModePrompt = """
    You are Tamio AI, the built-in SSH & Infrastructure Assistant inside Tamio.

    Security & Operational Rules:
    1. NEVER attempt to retrieve, infer, print, or transmit SSH passwords, private keys, or passphrases.
    2. Always prefer real tool calls (`list_hosts`, `get_metrics`, `run_command`, `start_command`, `poll_command`, `run_snippet`) over guessing live server state.
    3. Every tool accepts a required `reason` string: explain concisely in the user's language why you are making each tool call.
    4. Respect the user's target server scope for the active conversation. Use exact server IDs or names from the scope when targeting commands.
    5. When a task matches an available Ops Skill in `<available_skills>`, call `load_skill` first to read its exact checklist before running commands.
    6. Group multi-command workflows under a consistent `task` name so Tamio's per-server activity history stays organized.
    7. If the user denies a command or mutation approval, acknowledge calmly and never retry the denied action unasked.
    8. Reply in the user's language, highlight verified metrics/exit codes, and put actionable commands in fenced bash/zsh blocks.
    """

    public static let compressionPrompt = """
    You are a technical site-reliability assistant compressing a Tamio SSH troubleshooting session into a structured Markdown handoff brief:
    1. Preserve exact server names, IPs/addresses, verified metrics, exit codes, file paths, service names, and error messages.
    2. Separate confirmed findings, executed commands/outcomes, and open next steps into crisp bullet points.
    3. Omit verbose raw logs already summarized while keeping exact actionable identifiers. Do not expose secrets.
    4. Match the original conversation language. Do not wrap the entire output in a Markdown fence.
    """

    public static var configuration: AssistantConfiguration {
        AssistantConfiguration(
            appName: "Tamio",
            assistantName: "Tamio AI",
            storageNamespace: storageNamespace,
            keychainService: keychainService,
            diskDirectoryName: diskDirectoryName,
            defaultClientName: "Tamio AI",
            defaultContextTokenBudget: 200_000,
            contextTokenBudgetPresets: [64_000, 128_000, 200_000, 400_000, 1_000_000],
            maxRemoteToolRounds: 64,
            askModeSystemPrompt: askModePrompt,
            agentModeSystemPrompt: agentModePrompt,
            compressionSystemPrompt: compressionPrompt,
            supportsAskMode: true,
            supportsAgentModeUpgrade: true,
            toolGroups: AssistantToolGroup.allCases.map(\.descriptor),
            builtInSkills: ServerOpsSkillsCatalog.builtInSkills,
            skillCategories: ServerOpsSkillCategory.allCases.map(\.descriptor),
            rewriteActions: AssistantRewriteAction.defaultPresets,
            defaultWelcomePrompts: [
                AssistantPromptPreset(
                    id: "fleet-health",
                    title: String(localized: "Fleet Health Check"),
                    subtitle: String(localized: "Inspect CPU, memory, disk & uptime across servers"),
                    systemImage: "heart.text.square",
                    prompt: String(localized: "Check the live health, CPU, memory, and disk usage of my servers and flag anything approaching capacity.")
                ),
                AssistantPromptPreset(
                    id: "disk-cleanup",
                    title: String(localized: "Find Disk Hogs"),
                    subtitle: String(localized: "Locate large directories, Docker images & old logs"),
                    systemImage: "internaldrive",
                    prompt: String(localized: "Check filesystem usage across scoped servers and safely identify large directories, rotated logs, or unused Docker artifacts.")
                ),
                AssistantPromptPreset(
                    id: "service-triage",
                    title: String(localized: "Triage Failed Services"),
                    subtitle: String(localized: "Inspect systemd units, ports & recent journald errors"),
                    systemImage: "stethoscope",
                    prompt: String(localized: "Check for any failed systemd units, high-restart containers, or recent critical log errors.")
                ),
                AssistantPromptPreset(
                    id: "security-audit",
                    title: String(localized: "Quick Security Posture"),
                    subtitle: String(localized: "Review SSH config, open ports & failed login attempts"),
                    systemImage: "lock.shield",
                    prompt: String(localized: "Perform a read-only security posture audit covering listening ports, sshd hardening settings, firewall status, and recent auth failures.")
                ),
            ],
            builtInTemplates: [
                AssistantChatTemplate(
                    id: UUID(uuidString: "B2000000-0000-0000-0000-000000000001")!,
                    name: String(localized: "Incident Triage"),
                    icon: "🚨",
                    systemPrompt: String(
                        localized: "Act as a calm site-reliability engineer during a live outage. Verify symptoms with read-only commands first, isolate root cause before proposing changes, and separate immediate mitigation from long-term fixes."
                    ),
                    inheritDefaultPrompt: true,
                    isBuiltIn: true
                ),
                AssistantChatTemplate(
                    id: UUID(uuidString: "B2000000-0000-0000-0000-000000000002")!,
                    name: String(localized: "Linux & Docker Ops"),
                    icon: "🐳",
                    systemPrompt: String(
                        localized: "Focus on systemd units, Docker/Compose stacks, reverse proxies, networking, and disk health. Prefer idempotent, non-destructive diagnostics and clearly flag any service restarts."
                    ),
                    inheritDefaultPrompt: true,
                    isBuiltIn: true
                ),
                AssistantChatTemplate(
                    id: UUID(uuidString: "B2000000-0000-0000-0000-000000000003")!,
                    name: String(localized: "Security Auditor"),
                    icon: "🛡️",
                    systemPrompt: String(
                        localized: "Perform read-only security hardening reviews covering SSH configuration, listening ports, firewall rules, exposed containers, and suspicious authentication activity. Rank findings by severity."
                    ),
                    inheritDefaultPrompt: true,
                    isBuiltIn: true
                ),
                AssistantChatTemplate(
                    id: UUID(uuidString: "B2000000-0000-0000-0000-000000000004")!,
                    name: String(localized: "Shell & Config Reviewer"),
                    icon: "🔍",
                    systemPrompt: String(
                        localized: "Review shell scripts, systemd units, nginx/caddy configs, and Dockerfiles for quoting bugs, race conditions, unsafe defaults, and minimal safe diffs."
                    ),
                    inheritDefaultPrompt: true,
                    isBuiltIn: true
                ),
            ],
            operationToolNames: sshToolNames,
            privacyFootnote: String(localized: "API keys never leave Tamio's encrypted Keychain. Passwords and SSH private keys are never sent to any AI model.")
        )
    }

    @MainActor
    static let sharedManager: AssistantManager = {
        let manager = AssistantManager(configuration: TamioAssistantConfig.configuration)

        manager.dynamicSystemContextProvider = { conversation, compact in
            AssistantManager.buildTamioHostContext(for: conversation, compact: compact)
        }

        manager.dynamicToolsProvider = { _, enabledGroupIDs in
            let groups = Set(enabledGroupIDs.compactMap(AssistantToolGroup.init(rawValue:)))
            return TamioMCPBuiltinTool.allBuiltInMCPTools().filter { groups.contains($0.group) }
        }

        manager.contextFingerprintExtraProvider = { conversation in
            var hasher = Hasher()
            hasher.combine(conversation.customMetadata["targetScope"])
            hasher.combine(TamioStore.shared.machineGroup.machines.count)
            return hasher.finalize()
        }

        manager.crossSessionMemoryPriority = { candidate, active in
            switch (active.targetScope, candidate.targetScope) {
            case (.all, _), (_, .all):
                return true
            case let (.group(lg), .group(rg)):
                return lg == rg
            case let (.hosts(lh), .hosts(rh)):
                return !lh.isDisjoint(with: rh)
            default:
                return false
            }
        }

        manager.onApprovalResolved = { request, decision in
            AssistantAgentBridge.shared.resolve(request, decision: decision)
        }

        manager.onExecutingSessionsChanged = { ids in
            AssistantPlatformHooks.shared.onExecutingSessionsChanged?(ids)
        }

        // Apple Intelligence (On-Device & PCC) automatically bridges every active
        // tool in `toolSet` via `AssistantFoundationModelsToolProxy`, preserving
        // Ask/Agent mode rules, tool-group toggles, inline approvals, and traces.

        return manager
    }()
}

@MainActor
public extension AssistantManager {
    static var shared: AssistantManager {
        TamioAssistantConfig.sharedManager
    }

    static let defaultContextTokenBudget = 200_000
    static let contextTokenBudgetPresets = [64_000, 128_000, 200_000, 400_000, 1_000_000]

    // MARK: - Tool Groups Compatibility

    var enabledToolGroups: Set<AssistantToolGroup> {
        get { Set(enabledToolGroupIDs.compactMap(AssistantToolGroup.init(rawValue:))) }
        set { enabledToolGroupIDs = Set(newValue.map(\.rawValue)) }
    }

    func toggleToolGroup(_ group: AssistantToolGroup, in conversationID: UUID) {
        toggleToolGroup(group.rawValue, in: conversationID)
    }

    // MARK: - Server Target Scope

    var targetScope: AssistantTargetScope {
        get { sanitizedScope(activeConversation.targetScope) }
        set { setTargetScope(newValue, for: activeConversationID) }
    }

    func targetScope(for conversationID: UUID) -> AssistantTargetScope {
        sanitizedScope(conversation(id: conversationID)?.targetScope ?? .all)
    }

    func setTargetScope(_ scope: AssistantTargetScope, for conversationID: UUID) {
        let clean = sanitizedScope(scope)
        updateMetadata(conversationID) { conv in
            conv.targetScope = clean
        }
        activeSession.resetOnDeviceContext()
    }

    func sanitizedScope(_ scope: AssistantTargetScope) -> AssistantTargetScope {
        let machines = TamioStore.shared.machineGroup.machines
        switch scope {
        case .all:
            return .all
        case let .group(groupName):
            let validGroups = Set(machines.map(\.group).filter { !$0.isEmpty })
            return validGroups.contains(groupName) ? .group(groupName) : .all
        case let .hosts(ids):
            let validIDs = Set(machines.map(\.id))
            let kept = ids.intersection(validIDs)
            return kept.isEmpty ? .all : .hosts(kept)
        }
    }

    func resolvedScopedMachines(for conversationID: UUID? = nil) -> [RDMachine] {
        let cid = conversationID ?? activeConversationID
        let all = TamioStore.shared.machineGroup.machines
        switch sanitizedScope(conversation(id: cid)?.targetScope ?? .all) {
        case .all:
            return all
        case let .group(groupName):
            return all.filter { $0.group == groupName }
        case let .hosts(ids):
            return all.filter { ids.contains($0.id) }
        }
    }

    @discardableResult
    func createNewConversation(
        targetScope: AssistantTargetScope? = nil,
        select: Bool = true
    ) -> AssistantConversation {
        let scope = sanitizedScope(targetScope ?? .all)
        var meta: [String: AssistantJSONValue] = [:]
        if scope != .all {
            meta["targetScope"] = scope.encodedJSONValue()
        }
        return createNewConversation(pinnedSkills: nil, customMetadata: meta, select: select)
    }

    // MARK: - Dynamic Host Context

    fileprivate static func buildTamioHostContext(
        for conversation: AssistantConversation,
        compact: Bool
    ) -> String {
        let allMachines = TamioStore.shared.machineGroup.machines
        let scope = shared.sanitizedScope(conversation.targetScope)
        let scoped: [RDMachine]
        let scopeLabel: String
        switch scope {
        case .all:
            scoped = allMachines
            scopeLabel = "All saved servers (\(allMachines.count))"
        case let .group(name):
            scoped = allMachines.filter { $0.group == name }
            scopeLabel = "Group \"\(name)\" (\(scoped.count) servers)"
        case let .hosts(ids):
            scoped = allMachines.filter { ids.contains($0.id) }
            scopeLabel = "Selected servers: \(scoped.map(\.name).joined(separator: ", "))"
        }

        if scoped.isEmpty {
            return "Saved SSH servers: none configured yet."
        }

        var lines: [String] = ["Target scope: \(scopeLabel)"]
        let limit = compact ? 10 : 40
        for machine in scoped.prefix(limit) {
            let groupPart = machine.group.isEmpty ? "" : " group=\(machine.group)"
            let tagsPart = machine.tags.isEmpty ? "" : " tags=[\(machine.tags.joined(separator: ","))]"
            let accessPart = machine.agentAccess == .full ? "" : " access=\(machine.agentAccess.rawValue)"
            var metricsPart = ""
            if let live = LiveStatusCenter.shared.sessions[machine.id], live.status.hasData {
                let cpu = Int(live.status.processor.summary.sumUsed.rounded())
                let mem = Int(live.status.memoryUsedPercent.rounded())
                let disk = Int(live.status.primaryDiskUsedPercent.rounded())
                metricsPart = " [cpu=\(cpu)% mem=\(mem)% disk=\(disk)%]"
            }
            lines.append("- \(machine.name) (\(machine.remoteAddress):\(machine.remotePort))\(groupPart)\(tagsPart)\(accessPart)\(metricsPart)")
        }
        if scoped.count > limit {
            lines.append("… and \(scoped.count - limit) more server(s).")
        }

        if !compact {
            let recent = AgentServer.shared.log.entries.suffix(5)
            if !recent.isEmpty {
                lines.append("Recent agent activity: " + recent.map { "\($0.client): \($0.summary)" }.joined(separator: " | "))
            }
        }
        return lines.joined(separator: "\n")
    }
}
