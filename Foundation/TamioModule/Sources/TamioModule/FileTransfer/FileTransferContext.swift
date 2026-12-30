//
//  FileTransferContext.swift
//  TamioModule
//
//  Shared SFTP session context, previously duplicated between the
//  macOS and iOS apps. Platform-specific UI is delegated through
//  FileTransferInterface.
//

import NSRemoteShell
import SwiftUI

public class FileTransferContext: ObservableObject, Identifiable, Equatable {
    public var id: UUID = .init()

    public var navigationTitle: String {
        machine.name
    }

    @Published public var navigationSubtitle: String = ""

    public let machine: RDMachine
    public let identity: RDIdentity?
    private let shellLock = NSLock()
    private var _shell: NSRemoteShell?
    /// Created on first use so opening a Files tab that browses via RemoteBrowser
    /// does not spawn an idle TSEventLoop thread or hold a latency-critical activity.
    public var shell: NSRemoteShell {
        get {
            shellLock.lock()
            defer { shellLock.unlock() }
            if let existing = _shell { return existing }
            let created = NSRemoteShell()
            _shell = created
            return created
        }
        set {
            shellLock.lock()
            _shell = newValue
            shellLock.unlock()
        }
    }

    private var existingShell: NSRemoteShell? {
        shellLock.lock()
        defer { shellLock.unlock() }
        return _shell
    }

    public var firstConnect: Bool = true
    private let workQueue: DispatchQueue
    private var sessionSudoPassword: String?
    public var destroyedSession: Bool = false {
        didSet {
            existingShell?.destroyPermanently()
        }
    }

    private let sftpOwnerID = UUID()

    // not really represents the connection status in real time
    // but we check and tag this each time we operate
    @Published public var connected: Bool = false {
        didSet {
            guard connected != oldValue else { return }
            let isUp = connected
            let owner = sftpOwnerID
            let machineID = machine.id
            Task { @MainActor in
                SFTPStatusCenter.shared.setConnected(isUp, owner: owner, machine: machineID)
            }
        }
    }
    @Published public var processConnection: Bool = false
    @Published public private(set) var isSudoActive: Bool = false

    /// Where the session is between bootstrap and shutdown. Views branch
    /// on this instead of matching `currentHint`, so the hint text below
    /// stays display-only and a copy edit cannot silently change behavior.
    public enum ConnectionPhase {
        /// Fresh context; the first connect attempt has not run yet.
        case idle
        /// A connect attempt is in flight.
        case connecting
        /// The session is up; file transfer is available.
        case connected
        /// The session ended: connect failed, the link dropped, or the
        /// user closed it.
        case closed
    }

    @Published public private(set) var connectionPhase: ConnectionPhase = .idle

    @Published public var currentDir: String = "/" {
        didSet {
            navigationSubtitle = currentDir
            // let the ui call us
        }
    }

    @Published public var currentFileList: [RemoteFile] = []
    public var currentUrl: URL {
        URL(fileURLWithPath: currentDir)
    }

    @Published public var isProgressRunning: Bool = true { // bootstrap set
        didSet {
            debugPrint("sftp session progress setting \(isProgressRunning)")
        }
    }

    @Published public var totalProgress: Progress = .init()
    @Published public var currentProcessingFile: String = ""
    @Published public var currentProgress: Progress = .init()
    @Published public var currentHint: String = ""
    @Published public var currentSpeed: Int = 0
    @Published public var currentProgressCancelable = false
    private let progressContinuationLock = NSLock()
    private var progressContinuation = false
    /// Written on the main thread by the cancel button, read on the transfer
    /// threads by the continuation handlers; the lock keeps that safe.
    public var continueCurrentProgress: Bool {
        get {
            progressContinuationLock.lock()
            defer { progressContinuationLock.unlock() }
            return progressContinuation
        }
        set {
            progressContinuationLock.lock()
            defer { progressContinuationLock.unlock() }
            progressContinuation = newValue
        }
    }

    public struct RemoteFile: Identifiable, Equatable, Hashable {
        public var id: RemoteFile { self }
        public let base: URL
        public let name: String
        public let fstat: NSRemoteFile

        public init(base: URL, name: String, fstat: NSRemoteFile) {
            self.base = base
            self.name = name
            self.fstat = fstat
        }
    }

    // MARK: SHELL CONTEXT -

    public init(machine: RDMachine, identity: RDIdentity? = nil, autoConnect: Bool = true) {
        self.machine = machine
        self.identity = identity
        workQueue = DispatchQueue(label: "sb.moe.tamio.sftp.context.\(machine.id.uuidString.prefix(8))", qos: .userInitiated)
        currentDir = machine.startsInHomeFolder ? "/" : machine.fileTransferLoginPath
        if !autoConnect {
            isProgressRunning = false
        }
        workQueue.async {
            self.processBootstrap(connectImmediately: autoConnect)
        }
    }

