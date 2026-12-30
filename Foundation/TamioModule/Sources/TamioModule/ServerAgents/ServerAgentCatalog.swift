//
//  ServerAgentCatalog.swift
//  TamioModule
//
//  Magpie-inspired agent scanning, installation, and version management catalog,
//  read-only SSH probe script, parser, and latest-version checker shared by
//  macOS and iOS.
//

import Foundation

public enum ServerAgentCategory: String, CaseIterable, Sendable {
    case ai
    case ops

    public var title: String {
        switch self {
        case .ai: String(localized: "AI Agents")
        case .ops: String(localized: "Ops Agents")
        }
    }
}

public enum ServerAgentInstallMethod: String, Sendable, Equatable {
    case selfManaged
    case npm
    case homebrew
    case docker
    case script
    case unknown

    public var title: String {
        switch self {
        case .selfManaged: String(localized: "Official")
        case .npm: "npm"
        case .homebrew: "Homebrew"
        case .docker: "Docker"
        case .script: String(localized: "Installer")
        case .unknown: String(localized: "Binary")
        }
    }
}

public enum ServerAgentLatestSource: Hashable, Sendable {
    case npm(String)
    case pypi(String)
    case githubRelease(repo: String)
}

public struct ServerAgentDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let category: ServerAgentCategory
    public let summary: String
    /// Name of the 1-to-1 brand asset in MachineStatusView's AgentIcons.xcassets.
    public let iconAsset: String
    public let binaryNames: [String]
    /// Substrings matched against Docker container name or image (for Docker ops agents).
    public let dockerPatterns: [String]
    public let versionCommand: String?
    public let npmPackage: String?
    public let npmLegacyPackage: String?
    public let homebrewFormula: String?
    public let dockerImage: String?
    public let latestSource: ServerAgentLatestSource?
    public let installCommand: String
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
        dockerPatterns: [String] = [],
        versionCommand: String? = nil,
        npmPackage: String? = nil,
        npmLegacyPackage: String? = nil,
        homebrewFormula: String? = nil,
        dockerImage: String? = nil,
        latestSource: ServerAgentLatestSource? = nil,
        installCommand: String,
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
        self.dockerPatterns = dockerPatterns
        self.versionCommand = versionCommand
        self.npmPackage = npmPackage
        self.npmLegacyPackage = npmLegacyPackage
        self.homebrewFormula = homebrewFormula
        self.dockerImage = dockerImage
        self.latestSource = latestSource
        self.installCommand = installCommand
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

    /// Update command matching how the agent was originally installed (Magpie-style).
    public var updateCommand: String {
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
        case .selfManaged, .script, .unknown, .none:
            break
        }
        if let custom = descriptor.uninstallCommand { return custom }
        if let binaryPath, !binaryPath.isEmpty {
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
        // MARK: AI Agents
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
            binaryNames: ["node_exporter"],
            dockerPatterns: ["node-exporter", "node_exporter"],
            versionCommand: "node_exporter --version",
            dockerImage: "quay.io/prometheus/node-exporter:latest",
            latestSource: .githubRelease(repo: "prometheus/node_exporter"),
            installCommand: "docker run -d --name=node_exporter --restart=unless-stopped --net=\"host\" --pid=\"host\" -v \"/:/host:ro,rslave\" quay.io/prometheus/node-exporter:latest --path.rootfs=/host",
            installNote: String(localized: "Runs via Docker on port 9100."),
            docsURL: URL(string: "https://github.com/prometheus/node_exporter")!
        ),
        ServerAgentDescriptor(
            id: "beszel-agent",
            name: "Beszel Agent",
            category: .ops,
            summary: String(localized: "Lightweight server monitoring agent with Docker stats."),
            iconAsset: "agent-beszel-agent",
            binaryNames: ["beszel-agent"],
            dockerPatterns: ["beszel-agent", "henrygd/beszel-agent"],
            versionCommand: "beszel-agent -v",
            dockerImage: "ghcr.io/henrygd/beszel-agent:latest",
            latestSource: .githubRelease(repo: "henrygd/beszel"),
            installCommand: "docker run -d --name beszel-agent --restart unless-stopped -p 45876:45876 -v /var/run/docker.sock:/var/run/docker.sock:ro ghcr.io/henrygd/beszel-agent:latest",
            installNote: String(localized: "Add your Beszel Hub KEY env var after launch."),
            docsURL: URL(string: "https://beszel.dev")!
        ),
        ServerAgentDescriptor(
            id: "komari-agent",
            name: "Komari Agent",
            category: .ops,
            summary: String(localized: "Minimal server probe for Komari panels."),
            iconAsset: "agent-komari-agent",
            binaryNames: ["komari-agent"],
            dockerPatterns: ["komari-agent"],
            versionCommand: "komari-agent --version",
            latestSource: .githubRelease(repo: "komari-monitor/komari-agent"),
            installCommand: "curl -fsSL https://raw.githubusercontent.com/komari-monitor/komari-agent/refs/heads/main/install.sh | bash",
            installNote: String(localized: "Follow interactive prompts to connect your panel."),
            docsURL: URL(string: "https://github.com/komari-monitor/komari-agent")!
        ),
        ServerAgentDescriptor(
            id: "nezha-agent",
            name: "Nezha Agent",
            category: .ops,
            summary: String(localized: "Telemetry agent for Nezha Dashboard."),
            iconAsset: "agent-nezha-agent",
            binaryNames: ["nezha-agent"],
            dockerPatterns: ["nezha-agent"],
            versionCommand: "nezha-agent -v",
            latestSource: .githubRelease(repo: "nezhahq/agent"),
            installCommand: "curl -L https://raw.githubusercontent.com/nezhahq/scripts/main/install.sh -o nezha.sh && chmod +x nezha.sh && ./nezha.sh",
            installNote: String(localized: "Interactive setup asks for dashboard host and secret."),
            docsURL: URL(string: "https://nezha.wiki")!
        ),
        ServerAgentDescriptor(
            id: "portainer-agent",
            name: "Portainer Agent",
            category: .ops,
            summary: String(localized: "Docker management endpoint agent for Portainer."),
            iconAsset: "agent-portainer-agent",
            binaryNames: [],
            dockerPatterns: ["portainer_agent", "portainer/agent"],
            dockerImage: "portainer/agent:lts",
            latestSource: .githubRelease(repo: "portainer/portainer"),
            installCommand: "docker run -d --name portainer_agent --restart=always -p 9001:9001 -v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/docker/volumes:/var/lib/docker/volumes portainer/agent:lts",
            installNote: String(localized: "Runs via Docker and listens on port 9001."),
            docsURL: URL(string: "https://docs.portainer.io/admin/environments/add/docker/agent")!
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
            "ORIG_PATH=\"$PATH\"",
            "export PATH=\"$HOME/.local/bin:$HOME/.opencode/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/bin:/opt/homebrew/bin:$PATH\"",
            "tamio_ver() { if command -v timeout >/dev/null 2>&1; then timeout 3 \"$@\" </dev/null 2>/dev/null; else \"$@\" </dev/null 2>/dev/null; fi | head -n 1 | tr '\\t\\r\\n' '   '; }",
            "tamio_real() { if command -v readlink >/dev/null 2>&1; then readlink -f \"$1\" 2>/dev/null || readlink \"$1\" 2>/dev/null || printf '%s' \"$1\"; else printf '%s' \"$1\"; fi; }",
        ]
        for agent in catalog {
            for bin in agent.binaryNames {
                let verCmd = agent.versionCommand ?? "\(bin) --version"
                lines.append(
                    "if p=$(command -v \(bin) 2>/dev/null); then " +
                        "off=1; if PATH=\"$ORIG_PATH\" command -v \(bin) >/dev/null 2>&1; then off=0; fi; " +
                        "r=$(tamio_real \"$p\"); " +
                        "v=$(tamio_ver \(verCmd)); " +
                        "printf '\(marker)\\tBIN\\t\(agent.id)\\t%s\\t%s\\t%s\\t%s\\n' \"$p\" \"$r\" \"$off\" \"$v\"; fi"
                )
            }
        }
        lines.append("if command -v docker >/dev/null 2>&1; then docker ps -a --format '\(marker)\\tDOCKER\\t{{.Names}}\\t{{.Image}}' 2>/dev/null || true; fi")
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
                binHits[id] = BinHit(path: path, realPath: real.isEmpty ? path : real, offPath: offPath, rawVersion: rawVer)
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
            let isInstalled = bin != nil || docker != nil

            let extractedVersion: String?
            if let raw = bin?.rawVersion {
                extractedVersion = ServerAgentVersion.extract(from: raw) ?? raw
            } else if let image = docker?.image, let tag = dockerTag(from: image) {
                extractedVersion = tag
            } else {
                extractedVersion = nil
            }

            let method: ServerAgentInstallMethod?
            if let bin {
                method = inferMethod(for: agent, path: bin.path, realPath: bin.realPath)
            } else if docker != nil {
                method = .docker
            } else {
                method = nil
            }

            return ServerAgentStatus(
                descriptor: agent,
                isInstalled: isInstalled,
                version: extractedVersion,
                rawVersion: bin?.rawVersion,
                latestVersion: nil,
                binaryPath: bin?.path,
                realPath: bin?.realPath,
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
        if descriptor.category == .ops, descriptor.dockerImage != nil, !descriptor.binaryNames.isEmpty {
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
    /// Checks official registries (npm, PyPI, GitHub Releases) from the client
    /// so version updates appear without requiring npm/curl access on the remote host.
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
        }
        guard let url else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Tamio", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        switch source {
        case .npm:
            return (object["version"] as? String).flatMap(ServerAgentVersion.extract)
        case .pypi:
            let info = object["info"] as? [String: Any]
            return (info?["version"] as? String).flatMap(ServerAgentVersion.extract)
        case .githubRelease:
            return (object["tag_name"] as? String).flatMap(ServerAgentVersion.extract)
        }
    }
}
