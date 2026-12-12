//
//  TransferQueue.swift
//  TamioModule
//
//  Every file transfer of the SFTP page: uploads, downloads, and copies from
//  one server to another (through a temporary folder on this Mac). Each job
//  has a connection of its own, two run at a time, and browsing never waits
//  for them. Folders go whole, with what is in them.
//

import Darwin
import Foundation
import NSRemoteShell

@MainActor
public final class TransferQueue: ObservableObject {
    public static let shared = TransferQueue()

    @Published public private(set) var jobs: [TransferJob] = []
    /// Called on the main thread when a job ends, with the folder it wrote
    /// to, so the panes showing it reload.
    public var onFinish: ((TransferJob) -> Void)?

    public static let concurrent = 2

    public var active: [TransferJob] { jobs.filter { $0.state == .queued || $0.state == .running } }

    /// Overall progress of the jobs not yet done, 0…1.
    public var overallFraction: Double {
        let running = active
        let total = running.map(\.totalBytes).reduce(0, +)
        guard total > 0 else { return 0 }
        return Double(running.map(\.doneBytes).reduce(0, +)) / Double(total)
    }

    public func enqueue(_ job: TransferJob) {
        jobs.append(job)
        pump()
    }

    public func cancel(_ job: TransferJob) {
        job.cancel()
        if job.state == .queued { job.state = .cancelled }
        objectWillChange.send()
        pump()
    }

    public func retry(_ job: TransferJob) {
        guard job.state == .failed || job.state == .cancelled else { return }
        let again = TransferJob(
            direction: job.direction,
            sources: job.sources,
            from: job.from,
            to: job.to,
            destination: job.destination,
            collision: job.collision,
            useSudoFrom: job.useSudoFrom,
            sudoPasswordFrom: job.sudoPasswordFrom,
            useSudoTo: job.useSudoTo,
            sudoPasswordTo: job.sudoPasswordTo
        )
        jobs.removeAll { $0.id == job.id }
        enqueue(again)
    }

    public func clearFinished() {
        jobs.removeAll { $0.state == .done || $0.state == .cancelled }
    }

    /// Starts what may run. A job's state is its own, so the queue says when
    /// one starts or ends: what shows the queue redraws then, not with every
    /// byte of progress.
    private func pump() {
        let running = jobs.filter { $0.state == .running }.count
        for job in jobs.filter({ $0.state == .queued }).prefix(max(0, Self.concurrent - running)) {
            objectWillChange.send()
            job.state = .running
            Task {
                await job.run()
                objectWillChange.send()
                onFinish?(job)
                pump()
            }
        }
    }
}

@MainActor
public final class TransferJob: ObservableObject, Identifiable {
    public enum Direction: Sendable {
        case upload
        case download
        case relay
    }

    public enum State: Sendable {
        case queued, running, done, failed, cancelled
    }

    /// What the job does with an item of the same name already in the
    /// destination. The user picks it before the job is queued; the job
    /// applies it to what is there when it runs.
    public enum Collision: Sendable {
        /// The copy takes its place: a file overwrites the one there, and a
        /// folder is merged into the folder there. When one is a file and the
        /// other a folder, the one there is removed first (to the Trash, on
        /// this Mac).
        case replace
        /// The copy gets a name not yet taken, as in Finder: "notes 2.txt".
        case keepBoth
        /// The item is left out.
        case skip
    }

    public let id = UUID()
    public let direction: Direction
    /// Paths on the side the files come from.
    public let sources: [String]
    /// The server files come from (download, relay), and go to (upload, relay).
    public let from: RDMachine?
    public let to: RDMachine?
    /// The folder they go into.
    public let destination: String
    public let collision: Collision
    public let useSudoFrom: Bool
    public let sudoPasswordFrom: String?
    public let useSudoTo: Bool
    public let sudoPasswordTo: String?

    @Published public internal(set) var state: State = .queued
    @Published public private(set) var currentFile = ""
    @Published public private(set) var doneBytes: Int64 = 0
    @Published public private(set) var totalBytes: Int64 = 0
    @Published public private(set) var bytesPerSecond = 0
    @Published public private(set) var error: String?
    @Published public private(set) var finishedFiles = 0

