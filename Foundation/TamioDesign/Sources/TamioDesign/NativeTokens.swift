//
//  NativeTokens.swift
//  TamioDesign
//
//  AppKit / UIKit native design tokens and lightweight reusable views matching
//  `Tokens.swift`, with zero `SwiftUI` imports. Used by incrementally migrated
//  native views on macOS and iOS.
//

import CoreGraphics
import Foundation
import QuartzCore

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit
    public typealias RXPlatformColor = NSColor
    public typealias RXPlatformFont = NSFont
    public typealias RXPlatformView = NSView
#elseif canImport(UIKit)
    import UIKit
    public typealias RXPlatformColor = UIColor
    public typealias RXPlatformFont = UIFont
    public typealias RXPlatformView = UIView
#endif

// MARK: - Native Colors

public enum RXNativeColor {
    private static func dynamic(light: UInt32, dark: UInt32) -> RXPlatformColor {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            return NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(rxRGBA: isDark ? dark : light)
            }
        #else
            return UIColor { traits in
                UIColor(rxRGBA: traits.userInterfaceStyle == .dark ? dark : light)
            }
        #endif
    }

    public static let sidebarSelected = dynamic(light: 0xE1E3_EAFF, dark: 0x3436_3BFF)
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        public static let window = dynamic(light: 0xEEF0_F5FF, dark: 0x1B1C_1FFF)
        public static let surface = dynamic(light: 0xFFFF_FFFF, dark: 0x2627_2BFF)
        public static let surfaceSunken = dynamic(light: 0xF1F2_F5FF, dark: 0x1F20_23FF)
    #else
        // Match native iOS grouped system palette so UIKit/SwiftUI pages stay uniform.
        public static let window: RXPlatformColor = .systemGroupedBackground
        public static let surface: RXPlatformColor = .secondarySystemGroupedBackground
        public static let surfaceSunken: RXPlatformColor = .tertiarySystemGroupedBackground
    #endif
    public static let pill = dynamic(light: 0xE3E5_EBFF, dark: 0x2F31_35FF)
    public static let hairline = dynamic(light: 0xE3E5_EAFF, dark: 0x3A3B_40FF)
    public static let controlBorder = dynamic(light: 0x8A8D_96FF, dark: 0x7678_7FFF)
    public static let ink = dynamic(light: 0x1D1D_1FFF, dark: 0xF5F5_F7FF)
    public static let inkSecondary = dynamic(light: 0x5F61_68FF, dark: 0xA1A3_AAFF)
    public static let inkTertiary = dynamic(light: 0x7073_80FF, dark: 0x8A8D_96FF)
    public static let accent = dynamic(light: 0x4B49_C8FF, dark: 0x8583_FFFF)
    public static let accentSolid = dynamic(light: 0x4B49_C8FF, dark: 0x5E5C_E6FF)
    public static let onAccent = dynamic(light: 0xFFFF_FFFF, dark: 0xFFFF_FFFF)
    public static let series2 = dynamic(light: 0x3B94_D6FF, dark: 0x6CBC_F2FF)
    public static let success = dynamic(light: 0x24A1_48FF, dark: 0x34D1_58FF)
    public static let warning = dynamic(light: 0xA864_00FF, dark: 0xFFB3_40FF)
    public static let danger = dynamic(light: 0xD930_25FF, dark: 0xFF69_61FF)
    public static let rowSelected = dynamic(light: 0xE4E4_F7FF, dark: 0x3434_5AFF)
    public static let rowHover = dynamic(light: 0xF4F5_F8FF, dark: 0x2C2D_32FF)

    public static func usage(_ percent: Double, base: RXPlatformColor = accent) -> RXPlatformColor {
        if percent >= 90 { return danger }
        if percent >= 75 { return warning }
        return base
    }
}

// MARK: - Mail Category Picker Item (Shared UIKit / AppKit)

public struct RXMailPickerItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let tint: RXPlatformColor?
    public let badge: String?
    public let showsTitleWhenUnselected: Bool

    public init(
        id: String,
        title: String,
        systemImage: String,
        tint: RXPlatformColor? = nil,
        badge: String? = nil,
        showsTitleWhenUnselected: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.badge = badge
        self.showsTitleWhenUnselected = showsTitleWhenUnselected
    }

    public static func == (lhs: RXMailPickerItem, rhs: RXMailPickerItem) -> Bool {
        lhs.id == rhs.id &&
            lhs.title == rhs.title &&
            lhs.systemImage == rhs.systemImage &&
            lhs.badge == rhs.badge &&
            lhs.showsTitleWhenUnselected == rhs.showsTitleWhenUnselected
    }
}

// MARK: - Native Typography

public enum RXNativeFont {
    public static let pageTitle = RXPlatformFont.systemFont(ofSize: 26, weight: .bold)
    public static let metricXL = RXPlatformFont.monospacedDigitSystemFont(ofSize: 32, weight: .semibold)
    public static let metricMD = RXPlatformFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
    public static let sheetTitle = RXPlatformFont.systemFont(ofSize: 18, weight: .bold)
    public static let sectionTitle = RXPlatformFont.systemFont(ofSize: 13, weight: .semibold)
    public static let body = RXPlatformFont.systemFont(ofSize: 13, weight: .regular)
    public static let bodyStrong = RXPlatformFont.systemFont(ofSize: 13, weight: .semibold)
    public static let caption = RXPlatformFont.systemFont(ofSize: 11, weight: .medium)
    public static let help = RXPlatformFont.systemFont(ofSize: 11, weight: .regular)
    public static let mono = RXPlatformFont.monospacedSystemFont(ofSize: 12, weight: .regular)
}

