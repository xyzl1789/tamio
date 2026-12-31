//
//  ServerAgentCatalog.swift
//  TamioModule
//
//  Magpie-inspired agent scanning, installation, and version management catalog,
//  read-only SSH probe script, parser, and latest-version checker shared by
//  macOS and iOS. Includes all built-in agents ported from yetone/magpie plus
//  server telemetry/Docker ops agents.
//

import Foundation
import NSRemoteShell

public enum ServerAgentCategory: String, CaseIterable, Sendable {
    case ai
    case ops
    case apps

    public var title: String {
        switch self {
        case .ai: String(localized: "AI Agents")
        case .ops: String(localized: "Ops Agents")
        case .apps: String(localized: "Desktop & IDE")
        }
    }
}

public enum ServerAgentInstallMethod: String, Sendable, Equatable {
    case selfManaged
    case npm
    case homebrew
    case docker
    case appBundle
    case script
    case unknown

    public var title: String {
        switch self {
        case .selfManaged: String(localized: "Official")
        case .npm: "npm"
        case .homebrew: "Homebrew"
        case .docker: "Docker"
        case .appBundle: String(localized: "App")
        case .script: String(localized: "Installer")
        case .unknown: String(localized: "Binary")
        }
    }
}

public enum ServerAgentLatestSource: Hashable, Sendable {
    case npm(String)
    case pypi(String)
    case githubRelease(repo: String)
    case plainText(URL)
    case jsonVersion(URL)
}

public struct ServerAgentInstallOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let command: String
    public let isInteractive: Bool
    public let note: String?

    public init(
        id: String,
        label: String,
        command: String,
        isInteractive: Bool = false,
        note: String? = nil
    ) {
        self.id = id
        self.label = label
        self.command = command
        self.isInteractive = isInteractive
        self.note = note
    }
}

public struct ServerAgentMacApp: Hashable, Sendable {
    public let name: String
    public let bundleID: String?

    public init(_ name: String, bundleID: String? = nil) {
        self.name = name
        self.bundleID = bundleID
    }
}

public struct ServerAgentLinuxApp: Hashable, Sendable {
    public let dir: String
    public let requiredFile: String?
    public let forbiddenFile: String?

    public init(_ dir: String, requiredFile: String? = nil, forbiddenFile: String? = nil) {
        self.dir = dir
        self.requiredFile = requiredFile
        self.forbiddenFile = forbiddenFile
    }
}

public struct ServerAgentDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let category: ServerAgentCategory
    public let summary: String
    /// Name of the 1-to-1 brand asset in MachineStatusView's AgentIcons.xcassets.
    public let iconAsset: String
    public let binaryNames: [String]
    /// Known non-PATH executable locations checked directly (e.g. `/opt/nezha/agent/nezha-agent`).
    public let extraPaths: [String]
    /// systemd unit name prefixes whose `ExecStart=` paths are inspected read-only (no `systemctl`).
    public let systemdUnits: [String]
    /// macOS `.app` bundle names (and optional CFBundleIdentifier) checked in `/Applications` and `~/Applications`.
    public let macApps: [ServerAgentMacApp]
    /// Linux desktop installation directories (with optional marker checks matching yetone/magpie).
    public let linuxApps: [ServerAgentLinuxApp]
    /// Shell glob patterns (using `$HOME`) matching installed IDE extensions or plugins.
    public let extensionGlobs: [String]
    /// Substrings matched against Docker/Podman container name or image (for container ops agents).
    public let dockerPatterns: [String]
    public let versionCommand: String?
    /// Optional read-only command run on the remote host (only when installed)
    /// to discover the latest available version when no public npm/PyPI/GitHub
    /// release endpoint exists (e.g. `agy changelog`).
    public let remoteLatestCommand: String?
    public let npmPackage: String?
    public let npmLegacyPackage: String?
    public let homebrewFormula: String?
    public let dockerImage: String?
    public let latestSource: ServerAgentLatestSource?
    /// Nil for catalog-only agents (e.g. desktop/IDE apps or CLIs without a verified headless installer).
    public let installCommand: String?
    /// Optional list of alternative installation methods (e.g. Docker, Podman, apt, Homebrew, script).
    public let installOptions: [ServerAgentInstallOption]
    /// True when the official installer interactively prompts for values (e.g. dashboard host/secret)
    /// and therefore needs a real SSH PTY terminal instead of in-place exec.
    public let isInteractive: Bool
    public let selfUpdateCommand: String?
    public let selfPathMarkers: [String]
    public let uninstallCommand: String?
    public let installNote: String?
    public let docsURL: URL

    public init(
        id: String,
        name: String,
        category: ServerAgentCategory,
        summary: String,
        iconAsset: String,
        binaryNames: [String],
        extraPaths: [String] = [],
        systemdUnits: [String] = [],
        macApps: [ServerAgentMacApp] = [],
        linuxApps: [ServerAgentLinuxApp] = [],
        extensionGlobs: [String] = [],
        dockerPatterns: [String] = [],
        versionCommand: String? = nil,
        remoteLatestCommand: String? = nil,
        npmPackage: String? = nil,
        npmLegacyPackage: String? = nil,
        homebrewFormula: String? = nil,
        dockerImage: String? = nil,
        latestSource: ServerAgentLatestSource? = nil,
        installCommand: String? = nil,
        installOptions: [ServerAgentInstallOption] = [],
        isInteractive: Bool = false,
        selfUpdateCommand: String? = nil,
        selfPathMarkers: [String] = [],
        uninstallCommand: String? = nil,
        installNote: String? = nil,
        docsURL: URL
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.summary = summary
        self.iconAsset = iconAsset
        self.binaryNames = binaryNames
        self.extraPaths = extraPaths
        self.systemdUnits = systemdUnits
        self.macApps = macApps
        self.linuxApps = linuxApps
        self.extensionGlobs = extensionGlobs
        self.dockerPatterns = dockerPatterns
        self.versionCommand = versionCommand
        self.remoteLatestCommand = remoteLatestCommand
        self.npmPackage = npmPackage
        self.npmLegacyPackage = npmLegacyPackage
        self.homebrewFormula = homebrewFormula
        self.dockerImage = dockerImage
        self.latestSource = latestSource
        self.installCommand = installCommand
        self.installOptions = installOptions
        self.isInteractive = isInteractive
        self.selfUpdateCommand = selfUpdateCommand
        self.selfPathMarkers = selfPathMarkers
        self.uninstallCommand = uninstallCommand
        self.installNote = installNote
        self.docsURL = docsURL
    }
}

public struct ServerAgentStatus: Identifiable, Equatable, Sendable {
    public var id: String { descriptor.id }
    public let descriptor: ServerAgentDescriptor
    public let isInstalled: Bool
    public let version: String?
    public let rawVersion: String?
    public let latestVersion: String?
    public let binaryPath: String?
    public let realPath: String?
    public let installMethod: ServerAgentInstallMethod?
    public let offPath: Bool
    public let containerName: String?
    public let containerImage: String?

    public init(
        descriptor: ServerAgentDescriptor,
        isInstalled: Bool,
        version: String? = nil,
        rawVersion: String? = nil,
        latestVersion: String? = nil,
        binaryPath: String? = nil,
        realPath: String? = nil,
        installMethod: ServerAgentInstallMethod? = nil,
        offPath: Bool = false,
        containerName: String? = nil,
        containerImage: String? = nil
    ) {
        self.descriptor = descriptor
        self.isInstalled = isInstalled
        self.version = version
        self.rawVersion = rawVersion
        self.latestVersion = latestVersion
        self.binaryPath = binaryPath
        self.realPath = realPath
        self.installMethod = installMethod
        self.offPath = offPath
        self.containerName = containerName
        self.containerImage = containerImage
    }

    public func withLatestVersion(_ latest: String?) -> ServerAgentStatus {
        ServerAgentStatus(
            descriptor: descriptor,
            isInstalled: isInstalled,
            version: version,
            rawVersion: rawVersion,
            latestVersion: latest,
            binaryPath: binaryPath,
            realPath: realPath,
            installMethod: installMethod,
            offPath: offPath,
            containerName: containerName,
            containerImage: containerImage
        )
    }

    public var hasUpdate: Bool {
        guard isInstalled, let version, let latestVersion else { return false }
        return ServerAgentVersion.isNewer(latestVersion, than: version)
    }

    public var isUpToDate: Bool {
        guard isInstalled,
              let version,
              let latestVersion,
              ServerAgentVersion.extract(from: version) != nil,
              ServerAgentVersion.extract(from: latestVersion) != nil
        else { return false }
        return !ServerAgentVersion.isNewer(latestVersion, than: version)
    }

    /// Update command matching how the agent was originally installed (Magpie-style).
    public var updateCommand: String? {
        switch installMethod {
        case .selfManaged:
            if let selfCmd = descriptor.selfUpdateCommand { return selfCmd }
        case .npm:
            if let pkg = effectiveNpmPackage { return "npm install -g \(pkg)@latest" }
        case .homebrew:
            if let formula = descriptor.homebrewFormula { return "brew upgrade \(formula)" }
        case .docker:
            if let image = descriptor.dockerImage {
                return "docker pull \(image)"
            }
        case .appBundle:
            return nil
        case .script, .unknown, .none:
            break
        }
        return descriptor.selfUpdateCommand ?? descriptor.installCommand
    }

    /// Uninstall command matching how the agent was installed when safely known.
    public var uninstallCommand: String? {
        switch installMethod {
        case .npm:
            if let pkg = effectiveNpmPackage { return "npm uninstall -g \(pkg)" }
        case .homebrew:
            if let formula = descriptor.homebrewFormula { return "brew uninstall \(formula)" }
        case .docker:
            if let containerName, !containerName.isEmpty { return "docker rm -f \(containerName)" }
        case .appBundle:
            return nil
        case .selfManaged, .script, .unknown, .none:
            break
        }
        if let custom = descriptor.uninstallCommand { return custom }
        if let binaryPath, !binaryPath.isEmpty {
            if binaryPath.hasSuffix(".app") || binaryPath.contains("/extensions/") || binaryPath.contains("/plugins/") {
                return nil
            }
            return "rm -f \(binaryPath)"
        }
        return nil
    }

    private var effectiveNpmPackage: String? {
        // OpenCode v1 lives on `opencode-ai` while v2+ lives on `@opencode/cli`.
        if descriptor.id == "opencode", let version,
           let major = version.split(separator: ".").first.flatMap({ Int($0) }), major < 2,
           let legacy = descriptor.npmLegacyPackage
        {
            return legacy
        }
        return descriptor.npmPackage
    }

    public var locationLine: String? {
        if let binaryPath, !binaryPath.isEmpty {
            return binaryPath
        }
        if let containerName, !containerName.isEmpty {
            if let containerImage, !containerImage.isEmpty {
                return "docker: \(containerName) (\(containerImage))"
            }
            return "docker: \(containerName)"
        }
        return nil
    }
}

public enum ServerAgentVersion {
    /// Extracts the first semantic version (e.g. `2.1.358`) from CLI `--version` output.
    public static func extract(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"(?i)\bv?(\d+\.\d+(?:\.\d+)?(?:-[0-9A-Za-z.\-]+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let range = Range(match.range(at: 1), in: trimmed)
        else { return nil }
        return String(trimmed[range])
    }

    /// Returns true if `candidate` represents a strictly newer version than `current`.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let lhs = parseNumeric(candidate), let rhs = parseNumeric(current) else { return false }
        let count = max(lhs.count, rhs.count)
        for i in 0 ..< count {
            let l = i < lhs.count ? lhs[i] : 0
            let r = i < rhs.count ? rhs[i] : 0
            if l != r { return l > r }
        }
        // Treat stable release (no prerelease tag) as newer than prerelease of same core version.
        let lPre = candidate.contains("-")
        let rPre = current.contains("-")
        if lPre != rPre { return !lPre }
        return false
    }

    private static func parseNumeric(_ raw: String) -> [Int]? {
        let core = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .drop(while: { $0 == "v" || $0 == "V" })
            .prefix(while: { $0 != "-" && $0 != "+" })
        let parts = core.split(separator: ".").compactMap { Int($0) }
        return parts.count >= 2 ? parts : nil
    }
}