    deinit {
        SFTPStatusCenter.unregisterFromDeinit(owner: sftpOwnerID)
        existingShell?.destroyPermanently()
    }

    public static func == (lhs: FileTransferContext, rhs: FileTransferContext) -> Bool {
        lhs.id == rhs.id
    }

    func setupShellData() {
        // Called on the session's worker queue; reads the worker snapshot.
        shell.applyConnection(for: machine, timeout: TamioStore.shared.workerTimeoutNumber)
    }

    public func putInformation(_ str: String) {
        onMainThread {
            self.currentHint = str
        }
    }

    public func processBootstrap() {
        processBootstrap(connectImmediately: true)
    }

    private func processBootstrap(connectImmediately: Bool) {
        onMainThread {
            guard self.firstConnect else { return }
            self.firstConnect = false
            guard TamioStore.shared.openInterfaceAutomatically else { return }
            FileTransferInterface.uiHandler.autoOpenInterface(self)
        }
        guard connectImmediately else { return }
        workQueue.async {
            self.callConnect()
        }
    }

    /// Connects this context's SFTP channel on demand (or reconnects after a drop)
    /// for inline remote text editing and sudo operations. Returns nil on success.
    @MainActor
    public func ensureConnected() async -> String? {
        if shell.isConnected, shell.isAuthenticated, shell.isConnectedFileTransfer {
            connected = true
            connectionPhase = .connected
            return nil
        }
        processConnection = true
        connectionPhase = .connecting
        nonisolated(unsafe) let shell = shell
        let machine = machine
        let identity = identity
        let wantSudo = isSudoActive
        let sudoPassword = sessionSudoPassword
        let queue = workQueue
        let failure: String? = await withCheckedContinuation { continuation in
            queue.async {
                if !(shell.isConnected && shell.isAuthenticated) {
                    shell.applyConnection(for: machine, timeout: TamioStore.shared.workerTimeoutNumber)
                    let outcome = shell.connectAndAuthenticate(
                        identity: identity,
                        autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth,
                        for: machine
                    )
                    switch outcome {
                    case .success:
                        break
                    case .connectFailed:
                        let msg = shell.hostKeyRefusal ?? shell.getLastError()
                            ?? String(localized: "Unable to connect for \(machine.remoteAddress):\(machine.remotePort)")
                        return continuation.resume(returning: msg)
                    case .authenticateFailed:
                        let base = String(localized: "Failed to authenticate connection, did you forget to add identity or enable auto authentication?")
                        let msg = [base, shell.getLastError()].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
                        return continuation.resume(returning: msg)
                    }
                }
                if !shell.isConnectedFileTransfer {
                    if wantSudo {
                        guard shell.requestConnectPrivilegedFileTransfer(withSudoPassword: sudoPassword) else {
                            return continuation.resume(returning: shell.getLastFileTransferError() ?? String(localized: "Could not start privileged SFTP with sudo."))
                        }
                    } else {
                        shell.requestConnectFileTransferAndWait()
                        guard shell.isConnectedFileTransfer else {
                            return continuation.resume(returning: shell.getLastError() ?? String(localized: "Failed to setup file transfer protocol"))
                        }
                    }
                }
                continuation.resume(returning: nil)
            }
        }
        processConnection = false
        if failure == nil {
            connected = true
            connectionPhase = .connected
        } else {
            connected = false
            connectionPhase = .closed
        }
        return failure
    }

    func callConnect() {
        putInformation(String(localized: "Connecting..."))
        onMainThread {
            self.processConnection = true
            self.connectionPhase = .connecting
        }
        defer { onMainThread { self.processConnection = false } }
        setupShellData()

        debugPrint("\(self) \(#function) \(machine.id)")
        let result = shell.connectAndAuthenticate(
            identity: identity,
            autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth,
            for: machine
        ) { [self] hintText in
            putInformation(hintText)
        }
        switch result {
        case .success:
            break
        case .connectFailed:
            putInformation(shell.hostKeyRefusal ?? shell.getLastError() ?? String(localized: "Unable to connect for \(machine.remoteAddress):\(machine.remotePort)"))
            onMainThread { self.processShutdown() }
            return
        case .authenticateFailed:
            putInformation(String(localized: "Failed to authenticate connection, did you forget to add identity or enable auto authentication?"))
            if let detail = shell.getLastError(), !detail.isEmpty {
                putInformation(detail.replacingOccurrences(of: "\n", with: "\r\n"))
            }
            onMainThread { self.processShutdown() }
            return
        }

        shell.requestConnectFileTransferAndWait()
        guard shell.isConnectedFileTransfer else {
            putInformation(String(localized: "Failed to setup file transfer protocol"))
            onMainThread { self.processShutdown() }
            return
        }

        debugPrint("sftp session for \(machine.name) is now connected")
        // don't tag progress because we will tag it at loadCurrentFileList
        onMainThread {
            self.connected = true
            self.connectionPhase = .connected
        }
        loadCurrentFileList()
    }

