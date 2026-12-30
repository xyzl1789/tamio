//
//  CommandHistoryStore.swift
//  TamioModule
//
//  Per-server persistent command history and smart suggestion ranking
//  (prefix + subsequence fuzzy match weighted by recency and frequency).
//

import Foundation

public struct CommandHistoryEntry: Codable, Equatable, Sendable {
    public var command: String
    public var count: Int
    public var lastUsed: Date

    public init(command: String, count: Int = 1, lastUsed: Date = .init()) {
        self.command = command
        self.count = count
        self.lastUsed = lastUsed
    }
}

public struct CommandSuggestionMatch: Equatable, Sendable {
    public enum Kind: String, Sendable, Equatable {
        case history
        case directory
        case file
    }

    public let command: String
    public let count: Int
    public let lastUsed: Date
    public let isPrefix: Bool
    public let matchedIndices: [Int]
    public let kind: Kind

    public init(
        command: String,
        count: Int,
        lastUsed: Date = .distantPast,
        isPrefix: Bool,
        matchedIndices: [Int],
        kind: Kind = .history
    ) {
        self.command = command
        self.count = count
        self.lastUsed = lastUsed
        self.isPrefix = isPrefix
        self.matchedIndices = matchedIndices
        self.kind = kind
    }
}

/// Thread-safe per-server command history persisted as JSON inside Application Support.
public final class CommandHistoryStore: @unchecked Sendable {
    public static let shared = CommandHistoryStore()
    public static let enabledKey = "sb.moe.tamio.commandSuggestions"
    public static let maxEntriesPerServer = 500
    public static let maxCommandLength = 512

    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    private struct CachedEntry {
        var entry: CommandHistoryEntry
        var lowered: String
        var loweredUTF8: [UInt8]
        var isASCII: Bool

        init(_ entry: CommandHistoryEntry) {
            self.entry = entry
            let lower = entry.command.lowercased()
            lowered = lower
            loweredUTF8 = Array(lower.utf8)
            isASCII = loweredUTF8.allSatisfy { $0 < 0x80 }
        }
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private var entriesByScope: [String: [CommandHistoryEntry]] = [:]
    private var cacheByScope: [String: [CachedEntry]] = [:]
    private var saveWorkItem: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "sb.moe.tamio.commandHistory", qos: .utility)