public enum ServerAgentCatalog {
    public static let all: [ServerAgentDescriptor] = [
        // MARK: Core AI Agents (curated)
        ServerAgentDescriptor(
            id: "claude-code",
            name: "Claude Code",
            category: .ai,
            summary: String(localized: "Anthropic’s terminal coding agent."),
            iconAsset: "agent-claude-code",
            binaryNames: ["claude"],
            versionCommand: "claude --version",
            npmPackage: "@anthropic-ai/claude-code",
            homebrewFormula: "claude-code",
            latestSource: .npm("@anthropic-ai/claude-code"),
            installCommand: "curl -fsSL https://claude.ai/install.sh | bash",
            selfUpdateCommand: "claude update",
            selfPathMarkers: ["/claude/versions/", "/.local/share/claude/"],
            docsURL: URL(string: "https://docs.anthropic.com/en/docs/claude-code")!
        ),
        ServerAgentDescriptor(
            id: "codex-cli",
            name: "Codex CLI",
            category: .ai,
            summary: String(localized: "OpenAI’s coding agent for the terminal."),
            iconAsset: "agent-codex-cli",
            binaryNames: ["codex"],
            macApps: [.init("ChatGPT.app", bundleID: "com.openai.codex"), .init("Codex.app", bundleID: "com.openai.codex")],
            linuxApps: [.init("/usr/lib/chatgpt")],
            versionCommand: "codex --version",
            npmPackage: "@openai/codex",
            homebrewFormula: "codex",
            latestSource: .npm("@openai/codex"),
            installCommand: "curl -fsSL https://chatgpt.com/codex/install.sh | sh",
            selfUpdateCommand: "codex update",
            selfPathMarkers: ["/packages/standalone/"],
            docsURL: URL(string: "https://github.com/openai/codex")!
        ),
        ServerAgentDescriptor(
            id: "opencode",
            name: "OpenCode",
            category: .ai,
            summary: String(localized: "Open-source terminal AI coding agent."),
            iconAsset: "agent-opencode",
            binaryNames: ["opencode"],
            macApps: [.init("OpenCode.app", bundleID: "ai.opencode.desktop"), .init("OpenCode Beta.app", bundleID: "ai.opencode.desktop.beta"), .init("OpenCode Dev.app", bundleID: "ai.opencode.desktop.dev"), .init("OpenCode (Rune).app", bundleID: "anomaly.opencode-rune")],
            linuxApps: [.init("/opt/OpenCode"), .init("/opt/OpenCode Beta"), .init("/opt/OpenCode Dev")],
            versionCommand: "opencode --version",
            npmPackage: "@opencode/cli",
            npmLegacyPackage: "opencode-ai",
            homebrewFormula: "opencode",
            latestSource: .npm("@opencode/cli"),
            installCommand: "curl -fsSL https://opencode.ai/v2/install | bash",
            selfUpdateCommand: "opencode upgrade",
            selfPathMarkers: ["/.opencode/bin/"],
            docsURL: URL(string: "https://opencode.ai")!
        ),
        ServerAgentDescriptor(
            id: "gemini-cli",
            name: "Gemini CLI",
            category: .ai,
            summary: String(localized: "Google’s open-source Gemini CLI agent."),
            iconAsset: "agent-gemini-cli",
            binaryNames: ["gemini"],
            versionCommand: "gemini --version",
            npmPackage: "@google/gemini-cli",
            homebrewFormula: "gemini-cli",
            latestSource: .npm("@google/gemini-cli"),
            installCommand: "npm install -g @google/gemini-cli",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/google-gemini/gemini-cli")!
        ),
        ServerAgentDescriptor(
            id: "aider",
            name: "Aider",
            category: .ai,
            summary: String(localized: "AI pair programming agent for git repositories."),
            iconAsset: "agent-aider",
            binaryNames: ["aider"],
            versionCommand: "aider --version",
            latestSource: .pypi("aider-chat"),
            installCommand: "curl -LsSf https://aider.chat/install.sh | sh",
            selfUpdateCommand: "aider --upgrade",
            selfPathMarkers: ["/.local/share/uv/", "/.local/bin/aider"],
            docsURL: URL(string: "https://aider.chat")!
        ),
        ServerAgentDescriptor(
            id: "openclaw",
            name: "OpenClaw",
            category: .ai,
            summary: String(localized: "Self-hosted autonomous AI assistant runtime."),
            iconAsset: "agent-openclaw",
            binaryNames: ["openclaw"],
            versionCommand: "openclaw --version",
            npmPackage: "openclaw",
            latestSource: .npm("openclaw"),
            installCommand: "curl -fsSL https://openclaw.ai/install.sh | bash",
            selfUpdateCommand: "openclaw update",
            selfPathMarkers: ["/.openclaw/"],
            docsURL: URL(string: "https://openclaw.ai")!
        ),

        // MARK: Ops Agents
        ServerAgentDescriptor(
            id: "node-exporter",
            name: "Node Exporter",
            category: .ops,
            summary: String(localized: "Prometheus hardware and OS metrics collector."),
            iconAsset: "agent-node-exporter",
            binaryNames: ["node_exporter", "prometheus-node-exporter"],
            extraPaths: ["/usr/local/bin/node_exporter", "/usr/bin/node_exporter", "/usr/bin/prometheus-node-exporter", "/opt/node_exporter/node_exporter", "/opt/homebrew/bin/node_exporter", "/opt/homebrew/opt/node_exporter/bin/node_exporter", "/usr/local/opt/node_exporter/bin/node_exporter"],
            systemdUnits: ["node_exporter", "prometheus-node-exporter"],
            dockerPatterns: ["node-exporter", "node_exporter"],
            versionCommand: "node_exporter --version",
            dockerImage: "quay.io/prometheus/node-exporter:latest",
            latestSource: .githubRelease(repo: "prometheus/node_exporter"),
            installCommand: "docker run -d --name=node_exporter --restart=unless-stopped --net=\"host\" --pid=\"host\" -v \"/:/host:ro,rslave\" quay.io/prometheus/node-exporter:latest --path.rootfs=/host",
            installOptions: [
                ServerAgentInstallOption(
                    id: "docker",
                    label: "Docker",
                    command: "docker run -d --name=node_exporter --restart=unless-stopped --net=\"host\" --pid=\"host\" -v \"/:/host:ro,rslave\" quay.io/prometheus/node-exporter:latest --path.rootfs=/host",
                    note: String(localized: "Runs via Docker on port 9100.")
                ),
                ServerAgentInstallOption(
                    id: "podman",
                    label: "Podman",
                    command: "podman run -d --name=node_exporter --restart=unless-stopped --net=\"host\" --pid=\"host\" -v \"/:/host:ro,rslave\" quay.io/prometheus/node-exporter:latest --path.rootfs=/host",
                    note: String(localized: "Runs via Podman on port 9100.")
                ),
                ServerAgentInstallOption(
                    id: "apt",
                    label: "APT (Debian / Ubuntu)",
                    command: "sudo apt-get update && sudo apt-get install -y prometheus-node-exporter",
                    isInteractive: true,
                    note: String(localized: "Installs the distro systemd package (may prompt for sudo password).")
                ),
                ServerAgentInstallOption(
                    id: "brew",
                    label: "Homebrew (macOS)",
                    command: "brew install node_exporter && brew services start node_exporter",
                    note: String(localized: "Installs via Homebrew and starts the background service.")
                ),
            ],
            installNote: String(localized: "Supports Docker, Podman, APT, or Homebrew (port 9100)."),
            docsURL: URL(string: "https://github.com/prometheus/node_exporter")!
        ),
        ServerAgentDescriptor(
            id: "beszel-agent",
            name: "Beszel Agent",
            category: .ops,
            summary: String(localized: "Lightweight server monitoring agent with Docker stats."),
            iconAsset: "agent-beszel-agent",
            binaryNames: ["beszel-agent"],
            extraPaths: ["/opt/beszel-agent/beszel-agent", "/opt/beszel/beszel-agent", "/usr/local/bin/beszel-agent", "/opt/homebrew/bin/beszel-agent", "$HOME/beszel-agent/beszel-agent", "$HOME/.local/bin/beszel-agent"],
            systemdUnits: ["beszel-agent", "beszel"],
            dockerPatterns: ["beszel-agent", "beszel_agent", "henrygd/beszel-agent"],
            versionCommand: "beszel-agent -v",
            dockerImage: "ghcr.io/henrygd/beszel-agent:latest",
            latestSource: .githubRelease(repo: "henrygd/beszel"),
            installCommand: "docker run -d --name beszel-agent --restart unless-stopped -p 45876:45876 -v /var/run/docker.sock:/var/run/docker.sock:ro ghcr.io/henrygd/beszel-agent:latest",
            installOptions: [
                ServerAgentInstallOption(
                    id: "docker",
                    label: "Docker",
                    command: "docker run -d --name beszel-agent --restart unless-stopped -p 45876:45876 -v /var/run/docker.sock:/var/run/docker.sock:ro ghcr.io/henrygd/beszel-agent:latest",
                    note: String(localized: "Add your Beszel Hub KEY env var after launch.")
                ),
                ServerAgentInstallOption(
                    id: "podman",
                    label: "Podman",
                    command: "podman run -d --name beszel-agent --restart unless-stopped -p 45876:45876 -v /run/podman/podman.sock:/var/run/docker.sock:ro ghcr.io/henrygd/beszel-agent:latest",
                    note: String(localized: "Rootless Podman uses /run/user/$(id -u)/podman/podman.sock.")
                ),
                ServerAgentInstallOption(
                    id: "script",
                    label: String(localized: "Official Script (Linux)"),
                    command: "curl -sL https://raw.githubusercontent.com/henrygd/beszel/main/supplemental/scripts/install-agent.sh -o install-agent.sh && chmod +x install-agent.sh && ./install-agent.sh",
                    isInteractive: true,
                    note: String(localized: "Installs the native systemd service and prompts for your Hub KEY.")
                ),
                ServerAgentInstallOption(
                    id: "brew",
                    label: "Homebrew (macOS)",
                    command: "curl -sL https://get.beszel.dev/brew -o /tmp/install-agent.sh && chmod +x /tmp/install-agent.sh && /tmp/install-agent.sh",
                    isInteractive: true,
                    note: String(localized: "Installs via Homebrew on macOS and prompts for your Hub KEY.")
                ),
            ],
            installNote: String(localized: "Supports Docker, Podman, Linux script, or Homebrew."),
            docsURL: URL(string: "https://beszel.dev")!
        ),
        ServerAgentDescriptor(
            id: "komari-agent",
            name: "Komari Agent",
            category: .ops,
            summary: String(localized: "Minimal server probe for Komari panels."),
            iconAsset: "agent-komari-agent",
            binaryNames: ["komari-agent"],
            extraPaths: ["/opt/komari/agent", "/opt/komari-agent/komari-agent", "/usr/local/bin/komari-agent", "/usr/local/komari/agent", "$HOME/komari-agent", "$HOME/.local/bin/komari-agent"],
            systemdUnits: ["komari-agent", "komari"],
            dockerPatterns: ["komari-agent", "komari_agent", "komari-monitor/agent"],
            versionCommand: "komari-agent --version",
            dockerImage: "ghcr.io/komari-monitor/komari-agent:latest",
            latestSource: .githubRelease(repo: "komari-monitor/komari-agent"),
            installCommand: "curl -fsSL https://raw.githubusercontent.com/komari-monitor/komari-agent/refs/heads/main/install.sh | bash",
            installOptions: [
                ServerAgentInstallOption(
                    id: "script",
                    label: String(localized: "Official Script"),
                    command: "curl -fsSL https://raw.githubusercontent.com/komari-monitor/komari-agent/refs/heads/main/install.sh | bash",
                    isInteractive: true,
                    note: String(localized: "Follow interactive prompts to connect your panel.")
                ),
                ServerAgentInstallOption(
                    id: "docker",
                    label: "Docker",
                    command: "docker run -d --name komari-agent --restart unless-stopped --network host ghcr.io/komari-monitor/komari-agent:latest -e http://<dashboard>:25774 -t <token>",
                    isInteractive: true,
                    note: String(localized: "Replace <dashboard> and <token> with values from your Komari panel.")
                ),
                ServerAgentInstallOption(
                    id: "podman",
                    label: "Podman",
                    command: "podman run -d --name komari-agent --restart unless-stopped --network host ghcr.io/komari-monitor/komari-agent:latest -e http://<dashboard>:25774 -t <token>",
                    isInteractive: true,
                    note: String(localized: "Replace <dashboard> and <token> with values from your Komari panel.")
                ),
            ],
            isInteractive: true,
            installNote: String(localized: "Supports official script, Docker, or Podman."),
            docsURL: URL(string: "https://github.com/komari-monitor/komari-agent")!
        ),
        ServerAgentDescriptor(
            id: "nezha-agent",
            name: "Nezha Agent",
            category: .ops,
            summary: String(localized: "Telemetry agent for Nezha Dashboard."),
            iconAsset: "agent-nezha-agent",
            binaryNames: ["nezha-agent"],
            extraPaths: ["/opt/nezha/agent/nezha-agent", "/opt/nezha/nezha-agent", "/usr/local/bin/nezha-agent", "/usr/local/nezha/nezha-agent", "$HOME/.nezha/nezha-agent", "$HOME/.local/bin/nezha-agent"],
            systemdUnits: ["nezha-agent", "nezha"],
            dockerPatterns: ["nezha-agent", "nezha_agent", "nezhahq/agent"],
            versionCommand: "nezha-agent -v",
            latestSource: .githubRelease(repo: "nezhahq/agent"),
            installCommand: "curl -L https://raw.githubusercontent.com/nezhahq/scripts/v2/agent.sh -o agent.sh && chmod +x agent.sh && ./agent.sh",
            installOptions: [
                ServerAgentInstallOption(
                    id: "script-v2",
                    label: String(localized: "Official Script (v2)"),
                    command: "curl -L https://raw.githubusercontent.com/nezhahq/scripts/v2/agent.sh -o agent.sh && chmod +x agent.sh && ./agent.sh",
                    isInteractive: true,
                    note: String(localized: "Interactive setup asks for dashboard host and secret.")
                ),
                ServerAgentInstallOption(
                    id: "script-v1",
                    label: String(localized: "Legacy Script (v1)"),
                    command: "curl -L https://raw.githubusercontent.com/nezhahq/scripts/main/install.sh -o nezha.sh && chmod +x nezha.sh && ./nezha.sh",
                    isInteractive: true,
                    note: String(localized: "For Nezha v1 dashboards using the legacy installer script.")
                ),
                ServerAgentInstallOption(
                    id: "docker",
                    label: String(localized: "Docker (Community)"),
                    command: "docker run -d --name nezha-agent --restart always --network host -v nezha-agent:/app/config -e NZ_SERVER=<server>:8008 -e NZ_TLS=false -e NZ_CLIENT_SECRET=<secret> smanx/nezha-agent",
                    isInteractive: true,
                    note: String(localized: "Community image; official docs recommend the script. Replace <server> and <secret>.")
                ),
            ],
            isInteractive: true,
            installNote: String(localized: "Supports official v2 script, legacy v1 script, or community Docker."),
            docsURL: URL(string: "https://nezha.wiki")!
        ),
        ServerAgentDescriptor(
            id: "portainer-agent",
            name: "Portainer Agent",
            category: .ops,
            summary: String(localized: "Docker management endpoint agent for Portainer."),
            iconAsset: "agent-portainer-agent",
            binaryNames: [],
            dockerPatterns: ["portainer_agent", "portainer-agent", "portainer/agent"],
            dockerImage: "portainer/agent:lts",
            latestSource: .githubRelease(repo: "portainer/portainer"),
            installCommand: "docker run -d --name portainer_agent --restart=always -p 9001:9001 -v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/docker/volumes:/var/lib/docker/volumes portainer/agent:lts",
            installOptions: [
                ServerAgentInstallOption(
                    id: "docker",
                    label: "Docker",
                    command: "docker run -d --name portainer_agent --restart=always -p 9001:9001 -v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/docker/volumes:/var/lib/docker/volumes portainer/agent:lts",
                    note: String(localized: "Runs on standalone Docker and listens on port 9001.")
                ),
                ServerAgentInstallOption(
                    id: "podman",
                    label: "Podman",
                    command: "podman run -d -p 9001:9001 --name=portainer_agent --restart=always -v /run/podman/podman.sock:/var/run/docker.sock -v /var/lib/containers/storage/volumes:/var/lib/docker/volumes -v /:/host portainer/agent:lts",
                    note: String(localized: "Rootless Podman uses /run/user/$(id -u)/podman/podman.sock.")
                ),
                ServerAgentInstallOption(
                    id: "swarm",
                    label: "Docker Swarm",
                    command: "curl -L https://downloads.portainer.io/ce2-29/portainer-agent-stack.yml -o portainer-agent-stack.yml && docker stack deploy --compose-file=portainer-agent-stack.yml portainer",
                    note: String(localized: "Deploys globally across Docker Swarm nodes.")
                ),
            ],
            installNote: String(localized: "Supports Docker, Podman, or Docker Swarm (port 9001)."),
            docsURL: URL(string: "https://docs.portainer.io/admin/environments/add/docker/agent")!
        ),

        // MARK: Additional AI Agents (ported from yetone/magpie)
        ServerAgentDescriptor(
            id: "agy",
            name: "Antigravity CLI",
            category: .ai,
            summary: "Google Antigravity's command-line coding agent.",
            iconAsset: "agent-antigravity-color",
            binaryNames: ["agy"],
            versionCommand: "agy --version",
            remoteLatestCommand: "agy changelog",
            selfUpdateCommand: "agy update",
            docsURL: URL(string: "https://antigravity.google")!
        ),
        ServerAgentDescriptor(
            id: "ante",
            name: "Ante",
            category: .ai,
            summary: "AI coding agent with a customizable provider catalog.",
            iconAsset: "agent-generic",
            binaryNames: ["ante"],
            homebrewFormula: "ante",
            latestSource: .jsonVersion(URL(string: "https://download.ante.run/channels/stable/manifest.json")!),
            selfUpdateCommand: "ante update",
            selfPathMarkers: ["/.ante/bin/"],
            docsURL: URL(string: "https://antigma.ai")!
        ),
        ServerAgentDescriptor(
            id: "aside",
            name: "Aside",
            category: .ai,
            summary: "AI browser with a CLI and MCP server for web automation and developer workflows.",
            iconAsset: "agent-aside",
            binaryNames: ["aside"],
            docsURL: URL(string: "https://aside.com")!
        ),
        ServerAgentDescriptor(
            id: "astrbot",
            name: "AstrBot",
            category: .ai,
            summary: "Open-source multi-platform AI chatbot and agent framework.",
            iconAsset: "agent-astrbot",
            binaryNames: ["astrbot"],
            latestSource: .githubRelease(repo: "AstrBotDevs/AstrBot"),
            docsURL: URL(string: "https://github.com/AstrBotDevs/AstrBot")!
        ),
        ServerAgentDescriptor(
            id: "atomcode",
            name: "AtomCode",
            category: .ai,
            summary: "Open-source terminal coding agent written in Rust.",
            iconAsset: "agent-atomcode",
            binaryNames: ["atomcode"],
            npmPackage: "@atomgit.com/atomcode",
            homebrewFormula: "atomcode",
            latestSource: .npm("@atomgit.com/atomcode"),
            installCommand: "npm install -g @atomgit.com/atomcode",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://atomgit.com/atomgit_atomcode/atomcode")!
        ),
        ServerAgentDescriptor(
            id: "bub",
            name: "Bub",
            category: .ai,
            summary: "Open-source terminal AI coding assistant with MCP and skill support.",
            iconAsset: "agent-bub",
            binaryNames: ["bub"],
            latestSource: .githubRelease(repo: "bubbuild/bub"),
            docsURL: URL(string: "https://github.com/bubbuild/bub")!
        ),
        ServerAgentDescriptor(
            id: "cc-haha",
            name: "cc-haha",
            category: .ai,
            summary: "Community fork of Claude Code with both a desktop app and CLI.",
            iconAsset: "agent-cc-haha",
            binaryNames: ["cc-haha"],
            macApps: [.init("Claude Code Haha.app", bundleID: "com.claude-code-haha.desktop")],
            linuxApps: [.init("/opt/Claude Code Haha")],
            latestSource: .githubRelease(repo: "NanmiCoder/cc-haha"),
            docsURL: URL(string: "https://github.com/NanmiCoder/cc-haha")!
        ),
        ServerAgentDescriptor(
            id: "cline",
            name: "Cline",
            category: .ai,
            summary: "Autonomous AI coding agent for the terminal and editors.",
            iconAsset: "agent-cline",
            binaryNames: ["cline"],
            npmPackage: "cline",
            homebrewFormula: "cline",
            latestSource: .npm("cline"),
            installCommand: "npm install -g cline",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://cline.bot")!
        ),
        ServerAgentDescriptor(
            id: "codebuddy",
            name: "CodeBuddy",
            category: .ai,
            summary: "Tencent's AI coding CLI and IDE assistant.",
            iconAsset: "agent-codebuddy-color",
            binaryNames: ["codebuddy"],
            macApps: [.init("CodeBuddy.app", bundleID: "com.tencent.codebuddy"), .init("CodeBuddy CN.app", bundleID: "com.tencent.codebuddycn")],
            npmPackage: "@tencent-ai/codebuddy-code",
            latestSource: .npm("@tencent-ai/codebuddy-code"),
            installCommand: "npm install -g @tencent-ai/codebuddy-code",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://www.codebuddy.ai")!
        ),
        ServerAgentDescriptor(
            id: "commandcode",
            name: "Command Code",
            category: .ai,
            summary: "AI coding agent for the terminal that adapts to your coding style.",
            iconAsset: "agent-commandcode",
            binaryNames: ["command-code"],
            npmPackage: "command-code",
            latestSource: .npm("command-code"),
            installCommand: "npm install -g command-code",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://commandcode.ai")!
        ),
        ServerAgentDescriptor(
            id: "copilot",
            name: "Copilot CLI",
            category: .ai,
            summary: "GitHub Copilot's command-line AI coding assistant.",
            iconAsset: "agent-githubcopilot",
            binaryNames: ["copilot"],
            npmPackage: "@github/copilot",
            homebrewFormula: "copilot-cli",
            latestSource: .npm("@github/copilot"),
            installCommand: "npm install -g @github/copilot",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/features/copilot")!
        ),
        ServerAgentDescriptor(
            id: "crush",
            name: "Crush",
            category: .ai,
            summary: "Charm's glamorous terminal-based AI coding agent.",
            iconAsset: "agent-crush",
            binaryNames: ["crush"],
            npmPackage: "@charmland/crush",
            homebrewFormula: "crush",
            latestSource: .npm("@charmland/crush"),
            installCommand: "npm install -g @charmland/crush",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/charmbracelet/crush")!
        ),
        ServerAgentDescriptor(
            id: "cursor",
            name: "Cursor CLI",
            category: .ai,
            summary: "Cursor's command-line AI coding agent.",
            iconAsset: "agent-cursor",
            binaryNames: ["cursor-agent"],
            docsURL: URL(string: "https://cursor.com")!
        ),
        ServerAgentDescriptor(
            id: "deveco",
            name: "DevEco Code",
            category: .ai,
            summary: "Huawei's AI coding CLI for HarmonyOS development.",
            iconAsset: "agent-deveco-color",
            binaryNames: ["deveco"],
            npmPackage: "@deveco/deveco-code",
            latestSource: .npm("@deveco/deveco-code"),
            installCommand: "npm install -g @deveco/deveco-code",
            selfUpdateCommand: "deveco upgrade",
            selfPathMarkers: ["/.local/share/deveco/versions/", "/.local/bin/deveco.exe"],
            installNote: String(localized: "macOS and Windows only."),
            docsURL: URL(string: "https://developer.huawei.com/consumer/cn/doc/doccenter-deveco-studio/ide-deveco-code-overview")!
        ),
        ServerAgentDescriptor(
            id: "devin",
            name: "Devin",
            category: .ai,
            summary: "Cognition's autonomous AI software engineering agent.",
            iconAsset: "agent-devin",
            binaryNames: ["devin"],
            docsURL: URL(string: "https://devin.ai")!
        ),
        ServerAgentDescriptor(
            id: "dim",
            name: "Dim",
            category: .ai,
            summary: "Event-driven, plugin-based coding agent runtime and CLI.",
            iconAsset: "agent-dim-color",
            binaryNames: ["dima"],
            docsURL: URL(string: "https://github.com/arcships/dim")!
        ),
        ServerAgentDescriptor(
            id: "droid",
            name: "Droid",
            category: .ai,
            summary: "Factory's terminal AI software engineering agent.",
            iconAsset: "agent-factory",
            binaryNames: ["droid"],
            npmPackage: "droid",
            latestSource: .npm("droid"),
            installCommand: "npm install -g droid",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://factory.ai")!
        ),
        ServerAgentDescriptor(
            id: "dsh",
            name: "DeepSeek Harness",
            category: .ai,
            summary: "DeepSeek's plugin-based AI agent harness for the terminal, web, and desktop.",
            iconAsset: "agent-deepseek-color",
            binaryNames: ["dsh"],
            macApps: [.init("DeepSeek Harness.app", bundleID: "com.deepseek.dsh"), .init("DSH NEXT.app", bundleID: "ai.deepseek.dsh.desktop.next"), .init("DSH Desktop.app", bundleID: "ai.deepseek.dsh.desktop")],
            linuxApps: [.init("/usr/lib/deepseek-harness-desktop"), .init("/opt/DeepSeek Harness"), .init("/opt/DSH NEXT"), .init("/opt/DSH Desktop", forbiddenFile: "resources/dsh-desktop.patch.yml")],
            npmPackage: "@deepseek-ai/dsh",
            latestSource: .npm("@deepseek-ai/dsh"),
            installCommand: "npm install -g @deepseek-ai/dsh",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/deepseek-ai/deepseek-harness")!
        ),
        ServerAgentDescriptor(
            id: "empryo",
            name: "Empryo",
            category: .ai,
            summary: "Graph-powered AI coding harness that edits code by symbols.",
            iconAsset: "agent-empryo-color",
            binaryNames: ["empryo"],
            docsURL: URL(string: "https://empryo.com")!
        ),
        ServerAgentDescriptor(
            id: "feynman",
            name: "Feynman",
            category: .ai,
            summary: "Research-focused AI agent built on Pi.",
            iconAsset: "agent-feynman",
            binaryNames: ["feynman"],
            npmPackage: "@companion-ai/feynman",
            latestSource: .npm("@companion-ai/feynman"),
            installCommand: "npm install -g @companion-ai/feynman",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/Companion-Inc/feynman")!
        ),
        ServerAgentDescriptor(
            id: "fx",
            name: "fx",
            category: .ai,
            summary: "Vercel Labs' lightweight AI coding CLI.",
            iconAsset: "agent-fx",
            binaryNames: ["fx"],
            extraPaths: ["$HOME/.local/bin/fx"],
            docsURL: URL(string: "https://fx.sh")!
        ),
        ServerAgentDescriptor(
            id: "goose",
            name: "Goose",
            category: .ai,
            summary: "Open-source AI agent from Block for the terminal and desktop.",
            iconAsset: "agent-goose",
            binaryNames: ["goose"],
            homebrewFormula: "block-goose-cli",
            latestSource: .githubRelease(repo: "block/goose"),
            installCommand: "brew install block-goose-cli",
            installNote: String(localized: "Requires Homebrew."),
            docsURL: URL(string: "https://block.github.io/goose")!
        ),
        ServerAgentDescriptor(
            id: "grok",
            name: "Grok Build",
            category: .ai,
            summary: "xAI's command-line AI coding agent.",
            iconAsset: "agent-grok",
            binaryNames: ["$HOME/.grok/bin/grok"],
            homebrewFormula: "grok-build",
            latestSource: .plainText(URL(string: "https://x.ai/cli/stable")!),
            selfUpdateCommand: "grok update",
            selfPathMarkers: ["/.grok/bin/", "/.grok/downloads/"],
            docsURL: URL(string: "https://x.ai/build")!
        ),
        ServerAgentDescriptor(
            id: "hermes",
            name: "Hermes Agent",
            category: .ai,
            summary: "Nous Research's self-improving AI agent with persistent memory and skills.",
            iconAsset: "agent-hermes",
            binaryNames: ["hermes"],
            latestSource: .githubRelease(repo: "NousResearch/hermes-agent"),
            docsURL: URL(string: "https://github.com/NousResearch/hermes-agent")!
        ),
        ServerAgentDescriptor(
            id: "jcode",
            name: "jcode",
            category: .ai,
            summary: "Fast, self-improving coding agent written in Rust.",
            iconAsset: "agent-jcode",
            binaryNames: ["jcode"],
            latestSource: .githubRelease(repo: "1jehuang/jcode"),
            docsURL: URL(string: "https://github.com/1jehuang/jcode")!
        ),
        ServerAgentDescriptor(
            id: "kigi",
            name: "Kigi",
            category: .ai,
            summary: "Open-source Rust CLI coding agent with graph engineering, forked from Grok Build.",
            iconAsset: "agent-kigi",
            binaryNames: ["kigi"],
            docsURL: URL(string: "https://kigicli.dev")!
        ),
        ServerAgentDescriptor(
            id: "kimi",
            name: "Kimi Code",
            category: .ai,
            summary: "Moonshot AI's coding agent CLI for terminal software development.",
            iconAsset: "agent-kimi",
            binaryNames: ["kimi"],
            latestSource: .pypi("kimi-cli"),
            docsURL: URL(string: "https://www.kimi.com/code")!
        ),
        ServerAgentDescriptor(
            id: "mimocode",
            name: "MiMo Code",
            category: .ai,
            summary: "Xiaomi's terminal coding agent and desktop app built on OpenCode.",
            iconAsset: "agent-mimocode",
            binaryNames: ["mimo"],
            latestSource: .githubRelease(repo: "XiaomiMiMo/MiMo-Code"),
            docsURL: URL(string: "https://github.com/XiaomiMiMo/MiMo-Code")!
        ),
        ServerAgentDescriptor(
            id: "minimax-code",
            name: "MiniMax Code",
            category: .ai,
            summary: "MiniMax's AI coding CLI and desktop app.",
            iconAsset: "agent-minimax-color",
            binaryNames: ["mcode"],
            macApps: [.init("MiniMax Code.app", bundleID: "com.minimax.agent.cn"), .init("MiniMax Code.app", bundleID: "com.minimax.agent")],
            docsURL: URL(string: "https://code.minimax.io")!
        ),
        ServerAgentDescriptor(
            id: "miniq",
            name: "miniQ",
            category: .ai,
            summary: "Desktop AI coworker and terminal client powered by a local daemon.",
            iconAsset: "agent-miniq-color",
            binaryNames: ["miniq"],
            latestSource: .githubRelease(repo: "LeadingThink/miniQ"),
            docsURL: URL(string: "https://github.com/LeadingThink/miniQ")!
        ),
        ServerAgentDescriptor(
            id: "morph",
            name: "Mister Morph",
            category: .ai,
            summary: "Go-based engineering agent CLI and reusable agent core.",
            iconAsset: "agent-mistermorph-color",
            binaryNames: ["mistermorph", "morph"],
            docsURL: URL(string: "https://mistermorph.com")!
        ),
        ServerAgentDescriptor(
            id: "mothx",
            name: "MothX",
            category: .ai,
            summary: "Open-source Go terminal coding agent.",
            iconAsset: "agent-mothx",
            binaryNames: ["mothx"],
            npmPackage: "mothx-installer",
            latestSource: .npm("mothx-installer"),
            installCommand: "npm install -g mothx-installer",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/oschina/mothx")!
        ),
        ServerAgentDescriptor(
            id: "mu",
            name: "mu",
            category: .ai,
            summary: "Pi-based coding agent and desktop app with a judgment kernel.",
            iconAsset: "agent-mu",
            binaryNames: ["mu"],
            macApps: [.init("mu.app", bundleID: "io.github.qybaihe.mu")],
            linuxApps: [.init("/opt/mu")],
            npmPackage: "mu-agent",
            latestSource: .npm("mu-agent"),
            installCommand: "npm install -g mu-agent",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/qybaihe/mu")!
        ),
        ServerAgentDescriptor(
            id: "muse",
            name: "Muse Code",
            category: .ai,
            summary: "Meta's sandboxed terminal coding agent.",
            iconAsset: "agent-meta-color",
            binaryNames: ["muse"],
            docsURL: URL(string: "https://developer.meta.com/ai/products/muse-code")!
        ),
        ServerAgentDescriptor(
            id: "nanobot",
            name: "nanobot",
            category: .ai,
            summary: "Lightweight personal AI assistant for chat apps, CLI, and WebUI.",
            iconAsset: "agent-nanobot-color",
            binaryNames: ["nanobot"],
            docsURL: URL(string: "https://github.com/HKUDS/nanobot")!
        ),
        ServerAgentDescriptor(
            id: "oi",
            name: "oi",
            category: .ai,
            summary: "Minimalist terminal coding agent by egoist.",
            iconAsset: "agent-oi",
            binaryNames: ["oi"],
            latestSource: .githubRelease(repo: "egoist/oi"),
            selfUpdateCommand: "oi update",
            docsURL: URL(string: "https://oi.egoist.dev")!
        ),
        ServerAgentDescriptor(
            id: "omo",
            name: "OmO",
            category: .ai,
            summary: "Multi-agent orchestration fork of Pi for terminal coding.",
            iconAsset: "agent-omo",
            binaryNames: ["omo"],
            npmPackage: "omo-ai",
            latestSource: .npm("omo-ai"),
            installCommand: "npm install -g omo-ai",
            selfUpdateCommand: "omo update",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://omo.dev")!
        ),
        ServerAgentDescriptor(
            id: "omp",
            name: "omp",
            category: .ai,
            summary: "oh-my-pi, a Pi fork with multi-role model routing and IDE integration.",
            iconAsset: "agent-omp",
            binaryNames: ["omp"],
            npmPackage: "@oh-my-pi/pi-coding-agent",
            latestSource: .npm("@oh-my-pi/pi-coding-agent"),
            installCommand: "npm install -g @oh-my-pi/pi-coding-agent",
            selfUpdateCommand: "omp update",
            selfPathMarkers: ["/.local/bin/omp", "/appdata/local/omp/omp.exe"],
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/can1357/oh-my-pi")!
        ),
        ServerAgentDescriptor(
            id: "open-code-review",
            name: "Open Code Review",
            category: .ai,
            summary: "Go CLI and agent plugin for automated AI code review of diffs.",
            iconAsset: "agent-open-code-review",
            binaryNames: ["ocr"],
            npmPackage: "@alibaba-group/open-code-review",
            latestSource: .npm("@alibaba-group/open-code-review"),
            installCommand: "npm install -g @alibaba-group/open-code-review",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/alibaba/open-code-review")!
        ),
        ServerAgentDescriptor(
            id: "openchamber",
            name: "OpenChamber",
            category: .ai,
            summary: "Desktop, web, and VS Code interface for OpenCode.",
            iconAsset: "agent-openchamber",
            binaryNames: ["openchamber"],
            npmPackage: "@openchamber/web",
            latestSource: .npm("@openchamber/web"),
            installCommand: "npm install -g @openchamber/web",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://openchamber.dev")!
        ),
        ServerAgentDescriptor(
            id: "paimon",
            name: "Paimon",
            category: .ai,
            summary: "Terminal coding agent built on Pydantic AI.",
            iconAsset: "agent-paimon",
            binaryNames: ["paimon"],
            docsURL: URL(string: "https://github.com/aisk/paimon")!
        ),
        ServerAgentDescriptor(
            id: "penguin",
            name: "PenguinHarness",
            category: .ai,
            summary: "Project-oriented AI coding harness for the terminal and desktop.",
            iconAsset: "agent-penguin-color",
            binaryNames: ["penguin"],
            macApps: [.init("PenguinHarness.app", bundleID: "com.prismshadow.penguinharness")],
            npmPackage: "@prismshadow/penguin-cli",
            latestSource: .jsonVersion(URL(string: "https://registry.npmjs.org/@prismshadow/penguin-cli/latest")!),
            installCommand: "curl -fsSL https://penguin.ooo/install.sh | sh",
            selfUpdateCommand: "penguin update --yes",
            selfPathMarkers: ["/.penguin/bin/", "/.penguin/lib/"],
            docsURL: URL(string: "https://penguin.ooo")!
        ),
        ServerAgentDescriptor(
            id: "pi",
            name: "Pi",
            category: .ai,
            summary: "Minimal, extensible terminal coding agent harness.",
            iconAsset: "agent-pi",
            binaryNames: ["pi"],
            npmPackage: "@earendil-works/pi-coding-agent",
            npmLegacyPackage: "@mariozechner/pi-coding-agent",
            homebrewFormula: "pi-coding-agent",
            latestSource: .jsonVersion(URL(string: "https://pi.dev/api/latest-version")!),
            installCommand: "npm install -g @earendil-works/pi-coding-agent",
            selfUpdateCommand: "pi update",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://pi.dev")!
        ),
        ServerAgentDescriptor(
            id: "pi-roam",
            name: "Pi Roam",
            category: .ai,
            summary: "Server you run yourself to open Pi sessions in a browser or on a phone.",
            iconAsset: "agent-pi-roam-color",
            binaryNames: ["pi-roam"],
            npmPackage: "pi-roam",
            latestSource: .npm("pi-roam"),
            installCommand: "npm install -g pi-roam",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/earendil-works/pi")!
        ),
        ServerAgentDescriptor(
            id: "prime-agent",
            name: "Prime Agent",
            category: .ai,
            summary: "Prime Intellect's Rust terminal coding agent.",
            iconAsset: "agent-prime-agent",
            binaryNames: ["prime-agent"],
            docsURL: URL(string: "https://github.com/PrimeIntellect-ai/prime-agent")!
        ),
        ServerAgentDescriptor(
            id: "qoder",
            name: "Qoder",
            category: .ai,
            summary: "Alibaba's agentic coding platform and CLI (international edition).",
            iconAsset: "agent-qoder",
            binaryNames: ["qodercli"],
            npmPackage: "@qoder-ai/qodercli",
            latestSource: .npm("@qoder-ai/qodercli"),
            installCommand: "npm install -g @qoder-ai/qodercli",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://qoder.com")!
        ),
        ServerAgentDescriptor(
            id: "qoder-cn",
            name: "Qoder CN",
            category: .ai,
            summary: "Alibaba's agentic coding platform and CLI (China edition).",
            iconAsset: "agent-qoder",
            binaryNames: ["qoderclicn"],
            docsURL: URL(string: "https://qoder.cn")!
        ),
        ServerAgentDescriptor(
            id: "qwen",
            name: "Qwen Code",
            category: .ai,
            summary: "Alibaba Qwen's open-source terminal coding agent.",
            iconAsset: "agent-qwen-color",
            binaryNames: ["qwen"],
            npmPackage: "@qwen-code/qwen-code",
            latestSource: .npm("@qwen-code/qwen-code"),
            installCommand: "npm install -g @qwen-code/qwen-code",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/QwenLM/qwen-code")!
        ),
        ServerAgentDescriptor(
            id: "qwenpaw",
            name: "QwenPaw",
            category: .ai,
            summary: "AgentScope's personal AI assistant workstation supporting multiple chat apps.",
            iconAsset: "agent-qwenpaw",
            binaryNames: ["qwenpaw"],
            latestSource: .githubRelease(repo: "agentscope-ai/CoPaw"),
            docsURL: URL(string: "https://qwenpaw.agentscope.io")!
        ),
        ServerAgentDescriptor(
            id: "reasonix",
            name: "Reasonix Studio",
            category: .ai,
            summary: "Open-source coding agent for the terminal, desktop, browser, and editor.",
            iconAsset: "agent-reasonix-color",
            binaryNames: ["reasonix"],
            macApps: [.init("Reasonix Studio.app")],
            npmPackage: "reasonix",
            latestSource: .npm("reasonix"),
            installCommand: "npm install -g reasonix",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://reasonix.io")!
        ),
        ServerAgentDescriptor(
            id: "shelley",
            name: "Shelley",
            category: .ai,
            summary: "Web-based coding agent built for browser and mobile workflows.",
            iconAsset: "agent-shelley-color",
            binaryNames: ["shelley"],
            latestSource: .githubRelease(repo: "boldsoftware/shelley"),
            docsURL: URL(string: "https://shelley.dev")!
        ),
        ServerAgentDescriptor(
            id: "snow",
            name: "Snow CLI",
            category: .ai,
            summary: "Terminal AI coding assistant with multi-profile API configuration.",
            iconAsset: "agent-snow",
            binaryNames: ["snow"],
            npmPackage: "snow-ai",
            latestSource: .npm("snow-ai"),
            installCommand: "npm install -g snow-ai",
            installNote: String(localized: "Requires Node.js and npm."),
            docsURL: URL(string: "https://github.com/MayDay-wpf/snow-cli")!
        ),
        ServerAgentDescriptor(
            id: "stepcode",
            name: "StepCode",
            category: .ai,
            summary: "StepFun's AI coding agent for the terminal and desktop.",
            iconAsset: "agent-stepfun",
            binaryNames: ["step"],
            docsURL: URL(string: "https://platform.stepfun.ai/step-code")!
        ),
        ServerAgentDescriptor(
            id: "vibe",
            name: "Mistral Vibe",
            category: .ai,
            summary: "Mistral AI's open-source terminal coding agent.",
            iconAsset: "agent-mistral-color",
            binaryNames: ["vibe"],
            macApps: [.init("Vibe.app", bundleID: "ai.mistral.lechat.desktop")],
            latestSource: .githubRelease(repo: "mistralai/mistral-vibe"),
            docsURL: URL(string: "https://github.com/mistralai/mistral-vibe")!
        ),

        // MARK: Desktop & IDE Agents (ported from yetone/magpie)
        ServerAgentDescriptor(
            id: "aionui",
            name: "AionUi",
            category: .apps,
            summary: "Open-source desktop cowork app for CLI coding agents and multi-model chat.",
            iconAsset: "agent-aionui",
            binaryNames: [],
            macApps: [.init("AionUi.app", bundleID: "com.aionui.app")],
            docsURL: URL(string: "https://github.com/iOfficeAI/AionUi")!
        ),
        ServerAgentDescriptor(
            id: "air",
            name: "JetBrains Air",
            category: .apps,
            summary: "JetBrains' standalone agentic development environment.",
            iconAsset: "agent-air",
            binaryNames: [],
            macApps: [.init("JetBrains Air.app"), .init("Air.app")],
            docsURL: URL(string: "https://www.jetbrains.com/air")!
        ),
        ServerAgentDescriptor(
            id: "air-ide",
            name: "Air (JetBrains IDEs)",
            category: .apps,
            summary: "JetBrains Air agent integration inside JetBrains IDEs.",
            iconAsset: "agent-air",
            binaryNames: [],
            extensionGlobs: ["$HOME/Library/Application Support/JetBrains/*/plugins/air-plugin*", "$HOME/.local/share/JetBrains/*/plugins/air-plugin*"],
            docsURL: URL(string: "https://www.jetbrains.com/air")!
        ),
        ServerAgentDescriptor(
            id: "alma",
            name: "Alma",
            category: .apps,
            summary: "Cross-platform desktop AI agent harness and herdr GUI client.",
            iconAsset: "agent-alma",
            binaryNames: [],
            macApps: [.init("Alma.app", bundleID: "com.yetone.alma")],
            linuxApps: [.init("/opt/Alma"), .init("/opt/alma")],
            docsURL: URL(string: "https://alma.now")!
        ),
        ServerAgentDescriptor(
            id: "antigravity",
            name: "Antigravity",
            category: .apps,
            summary: "Google's agentic desktop IDE and development environment.",
            iconAsset: "agent-antigravity-color",
            binaryNames: [],
            macApps: [.init("Antigravity.app", bundleID: "com.google.antigravity")],
            docsURL: URL(string: "https://antigravity.google")!
        ),
        ServerAgentDescriptor(
            id: "avibe",
            name: "Avibe",
            category: .apps,
            summary: "Local-first AI agent OS with its own Vibey partner and coding CLI runner.",
            iconAsset: "agent-avibe",
            binaryNames: [],
            macApps: [.init("Avibe.app")],
            docsURL: URL(string: "https://github.com/avibe-bot/avibe")!
        ),
        ServerAgentDescriptor(
            id: "cherrystudio",
            name: "Cherry Studio",
            category: .apps,
            summary: "All-in-one desktop AI workstation for chat, agents, and multi-provider models.",
            iconAsset: "agent-cherrystudio-color",
            binaryNames: [],
            macApps: [.init("Cherry Studio.app", bundleID: "com.kangfenmao.CherryStudio")],
            docsURL: URL(string: "https://cherryai.com")!
        ),
        ServerAgentDescriptor(
            id: "cindy",
            name: "Cindy",
            category: .apps,
            summary: "Open-source desktop AI agent app that runs Claude Code, Codex, and Pi.",
            iconAsset: "agent-cindy",
            binaryNames: [],
            macApps: [.init("Cindy.app", bundleID: "com.xd.cindycn"), .init("Cindy.app", bundleID: "com.xd.cindy")],
            docsURL: URL(string: "https://cindy.app")!
        ),
        ServerAgentDescriptor(
            id: "claude-desktop",
            name: "Claude Desktop",
            category: .apps,
            summary: "Anthropic's desktop app for Claude chat, Cowork, and local Code sessions.",
            iconAsset: "agent-claude-color",
            binaryNames: [],
            macApps: [.init("Claude.app", bundleID: "com.anthropic.claudefordesktop")],
            docsURL: URL(string: "https://claude.ai/download")!
        ),
        ServerAgentDescriptor(
            id: "claude-science",
            name: "Claude Science",
            category: .apps,
            summary: "Anthropic's desktop research workbench for scientific analysis.",
            iconAsset: "agent-claude-color",
            binaryNames: ["$HOME/.local/bin/claude-science"],
            extraPaths: ["/Applications/Claude Science.app/Contents/Resources/bin/claude-science"],
            macApps: [.init("Claude Science.app")],
            docsURL: URL(string: "https://claude.com/product/claude-science")!
        ),
        ServerAgentDescriptor(
            id: "copilot-app",
            name: "GitHub Copilot",
            category: .apps,
            summary: "GitHub Copilot's standalone desktop app.",
            iconAsset: "agent-copilot-app",
            binaryNames: [],
            macApps: [.init("GitHub Copilot.app", bundleID: "com.github.githubapp")],
            linuxApps: [.init("/usr/lib/GitHub Copilot")],
            docsURL: URL(string: "https://github.com/features/copilot")!
        ),
        ServerAgentDescriptor(
            id: "copilot-jetbrains",
            name: "Copilot (JetBrains)",
            category: .apps,
            summary: "GitHub Copilot plugin for JetBrains IDEs with custom model support.",
            iconAsset: "agent-githubcopilot",
            binaryNames: [],
            extensionGlobs: ["$HOME/Library/Application Support/JetBrains/*/plugins/github-copilot-intellij*", "$HOME/.local/share/JetBrains/*/plugins/github-copilot-intellij*"],
            docsURL: URL(string: "https://github.com/features/copilot")!
        ),
        ServerAgentDescriptor(
            id: "craft-agents",
            name: "Craft Agents",
            category: .apps,
            summary: "Open-source desktop workspace for running Claude and Pi agent sessions.",
            iconAsset: "agent-craft-agents-color",
            binaryNames: [],
            macApps: [.init("Craft Agents.app", bundleID: "com.lukilabs.craft-agent")],
            docsURL: URL(string: "https://thecraftagents.com")!
        ),
        ServerAgentDescriptor(
            id: "cursor-local",
            name: "Cursor Local",
            category: .apps,
            summary: "Cursor build with a local agent runtime that connects to custom model endpoints.",
            iconAsset: "agent-cursor",
            binaryNames: [],
            macApps: [.init("Cursor.app")],
            docsURL: URL(string: "https://cursor.com")!
        ),
        ServerAgentDescriptor(
            id: "deeptutor",
            name: "DeepTutor",
            category: .apps,
            summary: "AI tutoring app with a CLI, web UI, and desktop client.",
            iconAsset: "agent-deeptutor-color",
            binaryNames: [],
            macApps: [.init("Open DeepTutor.app", bundleID: "org.deeptutor.open-desktop")],
            docsURL: URL(string: "https://github.com/HKUDS/DeepTutor")!
        ),
        ServerAgentDescriptor(
            id: "ds-bot",
            name: "DS Bot",
            category: .apps,
            summary: "Desktop AI assistant app built on DeepSeek Harness.",
            iconAsset: "agent-deepseek-color",
            binaryNames: [],
            macApps: [.init("DS Bot.app", bundleID: "io.github.fei2411.dsbot"), .init("DeepSeek Bot.app", bundleID: "io.github.fei2411.dsbot")],
            docsURL: URL(string: "https://github.com/Fei2411/DS-Bot")!
        ),
        ServerAgentDescriptor(
            id: "dsh-desktop",
            name: "DSH Desktop",
            category: .apps,
            summary: "Cross-platform desktop shell for DeepSeek Harness with its own data folder.",
            iconAsset: "agent-deepseek-color",
            binaryNames: [],
            macApps: [.init("DSH Desktop.app", bundleID: "io.dsh.desktop")],
            linuxApps: [.init("/opt/DSH Desktop", requiredFile: "resources/dsh-desktop.patch.yml")],
            docsURL: URL(string: "https://github.com/dataelement/dsh-desktop")!
        ),
        ServerAgentDescriptor(
            id: "grok-app",
            name: "Grok App",
            category: .apps,
            summary: "Desktop Tauri frontend for the Grok Build CLI.",
            iconAsset: "agent-grok",
            binaryNames: [],
            macApps: [.init("Grok App.app"), .init("Grok.app")],
            docsURL: URL(string: "https://github.com/RongleCat/grok-app")!
        ),
        ServerAgentDescriptor(
            id: "hanako",
            name: "OpenHanako",
            category: .apps,
            summary: "Desktop personal AI agent with memory, personality, and autonomy.",
            iconAsset: "agent-hanako",
            binaryNames: [],
            macApps: [.init("HanaAgent.app", bundleID: "com.hanako.app")],
            linuxApps: [.init("/opt/HanaAgent")],
            docsURL: URL(string: "https://openhanako.com")!
        ),
        ServerAgentDescriptor(
            id: "infinitary",
            name: "Infinitary",
            category: .apps,
            summary: "Open-source desktop AI studio with a crew of agents and mobile companion.",
            iconAsset: "agent-infinitary-color",
            binaryNames: [],
            macApps: [.init("Infinitary.app")],
            docsURL: URL(string: "https://github.com/infinitary-labs/infinitary-apps")!
        ),
        ServerAgentDescriptor(
            id: "juggler",
            name: "Juggler",
            category: .apps,
            summary: "Cross-platform AI coding workbench with a desktop app and local server.",
            iconAsset: "agent-juggler",
            binaryNames: [],
            macApps: [.init("Juggler.app", bundleID: "studio.juggler.juggler")],
            docsURL: URL(string: "https://juggler.studio")!
        ),
        ServerAgentDescriptor(
            id: "kirocrew",
            name: "Kiro Crew",
            category: .apps,
            summary: "Persistent multi-session agent harness with a desktop app, CLI, and dashboard.",
            iconAsset: "agent-generic",
            binaryNames: [],
            macApps: [.init("Kiro Crew.app", bundleID: "com.amazon.kiro.crew"), .init("KiroCrew.app", bundleID: "com.amazon.kiro.crew")],
            docsURL: URL(string: "https://github.com/kirodotdev/KiroCrew")!
        ),
        ServerAgentDescriptor(
            id: "kun",
            name: "Kun",
            category: .apps,
            summary: "Local-first AI workbench with a desktop app and TUI runtime.",
            iconAsset: "agent-kun",
            binaryNames: [],
            macApps: [.init("Kun.app", bundleID: "com.xingyuzhong.deepseekgui")],
            linuxApps: [.init("/opt/Kun")],
            docsURL: URL(string: "https://kun-agent.com")!
        ),
        ServerAgentDescriptor(
            id: "liveagent",
            name: "LiveAgent",
            category: .apps,
            summary: "Cross-platform Tauri desktop AI agent app.",
            iconAsset: "agent-liveagent-color",
            binaryNames: [],
            macApps: [.init("LiveAgent.app", bundleID: "com.xiaofei.liveagent")],
            docsURL: URL(string: "https://github.com/Stack-Cairn/LiveAgent")!
        ),
        ServerAgentDescriptor(
            id: "lody",
            name: "Lody",
            category: .apps,
            summary: "Team workspace for sharing parallel AI coding agents across desktop and phone.",
            iconAsset: "agent-lody",
            binaryNames: [],
            macApps: [.init("Lody.app")],
            docsURL: URL(string: "https://lody.ai")!
        ),
        ServerAgentDescriptor(
            id: "newmax",
            name: "NewMax",
            category: .apps,
            summary: "Desktop AI agent app built on the Claude Agent SDK.",
            iconAsset: "agent-generic",
            binaryNames: [],
            macApps: [.init("NewMax.app", bundleID: "cc.newmax.desktop")],
            docsURL: URL(string: "https://newmax.cc")!
        ),
        ServerAgentDescriptor(
            id: "nextai-translator",
            name: "NextAI Translator",
            category: .apps,
            summary: "Cross-platform desktop app for AI-powered translation, polishing, and summarizing.",
            iconAsset: "agent-nextai-translator",
            binaryNames: [],
            macApps: [.init("NextAI Translator.app", bundleID: "xyz.yetone.apps.openai-translator")],
            docsURL: URL(string: "https://github.com/nextai-translator/nextai-translator")!
        ),
        ServerAgentDescriptor(
            id: "nowledge-mem",
            name: "Nowledge Mem",
            category: .apps,
            summary: "Local-first personal memory app with AI search, distilling, and chat.",
            iconAsset: "agent-nowledge-mem",
            binaryNames: [],
            macApps: [.init("Nowledge Mem.app", bundleID: "co.nowledge.mem.desktop")],
            docsURL: URL(string: "https://mem.nowledge.co")!
        ),
        ServerAgentDescriptor(
            id: "obsidian",
            name: "Obsidian",
            category: .apps,
            summary: "Local-first knowledge base wired through the Copilot for Obsidian plugin.",
            iconAsset: "agent-obsidian",
            binaryNames: [],
            macApps: [.init("Obsidian.app", bundleID: "md.obsidian")],
            docsURL: URL(string: "https://obsidian.md")!
        ),
        ServerAgentDescriptor(
            id: "openbot",
            name: "OpenBot",
            category: .apps,
            summary: "Desktop workspace that runs Codex, Claude Code, OpenCode, and other agents.",
            iconAsset: "agent-openbot",
            binaryNames: [],
            macApps: [.init("OpenBot.app", bundleID: "app.openbot.desktop")],
            docsURL: URL(string: "https://openbot.run")!
        ),
        ServerAgentDescriptor(
            id: "openmausbot",
            name: "OpenMausBot",
            category: .apps,
            summary: "Open-source local-first multi-bot chat app running your coding CLIs.",
            iconAsset: "agent-openmausbot-color",
            binaryNames: [],
            macApps: [.init("OpenMausBot.app", bundleID: "com.openmausbot.app")],
            docsURL: URL(string: "https://openmausbot.com")!
        ),
        ServerAgentDescriptor(
            id: "openpencil",
            name: "OpenPencil",
            category: .apps,
            summary: "Open-source AI design canvas desktop app with custom model agents.",
            iconAsset: "agent-generic",
            binaryNames: [],
            macApps: [.init("OpenPencil.app", bundleID: "com.zseven-w.openpencil")],
            docsURL: URL(string: "https://github.com/ZSeven-W/openpencil")!
        ),
        ServerAgentDescriptor(
            id: "orca",
            name: "Orca",
            category: .apps,
            summary: "Open-source desktop workspace that orchestrates your local coding agents.",
            iconAsset: "agent-orca",
            binaryNames: [],
            macApps: [.init("Orca.app", bundleID: "com.stablyai.orca")],
            linuxApps: [.init("/opt/Orca")],
            docsURL: URL(string: "https://orca.dev")!
        ),
        ServerAgentDescriptor(
            id: "paseo",
            name: "Paseo",
            category: .apps,
            summary: "Desktop and mobile workspace for running coding agents like Claude Code and Codex.",
            iconAsset: "agent-paseo",
            binaryNames: [],
            macApps: [.init("Paseo.app")],
            docsURL: URL(string: "https://paseo.sh")!
        ),
        ServerAgentDescriptor(
            id: "pencil",
            name: "Pencil",
            category: .apps,
            summary: "AI-powered design canvas that lands designs directly in code.",
            iconAsset: "agent-generic",
            binaryNames: [],
            macApps: [.init("Pencil.app"), .init("pen.dev.app")],
            docsURL: URL(string: "https://pen.dev")!
        ),
        ServerAgentDescriptor(
            id: "pi-desktop",
            name: "PI-Desktop",
            category: .apps,
            summary: "Desktop GUI app built on Pi's agent runtime.",
            iconAsset: "agent-pi-desktop",
            binaryNames: [],
            macApps: [.init("PI-Desktop.app", bundleID: "net.aiuo.pi-desktop")],
            docsURL: URL(string: "https://github.com/vastsa/pi-desktop")!
        ),
        ServerAgentDescriptor(
            id: "popagent",
            name: "PopAgent",
            category: .apps,
            summary: "Native macOS SwiftUI desktop AI agent app.",
            iconAsset: "agent-popagent",
            binaryNames: [],
            macApps: [.init("PopAgent.app", bundleID: "ai.popagent.app")],
            docsURL: URL(string: "https://popagent.ai")!
        ),
        ServerAgentDescriptor(
            id: "raycast",
            name: "Raycast",
            category: .apps,
            summary: "Launcher and productivity tool with AI chat and custom model providers.",
            iconAsset: "agent-raycast",
            binaryNames: [],
            macApps: [.init("Raycast.app", bundleID: "com.raycast.macos")],
            docsURL: URL(string: "https://raycast.com")!
        ),
        ServerAgentDescriptor(
            id: "t3code",
            name: "T3 Code",
            category: .apps,
            summary: "Open-source control plane for orchestrating coding agents from desktop or phone.",
            iconAsset: "agent-t3code",
            binaryNames: [],
            macApps: [.init("T3 Code.app"), .init("T3 Code (Beta).app"), .init("T3 Code (Nightly).app"), .init("T3 Code (Alpha).app")],
            docsURL: URL(string: "https://t3.codes")!
        ),
        ServerAgentDescriptor(
            id: "tinycast",
            name: "Tinycast",
            category: .apps,
            summary: "Lightweight macOS launcher with AI chat and Quick AI.",
            iconAsset: "agent-tinycast",
            binaryNames: [],
            macApps: [.init("Tinycast.app", bundleID: "com.abueammar.tinycast")],
            docsURL: URL(string: "https://tinycast.dev")!
        ),
        ServerAgentDescriptor(
            id: "tuanjie-cowork",
            name: "Tuanjie Cowork",
            category: .apps,
            summary: "Unity China's desktop AI coworker app.",
            iconAsset: "agent-tuanjie-cowork-color",
            binaryNames: [],
            macApps: [.init("Tuanjie Cowork.app", bundleID: "dev.codelycowork.desktop")],
            docsURL: URL(string: "https://codely.tuanjie.cn")!
        ),
        ServerAgentDescriptor(
            id: "vscode",
            name: "VS Code",
            category: .apps,
            summary: "Visual Studio Code with built-in AI chat and custom model endpoints.",
            iconAsset: "agent-vscode",
            binaryNames: ["code"],
            macApps: [.init("Visual Studio Code.app", bundleID: "com.microsoft.VSCode")],
            docsURL: URL(string: "https://code.visualstudio.com")!
        ),
        ServerAgentDescriptor(
            id: "vscode-insiders",
            name: "VS Code Insiders",
            category: .apps,
            summary: "Daily preview build of Visual Studio Code with built-in AI chat.",
            iconAsset: "agent-vscode",
            binaryNames: ["code-insiders"],
            macApps: [.init("Visual Studio Code - Insiders.app", bundleID: "com.microsoft.VSCodeInsiders")],
            docsURL: URL(string: "https://code.visualstudio.com/insiders")!
        ),
        ServerAgentDescriptor(
            id: "vscodium",
            name: "VSCodium",
            category: .apps,
            summary: "Community-driven, freely licensed binary distribution of VS Code.",
            iconAsset: "agent-vscode",
            binaryNames: ["codium"],
            macApps: [.init("VSCodium.app", bundleID: "com.vscodium")],
            docsURL: URL(string: "https://vscodium.com")!
        ),
        ServerAgentDescriptor(
            id: "workbuddy",
            name: "WorkBuddy",
            category: .apps,
            summary: "Tencent's desktop AI agent workbench for everyday work (China edition).",
            iconAsset: "agent-workbuddy-color",
            binaryNames: [],
            macApps: [.init("WorkBuddy.app", bundleID: "com.tencent.workbuddy.mac")],
            docsURL: URL(string: "https://www.workbuddy.cn")!
        ),
        ServerAgentDescriptor(
            id: "workbuddy-ai",
            name: "WorkBuddy AI",
            category: .apps,
            summary: "Tencent's desktop AI agent workbench for everyday work (international edition).",
            iconAsset: "agent-workbuddy-color",
            binaryNames: [],
            macApps: [.init("WorkBuddy AI.app", bundleID: "com.workbuddy.workbuddy-ai")],
            docsURL: URL(string: "https://www.workbuddy.ai")!
        ),
        ServerAgentDescriptor(
            id: "wox",
            name: "Wox",
            category: .apps,
            summary: "Cross-platform launcher for macOS, Windows, and Linux with AI chat.",
            iconAsset: "agent-wox",
            binaryNames: [],
            macApps: [.init("Wox.app", bundleID: "com.github.wox")],
            docsURL: URL(string: "https://github.com/Wox-launcher/Wox")!
        ),
        ServerAgentDescriptor(
            id: "zcode",
            name: "ZCode",
            category: .apps,
            summary: "Z.ai's desktop AI coding agent harness.",
            iconAsset: "agent-zcode",
            binaryNames: [],
            macApps: [.init("ZCode.app", bundleID: "dev.zcode.app"), .init("Z Code.app", bundleID: "ai.z.zcode")],
            docsURL: URL(string: "https://zcode.z.ai")!
        ),
        ServerAgentDescriptor(
            id: "zed",
            name: "Zed",
            category: .apps,
            summary: "High-performance, multiplayer code editor with a built-in AI agent.",
            iconAsset: "agent-zed",
            binaryNames: ["zed"],
            macApps: [.init("Zed.app", bundleID: "dev.zed.Zed"), .init("Zed Preview.app", bundleID: "dev.zed.Zed-Preview")],
            docsURL: URL(string: "https://zed.dev")!
        ),
        ServerAgentDescriptor(
            id: "zoo-code",
            name: "Zoo Code",
            category: .apps,
            summary: "Open-source VS Code coding agent extension forked from Roo Code.",
            iconAsset: "agent-zoo-code",
            binaryNames: [],
            extensionGlobs: ["$HOME/.vscode/extensions/zoocodeorganization.zoo-code*", "$HOME/.vscode-insiders/extensions/zoocodeorganization.zoo-code*", "$HOME/.vscode-oss/extensions/zoocodeorganization.zoo-code*"],
            docsURL: URL(string: "https://github.com/Zoo-Code-Org/Zoo-Code")!
        ),
        // MARK: Additional Clients & Apps (ported from yetone/magpie `others`)
        ServerAgentDescriptor(
            id: "amp",
            name: "Amp",
            category: .ai,
            summary: "Sourcegraph's agentic coding CLI.",
            iconAsset: "agent-amp-color",
            binaryNames: ["amp"],
            versionCommand: "amp --version",
            docsURL: URL(string: "https://ampcode.com")!
        ),
        ServerAgentDescriptor(
            id: "hindsight",
            name: "Hindsight",
            category: .ai,
            summary: "OpenAI-compatible memory backend and agent runtime.",
            iconAsset: "agent-hindsight",
            binaryNames: ["hindsight", "hindsight-agent"],
            docsURL: URL(string: "https://github.com/vectorize-io/hindsight")!
        ),
        ServerAgentDescriptor(
            id: "proval",
            name: "Proval",
            category: .ops,
            summary: "Self-hosted AI code review server.",
            iconAsset: "agent-proval-color",
            binaryNames: ["proval"],
            dockerPatterns: ["proval", "seoes/proval"],
            dockerImage: "ghcr.io/seoes/proval:latest",
            installCommand: "docker run -d --name proval -p 7900:7900 -p 7901:7901 -v proval-data:/data -e DB_FILE_NAME=/data/app.db -e ENCRYPTION_KEY=$(openssl rand -base64 32) ghcr.io/seoes/proval:latest",
            installOptions: [
                ServerAgentInstallOption(
                    id: "docker",
                    label: "Docker",
                    command: "docker run -d --name proval -p 7900:7900 -p 7901:7901 -v proval-data:/data -e DB_FILE_NAME=/data/app.db -e ENCRYPTION_KEY=$(openssl rand -base64 32) ghcr.io/seoes/proval:latest",
                    note: String(localized: "Dashboard runs on port 7900; webhooks listen on port 7901.")
                ),
                ServerAgentInstallOption(
                    id: "podman",
                    label: "Podman",
                    command: "podman run -d --name proval -p 7900:7900 -p 7901:7901 -v proval-data:/data -e DB_FILE_NAME=/data/app.db -e ENCRYPTION_KEY=$(openssl rand -base64 32) ghcr.io/seoes/proval:latest",
                    note: String(localized: "Dashboard runs on port 7900; webhooks listen on port 7901.")
                ),
            ],
            installNote: String(localized: "Runs via Docker or Podman (dashboard 7900, webhooks 7901)."),
            docsURL: URL(string: "https://github.com/seoes/proval")!
        ),
        ServerAgentDescriptor(
            id: "magpie",
            name: "magpie",
            category: .apps,
            summary: "Local AI gateway and unified agent configuration manager.",
            iconAsset: "agent-magpie",
            binaryNames: ["magpie"],
            macApps: [.init("magpie.app", bundleID: "com.yetone.magpie"), .init("Magpie.app", bundleID: "com.yetone.magpie")],
            versionCommand: "magpie version",
            latestSource: .githubRelease(repo: "yetone/magpie-releases"),
            installCommand: "curl -fsSL https://usemagpie.ai/install.sh | sh",
            docsURL: URL(string: "https://usemagpie.ai")!
        ),
        ServerAgentDescriptor(
            id: "bob",
            name: "Bob",
            category: .apps,
            summary: "macOS translation and OCR desktop app with AI model providers.",
            iconAsset: "agent-bob-color",
            binaryNames: [],
            macApps: [.init("Bob.app", bundleID: "com.hezongyidev.Bob")],
            docsURL: URL(string: "https://bobtranslate.com")!
        ),
        ServerAgentDescriptor(
            id: "catpaw",
            name: "CatPaw",
            category: .apps,
            summary: "Meituan's AI IDE with built-in coding agents.",
            iconAsset: "agent-catpaw",
            binaryNames: [],
            macApps: [.init("CatPawAI.app"), .init("CatPaw.app")],
            docsURL: URL(string: "https://catpaw.meituan.com")!
        ),
        ServerAgentDescriptor(
            id: "delta",
            name: "Delta",
            category: .apps,
            summary: "Zed team's agentic desktop app over version-controlled threads.",
            iconAsset: "agent-delta",
            binaryNames: [],
            macApps: [.init("Delta.app")],
            docsURL: URL(string: "https://delta.dev")!
        ),
        ServerAgentDescriptor(
            id: "dimcode",
            name: "DimCode",
            category: .apps,
            summary: "Arcships' desktop AI coding agent app.",
            iconAsset: "agent-dim-color",
            binaryNames: ["dimcode"],
            macApps: [.init("DimCode.app")],
            docsURL: URL(string: "https://dimcode.dev")!
        ),
        ServerAgentDescriptor(
            id: "flowdown",
            name: "FlowDown",
            category: .apps,
            summary: "Native macOS/iOS AI chat client.",
            iconAsset: "agent-flowdown-color",
            binaryNames: [],
            macApps: [.init("FlowDown.app", bundleID: "wiki.qaq.flow")],
            docsURL: URL(string: "https://github.com/Lakr233/FlowDown")!
        ),
        ServerAgentDescriptor(
            id: "kettu",
            name: "Kettu",
            category: .apps,
            summary: "Desktop agent workspace built on top of codex app-server.",
            iconAsset: "agent-kettu-color",
            binaryNames: [],
            macApps: [.init("Kettu.app")],
            docsURL: URL(string: "https://kettu.sh")!
        ),
        ServerAgentDescriptor(
            id: "kimi-code-desktop",
            name: "Kimi Code Desktop",
            category: .apps,
            summary: "Desktop shell running the Kimi Code engine.",
            iconAsset: "agent-kimi-code-desktop",
            binaryNames: [],
            macApps: [.init("Kimi Code Desktop.app"), .init("Kimi Code.app")],
            docsURL: URL(string: "https://kimi.com")!
        ),
        ServerAgentDescriptor(
            id: "lobehub",
            name: "LobeHub",
            category: .apps,
            summary: "Open-source AI chat workspace and desktop client.",
            iconAsset: "agent-lobehub-color",
            binaryNames: [],
            macApps: [.init("LobeHub.app"), .init("LobeChat.app")],
            docsURL: URL(string: "https://lobehub.com")!
        ),
        ServerAgentDescriptor(
            id: "raft",
            name: "Raft",
            category: .apps,
            summary: "Slock's desktop agent runner powered by Pi.",
            iconAsset: "agent-generic",
            binaryNames: ["raft-daemon"],
            macApps: [.init("Raft.app")],
            docsURL: URL(string: "https://github.com/slock-ai/raft-computer")!
        ),
    ]

