//
//  ChunkedDownloadTests.swift
//  TamioModuleTests
//

import Foundation
import NSRemoteShell
@testable import TamioModule
import XCTest

final class ChunkedDownloadTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tamio-chunked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testPlanUsesSingleStreamBelowThreshold() {
        let plan = ChunkedDownloadPlan.make(fileSize: 2 * 1024 * 1024, maxStreams: 4)
        XCTAssertEqual(plan.streamCount, 1)
        XCTAssertEqual(plan.chunks.count, 1)
        XCTAssertEqual(plan.chunks[0], .init(index: 0, offset: 0, length: 2 * 1024 * 1024))
    }

    func testPlanSplitsMediumAndLargeFilesAcrossParallelStreams() {
        // 36 MiB archive (matches lossy-link transfer scenario): 2 MiB chunks across 4 streams.
        let thirtySixMB: Int64 = 36 * 1024 * 1024 + 512
        let plan = ChunkedDownloadPlan.make(fileSize: thirtySixMB, maxStreams: 4)
        XCTAssertEqual(plan.chunkSize, 2 * 1024 * 1024)
        XCTAssertEqual(plan.streamCount, 4)
        XCTAssertEqual(plan.chunks.count, 19)
        XCTAssertEqual(plan.chunks.first?.offset, 0)
        XCTAssertEqual(plan.chunks.last?.length, 512)
        XCTAssertEqual(plan.chunks.reduce(Int64(0)) { $0 + $1.length }, thirtySixMB)

        // Constrained jump/proxy path caps streams at 2.
        let constrained = ChunkedDownloadPlan.make(fileSize: thirtySixMB, maxStreams: 2)
        XCTAssertEqual(constrained.streamCount, 2)

        // Very large file uses 4 MiB chunks.
        let large = ChunkedDownloadPlan.make(fileSize: 200 * 1024 * 1024, maxStreams: 4)
        XCTAssertEqual(large.chunkSize, 4 * 1024 * 1024)
        XCTAssertEqual(large.chunks.count, 50)
    }

    func testPartialManifestMatchesUnchangedFileAndRejectsStaleMetadata() throws {
        let target = root.appendingPathComponent("backup.tar.gz").path
        let paths = PartialDownloadManifest.paths(forTarget: target)
        try Data(repeating: 0xAB, count: 64).write(to: URL(fileURLWithPath: paths.part))

        let manifest = PartialDownloadManifest(
            remotePath: "/var/backups/backup.tar.gz",
            totalBytes: 10 * 1024 * 1024,
            modifiedTimestamp: 1_700_000_000.0,
            chunkSize: 1 * 1024 * 1024,
            completedChunks: [3, 0, 3, -1, 99]
        )
        manifest.save(to: paths.manifest)

        let loaded = PartialDownloadManifest.loadIfMatching(
            manifestPath: paths.manifest,
            partPath: paths.part,
            remotePath: "/var/backups/backup.tar.gz",
            totalBytes: 10 * 1024 * 1024,
            modifiedTimestamp: 1_700_000_000.5,
            chunkSize: 1 * 1024 * 1024
        )
        XCTAssertEqual(loaded?.completedChunks, [0, 3])

        // Size change invalidates resume.
        XCTAssertNil(PartialDownloadManifest.loadIfMatching(
            manifestPath: paths.manifest,
            partPath: paths.part,
            remotePath: "/var/backups/backup.tar.gz",
            totalBytes: 10 * 1024 * 1024 + 1,
            modifiedTimestamp: 1_700_000_000.0,
            chunkSize: 1 * 1024 * 1024
        ))

        // Remote mtime change invalidates resume.
        XCTAssertNil(PartialDownloadManifest.loadIfMatching(
            manifestPath: paths.manifest,
            partPath: paths.part,
            remotePath: "/var/backups/backup.tar.gz",
            totalBytes: 10 * 1024 * 1024,
            modifiedTimestamp: 1_700_000_050.0,
            chunkSize: 1 * 1024 * 1024
        ))

        // Missing `.tamio-part` invalidates resume.
        try FileManager.default.removeItem(atPath: paths.part)
        XCTAssertNil(PartialDownloadManifest.loadIfMatching(
            manifestPath: paths.manifest,
            partPath: paths.part,
            remotePath: "/var/backups/backup.tar.gz",
            totalBytes: 10 * 1024 * 1024,
            modifiedTimestamp: 1_700_000_000.0,
            chunkSize: 1 * 1024 * 1024
        ))
    }

    func testWorkQueueStealsRequeuedChunksAndPersistsProgress() throws {
        let target = root.appendingPathComponent("archive.tar.gz").path
        let paths = PartialDownloadManifest.paths(forTarget: target)
        try Data().write(to: URL(fileURLWithPath: paths.part))

        let plan = ChunkedDownloadPlan.make(fileSize: 6 * 1024 * 1024, maxStreams: 4)
        let queue = ChunkWorkQueue(
            chunks: plan.chunks,
            completedIndices: [],
            completedBytes: 0,
            totalBytes: plan.fileSize,
            remotePath: "/tmp/archive.tar.gz",
            modifiedTimestamp: 1_700_000_000.0,
            chunkSize: plan.chunkSize,
            manifestPath: paths.manifest
        )

        let first = try XCTUnwrap(queue.claimNext())
        let second = try XCTUnwrap(queue.claimNext())
        XCTAssertEqual(first.index, 0)
        XCTAssertEqual(second.index, 1)

        // Simulate transient failure on chunk 0, then opportunistic worker requeue on chunk 1.
        XCTAssertTrue(queue.fail(first, error: "operation timed out"))
        queue.requeueWithoutPenalty(second, fallbackError: "connection dropped")

        // Next claims must pick up the requeued chunks and finish every chunk.
        var finished = 0
        while let chunk = queue.claimNext() {
            _ = queue.updateInFlight(chunkIndex: chunk.index, bytes: chunk.length / 2)
            _ = queue.markCompleted(chunk)
            finished += 1
        }
        XCTAssertEqual(finished, plan.chunks.count)
        XCTAssertTrue(queue.isComplete)

        let saved = PartialDownloadManifest.loadIfMatching(
            manifestPath: paths.manifest,
            partPath: paths.part,
            remotePath: "/tmp/archive.tar.gz",
            totalBytes: plan.fileSize,
            modifiedTimestamp: 1_700_000_000.0,
            chunkSize: plan.chunkSize
        )
        XCTAssertEqual(saved?.completedChunks, Array(0 ..< plan.chunks.count))
    }

    func testWorkQueueAbortsAfterMaxAttempts() throws {
        let target = root.appendingPathComponent("broken.bin").path
        let paths = PartialDownloadManifest.paths(forTarget: target)
        let chunk = ChunkedDownloadPlan.Chunk(index: 0, offset: 0, length: 1024)
        let queue = ChunkWorkQueue(
            chunks: [chunk],
            completedIndices: [],
            completedBytes: 0,
            totalBytes: 1024,
            remotePath: "/tmp/broken.bin",
            modifiedTimestamp: nil,
            chunkSize: 1024,
            manifestPath: paths.manifest
        )

        for attempt in 1 ... ChunkWorkQueue.maxAttemptsPerChunk {
            let claimed = try XCTUnwrap(queue.claimNext())
            let canRetry = queue.fail(claimed, error: "attempt \(attempt) failed")
            XCTAssertEqual(canRetry, attempt < ChunkWorkQueue.maxAttemptsPerChunk)
        }
        XCTAssertTrue(queue.hasAborted)
        XCTAssertFalse(queue.isComplete)
        XCTAssertNil(queue.claimNext())
    }

    func testTransientConnectTimeoutClassification() {
        XCTAssertTrue(NSRemoteShell.isTransientConnectTimeout("Connection to 203.0.113.10:22 timed out."))
        XCTAssertTrue(NSRemoteShell.isTransientConnectTimeout("SSH handshake with 203.0.113.10:22 timed out."))
        XCTAssertFalse(NSRemoteShell.isTransientConnectTimeout("Connection refused by 203.0.113.10:22."))
        XCTAssertFalse(NSRemoteShell.isTransientConnectTimeout("Could not resolve bad.invalid."))
        XCTAssertFalse(NSRemoteShell.isTransientConnectTimeout("The server's host key was not accepted."))
        XCTAssertFalse(NSRemoteShell.isTransientConnectTimeout(nil))
    }

    func testDeferredFileTransferContextStartsIdleWithoutProgress() {
        _ = TamioStore.shared
        let context = FileTransferContext(
            machine: RDMachine(remoteAddress: "10.0.0.1", remotePort: "22", name: "alpha", group: ""),
            autoConnect: false
        )
        XCTAssertEqual(context.connectionPhase, .idle)
        XCTAssertFalse(context.isProgressRunning)
        XCTAssertFalse(context.connected)
    }
}
