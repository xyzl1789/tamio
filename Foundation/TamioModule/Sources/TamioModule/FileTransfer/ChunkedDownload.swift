//
//  ChunkedDownload.swift
//  TamioModule
//
//  Planning, persistence, and work-stealing coordination for resumable and
//  multi-stream SFTP downloads. Large files split into byte-range chunks so
//  lossy links gain parallel TCP congestion windows and completed chunks
//  survive disconnects across retries.
//

import Foundation

public struct ChunkedDownloadPlan: Equatable, Sendable {
    public struct Chunk: Equatable, Sendable {
        public let index: Int
        public let offset: Int64
        public let length: Int64

        public init(index: Int, offset: Int64, length: Int64) {
            self.index = index
            self.offset = offset
            self.length = length
        }
    }

    /// Files below this size use a single stream to avoid extra SSH handshakes.
    public static let parallelThreshold: Int64 = 4 * 1024 * 1024

    public let fileSize: Int64
    public let chunkSize: Int64
    public let streamCount: Int
    public let chunks: [Chunk]

    public static func make(fileSize: Int64, maxStreams: Int = 4) -> ChunkedDownloadPlan {
        guard fileSize > 0 else {
            return ChunkedDownloadPlan(fileSize: 0, chunkSize: 0, streamCount: 1, chunks: [])
        }
        let clampedMax = max(1, maxStreams)
        if fileSize < parallelThreshold || clampedMax == 1 {
            return ChunkedDownloadPlan(
                fileSize: fileSize,
                chunkSize: fileSize,
                streamCount: 1,
                chunks: [Chunk(index: 0, offset: 0, length: fileSize)]
            )
        }
        let chunkSize: Int64
        if fileSize < 16 * 1024 * 1024 {
            chunkSize = 1 * 1024 * 1024
        } else if fileSize < 128 * 1024 * 1024 {
            chunkSize = 2 * 1024 * 1024
        } else {
            chunkSize = 4 * 1024 * 1024
        }
        var chunks: [Chunk] = []
        var offset: Int64 = 0
        var index = 0
        while offset < fileSize {
            let length = min(chunkSize, fileSize - offset)
            chunks.append(Chunk(index: index, offset: offset, length: length))
            offset += length
            index += 1
        }
        let streams = max(1, min(clampedMax, chunks.count))
        return ChunkedDownloadPlan(fileSize: fileSize, chunkSize: chunkSize, streamCount: streams, chunks: chunks)
    }
}

public struct PartialDownloadManifest: Codable, Equatable, Sendable {
    public var remotePath: String
    public var totalBytes: Int64
    public var modifiedTimestamp: Double?
    public var chunkSize: Int64
    public var completedChunks: [Int]

    public init(
        remotePath: String,
        totalBytes: Int64,
        modifiedTimestamp: Double?,
        chunkSize: Int64,
        completedChunks: [Int]
    ) {
        self.remotePath = remotePath
        self.totalBytes = totalBytes
        self.modifiedTimestamp = modifiedTimestamp
        self.chunkSize = chunkSize
        self.completedChunks = completedChunks
    }

    /// Staging and manifest paths next to `target` so final promotion is an atomic same-FS rename.
    public static func paths(forTarget target: String) -> (part: String, manifest: String) {
        let dir = (target as NSString).deletingLastPathComponent
        let name = (target as NSString).lastPathComponent
        let part = (dir as NSString).appendingPathComponent(".\(name).tamio-part")
        return (part, part + ".json")
    }

    public static func loadIfMatching(
        manifestPath: String,
        partPath: String,
        remotePath: String,
        totalBytes: Int64,
        modifiedTimestamp: Double?,
        chunkSize: Int64
    ) -> PartialDownloadManifest? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: partPath),
              fm.fileExists(atPath: manifestPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
              var manifest = try? JSONDecoder().decode(PartialDownloadManifest.self, from: data)
        else {
            return nil
        }
        guard manifest.remotePath == remotePath,
              manifest.totalBytes == totalBytes,
              manifest.chunkSize == chunkSize,
              chunkSize > 0
        else {
            return nil
        }
        switch (manifest.modifiedTimestamp, modifiedTimestamp) {
        case (nil, nil):
            break
        case let (lhs?, rhs?):
            guard abs(lhs - rhs) <= 1.0 else { return nil }
        default:
            return nil
        }
        let totalChunks = Int((totalBytes + chunkSize - 1) / chunkSize)
        manifest.completedChunks = Array(Set(manifest.completedChunks.filter { $0 >= 0 && $0 < totalChunks })).sorted()
        return manifest
    }

    public func save(to manifestPath: String) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: URL(fileURLWithPath: manifestPath), options: .atomic)
    }
}

