//
//  MobileHomeOverviewDashboard.swift
//  TamioMobile
//
//  Pure UIKit Fleet Overview Dashboard for iPhone & iPad:
//  - 4 adaptive KPI cards (2x2 on iPhone, 4-up on wide iPad) with CoreGraphics
//    `UIKitUsageBarView` and `UIKitSparklineView`
//  - Node Distribution card (`RXMailCategoryPickerView`, reset button, clickable region
//    pills, and hosted `MobileHomeGlobeMapView`)
//  - Live Network card with CoreGraphics `UIKitLiveNetworkChartView`, pan scrub,
//    tap-to-pin, and native `UIMenu` time-window selector
//

import Combine
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import UIKit

/// Shared `HomeFleetOverviewModel` lives in `MachineStatusView`.
typealias MobileFleetOverviewModel = HomeFleetOverviewModel

// MARK: - Thin SwiftUI Bridge (for iOS HomeView.swift)

struct MobileHomeOverviewDashboard: View {
    static let enabledKey = "sb.moe.tamio.homeOverviewDashboardEnabled"

    let machines: [RDMachine]
    let fleetSize: Int
    let sessions: [MonitorSession]
    let isWide: Bool

    @StateObject private var model = MobileFleetOverviewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeTabActive) private var isHomeTabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inViewport = true

    private var isVisible: Bool { inViewport && isHomeTabActive && scenePhase == .active }

    var body: some View {
        let host = MobileHomeOverviewDashboardHost(
            model: model,
            totalMachines: machines.count,
            fleetSize: fleetSize,
            isWide: isWide,
            isVisible: isVisible,
            reduceMotion: reduceMotion
        )
        Group {
            if #available(iOS 18.0, *) {
                host.onScrollVisibilityChange(threshold: 0.05) { inViewport = $0 }
            } else {
                host.onGeometryChange(for: Bool.self) { proxy in
                    guard let viewport = proxy.bounds(of: .scrollView) else { return true }
                    return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
                } action: { inViewport = $0 }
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

private struct MobileHomeOverviewDashboardHost: UIViewRepresentable {
    let model: MobileFleetOverviewModel
    let totalMachines: Int
    let fleetSize: Int
    let isWide: Bool
    let isVisible: Bool
    let reduceMotion: Bool

    func makeUIView(context _: Context) -> MobileHomeOverviewDashboardUIView {
        let view = MobileHomeOverviewDashboardUIView(model: model)
        view.apply(
            totalMachines: totalMachines,
            fleetSize: fleetSize,
            isWide: isWide,
            isVisible: isVisible,
            reduceMotion: reduceMotion
        )
        return view
    }

    func updateUIView(_ uiView: MobileHomeOverviewDashboardUIView, context _: Context) {
        uiView.apply(
            totalMachines: totalMachines,
            fleetSize: fleetSize,
            isWide: isWide,
            isVisible: isVisible,
            reduceMotion: reduceMotion
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MobileHomeOverviewDashboardUIView, context _: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 1 else {
            return nil
        }
        return CGSize(width: width, height: uiView.fittingHeight(for: width))
    }

    static func dismantleUIView(_ uiView: MobileHomeOverviewDashboardUIView, coordinator _: ()) {
        uiView.teardown()
    }
}

// MARK: - CoreGraphics UIKit Mini Visualizations

private final class UIKitUsageBarView: UIView {
    private var fraction: Double = 0
    private var fillColor: UIColor = RXNativeColor.success
    private var motionActive = false
    private let fillLayer = CALayer()
    private let sheenLayer = CAGradientLayer()

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 6) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemGroupedBackground
        layer.cornerRadius = 3
        layer.cornerCurve = .continuous
        clipsToBounds = true

        fillLayer.cornerRadius = 3
        fillLayer.masksToBounds = true
        layer.addSublayer(fillLayer)

        sheenLayer.colors = [
            UIColor.white.withAlphaComponent(0.0).cgColor,
            UIColor.white.withAlphaComponent(0.45).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor,
        ]
        sheenLayer.startPoint = CGPoint(x: 0, y: 0.5)
        sheenLayer.endPoint = CGPoint(x: 1, y: 0.5)
        fillLayer.addSublayer(sheenLayer)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.fillLayer.backgroundColor = view.fillColor.resolvedColor(with: view.traitCollection).cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        fillLayer.cornerRadius = bounds.height * 0.5
        applyFillFrame(animated: false)
        syncSheen()
    }

    func update(fraction: Double, color: UIColor, motionActive: Bool) {
        self.fraction = max(0, min(1, fraction))
        fillColor = color
        self.motionActive = motionActive
        fillLayer.backgroundColor = color.resolvedColor(with: traitCollection).cgColor
        applyFillFrame(animated: motionActive)
        syncSheen()
    }

    private func applyFillFrame(animated: Bool) {
        let w = fraction > 0.005 ? min(bounds.width, max(bounds.height, bounds.width * CGFloat(fraction))) : 0
        let target = CGRect(x: 0, y: 0, width: w, height: bounds.height)
        if animated, bounds.width > 1 {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.42)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            fillLayer.frame = target
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.frame = target
            CATransaction.commit()
        }
    }

    private func syncSheen() {
        sheenLayer.removeAllAnimations()
        let fillW = fillLayer.frame.width
        guard motionActive, fillW > 18 else {
            sheenLayer.opacity = 0
            return
        }
        sheenLayer.opacity = 1
        let bandW = max(24, fillW * 0.45)
        sheenLayer.frame = CGRect(x: -bandW, y: 0, width: bandW, height: bounds.height)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bandW * 0.5
        sweep.toValue = fillW + bandW * 0.5
        sweep.duration = 2.4
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheenLayer.add(sweep, forKey: "sheen")
    }
}