// MARK: - Native Reusable Views

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    /// Bordered card container matching `.rxCard()` with dynamic appearance support.
    @MainActor
    open class RXNativeCardView: NSView {
        public var cornerRadius: CGFloat = 18 {
            didSet { layer?.cornerRadius = cornerRadius }
        }

        override public init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerRadius = cornerRadius
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 0.75
            updateColors()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override open func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
        }

        open func updateColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = RXNativeColor.surface.cgColor
                layer?.borderColor = RXNativeColor.hairline.cgColor
            }
        }
    }

    @MainActor
    public final class RXNativeHairlineView: NSView {
        override public init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            updateColors()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override public var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: 1)
        }

        override public func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
        }

        private func updateColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = RXNativeColor.hairline.cgColor
            }
        }
    }

    // MARK: - macOS 26 Liquid Glass & Ambient Backdrop (Pure AppKit)

    public enum RXGlassStyle: Sendable {
        case regular
        case clear
    }

    /// Reusable Liquid Glass surface backed by `NSGlassEffectView` on macOS 26+
    /// with `NSVisualEffectView` fallback on macOS 14-15 or Reduce Transparency.
    @MainActor
    open class RXGlassSurfaceView: NSView {
        public let contentView = NSView()
        public var cornerRadius: CGFloat {
            didSet { applyCornerRadius() }
        }

        public var isCapsule: Bool = false {
            didSet { needsLayout = true }
        }

        private let style: RXGlassStyle
        private let isInteractive: Bool
        private var tint: NSColor?
        private var glassView: NSView?
        private var fallbackView: NSVisualEffectView?
        private let rimLayer = CAGradientLayer()
        private let glintLayer = CAGradientLayer()
        private var usesNativeGlass = false

        public init(
            style: RXGlassStyle = .regular,
            cornerRadius: CGFloat = 18,
            tint: NSColor? = nil,
            interactive: Bool = false
        ) {
            self.style = style
            self.cornerRadius = cornerRadius
            self.tint = tint
            self.isInteractive = interactive
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = false

            contentView.wantsLayer = true
            contentView.layer?.masksToBounds = true
            contentView.layer?.cornerCurve = .continuous

            if #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                usesNativeGlass = true
                let gv = NSGlassEffectView()
                gv.style = style == .clear ? .clear : .regular
                gv.cornerRadius = cornerRadius
                gv.tintColor = tint
                #if compiler(>=6.4)
                    if #available(macOS 27.0, *) {
                        gv.effectIsInteractive = isInteractive
                    }
                #endif
                gv.contentView = contentView
                gv.translatesAutoresizingMaskIntoConstraints = false
                addSubview(gv)
                NSLayoutConstraint.activate([
                    gv.leadingAnchor.constraint(equalTo: leadingAnchor),
                    gv.trailingAnchor.constraint(equalTo: trailingAnchor),
                    gv.topAnchor.constraint(equalTo: topAnchor),
                    gv.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
                glassView = gv
            } else {
                let vfx = NSVisualEffectView()
                vfx.material = style == .clear ? .popover : .hudWindow
                vfx.blendingMode = .withinWindow
                vfx.state = .active
                vfx.wantsLayer = true
                vfx.layer?.cornerCurve = .continuous
                vfx.layer?.masksToBounds = true
                vfx.layer?.borderWidth = 0.75
                vfx.translatesAutoresizingMaskIntoConstraints = false
                addSubview(vfx)
                NSLayoutConstraint.activate([
                    vfx.leadingAnchor.constraint(equalTo: leadingAnchor),
                    vfx.trailingAnchor.constraint(equalTo: trailingAnchor),
                    vfx.topAnchor.constraint(equalTo: topAnchor),
                    vfx.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
                contentView.translatesAutoresizingMaskIntoConstraints = false
                vfx.addSubview(contentView)
                NSLayoutConstraint.activate([
                    contentView.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
                    contentView.trailingAnchor.constraint(equalTo: vfx.trailingAnchor),
                    contentView.topAnchor.constraint(equalTo: vfx.topAnchor),
                    contentView.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
                ])
                fallbackView = vfx
            }

            // AppKit non-flipped coordinates: y=1 is top edge.
            rimLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
            rimLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
            contentView.layer?.insertSublayer(rimLayer, at: 0)

            glintLayer.colors = [
                NSColor.white.withAlphaComponent(0.0).cgColor,
                NSColor.white.withAlphaComponent(0.20).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor,
            ]
            glintLayer.startPoint = CGPoint(x: 0.0, y: 1.0)
            glintLayer.endPoint = CGPoint(x: 1.0, y: 0.0)
            glintLayer.opacity = 0
            contentView.layer?.insertSublayer(glintLayer, at: 1)

            applyCornerRadius()
            updateAppearance()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override open func layout() {
            super.layout()
            applyCornerRadius()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rimLayer.frame = contentView.bounds
            CATransaction.commit()
        }

        override open func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateAppearance()
        }

        private func applyCornerRadius() {
            let r = isCapsule ? bounds.height * 0.5 : cornerRadius
            if #available(macOS 26.0, *), let gv = glassView as? NSGlassEffectView {
                gv.cornerRadius = r
            }
            fallbackView?.layer?.cornerRadius = r
            contentView.layer?.cornerRadius = r
        }

        public func setGlassTint(_ newTint: NSColor?) {
            tint = newTint
            if #available(macOS 26.0, *), let gv = glassView as? NSGlassEffectView, usesNativeGlass {
                gv.tintColor = newTint
            }
            updateAppearance()
        }

        public func updateAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                if let fallbackView {
                    fallbackView.layer?.borderColor = (tint?.withAlphaComponent(isDark ? 0.30 : 0.22)
                        ?? RXNativeColor.hairline).cgColor
                }
                let topHighlight = NSColor.white.withAlphaComponent(isDark ? 0.10 : 0.40).cgColor
                rimLayer.colors = [topHighlight, NSColor.clear.cgColor]
                rimLayer.locations = [0.0, 0.35]
            }
        }

        public func playGlintSweep(duration: CFTimeInterval = 0.72) {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  contentView.bounds.width > 20
            else { return }
            glintLayer.removeAllAnimations()
            let w = contentView.bounds.width
            let h = contentView.bounds.height
            let band = max(64, w * 0.36)
            glintLayer.frame = CGRect(x: -band, y: 0, width: band, height: h)
            glintLayer.opacity = 1
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = -band * 0.6
            move.toValue = w + band * 0.6
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.9, 0.0]
            fade.keyTimes = [0.0, 0.45, 1.0]
            let grp = CAAnimationGroup()
            grp.animations = [move, fade]
            grp.duration = duration
            grp.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glintLayer.add(grp, forKey: "glint")
            glintLayer.opacity = 0
        }
    }

    /// Merges adjacent child `NSGlassEffectView` controls in one GPU pass on macOS 26+.
    @MainActor
    public final class RXGlassContainerView: NSView {
        public let contentView = NSView()

        public init(spacing: CGFloat = 8) {
            super.init(frame: .zero)
            wantsLayer = true
            contentView.wantsLayer = true
            if #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                let container = NSGlassEffectContainerView()
                container.spacing = spacing
                container.contentView = contentView
                container.translatesAutoresizingMaskIntoConstraints = false
                addSubview(container)
                NSLayoutConstraint.activate([
                    container.leadingAnchor.constraint(equalTo: leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: trailingAnchor),
                    container.topAnchor.constraint(equalTo: topAnchor),
                    container.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            } else {
                contentView.translatesAutoresizingMaskIntoConstraints = false
                addSubview(contentView)
                NSLayoutConstraint.activate([
                    contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
                    contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
                    contentView.topAnchor.constraint(equalTo: topAnchor),
                    contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    /// Drifting radial aurora orbs behind AppKit Liquid Glass surfaces.
    @MainActor
    public final class RXAmbientMeshView: NSView {
        private let orb1 = CAGradientLayer()
        private let orb2 = CAGradientLayer()
        private let orb3 = CAGradientLayer()
        private var animActive = false

        override public init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
            for orb in [orb1, orb2, orb3] {
                orb.type = .radial
                orb.startPoint = CGPoint(x: 0.5, y: 0.5)
                orb.endPoint = CGPoint(x: 1.0, y: 1.0)
                layer?.addSublayer(orb)
            }
            updatePalette()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override public func layout() {
            super.layout()
            let w = max(1, bounds.width)
            let h = max(1, bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            orb1.frame = CGRect(x: -w * 0.12, y: h * 0.25, width: w * 0.62, height: w * 0.62)
            orb2.frame = CGRect(x: w * 0.42, y: h * 0.18, width: w * 0.58, height: w * 0.58)
            orb3.frame = CGRect(x: w * 0.18, y: -h * 0.22, width: w * 0.68, height: w * 0.68)
            CATransaction.commit()
        }

        override public func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updatePalette()
        }

        public func updatePalette(accent: NSColor = RXNativeColor.accent) {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                orb1.colors = [accent.withAlphaComponent(isDark ? 0.22 : 0.12).cgColor, NSColor.clear.cgColor]
                orb2.colors = [RXNativeColor.series2.withAlphaComponent(isDark ? 0.18 : 0.10).cgColor, NSColor.clear.cgColor]
                orb3.colors = [RXNativeColor.success.withAlphaComponent(isDark ? 0.14 : 0.08).cgColor, NSColor.clear.cgColor]
            }
        }

        public func setAnimating(_ active: Bool) {
            let shouldRun = active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            guard shouldRun != animActive else { return }
            animActive = shouldRun
            for orb in [orb1, orb2, orb3] { orb.removeAllAnimations() }
            guard shouldRun else { return }
            let configs: [(CAGradientLayer, CGSize, CFTimeInterval)] = [
                (orb1, CGSize(width: 48, height: -26), 10.0),
                (orb2, CGSize(width: -44, height: 32), 12.0),
                (orb3, CGSize(width: 36, height: 42), 14.0),
            ]
            for (orb, delta, dur) in configs {
                let anim = CABasicAnimation(keyPath: "transform.translation")
                anim.fromValue = NSValue(size: .zero)
                anim.toValue = NSValue(size: delta)
                anim.duration = dur
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                orb.add(anim, forKey: "drift")
            }
        }
    }

    // MARK: - macOS Mail-Style Category Picker (Pure AppKit)

    @MainActor
    public final class RXMailCategoryPickerView: NSView {
        public var onSelect: ((String) -> Void)?
        private let compact: Bool
        private let scrollEnabled: Bool
        private let scrollView = NSScrollView()
        private let stack = NSStackView()
        private var pills: [RXMailPickerPillNSView] = []
        private var items: [RXMailPickerItem] = []
        private var selectedID: String?

        public init(compact: Bool = false, scrollEnabled: Bool = false) {
            self.compact = compact
            self.scrollEnabled = scrollEnabled
            super.init(frame: .zero)
            wantsLayer = true

            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = compact ? 5 : 7
            stack.translatesAutoresizingMaskIntoConstraints = false

            let contentRoot: NSView
            if #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                let container = NSGlassEffectContainerView()
                container.spacing = compact ? 6 : 8
                container.contentView = stack
                container.translatesAutoresizingMaskIntoConstraints = false
                contentRoot = container
            } else {
                contentRoot = stack
            }

            if scrollEnabled {
                scrollView.drawsBackground = false
                scrollView.hasHorizontalScroller = false
                scrollView.hasVerticalScroller = false
                scrollView.borderType = .noBorder
                scrollView.translatesAutoresizingMaskIntoConstraints = false
                let host = NSView()
                host.translatesAutoresizingMaskIntoConstraints = false
                host.addSubview(contentRoot)
                scrollView.documentView = host
                addSubview(scrollView)
                NSLayoutConstraint.activate([
                    scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                    scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                    scrollView.topAnchor.constraint(equalTo: topAnchor),
                    scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                    host.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
                    host.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
                    host.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
                    host.widthAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.widthAnchor),
                    host.heightAnchor.constraint(equalToConstant: compact ? 30 : 36),
                    contentRoot.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    contentRoot.trailingAnchor.constraint(lessThanOrEqualTo: host.trailingAnchor),
                    contentRoot.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                    contentRoot.heightAnchor.constraint(equalToConstant: compact ? 30 : 36),
                ])
            } else {
                addSubview(contentRoot)
                NSLayoutConstraint.activate([
                    contentRoot.leadingAnchor.constraint(equalTo: leadingAnchor),
                    contentRoot.trailingAnchor.constraint(equalTo: trailingAnchor),
                    contentRoot.topAnchor.constraint(equalTo: topAnchor),
                    contentRoot.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) { fatalError() }

        public var preferredSize: CGSize {
            let h: CGFloat = compact ? 30 : 36
            let spacing = stack.spacing
            let totalW = pills.reduce(CGFloat(0)) { $0 + $1.preferredWidth } + CGFloat(max(0, pills.count - 1)) * spacing
            return CGSize(width: ceil(totalW), height: h)
        }

        override public var intrinsicContentSize: NSSize {
            scrollEnabled ? NSSize(width: NSView.noIntrinsicMetric, height: compact ? 30 : 36) : preferredSize
        }

        public func configure(items: [RXMailPickerItem], selectedID: String?, animated: Bool) {
            let itemsChanged = items != self.items
            let selChanged = selectedID != self.selectedID
            self.items = items
            self.selectedID = selectedID

            if itemsChanged {
                stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
                pills.removeAll()
                for item in items {
                    let pill = RXMailPickerPillNSView(item: item, compact: compact) { [weak self] id in
                        self?.onSelect?(id)
                    }
                    stack.addArrangedSubview(pill)
                    pills.append(pill)
                }
            }

            let allowAnim = animated && selChanged && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let apply = {
                for pill in self.pills {
                    pill.setSelected(pill.item.id == selectedID, animated: allowAnim)
                }
                self.invalidateIntrinsicContentSize()
                self.layoutSubtreeIfNeeded()
            }
            if allowAnim {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.28
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.95, 0.30, 1.0)
                    ctx.allowsImplicitAnimation = true
                    apply()
                }
            } else {
                apply()
            }
        }
    }

    @MainActor
    private final class RXMailPickerPillNSView: NSView {
        let item: RXMailPickerItem
        private let compact: Bool
        private let onTap: (String) -> Void
        private let iconView = NSImageView()
        private let titleLabel = NSTextField(labelWithString: "")
        private let badgeLabel = NSTextField(labelWithString: "")
        private let badgeBg = NSView()
        private let clickBtn = NSButton(frame: .zero)
        private let row = NSStackView()
        private var widthConstraint: NSLayoutConstraint?
        private var selected = false
        private var hovered = false
        private var trackingArea: NSTrackingArea?
        private let glassContent = NSView()
        private var glassView: NSView?
        private let usesNativeGlass: Bool

        init(item: RXMailPickerItem, compact: Bool, onTap: @escaping (String) -> Void) {
            self.item = item
            self.compact = compact
            self.onTap = onTap
            if #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                usesNativeGlass = true
            } else {
                usesNativeGlass = false
            }
            super.init(frame: .zero)
            wantsLayer = true
            let radius: CGFloat = compact ? 14 : 17
            layer?.cornerRadius = radius
            layer?.cornerCurve = .continuous
            layer?.borderWidth = usesNativeGlass ? 0 : 0.5
            translatesAutoresizingMaskIntoConstraints = false

            let h: CGFloat = compact ? 28 : 34
            heightAnchor.constraint(equalToConstant: h).isActive = true

            iconView.image = NSImage(systemSymbolName: item.systemImage, accessibilityDescription: item.title)?
                .withSymbolConfiguration(.init(pointSize: compact ? 11 : 12.5, weight: .semibold))
            iconView.translatesAutoresizingMaskIntoConstraints = false

            titleLabel.stringValue = item.title
            titleLabel.font = .systemFont(ofSize: compact ? 11.5 : 12.5, weight: .semibold)
            titleLabel.lineBreakMode = .byClipping

            badgeBg.wantsLayer = true
            badgeBg.layer?.cornerRadius = compact ? 7 : 8
            badgeLabel.font = .monospacedDigitSystemFont(ofSize: compact ? 9.5 : 10.5, weight: .bold)
            badgeLabel.stringValue = item.badge ?? ""
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeBg.addSubview(badgeLabel)
            NSLayoutConstraint.activate([
                badgeLabel.leadingAnchor.constraint(equalTo: badgeBg.leadingAnchor, constant: 5),
                badgeLabel.trailingAnchor.constraint(equalTo: badgeBg.trailingAnchor, constant: -5),
                badgeLabel.topAnchor.constraint(equalTo: badgeBg.topAnchor, constant: 1.5),
                badgeLabel.bottomAnchor.constraint(equalTo: badgeBg.bottomAnchor, constant: -1.5),
            ])
            badgeBg.isHidden = (item.badge ?? "").isEmpty

            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = compact ? 4 : 5
            row.setViews([iconView, titleLabel, badgeBg], in: .leading)
            row.translatesAutoresizingMaskIntoConstraints = false

            clickBtn.title = ""
            clickBtn.isBordered = false
            clickBtn.isTransparent = true
            clickBtn.target = self
            clickBtn.action = #selector(pressed)
            clickBtn.toolTip = item.title
            clickBtn.translatesAutoresizingMaskIntoConstraints = false

            let contentTarget: NSView
            if #available(macOS 26.0, *), usesNativeGlass {
                glassContent.wantsLayer = true
                glassContent.layer?.cornerRadius = radius
                glassContent.layer?.cornerCurve = .continuous
                glassContent.layer?.masksToBounds = true
                let gv = NSGlassEffectView()
                gv.style = .regular
                gv.cornerRadius = radius
                gv.contentView = glassContent
                gv.translatesAutoresizingMaskIntoConstraints = false
                addSubview(gv)
                NSLayoutConstraint.activate([
                    gv.leadingAnchor.constraint(equalTo: leadingAnchor),
                    gv.trailingAnchor.constraint(equalTo: trailingAnchor),
                    gv.topAnchor.constraint(equalTo: topAnchor),
                    gv.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
                glassView = gv
                contentTarget = glassContent
            } else {
                contentTarget = self
            }

            contentTarget.addSubview(row)
            contentTarget.addSubview(clickBtn)

            let wc = widthAnchor.constraint(equalToConstant: preferredWidth)
            wc.priority = NSLayoutConstraint.Priority(999)
            wc.isActive = true
            widthConstraint = wc

            NSLayoutConstraint.activate([
                row.centerXAnchor.constraint(equalTo: contentTarget.centerXAnchor),
                row.centerYAnchor.constraint(equalTo: contentTarget.centerYAnchor),
                clickBtn.leadingAnchor.constraint(equalTo: contentTarget.leadingAnchor),
                clickBtn.trailingAnchor.constraint(equalTo: contentTarget.trailingAnchor),
                clickBtn.topAnchor.constraint(equalTo: contentTarget.topAnchor),
                clickBtn.bottomAnchor.constraint(equalTo: contentTarget.bottomAnchor),
            ])
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        var showsText: Bool { selected || item.showsTitleWhenUnselected }

        var preferredWidth: CGFloat {
            let hPad: CGFloat = compact ? 10 : 12
            let iconW: CGFloat = compact ? 14 : 16
            if !showsText {
                return compact ? 32 : 38
            }
            let titleW = ceil(titleLabel.intrinsicContentSize.width)
            let hasBadge = !(item.badge ?? "").isEmpty
            let badgeW: CGFloat = hasBadge ? ceil(badgeLabel.intrinsicContentSize.width) + 10 + (compact ? 4 : 5) : 0
            return hPad * 2 + iconW + (compact ? 4 : 5) + titleW + badgeW
        }

        func setSelected(_ isSelected: Bool, animated: Bool) {
            let wasShowing = !titleLabel.isHidden
            selected = isSelected
            titleLabel.isHidden = !showsText
            badgeBg.isHidden = (item.badge ?? "").isEmpty || !showsText
            widthConstraint?.constant = preferredWidth
            if animated, showsText && !wasShowing {
                titleLabel.alphaValue = 0
                badgeBg.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    self.titleLabel.animator().alphaValue = 1
                    self.badgeBg.animator().alphaValue = 1
                }
            } else {
                titleLabel.alphaValue = showsText ? 1 : 0
                badgeBg.alphaValue = showsText ? 1 : 0
            }
            updateAppearance()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with _: NSEvent) { hovered = true; updateAppearance() }
        override func mouseExited(with _: NSEvent) { hovered = false; updateAppearance() }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateAppearance()
        }

        @objc private func pressed() {
            onTap(item.id)
        }

        private func updateAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let accent = (item.tint == nil || item.tint == RXNativeColor.accent)
                    ? RXNativeColor.accentSolid
                    : (item.tint ?? RXNativeColor.accentSolid)
                if #available(macOS 26.0, *), let gv = glassView as? NSGlassEffectView, usesNativeGlass {
                    layer?.backgroundColor = nil
                    layer?.borderColor = nil
                    layer?.borderWidth = 0
                    if selected {
                        // Mirror the solid brand accent inside contentView so white
                        // text stays crisp and matches RXNativeButton(.primary) even
                        // when NSGlassEffectView desaturates (inactive/Light/offscreen).
                        gv.tintColor = accent
                        glassContent.layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.88 : 0.92).cgColor
                        glassContent.layer?.borderColor = NSColor.white.withAlphaComponent(isDark ? 0.24 : 0.30).cgColor
                        glassContent.layer?.borderWidth = 0.5
                        iconView.contentTintColor = .white
                        titleLabel.textColor = .white
                        badgeBg.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
                        badgeLabel.textColor = .white
                    } else {
                        gv.tintColor = hovered
                            ? (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.06))
                            : nil
                        glassContent.layer?.backgroundColor = (hovered
                            ? (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.04))
                            : NSColor.clear).cgColor
                        glassContent.layer?.borderColor = (isDark
                            ? NSColor.white.withAlphaComponent(0.12)
                            : NSColor.black.withAlphaComponent(0.08)).cgColor
                        glassContent.layer?.borderWidth = 0.5
                        iconView.contentTintColor = item.tint ?? (hovered ? RXNativeColor.ink : RXNativeColor.inkSecondary)
                        titleLabel.textColor = hovered ? RXNativeColor.ink : RXNativeColor.inkSecondary
                        badgeBg.layer?.backgroundColor = RXNativeColor.ink.withAlphaComponent(0.08).cgColor
                        badgeLabel.textColor = RXNativeColor.inkSecondary
                    }
                    return
                }
                if selected {
                    layer?.backgroundColor = accent.cgColor
                    layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
                    iconView.contentTintColor = .white
                    titleLabel.textColor = .white
                    badgeBg.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
                    badgeLabel.textColor = .white
                } else {
                    layer?.backgroundColor = (hovered ? RXNativeColor.rowHover : RXNativeColor.surfaceSunken).cgColor
                    layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.06)).cgColor
                    iconView.contentTintColor = item.tint ?? RXNativeColor.inkSecondary
                    titleLabel.textColor = RXNativeColor.inkSecondary
                    badgeBg.layer?.backgroundColor = RXNativeColor.ink.withAlphaComponent(0.07).cgColor
                    badgeLabel.textColor = RXNativeColor.inkSecondary
                }
            }
        }
    }

    // MARK: - Unified macOS Capsule Button (Pure AppKit)

    @available(macOS 26.0, *)
    private final class RXPassThroughGlassView: NSGlassEffectView {
        override func hitTest(_: NSPoint) -> NSView? { nil }
    }

    public enum RXNativeButtonStyle: Sendable {
        case primary
        case secondary
        case tonal
        case destructive
        case ghost
    }

    /// Unified capsule button matching `PageScaffold`'s toolbar CTA across all
    /// macOS AppKit pages. Bypasses AppKit's `bezelColor` title-contrast bug on
    /// macOS 26/27 so primary titles and SF Symbols stay crisp white in both
    /// Light and Dark appearances.
    @MainActor
    open class RXNativeButton: NSButton {
        public var rxStyle: RXNativeButtonStyle {
            didSet {
                guard rxStyle != oldValue else { return }
                syncStyledTitle()
                updateVisualState(animated: false)
            }
        }

        public var isCapsule: Bool = true {
            didSet { needsLayout = true }
        }

        public var customCornerRadius: CGFloat? {
            didSet { needsLayout = true }
        }

        public var horizontalPaddingOverride: CGFloat? {
            didSet { invalidateIntrinsicContentSize() }
        }

        public var customHeight: CGFloat? {
            didSet { invalidateIntrinsicContentSize() }
        }

        public var customTint: NSColor? {
            didSet {
                syncStyledTitle()
                updateVisualState(animated: false)
            }
        }

        private var isUpdatingTitle = false
        private var isHovered = false
        private var isPressed = false
        private var trackingArea: NSTrackingArea?
        private var glassView: NSView?
        private let glassContent = NSView()
        private let glassStack = NSStackView()
        private let glassIconView = NSImageView()
        private let glassTitleLabel = NSTextField(labelWithString: "")

        private var usesNativeGlass: Bool {
            guard rxStyle != .ghost else { return false }
            if #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                return glassView != nil
            }
            return false
        }

        override public var title: String {
            didSet {
                guard !isUpdatingTitle else { return }
                syncStyledTitle()
                invalidateIntrinsicContentSize()
            }
        }

        override public var isEnabled: Bool {
            didSet {
                guard isEnabled != oldValue else { return }
                syncStyledTitle()
                updateVisualState(animated: false)
            }
        }

        override public var controlSize: NSControl.ControlSize {
            didSet {
                guard controlSize != oldValue else { return }
                syncStyledTitle()
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
        }

        override public var font: NSFont? {
            didSet {
                guard !isUpdatingTitle else { return }
                syncStyledTitle()
                invalidateIntrinsicContentSize()
            }
        }

        override public var image: NSImage? {
            didSet {
                guard !isUpdatingTitle else { return }
                syncStyledTitle()
                invalidateIntrinsicContentSize()
            }
        }

        public init(
            title: String = "",
            style: RXNativeButtonStyle = .secondary,
            size: NSControl.ControlSize = .regular,
            systemImage: String? = nil,
            target: AnyObject? = nil,
            action: Selector? = nil
        ) {
            rxStyle = style
            super.init(frame: .zero)
            self.target = target
            self.action = action
            isBordered = false
            focusRingType = .none
            wantsLayer = true
            layer?.cornerCurve = .continuous
            controlSize = size
            setContentHuggingPriority(.required, for: .horizontal)
            setContentHuggingPriority(.required, for: .vertical)
            setContentCompressionResistancePriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .vertical)
            if let systemImage, let img = NSImage(systemSymbolName: systemImage, accessibilityDescription: title.isEmpty ? nil : title) {
                let ptSize: CGFloat = switch size {
                case .large: 12.5
                case .small: 10.5
                case .mini: 9.5
                default: 11.5
                }
                let sym = img.withSymbolConfiguration(.init(pointSize: ptSize, weight: .semibold)) ?? img
                sym.isTemplate = true
                image = sym
                imagePosition = title.isEmpty ? .imageOnly : .imageLeading
                imageHugsTitle = true
            }
            installGlassOverlayIfAvailable()
            isUpdatingTitle = true
            self.title = title
            isUpdatingTitle = false
            syncStyledTitle()
            updateVisualState(animated: false)
        }

        private func installGlassOverlayIfAvailable() {
            guard #available(macOS 26.0, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
            glassIconView.imageScaling = .scaleProportionallyDown
            glassIconView.setContentHuggingPriority(.required, for: .horizontal)
            glassIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

            glassTitleLabel.lineBreakMode = .byClipping
            glassTitleLabel.alignment = .center
            glassTitleLabel.setContentHuggingPriority(.required, for: .horizontal)
            glassTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            glassStack.orientation = .horizontal
            glassStack.alignment = .centerY
            glassStack.spacing = 4
            glassStack.setViews([glassIconView, glassTitleLabel], in: .leading)
            glassStack.translatesAutoresizingMaskIntoConstraints = false

            glassContent.wantsLayer = true
            glassContent.layer?.cornerCurve = .continuous
            glassContent.layer?.masksToBounds = true
            glassContent.addSubview(glassStack)
            NSLayoutConstraint.activate([
                glassStack.centerXAnchor.constraint(equalTo: glassContent.centerXAnchor),
                glassStack.centerYAnchor.constraint(equalTo: glassContent.centerYAnchor),
            ])

            let gv = RXPassThroughGlassView()
            gv.style = .regular
            gv.contentView = glassContent
            gv.translatesAutoresizingMaskIntoConstraints = false
            gv.isHidden = (rxStyle == .ghost)
            addSubview(gv)
            NSLayoutConstraint.activate([
                gv.leadingAnchor.constraint(equalTo: leadingAnchor),
                gv.trailingAnchor.constraint(equalTo: trailingAnchor),
                gv.topAnchor.constraint(equalTo: topAnchor),
                gv.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            glassView = gv
        }

        override open func draw(_ dirtyRect: NSRect) {
            if usesNativeGlass { return }
            super.draw(dirtyRect)
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private var targetHeight: CGFloat {
            if let customHeight { return customHeight }
            return switch controlSize {
            case .large: 32
            case .small: 24
            case .mini: 20
            default: 28
            }
        }

        private var horizontalPadding: CGFloat {
            if let horizontalPaddingOverride { return horizontalPaddingOverride }
            if title.isEmpty { return 6 }
            return switch controlSize {
            case .large: 16
            case .small: 11
            case .mini: 8
            default: 14
            }
        }

        private var resolvedFont: NSFont {
            switch controlSize {
            case .large: .systemFont(ofSize: 13, weight: .semibold)
            case .small: .systemFont(ofSize: 11.5, weight: .semibold)
            case .mini: .systemFont(ofSize: 10.5, weight: .medium)
            default: .systemFont(ofSize: 12.5, weight: .semibold)
            }
        }

        override public var intrinsicContentSize: NSSize {
            let base = super.intrinsicContentSize
            let h = targetHeight
            if title.isEmpty {
                return NSSize(width: max(h, ceil(base.width) + horizontalPadding), height: h)
            }
            return NSSize(width: max(h, ceil(base.width) + horizontalPadding * 2), height: h)
        }

        override public var alignmentRectInsets: NSEdgeInsets {
            NSEdgeInsetsZero
        }

        override open func layout() {
            super.layout()
            let r: CGFloat
            if let customCornerRadius {
                r = customCornerRadius
            } else if isCapsule {
                r = bounds.height * 0.5
            } else {
                r = controlSize == .small ? 7 : 9
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.cornerRadius = r
            if #available(macOS 26.0, *), let gv = glassView as? NSGlassEffectView {
                gv.cornerRadius = r
                glassContent.layer?.cornerRadius = r
            }
            CATransaction.commit()
        }

        override open func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            syncStyledTitle()
            updateVisualState(animated: false)
        }

        override open func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override open func mouseEntered(with _: NSEvent) {
            isHovered = true
            updateVisualState(animated: true)
        }

        override open func mouseExited(with _: NSEvent) {
            isHovered = false
            isPressed = false
            updateVisualState(animated: true)
        }

        override open func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            isPressed = true
            updateVisualState(animated: true)
            super.mouseDown(with: event)
            isPressed = false
            updateVisualState(animated: true)
        }

        private func foregroundColor(isDark: Bool) -> NSColor {
            let base: NSColor = switch rxStyle {
            case .primary:
                .white
            case .secondary:
                customTint ?? RXNativeColor.ink
            case .tonal:
                customTint ?? RXNativeColor.accent
            case .destructive:
                customTint ?? RXNativeColor.danger
            case .ghost:
                customTint ?? ((isHovered || isPressed) ? RXNativeColor.ink : RXNativeColor.inkSecondary)
            }
            if isEnabled { return base }
            return rxStyle == .primary ? base.withAlphaComponent(0.72) : base.withAlphaComponent(isDark ? 0.38 : 0.42)
        }

        private func syncStyledTitle() {
            guard !isUpdatingTitle else { return }
            isUpdatingTitle = true
            defer { isUpdatingTitle = false }
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fg = foregroundColor(isDark: isDark)
            let targetFont = resolvedFont
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byClipping
            contentTintColor = fg
            if title.isEmpty {
                attributedTitle = NSAttributedString(string: "")
            } else {
                attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .foregroundColor: fg,
                        .font: targetFont,
                        .paragraphStyle: style,
                    ]
                )
            }
            // Mirror title and icon into the glass view's contentView so z-order stays crisp on macOS 26+.
            glassTitleLabel.stringValue = title
            glassTitleLabel.font = targetFont
            glassTitleLabel.textColor = fg
            glassTitleLabel.isHidden = title.isEmpty
            glassIconView.image = image
            glassIconView.contentTintColor = fg
            glassIconView.isHidden = (image == nil)
            needsDisplay = true
        }

        private func updateVisualState(animated: Bool) {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let fg = foregroundColor(isDark: isDark)
                contentTintColor = fg
                glassTitleLabel.textColor = fg
                glassIconView.contentTintColor = fg

                if #available(macOS 26.0, *), let gv = glassView as? NSGlassEffectView, usesNativeGlass {
                    gv.isHidden = false
                    layer?.backgroundColor = nil
                    layer?.borderColor = nil
                    layer?.borderWidth = 0
                    layer?.shadowOpacity = 0

                    let tint: NSColor? = switch rxStyle {
                    case .primary: {
                        let accent = customTint ?? RXNativeColor.accentSolid
                        if !isEnabled { return accent.withAlphaComponent(0.42) }
                        if isPressed { return accent.blended(withFraction: 0.16, of: .black) ?? accent }
                        if isHovered { return accent.blended(withFraction: 0.12, of: .white) ?? accent }
                        return accent
                    }()
                    case .secondary: {
                        if let customTint {
                            let a: CGFloat = !isEnabled ? 0.08 : (isPressed ? 0.24 : (isHovered ? 0.18 : 0.12))
                            return customTint.withAlphaComponent(a)
                        }
                        if !isEnabled { return nil }
                        if isPressed { return isDark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.08) }
                        if isHovered { return isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.04) }
                        return nil
                    }()
                    case .tonal: {
                        let base = customTint ?? RXNativeColor.accent
                        let a: CGFloat = !isEnabled ? 0.08 : (isPressed ? 0.34 : (isHovered ? 0.26 : (isDark ? 0.26 : 0.16)))
                        return base.withAlphaComponent(a)
                    }()
                    case .destructive: {
                        let base = customTint ?? RXNativeColor.danger
                        let a: CGFloat = !isEnabled ? 0.08 : (isPressed ? 0.36 : (isHovered ? 0.28 : (isDark ? 0.28 : 0.18)))
                        return base.withAlphaComponent(a)
                    }()
                    case .ghost:
                        nil
                    }
                    gv.tintColor = tint
                    // Keep primary/tonal/destructive fills legible even when macOS 26
                    // desaturates NSGlassEffectView (inactive windows, Light Mode,
                    // or offscreen captures), while retaining native glass refraction.
                    switch rxStyle {
                    case .primary:
                        let accent = customTint ?? RXNativeColor.accentSolid
                        let fill = !isEnabled
                            ? accent.withAlphaComponent(0.45)
                            : (isPressed
                                ? (accent.blended(withFraction: 0.16, of: .black) ?? accent)
                                : (isHovered ? (accent.blended(withFraction: 0.10, of: .white) ?? accent) : accent))
                        glassContent.layer?.backgroundColor = fill.withAlphaComponent(isEnabled ? (isDark ? 0.80 : 0.90) : 0.48).cgColor
                        glassContent.layer?.borderColor = NSColor.white.withAlphaComponent(isDark ? 0.24 : 0.30).cgColor
                        glassContent.layer?.borderWidth = 0.5
                    case .secondary:
                        let fill: NSColor = if let customTint {
                            customTint.withAlphaComponent(!isEnabled ? 0.06 : (isPressed ? 0.20 : (isHovered ? 0.14 : 0.09)))
                        } else {
                            isPressed
                                ? (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08))
                                : (isHovered
                                    ? (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.04))
                                    : (isDark ? NSColor.white.withAlphaComponent(0.05) : NSColor.white.withAlphaComponent(0.65)))
                        }
                        glassContent.layer?.backgroundColor = fill.cgColor
                        glassContent.layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).cgColor
                        glassContent.layer?.borderWidth = 0.5
                    case .tonal:
                        let base = customTint ?? RXNativeColor.accent
                        glassContent.layer?.backgroundColor = base.withAlphaComponent(isDark ? 0.24 : 0.15).cgColor
                        glassContent.layer?.borderColor = base.withAlphaComponent(isDark ? 0.32 : 0.22).cgColor
                        glassContent.layer?.borderWidth = 0.5
                    case .destructive:
                        let base = customTint ?? RXNativeColor.danger
                        glassContent.layer?.backgroundColor = base.withAlphaComponent(isDark ? 0.24 : 0.15).cgColor
                        glassContent.layer?.borderColor = base.withAlphaComponent(isDark ? 0.32 : 0.24).cgColor
                        glassContent.layer?.borderWidth = 0.5
                    case .ghost:
                        glassContent.layer?.backgroundColor = nil
                        glassContent.layer?.borderWidth = 0
                    }
                    gv.alphaValue = isEnabled ? 1.0 : 0.65
                    return
                }
                glassView?.isHidden = true

                let bg: NSColor
                let border: NSColor
                let borderW: CGFloat
                let shadowOpacity: Float

                switch rxStyle {
                case .primary:
                    let accent = customTint ?? RXNativeColor.accentSolid
                    if !isEnabled {
                        bg = accent.withAlphaComponent(0.38)
                        border = .clear
                        borderW = 0
                        shadowOpacity = 0
                    } else if isPressed {
                        bg = accent.blended(withFraction: 0.16, of: .black) ?? accent
                        border = NSColor.white.withAlphaComponent(0.16)
                        borderW = 0.5
                        shadowOpacity = isDark ? 0.12 : 0.08
                    } else if isHovered {
                        bg = accent.blended(withFraction: 0.12, of: .white) ?? accent
                        border = NSColor.white.withAlphaComponent(0.24)
                        borderW = 0.5
                        shadowOpacity = isDark ? 0.28 : 0.22
                    } else {
                        bg = accent
                        border = NSColor.white.withAlphaComponent(0.18)
                        borderW = 0.5
                        shadowOpacity = isDark ? 0.20 : 0.16
                    }
                case .secondary:
                    if !isEnabled {
                        bg = isDark ? NSColor.white.withAlphaComponent(0.04) : NSColor.black.withAlphaComponent(0.03)
                        border = RXNativeColor.hairline.withAlphaComponent(0.6)
                        borderW = 0.75
                        shadowOpacity = 0
                    } else if isPressed {
                        bg = isDark ? NSColor.white.withAlphaComponent(0.14) : RXNativeColor.surfaceSunken
                        border = RXNativeColor.controlBorder.withAlphaComponent(0.45)
                        borderW = 0.75
                        shadowOpacity = 0
                    } else if isHovered {
                        bg = isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.white
                        border = RXNativeColor.controlBorder.withAlphaComponent(0.40)
                        borderW = 0.75
                        shadowOpacity = isDark ? 0 : 0.08
                    } else {
                        bg = isDark ? NSColor.white.withAlphaComponent(0.07) : NSColor.white.withAlphaComponent(0.92)
                        border = isDark ? NSColor.white.withAlphaComponent(0.14) : RXNativeColor.hairline
                        borderW = 0.75
                        shadowOpacity = isDark ? 0 : 0.05
                    }
                case .tonal:
                    let tint = customTint ?? RXNativeColor.accent
                    let alpha: CGFloat = !isEnabled ? 0.06 : (isPressed ? 0.26 : (isHovered ? 0.20 : (isDark ? 0.20 : 0.12)))
                    bg = tint.withAlphaComponent(alpha)
                    border = tint.withAlphaComponent(isHovered && isEnabled ? 0.30 : (isDark ? 0.18 : 0.12))
                    borderW = 0.5
                    shadowOpacity = 0
                case .destructive:
                    let tint = customTint ?? RXNativeColor.danger
                    let alpha: CGFloat = !isEnabled ? 0.05 : (isPressed ? 0.24 : (isHovered ? 0.18 : (isDark ? 0.18 : 0.10)))
                    bg = tint.withAlphaComponent(alpha)
                    border = tint.withAlphaComponent(isHovered && isEnabled ? 0.32 : (isDark ? 0.18 : 0.12))
                    borderW = 0.5
                    shadowOpacity = 0
                case .ghost:
                    if isEnabled && isPressed {
                        bg = RXNativeColor.ink.withAlphaComponent(isDark ? 0.16 : 0.10)
                    } else if isEnabled && isHovered {
                        bg = RXNativeColor.ink.withAlphaComponent(isDark ? 0.10 : 0.06)
                    } else {
                        bg = .clear
                    }
                    border = .clear
                    borderW = 0
                    shadowOpacity = 0
                }

                let apply = {
                    self.layer?.backgroundColor = bg.cgColor
                    self.layer?.borderColor = border.cgColor
                    self.layer?.borderWidth = borderW
                    self.layer?.shadowColor = NSColor.black.cgColor
                    self.layer?.shadowOpacity = shadowOpacity
                    self.layer?.shadowRadius = shadowOpacity > 0 ? 4 : 0
                    self.layer?.shadowOffset = CGSize(width: 0, height: -1)
                    if self.rxStyle == .ghost {
                        self.syncStyledTitle()
                    }
                }
                if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(0.14)
                    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                    apply()
                    CATransaction.commit()
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    apply()
                    CATransaction.commit()
                }
            }
        }
    }

    public extension NSButton {
        /// Applies Tamio's unified capsule styling to a standard `NSButton`
        /// (useful for existing outlets or dynamic cells where changing the
        /// concrete type isn't practical). Always sets explicit `attributedTitle`
        /// so primary buttons render crisp white text on macOS 26/27.
        func rxApplyPrimaryTitle(color: NSColor = .white, size: CGFloat? = nil, weight: NSFont.Weight = .semibold) {
            let pt = size ?? (controlSize == .large ? 13 : (controlSize == .small ? 11.5 : 12.5))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byClipping
            contentTintColor = color
            attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .foregroundColor: color,
                    .font: NSFont.systemFont(ofSize: pt, weight: weight),
                    .paragraphStyle: style,
                ]
            )
        }
    }
