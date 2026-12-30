//
//  HomeOverviewDashboard.swift
//  Tamio (macOS)
//
//  Pure AppKit Fleet Overview Dashboard shown above the Home server cards:
//  - 4 KPI summary cards (Online Nodes, Average CPU, Memory Usage, Regions)
//  - Node Distribution card embedding `HomeGlobeContainerView` directly
//  - Live Network card with CoreGraphics area/line chart, hover crosshair, and click-to-pin
//
//  Only a thin `NSViewRepresentable` bridge remains for `HomeView.swift`;
//  every card, sparkline, chart, segmented control, and pill strip runs in AppKit.
//

import AppKit
import Combine
import MachineStatus
import MachineStatusView
import QuartzCore
import SwiftUI
import TamioDesign
import TamioModule

// MARK: - Thin SwiftUI Shell (for HomeView.swift)

struct HomeOverviewDashboard: View {
    static let enabledKey = "sb.moe.tamio.homeOverviewDashboardEnabled"

    let machines: [RDMachine]
    let fleetSize: Int
    let sessions: [MonitorSession]
    let onHide: () -> Void

    @StateObject private var model = HomeFleetOverviewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inViewport = true

    private var isVisible: Bool { inViewport && scenePhase == .active }

    var body: some View {
        let host = HomeOverviewDashboardHost(
            model: model,
            machines: machines,
            fleetSize: fleetSize,
            sessions: sessions,
            isVisible: isVisible,
            isDark: colorScheme == .dark,
            reduceMotion: reduceMotion
        )
        Group {
            if #available(macOS 15.0, *) {
                host.onScrollVisibilityChange(threshold: 0.05) { inViewport = $0 }
            } else {
                host
            }
        }
        .onChange(of: machines, initial: true) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
        .onChange(of: Set(sessions.map(\.id))) { _, _ in
            model.bind(machines: machines, sessions: sessions)
        }
        .task(id: isVisible) {
            if isVisible { await model.sampleWhileVisible() }
        }
    }
}

private struct HomeOverviewDashboardHost: NSViewRepresentable {
    let model: HomeFleetOverviewModel
    let machines: [RDMachine]
    let fleetSize: Int
    let sessions: [MonitorSession]
    let isVisible: Bool
    let isDark: Bool
    let reduceMotion: Bool

    func makeNSView(context _: Context) -> HomeOverviewDashboardView {
        let view = HomeOverviewDashboardView(model: model)
        view.apply(
            totalMachines: machines.count,
            fleetSize: fleetSize,
            isVisible: isVisible,
            isDark: isDark,
            reduceMotion: reduceMotion
        )
        return view
    }

    func updateNSView(_ nsView: HomeOverviewDashboardView, context _: Context) {
        nsView.apply(
            totalMachines: machines.count,
            fleetSize: fleetSize,
            isVisible: isVisible,
            isDark: isDark,
            reduceMotion: reduceMotion
        )
    }

    static func dismantleNSView(_ nsView: HomeOverviewDashboardView, coordinator _: ()) {
        nsView.teardown()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HomeOverviewDashboardView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? (nsView.bounds.width > 10 ? nsView.bounds.width : 1000)
        guard raw.isFinite, raw > 0 else { return nil }
        let width = max(280, raw)
        let height = HomeOverviewDashboardView.preferredHeight(for: width)
        return CGSize(width: width, height: height)
    }
}

// MARK: - AppKit Palette Helpers

private enum DashboardPalette {
    static let accent = NSColor(srgbRed: 0.35, green: 0.34, blue: 0.85, alpha: 1)
    static let accentDark = NSColor(srgbRed: 0.52, green: 0.51, blue: 1.0, alpha: 1)
    static let series2 = NSColor(srgbRed: 0.23, green: 0.58, blue: 0.84, alpha: 1)
    static let series2Dark = NSColor(srgbRed: 0.42, green: 0.74, blue: 0.95, alpha: 1)
    static let success = NSColor(srgbRed: 0.14, green: 0.63, blue: 0.28, alpha: 1)
    static let successDark = NSColor(srgbRed: 0.20, green: 0.82, blue: 0.35, alpha: 1)
    static let warning = NSColor(srgbRed: 0.66, green: 0.39, blue: 0.0, alpha: 1)
    static let warningDark = NSColor(srgbRed: 1.0, green: 0.70, blue: 0.25, alpha: 1)
    static let danger = NSColor(srgbRed: 0.85, green: 0.19, blue: 0.15, alpha: 1)
    static let dangerDark = NSColor(srgbRed: 1.0, green: 0.41, blue: 0.38, alpha: 1)

    static func surface(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.149, green: 0.153, blue: 0.169, alpha: 1)
            : NSColor.white
    }

    static func surfaceSunken(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.122, green: 0.125, blue: 0.137, alpha: 1)
            : NSColor(srgbRed: 0.945, green: 0.949, blue: 0.961, alpha: 1)
    }

    static func hairline(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.227, green: 0.231, blue: 0.251, alpha: 1)
            : NSColor(srgbRed: 0.890, green: 0.898, blue: 0.918, alpha: 1)
    }

    static func ink(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1)
            : NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1)
    }

    static func inkSecondary(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.631, green: 0.639, blue: 0.667, alpha: 1)
            : NSColor(srgbRed: 0.373, green: 0.380, blue: 0.408, alpha: 1)
    }

    static func inkTertiary(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.541, green: 0.553, blue: 0.588, alpha: 1)
            : NSColor(srgbRed: 0.439, green: 0.451, blue: 0.502, alpha: 1)
    }

    static func accent(isDark: Bool) -> NSColor { isDark ? accentDark : accent }
    static func series2(isDark: Bool) -> NSColor { isDark ? series2Dark : series2 }
    static func success(isDark: Bool) -> NSColor { isDark ? successDark : success }
    static func warning(isDark: Bool) -> NSColor { isDark ? warningDark : warning }
    static func danger(isDark: Bool) -> NSColor { isDark ? dangerDark : danger }

    static func usageColor(_ value: Double, base: NSColor, isDark: Bool) -> NSColor {
        if value >= 90 { return danger(isDark: isDark) }
        if value >= 75 { return warning(isDark: isDark) }
        return base
    }
}

private func makeLabel(_ text: String = "", font: NSFont, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.translatesAutoresizingMaskIntoConstraints = false
    field.setContentHuggingPriority(.defaultHigh, for: .vertical)
    return field
}

private func makeCapsLabel(_ title: String, isDark: Bool) -> NSTextField {
    let field = makeLabel(
        title.uppercased(),
        font: .systemFont(ofSize: 10.5, weight: .semibold),
        color: DashboardPalette.inkSecondary(isDark: isDark)
    )
    field.attributedStringValue = NSAttributedString(
        string: title.uppercased(),
        attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: DashboardPalette.inkSecondary(isDark: isDark),
            .kern: 0.44,
        ]
    )
    return field
}

// MARK: - AppKit Card Container

private class DashboardCardView: RXNativeCardView {
    private var isHovered = false
    private var currentIsDark = true
    private var trackingArea: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        cornerRadius = RX.Radius.card
        translatesAutoresizingMaskIntoConstraints = false
        layer?.masksToBounds = false
        updateCardAppearance(isDark: currentIsDark)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        updateCardAppearance(isDark: currentIsDark)
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        updateCardAppearance(isDark: currentIsDark)
    }

    func updateCardAppearance(isDark: Bool) {
        currentIsDark = isDark
        updateColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderWidth = 0.75
            layer?.borderColor = (isHovered
                ? RXNativeColor.controlBorder.withAlphaComponent(0.45)
                : RXNativeColor.hairline).cgColor
            layer?.shadowOpacity = 0
        }
    }

    func updateAurora(tint _: NSColor, isDark: Bool, active _: Bool) {
        updateCardAppearance(isDark: isDark)
    }

    func stopAnimations() {}
}

