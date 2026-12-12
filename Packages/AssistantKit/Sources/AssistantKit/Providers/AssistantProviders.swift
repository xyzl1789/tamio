//
//  AssistantProviders.swift
//  AssistantKit
//
//  Cross-platform multi-provider AI configuration and Keychain-backed
//  credential store supporting on-device Apple Intelligence, Private Cloud
//  Compute, OpenAI-compatible, and Anthropic Messages remote providers.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import Observation
#if os(macOS)
import Security
#endif
import SwiftUI

private final class AvailabilityObserverToken: @unchecked Sendable {
    private let token: any NSObjectProtocol

    init(_ token: any NSObjectProtocol) {
        self.token = token
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

private extension Notification.Name {
    static let assistantAppleAvailabilityDidRefresh = Notification.Name("AssistantKit.AppleAvailabilityDidRefresh")
}

// MARK: - Thread-Safe Availability Cache

private final class AppleAvailabilityCache: @unchecked Sendable {
    static let shared = AppleAvailabilityCache()

    private let lock = NSLock()
    private var appleStatus: AppleIntelligenceStatus?
    private var appleUpdatedAt: Date?
    private var pccStatus: ApplePrivateCloudComputeStatus?
    private var pccUpdatedAt: Date?
    private var appleRefreshInFlight = false
    private var pccRefreshInFlight = false
    private let ttl: TimeInterval = 30

    func cachedApple() -> (status: AppleIntelligenceStatus?, stale: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let stale = appleUpdatedAt.map { Date().timeIntervalSince($0) > ttl } ?? true
        return (appleStatus, stale)
    }

    func storeApple(_ status: AppleIntelligenceStatus) {
        lock.lock()
        appleStatus = status
        appleUpdatedAt = Date()
        appleRefreshInFlight = false
        lock.unlock()
    }

    func beginAppleRefreshIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !appleRefreshInFlight else { return false }
        appleRefreshInFlight = true
        return true
    }

    func cachedPCC() -> (status: ApplePrivateCloudComputeStatus?, stale: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let stale = pccUpdatedAt.map { Date().timeIntervalSince($0) > ttl } ?? true
        return (pccStatus, stale)
    }

    func storePCC(_ status: ApplePrivateCloudComputeStatus) {
        lock.lock()
        pccStatus = status
        pccUpdatedAt = Date()
        pccRefreshInFlight = false
        lock.unlock()
    }

    func beginPCCRefreshIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !pccRefreshInFlight else { return false }
        pccRefreshInFlight = true
        return true
    }
}

// MARK: - Apple Intelligence Availability

public nonisolated enum AppleIntelligenceStatus: Equatable, Sendable {
    case available
    case requiresNewerOS
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case unavailable

    /// Non-blocking read of the cached availability state. Never performs synchronous
    /// `FoundationModels` XPC on the main thread; triggers a background refresh when stale.
    public static var current: AppleIntelligenceStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let snapshot = AppleAvailabilityCache.shared.cachedApple()
            if let status = snapshot.status {
                if snapshot.stale {
                    scheduleBackgroundRefresh()
                }
                return status
            }
            if Thread.isMainThread {
                scheduleBackgroundRefresh()
                return .unavailable
            }
            let live = queryLive()
            AppleAvailabilityCache.shared.storeApple(live)
            return live
        }
        #endif
        return .requiresNewerOS
    }

    /// Probes `SystemLanguageModel.default.availability` off the main thread and updates the cache.
    @discardableResult
    public static func refresh() async -> AppleIntelligenceStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            let live = await Task.detached(priority: .utility) {
                queryLive()
            }.value
            AppleAvailabilityCache.shared.storeApple(live)
            return live
        }
        #endif
        return .requiresNewerOS
    }

    private static func scheduleBackgroundRefresh() {
        guard AppleAvailabilityCache.shared.beginAppleRefreshIfNeeded() else { return }
        Task.detached(priority: .utility) {
            let live = queryLive()
            AppleAvailabilityCache.shared.storeApple(live)
            await MainActor.run {
                NotificationCenter.default.post(name: .assistantAppleAvailabilityDidRefresh, object: nil)
            }
        }
    }

    fileprivate static func queryLive() -> AppleIntelligenceStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case let .unavailable(reason):
                switch reason {
                case .deviceNotEligible:
                    return .deviceNotEligible
                case .appleIntelligenceNotEnabled:
                    return .notEnabled
                case .modelNotReady:
                    return .modelNotReady
                @unknown default:
                    return .unavailable
                }
            }
        }
        #endif
        return .requiresNewerOS
    }

    public var localizedDescription: String {
        switch self {
        case .available:
            return String(localized: "Runs on device with no API key required.", bundle: .module)
        case .requiresNewerOS:
            #if os(macOS)
            return String(localized: "Requires macOS 26 or later. Configure a remote AI provider instead.", bundle: .module)
            #else
            return String(localized: "Requires iOS 26 or later. Configure a remote AI provider instead.", bundle: .module)
            #endif
        case .deviceNotEligible:
            return String(localized: "This device does not support Apple Intelligence. Configure a remote AI provider instead.", bundle: .module)
        case .notEnabled:
            return String(localized: "Enable Apple Intelligence in Settings, or configure a remote AI provider.", bundle: .module)
        case .modelNotReady:
            return String(localized: "Apple Intelligence model is downloading. You can also configure a remote AI provider.", bundle: .module)
        case .unavailable:
            return String(localized: "Apple Intelligence is currently unavailable. Configure a remote AI provider instead.", bundle: .module)
        }
    }
}

// MARK: - Apple Intelligence Private Cloud Compute Availability