#elseif canImport(UIKit)
    /// Bordered card container matching `.rxCard()` on iOS / iPadOS.
    @MainActor
    open class RXNativeCardView: UIView {
        public var cornerRadius: CGFloat = 18 {
            didSet { layer.cornerRadius = cornerRadius }
        }

        override public init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerRadius = cornerRadius
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.75
            updateColors()
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RXNativeCardView, _) in
                view.updateColors()
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        public func updateColors() {
            backgroundColor = RXNativeColor.surface
            layer.borderColor = RXNativeColor.hairline.cgColor
        }
    }

    @MainActor
    public final class RXNativeHairlineView: UIView {
        override public init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = RXNativeColor.hairline
        }

        override public var intrinsicContentSize: CGSize {
            CGSize(width: UIView.noIntrinsicMetric, height: 1)
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    @MainActor
    public extension UIScrollView {
        /// Restores iOS 26's soft progressive blur along the top scroll edge
        /// under navigation bars, overriding iOS 27's default hard/uniform edge.
        func applySoftTopEdgeEffect() {
            if #available(iOS 26.0, *) {
                topEdgeEffect.style = .soft
            }
        }
    }

    public extension UIButton.Configuration {
        /// Primary or tinted action button backed by iOS 26 `.prominentGlass()`
        /// (which honors translucent `baseBackgroundColor` tints), falling
        /// back to `.filled()` on iOS 17–25.
        static func rxProminentGlass() -> UIButton.Configuration {
            if #available(iOS 26.0, *) { return .prominentGlass() }
            return .filled()
        }

        /// Neutral secondary glass button backed by iOS 26 `.glass()`, falling
        /// back to `.tinted()` on iOS 17–25.
        static func rxGlass() -> UIButton.Configuration {
            if #available(iOS 26.0, *) { return .glass() }
            return .tinted()
        }
    }

    // MARK: - iOS 26 Liquid Glass & Ambient Backdrop (Pure UIKit)

    public enum RXGlassStyle: Sendable {
        case regular
        case clear
    }

    /// Reusable Liquid Glass surface backed by `UIGlassEffect` on iOS 26+ with
    /// automatic fallback when Reduce Transparency is enabled or on iOS 17-25.
    @MainActor
    open class RXGlassSurfaceView: UIView {
        public let contentView = UIView()
        public var cornerRadius: CGFloat {
            didSet { applyCornerRadius() }
        }

        public var isCapsule: Bool = false {
            didSet { setNeedsLayout() }
        }

        private let style: RXGlassStyle
        private let isInteractive: Bool
        private var tint: UIColor?
        private var effectView: UIVisualEffectView?
        private let rimLayer = CAGradientLayer()
        private let glintLayer = CAGradientLayer()
        private let fallbackBg = UIView()
        private var usesNativeGlass = false

        public init(
            style: RXGlassStyle = .regular,
            cornerRadius: CGFloat = 20,
            tint: UIColor? = nil,
            interactive: Bool = false
        ) {
            self.style = style
            self.cornerRadius = cornerRadius
            self.tint = tint
            self.isInteractive = interactive
            super.init(frame: .zero)

            backgroundColor = .clear
            clipsToBounds = false

            fallbackBg.translatesAutoresizingMaskIntoConstraints = false
            fallbackBg.isUserInteractionEnabled = false
            fallbackBg.layer.cornerCurve = .continuous
            fallbackBg.layer.borderWidth = 0.6
            addSubview(fallbackBg)
            NSLayoutConstraint.activate([
                fallbackBg.leadingAnchor.constraint(equalTo: leadingAnchor),
                fallbackBg.trailingAnchor.constraint(equalTo: trailingAnchor),
                fallbackBg.topAnchor.constraint(equalTo: topAnchor),
                fallbackBg.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])

            if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
                usesNativeGlass = true
                fallbackBg.isHidden = true
                let glass = UIGlassEffect(style: style == .clear ? .clear : .regular)
                glass.isInteractive = isInteractive
                glass.tintColor = tint
                let ev = UIVisualEffectView(effect: glass)
                ev.translatesAutoresizingMaskIntoConstraints = false
                ev.clipsToBounds = true
                ev.layer.cornerCurve = .continuous
                addSubview(ev)
                NSLayoutConstraint.activate([
                    ev.leadingAnchor.constraint(equalTo: leadingAnchor),
                    ev.trailingAnchor.constraint(equalTo: trailingAnchor),
                    ev.topAnchor.constraint(equalTo: topAnchor),
                    ev.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
                effectView = ev
                ev.contentView.addSubview(contentView)
                contentView.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    contentView.leadingAnchor.constraint(equalTo: ev.contentView.leadingAnchor),
                    contentView.trailingAnchor.constraint(equalTo: ev.contentView.trailingAnchor),
                    contentView.topAnchor.constraint(equalTo: ev.contentView.topAnchor),
                    contentView.bottomAnchor.constraint(equalTo: ev.contentView.bottomAnchor),
                ])
            } else {
                addSubview(contentView)
                contentView.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
                    contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
                    contentView.topAnchor.constraint(equalTo: topAnchor),
                    contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }

            // Specular inner top rim + reusable diagonal glint sweep layer.
            rimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
            rimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
            contentView.layer.insertSublayer(rimLayer, at: 0)

            glintLayer.colors = [
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.white.withAlphaComponent(0.18).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
            ]
            glintLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
            glintLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
            glintLayer.opacity = 0
            contentView.layer.insertSublayer(glintLayer, at: 1)
            contentView.clipsToBounds = true
            contentView.layer.cornerCurve = .continuous

            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RXGlassSurfaceView, _) in
                view.updateAppearance()
            }
            applyCornerRadius()
            updateAppearance()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override open func layoutSubviews() {
            super.layoutSubviews()
            applyCornerRadius()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rimLayer.frame = contentView.bounds
            CATransaction.commit()
        }

        private func applyCornerRadius() {
            let r = isCapsule ? bounds.height * 0.5 : cornerRadius
            effectView?.layer.cornerRadius = r
            fallbackBg.layer.cornerRadius = r
            contentView.layer.cornerRadius = r
        }

        public func setGlassTint(_ newTint: UIColor?) {
            tint = newTint
            if #available(iOS 26.0, *), let ev = effectView, usesNativeGlass {
                let glass = UIGlassEffect(style: style == .clear ? .clear : .regular)
                glass.isInteractive = isInteractive
                glass.tintColor = newTint
                ev.effect = glass
            }
            updateAppearance()
        }

        public func updateAppearance() {
            let isDark = traitCollection.userInterfaceStyle == .dark
            let resolvedTint = tint?.resolvedColor(with: traitCollection)
            if !usesNativeGlass {
                fallbackBg.backgroundColor = (resolvedTint?.withAlphaComponent(isDark ? 0.14 : 0.08))
                    ?? RXNativeColor.surface.withAlphaComponent(isDark ? 0.86 : 0.92)
                fallbackBg.layer.borderColor = (resolvedTint?.withAlphaComponent(isDark ? 0.30 : 0.20)
                    ?? RXNativeColor.hairline).cgColor
            }
            let topHighlight = UIColor.white.withAlphaComponent(isDark ? 0.10 : 0.40).cgColor
            rimLayer.colors = [topHighlight, UIColor.clear.cgColor]
            rimLayer.locations = [0.0, 0.35]
        }

        /// One-shot subtle diagonal specular glint across the glass surface.
        public func playGlintSweep(duration: CFTimeInterval = 0.75) {
            guard !UIAccessibility.isReduceMotionEnabled, contentView.bounds.width > 20 else { return }
            glintLayer.removeAllAnimations()
            let w = contentView.bounds.width
            let h = contentView.bounds.height
            let band = max(60, w * 0.42)
            glintLayer.frame = CGRect(x: -band, y: 0, width: band, height: h)
            glintLayer.opacity = 1
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = -band * 0.6
            move.toValue = w + band * 0.6
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.9, 0.0]
            fade.keyTimes = [0.0, 0.45, 1.0]
            let grp = CAAnimationGroup()
            grp.animations = [move, fade]
            grp.duration = duration
            grp.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glintLayer.add(grp, forKey: "glint")
            glintLayer.opacity = 0
        }
    }

    /// Merges adjacent child `RXGlassSurfaceView` / `UIGlassEffect` controls
    /// into a single GPU glass pass on iOS 26+.
    @MainActor
    public final class RXGlassContainerView: UIView {
        public let contentView: UIView

        public init(spacing: CGFloat = 8) {
            if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
                let container = UIGlassContainerEffect()
                container.spacing = spacing
                let ev = UIVisualEffectView(effect: container)
                ev.translatesAutoresizingMaskIntoConstraints = false
                contentView = ev.contentView
                super.init(frame: .zero)
                addSubview(ev)
                NSLayoutConstraint.activate([
                    ev.leadingAnchor.constraint(equalTo: leadingAnchor),
                    ev.trailingAnchor.constraint(equalTo: trailingAnchor),
                    ev.topAnchor.constraint(equalTo: topAnchor),
                    ev.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            } else {
                let plain = UIView()
                plain.translatesAutoresizingMaskIntoConstraints = false
                contentView = plain
                super.init(frame: .zero)
                addSubview(plain)
                NSLayoutConstraint.activate([
                    plain.leadingAnchor.constraint(equalTo: leadingAnchor),
                    plain.trailingAnchor.constraint(equalTo: trailingAnchor),
                    plain.topAnchor.constraint(equalTo: topAnchor),
                    plain.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    /// Drifting radial aurora orbs behind Liquid Glass pages so glass surfaces
    /// refract real chromatic depth in both light and dark modes.
    @MainActor
    public final class RXAmbientMeshView: UIView {
        private let orb1 = CAGradientLayer()
        private let orb2 = CAGradientLayer()
        private let orb3 = CAGradientLayer()
        private var animActive = false

        override public init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            for orb in [orb1, orb2, orb3] {
                orb.type = .radial
                orb.startPoint = CGPoint(x: 0.5, y: 0.5)
                orb.endPoint = CGPoint(x: 1.0, y: 1.0)
                layer.addSublayer(orb)
            }
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RXAmbientMeshView, _) in
                view.updatePalette()
            }
            updatePalette()
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override public func layoutSubviews() {
            super.layoutSubviews()
            let w = max(1, bounds.width)
            let h = max(1, bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            orb1.frame = CGRect(x: -w * 0.25, y: -h * 0.10, width: w * 0.95, height: w * 0.95)
            orb2.frame = CGRect(x: w * 0.30, y: h * 0.12, width: w * 0.90, height: w * 0.90)
            orb3.frame = CGRect(x: -w * 0.15, y: h * 0.45, width: w * 1.05, height: w * 1.05)
            CATransaction.commit()
        }

        public func updatePalette(accent: UIColor = RXNativeColor.accent) {
            let isDark = traitCollection.userInterfaceStyle == .dark
            let a1: CGFloat = isDark ? 0.24 : 0.14
            let a2: CGFloat = isDark ? 0.18 : 0.10
            let a3: CGFloat = isDark ? 0.15 : 0.08
            orb1.colors = [accent.withAlphaComponent(a1).resolvedColor(with: traitCollection).cgColor, UIColor.clear.cgColor]
            orb2.colors = [RXNativeColor.series2.withAlphaComponent(a2).resolvedColor(with: traitCollection).cgColor, UIColor.clear.cgColor]
            orb3.colors = [RXNativeColor.success.withAlphaComponent(a3).resolvedColor(with: traitCollection).cgColor, UIColor.clear.cgColor]
        }

        public func setAnimating(_ active: Bool) {
            let shouldRun = active && !UIAccessibility.isReduceMotionEnabled
            guard shouldRun != animActive else { return }
            animActive = shouldRun
            for orb in [orb1, orb2, orb3] { orb.removeAllAnimations() }
            guard shouldRun else { return }

            let configs: [(CAGradientLayer, CGPoint, CFTimeInterval)] = [
                (orb1, CGPoint(x: 42, y: 28), 9.5),
                (orb2, CGPoint(x: -36, y: 46), 11.5),
                (orb3, CGPoint(x: 34, y: -42), 13.0),
            ]
            for (orb, delta, dur) in configs {
                let anim = CABasicAnimation(keyPath: "transform.translation")
                anim.fromValue = NSValue(cgSize: .zero)
                anim.toValue = NSValue(cgSize: CGSize(width: delta.x, height: delta.y))
                anim.duration = dur
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                orb.add(anim, forKey: "drift")
            }
        }
    }

    // MARK: - iPhone Native Mail-Style Category Picker (Pure UIKit)

    /// Replicates iPhone Mail's expanding rounded category pill picker:
    /// selected pill expands with vibrant category tint to reveal icon + title
    /// (+ optional badge), while unselected pills rest as crisp compact neutral
    /// rounded buttons (icon-only or icon + label when `showsTitleWhenUnselected`).
    @MainActor
    public final class RXMailCategoryPickerView: UIView {
        public var onSelect: ((String) -> Void)?
        private let compact: Bool
        private let scrollEnabled: Bool
        private let horizontalPadding: CGFloat
        private let scrollView = UIScrollView()
        private let stack = UIStackView()
        private var pills: [RXMailPickerPillUIControl] = []
        private var items: [RXMailPickerItem] = []
        private var selectedID: String?

        public init(compact: Bool = false, scrollEnabled: Bool = false, horizontalPadding: CGFloat = 0) {
            self.compact = compact
            self.scrollEnabled = scrollEnabled
            self.horizontalPadding = horizontalPadding
            super.init(frame: .zero)

            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = compact ? 6 : 8
            stack.translatesAutoresizingMaskIntoConstraints = false

            if scrollEnabled {
                scrollView.showsHorizontalScrollIndicator = false
                scrollView.alwaysBounceHorizontal = false
                scrollView.translatesAutoresizingMaskIntoConstraints = false
                addSubview(scrollView)
                scrollView.addSubview(stack)
                NSLayoutConstraint.activate([
                    scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                    scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                    scrollView.topAnchor.constraint(equalTo: topAnchor),
                    scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                    stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: horizontalPadding),
                    stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -horizontalPadding),
                    stack.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor),
                ])
            } else {
                addSubview(stack)
                let leadingEq = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding)
                leadingEq.priority = .defaultHigh
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: horizontalPadding),
                    leadingEq,
                    stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
                    stack.topAnchor.constraint(equalTo: topAnchor),
                    stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) { fatalError() }

        public var preferredSize: CGSize {
            let h: CGFloat = compact ? 34 : 40
            let spacing = stack.spacing
            let sum = pills.reduce(CGFloat(0)) { $0 + $1.preferredWidth } + CGFloat(max(0, pills.count - 1)) * spacing
            return CGSize(width: ceil(sum + horizontalPadding * 2), height: h)
        }

        override public var intrinsicContentSize: CGSize {
            scrollEnabled ? CGSize(width: UIView.noIntrinsicMetric, height: compact ? 38 : 42) : preferredSize
        }

        public func configure(items: [RXMailPickerItem], selectedID: String?, animated: Bool) {
            let itemsChanged = items != self.items
            let selChanged = selectedID != self.selectedID
            self.items = items
            self.selectedID = selectedID

            if itemsChanged {
                pills.removeAll()
                stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for item in items {
                    let pill = RXMailPickerPillUIControl(item: item, compact: compact) { [weak self] id in
                        UISelectionFeedbackGenerator().selectionChanged()
                        self?.onSelect?(id)
                    }
                    stack.addArrangedSubview(pill)
                    pills.append(pill)
                }
            }

            let allowAnim = animated && selChanged && !UIAccessibility.isReduceMotionEnabled
            let apply = {
                for pill in self.pills {
                    pill.setSelected(pill.item.id == selectedID, animated: allowAnim)
                }
                self.invalidateIntrinsicContentSize()
                self.layoutIfNeeded()
            }

            if allowAnim {
                UIView.animate(
                    withDuration: 0.42,
                    delay: 0,
                    usingSpringWithDamping: 0.74,
                    initialSpringVelocity: 0.55,
                    options: [.allowUserInteraction],
                    animations: apply
                )
            } else {
                apply()
            }

            if scrollEnabled, let active = pills.first(where: { $0.item.id == selectedID }) {
                let rect = active.convert(active.bounds, to: scrollView)
                if rect.width > 1 {
                    scrollView.scrollRectToVisible(rect.insetBy(dx: -16, dy: 0), animated: allowAnim)
                }
            }
        }
    }

    @MainActor
    private final class RXMailPickerPillUIControl: UIControl {
        let item: RXMailPickerItem
        private let compact: Bool
        private let onTap: (String) -> Void
        private let iconView = UIImageView()
        private let titleLabel = UILabel()
        private let badgeWrap = UIView()
        private let badgeLabel = UILabel()
        private var widthConstraint: NSLayoutConstraint?
        private var isActive = false

        init(item: RXMailPickerItem, compact: Bool, onTap: @escaping (String) -> Void) {
            self.item = item
            self.compact = compact
            self.onTap = onTap
            super.init(frame: .zero)

            let h: CGFloat = compact ? 32 : 36
            layer.cornerRadius = compact ? 10 : 12
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.5
            translatesAutoresizingMaskIntoConstraints = false
            heightAnchor.constraint(equalToConstant: h).isActive = true

            // Frame-based subviews avoid UIStackView isHidden animation drift
            // that left icons and titles pinned to the trailing edge on iOS.
            iconView.image = UIImage(systemName: item.systemImage)
            iconView.preferredSymbolConfiguration = .init(pointSize: compact ? 12.5 : 13.5, weight: .semibold)
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            addSubview(iconView)

            titleLabel.text = item.title
            titleLabel.font = .systemFont(ofSize: compact ? 12.5 : 13.5, weight: .semibold)
            titleLabel.lineBreakMode = .byClipping
            titleLabel.numberOfLines = 1
            titleLabel.isUserInteractionEnabled = false
            addSubview(titleLabel)

            badgeWrap.layer.cornerRadius = compact ? 7.5 : 8.5
            badgeWrap.layer.cornerCurve = .continuous
            badgeWrap.isUserInteractionEnabled = false
            badgeLabel.text = item.badge
            badgeLabel.font = .monospacedDigitSystemFont(ofSize: compact ? 10.5 : 11, weight: .bold)
            badgeLabel.backgroundColor = .clear
            badgeLabel.isUserInteractionEnabled = false
            badgeWrap.addSubview(badgeLabel)
            addSubview(badgeWrap)

            let hasBadge = !(item.badge ?? "").isEmpty
            let showText = showsText
            titleLabel.isHidden = !showText
            titleLabel.alpha = showText ? 1 : 0
            badgeWrap.isHidden = !hasBadge || !showText
            badgeWrap.alpha = (hasBadge && showText) ? 1 : 0

            let wc = widthAnchor.constraint(equalToConstant: preferredWidth)
            wc.priority = UILayoutPriority(999)
            wc.isActive = true
            widthConstraint = wc

            accessibilityLabel = item.title
            addAction(UIAction { [weak self] _ in
                UIView.animate(withDuration: 0.10, delay: 0, options: [.allowUserInteraction]) {
                    self?.transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
                }
            }, for: [.touchDown, .touchDragEnter])
            addAction(UIAction { [weak self] _ in
                UIView.animate(withDuration: 0.30, delay: 0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0.6, options: [.allowUserInteraction]) {
                    self?.transform = .identity
                }
            }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onTap(self.item.id)
            }, for: .touchUpInside)

            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (pill: RXMailPickerPillUIControl, _) in
                pill.updateAppearance()
            }
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        private var showsText: Bool { isActive || item.showsTitleWhenUnselected }
        private var spacing: CGFloat { compact ? 4.5 : 5.5 }
        private var hasBadge: Bool { !(item.badge ?? "").isEmpty }

        private var measuredIconSize: CGSize {
            let fallback = CGSize(width: compact ? 16 : 18, height: compact ? 15 : 16)
            let intrinsic = iconView.intrinsicContentSize
            let w = (intrinsic.width > 0 && intrinsic.width.isFinite) ? intrinsic.width : fallback.width
            let h = (intrinsic.height > 0 && intrinsic.height.isFinite) ? intrinsic.height : fallback.height
            return CGSize(width: w, height: h)
        }

        private var measuredTitleSize: CGSize {
            let raw = titleLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: bounds.height > 0 ? bounds.height : (compact ? 32 : 36)))
            return CGSize(width: ceil(raw.width), height: ceil(raw.height))
        }

        private var measuredBadgeSize: CGSize {
            guard hasBadge else { return .zero }
            let raw = badgeLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 24))
            return CGSize(width: ceil(raw.width) + 11, height: ceil(raw.height) + 3)
        }

        private func pixelRound(_ value: CGFloat) -> CGFloat {
            let scale = max(1, traitCollection.displayScale)
            return (value * scale).rounded() / scale
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let midY = bounds.height * 0.5
            let iconSz = measuredIconSize
            let titleSz = measuredTitleSize
            let badgeSz = measuredBadgeSize

            if !showsText {
                let iconX = pixelRound((bounds.width - iconSz.width) * 0.5)
                iconView.bounds = CGRect(origin: .zero, size: iconSz)
                iconView.center = CGPoint(x: iconX + iconSz.width * 0.5, y: midY)
                // Keep hidden label/badge pre-sized beside icon so expanding never swoops from .zero.
                let titleX = pixelRound(iconX + iconSz.width + spacing)
                titleLabel.bounds = CGRect(origin: .zero, size: titleSz)
                titleLabel.center = CGPoint(x: titleX + titleSz.width * 0.5, y: midY)
                if hasBadge {
                    let badgeX = pixelRound(titleX + titleSz.width + spacing)
                    badgeWrap.bounds = CGRect(origin: .zero, size: badgeSz)
                    badgeWrap.center = CGPoint(x: badgeX + badgeSz.width * 0.5, y: midY)
                    badgeLabel.frame = CGRect(x: 5.5, y: 1.5, width: max(0, badgeSz.width - 11), height: max(0, badgeSz.height - 3))
                }
                return
            }

            let badgeTotal = hasBadge ? (spacing + badgeSz.width) : 0
            let totalW = iconSz.width + spacing + titleSz.width + badgeTotal
            let startX = pixelRound((bounds.width - totalW) * 0.5)

            iconView.bounds = CGRect(origin: .zero, size: iconSz)
            iconView.center = CGPoint(x: startX + iconSz.width * 0.5, y: midY)

            let titleX = pixelRound(startX + iconSz.width + spacing)
            titleLabel.bounds = CGRect(origin: .zero, size: titleSz)
            titleLabel.center = CGPoint(x: titleX + titleSz.width * 0.5, y: midY)

            if hasBadge {
                let badgeX = pixelRound(titleX + titleSz.width + spacing)
                badgeWrap.bounds = CGRect(origin: .zero, size: badgeSz)
                badgeWrap.center = CGPoint(x: badgeX + badgeSz.width * 0.5, y: midY)
                badgeLabel.frame = CGRect(x: 5.5, y: 1.5, width: max(0, badgeSz.width - 11), height: max(0, badgeSz.height - 3))
            }
        }

        var preferredWidth: CGFloat {
            if !showsText {
                return compact ? 36 : 42
            }
            let hPad: CGFloat = compact ? 11 : 13
            let badgeTotal = hasBadge ? (measuredBadgeSize.width + spacing) : 0
            return ceil(hPad * 2 + measuredIconSize.width + spacing + measuredTitleSize.width + badgeTotal)
        }

        func setSelected(_ isSelected: Bool, animated: Bool) {
            let becameSelected = isSelected && !isActive
            let wasShowing = showsText
            isActive = isSelected
            accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            let showText = showsText
            titleLabel.isHidden = !showText
            badgeWrap.isHidden = !hasBadge || !showText
            widthConstraint?.constant = preferredWidth
            setNeedsLayout()
            if animated {
                if showText && !wasShowing {
                    titleLabel.alpha = 0
                    badgeWrap.alpha = 0
                    UIView.animate(withDuration: 0.24, delay: 0.05, options: [.allowUserInteraction]) {
                        self.titleLabel.alpha = 1
                        self.badgeWrap.alpha = (self.hasBadge && showText) ? 1 : 0
                    }
                } else {
                    titleLabel.alpha = showText ? 1 : 0
                    badgeWrap.alpha = (hasBadge && showText) ? 1 : 0
                }
                if becameSelected {
                    iconView.addSymbolEffect(.bounce, options: .nonRepeating)
                }
            } else {
                titleLabel.alpha = showText ? 1 : 0
                badgeWrap.alpha = (hasBadge && showText) ? 1 : 0
            }
            updateAppearance()
        }

        private func updateAppearance() {
            let isDark = traitCollection.userInterfaceStyle == .dark
            let accent = (item.tint ?? RXNativeColor.accent).resolvedColor(with: traitCollection)
            if isActive {
                backgroundColor = accent
                layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                layer.shadowColor = accent.cgColor
                layer.shadowOpacity = isDark ? 0.30 : 0.22
                layer.shadowRadius = 6
                layer.shadowOffset = CGSize(width: 0, height: 2)
                iconView.tintColor = .white
                titleLabel.textColor = .white
                badgeWrap.backgroundColor = UIColor.white.withAlphaComponent(0.24)
                badgeLabel.textColor = .white
            } else {
                backgroundColor = isDark ? UIColor(white: 0.17, alpha: 1) : .white
                layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.07)).resolvedColor(with: traitCollection).cgColor
                layer.shadowColor = UIColor.black.cgColor
                layer.shadowOpacity = isDark ? 0.0 : 0.05
                layer.shadowRadius = 3
                layer.shadowOffset = CGSize(width: 0, height: 1)
                iconView.tintColor = (item.tint ?? .secondaryLabel).resolvedColor(with: traitCollection)
                titleLabel.textColor = isDark ? UIColor.white.withAlphaComponent(0.75) : .secondaryLabel
                badgeWrap.backgroundColor = isDark ? UIColor.white.withAlphaComponent(0.10) : UIColor.black.withAlphaComponent(0.06)
                badgeLabel.textColor = .secondaryLabel
            }
        }
    }
