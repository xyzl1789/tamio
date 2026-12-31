//
//  FileBrowser.swift
//  TamioModule
//
//  One pane of the SFTP page: a folder on this Mac or on a server, with back
//  and forward history. A server's browser has an SFTP connection of its own,
//  so browsing goes on while files transfer on theirs.
//

import Darwin
import Foundation
import NSRemoteShell

public struct FileEntry: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isLink: Bool
    public let size: Int64?
    public let modified: Date?
    /// "drwxr-xr-x", as ls shows it.
    public let permissions: String

    /// "folder", "text", "image", "archive"… from the extension.
    public var kind: String {
        if isDirectory { return "folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "": return isLink ? "alias" : "file"
        case "txt", "md", "log", "conf", "cfg", "ini", "yml", "yaml", "json", "toml", "xml", "csv": return ext
        case "sh", "bash", "zsh", "py", "rb", "js", "ts", "go", "rs", "swift", "c", "h", "cpp", "java", "php": return "script"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return "image"
        case "zip", "gz", "tgz", "bz2", "xz", "zst", "tar", "7z", "rar": return "archive"
        case "mp4", "mov", "mkv", "webm": return "video"
        case "mp3", "flac", "wav", "m4a": return "audio"
        case "pdf": return "pdf"
        default: return ext
        }
    }
}

@MainActor
public class FileBrowser: ObservableObject, Identifiable {
    public let id = UUID()

    @Published public fileprivate(set) var path: String
    @Published public private(set) var entries: [FileEntry] = []
    /// Monotonic counter incremented every time `entries` is replaced so views
    /// can key caches in O(1) without hashing or sampling entries.
    public private(set) var entriesRevision: UInt64 = 0
    @Published public private(set) var isLoading = false
    @Published public private(set) var error: String?
    @Published public private(set) var back: [String] = []
    @Published public private(set) var forward: [String] = []

    init(path: String) {
        self.path = path
    }

    /// "Local", or the server's name.
    public var title: String { "" }
    /// The server, nil on this Mac.
    public var machine: RDMachine? { nil }

    public func open(_ path: String, syncTerminal: Bool = true) {
        let target = Self.normalize(path)
        guard target != self.path else { return reload() }
        back.append(self.path)
        forward.removeAll()
        self.path = target
        if syncTerminal, let server = machine {
            TerminalDirectories.shared.notifyFilesNavigated(to: target, on: server.id)
        }
        reload()
    }

    public func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(path)
        path = previous
        reload()
    }

    public func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(path)
        path = next
        reload()
    }

    public func goUp() {
        guard path != "/" else { return }
        open((path as NSString).deletingLastPathComponent)
    }

    /// Where the browser begins, when it is only known once connected (a
    /// server's home folder); nil to stay where it is.
    func startingPath() async -> String? { nil }
    private var started = false

    public func reload() {
        if !started {
            started = true
            isLoading = true
            Task {
                if let start = await startingPath(), start != path { path = start }
                reload()
            }
            return
        }
        let requested = path
        isLoading = true
        Task {
            let result = await list(requested)
            guard requested == path else { return }
            isLoading = false
            switch result {
            case let .success(list):
                error = nil
                entriesRevision &+= 1
                entries = list.sorted { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            case let .failure(failure):
                error = failure.message
                entriesRevision &+= 1
                entries = []
            }
        }
    }

    /// What is in `folder`, which need not be the one shown; nil when it
    /// cannot be read.
    public func contents(of folder: String) async -> [FileEntry]? {
        try? await list(folder).get()
    }

    // Overridden by the local and remote browsers.
    func list(_: String) async -> Result<[FileEntry], FileBrowserError> { .success([]) }
    public func makeFolder(named _: String) async -> FileBrowserError? { nil }
    public func rename(_ entry: FileEntry, to name: String) async -> FileBrowserError? {
        await move(entry.path, to: child(name))
    }

    /// Moves a file or folder to another path on the same side.
    public func move(_: String, to _: String) async -> FileBrowserError? { nil }
    public func delete(_: [FileEntry]) async -> FileBrowserError? { nil }

    static func normalize(_ path: String) -> String {
        let standard = (path as NSString).standardizingPath
        return standard.isEmpty ? "/" : standard
    }

    public func child(_ name: String) -> String {
        (path as NSString).appendingPathComponent(name)
    }
}

public struct FileBrowserError: Error, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

// MARK: - This Mac

@MainActor
public final class LocalBrowser: FileBrowser {
    public static var defaultPath: String {
        #if os(macOS)
            NSHomeDirectory()
        #else
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
        #endif
    }

    override public init(path: String = LocalBrowser.defaultPath) {
        super.init(path: path)
    }

