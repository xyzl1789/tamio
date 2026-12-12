//
//  AssistantConversationCapture.swift
//  AssistantUI
//
//  Native off-screen conversation & reply snapshot renderer backed by real
//  `MarkdownTextView` (preserving code blocks, syntax highlighting, tables,
//  headings, lists, and math) and CoreGraphics/CALayer rasterization so long
//  conversations never clip at SwiftUI `ImageRenderer` texture limits.
//

import AssistantKit
import CoreGraphics
import ImageIO
import MarkdownView
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

@MainActor
public enum AssistantConversationCapture {
    /// Width presets for shareable conversation PNG snapshots.
    public enum LayoutPreset: CGFloat, CaseIterable, Identifiable, Sendable {
        case small = 380
        case medium = 680
        case large = 1200

        public var id: CGFloat { rawValue }

        public var localizedTitle: String {
            switch self {
            case .small:
                String(localized: "Small (380pt)", bundle: .module)
            case .medium:
                String(localized: "Medium (680pt)", bundle: .module)
            case .large:
                String(localized: "Large (1200pt)", bundle: .module)
            }
        }
    }

    /// Renders a conversation (or a single exchange) into crisp PNG bytes using a preset width.
    public static func renderPNGData(
        title: String,
        subtitle: String? = nil,
        messages: [AssistantChatMessage],
        theme: AssistantTheme = .default,
        colorScheme: ColorScheme = .light,
        preset: LayoutPreset,
        scale: CGFloat = 2.0
    ) -> Data? {
        renderPNGData(
            title: title,
            subtitle: subtitle,
            messages: messages,
            theme: theme,
            colorScheme: colorScheme,
            width: preset.rawValue,
            scale: scale
        )
    }

    /// Renders a conversation (or a single exchange) into crisp PNG bytes using native
    /// `MarkdownTextView` layout and bitmap rasterization.
    public static func renderPNGData(
        title: String,
        subtitle: String? = nil,
        messages: [AssistantChatMessage],
        theme: AssistantTheme = .default,
        colorScheme: ColorScheme = .light,
        width: CGFloat = LayoutPreset.medium.rawValue,
        scale: CGFloat = 2.0
    ) -> Data? {
        let visible = messages.filter {
            ($0.role == .user || $0.role == .assistant)
                && !$0.trimmedText.isEmpty
                && !$0.isPlaceholderText
        }
        guard !visible.isEmpty, width > 120 else { return nil }

        let safeScale = max(1.0, min(3.0, scale))

        #if os(macOS)
        guard let cgImage = renderMacCGImage(
            title: title,
            subtitle: subtitle,
            messages: visible,
            theme: theme,
            colorScheme: colorScheme,
            width: width,
            scale: safeScale
        ) else { return nil }
        #elseif canImport(UIKit)
        guard let cgImage = renderIOSCGImage(
            title: title,
            subtitle: subtitle,
            messages: visible,
            theme: theme,
            colorScheme: colorScheme,
            width: width,
            scale: safeScale
        ) else { return nil }
        #else
        return nil
        #endif

        return encodePNG(cgImage)
    }

