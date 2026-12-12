//
//  AgentBridge.swift
//  Tamio (macOS)
//
//  What the MCP server needs from the app: the user's approval (a sheet on
//  the window naming the agent, the action, the command and the servers),
//  live status from the server cards' sessions, and port forward sessions.
//  Starts the server when Settings › MCP has it on, which is the default.
//

import MachineStatus
import MachineStatusView
import SwiftUI
import TamioModule

@MainActor
final class AgentBridge: ObservableObject, AgentEnvironment {
    static let shared = AgentBridge()
    static let enabledKey = "sb.moe.tamio.mcp.enabled"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            apply()
        }
    }

    @Published private(set) var isRunning = false
    /// Agents allowed to act without asking until revoked.
    @Published private(set) var alwaysAllowed = AgentServer.shared.alwaysAllowed

    func revokeAlways(_ client: String) {
        AgentServer.shared.revokeAlways(client)
        alwaysAllowed = AgentServer.shared.alwaysAllowed
    }

    /// Where agents launch the server from.
    static var helperPath: String {
        Bundle.main.url(forResource: "tamio-mcp", withExtension: nil)?.path
            ?? "/Applications/Tamio.app/Contents/Resources/tamio-mcp"
    }

    static var skillFolder: URL? {
        Bundle.main.url(forResource: "skills", withExtension: nil)?.appendingPathComponent("tamio")
    }

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func start() {
        AgentServer.shared.environment = self
        apply()
    }

    private func apply() {
        if isEnabled { AgentSocket.shared.start() } else { AgentSocket.shared.stop() }
        isRunning = AgentSocket.shared.isRunning
    }

    /// Optional hook for in-app macOS AI Assistant inline approval cards.
    var inlineApprovalHandler: ((AgentRequest) async -> Bool?)?

    // MARK: - AgentEnvironment

    func approve(_ request: AgentRequest) async -> Bool {
        if let handler = inlineApprovalHandler, let decision = await handler(request) {
            return decision
        }
        Mac.activate()
        let serversPrefix = String(localized: "Servers: ")
        let moreServers = request.hosts.count > 12 ? " " + String(localized: "and \(request.hosts.count - 12) more") : ""
        let hosts = request.hosts.isEmpty ? "" : "\n\n" + serversPrefix + request.hosts.prefix(12).joined(separator: ", ") + moreServers
        let detail = request.detail.count > 1200 ? String(request.detail.prefix(1200)) + "…" : request.detail
        let forTask = request.task.map { String(localized: "For: \($0)\n\n") } ?? ""
        let riskLine: String = {
            guard let risk = request.risk else { return "" }
            let reasons = risk.reasons.isEmpty ? "" : " — " + risk.reasons.joined(separator: "; ")
            switch risk.level {
            case .destructive:
                return String(localized: "⚠️ Risk: \(risk.level.localizedLabel)\(reasons)\n\n")
            case .modify where !risk.reasons.isEmpty:
                return String(localized: "Risk: \(risk.level.localizedLabel)\(reasons)\n\n")
            default:
                return ""
            }
        }()
        return await withCheckedContinuation { continuation in
            Mac.alert(
                message: String(localized: "\(request.client) wants to: \(request.title)"),
                informative: riskLine + forTask + detail + hosts,
                buttons: [
                    String(localized: "Allow"),
                    String(localized: "Allow for 1 Hour"),
                    String(localized: "Always Allow"),
                    String(localized: "Deny")
                ]
            ) { index, _ in
                switch index {
                case 0: continuation.resume(returning: true)
                case 1:
                    AgentServer.shared.allowForAnHour(request.client)
                    continuation.resume(returning: true)
                case 2:
                    AgentServer.shared.allowAlways(request.client)
                    self.alwaysAllowed = AgentServer.shared.alwaysAllowed
                    continuation.resume(returning: true)
                default: continuation.resume(returning: false)
                }
            }
        }
    }

    func prepareMetrics(for machines: [RDMachine.ID]) {
        LiveStatusCenter.shared.lease(machines)
    }

    func metrics(for machine: RDMachine.ID) async -> JSONValue? {
        guard let session = await LiveStatusCenter.shared.requestSession(for: machine), session.status.hasData else { return nil }
        let status = session.status
        let root = status.fileSystem.elements.first { $0.mountPoint == "/" }
        let physical = status.network.elements.filter { !NetworkFilter.isVirtual($0.device) }
        func number(_ value: Double) -> JSONValue { .number((value * 10).rounded() / 10) }
        return [
            "os": .string(status.system.releaseName),
            "hostname": .string(status.system.hostname),
            "uptimeSeconds": number(status.system.uptimeSec),
            "cores": .number(Double(status.cores)),
            "cpuPercent": number(Double(status.processor.summary.sumUsed)),
            "load": [number(Double(status.system.load1)), number(Double(status.system.load5)), number(Double(status.system.load15))],
            "memoryPercent": number(status.memoryUsedPercent),
            "memoryUsedBytes": number(status.memoryUsedKB * 1000),
            "memoryTotalBytes": number(status.memory.memTotal * 1000),
            "swapUsedBytes": number(max(0, status.memory.swapTotal - status.memory.swapFree) * 1000),
            "disks": .array(status.fileSystem.elements.map {
                ["mount": .string($0.mountPoint), "usedPercent": number(Double($0.percent)), "used": .string($0.used), "size": .string($0.size)]
            }),
            "rootDiskPercent": root.map { number(Double($0.percent)) } ?? .null,
            "networkUpBytesPerSecond": number(Double(physical.map(\.txBytesPerSec).reduce(0, +))),
            "networkDownBytesPerSecond": number(Double(physical.map(\.rxBytesPerSec).reduce(0, +))),
            "trafficSinceBootUpBytes": number(Double(physical.map(\.txBytesTotal).reduce(0, +))),
            "trafficSinceBootDownBytes": number(Double(physical.map(\.rxBytesTotal).reduce(0, +))),
            "updated": .string(session.lastUpdate.map { ISO8601DateFormatter().string(from: $0) } ?? ""),
        ]
    }

    func isForwarding(_ forward: RDPortForward.ID) -> Bool {
        PortForwardBackend.shared.sessionExists(withPortForwardID: forward)
    }

    func startForward(_ forward: RDPortForward.ID) {
        PortForwardBackend.shared.createSession(withPortForwardID: forward)
    }

    func stopForward(_ forward: RDPortForward.ID) {
        PortForwardBackend.shared.endSession(withPortForwardID: forward)
    }

    func appStatus() -> JSONValue {
        let openTerminals = TerminalManager.shared.sessionContexts.count
        let openFiles = FileTransferManager.shared.transfers.count
        let openMonitors = MonitorCenter.shared.sessions.count
        return [
            "supported": true,
            "bundleIdentifier": .string(Bundle.main.bundleIdentifier ?? "sb.moe.tamio"),
            "activeRoute": .string(String(describing: AppRouter.shared.route)),
            "openTerminals": .number(Double(openTerminals)),
            "openFileSessions": .number(Double(openFiles)),
            "openMonitors": .number(Double(openMonitors)),
            "settings": [
                "open_interface_automatically": .bool(TamioStore.shared.openInterfaceAutomatically),
                "show_hidden_files": .bool(UserDefaults.standard.bool(forKey: FilesPreference.showsHiddenKey)),
                "live_status_enabled": .bool(LiveStatusCenter.shared.isEnabled),
                "monitor_interval": .number(Double(TamioStore.shared.monitorInterval)),
                "redact_secrets": .bool(SecretRedactor.isEnabled),
            ],
        ]
    }

    func listSessions() -> JSONValue {
        var items: [JSONValue] = []
        for ctx in TerminalManager.shared.sessionContexts {
            items.append([
                "session_id": .string(ctx.id.uuidString),
                "kind": "terminal",
                "title": .string(ctx.displayName),
                "host": .string(ctx.remoteType == .machine ? ctx.machine.name : "local"),
                "closed": .bool(ctx.closed),
            ])
        }
        for transfer in FileTransferManager.shared.transfers {
            items.append([
                "session_id": .string(transfer.id.uuidString),
                "kind": "files",
                "title": .string(transfer.machine.name),
                "host": .string(transfer.machine.name),
                "closed": .bool(transfer.connectionPhase == .closed),
            ])
        }
        for monitor in MonitorCenter.shared.sessions {
            items.append([
                "session_id": .string(monitor.id.uuidString),
                "kind": "monitor",
                "title": .string(monitor.machine.name),
                "host": .string(monitor.machine.name),
                "closed": false,
            ])
        }
        return ["supported": true, "sessions": .array(items)]
    }

    func openTerminal(machine: RDMachine.ID?, initialCommand: String?) -> JSONValue {
        MainWindow.show()
        if let machine {
            if let initialCommand, !initialCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AppRouter.shared.openTerminal(machine: machine, initialCommand: initialCommand)
            } else {
                AppRouter.shared.openTerminal(machine: machine, force: true)
            }
            let name = TamioStore.shared.machineGroup[machine].name
            return ["opened": true, "kind": "ssh", "host": .string(name)]
        } else {
            AppRouter.shared.openLocalTerminal()
            if let initialCommand, !initialCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let latest = TerminalManager.shared.sessionContexts.last
            {
                latest.termInterface.sendInputText(initialCommand + "\n")
            }
            return ["opened": true, "kind": "local"]
        }
    }

    func openFiles(machine: RDMachine.ID) -> JSONValue {
        MainWindow.show()
        AppRouter.shared.openFileTransfer(machine: machine)
        return ["opened": true, "kind": "files", "host": .string(TamioStore.shared.machineGroup[machine].name)]
    }

    func openMonitor(machine: RDMachine.ID) -> JSONValue {
        MainWindow.show()
        AppRouter.shared.openMonitor(machine: machine)
        return ["opened": true, "kind": "monitor", "host": .string(TamioStore.shared.machineGroup[machine].name)]
    }

    func closeSession(id: String) -> JSONValue {
        guard let uuid = UUID(uuidString: id) else {
            return ["closed": false, "error": "Invalid session_id UUID"]
        }
        if TerminalManager.shared.sessionContexts.contains(where: { $0.id == uuid }) {
            TerminalManager.shared.closeSession(withContextID: uuid)
            return ["closed": true, "kind": "terminal", "session_id": .string(id)]
        }
        if FileTransferManager.shared.transfers.contains(where: { $0.id == uuid }) {
            FileTransferManager.shared.end(for: uuid)
            return ["closed": true, "kind": "files", "session_id": .string(id)]
        }
        if MonitorCenter.shared.session(withID: uuid) != nil {
            MonitorCenter.shared.end(uuid)
            return ["closed": true, "kind": "monitor", "session_id": .string(id)]
        }
        return ["closed": false, "error": "No open session with that session_id"]
    }

    func navigate(to destination: String) -> JSONValue {
        MainWindow.show()
        let normalized = destination.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "home": AppRouter.shared.route = .home
        case "assistant": AppRouter.shared.route = .assistant
        case "mcp": AppRouter.shared.route = .mcp
        case "servers": AppRouter.shared.route = .servers
        case "identities": AppRouter.shared.route = .identities
        case "snippets": AppRouter.shared.route = .snippets
        case "port_forward", "portforward": AppRouter.shared.route = .portForward
        case "settings": AppRouter.shared.openSettings()
        default:
            return ["navigated": false, "error": .string("Unknown destination \(destination)")]
        }
        return ["navigated": true, "destination": .string(normalized)]
    }

    func updateAppSettings(_ settings: JSONValue) -> JSONValue {
        var applied: [String] = []
        if let interval = settings["monitor_interval"]?.int {
            let clamped = max(3, min(60, interval))
            TamioStore.shared.monitorInterval = clamped
            applied.append("monitor_interval=\(clamped)")
        }
        if let live = settings["live_status_enabled"]?.bool {
            LiveStatusCenter.shared.isEnabled = live
            applied.append("live_status_enabled=\(live)")
        }
        if let autoOpen = settings["open_interface_automatically"]?.bool {
            TamioStore.shared.openInterfaceAutomatically = autoOpen
            applied.append("open_interface_automatically=\(autoOpen)")
        }
        if let showHidden = settings["show_hidden_files"]?.bool {
            UserDefaults.standard.set(showHidden, forKey: FilesPreference.showsHiddenKey)
            applied.append("show_hidden_files=\(showHidden)")
        }
        if let redact = settings["redact_secrets"]?.bool {
            SecretRedactor.isEnabled = redact
            applied.append("redact_secrets=\(redact)")
        }
        return ["updated": .bool(!applied.isEmpty), "applied": .array(applied.map { .string($0) })]
    }

    func testMCPHandshake() async -> (ok: Bool, summary: String, toolCount: Int) {
        guard isEnabled, AgentSocket.shared.isRunning else {
            return (false, String(localized: "MCP server is currently turned off."), 0)
        }
        let session = AgentSession()
        session.clientName = "Tamio Self-Check"
        let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"Tamio Self-Check"}}}"#
        let listReq = #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#
        let initReply = await AgentServer.shared.handle(initReq, client: session)
        let listReply = await AgentServer.shared.handle(listReq, client: session)

        guard let initReply, initReply.contains("serverInfo"),
              let listReply, let data = listReply.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(JSONValue.self, from: data),
              let tools = parsed["result"]?["tools"]?.array
        else {
            return (false, String(localized: "MCP JSON-RPC handshake failed."), 0)
        }

        let socketExists = FileManager.default.fileExists(atPath: AgentSocket.path)
        guard socketExists else {
            return (false, String(localized: "Unix socket was not found at \(AgentSocket.path)."), tools.count)
        }
        return (true, String(localized: "MCP socket active · \(tools.count) tools ready"), tools.count)
    }

    // MARK: - Setup

    var claudeCommand: String { "claude mcp add tamio -- \"\(Self.helperPath)\"" }

    var codexConfig: String {
        """
        [mcp_servers.tamio]
        command = "\(Self.helperPath)"
        """
    }

    var skillInstallCommand: String {
        let source = Self.skillFolder?.path ?? "/Applications/Tamio.app/Contents/Resources/skills/tamio"
        return "mkdir -p ~/.claude/skills && cp -R \"\(source)\" ~/.claude/skills/"
    }

    /// For any agent: how to reach Tamio and where its instructions are.
    var agentPrompt: String {
        """
        My SSH servers are in Tamio, which runs an MCP server. Connect to it as a stdio MCP server \
        with the command "\(Self.helperPath)" (Claude Code: \(claudeCommand)). \
        Read the Tamio skill at "\(Self.skillFolder?.appendingPathComponent("SKILL.md").path ?? "Tamio.app/Contents/Resources/skills/tamio/SKILL.md")" \
        (also at https://github.com/missuo/tamio/tree/main/skills/tamio) and follow it: call get_activity before \
        working on a server, run commands with run_command, give each change a task naming its goal ("Install \
        nginx") so its steps are kept together, and call log_activity for anything you change by other means. Tamio never gives out passwords or private keys; ask me to approve changes.
        """
    }

    /// Copies the skill into Claude Code's or shared Agent Skills folder; returns error if any.
    func installSkill(to directory: String = "~/.claude/skills") -> String? {
        guard let source = Self.skillFolder else { return String(localized: "The skill is missing from this copy of Tamio.") }
        let expanded = (directory as NSString).expandingTildeInPath
        let skills = URL(fileURLWithPath: expanded, isDirectory: true)
        let target = skills.appendingPathComponent("tamio", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: source, to: target)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Removes the skill folder from `directory/tamio`; returns error if any.
    func uninstallSkill(from directory: String) -> String? {
        let expanded = (directory as NSString).expandingTildeInPath
        let target = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("tamio", isDirectory: true)
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        do {
            try FileManager.default.removeItem(at: target)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    nonisolated static func isSkillInstalled(in directory: String) -> Bool {
        let expanded = (directory as NSString).expandingTildeInPath
        let skillMD = URL(fileURLWithPath: expanded, isDirectory: true)
            .appendingPathComponent("tamio/SKILL.md")
        return FileManager.default.fileExists(atPath: skillMD.path)
    }
}
