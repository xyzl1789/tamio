//
//  RemotePathCompleter.swift
//  TamioModule
//
//  Asynchronous remote filesystem path completion for terminal input (#11).
//  Maintains a short-lived per-(machine, directory) cache over a dedicated
//  on-demand SFTP session so typing stays instant and never shares the PTY.
//

import Foundation
import NSRemoteShell

public struct RemotePathEntry: Sendable, Equatable {
    public let name: String
    public let isDirectory: Bool

    public init(name: String, isDirectory: Bool) {
        self.name = name
        self.isDirectory = isDirectory
    }
}

public struct RemotePathQuery: Sendable, Equatable {
    public let commandPrefix: String
    public let token: String
    public let parentDirectory: String
    public let namePrefix: String
    public let tokenStartsWithSlash: Bool
    public let tokenHasTrailingSlash: Bool
    public let tokenDirectoryPrefix: String

    /// Extracts a path-completion query from a typed shell command line when
    /// the active trailing argument refers to a path or follows a path command.
    public static func parse(commandLine: String, workingDirectory: String?) -> RemotePathQuery? {
        guard !commandLine.isEmpty else { return nil }
        // Do not complete while the cursor has just ended a quoted string.
        if commandLine.hasSuffix("\"") || commandLine.hasSuffix("'") { return nil }

        let parts = commandLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let command = String(parts[0]).lowercased()
        let token = String(parts.last ?? "")

        let pathCommands: Set<String> = [
            "cd", "ls", "ll", "la", "cat", "head", "tail", "less", "more",
            "vim", "vi", "nano", "stat", "file", "du", "cp", "mv", "rm",
            "mkdir", "rmdir", "chmod", "chown", "find", "grep", "source", ".",
            "tar", "unzip", "zip", "scp", "rsync", "open", "touch", "ln",
        ]
        let looksLikePath = token.hasPrefix("/") || token.hasPrefix("./") || token.hasPrefix("../") || token.hasPrefix("~/") || token.contains("/")
        guard looksLikePath || (pathCommands.contains(command) && !token.hasPrefix("-")) else {
            return nil
        }

        let commandPrefix = String(commandLine.dropLast(token.count))
        let baseDir = (workingDirectory?.hasPrefix("/") == true) ? workingDirectory! : "/"

        let resolved: String
        if token.hasPrefix("/") {
            resolved = token
        } else if token == "~" || token.hasPrefix("~/") {
            // Leave home expansion as absolute fallback only if workingDirectory is unknown.
            return nil
        } else if token.isEmpty {
            resolved = baseDir.hasSuffix("/") ? baseDir : baseDir + "/"
        } else {
            let joined = (baseDir as NSString).appendingPathComponent(token)
            resolved = token.hasSuffix("/") && !joined.hasSuffix("/") ? joined + "/" : joined
        }

        let trailingSlash = token.hasSuffix("/") || token.isEmpty
        let parentDir: String
        let namePrefix: String
        let tokenDirectoryPrefix: String

        if trailingSlash {
            let clean = resolved == "/" ? "/" : (resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved)
            parentDir = normalizePath(clean)
            namePrefix = ""
            tokenDirectoryPrefix = token
        } else {
            let ns = resolved as NSString
            let dirPart = ns.deletingLastPathComponent
            parentDir = normalizePath(dirPart.isEmpty ? "/" : dirPart)
            namePrefix = ns.lastPathComponent
            if let slashIdx = token.lastIndex(of: "/") {
                tokenDirectoryPrefix = String(token[...slashIdx])
            } else {
                tokenDirectoryPrefix = ""
            }
        }

        return RemotePathQuery(
            commandPrefix: commandPrefix,
            token: token,
            parentDirectory: parentDir,
            namePrefix: namePrefix,
            tokenStartsWithSlash: token.hasPrefix("/"),
            tokenHasTrailingSlash: trailingSlash,
            tokenDirectoryPrefix: tokenDirectoryPrefix
        )
    }

    private static func normalizePath(_ path: String) -> String {
        let std = (path as NSString).standardizingPath
        return std.isEmpty ? "/" : std
    }
}