    private static func encodePNG(_ cgImage: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: - macOS Native AppKit + MarkdownTextView Renderer

    #if os(macOS)
    private final class FlippedCaptureView: NSView {
        override var isFlipped: Bool { true }
    }

    private static func renderMacCGImage(
        title: String,
        subtitle: String?,
        messages: [AssistantChatMessage],
        theme: AssistantTheme,
        colorScheme: ColorScheme,
        width: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let isDark = colorScheme == .dark
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        var renderedImage: CGImage?

        appearance.performAsCurrentDrawingAppearance {
            let outerPadding: CGFloat = 20
            let cardPadding: CGFloat = 24
            let cardWidth = max(120, width - outerPadding * 2)
            let contentWidth = max(80, cardWidth - cardPadding * 2)

            let canvasColor = isDark
                ? NSColor(srgbRed: 0.11, green: 0.115, blue: 0.13, alpha: 1.0)
                : NSColor(srgbRed: 0.975, green: 0.978, blue: 0.99, alpha: 1.0)
            let cardSurface = isDark
                ? NSColor(srgbRed: 0.15, green: 0.155, blue: 0.175, alpha: 1.0)
                : NSColor.white
            let borderColor = isDark
                ? NSColor.white.withAlphaComponent(0.12)
                : NSColor.black.withAlphaComponent(0.08)
            let accentNS = NSColor(theme.accentColor)
            let mdTheme = AssistantMarkdownTheme.make(compact: false, colorScheme: colorScheme)

            let cardView = FlippedCaptureView(frame: .zero)
            cardView.appearance = appearance
            cardView.wantsLayer = true
            cardView.layer?.backgroundColor = cardSurface.cgColor
            cardView.layer?.cornerRadius = 18
            cardView.layer?.cornerCurve = .continuous
            cardView.layer?.borderWidth = 0.75
            cardView.layer?.borderColor = borderColor.cgColor

            var y = cardPadding

            // Header Title
            let titleField = makeWrappedLabel(
                title,
                font: NSFont.systemFont(ofSize: 18, weight: .bold),
                color: .labelColor,
                maxWidth: contentWidth
            )
            let titleHeight = measureLabelHeight(titleField, maxWidth: contentWidth)
            titleField.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: titleHeight)
            cardView.addSubview(titleField)
            y += titleHeight

            if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                y += 4
                let subField = makeWrappedLabel(
                    subtitle,
                    font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    color: .secondaryLabelColor,
                    maxWidth: contentWidth
                )
                let subHeight = measureLabelHeight(subField, maxWidth: contentWidth)
                subField.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: subHeight)
                cardView.addSubview(subField)
                y += subHeight
            }

            y += 16
            let divider = NSView(frame: CGRect(x: cardPadding, y: y, width: contentWidth, height: 1))
            divider.wantsLayer = true
            divider.layer?.backgroundColor = borderColor.cgColor
            cardView.addSubview(divider)
            y += 17

