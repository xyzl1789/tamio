//
//  ZmodemEngine.swift
//  TamioModule
//
//  Pure-Swift Zmodem (rz/sz) protocol engine (#15).
//  - Detects **\x18B00 (ZRQINIT -> sz download) and **\x18B01 (ZRINIT -> rz upload)
//    directly from the lossless raw SSH byte stream.
//  - Supports ZHEX, ZBIN (CRC-16), and ZBIN32 (CRC-32) frames with full ZDLE escaping.
//  - Never blocks the SSH event loop while waiting for Open/Save panels.
//

import Foundation

public enum ZmodemDirection: String, Sendable {
    case upload
    case download
}

public struct ZmodemTransferState: Equatable, Sendable {
    public let id: UUID
    public let direction: ZmodemDirection
    public var filename: String
    public var bytesTransferred: Int64
    public var totalBytes: Int64?
    public var status: Status
    public var errorMessage: String?

    public enum Status: Equatable, Sendable {
        case waitingForUser
        case transferring
        case completed
        case cancelled
        case failed
    }

    public var progress: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1.0, max(0.0, Double(bytesTransferred) / Double(totalBytes)))
    }

    public init(
        id: UUID = UUID(),
        direction: ZmodemDirection,
        filename: String,
        bytesTransferred: Int64 = 0,
        totalBytes: Int64? = nil,
        status: Status = .waitingForUser,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.direction = direction
        self.filename = filename
        self.bytesTransferred = bytesTransferred
        self.totalBytes = totalBytes
        self.status = status
        self.errorMessage = errorMessage
    }
}

public enum ZmodemCRC {
    /// CCITT CRC-16 (poly 0x1021, init 0) as specified by ZMODEM.
    public static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0 ..< 8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    private static let crc32Table: [UInt32] = {
        (0 ..< 256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0 ..< 8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    /// IEEE CRC-32 (init 0xFFFFFFFF, final XOR 0xFFFFFFFF) as specified by ZMODEM.
    public static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

public enum ZmodemFrameType: UInt8, Sendable {
    case zrqinit = 0x00
    case zrinit = 0x01
    case zsinit = 0x02
    case zack = 0x03
    case zfile = 0x04
    case zskip = 0x05
    case znak = 0x06
    case zabort = 0x07
    case zfin = 0x08
    case zrpos = 0x09
    case zdata = 0x0A
    case zeof = 0x0B
    case zferr = 0x0C
    case zcrc = 0x0D
    case zchallenge = 0x0E
    case zcompl = 0x0F
    case zcan = 0x10
    case zfreecnt = 0x11
    case zcommand = 0x12
    case zstderr = 0x13
}

public enum ZmodemCodec {
    public static let zpad: UInt8 = 0x2A   // '*'
    public static let zdle: UInt8 = 0x18   // Ctrl+X
    public static let zbin: UInt8 = 0x41   // 'A'
    public static let zhex: UInt8 = 0x42   // 'B'
    public static let zbin32: UInt8 = 0x43 // 'C'

    public static let zcrce: UInt8 = 0x68 // 'h' end of frame, header follows
    public static let zcrcg: UInt8 = 0x69 // 'i' keep going, no ack
    public static let zcrcq: UInt8 = 0x6A // 'j' keep going, ack expected
    public static let zcrcw: UInt8 = 0x6B // 'k' end of frame, ack expected

    public static let canSequence: [UInt8] = Array(repeating: 0x18, count: 8) + Array(repeating: 0x08, count: 8)
    public static let overAndOut: [UInt8] = [0x4F, 0x4F] // "OO"

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    public static func encodeHexHeader(_ type: ZmodemFrameType, data: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)) -> Data {
        let payload: [UInt8] = [type.rawValue, data.0, data.1, data.2, data.3]
        let crc = ZmodemCRC.crc16(payload)
        let full = payload + [UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)]
        var out: [UInt8] = [zpad, zpad, zdle, zhex]
        out.reserveCapacity(out.count + full.count * 2 + 3)
        for byte in full {
            out.append(hexDigits[Int(byte >> 4)])
            out.append(hexDigits[Int(byte & 0x0F)])
        }
        out.append(0x0D)
        out.append(0x8A)
        if type != .zfin && type != .zack {
            out.append(0x11) // XON
        }
        return Data(out)
    }

    public static func encodeBin32Header(_ type: ZmodemFrameType, data: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)) -> Data {
        let payload: [UInt8] = [type.rawValue, data.0, data.1, data.2, data.3]
        let crc = ZmodemCRC.crc32(payload)
        let full = payload + [
            UInt8(crc & 0xFF),
            UInt8((crc >> 8) & 0xFF),
            UInt8((crc >> 16) & 0xFF),
            UInt8((crc >> 24) & 0xFF),
        ]
        var out: [UInt8] = [zpad, zdle, zbin32]
        out.append(contentsOf: escapeZDLE(full))
        return Data(out)
    }

