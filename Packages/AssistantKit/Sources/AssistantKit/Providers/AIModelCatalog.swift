//
//  AIModelCatalog.swift
//  AssistantKit
//
//  Cross-platform provider preset categories, vendor inference, capability
//  annotation, multi-token model search, and pinned-first model ordering shared
//  by macOS and iOS UIs.
//

import Foundation

// MARK: - Provider Preset Categories & Endpoint Preview

public extension AIProviderKind {
    nonisolated enum Category: String, CaseIterable, Identifiable, Hashable, Sendable {
        case cloud
        case gatewayAndLocal
        case customCompatible

        public var id: String { rawValue }

        public var localizedTitle: String {
            switch self {
            case .cloud:
                String(localized: "Cloud Providers", bundle: .module)
            case .gatewayAndLocal:
                String(localized: "Routers & Local Gateways", bundle: .module)
            case .customCompatible:
                String(localized: "Custom Compatible APIs", bundle: .module)
            }
        }
    }

    var category: Category {
        switch self {
        case .openAI, .anthropic, .gemini, .deepSeek, .xAI:
            .cloud
        case .openRouter, .magpie, .ollama:
            .gatewayAndLocal
        case .openAICompatible, .anthropicCompatible:
            .customCompatible
        }
    }

    static func kinds(in category: Category) -> [AIProviderKind] {
        allCases.filter { $0.category == category }
    }

    var chatEndpointPath: String {
        wireFormat.chatEndpointPath
    }
}

public extension AIProviderConfig {
    /// Full resolved chat endpoint preview (e.g. `https://api.openai.com/v1/chat/completions`).
    var resolvedChatEndpointPreview: String {
        AIURLBuilder.endpointURL(
            baseURL: baseURL,
            appendV1: appendV1Suffix,
            path: resolvedWireFormat.chatEndpointPath
        )?.absoluteString ?? resolvedBaseURL
    }

    func isModelPinned(_ modelID: String) -> Bool {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return pinnedModels.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }
}

// MARK: - Model Vendor & Display Metadata

