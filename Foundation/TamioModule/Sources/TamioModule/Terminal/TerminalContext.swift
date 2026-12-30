//
//  TerminalContext.swift
//  TamioModule
//
//  Shared SSH terminal session context, previously duplicated between the
//  macOS and iOS apps. The renderer stays in the apps and is injected as a
//  TerminalSessionSurface; interface presentation goes through
//  TerminalInterface.
//

import Foundation
import NSRemoteShell
import SwiftUI

/// The terminal renderer a session drives, implemented in the apps over
/// TamioTerminalView so TamioModule never links the renderer.
public struct TerminalThemeHint: Sendable, Equatable {
    public let themeName: String?
    public let isDark: Bool

    public init(themeName: String?, isDark: Bool) {
        self.themeName = themeName
        self.isDark = isDark
    }
}

public protocol TerminalSessionSurface: AnyObject {
    func write(_ string: String)
    func setupBellChain(_ callback: @escaping () -> Void)
    func setupBufferChain(_ callback: @escaping (String) -> Void)
    func setupTitleChain(_ callback: @escaping (String) -> Void)
    func setupSizeChain(_ callback: @escaping (CGSize) -> Void)
    /// A local shell's end. Surfaces that only show SSH sessions need not
    /// implement it.
    func setupCloseChain(_ callback: @escaping () -> Void)
    /// Optional visible viewport reader used to recover Tab/arrow-completed commands (#11).
    func readViewportText() -> String?
}

public extension TerminalSessionSurface {
    func setupCloseChain(_: @escaping () -> Void) {}
    func readViewportText() -> String? { nil }
}

public struct TerminalPasswordPrompt: Identifiable, Sendable {
    public let id = UUID()
    public let host: String
    public let port: String
    public let username: String
    public let detail: String?
    public let canSaveToServer: Bool

    public init(host: String, port: String, username: String, detail: String?, canSaveToServer: Bool) {
        self.host = host
        self.port = port
        self.username = username
        self.detail = detail
        self.canSaveToServer = canSaveToServer
    }
}

open class TerminalContext: ObservableObject, Identifiable, Equatable {
    public var id: UUID = .init()

    public var navigationTitle: String {
        switch remoteType {
        case .machine: machine.shortDescription(withComment: false)
        case .command: command?.command ?? String(localized: "Unknown Command")
        case .local: String(localized: "This Mac")
        }
    }

    public var firstConnect = true
    /// Typed once the shell is open, after the server's startup snippet
    /// (a container's logs, a shell in it).
    public var initialCommand: String?
    @Published public var destroyedSession = false {
        didSet {
            if destroyedSession {
                existingShell?.destroyPermanently()
            }
        }
    }

    @Published public var navigationSubtitle: String = ""

    /// How many times a dropped connection is tried again, 10 s apart,
    /// before the terminal is left closed with Reconnect.
    public static let reconnectAttempts = 3
    /// A variable so a test need not wait ten seconds an attempt.
    public nonisolated(unsafe) static var reconnectDelay: TimeInterval = 10
    private var reconnectAttempt = 0
    /// Set once the user has closed the session: a drop after that is not
    /// reconnected.
    private var closedByUser = false

    /// How a session's loop ended.
    private enum Ending {
        /// The shell exited; the session was still connected.
        case exited
        case dropped
        case connectFailed
        case authFailed
    }