#endif

// MARK: - Shared Numeric Update Animations (macOS & iOS)

public enum RXNumericMotion {
    /// Extracts a comparable scalar value from formatted numeric readouts
    /// (for example `"42.5%"`, `"↓ 1.2 MB/s"`, `"3.8G / 4.8G"`, `"/ 14"`).
    /// Scales byte/rate suffixes so unit rollovers keep the true direction.
    public static func extractValue(from text: String) -> Double? {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            let isSign = (c == "-" || c == "+") && i + 1 < chars.count && chars[i + 1].isNumber
            if c.isNumber || isSign {
                var token = String(c)
                i += 1
                var sawDot = false
                while i < chars.count {
                    let ch = chars[i]
                    if ch.isNumber {
                        token.append(ch)
                    } else if ch == "," && i + 1 < chars.count && chars[i + 1].isNumber {
                        // Skip grouping separators like 1,024.
                    } else if ch == "." && !sawDot && i + 1 < chars.count && chars[i + 1].isNumber {
                        sawDot = true
                        token.append(ch)
                    } else {
                        break
                    }
                    i += 1
                }
                guard let base = Double(token) else { return nil }
                var j = i
                while j < chars.count && chars[j] == " " { j += 1 }
                let multiplier = unitMultiplier(in: chars, startingAt: j)
                return base * multiplier
            }
            i += 1
        }
        return nil
    }

    private static func unitMultiplier(in chars: [Character], startingAt idx: Int) -> Double {
        guard idx < chars.count else { return 1 }
        let u = chars[idx]
        let lower = Character(u.lowercased())
        let power: Double?
        switch lower {
        case "p": power = 5
        case "t": power = 4
        case "g": power = 3
        case "m": power = 2
        case "k": power = 1
        default: return 1
        }
        guard let p = power else { return 1 }
        // Avoid matching words like "ms" or "min" as megabytes.
        let next: Character? = idx + 1 < chars.count ? chars[idx + 1] : nil
        let isByteUnit: Bool
        if next == nil {
            isByteUnit = u.isUppercase
        } else if let n = next {
            let nl = Character(n.lowercased())
            isByteUnit = (nl == "b" || nl == "i" || n == "/" || n == " ")
        } else {
            isByteUnit = false
        }
        return isByteUnit ? pow(1024, p) : 1
    }

    public static func shouldAnimateTransition(from oldText: String, to newText: String) -> Bool {
        oldText != newText && !oldText.isEmpty && !newText.isEmpty
    }

    public static func makeTransition(from oldText: String, to newText: String) -> CATransition {
        let transition = CATransition()
        transition.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        if let oldVal = extractValue(from: oldText),
           let newVal = extractValue(from: newText),
           oldVal != newVal
        {
            transition.type = .push
            transition.subtype = newVal > oldVal ? .fromBottom : .fromTop
            transition.duration = 0.26
        } else {
            transition.type = .fade
            transition.duration = 0.20
        }
        return transition
    }
}

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    @MainActor
    public extension NSTextField {
        /// Updates `stringValue` with a directional roll transition when a
        /// numeric value changes. Pass `reset: true` when rebinding a reused
        /// cell to a different entity so scrolling never triggers spurious ticks.
        func rxSetNumericText(_ text: String, animated: Bool = true, reset: Bool = false) {
            let previous = stringValue
            guard previous != text else { return }
            stringValue = text
            guard animated, !reset, window != nil, !isHidden, alphaValue > 0.01,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: text)
            else { return }
            rxApplyNumericTransition(from: previous, to: text)
        }

        func rxSetNumericAttributedText(_ attributed: NSAttributedString, animated: Bool = true, reset: Bool = false) {
            let previous = stringValue
            let next = attributed.string
            attributedStringValue = attributed
            guard animated, !reset, window != nil, !isHidden, alphaValue > 0.01,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: next)
            else { return }
            rxApplyNumericTransition(from: previous, to: next)
        }

        /// Animates a newly constructed label from an externally cached value
        /// (useful for cards rebuilt on each status tick).
        func rxAnimateNumericChange(from previous: String?, to next: String, animated: Bool = true) {
            stringValue = next
            guard let previous, animated,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: next)
            else { return }
            if window != nil {
                guard !isHidden, alphaValue > 0.01 else { return }
                rxApplyNumericTransition(from: previous, to: next)
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil, !self.isHidden, self.alphaValue > 0.01 else { return }
                    self.rxApplyNumericTransition(from: previous, to: next)
                }
            }
        }

        private func rxApplyNumericTransition(from previous: String, to next: String) {
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.add(RXNumericMotion.makeTransition(from: previous, to: next), forKey: "rx.numericTick")
        }
    }