    public static func agents(in category: ServerAgentCategory) -> [ServerAgentDescriptor] {
        all.filter { $0.category == category }
    }
}

public enum ServerAgentProbe {
    static let marker = "TAMIO_AGENT"

    /// Read-only POSIX shell command strictly scanning installed CLI binaries,
    /// resolved symlink targets (for install method inference), off-PATH status,
    /// version strings, and Docker-installed ops agents. Deliberately omits `ps`
    /// runtime scanning so desktop GUI apps never cause false positives.
    public static func command(catalog: [ServerAgentDescriptor] = ServerAgentCatalog.all) -> String {
        var lines: [String] = [
            "[ -n \"${ZSH_VERSION:-}\" ] && setopt nonomatch 2>/dev/null || true",
            "ORIG_PATH=\"$PATH\"",
            "export PATH=\"$HOME/.local/bin:$HOME/.opencode/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/bin:/opt/homebrew/bin:/usr/sbin:/sbin:$PATH\"",
            "tamio_ver() { if command -v timeout >/dev/null 2>&1; then timeout 3 \"$@\" </dev/null 2>/dev/null; else \"$@\" </dev/null 2>/dev/null; fi | head -n 1 | tr '\\t\\r\\n' '   '; }",
            "tamio_real() { if command -v readlink >/dev/null 2>&1; then readlink -f \"$1\" 2>/dev/null || readlink \"$1\" 2>/dev/null || printf '%s' \"$1\"; else printf '%s' \"$1\"; fi; }",
            "tamio_check() { id=\"$1\"; bin=\"$2\"; shift 2; if p=$(command -v \"$bin\" 2>/dev/null); then off=1; if PATH=\"$ORIG_PATH\" command -v \"$bin\" >/dev/null 2>&1; then off=0; fi; r=$(tamio_real \"$p\"); v=$(tamio_ver \"$@\"); printf '\(marker)\\tBIN\\t%s\\t%s\\t%s\\t%s\\t%s\\n' \"$id\" \"$p\" \"$r\" \"$off\" \"$v\"; fi; }",
            "tamio_os=$(uname -s 2>/dev/null || echo '')",
            "tamio_check_file() { id=\"$1\"; p=\"$2\"; shift 2; if [ -x \"$p\" ] && [ -f \"$p\" ]; then dir=$(dirname \"$p\"); case \":$ORIG_PATH:\" in *:\"$dir\":*) off=0;; *) off=1;; esac; r=$(tamio_real \"$p\"); v=$(tamio_ver \"$p\" \"$@\"); printf '\(marker)\\tBIN\\t%s\\t%s\\t%s\\t%s\\t%s\\n' \"$id\" \"$p\" \"$r\" \"$off\" \"$v\"; fi; }",
            "tamio_check_systemd() { [ \"$tamio_os\" = \"Linux\" ] || return 0; id=\"$1\"; unit=\"$2\"; shift 2; for f in /etc/systemd/system/\"$unit\"*.service /lib/systemd/system/\"$unit\"*.service /usr/lib/systemd/system/\"$unit\"*.service; do [ -r \"$f\" ] || continue; ep=$(sed -n 's/^ExecStart=[-@+:!]*//p' \"$f\" | head -n 1 | awk '{print $1}'); ep=\"${ep%\\\"}\"; ep=\"${ep#\\\"}\"; case \"$ep\" in */docker|*/podman|*/sh|*/bash|*/env) continue;; esac; if [ -n \"$ep\" ] && [ -x \"$ep\" ]; then tamio_check_file \"$id\" \"$ep\" \"$@\"; break; fi; done; }",
            "tamio_check_mac_app() { [ \"$tamio_os\" = \"Darwin\" ] || return 0; id=\"$1\"; name=\"$2\"; want=\"$3\"; for p in \"/Applications/$name\" \"$HOME/Applications/$name\" \"/Applications/\"*\"/$name\"; do [ -d \"$p\" ] || continue; pl=\"$p/Contents/Info.plist\"; [ -r \"$pl\" ] || continue; bid=\"\"; ver=\"\"; if [ -x /usr/libexec/PlistBuddy ]; then bid=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \"$pl\" 2>/dev/null || true); ver=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \"$pl\" 2>/dev/null || true); else bid=$(sed -n '/CFBundleIdentifier/{n;s/.*<string>\\(.*\\)<\\/string>.*/\\1/p;q;}' \"$pl\" 2>/dev/null || true); ver=$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\\(.*\\)<\\/string>.*/\\1/p;q;}' \"$pl\" 2>/dev/null || true); fi; if [ -n \"$want\" ] && [ -n \"$bid\" ] && [ \"$bid\" != \"$want\" ]; then continue; fi; printf '\(marker)\\tAPP\\t%s\\t%s\\t%s\\n' \"$id\" \"$p\" \"$ver\"; return 0; done; }",
            "tamio_check_linux_dir() { [ \"$tamio_os\" = \"Linux\" ] || return 0; id=\"$1\"; dir=\"$2\"; req=\"$3\"; forb=\"$4\"; [ -d \"$dir\" ] || return 0; if [ -n \"$req\" ] && [ ! -e \"$dir/$req\" ]; then return 0; fi; if [ -n \"$forb\" ] && [ -e \"$dir/$forb\" ]; then return 0; fi; printf '\(marker)\\tAPP\\t%s\\t%s\\t\\n' \"$id\" \"$dir\"; }",
        ]
        for agent in catalog {
            let verArgs: String = {
                guard let vc = agent.versionCommand else { return "--version" }
                let parts = vc.split(separator: " ", maxSplits: 1)
                return parts.count == 2 ? String(parts[1]) : "--version"
            }()
            for bin in agent.binaryNames {
                let verCmd = "\(bin.contains("$") ? "\"\(bin)\"" : bin) \(verArgs)"
                let binArg = bin.contains("$") ? "\"\(bin)\"" : bin
                lines.append("tamio_check \(agent.id) \(binArg) \(verCmd)")
                if let latestCmd = agent.remoteLatestCommand {
                    lines.append("if command -v \(binArg) >/dev/null 2>&1; then lv=$(tamio_ver \(latestCmd)); if [ -n \"$lv\" ]; then printf '\(marker)\\tLATEST\\t%s\\t%s\\n' \(agent.id) \"$lv\"; fi; fi")
                }
            }
            for path in agent.extraPaths {
                lines.append("tamio_check_file \(agent.id) \"\(path)\" \(verArgs)")
            }
            for unit in agent.systemdUnits {
                lines.append("tamio_check_systemd \(agent.id) \(unit) \(verArgs)")
            }
            for app in agent.macApps {
                let want = app.bundleID ?? ""
                lines.append("tamio_check_mac_app \(agent.id) \"\(app.name)\" \"\(want)\"")
            }
            for lapp in agent.linuxApps {
                let req = lapp.requiredFile ?? ""
                let forb = lapp.forbiddenFile ?? ""
                lines.append("tamio_check_linux_dir \(agent.id) \"\(lapp.dir)\" \"\(req)\" \"\(forb)\"")
            }
            for glob in agent.extensionGlobs {
                let expanded = glob.hasPrefix("$HOME/")
                    ? "\"$HOME\"/" + String(glob.dropFirst(6)).replacingOccurrences(of: " ", with: "\\ ")
                    : glob.replacingOccurrences(of: " ", with: "\\ ")
                lines.append("for p in \(expanded); do if [ -e \"$p\" ]; then printf '\(marker)\\tAPP\\t%s\\t%s\\t\\n' \(agent.id) \"$p\"; break; fi; done")
            }
        }
        lines.append("if command -v docker >/dev/null 2>&1; then docker ps -a --format '\(marker)\\tDOCKER\\t{{.Names}}\\t{{.Image}}' 2>/dev/null || true; fi; if command -v podman >/dev/null 2>&1; then podman ps -a --format '\(marker)\\tDOCKER\\t{{.Names}}\\t{{.Image}}' 2>/dev/null || true; fi")
        return lines.joined(separator: "; ")
    }

    public static func parse(_ output: String, catalog: [ServerAgentDescriptor] = ServerAgentCatalog.all) -> [ServerAgentStatus] {
        struct BinHit {
            let path: String
            let realPath: String
            let offPath: Bool
            let rawVersion: String?
        }

        var binHits: [String: BinHit] = [:]
        var appHits: [String: (path: String, version: String?)] = [:]
        var latestHits: [String: String] = [:]
        var dockerHits: [String: (name: String, image: String)] = [:]
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let markerRange = line.range(of: "\(marker)\t") else { continue }
            let payload = String(line[markerRange.upperBound...])
            let fields = payload.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }

            switch fields[0] {
            case "BIN":
                guard fields.count >= 3 else { continue }
                let id = fields[1]
                guard byID[id] != nil, binHits[id] == nil else { continue }
                let path = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { continue }
                let real: String
                let offPath: Bool
                let rawVer: String?
                if fields.count >= 6 {
                    real = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
                    offPath = fields[4].trimmingCharacters(in: .whitespacesAndNewlines) == "1"
                    let v = fields[5].trimmingCharacters(in: .whitespacesAndNewlines)
                    rawVer = v.isEmpty ? nil : String(v.prefix(80))
                } else {
                    real = path
                    offPath = false
                    let v = fields.count >= 4 ? fields[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    rawVer = v.isEmpty ? nil : String(v.prefix(80))
                }
                // Skip antonmedv/fx JSON viewer (v3x+) so only Vercel Labs' AI fx (0.x) matches.
                if id == "fx" {
                    guard let rv = rawVer, let ext = ServerAgentVersion.extract(from: rv), ext.hasPrefix("0.") else { continue }
                }
                binHits[id] = BinHit(path: path, realPath: real.isEmpty ? path : real, offPath: offPath, rawVersion: rawVer)
            case "LATEST":
                guard fields.count >= 3 else { continue }
                let id = fields[1]
                guard byID[id] != nil else { continue }
                let raw = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
                if let extracted = ServerAgentVersion.extract(from: raw) {
                    latestHits[id] = extracted
                }
            case "APP":
                guard fields.count >= 3 else { continue }
                let id = fields[1]
                guard byID[id] != nil, appHits[id] == nil else { continue }
                let path = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty else { continue }
                let ver = fields.count >= 4 ? fields[3].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                appHits[id] = (path: path, version: ver.isEmpty ? nil : String(ver.prefix(80)))
            case "DOCKER":
                guard fields.count >= 3 else { continue }
                let name = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let image = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let haystack = "\(name) \(image)".lowercased()
                for agent in catalog where !agent.dockerPatterns.isEmpty {
                    if dockerHits[agent.id] == nil,
                       agent.dockerPatterns.contains(where: { haystack.contains($0.lowercased()) })
                    {
                        dockerHits[agent.id] = (name: name, image: image)
                    }
                }
            default:
                break
            }
        }

        return catalog.map { agent in
            let bin = binHits[agent.id]
            let docker = dockerHits[agent.id]
            let app = appHits[agent.id]
            let isInstalled = bin != nil || docker != nil || app != nil

            let extractedVersion: String?
            if let raw = bin?.rawVersion {
                extractedVersion = ServerAgentVersion.extract(from: raw) ?? raw
            } else if let image = docker?.image, let tag = dockerTag(from: image) {
                extractedVersion = tag
            } else if let appVer = app?.version {
                extractedVersion = ServerAgentVersion.extract(from: appVer) ?? appVer
            } else {
                extractedVersion = nil
            }

            let method: ServerAgentInstallMethod?
            if let bin {
                method = inferMethod(for: agent, path: bin.path, realPath: bin.realPath)
            } else if docker != nil {
                method = .docker
            } else if app != nil {
                method = .appBundle
            } else {
                method = nil
            }

            return ServerAgentStatus(
                descriptor: agent,
                isInstalled: isInstalled,
                version: extractedVersion,
                rawVersion: bin?.rawVersion ?? app?.version,
                latestVersion: latestHits[agent.id],
                binaryPath: bin?.path ?? (docker == nil ? app?.path : nil),
                realPath: bin?.realPath ?? (docker == nil ? app?.path : nil),
                installMethod: method,
                offPath: bin?.offPath ?? false,
                containerName: docker?.name,
                containerImage: docker?.image
            )
        }
    }

    static func inferMethod(for descriptor: ServerAgentDescriptor, path: String, realPath: String) -> ServerAgentInstallMethod {
        let lowerPath = path.lowercased()
        let lowerReal = realPath.lowercased()
        let combined = lowerPath + "\n" + lowerReal

        if descriptor.selfPathMarkers.contains(where: { combined.contains($0.lowercased()) }) {
            return .selfManaged
        }
        // Check npm/node_modules before Homebrew prefix because Homebrew-installed
        // Node stores global npm packages under /opt/homebrew/lib/node_modules.
        if combined.contains("node_modules") || combined.contains("/.npm-global/") || combined.contains("/.nvm/") || combined.contains("/.volta/") || combined.contains("/pnpm/") || combined.contains("/.bun/") {
            return .npm
        }
        if combined.contains("/cellar/") || combined.contains("/caskroom/") || combined.contains("/opt/homebrew/") || combined.contains("/linuxbrew/") {
            return .homebrew
        }
        if descriptor.category == .ops,
           !descriptor.binaryNames.isEmpty,
           descriptor.dockerImage != nil || lowerPath.hasPrefix("/opt/") || lowerPath.hasPrefix("/usr/local/bin/") || lowerPath.contains("prometheus-node-exporter")
        {
            return .script
        }
        return .unknown
    }

    private static func dockerTag(from image: String) -> String? {
        guard let colon = image.lastIndex(of: ":") else { return nil }
        let after = String(image[image.index(after: colon)...])
        // Ignore registry port numbers without a tag.
        if after.contains("/") || after.isEmpty { return nil }
        return after
    }
}

