import Foundation
import TamioModule
import XCTest

final class TerminalEnhancementsTests: XCTestCase {
    // MARK: - #11 Command Tracking & Remote Path Completion

    func testCommandInputTrackerRecoversTabCompletedCommandFromViewport() {
        let tracker = CommandInputTracker()
        _ = tracker.observeInput("cd /opt/w\t")
        XCTAssertTrue(tracker.isLineInvalidated)
        let result = tracker.observeInput("\r") {
            "root@prod:~# cd /opt/wz/clover-4.1.1-bin/"
        }
        XCTAssertEqual(result.completed, "cd /opt/wz/clover-4.1.1-bin/")
    }

    func testCommandInputTrackerSkipsSecretPromptRecovery() {
        let tracker = CommandInputTracker()
        tracker.observeOutput("root@host's password:")
        _ = tracker.observeInput("s3cr3t\t")
        let result = tracker.observeInput("\r") {
            "root@host's password: "
        }
        XCTAssertNil(result.completed)
    }

    func testRemotePathQueryAndSuggestionsFilterDirectoriesForCD() {
        let query = RemotePathQuery.parse(commandLine: "cd /opt/wz/cl", workingDirectory: "/root")
        XCTAssertEqual(query?.parentDirectory, "/opt/wz")
        XCTAssertEqual(query?.namePrefix, "cl")
        XCTAssertEqual(query?.tokenDirectoryPrefix, "/opt/wz/")

        let entries = [
            RemotePathEntry(name: "clover-4.1.1-bin", isDirectory: true),
            RemotePathEntry(name: "clover.tar.gz", isDirectory: false),
            RemotePathEntry(name: "base-data-jt-1.0.5", isDirectory: true),
        ]
        let items = RemotePathCompletionBuilder.buildSuggestions(for: query!, entries: entries)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].command, "cd /opt/wz/clover-4.1.1-bin/")
        XCTAssertEqual(items[0].kind, .directory)
    }

    func testRemotePathQueryHandlesRelativeAndTrailingSlashPaths() {
        let q1 = RemotePathQuery.parse(commandLine: "ls ./logs/", workingDirectory: "/var/app")
        XCTAssertEqual(q1?.parentDirectory, "/var/app/logs")
        XCTAssertEqual(q1?.namePrefix, "")
        let q2 = RemotePathQuery.parse(commandLine: "cat /etc/ng", workingDirectory: "/")
        XCTAssertEqual(q2?.parentDirectory, "/etc")
        let entries = [
            RemotePathEntry(name: "nginx", isDirectory: true),
            RemotePathEntry(name: "ngspice.conf", isDirectory: false),
        ]
        let items = RemotePathCompletionBuilder.buildSuggestions(for: q2!, entries: entries)
        XCTAssertEqual(items.map(\.command), ["cat /etc/nginx/", "cat /etc/ngspice.conf"])
        XCTAssertEqual(items.map(\.kind), [.directory, .file])
    }

    // MARK: - #13 Theme-Aware ANSI Syntax Highlighter

    func testSyntaxHighlighterAppliesDraculaColorsAndBypassesAltScreen() {
        let hl = TerminalSyntaxHighlighter()
        let line = "2026-12-30 12:00:00 ERROR Failed to open /var/log/app.log from 192.0.2.10:8080\n"
        let styled = hl.process(line, palette: .dracula)
        XCTAssertTrue(styled.contains("\u{1B}[1;38;2;255;85;85mERROR\u{1B}[0m"))
        XCTAssertTrue(styled.contains("\u{1B}[38;2;241;250;140m/var/log/app.log\u{1B}[0m"))
        XCTAssertTrue(styled.contains("\u{1B}[38;2;255;121;198m192.0.2.10:8080\u{1B}[0m"))
        XCTAssertTrue(styled.contains("\u{1B}[38;2;189;147;249m2026-12-30 12:00:00\u{1B}[0m"))

        // Enter alt-screen (vim / htop) and verify lines pass through untouched.
        _ = hl.process("\u{1B}[?1049h", palette: .dracula)
        XCTAssertEqual(hl.process("ERROR inside vim\n", palette: .dracula), "ERROR inside vim\n")
        _ = hl.process("\u{1B}[?1049l", palette: .dracula)
        XCTAssertTrue(hl.process("ERROR after vim\n", palette: .dracula).contains("255;85;85mERROR"))
    }

    func testSyntaxHighlighterPreservesExistingANSIAndIncompletePrompts() {
        let hl = TerminalSyntaxHighlighter()
        let preColored = "\u{1B}[32mERROR already styled\u{1B}[0m\n"
        XCTAssertEqual(hl.process(preColored, palette: .dracula), preColored)
        // Incomplete prompt without newline must pass through unaltered (zero lag).
        let prompt = "root@host ERROR $ "
        XCTAssertEqual(hl.process(prompt, palette: .dracula), prompt)
        // Custom keyword rule applies cleanly.
        let custom = [TerminalSyntaxCustomRule(keyword: "OOMKill", hexColor: "#ff00aa")]
        let out = hl.process("kernel event OOMKill\n", palette: .dracula, customRules: custom)
        XCTAssertTrue(out.contains("\u{1B}[1;38;2;255;0;170mOOMKill\u{1B}[0m"))
    }

    func testSyntaxHighlighterHandlesCompoundAndNonColorSGRWithoutSticking() {
        let hl = TerminalSyntaxHighlighter()
        let sequences = [
            "\u{1B}[01;32mprompt\u{1B}[0;39m\n",
            "\u{1B}[31mpart\u{1B}[39;49m\n",
            "\u{1B}[1mbold header\n",
            "\u{1B}[22mnormal\n",
            "\u{1B}[24mnot underlined\n",
            "\u{1B}[27mnot reversed\n",
        ]
        for seq in sequences {
            _ = hl.process(seq, palette: .defaultDark)
            let debugLine = "2026-12-30 13:47:25.004 [composite-task-vul: N/A] [DEBUG] c.w.c.t.d.E.selectList - ==> Parameters: 20220621_vul(String)\n"
            let debugOut = hl.process(debugLine, palette: .defaultDark)
            XCTAssertTrue(debugOut.contains("\u{1B}[38;2;165;105;189m2026-12-30 13:47:25.004\u{1B}[0m"), "Timestamp not highlighted after \(seq.debugDescription)")
            XCTAssertTrue(debugOut.contains("\u{1B}[38;2;133;146;158mDEBUG\u{1B}[0m"), "DEBUG not highlighted after \(seq.debugDescription)")

            let infoLine = "2026-12-30 13:47:25.005 [composite-task-vul: N/A] [INFO] com.wz.cm.task.utils.VulToolTime - 是否为空:false,数量:1\n"
            let infoOut = hl.process(infoLine, palette: .defaultDark)
            XCTAssertTrue(infoOut.contains("\u{1B}[38;2;93;173;226mINFO\u{1B}[0m"), "INFO not highlighted after \(seq.debugDescription)")
        }
    }

    func testSyntaxHighlighterExtendedColorSubparamsDoNotTriggerFalseReset() {
        let hl = TerminalSyntaxHighlighter()
        // RGB values 0, 39, 49 must NOT be misinterpreted as SGR reset / default fg / default bg.
        _ = hl.process("\u{1B}[38;2;0;39;49mcolored start\n", palette: .dracula)
        XCTAssertEqual(hl.process("ERROR still colored\n", palette: .dracula), "ERROR still colored\n")
        _ = hl.process("\u{1B}[39m\n", palette: .dracula)
        XCTAssertTrue(hl.process("ERROR after fg reset\n", palette: .dracula).contains("\u{1B}[1;38;2;255;85;85mERROR\u{1B}[0m"))

        // Same check for background truecolor and 256-color index 0.
        _ = hl.process("\u{1B}[48;2;49;0;39mbg block\n", palette: .dracula)
        XCTAssertEqual(hl.process("INFO inside bg\n", palette: .dracula), "INFO inside bg\n")
        _ = hl.process("\u{1B}[49m\n", palette: .dracula)
        XCTAssertTrue(hl.process("INFO after bg reset\n", palette: .dracula).contains("\u{1B}[38;2;139;233;253mINFO\u{1B}[0m"))

        _ = hl.process("\u{1B}[38;5;0mindexed 0\n", palette: .dracula)
        XCTAssertEqual(hl.process("WARN inside 256\n", palette: .dracula), "WARN inside 256\n")
        _ = hl.process("\u{1B}[0m\n", palette: .dracula)
        XCTAssertTrue(hl.process("WARN after reset\n", palette: .dracula).contains("\u{1B}[1;38;2;255;184;108mWARN\u{1B}[0m"))
    }

    func testSyntaxHighlighterAllowsNonColorCSISequencesOnLine() {
        let hl = TerminalSyntaxHighlighter()
        let line = "\u{1B}[?2004l\u{1B}[0m2026-12-30 13:47:25.005 [INFO] service ready\u{1B}[K\n"
        let out = hl.process(line, palette: .dracula)
        XCTAssertTrue(out.contains("\u{1B}[38;2;189;147;249m2026-12-30 13:47:25.005\u{1B}[0m"))
        XCTAssertTrue(out.contains("\u{1B}[38;2;139;233;253mINFO\u{1B}[0m"))
        XCTAssertTrue(out.hasPrefix("\u{1B}[?2004l\u{1B}[0m"))
        XCTAssertTrue(out.hasSuffix("\u{1B}[K\n"))
    }

    func testSyntaxHighlighterBuffersSplitLogLineWithoutStallingPrompts() {
        let hl = TerminalSyntaxHighlighter()
        // Interactive prompts flush immediately without waiting for newline.
        XCTAssertEqual(hl.process("user@host:~$ ", palette: .dracula), "user@host:~$ ")
        XCTAssertEqual(hl.process("root@prod:/var# ", palette: .dracula), "root@prod:/var# ")
        XCTAssertEqual(hl.process("Enter password: ", palette: .dracula), "Enter password: ")

        // Split log line across two SSH chunks gets buffered and highlighted as a whole line.
        let part1 = "2026-12-30 13:47:25.004 [composite-task-vul: N/A] [DEBUG] c.w.c.t.d.E.selectList"
        let part2 = " - ==> Parameters: 20220621_vul(String)\n"
        XCTAssertEqual(hl.process(part1, palette: .defaultDark), "")
        let combined = hl.process(part2, palette: .defaultDark)
        XCTAssertTrue(combined.contains("\u{1B}[38;2;165;105;189m2026-12-30 13:47:25.004\u{1B}[0m"))
        XCTAssertTrue(combined.contains("\u{1B}[38;2;133;146;158mDEBUG\u{1B}[0m"))
        XCTAssertTrue(combined.hasSuffix(" - ==> Parameters: 20220621_vul(String)\n"))
    }

    // MARK: - #15 Zmodem Protocol Engine (CRC + rz/sz round-trips)

    func testZmodemStandardHexHeadersMatchLrzsz() {
        let zrqinit = String(decoding: ZmodemCodec.encodeHexHeader(.zrqinit), as: UTF8.self)
        XCTAssertTrue(zrqinit.hasPrefix("**\u{18}B00000000000000"))

        let zrinit = String(decoding: ZmodemCodec.encodeHexHeader(.zrinit, data: (0, 0, 0, 0x23)), as: UTF8.self)
        XCTAssertTrue(zrinit.hasPrefix("**\u{18}B0100000023be50"))
    }

    func testZmodemDownloadRoundTripWithEscapedBinaryBytes() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("zmodem-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let targetURL = tmpDir.appendingPathComponent("payload.bin")
        let payload: [UInt8] = [0x00, 0x18, 0x11, 0x13, 0x10, 0x40, 0x0D, 0x80, 0x91, 0xFF] + Array("hello-zmodem".utf8)

        let engine = ZmodemEngine()
        var outbound = Data()
        var finalState: ZmodemTransferState?
        engine.sendRawData = { outbound.append($0) }
        engine.onStateChange = { finalState = $0 }
        engine.onRequestDownloadURL = { name, size, completion in
            XCTAssertEqual(name, "payload.bin")
            XCTAssertEqual(size, Int64(payload.count))
            completion(targetURL)
        }

        // Split ZRQINIT across two reads to test sliding-window detection.
        let zrq = Array(ZmodemCodec.encodeHexHeader(.zrqinit))
        XCTAssertFalse(engine.handleIncomingData(Data(zrq[0 ..< 6])))
        XCTAssertTrue(engine.handleIncomingData(Data(zrq[6...])))
        XCTAssertTrue(String(decoding: outbound, as: UTF8.self).contains("B0100000023be50"))

        // Send ZFILE + metadata + ZDATA + ZEOF + ZFIN.
        let meta = "payload.bin\0\(payload.count) 0 100644\0"
        let zfile = ZmodemCodec.encodeBin32Header(.zfile)
            + ZmodemCodec.encodeSubpacket(Array(meta.utf8), frameEnd: ZmodemCodec.zcrcw, useCRC32: true)
        XCTAssertTrue(engine.handleIncomingData(zfile))

        let zdata = ZmodemCodec.encodeBin32Header(.zdata, data: ZmodemCodec.positionBytes(0))
            + ZmodemCodec.encodeSubpacket(payload, frameEnd: ZmodemCodec.zcrce, useCRC32: true)
            + ZmodemCodec.encodeBin32Header(.zeof, data: ZmodemCodec.positionBytes(UInt32(payload.count)))
        XCTAssertTrue(engine.handleIncomingData(zdata))
        XCTAssertTrue(engine.handleIncomingData(ZmodemCodec.encodeHexHeader(.zfin)))
        XCTAssertTrue(engine.handleIncomingData(Data(ZmodemCodec.overAndOut)))

        let saved = try Data(contentsOf: targetURL)
        XCTAssertEqual(Array(saved), payload)
        XCTAssertEqual(finalState?.status, .completed)
        XCTAssertFalse(engine.isActive)
    }

    func testZmodemUploadTriggersFilePickerAndSendsZFileDataEOF() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("zmodem-ul-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sourceURL = tmpDir.appendingPathComponent("upload.txt")
        let content = Data("tamio zmodem upload payload\n".utf8)
        try content.write(to: sourceURL)

        let engine = ZmodemEngine()
        var outbound = Data()
        var states: [ZmodemTransferState] = []
        engine.sendRawData = { outbound.append($0) }
        engine.onStateChange = { if let s = $0 { states.append(s) } }
        engine.onRequestUploadFiles = { completion in
            completion([sourceURL])
        }

        // Remote rz sends ZRINIT (**\x18B0100000023be50).
        let zrinit = ZmodemCodec.encodeHexHeader(.zrinit, data: (0, 0, 0, 0x23))
        XCTAssertTrue(engine.handleIncomingData(zrinit))
        // Expect ZFILE header + filename metadata sent.
        XCTAssertTrue(outbound.range(of: Data("upload.txt".utf8)) != nil)

        outbound.removeAll()
        // Remote responds ZRPOS(0).
        XCTAssertTrue(engine.handleIncomingData(ZmodemCodec.encodeHexHeader(.zrpos, data: (0, 0, 0, 0))))
        XCTAssertTrue(outbound.range(of: Data("tamio zmodem".utf8)) != nil)

        // Remote acknowledges with ZRINIT after EOF -> engine sends ZFIN.
        outbound.removeAll()
        XCTAssertTrue(engine.handleIncomingData(zrinit))
        XCTAssertTrue(String(decoding: outbound, as: UTF8.self).contains("B08"))

        // Remote replies ZFIN -> engine replies OO and returns to idle.
        outbound.removeAll()
        XCTAssertTrue(engine.handleIncomingData(ZmodemCodec.encodeHexHeader(.zfin)))
        XCTAssertEqual(Array(outbound), ZmodemCodec.overAndOut)
        XCTAssertEqual(states.last?.status, .completed)
        XCTAssertFalse(engine.isActive)
    }
}