private final class UIKitSparklineView: UIView {
    private var values: [Double] = []
    private var lineColor: UIColor = RXNativeColor.accent
    private var motionActive = false
    private let haloLayer = CAShapeLayer()
    private var lastDotCenter: CGPoint?

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 22) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        haloLayer.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        haloLayer.path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 10, height: 10)).cgPath
        haloLayer.fillColor = UIColor.clear.cgColor
        haloLayer.lineWidth = 1.4
        haloLayer.opacity = 0
        layer.addSublayer(haloLayer)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(values: [Double], color: UIColor, motionActive: Bool) {
        self.values = values
        lineColor = color
        self.motionActive = motionActive
        setNeedsDisplay()
        syncHalo()
    }

    private func syncHalo() {
        haloLayer.removeAllAnimations()
        guard motionActive, let center = lastDotCenter else {
            haloLayer.opacity = 0
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haloLayer.position = center
        haloLayer.strokeColor = lineColor.withAlphaComponent(0.6).resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.55
        scale.toValue = 1.75
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.85
        opacity.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 1.8
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        haloLayer.add(group, forKey: "pulse")
    }

    override func draw(_: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 4, bounds.height > 4 else { return }
        let h = bounds.height
        let w = bounds.width

        ctx.setStrokeColor(UIColor.separator.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 0, y: h - 1))
        ctx.addLine(to: CGPoint(x: w, y: h - 1))
        ctx.strokePath()

        guard !values.isEmpty else {
            lastDotCenter = nil
            haloLayer.opacity = 0
            return
        }
        let padTop: CGFloat = 4
        let padBottom: CGFloat = 3
        let usableH = max(1, h - padTop - padBottom)
        let resolved = lineColor.resolvedColor(with: traitCollection)

        if values.count == 1 {
            let y = h - padBottom - CGFloat(max(0, min(100, values[0])) / 100.0) * usableH
            let pt = CGPoint(x: w - 4, y: y)
            lastDotCenter = pt
            ctx.setFillColor(resolved.cgColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5))
            DispatchQueue.main.async { [weak self] in self?.syncHalo() }
            return
        }

        let stepX = (w - 4) / CGFloat(max(1, values.count - 1))
        let line = CGMutablePath()
        let area = CGMutablePath()
        var last = CGPoint.zero
        for (i, raw) in values.enumerated() {
            let p = CGPoint(x: CGFloat(i) * stepX, y: h - padBottom - CGFloat(max(0, min(100, raw)) / 100.0) * usableH)
            if i == 0 {
                line.move(to: p)
                area.move(to: CGPoint(x: p.x, y: h))
                area.addLine(to: p)
            } else {
                line.addLine(to: p)
                area.addLine(to: p)
            }
            last = p
        }
        area.addLine(to: CGPoint(x: last.x, y: h))
        area.closeSubpath()

        ctx.saveGState()
        ctx.addPath(area)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [resolved.withAlphaComponent(0.24).cgColor, resolved.withAlphaComponent(0.01).cgColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        }
        ctx.restoreGState()

        ctx.addPath(line)
        ctx.setStrokeColor(resolved.cgColor)
        ctx.setLineWidth(1.65)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        ctx.setFillColor(resolved.cgColor)
        ctx.fillEllipse(in: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5))
        lastDotCenter = last
        DispatchQueue.main.async { [weak self] in self?.syncHalo() }
    }
}

private final class UIKitLiveNetworkChartView: UIView {
    var onScrubDate: ((Date?) -> Void)?
    var onTapPin: (() -> Void)?