nonisolated enum PrivateCloudComputeEntitlement {
    static let key = "com.apple.developer.private-cloud-compute"

    static let isGranted: Bool = {
        #if targetEnvironment(simulator)
        return false
        #elseif os(macOS)
        // FoundationModels checks the running process's code-signature entitlement
        // and traps with fatalError when absent. On macOS, inspect SecTask first so
        // signed apps succeed regardless of whether `embedded.provisionprofile` sits
        // in `Contents/` rather than `Contents/Resources/`.
        if let task = SecTaskCreateFromSelf(nil) {
            var error: Unmanaged<CFError>?
            let value = SecTaskCopyValueForEntitlement(task, key as CFString, &error)
            if let boolValue = value as? Bool {
                return boolValue
            }
            if let cfError = error?.takeRetainedValue() {
                _ = cfError
            } else {
                return false
            }
        }
        return profileGrantsEntitlement(in: .main)
        #else
        return profileGrantsEntitlement(in: .main)
        #endif
    }()

    static func embeddedProfileURL(in bundle: Bundle) -> URL? {
        #if os(macOS)
        let contentsProfile = bundle.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("embedded.provisionprofile")
        if FileManager.default.fileExists(atPath: contentsProfile.path) {
            return contentsProfile
        }
        return bundle.url(forResource: "embedded", withExtension: "provisionprofile")
        #else
        return bundle.url(forResource: "embedded", withExtension: "mobileprovision")
        #endif
    }

    static func profileGrantsEntitlement(in bundle: Bundle) -> Bool {
        guard let url = embeddedProfileURL(in: bundle),
              let raw = try? Data(contentsOf: url)
        else {
            return false
        }
        return profileDataGrantsEntitlement(raw)
    }

    static func profileDataGrantsEntitlement(_ raw: Data) -> Bool {
        guard let text = String(data: raw, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>")
        else {
            return false
        }
        let xmlString = String(text[start.lowerBound ..< end.upperBound])
        guard let plistData = xmlString.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else {
            return false
        }
        return (entitlements[key] as? Bool) == true
    }
}

public nonisolated enum ApplePrivateCloudComputeStatus: Equatable, Sendable {
    case available
    case missingEntitlement
    case requiresNewerOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case systemNotReady
    case unavailable

    public static var current: ApplePrivateCloudComputeStatus {
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            let snapshot = AppleAvailabilityCache.shared.cachedPCC()
            if let status = snapshot.status {
                if snapshot.stale {
                    scheduleBackgroundRefresh()
                }
                return status
            }
            if Thread.isMainThread {
                scheduleBackgroundRefresh()
                return .unavailable
            }
            let live = queryLive()
            AppleAvailabilityCache.shared.storePCC(live)
            return live
        }
        #endif
        return .requiresNewerOS
    }

    @discardableResult
    public static func refresh() async -> ApplePrivateCloudComputeStatus {
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            let live = await Task.detached(priority: .utility) {
                queryLive()
            }.value
            AppleAvailabilityCache.shared.storePCC(live)
            return live
        }
        #endif
        return .requiresNewerOS
    }

    private static func scheduleBackgroundRefresh() {
        guard AppleAvailabilityCache.shared.beginPCCRefreshIfNeeded() else { return }
        Task.detached(priority: .utility) {
            let live = queryLive()
            AppleAvailabilityCache.shared.storePCC(live)
            await MainActor.run {
                NotificationCenter.default.post(name: .assistantAppleAvailabilityDidRefresh, object: nil)
            }
        }
    }

    fileprivate static func queryLive() -> ApplePrivateCloudComputeStatus {
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            guard PrivateCloudComputeEntitlement.isGranted else {
                return .missingEntitlement
            }
            switch PrivateCloudComputeLanguageModel().availability {
            case .available:
                return .available
            case let .unavailable(reason):
                switch reason {
                case .deviceNotEligible:
                    return .deviceNotEligible
                case .systemNotReady:
                    if SystemLanguageModel.default.availability == .unavailable(.appleIntelligenceNotEnabled) {
                        return .appleIntelligenceNotEnabled
                    }
                    return .systemNotReady
                @unknown default:
                    return .unavailable
                }
            }
        }
        #endif
        return .requiresNewerOS
    }

    public var isEligibleHardwareAndOS: Bool {
        switch self {
        case .requiresNewerOS, .deviceNotEligible, .missingEntitlement:
            return false
        default:
            return true
        }
    }

    public var localizedDescription: String {
        switch self {
        case .available:
            return String(localized: "Runs on Apple's Private Cloud Compute with end-to-end privacy and no API key required.", bundle: .module)
        case .missingEntitlement:
            return String(localized: "This build is signed without Apple's managed Private Cloud Compute entitlement.", bundle: .module)
        case .requiresNewerOS:
            #if os(macOS)
            return String(localized: "Requires macOS 27 or later with Private Cloud Compute entitlement.", bundle: .module)
            #else
            return String(localized: "Requires iOS 27 or later with Private Cloud Compute entitlement.", bundle: .module)
            #endif
        case .deviceNotEligible:
            return String(localized: "This device does not support Apple Intelligence Private Cloud Compute.", bundle: .module)
        case .appleIntelligenceNotEnabled:
            return String(localized: "Turn on Apple Intelligence in System Settings to use Private Cloud Compute.", bundle: .module)
        case .systemNotReady:
            return String(localized: "Private Cloud Compute is not ready yet. Check your network, iCloud sign-in, or app entitlement.", bundle: .module)
        case .unavailable:
            return String(localized: "Apple Intelligence Private Cloud Compute is currently unavailable.", bundle: .module)
        }
    }
}

// MARK: - Wire Format & Provider Kind

public nonisolated enum AIWireFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case openAIChatCompletions
    case openAIResponses
    case anthropicMessages

    public var chatEndpointPath: String {
        switch self {
        case .openAIChatCompletions:
            "chat/completions"
        case .openAIResponses:
            "responses"
        case .anthropicMessages:
            "messages"
        }
    }

    public var displayBadgeText: String {
        switch self {
        case .openAIChatCompletions:
            "OpenAI API"
        case .openAIResponses:
            "Responses API"
        case .anthropicMessages:
            "Anthropic API"
        }
    }
}

