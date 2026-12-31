//
//  MonitorSession.swift
//  MachineStatusView
//
//  A live monitor of one server: connects over SSH, samples native system metrics
//  on every refresh and keeps the history for the sparklines.
//

import Combine
import Foundation
import MachineStatus
import NSRemoteShell
import os
import TamioModule

/// Samples collected by the app while a monitor is open (one per refresh).
public struct MonitorHistory: Equatable {
    public static let capacity = 60

    public private(set) var timestamps: [Date] = []
    public private(set) var cpu: [Double] = []
    public private(set) var memory: [Double] = []
    public private(set) var swap: [Double] = []
    public private(set) var disk: [Double] = []
    public private(set) var processes: [Double] = []
    public private(set) var receive: [Double] = []
    public private(set) var transmit: [Double] = []
    public private(set) var physicalReceive: [Double] = []
    public private(set) var physicalTransmit: [Double] = []

    public init() {}

    mutating func record(_ status: ServerStatus, at date: Date = Date()) {
        timestamps.append(date)
        if timestamps.count > Self.capacity {
            timestamps.removeFirst(timestamps.count - Self.capacity)
        }
        Self.push(Double(status.processor.summary.sumUsed), to: &cpu)
        Self.push(status.memoryUsedPercent, to: &memory)
        Self.push(status.swapUsedPercent, to: &swap)
        Self.push(status.primaryDiskUsedPercent, to: &disk)
        Self.push(Double(status.system.totalProcs), to: &processes)
        Self.push(Double(status.totalReceivePerSecond), to: &receive)
        Self.push(Double(status.totalTransmitPerSecond), to: &transmit)
        Self.push(Double(status.physicalReceivePerSecond), to: &physicalReceive)
        Self.push(Double(status.physicalTransmitPerSecond), to: &physicalTransmit)
    }

    private static func push(_ value: Double, to list: inout [Double]) {
        list.append(value.isFinite ? value : 0)
        if list.count > capacity { list.removeFirst(list.count - capacity) }
    }
}

public extension ServerStatus {
    var totalReceivePerSecond: Int {
        network.elements.map(\.rxBytesPerSec).reduce(0, &+)
    }

    var totalTransmitPerSecond: Int {
        network.elements.map(\.txBytesPerSec).reduce(0, &+)
    }

    /// Physical interfaces when present, falling back to all interfaces.
    var physicalReceivePerSecond: Int {
        let physical = network.elements.filter { !NetworkFilter.isVirtual($0.device) }
        let source = physical.isEmpty ? network.elements : physical
        return source.map(\.rxBytesPerSec).reduce(0, &+)
    }

    var physicalTransmitPerSecond: Int {
        let physical = network.elements.filter { !NetworkFilter.isVirtual($0.device) }
        let source = physical.isEmpty ? network.elements : physical
        return source.map(\.txBytesPerSec).reduce(0, &+)
    }

    /// Memory readings are stored in kB on every platform.
    var memoryUsedKB: Double {
        Double(max(0, memory.memTotal - memory.memFree - memory.memCached - memory.memBuffers))
    }

    var memoryCacheKB: Double {
        Double(max(0, memory.memCached + memory.memBuffers))
    }

    var memoryUsedPercent: Double {
        guard memory.memTotal > 0 else { return 0 }
        return memoryUsedKB / Double(memory.memTotal) * 100
    }

    var swapUsedPercent: Double {
        guard memory.swapTotal > 0 else { return 0 }
        return min(max(memory.swapUsed * 100, 0), 100)
    }

    /// Root volume usage when present, otherwise the first reported volume.
    var primaryDiskUsedPercent: Double {
        let primary = fileSystem.elements.first(where: { $0.mountPoint == "/" }) ?? fileSystem.elements.first
        return Double(primary?.percent ?? 0)
    }

    /// CPUs: the reported count, else the per-core rows, else one.
    var cores: Int {
        if cpuCount > 0 { return cpuCount }
        return max(1, processor.cores.count)
    }

    var hasData: Bool {
        !system.hostname.isEmpty || memory.memTotal > 0
    }
}

public final class MonitorSession: ObservableObject, Identifiable, Equatable {
    public enum Phase: Equatable {
        case connecting
        case connected
        case failed(String)
        case closed
    }

    public let id = UUID()
    public let machine: RDMachine
    let identity: RDIdentity?
    /// Whether opening an authenticated connection updates the server record.
    /// Background readings never write to the store.
    private var recordsConnection: Bool