// MARK: - AppKit Usage Bar & Sparkline

private final class AppKitUsageBarView: NSView {
    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private var fraction: CGFloat = 0
    private var animActive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        trackLayer.cornerRadius = 2.5
        fillLayer.cornerRadius = 2.5
        layer?.addSublayer(trackLayer)
        trackLayer.addSublayer(fillLayer)
        sheenLayer.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.45).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor,
        ]
        sheenLayer.startPoint = CGPoint(x: 0, y: 0.5)
        sheenLayer.endPoint = CGPoint(x: 1, y: 0.5)
        sheenLayer.opacity = 0
        fillLayer.addSublayer(sheenLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 5) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.cornerRadius = bounds.height * 0.5
        fillLayer.cornerRadius = bounds.height * 0.5
        CATransaction.commit()
        layoutFill(animated: false)
        ensureSheen()
    }

    func update(fraction: Double, color: NSColor, track: NSColor, animated: Bool) {
        self.fraction = CGFloat(max(0, min(1, fraction)))
        animActive = animated
        trackLayer.backgroundColor = track.cgColor
        fillLayer.backgroundColor = color.cgColor
        fillLayer.masksToBounds = true
        layoutFill(animated: animated)
        if !animated {
            sheenLayer.removeAllAnimations()
            sheenLayer.opacity = 0
        } else {
            ensureSheen()
        }
    }

    private func layoutFill(animated: Bool) {
        let h = bounds.height
        let w = fraction > 0.005 ? max(h, bounds.width * fraction) : 0
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.35)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        fillLayer.frame = CGRect(x: 0, y: 0, width: min(bounds.width, w), height: h)
        CATransaction.commit()
    }

    private func ensureSheen() {
        guard animActive, fraction > 0.05, sheenLayer.animation(forKey: "sheen") == nil else { return }
        let fw = fillLayer.bounds.width
        guard fw > 24 else { return }
        sheenLayer.opacity = 1
        let bandW = max(36, fw * 0.35)
        sheenLayer.frame = CGRect(x: -bandW, y: 0, width: bandW, height: fillLayer.bounds.height)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bandW * 0.5
        sweep.toValue = fw + bandW * 0.5
        sweep.duration = 2.6
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheenLayer.add(sweep, forKey: "sheen")
    }

    func stopAnimations() {
        sheenLayer.removeAllAnimations()
    }
}

private final class AppKitSparklineView: NSView {
    private var values: [Double] = []
    private var lineColor: NSColor = DashboardPalette.accent
    private var baselineColor: NSColor = DashboardPalette.hairline(isDark: true)
    private var pulsing = false
    private let haloLayer = CAShapeLayer()
    private let dotLayer = CALayer()
    private var lastEndpoint = CGPoint.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        haloLayer.fillColor = NSColor.clear.cgColor
        haloLayer.lineWidth = 1.3
        haloLayer.opacity = 0
        dotLayer.cornerRadius = 3
        layer?.addSublayer(haloLayer)
        layer?.addSublayer(dotLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }

    func update(values: [Double], color: NSColor, baseline: NSColor, pulsing: Bool) {
        self.values = values
        lineColor = color
        baselineColor = baseline
        self.pulsing = pulsing
        needsDisplay = true
        updateEndpointLayers()
    }

    override func layout() {
        super.layout()
        updateEndpointLayers()
    }

    private func updateEndpointLayers() {
        guard bounds.width > 4, bounds.height > 4 else { return }
        let h = bounds.height
        let w = bounds.width
        let padTop: CGFloat = 4
        let padBottom: CGFloat = 3
        let usableH = max(1, h - padTop - padBottom)
        let lastVal = max(0, min(100, values.last ?? 0))
        let pt: CGPoint
        if values.count >= 2 {
            pt = CGPoint(x: w - 4, y: padBottom + CGFloat(lastVal / 100.0) * usableH)
        } else {
            pt = CGPoint(x: w - 4, y: padBottom + CGFloat(lastVal / 100.0) * usableH)
        }
        lastEndpoint = pt
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotLayer.frame = CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)
        dotLayer.backgroundColor = lineColor.cgColor
        haloLayer.frame = CGRect(x: pt.x - 8, y: pt.y - 8, width: 16, height: 16)
        haloLayer.path = CGPath(ellipseIn: CGRect(x: 3, y: 3, width: 10, height: 10), transform: nil)
        haloLayer.strokeColor = lineColor.withAlphaComponent(0.6).cgColor
        CATransaction.commit()

        if pulsing, haloLayer.animation(forKey: "halo") == nil {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.75
            scale.toValue = 2.0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.85
            fade.toValue = 0.0
            let grp = CAAnimationGroup()
            grp.animations = [scale, fade]
            grp.duration = 1.8
            grp.repeatCount = .infinity
            grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
            haloLayer.add(grp, forKey: "halo")
        } else if !pulsing {
            haloLayer.removeAllAnimations()
            haloLayer.opacity = 0
        }
    }

    func stopAnimations() {
        haloLayer.removeAllAnimations()
        haloLayer.opacity = 0
    }

    override func draw(_: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 4, bounds.height > 4 else { return }
        let h = bounds.height
        let w = bounds.width
        let rightLimit = w - 4

        ctx.setStrokeColor(baselineColor.cgColor)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 0, y: 1))
        ctx.addLine(to: CGPoint(x: rightLimit, y: 1))
        ctx.strokePath()

        let padTop: CGFloat = 4
        let padBottom: CGFloat = 3
        let usableH = max(1, h - padTop - padBottom)

        if values.count < 2 {
            let single = max(0, min(100, values.last ?? 0))
            let y = padBottom + CGFloat(single / 100.0) * usableH
            ctx.saveGState()
            ctx.setStrokeColor(lineColor.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: rightLimit, y: y))
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        let count = values.count
        let stepX = rightLimit / CGFloat(max(1, count - 1))

        let linePath = CGMutablePath()
        let areaPath = CGMutablePath()
        var lastPt = CGPoint.zero

        for (idx, raw) in values.enumerated() {
            let clamped = max(0, min(100, raw))
            let pt = CGPoint(
                x: CGFloat(idx) * stepX,
                y: padBottom + CGFloat(clamped / 100.0) * usableH
            )
            if idx == 0 {
                linePath.move(to: pt)
                areaPath.move(to: CGPoint(x: pt.x, y: 0))
                areaPath.addLine(to: pt)
            } else {
                linePath.addLine(to: pt)
                areaPath.addLine(to: pt)
            }
            lastPt = pt
        }
        areaPath.addLine(to: CGPoint(x: lastPt.x, y: 0))
        areaPath.closeSubpath()

        ctx.saveGState()
        ctx.addPath(areaPath)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                lineColor.withAlphaComponent(0.24).cgColor,
                lineColor.withAlphaComponent(0.01).cgColor,
            ] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        }
        ctx.restoreGState()

        ctx.addPath(linePath)
        ctx.setStrokeColor(lineColor.cgColor)
        ctx.setLineWidth(1.6)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }
}

// MARK: - AppKit Live Network Chart (Hover + Click-to-Pin)

private final class AppKitLiveNetworkChartView: NSView {
    var onHoverDate: ((Date?) -> Void)?
    var onClickPin: (() -> Void)?

    private var series: [HomeFleetOverviewModel.Snapshot] = []
    private var selectedDate: Date?
    private var isDark = true
    private var yMax: Double = 1024
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func update(series: [HomeFleetOverviewModel.Snapshot], selectedDate: Date?, yMax: Double, isDark: Bool) {
        self.series = series
        self.selectedDate = selectedDate
        self.yMax = max(1024, yMax)
        self.isDark = isDark
        needsDisplay = true
    }