    public static func encodeBin16Header(_ type: ZmodemFrameType, data: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)) -> Data {
        let payload: [UInt8] = [type.rawValue, data.0, data.1, data.2, data.3]
        let crc = ZmodemCRC.crc16(payload)
        let full = payload + [UInt8((crc >> 8) & 0xFF), UInt8(crc & 0xFF)]
        var out: [UInt8] = [zpad, zdle, zbin]
        out.append(contentsOf: escapeZDLE(full))
        return Data(out)
    }

    public static func encodeSubpacket(_ data: [UInt8], frameEnd: UInt8, useCRC32: Bool) -> Data {
        var out = escapeZDLE(data)
        out.append(zdle)
        out.append(frameEnd)
        if useCRC32 {
            let crc = ZmodemCRC.crc32(data + [frameEnd])
            out.append(contentsOf: escapeZDLE([
                UInt8(crc & 0xFF),
                UInt8((crc >> 8) & 0xFF),
                UInt8((crc >> 16) & 0xFF),
                UInt8((crc >> 24) & 0xFF),
            ]))
        } else {
            let crc = ZmodemCRC.crc16(data + [frameEnd])
            out.append(contentsOf: escapeZDLE([
                UInt8((crc >> 8) & 0xFF),
                UInt8(crc & 0xFF),
            ]))
        }
        return Data(out)
    }

    public static func escapeZDLE(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 8)
        var prev: UInt8 = 0
        for byte in bytes {
            let needsEscape: Bool = switch byte {
            case 0x18, 0x10, 0x11, 0x13, 0x90, 0x91, 0x93:
                true
            case 0x0D, 0x8D:
                (prev & 0x7F) == 0x40
            default:
                false
            }
            if needsEscape {
                out.append(zdle)
                out.append(byte ^ 0x40)
            } else {
                out.append(byte)
            }
            prev = byte
        }
        return out
    }

    public static func positionBytes(_ offset: UInt32) -> (UInt8, UInt8, UInt8, UInt8) {
        (
            UInt8(offset & 0xFF),
            UInt8((offset >> 8) & 0xFF),
            UInt8((offset >> 16) & 0xFF),
            UInt8((offset >> 24) & 0xFF)
        )
    }

    public static func parsePosition(_ data: [UInt8]) -> UInt32 {
        guard data.count >= 4 else { return 0 }
        return UInt32(data[0])
            | (UInt32(data[1]) << 8)
            | (UInt32(data[2]) << 16)
            | (UInt32(data[3]) << 24)
    }

    public static func parseHexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: return byte - 0x30
        case 0x61 ... 0x66: return byte - 0x61 + 10
        case 0x41 ... 0x46: return byte - 0x41 + 10
        default: return nil
        }
    }
}

public struct ZmodemHeader: Sendable, Equatable {
    public let type: ZmodemFrameType
    public let flags: [UInt8]
    public let isCRC32: Bool

    public var position: UInt32 { ZmodemCodec.parsePosition(flags) }
}

/// Stateful Zmodem receiver/sender attached to a single SSH channel.
public final class ZmodemEngine: @unchecked Sendable {
    public var sendRawData: ((Data) -> Void)?
    public var onRequestUploadFiles: ((@escaping ([URL]) -> Void) -> Void)?
    public var onRequestDownloadURL: ((_ suggestedName: String, _ size: Int64?, _ completion: @escaping (URL?) -> Void) -> Void)?
    public var onStateChange: ((ZmodemTransferState?) -> Void)?