public nonisolated enum AIProviderKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case openAI
    case anthropic
    case gemini
    case deepSeek
    case openRouter
    case magpie
    case xAI
    case ollama
    case openAICompatible
    case anthropicCompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic Claude"
        case .gemini: "Google Gemini"
        case .deepSeek: "DeepSeek"
        case .openRouter: "OpenRouter"
        case .magpie: "Magpie"
        case .xAI: "xAI Grok"
        case .ollama: String(localized: "Ollama (Local)", bundle: .module)
        case .openAICompatible: String(localized: "OpenAI Compatible", bundle: .module)
        case .anthropicCompatible: String(localized: "Anthropic Compatible", bundle: .module)
        }
    }

    public var shortDescription: String {
        switch self {
        case .openAI: "GPT-4.1 · o4-mini"
        case .anthropic: "Claude Sonnet · Haiku"
        case .gemini: "Gemini 2.5 Flash / Pro"
        case .deepSeek: "DeepSeek Chat / Reasoner"
        case .openRouter: String(localized: "Multi-model router", bundle: .module)
        case .magpie: String(localized: "Local AI gateway", bundle: .module)
        case .xAI: "Grok 3"
        case .ollama: String(localized: "LAN / self-hosted", bundle: .module)
        case .openAICompatible: String(localized: "Custom /v1 endpoint", bundle: .module)
        case .anthropicCompatible: String(localized: "Custom Messages API", bundle: .module)
        }
    }

    public var systemImage: String {
        switch self {
        case .openAI: "sparkles"
        case .anthropic: "brain.head.profile"
        case .gemini: "wand.and.stars"
        case .deepSeek: "magnifyingglass.circle"
        case .openRouter: "network"
        case .magpie: "bird"
        case .xAI: "bolt.circle"
        case .ollama: "desktopcomputer"
        case .openAICompatible: "server.rack"
        case .anthropicCompatible: "slider.horizontal.3"
        }
    }

    public var tintColor: Color {
        switch self {
        case .openAI: .green
        case .anthropic: .orange
        case .gemini: .blue
        case .deepSeek: .indigo
        case .openRouter: .purple
        case .magpie: .teal
        case .xAI: .primary
        case .ollama: .secondary
        case .openAICompatible: .cyan
        case .anthropicCompatible: .pink
        }
    }

    public var protocolBadgeText: String {
        wireFormat.displayBadgeText
    }

    public var wireFormat: AIWireFormat {
        switch self {
        case .anthropic, .anthropicCompatible:
            return .anthropicMessages
        case .openAI, .gemini, .deepSeek, .openRouter, .magpie, .xAI, .ollama, .openAICompatible:
            return .openAIChatCompletions
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .deepSeek: "https://api.deepseek.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .magpie: "http://127.0.0.1:3425/v1"
        case .xAI: "https://api.x.ai/v1"
        case .ollama: "http://localhost:11434/v1"
        case .openAICompatible: "https://api.openai.com/v1"
        case .anthropicCompatible: "https://api.anthropic.com/v1"
        }
    }

    public var defaultAppendV1Suffix: Bool {
        switch self {
        case .gemini, .openRouter: false
        default: true
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollama && self != .magpie
    }

    public var defaultAuthToken: String? {
        switch self {
        case .magpie: "magpie-assistant"
        default: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .openAI:
            ["gpt-4.1-mini", "gpt-4.1", "gpt-4o-mini", "gpt-4o", "o4-mini"]
        case .anthropic:
            ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        case .gemini:
            ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"]
        case .deepSeek:
            ["deepseek-chat", "deepseek-reasoner"]
        case .openRouter:
            ["anthropic/claude-sonnet-4", "openai/gpt-4.1-mini", "google/gemini-2.5-flash", "deepseek/deepseek-chat-v3-0324"]
        case .magpie:
            ["anthropic/claude-sonnet-4-6", "openai/gpt-5.4", "google/gemini-2.5-pro", "deepseek/deepseek-chat"]
        case .xAI:
            ["grok-3-mini", "grok-3", "grok-2-latest"]
        case .ollama:
            ["qwen2.5:14b", "llama3.3", "deepseek-r1:14b", "mistral"]
        case .openAICompatible:
            ["gpt-4.1-mini", "gpt-4o-mini", "deepseek-chat"]
        case .anthropicCompatible:
            ["claude-sonnet-4-20250514", "claude-3-5-haiku-latest"]
        }
    }

    public var defaultModel: String {
        recommendedModels.first ?? ""
    }
}

// MARK: - Model Capabilities

public nonisolated struct AssistantModelCapabilities: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let visual = AssistantModelCapabilities(rawValue: 1 << 0)
    public static let tools = AssistantModelCapabilities(rawValue: 1 << 1)
    public static let reasoning = AssistantModelCapabilities(rawValue: 1 << 2)
    /// Sends system prompts using `"role": "developer"` (OpenAI o-series / GPT-5).
    public static let developerRole = AssistantModelCapabilities(rawValue: 1 << 3)
    /// Preserves and echoes `reasoning_content` on assistant turns during multi-round tool calls.
    public static let preservedThinking = AssistantModelCapabilities(rawValue: 1 << 4)
    /// Accepts native audio input attachments (`input_audio`).
    public static let auditory = AssistantModelCapabilities(rawValue: 1 << 5)

    /// Infers capabilities from the active selection and model identifier unless
    /// `config?.capabilitiesOverride` explicitly specifies them.
    public static func resolved(
        for selection: AIActiveSelection,
        config: AIProviderConfig?
    ) -> AssistantModelCapabilities {
        switch selection {
        case .appleIntelligence, .applePrivateCloudCompute:
            return [.tools]
        case .custom:
            if let override = config?.capabilitiesOverride {
                return override
            }
            return inferred(modelID: config?.model ?? "", providerKind: config?.kind)
        }
    }

    public static func inferred(
        modelID: String,
        providerKind: AIProviderKind? = nil
    ) -> AssistantModelCapabilities {
        let lower = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var caps: AssistantModelCapabilities = [.tools]

        let explicitNonVisualTokens = [
            "deepseek-reasoner", "deepseek-r1", "deepseek-chat", "deepseek-v3", "deepseek-v2",
            "o1-mini", "o3-mini", "codellama", "codegemma", "starcoder",
            "qwen2.5-coder", "qwen-coder", "text-embedding", "whisper",
        ]
        let explicitVisualTokens = [
            "vision", "-vl", "vl-", "gpt-4o", "gpt-4.1", "gpt-5", "gpt-4-turbo",
            "o1", "o3", "o4", "claude-3", "claude-4", "claude-sonnet", "claude-opus", "claude-haiku",
            "gemini", "grok-2-vision", "grok-3", "grok-4", "llava", "pixtral", "minicpm-v",
            "gemma-3", "gemma3", "llama-3.2-11b", "llama-3.2-90b", "llama-4", "molmo", "internvl",
        ]

        let matchesNonVisual = explicitNonVisualTokens.contains { lower.contains($0) }
        let matchesVisual = explicitVisualTokens.contains { lower.contains($0) }

        if !matchesNonVisual {
            if matchesVisual {
                caps.insert(.visual)
            } else if let providerKind {
                switch providerKind {
                case .openAI, .anthropic, .gemini, .xAI, .anthropicCompatible:
                    caps.insert(.visual)
                case .deepSeek, .ollama, .openRouter, .magpie, .openAICompatible:
                    break
                }
            }
        }

        let reasoningTokens = [
            "reasoner", "-r1", "o1", "o3", "o4", "gpt-5", "thinking", "qwq", "kimi-k2",
            "claude-3-7", "claude-sonnet-4", "claude-opus-4", "gemini-2.5", "gemini-3",
        ]
        if reasoningTokens.contains(where: { lower.contains($0) }) {
            caps.insert(.reasoning)
        }

        let baseName = lower.split(separator: "/").last.map(String.init) ?? lower
        let isOpenAIReasoningOrGPT5 = baseName == "o1" || baseName.hasPrefix("o1-")
            || baseName == "o3" || baseName.hasPrefix("o3-")
            || baseName == "o4" || baseName.hasPrefix("o4-")
            || baseName == "gpt-5" || baseName.hasPrefix("gpt-5")
        if isOpenAIReasoningOrGPT5, providerKind == .openAI {
            caps.insert(.developerRole)
        }

        let preservedThinkingTokens = ["kimi-k2", "kimi-thinking", "deepseek-reasoner", "deepseek-v3.2"]
        if preservedThinkingTokens.contains(where: { lower.contains($0) }) {
            caps.insert(.preservedThinking)
        }

        let auditoryTokens = [
            "gpt-4o-audio", "gpt-4o-mini-audio", "gpt-audio",
            "gemini-2.0", "gemini-2.5", "gemini-3",
            "qwen2-audio", "qwen-omni", "qwen2.5-omni", "ultravox", "voxtral",
        ]
        if auditoryTokens.contains(where: { lower.contains($0) }) {
            caps.insert(.auditory)
        }

        return caps
    }
}

