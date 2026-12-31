//
//  TerminalSyntaxHighlighter.swift
//  TamioModule
//
//  Theme-aware ANSI output syntax highlighter for SSH terminals (#13 Option A).
//  - Off by default and toggleable globally or per session.
//  - Bypasses alt-screen / TUI apps (vim, htop, less, tmux).
//  - Preserves existing ANSI SGR color sequences untouched.
//  - Colors only complete newline-terminated lines so interactive prompts stay lag-free.
//

import Foundation

public struct TerminalSyntaxCustomRule: Codable, Equatable, Sendable, Identifiable {
    public var id: String { keyword }
    public var keyword: String
    public var hexColor: String

    public init(keyword: String, hexColor: String) {
        self.keyword = keyword
        self.hexColor = hexColor
    }
}

public enum TerminalSyntaxHighlightSettings {
    public static let enabledKey = "sb.moe.tamio.terminal.syntaxHighlightEnabled"
    public static let customRulesKey = "sb.moe.tamio.terminal.syntaxHighlightCustomRules"

    public static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    public static var customRules: [TerminalSyntaxCustomRule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: customRulesKey),
                  let decoded = try? JSONDecoder().decode([TerminalSyntaxCustomRule].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            let clean = newValue.filter { !$0.keyword.trimmingCharacters(in: .whitespaces).isEmpty }
            if let data = try? JSONEncoder().encode(clean) {
                UserDefaults.standard.set(data, forKey: customRulesKey)
            }
        }
    }
}

public struct TerminalSyntaxPalette: Sendable, Equatable {
    public let error: String
    public let warning: String
    public let success: String
    public let info: String
    public let debug: String
    public let timestamp: String
    public let address: String
    public let path: String
    public let pid: String
    public let number: String

    public static let dracula = TerminalSyntaxPalette(
        error: "#ff5555",
        warning: "#ffb86c",
        success: "#50fa7b",
        info: "#8be9fd",
        debug: "#6272a4",
        timestamp: "#bd93f9",
        address: "#ff79c6",
        path: "#f1fa8c",
        pid: "#bd93f9",
        number: "#bd93f9"
    )

    public static let tokyoNight = TerminalSyntaxPalette(
        error: "#f7768e",
        warning: "#e0af68",
        success: "#9ece6a",
        info: "#7dcfff",
        debug: "#565f89",
        timestamp: "#bb9af7",
        address: "#ff9e64",
        path: "#7aa2f7",
        pid: "#bb9af7",
        number: "#ff9e64"
    )

    public static let catppuccinMocha = TerminalSyntaxPalette(
        error: "#f38ba8",
        warning: "#fab387",
        success: "#a6e3a1",
        info: "#89dceb",
        debug: "#6c7086",
        timestamp: "#cba6f7",
        address: "#f5c2e7",
        path: "#f9e2af",
        pid: "#cba6f7",
        number: "#fab387"
    )

    public static let nord = TerminalSyntaxPalette(
        error: "#bf616a",
        warning: "#ebcb8b",
        success: "#a3be8c",
        info: "#88c0d0",
        debug: "#616e88",
        timestamp: "#b48ead",
        address: "#d08770",
        path: "#81a1c1",
        pid: "#b48ead",
        number: "#b48ead"
    )

    public static let defaultDark = TerminalSyntaxPalette(
        error: "#ff6b6b",
        warning: "#ffd166",
        success: "#58d68d",
        info: "#5dade2",
        debug: "#85929e",
        timestamp: "#a569bd",
        address: "#f1948a",
        path: "#f7dc6f",
        pid: "#bb8fce",
        number: "#f0b27a"
    )

    public static let defaultLight = TerminalSyntaxPalette(
        error: "#c0392b",
        warning: "#b7791f",
        success: "#1e8449",
        info: "#1b4f72",
        debug: "#6c757d",
        timestamp: "#6c3483",
        address: "#ad1457",
        path: "#0b5345",
        pid: "#5b2c6f",
        number: "#9c4221"
    )

    public static func resolve(themeName: String?, isDark: Bool) -> TerminalSyntaxPalette {
        let lower = (themeName ?? "").lowercased()
        if lower.contains("dracula") { return .dracula }
        if lower.contains("tokyo") { return .tokyoNight }
        if lower.contains("catppuccin") && isDark { return .catppuccinMocha }
        if lower.contains("nord") { return .nord }
        return isDark ? .defaultDark : .defaultLight
    }

    static func ansiPrefix(hex: String, bold: Bool = false) -> String? {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt32(clean, radix: 16) else { return nil }
        let r = (val >> 16) & 0xFF
        let g = (val >> 8) & 0xFF
        let b = val & 0xFF
        return bold ? "\u{1B}[1;38;2;\(r);\(g);\(b)m" : "\u{1B}[38;2;\(r);\(g);\(b)m"
    }
}