    private enum Mode {
        case idle
        case waitingUploadSelection
        case uploadingHeader(files: [URL], index: Int)
        case uploadingData(files: [URL], index: Int, data: Data, useCRC32: Bool)
        case uploadingFin(files: [URL], index: Int)
        case downloadingHeader
        case downloadingFileInfo
        case downloadingWaitSaveURL(name: String, size: Int64?)
        case downloadingData(url: URL, handle: FileHandle, expectedSize: Int64?, received: Int64)
        case downloadingFin
    }

    private let lock = NSLock()
    private var mode: Mode = .idle
    private var rxBuffer: [UInt8] = []
    private var currentState: ZmodemTransferState?
    private var consecutiveCANs = 0
    private var useCRC32ForUpload = true
    private var remoteSupportsFDX = true

    public init() {}

    public var isActive: Bool {
        lock.withLock {
            if case .idle = mode { return false }
            return true
        }
    }

    public func cancel() {
        var finishFile: FileHandle?
        lock.lock()
        if case let .downloadingData(_, handle, _, _) = mode {
            finishFile = handle
        }
        let wasActive: Bool
        if case .idle = mode { wasActive = false } else { wasActive = true }
        mode = .idle
        rxBuffer.removeAll()
        consecutiveCANs = 0
        if var st = currentState {
            st.status = .cancelled
            currentState = st
        }
        let stateSnapshot = currentState
        lock.unlock()

        try? finishFile?.close()
        if wasActive {
            sendRawData?(Data(ZmodemCodec.canSequence))
            onStateChange?(stateSnapshot)
        }
    }

    public func reset() {
        var finishFile: FileHandle?
        lock.lock()
        if case let .downloadingData(_, handle, _, _) = mode {
            finishFile = handle
        }
        mode = .idle
        rxBuffer.removeAll()
        consecutiveCANs = 0
        currentState = nil
        lock.unlock()
        try? finishFile?.close()
        onStateChange?(nil)
    }

    /// Consumes raw SSH bytes. Returns `true` when the bytes belong to an active
    /// Zmodem session (or triggered one) and must not be printed to the terminal.
    public func handleIncomingData(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let bytes = Array(data)

        lock.lock()
        if case .idle = mode {
            rxBuffer.append(contentsOf: bytes)
            // Keep a bounded sliding window so split ZHEX headers are always detected.
            if let header = scanForInitialHeader(in: rxBuffer) {
                rxBuffer.removeAll()
                consecutiveCANs = 0
                if header.type == .zrqinit {
                    mode = .downloadingHeader
                    let st = ZmodemTransferState(direction: .download, filename: "", status: .waitingForUser)
                    currentState = st
                    lock.unlock()
                    onStateChange?(st)
                    sendZRINIT()
                    return true
                } else if header.type == .zrinit {
                    useCRC32ForUpload = (header.flags[3] & 0x20) != 0
                    remoteSupportsFDX = (header.flags[3] & 0x01) != 0
                    mode = .waitingUploadSelection
                    let st = ZmodemTransferState(direction: .upload, filename: "", status: .waitingForUser)
                    currentState = st
                    lock.unlock()
                    onStateChange?(st)
                    requestUploadFiles()
                    return true
                }
            }
            if rxBuffer.count > 64 {
                rxBuffer.removeFirst(rxBuffer.count - 64)
            }
            lock.unlock()
            return false
        }

        // Active Zmodem session: watch for 5 consecutive CAN bytes from remote.
        for b in bytes {
            if b == 0x18 {
                consecutiveCANs += 1
                if consecutiveCANs >= 5 {
                    let prevState = currentState
                    var handleToClose: FileHandle?
                    if case let .downloadingData(_, handle, _, _) = mode {
                        handleToClose = handle
                    }
                    mode = .idle
                    rxBuffer.removeAll()
                    consecutiveCANs = 0
                    var next = prevState
                    next?.status = .cancelled
                    currentState = next
                    lock.unlock()
                    try? handleToClose?.close()
                    onStateChange?(next)
                    return true
                }
            } else {
                consecutiveCANs = 0
            }
        }

        rxBuffer.append(contentsOf: bytes)
        lock.unlock()

        drainActiveBuffer()
        return true
    }

    // MARK: - Protocol State Machine