public enum ServerAgentLatestVersionChecker {
    /// Checks official registries and release manifests from the client so
    /// version updates appear without requiring npm/curl access on the remote host.
    public static func fetchAll(for descriptors: [ServerAgentDescriptor]) async -> [String: String] {
        var results: [String: String] = [:]
        await withTaskGroup(of: (String, String?).self) { group in
            for descriptor in descriptors {
                guard let source = descriptor.latestSource else { continue }
                group.addTask {
                    let latest = await fetch(source: source)
                    return (descriptor.id, latest)
                }
            }
            for await (id, latest) in group {
                if let latest, !latest.isEmpty {
                    results[id] = latest
                }
            }
        }
        return results
    }

    private static func fetch(source: ServerAgentLatestSource) async -> String? {
        let url: URL?
        switch source {
        case let .npm(pkg):
            let encoded = pkg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pkg
            url = URL(string: "https://registry.npmjs.org/\(encoded)/latest")
        case let .pypi(pkg):
            url = URL(string: "https://pypi.org/pypi/\(pkg)/json")
        case let .githubRelease(repo):
            url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
        case let .plainText(target), let .jsonVersion(target):
            url = target
        }
        guard let url else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Tamio", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode)
        else { return nil }

        if case .plainText = source {
            return String(data: data, encoding: .utf8).flatMap(ServerAgentVersion.extract)
        }

        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        switch source {
        case .npm, .jsonVersion:
            return (object["version"] as? String).flatMap(ServerAgentVersion.extract)
        case .pypi:
            let info = object["info"] as? [String: Any]
            return (info?["version"] as? String).flatMap(ServerAgentVersion.extract)
        case .githubRelease:
            return (object["tag_name"] as? String).flatMap(ServerAgentVersion.extract)
        case .plainText:
            return nil
        }
    }
}