// MARK: - Custom Provider Icon & Config

public nonisolated struct AIProviderCustomIcon: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case brandAsset
        case symbol
    }

    public var kind: Kind
    public var value: String
    public var tintName: String

    public init(kind: Kind, value: String, tintName: String = "accent") {
        self.kind = kind
        self.value = value
        self.tintName = tintName
    }
}

public nonisolated struct AIProviderConfig: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: AIProviderKind
    public var baseURL: String
    public var appendV1Suffix: Bool
    public var model: String
    public var availableModels: [String]
    public var pinnedModels: [String]
    public var customUserAgent: String?
    public var customIcon: AIProviderCustomIcon?
    /// Optional explicit wire format override (e.g. `.openAIResponses` for `/v1/responses`).
    public var wireFormatOverride: AIWireFormat?
    /// Optional extra HTTP headers merged onto provider requests (e.g. `HTTP-Referer`, `anthropic-beta`).
    public var customHeaders: [String: String]
    /// Optional extra top-level JSON body fields merged into completion payloads (e.g. `reasoning_effort`, `thinking`).
    public var additionalBodyFields: [String: AssistantJSONValue]
    /// Optional explicit capability override (vision / tools / reasoning / developerRole / preservedThinking).
    public var capabilitiesOverride: AssistantModelCapabilities?
    /// Optional sampling temperature (0.0 – 2.0). Nil leaves provider default.
    public var temperature: Double?
    /// Optional max output token cap. Nil uses provider default.
    public var maxOutputTokens: Int?
    /// Optional identifier of a registered host `AssistantLLMBackend` (e.g. local MLX / llama.cpp).
    /// When set, requests route through that backend instead of HTTP `RemoteLLMClient`.
    public var customBackendID: String?
    public var isEnabled: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: AIProviderKind,
        baseURL: String? = nil,
        appendV1Suffix: Bool? = nil,
        model: String? = nil,
        availableModels: [String]? = nil,
        pinnedModels: [String] = [],
        customUserAgent: String? = nil,
        customIcon: AIProviderCustomIcon? = nil,
        wireFormatOverride: AIWireFormat? = nil,
        customHeaders: [String: String] = [:],
        additionalBodyFields: [String: AssistantJSONValue] = [:],
        capabilitiesOverride: AssistantModelCapabilities? = nil,
        temperature: Double? = nil,
        maxOutputTokens: Int? = nil,
        customBackendID: String? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL ?? kind.defaultBaseURL
        self.appendV1Suffix = appendV1Suffix ?? kind.defaultAppendV1Suffix
        self.model = model ?? kind.defaultModel
        self.availableModels = availableModels ?? kind.recommendedModels
        self.pinnedModels = pinnedModels
        self.customUserAgent = customUserAgent
        self.customIcon = customIcon
        self.wireFormatOverride = wireFormatOverride
        self.customHeaders = customHeaders
        self.additionalBodyFields = additionalBodyFields
        self.capabilitiesOverride = capabilitiesOverride
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.customBackendID = customBackendID
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, baseURL, appendV1Suffix, model, availableModels, pinnedModels
        case customUserAgent, customIcon, wireFormatOverride, customHeaders, additionalBodyFields
        case capabilitiesOverride, temperature, maxOutputTokens, customBackendID
        case isEnabled, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(AIProviderKind.self, forKey: .kind)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.kind = kind
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? kind.defaultBaseURL
        self.appendV1Suffix = try c.decodeIfPresent(Bool.self, forKey: .appendV1Suffix) ?? kind.defaultAppendV1Suffix
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? kind.defaultModel
        self.availableModels = try c.decodeIfPresent([String].self, forKey: .availableModels) ?? kind.recommendedModels
        self.pinnedModels = try c.decodeIfPresent([String].self, forKey: .pinnedModels) ?? []
        self.customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent)
        self.customIcon = try c.decodeIfPresent(AIProviderCustomIcon.self, forKey: .customIcon)
        self.wireFormatOverride = try c.decodeIfPresent(AIWireFormat.self, forKey: .wireFormatOverride)
        self.customHeaders = try c.decodeIfPresent([String: String].self, forKey: .customHeaders) ?? [:]
        self.additionalBodyFields = try c.decodeIfPresent([String: AssistantJSONValue].self, forKey: .additionalBodyFields) ?? [:]
        self.capabilitiesOverride = try c.decodeIfPresent(AssistantModelCapabilities.self, forKey: .capabilitiesOverride)
        self.temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        self.maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        self.customBackendID = try c.decodeIfPresent(String.self, forKey: .customBackendID)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public var resolvedWireFormat: AIWireFormat {
        wireFormatOverride ?? kind.wireFormat
    }

    public var resolvedBaseURL: String {
        AIURLBuilder.normalizedBaseURL(baseURL, appendV1: appendV1Suffix)
    }

    public var mergedModels: [String] {
        let base = availableModels.isEmpty ? kind.recommendedModels : availableModels
        return AIModelCatalog.deduplicated([model] + pinnedModels + base)
    }
}