    private let continueFlag = ContinueFlag()

    public init(
        direction: Direction,
        sources: [String],
        from: RDMachine?,
        to: RDMachine?,
        destination: String,
        collision: Collision = .replace,
        useSudoFrom: Bool = false,
        sudoPasswordFrom: String? = nil,
        useSudoTo: Bool = false,
        sudoPasswordTo: String? = nil
    ) {
        self.direction = direction
        self.sources = sources
        self.from = from
        self.to = to
        self.destination = destination
        self.collision = collision
        self.useSudoFrom = useSudoFrom
        self.sudoPasswordFrom = sudoPasswordFrom
        self.useSudoTo = useSudoTo
        self.sudoPasswordTo = sudoPasswordTo
    }

    public var title: String {
        let names = sources.map { ($0 as NSString).lastPathComponent }
        let what = names.count == 1 ? names[0] : String(localized: "\(names.count) items")
        let server = to?.name ?? String(localized: "server")
        switch direction {
        case .upload: return String(localized: "\(what) → \(server)")
        case .download:
            #if os(macOS)
                return String(localized: "\(what) → this Mac")
            #else
                return String(localized: "\(what) → this device")
            #endif
        case .relay: return String(localized: "\(what) → \(server)")
        }
    }

    public var fraction: Double {
        totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : (state == .done ? 1 : 0)
    }

    /// Seconds left at the current speed, nil when unknown.
    public var secondsLeft: Double? {
        guard bytesPerSecond > 0, totalBytes > doneBytes else { return nil }
        return Double(totalBytes - doneBytes) / Double(bytesPerSecond)
    }

    func cancel() {
        continueFlag.stop()
    }

    final class ContinueFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var going = true
        private var activeShells: [ObjectIdentifier: NSRemoteShell] = [:]

        var value: Bool {
            lock.lock()
            defer { lock.unlock() }
            return going
        }

        func register(_ shell: NSRemoteShell) {
            lock.lock()
            let alreadyStopped = !going
            if !alreadyStopped {
                activeShells[ObjectIdentifier(shell)] = shell
            }
            lock.unlock()
            if alreadyStopped {
                nonisolated(unsafe) let target = shell
                DispatchQueue.global(qos: .userInitiated).async {
                    target.requestDisconnectAndWait()
                }
            }
        }

        func unregister(_ shell: NSRemoteShell) {
            lock.lock()
            activeShells.removeValue(forKey: ObjectIdentifier(shell))
            lock.unlock()
        }

