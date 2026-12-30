//
//  ServerAgentLogo.swift
//  MachineStatusView
//
//  Shared 1-to-1 brand icons for AI and Ops agents bundled in
//  AgentIcons.xcassets (sourced from MIT/Apache/CC0 upstream projects:
//  yetone/magpie, lobehub/lobe-icons, simple-icons, Aider, Beszel,
//  Komari, and Nezha).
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

    public static func appearance(for asset: String) -> Appearance {
        switch asset {
        case "agent-opencode":
            Appearance(isTemplate: true, isFullBleed: false, tintHex: nil)
        case "agent-node-exporter":
            Appearance(isTemplate: true, isFullBleed: false, tintHex: 0xE6522C)
        case "agent-portainer-agent":
            Appearance(isTemplate: true, isFullBleed: false, tintHex: 0x13BEF9)
        case "agent-gemini-cli", "agent-aider", "agent-komari-agent":
            Appearance(isTemplate: false, isFullBleed: true, tintHex: nil)
        default:
            Appearance(isTemplate: false, isFullBleed: false, tintHex: nil)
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
            case "agent-claude-code": NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 0.14)
            case "agent-codex-cli": NSColor(srgbRed: 0.478, green: 0.616, blue: 1.000, alpha: 0.14)
            case "agent-openclaw": NSColor(srgbRed: 1.000, green: 0.302, blue: 0.302, alpha: 0.14)
            case "agent-node-exporter": NSColor(srgbRed: 0.902, green: 0.322, blue: 0.173, alpha: 0.14)
            case "agent-beszel-agent": NSColor(srgbRed: 0.455, green: 0.482, blue: 1.000, alpha: 0.14)
            case "agent-nezha-agent": NSColor(srgbRed: 0.039, green: 0.580, blue: 0.949, alpha: 0.14)
            case "agent-portainer-agent": NSColor(srgbRed: 0.075, green: 0.745, blue: 0.976, alpha: 0.14)
            case "agent-opencode": NSColor.quaternaryLabelColor.withAlphaComponent(0.18)
            default: NSColor.clear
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
            case "agent-claude-code": UIColor(red: 0.851, green: 0.467, blue: 0.341, alpha: 0.14)
            case "agent-codex-cli": UIColor(red: 0.478, green: 0.616, blue: 1.000, alpha: 0.14)
            case "agent-openclaw": UIColor(red: 1.000, green: 0.302, blue: 0.302, alpha: 0.14)
            case "agent-node-exporter": UIColor(red: 0.902, green: 0.322, blue: 0.173, alpha: 0.14)
            case "agent-beszel-agent": UIColor(red: 0.455, green: 0.482, blue: 1.000, alpha: 0.14)
            case "agent-nezha-agent": UIColor(red: 0.039, green: 0.580, blue: 0.949, alpha: 0.14)
            case "agent-portainer-agent": UIColor(red: 0.075, green: 0.745, blue: 0.976, alpha: 0.14)
            case "agent-opencode": UIColor.tertiarySystemFill
            default: UIColor.clear
            }
        }
    #endif
}
