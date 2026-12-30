//
//  ServerAgentLogo.swift
//  MachineStatusView
//
//  Shared 1-to-1 brand icons for AI, Ops, and Desktop/IDE agents bundled in
//  AgentIcons.xcassets (ported from yetone/magpie plus MIT/Apache/CC0 upstream
//  projects: lobehub/lobe-icons, simple-icons, Aider, Beszel, Komari, Nezha).
//

import Foundation
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

public enum ServerAgentLogo {
    public struct Appearance: Sendable {
        public let isTemplate: Bool
        public let isFullBleed: Bool
        /// Hex RGB string for template icons (nil = adaptive labelColor/label).
        public let tintHex: UInt32?

        public init(isTemplate: Bool = false, isFullBleed: Bool = false, tintHex: UInt32? = nil) {
            self.isTemplate = isTemplate
            self.isFullBleed = isFullBleed
            self.tintHex = tintHex
        }
    }

    public static let templateAssets: Set<String> = [
        "agent-ai21", "agent-aiand", "agent-aionui", "agent-air",
        "agent-anthropic", "agent-aside", "agent-aws", "agent-baseten",
        "agent-bub", "agent-cc-haha", "agent-cerebras", "agent-chutes",
        "agent-cline", "agent-commandcode", "agent-coze", "agent-curl",
        "agent-cursor", "agent-delta", "agent-devin", "agent-factory",
        "agent-feynman", "agent-friendli", "agent-fx", "agent-generic",
        "agent-giteeai", "agent-github", "agent-githubcopilot", "agent-glama",
        "agent-gmicloud", "agent-goose", "agent-grok", "agent-groq",
        "agent-hermes", "agent-inference", "agent-jcode", "agent-jina",
        "agent-juggler", "agent-kigi", "agent-kilo", "agent-kilocode",
        "agent-kimi", "agent-lambda", "agent-liquid", "agent-llamacpp",
        "agent-llmapi", "agent-lmstudio", "agent-longcat", "agent-magnitude",
        "agent-magpie", "agent-memory", "agent-mimocode", "agent-moonshot",
        "agent-mu", "agent-nebius", "agent-nextai-translator", "agent-node-exporter",
        "agent-nousresearch", "agent-obsidian", "agent-oi", "agent-ollama",
        "agent-omlx", "agent-omo", "agent-omp", "agent-openai",
        "agent-openchamber", "agent-opencode", "agent-openrouter", "agent-openwebui",
        "agent-packyapi", "agent-paimon", "agent-parasail", "agent-paseo",
        "agent-pi", "agent-pipellm-color", "agent-poe", "agent-portainer-agent",
        "agent-prime-agent", "agent-qoder", "agent-raycast", "agent-reka",
        "agent-replicate", "agent-roocode", "agent-stepfun", "agent-stepfun-color",
        "agent-strata", "agent-synthetic", "agent-t3code", "agent-tinycast",
        "agent-trae", "agent-vercel", "agent-vscode", "agent-windsurf",
        "agent-wox", "agent-xai", "agent-xiaomimimo", "agent-yi",
        "agent-yylx", "agent-zai", "agent-zed", "agent-zenmux",
        "agent-zeroone",
    ]

    public static let fullBleedAssets: Set<String> = [
        "agent-aider", "agent-crush", "agent-gemini-cli", "agent-komari-agent",
        "agent-mlx-serve", "agent-zoo-code",
    ]

    public static func appearance(for asset: String) -> Appearance {
        switch asset {
        case "agent-node-exporter":
            Appearance(isTemplate: true, isFullBleed: false, tintHex: 0xE6522C)
        case "agent-portainer-agent":
            Appearance(isTemplate: true, isFullBleed: false, tintHex: 0x13BEF9)
        default:
            Appearance(
                isTemplate: templateAssets.contains(asset),
                isFullBleed: fullBleedAssets.contains(asset),
                tintHex: nil
            )
        }
    }

    #if canImport(AppKit)
        private nonisolated(unsafe) static var cache: [String: NSImage] = [:]

        @MainActor public static func platformImage(for asset: String) -> NSImage? {
            if let hit = cache[asset] { return hit }
            guard let img = Bundle.module.image(forResource: asset) else { return nil }
            let meta = appearance(for: asset)
            img.isTemplate = meta.isTemplate
            cache[asset] = img
            return img
        }

        public static func platformTintColor(for asset: String) -> NSColor? {
            let meta = appearance(for: asset)
            guard meta.isTemplate else { return nil }
            guard let hex = meta.tintHex else { return .labelColor }
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }

        public static func platformSurfaceColor(for asset: String) -> NSColor {
            switch asset {
            case "agent-claude-code": return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 0.14)
            case "agent-codex-cli": return NSColor(srgbRed: 0.478, green: 0.616, blue: 1.000, alpha: 0.14)
            case "agent-openclaw": return NSColor(srgbRed: 1.000, green: 0.302, blue: 0.302, alpha: 0.14)
            case "agent-node-exporter": return NSColor(srgbRed: 0.902, green: 0.322, blue: 0.173, alpha: 0.14)
            case "agent-beszel-agent": return NSColor(srgbRed: 0.455, green: 0.482, blue: 1.000, alpha: 0.14)
            case "agent-nezha-agent": return NSColor(srgbRed: 0.039, green: 0.580, blue: 0.949, alpha: 0.14)
            case "agent-portainer-agent": return NSColor(srgbRed: 0.075, green: 0.745, blue: 0.976, alpha: 0.14)
            default:
                if templateAssets.contains(asset) {
                    return NSColor.quaternaryLabelColor.withAlphaComponent(0.18)
                }
                return NSColor.clear
            }
        }
    #else
        private nonisolated(unsafe) static var cache: [String: UIImage] = [:]

        @MainActor public static func platformImage(for asset: String) -> UIImage? {
            if let hit = cache[asset] { return hit }
            guard let img = UIImage(named: asset, in: Bundle.module, compatibleWith: nil) else { return nil }
            let meta = appearance(for: asset)
            let resolved = meta.isTemplate ? img.withRenderingMode(.alwaysTemplate) : img.withRenderingMode(.alwaysOriginal)
            cache[asset] = resolved
            return resolved
        }

        public static func platformTintColor(for asset: String) -> UIColor? {
            let meta = appearance(for: asset)
            guard meta.isTemplate else { return nil }
            guard let hex = meta.tintHex else { return .label }
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }

        public static func platformSurfaceColor(for asset: String) -> UIColor {
            switch asset {
            case "agent-claude-code": return UIColor(red: 0.851, green: 0.467, blue: 0.341, alpha: 0.14)
            case "agent-codex-cli": return UIColor(red: 0.478, green: 0.616, blue: 1.000, alpha: 0.14)
            case "agent-openclaw": return UIColor(red: 1.000, green: 0.302, blue: 0.302, alpha: 0.14)
            case "agent-node-exporter": return UIColor(red: 0.902, green: 0.322, blue: 0.173, alpha: 0.14)
            case "agent-beszel-agent": return UIColor(red: 0.455, green: 0.482, blue: 1.000, alpha: 0.14)
            case "agent-nezha-agent": return UIColor(red: 0.039, green: 0.580, blue: 0.949, alpha: 0.14)
            case "agent-portainer-agent": return UIColor(red: 0.075, green: 0.745, blue: 0.976, alpha: 0.14)
            default:
                if templateAssets.contains(asset) {
                    return UIColor.tertiarySystemFill
                }
                return UIColor.clear
            }
        }
    #endif
}