            // Messages
            for (index, message) in messages.enumerated() {
                if index > 0 { y += 16 }

                if message.role == .user {
                    let maxBubbleWidth = max(120, contentWidth - min(48, contentWidth * 0.14))
                    let innerMaxWidth = max(60, maxBubbleWidth - 26)
                    let userLabel = makeWrappedLabel(
                        message.trimmedText,
                        font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                        color: .labelColor,
                        maxWidth: innerMaxWidth
                    )
                    let measuredSize = userLabel.sizeThatFits(CGSize(width: innerMaxWidth, height: .greatestFiniteMagnitude))
                    let textW = min(innerMaxWidth, ceil(measuredSize.width) + 2)
                    let textH = max(18, ceil(measuredSize.height))
                    let bubbleW = textW + 26
                    let bubbleH = textH + 18

                    let bubble = FlippedCaptureView(
                        frame: CGRect(
                            x: cardPadding + contentWidth - bubbleW,
                            y: y,
                            width: bubbleW,
                            height: bubbleH
                        )
                    )
                    bubble.wantsLayer = true
                    bubble.layer?.backgroundColor = accentNS.withAlphaComponent(isDark ? 0.24 : 0.13).cgColor
                    bubble.layer?.cornerRadius = 12
                    bubble.layer?.cornerCurve = .continuous
                    bubble.layer?.borderWidth = 0.5
                    bubble.layer?.borderColor = accentNS.withAlphaComponent(0.24).cgColor
                    userLabel.frame = CGRect(x: 13, y: 9, width: textW, height: textH)
                    bubble.addSubview(userLabel)
                    cardView.addSubview(bubble)
                    y += bubbleH
                } else {
                    let mdView = MarkdownTextView()
                    mdView.appearance = appearance
                    let content = MarkdownContent(markdown: message.trimmedText, theme: mdTheme, isStreaming: false)
                    mdView.setContentImmediately(content, theme: mdTheme)
                    let mdHeight = max(20, ceil(mdView.boundingSize(for: contentWidth).height))
                    mdView.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: mdHeight)
                    mdView.layoutSubtreeIfNeeded()
                    cardView.addSubview(mdView)
                    y += mdHeight

                    if let model = message.modelLabel, !model.isEmpty {
                        y += 6
                        let modelField = makeWrappedLabel(
                            model,
                            font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                            color: .tertiaryLabelColor,
                            maxWidth: contentWidth
                        )
                        let mh = measureLabelHeight(modelField, maxWidth: contentWidth)
                        modelField.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: mh)
                        cardView.addSubview(modelField)
                        y += mh
                    }
                }
            }

            y += cardPadding
            let cardHeight = ceil(y)
            let totalHeight = cardHeight + outerPadding * 2

            let canvasView = FlippedCaptureView(frame: CGRect(x: 0, y: 0, width: width, height: totalHeight))
            canvasView.appearance = appearance
            canvasView.wantsLayer = true
            canvasView.layer?.backgroundColor = canvasColor.cgColor
            cardView.frame = CGRect(x: outerPadding, y: outerPadding, width: cardWidth, height: cardHeight)
            canvasView.addSubview(cardView)
            canvasView.layoutSubtreeIfNeeded()

            let pixelWidth = max(1, Int(ceil(width * scale)))
            let pixelHeight = max(1, Int(ceil(totalHeight * scale)))
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return }
            rep.size = CGSize(width: width, height: totalHeight)
            canvasView.cacheDisplay(in: canvasView.bounds, to: rep)
            renderedImage = rep.cgImage
        }

        return renderedImage
    }

    private static func makeWrappedLabel(
        _ text: String,
        font: NSFont,
        color: NSColor,
        maxWidth: CGFloat
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBezeled = false
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = maxWidth
        return label
    }

    private static func measureLabelHeight(_ label: NSTextField, maxWidth: CGFloat) -> CGFloat {
        let size = label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        return max(16, ceil(size.height))
    }
    #endif

    // MARK: - iOS Native UIKit + MarkdownTextView (`CALayer.render`) Renderer

    #if canImport(UIKit)
    private static func renderIOSCGImage(
        title: String,
        subtitle: String?,
        messages: [AssistantChatMessage],
        theme: AssistantTheme,
        colorScheme: ColorScheme,
        width: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let isDark = colorScheme == .dark
        let style: UIUserInterfaceStyle = isDark ? .dark : .light

        let outerPadding: CGFloat = 20
        let cardPadding: CGFloat = 24
        let cardWidth = max(120, width - outerPadding * 2)
        let contentWidth = max(80, cardWidth - cardPadding * 2)

        let canvasColor = isDark
            ? UIColor(red: 0.11, green: 0.115, blue: 0.13, alpha: 1.0)
            : UIColor(red: 0.975, green: 0.978, blue: 0.99, alpha: 1.0)
        let cardSurface = isDark
            ? UIColor(red: 0.15, green: 0.155, blue: 0.175, alpha: 1.0)
            : UIColor.white
        let borderColor = isDark
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.black.withAlphaComponent(0.08)
        let accentUI = UIColor(theme.accentColor)
        let mdTheme = AssistantMarkdownTheme.make(compact: false, colorScheme: colorScheme)

        let cardView = UIView(frame: .zero)
        cardView.overrideUserInterfaceStyle = style
        cardView.backgroundColor = cardSurface
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.75
        cardView.layer.borderColor = borderColor.cgColor

        var y = cardPadding

        let titleLabel = UILabel()
        titleLabel.overrideUserInterfaceStyle = style
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = isDark ? .white : .label
        titleLabel.numberOfLines = 0
        let titleH = max(20, ceil(titleLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
        titleLabel.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: titleH)
        cardView.addSubview(titleLabel)
        y += titleH

        if let subtitle, !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            y += 4
            let subLabel = UILabel()
            subLabel.overrideUserInterfaceStyle = style
            subLabel.text = subtitle
            subLabel.font = .systemFont(ofSize: 12, weight: .regular)
            subLabel.textColor = isDark ? UIColor.white.withAlphaComponent(0.65) : .secondaryLabel
            subLabel.numberOfLines = 0
            let subH = max(14, ceil(subLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
            subLabel.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: subH)
            cardView.addSubview(subLabel)
            y += subH
        }

        y += 16
        let divider = UIView(frame: CGRect(x: cardPadding, y: y, width: contentWidth, height: 1))
        divider.backgroundColor = borderColor
        cardView.addSubview(divider)
        y += 17

        for (index, message) in messages.enumerated() {
            if index > 0 { y += 16 }

            if message.role == .user {
                let maxBubbleWidth = max(120, contentWidth - min(48, contentWidth * 0.14))
                let innerMaxWidth = max(60, maxBubbleWidth - 26)
                let userLabel = UILabel()
                userLabel.overrideUserInterfaceStyle = style
                userLabel.text = message.trimmedText
                userLabel.font = .systemFont(ofSize: 14, weight: .regular)
                userLabel.textColor = isDark ? .white : .label
                userLabel.numberOfLines = 0
                let measured = userLabel.sizeThatFits(CGSize(width: innerMaxWidth, height: .greatestFiniteMagnitude))
                let textW = min(innerMaxWidth, ceil(measured.width) + 2)
                let textH = max(18, ceil(measured.height))
                let bubbleW = textW + 26
                let bubbleH = textH + 18

                let bubble = UIView(
                    frame: CGRect(
                        x: cardPadding + contentWidth - bubbleW,
                        y: y,
                        width: bubbleW,
                        height: bubbleH
                    )
                )
                bubble.backgroundColor = accentUI.withAlphaComponent(isDark ? 0.24 : 0.13)
                bubble.layer.cornerRadius = 12
                bubble.layer.cornerCurve = .continuous
                bubble.layer.borderWidth = 0.5
                bubble.layer.borderColor = accentUI.withAlphaComponent(0.24).cgColor
                userLabel.frame = CGRect(x: 13, y: 9, width: textW, height: textH)
                bubble.addSubview(userLabel)
                cardView.addSubview(bubble)
                y += bubbleH
            } else {
                let mdView = MarkdownTextView()
                mdView.overrideUserInterfaceStyle = style
                mdView.textLabelView.tiledDrawing = .init()
                let content = MarkdownContent(markdown: message.trimmedText, theme: mdTheme, isStreaming: false)
                mdView.setContentImmediately(content, theme: mdTheme)
                let mdHeight = max(20, ceil(mdView.boundingSize(for: contentWidth).height))
                mdView.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: mdHeight)
                mdView.layoutIfNeeded()
                cardView.addSubview(mdView)
                y += mdHeight

                if let model = message.modelLabel, !model.isEmpty {
                    y += 6
                    let modelLabel = UILabel()
                    modelLabel.overrideUserInterfaceStyle = style
                    modelLabel.text = model
                    modelLabel.font = .systemFont(ofSize: 11, weight: .regular)
                    modelLabel.textColor = isDark ? UIColor.white.withAlphaComponent(0.45) : .tertiaryLabel
                    modelLabel.numberOfLines = 0
                    let mh = max(13, ceil(modelLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height))
                    modelLabel.frame = CGRect(x: cardPadding, y: y, width: contentWidth, height: mh)
                    cardView.addSubview(modelLabel)
                    y += mh
                }
            }
        }

        y += cardPadding
        let cardHeight = ceil(y)
        let totalHeight = cardHeight + outerPadding * 2

        let canvasView = UIView(frame: CGRect(x: 0, y: 0, width: width, height: totalHeight))
        canvasView.overrideUserInterfaceStyle = style
        canvasView.backgroundColor = canvasColor
        cardView.frame = CGRect(x: outerPadding, y: outerPadding, width: cardWidth, height: cardHeight)
        canvasView.addSubview(cardView)
        canvasView.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: canvasView.bounds.size, format: format).image { ctx in
            ctx.cgContext.setFillColor(canvasColor.cgColor)
            ctx.cgContext.fill(canvasView.bounds)
            canvasView.layer.render(in: ctx.cgContext)
        }
        return image.cgImage
    }
    #endif
}
