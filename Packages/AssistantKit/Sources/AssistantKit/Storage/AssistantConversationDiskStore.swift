//
//  AssistantConversationDiskStore.swift
//  AssistantKit
//
//  Two-tier atomic disk persistence (index.json + per-conversation JSON) with:
//  - Externalized sidecar binary attachment storage (`attachments/<convID>/<attID>.bin`)
//    so message JSON files stay small and full-text search never decodes Base64 images
//  - Seamless backward-compatible hydration of legacy inline-Base64 attachments
//  - Concurrent background full-text search across titles, summaries, messages,
//    tool reasons, and targets
//

import Foundation

public nonisolated final class AssistantConversationDiskStore: @unchecked Sendable {
    private let baseDirectory: URL
    private let conversationsDirectory: URL
    private let attachmentsDirectory: URL
    private let indexURL: URL
    private let ioQueue: DispatchQueue
    private let searchQueue: DispatchQueue
    private let stateLock = NSLock()
    private var pendingIndexWork: DispatchWorkItem?
    private var latestIndexSnapshot: [AssistantConversation]?

    public init(
        baseDirectory: URL? = nil,
        directoryName: String = "AssistantKit",
        storageNamespace: String = AssistantConfiguration.default.storageNamespace
    ) {
        let base: URL
        if let baseDirectory {
            base = baseDirectory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let bundleID = Bundle.main.bundleIdentifier ?? storageNamespace
            base = support
                .appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent(directoryName, isDirectory: true)
        }
        self.baseDirectory = base
        self.conversationsDirectory = base.appendingPathComponent("conversations", isDirectory: true)
        self.attachmentsDirectory = base.appendingPathComponent("attachments", isDirectory: true)
        self.indexURL = base.appendingPathComponent("index.json")
        self.ioQueue = DispatchQueue(label: "\(storageNamespace).disk", qos: .utility)
        self.searchQueue = DispatchQueue(label: "\(storageNamespace).disk.search", qos: .utility, attributes: .concurrent)
        try? FileManager.default.createDirectory(at: conversationsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
    }

    private func messagesURL(for id: UUID) -> URL {
        conversationsDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    private func conversationAttachmentsDirectory(for id: UUID) -> URL {
        attachmentsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Exposes the on-disk conversation JSON URL (useful for diagnostics and storage tests).
    public func conversationFileURL(for id: UUID) -> URL {
        messagesURL(for: id)
    }

    /// Exposes the on-disk sidecar attachment directory for `id`.
    public func attachmentsDirectoryURL(for id: UUID) -> URL {
        conversationAttachmentsDirectory(for: id)
    }

    public func loadIndex() -> [AssistantConversation] {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: indexURL) else { return [] }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return (try? decoder.decode([AssistantConversation].self, from: data)) ?? []
        }
    }

    public func saveIndex(_ conversations: [AssistantConversation], immediate: Bool = false) {
        stateLock.lock()
        latestIndexSnapshot = conversations
        pendingIndexWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let snapshot = self.latestIndexSnapshot
            self.latestIndexSnapshot = nil
            self.pendingIndexWork = nil
            self.stateLock.unlock()
            guard let snapshot else { return }
            try? FileManager.default.createDirectory(at: self.conversationsDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: self.indexURL, options: .atomic)
        }
        pendingIndexWork = work
        stateLock.unlock()

        if immediate {
            ioQueue.async(execute: work)
        } else {
            ioQueue.asyncAfter(deadline: .now() + .milliseconds(200), execute: work)
        }
    }

    public func loadMessages(for id: UUID) -> [AssistantChatMessage] {
        ioQueue.sync {
            loadAndHydrateMessagesLocked(for: id)
        }
    }

    /// Loads conversation messages asynchronously on the disk queue without blocking the caller thread.
    public func loadMessagesAsync(for id: UUID) async -> [AssistantChatMessage] {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: [])
                    return
                }
                continuation.resume(returning: self.loadAndHydrateMessagesLocked(for: id))
            }
        }
    }

    public func saveMessages(_ messages: [AssistantChatMessage], for id: UUID) {
        let url = messagesURL(for: id)
        ioQueue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.createDirectory(at: self.conversationsDirectory, withIntermediateDirectories: true)
            let stripped = self.externalizeAttachmentBlobsLocked(messages, conversationID: id)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(stripped) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Blocks until all queued disk writes have completed (useful for graceful shutdown and tests).
    public func flushPendingWrites() {
        ioQueue.sync {}
    }

    public func deleteMessages(for id: UUID) {
        let url = messagesURL(for: id)
        let attDir = conversationAttachmentsDirectory(for: id)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: attDir)
        }
    }

    public func eraseAll() {
        stateLock.lock()
        pendingIndexWork?.cancel()
        pendingIndexWork = nil
        latestIndexSnapshot = nil
        stateLock.unlock()
        ioQueue.async { [indexURL, conversationsDirectory, attachmentsDirectory] in
            try? FileManager.default.removeItem(at: indexURL)
            try? FileManager.default.removeItem(at: conversationsDirectory)
            try? FileManager.default.removeItem(at: attachmentsDirectory)
            try? FileManager.default.createDirectory(at: conversationsDirectory, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        }
    }

    // MARK: - Externalized Binary Attachment Sidecars

    private func loadAndHydrateMessagesLocked(for id: UUID) -> [AssistantChatMessage] {
        let url = messagesURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode([AssistantChatMessage].self, from: data) else {
            return []
        }

        for msgIdx in decoded.indices {
            guard !decoded[msgIdx].attachments.isEmpty else { continue }
            for attIdx in decoded[msgIdx].attachments.indices {
                var att = decoded[msgIdx].attachments[attIdx]
                if att.imageData == nil, let rel = att.blobFileName, let blobURL = safeBlobURL(relativePath: rel) {
                    att.imageData = try? Data(contentsOf: blobURL)
                }
                if att.previewImageData == nil, let rel = att.previewBlobFileName, let blobURL = safeBlobURL(relativePath: rel) {
                    att.previewImageData = try? Data(contentsOf: blobURL)
                }
                if att.audioData == nil, let rel = att.audioBlobFileName, let blobURL = safeBlobURL(relativePath: rel) {
                    att.audioData = try? Data(contentsOf: blobURL)
                }
                decoded[msgIdx].attachments[attIdx] = att
            }
        }
        return decoded
    }

    private func externalizeAttachmentBlobsLocked(
        _ messages: [AssistantChatMessage],
        conversationID: UUID
    ) -> [AssistantChatMessage] {
        let convDir = conversationAttachmentsDirectory(for: conversationID)
        var referencedFiles: Set<String> = []
        var prepared = messages
        var createdDir = false

        func ensureDir() {
            guard !createdDir else { return }
            try? FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
            createdDir = true
        }

        func writeBlobIfNeeded(_ data: Data, fileName: String) -> String? {
            ensureDir()
            let fileURL = convDir.appendingPathComponent(fileName)
            let relPath = "\(conversationID.uuidString)/\(fileName)"
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let existingSize = attrs[.size] as? NSNumber,
               existingSize.intValue == data.count
            {
                referencedFiles.insert(fileName)
                return relPath
            }
            do {
                try data.write(to: fileURL, options: .atomic)
                referencedFiles.insert(fileName)
                return relPath
            } catch {
                return nil
            }
        }

        for msgIdx in prepared.indices {
            guard !prepared[msgIdx].attachments.isEmpty else { continue }
            for attIdx in prepared[msgIdx].attachments.indices {
                var att = prepared[msgIdx].attachments[attIdx]
                if let imgData = att.imageData, !imgData.isEmpty {
                    let fileName = "\(att.id.uuidString).bin"
                    if let rel = writeBlobIfNeeded(imgData, fileName: fileName) {
                        att.blobFileName = rel
                        att.imageData = nil
                    }
                } else if let existingRel = att.blobFileName {
                    referencedFiles.insert((existingRel as NSString).lastPathComponent)
                }

                if let previewData = att.previewImageData, !previewData.isEmpty {
                    let fileName = "\(att.id.uuidString).preview.bin"
                    if let rel = writeBlobIfNeeded(previewData, fileName: fileName) {
                        att.previewBlobFileName = rel
                        att.previewImageData = nil
                    }
                } else if let existingRel = att.previewBlobFileName {
                    referencedFiles.insert((existingRel as NSString).lastPathComponent)
                }

                if let audioData = att.audioData, !audioData.isEmpty {
                    let fileName = "\(att.id.uuidString).audio.bin"
                    if let rel = writeBlobIfNeeded(audioData, fileName: fileName) {
                        att.audioBlobFileName = rel
                        att.audioData = nil
                    }
                } else if let existingRel = att.audioBlobFileName {
                    referencedFiles.insert((existingRel as NSString).lastPathComponent)
                }
                prepared[msgIdx].attachments[attIdx] = att
            }
        }

        // Prune orphaned sidecar files after message deletion or attachment removal.
        if let existingFiles = try? FileManager.default.contentsOfDirectory(atPath: convDir.path) {
            for name in existingFiles where !referencedFiles.contains(name) {
                try? FileManager.default.removeItem(at: convDir.appendingPathComponent(name))
            }
            if referencedFiles.isEmpty {
                try? FileManager.default.removeItem(at: convDir)
            }
        }

        return prepared
    }

    private func safeBlobURL(relativePath: String) -> URL? {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("..")
        else { return nil }
        return attachmentsDirectory.appendingPathComponent(relativePath)
    }

    // MARK: - Background Full-Text Search

    /// Searches titles, previews, summaries, message prose, tool names, reasons, and targets
    /// on a dedicated concurrent queue so searches never stall active conversation reads or writes.
    /// Binary attachment blobs live in sidecar files and are never decoded during search.
    public func matchingConversationIDs(query: String, in conversations: [AssistantConversation]) async -> Set<UUID> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Set(conversations.map(\.id)) }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)

        return await withCheckedContinuation { continuation in
            searchQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: [])
                    return
                }
                var matches = Set<UUID>()
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601

                for conv in conversations {
                    let meta = "\(conv.title) \(conv.lastMessagePreview) \(conv.summary ?? "")".lowercased()
                    if tokens.allSatisfy({ meta.contains($0) }) {
                        matches.insert(conv.id)
                        continue
                    }
                    let url = self.messagesURL(for: conv.id)
                    if let data = try? Data(contentsOf: url),
                       let msgs = try? decoder.decode([AssistantChatMessage].self, from: data)
                    {
                        let haystack = msgs.map {
                            "\($0.text) \($0.toolExecution?.toolName ?? "") \($0.toolExecution?.reason ?? "") \($0.toolExecution?.targets.joined(separator: " ") ?? "")"
                        }
                        .joined(separator: "\n")
                        .lowercased()
                        if tokens.allSatisfy({ haystack.contains($0) }) {
                            matches.insert(conv.id)
                        }
                    }
                }
                continuation.resume(returning: matches)
            }
        }
    }
}