/// Thread-safe work-stealing queue for chunked downloads. Idle workers wait
/// while peer chunks are still in flight so a requeued chunk is always picked
/// up by any surviving healthy worker.
final class ChunkWorkQueue: @unchecked Sendable {
    static let maxAttemptsPerChunk = 4

    private let condition = NSCondition()
    private var pending: [ChunkedDownloadPlan.Chunk]
    private var inFlightIndices: Set<Int> = []
    private var inFlightBytes: [Int: Int64] = [:]
    private var attempts: [Int: Int] = [:]
    private var completedIndices: Set<Int>
    private var completedBytes: Int64
    private let totalChunkCount: Int
    private let totalBytes: Int64
    private let remotePath: String
    private let modifiedTimestamp: Double?
    private let chunkSize: Int64
    private let manifestPath: String
    private var aborted = false
    private var _lastError: String?

    init(
        chunks: [ChunkedDownloadPlan.Chunk],
        completedIndices: Set<Int>,
        completedBytes: Int64,
        totalBytes: Int64,
        remotePath: String,
        modifiedTimestamp: Double?,
        chunkSize: Int64,
        manifestPath: String
    ) {
        pending = chunks
        self.completedIndices = completedIndices
        self.completedBytes = completedBytes
        totalChunkCount = completedIndices.count + chunks.count
        self.totalBytes = totalBytes
        self.remotePath = remotePath
        self.modifiedTimestamp = modifiedTimestamp
        self.chunkSize = chunkSize
        self.manifestPath = manifestPath
    }

    var hasAborted: Bool {
        condition.lock()
        defer { condition.unlock() }
        return aborted
    }

    var isComplete: Bool {
        condition.lock()
        defer { condition.unlock() }
        return completedIndices.count == totalChunkCount
    }

    var lastError: String? {
        condition.lock()
        defer { condition.unlock() }
        return _lastError
    }

    /// Claims the next pending chunk, or waits briefly if peers still have
    /// chunks in flight (so a transient failure by a peer is stolen immediately).
    func claimNext(shouldContinue: () -> Bool = { true }) -> ChunkedDownloadPlan.Chunk? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if aborted || !shouldContinue() { return nil }
            if !pending.isEmpty {
                let next = pending.removeFirst()
                inFlightIndices.insert(next.index)
                inFlightBytes[next.index] = 0
                return next
            }
            if inFlightIndices.isEmpty {
                return nil
            }
            condition.wait(until: Date(timeIntervalSinceNow: 0.2))
        }
    }

    func updateInFlight(chunkIndex: Int, bytes: Int64) -> Int64 {
        condition.lock()
        defer { condition.unlock() }
        inFlightBytes[chunkIndex] = max(0, bytes)
        return min(totalBytes, completedBytes + inFlightBytes.values.reduce(0, +))
    }

    func markCompleted(_ chunk: ChunkedDownloadPlan.Chunk) -> Int64 {
        condition.lock()
        inFlightIndices.remove(chunk.index)
        inFlightBytes.removeValue(forKey: chunk.index)
        if completedIndices.insert(chunk.index).inserted {
            completedBytes += chunk.length
        }
        let snapshot = PartialDownloadManifest(
            remotePath: remotePath,
            totalBytes: totalBytes,
            modifiedTimestamp: modifiedTimestamp,
            chunkSize: chunkSize,
            completedChunks: completedIndices.sorted()
        )
        let totalDone = min(totalBytes, completedBytes + inFlightBytes.values.reduce(0, +))
        condition.broadcast()
        condition.unlock()

        snapshot.save(to: manifestPath)
        return totalDone
    }

    /// Records a failed chunk attempt; returns true when requeued for retry,
    /// false once retries are exhausted (which aborts the transfer).
    @discardableResult
    func fail(_ chunk: ChunkedDownloadPlan.Chunk, error: String) -> Bool {
        condition.lock()
        inFlightIndices.remove(chunk.index)
        inFlightBytes.removeValue(forKey: chunk.index)
        _lastError = error
        let count = (attempts[chunk.index] ?? 0) + 1
        attempts[chunk.index] = count
        let canRetry = count < Self.maxAttemptsPerChunk
        if canRetry {
            pending.append(chunk)
        } else {
            aborted = true
        }
        condition.broadcast()
        condition.unlock()
        return canRetry
    }

    /// Returns a chunk to the queue without counting against its retry budget
    /// when an opportunistic extra worker gives up reconnecting.
    func requeueWithoutPenalty(_ chunk: ChunkedDownloadPlan.Chunk, fallbackError: String?) {
        condition.lock()
        inFlightIndices.remove(chunk.index)
        inFlightBytes.removeValue(forKey: chunk.index)
        if _lastError == nil { _lastError = fallbackError }
        pending.insert(chunk, at: 0)
        condition.broadcast()
        condition.unlock()
    }
}