public struct ServerAgentExecutionResult: Sendable, Equatable {
    public let output: String
    public let exitCode: Int?
    public let cancelled: Bool
    public let truncated: Bool
    public let error: String?
    public let seconds: Double

    public init(
        output: String,
        exitCode: Int?,
        cancelled: Bool,
        truncated: Bool,
        error: String?,
        seconds: Double
    ) {
        self.output = output
        self.exitCode = exitCode
        self.cancelled = cancelled
        self.truncated = truncated
        self.error = error
        self.seconds = seconds
    }

    public var succeeded: Bool {
        !cancelled && error == nil && exitCode == 0
    }

    public var needsTerminalHint: Bool {
        if cancelled { return false }
        let lower = output.lowercased()
        return lower.contains("sudo:")
            || lower.contains("a terminal is required")
            || lower.contains("password is required")
            || lower.contains("eacces")
            || lower.contains("permission denied")
            || lower.contains("please enter")
            || lower.contains("read-only file system")
    }
}

public final class ServerAgentCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        let value = cancelled
        lock.unlock()
        return value
    }
}

public enum ServerAgentCommandRunner {
    static let marker = "__TAMIO_AGENT_EXIT__"
    static let outputCap = 512_000

    /// Wraps a command with expanded user tool PATHs, non-interactive env vars,
    /// combined stdout+stderr capture, and an exit-code marker.
    public static func wrap(_ command: String) -> String {
        let preamble = [
            "export PATH=\"$HOME/.local/bin:$HOME/.opencode/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/bin:/opt/homebrew/bin:$PATH\"",
            "export NONINTERACTIVE=1",
            "export HOMEBREW_NO_ENV_HINTS=1",
            "export NO_COLOR=1",
            "export CLINE_NO_AUTO_UPDATE=1",
        ].joined(separator: "; ")
        let full = "\(preamble); \(command)"
        let quoted = "'" + full.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "sh -c \(quoted) 2>&1; printf '\\n\(marker)%d\\n' $?"
    }