    public init(fileURL: URL? = CommandHistoryStore.defaultFileURL()) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: [CommandHistoryEntry]].self, from: data)
        {
            entriesByScope = decoded
            for (scope, list) in decoded {
                cacheByScope[scope] = list.map(CachedEntry.init)
            }
        }
    }

    public static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("Tamio", isDirectory: true)
            .appendingPathComponent("command-history.json", isDirectory: false)
    }

    /// Records a command executed on `scope` (ignoring leading-space secrets,
    /// empty lines, control characters, and overly long pastes).
    public func record(_ rawCommand: String, for scope: String, now: Date = .init()) {
        guard !scope.isEmpty else { return }
        guard !rawCommand.hasPrefix(" "), !rawCommand.hasPrefix("\t") else { return }
        let command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard command.count >= 2, command.count <= Self.maxCommandLength else { return }
        guard !command.contains(where: { $0.isNewline }) else { return }
        guard !Self.looksSensitive(command) else { return }

        lock.lock()
        var list = entriesByScope[scope] ?? []
        var cached = cacheByScope[scope] ?? []
        if let idx = list.firstIndex(where: { $0.command == command }) {
            list[idx].count += 1
            list[idx].lastUsed = now
            if idx < cached.count {
                cached[idx].entry = list[idx]
            } else {
                cached = list.map(CachedEntry.init)
            }
        } else {
            let entry = CommandHistoryEntry(command: command, count: 1, lastUsed: now)
            list.append(entry)
            cached.append(CachedEntry(entry))
        }
        if list.count > Self.maxEntriesPerServer {
            list.sort { Self.recencyFrequencyScore($0, now: now) > Self.recencyFrequencyScore($1, now: now) }
            list = Array(list.prefix(Self.maxEntriesPerServer))
            cached = list.map(CachedEntry.init)
        }
        entriesByScope[scope] = list
        cacheByScope[scope] = cached
        scheduleSaveLocked()
        lock.unlock()
    }

    public func entries(for scope: String) -> [CommandHistoryEntry] {
        lock.withLock { entriesByScope[scope] ?? [] }
    }

    public func clear(for scope: String) {
        lock.lock()
        entriesByScope.removeValue(forKey: scope)
        cacheByScope.removeValue(forKey: scope)
        scheduleSaveLocked()
        lock.unlock()
    }

    public func flushSync() {
        let snapshot: Data? = lock.withLock {
            saveWorkItem?.cancel()
            saveWorkItem = nil
            return try? JSONEncoder().encode(entriesByScope)
        }
        guard let fileURL, let snapshot else { return }
        Self.write(snapshot, to: fileURL)
    }

    /// Returns ranked prefix and fuzzy matches for `query` within `scope`.
    public func suggestions(
        for query: String,
        in scope: String,
        limit: Int = 8,
        now: Date = .init()
    ) -> [CommandSuggestionMatch] {
        let trimmed = query.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(" "), limit > 0 else { return [] }
        let cachedList: [CachedEntry] = lock.withLock {
            if let existing = cacheByScope[scope] { return existing }
            guard let list = entriesByScope[scope] else { return [] }
            let rebuilt = list.map(CachedEntry.init)
            cacheByScope[scope] = rebuilt
            return rebuilt
        }
        guard !cachedList.isEmpty else { return [] }

        let loweredQuery = trimmed.lowercased()
        let queryUTF8 = Array(loweredQuery.utf8)
        let queryIsASCII = queryUTF8.allSatisfy { $0 < 0x80 }
        let queryChars: [Character] = queryIsASCII ? [] : Array(loweredQuery)

        var matches: [(match: CommandSuggestionMatch, score: Double)] = []
        matches.reserveCapacity(min(cachedList.count, 32))

        for cached in cachedList {
            let entry = cached.entry
            // Skip exact match (already fully typed).
            if entry.command == trimmed { continue }
            let baseScore = Self.recencyFrequencyScore(entry, now: now)

            if queryIsASCII && cached.isASCII {
                if Self.utf8HasPrefix(cached.loweredUTF8, prefix: queryUTF8) {
                    let indices = Array(0 ..< queryUTF8.count)
                    matches.append((
                        CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: true, matchedIndices: indices),
                        1_000.0 + baseScore - Double(cached.loweredUTF8.count) * 0.01
                    ))
                } else if let start = Self.utf8FirstMatchIndex(in: cached.loweredUTF8, needle: queryUTF8) {
                    let indices = Array(start ..< (start + queryUTF8.count))
                    matches.append((
                        CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: false, matchedIndices: indices),
                        500.0 + baseScore - Double(start) * 0.2
                    ))
                } else if let indices = Self.utf8SubsequenceIndices(queryUTF8: queryUTF8, in: cached.loweredUTF8) {
                    let span = (indices.last ?? 0) - (indices.first ?? 0) + 1
                    let density = Double(queryUTF8.count) / Double(max(1, span))
                    matches.append((
                        CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: false, matchedIndices: indices),
                        100.0 + density * 50.0 + baseScore
                    ))
                }
                continue
            }

            let cmdLower = cached.lowered
            let chars = queryChars.isEmpty ? Array(loweredQuery) : queryChars
            if cmdLower.hasPrefix(loweredQuery) {
                let indices = Array(0 ..< chars.count)
                matches.append((
                    CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: true, matchedIndices: indices),
                    1_000.0 + baseScore - Double(entry.command.count) * 0.01
                ))
            } else if let range = cmdLower.range(of: loweredQuery) {
                let startOffset = cmdLower.distance(from: cmdLower.startIndex, to: range.lowerBound)
                let indices = Array(startOffset ..< (startOffset + chars.count))
                matches.append((
                    CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: false, matchedIndices: indices),
                    500.0 + baseScore - Double(startOffset) * 0.2
                ))
            } else if let indices = Self.subsequenceIndices(queryChars: chars, in: cmdLower) {
                let span = (indices.last ?? 0) - (indices.first ?? 0) + 1
                let density = Double(chars.count) / Double(max(1, span))
                matches.append((
                    CommandSuggestionMatch(command: entry.command, count: entry.count, lastUsed: entry.lastUsed, isPrefix: false, matchedIndices: indices),
                    100.0 + density * 50.0 + baseScore
                ))
            }
        }

        matches.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.match.lastUsed > $1.match.lastUsed
        }
        return matches.prefix(limit).map(\.match)
    }

    private static func utf8HasPrefix(_ haystack: [UInt8], prefix: [UInt8]) -> Bool {
        guard haystack.count >= prefix.count else { return false }
        for i in 0 ..< prefix.count where haystack[i] != prefix[i] {
            return false
        }
        return true
    }

    private static func utf8FirstMatchIndex(in haystack: [UInt8], needle: [UInt8]) -> Int? {
        let n = needle.count
        guard n > 0, haystack.count >= n else { return nil }
        let first = needle[0]
        let limit = haystack.count - n
        var i = 0
        while i <= limit {
            if haystack[i] == first {
                var matched = true
                var j = 1
                while j < n {
                    if haystack[i + j] != needle[j] {
                        matched = false
                        break
                    }
                    j += 1
                }
                if matched { return i }
            }
            i += 1
        }
        return nil
    }

    private static func utf8SubsequenceIndices(queryUTF8: [UInt8], in candidate: [UInt8]) -> [Int]? {
        guard !queryUTF8.isEmpty, candidate.count >= queryUTF8.count else { return nil }
        var indices: [Int] = []
        indices.reserveCapacity(queryUTF8.count)
        var qIdx = 0
        var target = queryUTF8[0]
        for cIdx in 0 ..< candidate.count {
            if candidate[cIdx] == target {
                indices.append(cIdx)
                qIdx += 1
                if qIdx == queryUTF8.count { return indices }
                target = queryUTF8[qIdx]
            }
        }
        return nil
    }

    private static func recencyFrequencyScore(_ entry: CommandHistoryEntry, now: Date) -> Double {
        let ageHours = max(0, now.timeIntervalSince(entry.lastUsed) / 3600.0)
        let recency = 40.0 / (1.0 + log2(1.0 + ageHours))
        let frequency = min(40.0, log2(1.0 + Double(max(1, entry.count))) * 12.0)
        return recency + frequency
    }

    private static func subsequenceIndices(queryChars: [Character], in candidate: String) -> [Int]? {
        guard !queryChars.isEmpty else { return nil }
        var indices: [Int] = []
        indices.reserveCapacity(queryChars.count)
        var qIdx = 0
        for (cIdx, ch) in candidate.enumerated() {
            if ch == queryChars[qIdx] {
                indices.append(cIdx)
                qIdx += 1
                if qIdx == queryChars.count { return indices }
            }
        }
        return nil
    }

    /// Avoids storing obvious credential arguments such as inline passwords or tokens.
    private static func looksSensitive(_ command: String) -> Bool {
        let lower = command.lowercased()
        let markers = [
            "sshpass -p",
            "password=",
            "passwd=",
            "token=",
            "secret=",
            "api_key=",
            "authorization: bearer",
        ]
        return markers.contains { lower.contains($0) }
    }

    private func scheduleSaveLocked() {
        guard let fileURL else { return }
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let data = self.lock.withLock { try? JSONEncoder().encode(self.entriesByScope) }
            guard let data else { return }
            Self.write(data, to: fileURL)
        }
        saveWorkItem = item
        saveQueue.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    private static func write(_ data: Data, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Tracks the line currently being typed into an interactive shell so we can
/// drive live history suggestions and record completed commands while ignoring
/// password prompts, escape sequences, and multiline pastes.
public final class CommandInputTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var currentLine = ""
    private var awaitingSecret = false
    private var outputTail = ""
    private var inEscapeSequence = false
    private var lineInvalidated = false

    public init() {}

    public var line: String {
        lock.withLock { lineInvalidated || awaitingSecret ? "" : currentLine }
    }

    public var isLineInvalidated: Bool {
        lock.withLock { lineInvalidated }
    }

    public var isAwaitingSecret: Bool {
        lock.withLock { awaitingSecret }
    }

    /// Extracts the shell command right after the last prompt marker on the
    /// final non-empty visible viewport line (used to recover commands finished
    /// with shell Tab completion or Up/Down history recall).
    public static func extractCommandFromViewport(_ viewport: String) -> String? {
        guard !viewport.isEmpty else { return nil }
        let lines = viewport.components(separatedBy: .newlines)
        guard let lastNonEmpty = lines.reversed()
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        let lower = lastNonEmpty.lowercased()
        if lower.contains("password:") || lower.contains("passphrase") || lower.contains("密码:") || lower.contains("密码：") {
            return nil
        }
        let markers = ["❯ ", "# ", "$ ", "% ", "> "]
        for marker in markers {
            if let range = lastNonEmpty.range(of: marker, options: .backwards) {
                let cmd = lastNonEmpty[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if cmd.count >= 2 { return cmd }
            }
        }
        return nil
    }

    public func observeOutput(_ output: String) {
        guard !output.isEmpty else { return }
        // Only inspect the trailing chunk so large stdout bursts never trigger
        // multi-kilobyte string concatenation and lowercasing on every packet.
        let utf8 = output.utf8
        let recentSlice: String
        if utf8.count > 256 {
            var start = utf8.index(utf8.endIndex, offsetBy: -256)
            while start < utf8.endIndex, (utf8[start] & 0xC0) == 0x80 {
                start = utf8.index(after: start)
            }
            recentSlice = String(decoding: utf8[start...], as: UTF8.self)
        } else {
            recentSlice = output
        }

        lock.lock()
        defer { lock.unlock() }
        let combined = outputTail + recentSlice
        if let lastBreak = combined.unicodeScalars.lastIndex(where: { $0 == "\n" || $0 == "\r" }) {
            awaitingSecret = false
            let after = combined.unicodeScalars.index(after: lastBreak)
            let tail = String(String(combined.unicodeScalars[after...]).suffix(128))
            outputTail = tail.lowercased()
        } else {
            outputTail = String(combined.suffix(128)).lowercased()
        }
        let secretPrompt =
            outputTail.contains("password:") ||
            outputTail.contains("password for") ||
            outputTail.contains("passphrase") ||
            outputTail.contains("verification code") ||
            outputTail.contains("密码:") ||
            outputTail.contains("密码：") ||
            outputTail.contains("口令:") ||
            outputTail.contains("口令：")
        if secretPrompt {
            awaitingSecret = true
            currentLine = ""
        }
    }

    /// Processes user input sent to the shell and returns a completed command
    /// whenever Enter finishes a valid, non-sensitive command line.
    /// When the line was invalidated by Tab/arrow recall, `viewportProvider`
    /// recovers the final command directly from the active prompt row.
    public func observeInput(_ text: String, viewportProvider: (() -> String?)? = nil) -> (currentLine: String, completed: String?) {
        lock.lock()
        var completed: String?
        var recoverFromViewport = false

        for ch in text {
            if inEscapeSequence {
                if ch.isASCII, let v = ch.asciiValue, (0x40 ... 0x7E).contains(v) {
                    inEscapeSequence = false
                }
                continue
            }
            switch ch {
            case "\u{1B}":
                inEscapeSequence = true
                // Arrow/history/cursor navigation invalidates naive line tracking.
                lineInvalidated = true
                currentLine = ""
            case "\r", "\n", "\r\n":
                if !awaitingSecret {
                    if !lineInvalidated, !currentLine.isEmpty {
                        completed = currentLine
                    } else if lineInvalidated {
                        recoverFromViewport = true
                    }
                }
                currentLine = ""
                lineInvalidated = false
                awaitingSecret = false
            case "\u{03}", "\u{04}", "\u{15}": // Ctrl+C, Ctrl+D, Ctrl+U
                currentLine = ""
                lineInvalidated = false
            case "\u{7F}", "\u{08}": // Backspace / Delete
                if !currentLine.isEmpty {
                    currentLine.removeLast()
                }
            case "\u{17}": // Ctrl+W (delete previous word)
                while currentLine.last?.isWhitespace == true { currentLine.removeLast() }
                while let last = currentLine.last, !last.isWhitespace { currentLine.removeLast() }
            case "\t":
                // Shell completion diverges from the local buffer; recover on Enter.
                lineInvalidated = true
            default:
                if let scalar = ch.unicodeScalars.first, scalar.value < 0x20 {
                    // Other control keys reset tracking to avoid stale suggestions.
                    lineInvalidated = true
                    currentLine = ""
                } else if !awaitingSecret && !lineInvalidated {
                    currentLine.append(ch)
                }
            }
        }

        let visible = (lineInvalidated || awaitingSecret) ? "" : currentLine
        lock.unlock()

        if completed == nil, recoverFromViewport, let viewport = viewportProvider?() {
            completed = Self.extractCommandFromViewport(viewport)
        }
        return (visible, completed)
    }

    public func replaceCurrentLine(_ command: String) {
        lock.lock()
        currentLine = command
        lineInvalidated = false
        awaitingSecret = false
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        currentLine = ""
        awaitingSecret = false
        lineInvalidated = false
        inEscapeSequence = false
        lock.unlock()
    }
}