    private func drainActiveBuffer() {
        while true {
            var action: (() -> Void)?
            lock.lock()
            switch mode {
            case .idle, .waitingUploadSelection, .downloadingWaitSaveURL:
                lock.unlock()
                return

            case .downloadingHeader:
                guard let (header, consumed) = tryParseHeader(from: rxBuffer) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeFirst(consumed)
                switch header.type {
                case .zrqinit, .zsinit:
                    action = { [weak self] in self?.sendZRINIT() }
                case .zfile:
                    mode = .downloadingFileInfo
                case .zfin:
                    mode = .downloadingFin
                    var st = currentState
                    st?.status = .completed
                    currentState = st
                    let snapshot = st
                    action = { [weak self] in
                        self?.sendRawData?(ZmodemCodec.encodeHexHeader(.zfin))
                        self?.onStateChange?(snapshot)
                    }
                default:
                    break
                }
                lock.unlock()
                action?()

            case .downloadingFileInfo:
                guard let (payload, _, consumed) = tryParseSubpacket(from: rxBuffer, useCRC32: false)
                    ?? tryParseSubpacket(from: rxBuffer, useCRC32: true)
                else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeFirst(consumed)
                let (name, size) = parseZFileMetadata(payload)
                let safeName = (name as NSString).lastPathComponent.isEmpty ? "download.bin" : (name as NSString).lastPathComponent
                mode = .downloadingWaitSaveURL(name: safeName, size: size)
                let st = ZmodemTransferState(direction: .download, filename: safeName, bytesTransferred: 0, totalBytes: size, status: .waitingForUser)
                currentState = st
                lock.unlock()
                onStateChange?(st)
                requestDownloadURL(suggestedName: safeName, size: size)
                return

            case .downloadingData(let url, let handle, let expectedSize, let received):
                if let (header, consumed) = tryParseHeader(from: rxBuffer, atStartOnly: true) {
                    rxBuffer.removeFirst(consumed)
                    if header.type == .zdata {
                        // Continue draining subpackets in the next loop iteration.
                        lock.unlock()
                        continue
                    } else if header.type == .zeof {
                        try? handle.close()
                        mode = .downloadingHeader
                        var st = currentState
                        st?.bytesTransferred = received
                        st?.status = .transferring
                        currentState = st
                        let snapshot = st
                        action = { [weak self] in
                            self?.onStateChange?(snapshot)
                            self?.sendZRINIT()
                        }
                        lock.unlock()
                        action?()
                        continue
                    } else if header.type == .zfin {
                        try? handle.close()
                        mode = .downloadingFin
                        var st = currentState
                        st?.status = .completed
                        currentState = st
                        let snapshot = st
                        action = { [weak self] in
                            self?.sendRawData?(ZmodemCodec.encodeHexHeader(.zfin))
                            self?.onStateChange?(snapshot)
                        }
                        lock.unlock()
                        action?()
                        continue
                    }
                    lock.unlock()
                    continue
                }
                if let (chunk, frameEnd, subConsumed) = tryParseSubpacket(from: rxBuffer, useCRC32: true)
                    ?? tryParseSubpacket(from: rxBuffer, useCRC32: false)
                {
                    rxBuffer.removeFirst(subConsumed)
                    do {
                        try handle.write(contentsOf: Data(chunk))
                    } catch {
                        let err = error.localizedDescription
                        mode = .idle
                        rxBuffer.removeAll()
                        var st = currentState
                        st?.status = .failed
                        st?.errorMessage = err
                        currentState = st
                        lock.unlock()
                        try? handle.close()
                        sendRawData?(Data(ZmodemCodec.canSequence))
                        onStateChange?(st)
                        return
                    }
                    let nextReceived = received + Int64(chunk.count)
                    mode = .downloadingData(url: url, handle: handle, expectedSize: expectedSize, received: nextReceived)
                    var st = currentState
                    st?.bytesTransferred = nextReceived
                    st?.status = .transferring
                    currentState = st
                    let snapshot = st
                    if frameEnd == ZmodemCodec.zcrcq || frameEnd == ZmodemCodec.zcrcw {
                        let pos = ZmodemCodec.positionBytes(UInt32(truncatingIfNeeded: nextReceived))
                        action = { [weak self] in
                            self?.sendRawData?(ZmodemCodec.encodeHexHeader(.zack, data: pos))
                            self?.onStateChange?(snapshot)
                        }
                    } else {
                        action = { [weak self] in self?.onStateChange?(snapshot) }
                    }
                    lock.unlock()
                    action?()
                    continue
                }
                lock.unlock()
                return

            case .downloadingFin:
                guard rxBuffer.count >= 2 else {
                    lock.unlock()
                    return
                }
                if let ooIdx = findOO(in: rxBuffer) {
                    rxBuffer.removeFirst(min(rxBuffer.count, ooIdx + 2))
                } else {
                    rxBuffer.removeAll()
                }
                mode = .idle
                let snapshot = currentState
                lock.unlock()
                onStateChange?(snapshot)
                return

            case let .uploadingHeader(files, index):
                guard let (header, consumed) = tryParseHeader(from: rxBuffer) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeFirst(consumed)
                switch header.type {
                case .zrpos:
                    guard files.indices.contains(index), let data = try? Data(contentsOf: files[index]) else {
                        mode = .idle
                        var st = currentState
                        st?.status = .failed
                        st?.errorMessage = "Could not read local file."
                        currentState = st
                        lock.unlock()
                        sendRawData?(Data(ZmodemCodec.canSequence))
                        onStateChange?(st)
                        return
                    }
                    let offset = Int(min(Int64(header.position), Int64(data.count)))
                    let fileURL = files[index]
                    let use32 = useCRC32ForUpload
                    mode = .uploadingData(files: files, index: index, data: data, useCRC32: use32)
                    var st = ZmodemTransferState(
                        direction: .upload,
                        filename: fileURL.lastPathComponent,
                        bytesTransferred: Int64(offset),
                        totalBytes: Int64(data.count),
                        status: .transferring
                    )
                    st.bytesTransferred = Int64(offset)
                    currentState = st
                    lock.unlock()
                    sendFileData(files: files, index: index, data: data, startOffset: offset, useCRC32: use32)
                    return
                case .zskip:
                    let next = index + 1
                    if next < files.count {
                        mode = .uploadingHeader(files: files, index: next)
                        lock.unlock()
                        sendZFile(url: files[next])
                    } else {
                        mode = .uploadingFin(files: files, index: next)
                        lock.unlock()
                        sendRawData?(ZmodemCodec.encodeHexHeader(.zfin))
                    }
                    return
                case .zrinit:
                    let next = index + 1
                    if next < files.count {
                        mode = .uploadingHeader(files: files, index: next)
                        lock.unlock()
                        sendZFile(url: files[next])
                    } else {
                        mode = .uploadingFin(files: files, index: next)
                        lock.unlock()
                        sendRawData?(ZmodemCodec.encodeHexHeader(.zfin))
                    }
                    return
                default:
                    lock.unlock()
                }

            case let .uploadingData(files, index, _, _):
                guard let (header, consumed) = tryParseHeader(from: rxBuffer) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeFirst(consumed)
                if header.type == .zrinit {
                    let next = index + 1
                    if next < files.count {
                        mode = .uploadingHeader(files: files, index: next)
                        lock.unlock()
                        sendZFile(url: files[next])
                    } else {
                        mode = .uploadingFin(files: files, index: next)
                        lock.unlock()
                        sendRawData?(ZmodemCodec.encodeHexHeader(.zfin))
                    }
                    return
                }
                lock.unlock()

            case .uploadingFin:
                guard let (header, consumed) = tryParseHeader(from: rxBuffer) else {
                    lock.unlock()
                    return
                }
                rxBuffer.removeFirst(consumed)
                if header.type == .zfin {
                    mode = .idle
                    rxBuffer.removeAll()
                    var st = currentState
                    st?.status = .completed
                    currentState = st
                    let snapshot = st
                    lock.unlock()
                    sendRawData?(Data(ZmodemCodec.overAndOut))
                    onStateChange?(snapshot)
                    return
                }
                lock.unlock()
            }
        }
    }