    private var plotRect: CGRect {
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
        ]
        let widest = max(
            ("\(ShortBytes.string(yMax))/s" as NSString).size(withAttributes: labelAttrs).width,
            ("\(ShortBytes.string(yMax * 0.5))/s" as NSString).size(withAttributes: labelAttrs).width
        )
        let leftMargin = max(54, ceil(widest) + 10)
        return CGRect(x: leftMargin, y: 8, width: max(1, bounds.width - leftMargin - 8), height: max(1, bounds.height - 16))
    }

    override func mouseMoved(with event: NSEvent) {
        guard series.count >= 2 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let plot = plotRect
        guard plot.contains(pt), let first = series.first?.timestamp, let last = series.last?.timestamp else {
            onHoverDate?(nil)
            return
        }
        let span = max(0.001, last.timeIntervalSince(first))
        let frac = max(0, min(1, Double((pt.x - plot.minX) / plot.width)))
        onHoverDate?(first.addingTimeInterval(span * frac))
    }

    override func mouseExited(with _: NSEvent) {
        onHoverDate?(nil)
    }

    override func mouseUp(with _: NSEvent) {
        guard series.count >= 2 else { return }
        onClickPin?()
    }

    override func draw(_: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 80, bounds.height > 40 else { return }
        let plot = plotRect
        let tertiary = DashboardPalette.inkTertiary(isDark: isDark)
        let hairline = DashboardPalette.hairline(isDark: isDark).withAlphaComponent(0.55)

        if series.count < 2 {
            let msg = String(localized: "Collecting aggregated fleet network samples…")
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: DashboardPalette.inkSecondary(isDark: isDark),
            ]
            let size = (msg as NSString).size(withAttributes: attrs)
            (msg as NSString).draw(at: NSPoint(x: (bounds.width - size.width) * 0.5, y: (bounds.height - size.height) * 0.5), withAttributes: attrs)
            return
        }

        // Y-axis ticks & dashed gridlines
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: tertiary,
        ]
        for tick in [0.0, 0.5, 1.0] {
            let y = plot.maxY - CGFloat(tick) * plot.height
            ctx.saveGState()
            ctx.setStrokeColor(hairline.cgColor)
            ctx.setLineWidth(0.6)
            ctx.setLineDash(phase: 0, lengths: [3, 4])
            ctx.move(to: CGPoint(x: plot.minX, y: y))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
            ctx.strokePath()
            ctx.restoreGState()

            let text = "\(ShortBytes.string(yMax * tick))/s"
            let size = (text as NSString).size(withAttributes: labelAttrs)
            (text as NSString).draw(at: NSPoint(x: max(0, plot.minX - size.width - 6), y: y - size.height * 0.5), withAttributes: labelAttrs)
        }

        let firstTime = series.first!.timestamp
        let span = max(0.001, series.last!.timestamp.timeIntervalSince(firstTime))

        func point(for snap: HomeFleetOverviewModel.Snapshot, value: Double) -> CGPoint {
            let tx = snap.timestamp.timeIntervalSince(firstTime) / span
            let ty = max(0, min(1, value / yMax))
            return CGPoint(
                x: plot.minX + CGFloat(tx) * plot.width,
                y: plot.maxY - CGFloat(ty) * plot.height
            )
        }

        func drawSeries(_ values: (HomeFleetOverviewModel.Snapshot) -> Double, color: NSColor, fillAlpha: CGFloat) {
            let line = CGMutablePath()
            let area = CGMutablePath()
            var last = CGPoint.zero
            for (idx, snap) in series.enumerated() {
                let p = point(for: snap, value: values(snap))
                if idx == 0 {
                    line.move(to: p)
                    area.move(to: CGPoint(x: p.x, y: plot.maxY))
                    area.addLine(to: p)
                } else {
                    line.addLine(to: p)
                    area.addLine(to: p)
                }
                last = p
            }
            area.addLine(to: CGPoint(x: last.x, y: plot.maxY))
            area.closeSubpath()

            ctx.saveGState()
            ctx.addPath(area)
            ctx.clip()
            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    color.withAlphaComponent(fillAlpha).cgColor,
                    color.withAlphaComponent(0.01).cgColor,
                ] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: plot.minY), end: CGPoint(x: 0, y: plot.maxY), options: [])
            }
            ctx.restoreGState()

            ctx.addPath(line)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }

        drawSeries(\.uploadBytesPerSec, color: DashboardPalette.series2(isDark: isDark), fillAlpha: 0.20)
        drawSeries(\.downloadBytesPerSec, color: DashboardPalette.accent(isDark: isDark), fillAlpha: 0.18)

        if let selectedDate {
            let tx = max(0, min(1, selectedDate.timeIntervalSince(firstTime) / span))
            let x = plot.minX + CGFloat(tx) * plot.width
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.secondaryLabelColor.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: CGPoint(x: x, y: plot.minY))
            ctx.addLine(to: CGPoint(x: x, y: plot.maxY))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

// MARK: - Main Pure AppKit Dashboard View

@MainActor
final class HomeOverviewDashboardView: NSView {
    private let model: HomeFleetOverviewModel
    private var cancellables = Set<AnyCancellable>()

    private var totalMachines = 0
    private var fleetSize = 0
    private var isVisible = true
    private var isDark = true
    private var reduceMotion = false
    private var selectedRegionCode: String?
    private var globeResetToken = 0
    private var timeWindow: HomeFleetOverviewModel.TimeWindow = .seconds60
    private var hoveredDate: Date?
    private var pinnedSnapshotID: Int?

    // Row 1 KPI cards
    private let kpi1 = DashboardCardView()
    private let kpi2 = DashboardCardView()
    private let kpi3 = DashboardCardView()
    private let kpi4 = DashboardCardView()