    override public var title: String { String(localized: "Local") }

    override func list(_ path: String) async -> Result<[FileEntry], FileBrowserError> {
        await Task.detached {
            let manager = FileManager.default
            do {
                // Hidden files are listed; the pane shows them when asked.
                // A single Darwin.lstat per entry replaces separate URLResourceValues
                // and attributesOfItem syscalls and avoids NSURL/NSDictionary churn.
                let names = try manager.contentsOfDirectory(atPath: path)
                let base = path == "/" ? "" : path
                var items: [FileEntry] = []
                items.reserveCapacity(names.count)
                for name in names {
                    let fullPath = "\(base)/\(name)"
                    var st = stat()
                    let ok = Darwin.lstat(fullPath, &st) == 0
                    let fileType = ok ? (st.st_mode & S_IFMT) : 0
                    let isDirectory = fileType == S_IFDIR
                    let isLink = fileType == S_IFLNK
                    let mode = ok ? UInt16(st.st_mode & 0o7777) : 0
                    let modified: Date? = ok
                        ? Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
                        : nil
                    items.append(FileEntry(
                        name: name,
                        path: fullPath,
                        isDirectory: isDirectory,
                        isLink: isLink,
                        size: (ok && !isDirectory) ? Int64(st.st_size) : nil,
                        modified: modified,
                        permissions: Self.permissions(mode, directory: isDirectory)
                    ))
                }
                return .success(items)
            } catch {
                return .failure(FileBrowserError(error.localizedDescription))
            }
        }.value
    }

    nonisolated static func permissions(_ mode: UInt16, directory: Bool) -> String {
        let marks = Array("rwxrwxrwx")
        var text = directory ? "d" : "-"
        for bit in 0 ..< 9 {
            text.append(mode & (1 << (8 - bit)) != 0 ? marks[bit] : "-")
        }
        return text
    }

    override public func makeFolder(named name: String) async -> FileBrowserError? {
        do {
            try FileManager.default.createDirectory(atPath: child(name), withIntermediateDirectories: false)
            reload()
            return nil
        } catch {
            return FileBrowserError(error.localizedDescription)
        }
    }

    override public func move(_ source: String, to target: String) async -> FileBrowserError? {
        do {
            try FileManager.default.moveItem(atPath: source, toPath: target)
            reload()
            return nil
        } catch {
            return FileBrowserError(error.localizedDescription)
        }
    }

    /// To the Trash on macOS; removed directly on iOS where local Documents has no Trash.
    override public func delete(_ entries: [FileEntry]) async -> FileBrowserError? {
        defer { reload() }
        for entry in entries {
            do {
                #if os(macOS)
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil)
                #else
                    try FileManager.default.removeItem(atPath: entry.path)
                #endif
            } catch {
                return FileBrowserError(error.localizedDescription)
            }
        }
        return nil
    }
}

// MARK: - A server

@MainActor
public final class RemoteBrowser: FileBrowser {
    public let server: RDMachine
    @Published public private(set) var connected = false {
        didSet {
            SFTPStatusCenter.shared.setConnected(connected, owner: sftpOwnerID, machine: server.id)
        }
    }
    @Published public private(set) var connecting = false
    @Published public private(set) var isSudoActive = false

    private let sftpOwnerID = UUID()
    private nonisolated(unsafe) let shell: NSRemoteShell
    private let identity: RDIdentity?
    /// Held strictly in memory for the current elevated SFTP session, never persisted.
    private var sessionSudoPassword: String?
    /// Per-browser serial queue so operations on different servers stay parallel
    /// while requests on the same NSRemoteShell never race.
    private let workQueue: DispatchQueue

    /// Session-scoped sudo credential for transfers launched from this pane while sudo is active.
    public var activeSudoPassword: String? { isSudoActive ? sessionSudoPassword : nil }

    public init(machine: RDMachine) {
        server = machine
        identity = TamioStore.shared.associatedIdentity(for: machine)
        shell = NSRemoteShell.configured(for: machine, timeout: TamioStore.shared.timeoutNumber)
        workQueue = DispatchQueue(label: "sb.moe.tamio.sftp.browse.\(machine.id.uuidString.prefix(8))", qos: .userInitiated)
        super.init(path: machine.startsInHomeFolder ? "/" : machine.fileTransferLoginPath)
    }

    /// Explicitly disconnects this browser's SFTP session when switching servers or closing.
    public func disconnect() {
        connected = false
        connecting = false
        isSudoActive = false
        sessionSudoPassword = nil
        nonisolated(unsafe) let shell = shell
        workQueue.async {
            shell.requestDisconnectAndWait()
        }
    }

