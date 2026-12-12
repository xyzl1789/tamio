//
//  AssistantMCP.swift
//  AssistantKit
//
//  Zero-dependency Model Context Protocol (MCP) JSON-RPC 2.0 client supporting:
//  - Streamable HTTP with persistent `Mcp-Session-Id` reuse, `notifications/initialized`,
//    automatic session recovery, and HTTP `DELETE` teardown
//  - Legacy SSE transport (`GET` event stream -> `endpoint` discovery -> POST + SSE correlation)
//  - `tools/list` pagination (`nextCursor`), multimodal `Tool.Content`, and
//    `notifications/cancelled` propagation on task cancellation
//  - Keychain-backed storage for sensitive server headers (Bearer tokens, API keys)
//  - Pluggable `AssistantMCPAuthorizer` hook for OAuth 2.1 / PKCE flows
//

import Foundation
import Observation

// MARK: - Server Configuration & Descriptors

public nonisolated enum AssistantMCPTransport: String, Codable, CaseIterable, Hashable, Sendable {
    case streamableHTTP
    case sse
}

public nonisolated struct AssistantMCPServerConfig: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var endpointURL: String
    public var transport: AssistantMCPTransport
    public var headers: [String: String]
    public var isEnabled: Bool
    public var requireApproval: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        endpointURL: String,
        transport: AssistantMCPTransport = .streamableHTTP,
        headers: [String: String] = [:],
        isEnabled: Bool = true,
        requireApproval: Bool = true
    ) {
        self.id = id
        self.name = name
        self.endpointURL = endpointURL
        self.transport = transport
        self.headers = headers
        self.isEnabled = isEnabled
        self.requireApproval = requireApproval
    }
}

public nonisolated struct AssistantMCPToolDescriptor: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { "\(serverID.uuidString):\(name)" }
    public let serverID: UUID
    public let serverName: String
    public let name: String
    public let description: String
    public let inputSchema: AssistantJSONValue

    public init(
        serverID: UUID,
        serverName: String,
        name: String,
        description: String,
        inputSchema: AssistantJSONValue
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

public nonisolated enum AssistantMCPError: LocalizedError, Sendable {
    case invalidEndpoint(String)
    case httpStatus(Int, String)
    case unauthorized(wwwAuthenticate: String?)
    case sseEndpointMissing
    case invalidJSONRPCResponse
    case rpcError(code: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case let .invalidEndpoint(raw):
            return String(localized: "Invalid MCP server URL: \(raw)", bundle: .module)
        case let .httpStatus(code, body):
            return body.isEmpty ? "MCP HTTP \(code)" : "MCP HTTP \(code): \(body)"
        case .unauthorized:
            return String(localized: "Authentication required for this MCP server.", bundle: .module)
        case .sseEndpointMissing:
            return String(localized: "The MCP SSE server did not advertise a message endpoint.", bundle: .module)
        case .invalidJSONRPCResponse:
            return String(localized: "The MCP server returned an unreadable JSON-RPC response.", bundle: .module)
        case let .rpcError(code, message):
            return "MCP error (\(code)): \(message)"
        }
    }
}

// MARK: - Optional OAuth / Authorization Hook

/// Host-injectable authorization hook for MCP servers requiring dynamic tokens or OAuth 2.1 + PKCE.
public protocol AssistantMCPAuthorizer: Sendable {
    /// Returns extra headers (such as `Authorization: Bearer ...`) to attach to requests for `server`.
    func authorizationHeaders(for server: AssistantMCPServerConfig) async throws -> [String: String]
    /// Invoked on HTTP 401; return `true` if fresh credentials were obtained and the call should be retried once.
    func handleUnauthorized(for server: AssistantMCPServerConfig, wwwAuthenticate: String?) async throws -> Bool
}

// MARK: - Persistent Session Cache

private actor AssistantMCPSessionStore {
    struct CachedSession: Sendable {
        let endpointURL: String
        let transport: AssistantMCPTransport
        let sessionID: String?
        let initialized: Bool
    }

    private var entries: [UUID: CachedSession] = [:]

    func session(for server: AssistantMCPServerConfig) -> CachedSession? {
        guard let cached = entries[server.id],
              cached.endpointURL == server.endpointURL,
              cached.transport == server.transport
        else { return nil }
        return cached
    }

    func store(server: AssistantMCPServerConfig, sessionID: String?) {
        entries[server.id] = CachedSession(
            endpointURL: server.endpointURL,
            transport: server.transport,
            sessionID: sessionID,
            initialized: true
        )
    }

    @discardableResult
    func remove(serverID: UUID) -> CachedSession? {
        entries.removeValue(forKey: serverID)
    }
}

