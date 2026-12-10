//
//  LiveStatus.swift
//  MachineStatusView
//
//  Keeps every saved server's status current for the server cards and the
//  Servers table using a bounded set of background connections. A server's
//  cards and its open monitor share one session and its cached readings.
//

import Combine
import Foundation
import TamioModule

@MainActor
public final class LiveStatusCenter: ObservableObject {
    public static let shared = LiveStatusCenter()

    /// Settings › General: whether servers show live status.
    public static let enabledKey = "sb.moe.tamio.liveStatus"

    @Published public private(set) var sessions: [RDMachine.ID: MonitorSession] = [:]
    @Published public var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            sync()
        }
    }

    /// What each session was started from, to restart it when the server's
    /// address, user or credentials change.
    private var startedFrom: [RDMachine.ID: Fingerprint] = [:]
    /// Temporary leases for servers queried over MCP while the main window is closed.
    private var leasedUntil: [RDMachine.ID: Date] = [:]
    private var leaseTimer: Task<Void, Never>?
    private var windowVisible = true
    private var paused = false
    private var cancellables = Set<AnyCancellable>()
    private let slots = BackgroundMonitorSlots(limit: 6)

    private struct Fingerprint: Equatable {
        let address: String
        let port: String
        let username: String
        let identity: String?
        let secret: String
        let withoutCredentials: Bool
        let proxyCommand: String?
        let jumpHosts: [RDMachine.ID]
        let agentSocket: String?
        let publicKey: String?

        init(_ machine: RDMachine, _ identity: RDIdentity?) {
            address = machine.remoteAddress
            port = machine.remotePort
            username = machine.loginUsername(with: identity)
            self.identity = machine.associatedIdentity
            secret = (identity?.password ?? "") + (identity?.privateKey ?? "")
            withoutCredentials = machine.signsInWithoutCredentials
            proxyCommand = machine.proxyCommand
            jumpHosts = machine.jumpHostIDs
            agentSocket = identity?.agentSocket
            publicKey = identity?.publicKey
        }
    }

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Starts following the store; call once at launch.
    public func start() {
        let store = TamioStore.shared
        store.$machineGroup
            .combineLatest(store.$identityGroup)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in self?.sync() }
            .store(in: &cancellables)
        store.$monitorInterval
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                for session in self.sessions.values {
                    session.reevaluateRefreshDelay()
                }
            }
            .store(in: &cancellables)
        sync()
    }

    /// Pauses background polling while the main window is closed, and resumes
    /// it when the window comes back.
    public func setWindowVisible(_ visible: Bool) {
        guard windowVisible != visible else { return }
        windowVisible = visible
        sync()
    }

    /// An open Mac window still shows cached readings when another app is active.
    public func setApplicationActive(_ active: Bool) {
        slots.setApplicationActive(active)
        if active {
            // Recompute sleep deadlines so sessions parked on the longer
            // inactive cadence switch back to the active interval.
            for session in sessions.values {
                session.reevaluateRefreshDelay()
            }
        }
    }

    /// Suspends polling on existing sessions without closing them or discarding
    /// their cached readings (used on iOS background/foreground switches so
    /// returning to the app never flashes every card back to "Connecting…").
    public func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        for session in sessions.values {
            session.setPaused(paused)
        }
    }

    /// The one session that provides both cached and foreground status.
    public func session(for machine: RDMachine.ID) -> MonitorSession? {
        sessions[machine]
    }

    func openSession(for machine: RDMachine) -> MonitorSession {
        if let existing = sessions[machine.id] { return existing }
        let session = makeSession(for: machine)
        sessions[machine.id] = session
        return session
    }

    /// Starts temporary background sessions for `machineIDs` when the main
    /// window is closed. Missing or stale readings move ahead of routine polls
    /// while still sharing the background connection limit.
    public func lease(_ machineIDs: [RDMachine.ID], ttl: TimeInterval = 60) {
        guard isEnabled else { return }
        if !windowVisible {
            let store = TamioStore.shared
            let expiry = Date().addingTimeInterval(ttl)
            for id in machineIDs where Self.canFollow(store.machineGroup[id]) {
                leasedUntil[id] = expiry
            }
            scheduleLeaseSweep()
            sync()
        }
        for id in machineIDs { sessions[id]?.prioritizeRefreshIfNeeded() }
    }

    /// Returns a session with fresh readings, waking a temporary background
    /// session when the main window is closed and MCP asks for metrics.
    public func requestSession(for machineID: RDMachine.ID, ttl: TimeInterval = 60) async -> MonitorSession? {
        if let open = MonitorCenter.shared.session(for: machineID), open.status.hasData, !isEnabled || !open.needsFreshReading {
            return open
        }
        lease([machineID], ttl: ttl)
        guard let session = session(for: machineID) else { return nil }
        guard session.needsFreshReading else { return session }
        let previous = session.lastUpdate
        for _ in 0 ..< 60 {
            if Task.isCancelled { break }
            if session.lastUpdate != previous { return session }
            switch session.phase {
            case .failed, .closed: return session.status.hasData ? session : nil
            case .connecting, .connected: break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return session.status.hasData ? session : nil
    }

    private func scheduleLeaseSweep() {
        leaseTimer?.cancel()
        guard let next = leasedUntil.values.min() else { return }
        leaseTimer = Task { @MainActor [weak self] in
            // Add a small margin so clock skew between ContinuousClock and Date
            // does not wake slightly before expiry and reschedule immediately.
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.25))
            guard let self, !Task.isCancelled else { return }
            self.sync()
            self.scheduleLeaseSweep()
        }
    }

    /// Whether a server can be followed: it has a password or key to sign in
    /// with, or signs in with neither.
    public static func canFollow(_ machine: RDMachine) -> Bool {
        machine.isNotPlaceholder() && (machine.signsInWithoutCredentials || TamioStore.shared.associatedIdentity(for: machine) != nil)
    }

    #if DEBUG
        /// Made-up readings for every server, so a benchmark draws the cards
        /// as they are with live status: the gauges, not a line of text.
        public func installPreviews() {
            previewing = true
            for machine in TamioStore.shared.machineGroup.machines {
                sessions[machine.id] = .preview(machine: machine)
            }
        }

        private var previewing = false
    #endif

    func sync() {
        #if DEBUG
            if previewing { return }
        #endif
        let now = Date()
        leasedUntil = leasedUntil.filter { $0.value > now }
        let store = TamioStore.shared
        let allFollowable = store.machineGroup.machines.filter(Self.canFollow)
        let wanted: [RDMachine]
        if windowVisible, isEnabled {
            wanted = allFollowable
        } else if isEnabled, !leasedUntil.isEmpty {
            wanted = allFollowable.filter { leasedUntil[$0.id] != nil }
        } else {
            wanted = []
        }
        let openIDs = Set(MonitorCenter.shared.sessions.map(\.machine.id))
        let wantedIDs = Set(wanted.map(\.id)).union(openIDs)
        slots.setFleetSize(wantedIDs.count)
        var nextSessions = sessions
        for (id, session) in sessions where !wantedIDs.contains(id) {
            session.shutdown()
            nextSessions[id] = nil
            startedFrom[id] = nil
        }
        for machine in wanted where !openIDs.contains(machine.id) {
            let identity = store.associatedIdentity(for: machine)
            if nextSessions[machine.id] != nil, startedFrom[machine.id] == Fingerprint(machine, identity) { continue }
            nextSessions[machine.id]?.shutdown()
            nextSessions[machine.id] = makeSession(for: machine)
        }
        if nextSessions != sessions {
            sessions = nextSessions
        }
    }

    private func makeSession(for machine: RDMachine) -> MonitorSession {
        let identity = TamioStore.shared.associatedIdentity(for: machine)
        startedFrom[machine.id] = Fingerprint(machine, identity)
        let session = MonitorSession(
            machine: machine, identity: identity, recordsConnection: false, detailed: false, backgroundSlots: slots
        )
        if paused { session.setPaused(true) }
        return session
    }
}

/// Which interfaces carry the server's own traffic, for the rates the cards
/// and tables add up.
public enum NetworkFilter {
    /// Loopback, containers, bridges and tunnels: not the server's own traffic.
    public static func isVirtual(_ device: String) -> Bool {
        let prefixes = ["lo", "docker", "veth", "br-", "virbr", "vmnet", "tun", "tap", "wg", "utun", "gif", "stf", "anpi", "awdl", "llw", "bridge", "cni", "flannel", "cali", "kube"]
        return prefixes.contains { device.hasPrefix($0) }
    }
}
