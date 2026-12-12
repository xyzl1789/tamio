//
//  AssistantLLMBackend.swift
//  AssistantKit
//
//  Pluggable inference backend protocol & serial local execution queue so host
//  applications can bridge custom engines (such as `mlx-swift-lm`, `llama.cpp`,
//  or proprietary RPC gateways) without adding third-party dependencies to
//  `AssistantKit`.
//

import Foundation

// MARK: - Backend Request & Streaming Events

public nonisolated struct AssistantLLMBackendRequest: Sendable {
    public let providerConfig: AIProviderConfig
    public let model: String
    public let systemPrompt: String
    public let messages: [LLMConversationTurn]
    public let tools: [LLMToolSchema]
    public let maxTokens: Int?
    public let temperature: Double?
    public let additionalBodyFields: [String: AssistantJSONValue]
    public let capabilities: AssistantModelCapabilities

    public init(
        providerConfig: AIProviderConfig,
        model: String,
        systemPrompt: String,
        messages: [LLMConversationTurn],
        tools: [LLMToolSchema],
        maxTokens: Int? = nil,
        temperature: Double? = nil,
        additionalBodyFields: [String: AssistantJSONValue] = [:],
        capabilities: AssistantModelCapabilities = [.tools]
    ) {
        self.providerConfig = providerConfig
        self.model = model
        self.systemPrompt = systemPrompt
        self.messages = messages
        self.tools = tools
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.additionalBodyFields = additionalBodyFields
        self.capabilities = capabilities
    }
}

public nonisolated enum AssistantLLMBackendEvent: Sendable {
    case reasoningDelta(String)
    case textDelta(String)
    case toolCall(LLMToolCall)
    case imageGenerated(LLMImageAttachment)
    case thinkingSignature(String)
    case usage(LLMTokenUsage)
}

// MARK: - Pluggable Backend Protocol

/// Custom or local inference engine registered on `AssistantManager` and referenced
/// by `AIProviderConfig.customBackendID`.
public protocol AssistantLLMBackend: AnyObject, Sendable {
    /// Stable identifier referenced by `AIProviderConfig.customBackendID`.
    var id: String { get }
    /// Human-readable display name shown in diagnostics or provider lists.
    var displayName: String { get }

    /// Capabilities advertised for a specific model identifier handled by this backend.
    func capabilities(for modelID: String) -> AssistantModelCapabilities

    /// Streams completion events for `request` through `onEvent` until generation finishes.
    func streamCompletion(
        request: AssistantLLMBackendRequest,
        onEvent: @escaping @Sendable (AssistantLLMBackendEvent) async -> Void
    ) async throws

    /// Optional cooperative hook invoked when the host asks the backend to release
    /// memory or GPU residency (e.g., on memory warning or app backgrounding).
    func offloadResources() async
}

public extension AssistantLLMBackend {
    func capabilities(for modelID: String) -> AssistantModelCapabilities {
        AssistantModelCapabilities.inferred(modelID: modelID, providerKind: nil)
    }

    func offloadResources() async {}
}

// MARK: - Cooperative Serial Local Inference Queue

/// FIFO serial execution queue designed for GPU/RAM-constrained local inference
/// engines (such as MLX or llama.cpp):
/// - Guarantees at most one active local inference runs at a time, avoiding concurrent GPU OOM.
/// - Cancels queued waiters immediately when their `Task` is cancelled.
/// - Coordinates cooperative `requestOffload()` drains so model weights are unloaded
///   only after the currently active permit finishes.
public actor AssistantLocalInferenceQueue {
    public struct Permit: Sendable, Hashable {
        public let id: UUID
        fileprivate init(id: UUID = UUID()) {
            self.id = id
        }
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Permit, any Error>
    }

    private var activePermitID: UUID?
    private var waiters: [Waiter] = []
    private var offloadWaiters: [CheckedContinuation<Void, Never>] = []
    private var offloadHandler: (@Sendable () async -> Void)?

    public init(onOffload: (@Sendable () async -> Void)? = nil) {
        self.offloadHandler = onOffload
    }

    /// Updates the cooperative offload callback invoked by `requestOffload()`.
    public func setOffloadHandler(_ handler: (@Sendable () async -> Void)?) {
        self.offloadHandler = handler
    }

    /// True while a local inference permit is currently checked out.
    public var isBusy: Bool {
        activePermitID != nil
    }

    /// Number of tasks waiting in the FIFO queue behind the active permit.
    public var queuedCount: Int {
        waiters.count
    }

    /// Acquires exclusive execution access in FIFO order. Throws `CancellationError`
    /// immediately if the calling task is cancelled while waiting.
    public func acquire() async throws -> Permit {
        try Task.checkCancellation()
        if activePermitID == nil {
            let permit = Permit()
            activePermitID = permit.id
            return permit
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if activePermitID == nil {
                    let permit = Permit()
                    activePermitID = permit.id
                    continuation.resume(returning: permit)
                    return
                }
                waiters.append(Waiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID)
            }
        }
    }

    /// Releases a previously acquired permit and hands execution to the next FIFO waiter,
    /// or wakes any pending `requestOffload()` drains once idle.
    public func release(_ permit: Permit) {
        guard activePermitID == permit.id else { return }

        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            let nextPermit = Permit()
            activePermitID = nextPermit.id
            next.continuation.resume(returning: nextPermit)
            return
        }

        activePermitID = nil
        resumeOffloadWaitersIfIdle()
    }

    /// Runs `operation` under an exclusive FIFO permit, always releasing the permit
    /// when `operation` completes or throws.
    public func run<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        let permit = try await acquire()
        defer { release(permit) }
        return try await operation()
    }

    /// Waits for the queue to become idle (if busy) and then invokes the configured
    /// offload handler to release local model weights / GPU buffers.
    public func requestOffload() async {
        if activePermitID != nil {
            await withCheckedContinuation { continuation in
                if activePermitID == nil {
                    continuation.resume()
                } else {
                    offloadWaiters.append(continuation)
                }
            }
        }
        await offloadHandler?()
    }

    private func cancelWaiter(id: UUID) {
        guard let idx = waiters.firstIndex(where: { $0.id == id }) else { return }
        let removed = waiters.remove(at: idx)
        removed.continuation.resume(throwing: CancellationError())
    }

    private func resumeOffloadWaitersIfIdle() {
        guard activePermitID == nil, !offloadWaiters.isEmpty else { return }
        let pending = offloadWaiters
        offloadWaiters.removeAll(keepingCapacity: false)
        for continuation in pending {
            continuation.resume()
        }
    }
}