    private var series: [HomeFleetOverviewModel.Snapshot] = []
    private var selectedDate: Date?
    private var yMax: Double = 1024
    private var motionActive = false
    private let upHalo = CAShapeLayer()
    private let downHalo = CAShapeLayer()
    private var lastUpPoint: CGPoint?
    private var lastDownPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(pan)
        addGestureRecognizer(tap)
        for halo in [upHalo, downHalo] {
            halo.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
            halo.path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 12, height: 12)).cgPath
            halo.fillColor = UIColor.clear.cgColor
            halo.lineWidth = 1.5
            halo.opacity = 0
            layer.addSublayer(halo)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(series: [HomeFleetOverviewModel.Snapshot], selectedDate: Date?, yMax: Double, motionActive: Bool) {
        self.series = series
        self.selectedDate = selectedDate
        self.yMax = max(1024, yMax)
        self.motionActive = motionActive
        setNeedsDisplay()
    }

    private func syncHalos() {
        let pairs: [(CAShapeLayer, CGPoint?, UIColor)] = [
            (upHalo, lastUpPoint, RXNativeColor.series2),
            (downHalo, lastDownPoint, RXNativeColor.accent),
        ]
        for (halo, pt, color) in pairs {
            halo.removeAllAnimations()
            guard motionActive, selectedDate == nil, let pt else {
                halo.opacity = 0
                continue
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            halo.position = pt
            halo.strokeColor = color.withAlphaComponent(0.6).resolvedColor(with: traitCollection).cgColor
            CATransaction.commit()

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.5
            scale.toValue = 1.65
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.8
            opacity.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = 1.9
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            halo.add(group, forKey: "pulse")
        }
    }

    private func plotRect(leftMargin: CGFloat = 56) -> CGRect {
        CGRect(x: leftMargin, y: 10, width: max(1, bounds.width - leftMargin - 8), height: max(1, bounds.height - 20))
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard series.count >= 2, let first = series.first?.timestamp, let last = series.last?.timestamp else { return }
        switch gesture.state {
        case .began, .changed:
            let x = gesture.location(in: self).x
            let tickAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)]
            let maxW = [0.0, 0.5, 1.0].map { ("\(ShortBytes.string(yMax * $0))/s" as NSString).size(withAttributes: tickAttrs).width }.max() ?? 46
            let plot = plotRect(leftMargin: max(48, ceil(maxW) + 8))
            let frac = max(0, min(1, Double((x - plot.minX) / plot.width)))
            onScrubDate?(first.addingTimeInterval(max(0.001, last.timeIntervalSince(first)) * frac))
        default:
            onScrubDate?(nil)
        }
    }

    @objc private func handleTap() {
        guard series.count >= 2 else { return }
        onTapPin?()
    }

    override func draw(_: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 80, bounds.height > 40 else { return }

        if series.count < 2 {
            lastUpPoint = nil
            lastDownPoint = nil
            DispatchQueue.main.async { [weak self] in self?.syncHalos() }
            let msg = String(localized: "Collecting aggregated fleet network samples…") as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.preferredFont(forTextStyle: .caption1),
                .foregroundColor: UIColor.secondaryLabel,
            ]
            let sz = msg.size(withAttributes: attrs)
            msg.draw(at: CGPoint(x: (bounds.width - sz.width) * 0.5, y: (bounds.height - sz.height) * 0.5), withAttributes: attrs)
            return
        }

        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: UIColor.tertiaryLabel.resolvedColor(with: traitCollection),
        ]
        let tickLabels = [0.0, 0.5, 1.0].map { "\(ShortBytes.string(yMax * $0))/s" }
        let maxW = tickLabels.map { ($0 as NSString).size(withAttributes: tickAttrs).width }.max() ?? 46
        let plot = plotRect(leftMargin: max(48, ceil(maxW) + 8))

        for (i, tick) in [0.0, 0.5, 1.0].enumerated() {
            let y = plot.maxY - CGFloat(tick) * plot.height
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.separator.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(0.5)
            ctx.setLineDash(phase: 0, lengths: [3, 4])
            ctx.move(to: CGPoint(x: plot.minX, y: y))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
            ctx.strokePath()
            ctx.restoreGState()

            let lbl = tickLabels[i] as NSString
            let sz = lbl.size(withAttributes: tickAttrs)
            lbl.draw(at: CGPoint(x: max(0, plot.minX - sz.width - 5), y: y - sz.height * 0.5), withAttributes: tickAttrs)
        }

        let firstTime = series.first!.timestamp
        let span = max(0.001, series.last!.timestamp.timeIntervalSince(firstTime))

        @discardableResult
        func drawSeries(_ key: (HomeFleetOverviewModel.Snapshot) -> Double, color: UIColor) -> CGPoint {
            let line = CGMutablePath()
            let area = CGMutablePath()
            var last = CGPoint.zero
            for (i, snap) in series.enumerated() {
                let tx = snap.timestamp.timeIntervalSince(firstTime) / span
                let ty = max(0, min(1, key(snap) / yMax))
                let p = CGPoint(x: plot.minX + CGFloat(tx) * plot.width, y: plot.maxY - CGFloat(ty) * plot.height)
                if i == 0 {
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

            let resolved = color.resolvedColor(with: traitCollection)
            ctx.saveGState()
            ctx.addPath(area)
            ctx.clip()
            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [resolved.withAlphaComponent(0.22).cgColor, resolved.withAlphaComponent(0.01).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: plot.minY), end: CGPoint(x: 0, y: plot.maxY), options: [])
            }
            ctx.restoreGState()

            ctx.addPath(line)
            ctx.setStrokeColor(resolved.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()

            ctx.setFillColor(resolved.cgColor)
            ctx.fillEllipse(in: CGRect(x: last.x - 2.75, y: last.y - 2.75, width: 5.5, height: 5.5))
            return last
        }

        lastUpPoint = drawSeries(\.uploadBytesPerSec, color: RXNativeColor.series2)
        lastDownPoint = drawSeries(\.downloadBytesPerSec, color: RXNativeColor.accent)
        DispatchQueue.main.async { [weak self] in self?.syncHalos() }

        if let selectedDate {
            let tx = max(0, min(1, selectedDate.timeIntervalSince(firstTime) / span))
            let x = plot.minX + CGFloat(tx) * plot.width
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.secondaryLabel.withAlphaComponent(0.55).resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: CGPoint(x: x, y: plot.minY))
            ctx.addLine(to: CGPoint(x: x, y: plot.maxY))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

// MARK: - Main UIKit Dashboard View

@MainActor
final class MobileHomeOverviewDashboardUIView: UIView {
    private let model: MobileFleetOverviewModel
    private var cancellables = Set<AnyCancellable>()

    private var totalMachines = 0
    private var fleetSize = 0
    private var isWide = false
    private var isVisible = true
    private var reduceMotion = false
    private var selectedRegionCode: String?
    private var globeResetToken = 0
    private var timeWindow: MobileFleetOverviewModel.TimeWindow = .seconds60
    private var scrubbedDate: Date?
    private var pinnedSnapshotID: Int?
    private var lastWideLayout: Bool?
    private var lastRegionsKey: [FleetRegionSummary] = []
    private var lastSelectedKey: String?
    private var lastGlobeStyle: HomeGlobeStyle?
    private var lastGlobeResetToken = -1
    private var lastGlobeVisible: Bool?

    private let rootStack = UIStackView()
    private let kpiContainer = UIStackView()
    private let row2Stack = UIStackView()

    // KPI Cards
    private let kpi1 = MobileDashboardCard()
    private let kpi2 = MobileDashboardCard()
    private let kpi3 = MobileDashboardCard()
    private let kpi4 = MobileDashboardCard()

    private let kpi1Dot = UIView()
    private let kpi1Halo = CAShapeLayer()
    private var hasAnimatedEntrance = false
    private let kpi1Val = UILabel()
    private let kpi1Total = UILabel()
    private let kpi1Heartbeat = UILabel()
    private let kpi1Bar = UIKitUsageBarView()

    private let kpi2Cores = UILabel()
    private let kpi2Val = UILabel()
    private let kpi2Spark = UIKitSparklineView()

    private let kpi3Val = UILabel()
    private let kpi3Bytes = UILabel()
    private let kpi3Spark = UIKitSparklineView()

    private let kpi4Count = UILabel()
    private let kpi4Active = UILabel()
    private let kpi4Pills = UIStackView()

    // Distribution Card
    private let distCard = MobileDashboardCard(interactiveContent: true)
    private let resetGlobeBtn = UIButton(type: .system)
    private let stylePicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let styleItems: [RXMailPickerItem] = [
        RXMailPickerItem(id: "globe", title: String(localized: "3D Globe"), systemImage: "globe.asia.australia.fill", tint: .systemBlue),
        RXMailPickerItem(id: "map", title: String(localized: "Map"), systemImage: "map.fill", tint: .systemGreen),
    ]
    private let globeSlot = UIView()
    private var globeMapView: MobileHomeGlobeMapUIView?
    private var globeHeightConstraint: NSLayoutConstraint?
    private let distPillsStack = UIStackView()
    private let distHintLabel = UILabel()

    // Network Card
    private let netCard = MobileDashboardCard(interactiveContent: true)
    private let unpinBtn = UIButton(type: .system)
    private let windowBtn = UIButton(type: .system)
    private let upVal = UILabel()
    private let downVal = UILabel()
    private let peakLbl = UILabel()
    private let netChart = UIKitLiveNetworkChartView()
    private var netChartHeightConstraint: NSLayoutConstraint?
    private let footerStart = UILabel()
    private let footerEnd = UILabel()
    private var lastMeasuredWidth: CGFloat = 0

    init(model: MobileFleetOverviewModel) {
        self.model = model
        super.init(frame: .zero)
        setupHierarchy()
        bindModel()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func fittingHeight(for width: CGFloat) -> CGFloat {
        let targetWidth = max(1, width)
        let distCardWidth = isWide ? max(1, (targetWidth - 10) * 0.5) : targetWidth
        distHintLabel.preferredMaxLayoutWidth = max(1, distCardWidth - 26)
        // Measure rootStack instead of self so Auto Layout never re-enters intrinsicContentSize.
        let size = rootStack.systemLayoutSizeFitting(
            CGSize(width: targetWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        return ceil(size.height)
    }

    override var intrinsicContentSize: CGSize {
        let fallbackWidth = max(1, (window?.bounds.width ?? 393) - 32)
        let width = bounds.width > 1 ? bounds.width : fallbackWidth
        return CGSize(width: UIView.noIntrinsicMetric, height: fittingHeight(for: width))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 1, abs(bounds.width - lastMeasuredWidth) > 0.5 {
            lastMeasuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    func apply(totalMachines: Int, fleetSize: Int, isWide: Bool, isVisible: Bool, reduceMotion: Bool) {
        let becameVisible = isVisible && !self.isVisible
        self.totalMachines = totalMachines
        self.fleetSize = fleetSize
        self.isWide = isWide
        self.isVisible = isVisible
        self.reduceMotion = reduceMotion
        updateResponsiveLayout()
        renderAll()
        if isVisible, !hasAnimatedEntrance || becameVisible {
            hasAnimatedEntrance = true
            playEntranceChoreography()
        }
        syncAmbientMotion()
    }

    func teardown() {
        cancellables.removeAll()
        kpi1Halo.removeAllAnimations()
        for card in [kpi1, kpi2, kpi3, kpi4, distCard, netCard] {
            card.setAmbientActive(false)
        }
    }

    private var motionActive: Bool {
        isVisible && !reduceMotion
    }

    private func playEntranceChoreography() {
        guard !reduceMotion else { return }
        let items: [UIView] = [kpi1, kpi2, kpi3, kpi4, distCard, netCard]
        for (idx, view) in items.enumerated() {
            view.alpha = 1
            view.transform = CGAffineTransform(translationX: 0, y: 14).scaledBy(x: 0.97, y: 0.97)
            UIView.animate(
                withDuration: 0.46,
                delay: Double(idx) * 0.045,
                usingSpringWithDamping: 0.80,
                initialSpringVelocity: 0.35,
                options: [.allowUserInteraction]
            ) {
                view.transform = .identity
            }
        }
    }

    private func syncAmbientMotion() {
        let active = motionActive
        let latest = model.snapshots.last
        let online = min(totalMachines, latest?.onlineCount ?? 0)
        let allOnline = totalMachines > 0 && online == totalMachines
        let statusTint: UIColor = allOnline ? RXNativeColor.success : (online > 0 ? RXNativeColor.warning : RXNativeColor.danger)

        kpi1Halo.removeAllAnimations()
        if active, online > 0 {
            kpi1Halo.strokeColor = statusTint.withAlphaComponent(0.6).resolvedColor(with: traitCollection).cgColor
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.8
            scale.toValue = 2.3
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.8
            opacity.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = 1.65
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            kpi1Halo.add(group, forKey: "sonar")
        } else {
            kpi1Halo.opacity = 0
        }

        kpi1.setAmbientTint(statusTint, active: active)
        kpi2.setAmbientTint(RXNativeColor.usage(latest?.avgCPU ?? 0, base: RXNativeColor.accent), active: active)
        kpi3.setAmbientTint(RXNativeColor.usage(latest?.memoryPercent ?? 0, base: RXNativeColor.series2), active: active)
        kpi4.setAmbientTint(RXNativeColor.series2, active: active)
    }

    private func animateTextChange(_ label: UILabel, to text: String) {
        label.rxSetNumericText(text, animated: motionActive)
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
        rootStack.axis = .vertical
        rootStack.spacing = 10
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        kpiContainer.axis = .vertical
        kpiContainer.spacing = 10
        row2Stack.spacing = 10
        rootStack.addArrangedSubview(kpiContainer)
        rootStack.addArrangedSubview(row2Stack)

        buildKPIs()
        buildDistributionCard()
        buildNetworkCard()
        row2Stack.addArrangedSubview(distCard)
        row2Stack.addArrangedSubview(netCard)
    }

    private func makeCaption(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .preferredFont(forTextStyle: .caption2).withWeight(.semibold)
        l.textColor = .secondaryLabel
        l.setContentCompressionResistancePriority(.required, for: .vertical)
        return l
    }

    private func buildKPIs() {
        // KPI 1: Online Nodes
        let dotHolder = UIView()
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dotHolder.widthAnchor.constraint(equalToConstant: 10), dotHolder.heightAnchor.constraint(equalToConstant: 10)])
        kpi1Halo.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        kpi1Halo.path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 8, height: 8)).cgPath
        kpi1Halo.fillColor = UIColor.clear.cgColor
        kpi1Halo.lineWidth = 1.4
        kpi1Halo.opacity = 0
        dotHolder.layer.addSublayer(kpi1Halo)

        kpi1Dot.layer.cornerRadius = 3
        kpi1Dot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(kpi1Dot)
        NSLayoutConstraint.activate([
            kpi1Dot.widthAnchor.constraint(equalToConstant: 6),
            kpi1Dot.heightAnchor.constraint(equalToConstant: 6),
            kpi1Dot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            kpi1Dot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])
        let k1Top = UIStackView(arrangedSubviews: [makeCaption(String(localized: "Online Nodes")), UIView(), dotHolder])
        k1Top.alignment = .center
        kpi1Val.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        kpi1Total.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        kpi1Total.textColor = .tertiaryLabel
        let k1ValRow = UIStackView(arrangedSubviews: [kpi1Val, kpi1Total, UIView()])
        k1ValRow.spacing = 3
        k1ValRow.alignment = .firstBaseline
        kpi1Heartbeat.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        kpi1Heartbeat.textColor = .secondaryLabel
        kpi1Heartbeat.setContentCompressionResistancePriority(.required, for: .vertical)
        kpi1.embed(axis: .vertical, views: [k1Top, k1ValRow, UIView(), kpi1Heartbeat, kpi1Bar], spacing: 4)

        // KPI 2: CPU
        kpi2Cores.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        kpi2Cores.textColor = .tertiaryLabel
        let k2Top = UIStackView(arrangedSubviews: [makeCaption(String(localized: "Average CPU")), UIView(), kpi2Cores])
        kpi2Val.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        kpi2.embed(axis: .vertical, views: [k2Top, kpi2Val, UIView(), kpi2Spark], spacing: 4)

        // KPI 3: Memory
        kpi3Val.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        kpi3Val.setContentCompressionResistancePriority(.required, for: .vertical)
        kpi3Bytes.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        kpi3Bytes.textColor = .tertiaryLabel
        kpi3Bytes.setContentCompressionResistancePriority(.required, for: .vertical)
        kpi3Bytes.setContentHuggingPriority(.required, for: .vertical)
        kpi3.embed(axis: .vertical, views: [makeCaption(String(localized: "Memory Usage")), kpi3Val, kpi3Bytes, UIView(), kpi3Spark], spacing: 3)

        // KPI 4: Regions
        kpi4Active.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        kpi4Active.textColor = .tertiaryLabel
        let k4Top = UIStackView(arrangedSubviews: [makeCaption(String(localized: "Regions")), UIView(), kpi4Active])
        kpi4Count.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        kpi4Pills.axis = .horizontal
        kpi4Pills.spacing = 5
        let pScroll = UIScrollView()
        pScroll.showsHorizontalScrollIndicator = false
        kpi4Pills.translatesAutoresizingMaskIntoConstraints = false
        pScroll.addSubview(kpi4Pills)
        NSLayoutConstraint.activate([
            pScroll.heightAnchor.constraint(equalToConstant: 20),
            kpi4Pills.leadingAnchor.constraint(equalTo: pScroll.contentLayoutGuide.leadingAnchor),
            kpi4Pills.trailingAnchor.constraint(equalTo: pScroll.contentLayoutGuide.trailingAnchor),
            kpi4Pills.topAnchor.constraint(equalTo: pScroll.contentLayoutGuide.topAnchor),
            kpi4Pills.bottomAnchor.constraint(equalTo: pScroll.contentLayoutGuide.bottomAnchor),
        ])
        kpi4.embed(axis: .vertical, views: [k4Top, kpi4Count, UIView(), pScroll], spacing: 4)

        for card in [kpi1, kpi2, kpi3, kpi4] {
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 114).isActive = true
        }
    }

    private func buildDistributionCard() {
        let title = UILabel()
        title.text = String(localized: "Node Distribution")
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.setContentCompressionResistancePriority(.required, for: .vertical)
        title.setContentHuggingPriority(.required, for: .vertical)

        resetGlobeBtn.setImage(UIImage(systemName: "arrow.counterclockwise"), for: .normal)
        resetGlobeBtn.addTarget(self, action: #selector(onResetGlobe), for: .touchUpInside)
        resetGlobeBtn.isHidden = true

        stylePicker.onSelect = { [weak self] id in
            guard let self else { return }
            HapticsPreference.impact()
            let next: HomeGlobeStyle = (id == "map") ? .map : .globe
            UserDefaults.standard.set(next.rawValue, forKey: HomeGlobeStyle.storageKey)
            self.renderRegionsAndGlobe()
        }
        stylePicker.configure(items: styleItems, selectedID: currentGlobeStyle == .map ? "map" : "globe", animated: false)

        let header = UIStackView(arrangedSubviews: [title, UIView(), resetGlobeBtn, stylePicker])
        header.alignment = .center
        header.spacing = 8
        header.setContentCompressionResistancePriority(.required, for: .vertical)
        header.setContentHuggingPriority(.required, for: .vertical)

        let gh = globeSlot.heightAnchor.constraint(equalToConstant: 226)
        gh.isActive = true
        globeHeightConstraint = gh

        distPillsStack.axis = .horizontal
        distPillsStack.spacing = 6
        let pillScroll = UIScrollView()
        pillScroll.showsHorizontalScrollIndicator = false
        distPillsStack.translatesAutoresizingMaskIntoConstraints = false
        pillScroll.addSubview(distPillsStack)
        NSLayoutConstraint.activate([
            pillScroll.heightAnchor.constraint(equalToConstant: 28),
            distPillsStack.leadingAnchor.constraint(equalTo: pillScroll.contentLayoutGuide.leadingAnchor),
            distPillsStack.trailingAnchor.constraint(equalTo: pillScroll.contentLayoutGuide.trailingAnchor),
            distPillsStack.topAnchor.constraint(equalTo: pillScroll.contentLayoutGuide.topAnchor),
            distPillsStack.bottomAnchor.constraint(equalTo: pillScroll.contentLayoutGuide.bottomAnchor),
        ])

        distHintLabel.text = String(localized: "Prefix server names with a country code like JP, SG, HK, or US to plot them on the globe.")
        distHintLabel.font = .preferredFont(forTextStyle: .caption2)
        distHintLabel.textColor = .tertiaryLabel
        distHintLabel.numberOfLines = 0
        distHintLabel.lineBreakMode = .byWordWrapping
        distHintLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        distCard.embed(axis: .vertical, views: [header, globeSlot, pillScroll, distHintLabel], spacing: 10)
    }

    private func buildNetworkCard() {
        let title = UILabel()
        title.text = String(localized: "Live Network")
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.setContentCompressionResistancePriority(.required, for: .vertical)
        title.setContentHuggingPriority(.required, for: .vertical)

        unpinBtn.setTitle(String(localized: "Unpin"), for: .normal)
        unpinBtn.titleLabel?.font = .preferredFont(forTextStyle: .caption2).withWeight(.medium)
        unpinBtn.setContentCompressionResistancePriority(.required, for: .vertical)
        unpinBtn.addTarget(self, action: #selector(onUnpin), for: .touchUpInside)
        unpinBtn.isHidden = true

        windowBtn.showsMenuAsPrimaryAction = true
        windowBtn.titleLabel?.font = .preferredFont(forTextStyle: .caption2).withWeight(.medium)
        windowBtn.setContentCompressionResistancePriority(.required, for: .vertical)
        rebuildWindowMenu()

        let header = UIStackView(arrangedSubviews: [title, UIView(), unpinBtn, windowBtn])
        header.alignment = .center
        header.spacing = 8
        header.setContentCompressionResistancePriority(.required, for: .vertical)
        header.setContentHuggingPriority(.required, for: .vertical)

        upVal.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        upVal.setContentCompressionResistancePriority(.required, for: .vertical)
        downVal.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        downVal.setContentCompressionResistancePriority(.required, for: .vertical)
        peakLbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        peakLbl.textColor = .tertiaryLabel
        peakLbl.setContentCompressionResistancePriority(.required, for: .vertical)

        let upStack = UIStackView(arrangedSubviews: [makeCaption(String(localized: "Upload")), upVal])
        upStack.axis = .vertical
        upStack.spacing = 2
        let downStack = UIStackView(arrangedSubviews: [makeCaption(String(localized: "Download")), downVal])
        downStack.axis = .vertical
        downStack.spacing = 2
        let statsRow = UIStackView(arrangedSubviews: [upStack, downStack, UIView(), peakLbl])
        statsRow.alignment = .center
        statsRow.spacing = 16
        statsRow.setContentCompressionResistancePriority(.required, for: .vertical)

        let ch = netChart.heightAnchor.constraint(equalToConstant: 152)
        ch.isActive = true
        netChartHeightConstraint = ch

        netChart.onScrubDate = { [weak self] date in
            guard let self, self.pinnedSnapshotID == nil else { return }
            self.scrubbedDate = date
            self.renderMetricsAndChart()
        }
        netChart.onTapPin = { [weak self] in
            guard let self else { return }
            let series = self.model.snapshots(in: self.timeWindow)
            if let snap = self.activeSnapshot(in: series) {
                HapticsPreference.impact()
                self.pinnedSnapshotID = (self.pinnedSnapshotID == snap.id) ? nil : snap.id
                self.renderMetricsAndChart()
            }
        }

        footerStart.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        footerStart.textColor = .tertiaryLabel
        footerStart.setContentCompressionResistancePriority(.required, for: .vertical)
        footerEnd.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        footerEnd.textColor = .tertiaryLabel
        footerEnd.setContentCompressionResistancePriority(.required, for: .vertical)
        let footer = UIStackView(arrangedSubviews: [footerStart, UIView(), footerEnd])
        footer.setContentCompressionResistancePriority(.required, for: .vertical)
        footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 12).isActive = true

        netCard.embed(axis: .vertical, views: [header, statsRow, netChart, footer], spacing: 10)
    }

    private func rebuildWindowMenu() {
        windowBtn.setTitle(timeWindow.title, for: .normal)
        let actions = MobileFleetOverviewModel.TimeWindow.allCases.map { win in
            UIAction(title: win.title, state: win == timeWindow ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.timeWindow = win
                self.rebuildWindowMenu()
                self.renderMetricsAndChart()
            }
        }
        windowBtn.menu = UIMenu(children: actions)
    }

    private func updateResponsiveLayout() {
        guard lastWideLayout != isWide else { return }
        lastWideLayout = isWide

        kpiContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if isWide {
            let row = UIStackView(arrangedSubviews: [kpi1, kpi2, kpi3, kpi4])
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 10
            kpiContainer.addArrangedSubview(row)
        } else {
            let r1 = UIStackView(arrangedSubviews: [kpi1, kpi2])
            r1.axis = .horizontal
            r1.distribution = .fillEqually
            r1.spacing = 10
            let r2 = UIStackView(arrangedSubviews: [kpi3, kpi4])
            r2.axis = .horizontal
            r2.distribution = .fillEqually
            r2.spacing = 10
            kpiContainer.addArrangedSubview(r1)
            kpiContainer.addArrangedSubview(r2)
        }

        row2Stack.axis = isWide ? .horizontal : .vertical
        row2Stack.distribution = isWide ? .fillEqually : .fill
        globeHeightConstraint?.constant = isWide ? 242 : 226
        netChartHeightConstraint?.constant = isWide ? 184 : 152
        invalidateIntrinsicContentSize()
    }

    private func renderAll() {
        renderMetricsAndChart()
        renderHeartbeat()
        renderRegionsAndGlobe()
    }

    private func renderHeartbeat() {
        guard let last = model.lastHeartbeatAt, let sampledAt = model.snapshots.last?.timestamp else {
            kpi1Heartbeat.text = String(localized: "Waiting…")
            return
        }
        let secs = max(0, Int(sampledAt.timeIntervalSince(last)))
        kpi1Heartbeat.text = secs <= 1
            ? String(localized: "Updated just now")
            : String(localized: "Updated \(secs)s ago")
    }

    private func activeSnapshot(in series: [HomeFleetOverviewModel.Snapshot]) -> HomeFleetOverviewModel.Snapshot? {
        if let pinnedSnapshotID, let hit = series.first(where: { $0.id == pinnedSnapshotID }) {
            return hit
        }
        if let scrubbedDate {
            return series.min(by: { abs($0.timestamp.timeIntervalSince(scrubbedDate)) < abs($1.timestamp.timeIntervalSince(scrubbedDate)) })
        }
        return series.last ?? model.snapshots.last
    }

    private func renderMetricsAndChart() {
        let latest = model.snapshots.last
        let online = min(totalMachines, latest?.onlineCount ?? 0)
        let allOnline = totalMachines > 0 && online == totalMachines
        let statusTint: UIColor = allOnline ? RXNativeColor.success : (online > 0 ? RXNativeColor.warning : RXNativeColor.danger)

        let activeMotion = motionActive
        kpi1Dot.backgroundColor = statusTint
        animateTextChange(kpi1Val, to: "\(online)")
        animateTextChange(kpi1Total, to: "/ \(totalMachines)")
        kpi1Bar.update(fraction: totalMachines > 0 ? Double(online) / Double(totalMachines) : 0, color: statusTint, motionActive: activeMotion)

        let cpu = latest?.avgCPU ?? 0
        let cores = latest?.totalCores ?? 0
        animateTextChange(kpi2Cores, to: cores > 0 ? "\(cores)c" : "")
        animateTextChange(kpi2Val, to: "\(RXFormat.oneDecimal(cpu))%")
        kpi2Spark.update(values: model.snapshots.suffix(24).map(\.avgCPU), color: RXNativeColor.usage(cpu, base: RXNativeColor.accent), motionActive: activeMotion)

        let memPct = latest?.memoryPercent ?? 0
        let memTotal = latest?.memoryTotalBytes ?? 0
        animateTextChange(kpi3Val, to: "\(RXFormat.oneDecimal(memPct))%")
        animateTextChange(kpi3Bytes, to: memTotal > 0 ? "\(ShortBytes.string(latest?.memoryUsedBytes ?? 0)) / \(ShortBytes.string(memTotal))" : "")
        kpi3Spark.update(values: model.snapshots.suffix(24).map(\.memoryPercent), color: RXNativeColor.usage(memPct, base: RXNativeColor.series2), motionActive: activeMotion)

        let series = model.snapshots(in: timeWindow)
        let active = activeSnapshot(in: series)
        let peakRate = series.map { max($0.uploadBytesPerSec, $0.downloadBytesPerSec) }.max() ?? 0
        animateTextChange(upVal, to: "\(ShortBytes.string(active?.uploadBytesPerSec ?? 0))/s")
        animateTextChange(downVal, to: "\(ShortBytes.string(active?.downloadBytesPerSec ?? 0))/s")
        animateTextChange(peakLbl, to: String(localized: "Peak \(ShortBytes.string(peakRate))/s"))
        unpinBtn.isHidden = (pinnedSnapshotID == nil)

        let selectedDate: Date? = (scrubbedDate != nil || pinnedSnapshotID != nil) ? active?.timestamp : nil
        netChart.update(series: series, selectedDate: selectedDate, yMax: max(1024, peakRate * 1.2), motionActive: activeMotion)
        syncAmbientMotion()
        footerStart.text = series.first?.timestamp.formatted(date: .omitted, time: .standard) ?? ""
        footerEnd.text = series.last?.timestamp.formatted(date: .omitted, time: .standard) ?? ""
    }

    private func renderRegionsAndGlobe() {
        let regions = model.regions
        let style = currentGlobeStyle
        stylePicker.configure(items: styleItems, selectedID: style == .map ? "map" : "globe", animated: motionActive)
        resetGlobeBtn.isHidden = (selectedRegionCode == nil)

        let globeChanged = regions != lastRegionsKey
            || selectedRegionCode != lastSelectedKey
            || style != lastGlobeStyle
            || globeResetToken != lastGlobeResetToken
            || isVisible != lastGlobeVisible
        if globeChanged || globeMapView == nil {
            lastGlobeStyle = style
            lastGlobeResetToken = globeResetToken
            lastGlobeVisible = isVisible
            let view = globeMapView ?? {
                let v = MobileHomeGlobeMapUIView()
                v.onSelectRegion = { [weak self] code in
                    guard let self else { return }
                    self.selectedRegionCode = (self.selectedRegionCode == code) ? nil : code
                    self.renderRegionsAndGlobe()
                }
                v.translatesAutoresizingMaskIntoConstraints = false
                globeSlot.addSubview(v)
                NSLayoutConstraint.activate([
                    v.leadingAnchor.constraint(equalTo: globeSlot.leadingAnchor),
                    v.trailingAnchor.constraint(equalTo: globeSlot.trailingAnchor),
                    v.topAnchor.constraint(equalTo: globeSlot.topAnchor),
                    v.bottomAnchor.constraint(equalTo: globeSlot.bottomAnchor),
                ])
                globeMapView = v
                return v
            }()
            view.apply(
                regions: regions,
                style: style,
                selectedRegionCode: selectedRegionCode,
                resetToken: globeResetToken,
                isVisible: isVisible
            )
        }

        guard regions != lastRegionsKey || selectedRegionCode != lastSelectedKey else { return }
        lastRegionsKey = regions
        lastSelectedKey = selectedRegionCode

        let onlineCount = regions.filter(\.hasOnline).count
        animateTextChange(kpi4Count, to: "\(regions.count)")
        animateTextChange(kpi4Active, to: "\(onlineCount)/\(regions.count)")
        let shouldHideHint = !regions.isEmpty
        if distHintLabel.isHidden != shouldHideHint {
            distHintLabel.isHidden = shouldHideHint
            invalidateIntrinsicContentSize()
        }

        kpi4Pills.arrangedSubviews.forEach { $0.removeFromSuperview() }
        distPillsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for region in regions {
            let badge = UILabel()
            badge.text = " \(region.flag) \(region.code) "
            badge.font = .monospacedSystemFont(ofSize: 9.5, weight: .semibold)
            badge.textColor = region.hasOnline ? .label : .secondaryLabel
            badge.backgroundColor = .tertiarySystemGroupedBackground
            badge.layer.cornerRadius = 8
            badge.layer.masksToBounds = true
            kpi4Pills.addArrangedSubview(badge)

            let selected = (region.code == selectedRegionCode)
            let btn = UIButton(type: .system)
            var config = selected ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.rxGlass()
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 9, bottom: 4, trailing: 9)
            config.title = "\(region.flag) \(region.displayName) \(region.onlineCount)/\(region.totalCount)"
            if #available(iOS 26.0, *) {
                config.baseBackgroundColor = selected ? RXNativeColor.series2.withAlphaComponent(0.26) : nil
            } else {
                config.baseBackgroundColor = selected ? RXNativeColor.series2.withAlphaComponent(0.20) : .tertiarySystemGroupedBackground
            }
            config.baseForegroundColor = selected ? .label : .secondaryLabel
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .preferredFont(forTextStyle: .caption1).withWeight(selected ? .semibold : .medium)
                return out
            }
            btn.configuration = config
            btn.accessibilityIdentifier = region.code
            btn.addTarget(self, action: #selector(onRegionPillTapped(_:)), for: .touchUpInside)
            distPillsStack.addArrangedSubview(btn)
        }
    }

    @objc private func onRegionPillTapped(_ sender: UIButton) {
        guard let code = sender.accessibilityIdentifier else { return }
        HapticsPreference.impact()
        selectedRegionCode = (selectedRegionCode == code) ? nil : code
        renderRegionsAndGlobe()
    }

    @objc private func onResetGlobe() {
        HapticsPreference.impact()
        selectedRegionCode = nil
        globeResetToken += 1
        renderRegionsAndGlobe()
    }

    @objc private func onUnpin() {
        pinnedSnapshotID = nil
        renderMetricsAndChart()
    }
}