    /// The folder the shell last reported, when it reports one.
    @Published public private(set) var workingDirectory: String?
    /// Shown when SSH authentication fails so the user can enter a password manually and retry.
    @Published public var passwordPrompt: TerminalPasswordPrompt?
    /// Current character encoding used for SSH channel decoding/encoding.
    @Published public private(set) var textEncoding: String.Encoding = .utf8
    /// Whether this SSH session is currently recording output to a log file.
    @Published public private(set) var isLoggingSession = false
    /// Active log file URL while recording, otherwise `nil`.
    @Published public private(set) var currentLogURL: URL?
    /// Most recent log file URL recorded during this session (for quick reveal/share after stopping).
    @Published public private(set) var lastSessionLogURL: URL?
    /// Optional callback notified as the user types a shell command line (used by history suggestions).
    public var onCommandInputChanged: ((String) -> Void)?
    /// Active Zmodem transfer state while `rz` / `sz` is running (#15).
    @Published public private(set) var zmodemTransfer: ZmodemTransferState?
    /// Per-session toggle for ANSI output syntax highlighting (#13 Option A).
    @Published public var syntaxHighlightEnabled: Bool = TerminalSyntaxHighlightSettings.isEnabled {
        didSet {
            if !syntaxHighlightEnabled {
                syntaxHighlighter.reset()
            }
        }
    }
    /// Optional provider returning the active terminal theme name & darkness for syntax highlighting.
    public var syntaxThemeProvider: (() -> TerminalThemeHint)?
    /// Host picker hooks for Zmodem `rz` (upload) and `sz` (download).
    public var onRequestZmodemUpload: ((@escaping ([URL]) -> Void) -> Void)?
    public var onRequestZmodemDownload: ((_ suggestedName: String, _ size: Int64?, _ completion: @escaping (URL?) -> Void) -> Void)?
    private var manualPasswordOverride: String?
    private let commandTracker = CommandInputTracker()
    private let sessionLogger = TerminalSessionLogger()
    private let syntaxHighlighter = TerminalSyntaxHighlighter()
    private let zmodem = ZmodemEngine()
    private let metadataLock = NSLock()
    private var directoryReader = WorkingDirectoryReader()
    private var promptStateReader = PromptStateReader()
    private var isAtIdlePrompt = false
    private var hasTypedSincePrompt = false
    private let directoryHookToken = UUID()

    public func cancelZmodem() {
        zmodem.cancel()
    }

    public func dismissZmodemBanner() {
        if let status = zmodemTransfer?.status, status == .completed || status == .cancelled || status == .failed {
            zmodemTransfer = nil
        }
    }

    public var historyScopeKey: String {
        switch remoteType {
        case .machine:
            return machine.id.uuidString
        case .command:
            return "cmd:\(machine.remoteAddress):\(machine.remotePort)"
        case .local:
            return "local"
        }
    }

    public func updateTextEncoding(_ encoding: String.Encoding) {
        textEncoding = encoding
        existingShell?.updateTextEncoding(encoding.rawValue)
    }

    public func replaceTrackedCommandLine(_ command: String) {
        commandTracker.replaceCurrentLine(command)
        onMainThread { [weak self] in
            self?.onCommandInputChanged?(command)
        }
    }

    private var sessionLogDisplayName: String {
        switch remoteType {
        case .machine:
            machine.name
        case .command:
            command?.remoteAddress ?? navigationTitle
        case .local:
            String(localized: "This Mac")
        }
    }

    private var sessionLogHost: String {
        switch remoteType {
        case .machine:
            machine.remoteAddress
        case .command:
            command?.remoteAddress ?? ""
        case .local:
            ""
        }
    }

    @discardableResult
    public func startSessionLog() throws -> URL {
        guard remoteType != .local else {
            throw TerminalSessionLogError.unsupportedLocalSession
        }
        sessionLogger.onUnexpectedStop = { [weak self] stoppedURL, _ in
            onMainThread {
                guard let self else { return }
                self.isLoggingSession = false
                self.currentLogURL = nil
                if let stoppedURL { self.lastSessionLogURL = stoppedURL }
            }
        }
        let url = try sessionLogger.start(name: sessionLogDisplayName, host: sessionLogHost)
        onMainThread { [weak self] in
            guard let self else { return }
            self.isLoggingSession = true
            self.currentLogURL = url
            self.lastSessionLogURL = url
        }
        return url
    }

    public func stopSessionLog() {
        guard let stopped = sessionLogger.stop() else { return }
        onMainThread { [weak self] in
            guard let self else { return }
            self.isLoggingSession = false
            self.currentLogURL = nil
            self.lastSessionLogURL = stopped
        }
    }