    public let status = ServerStatus()
    @Published public private(set) var phase: Phase = .connecting {
        didSet {
            #if DEBUG
                if phase != oldValue { Self.trace("\(machine.name) phase \(phase)") }
            #endif
        }
    }

    /// Updated right before `lastUpdate`, so observers redraw once per refresh
    /// instead of firing separate publishes for status, history, and timestamp.
    public private(set) var history = MonitorHistory()
    @Published public private(set) var lastUpdate: Date?
    /// True once SSH has authenticated repeatedly without returning usable
    /// shell metrics (for example SFTP-only or restricted-shell hosts).
    @Published public private(set) var metricsUnavailable = false
    public private(set) var isRefreshing = false

    private var shell: NSRemoteShell?
    private var updateTask: Task<Void, Never>?
    private var delayTask: Task<Void, Never>?
    private let backgroundSlots: BackgroundMonitorSlots?
    private var refreshRequested = false
    private static let signposter = OSSignposter(subsystem: "sb.moe.tamio", category: "BackgroundMonitor")
    @MainActor private var hasWarmShell = false

    /// Per-session serial queue: different servers still connect and poll in
    /// parallel, while operations on the same NSRemoteShell (connect, poll,
    /// command execution, and shutdown/destroyPermanently) never race.
    private let workQueue: DispatchQueue
    private let shutdownState = OSAllocatedUnfairLock(initialState: false)

    private struct PauseState: Sendable {
        var paused = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let pauseState = OSAllocatedUnfairLock(initialState: PauseState())
    private var isPaused: Bool { pauseState.withLock { $0.paused } }

    /// What the session reads each round. A monitor page reads everything;
    /// the quiet sessions behind the cards read the summary, and the whole
    /// while the inspector (which shows disk I/O, TCP and addresses) holds
    /// one open with `holdDetail`.
    @MainActor public var scope: ServerStatus.Scope {
        needsDetail ? .full : .summary
    }

    private var detailHolders: Int
    private var openMonitorNeedsDetail = false

    @MainActor private var needsDetail: Bool { detailHolders > 0 || openMonitorNeedsDetail }
    @MainActor private var isBackground: Bool { backgroundSlots != nil && !needsDetail }

    /// Has the session read every reading until the matching `releaseDetail`.
    @MainActor public func holdDetail() {
        let alreadyDetailed = needsDetail
        detailHolders += 1
        if !alreadyDetailed { wakeForScopeChange() }
    }

    @MainActor public func releaseDetail() {
        let alreadyDetailed = needsDetail
        detailHolders = max(0, detailHolders - 1)
        if alreadyDetailed, !needsDetail { wakeForScopeChange() }
    }

    @MainActor func setMonitorOpen(_ open: Bool, keepsDetail: Bool = false) {
        let alreadyDetailed = needsDetail
        recordsConnection = open
        openMonitorNeedsDetail = open && keepsDetail
        if alreadyDetailed != needsDetail { wakeForScopeChange() }
    }

    /// A target requested by the user is stale on the active cadence even
    /// when routine background reads are farther apart.
    @MainActor var needsFreshReading: Bool {
        guard let lastUpdate else { return true }
        let minimum = isBackground ? backgroundSlots?.activeRefreshInterval ?? 15 : 1
        return -lastUpdate.timeIntervalSinceNow >= Double(max(minimum, TamioStore.shared.workerMonitorInterval))
    }

    @MainActor func prioritizeRefreshIfNeeded() {
        guard !isRefreshing, !refreshRequested, !isPaused, needsFreshReading, !isShutDown else { return }
        if case .failed = phase { return } // A view reappearing should respect the connection retry delay.
        refreshRequested = true
        backgroundSlots?.prioritize(id)
        delayTask?.cancel()
    }

    /// Suspends polling without tearing down the SSH connection or discarding
    /// the last readings. Resuming wakes the loop immediately.
    @MainActor public func setPaused(_ paused: Bool) {
        let toResume: [CheckedContinuation<Void, Never>] = pauseState.withLock { state in
            state.paused = paused
            guard !paused else { return [] }
            let waiters = state.waiters
            state.waiters.removeAll()
            return waiters
        }
        if paused {
            backgroundSlots?.withdraw(id)
        } else {
            for waiter in toResume { waiter.resume() }
        }
    }

    private func waitWhilePaused() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = pauseState.withLock { state -> Bool in
                    if !state.paused || Task.isCancelled { return true }
                    state.waiters.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let toResume: [CheckedContinuation<Void, Never>] = pauseState.withLock { state in
                let waiters = state.waiters
                state.waiters.removeAll()
                return waiters
            }
            for waiter in toResume { waiter.resume() }
        }
    }