public nonisolated struct AIModelVendor: Identifiable, Hashable, Sendable {
    public let key: String
    public let displayName: String
    public let brandKind: AIProviderKind?

    public var id: String { key }

    public init(key: String, displayName: String, brandKind: AIProviderKind? = nil) {
        self.key = key
        self.displayName = displayName
        self.brandKind = brandKind
    }

    public static func detect(for modelID: String) -> AIModelVendor {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let slash = trimmed.firstIndex(of: "/") {
            let prefix = String(trimmed[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !prefix.isEmpty {
                return vendor(forNormalizedKey: prefix)
            }
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("gpt-") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.hasPrefix("chatgpt-") {
            return vendor(forNormalizedKey: "openai")
        }
        if lower.hasPrefix("claude") {
            return vendor(forNormalizedKey: "anthropic")
        }
        if lower.hasPrefix("gemini") || lower.hasPrefix("gemma") {
            return vendor(forNormalizedKey: "google")
        }
        if lower.hasPrefix("deepseek") {
            return vendor(forNormalizedKey: "deepseek")
        }
        if lower.hasPrefix("grok") {
            return vendor(forNormalizedKey: "xai")
        }
        if lower.hasPrefix("qwen") || lower.hasPrefix("qwq") {
            return vendor(forNormalizedKey: "qwen")
        }
        if lower.hasPrefix("llama") {
            return vendor(forNormalizedKey: "meta")
        }
        if lower.hasPrefix("mistral") || lower.hasPrefix("mixtral") || lower.hasPrefix("pixtral") || lower.hasPrefix("codestral") || lower.hasPrefix("devstral") {
            return vendor(forNormalizedKey: "mistral")
        }
        if lower.hasPrefix("glm-") || lower.hasPrefix("glm4") || lower.hasPrefix("chatglm") {
            return vendor(forNormalizedKey: "zhipu")
        }
        if lower.hasPrefix("kimi") || lower.hasPrefix("moonshot") {
            return vendor(forNormalizedKey: "moonshot")
        }
        if lower.hasPrefix("minimax") || lower.hasPrefix("abab") {
            return vendor(forNormalizedKey: "minimax")
        }
        return vendor(forNormalizedKey: "other")
    }

    public static func vendor(forNormalizedKey rawKey: String) -> AIModelVendor {
        let key = rawKey.lowercased()
        switch key {
        case "openai":
            return AIModelVendor(key: "openai", displayName: "OpenAI", brandKind: .openAI)
        case "anthropic":
            return AIModelVendor(key: "anthropic", displayName: "Anthropic", brandKind: .anthropic)
        case "google":
            return AIModelVendor(key: "google", displayName: "Google", brandKind: .gemini)
        case "deepseek":
            return AIModelVendor(key: "deepseek", displayName: "DeepSeek", brandKind: .deepSeek)
        case "xai", "x-ai":
            return AIModelVendor(key: "xai", displayName: "xAI", brandKind: .xAI)
        case "qwen":
            return AIModelVendor(key: "qwen", displayName: "Qwen", brandKind: nil)
        case "meta", "meta-llama":
            return AIModelVendor(key: "meta", displayName: "Meta", brandKind: nil)
        case "mistral", "mistralai":
            return AIModelVendor(key: "mistral", displayName: "Mistral", brandKind: nil)
        case "zhipu", "z-ai", "thudm":
            return AIModelVendor(key: "zhipu", displayName: "Zhipu", brandKind: nil)
        case "moonshot", "moonshotai":
            return AIModelVendor(key: "moonshot", displayName: "Moonshot", brandKind: nil)
        case "minimax":
            return AIModelVendor(key: "minimax", displayName: "MiniMax", brandKind: nil)
        case "other":
            return AIModelVendor(key: "other", displayName: String(localized: "Other", bundle: .module), brandKind: nil)
        default:
            return AIModelVendor(key: key, displayName: rawKey, brandKind: nil)
        }
    }
}

public nonisolated enum AIModelFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case pinned
    case vision
    case reasoning

    public var id: String { rawValue }
}

public nonisolated struct AIModelDisplayInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let shortName: String
    public let vendorPrefix: String?
    public let vendor: AIModelVendor
    public let capabilities: AssistantModelCapabilities
    public let isRecommended: Bool
    public let isPinned: Bool

    public init(
        modelID: String,
        providerKind: AIProviderKind?,
        isRecommended: Bool,
        isPinned: Bool
    ) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = trimmed
        if let slash = trimmed.firstIndex(of: "/") {
            let prefix = String(trimmed[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(trimmed[trimmed.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty, !suffix.isEmpty {
                self.vendorPrefix = prefix
                self.shortName = suffix
            } else {
                self.vendorPrefix = nil
                self.shortName = trimmed
            }
        } else {
            self.vendorPrefix = nil
            self.shortName = trimmed
        }
        self.vendor = AIModelVendor.detect(for: trimmed)
        self.capabilities = AssistantModelCapabilities.inferred(modelID: trimmed, providerKind: providerKind)
        self.isRecommended = isRecommended
        self.isPinned = isPinned
    }
}

public nonisolated enum AIModelCatalog {
    public struct PartitionedModels: Equatable, Sendable {
        public let pinned: [AIModelDisplayInfo]
        public let others: [AIModelDisplayInfo]

        public var all: [AIModelDisplayInfo] { pinned + others }
        public var totalCount: Int { pinned.count + others.count }
        public var isEmpty: Bool { pinned.isEmpty && others.isEmpty }
    }

    public static func deduplicated(_ models: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for item in models {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static func vendorGroups(for models: [String]) -> [AIModelVendor] {
        let cleaned = deduplicated(models)
        var counts: [String: (vendor: AIModelVendor, count: Int)] = [:]
        for model in cleaned {
            let vendor = AIModelVendor.detect(for: model)
            if var entry = counts[vendor.key] {
                entry.count += 1
                counts[vendor.key] = entry
            } else {
                counts[vendor.key] = (vendor, 1)
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                if lhs.vendor.key == "other" { return false }
                if rhs.vendor.key == "other" { return true }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.vendor.displayName.localizedCaseInsensitiveCompare(rhs.vendor.displayName) == .orderedAscending
            }
            .map(\.vendor)
    }

    public static func matches(modelID: String, providerName: String? = nil, query: String) -> Bool {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return true }
        let vendor = AIModelVendor.detect(for: modelID)
        let haystack: String
        if let providerName, !providerName.isEmpty {
            haystack = "\(providerName) \(vendor.displayName) \(modelID)".lowercased()
        } else {
            haystack = "\(vendor.displayName) \(modelID)".lowercased()
        }
        return tokens.allSatisfy { haystack.contains($0) }
    }

    public static func partitioned(
        models: [String],
        pinnedModels: [String],
        recommendedModels: [String],
        providerKind: AIProviderKind?,
        providerName: String? = nil,
        vendorKey: String? = nil,
        filter: AIModelFilter = .all,
        query: String = ""
    ) -> PartitionedModels {
        let baseModels = models.isEmpty ? recommendedModels : models
        let allIDs = deduplicated(pinnedModels + baseModels)
        let pinnedOrder: [String: Int] = Dictionary(
            uniqueKeysWithValues: deduplicated(pinnedModels).enumerated().map { ($0.element.lowercased(), $0.offset) }
        )
        let recommendedOrder: [String: Int] = Dictionary(
            uniqueKeysWithValues: deduplicated(recommendedModels).enumerated().map { ($0.element.lowercased(), $0.offset) }
        )

        var pinned: [AIModelDisplayInfo] = []
        var others: [AIModelDisplayInfo] = []

        for modelID in allIDs {
            let lower = modelID.lowercased()
            let isPinned = pinnedOrder[lower] != nil
            let isRecommended = recommendedOrder[lower] != nil
            let info = AIModelDisplayInfo(
                modelID: modelID,
                providerKind: providerKind,
                isRecommended: isRecommended,
                isPinned: isPinned
            )

            if let vendorKey, info.vendor.key != vendorKey {
                continue
            }

            switch filter {
            case .all:
                break
            case .pinned:
                guard info.isPinned else { continue }
            case .vision:
                guard info.capabilities.contains(.visual) else { continue }
            case .reasoning:
                guard info.capabilities.contains(.reasoning) else { continue }
            }

            guard matches(modelID: modelID, providerName: providerName, query: query) else {
                continue
            }

            if info.isPinned {
                pinned.append(info)
            } else {
                others.append(info)
            }
        }

        pinned.sort { lhs, rhs in
            (pinnedOrder[lhs.id.lowercased()] ?? .max) < (pinnedOrder[rhs.id.lowercased()] ?? .max)
        }

        others.sort { lhs, rhs in
            let lRec = recommendedOrder[lhs.id.lowercased()]
            let rRec = recommendedOrder[rhs.id.lowercased()]
            switch (lRec, rRec) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.shortName.localizedCaseInsensitiveCompare(rhs.shortName) == .orderedAscending
            }
        }

        return PartitionedModels(pinned: pinned, others: others)
    }
}