// MARK: - Legacy SSE RPC Mailbox

private actor LegacySSERPCMailbox {
    private var endpointURL: URL?
    private var endpointWaiters: [CheckedContinuation<URL, Error>] = []
    private var bufferedResponses: [String: AssistantJSONValue] = [:]
    private var responseWaiters: [String: CheckedContinuation<AssistantJSONValue, Error>] = [:]
    private var failure: Error?

    func resolveEndpoint(_ url: URL) {
        guard endpointURL == nil else { return }
        endpointURL = url
        let waiters = endpointWaiters
        endpointWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: url)
        }
    }

    func waitForEndpoint() async throws -> URL {
        if let endpointURL { return endpointURL }
        if let failure { throw failure }
        return try await withCheckedThrowingContinuation { cont in
            endpointWaiters.append(cont)
        }
    }

    func deliverMessage(_ envelope: AssistantJSONValue) {
        guard let idValue = envelope["id"]?.string, !idValue.isEmpty else { return }
        if let waiter = responseWaiters.removeValue(forKey: idValue) {
            waiter.resume(returning: envelope)
        } else {
            bufferedResponses[idValue] = envelope
        }
    }

    func waitForResponse(id: String) async throws -> AssistantJSONValue {
        if let buffered = bufferedResponses.removeValue(forKey: id) {
            return buffered
        }
        if let failure { throw failure }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                responseWaiters[id] = cont
            }
        } onCancel: {
            Task { await self.cancelResponseWaiter(id: id) }
        }
    }

    private func cancelResponseWaiter(id: String) {
        if let waiter = responseWaiters.removeValue(forKey: id) {
            waiter.resume(throwing: CancellationError())
        }
    }

    func failAll(_ error: Error) {
        if failure == nil {
            failure = error
        }
        let epWaiters = endpointWaiters
        endpointWaiters.removeAll()
        for waiter in epWaiters {
            waiter.resume(throwing: error)
        }
        let respWaiters = responseWaiters
        responseWaiters.removeAll()
        for (_, waiter) in respWaiters {
            waiter.resume(throwing: error)
        }
    }
}

// MARK: - Wire JSON-RPC 2.0 Client