    /// Re-evaluates the current sleep deadline without forcing an immediate
    /// refresh when the app becomes active again or the refresh interval drops.
    @MainActor func reevaluateRefreshDelay() {
        delayTask?.cancel()
    }

    @MainActor private func wakeForScopeChange() {
        delayTask?.cancel()
        backgroundSlots?.withdraw(id)
    }

    public convenience init(machine: RDMachine, identity: RDIdentity?, recordsConnection: Bool = true, detailed: Bool = true) {
        self.init(machine: machine, identity: identity, recordsConnection: recordsConnection, detailed: detailed, backgroundSlots: nil)
    }

    init(machine: RDMachine, identity: RDIdentity?, recordsConnection: Bool, detailed: Bool, backgroundSlots: BackgroundMonitorSlots?) {
        self.machine = machine
        self.identity = identity
        self.recordsConnection = recordsConnection
        self.backgroundSlots = backgroundSlots
        detailHolders = detailed ? 1 : 0
        workQueue = DispatchQueue(label: "sb.moe.tamio.monitor.\(id.uuidString)")
        updateTask = Task { @MainActor [weak self] in
            await self?.updateLoop()
        }
    }

    #if DEBUG
        /// A session filled with sample readings that never connects, for checking
        /// layouts (menu bar popover, monitor page) without a server.
        public static func preview(machine: RDMachine) -> MonitorSession {
            MonitorSession(previewing: machine)
        }

        private init(previewing machine: RDMachine) {
            self.machine = machine
            identity = nil
            recordsConnection = false
            detailHolders = 1
            backgroundSlots = nil
            workQueue = DispatchQueue(label: "sb.moe.tamio.monitor.preview.\(id.uuidString)")
            let core = ServerStatus.ProcessPercentInfo(system: 6.2, user: 18.4, iowait: 1.1, nice: 0.3, sum: 26)
            var cores: [String: ServerStatus.ProcessPercentInfo] = [:]
            for index in 0 ..< 8 {
                let used = Float(13 + index * 6)
                cores["cpu\(index)"] = ServerStatus.ProcessPercentInfo(system: 4, user: used - 5, iowait: 1, nice: 0, sum: used)
            }
            status.processor = ServerStatus.ProcessorInfo(summary: core, cores: cores)
            status.memory = .init(total: 16_384_000, free: 3_100_000, buffers: 420_000, cached: 5_200_000, swapTotal: 4_096_000, swapFree: 3_500_000)
            status.system = .init(release: "Ubuntu 24.04.1 LTS", uptimeInSec: 1_728_000, hostname: "web-01",
                                  runningProcs: 3, totalProcs: 412, load1: 0.82, load5: 0.64, load15: 0.51)
            status.network = .init(elements: [
                .init(device: "eth0", rxBytesPerSec: 2_400_000, txBytesPerSec: 640_000),
                .init(device: "docker0", rxBytesPerSec: 81000, txBytesPerSec: 96000),
            ])
            status.fileSystem = .init(elements: [
                .init(mountPoint: "/", size: "98G", used: "41G", free: "52G", percent: 44),
                .init(mountPoint: "/data", size: "1.8T", used: "1.3T", free: "450G", percent: 74),
            ])
            phase = .connected
            for step in 0 ..< 40 {
                status.network = .init(elements: [
                    .init(device: "eth0", rxBytesPerSec: 1_600_000 + (step % 7) * 260_000, txBytesPerSec: 400_000 + (step % 5) * 90000),
                    .init(device: "docker0", rxBytesPerSec: 81000, txBytesPerSec: 96000),
                ])
                history.record(status, at: Date().addingTimeInterval(Double(step - 39) * 3))
            }
            lastUpdate = Date()
        }
    #endif

    public static func == (lhs: MonitorSession, rhs: MonitorSession) -> Bool {
        lhs.id == rhs.id
    }

    @MainActor public var refreshInterval: Int {
        let minimum = isBackground ? backgroundSlots?.minimumRefreshInterval ?? 15 : 1
        return max(minimum, TamioStore.shared.workerMonitorInterval)
    }