public final class TerminalSyntaxHighlighter: @unchecked Sendable {
    private let lock = NSLock()
    private var inAltScreen = false
    private var hasActiveForeground = false
    private var hasActiveBackground = false
    private var pendingLine = ""
    private var isBufferingLine = false
    private static let maxPendingLineLength = 8192

    private var hasActiveColor: Bool {
        hasActiveForeground || hasActiveBackground
    }

    private struct CompiledRule: Sendable {
        let regex: NSRegularExpression
        let hex: String
        let bold: Bool
    }

    private let baseRegexes: [(NSRegularExpression, KeyPath<TerminalSyntaxPalette, String>, Bool)]
    private let incompleteLogStartRegex: NSRegularExpression?
    private let logLevelHintRegex: NSRegularExpression?

    public init() {
        let specs: [(String, KeyPath<TerminalSyntaxPalette, String>, Bool)] = [
            (#"\b(?:FATAL|CRITICAL|PANIC|ERROR|ERR|FAILED|FAILURE|Exception|Traceback|Caused by:)\b"#, \.error, true),
            (#"\b(?:WARN|WARNING|DEPRECATED|TIMEOUT|RETRY)\b"#, \.warning, true),
            (#"\b(?:SUCCESS|SUCCEEDED|PASSED|HEALTHY|CONNECTED|ACTIVE|RUNNING)\b"#, \.success, false),
            (#"\b(?:INFO|NOTICE)\b"#, \.info, false),
            (#"\b(?:DEBUG|TRACE)\b"#, \.debug, false),
            (#"\b\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?\b|\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\b"#, \.timestamp, false),
            (#"https?://[^\s"'<>]+|\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b"#, \.address, false),
            (#"(?<![\w:])/(?:[A-Za-z0-9._-]+/)+[A-Za-z0-9._-]*"#, \.path, false),
            (#"\b(?:pid|PID)[=:]\s*\d+\b|\[\d{2,7}\]"#, \.pid, false),
        ]
        baseRegexes = specs.compactMap { pattern, kp, bold in
            guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (re, kp, bold)
        }
        incompleteLogStartRegex = try? NSRegularExpression(
            pattern: #"^\s*(?:\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2}\s+\d{2}:\d{2})"#
        )
        logLevelHintRegex = try? NSRegularExpression(
            pattern: #"\b(?:FATAL|CRITICAL|PANIC|ERROR|ERR|WARN|WARNING|INFO|NOTICE|DEBUG|TRACE|SUCCESS)\b"#
        )
    }

    public func reset() {
        lock.lock()
        inAltScreen = false
        hasActiveForeground = false
        hasActiveBackground = false
        pendingLine = ""
        isBufferingLine = false
        lock.unlock()
    }

    /// Processes a chunk of terminal output and injects ANSI colors only into
    /// complete plain lines outside alt-screen / TUI modes.
    public func process(
        _ input: String,
        palette: TerminalSyntaxPalette,
        customRules: [TerminalSyntaxCustomRule] = []
    ) -> String {
        guard !input.isEmpty else { return input }
        lock.lock()
        defer { lock.unlock() }

        let wasBuffering = isBufferingLine
        let combined = pendingLine + input
        pendingLine = ""
        isBufferingLine = false

        var out = String()
        out.reserveCapacity(combined.count + 32)

        var cursor = combined.startIndex
        while cursor < combined.endIndex {
            if let nl = combined[cursor...].firstIndex(of: "\n") {
                let line = String(combined[cursor ... nl])
                cursor = combined.index(after: nl)
                out.append(processSegment(line, palette: palette, customRules: customRules))
            } else {
                let tail = String(combined[cursor...])
                if shouldBufferIncompleteLine(tail, wasBuffering: wasBuffering) {
                    pendingLine = tail
                    isBufferingLine = true
                } else {
                    // Flush trailing incomplete segment immediately (zero interactive prompt lag).
                    updateModeState(for: tail)
                    out.append(tail)
                }
                break
            }
        }
        return out
    }

    private func processSegment(
        _ line: String,
        palette: TerminalSyntaxPalette,
        customRules: [TerminalSyntaxCustomRule]
    ) -> String {
        // Track alt-screen transitions and active SGR color state even if the line contains mixed sequences.
        let wasAlt = inAltScreen
        let wasColored = hasActiveColor
        let lineHasColor = containsColorSGR(line)
        updateModeState(for: line)

        // Never alter TUI / alt-screen content or lines already carrying active SGR colors.
        // Non-color CSI sequences (e.g. \x1b[K, \x1b[0m, \x1b[?2004l) do not suppress highlighting.
        if wasAlt || inAltScreen || wasColored || lineHasColor {
            return line
        }

        // Preserve trailing CR/LF untouched.
        var body = line
        var ending = ""
        if body.hasSuffix("\r\n") {
            ending = "\r\n"
            body.removeLast(2)
        } else if body.hasSuffix("\n") {
            ending = "\n"
            body.removeLast()
        }
        guard !body.isEmpty else { return line }

        // Split into literal text runs and non-color CSI escape runs so regex word boundaries
        // work cleanly immediately after sequences like \x1b[0m and escapes are never altered.
        var result = String()
        result.reserveCapacity(body.count + 48)
        var anyHighlighted = false

        let segments = splitCSISegments(body)
        for segment in segments {
            if segment.isEscape {
                result.append(segment.text)
            } else if let styled = highlightPlainText(segment.text, palette: palette, customRules: customRules) {
                anyHighlighted = true
                result.append(styled)
            } else {
                result.append(segment.text)
            }
        }
        guard anyHighlighted else { return line }
        result.append(ending)
        return result
    }

    private func splitCSISegments(_ text: String) -> [(isEscape: Bool, text: String)] {
        guard text.contains("\u{1B}[") else {
            return [(false, text)]
        }
        let bytes = Array(text.utf8)
        var segments: [(Bool, String)] = []
        var plainStart = 0
        var i = 0
        while i + 1 < bytes.count {
            if bytes[i] == 0x1B && bytes[i + 1] == 0x5B { // ESC [
                if i > plainStart {
                    segments.append((false, String(decoding: bytes[plainStart ..< i], as: UTF8.self)))
                }
                var j = i + 2
                while j < bytes.count && !(0x40 ... 0x7E).contains(bytes[j]) {
                    j += 1
                }
                let end = min(j + 1, bytes.count)
                segments.append((true, String(decoding: bytes[i ..< end], as: UTF8.self)))
                i = end
                plainStart = end
            } else {
                i += 1
            }
        }
        if plainStart < bytes.count {
            segments.append((false, String(decoding: bytes[plainStart...], as: UTF8.self)))
        }
        return segments
    }

    private func highlightPlainText(
        _ body: String,
        palette: TerminalSyntaxPalette,
        customRules: [TerminalSyntaxCustomRule]
    ) -> String? {
        guard !body.isEmpty else { return nil }

        // Collect non-overlapping matches in priority order.
        let nsBody = body as NSString
        let fullRange = NSRange(location: 0, length: nsBody.length)
        var spans: [(range: NSRange, prefix: String)] = []

        func claim(_ range: NSRange, hex: String, bold: Bool) {
            guard range.length > 0, let prefix = TerminalSyntaxPalette.ansiPrefix(hex: hex, bold: bold) else { return }
            let end = range.location + range.length
            for existing in spans {
                let eEnd = existing.range.location + existing.range.length
                if range.location < eEnd && end > existing.range.location {
                    return
                }
            }
            spans.append((range, prefix))
        }

        for rule in customRules {
            let kw = rule.keyword.trimmingCharacters(in: .whitespaces)
            guard !kw.isEmpty else { continue }
            var searchStart = 0
            while searchStart < nsBody.length {
                let found = nsBody.range(of: kw, options: [.caseInsensitive], range: NSRange(location: searchStart, length: nsBody.length - searchStart))
                guard found.location != NSNotFound else { break }
                claim(found, hex: rule.hexColor, bold: true)
                searchStart = found.location + found.length
            }
        }

        for (re, kp, bold) in baseRegexes {
            let hex = palette[keyPath: kp]
            re.enumerateMatches(in: body, range: fullRange) { match, _, _ in
                if let range = match?.range {
                    claim(range, hex: hex, bold: bold)
                }
            }
        }

        guard !spans.isEmpty else { return nil }
        spans.sort { $0.range.location < $1.range.location }

        var result = String()
        result.reserveCapacity(body.count + spans.count * 24)
        var utf16Pos = 0
        for span in spans {
            if span.range.location > utf16Pos {
                result.append(nsBody.substring(with: NSRange(location: utf16Pos, length: span.range.location - utf16Pos)))
            }
            result.append(span.prefix)
            result.append(nsBody.substring(with: span.range))
            result.append("\u{1B}[0m")
            utf16Pos = span.range.location + span.range.length
        }
        if utf16Pos < nsBody.length {
            result.append(nsBody.substring(from: utf16Pos))
        }
        return result
    }

    private func shouldBufferIncompleteLine(_ tail: String, wasBuffering: Bool) -> Bool {
        if tail.isEmpty || inAltScreen || hasActiveColor { return false }
        if tail.utf8.count > Self.maxPendingLineLength { return false }
        if tail.contains("\u{1B}[?1049h") || tail.contains("\u{1B}[?47h") || tail.contains("\u{1B}[?1047h") {
            return false
        }
        if containsColorSGR(tail) { return false }
        if looksLikePrompt(tail) { return false }
        if wasBuffering { return true }

        let nsRange = NSRange(location: 0, length: (tail as NSString).length)
        if let re = incompleteLogStartRegex, re.firstMatch(in: tail, range: nsRange) != nil {
            return true
        }
        if let re = logLevelHintRegex, re.firstMatch(in: tail, range: nsRange) != nil {
            return true
        }
        return false
    }

    private func looksLikePrompt(_ tail: String) -> Bool {
        let suffixes = ["$ ", "# ", "% ", "> ", ": "]
        if suffixes.contains(where: { tail.hasSuffix($0) }) { return true }
        if tail.utf8.count <= 128 {
            let trimmed = tail.trimmingCharacters(in: .whitespaces)
            if let last = trimmed.last, ["$", "#", "%", ">", ":"].contains(last) {
                return true
            }
        }
        return false
    }

    private func containsColorSGR(_ text: String) -> Bool {
        guard text.contains("\u{1B}[") else { return false }
        var fg = hasActiveForeground
        var bg = hasActiveBackground
        var sawColor = false
        forEachSGR(in: text) { params in
            if applySGR(params: params, fg: &fg, bg: &bg) {
                sawColor = true
            }
        }
        return sawColor
    }

    private func updateModeState(for text: String) {
        guard text.contains("\u{1B}[") else { return }
        // Alternate screen enter/exit sequences.
        if text.contains("\u{1B}[?1049h") || text.contains("\u{1B}[?47h") || text.contains("\u{1B}[?1047h") {
            inAltScreen = true
        }
        if text.contains("\u{1B}[?1049l") || text.contains("\u{1B}[?47l") || text.contains("\u{1B}[?1047l") {
            inAltScreen = false
            hasActiveForeground = false
            hasActiveBackground = false
        }

        // Update active foreground/background SGR color state so multi-line colored blocks stay intact
        // without getting stuck on compound resets (0;39, 39;49) or non-color attributes (1, 22, 24, 27).
        forEachSGR(in: text) { params in
            _ = applySGR(params: params, fg: &hasActiveForeground, bg: &hasActiveBackground)
        }
    }

    private func forEachSGR(in text: String, body: (String) -> Void) {
        let bytes = Array(text.utf8)
        var i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0x1B && bytes[i + 1] == 0x5B { // ESC [
                var j = i + 2
                var params = ""
                while j < bytes.count && !(0x40 ... 0x7E).contains(bytes[j]) {
                    params.append(Character(UnicodeScalar(bytes[j])))
                    j += 1
                }
                if j < bytes.count && bytes[j] == 0x6D { // 'm'
                    body(params)
                }
                i = j + 1
            } else {
                i += 1
            }
        }
    }

    /// Applies one CSI ...m parameter string to fg/bg state.
    /// Returns true if the sequence set any foreground or background color.
    @discardableResult
    private func applySGR(params: String, fg: inout Bool, bg: inout Bool) -> Bool {
        if params.isEmpty {
            fg = false
            bg = false
            return false
        }
        var setColor = false
        let tokens = params.split(separator: ";", omittingEmptySubsequences: false)
        var idx = 0
        while idx < tokens.count {
            let token = tokens[idx]
            let hasColonSubparams = token.contains(":")
            let codeText = hasColonSubparams ? token.prefix(while: { $0 != ":" }) : token
            let code = codeText.isEmpty ? 0 : (Int(codeText) ?? -1)

            switch code {
            case 0:
                fg = false
                bg = false
            case 30 ... 37, 90 ... 97:
                fg = true
                setColor = true
            case 39:
                fg = false
            case 40 ... 47, 100 ... 107:
                bg = true
                setColor = true
            case 49:
                bg = false
            case 38:
                fg = true
                setColor = true
                if !hasColonSubparams, idx + 1 < tokens.count {
                    let mode = Int(tokens[idx + 1])
                    if mode == 5 {
                        idx += 3
                        continue
                    } else if mode == 2 {
                        idx += 5
                        continue
                    }
                }
            case 48:
                bg = true
                setColor = true
                if !hasColonSubparams, idx + 1 < tokens.count {
                    let mode = Int(tokens[idx + 1])
                    if mode == 5 {
                        idx += 3
                        continue
                    } else if mode == 2 {
                        idx += 5
                        continue
                    }
                }
            default:
                // Non-color attributes (bold 1, dim 2, underline 4, reverse 7, resets 22/24/27, etc.)
                break
            }
            idx += 1
        }
        return setColor
    }
}
