//
//  AssistantConfigExchange.swift
//  AssistantKit
//
//  Versioned JSON configuration exchange bundle for sharing, backing up, or
//  migrating providers, MCP servers, and chat templates across devices.
//  Secrets (API keys and sensitive HTTP headers) are stripped by default and
//  only included when the caller explicitly passes `includeSecrets: true`.
//

import Foundation

public nonisolated enum AssistantConfigExchangeError: LocalizedError, Equatable, Sendable {
    case invalidUTF8
    case unsupportedSchemaVersion(Int)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return String(localized: "Configuration text is not valid UTF-8.", bundle: .module)
        case let .unsupportedSchemaVersion(version):
            return String(localized: "Unsupported configuration format version (\(version)).", bundle: .module)
        case let .decodingFailed(reason):
            return String(localized: "Could not parse configuration bundle: \(reason)", bundle: .module)
        }
    }
}

public nonisolated struct AssistantConfigExchangeImportSummary: Equatable, Sendable {
    public var importedProviders: Int
    public var updatedProviders: Int
    public var importedMCPServers: Int
    public var updatedMCPServers: Int
    public var importedTemplates: Int
    public var updatedTemplates: Int

    public init(
        importedProviders: Int = 0,
        updatedProviders: Int = 0,
        importedMCPServers: Int = 0,
        updatedMCPServers: Int = 0,
        importedTemplates: Int = 0,
        updatedTemplates: Int = 0
    ) {
        self.importedProviders = importedProviders
        self.updatedProviders = updatedProviders
        self.importedMCPServers = importedMCPServers
        self.updatedMCPServers = updatedMCPServers
        self.importedTemplates = importedTemplates
        self.updatedTemplates = updatedTemplates
    }

    public var totalCount: Int {
        importedProviders + updatedProviders
            + importedMCPServers + updatedMCPServers
            + importedTemplates + updatedTemplates
    }
}

/// Portable, versioned JSON snapshot of AssistantKit configuration objects.
public nonisolated struct AssistantConfigExchangeBundle: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var exportedAt: Date
    public var includesSecrets: Bool
    public var providers: [AIProviderConfig]
    /// Map of `provider.id -> apiKey`. Always empty unless `includesSecrets == true`.
    public var providerAPIKeys: [String: String]
    public var mcpServers: [AssistantMCPServerConfig]
    public var templates: [AssistantChatTemplate]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        exportedAt: Date = Date(),
        includesSecrets: Bool = false,
        providers: [AIProviderConfig] = [],
        providerAPIKeys: [String: String] = [:],
        mcpServers: [AssistantMCPServerConfig] = [],
        templates: [AssistantChatTemplate] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.includesSecrets = includesSecrets
        self.providers = providers
        self.providerAPIKeys = providerAPIKeys
        self.mcpServers = mcpServers
        self.templates = templates
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, exportedAt, includesSecrets
        case providers, providerAPIKeys, mcpServers, templates
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard version <= Self.currentSchemaVersion else {
            throw AssistantConfigExchangeError.unsupportedSchemaVersion(version)
        }
        self.schemaVersion = version
        self.exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        self.includesSecrets = try c.decodeIfPresent(Bool.self, forKey: .includesSecrets) ?? false
        self.providers = try c.decodeIfPresent([AIProviderConfig].self, forKey: .providers) ?? []
        self.providerAPIKeys = try c.decodeIfPresent([String: String].self, forKey: .providerAPIKeys) ?? [:]
        self.mcpServers = try c.decodeIfPresent([AssistantMCPServerConfig].self, forKey: .mcpServers) ?? []
        self.templates = try c.decodeIfPresent([AssistantChatTemplate].self, forKey: .templates) ?? []
    }

    /// Returns a copy guaranteed to contain zero API keys and zero sensitive HTTP headers.
    public func redacted() -> AssistantConfigExchangeBundle {
        let safeProviders = providers.map { provider -> AIProviderConfig in
            var copy = provider
            copy.customHeaders = AssistantMCPService.partitionHeaders(provider.customHeaders).nonSensitive
            return copy
        }
        let safeServers = mcpServers.map { server -> AssistantMCPServerConfig in
            var copy = server
            copy.headers = AssistantMCPService.partitionHeaders(server.headers).nonSensitive
            return copy
        }
        return AssistantConfigExchangeBundle(
            schemaVersion: schemaVersion,
            exportedAt: exportedAt,
            includesSecrets: false,
            providers: safeProviders,
            providerAPIKeys: [:],
            mcpServers: safeServers,
            templates: templates
        )
    }

    /// Encodes the bundle into portable JSON data with ISO-8601 dates and sorted keys.
    public func encodeJSON(pretty: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try encoder.encode(self)
    }

    public func encodeJSONString(pretty: Bool = true) throws -> String {
        let data = try encodeJSON(pretty: pretty)
        guard let text = String(data: data, encoding: .utf8) else {
            throw AssistantConfigExchangeError.invalidUTF8
        }
        return text
    }

    public static func decodeJSON(_ data: Data) throws -> AssistantConfigExchangeBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(AssistantConfigExchangeBundle.self, from: data)
        } catch let exchangeError as AssistantConfigExchangeError {
            throw exchangeError
        } catch {
            throw AssistantConfigExchangeError.decodingFailed(error.localizedDescription)
        }
    }

    public static func decodeJSONString(_ text: String) throws -> AssistantConfigExchangeBundle {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else {
            throw AssistantConfigExchangeError.invalidUTF8
        }
        return try decodeJSON(data)
    }
}