public nonisolated enum AIActiveSelection: Codable, Equatable, Hashable, Sendable {
    case appleIntelligence
    case applePrivateCloudCompute
    case custom(providerId: String)
}

// MARK: - URL Builder & Test Result

public nonisolated enum AIURLBuilder {
    public static func normalizedBaseURL(_ raw: String, appendV1: Bool) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.isEmpty, !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard appendV1, !trimmed.isEmpty else { return trimmed }

        if let url = URL(string: trimmed) {
            let path = url.path.lowercased()
            let alreadyVersioned = path.hasSuffix("/v1")
                || path.hasSuffix("/v1beta")
                || path.hasSuffix("/v1beta/openai")
                || path.hasSuffix("/v2")
                || path.hasSuffix("/v3")
                || path.hasSuffix("/v4")
                || path.hasSuffix("/chat/completions")
                || path.hasSuffix("/responses")
                || path.hasSuffix("/messages")
            if !alreadyVersioned {
                return trimmed + "/v1"
            }
        }
        return trimmed
    }

    public static func endpointURL(baseURL: String, appendV1: Bool, path: String) -> URL? {
        let base = normalizedBaseURL(baseURL, appendV1: appendV1)
        guard !base.isEmpty else { return nil }
        let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if base.lowercased().hasSuffix("/" + cleanPath.lowercased()) {
            return URL(string: base)
        }
        return URL(string: "\(base)/\(cleanPath)")
    }
}

public nonisolated struct AIProviderTestResult: Equatable, Sendable {
    public let succeeded: Bool
    public let latencyMs: Int
    public let message: String
    public let discoveredModels: [String]

    public init(succeeded: Bool, latencyMs: Int, message: String, discoveredModels: [String]) {
        self.succeeded = succeeded
        self.latencyMs = latencyMs
        self.message = message
        self.discoveredModels = discoveredModels
    }
}

// MARK: - Provider Store

@MainActor
@Observable
public final class AIProviderStore {
    public private(set) var providers: [AIProviderConfig] = []
    public private(set) var activeSelection: AIActiveSelection = .appleIntelligence
    /// Observable set of provider IDs known to have a non-empty API key in Keychain.
    public private(set) var credentialProviderIDs: Set<String> = []
    public private(set) var appleIntelligenceStatus: AppleIntelligenceStatus = .requiresNewerOS
    public private(set) var privateCloudComputeStatus: ApplePrivateCloudComputeStatus = .requiresNewerOS
    public var privateCloudComputeEnabled: Bool = true {
        didSet {
            defaults.set(privateCloudComputeEnabled, forKey: pccEnabledStorageKey)
        }
    }

    private let providersStorageKey: String
    private let activeSelectionStorageKey: String
    private let pccEnabledStorageKey: String
    private let credentialHintsStorageKey: String
    private let keychainService: String

    private let defaults: UserDefaults
    private let keychain: AssistantKeychain
    private let session: URLSession
    @ObservationIgnored private let keychainQueue: DispatchQueue
    @ObservationIgnored private var apiKeyCache: [String: String] = [:]
    @ObservationIgnored private var loadedCredentialIDs: Set<String> = []
    @ObservationIgnored private var loadingCredentialIDs: Set<String> = []
    @ObservationIgnored private var availabilityObserver: AvailabilityObserverToken?

    public init(
        storageNamespace: String = AssistantConfiguration.default.storageNamespace,
        keychainService: String? = nil,
        defaults: UserDefaults = .standard,
        session: URLSession = .shared
    ) {
        let kcService = keychainService ?? "\(storageNamespace).apikeys"
        self.providersStorageKey = "\(storageNamespace).providers.v1"
        self.activeSelectionStorageKey = "\(storageNamespace).activeSelection.v1"
        self.pccEnabledStorageKey = "\(storageNamespace).pccEnabled.v1"
        self.credentialHintsStorageKey = "\(storageNamespace).credentialHints.v1"
        self.keychainService = kcService
        self.defaults = defaults
        self.keychain = AssistantKeychain(service: kcService)
        self.session = session
        self.keychainQueue = DispatchQueue(label: "\(storageNamespace).keychain", qos: .userInitiated)

        if let storedPCC = defaults.object(forKey: pccEnabledStorageKey) as? Bool {
            self.privateCloudComputeEnabled = storedPCC
        }
        self.appleIntelligenceStatus = AppleIntelligenceStatus.current
        self.privateCloudComputeStatus = ApplePrivateCloudComputeStatus.current
        loadFromDisk()
        preloadCredentials(for: providers.map(\.id))

        let token = NotificationCenter.default.addObserver(
            forName: .assistantAppleAvailabilityDidRefresh,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncCachedAppleAvailability()
            }
        }
        availabilityObserver = AvailabilityObserverToken(token)