    // MARK: - Host Picker Continuations

    private func requestUploadFiles() {
        guard let onRequestUploadFiles else {
            cancel()
            return
        }
        onRequestUploadFiles { [weak self] urls in
            guard let self else { return }
            let clean = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !clean.isEmpty else {
                self.cancel()
                return
            }
            self.lock.lock()
            guard case .waitingUploadSelection = self.mode else {
                self.lock.unlock()
                return
            }
            self.mode = .uploadingHeader(files: clean, index: 0)
            let size = (try? FileManager.default.attributesOfItem(atPath: clean[0].path)[.size] as? NSNumber)?.int64Value
            let st = ZmodemTransferState(direction: .upload, filename: clean[0].lastPathComponent, bytesTransferred: 0, totalBytes: size, status: .transferring)
            self.currentState = st
            self.lock.unlock()
            self.onStateChange?(st)
            self.sendZFile(url: clean[0])
        }
    }

    private func requestDownloadURL(suggestedName: String, size: Int64?) {
        guard let onRequestDownloadURL else {
            cancel()
            return
        }
        onRequestDownloadURL(suggestedName, size) { [weak self] targetURL in
            guard let self else { return }
            guard let targetURL else {
                self.cancel()
                return
            }
            FileManager.default.createFile(atPath: targetURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: targetURL) else {
                self.fail(message: "Could not open destination file for writing.")
                return
            }
            self.lock.lock()
            guard case .downloadingWaitSaveURL = self.mode else {
                self.lock.unlock()
                try? handle.close()
                return
            }
            self.mode = .downloadingData(url: targetURL, handle: handle, expectedSize: size, received: 0)
            var st = self.currentState
            st?.status = .transferring
            self.currentState = st
            let snapshot = st
            self.lock.unlock()
            self.onStateChange?(snapshot)
            self.sendRawData?(ZmodemCodec.encodeHexHeader(.zrpos, data: (0, 0, 0, 0)))
            // Drain any ZDATA bytes that arrived while the Save dialog was open.
            self.drainActiveBuffer()
        }
    }