    @discardableResult
    public func toggleSessionLog() throws -> URL? {
        if isLoggingSession || sessionLogger.isLogging {
            stopSessionLog()
            return nil
        }
        return try startSessionLog()
    }

    public func dismissPasswordPrompt() {
        manualPasswordOverride = nil
        passwordPrompt = nil
    }

    public func submitManualPassword(_ password: String, saveToServer: Bool) {
        let user = machine.loginUsername(with: nil)
        passwordPrompt = nil
        manualPasswordOverride = password
        closedByUser = false
        if saveToServer, remoteType == .machine {
            onMainThread { [weak self] in
                guard let self else { return }
                var record = TamioStore.shared.machineGroup[self.machine.id]
                guard record.isNotPlaceholder() else { return }
                if let raw = record.associatedIdentity,
                   let id = UUID(uuidString: raw),
                   TamioStore.shared.identityGroup.identities.contains(where: { $0.id == id })
                {
                    var identity = TamioStore.shared.identityGroup[id]
                    if identity.isPrivate && identity.privateKey.isEmpty && !identity.usesAgent {
                        identity.password = password
                        TamioStore.shared.identityGroup[id] = identity
                    } else {
                        var privateIdentity = RDIdentity(username: user, password: password, authenticAutomatically: false)
                        privateIdentity.name = record.name
                        privateIdentity.isPrivate = true
                        TamioStore.shared.identityGroup.insert(privateIdentity)
                        record.associatedIdentity = privateIdentity.id.uuidString
                    }
                } else {
                    var privateIdentity = RDIdentity(username: user, password: password, authenticAutomatically: false)
                    privateIdentity.name = record.name
                    privateIdentity.isPrivate = true
                    TamioStore.shared.identityGroup.insert(privateIdentity)
                    record.associatedIdentity = privateIdentity.id.uuidString
                }
                record.signsInWithoutCredentials = false
                TamioStore.shared.machineGroup[self.machine.id] = record
            }
        }
        Self.queue.async { [weak self] in
            self?.processBootstrap()
        }
    }

    private var title: String = "" {
        didSet {
            onMainThread {
                self.navigationSubtitle = self.title
            }
        }
    }

    public enum RemoteType {
        case machine
        case command
        /// A shell on this Mac, run by the terminal itself: no SSH, no shell
        /// object in use.
        case local
    }

    public let remoteType: RemoteType