    @MainActor private func updateLoop() async {
        var failures = 0
        var emptyRounds = 0
        var priority = BackgroundMonitorSlots.Priority.firstReading
        while !Task.isCancelled {
            await waitWhilePaused()
            if Task.isCancelled { break }
            let slots = isBackground ? backgroundSlots : nil
            if let slots {
                if hasWarmShell {
                    await onWorker { self.closeShell() }
                    hasWarmShell = false
                    if Task.isCancelled || !isBackground || isPaused { continue }
                }
                guard await slots.acquire(for: id, priority: refreshRequested ? .requested : priority) else { continue }
                if Task.isCancelled || !isBackground || isPaused {
                    slots.release()
                    continue
                }
            }

            let scope = scope
            let timeout = max(10, Double(TamioStore.shared.workerMonitorInterval) * 2)
            let background = slots != nil
            isRefreshing = true
            let round = await onWorker { self.poll(scope: scope, timeout: timeout, background: background) }
            isRefreshing = false
            slots?.release()
            if Task.isCancelled { break }
            refreshRequested = false
            priority = .routine
            var retryDelay = 0
            switch round {
            case .cancelled:
                if metricsUnavailable { metricsUnavailable = false }
                phase = .closed
                return
            case let .failed(message):
                hasWarmShell = false
                failures += 1
                if metricsUnavailable { metricsUnavailable = false }
                let failed = Phase.failed(message)
                if phase != failed { phase = failed }
                retryDelay = min(30, 5 * failures)
            case let .connected(read, opened, banner):
                hasWarmShell = !background && read
                failures = 0
                if phase != .connected { phase = .connected }
                if opened, !background, recordsConnection { recordConnection(banner: banner) }
                if read {
                    emptyRounds = 0
                    if metricsUnavailable { metricsUnavailable = false }
                    let now = Date()
                    history.record(status, at: now)
                    lastUpdate = now
                } else {
                    emptyRounds += 1
                    if emptyRounds >= 2, !status.hasData, !metricsUnavailable {
                        metricsUnavailable = true
                    }
                    retryDelay = emptyRounds == 1 ? 1 : min(30, 5 * (emptyRounds - 1))
                }
            }
            let finished = ContinuousClock.now
            // Recheck after a wake: the app may have lost focus during a
            // shorter foreground sleep, or a visible card may need us now.
            while !Task.isCancelled, !refreshRequested, background == isBackground, scope == self.scope {
                let delay = retryDelay == 0 ? refreshInterval : max(isBackground ? refreshInterval : 0, retryDelay)
                let deadline = finished.advanced(by: .seconds(delay))
                guard ContinuousClock.now < deadline else { break }
                let sleeper = Task<Void, Never> { try? await Task.sleep(until: deadline, clock: .continuous) }
                delayTask = sleeper
                await sleeper.value
                delayTask = nil
            }
        }
        phase = .closed
    }

    @MainActor private func recordConnection(banner: String?) {
        let store = TamioStore.shared
        var machine = store.machineGroup[machine.id]
        guard machine.isNotPlaceholder() else { return }
        machine.lastBanner = banner ?? machine.lastBanner
        machine.lastConnection = Date()
        store.machineGroup[machine.id] = machine
    }

    private enum RoundResult: Sendable {
        case cancelled
        case failed(String)
        case connected(read: Bool, opened: Bool, banner: String?)
    }

    /// Parked summary sessions keep their readings without owning a shell.
    /// An on-screen monitor can reuse an authenticated shell across rounds.
    private func poll(scope: ServerStatus.Scope, timeout: Double, background: Bool) -> RoundResult {
        guard !isShutDown else { return .cancelled }
        let shell = shell ?? NSRemoteShell.configured(for: machine, timeout: TamioStore.shared.workerTimeoutNumber)
        self.shell = shell
        let opened = !(shell.isConnected && shell.isAuthenticated)
        if opened {
            if background { Self.signposter.emitEvent("Background connection attempt") }
            // Foreground reconnects reset statics and take an immediate 1s
            // sample pair; background summary polls close the shell after each
            // round, so keeping a recent baseline avoids repeating `/bin/sleep 1`
            // and static probes on every routine check.
            if !background {
                status.resetSessionStatics()
            }
            let outcome = shell.connectAndAuthenticate(
                identity: identity,
                autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth,
                for: machine
            )
            guard outcome == .success else {
                status.resetSessionStatics()
                let error = shell.hostKeyRefusal ?? shell.getLastError() ?? String(localized: "Unable to connect or authenticate")
                closeShell()
                return .failed(error)
            }
            if background { Self.signposter.emitEvent("Background authenticated") }
        }
        let banner = opened && !background ? shell.remoteBanner : nil
        let read = !isShutDown && status.requestInfoAndWait(with: shell, timeout: timeout, scope: scope)
        if background, read { Self.signposter.emitEvent("Background summary read") }
        if !read { status.resetSessionStatics() }
        if background || !read { closeShell() }
        #if DEBUG
            Self.trace("\(machine.name) round \(read ? "read" : "empty")")
        #endif
        return .connected(read: read, opened: opened, banner: banner)
    }