        func stop() {
            lock.lock()
            going = false
            let shells = Array(activeShells.values)
            activeShells.removeAll()
            lock.unlock()
            // Actively disconnect running worker shells so stalled poll()/read()
            // calls unblock immediately instead of waiting for stall timeout.
            for shell in shells {
                nonisolated(unsafe) let target = shell
                DispatchQueue.global(qos: .userInitiated).async {
                    target.requestDisconnectAndWait()
                }
            }
        }
    }

    /// What each file's progress reports, folded into the job's totals: the
    /// bytes of finished files plus those of the current one.
    final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var finished: Int64 = 0
        private var current: Int64 = 0
        private var lastFile = ""

        func update(file: String, completed: Int64) -> Int64 {
            lock.lock(); defer { lock.unlock() }
            if file != lastFile, !lastFile.isEmpty { finished += current; current = 0 }
            lastFile = file
            current = completed
            return finished + current
        }

        func finishFile(name: String, totalBytes: Int64) -> Int64 {
            lock.lock(); defer { lock.unlock() }
            if name == lastFile {
                finished += max(totalBytes, current)
                current = 0
                lastFile = ""
            } else {
                finished += totalBytes
            }
            return finished
        }
    }

    /// Computes smoothed bytes/sec over a short rolling window so parallel
    /// transfers and packet-loss recoveries report responsive live speeds.
    final class RollingSpeedMeter: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [(time: TimeInterval, bytes: Int64)] = []
        private let window: TimeInterval = 3.0

        func record(totalBytes: Int64, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
            lock.lock()
            defer { lock.unlock() }
            samples.append((now, totalBytes))
            while samples.count > 2, now - samples[0].time > window {
                samples.removeFirst()
            }
            guard let first = samples.first, now - first.time > 0.05 else { return 0 }
            let deltaBytes = max(0, totalBytes - first.bytes)
            return Int(Double(deltaBytes) / (now - first.time))
        }
    }

    func run() async {
        let job = self
        let sources = sources
        let destination = destination
        let flag = continueFlag
        let direction = direction
        let collision = collision
        let from = from.map { ($0, TamioStore.shared.associatedIdentity(for: $0)) }
        let to = to.map { ($0, TamioStore.shared.associatedIdentity(for: $0)) }
        let useSudoFrom = useSudoFrom
        let sudoPasswordFrom = sudoPasswordFrom
        let useSudoTo = useSudoTo
        let sudoPasswordTo = sudoPasswordTo
        let timeout = TamioStore.shared.timeoutNumber
        let report: @Sendable (String, Int64, Int64, Int) -> Void = { file, done, total, speed in
            Task { @MainActor in
                job.currentFile = file
                job.doneBytes = done
                if total > job.totalBytes { job.totalBytes = total }
                job.bytesPerSecond = speed
            }
        }
        let failure: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let timeoutSeconds = timeout.doubleValue
                @Sendable func open(_ side: (RDMachine, RDIdentity?), useSudo: Bool, sudoPassword: String?) -> (NSRemoteShell?, String?) {
                    let (machine, identity) = side
                    let shell = NSRemoteShell.configured(for: machine, timeout: NSNumber(value: timeoutSeconds))
                    flag.register(shell)
                    let outcome = shell.connectAndAuthenticate(identity: identity, autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth, for: machine)
                    guard outcome == .success else {
                        flag.unregister(shell)
                        let reason = outcome == .connectFailed ? shell.getLastError() : nil
                        shell.requestDisconnectAndWait()
                        shell.destroyPermanently()
                        return (nil, shell.hostKeyRefusal ?? reason ?? String(localized: "Could not connect to \(machine.name)."))
                    }
                    if useSudo {
                        guard shell.requestConnectPrivilegedFileTransfer(withSudoPassword: sudoPassword) else {
                            let err = shell.getLastFileTransferError() ?? String(localized: "Could not start privileged SFTP on \(machine.name).")
                            flag.unregister(shell)
                            shell.requestDisconnectAndWait()
                            shell.destroyPermanently()
                            return (nil, err)
                        }
                    } else {
                        shell.requestConnectFileTransferAndWait()
                        guard shell.isConnectedFileTransfer else {
                            let err = shell.getLastError() ?? String(localized: "\(machine.name) does not offer SFTP.")
                            flag.unregister(shell)
                            shell.requestDisconnectAndWait()
                            shell.destroyPermanently()
                            return (nil, err)
                        }
                    }
                    return (shell, nil)
                }
                @Sendable func close(_ shell: NSRemoteShell?) {
                    guard let shell else { return }
                    flag.unregister(shell)
                    shell.requestDisconnectAndWait()
                    shell.destroyPermanently()
                }
                let tally = Tally()
                let progress: NSRemoteFileTransferProgressBlock = { file, progress, speed in
                    let done = tally.update(file: file, completed: progress.completedUnitCount)
                    report((file as NSString).lastPathComponent, done, done - progress.completedUnitCount + progress.totalUnitCount, speed)
                }
                /// Downloads a single regular file into a `.tamio-part` staging file with
                /// resume manifest support, chunk-level retry on transient disconnects, and
                /// adaptive parallel streams for large files.
                func downloadRegularFile(
                    remotePath: String,
                    localTarget: String,
                    fileInfo: NSRemoteFile,
                    primaryShell: NSRemoteShell,
                    side: (RDMachine, RDIdentity?),
                    useSudo: Bool,
                    sudoPassword: String?
                ) -> String? {
                    let fileSize = fileInfo.size?.int64Value ?? -1
                    guard fileSize > 0 else {
                        // Empty or unknown-size files use the standard single-stream path.
                        if primaryShell.requestDownload(fromFileAndWait: remotePath, toLocalPath: localTarget, onProgress: progress, withContinuationHandler: { flag.value }) {
                            return nil
                        }
                        return flag.value ? (primaryShell.getLastFileTransferError() ?? String(localized: "\((remotePath as NSString).lastPathComponent) could not be downloaded.")) : nil
                    }

                    let (machine, _) = side
                    let constrainedPath = !machine.jumpHostIDs.isEmpty || !machine.proxyCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let plan = ChunkedDownloadPlan.make(
                        fileSize: fileSize,
                        maxStreams: constrainedPath ? 2 : 4
                    )
                    let partPaths = PartialDownloadManifest.paths(forTarget: localTarget)
                    let modifiedTimestamp = fileInfo.modificationDate?.timeIntervalSince1970
                    let existingManifest = PartialDownloadManifest.loadIfMatching(
                        manifestPath: partPaths.manifest,
                        partPath: partPaths.part,
                        remotePath: remotePath,
                        totalBytes: fileSize,
                        modifiedTimestamp: modifiedTimestamp,
                        chunkSize: plan.chunkSize
                    )
                    let completedSet: Set<Int>
                    if let existingManifest {
                        completedSet = Set(existingManifest.completedChunks)
                    } else {
                        try? FileManager.default.removeItem(atPath: partPaths.part)
                        try? FileManager.default.removeItem(atPath: partPaths.manifest)
                        completedSet = []
                    }

                    // Ensure parent directory and staging file exist without truncating resumed bytes.
                    let parentDir = (localTarget as NSString).deletingLastPathComponent
                    try? FileManager.default.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                    let fd = Darwin.open(partPaths.part, O_WRONLY | O_CREAT, 0o644)
                    guard fd >= 0 else {
                        return String(localized: "\((localTarget as NSString).lastPathComponent) could not be created locally.")
                    }
                    Darwin.close(fd)

                    let remainingChunks = plan.chunks.filter { !completedSet.contains($0.index) }
                    let initialDoneBytes = plan.chunks
                        .filter { completedSet.contains($0.index) }
                        .reduce(Int64(0)) { $0 + $1.length }
                    let displayName = (remotePath as NSString).lastPathComponent
                    let speedMeter = RollingSpeedMeter()
                    let queue = ChunkWorkQueue(
                        chunks: remainingChunks,
                        completedIndices: completedSet,
                        completedBytes: initialDoneBytes,
                        totalBytes: fileSize,
                        remotePath: remotePath,
                        modifiedTimestamp: modifiedTimestamp,
                        chunkSize: plan.chunkSize,
                        manifestPath: partPaths.manifest
                    )
                    if initialDoneBytes > 0 {
                        let done = tally.update(file: remotePath, completed: initialDoneBytes)
                        report(displayName, done, done - initialDoneBytes + fileSize, 0)
                    }

                    if !remainingChunks.isEmpty {
                        let streamCount = min(plan.streamCount, remainingChunks.count)
                        let group = DispatchGroup()
                        let workerQueue = DispatchQueue(label: "sb.moe.tamio.sftp.chunks", attributes: .concurrent)

                        nonisolated(unsafe) let primary = primaryShell
                        for workerIndex in 0 ..< streamCount {
                            group.enter()
                            workerQueue.async {
                                defer { group.leave() }
                                // Stagger extra SSH handshakes slightly so servers with tight
                                // MaxStartups do not drop a burst of simultaneous connections.
                                if workerIndex > 0 {
                                    Thread.sleep(forTimeInterval: Double(workerIndex) * 0.15)
                                }
                                guard flag.value else { return }

                                var workerShell: NSRemoteShell?
                                let ownsShell = workerIndex > 0
                                if workerIndex == 0 {
                                    workerShell = primary
                                } else {
                                    let (opened, _) = open(side, useSudo: useSudo, sudoPassword: sudoPassword)
                                    // Extra streams are opportunistic: if the server refuses extra
                                    // sessions, exit cleanly so surviving workers finish all chunks.
                                    guard let opened else { return }
                                    workerShell = opened
                                }
                                defer {
                                    if ownsShell { close(workerShell) }
                                }

                                while flag.value {
                                    guard let chunk = queue.claimNext(shouldContinue: { flag.value }) else { break }

                                    if let current = workerShell, !(current.isConnected && current.isAuthenticated && current.isConnectedFileTransfer) {
                                        if ownsShell {
                                            close(current)
                                            workerShell = nil
                                        } else {
                                            current.requestDisconnectAndWait()
                                        }
                                    }

                                    if workerShell == nil || !(workerShell!.isConnected && workerShell!.isConnectedFileTransfer) {
                                        if !ownsShell, let primary = workerShell {
                                            let outcome = primary.connectAndAuthenticate(
                                                identity: side.1,
                                                autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth,
                                                for: side.0
                                            )
                                            var sftpOK = false
                                            if outcome == .success {
                                                if useSudo {
                                                    sftpOK = primary.requestConnectPrivilegedFileTransfer(withSudoPassword: sudoPassword)
                                                } else {
                                                    primary.requestConnectFileTransferAndWait()
                                                    sftpOK = primary.isConnectedFileTransfer
                                                }
                                            }
                                            if !sftpOK {
                                                let err = primary.getLastFileTransferError() ?? primary.getLastError() ?? String(localized: "Could not reconnect to \(side.0.name).")
                                                queue.fail(chunk, error: err)
                                                Thread.sleep(forTimeInterval: 1.0)
                                                continue
                                            }
                                        } else {
                                            let (reopened, err) = open(side, useSudo: useSudo, sudoPassword: sudoPassword)
                                            guard let reopened else {
                                                queue.requeueWithoutPenalty(chunk, fallbackError: err)
                                                return
                                            }
                                            workerShell = reopened
                                        }
                                    }

                                    guard let activeShell = workerShell else { return }
                                    let ok = activeShell.requestDownloadRange(
                                        fromFileAndWait: remotePath,
                                        toLocalPath: partPaths.part,
                                        offset: UInt64(chunk.offset),
                                        length: UInt64(chunk.length),
                                        onProgress: { chunkBytes in
                                            let fileDone = queue.updateInFlight(chunkIndex: chunk.index, bytes: chunkBytes)
                                            let done = tally.update(file: remotePath, completed: fileDone)
                                            let speed = speedMeter.record(totalBytes: fileDone)
                                            report(displayName, done, done - fileDone + fileSize, speed)
                                        },
                                        withContinuationHandler: { flag.value && !queue.hasAborted }
                                    )

                                    if ok {
                                        let fileDone = queue.markCompleted(chunk)
                                        let done = tally.update(file: remotePath, completed: fileDone)
                                        let speed = speedMeter.record(totalBytes: fileDone)
                                        report(displayName, done, done - fileDone + fileSize, speed)
                                    } else {
                                        if !flag.value { break }
                                        let err = activeShell.getLastFileTransferError()
                                            ?? activeShell.getLastError()
                                            ?? String(localized: "\(displayName) could not be downloaded.")
                                        let shouldRetry = queue.fail(chunk, error: err)
                                        if !shouldRetry { break }
                                        Thread.sleep(forTimeInterval: 1.0)
                                    }
                                }
                            }
                        }
                        group.wait()
                    }

                    if !flag.value {
                        // User cancelled: remove staging files cleanly.
                        try? FileManager.default.removeItem(atPath: partPaths.part)
                        try? FileManager.default.removeItem(atPath: partPaths.manifest)
                        return nil
                    }

                    guard queue.isComplete else {
                        // Keep `.tamio-part` and manifest on disk so Retry resumes from completed chunks.
                        return queue.lastError ?? String(localized: "\(displayName) could not be downloaded.")
                    }

                    // Atomically promote verified `.tamio-part` into the final target path.
                    _ = Darwin.truncate(partPaths.part, off_t(fileSize))
                    try? FileManager.default.removeItem(atPath: partPaths.manifest)
                    if Darwin.rename(partPaths.part, localTarget) != 0 {
                        try? FileManager.default.removeItem(atPath: localTarget)
                        do {
                            try FileManager.default.moveItem(atPath: partPaths.part, toPath: localTarget)
                        } catch {
                            return error.localizedDescription
                        }
                    }
                    let finalDone = tally.finishFile(name: remotePath, totalBytes: fileSize)
                    report(displayName, finalDone, finalDone, speedMeter.record(totalBytes: fileSize))
                    return nil
                }
                switch direction {
                case .upload:
                    guard let to else { return continuation.resume(returning: String(localized: "No server to upload to.")) }
                    let (shell, error) = open(to, useSudo: useSudoTo, sudoPassword: sudoPasswordTo)
                    defer { close(shell) }
                    guard let shell else { return continuation.resume(returning: error) }
                    var existing = TransferPlacement.remoteNames(in: destination, on: shell)
                    for source in sources where flag.value {
                        var isDirectory: ObjCBool = false
                        FileManager.default.fileExists(atPath: source, isDirectory: &isDirectory)
                        guard let place = TransferPlacement.place((source as NSString).lastPathComponent, isDirectory: isDirectory.boolValue, among: &existing, collision) else { continue }
                        let target = (destination as NSString).appendingPathComponent(place.name)
                        if place.clearing, !TransferPlacement.removeRemote(target, on: shell) {
                            return continuation.resume(returning: String(localized: "\(place.name) could not be replaced."))
                        }
                        if !isDirectory.boolValue, collision == .replace, !place.clearing, let prior = shell.requestFileInfo(at: target), !prior.isDirectory {
                            // Stage to a sibling temporary file and atomically rename into place so an interrupted
                            // upload never corrupts the previous remote file.
                            let tempName = ".tamio-tmp-\(UUID().uuidString.prefix(12))"
                            let tempRemote = (destination as NSString).appendingPathComponent(tempName)
                            guard shell.requestUpload(forFileAndWait: source, toDirectory: destination, named: tempName, onProgress: progress, withContinuationHandler: { flag.value }) else {
                                _ = shell.requestDelete(forFileAndWait: tempRemote, withProgressBlock: { _ in }, withContinuationHandler: { true })
                                return continuation.resume(returning: flag.value ? (shell.getLastFileTransferError() ?? String(localized: "\((source as NSString).lastPathComponent) could not be uploaded.")) : nil)
                            }
                            let priorMode = UInt(prior.permissions & 0o7777)
                            if priorMode != 0 { _ = shell.requestSetPermissionsAndWait(priorMode, atPath: tempRemote) }
                            if !shell.requestRenameFileAndWait(tempRemote, withNewPath: target) {
                                _ = shell.requestDelete(forFileAndWait: tempRemote, withProgressBlock: { _ in }, withContinuationHandler: { true })
                                if !shell.requestUpload(forFileAndWait: source, toDirectory: destination, named: place.name, onProgress: progress, withContinuationHandler: { flag.value }) {
                                    return continuation.resume(returning: flag.value ? (shell.getLastFileTransferError() ?? String(localized: "\((source as NSString).lastPathComponent) could not be uploaded.")) : nil)
                                }
                                if priorMode != 0 { _ = shell.requestSetPermissionsAndWait(priorMode, atPath: target) }
                            }
                            continue
                        }
                        if !shell.requestUpload(forFileAndWait: source, toDirectory: destination, named: place.name, onProgress: progress, withContinuationHandler: { flag.value }) {
                            return continuation.resume(returning: flag.value ? (shell.getLastFileTransferError() ?? String(localized: "\((source as NSString).lastPathComponent) could not be uploaded.")) : nil)
                        }
                    }
                    continuation.resume(returning: nil)
                case .download:
                    guard let from else { return continuation.resume(returning: String(localized: "No server to download from.")) }
                    let (shell, error) = open(from, useSudo: useSudoFrom, sudoPassword: sudoPasswordFrom)
                    defer { close(shell) }
                    guard let shell else { return continuation.resume(returning: error) }
                    var existing = TransferPlacement.localNames(in: destination)
                    for source in sources where flag.value {
                        let fileInfo = shell.requestFileInfo(at: source)
                        let isDirectory = fileInfo?.isDirectory ?? false
                        guard let place = TransferPlacement.place((source as NSString).lastPathComponent, isDirectory: isDirectory, among: &existing, collision) else { continue }
                        let target = (destination as NSString).appendingPathComponent(place.name)
                        if place.clearing, !TransferPlacement.removeLocal(target) {
                            return continuation.resume(returning: String(localized: "\(place.name) could not be replaced."))
                        }
                        if !isDirectory, let fileInfo {
                            if let err = downloadRegularFile(
                                remotePath: source,
                                localTarget: target,
                                fileInfo: fileInfo,
                                primaryShell: shell,
                                side: from,
                                useSudo: useSudoFrom,
                                sudoPassword: sudoPasswordFrom
                            ) {
                                return continuation.resume(returning: err)
                            }
                        } else if !shell.requestDownload(fromFileAndWait: source, toLocalPath: target, onProgress: progress, withContinuationHandler: { flag.value }) {
                            return continuation.resume(returning: flag.value ? (shell.getLastFileTransferError() ?? String(localized: "\((source as NSString).lastPathComponent) could not be downloaded.")) : nil)
                        }
                    }
                    continuation.resume(returning: nil)
                case .relay:
                    guard let from, let to else { return continuation.resume(returning: String(localized: "Two servers are needed.")) }
                    let staging = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-relay-\(UUID().uuidString)")
                    try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: staging) }
                    let (source, sourceError) = open(from, useSudo: useSudoFrom, sudoPassword: sudoPasswordFrom)
                    defer { close(source) }
                    guard let source else { return continuation.resume(returning: sourceError) }
                    let (target, targetError) = open(to, useSudo: useSudoTo, sudoPassword: sudoPasswordTo)
                    defer { close(target) }
                    guard let target else { return continuation.resume(returning: targetError) }
                    var existing = TransferPlacement.remoteNames(in: destination, on: target)
                    for path in sources where flag.value {
                        let fileInfo = source.requestFileInfo(at: path)
                        let isDirectory = fileInfo?.isDirectory ?? false
                        guard let place = TransferPlacement.place((path as NSString).lastPathComponent, isDirectory: isDirectory, among: &existing, collision) else { continue }
                        // Staged under the name it takes on the target, which
                        // the upload keeps.
                        let local = staging.appendingPathComponent(place.name).path
                        defer { try? FileManager.default.removeItem(atPath: local) }
                        if !isDirectory, let fileInfo {
                            if let err = downloadRegularFile(
                                remotePath: path,
                                localTarget: local,
                                fileInfo: fileInfo,
                                primaryShell: source,
                                side: from,
                                useSudo: useSudoFrom,
                                sudoPassword: sudoPasswordFrom
                            ) {
                                return continuation.resume(returning: err)
                            }
                            if !flag.value { break }
                        } else {
                            guard source.requestDownload(fromFileAndWait: path, toLocalPath: local, onProgress: progress, withContinuationHandler: { flag.value }) else {
                                return continuation.resume(returning: flag.value ? (source.getLastFileTransferError() ?? String(localized: "\((path as NSString).lastPathComponent) could not be read.")) : nil)
                            }
                        }
                        // Only once the copy is in hand, so a failed read
                        // leaves what is there alone.
                        if place.clearing, !TransferPlacement.removeRemote((destination as NSString).appendingPathComponent(place.name), on: target) {
                            return continuation.resume(returning: String(localized: "\(place.name) could not be replaced."))
                        }
                        guard target.requestUpload(forFileAndWait: local, toDirectory: destination, onProgress: progress, withContinuationHandler: { flag.value }) else {
                            return continuation.resume(returning: flag.value ? (target.getLastFileTransferError() ?? String(localized: "\((path as NSString).lastPathComponent) could not be written.")) : nil)
                        }
                    }
                    continuation.resume(returning: nil)
                }
            }
        }
        bytesPerSecond = 0
        finishedFiles = sources.count
        if !continueFlag.value {
            state = .cancelled
        } else if let failure {
            error = failure
            state = .failed
        } else {
            if totalBytes == 0 { totalBytes = max(doneBytes, 1); doneBytes = totalBytes }
            doneBytes = totalBytes
            state = .done
        }
    }
}