    public let machine: RDMachine
    public let command: SSHCommandReader?
    private let shellLock = NSLock()
    private var _shell: NSRemoteShell?
    /// Lazily instantiated so `.local` Ghostty shells never spin up an idle
    /// NSRemoteShell event-loop thread.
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
        shellLock.withLock { _shell }
    }

    /// The renderer this session writes output to and takes input from.
    public let surface: TerminalSessionSurface

    // MARK: - SHELL CONTEXT

    public var closed: Bool { !continueDecision }

    @Published public var interfaceToken: UUID = .init()
    @Published public var interfaceDisabled: Bool = false

    public static let defaultTerminalSize = CGSize(width: 80, height: 40)

    // The parser thread writes terminalSize and the shell IO thread reads
    // it; main and the bootstrap thread write continueDecision and the IO
    // thread reads it. One lock covers both, as bufferAccessLock does
    // _dataBuffer. Side effects run outside the critical section.
    private let stateAccessLock = NSLock()
    private var _terminalSize: CGSize = defaultTerminalSize
    private var _continueDecision: Bool = true
    /// Main thread only, like the size callback that sets `terminalSize`.
    private var sizeSettled = false
    private var pendingSize: DispatchWorkItem?

    /// The size the remote shell is told. A sidebar slide or a window drag
    /// changes the column count dozens of times, and each change would be a
    /// window-change request and a redraw by the shell, so a new size waits
    /// until it has held for a moment. The first goes at once, so a new
    /// terminal starts at its size.
    public var terminalSize: CGSize {
        get {
            stateAccessLock.lock()
            defer { stateAccessLock.unlock() }
            return _terminalSize
        }
        set {
            pendingSize?.cancel()
            guard sizeSettled else {
                sizeSettled = true
                commitTerminalSize(newValue)
                return
            }
            let commit = DispatchWorkItem { [weak self] in self?.commitTerminalSize(newValue) }
            pendingSize = commit
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.sizeSettleDelay, execute: commit)
        }
    }

    static let sizeSettleDelay: TimeInterval = 0.12

    private func commitTerminalSize(_ size: CGSize) {
        stateAccessLock.lock()
        _terminalSize = size
        stateAccessLock.unlock()
        existingShell?.explicitRequestStatusPickup()
    }

    private var _dataBuffer: String = ""
    private var bufferAccessLock = NSLock()

    public func getBuffer() -> String {
        bufferAccessLock.lock()
        defer { bufferAccessLock.unlock() }
        let copy = _dataBuffer
        _dataBuffer = ""
        return copy
    }

    public func insertBuffer(_ str: String) {
        guard !closed else { return }
        bufferAccessLock.lock()
        _dataBuffer += str
        bufferAccessLock.unlock()
        if remoteType != .local {
            let tracked = commandTracker.observeInput(str) { [weak self] in
                guard Thread.isMainThread else { return nil }
                return self?.surface.readViewportText()
            }
            if let completed = tracked.completed, CommandHistoryStore.isEnabled {
                CommandHistoryStore.shared.record(completed, for: historyScopeKey)
            }
            let current = tracked.currentLine
            onMainThread { [weak self] in
                guard let self else { return }
                self.onCommandInputChanged?(current)
            }
        }
        if str.contains("\r") || str.contains("\n") {
            onMainThread { [weak self] in
                self?.isAtIdlePrompt = false
                self?.hasTypedSincePrompt = false
            }
        } else if !str.isEmpty {
            onMainThread { [weak self] in
                self?.hasTypedSincePrompt = true
            }
        }
        Self.queue.async { [weak self] in
            self?.existingShell?.explicitRequestStatusPickup()
        }
    }

    public var continueDecision: Bool {
        get {
            stateAccessLock.lock()
            defer { stateAccessLock.unlock() }
            return _continueDecision
        }
        set {
            stateAccessLock.lock()
            _continueDecision = newValue
            stateAccessLock.unlock()
            onMainThread {
                self.interfaceDisabled = !self.continueDecision
            }
        }
    }

    // MARK: SHELL CONTEXT -

    private static let queue = DispatchQueue(
        label: "sb.moe.tamio.terminal",
        attributes: .concurrent
    )

    public init(machine: RDMachine, surface: TerminalSessionSurface) {
        self.machine = machine
        command = nil
        remoteType = .machine
        title = machine.name
        self.surface = surface
        Self.queue.async {
            self.processBootstrap()
        }
    }

    /// A terminal with a shell on this Mac. The surface runs the shell; this
    /// context only gives it a place among the sessions, and closes when the
    /// shell exits.
    public init(localSurface surface: TerminalSessionSurface) {
        machine = RDMachine(remoteAddress: "", remotePort: "", name: String(localized: "This Mac"), group: "Local", associatedIdentity: nil)
        command = nil
        remoteType = .local
        title = String(localized: "This Mac")
        self.surface = surface
        surface.setupTitleChain { [weak self] str in
            self?.title = str
        }
        surface.setupCloseChain { [weak self] in
            self?.continueDecision = false
        }
    }

    public init(command: SSHCommandReader, surface: TerminalSessionSurface) {
        machine = RDMachine(
            remoteAddress: command.remoteAddress,
            remotePort: command.remotePort,
            name: command.remoteAddress,
            group: "SSHCommandReader",
            associatedIdentity: nil
        )
        self.command = command
        title = command.command
        remoteType = .command
        self.surface = surface
        Self.queue.async {
            self.processBootstrap()
        }
    }

    public func setupShellData() {
        // Called on the session's worker queue; reads the worker snapshot.
        shell.applyConnection(for: machine, timeout: TamioStore.shared.workerTimeoutNumber)
    }

    public static func == (lhs: TerminalContext, rhs: TerminalContext) -> Bool {
        lhs.id == rhs.id
    }

    public func putInformation(_ str: String) {
        let line = str + "\r\n"
        surface.write(line)
        sessionLogger.append(line)
    }

    public func processBootstrap() {
        var ending = Ending.exited
        defer {
            onMainThread {
                self.processShutdown(exitFromShell: true)
                self.reconnectIfNeeded(after: ending)
            }
        }

        onMainThread {
            guard self.firstConnect else { return }
            self.firstConnect = false
            guard TamioStore.shared.openInterfaceAutomatically else { return }
            TerminalInterface.uiHandler.autoOpenInterface(self)
        }

        setupShellData()
        shell.textEncoding = textEncoding.rawValue
        commandTracker.reset()
        syntaxHighlighter.reset()
        zmodem.reset()
        zmodem.sendRawData = { [weak self] data in
            self?.existingShell?.enqueueRawWrite(data)
        }
        zmodem.onRequestUploadFiles = { [weak self] completion in
            onMainThread { [weak self] in
                guard let self, let handler = self.onRequestZmodemUpload else {
                    completion([])
                    return
                }
                handler(completion)
            }
        }
        zmodem.onRequestDownloadURL = { [weak self] name, size, completion in
            onMainThread { [weak self] in
                guard let self, let handler = self.onRequestZmodemDownload else {
                    completion(nil)
                    return
                }
                handler(name, size, completion)
            }
        }
        zmodem.onStateChange = { [weak self] next in
            onMainThread { [weak self] in
                self?.zmodemTransfer = next
            }
        }
        if remoteType != .local {
            shell.rawOutputInterceptor = { [weak self] raw in
                self?.zmodem.handleIncomingData(raw) ?? false
            }
        } else {
            shell.rawOutputInterceptor = nil
        }

        debugPrint("\(self) \(#function) \(machine.id)")
        putInformation(String(localized: "[*] Creating Connection"))
        continueDecision = true

        surface.setupBellChain {
            debugPrint("terminal bell")
        }
        surface.setupBufferChain { [weak self] buffer in
            self?.insertBuffer(buffer)
        }
        surface.setupTitleChain { [weak self] str in
            self?.title = str
        }
        surface.setupSizeChain { [weak self] size in
            self?.terminalSize = size
        }

        let identity: RDIdentity?
        let overridePassword = manualPasswordOverride
        manualPasswordOverride = nil
        if let overridePassword {
            identity = RDIdentity(
                username: machine.loginUsername(with: nil),
                password: overridePassword,
                authenticAutomatically: false
            )
        } else if machine.associatedIdentity != nil, !machine.signsInWithoutCredentials {
            guard let resolved = TamioStore.shared.workerAssociatedIdentity(for: machine) else {
                putInformation(String(localized: "Malformed machine or identity data"))
                return
            }
            identity = resolved
        } else {
            identity = nil
        }

        let result = shell.connectAndAuthenticate(
            identity: identity,
            autoIdentities: overridePassword == nil ? TamioStore.shared.workerIdentitiesForAutoAuth : [],
            for: machine
        ) { [self] hintText in
            putInformation(hintText)
        }
        switch result {
        case .success:
            break
        case .connectFailed:
            ending = .connectFailed
            if let refusal = shell.hostKeyRefusal {
                putInformation(refusal.replacingOccurrences(of: "\n", with: "\r\n"))
            } else if let proxyFailure = shell.getLastError() {
                putInformation(proxyFailure.replacingOccurrences(of: "\n", with: "\r\n"))
            } else {
                putInformation(String(localized: "Unable to connect for \(machine.remoteAddress):\(machine.remotePort)"))
            }
            return
        case .authenticateFailed:
            ending = .authFailed
            let detail = shell.getLastError()
            if machine.signsInWithoutCredentials {
                putInformation(String(localized: "The server did not let \(machine.loginUsername(with: nil)) in without a password or key."))
                if let detail, !detail.isEmpty {
                    putInformation(detail)
                }
            } else {
                putInformation(String(localized: "Failed to authenticate connection"))
                if let detail, !detail.isEmpty {
                    putInformation(detail.replacingOccurrences(of: "\n", with: "\r\n"))
                }
                putInformation(String(localized: "Did you forget to add identity or enable auto authentication?"))
            }
            if remoteType != .local, !closedByUser {
                let prompt = TerminalPasswordPrompt(
                    host: machine.remoteAddress,
                    port: machine.remotePort,
                    username: machine.loginUsername(with: identity),
                    detail: detail?.isEmpty == false ? detail : nil,
                    canSaveToServer: remoteType == .machine
                )
                onMainThread { [weak self] in
                    guard let self, !self.closedByUser else { return }
                    self.passwordPrompt = prompt
                }
            }
            return
        }

        onMainThread {
            guard self.remoteType == .machine else {
                return
            }
            var read = TamioStore.shared.machineGroup[self.machine.id]
            if read.isNotPlaceholder() {
                read.lastBanner = self.shell.remoteBanner ?? String(localized: "No Banner")
                TamioStore.shared.machineGroup[self.machine.id] = read
            }
        }

        let startupSnippet = remoteType == .machine ? machine.startupSnippet : nil
        let initialCommand = initialCommand
        // First, so a snippet that opens another shell (a container's) does
        // not take it.
        let hook = remoteType == .machine && machine.shellIntegration ? ShellIntegration.hook : ""
        // Plain xterm's terminfo has 8 colours, and zsh drops any past them:
        // zsh-autosuggestions' grey (colour 8) would show as plain text.
        shell.begin(withTerminalType: "xterm-256color") { [weak self] in
            debugPrint("channel open")
            // Connected again: a later drop gets its own attempts.
            self?.reconnectAttempt = 0
            // The server's startup snippet, then the command the terminal was
            // opened for, are typed once the shell is there, as if the user
            // had typed them.
            onMainThread {
                if let self, self.remoteType != .local, SessionLogSettings.autoStart, !self.sessionLogger.isLogging {
                    _ = try? self.startSessionLog()
                }
                if let self, self.remoteType == .machine {
                    let token = self.directoryHookToken
                    let machineID = self.machine.id
                    nonisolated(unsafe) weak var weakSession = self
                    MainActor.assumeIsolated {
                        TerminalDirectories.shared.registerTerminal(
                            token: token,
                            for: machineID,
                            isIdlePrompt: {
                                guard let session = weakSession, !session.closed else { return false }
                                return session.isAtIdlePrompt && !session.hasTypedSincePrompt
                            },
                            changeDirectory: { path in
                                guard let session = weakSession, !session.closed else { return }
                                session.isAtIdlePrompt = false
                                session.hasTypedSincePrompt = false
                                session.insertBuffer(TerminalDirectories.shellChangeDirectoryCommand(for: path))
                            }
                        )
                    }
                }
                let snippet = startupSnippet.map { TamioStore.shared.snippetGroup[$0].code } ?? ""
                for code in [hook, snippet, initialCommand ?? ""] where !code.isEmpty {
                    let typed = code.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
                    self?.insertBuffer(typed.hasSuffix("\r") ? typed : typed + "\r")
                }
            }
        } withTerminalSize: { [weak self] in
            var size = self?.terminalSize ?? TerminalContext.defaultTerminalSize
            if size.width < 8 || size.height < 8 {
                // something went wrong
                size = TerminalContext.defaultTerminalSize
            }
            return size
        } withWriteDataBuffer: { [weak self] in
            self?.getBuffer() ?? ""
        } withOutputDataBuffer: { [weak self] output in
            // Feed Ghostty directly off the main thread (TSEventLoop invokes
            // this callback sequentially per channel), hopping to main only
            // when OSC 7 / OSC 133 shell metadata actually changes.
            guard let self else { return }
            let rendered: String
            if syntaxHighlightEnabled, !zmodem.isActive {
                let hint = syntaxThemeProvider?() ?? TerminalThemeHint(themeName: nil, isDark: true)
                let palette = TerminalSyntaxPalette.resolve(themeName: hint.themeName, isDark: hint.isDark)
                rendered = syntaxHighlighter.process(output, palette: palette, customRules: TerminalSyntaxHighlightSettings.customRules)
            } else {
                rendered = output
            }
            surface.write(rendered)
            sessionLogger.append(output)
            processOutputMetadata(output)
        } withContinuationHandler: { [weak self] in
            self?.continueDecision ?? false
        }

        // leave loop: the shell exited, leaving no error, or the session
        // went. A transport error ("transport read") is left by a socket that
        // closed, before the keepalive gets to mark the session disconnected.
        ending = shell.isConnected && shell.peekLastError() == nil ? .exited : .dropped
        debugPrint("\(self) \(#function) defer \(machine.id)")
    }

    /// A server's terminal that lost its connection, or could not connect,
    /// tries again by itself, `reconnectAttempts` times `reconnectDelay`
    /// apart. Not after the user closed it, a shell the user exited, or a
    /// sign-in the server refused: trying those again would not help.
    private func reconnectIfNeeded(after ending: Ending) {
        guard remoteType == .machine, !closedByUser, ending == .dropped || ending == .connectFailed else { return }
        guard reconnectAttempt < Self.reconnectAttempts else {
            putInformation(String(localized: "[i] Could not reconnect after \(Self.reconnectAttempts) attempts. Reconnect tries again."))
            return
        }
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        putInformation(String(localized: "[i] Connection lost. Reconnecting in \(Int(Self.reconnectDelay)) s (attempt \(attempt) of \(Self.reconnectAttempts))…"))
        onMainThread(delay: Self.reconnectDelay) { [weak self] in
            // Still closed, and not by the user meanwhile; a Reconnect the
            // user clicked in between has it connected already.
            guard let self, closed, !closedByUser else { return }
            // The bootstrap runs on its own queue, as it did at first.
            nonisolated(unsafe) let session = self
            Self.queue.async { session.processBootstrap() }
        }
    }

    private func processOutputMetadata(_ output: String) {
        if remoteType != .local {
            commandTracker.observeOutput(output)
        }
        metadataLock.lock()
        let promptReady = promptStateReader.read(output)
        let path = directoryReader.read(output)
        metadataLock.unlock()
        guard promptReady != nil || path != nil else { return }
        onMainThread { [weak self] in
            guard let self else { return }
            if let promptReady {
                isAtIdlePrompt = promptReady
                if promptReady { hasTypedSincePrompt = false }
            }
            if let path, path != workingDirectory {
                workingDirectory = path
                guard remoteType == .machine else { return }
                let machine = machine.id
                MainActor.assumeIsolated { TerminalDirectories.shared.report(path, for: machine) }
            }
        }
    }

    public func processShutdown(exitFromShell: Bool = false) {
        stopSessionLog()
        zmodem.reset()
        if remoteType == .machine {
            let token = directoryHookToken
            let machineID = machine.id
            onMainThread {
                MainActor.assumeIsolated {
                    TerminalDirectories.shared.unregisterTerminal(token: token, for: machineID)
                }
            }
        }
        if !exitFromShell { closedByUser = true }
        if remoteType == .local {
            // Nothing to disconnect: the surface owns the shell, and ends it
            // with the terminal.
            continueDecision = false
            return
        }
        if exitFromShell {
            putInformation("")
            putInformation(String(localized: "[*] Connection Closed"))
        }
        if let lastError = existingShell?.getLastError() {
            putInformation(String(localized: "[i] Last Error Provided By Backend"))
            putInformation("    " + lastError)
        }
        continueDecision = false
        if let shell = existingShell {
            Self.queue.async { [weak shell] in
                shell?.requestDisconnectAndWait()
            }
        }
    }
}
