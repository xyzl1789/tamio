//
//  AssistantFoundationModelsBridge.swift
//  AssistantKit
//
//  Clean-room JSON Schema sanitizer and `FoundationModels.Tool` bridge that lets
//  on-device Apple Intelligence and Private Cloud Compute invoke any registered
//  `AssistantTool` (including MCP and Skill tools) through `AssistantApprovalGate`
//  and the shared Activity/Trace timeline.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - JSON Schema Sanitizer for FoundationModels GenerationSchema

/// Rewrites arbitrary JSON Schema objects (including MCP schemas with nullable unions,
/// `$schema` metadata, or missing `x-order`) into the strict schema subset decodable by
/// Apple's `FoundationModels.GenerationSchema`.
public nonisolated enum AssistantFoundationModelsSchemaSanitizer {
    private static let strippedKeys: Set<String> = [
        "$schema", "$id", "$comment", "nullable", "default", "examples",
    ]

    public static func sanitize(_ rawSchema: [String: Any], rootTitle: String = "ToolArguments") -> [String: Any] {
        let cleaned = sanitizeNode(rawSchema).schema
        return normalizeObjectHierarchy(cleaned, title: rootTitle) as? [String: Any]
            ?? ["type": "object", "title": rootTitle, "properties": [:], "x-order": [], "required": [], "additionalProperties": false]
    }

    private static func sanitizeNode(_ input: [String: Any]) -> (schema: [String: Any], isNullable: Bool) {
        var obj = input
        var nullable = (input["nullable"] as? Bool) == true

        for key in strippedKeys {
            obj.removeValue(forKey: key)
        }

        // Collapse nullable `anyOf` / `oneOf` unions (e.g. `[{"type": "string"}, {"type": "null"}]`).
        for unionKey in ["anyOf", "oneOf"] {
            guard let branches = obj[unionKey] as? [Any] else { continue }
            var nonNullBranches: [Any] = []
            for branch in branches {
                guard let branchDict = branch as? [String: Any] else {
                    nonNullBranches.append(branch)
                    continue
                }
                if isNullOnlySchema(branchDict) {
                    nullable = true
                    continue
                }
                let sub = sanitizeNode(branchDict)
                nullable = nullable || sub.isNullable
                nonNullBranches.append(sub.schema)
            }
            if nonNullBranches.count == 1, let single = nonNullBranches[0] as? [String: Any] {
                obj.removeValue(forKey: unionKey)
                // Parent keys (e.g. description) win over inner branch keys.
                obj.merge(single) { parent, _ in parent }
            } else if nonNullBranches.isEmpty {
                obj.removeValue(forKey: unionKey)
            } else {
                obj[unionKey] = nonNullBranches
            }
        }

        // Flatten type arrays such as `["boolean", "null"]`.
        if let typeArray = obj["type"] as? [Any] {
            let names = typeArray.compactMap { $0 as? String }
            let nonNull = names.filter { $0 != "null" }
            if nonNull.count != names.count || names.isEmpty {
                nullable = true
            }
            obj["type"] = nonNull.first ?? "string"
        } else if (obj["type"] as? String) == "null" {
            nullable = true
            obj["type"] = "string"
        }

        // Strip NSNull entries from enums.
        if let enumValues = obj["enum"] as? [Any] {
            let nonNull = enumValues.filter { !($0 is NSNull) }
            if nonNull.count != enumValues.count {
                nullable = true
            }
            obj["enum"] = nonNull
        }

        // Recursively sanitize object properties and exclude nullable fields from `required`.
        if var props = obj["properties"] as? [String: Any] {
            var nullablePropNames: Set<String> = []
            for (name, rawProp) in props {
                guard let propDict = rawProp as? [String: Any] else { continue }
                let cleanedProp = sanitizeNode(propDict)
                props[name] = cleanedProp.schema
                if cleanedProp.isNullable {
                    nullablePropNames.insert(name)
                }
            }
            obj["properties"] = props
            if let required = obj["required"] as? [Any] {
                obj["required"] = required
                    .compactMap { $0 as? String }
                    .filter { props[$0] != nil && !nullablePropNames.contains($0) }
            }
        } else if (obj["type"] as? String) != "object" {
            obj.removeValue(forKey: "required")
        }

        if let items = obj["items"] as? [String: Any] {
            obj["items"] = sanitizeNode(items).schema
        }

        for defsKey in ["$defs", "definitions"] {
            if let defs = obj[defsKey] as? [String: Any] {
                var sanitizedDefs: [String: Any] = [:]
                for (k, v) in defs {
                    if let dict = v as? [String: Any] {
                        sanitizedDefs[k] = sanitizeNode(dict).schema
                    } else {
                        sanitizedDefs[k] = v
                    }
                }
                obj[defsKey] = sanitizedDefs
            }
        }

        if obj["type"] == nil {
            if obj["properties"] != nil {
                obj["type"] = "object"
            } else if obj["items"] != nil {
                obj["type"] = "array"
            }
        }

        return (obj, nullable)
    }

    private static func normalizeObjectHierarchy(_ value: Any, title: String) -> Any {
        if let list = value as? [Any] {
            return list.enumerated().map { normalizeObjectHierarchy($1, title: "\(title)Item\($0)") }
        }
        guard var dict = value as? [String: Any] else { return value }

        let props = dict["properties"] as? [String: Any]
        if (dict["type"] as? String) == "object" || props != nil {
            let sortedNames = props?.keys.sorted() ?? []
            dict["type"] = "object"
            if dict["title"] == nil {
                dict["title"] = title
            }
            if let props {
                var normalizedProps: [String: Any] = [:]
                for name in sortedNames {
                    if let rawChild = props[name] {
                        normalizedProps[name] = normalizeObjectHierarchy(rawChild, title: "\(title)_\(name)")
                    }
                }
                dict["properties"] = normalizedProps
            } else if dict["properties"] == nil {
                dict["properties"] = [String: Any]()
            }
            if dict["x-order"] == nil || props != nil {
                dict["x-order"] = sortedNames
            }
            if dict["required"] == nil {
                dict["required"] = [String]()
            }
            dict["additionalProperties"] = false
        }

        if let items = dict["items"] {
            dict["items"] = normalizeObjectHierarchy(items, title: "\(title)Item")
        }

        for (key, child) in dict where key != "properties" && key != "items" {
            dict[key] = normalizeObjectHierarchy(child, title: title)
        }
        return dict
    }

    private static func isNullOnlySchema(_ dict: [String: Any]) -> Bool {
        if let single = dict["type"] as? String {
            return single == "null"
        }
        if let list = dict["type"] as? [Any] {
            return !list.isEmpty && list.allSatisfy { ($0 as? String) == "null" }
        }
        return false
    }
}