    public func processShutdown() {
        putInformation(String(localized: "Connection Closed"))
        // you are in charge to cancel sftp operation at interface level
        // because sftp operations are in control blocks which are not canceled during fly
        // I may add a control later tho
        onMainThread {
            self.connected = false
            self.isSudoActive = false
            self.sessionSudoPassword = nil
            self.currentFileList = []
            self.processConnection = false
            self.isProgressRunning = false
            self.connectionPhase = .closed
        }
        let activeShell = existingShell
        workQueue.async {
            activeShell?.requestDisconnectAndWait()
        }
    }

    /// Elevates this SFTP context (including remote text editing) to `sudo sftp-server`
    /// for the current session only. Returns an error message on failure.
    @MainActor
    public func enableSudo(password: String?) async -> String? {
        if !connected, let connectError = await ensureConnected() {
            return connectError
        }
        nonisolated(unsafe) let shell = shell
        let queue = workQueue
        let failure: String? = await withCheckedContinuation { continuation in
            queue.async {
                if shell.requestConnectPrivilegedFileTransfer(withSudoPassword: password) {
                    continuation.resume(returning: nil)
                } else {
                    let msg = shell.getLastFileTransferError() ?? String(localized: "Could not start privileged SFTP with sudo.")
                    if shell.isConnected, shell.isAuthenticated {
                        shell.requestConnectFileTransferAndWait()
                    }
                    continuation.resume(returning: msg)
                }
            }
        }
        if failure == nil {
            isSudoActive = true
            sessionSudoPassword = password
            loadCurrentFileList()
        } else {
            isSudoActive = false
            sessionSudoPassword = nil
        }
        return failure
    }

    /// Drops privileged SFTP and returns to the normal SSH account.
    @MainActor
    public func disableSudo() async {
        isSudoActive = false
        sessionSudoPassword = nil
        guard connected else { return }
        nonisolated(unsafe) let shell = shell
        let queue = workQueue
        await withCheckedContinuation { continuation in
            queue.async {
                shell.requestDisconnectFileTransferAndWait()
                if shell.isConnected, shell.isAuthenticated {
                    shell.requestConnectFileTransferAndWait()
                }
                continuation.resume()
            }
        }
        loadCurrentFileList()
    }

    public func connectionAvailableCheckPassed() -> Bool {
        guard shell.isConnected,
              shell.isAuthenticated,
              shell.isConnectedFileTransfer
        else {
            processShutdown()
            return false
        }
        resetCurrentProgress()
        return true
    }

    func resetCurrentProgress() {
        onMainThread { [self] in
            totalProgress = .init()
            currentProcessingFile = ""
            currentProgress = .init()
            currentHint = ""
            currentSpeed = 0
            currentProgressCancelable = false
        }
    }

    public func loadCurrentFileList() {
        guard connectionAvailableCheckPassed() else { return }
        let currentDir = currentDir
        let currentUrl = currentUrl
        DispatchQueue.global().async { [self] in
            putInformation(String(localized: "Loading... \(currentDir)"))
            onMainThread { self.isProgressRunning = true }
            let files = shell.requestFileList(at: currentDir)
            var builder = [RemoteFile]()
            for file in files ?? [] {
                builder.append(.init(base: currentUrl, name: file.name, fstat: file))
            }
            putInformation(String(localized: "Load Complete"))
            onMainThread {
                // A navigation that happened meanwhile issues its own load;
                // this one's result belongs to a directory already left.
                guard self.currentDir == currentDir else { return }
                self.isProgressRunning = false
                self.currentFileList = builder
            }
        }
    }

    public func createFolder(with name: String) {
        guard connectionAvailableCheckPassed() else { return }
        let url = currentUrl.appendingPathComponent(name)
        DispatchQueue.global().async { [self] in
            putInformation(String(localized: "Creating Folder \(url.path)..."))
            onMainThread { self.isProgressRunning = true }
            let done = shell.requestCreateDirAndWait(url.path)
            if done {
                putInformation(String(localized: "Folder Created"))
            } else {
                let error = shell.getLastFileTransferError()
                FileTransferInterface.uiHandler.presentError(String(localized: "Failed to Create"))
                print("SFTP \(machine.name) Error: \(error ?? "Unknown")")
            }
            loadCurrentFileList()
        }
    }