public nonisolated struct AssistantMCPClient: Sendable {
    private static let maxPaginationPages = 20

    private let session: URLSession
    private let sessionStore = AssistantMCPSessionStore()
    private let authorizer: (any AssistantMCPAuthorizer)?

    public init(
        session: URLSession = .shared,
        authorizer: (any AssistantMCPAuthorizer)? = nil
    ) {
        self.session = session
        self.authorizer = authorizer
    }

    /// Initializes or reuses the MCP session and lists all advertised tools (following `nextCursor` pagination).
    public func listTools(server: AssistantMCPServerConfig) async throws -> [AssistantMCPToolDescriptor] {
        switch server.transport {
        case .streamableHTTP:
            return try await listToolsStreamableHTTP(server: server)
        case .sse:
            return try await listToolsLegacySSE(server: server)
        }
    }

    /// Executes a remote MCP tool and returns normalized text output.
    /// Propagates `notifications/cancelled` to the server when the enclosing Swift Task is cancelled.
    public func callTool(
        server: AssistantMCPServerConfig,
        toolName: String,
        arguments: [String: Any]
    ) async throws -> AssistantToolOutput {
        let result: AssistantJSONValue
        switch server.transport {
        case .streamableHTTP:
            result = try await callToolStreamableHTTP(server: server, toolName: toolName, arguments: arguments)
        case .sse:
            result = try await callToolLegacySSE(server: server, toolName: toolName, arguments: arguments)
        }
        return Self.parseToolCallResult(result)
    }

    /// Terminates and forgets any cached Streamable HTTP session for `server`.
    public func disconnect(server: AssistantMCPServerConfig) async {
        guard let removed = await sessionStore.remove(serverID: server.id),
              let sessionID = removed.sessionID,
              !sessionID.isEmpty,
              let url = try? Self.validatedEndpointURL(server.endpointURL)
        else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 10
        request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        await applyHeaders(for: server, to: &request)
        _ = try? await session.data(for: request)
    }

    // MARK: - Streamable HTTP Flow

    private func listToolsStreamableHTTP(server: AssistantMCPServerConfig) async throws -> [AssistantMCPToolDescriptor] {
        var collected: [AssistantMCPToolDescriptor] = []
        var cursor: String?
        var page = 0

        repeat {
            var params: [String: Any] = [:]
            if let cursor, !cursor.isEmpty {
                params["cursor"] = cursor
            }
            let result = try await performStreamableRPC(
                server: server,
                method: "tools/list",
                params: params,
                requestID: UUID().uuidString,
                propagateCancellation: false
            )
            if let toolsArray = result["tools"]?.array {
                collected.append(contentsOf: Self.decodeToolDescriptors(toolsArray, server: server))
            }
            cursor = result["nextCursor"]?.string
            page += 1
        } while cursor != nil && !(cursor ?? "").isEmpty && page < Self.maxPaginationPages

        return collected
    }

    private func callToolStreamableHTTP(
        server: AssistantMCPServerConfig,
        toolName: String,
        arguments: [String: Any]
    ) async throws -> AssistantJSONValue {
        let requestID = UUID().uuidString
        return try await performStreamableRPC(
            server: server,
            method: "tools/call",
            params: [
                "name": toolName,
                "arguments": arguments,
            ],
            requestID: requestID,
            propagateCancellation: true
        )
    }

    private func performStreamableRPC(
        server: AssistantMCPServerConfig,
        method: String,
        params: [String: Any],
        requestID: String,
        propagateCancellation: Bool
    ) async throws -> AssistantJSONValue {
        var retriedSession = false
        var retriedAuth = false

        while true {
            let sessionID = try await ensureStreamableSession(server: server)
            do {
                let (value, nextSessionID) = try await withTaskCancellationHandler {
                    try await sendJSONRPCWithHeaders(
                        endpointURL: try Self.validatedEndpointURL(server.endpointURL),
                        server: server,
                        sessionID: sessionID,
                        requestID: requestID,
                        method: method,
                        params: params
                    )
                } onCancel: {
                    if propagateCancellation {
                        Task.detached {
                            await self.sendCancelledNotification(
                                server: server,
                                sessionID: sessionID,
                                requestID: requestID
                            )
                        }
                    }
                }
                if let nextSessionID, nextSessionID != sessionID {
                    await sessionStore.store(server: server, sessionID: nextSessionID)
                }
                return value
            } catch let AssistantMCPError.httpStatus(code, _) where (code == 404 || code == 410) && !retriedSession {
                retriedSession = true
                _ = await sessionStore.remove(serverID: server.id)
                continue
            } catch let AssistantMCPError.unauthorized(challenge) where !retriedAuth {
                if let authorizer, (try? await authorizer.handleUnauthorized(for: server, wwwAuthenticate: challenge)) == true {
                    retriedAuth = true
                    _ = await sessionStore.remove(serverID: server.id)
                    continue
                }
                throw AssistantMCPError.unauthorized(wwwAuthenticate: challenge)
            }
        }
    }

    private func ensureStreamableSession(server: AssistantMCPServerConfig) async throws -> String? {
        if let cached = await sessionStore.session(for: server), cached.initialized {
            return cached.sessionID
        }
        let url = try Self.validatedEndpointURL(server.endpointURL)
        do {
            let (_, sessionID) = try await sendJSONRPCWithHeaders(
                endpointURL: url,
                server: server,
                sessionID: nil,
                requestID: UUID().uuidString,
                method: "initialize",
                params: Self.initializeParams()
            )
            await sendJSONRPCNotification(
                endpointURL: url,
                server: server,
                sessionID: sessionID,
                method: "notifications/initialized",
                params: [:]
            )
            await sessionStore.store(server: server, sessionID: sessionID)
            return sessionID
        } catch let error as AssistantMCPError {
            if case .unauthorized = error {
                throw error
            }
            // Some lightweight stateless servers skip `initialize`; allow direct RPC fallback.
            await sessionStore.store(server: server, sessionID: nil)
            return nil
        } catch {
            await sessionStore.store(server: server, sessionID: nil)
            return nil
        }
    }

    private func sendCancelledNotification(
        server: AssistantMCPServerConfig,
        sessionID: String?,
        requestID: String
    ) async {
        guard let url = try? Self.validatedEndpointURL(server.endpointURL) else { return }
        await sendJSONRPCNotification(
            endpointURL: url,
            server: server,
            sessionID: sessionID,
            method: "notifications/cancelled",
            params: [
                "requestId": requestID,
                "reason": "User cancelled",
            ]
        )
    }

    // MARK: - Legacy SSE Transport Flow (GET event stream -> endpoint -> POST + SSE correlation)

    private func listToolsLegacySSE(server: AssistantMCPServerConfig) async throws -> [AssistantMCPToolDescriptor] {
        try await withLegacySSEConnection(server: server) { postURL, mailbox in
            var collected: [AssistantMCPToolDescriptor] = []
            var cursor: String?
            var page = 0

            repeat {
                var params: [String: Any] = [:]
                if let cursor, !cursor.isEmpty {
                    params["cursor"] = cursor
                }
                let result = try await self.sendLegacySSERPC(
                    postURL: postURL,
                    server: server,
                    mailbox: mailbox,
                    requestID: UUID().uuidString,
                    method: "tools/list",
                    params: params
                )
                if let toolsArray = result["tools"]?.array {
                    collected.append(contentsOf: Self.decodeToolDescriptors(toolsArray, server: server))
                }
                cursor = result["nextCursor"]?.string
                page += 1
            } while cursor != nil && !(cursor ?? "").isEmpty && page < Self.maxPaginationPages

            return collected
        }
    }

    private func callToolLegacySSE(
        server: AssistantMCPServerConfig,
        toolName: String,
        arguments: [String: Any]
    ) async throws -> AssistantJSONValue {
        let sendableArgs = AssistantJSONValue.fromFoundationObject(arguments) ?? .object([:])
        return try await withLegacySSEConnection(server: server) { postURL, mailbox in
            let requestID = UUID().uuidString
            return try await withTaskCancellationHandler {
                try await self.sendLegacySSERPC(
                    postURL: postURL,
                    server: server,
                    mailbox: mailbox,
                    requestID: requestID,
                    method: "tools/call",
                    params: [
                        "name": toolName,
                        "arguments": sendableArgs.toFoundationObject(),
                    ]
                )
            } onCancel: {
                Task.detached {
                    await self.sendJSONRPCNotification(
                        endpointURL: postURL,
                        server: server,
                        sessionID: nil,
                        method: "notifications/cancelled",
                        params: [
                            "requestId": requestID,
                            "reason": "User cancelled",
                        ]
                    )
                }
            }
        }
    }

    private func withLegacySSEConnection<T: Sendable>(
        server: AssistantMCPServerConfig,
        operation: @Sendable (URL, LegacySSERPCMailbox) async throws -> T
    ) async throws -> T {
        let sseURL = try Self.validatedEndpointURL(server.endpointURL)
        let mailbox = LegacySSERPCMailbox()

        var request = URLRequest(url: sseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 120
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        await applyHeaders(for: server, to: &request)

        let readerTask = Task {
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    await mailbox.failAll(AssistantMCPError.invalidJSONRPCResponse)
                    return
                }
                if http.statusCode == 401 {
                    let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate")
                    await mailbox.failAll(AssistantMCPError.unauthorized(wwwAuthenticate: challenge))
                    return
                }
                guard (200 ..< 300).contains(http.statusCode) else {
                    await mailbox.failAll(AssistantMCPError.httpStatus(http.statusCode, ""))
                    return
                }

                var currentEvent = "message"
                var dataLines: [String] = []

                func flushEvent() async {
                    guard !dataLines.isEmpty else {
                        currentEvent = "message"
                        return
                    }
                    let joined = dataLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    let eventName = currentEvent
                    dataLines.removeAll(keepingCapacity: true)
                    currentEvent = "message"

                    if eventName == "endpoint", !joined.isEmpty {
                        if let resolved = Self.resolveSSEEndpoint(joined, relativeTo: sseURL) {
                            await mailbox.resolveEndpoint(resolved)
                        }
                        return
                    }
                    if let payloadData = joined.data(using: .utf8),
                       let envelope = try? JSONDecoder().decode(AssistantJSONValue.self, from: payloadData)
                    {
                        await mailbox.deliverMessage(envelope)
                    }
                }

                for try await rawLine in bytes.lines {
                    try Task.checkCancellation()
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    if line.isEmpty {
                        await flushEvent()
                        continue
                    }
                    if line.hasPrefix("event:") {
                        // URLSession.AsyncBytes.lines omits blank lines; flush prior buffered event if present.
                        if !dataLines.isEmpty {
                            await flushEvent()
                        }
                        currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("data:") {
                        let body = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        dataLines.append(body)
                        // Immediately handle single-line endpoint/JSON events because `bytes.lines` strips blank separators.
                        if currentEvent == "endpoint" || body.hasSuffix("}") {
                            await flushEvent()
                        }
                    }
                }
                await flushEvent()
                await mailbox.failAll(AssistantMCPError.sseEndpointMissing)
            } catch {
                await mailbox.failAll(error)
            }
        }

        defer { readerTask.cancel() }

        let postURL = try await mailbox.waitForEndpoint()
        _ = try? await sendLegacySSERPC(
            postURL: postURL,
            server: server,
            mailbox: mailbox,
            requestID: UUID().uuidString,
            method: "initialize",
            params: Self.initializeParams()
        )
        await sendJSONRPCNotification(
            endpointURL: postURL,
            server: server,
            sessionID: nil,
            method: "notifications/initialized",
            params: [:]
        )

        return try await operation(postURL, mailbox)
    }

    private func sendLegacySSERPC(
        postURL: URL,
        server: AssistantMCPServerConfig,
        mailbox: LegacySSERPCMailbox,
        requestID: String,
        method: String,
        params: [String: Any]
    ) async throws -> AssistantJSONValue {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": method,
            "params": params,
        ]
        var request = URLRequest(url: postURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        await applyHeaders(for: server, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AssistantMCPError.invalidJSONRPCResponse
        }
        if http.statusCode == 401 {
            throw AssistantMCPError.unauthorized(wwwAuthenticate: http.value(forHTTPHeaderField: "WWW-Authenticate"))
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let body = String(data: data.prefix(512), encoding: .utf8) ?? ""
            throw AssistantMCPError.httpStatus(http.statusCode, body)
        }

        // If the server returned the JSON-RPC response directly in HTTP 200 body, use it immediately.
        if !data.isEmpty, let direct = try? Self.extractJSONRPCResult(from: data) {
            return direct
        }
        // Standard legacy SSE returns 202 Accepted and delivers the matching response over the SSE stream.
        let envelope = try await mailbox.waitForResponse(id: requestID)
        return try Self.unwrapRPCEnvelope(envelope)
    }

    // MARK: - Low-Level JSON-RPC Transport Helpers

    private func sendJSONRPCWithHeaders(
        endpointURL url: URL,
        server: AssistantMCPServerConfig,
        sessionID: String?,
        requestID: String,
        method: String,
        params: [String: Any]
    ) async throws -> (AssistantJSONValue, String?) {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": method,
            "params": params,
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let sessionID, !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        await applyHeaders(for: server, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AssistantMCPError.invalidJSONRPCResponse
        }
        if http.statusCode == 401 {
            throw AssistantMCPError.unauthorized(wwwAuthenticate: http.value(forHTTPHeaderField: "WWW-Authenticate"))
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let body = String(data: data.prefix(512), encoding: .utf8) ?? ""
            throw AssistantMCPError.httpStatus(http.statusCode, body)
        }

        let nextSessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id") ?? sessionID
        let parsed = try Self.extractJSONRPCResult(from: data)
        return (parsed, nextSessionID)
    }

    private func sendJSONRPCNotification(
        endpointURL url: URL,
        server: AssistantMCPServerConfig,
        sessionID: String?,
        method: String,
        params: [String: Any]
    ) async {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "method": method,
            "params": params,
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let sessionID, !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        await applyHeaders(for: server, to: &request)
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await session.data(for: request)
    }

    private func applyHeaders(for server: AssistantMCPServerConfig, to request: inout URLRequest) async {
        for (key, value) in server.headers where !key.trimmingCharacters(in: .whitespaces).isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let hasManualAuth = server.headers.keys.contains { $0.caseInsensitiveCompare("Authorization") == .orderedSame }
        if !hasManualAuth, let authorizer,
           let authHeaders = try? await authorizer.authorizationHeaders(for: server)
        {
            for (key, value) in authHeaders where !key.trimmingCharacters(in: .whitespaces).isEmpty {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
    }

    private static func initializeParams() -> [String: Any] {
        [
            "protocolVersion": "2025-03-26",
            "capabilities": [:],
            "clientInfo": [
                "name": "AssistantKit",
                "version": "1.0",
            ],
        ]
    }

    private static func validatedEndpointURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw AssistantMCPError.invalidEndpoint(raw)
        }
        return url
    }

    public static func resolveSSEEndpoint(_ advertised: String, relativeTo sseURL: URL) -> URL? {
        let trimmed = advertised.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let absolute = URL(string: trimmed), let scheme = absolute.scheme?.lowercased(),
           scheme == "http" || scheme == "https"
        {
            return absolute
        }
        return URL(string: trimmed, relativeTo: sseURL)?.absoluteURL
    }

    private static func decodeToolDescriptors(
        _ toolsArray: [AssistantJSONValue],
        server: AssistantMCPServerConfig
    ) -> [AssistantMCPToolDescriptor] {
        toolsArray.compactMap { item -> AssistantMCPToolDescriptor? in
            guard let name = item["name"]?.string, !name.isEmpty else { return nil }
            let desc = item["description"]?.string ?? ""
            let schema = normalizedObjectSchema(item["inputSchema"])
            return AssistantMCPToolDescriptor(
                serverID: server.id,
                serverName: server.name,
                name: name,
                description: desc,
                inputSchema: schema
            )
        }
    }

    public static func parseToolCallResult(_ result: AssistantJSONValue) -> AssistantToolOutput {
        let isError = result["isError"]?.bool ?? false
        var chunks: [String] = []
        var images: [LLMImageAttachment] = []
        var audio: [LLMAudioAttachment] = []
        var references: [String] = []
        if let content = result["content"]?.array {
            for item in content {
                let blockType = item["type"]?.string ?? ""
                if let text = item["text"]?.string, !text.isEmpty {
                    chunks.append(text)
                } else if blockType == "image" {
                    let mime = item["mimeType"]?.string ?? "image/png"
                    if let b64 = item["data"]?.string,
                       let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                       !decoded.isEmpty
                    {
                        images.append(LLMImageAttachment(data: decoded, mimeType: mime))
                        chunks.append("[MCP Image (\(mime), \(decoded.count) bytes)]")
                    } else {
                        let byteEstimate = ((item["data"]?.string?.count ?? 0) * 3) / 4
                        chunks.append("[MCP Image (\(mime), ~\(byteEstimate) bytes)]")
                    }
                } else if blockType == "audio" {
                    let mime = item["mimeType"]?.string ?? "audio/wav"
                    if let b64 = item["data"]?.string,
                       let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                       !decoded.isEmpty
                    {
                        let format = AssistantAudioProcessor.formatToken(fromMIMEType: mime)
                        audio.append(LLMAudioAttachment(data: decoded, format: format, mimeType: mime))
                        chunks.append("[MCP Audio (\(mime), \(decoded.count) bytes)]")
                    } else {
                        let byteEstimate = ((item["data"]?.string?.count ?? 0) * 3) / 4
                        chunks.append("[MCP Audio (\(mime), ~\(byteEstimate) bytes)]")
                    }
                } else if let uri = item["resource"]?["uri"]?.string {
                    let resText = item["resource"]?["text"]?.string ?? uri
                    chunks.append(resText)
                    if let url = URL(string: uri),
                       let scheme = url.scheme?.lowercased(),
                       scheme == "http" || scheme == "https"
                    {
                        references.append(uri)
                    }
                }
            }
        }
        let body = chunks.isEmpty
            ? result.encodedString(pretty: true)
            : chunks.joined(separator: "\n")
        return AssistantToolOutput(
            text: body,
            isError: isError,
            images: images,
            audio: audio,
            references: references
        )
    }

    /// Parses either a direct JSON-RPC payload or an SSE `data:` framed payload.
    public static func extractJSONRPCResult(from data: Data) throws -> AssistantJSONValue {
        if let decoded = try? JSONDecoder().decode(AssistantJSONValue.self, from: data) {
            return try unwrapRPCEnvelope(decoded)
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw AssistantMCPError.invalidJSONRPCResponse
        }
        var lastDataPayload: Data?
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let body = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty, body != "[DONE]", let jsonData = body.data(using: .utf8) {
                lastDataPayload = jsonData
            }
        }
        guard let lastDataPayload,
              let decoded = try? JSONDecoder().decode(AssistantJSONValue.self, from: lastDataPayload)
        else {
            throw AssistantMCPError.invalidJSONRPCResponse
        }
        return try unwrapRPCEnvelope(decoded)
    }

    private static func unwrapRPCEnvelope(_ envelope: AssistantJSONValue) throws -> AssistantJSONValue {
        if let error = envelope["error"] {
            let code = error["code"]?.int ?? -1
            let message = error["message"]?.string ?? "Unknown MCP error"
            throw AssistantMCPError.rpcError(code: code, message: message)
        }
        if let result = envelope["result"] {
            return result
        }
        throw AssistantMCPError.invalidJSONRPCResponse
    }

    /// Ensures tool input schemas always have a root `type: "object"` structure.
    public static func normalizedObjectSchema(_ raw: AssistantJSONValue?) -> AssistantJSONValue {
        guard case var .object(dict) = raw else {
            return .object(["type": .string("object"), "properties": .object([:])])
        }
        if dict["type"] == nil {
            dict["type"] = .string("object")
        }
        if dict["properties"] == nil {
            dict["properties"] = .object([:])
        }
        return .object(dict)
    }
}