/// Where each item of a transfer goes in its destination folder, given what
/// is already there and the job's `Collision`.
public enum TransferPlacement {
    /// The name `name` takes among `existing` (names in the destination, true
    /// for folders), nil to leave it out; `clearing` when what is there must
    /// be removed first. The name is added to `existing`, so a later item of
    /// the same job sees it.
    static func place(
        _ name: String, isDirectory: Bool, among existing: inout [String: Bool], _ collision: TransferJob.Collision
    ) -> (name: String, clearing: Bool)? {
        guard let there = existing[name] else {
            existing[name] = isDirectory
            return (name, false)
        }
        switch collision {
        case .skip:
            return nil
        case .replace:
            existing[name] = isDirectory
            return (name, there != isDirectory)
        case .keepBoth:
            let free = freeName(for: name, isDirectory: isDirectory, taken: Set(existing.keys))
            existing[free] = isDirectory
            return (free, false)
        }
    }

    /// "notes.txt" becomes "notes 2.txt", then "notes 3.txt", as Finder names
    /// a copy kept beside the original; a folder keeps its dots whole.
    public static func freeName(for name: String, isDirectory: Bool, taken: Set<String>) -> String {
        let ext = isDirectory ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }

    static func remoteNames(in folder: String, on shell: NSRemoteShell) -> [String: Bool] {
        var names: [String: Bool] = [:]
        for file in shell.requestFileList(at: folder) ?? [] where file.name != "." && file.name != ".." {
            names[file.name] = file.isDirectory
        }
        return names
    }