// MARK: - FoundationModels.Tool Proxy (macOS 26+ / iOS 26+)

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
public enum AssistantFoundationModelsBridgeError: Error, Sendable {
    case agentModeUpgradeRequested(reason: String)
}

@available(macOS 26.0, iOS 26.0, *)
public struct AssistantFoundationModelsToolProxy: FoundationModels.Tool, @unchecked Sendable {
    public let name: String
    public let description: String
    public let parameters: GenerationSchema

    private let executor: @Sendable (LLMToolCall) async throws -> String

    public init(
        schema: LLMToolSchema,
        executor: @escaping @Sendable (LLMToolCall) async throws -> String
    ) throws {
        self.name = schema.name
        self.description = schema.description.trimmingCharacters(in: .whitespacesAndNewlines)
        self.parameters = try Self.makeGenerationSchema(from: schema)
        self.executor = executor
    }

    public func call(arguments: GeneratedContent) async throws -> String {
        let call = LLMToolCall(
            id: "fm_\(UUID().uuidString.prefix(8))",
            name: name,
            argumentsJSON: arguments.jsonString
        )
        return try await executor(call)
    }

    public static func makeGenerationSchema(from schema: LLMToolSchema) throws -> GenerationSchema {
        let sanitized = AssistantFoundationModelsSchemaSanitizer.sanitize(
            schema.inputSchemaObject(),
            rootTitle: "\(schema.name)_Arguments"
        )
        let data = try JSONSerialization.data(withJSONObject: sanitized, options: [.sortedKeys])
        return try JSONDecoder().decode(GenerationSchema.self, from: data)
    }

    /// Converts every convertible schema in `toolSet` into a `FoundationModels.Tool` proxy.
    /// Individual incompatible schemas are skipped gracefully so remaining tools still work.
    public static func makeProxies(
        from toolSet: AssistantToolSet,
        excludingNames existingNames: Set<String> = [],
        executor: @escaping @Sendable (LLMToolCall) async throws -> String
    ) -> [any FoundationModels.Tool] {
        var proxies: [any FoundationModels.Tool] = []
        for schema in toolSet.schemas {
            guard !existingNames.contains(schema.name.lowercased()) else { continue }
            if let proxy = try? AssistantFoundationModelsToolProxy(schema: schema, executor: executor) {
                proxies.append(proxy)
            }
        }
        return proxies
    }
}
#endif