public enum RemotePathCompletionBuilder {
    /// Builds ready-to-insert shell command suggestions from directory entries.
    public static func buildSuggestions(
        for query: RemotePathQuery,
        entries: [RemotePathEntry],
        limit: Int = 8
    ) -> [CommandSuggestionMatch] {
        let lowerPrefix = query.namePrefix.lowercased()
        let showHidden = query.namePrefix.hasPrefix(".")

        let filtered = entries.filter { entry in
            if entry.name == "." || entry.name == ".." { return false }
            if !showHidden && entry.name.hasPrefix(".") { return false }
            guard !lowerPrefix.isEmpty else { return true }
            return entry.name.lowercased().hasPrefix(lowerPrefix)
        }

        let sorted = filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let isCD = query.commandPrefix.trimmingCharacters(in: .whitespaces).lowercased() == "cd"
        let typedLower = (query.commandPrefix + query.token).lowercased()

        return sorted.compactMap { entry -> CommandSuggestionMatch? in
            if isCD && !entry.isDirectory { return nil }
            let suffix = entry.isDirectory ? entry.name + "/" : entry.name
            let completedToken = query.tokenDirectoryPrefix + suffix
            let fullCommand = query.commandPrefix + completedToken
            let kind: CommandSuggestionMatch.Kind = entry.isDirectory ? .directory : .file
            let matchedIndices: [Int]
            if fullCommand.lowercased().hasPrefix(typedLower), !typedLower.isEmpty {
                matchedIndices = Array(0 ..< typedLower.utf16.count)
            } else {
                matchedIndices = []
            }
            return CommandSuggestionMatch(
                command: fullCommand,
                count: 1,
                isPrefix: fullCommand.lowercased().hasPrefix(typedLower),
                matchedIndices: matchedIndices,
                kind: kind
            )
        }.prefix(limit).map { $0 }
    }
}

public actor RemotePathCompleter {
    public static let shared = RemotePathCompleter()

    private struct CacheKey: Hashable {
        let machineID: UUID
        let directory: String
    }

    private struct CacheValue {
        let entries: [RemotePathEntry]
        let fetchedAt: Date
    }

    private static let cacheTTL: TimeInterval = 30
    private var cache: [CacheKey: CacheValue] = [:]
    private var inFlight: Set<CacheKey> = []
    private var lastAttempt: [CacheKey: Date] = [:]

    /// Fetches entries from cache or opens a lightweight pooled SFTP listing.
    public func entries(for machine: RDMachine, directory: String) async -> [RemotePathEntry] {
        let key = CacheKey(machineID: machine.id, directory: directory)
        let now = Date()
        if let cached = cache[key], now.timeIntervalSince(cached.fetchedAt) < Self.cacheTTL {
            return cached.entries
        }
        if let last = lastAttempt[key], now.timeIntervalSince(last) < 2.0 {
            return cache[key]?.entries ?? []
        }
        if inFlight.contains(key) {
            return cache[key]?.entries ?? []
        }

        inFlight.insert(key)
        lastAttempt[key] = now
        defer { inFlight.remove(key) }

        let identity = TamioStore.shared.workerAssociatedIdentity(for: machine)
        let autoIdentities = TamioStore.shared.workerIdentitiesForAutoAuth
        let timeout = TamioStore.shared.workerTimeoutNumber

        let fetched = await Task.detached(priority: .utility) { () -> [RemotePathEntry]? in
            let shell = NSRemoteShell.configured(for: machine, timeout: timeout)
            defer {
                shell.requestDisconnectAndWait()
                shell.destroyPermanently()
            }
            let auth = shell.connectAndAuthenticate(identity: identity, autoIdentities: autoIdentities, for: machine)
            guard auth == .success else { return nil }
            shell.requestConnectFileTransferAndWait()
            guard shell.isConnectedFileTransfer else { return nil }
            guard let rawList = shell.requestFileList(at: directory) else { return nil }
            return rawList.compactMap { item -> RemotePathEntry? in
                let name = item.name
                guard !name.isEmpty, name != ".", name != ".." else { return nil }
                return RemotePathEntry(name: name, isDirectory: item.isDirectory)
            }
        }.value

        guard let fetched else {
            return cache[key]?.entries ?? []
        }
        cache[key] = CacheValue(entries: fetched, fetchedAt: Date())
        return fetched
    }

    public func invalidate(machineID: UUID, directory: String? = nil) {
        if let directory {
            cache.removeValue(forKey: CacheKey(machineID: machineID, directory: directory))
        } else {
            cache = cache.filter { $0.key.machineID != machineID }
        }
    }
}