    static func localNames(in folder: String) -> [String: Bool] {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var names: [String: Bool] = [:]
        for item in items {
            names[item.lastPathComponent] = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        }
        return names
    }

    static func removeRemote(_ path: String, on shell: NSRemoteShell) -> Bool {
        shell.requestDelete(forFileAndWait: path, withProgressBlock: { _ in }, withContinuationHandler: { true })
    }

    /// To the Trash on macOS; removed directly on iOS where local storage has no Trash.
    static func removeLocal(_ path: String) -> Bool {
        #if os(macOS)
            (try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)) != nil
        #else
            (try? FileManager.default.removeItem(atPath: path)) != nil
        #endif
    }

    /// Copies from one local folder to another: replaces send what was there
    /// to the Trash on macOS (or remove it on iOS).
    public static func copyLocally(_ paths: [String], into folder: String, _ collision: TransferJob.Collision) throws {
        var existing = localNames(in: folder)
        for path in paths {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            let name = (path as NSString).lastPathComponent
            let taken = existing[name] != nil
            guard let place = place(name, isDirectory: isDirectory.boolValue, among: &existing, collision) else { continue }
            let target = (folder as NSString).appendingPathComponent(place.name)
            // Replacing an item with itself would only delete it.
            if target == path { continue }
            if taken, collision == .replace {
                #if os(macOS)
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: target), resultingItemURL: nil)
                #else
                    try FileManager.default.removeItem(atPath: target)
                #endif
            }
            try FileManager.default.copyItem(atPath: path, toPath: target)
        }
    }
}