    /// The home folder of the user Tamio signs in as, unless the server
    /// names another start folder. Resolves `.` via SFTP REALPATH in a single
    /// round trip on the open SFTP channel before falling back to `$HOME`.
    override func startingPath() async -> String? {
        guard server.startsInHomeFolder else { return nil }
        let result = await onShell(retryOnDisconnect: true) { shell -> String in
            if let realPath = shell.requestRealPath(at: "."), realPath.hasPrefix("/") {
                return realPath
            }
            var output = ""
            let lock = NSLock()
            shell.beginExecute(
                withCommand: "printf '%s' \"$HOME\"",
                withTimeout: NSNumber(value: 10),
                withOnCreate: {},
                withOutput: { chunk in
                    lock.lock()
                    output += chunk
                    lock.unlock()
                },
                withContinuationHandler: nil
            )
            lock.lock()
            defer { lock.unlock() }
            return output
        }
        guard case let .success(output) = result else { return nil }
        let home = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return home.hasPrefix("/") ? home : nil
    }

    override public var title: String { server.name }
    override public var machine: RDMachine? { server }

    deinit {
        SFTPStatusCenter.unregisterFromDeinit(owner: sftpOwnerID)
        let shell = shell
        let queue = workQueue
        queue.async {
            shell.requestDisconnectAndWait()
            shell.destroyPermanently()
        }
    }

    /// Switches this browser's SFTP channel to `sudo sftp-server` without elevating any terminal.
    public func enableSudo(password: String?) async -> FileBrowserError? {
        connecting = true
        nonisolated(unsafe) let shell = shell
        let identity = identity
        let machine = server
        let queue = workQueue
        let outcome: (result: Result<Void, FileBrowserError>, stillConnected: Bool) = await withCheckedContinuation { continuation in
            queue.async {
                if !(shell.isConnected && shell.isAuthenticated) {
                    let status = shell.connectAndAuthenticate(identity: identity, autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth, for: machine)
                    guard status == .success else {
                        let message = shell.hostKeyRefusal ?? (status == .connectFailed
                            ? shell.getLastError() ?? String(localized: "Could not reach \(machine.remoteAddress):\(machine.remotePort).")
                            : String(localized: "Could not sign in as \(machine.loginUsername(with: identity))."))
                        return continuation.resume(returning: (.failure(FileBrowserError(message)), false))
                    }
                }
                if shell.requestConnectPrivilegedFileTransfer(withSudoPassword: password) {
                    return continuation.resume(returning: (.success(()), shell.isConnected && shell.isConnectedFileTransfer))
                }
                let reason = shell.getLastFileTransferError() ?? String(localized: "Could not start privileged SFTP with sudo.")
                // Restore normal SFTP session so browsing continues uninterrupted.
                if shell.isConnected, shell.isAuthenticated {
                    shell.requestConnectFileTransferAndWait()
                }
                continuation.resume(returning: (.failure(FileBrowserError(reason)), shell.isConnected && shell.isConnectedFileTransfer))
            }
        }
        connecting = false
        connected = outcome.stillConnected
        switch outcome.result {
        case .success:
            isSudoActive = true
            sessionSudoPassword = password
            reload()
            return nil
        case let .failure(error):
            isSudoActive = false
            sessionSudoPassword = nil
            return error
        }
    }

    /// Drops the privileged SFTP channel and returns to the normal SSH user.
    public func disableSudo() async {
        sessionSudoPassword = nil
        isSudoActive = false
        nonisolated(unsafe) let shell = shell
        let queue = workQueue
        let stillConnected: Bool = await withCheckedContinuation { continuation in
            queue.async {
                shell.requestDisconnectFileTransferAndWait()
                if shell.isConnected, shell.isAuthenticated {
                    shell.requestConnectFileTransferAndWait()
                }
                continuation.resume(returning: shell.isConnected && shell.isConnectedFileTransfer)
            }
        }
        connected = stillConnected
        reload()
    }

