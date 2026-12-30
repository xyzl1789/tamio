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
        let segments = trimmed
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Prefer the leaf model name so routed IDs like `auto/deepseek-v4.1-flash`
        // or `github-copilot/gemini-4-hydrogen` resolve to the actual model family.
        if let leaf = segments.last, let matched = detectByModelPrefix(leaf) {
            return matched
        }

        if segments.count > 1 {
            let prefixes = segments.dropLast()
            for prefix in prefixes {
                let candidate = vendor(forNormalizedKey: prefix)
                if candidate.brandKind != nil {
                    return candidate
                }
            }
            for prefix in prefixes {
                let candidate = vendor(forNormalizedKey: prefix)
                if isKnownNonBrandVendorKey(candidate.key) {
                    return candidate
                }
            }
            return vendor(forNormalizedKey: prefixes[0])
        }

        return vendor(forNormalizedKey: "other")
    }

    private static func detectByModelPrefix(_ modelName: String) -> AIModelVendor? {
        let lower = modelName.lowercased()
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
        return nil
    }

    private static func isKnownNonBrandVendorKey(_ key: String) -> Bool {
        switch key {
        case "qwen", "meta", "mistral", "zhipu", "moonshot", "minimax":
            true
        default:
            false
        }
    }

    public static func vendor(forNormalizedKey rawKey: String) -> AIModelVendor {
        let key = rawKey.lowercased()
        switch key {
        case "openai":
            return AIModelVendor(key: "openai", displayName: "OpenAI", brandKind: .openAI)
        case "anthropic", "claude":
            return AIModelVendor(key: "anthropic", displayName: "Anthropic", brandKind: .anthropic)
        case "google", "gemini":
            return AIModelVendor(key: "google", displayName: "Google", brandKind: .gemini)
        case "deepseek":
            return AIModelVendor(key: "deepseek", displayName: "DeepSeek", brandKind: .deepSeek)
        case "xai", "x-ai":
            return AIModelVendor(key: "xai", displayName: "xAI", brandKind: .xAI)
        case "openrouter":
            return AIModelVendor(key: "openrouter", displayName: "OpenRouter", brandKind: .openRouter)
        case "ollama":
            return AIModelVendor(key: "ollama", displayName: "Ollama", brandKind: .ollama)
        case "magpie":
            return AIModelVendor(key: "magpie", displayName: "Magpie", brandKind: .magpie)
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
        id = trimmed
        if let slash = trimmed.firstIndex(of: "/") {
            let prefix = String(trimmed[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(trimmed[trimmed.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty, !suffix.isEmpty {
                vendorPrefix = prefix
                shortName = suffix
            } else {
                vendorPrefix = nil
                shortName = trimmed
            }
        } else {
            vendorPrefix = nil
            shortName = trimmed
        }
        vendor = AIModelVendor.detect(for: trimmed)
        capabilities = AssistantModelCapabilities.inferred(modelID: trimmed, providerKind: providerKind)
        self.isRecommended = isRecommended
        self.isPinned = isPinned
    }

    init(
        trimmedID: String,
        vendor: AIModelVendor,
        capabilities: AssistantModelCapabilities,
        isRecommended: Bool,
        isPinned: Bool
    ) {
        id = trimmedID
        if let slash = trimmedID.firstIndex(of: "/") {
            let prefix = String(trimmedID[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(trimmedID[trimmedID.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty, !suffix.isEmpty {
                vendorPrefix = prefix
                shortName = suffix
            } else {
                vendorPrefix = nil
                shortName = trimmedID
            }
        } else {
            vendorPrefix = nil
            shortName = trimmedID
        }
        self.vendor = vendor
        self.capabilities = capabilities
        self.isRecommended = isRecommended
        self.isPinned = isPinned
    }

    /// Lightweight short display name extraction without computing vendor or capability metadata.
    public static func shortName(for modelID: String) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed }
        let prefix = trimmed[..<slash].trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = trimmed[trimmed.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (!prefix.isEmpty && !suffix.isEmpty) ? suffix : trimmed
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
        return matchesPreTokenized(
            lowerModelID: modelID.lowercased(),
            lowerVendorDisplayName: vendor.displayName.lowercased(),
            lowerProviderName: providerName?.lowercased(),
            tokens: tokens
        )
    }

    private static func matchesPreTokenized(
        lowerModelID: String,
        lowerVendorDisplayName: String,
        lowerProviderName: String?,
        tokens: [String]
    ) -> Bool {
        for token in tokens {
            if lowerModelID.contains(token) || lowerVendorDisplayName.contains(token) {
                continue
            }
            if let lowerProviderName, !lowerProviderName.isEmpty, lowerProviderName.contains(token) {
                continue
            }
            return false
        }
        return true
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
            deduplicated(pinnedModels).enumerated().map { ($0.element.lowercased(), $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let recommendedOrder: [String: Int] = Dictionary(
            deduplicated(recommendedModels).enumerated().map { ($0.element.lowercased(), $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        let queryTokens = query.isEmpty
            ? []
            : query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let lowerProviderName = providerName?.lowercased()

        var pinnedEntries: [(info: AIModelDisplayInfo, rank: Int)] = []
        var otherEntries: [(info: AIModelDisplayInfo, recRank: Int?)] = []
        pinnedEntries.reserveCapacity(min(pinnedOrder.count, allIDs.count))
        otherEntries.reserveCapacity(allIDs.count)

        for modelID in allIDs {
            let lower = modelID.lowercased()
            let pinnedRank = pinnedOrder[lower]
            let isPinned = pinnedRank != nil

            if filter == .pinned, !isPinned {
                continue
            }

            let vendor = AIModelVendor.detect(for: modelID)
            if let vendorKey, vendor.key != vendorKey {
                continue
            }

            if !queryTokens.isEmpty {
                guard matchesPreTokenized(
                    lowerModelID: lower,
                    lowerVendorDisplayName: vendor.displayName.lowercased(),
                    lowerProviderName: lowerProviderName,
                    tokens: queryTokens
                ) else {
                    continue
                }
            }

            let capabilities = AssistantModelCapabilities.inferred(modelID: modelID, providerKind: providerKind)
            switch filter {
            case .all, .pinned:
                break
            case .vision:
                guard capabilities.contains(.visual) else { continue }
            case .reasoning:
                guard capabilities.contains(.reasoning) else { continue }
            }

            let recRank = recommendedOrder[lower]
            let info = AIModelDisplayInfo(
                trimmedID: modelID,
                vendor: vendor,
                capabilities: capabilities,
                isRecommended: recRank != nil,
                isPinned: isPinned
            )

            if let pinnedRank {
                pinnedEntries.append((info, pinnedRank))
            } else {
                otherEntries.append((info, recRank))
            }
        }

        pinnedEntries.sort { $0.rank < $1.rank }

        otherEntries.sort { lhs, rhs in
            switch (lhs.recRank, rhs.recRank) {
            case let (l?, r?):
                l < r
            case (_?, nil):
                true
            case (nil, _?):
                false
            case (nil, nil):
                lhs.info.shortName.localizedCaseInsensitiveCompare(rhs.info.shortName) == .orderedAscending
            }
        }

        return PartitionedModels(
            pinned: pinnedEntries.map(\.info),
            others: otherEntries.map(\.info)
        )
    }
}
