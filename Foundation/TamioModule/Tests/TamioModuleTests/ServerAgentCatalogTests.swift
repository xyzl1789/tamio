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