    // KPI 1 labels & bar
    private let kpi1Title = makeCapsLabel(String(localized: "Online Nodes"), isDark: true)
    private let kpi1DotHolder = NSView()
    private let kpi1OuterHalo = CAShapeLayer()
    private let kpi1InnerHalo = CAShapeLayer()
    private let kpi1Dot = NSView()
    private let kpi1Badge = makeLabel("", font: .systemFont(ofSize: 10.5, weight: .semibold), color: DashboardPalette.successDark)
    private let kpi1BadgeBg = NSView()
    private let kpi1Value = makeLabel("0", font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold), color: .labelColor)
    private let kpi1Total = makeLabel("/ 0", font: .monospacedDigitSystemFont(ofSize: 14, weight: .medium), color: .tertiaryLabelColor)
    private let kpi1Heartbeat = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: .secondaryLabelColor)
    private let kpi1Bar = AppKitUsageBarView()

    // KPI 2 labels & sparkline
    private let kpi2Title = makeCapsLabel(String(localized: "Average CPU"), isDark: true)
    private let kpi2Cores = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: .tertiaryLabelColor)
    private let kpi2Value = makeLabel("0.0%", font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold), color: .labelColor)
    private let kpi2Spark = AppKitSparklineView()

    // KPI 3 labels & sparkline
    private let kpi3Title = makeCapsLabel(String(localized: "Memory Usage"), isDark: true)
    private let kpi3Bytes = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: .tertiaryLabelColor)
    private let kpi3Value = makeLabel("0.0%", font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold), color: .labelColor)
    private let kpi3Spark = AppKitSparklineView()

    // KPI 4 labels & pills
    private let kpi4Title = makeCapsLabel(String(localized: "Regions"), isDark: true)
    private let kpi4Active = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: .tertiaryLabelColor)
    private let kpi4Value = makeLabel("0", font: .monospacedDigitSystemFont(ofSize: 28, weight: .semibold), color: .labelColor)
    private let kpi4Unit = makeLabel("regions", font: .systemFont(ofSize: 12, weight: .medium), color: .secondaryLabelColor)
    private let kpi4PillsStack = NSStackView()
    private let kpi4EmptyLabel = makeLabel(String(localized: "No region labels"), font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)

    // Row 2 Distribution Card
    private let distCard = DashboardCardView()
    private let distTitle = makeCapsLabel(String(localized: "Node Distribution"), isDark: true)
    private let resetGlobeBtn = NSButton(frame: .zero)
    private let stylePicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let styleItems: [RXMailPickerItem] = [
        RXMailPickerItem(id: "globe", title: String(localized: "3D Globe"), systemImage: "globe.asia.australia.fill", tint: RXNativeColor.accent),
        RXMailPickerItem(id: "map", title: String(localized: "Map"), systemImage: "map.fill", tint: RXNativeColor.accent),
    ]
    private let globeContainer = HomeGlobeContainerView()
    private let distPillsScroll = NSScrollView()
    private let distPillsStack = NSStackView()
    private let distHintLabel = makeLabel(String(localized: "Prefix server names with a country code like JP, SG, HK, or US to plot them on the globe."), font: .systemFont(ofSize: 10.5), color: .tertiaryLabelColor)

    // Row 2 Network Card
    private let netCard = DashboardCardView()
    private let netTitle = makeCapsLabel(String(localized: "Live Network"), isDark: true)
    private let unpinBtn = NSButton(frame: .zero)
    private let windowPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let upCaption = makeLabel(String(localized: "Upload"), font: .systemFont(ofSize: 10.5, weight: .medium), color: .secondaryLabelColor)
    private let upValue = makeLabel("0 B/s", font: .monospacedDigitSystemFont(ofSize: 19, weight: .semibold), color: .labelColor)
    private let downCaption = makeLabel(String(localized: "Download"), font: .systemFont(ofSize: 10.5, weight: .medium), color: .secondaryLabelColor)
    private let downValue = makeLabel("0 B/s", font: .monospacedDigitSystemFont(ofSize: 19, weight: .semibold), color: .labelColor)
    private let peakLabel = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), color: .tertiaryLabelColor)
    private let netChart = AppKitLiveNetworkChartView()
    private let footerStart = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular), color: .tertiaryLabelColor)
    private let footerCenter = makeLabel(String(localized: "Hover to inspect · Click chart to pin"), font: .systemFont(ofSize: 10), color: .tertiaryLabelColor)
    private let footerEnd = makeLabel("", font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular), color: .tertiaryLabelColor)

    // Layout constraints swapped at breakpoints
    private let rootStack = NSStackView()
    private let row1Container = NSView()
    private let row2Container = NSView()
    private var row1Constraints: [NSLayoutConstraint] = []
    private var row2Constraints: [NSLayoutConstraint] = []
    private var lastWideKPI: Bool?
    private var lastWideRow2: Bool?
    private var lastRegionsRendered: [FleetRegionSummary] = []
    private var lastSelectedRegionRendered: String?
    private var lastKPI1Text = ""
    private var lastKPI2Text = ""
    private var lastKPI3Text = ""
    private var lastKPI4Text = ""
    private var hasPlayedEntrance = false

    init(model: HomeFleetOverviewModel) {
        self.model = model
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupHierarchy()
        bindModel()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func preferredHeight(for width: CGFloat) -> CGFloat {
        let effectiveW = width > 10 ? width : 1000
        let wideKPI = effectiveW >= 820
        let wideRow2 = effectiveW >= 840
        let r1: CGFloat = wideKPI ? 114 : (114 * 2 + 12)
        let r2: CGFloat = wideRow2 ? 336 : (336 * 2 + 12)
        return r1 + 12 + r2
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.preferredHeight(for: bounds.width))
    }

    override func layout() {
        super.layout()
        updateResponsiveLayout(for: bounds.width)
    }

    func apply(totalMachines: Int, fleetSize: Int, isVisible: Bool, isDark: Bool, reduceMotion: Bool) {
        let darkChanged = self.isDark != isDark
        self.totalMachines = totalMachines
        self.fleetSize = fleetSize
        self.isVisible = isVisible
        self.isDark = isDark
        self.reduceMotion = reduceMotion

        if darkChanged {
            refreshAppearance()
        }
        renderAll()
        if isVisible, !reduceMotion, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !hasPlayedEntrance {
            hasPlayedEntrance = true
            playEntrance()
        }
    }

    private func playEntrance() {
        let cards: [NSView] = [kpi1, kpi2, kpi3, kpi4, distCard, netCard]
        for (idx, card) in cards.enumerated() {
            guard let layer = card.layer else { continue }
            layer.opacity = 1
            let move = CASpringAnimation(keyPath: "transform.translation.y")
            move.fromValue = -10
            move.toValue = 0
            move.stiffness = 280
            move.damping = 24
            move.mass = 0.85
            move.beginTime = CACurrentMediaTime() + Double(idx) * 0.035
            move.duration = move.settlingDuration
            layer.transform = CATransform3DIdentity
            layer.add(move, forKey: "entrance")
        }
    }

    func teardown() {
        cancellables.removeAll()
        for card in [kpi1, kpi2, kpi3, kpi4, distCard, netCard] { card.stopAnimations() }
        kpi1Bar.stopAnimations()
        kpi2Spark.stopAnimations()
        kpi3Spark.stopAnimations()
        kpi1OuterHalo.removeAllAnimations()
        kpi1InnerHalo.removeAllAnimations()
        globeContainer.teardown()
    }

    private var currentGlobeStyle: HomeGlobeStyle {
        if let raw = UserDefaults.standard.string(forKey: HomeGlobeStyle.storageKey),
           let parsed = HomeGlobeStyle(rawValue: raw)
        {
            return parsed
        }
        return fleetSize > 20 ? .map : .globe
    }

    private func bindModel() {
        model.$snapshots
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderMetricsAndChart() }
            .store(in: &cancellables)

        model.$lastHeartbeatAt
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderHeartbeat() }
            .store(in: &cancellables)

        model.$regions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.renderRegionsAndGlobe() }
            .store(in: &cancellables)
    }

    private func setupHierarchy() {
        rootStack.orientation = .vertical
        rootStack.spacing = 12
        rootStack.alignment = .leading
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        row1Container.translatesAutoresizingMaskIntoConstraints = false
        row2Container.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(row1Container)
        rootStack.addArrangedSubview(row2Container)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            row1Container.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            row2Container.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
        ])

        buildKPI1()
        buildKPI2()
        buildKPI3()
        buildKPI4()
        buildDistributionCard()
        buildNetworkCard()

        for card in [kpi1, kpi2, kpi3, kpi4] { row1Container.addSubview(card) }
        row2Container.addSubview(distCard)
        row2Container.addSubview(netCard)

        updateResponsiveLayout(for: 1000)
        refreshAppearance()
    }

    private func buildKPI1() {
        kpi1DotHolder.wantsLayer = true
        kpi1DotHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            kpi1DotHolder.widthAnchor.constraint(equalToConstant: 14),
            kpi1DotHolder.heightAnchor.constraint(equalToConstant: 14),
        ])
        for halo in [kpi1OuterHalo, kpi1InnerHalo] {
            halo.frame = CGRect(x: 0, y: 0, width: 14, height: 14)
            halo.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 10, height: 10), transform: nil)
            halo.fillColor = NSColor.clear.cgColor
            halo.lineWidth = 1.2
            halo.opacity = 0
            kpi1DotHolder.layer?.addSublayer(halo)
        }
        kpi1Dot.wantsLayer = true
        kpi1Dot.layer?.cornerRadius = 3.5
        kpi1Dot.translatesAutoresizingMaskIntoConstraints = false
        kpi1DotHolder.addSubview(kpi1Dot)
        NSLayoutConstraint.activate([
            kpi1Dot.widthAnchor.constraint(equalToConstant: 7),
            kpi1Dot.heightAnchor.constraint(equalToConstant: 7),
            kpi1Dot.centerXAnchor.constraint(equalTo: kpi1DotHolder.centerXAnchor),
            kpi1Dot.centerYAnchor.constraint(equalTo: kpi1DotHolder.centerYAnchor),
        ])

        kpi1BadgeBg.wantsLayer = true
        kpi1BadgeBg.layer?.cornerRadius = 9
        kpi1BadgeBg.translatesAutoresizingMaskIntoConstraints = false
        kpi1BadgeBg.addSubview(kpi1Badge)

        let topRow = NSStackView(views: [kpi1Title, kpi1DotHolder, NSView(), kpi1BadgeBg])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let valRow = NSStackView(views: [kpi1Value, kpi1Total])
        valRow.orientation = .horizontal
        valRow.alignment = .firstBaseline
        valRow.spacing = 4
        valRow.translatesAutoresizingMaskIntoConstraints = false

        kpi1Bar.translatesAutoresizingMaskIntoConstraints = false
        kpi1.addSubview(topRow)
        kpi1.addSubview(valRow)
        kpi1.addSubview(kpi1Heartbeat)
        kpi1.addSubview(kpi1Bar)

        NSLayoutConstraint.activate([
            kpi1Badge.leadingAnchor.constraint(equalTo: kpi1BadgeBg.leadingAnchor, constant: 7),
            kpi1Badge.trailingAnchor.constraint(equalTo: kpi1BadgeBg.trailingAnchor, constant: -7),
            kpi1Badge.topAnchor.constraint(equalTo: kpi1BadgeBg.topAnchor, constant: 2),
            kpi1Badge.bottomAnchor.constraint(equalTo: kpi1BadgeBg.bottomAnchor, constant: -2),

            topRow.leadingAnchor.constraint(equalTo: kpi1.leadingAnchor, constant: 14),
            topRow.trailingAnchor.constraint(equalTo: kpi1.trailingAnchor, constant: -14),
            topRow.topAnchor.constraint(equalTo: kpi1.topAnchor, constant: 12),

            valRow.leadingAnchor.constraint(equalTo: kpi1.leadingAnchor, constant: 14),
            valRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 6),

            kpi1Heartbeat.leadingAnchor.constraint(equalTo: kpi1.leadingAnchor, constant: 14),
            kpi1Heartbeat.trailingAnchor.constraint(equalTo: kpi1.trailingAnchor, constant: -14),
            kpi1Heartbeat.bottomAnchor.constraint(equalTo: kpi1Bar.topAnchor, constant: -6),

            kpi1Bar.leadingAnchor.constraint(equalTo: kpi1.leadingAnchor, constant: 14),
            kpi1Bar.trailingAnchor.constraint(equalTo: kpi1.trailingAnchor, constant: -14),
            kpi1Bar.bottomAnchor.constraint(equalTo: kpi1.bottomAnchor, constant: -15),
            kpi1Bar.heightAnchor.constraint(equalToConstant: 4),
        ])
    }

    private func buildKPI2() {
        let topRow = NSStackView(views: [kpi2Title, NSView(), kpi2Cores])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        kpi2Spark.translatesAutoresizingMaskIntoConstraints = false
        kpi2.addSubview(topRow)
        kpi2.addSubview(kpi2Value)
        kpi2.addSubview(kpi2Spark)

        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: kpi2.leadingAnchor, constant: 14),
            topRow.trailingAnchor.constraint(equalTo: kpi2.trailingAnchor, constant: -14),
            topRow.topAnchor.constraint(equalTo: kpi2.topAnchor, constant: 12),

            kpi2Value.leadingAnchor.constraint(equalTo: kpi2.leadingAnchor, constant: 14),
            kpi2Value.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 5),

            kpi2Spark.leadingAnchor.constraint(equalTo: kpi2.leadingAnchor, constant: 14),
            kpi2Spark.trailingAnchor.constraint(equalTo: kpi2.trailingAnchor, constant: -14),
            kpi2Spark.bottomAnchor.constraint(equalTo: kpi2.bottomAnchor, constant: -12),
            kpi2Spark.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    private func buildKPI3() {
        let topRow = NSStackView(views: [kpi3Title, NSView(), kpi3Bytes])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        kpi3Spark.translatesAutoresizingMaskIntoConstraints = false
        kpi3.addSubview(topRow)
        kpi3.addSubview(kpi3Value)
        kpi3.addSubview(kpi3Spark)

        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: kpi3.leadingAnchor, constant: 14),
            topRow.trailingAnchor.constraint(equalTo: kpi3.trailingAnchor, constant: -14),
            topRow.topAnchor.constraint(equalTo: kpi3.topAnchor, constant: 12),

            kpi3Value.leadingAnchor.constraint(equalTo: kpi3.leadingAnchor, constant: 14),
            kpi3Value.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 5),

            kpi3Spark.leadingAnchor.constraint(equalTo: kpi3.leadingAnchor, constant: 14),
            kpi3Spark.trailingAnchor.constraint(equalTo: kpi3.trailingAnchor, constant: -14),
            kpi3Spark.bottomAnchor.constraint(equalTo: kpi3.bottomAnchor, constant: -12),
            kpi3Spark.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    private func buildKPI4() {
        let topRow = NSStackView(views: [kpi4Title, NSView(), kpi4Active])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let valRow = NSStackView(views: [kpi4Value, kpi4Unit])
        valRow.orientation = .horizontal
        valRow.alignment = .firstBaseline
        valRow.spacing = 5
        valRow.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        kpi4PillsStack.orientation = .horizontal
        kpi4PillsStack.spacing = 6
        kpi4PillsStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = kpi4PillsStack

        kpi4.addSubview(topRow)
        kpi4.addSubview(valRow)
        kpi4.addSubview(scroll)
        kpi4.addSubview(kpi4EmptyLabel)

        NSLayoutConstraint.activate([
            kpi4PillsStack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            kpi4PillsStack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            kpi4PillsStack.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
            kpi4PillsStack.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),

            topRow.leadingAnchor.constraint(equalTo: kpi4.leadingAnchor, constant: 14),
            topRow.trailingAnchor.constraint(equalTo: kpi4.trailingAnchor, constant: -14),
            topRow.topAnchor.constraint(equalTo: kpi4.topAnchor, constant: 12),

            valRow.leadingAnchor.constraint(equalTo: kpi4.leadingAnchor, constant: 14),
            valRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 6),

            scroll.leadingAnchor.constraint(equalTo: kpi4.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: kpi4.trailingAnchor, constant: -14),
            scroll.bottomAnchor.constraint(equalTo: kpi4.bottomAnchor, constant: -12),
            scroll.heightAnchor.constraint(equalToConstant: 22),

            kpi4EmptyLabel.leadingAnchor.constraint(equalTo: kpi4.leadingAnchor, constant: 14),
            kpi4EmptyLabel.bottomAnchor.constraint(equalTo: kpi4.bottomAnchor, constant: -14),
        ])
    }

    private func buildDistributionCard() {
        resetGlobeBtn.isBordered = false
        resetGlobeBtn.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: String(localized: "Reset Globe View"))?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
        resetGlobeBtn.target = self
        resetGlobeBtn.action = #selector(onResetGlobe)
        resetGlobeBtn.wantsLayer = true
        resetGlobeBtn.layer?.cornerRadius = 6
        resetGlobeBtn.isHidden = true
        resetGlobeBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            resetGlobeBtn.widthAnchor.constraint(equalToConstant: 24),
            resetGlobeBtn.heightAnchor.constraint(equalToConstant: 22),
        ])

        stylePicker.onSelect = { [weak self] id in
            guard let self else { return }
            let next: HomeGlobeStyle = (id == "map") ? .map : .globe
            UserDefaults.standard.set(next.rawValue, forKey: HomeGlobeStyle.storageKey)
            self.renderRegionsAndGlobe()
        }
        stylePicker.configure(items: styleItems, selectedID: currentGlobeStyle == .map ? "map" : "globe", animated: false)

        let header = NSStackView(views: [distTitle, NSView(), resetGlobeBtn, stylePicker])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        globeContainer.wantsLayer = true
        globeContainer.layer?.cornerRadius = 12
        globeContainer.layer?.cornerCurve = .continuous
        globeContainer.layer?.masksToBounds = true
        globeContainer.translatesAutoresizingMaskIntoConstraints = false
        globeContainer.onSelectRegion = { [weak self] code in
            self?.toggleRegionSelection(code)
        }

        distPillsScroll.drawsBackground = false
        distPillsScroll.hasHorizontalScroller = false
        distPillsScroll.hasVerticalScroller = false
        distPillsScroll.translatesAutoresizingMaskIntoConstraints = false
        distPillsStack.orientation = .horizontal
        distPillsStack.spacing = 6
        distPillsStack.translatesAutoresizingMaskIntoConstraints = false
        distPillsScroll.documentView = distPillsStack

        distCard.addSubview(header)
        distCard.addSubview(globeContainer)
        distCard.addSubview(distPillsScroll)
        distCard.addSubview(distHintLabel)

        NSLayoutConstraint.activate([
            distPillsStack.leadingAnchor.constraint(equalTo: distPillsScroll.contentView.leadingAnchor),
            distPillsStack.topAnchor.constraint(equalTo: distPillsScroll.contentView.topAnchor),
            distPillsStack.bottomAnchor.constraint(equalTo: distPillsScroll.contentView.bottomAnchor),
            distPillsStack.heightAnchor.constraint(equalTo: distPillsScroll.contentView.heightAnchor),

            header.leadingAnchor.constraint(equalTo: distCard.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: distCard.trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: distCard.topAnchor, constant: 12),

            globeContainer.leadingAnchor.constraint(equalTo: distCard.leadingAnchor, constant: 14),
            globeContainer.trailingAnchor.constraint(equalTo: distCard.trailingAnchor, constant: -14),
            globeContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            globeContainer.heightAnchor.constraint(equalToConstant: 242),

            distPillsScroll.leadingAnchor.constraint(equalTo: distCard.leadingAnchor, constant: 14),
            distPillsScroll.trailingAnchor.constraint(equalTo: distCard.trailingAnchor, constant: -14),
            distPillsScroll.topAnchor.constraint(equalTo: globeContainer.bottomAnchor, constant: 10),
            distPillsScroll.heightAnchor.constraint(equalToConstant: 26),

            distHintLabel.leadingAnchor.constraint(equalTo: distCard.leadingAnchor, constant: 14),
            distHintLabel.trailingAnchor.constraint(equalTo: distCard.trailingAnchor, constant: -14),
            distHintLabel.topAnchor.constraint(equalTo: globeContainer.bottomAnchor, constant: 12),
        ])
    }

    private func buildNetworkCard() {
        unpinBtn.title = String(localized: "Unpin")
        unpinBtn.isBordered = false
        unpinBtn.font = .systemFont(ofSize: 10.5, weight: .medium)
        unpinBtn.target = self
        unpinBtn.action = #selector(onUnpin)
        unpinBtn.isHidden = true
        unpinBtn.wantsLayer = true
        unpinBtn.layer?.cornerRadius = 9

        windowPopup.removeAllItems()
        for window in HomeFleetOverviewModel.TimeWindow.allCases {
            windowPopup.addItem(withTitle: window.title)
        }
        windowPopup.controlSize = .small
        windowPopup.target = self
        windowPopup.action = #selector(onWindowChanged)

        let header = NSStackView(views: [netTitle, NSView(), unpinBtn, windowPopup])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let upStack = NSStackView(views: [upCaption, upValue])
        upStack.orientation = .vertical
        upStack.alignment = .leading
        upStack.spacing = 2

        let downStack = NSStackView(views: [downCaption, downValue])
        downStack.orientation = .vertical
        downStack.alignment = .leading
        downStack.spacing = 2

        let statsRow = NSStackView(views: [upStack, downStack, NSView(), peakLabel])
        statsRow.orientation = .horizontal
        statsRow.alignment = .centerY
        statsRow.spacing = 20
        statsRow.translatesAutoresizingMaskIntoConstraints = false

        netChart.translatesAutoresizingMaskIntoConstraints = false
        netChart.onHoverDate = { [weak self] date in
            guard let self, self.pinnedSnapshotID == nil else { return }
            self.hoveredDate = date
            self.renderMetricsAndChart()
        }
        netChart.onClickPin = { [weak self] in
            guard let self else { return }
            let series = self.model.snapshots(in: self.timeWindow)
            if let snap = self.activeSnapshot(in: series) {
                self.pinnedSnapshotID = (self.pinnedSnapshotID == snap.id) ? nil : snap.id
                self.renderMetricsAndChart()
            }
        }

        let footer = NSStackView(views: [footerStart, NSView(), footerCenter, NSView(), footerEnd])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false

        netCard.addSubview(header)
        netCard.addSubview(statsRow)
        netCard.addSubview(netChart)
        netCard.addSubview(footer)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: netCard.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: netCard.trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: netCard.topAnchor, constant: 12),

            statsRow.leadingAnchor.constraint(equalTo: netCard.leadingAnchor, constant: 14),
            statsRow.trailingAnchor.constraint(equalTo: netCard.trailingAnchor, constant: -14),
            statsRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),

            netChart.leadingAnchor.constraint(equalTo: netCard.leadingAnchor, constant: 14),
            netChart.trailingAnchor.constraint(equalTo: netCard.trailingAnchor, constant: -14),
            netChart.topAnchor.constraint(equalTo: statsRow.bottomAnchor, constant: 8),
            netChart.heightAnchor.constraint(equalToConstant: 196),

            footer.leadingAnchor.constraint(equalTo: netCard.leadingAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: netCard.trailingAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: netCard.bottomAnchor, constant: -12),
        ])
    }

    private func updateResponsiveLayout(for width: CGFloat) {
        let effectiveW = width > 10 ? width : 1000
        let wideKPI = effectiveW >= 820
        let wideRow2 = effectiveW >= 840

        if wideKPI != lastWideKPI {
            lastWideKPI = wideKPI
            NSLayoutConstraint.deactivate(row1Constraints)
            let gap: CGFloat = 12
            if wideKPI {
                row1Constraints = [
                    kpi1.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi1.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi1.leadingAnchor.constraint(equalTo: row1Container.leadingAnchor),
                    kpi1.heightAnchor.constraint(equalToConstant: 114),

                    kpi2.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi2.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi2.leadingAnchor.constraint(equalTo: kpi1.trailingAnchor, constant: gap),
                    kpi2.widthAnchor.constraint(equalTo: kpi1.widthAnchor),

                    kpi3.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi3.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi3.leadingAnchor.constraint(equalTo: kpi2.trailingAnchor, constant: gap),
                    kpi3.widthAnchor.constraint(equalTo: kpi1.widthAnchor),

                    kpi4.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi4.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi4.leadingAnchor.constraint(equalTo: kpi3.trailingAnchor, constant: gap),
                    kpi4.trailingAnchor.constraint(equalTo: row1Container.trailingAnchor),
                    kpi4.widthAnchor.constraint(equalTo: kpi1.widthAnchor),
                ]
            } else {
                row1Constraints = [
                    kpi1.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi1.leadingAnchor.constraint(equalTo: row1Container.leadingAnchor),
                    kpi1.heightAnchor.constraint(equalToConstant: 114),

                    kpi2.topAnchor.constraint(equalTo: row1Container.topAnchor),
                    kpi2.leadingAnchor.constraint(equalTo: kpi1.trailingAnchor, constant: gap),
                    kpi2.trailingAnchor.constraint(equalTo: row1Container.trailingAnchor),
                    kpi2.widthAnchor.constraint(equalTo: kpi1.widthAnchor),
                    kpi2.heightAnchor.constraint(equalToConstant: 114),

                    kpi3.topAnchor.constraint(equalTo: kpi1.bottomAnchor, constant: gap),
                    kpi3.leadingAnchor.constraint(equalTo: row1Container.leadingAnchor),
                    kpi3.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi3.heightAnchor.constraint(equalToConstant: 114),

                    kpi4.topAnchor.constraint(equalTo: kpi2.bottomAnchor, constant: gap),
                    kpi4.leadingAnchor.constraint(equalTo: kpi3.trailingAnchor, constant: gap),
                    kpi4.trailingAnchor.constraint(equalTo: row1Container.trailingAnchor),
                    kpi4.bottomAnchor.constraint(equalTo: row1Container.bottomAnchor),
                    kpi4.widthAnchor.constraint(equalTo: kpi3.widthAnchor),
                    kpi4.heightAnchor.constraint(equalToConstant: 114),
                ]
            }
            NSLayoutConstraint.activate(row1Constraints)
            invalidateIntrinsicContentSize()
        }

        if wideRow2 != lastWideRow2 {
            lastWideRow2 = wideRow2
            NSLayoutConstraint.deactivate(row2Constraints)
            let gap: CGFloat = 12
            if wideRow2 {
                row2Constraints = [
                    distCard.topAnchor.constraint(equalTo: row2Container.topAnchor),
                    distCard.bottomAnchor.constraint(equalTo: row2Container.bottomAnchor),
                    distCard.leadingAnchor.constraint(equalTo: row2Container.leadingAnchor),
                    distCard.heightAnchor.constraint(equalToConstant: 336),

                    netCard.topAnchor.constraint(equalTo: row2Container.topAnchor),
                    netCard.bottomAnchor.constraint(equalTo: row2Container.bottomAnchor),
                    netCard.leadingAnchor.constraint(equalTo: distCard.trailingAnchor, constant: gap),
                    netCard.trailingAnchor.constraint(equalTo: row2Container.trailingAnchor),
                    netCard.widthAnchor.constraint(equalTo: distCard.widthAnchor),
                ]
            } else {
                row2Constraints = [
                    distCard.topAnchor.constraint(equalTo: row2Container.topAnchor),
                    distCard.leadingAnchor.constraint(equalTo: row2Container.leadingAnchor),
                    distCard.trailingAnchor.constraint(equalTo: row2Container.trailingAnchor),
                    distCard.heightAnchor.constraint(equalToConstant: 336),

                    netCard.topAnchor.constraint(equalTo: distCard.bottomAnchor, constant: gap),
                    netCard.leadingAnchor.constraint(equalTo: row2Container.leadingAnchor),
                    netCard.trailingAnchor.constraint(equalTo: row2Container.trailingAnchor),
                    netCard.bottomAnchor.constraint(equalTo: row2Container.bottomAnchor),
                    netCard.heightAnchor.constraint(equalToConstant: 336),
                ]
            }
            NSLayoutConstraint.activate(row2Constraints)
            invalidateIntrinsicContentSize()
        }
    }

    private func refreshAppearance() {
        for card in [kpi1, kpi2, kpi3, kpi4, distCard, netCard] {
            card.updateCardAppearance(isDark: isDark)
        }
        let ink = DashboardPalette.ink(isDark: isDark)
        let sec = DashboardPalette.inkSecondary(isDark: isDark)
        let tert = DashboardPalette.inkTertiary(isDark: isDark)
        for lbl in [kpi1Value, kpi2Value, kpi3Value, kpi4Value, upValue, downValue] { lbl.textColor = ink }
        for lbl in [kpi1Heartbeat, kpi4Unit, upCaption, downCaption] { lbl.textColor = sec }
        for lbl in [kpi1Total, kpi2Cores, kpi3Bytes, kpi4Active, kpi4EmptyLabel, distHintLabel, peakLabel, footerStart, footerCenter, footerEnd] {
            lbl.textColor = tert
        }
        resetGlobeBtn.contentTintColor = sec
        resetGlobeBtn.layer?.backgroundColor = DashboardPalette.surfaceSunken(isDark: isDark).cgColor
        unpinBtn.contentTintColor = DashboardPalette.accent(isDark: isDark)
        unpinBtn.layer?.backgroundColor = DashboardPalette.accent(isDark: isDark).withAlphaComponent(0.14).cgColor
    }

    private func renderAll() {
        renderMetricsAndChart()
        renderHeartbeat()
        renderRegionsAndGlobe()
    }

    private func renderHeartbeat() {
        guard let last = model.lastHeartbeatAt, let sampledAt = model.snapshots.last?.timestamp else {
            kpi1Heartbeat.stringValue = String(localized: "Waiting for telemetry…")
            return
        }
        let seconds = max(0, Int(sampledAt.timeIntervalSince(last)))
        kpi1Heartbeat.stringValue = seconds <= 1
            ? String(localized: "Updated just now")
            : String(localized: "Updated \(seconds)s ago")
    }

    private func activeSnapshot(in series: [HomeFleetOverviewModel.Snapshot]) -> HomeFleetOverviewModel.Snapshot? {
        if let pinnedSnapshotID, let hit = series.first(where: { $0.id == pinnedSnapshotID }) {
            return hit
        }
        if let hoveredDate {
            return series.min(by: { abs($0.timestamp.timeIntervalSince(hoveredDate)) < abs($1.timestamp.timeIntervalSince(hoveredDate)) })
        }
        return series.last ?? model.snapshots.last
    }

    private func renderMetricsAndChart() {
        let latest = model.snapshots.last
        let online = min(totalMachines, latest?.onlineCount ?? 0)
        let allOnline = totalMachines > 0 && online == totalMachines
        let statusTint = allOnline
            ? DashboardPalette.success(isDark: isDark)
            : (online > 0 ? DashboardPalette.warning(isDark: isDark) : DashboardPalette.danger(isDark: isDark))

        let animateLive = isVisible && !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        kpi1Dot.layer?.backgroundColor = statusTint.cgColor
        kpi1OuterHalo.strokeColor = statusTint.withAlphaComponent(0.55).cgColor
        kpi1InnerHalo.strokeColor = statusTint.withAlphaComponent(0.42).cgColor
        kpi1OuterHalo.removeAllAnimations()
        kpi1InnerHalo.removeAllAnimations()
        if animateLive, online > 0 {
            for (idx, halo) in [kpi1OuterHalo, kpi1InnerHalo].enumerated() {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 0.78
                scale.toValue = 2.1
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.8
                fade.toValue = 0.0
                let grp = CAAnimationGroup()
                grp.animations = [scale, fade]
                grp.duration = 1.9
                grp.beginTime = CACurrentMediaTime() + Double(idx) * 0.95
                grp.repeatCount = .infinity
                grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
                halo.add(grp, forKey: "sonar")
            }
        } else {
            kpi1OuterHalo.opacity = 0
            kpi1InnerHalo.opacity = 0
        }

        kpi1.updateAurora(tint: statusTint, isDark: isDark, active: animateLive)

        let k1Text = "\(online)"
        if k1Text != lastKPI1Text {
            let hadPrior = !lastKPI1Text.isEmpty
            lastKPI1Text = k1Text
            kpi1Value.rxSetNumericText(k1Text, animated: animateLive && hadPrior)
        }
        kpi1Total.rxSetNumericText("/ \(totalMachines)", animated: animateLive)
        kpi1Badge.stringValue = allOnline
            ? String(localized: "All Online")
            : (online > 0 ? String(localized: "\(totalMachines - online) Offline") : String(localized: "Offline"))
        kpi1Badge.textColor = statusTint
        kpi1BadgeBg.layer?.backgroundColor = statusTint.withAlphaComponent(0.13).cgColor
        kpi1Bar.update(
            fraction: totalMachines > 0 ? Double(online) / Double(totalMachines) : 0,
            color: statusTint,
            track: DashboardPalette.surfaceSunken(isDark: isDark),
            animated: animateLive
        )

        let cpu = latest?.avgCPU ?? 0
        let cpuTint = DashboardPalette.usageColor(cpu, base: DashboardPalette.accent(isDark: isDark), isDark: isDark)
        let cores = latest?.totalCores ?? 0
        kpi2Cores.rxSetNumericText(cores > 0 ? String(localized: "\(cores) cores") : "", animated: animateLive)
        let k2Text = "\(RXFormat.oneDecimal(cpu))%"
        if k2Text != lastKPI2Text {
            let hadPrior = !lastKPI2Text.isEmpty
            lastKPI2Text = k2Text
            kpi2Value.rxSetNumericText(k2Text, animated: animateLive && hadPrior)
        }
        kpi2.updateAurora(tint: cpuTint, isDark: isDark, active: animateLive)
        kpi2Spark.update(
            values: model.snapshots.suffix(24).map(\.avgCPU),
            color: cpuTint,
            baseline: DashboardPalette.hairline(isDark: isDark),
            pulsing: animateLive
        )

        let memPct = latest?.memoryPercent ?? 0
        let memTint = DashboardPalette.usageColor(memPct, base: DashboardPalette.series2(isDark: isDark), isDark: isDark)
        let memTotal = latest?.memoryTotalBytes ?? 0
        kpi3Bytes.rxSetNumericText(memTotal > 0 ? "\(ShortBytes.string(latest?.memoryUsedBytes ?? 0)) / \(ShortBytes.string(memTotal))" : "", animated: animateLive)
        let k3Text = "\(RXFormat.oneDecimal(memPct))%"
        if k3Text != lastKPI3Text {
            let hadPrior = !lastKPI3Text.isEmpty
            lastKPI3Text = k3Text
            kpi3Value.rxSetNumericText(k3Text, animated: animateLive && hadPrior)
        }
        kpi3.updateAurora(tint: memTint, isDark: isDark, active: animateLive)
        kpi3Spark.update(
            values: model.snapshots.suffix(24).map(\.memoryPercent),
            color: memTint,
            baseline: DashboardPalette.hairline(isDark: isDark),
            pulsing: animateLive
        )

        let series = model.snapshots(in: timeWindow)
        let active = activeSnapshot(in: series)
        let upRate = active?.uploadBytesPerSec ?? 0
        let downRate = active?.downloadBytesPerSec ?? 0
        let peakRate = series.map { max($0.uploadBytesPerSec, $0.downloadBytesPerSec) }.max() ?? 0
        let yMax = max(1024.0, peakRate * 1.2)

        upValue.rxSetNumericText("\(ShortBytes.string(upRate))/s", animated: animateLive)
        downValue.rxSetNumericText("\(ShortBytes.string(downRate))/s", animated: animateLive)
        peakLabel.rxSetNumericText(String(localized: "Peak \(ShortBytes.string(peakRate))/s"), animated: animateLive)
        unpinBtn.isHidden = (pinnedSnapshotID == nil)

        let selectedDate: Date? = (hoveredDate != nil || pinnedSnapshotID != nil) ? active?.timestamp : nil
        netChart.update(series: series, selectedDate: selectedDate, yMax: yMax, isDark: isDark)

        footerStart.stringValue = series.first?.timestamp.formatted(date: .omitted, time: .standard) ?? ""
        footerEnd.stringValue = series.last?.timestamp.formatted(date: .omitted, time: .standard) ?? ""
        if let active, selectedDate != nil, !active.topNodes.isEmpty {
            let summary = active.topNodes.prefix(3).map { "\($0.name) ↑\(ShortBytes.string($0.upload)) ↓\(ShortBytes.string($0.download))" }.joined(separator: " · ")
            footerCenter.stringValue = "\(active.timestamp.formatted(date: .omitted, time: .standard)) · \(summary)"
        } else {
            footerCenter.stringValue = String(localized: "Hover to inspect · Click chart to pin")
        }
    }

    private func renderRegionsAndGlobe() {
        let regions = model.regions
        let style = currentGlobeStyle
        stylePicker.configure(items: styleItems, selectedID: style == .map ? "map" : "globe", animated: isVisible && !reduceMotion)
        resetGlobeBtn.isHidden = (selectedRegionCode == nil)

        globeContainer.apply(
            regions: regions,
            style: style,
            selectedRegionCode: selectedRegionCode,
            resetToken: globeResetToken,
            isDark: isDark,
            reduceMotion: reduceMotion,
            isVisible: isVisible
        )

        guard regions != lastRegionsRendered || selectedRegionCode != lastSelectedRegionRendered else { return }
        lastRegionsRendered = regions
        lastSelectedRegionRendered = selectedRegionCode

        let onlineRegions = regions.filter(\.hasOnline).count
        let k4Text = "\(regions.count)"
        if k4Text != lastKPI4Text {
            let animateLive = isVisible && !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let hadPrior = !lastKPI4Text.isEmpty
            lastKPI4Text = k4Text
            kpi4Value.rxSetNumericText(k4Text, animated: animateLive && hadPrior)
        }
        kpi4Unit.stringValue = regions.count == 1 ? String(localized: "region") : String(localized: "regions")
        kpi4Active.rxSetNumericText(String(localized: "\(onlineRegions) active"), animated: isVisible && !reduceMotion)
        kpi4EmptyLabel.isHidden = !regions.isEmpty
        distPillsScroll.isHidden = regions.isEmpty
        distHintLabel.isHidden = !regions.isEmpty

        kpi4PillsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        distPillsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for region in regions {
            let kpiPill = makeLabel("\(region.flag) \(region.code)", font: .monospacedSystemFont(ofSize: 10, weight: .semibold), color: region.hasOnline ? DashboardPalette.ink(isDark: isDark) : DashboardPalette.inkTertiary(isDark: isDark))
            kpiPill.wantsLayer = true
            kpiPill.layer?.backgroundColor = DashboardPalette.surfaceSunken(isDark: isDark).cgColor
            kpiPill.layer?.cornerRadius = 9
            kpi4PillsStack.addArrangedSubview(kpiPill)

            let selected = (region.code == selectedRegionCode)
            let btn = RXNativeButton(
                title: "\(region.flag) \(region.displayName)  \(region.onlineCount)/\(region.totalCount)",
                style: selected ? .tonal : .secondary,
                size: .mini,
                target: self,
                action: #selector(onRegionPillClicked(_:))
            )
            btn.customHeight = 22
            if selected {
                btn.customTint = DashboardPalette.series2(isDark: isDark)
            }
            btn.identifier = NSUserInterfaceItemIdentifier(region.code)
            distPillsStack.addArrangedSubview(btn)
        }
    }

    private func toggleRegionSelection(_ code: String) {
        selectedRegionCode = (selectedRegionCode == code) ? nil : code
        renderRegionsAndGlobe()
    }

    @objc private func onRegionPillClicked(_ sender: NSButton) {
        guard let code = sender.identifier?.rawValue else { return }
        toggleRegionSelection(code)
    }

    @objc private func onResetGlobe() {
        selectedRegionCode = nil
        globeResetToken += 1
        renderRegionsAndGlobe()
    }

    @objc private func onWindowChanged() {
        let idx = windowPopup.indexOfSelectedItem
        if idx >= 0, idx < HomeFleetOverviewModel.TimeWindow.allCases.count {
            timeWindow = HomeFleetOverviewModel.TimeWindow.allCases[idx]
            renderMetricsAndChart()
        }
    }

    @objc private func onUnpin() {
        pinnedSnapshotID = nil
        renderMetricsAndChart()
    }
}