#elseif canImport(UIKit)
    @MainActor
    public extension UILabel {
        /// Updates `text` with a directional roll transition when a numeric
        /// value changes. Pass `reset: true` when rebinding a reused cell to a
        /// different entity so scrolling never triggers spurious ticks.
        func rxSetNumericText(_ text: String, animated: Bool = true, reset: Bool = false) {
            let previous = self.text ?? ""
            guard previous != text else { return }
            self.text = text
            guard animated, !reset, window != nil, !isHidden, alpha > 0.01,
                  !UIAccessibility.isReduceMotionEnabled,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: text)
            else { return }
            layer.add(RXNumericMotion.makeTransition(from: previous, to: text), forKey: "rx.numericTick")
        }

        func rxSetNumericAttributedText(_ attributed: NSAttributedString, animated: Bool = true, reset: Bool = false) {
            let previous = text ?? ""
            let next = attributed.string
            attributedText = attributed
            guard animated, !reset, window != nil, !isHidden, alpha > 0.01,
                  !UIAccessibility.isReduceMotionEnabled,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: next)
            else { return }
            layer.add(RXNumericMotion.makeTransition(from: previous, to: next), forKey: "rx.numericTick")
        }

        /// Animates a newly constructed label from an externally cached value
        /// (useful for overview cards rebuilt on each status tick).
        func rxAnimateNumericChange(from previous: String?, to next: String, animated: Bool = true) {
            text = next
            guard let previous, animated,
                  !UIAccessibility.isReduceMotionEnabled,
                  RXNumericMotion.shouldAnimateTransition(from: previous, to: next)
            else { return }
            if window != nil {
                guard !isHidden, alpha > 0.01 else { return }
                layer.add(RXNumericMotion.makeTransition(from: previous, to: next), forKey: "rx.numericTick")
            } else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil, !self.isHidden, self.alpha > 0.01 else { return }
                    self.layer.add(RXNumericMotion.makeTransition(from: previous, to: next), forKey: "rx.numericTick")
                }
            }
        }
    }
#endif