    private func closeShell() {
        guard let shell else { return }
        self.shell = nil
        shell.requestDisconnectAndWait()
        shell.destroyPermanently()
    }

    #if DEBUG
        /// Debug builds started with TAMIO_TRACE=<file> append the loop's
        /// steps to that file.
        static func trace(_ message: String) {
            guard let path = ProcessInfo.processInfo.environment["TAMIO_TRACE"], let handle = FileHandle(forWritingAtPath: path) else { return }
            handle.seekToEndOfFile()
            handle.write(Data("\(Date().timeIntervalSince1970) \(message)\n".utf8))
            handle.closeFile()
        }
    #endif

    /// Finish on main after the queued status update so the history and
    /// `lastUpdate` describe the new snapshot.
    private func onWorker<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            workQueue.async {
                let result = work()
                DispatchQueue.main.async { continuation.resume(returning: result) }
            }
        }
    }

    private var isShutDown: Bool {
        shutdownState.withLock { $0 }
    }

    /// Runs a detail query over the authenticated shell. A cached status can
    /// already be visible while the foreground shell is still reconnecting.
    @MainActor public func run(_ command: String, timeout: Double = 15) async -> String? {
        guard phase == .connected, !isShutDown, !Task.isCancelled else { return nil }
        // Hold detail for the duration of the command so a child view's `.task`
        // running before its parent's `.onAppear { holdDetail() }` still wakes
        // the foreground shell instead of bailing out while `isBackground`.
        holdDetail()
        defer { releaseDetail() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while !isBackground, phase == .connected, !isShutDown, !Task.isCancelled {
            if hasWarmShell {
                return await onWorker {
                    guard !self.isShutDown, let shell = self.shell, shell.isConnected, shell.isAuthenticated else { return nil }
                    return ServerStatus.downloadResultFrom(shell: shell, command: command, timeout: timeout)
                }
            }
            guard ContinuousClock.now < deadline else { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    @MainActor public func shutdown() {
        let shouldShutdown = shutdownState.withLock { already -> Bool in
            if already { return false }
            already = true
            return true
        }
        guard shouldShutdown else { return }
        updateTask?.cancel()
        setPaused(false)
        wakeForScopeChange()
        workQueue.async { self.closeShell() }
    }
}

/// Owns the open monitors of the app. Main thread, like the views and
/// menu bar items that show the sessions.
@MainActor
public final class MonitorCenter: ObservableObject {
    public static let shared = MonitorCenter()

    @Published public private(set) var sessions: [MonitorSession] = []

    private init() {}

    public enum BeginError: LocalizedError {
        case malformedMachine

        public var errorDescription: String? {
            switch self {
            case .malformedMachine: String(localized: "This server's details could not be read.")
            }
        }
    }

    public func session(for machine: RDMachine.ID) -> MonitorSession? {
        sessions.first { $0.machine.id == machine }
    }

    public func session(withID id: MonitorSession.ID) -> MonitorSession? {
        sessions.first { $0.id == id }
    }

    /// Returns the running monitor for the server, or starts one.
    @discardableResult
    public func begin(for machineID: RDMachine.ID, keepsDetailWhileOpen: Bool = true) throws -> MonitorSession {
        if let existing = session(for: machineID) { return existing }
        let machine = TamioStore.shared.machineGroup[machineID]
        guard machine.isNotPlaceholder() else { throw BeginError.malformedMachine }
        let session = LiveStatusCenter.shared.openSession(for: machine)
        session.setMonitorOpen(true, keepsDetail: keepsDetailWhileOpen)
        sessions.append(session)
        TamioStore.shared.storeRecentIfNeeded(from: machineID)
        return session
    }

    public func end(_ id: MonitorSession.ID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions.remove(at: index)
        session.setMonitorOpen(false)
        LiveStatusCenter.shared.sync()
    }

    public func setPaused(_ paused: Bool) {
        for session in sessions { session.setPaused(paused) }
    }

    public func closeAll() {
        guard !sessions.isEmpty else { return }
        let open = sessions
        sessions = []
        for session in open { session.setMonitorOpen(false) }
        LiveStatusCenter.shared.sync()
    }
}

/// Published state changes on the main thread only and the shell is used on
/// the session's own queue, so a session may be handed between them.
extension MonitorSession: @unchecked Sendable {}