/// One file or folder from a server, fetched on its own connection: what a
/// drag out to Finder asks for once it is dropped.
public enum RemoteFetch {
    /// Downloads `path` from `machine` into `folder`, on a background queue,
    /// and calls back with the local copy, or nil.
    public static func download(
        _ path: String, from machine: RDMachine, into folder: URL,
        completion: @escaping @Sendable (URL?) -> Void
    ) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        let identity = TamioStore.shared.associatedIdentity(for: machine)
        let timeout = TamioStore.shared.timeoutNumber
        let autoIdentities = TamioStore.shared.workerIdentitiesForAutoAuth
        nonisolated(unsafe) let report = progress
        DispatchQueue.global(qos: .userInitiated).async {
            let shell = NSRemoteShell.configured(for: machine, timeout: timeout)
            defer {
                shell.requestDisconnectAndWait()
                shell.destroyPermanently()
            }
            guard shell.connectAndAuthenticate(identity: identity, autoIdentities: autoIdentities, for: machine) == .success else {
                return completion(nil)
            }
            shell.requestConnectFileTransferAndWait()
            guard shell.isConnectedFileTransfer else { return completion(nil) }
            let target = folder.appendingPathComponent((path as NSString).lastPathComponent)
            let done = shell.requestDownload(fromFileAndWait: path, toLocalPath: target.path, onProgress: { _, step, _ in
                if step.totalUnitCount > 0 { report.completedUnitCount = Int64(Double(step.completedUnitCount) / Double(step.totalUnitCount) * 100) }
            }, withContinuationHandler: { !report.isCancelled })
            completion(done ? target : nil)
        }
        return progress
    }
}