    public static func stripANSI(_ raw: String) -> String {
        let stripped: String
        if let regex = try? NSRegularExpression(pattern: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]") {
            let range = NSRange(raw.startIndex..., in: raw)
            stripped = regex.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        } else {
            stripped = raw
        }
        // Normalize CRLF/CR at the scalar level because Swift treats "\r\n" as a
        // single grapheme cluster so String.hasSuffix("\n") misses it.
        var out = ""
        out.reserveCapacity(stripped.utf8.count)
        let scalars = Array(stripped.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\r" {
                if i + 1 < scalars.count, scalars[i + 1] == "\n" {
                    i += 1
                }
                out.unicodeScalars.append("\n")
            } else {
                out.unicodeScalars.append(s)
            }
            i += 1
        }
        return out
    }

    public static func parse(_ raw: String) -> (output: String, exitCode: Int?) {
        let text = stripANSI(raw)
        guard let range = text.range(of: marker, options: .backwards) else {
            return (text, nil)
        }
        let code = Int(text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines))
        var output = String(text[..<range.lowerBound])
        if output.hasSuffix("\n") { output.removeLast() }
        return (output, code)
    }

    /// Runs an install, update, or uninstall command over a dedicated SSH exec
    /// connection so monitor polling stays responsive, streaming cleaned output
    /// chunks to `onOutput` until completion, timeout, or cancellation.
    @MainActor
    public static func run(
        command: String,
        on machine: RDMachine,
        timeout: Double = 300,
        cancellation: ServerAgentCancellationFlag,
        onOutput: @escaping @Sendable (String) -> Void
    ) async -> ServerAgentExecutionResult {
        let store = TamioStore.shared
        let identity = store.associatedIdentity(for: machine)
        let connectTimeout = store.timeoutNumber
        let script = wrap(command)

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let started = Date()
                guard identity != nil || machine.signsInWithoutCredentials else {
                    continuation.resume(returning: ServerAgentExecutionResult(
                        output: "",
                        exitCode: nil,
                        cancelled: false,
                        truncated: false,
                        error: String(localized: "This server has no password or key in Tamio."),
                        seconds: 0
                    ))
                    return
                }

                let shell = NSRemoteShell.configured(for: machine, timeout: connectTimeout)
                if let connectError = shell.connectWithTransientRetry(for: machine, connectTimeout: connectTimeout) {
                    shell.requestDisconnectAndWait()
                    shell.destroyPermanently()
                    continuation.resume(returning: ServerAgentExecutionResult(
                        output: "",
                        exitCode: nil,
                        cancelled: cancellation.isCancelled,
                        truncated: false,
                        error: connectError,
                        seconds: Date().timeIntervalSince(started)
                    ))
                    return
                }

                shell.authenticate(for: machine, identity: identity)
                guard shell.isAuthenticated else {
                    let username = machine.loginUsername(with: identity)
                    let msg = ["Could not sign in as \(username).", machine.signsInWithoutCredentials ? shell.getLastError() : nil]
                        .compactMap(\.self).joined(separator: " ")
                    shell.requestDisconnectAndWait()
                    shell.destroyPermanently()
                    continuation.resume(returning: ServerAgentExecutionResult(
                        output: "",
                        exitCode: nil,
                        cancelled: cancellation.isCancelled,
                        truncated: false,
                        error: msg,
                        seconds: Date().timeIntervalSince(started)
                    ))
                    return
                }

                let deadline = started.addingTimeInterval(timeout)
                let lock = NSLock()
                nonisolated(unsafe) var buffer = ""
                nonisolated(unsafe) var truncated = false

                shell.beginExecute(
                    withCommand: script,
                    withTimeout: NSNumber(value: max(1.0, deadline.timeIntervalSinceNow)),
                    withOnCreate: {},
                    withOutput: { chunk in
                        let cleaned = stripANSI(chunk)
                        lock.lock()
                        buffer += chunk
                        if buffer.utf8.count > outputCap * 2 {
                            buffer = AgentRunner.utf8Tail(buffer, maxBytes: outputCap)
                            truncated = true
                        }
                        lock.unlock()
                        if !cleaned.isEmpty {
                            let visible = cleaned.replacingOccurrences(of: marker, with: "")
                            if !visible.isEmpty {
                                onOutput(visible)
                            }
                        }
                    },
                    withContinuationHandler: {
                        !cancellation.isCancelled && Date() < deadline
                    }
                )

                shell.requestDisconnectAndWait()
                shell.destroyPermanently()

                lock.lock()
                let raw = buffer
                let wasTruncated = truncated
                lock.unlock()

                let wasCancelled = cancellation.isCancelled
                let parsed = parse(raw)
                let scrubbed = SecretRedactor.redactIfEnabled(parsed.output).text
                let exceedsCap = scrubbed.utf8.count > outputCap
                let finalOutput = exceedsCap ? AgentRunner.utf8Tail(scrubbed, maxBytes: outputCap) : scrubbed
                let errorMsg: String?
                if wasCancelled {
                    errorMsg = nil
                } else if parsed.exitCode == nil {
                    errorMsg = Date() >= deadline
                        ? String(localized: "Timed out after \(Int(timeout)) s.")
                        : String(localized: "The command ended without an exit code.")
                } else {
                    errorMsg = nil
                }

                continuation.resume(returning: ServerAgentExecutionResult(
                    output: finalOutput,
                    exitCode: parsed.exitCode,
                    cancelled: wasCancelled,
                    truncated: wasTruncated || exceedsCap,
                    error: errorMsg,
                    seconds: Date().timeIntervalSince(started)
                ))
            }
        }
    }
}