private final class MobileDashboardCard: UIControl {
    private let glass = RXGlassSurfaceView(style: .regular, cornerRadius: 18)
    private let ambientLayer = CAGradientLayer()
    private let interactiveContent: Bool
    private var ambientTint: UIColor = RXNativeColor.accent
    private var ambientActive = false

    init(interactiveContent: Bool = false) {
        self.interactiveContent = interactiveContent
        super.init(frame: .zero)
        backgroundColor = .clear
        // Static KPI cards bounce as a whole; cards hosting pickers, globe,
        // region pills, menus, or charts must pass touches through.
        glass.isUserInteractionEnabled = interactiveContent
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        ambientLayer.type = .radial
        ambientLayer.startPoint = CGPoint(x: 0.15, y: 0.1)
        ambientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        ambientLayer.opacity = 0
        glass.contentView.layer.insertSublayer(ambientLayer, at: 0)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: MobileDashboardCard, _) in
            view.applyAmbientColors()
        }
        if !interactiveContent {
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.glass.playGlintSweep(duration: 0.55)
                guard self.ambientActive else { return }
                UIView.animate(withDuration: 0.11, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                    self.transform = CGAffineTransform(scaleX: 0.968, y: 0.968)
                }
            }, for: [.touchDown, .touchDragEnter])
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0.5, options: [.allowUserInteraction]) {
                    self.transform = .identity
                }
            }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.frame = glass.contentView.bounds
        CATransaction.commit()
    }

    private func applyAmbientColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        // Neutral Apple HIG glass surface: keep tint clean on cards and express color in dots/bars/charts.
        glass.setGlassTint(nil)
        ambientLayer.colors = [
            UIColor.white.withAlphaComponent(isDark ? 0.05 : 0.24).resolvedColor(with: traitCollection).cgColor,
            UIColor.clear.cgColor,
        ]
    }

    func setAmbientTint(_ tint: UIColor, active: Bool) {
        ambientTint = tint
        ambientActive = active
        applyAmbientColors()
        setAmbientActive(active)
    }

    func setAmbientActive(_ active: Bool) {
        ambientLayer.removeAnimation(forKey: "breathe")
        ambientLayer.removeAnimation(forKey: "drift")
        guard active else {
            ambientLayer.opacity = 0
            return
        }
        ambientLayer.opacity = 1
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.55
        breathe.toValue = 1.0
        breathe.duration = 2.8
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ambientLayer.add(breathe, forKey: "breathe")

        let drift = CABasicAnimation(keyPath: "startPoint")
        drift.fromValue = CGPoint(x: 0.05, y: 0.05)
        drift.toValue = CGPoint(x: 0.45, y: 0.35)
        drift.duration = 4.6
        drift.autoreverses = true
        drift.repeatCount = .infinity
        drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ambientLayer.add(drift, forKey: "drift")
    }

    func embed(axis: NSLayoutConstraint.Axis, views: [UIView], spacing: CGFloat) {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = axis
        stack.spacing = spacing
        stack.isUserInteractionEnabled = interactiveContent
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 13),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -13),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -13),
        ])
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let traits = [UIFontDescriptor.TraitKey.weight: weight]
        let desc = fontDescriptor.addingAttributes([.traits: traits])
        return UIFont(descriptor: desc, size: pointSize)
    }
}