// MARK: - AssistantTool Bridge

public final class AssistantMCPTool: AssistantTool, @unchecked Sendable {
    public let server: AssistantMCPServerConfig
    public let descriptor: AssistantMCPToolDescriptor
    private let client: AssistantMCPClient

    public let functionName: String
    public let displayName: String
    public let activeStatusText: String
    public let systemImage = "puzzlepiece.extension"
    public let groupID = AssistantToolGroupDescriptor.mcpGroupID
    public let access: AssistantToolAccess
    public let schema: LLMToolSchema

    public init(
        server: AssistantMCPServerConfig,
        descriptor: AssistantMCPToolDescriptor,
        client: AssistantMCPClient = AssistantMCPClient()
    ) {
        self.server = server
        self.descriptor = descriptor
        self.client = client
        let sanitizedServer = server.name
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9_]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let prefix = sanitizedServer.isEmpty ? "mcp" : "mcp_\(sanitizedServer)"
        self.functionName = "\(prefix)__\(descriptor.name)"
        self.displayName = "\(server.name): \(descriptor.name)"
        self.activeStatusText = String(localized: "Running \(descriptor.name)…", bundle: .module)
        self.access = server.requireApproval ? .approvalGated : .readOnly

        self.schema = LLMToolSchema(
            name: functionName,
            description: descriptor.description.isEmpty
                ? "MCP tool \(descriptor.name) on \(server.name)"
                : "[\(server.name)] \(descriptor.description)",
            inputSchema: descriptor.inputSchema
        )
    }

    public func riskAssessment(for _: AssistantToolArguments) -> AssistantRiskAssessment {
        server.requireApproval
            ? AssistantRiskAssessment(
                level: .modify,
                reasons: [String(localized: "Calls external MCP server \(server.name)", bundle: .module)]
            )
            : AssistantRiskAssessment(level: .readOnly)
    }

    public func execute(
        _ arguments: AssistantToolArguments,
        context: AssistantToolContext
    ) async throws -> AssistantToolOutput {
        if access == .approvalGated, let gate = context.approvalGate {
            let decision = await gate.request(
                AssistantApprovalRequest(
                    conversationID: context.conversationID,
                    client: context.clientName,
                    toolName: functionName,
                    title: displayName,
                    icon: systemImage,
                    source: server.name,
                    reason: context.reason,
                    detail: server.endpointURL,
                    argumentsJSON: context.rawArgumentsJSON,
                    argumentOrder: context.argumentOrder,
                    risk: riskAssessment(for: arguments)
                )
            )
            if decision == .deny {
                throw AssistantToolError.denied
            }
        }
        return try await client.callTool(
            server: server,
            toolName: descriptor.name,
            arguments: arguments.decodedDictionary()
        )
    }
}

