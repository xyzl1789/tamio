import Foundation
import TamioModule
import XCTest

final class ServerAgentCatalogTests: XCTestCase {
    func testCatalogHasUniqueEntriesWithBrandIconsAndHTTPSDocs() {
        let all = ServerAgentCatalog.all
        XCTAssertGreaterThanOrEqual(all.count, 100)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertFalse(ServerAgentCatalog.agents(in: .ai).isEmpty)
        XCTAssertFalse(ServerAgentCatalog.agents(in: .ops).isEmpty)
        XCTAssertFalse(ServerAgentCatalog.agents(in: .apps).isEmpty)
        for item in all {
            XCTAssertFalse(item.name.isEmpty)
            XCTAssertTrue(item.iconAsset.hasPrefix("agent-"))
            if let cmd = item.installCommand {
                XCTAssertFalse(cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            XCTAssertEqual(item.docsURL.scheme, "https")
        }
    }

    func testVersionExtractionAndComparison() {
        XCTAssertEqual(ServerAgentVersion.extract(from: "2.1.358 (Claude Code)"), "2.1.358")
        XCTAssertEqual(ServerAgentVersion.extract(from: "codex-cli v0.162.1"), "0.162.1")
        XCTAssertEqual(ServerAgentVersion.extract(from: "node_exporter, version 1.9.1 (branch: HEAD)"), "1.9.1")
        XCTAssertTrue(ServerAgentVersion.isNewer("2.1.360", than: "2.1.358"))
        XCTAssertTrue(ServerAgentVersion.isNewer("1.2.0", than: "1.2.0-beta.1"))
        XCTAssertFalse(ServerAgentVersion.isNewer("2.1.358", than: "2.1.358"))
        XCTAssertFalse(ServerAgentVersion.isNewer("0.9.9", than: "1.0.0"))
    }

    func testProbeParserExtractsVersionInstallMethodAndOffPath() {
        let sample = """
        Welcome banner noise
        TAMIO_AGENT\tBIN\tclaude-code\t/Users/dev/.local/bin/claude\t/Users/dev/.local/share/claude/versions/2.1.358\t1\t2.1.358 (Claude Code)
        TAMIO_AGENT\tBIN\tgemini-cli\t/opt/homebrew/bin/gemini\t/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js\t0\t0.1.9
        TAMIO_AGENT\tBIN\topencode\t/opt/homebrew/bin/opencode\t/opt/homebrew/Cellar/opencode/2.2.0/bin/opencode\t0\t2.2.0
        TAMIO_AGENT\tBIN\tagy\t/Users/dev/.local/bin/agy\t/Users/dev/.local/bin/agy\t1\t1.6.4
        TAMIO_AGENT\tLATEST\tagy\t1.6.6:
        TAMIO_AGENT\tDOCKER\tportainer_agent\tportainer/agent:2.27.3
        """

        let statuses = ServerAgentProbe.parse(sample)
        let byID = Dictionary(uniqueKeysWithValues: statuses.map { ($0.id, $0) })

        let claude = byID["claude-code"]
        XCTAssertEqual(claude?.isInstalled, true)
        XCTAssertEqual(claude?.version, "2.1.358")
        XCTAssertEqual(claude?.installMethod, .selfManaged)
        XCTAssertEqual(claude?.offPath, true)
        XCTAssertEqual(claude?.updateCommand, "claude update")
        XCTAssertEqual(claude?.withLatestVersion("2.1.360").hasUpdate, true)

        let gemini = byID["gemini-cli"]
        XCTAssertEqual(gemini?.installMethod, .npm)
        XCTAssertEqual(gemini?.updateCommand, "npm install -g @google/gemini-cli@latest")
        XCTAssertEqual(gemini?.uninstallCommand, "npm uninstall -g @google/gemini-cli")

        let opencode = byID["opencode"]
        XCTAssertEqual(opencode?.installMethod, .homebrew)
        XCTAssertEqual(opencode?.version, "2.2.0")

        let agy = byID["agy"]
        XCTAssertEqual(agy?.isInstalled, true)
        XCTAssertEqual(agy?.version, "1.6.4")
        XCTAssertEqual(agy?.latestVersion, "1.6.6")
        XCTAssertEqual(agy?.hasUpdate, true)
        XCTAssertEqual(agy?.updateCommand, "agy update")

        let portainer = byID["portainer-agent"]
        XCTAssertEqual(portainer?.isInstalled, true)
        XCTAssertEqual(portainer?.installMethod, .docker)
        XCTAssertEqual(portainer?.version, "2.27.3")
        XCTAssertEqual(portainer?.uninstallCommand, "docker rm -f portainer_agent")

        XCTAssertEqual(byID["codex-cli"]?.isInstalled, false)
        XCTAssertEqual(byID["aider"]?.isInstalled, false)
    }

    func testProbeCommandDoesNotScanRunningProcesses() {
        let cmd = ServerAgentProbe.command()
        XCTAssertFalse(cmd.contains("ps -axo"))
        XCTAssertFalse(cmd.contains("systemctl"))
        XCTAssertTrue(cmd.contains("/opt/nezha/agent/nezha-agent"))
        XCTAssertTrue(cmd.contains("/opt/komari/agent"))
        XCTAssertTrue(cmd.contains("/opt/beszel-agent/beszel-agent"))
        XCTAssertTrue(cmd.contains("/opt/homebrew/bin/node_exporter"))
        XCTAssertTrue(cmd.contains("prometheus-node-exporter"))
        XCTAssertTrue(cmd.contains("tamio_check_mac_app"))
        XCTAssertTrue(cmd.contains("tamio_check_linux_dir"))
        XCTAssertTrue(cmd.contains("zoocodeorganization.zoo-code*"))
        XCTAssertTrue(cmd.contains("docker ps -a"))
        XCTAssertTrue(cmd.contains("podman ps -a"))
        XCTAssertTrue(cmd.contains("nonomatch"))
    }

    func testDesktopAppBundleParsingPrecedenceAndFxFilter() {
        let sample = """
        TAMIO_AGENT\tAPP\tantigravity\t/Applications/Antigravity.app\t2.43.1
        TAMIO_AGENT\tAPP\tmagpie\t/Applications/magpie.app\t0.1.8096
        TAMIO_AGENT\tAPP\tcodex-cli\t/Applications/ChatGPT.app\t26.1209.22210
        TAMIO_AGENT\tBIN\tcodex-cli\t/opt/homebrew/bin/codex\t/opt/homebrew/lib/node_modules/@openai/codex/bin/codex\t0\t0.162.1
        TAMIO_AGENT\tBIN\tfx\t/opt/homebrew/bin/fx\t/opt/homebrew/bin/fx\t0\t35.0.0
        """
        let statuses = ServerAgentProbe.parse(sample)
        let byID = Dictionary(uniqueKeysWithValues: statuses.map { ($0.id, $0) })

        XCTAssertEqual(byID.count, 128)
        XCTAssertNotNil(byID["bob"])
        XCTAssertNotNil(byID["flowdown"])
        XCTAssertNotNil(byID["amp"])
        XCTAssertNotNil(byID["proval"])
        XCTAssertNotNil(byID["hindsight"])

        let antigravity = byID["antigravity"]
        XCTAssertEqual(antigravity?.isInstalled, true)
        XCTAssertEqual(antigravity?.installMethod, .appBundle)
        XCTAssertEqual(antigravity?.version, "2.43.1")
        XCTAssertEqual(antigravity?.binaryPath, "/Applications/Antigravity.app")
        XCTAssertNil(antigravity?.updateCommand)
        XCTAssertNil(antigravity?.uninstallCommand)

        let magpie = byID["magpie"]
        XCTAssertEqual(magpie?.isInstalled, true)
        XCTAssertEqual(magpie?.installMethod, .appBundle)
        XCTAssertEqual(magpie?.version, "0.1.8096")
        XCTAssertNil(magpie?.updateCommand)
        XCTAssertNil(magpie?.uninstallCommand)

        let codex = byID["codex-cli"]
        XCTAssertEqual(codex?.installMethod, .npm)
        XCTAssertEqual(codex?.version, "0.162.1")

        XCTAssertEqual(byID["fx"]?.isInstalled, false)

        let aiFx = ServerAgentProbe.parse("TAMIO_AGENT\tBIN\tfx\t/Users/dev/.local/bin/fx\t/Users/dev/.local/bin/fx\t1\t0.3.2")
        XCTAssertEqual(aiFx.first(where: { $0.id == "fx" })?.isInstalled, true)
    }

    func testOpsAgentExtraPathsAndIsUpToDate() {
        let sample = """
        TAMIO_AGENT\tBIN\tkomari-agent\t/opt/komari/agent\t/opt/komari/agent\t1\tkomari-agent 1.2.3
        TAMIO_AGENT\tBIN\tnezha-agent\t/opt/nezha/agent/nezha-agent\t/opt/nezha/agent/nezha-agent\t1\t1.9.0
        TAMIO_AGENT\tBIN\tnode-exporter\t/usr/bin/prometheus-node-exporter\t/usr/bin/prometheus-node-exporter\t0\tnode_exporter, version 1.9.1
        TAMIO_AGENT\tBIN\tproval\t/usr/local/bin/proval\t/usr/local/bin/proval\t0\t0.5.0
        TAMIO_AGENT\tBIN\tportainer-agent\t\t\t\t
        TAMIO_AGENT\tDOCKER\tbeszel_agent\tghcr.io/henrygd/beszel-agent:0.10.2
        TAMIO_AGENT\tDOCKER\tportainer-agent\tportainer/agent:lts
        """
        let statuses = ServerAgentProbe.parse(sample)
        let byID = Dictionary(uniqueKeysWithValues: statuses.map { ($0.id, $0) })

        XCTAssertEqual(byID["node-exporter"]?.isInstalled, true)
        XCTAssertEqual(byID["node-exporter"]?.installMethod, .script)
        XCTAssertEqual(byID["node-exporter"]?.version, "1.9.1")
        XCTAssertEqual(byID["beszel-agent"]?.isInstalled, true)
        XCTAssertEqual(byID["beszel-agent"]?.installMethod, .docker)
        XCTAssertEqual(byID["beszel-agent"]?.version, "0.10.2")
        XCTAssertEqual(byID["nezha-agent"]?.isInstalled, true)
        XCTAssertEqual(byID["nezha-agent"]?.installMethod, .script)
        XCTAssertEqual(byID["proval"]?.isInstalled, true)

        let komari = byID["komari-agent"]
        XCTAssertEqual(komari?.isInstalled, true)
        XCTAssertEqual(komari?.binaryPath, "/opt/komari/agent")
        XCTAssertEqual(komari?.installMethod, .script)
        XCTAssertEqual(komari?.offPath, true)
        XCTAssertEqual(komari?.version, "1.2.3")
        XCTAssertEqual(komari?.withLatestVersion("1.2.3").isUpToDate, true)
        XCTAssertEqual(komari?.withLatestVersion("1.2.4").isUpToDate, false)
        XCTAssertEqual(komari?.withLatestVersion("1.2.4").hasUpdate, true)

        let portainer = byID["portainer-agent"]
        XCTAssertEqual(portainer?.isInstalled, true)
        XCTAssertEqual(portainer?.version, "lts")
        XCTAssertEqual(portainer?.withLatestVersion("2.39.0").isUpToDate, false)
        XCTAssertEqual(portainer?.withLatestVersion("2.39.0").hasUpdate, false)

        let cmd = ServerAgentProbe.command()
        XCTAssertTrue(cmd.contains("prometheus-node-exporter --version"))
        XCTAssertFalse(cmd.contains("tamio_check node-exporter prometheus-node-exporter node_exporter"))

        for opsID in ["node-exporter", "beszel-agent", "komari-agent", "nezha-agent", "portainer-agent", "proval"] {
            let desc = byID[opsID]?.descriptor
            XCTAssertGreaterThanOrEqual(desc?.installOptions.count ?? 0, 2, "\(opsID) should expose multiple install methods")
            for opt in desc?.installOptions ?? [] {
                XCTAssertFalse(opt.label.isEmpty)
                XCTAssertFalse(opt.command.isEmpty)
            }
        }
        let provalDocker = ServerAgentProbe.parse("TAMIO_AGENT\tDOCKER\tproval\tghcr.io/seoes/proval:latest")
        XCTAssertEqual(provalDocker.first(where: { $0.id == "proval" })?.isInstalled, true)
    }

    func testCommandRunnerWrapParseStripANSIAndInteractiveFlags() {
        let byID = Dictionary(uniqueKeysWithValues: ServerAgentCatalog.all.map { ($0.id, $0) })
        XCTAssertEqual(byID["komari-agent"]?.isInteractive, true)
        XCTAssertEqual(byID["nezha-agent"]?.isInteractive, true)
        XCTAssertEqual(byID["claude-code"]?.isInteractive, false)

        let wrapped = ServerAgentCommandRunner.wrap("echo 'hi'")
        XCTAssertTrue(wrapped.contains("NONINTERACTIVE=1"))
        XCTAssertTrue(wrapped.contains("__TAMIO_AGENT_EXIT__"))

        let parsed = ServerAgentCommandRunner.parse("\u{001B}[32mhello\u{001B}[0m\r\n__TAMIO_AGENT_EXIT__0\n")
        XCTAssertEqual(parsed.output, "hello")
        XCTAssertEqual(parsed.exitCode, 0)

        let sudoFail = ServerAgentExecutionResult(
            output: "sudo: a terminal is required to read the password",
            exitCode: 1,
            cancelled: false,
            truncated: false,
            error: nil,
            seconds: 1.2
        )
        XCTAssertFalse(sudoFail.succeeded)
        XCTAssertTrue(sudoFail.needsTerminalHint)
    }
}