        Task { [weak self] in
            await self?.refreshAppleIntelligenceAvailability()
        }
    }

    private func syncCachedAppleAvailability() {
        applyCachedAppleStatus(AppleIntelligenceStatus.current)
        applyCachedPCCStatus(ApplePrivateCloudComputeStatus.current)
    }

    private func applyCachedAppleStatus(_ status: AppleIntelligenceStatus) {
        if appleIntelligenceStatus != status {
            appleIntelligenceStatus = status
        }
    }

    private func applyCachedPCCStatus(_ status: ApplePrivateCloudComputeStatus) {
        if privateCloudComputeStatus != status {
            privateCloudComputeStatus = status
        }
    }

    /// Refreshes on-device Apple Intelligence & Private Cloud Compute availability off the main thread.
    public func refreshAppleIntelligenceAvailability() async {
        async let apple = AppleIntelligenceStatus.refresh()
        async let pcc = ApplePrivateCloudComputeStatus.refresh()
        let (nextApple, nextPCC) = await (apple, pcc)
        applyCachedAppleStatus(nextApple)
        applyCachedPCCStatus(nextPCC)
    }

    public var isAppleIntelligenceReady: Bool {
        appleIntelligenceStatus == .available
    }

    public var isPrivateCloudComputeReady: Bool {
        privateCloudComputeEnabled && privateCloudComputeStatus == .available
    }

    public var enabledProviders: [AIProviderConfig] {
        providers.filter(\.isEnabled)
    }

    public func provider(id: String) -> AIProviderConfig? {
        providers.first { $0.id == id }
    }

    public func effectiveSelection(
        appleIntelligenceAvailable: Bool,
        pccAvailable: Bool? = nil
    ) -> AIActiveSelection {
        let pccUsable = privateCloudComputeEnabled && (pccAvailable ?? (privateCloudComputeStatus == .available))
        switch activeSelection {
        case let .custom(id):
            if providers.contains(where: { $0.id == id && $0.isEnabled }) {
                return .custom(providerId: id)
            }
            if pccUsable { return .applePrivateCloudCompute }
            if appleIntelligenceAvailable { return .appleIntelligence }
            if let fallback = enabledProviders.first { return .custom(providerId: fallback.id) }
            return .appleIntelligence
        case .applePrivateCloudCompute:
            if pccUsable { return .applePrivateCloudCompute }
            if appleIntelligenceAvailable { return .appleIntelligence }
            if let fallback = enabledProviders.first { return .custom(providerId: fallback.id) }
            return .applePrivateCloudCompute
        case .appleIntelligence:
            if appleIntelligenceAvailable { return .appleIntelligence }
            if pccUsable { return .applePrivateCloudCompute }
            if let fallback = enabledProviders.first { return .custom(providerId: fallback.id) }
            return .appleIntelligence
        }
    }

    public func activeDisplayName(appleIntelligenceAvailable: Bool) -> String {
        switch effectiveSelection(appleIntelligenceAvailable: appleIntelligenceAvailable) {
        case .appleIntelligence:
            return String(localized: "Apple Intelligence", bundle: .module)
        case .applePrivateCloudCompute:
            return String(localized: "Apple Intelligence (PCC)", bundle: .module)
        case let .custom(id):
            return provider(id: id)?.name ?? String(localized: "Custom AI", bundle: .module)
        }
    }

    public func activeModelSummary(appleIntelligenceAvailable: Bool) -> String {
        switch effectiveSelection(appleIntelligenceAvailable: appleIntelligenceAvailable) {
        case .appleIntelligence:
            return String(localized: "On-Device", bundle: .module)
        case .applePrivateCloudCompute:
            return String(localized: "Private Cloud Compute", bundle: .module)
        case let .custom(id):
            return provider(id: id)?.model ?? ""
        }
    }

    public func apiKey(for providerId: String) -> String? {
        if loadedCredentialIDs.contains(providerId) {
            return apiKeyCache[providerId]
        }
        let fetched = (try? keychain.getString(providerId))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (fetched?.isEmpty == false) ? fetched : nil
        loadedCredentialIDs.insert(providerId)
        apiKeyCache[providerId] = normalized
        syncCredentialPresence(for: providerId, hasKey: normalized != nil)
        return normalized
    }

    public func apiKeyAsync(for providerId: String) async -> String? {
        if loadedCredentialIDs.contains(providerId) {
            return apiKeyCache[providerId]
        }
        let service = keychainService
        let fetched: String? = await withCheckedContinuation { continuation in
            keychainQueue.async {
                let kc = AssistantKeychain(service: service)
                let raw = try? kc.getString(providerId)
                let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: (trimmed?.isEmpty == false) ? trimmed : nil)
            }
        }
        loadedCredentialIDs.insert(providerId)
        loadingCredentialIDs.remove(providerId)
        apiKeyCache[providerId] = fetched
        syncCredentialPresence(for: providerId, hasKey: fetched != nil)
        return fetched
    }

    /// Pure in-memory check safe to call during SwiftUI `body` evaluation.
    public func hasCredential(for config: AIProviderConfig) -> Bool {
        if config.customBackendID != nil || !config.kind.requiresAPIKey { return true }
        if !loadedCredentialIDs.contains(config.id) && !loadingCredentialIDs.contains(config.id) {
            preloadCredentials(for: [config.id])
        }
        return credentialProviderIDs.contains(config.id)
    }

    private func preloadCredentials(for providerIDs: [String]) {
        let missing = providerIDs.filter { !loadedCredentialIDs.contains($0) && !loadingCredentialIDs.contains($0) }
        guard !missing.isEmpty else { return }
        for id in missing { loadingCredentialIDs.insert(id) }
        let service = keychainService
        keychainQueue.async { [weak self] in
            let kc = AssistantKeychain(service: service)
            var loaded: [String: String?] = [:]
            for id in missing {
                let raw = try? kc.getString(id)
                let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
                loaded[id] = (trimmed?.isEmpty == false) ? trimmed : nil
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                var changed = false
                for (id, key) in loaded {
                    self.loadingCredentialIDs.remove(id)
                    if self.loadedCredentialIDs.contains(id) { continue }
                    self.loadedCredentialIDs.insert(id)
                    self.apiKeyCache[id] = key
                    let present = key != nil
                    if present {
                        if self.credentialProviderIDs.insert(id).inserted { changed = true }
                    } else {
                        if self.credentialProviderIDs.remove(id) != nil { changed = true }
                    }
                }
                if changed || self.defaults.object(forKey: self.credentialHintsStorageKey) == nil {
                    self.persistCredentialHints()
                }
            }
        }
    }

    private func syncCredentialPresence(for providerId: String, hasKey: Bool) {
        let changed: Bool
        if hasKey {
            changed = credentialProviderIDs.insert(providerId).inserted
        } else {
            changed = credentialProviderIDs.remove(providerId) != nil
        }
        if changed {
            persistCredentialHints()
        }
    }

    private func persistCredentialHints() {
        let validIDs = Set(providers.map(\.id))
        let hints = Array(credentialProviderIDs.intersection(validIDs)).sorted()
        defaults.set(hints, forKey: credentialHintsStorageKey)
    }

    private func writeKeychainAsync(value: String?, for providerId: String) {
        let service = keychainService
        keychainQueue.async {
            let kc = AssistantKeychain(service: service)
            if let value, !value.isEmpty {
                try? kc.set(value, key: providerId)
            } else {
                try? kc.remove(providerId)
            }
        }
    }

    public func addProvider(_ config: AIProviderConfig, apiKey: String?, makeActive: Bool = true) throws {
        var clean = config
        clean.name = clean.name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.baseURL = clean.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.model = clean.model.trimmingCharacters(in: .whitespacesAndNewlines)

        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedKey = (trimmedKey?.isEmpty == false) ? trimmedKey : nil
        loadedCredentialIDs.insert(clean.id)
        apiKeyCache[clean.id] = normalizedKey
        if let normalizedKey {
            credentialProviderIDs.insert(clean.id)
            writeKeychainAsync(value: normalizedKey, for: clean.id)
        } else {
            credentialProviderIDs.remove(clean.id)
        }
        providers.append(clean)
        if makeActive {
            activeSelection = .custom(providerId: clean.id)
        }
        persist()
        persistCredentialHints()
    }

    public func updateProvider(_ config: AIProviderConfig, apiKey: String?) throws {
        guard let index = providers.firstIndex(where: { $0.id == config.id }) else { return }
        var clean = config
        clean.name = clean.name.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.baseURL = clean.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.model = clean.model.trimmingCharacters(in: .whitespacesAndNewlines)

        if let key = apiKey {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized: String? = trimmed.isEmpty ? nil : trimmed
            loadedCredentialIDs.insert(clean.id)
            apiKeyCache[clean.id] = normalized
            if normalized != nil {
                credentialProviderIDs.insert(clean.id)
            } else {
                credentialProviderIDs.remove(clean.id)
            }
            writeKeychainAsync(value: normalized, for: clean.id)
        }
        providers[index] = clean
        if !clean.isEnabled, activeSelection == .custom(providerId: clean.id) {
            activeSelection = enabledProviders.first.map { .custom(providerId: $0.id) } ?? .appleIntelligence
        }
        persist()
        persistCredentialHints()
    }

    public func deleteProvider(id: String) {
        providers.removeAll { $0.id == id }
        loadedCredentialIDs.remove(id)
        loadingCredentialIDs.remove(id)
        apiKeyCache.removeValue(forKey: id)
        credentialProviderIDs.remove(id)
        writeKeychainAsync(value: nil, for: id)
        if activeSelection == .custom(providerId: id) {
            activeSelection = enabledProviders.first.map { .custom(providerId: $0.id) } ?? .appleIntelligence
        }
        persist()
        persistCredentialHints()
    }

    public func selectActive(_ selection: AIActiveSelection) {
        activeSelection = selection
        persist()
    }

    public func setModel(_ model: String, for providerId: String) {
        guard let index = providers.firstIndex(where: { $0.id == providerId }) else { return }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        providers[index].model = trimmed
        if !providers[index].availableModels.contains(trimmed) {
            providers[index].availableModels.insert(trimmed, at: 0)
        }
        persist()
    }

    public func togglePinnedModel(_ model: String, for providerId: String) {
        guard let index = providers.firstIndex(where: { $0.id == providerId }) else { return }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let existing = providers[index].pinnedModels.firstIndex(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            providers[index].pinnedModels.remove(at: existing)
        } else {
            providers[index].pinnedModels.insert(trimmed, at: 0)
            if !providers[index].availableModels.contains(trimmed) {
                providers[index].availableModels.insert(trimmed, at: 0)
            }
        }
        persist()
    }

    public func addCustomModel(_ model: String, for providerId: String, selectAsDefault: Bool = true) {
        guard let index = providers.firstIndex(where: { $0.id == providerId }) else { return }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !providers[index].availableModels.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            providers[index].availableModels.insert(trimmed, at: 0)
        }
        if selectAsDefault {
            providers[index].model = trimmed
        }
        persist()
    }

    public func importFromBackup(
        providers imported: [AIProviderConfig],
        apiKeys: [String: String],
        activeSelection importedSelection: AIActiveSelection?,
        replaceExisting: Bool
    ) {
        if replaceExisting {
            for existing in providers {
                loadedCredentialIDs.remove(existing.id)
                apiKeyCache.removeValue(forKey: existing.id)
                credentialProviderIDs.remove(existing.id)
                writeKeychainAsync(value: nil, for: existing.id)
            }
            providers = imported
        } else {
            for item in imported {
                if let idx = providers.firstIndex(where: { $0.id == item.id }) {
                    providers[idx] = item
                } else {
                    providers.append(item)
                }
            }
        }
        for (providerID, rawKey) in apiKeys {
            let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                loadedCredentialIDs.insert(providerID)
                apiKeyCache[providerID] = trimmed
                credentialProviderIDs.insert(providerID)
                writeKeychainAsync(value: trimmed, for: providerID)
            }
        }
        if let importedSelection {
            switch importedSelection {
            case .appleIntelligence:
                if replaceExisting { activeSelection = .appleIntelligence }
            case .applePrivateCloudCompute:
                if replaceExisting { activeSelection = .applePrivateCloudCompute }
            case let .custom(id):
                if providers.contains(where: { $0.id == id && $0.isEnabled }) {
                    activeSelection = .custom(providerId: id)
                }
            }
        }
        persist()
        persistCredentialHints()
    }

    public func fetchModels(for config: AIProviderConfig, apiKeyOverride: String? = nil) async throws -> [String] {
        let fetchedKey: String?
        if let apiKeyOverride {
            fetchedKey = apiKeyOverride
        } else {
            fetchedKey = await apiKeyAsync(for: config.id)
        }
        let effectiveKey = fetchedKey?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let url = AIURLBuilder.endpointURL(
            baseURL: config.baseURL,
            appendV1: config.appendV1Suffix,
            path: "models"
        ) else {
            throw RemoteLLMError.invalidURL(config.baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyAuthHeaders(to: &request, config: config, apiKey: effectiveKey)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteLLMError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw RemoteLLMError.httpError(statusCode: http.statusCode, message: Self.extractErrorMessage(from: body))
        }

        let models = Self.parseModelIDs(from: data)
        if let idx = providers.firstIndex(where: { $0.id == config.id }), !models.isEmpty {
            providers[idx].availableModels = models
            persist()
        }
        return models
    }

    public func testConnection(for config: AIProviderConfig, apiKeyOverride: String? = nil) async -> AIProviderTestResult {
        let start = ContinuousClock.now
        let fetchedKey: String?
        if let apiKeyOverride {
            fetchedKey = apiKeyOverride
        } else {
            fetchedKey = await apiKeyAsync(for: config.id)
        }
        let effectiveKey = fetchedKey?.trimmingCharacters(in: .whitespacesAndNewlines)

        if config.kind.requiresAPIKey, (effectiveKey ?? "").isEmpty {
            return AIProviderTestResult(
                succeeded: false,
                latencyMs: 0,
                message: String(localized: "Please enter an API key first.", bundle: .module),
                discoveredModels: []
            )
        }

        do {
            let models = try await fetchModels(for: config, apiKeyOverride: effectiveKey)
            let ms = elapsedMilliseconds(since: start)
            let msg = models.isEmpty
                ? String(localized: "Connected", bundle: .module)
                : String(localized: "Connected · \(models.count) models available", bundle: .module)
            return AIProviderTestResult(succeeded: true, latencyMs: ms, message: msg, discoveredModels: models)
        } catch {
            if config.kind.wireFormat == .anthropicMessages {
                do {
                    try await pingAnthropicEndpoint(config: config, apiKey: effectiveKey)
                    let ms = elapsedMilliseconds(since: start)
                    return AIProviderTestResult(
                        succeeded: true,
                        latencyMs: ms,
                        message: String(localized: "Connected", bundle: .module),
                        discoveredModels: []
                    )
                } catch {
                    return AIProviderTestResult(
                        succeeded: false,
                        latencyMs: elapsedMilliseconds(since: start),
                        message: error.localizedDescription,
                        discoveredModels: []
                    )
                }
            }
            return AIProviderTestResult(
                succeeded: false,
                latencyMs: elapsedMilliseconds(since: start),
                message: error.localizedDescription,
                discoveredModels: []
            )
        }
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: .now)
        return Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    private func pingAnthropicEndpoint(config: AIProviderConfig, apiKey: String?) async throws {
        guard let url = AIURLBuilder.endpointURL(
            baseURL: config.baseURL,
            appendV1: config.appendV1Suffix,
            path: "messages"
        ) else {
            throw RemoteLLMError.invalidURL(config.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(to: &request, config: config, apiKey: apiKey)

        let body: [String: Any] = [
            "model": config.model.isEmpty ? config.kind.defaultModel : config.model,
            "max_tokens": 8,
            "messages": [["role": "user", "content": "ping"]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteLLMError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw RemoteLLMError.httpError(statusCode: http.statusCode, message: Self.extractErrorMessage(from: text))
        }
    }

    private func applyAuthHeaders(to request: inout URLRequest, config: AIProviderConfig, apiKey: String?) {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveToken = (trimmedKey?.isEmpty == false) ? trimmedKey : config.kind.defaultAuthToken

        switch config.resolvedWireFormat {
        case .openAIChatCompletions, .openAIResponses:
            if let token = effectiveToken, !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        case .anthropicMessages:
            if let token = effectiveToken, !token.isEmpty {
                request.setValue(token, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        if let ua = config.customUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines), !ua.isEmpty {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        for (headerKey, headerValue) in config.customHeaders where !headerKey.trimmingCharacters(in: .whitespaces).isEmpty {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }
    }

    public nonisolated static func parseModelIDs(from data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        if let items = json["data"] as? [[String: Any]] {
            return items.compactMap { $0["id"] as? String }.sorted()
        }
        if let items = json["models"] as? [[String: Any]] {
            return items.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }.sorted()
        }
        return []
    }

    public nonisolated static func extractErrorMessage(from body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let extracted = extractStructuredErrorMessage(from: json)
        {
            return extracted
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 240 ? String(trimmed.prefix(240)) + "…" : trimmed
    }

    /// Inspects a decoded JSON object (HTTP error body or in-stream SSE error envelope)
    /// and returns a human-readable error description if it represents a server error.
    public nonisolated static func extractStructuredErrorMessage(from json: [String: Any]) -> String? {
        if let errorObj = json["error"] as? [String: Any], !errorObj.isEmpty {
            let base = (errorObj["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? firstNestedMessage(in: errorObj)
                ?? "Server returned an error"
            var parts = [base]
            if let metadata = errorObj["metadata"],
               JSONSerialization.isValidJSONObject(metadata),
               let metaData = try? JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]),
               let metaStr = String(data: metaData, encoding: .utf8),
               !metaStr.isEmpty
            {
                let clipped = metaStr.count > 200 ? String(metaStr.prefix(200)) + "…" : metaStr
                parts.append(clipped)
            }
            return parts.joined(separator: " · ")
        }
        if let errorStr = json["error"] as? String, !errorStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let msg = firstNestedMessage(in: json), msg != errorStr {
                return "\(errorStr): \(msg)"
            }
            return errorStr
        }
        if let status = json["status"] as? Int, (400 ... 599).contains(status) {
            return firstNestedMessage(in: json) ?? "Server error (HTTP \(status))"
        }
        if let status = (json["status"] as? String)?.lowercased(),
           ["failed", "error", "rejected"].contains(status)
        {
            return firstNestedMessage(in: json) ?? "Server returned status: \(status)"
        }
        if let msg = json["message"] as? String,
           !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           json["choices"] == nil,
           json["output"] == nil,
           json["content"] == nil
        {
            return msg.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private nonisolated static func firstNestedMessage(in dictionary: [String: Any]) -> String? {
        var queue: [Any] = [dictionary]
        while !queue.isEmpty {
            let item = queue.removeFirst()
            guard let dict = item as? [String: Any] else { continue }
            if let msg = dict["message"] as? String {
                let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            for value in dict.values where value is [String: Any] {
                queue.append(value)
            }
        }
        return nil
    }

    private func loadFromDisk() {
        if let data = defaults.data(forKey: providersStorageKey),
           let decoded = try? JSONDecoder().decode([AIProviderConfig].self, from: data)
        {
            providers = decoded
        }
        if let data = defaults.data(forKey: activeSelectionStorageKey),
           let decoded = try? JSONDecoder().decode(AIActiveSelection.self, from: data)
        {
            activeSelection = decoded
        }
        if let storedHints = defaults.stringArray(forKey: credentialHintsStorageKey) {
            credentialProviderIDs = Set(storedHints)
        } else {
            credentialProviderIDs = Set(providers.map(\.id))
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(providers) {
            defaults.set(data, forKey: providersStorageKey)
        }
        if let data = try? JSONEncoder().encode(activeSelection) {
            defaults.set(data, forKey: activeSelectionStorageKey)
        }
    }
}