// MARK: - Observable MCP Service

@MainActor
@Observable
public final class AssistantMCPService {
    public private(set) var servers: [AssistantMCPServerConfig] = []
    public private(set) var discoveredTools: [UUID: [AssistantMCPToolDescriptor]] = [:]
    public private(set) var lastErrors: [UUID: String] = [:]
    public private(set) var refreshingServerIDs: Set<UUID> = []

    private let storageKey: String
    private let defaults: UserDefaults
    private let client: AssistantMCPClient
    private let keychain: AssistantKeychain?

    public init(
        storageNamespace: String = AssistantConfiguration.default.storageNamespace,
        keychainService: String? = nil,
        defaults: UserDefaults = .standard,
        client: AssistantMCPClient = AssistantMCPClient(),
        storeSensitiveHeadersInKeychain: Bool = true
    ) {
        self.storageKey = "\(storageNamespace).mcpServers.v1"
        self.defaults = defaults
        self.client = client
        self.keychain = storeSensitiveHeadersInKeychain
            ? AssistantKeychain(service: keychainService ?? "\(storageNamespace).mcp.headers")
            : nil

        if let data = defaults.data(forKey: storageKey),
           var decoded = try? JSONDecoder().decode([AssistantMCPServerConfig].self, from: data)
        {
            var migratedLegacySecrets = false
            for idx in decoded.indices {
                let (plainHeaders, legacySecretHeaders) = Self.partitionHeaders(decoded[idx].headers)
                var merged = plainHeaders
                if let storedSecrets = loadSecretHeadersFromKeychain(for: decoded[idx].id) {
                    for (k, v) in storedSecrets {
                        merged[k] = v
                    }
                }
                if !legacySecretHeaders.isEmpty {
                    for (k, v) in legacySecretHeaders {
                        merged[k] = v
                    }
                    saveSecretHeadersToKeychain(
                        Self.partitionHeaders(merged).sensitive,
                        for: decoded[idx].id
                    )
                    migratedLegacySecrets = true
                }
                decoded[idx].headers = merged
            }
            self.servers = decoded
            if migratedLegacySecrets {
                persist()
            }
        }
    }