    /// Ensures the SSH + SFTP session is open (re-entering sudo if active).
    private nonisolated static func ensureOpen(
        _ shell: NSRemoteShell,
        machine: RDMachine,
        identity: RDIdentity?,
        wantSudo: Bool,
        sudoPassword: String?
    ) -> FileBrowserError? {
        if !(shell.isConnected && shell.isAuthenticated) {
            let outcome = shell.connectAndAuthenticate(identity: identity, autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth, for: machine)
            guard outcome == .success else {
                let message = shell.hostKeyRefusal ?? (outcome == .connectFailed
                    ? shell.getLastError() ?? String(localized: "Could not reach \(machine.remoteAddress):\(machine.remotePort).")
                    : String(localized: "Could not sign in as \(machine.loginUsername(with: identity))."))
                return FileBrowserError(message)
            }
        }
        if !shell.isConnectedFileTransfer {
            if wantSudo {
                if !shell.requestConnectPrivilegedFileTransfer(withSudoPassword: sudoPassword) {
                    let reason = shell.getLastFileTransferError() ?? String(localized: "Could not start privileged SFTP with sudo.")
                    return FileBrowserError(reason)
                }
            } else {
                shell.requestConnectFileTransferAndWait()
                guard shell.isConnectedFileTransfer else {
                    let reason = shell.getLastError() ?? String(localized: "\(machine.name) does not offer SFTP. Enable its sftp subsystem in sshd_config.")
                    return FileBrowserError(reason)
                }
            }
        }
        return nil
    }

    /// Runs `work` on the connection, connecting first when needed. For
    /// idempotent reads (`retryOnDisconnect: true`), automatically reconnects
    /// once if the underlying session dropped mid-request.
    private func onShell<T: Sendable>(
        retryOnDisconnect: Bool = false,
        _ work: @escaping @Sendable (NSRemoteShell) -> T
    ) async -> Result<T, FileBrowserError> {
        if !connected { connecting = true }
        nonisolated(unsafe) let shell = shell
        let identity = identity
        let machine = server
        let wantSudo = isSudoActive
        let sudoPassword = sessionSudoPassword
        let queue = workQueue
        let outcome: (result: Result<T, FileBrowserError>, stillConnected: Bool) = await withCheckedContinuation { continuation in
            queue.async {
                if let err = Self.ensureOpen(shell, machine: machine, identity: identity, wantSudo: wantSudo, sudoPassword: sudoPassword) {
                    return continuation.resume(returning: (.failure(err), false))
                }
                var value = work(shell)
                // If NSRemoteShell tore down a dead/timed-out SFTP session during an
                // idempotent read, reconnect once transparently and retry.
                if retryOnDisconnect, !(shell.isConnected && shell.isConnectedFileTransfer) {
                    if Self.ensureOpen(shell, machine: machine, identity: identity, wantSudo: wantSudo, sudoPassword: sudoPassword) == nil {
                        value = work(shell)
                    }
                }
                let alive = shell.isConnected && shell.isConnectedFileTransfer
                continuation.resume(returning: (.success(value), alive))
            }
        }
        connecting = false
        connected = outcome.stillConnected
        return outcome.result
    }

    override func list(_ path: String) async -> Result<[FileEntry], FileBrowserError> {
        let result = await onShell(retryOnDisconnect: true) { shell -> Result<[FileEntry], FileBrowserError> in
            guard let files = shell.requestFileList(at: path) else {
                let reason = shell.getLastFileTransferError() ?? shell.getLastError() ?? String(localized: "\(path) could not be read.")
                return .failure(FileBrowserError(reason))
            }
            let entries = files.filter { $0.name != "." && $0.name != ".." }.map { file in
                FileEntry(
                    name: file.name,
                    path: (path as NSString).appendingPathComponent(file.name),
                    isDirectory: file.isDirectory,
                    isLink: file.isLink,
                    size: file.isDirectory ? nil : file.size?.int64Value,
                    modified: file.modificationDate,
                    permissions: file.permissionDescription
                )
            }
            return .success(entries)
        }
        switch result {
        case let .success(inner):
            return inner
        case let .failure(error):
            return .failure(error)
        }
    }

    override public func makeFolder(named name: String) async -> FileBrowserError? {
        let target = child(name)
        let result = await onShell { $0.requestCreateDirAndWait(target) }
        reload()
        if case .success(false) = result { return FileBrowserError(String(localized: "\(name) could not be made.")) }
        if case let .failure(error) = result { return error }
        return nil
    }

    override public func move(_ source: String, to target: String) async -> FileBrowserError? {
        let result = await onShell { $0.requestRenameFileAndWait(source, withNewPath: target) }
        reload()
        if case .success(false) = result { return FileBrowserError(String(localized: "\((source as NSString).lastPathComponent) could not be moved.")) }
        if case let .failure(error) = result { return error }
        return nil
    }

    override public func delete(_ entries: [FileEntry]) async -> FileBrowserError? {
        let paths = entries.map(\.path)
        let result = await onShell { shell in
            paths.allSatisfy { shell.requestDelete(forFileAndWait: $0, withProgressBlock: { _ in }, withContinuationHandler: { true }) }
        }
        reload()
        if case .success(false) = result { return FileBrowserError(String(localized: "Not everything could be deleted.")) }
        if case let .failure(error) = result { return error }
        return nil
    }
}