    private func fail(message: String) {
        lock.lock()
        mode = .idle
        rxBuffer.removeAll()
        var st = currentState
        st?.status = .failed
        st?.errorMessage = message
        currentState = st
        let snapshot = st
        lock.unlock()
        sendRawData?(Data(ZmodemCodec.canSequence))
        onStateChange?(snapshot)
    }

    // MARK: - Outbound Helpers

    private func sendZRINIT() {
        // Advertise full-duplex, overlapped I/O, and CRC-32 (0x23) with unlimited window (0).
        sendRawData?(ZmodemCodec.encodeHexHeader(.zrinit, data: (0, 0, 0, 0x23)))
    }

    private func sendZFile(url: URL) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let meta = "\(url.lastPathComponent)\0\(size) \(String(mtime, radix: 8)) 100644\0"
        let header = useCRC32ForUpload
            ? ZmodemCodec.encodeBin32Header(.zfile, data: (0, 0, 0, 0))
            : ZmodemCodec.encodeBin16Header(.zfile, data: (0, 0, 0, 0))
        let sub = ZmodemCodec.encodeSubpacket(Array(meta.utf8), frameEnd: ZmodemCodec.zcrcw, useCRC32: useCRC32ForUpload)
        sendRawData?(header + sub)
    }

    private func sendFileData(files _: [URL], index _: Int, data: Data, startOffset: Int, useCRC32: Bool) {
        let pos = ZmodemCodec.positionBytes(UInt32(truncatingIfNeeded: startOffset))
        let zdataHeader = useCRC32
            ? ZmodemCodec.encodeBin32Header(.zdata, data: pos)
            : ZmodemCodec.encodeBin16Header(.zdata, data: pos)
        sendRawData?(zdataHeader)

        let chunkSize = 2048
        var offset = startOffset
        while offset < data.count {
            guard isActive else { return }
            let end = min(offset + chunkSize, data.count)
            let isLast = end == data.count
            let slice = Array(data[offset ..< end])
            let sub = ZmodemCodec.encodeSubpacket(
                slice,
                frameEnd: isLast ? ZmodemCodec.zcrce : ZmodemCodec.zcrcg,
                useCRC32: useCRC32
            )
            sendRawData?(sub)
            offset = end
            lock.lock()
            currentState?.bytesTransferred = Int64(offset)
            let snapshot = currentState
            lock.unlock()
            onStateChange?(snapshot)
        }
        if data.isEmpty {
            let emptySub = ZmodemCodec.encodeSubpacket([], frameEnd: ZmodemCodec.zcrce, useCRC32: useCRC32)
            sendRawData?(emptySub)
        }

        let eofPos = ZmodemCodec.positionBytes(UInt32(truncatingIfNeeded: data.count))
        let eofHeader = useCRC32
            ? ZmodemCodec.encodeBin32Header(.zeof, data: eofPos)
            : ZmodemCodec.encodeBin16Header(.zeof, data: eofPos)
        sendRawData?(eofHeader)
    }

    // MARK: - Frame Parsing

    private func scanForInitialHeader(in buffer: [UInt8]) -> ZmodemHeader? {
        guard buffer.count >= 18 else { return nil }
        for idx in 0 ... (buffer.count - 18) {
            if buffer[idx] == ZmodemCodec.zpad && buffer[idx + 1] == ZmodemCodec.zpad && buffer[idx + 2] == ZmodemCodec.zdle && buffer[idx + 3] == ZmodemCodec.zhex {
                if let (header, _) = parseHexHeader(in: buffer, start: idx) {
                    if header.type == .zrqinit || header.type == .zrinit {
                        return header
                    }
                }
            }
        }
        return nil
    }

    private func tryParseHeader(from buffer: [UInt8], atStartOnly: Bool = false) -> (ZmodemHeader, Int)? {
        guard !buffer.isEmpty else { return nil }
        var startIdx = 0
        if atStartOnly {
            while startIdx < buffer.count {
                let b = buffer[startIdx]
                if b == 0x0D || b == 0x0A || b == 0x8A || b == 0x11 || b == 0x00 {
                    startIdx += 1
                } else {
                    break
                }
            }
            guard startIdx < buffer.count, buffer[startIdx] == ZmodemCodec.zpad else { return nil }
            if startIdx + 3 < buffer.count, buffer[startIdx + 1] == ZmodemCodec.zpad, buffer[startIdx + 2] == ZmodemCodec.zdle, buffer[startIdx + 3] == ZmodemCodec.zhex {
                return parseHexHeader(in: buffer, start: startIdx)
            } else if startIdx + 2 < buffer.count, buffer[startIdx + 1] == ZmodemCodec.zdle, buffer[startIdx + 2] == ZmodemCodec.zbin {
                return parseBinHeader(in: buffer, start: startIdx + 3, crc32: false)
            } else if startIdx + 2 < buffer.count, buffer[startIdx + 1] == ZmodemCodec.zdle, buffer[startIdx + 2] == ZmodemCodec.zbin32 {
                return parseBinHeader(in: buffer, start: startIdx + 3, crc32: true)
            }
            return nil
        }
        for idx in 0 ..< buffer.count {
            guard buffer[idx] == ZmodemCodec.zpad else { continue }
            if idx + 3 < buffer.count, buffer[idx + 1] == ZmodemCodec.zpad, buffer[idx + 2] == ZmodemCodec.zdle, buffer[idx + 3] == ZmodemCodec.zhex {
                if let (header, endIdx) = parseHexHeader(in: buffer, start: idx) {
                    return (header, endIdx)
                }
            } else if idx + 2 < buffer.count, buffer[idx + 1] == ZmodemCodec.zdle, buffer[idx + 2] == ZmodemCodec.zbin {
                if let (header, endIdx) = parseBinHeader(in: buffer, start: idx + 3, crc32: false) {
                    return (header, endIdx)
                }
            } else if idx + 2 < buffer.count, buffer[idx + 1] == ZmodemCodec.zdle, buffer[idx + 2] == ZmodemCodec.zbin32 {
                if let (header, endIdx) = parseBinHeader(in: buffer, start: idx + 3, crc32: true) {
                    return (header, endIdx)
                }
            }
        }
        return nil
    }

    private func parseHexHeader(in buffer: [UInt8], start: Int) -> (ZmodemHeader, Int)? {
        // Expect **\x18B + 14 hex chars (+ optional CR/LF/XON)
        guard start + 18 <= buffer.count else { return nil }
        var decoded: [UInt8] = []
        decoded.reserveCapacity(7)
        var pos = start + 4
        for _ in 0 ..< 7 {
            guard let hi = ZmodemCodec.parseHexNibble(buffer[pos]),
                  let lo = ZmodemCodec.parseHexNibble(buffer[pos + 1])
            else { return nil }
            decoded.append((hi << 4) | lo)
            pos += 2
        }
        let expectedCRC = ZmodemCRC.crc16(Array(decoded[0 ..< 5]))
        let actualCRC = (UInt16(decoded[5]) << 8) | UInt16(decoded[6])
        guard expectedCRC == actualCRC, let type = ZmodemFrameType(rawValue: decoded[0]) else {
            return nil
        }
        while pos < buffer.count && (buffer[pos] == 0x0D || buffer[pos] == 0x0A || buffer[pos] == 0x8A || buffer[pos] == 0x11) {
            pos += 1
        }
        return (ZmodemHeader(type: type, flags: Array(decoded[1 ..< 5]), isCRC32: false), pos)
    }

    private func parseBinHeader(in buffer: [UInt8], start: Int, crc32: Bool) -> (ZmodemHeader, Int)? {
        let needed = crc32 ? 9 : 7
        var decoded: [UInt8] = []
        decoded.reserveCapacity(needed)
        var pos = start
        while decoded.count < needed {
            guard pos < buffer.count else { return nil }
            let byte = buffer[pos]
            pos += 1
            if byte == ZmodemCodec.zdle {
                guard pos < buffer.count else { return nil }
                decoded.append(buffer[pos] ^ 0x40)
                pos += 1
            } else {
                decoded.append(byte)
            }
        }
        guard let type = ZmodemFrameType(rawValue: decoded[0]) else { return nil }
        if crc32 {
            let expected = ZmodemCRC.crc32(Array(decoded[0 ..< 5]))
            let actual = UInt32(decoded[5])
                | (UInt32(decoded[6]) << 8)
                | (UInt32(decoded[7]) << 16)
                | (UInt32(decoded[8]) << 24)
            guard expected == actual else { return nil }
        } else {
            let expected = ZmodemCRC.crc16(Array(decoded[0 ..< 5]))
            let actual = (UInt16(decoded[5]) << 8) | UInt16(decoded[6])
            guard expected == actual else { return nil }
        }
        return (ZmodemHeader(type: type, flags: Array(decoded[1 ..< 5]), isCRC32: crc32), pos)
    }

    private func tryParseSubpacket(from buffer: [UInt8], useCRC32: Bool) -> ([UInt8], UInt8, Int)? {
        var payload: [UInt8] = []
        var pos = 0
        while pos < buffer.count {
            let byte = buffer[pos]
            pos += 1
            if byte == ZmodemCodec.zdle {
                guard pos < buffer.count else { return nil }
                let next = buffer[pos]
                pos += 1
                switch next {
                case ZmodemCodec.zcrce, ZmodemCodec.zcrcg, ZmodemCodec.zcrcq, ZmodemCodec.zcrcw:
                    let crcLen = useCRC32 ? 4 : 2
                    var crcBytes: [UInt8] = []
                    while crcBytes.count < crcLen {
                        guard pos < buffer.count else { return nil }
                        let cb = buffer[pos]
                        pos += 1
                        if cb == ZmodemCodec.zdle {
                            guard pos < buffer.count else { return nil }
                            crcBytes.append(buffer[pos] ^ 0x40)
                            pos += 1
                        } else {
                            crcBytes.append(cb)
                        }
                    }
                    if useCRC32 {
                        let expected = ZmodemCRC.crc32(payload + [next])
                        let actual = UInt32(crcBytes[0])
                            | (UInt32(crcBytes[1]) << 8)
                            | (UInt32(crcBytes[2]) << 16)
                            | (UInt32(crcBytes[3]) << 24)
                        guard expected == actual else { return nil }
                    } else {
                        let expected = ZmodemCRC.crc16(payload + [next])
                        let actual = (UInt16(crcBytes[0]) << 8) | UInt16(crcBytes[1])
                        guard expected == actual else { return nil }
                    }
                    return (payload, next, pos)
                default:
                    payload.append(next ^ 0x40)
                }
            } else {
                payload.append(byte)
            }
        }
        return nil
    }

    private func parseZFileMetadata(_ payload: [UInt8]) -> (String, Int64?) {
        let parts = payload.split(separator: 0, maxSplits: 2, omittingEmptySubsequences: false)
        let name = parts.first.map { String(decoding: $0, as: UTF8.self) } ?? "download.bin"
        let size: Int64? = if parts.count >= 2 {
            String(decoding: parts[1], as: UTF8.self)
                .split(separator: " ")
                .first
                .flatMap { Int64($0) }
        } else {
            nil
        }
        return (name, size)
    }

    private func findOO(in buffer: [UInt8]) -> Int? {
        guard buffer.count >= 2 else { return nil }
        for i in 0 ..< (buffer.count - 1) {
            if buffer[i] == 0x4F && buffer[i + 1] == 0x4F { return i }
        }
        return nil
    }
}