    public var enabledToolCount: Int {
        servers.filter(\.isEnabled).reduce(0) { acc, server in
            acc + (discoveredTools[server.id]?.count ?? 0)
        }
    }

    @discardableResult
    public func upsert(_ server: AssistantMCPServerConfig) -> AssistantMCPServerConfig {
        if let idx = servers.firstIndex(where: { $0.id == server.id }) {
            let previous = servers[idx]
            servers[idx] = server
            if previous.endpointURL != server.endpointURL || previous.transport != server.transport {
                let client = self.client
                Task.detached { await client.disconnect(server: previous) }
            }
        } else {
            servers.append(server)
        }
        saveSecretHeadersToKeychain(Self.partitionHeaders(server.headers).sensitive, for: server.id)
        persist()
        return server
    }

    public func delete(id: UUID) {
        if let existing = servers.first(where: { $0.id == id }) {
            let client = self.client
            Task.detached { await client.disconnect(server: existing) }
        }
        servers.removeAll { $0.id == id }
        discoveredTools.removeValue(forKey: id)
        lastErrors.removeValue(forKey: id)
        saveSecretHeadersToKeychain([:], for: id)
        persist()
    }

    public func toggleEnabled(id: UUID) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[idx].isEnabled.toggle()
        if !servers[idx].isEnabled {
            let server = servers[idx]
            let client = self.client
            Task.detached { await client.disconnect(server: server) }
        }
        persist()
    }

    public func refreshTools(for serverID: UUID) async {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        refreshingServerIDs.insert(serverID)
        lastErrors.removeValue(forKey: serverID)
        defer { refreshingServerIDs.remove(serverID) }

        do {
            let tools = try await client.listTools(server: server)
            discoveredTools[serverID] = tools
        } catch {
            lastErrors[serverID] = error.localizedDescription
        }
    }

    public func refreshAllEnabledServers() async {
        for server in servers where server.isEnabled {
            await refreshTools(for: server.id)
        }
    }

    /// Instantiates live `AssistantTool` wrappers for all enabled MCP servers.
    public func makeAssistantTools() -> [any AssistantTool] {
        var result: [any AssistantTool] = []
        for server in servers where server.isEnabled {
            let descriptors = discoveredTools[server.id] ?? []
            for descriptor in descriptors {
                result.append(AssistantMCPTool(server: server, descriptor: descriptor, client: client))
            }
        }
        return result
    }

    /// Classifies headers that carry secrets and must be stored in Keychain rather than `UserDefaults`.
    public nonisolated static func isSensitiveHeaderName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key", "x-auth-token"].contains(lower) {
            return true
        }
        return lower.contains("token") || lower.contains("secret") || lower.contains("key") || lower.contains("auth")
    }

    public nonisolated static func partitionHeaders(
        _ headers: [String: String]
    ) -> (nonSensitive: [String: String], sensitive: [String: String]) {
        var plain: [String: String] = [:]
        var secret: [String: String] = [:]
        for (key, value) in headers {
            if isSensitiveHeaderName(key) {
                secret[key] = value
            } else {
                plain[key] = value
            }
        }
        return (plain, secret)
    }

    private func loadSecretHeadersFromKeychain(for serverID: UUID) -> [String: String]? {
        guard let keychain,
              let raw = try? keychain.getString(serverID.uuidString),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else { return nil }
        return decoded
    }

    private func saveSecretHeadersToKeychain(_ headers: [String: String], for serverID: UUID) {
        guard let keychain else { return }
        if headers.isEmpty {
            try? keychain.remove(serverID.uuidString)
            return
        }
        guard let data = try? JSONEncoder().encode(headers),
              let json = String(data: data, encoding: .utf8)
        else { return }
        try? keychain.set(json, key: serverID.uuidString)
    }

    private func persist() {
        let sanitizedServers: [AssistantMCPServerConfig] = servers.map { server in
            guard keychain != nil else { return server }
            var copy = server
            copy.headers = Self.partitionHeaders(server.headers).nonSensitive
            return copy
        }
        guard let data = try? JSONEncoder().encode(sanitizedServers) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