    public func navigate(path: String) {
        guard connectionAvailableCheckPassed() else { return }
        currentDir = path
        loadCurrentFileList()
    }

    public func upload(urls: [URL]) {
        guard connectionAvailableCheckPassed() else { return }
        let base = currentUrl
        continueCurrentProgress = true
        DispatchQueue.global().async { [self] in
            onMainThread {
                self.isProgressRunning = true
                self.currentProgressCancelable = true
            }
            let total = urls.count
            var current = 0
            putInformation(String(localized: "Uploading..."))
            for url in urls {
                defer { current += 1 }
                onMainThread {
                    let progress = Progress(totalUnitCount: Int64(total))
                    progress.completedUnitCount = Int64(current)
                    self.totalProgress = progress
                }
                let done = shell.requestUpload(
                    forFileAndWait: url.path,
                    toDirectory: base.path
                ) { file, progress, speed in
                    self.currentProcessingFile = file
                    self.currentProgress = progress
                    self.currentSpeed = speed
                } withContinuationHandler: {
                    self.continueCurrentProgress
                }
                guard done else {
                    let error = shell.getLastFileTransferError()
                    FileTransferInterface.uiHandler.presentError(String(localized: "Error Occurred"))
                    print("SFTP \(machine.name) Error: \(error ?? "Unknown")")
                    break
                }
            }
            putInformation(String(localized: "Upload Completed"))
            loadCurrentFileList()
        }
    }

    public func rename(from: URL, to: URL) {
        guard connectionAvailableCheckPassed() else { return }
        DispatchQueue.global().async { [self] in
            putInformation(String(localized: "Renaming..."))
            onMainThread { self.isProgressRunning = true }
            let done = shell.requestRenameFileAndWait(from.path, withNewPath: to.path)
            if done {
                putInformation(String(localized: "Renamed Successfully"))
            } else {
                let error = shell.getLastFileTransferError()
                FileTransferInterface.uiHandler.presentError(String(localized: "Failed to Rename"))
                print("SFTP \(machine.name) Error: \(error ?? "Unknown")")
            }
            loadCurrentFileList()
        }
    }

    public func delete(item: URL) {
        guard connectionAvailableCheckPassed() else { return }
        continueCurrentProgress = true
        DispatchQueue.global().async { [self] in
            onMainThread {
                self.isProgressRunning = true
                self.currentProgressCancelable = true
                self.currentProcessingFile = item.path
            }
            putInformation(String(localized: "Deleting..."))
            let done = shell.requestDelete(
                forFileAndWait: item.path
            ) { file in
                self.currentProcessingFile = file
            } withContinuationHandler: {
                self.continueCurrentProgress
            }
            if done {
                putInformation(String(localized: "Delete Completed"))
            } else {
                let error = shell.getLastFileTransferError()
                FileTransferInterface.uiHandler.presentError(String(localized: "Error Occurred"))
                print("SFTP \(machine.name) Error: \(error ?? "Unknown")")
            }
            loadCurrentFileList()
        }
    }

    public func download(from: URL, toDir: URL) {
        let fromPath = from.path
        var to = toDir.path
        if !to.hasSuffix("/") { to += "/" }
        // now let's put that file name into to
        to += from.lastPathComponent
        let toBase = URL(fileURLWithPath: to)
        let ext = toBase.pathExtension
        var duplicate = 1
        while FileManager.default.fileExists(atPath: to) {
            duplicate += 1
            to = toBase.deletingPathExtension().path + ".\(duplicate)"
            if !ext.isEmpty { to += ".\(ext)" }
        }
        guard connectionAvailableCheckPassed() else { return }
        continueCurrentProgress = true
        DispatchQueue.global().async { [self] in
            onMainThread {
                self.isProgressRunning = true
                self.currentProgressCancelable = true
            }
            putInformation(String(localized: "Downloading..."))
            let done = shell.requestDownload(
                fromFileAndWait: fromPath,
                toLocalPath: to
            ) { file, progress, speed in
                self.currentProcessingFile = file
                self.currentProgress = progress
                self.currentSpeed = speed
            } withContinuationHandler: {
                self.continueCurrentProgress
            }
            if done {
                putInformation(String(localized: "Download Completed"))
                onMainThread {
                    FileTransferInterface.uiHandler.downloadCompleted()
                }
            } else {
                let error = shell.getLastFileTransferError()
                FileTransferInterface.uiHandler.presentError(String(localized: "Error Occurred"))
                print("SFTP \(machine.name) Error: \(error ?? "Unknown")")
            }
            loadCurrentFileList()
        }
    }
}
