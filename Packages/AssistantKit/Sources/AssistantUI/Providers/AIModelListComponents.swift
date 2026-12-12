//
//  AIModelListComponents.swift
//  AssistantUI
//
//  Cross-platform Apple-native SwiftUI building blocks for displaying AI
//  models with clean typography, whisper-quiet SF Symbol capability indicators,
//  hover-revealed pinning on macOS, and capability summaries.
//

import AssistantKit
import SwiftUI

public extension AIModelFilter {
    var localizedTitle: String {
        switch self {
        case .all:
            String(localized: "All", bundle: .module)
        case .pinned:
            String(localized: "Pinned", bundle: .module)
        case .vision:
            String(localized: "Vision", bundle: .module)
        case .reasoning:
            String(localized: "Reasoning", bundle: .module)
        }
    }

    var systemImage: String {
        switch self {
        case .all: "line.3.horizontal.decrease"
        case .pinned: "star.fill"
        case .vision: "eye"
        case .reasoning: "sparkles"
        }
    }
}

/// Understated SF Symbol indicators for differentiating model capabilities
/// (vision & reasoning) without loud colored boxes or badge clutter.
public struct AIModelCapabilityGlyphs: View {
    public let capabilities: AssistantModelCapabilities

    public init(capabilities: AssistantModelCapabilities) {
        self.capabilities = capabilities
    }

    public var body: some View {
        HStack(spacing: 5) {
            if capabilities.contains(.visual) {
                Image(systemName: "eye")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Supports visual input", bundle: .module))
                    .accessibilityLabel(String(localized: "Vision", bundle: .module))
            }
            if capabilities.contains(.auditory) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Supports audio input", bundle: .module))
                    .accessibilityLabel(String(localized: "Audio", bundle: .module))
            }
            if capabilities.contains(.reasoning) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Supports reasoning", bundle: .module))
                    .accessibilityLabel(String(localized: "Reasoning", bundle: .module))
            }
        }
    }

    public static func summaryText(for capabilities: AssistantModelCapabilities) -> String {
        var parts: [String] = []
        if capabilities.contains(.visual) {
            parts.append(String(localized: "Vision", bundle: .module))
        }
        if capabilities.contains(.auditory) {
            parts.append(String(localized: "Audio", bundle: .module))
        }
        if capabilities.contains(.reasoning) {
            parts.append(String(localized: "Reasoning", bundle: .module))
        }
        if capabilities.contains(.tools) {
            parts.append(String(localized: "Tools", bundle: .module))
        }
        return parts.joined(separator: " · ")
    }
}

/// Compact brand icon shown only for known multi-vendor model brands (avoids generic placeholder icon spam).
public struct AIModelVendorAvatar: View {
    public let vendor: AIModelVendor
    public var size: CGFloat

    public init(vendor: AIModelVendor, size: CGFloat = 15) {
        self.vendor = vendor
        self.size = size
    }

    public var body: some View {
        if let kind = vendor.brandKind {
            AIProviderInlineIcon(kind: kind, size: size)
                .frame(width: size + 3, height: size + 3)
        } else {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(.quaternary)
                .frame(width: size + 3, height: size + 3)
        }
    }
}

/// Native list-row content for a single AI model entry across macOS and iOS.
public struct AIModelRowContent: View {
    @Environment(\.assistantTheme) private var theme

    public let info: AIModelDisplayInfo
    public let subtitle: String?
    public let showsVendorAvatar: Bool
    public let isSelected: Bool
    public let isHovered: Bool
    public let onTogglePin: (() -> Void)?

    public init(
        info: AIModelDisplayInfo,
        subtitle: String? = nil,
        showsVendorAvatar: Bool = false,
        isSelected: Bool = false,
        isHovered: Bool = false,
        onTogglePin: (() -> Void)? = nil
    ) {
        self.info = info
        self.subtitle = subtitle
        self.showsVendorAvatar = showsVendorAvatar
        self.isSelected = isSelected
        self.isHovered = isHovered
        self.onTogglePin = onTogglePin
    }

    private var effectiveSubtitle: String? {
        if let subtitle, !subtitle.isEmpty {
            return subtitle
        }
        if let prefix = info.vendorPrefix, !prefix.isEmpty {
            return prefix
        }
        return nil
    }

    public var body: some View {
        HStack(spacing: 8) {
            #if os(macOS)
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.accentColor)
                .frame(width: 14)
                .opacity(isSelected ? 1 : 0)
            #endif

            if showsVendorAvatar {
                AIModelVendorAvatar(vendor: info.vendor, size: 14)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(info.shortName)
                    #if os(macOS)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    #else
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    #endif
                    .foregroundStyle(isSelected ? theme.accentColor : .primary)
                    .lineLimit(1)

                if let sub = effectiveSubtitle {
                    Text(sub)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            AIModelCapabilityGlyphs(capabilities: info.capabilities)

            if let onTogglePin {
                #if os(macOS)
                let showStar = info.isPinned || isHovered
                #else
                let showStar = info.isPinned
                #endif

                Button {
                    onTogglePin()
                } label: {
                    Image(systemName: info.isPinned ? "star.fill" : "star")
                        .font(.system(size: 11))
                        .foregroundStyle(info.isPinned ? Color.orange : Color.secondary.opacity(0.6))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                        .opacity(showStar ? 1 : 0)
                }
                .buttonStyle(.plain)
                .help(
                    info.isPinned
                        ? String(localized: "Unpin Model", bundle: .module)
                        : String(localized: "Pin Model", bundle: .module)
                )
                .accessibilityLabel(
                    info.isPinned
                        ? String(localized: "Unpin Model", bundle: .module)
                        : String(localized: "Pin Model", bundle: .module)
                )
            }

            #if os(iOS)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.accentColor)
            }
            #endif
        }
        .contentShape(Rectangle())
    }
}
