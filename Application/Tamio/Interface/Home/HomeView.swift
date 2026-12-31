//
//  HomeView.swift
//  Tamio (macOS)
//
//  Redesigned compact, high-density server telemetry cards on macOS:
//  - Crisp header: live status dot, country flag, server title, OS + uptime
//    subtitle, and quick-action icon buttons (Terminal, Files, Monitor).
//  - Compact 3-column bar metrics: CPU, Memory (click to toggle Swap), Disk
//    with animated capsule bars and capacity captions.
//  - Rich single-line footer: live network ↑/↓ (click for cumulative totals),
//    process count, and 1·5·15m load averages.
//  - Animated connecting skeleton matching connected card geometry with zero shift.
//

import AppKit
import Combine
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

// MARK: - Home Card Style

private enum HomeCardStyle: String, CaseIterable, Identifiable {
    case standard
    case telemetry
    case compact
    case list

    static let storageKey = "sb.moe.tamio.homeCardStyle"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .standard: "Standard"
        case .telemetry: "Telemetry"
        case .compact: "Compact"
        case .list: "List"
        }
    }

    var systemImage: String {
        switch self {
        case .standard: "rectangle.grid.2x2"
        case .telemetry: "waveform.path.ecg.rectangle"
        case .compact: "square.grid.3x2"
        case .list: "list.bullet.below.rectangle"
        }
    }

    var helpText: String {
        switch self {
        case .standard: String(localized: "Standard Cards (Default)")
        case .telemetry: String(localized: "Telemetry Cards (Live Gauges & Sparkline)")
        case .compact: String(localized: "Compact Dense Grid")
        case .list: String(localized: "Horizontal List Overview")
        }
    }
}

struct HomeView: View {
    @State private var search = ""

    var body: some View {
        HomeContent(search: search)
            .pageChrome()
            .pageToolbar(
                primary: ToolbarAction("New Server", systemImage: "plus", primary: true) {
                    AppRouter.shared.presentNewServer = true
                },
                trailingMetrics: .group,
                search: ($search, "Search servers")
            ) {} trailing: {}
            .rxPlainToolbar {
                ToolbarItem(placement: .navigation) {
                    AlignedWithContent(margin: RX.Space.s4) { HomeGroupSwitcher() }
                }
            }
    }
}

private struct HomeContent: View {
    let search: String

    @EnvironmentObject var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared
    @ObservedObject private var filterStore = HomeGroupFilterStore.shared
    @ObservedObject private var displayStore = HomeDisplayStore.shared
    @StateObject private var orderWatcher = HomeLiveOrderWatcher()
    @AppStorage(HomeCardStyle.storageKey) private var cardStyleRaw: String = HomeCardStyle.standard.rawValue
    @AppStorage(HomeOverviewDashboard.enabledKey) private var showOverviewDashboard = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: RDMachine.ID?
    @State private var inspectorWidth: CGFloat = ServerInspector.width
    @State private var draggingMachineID: RDMachine.ID?
    @State private var dropTargetMachineID: RDMachine.ID?

    private var cardStyle: HomeCardStyle {
        HomeCardStyle(rawValue: cardStyleRaw) ?? .standard
    }

    static func inspectorWidth(forPage width: CGFloat) -> CGFloat {
        min(ServerInspector.width, max(300, width.rounded() - 320 - RX.Space.s4 * 2))
    }

    private var groupFilteredMachines: [RDMachine] {
        filterStore.selection.machines(in: store, search: search)
    }

    private func arrange(_ machines: [RDMachine]) -> (visible: [RDMachine], hiddenOfflineCount: Int) {
        _ = orderWatcher.revision
        return displayStore.arrange(
            machines,
            sessionLookup: { live.session(for: $0) },
            liveEnabled: live.isEnabled
        )
    }

    private func syncOrderWatcher() {
        let sessions = groupFilteredMachines.compactMap { live.session(for: $0.id) }
        let needsPhase = (displayStore.hideOffline && live.isEnabled) || displayStore.sortOrder.tracksSessionPhase
        let needsMetrics = live.isEnabled && displayStore.sortOrder.tracksLiveMetrics
        orderWatcher.bind(sessions: sessions, needsPhase: needsPhase, needsMetrics: needsMetrics)
    }

    var body: some View {
        let allMachines = store.machineGroup.machines
        let groupMachines = groupFilteredMachines
        let arrangedResult = arrange(groupMachines)
        let visibleIDs = arrangedResult.visible.map(\.id)
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                cardsGrid(allMachines: allMachines, groupMachines: groupMachines, arranged: arrangedResult)
                    .padding(.horizontal, RX.Space.s4)
                    .padding(.top, RX.Space.s2)
                    .padding(.bottom, RX.Space.s6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if let selection, store.machineGroup[selection].isNotPlaceholder() {
                ServerInspector(machine: selection) { self.selection = nil }
                    .frame(width: inspectorWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity)
                        .animation(.spring(response: 0.3, dampingFraction: 0.9)))
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            let fitted = Self.inspectorWidth(forPage: width)
            if fitted != inspectorWidth { inspectorWidth = fitted }
        }
        .onAppear { syncOrderWatcher() }
        .onChange(of: store.machineGroup.machines.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
            syncOrderWatcher()
        }
        .onChange(of: visibleIDs) { _, ids in
            if displayStore.hideOffline, let selection, !ids.contains(selection) {
                self.selection = nil
            }
        }
        .onChange(of: Set(live.sessions.keys)) { _, _ in syncOrderWatcher() }
        .onChange(of: live.isEnabled) { _, _ in syncOrderWatcher() }
        .onChange(of: displayStore.hideOffline) { _, _ in syncOrderWatcher() }
        .onChange(of: displayStore.sortOrder) { _, _ in syncOrderWatcher() }
        .onChange(of: filterStore.selection) { _, _ in syncOrderWatcher() }
        .onChange(of: search) { _, _ in syncOrderWatcher() }
        .task {
            await MachineGeoLocator.shared.backfillMissingRegions(in: store)
        }
        .background {
            if selection != nil {
                Button("Close Inspector") { selection = nil }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
            }
        }
    }

    @ViewBuilder
    private func cardsGrid(
        allMachines: [RDMachine],
        groupMachines: [RDMachine],
        arranged: (visible: [RDMachine], hiddenOfflineCount: Int)
    ) -> some View {
        if allMachines.isEmpty {
            MacHomeEmptyStateHost(
                symbol: "server.rack",
                title: String(localized: "No Servers Yet"),
                subtitle: String(localized: "Add your first SSH server to monitor live metrics, browse SFTP files, and open Ghostty terminals."),
                buttonTitle: String(localized: "New Server"),
                verticalPadding: 80
            ) {
                AppRouter.shared.presentNewServer = true
            }
        } else {
            if groupMachines.isEmpty {
                MacHomeEmptyStateHost(
                    symbol: "magnifyingglass",
                    title: String(localized: "No matching servers"),
                    subtitle: nil,
                    buttonTitle: nil,
                    verticalPadding: 72,
                    action: nil
                )
            } else {
                let machines = arranged.visible
                let hiddenOfflineCount = arranged.hiddenOfflineCount
                let dashboardSessions = groupMachines.compactMap { live.session(for: $0.id) }
                let redacted = store.machineRedacted
                let showNotes = store.showServerNotes
                let showRenewal = store.showRenewalReminder

                VStack(alignment: .leading, spacing: 14) {
                    if showOverviewDashboard {
                        HomeOverviewDashboard(
                            machines: groupMachines,
                            fleetSize: allMachines.count,
                            sessions: dashboardSessions,
                            onHide: {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                                    showOverviewDashboard = false
                                }
                            }
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if live.isEnabled, !groupMachines.isEmpty {
                        MacHomeKineticFleetStripHost(
                            machines: groupMachines,
                            sessions: dashboardSessions,
                            visibleCount: machines.count,
                            active: scenePhase == .active,
                            reduceMotion: reduceMotion
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }

                    HStack(alignment: .center, spacing: 8) {
                        MacHomeSectionHeaderHost(
                            title: showOverviewDashboard ? String(localized: "Nodes Overview") : String(localized: "Servers"),
                            count: machines.count,
                            showsHideOffline: live.isEnabled,
                            hideOfflineActive: displayStore.hideOffline,
                            hiddenOfflineCount: hiddenOfflineCount,
                            sortOrder: displayStore.sortOrder,
                            hasCustomOrder: !displayStore.customOrder.isEmpty,
                            onToggleHideOffline: {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                    displayStore.hideOffline.toggle()
                                }
                            },
                            onSelectSortOrder: { order in
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                    displayStore.sortOrder = order
                                }
                            },
                            onResetCustomOrder: {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                    displayStore.resetCustomOrder(allMachines: allMachines)
                                    displayStore.sortOrder = .custom
                                }
                            }
                        )
                        overviewDashboardToggle
                        cardStyleSwitcher
                    }

                    if machines.isEmpty, hiddenOfflineCount > 0 {
                        MacHomeEmptyStateHost(
                            symbol: "eye.slash",
                            title: String(localized: "All matching servers are offline"),
                            subtitle: String(localized: "\(hiddenOfflineCount) offline servers are currently hidden."),
                            buttonTitle: String(localized: "Show Offline Servers"),
                            verticalPadding: 64
                        ) {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                displayStore.hideOffline = false
                            }
                        }
                    } else {
                        Group {
                            if cardStyle == .list {
                                MacServerListTableCard(
                                    machines: machines,
                                    allMachines: allMachines,
                                    live: live,
                                    redacted: redacted,
                                    selection: selection,
                                    dropTargetID: $dropTargetMachineID,
                                    draggingID: $draggingMachineID,
                                    onSelect: { id in selection = (selection == id) ? nil : id },
                                    onMove: { sourceID, targetID in
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                            displayStore.move(sourceID: sourceID, to: targetID, visibleMachines: machines, allMachines: allMachines)
                                        }
                                    },
                                    onMoveToTop: { id in
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                            displayStore.moveToTop(id, visibleMachines: machines, allMachines: allMachines)
                                        }
                                    },
                                    onMoveToBottom: { id in
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                                            displayStore.moveToBottom(id, visibleMachines: machines, allMachines: allMachines)
                                        }
                                    }
                                )
                            } else {
                                HomeCardsGridBridge(
                                    machines: machines,
                                    style: cardStyle,
                                    liveEnabled: live.isEnabled,
                                    redacted: redacted,
                                    showServerNotes: showNotes,
                                    showRenewalReminder: showRenewal,
                                    selection: selection,
                                    onSelect: { id in selection = (selection == id) ? nil : id },
                                    onMove: { sourceID, targetID in
                                        displayStore.move(sourceID: sourceID, to: targetID, visibleMachines: machines, allMachines: allMachines)
                                    },
                                    onMoveToTop: { id in
                                        displayStore.moveToTop(id, visibleMachines: machines, allMachines: allMachines)
                                    },
                                    onMoveToBottom: { id in
                                        displayStore.moveToBottom(id, visibleMachines: machines, allMachines: allMachines)
                                    }
                                )
                            }
                        }
                        .environment(\.rxButtonsTrackHover, machines.count <= 20)
                        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: cardStyle)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: showOverviewDashboard)
            }
        }
    }

    private var overviewDashboardToggle: some View {
        MacHomeOrbitalToggleHost(
            isOn: showOverviewDashboard,
            orbiting: scenePhase == .active && !reduceMotion && live.isEnabled && !showOverviewDashboard,
            tooltip: showOverviewDashboard
                ? String(localized: "Hide Fleet Overview Dashboard")
                : String(localized: "Show Fleet Overview Dashboard")
        ) {
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                showOverviewDashboard.toggle()
            }
        }
    }

    private var cardStyleSwitcher: some View {
        MacHomeSlidingStyleSwitcherHost(
            selected: cardStyle,
            reduceMotion: reduceMotion
        ) { next in
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                cardStyleRaw = next.rawValue
            }
        }
    }
}

// MARK: - Pure AppKit Empty State & Section Header Controls

private struct MacHomeEmptyStateHost: NSViewRepresentable {
    let symbol: String
    let title: String
    let subtitle: String?
    let buttonTitle: String?
    let verticalPadding: CGFloat
    let action: (() -> Void)?

    func makeNSView(context _: Context) -> MacHomeEmptyStateNSView {
        MacHomeEmptyStateNSView()
    }

    func updateNSView(_ nsView: MacHomeEmptyStateNSView, context _: Context) {
        nsView.configure(symbol: symbol, title: title, subtitle: subtitle, buttonTitle: buttonTitle, verticalPadding: verticalPadding, action: action)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacHomeEmptyStateNSView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 600
        guard raw.isFinite, raw > 0 else { return nil }
        let w = max(220, raw)
        let h = nsView.fittingSize.height
        return CGSize(width: w, height: max(160, h))
    }
}

@MainActor
private final class MacHomeEmptyStateNSView: NSView {
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let actionButton = RXNativeButton(title: "", style: .primary)
    private let stack = NSStackView()
    private var topConstraint: NSLayoutConstraint?
    private var bottomConstraint: NSLayoutConstraint?
    private var onAction: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.contentTintColor = RXNativeColor.inkTertiary
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36)])

        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = RXNativeColor.ink
        titleLabel.alignment = .center

        subtitleLabel.font = RXNativeFont.body
        subtitleLabel.textColor = RXNativeColor.inkSecondary
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 0
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true

        actionButton.target = self
        actionButton.action = #selector(buttonTapped)

        stack.setViews([icon, titleLabel, subtitleLabel, actionButton], in: .top)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let tc = stack.topAnchor.constraint(equalTo: topAnchor, constant: 72)
        let bc = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -72)
        topConstraint = tc
        bottomConstraint = bc
        NSLayoutConstraint.activate([
            tc, bc,
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(symbol: String, title: String, subtitle: String?, buttonTitle: String?, verticalPadding: CGFloat, action: (() -> Void)?) {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        img?.isTemplate = true
        icon.image = img
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = (subtitle ?? "").isEmpty
        actionButton.title = buttonTitle ?? ""
        actionButton.isHidden = (buttonTitle ?? "").isEmpty
        onAction = action
        topConstraint?.constant = verticalPadding
        bottomConstraint?.constant = -verticalPadding
        invalidateIntrinsicContentSize()
    }

    @objc private func buttonTapped() { onAction?() }
}

private struct MacHomeSectionHeaderHost: NSViewRepresentable {
    let title: String
    let count: Int
    let showsHideOffline: Bool
    let hideOfflineActive: Bool
    let hiddenOfflineCount: Int
    let sortOrder: HomeSortOrder
    let hasCustomOrder: Bool
    let onToggleHideOffline: () -> Void
    let onSelectSortOrder: (HomeSortOrder) -> Void
    let onResetCustomOrder: () -> Void

    func makeNSView(context _: Context) -> MacHomeSectionHeaderNSView {
        MacHomeSectionHeaderNSView()
    }

    func updateNSView(_ nsView: MacHomeSectionHeaderNSView, context _: Context) {
        nsView.configure(
            title: title,
            count: count,
            showsHideOffline: showsHideOffline,
            hideOfflineActive: hideOfflineActive,
            hiddenOfflineCount: hiddenOfflineCount,
            sortOrder: sortOrder,
            hasCustomOrder: hasCustomOrder,
            onToggleHideOffline: onToggleHideOffline,
            onSelectSortOrder: onSelectSortOrder,
            onResetCustomOrder: onResetCustomOrder
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: MacHomeSectionHeaderNSView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 520
        guard raw.isFinite, raw > 0 else { return nil }
        return CGSize(width: max(180, raw), height: 28)
    }
}

@MainActor
private final class MacHomeSectionHeaderNSView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countPill = MacHomeBadgeLabel(insets: NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7))
    private let hideOfflineButton = MacHomeCapsuleControlButton()
    private let sortButton = MacHomeCapsuleControlButton()

    private var onToggleHideOffline: (() -> Void)?
    private var onSelectSortOrder: ((HomeSortOrder) -> Void)?
    private var onResetCustomOrder: (() -> Void)?
    private var currentSortOrder: HomeSortOrder = .custom
    private var hasCustomOrder = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = RXNativeColor.ink
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        countPill.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        countPill.textColor = RXNativeColor.inkSecondary
        countPill.wantsLayer = true
        countPill.layer?.cornerRadius = 9
        countPill.layer?.cornerCurve = .continuous

        hideOfflineButton.onTap = { [weak self] in self?.onToggleHideOffline?() }
        sortButton.onTap = { [weak self] in self?.showSortMenu() }
        sortButton.toolTip = String(localized: "Sort servers · Drag cards to reorder")

        let row = NSStackView(views: [titleLabel, countPill, NSView(), hideOfflineButton, sortButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        countPill.layer?.backgroundColor = RXNativeColor.pill.cgColor
    }

    func configure(
        title: String,
        count: Int,
        showsHideOffline: Bool,
        hideOfflineActive: Bool,
        hiddenOfflineCount: Int,
        sortOrder: HomeSortOrder,
        hasCustomOrder: Bool,
        onToggleHideOffline: @escaping () -> Void,
        onSelectSortOrder: @escaping (HomeSortOrder) -> Void,
        onResetCustomOrder: @escaping () -> Void
    ) {
        self.onToggleHideOffline = onToggleHideOffline
        self.onSelectSortOrder = onSelectSortOrder
        self.onResetCustomOrder = onResetCustomOrder
        currentSortOrder = sortOrder
        self.hasCustomOrder = hasCustomOrder

        titleLabel.stringValue = title
        countPill.rxSetNumericText("\(count)")
        countPill.layer?.backgroundColor = RXNativeColor.pill.cgColor

        hideOfflineButton.isHidden = !showsHideOffline
        let hideTitle = hideOfflineActive && hiddenOfflineCount > 0
            ? "\(String(localized: "Hide Offline"))  \(hiddenOfflineCount)"
            : String(localized: "Hide Offline")
        hideOfflineButton.configure(
            symbol: hideOfflineActive ? "eye.slash.fill" : "eye.slash",
            title: hideTitle,
            active: hideOfflineActive
        )
        hideOfflineButton.toolTip = hideOfflineActive
            ? String(localized: "Show offline servers")
            : String(localized: "Hide offline servers")

        sortButton.configure(
            symbol: "arrow.up.arrow.down",
            title: sortOrder.shortTitle,
            active: sortOrder != .custom
        )
    }

    private func showSortMenu() {
        let menu = NSMenu()
        for order in HomeSortOrder.allCases {
            let item = NSMenuItem(title: order.title, action: #selector(selectSortItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = order.rawValue
            item.state = order == currentSortOrder ? .on : .off
            let img = NSImage(systemSymbolName: order.systemImage, accessibilityDescription: nil)
            img?.isTemplate = true
            item.image = img
            menu.addItem(item)
        }
        if hasCustomOrder {
            menu.addItem(.separator())
            let reset = NSMenuItem(title: String(localized: "Reset Custom Order"), action: #selector(resetSortItem), keyEquivalent: "")
            reset.target = self
            let img = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
            img?.isTemplate = true
            reset.image = img
            menu.addItem(reset)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 4), in: sortButton)
    }

    @objc private func selectSortItem(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let order = HomeSortOrder(rawValue: raw) {
            onSelectSortOrder?(order)
        }
    }

    @objc private func resetSortItem() { onResetCustomOrder?() }
}

@MainActor
private final class MacHomeCapsuleControlButton: NSControl {
    var onTap: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var active = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.6

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 12), icon.heightAnchor.constraint(equalToConstant: 12)])

        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [icon, label])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) { onTap?() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func configure(symbol: String, title: String, active: Bool) {
        self.active = active
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        img?.isTemplate = true
        icon.image = img
        label.stringValue = title
        applyColors()
        invalidateIntrinsicContentSize()
    }

    private func applyColors() {
        let tint: NSColor = active ? .controlAccentColor : .secondaryLabelColor
        icon.contentTintColor = tint
        label.textColor = tint
        layer?.backgroundColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            : RXNativeColor.surface.withAlphaComponent(0.65).cgColor
        layer?.borderColor = active
            ? NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
            : RXNativeColor.hairline.cgColor
    }
}

// MARK: - Pure AppKit Kinetic Fleet Strip

private struct MacHomeKineticFleetStripHost: NSViewRepresentable {
    let machines: [RDMachine]
    let sessions: [MonitorSession]
    let visibleCount: Int
    let active: Bool
    let reduceMotion: Bool

    func makeNSView(context _: Context) -> MacHomeKineticFleetStripView {
        MacHomeKineticFleetStripView()
    }

    func updateNSView(_ nsView: MacHomeKineticFleetStripView, context _: Context) {
        nsView.configure(machines: machines, sessions: sessions, visibleCount: visibleCount, active: active, reduceMotion: reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: MacHomeKineticFleetStripView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 640
        guard raw.isFinite, raw > 0 else { return nil }
        return CGSize(width: max(220, raw), height: 60)
    }
}

@MainActor
private final class MacHomeKineticFleetStripView: NSView {
    private let card = RXNativeCardView()
    private let outerHalo = CAShapeLayer()
    private let innerHalo = CAShapeLayer()
    private let dot = NSView()
    private let headline = NSTextField(labelWithString: "")
    private let subBadge = MacHomeBadgeLabel(insets: NSEdgeInsets(top: 2.5, left: 8, bottom: 2.5, right: 8))
    private let healthTrack = NSView()
    private let onlineBar = CALayer()
    private let connectingBar = CALayer()
    private let offlineBar = CALayer()
    private let sheen = CAGradientLayer()

    private var onlineFrac: CGFloat = 0
    private var connFrac: CGFloat = 0
    private var offFrac: CGFloat = 0
    private var statusTint: NSColor = RXNativeColor.accent
    private var animActive = false
    private var shouldPulseNow = false
    private var lastCountText = ""
    private var hasPlayedEntrance = false
    private var cancellables = Set<AnyCancellable>()
    private var boundSessionIDs: [MonitorSession.ID] = []
    private var lastMachines: [RDMachine] = []
    private var lastSessions: [MonitorSession] = []
    private var lastVisibleCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        card.cornerRadius = RX.Radius.card
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let dotHolder = NSView()
        dotHolder.wantsLayer = true
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 16),
            dotHolder.heightAnchor.constraint(equalToConstant: 16),
        ])
        for halo in [outerHalo, innerHalo] {
            halo.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
            halo.path = CGPath(ellipseIn: CGRect(x: 3, y: 3, width: 10, height: 10), transform: nil)
            halo.fillColor = NSColor.clear.cgColor
            halo.lineWidth = 1.3
            halo.opacity = 0
            dotHolder.layer?.addSublayer(halo)
        }
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            dot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])

        headline.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        headline.textColor = RXNativeColor.ink
        headline.wantsLayer = true

        subBadge.font = .systemFont(ofSize: 11, weight: .semibold)
        subBadge.wantsLayer = true
        subBadge.layer?.cornerRadius = 9
        subBadge.layer?.masksToBounds = true
        subBadge.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = NSStackView(views: [dotHolder, headline, NSView(), subBadge])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8

        healthTrack.wantsLayer = true
        healthTrack.layer?.cornerRadius = 3
        healthTrack.layer?.masksToBounds = true
        healthTrack.translatesAutoresizingMaskIntoConstraints = false
        healthTrack.heightAnchor.constraint(equalToConstant: 6).isActive = true

        for seg in [onlineBar, connectingBar, offlineBar] {
            seg.cornerRadius = 3
            healthTrack.layer?.addSublayer(seg)
        }
        sheen.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.42).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor,
        ]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.opacity = 0
        healthTrack.layer?.addSublayer(sheen)

        let stack = NSStackView(views: [topRow, healthTrack])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            healthTrack.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 60)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func layout() {
        super.layout()
        layoutSegments(animated: false)
        ensureSheenAnimation()
    }

    func configure(machines: [RDMachine], sessions: [MonitorSession], visibleCount: Int, active: Bool, reduceMotion: Bool) {
        lastMachines = machines
        lastSessions = sessions
        lastVisibleCount = visibleCount
        animActive = active && !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let ids = sessions.map(\.id)
        if ids != boundSessionIDs {
            boundSessionIDs = ids
            cancellables.removeAll()
            SFTPStatusCenter.shared.$connectedMachineIDs
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refreshMetrics() }
                .store(in: &cancellables)
            for session in sessions {
                session.$phase
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in self?.refreshMetrics() }
                    .store(in: &cancellables)
                session.$metricsUnavailable
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in self?.refreshMetrics() }
                    .store(in: &cancellables)
                session.$lastUpdate
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in self?.refreshMetrics() }
                    .store(in: &cancellables)
            }
        }
        refreshMetrics()
        if animActive, !hasPlayedEntrance {
            hasPlayedEntrance = true
            card.layer?.opacity = 0
            card.layer?.transform = CATransform3DMakeTranslation(0, 8, 0)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = CATransform3DMakeTranslation(0, 8, 0)
            move.toValue = CATransform3DIdentity
            let grp = CAAnimationGroup()
            grp.animations = [fade, move]
            grp.duration = 0.36
            grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
            card.layer?.opacity = 1
            card.layer?.transform = CATransform3DIdentity
            card.layer?.add(grp, forKey: "entrance")
        }
    }

    private func refreshMetrics() {
        let total = max(1, lastMachines.count)
        let sftpConnected = SFTPStatusCenter.shared.connectedMachineIDs
        let online = lastMachines.filter { machine in
            if sftpConnected.contains(machine.id) { return true }
            guard let session = lastSessions.first(where: { $0.machine.id == machine.id }) else { return false }
            return session.phase == .connected && (session.status.hasData || session.metricsUnavailable)
        }.count
        let offline = lastSessions.filter { session in
            if sftpConnected.contains(session.machine.id) { return false }
            if case .failed = session.phase { return true }
            return false
        }.count
        let connecting = lastSessions.filter { session in
            if sftpConnected.contains(session.machine.id) { return false }
            switch session.phase {
            case .connecting:
                return true
            case .connected:
                return !session.status.hasData && !session.metricsUnavailable
            case .failed, .closed:
                return false
            }
        }.count

        onlineFrac = CGFloat(online) / CGFloat(total)
        connFrac = CGFloat(connecting) / CGFloat(total)
        offFrac = CGFloat(offline) / CGFloat(total)

        if online == lastMachines.count && online > 0 {
            statusTint = RXNativeColor.success
        } else if online > 0 {
            statusTint = RXNativeColor.warning
        } else if connecting > 0 {
            statusTint = RXNativeColor.accent
        } else if offline > 0 {
            statusTint = RXNativeColor.danger
        } else {
            statusTint = RXNativeColor.inkTertiary
        }

        let nextText = String(localized: "\(online) / \(lastVisibleCount) online")
        if nextText != lastCountText {
            let hadPrior = !lastCountText.isEmpty
            lastCountText = nextText
            headline.rxSetNumericText(nextText, animated: animActive && hadPrior)
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            if offline > 0 {
                subBadge.stringValue = String(localized: "\(offline) offline")
                subBadge.textColor = RXNativeColor.danger
                subBadge.layer?.backgroundColor = RXNativeColor.danger.withAlphaComponent(0.14).cgColor
                subBadge.isHidden = false
            } else if connecting > 0 {
                subBadge.stringValue = String(localized: "Connecting…")
                subBadge.textColor = RXNativeColor.accent
                subBadge.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.14).cgColor
                subBadge.isHidden = false
            } else if online > 0 {
                subBadge.stringValue = String(localized: "Healthy")
                subBadge.textColor = RXNativeColor.success
                subBadge.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.14).cgColor
                subBadge.isHidden = false
            } else {
                subBadge.isHidden = true
            }
        }

        shouldPulseNow = animActive && (online > 0 || connecting > 0)
        applyColors()
        layoutSegments(animated: animActive)
        syncAnimations(shouldPulse: shouldPulseNow)
    }

    private func applyColors() {
        card.updateColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = statusTint.cgColor
            outerHalo.strokeColor = statusTint.withAlphaComponent(0.55).cgColor
            innerHalo.strokeColor = statusTint.withAlphaComponent(0.42).cgColor
            healthTrack.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            onlineBar.backgroundColor = RXNativeColor.success.cgColor
            connectingBar.backgroundColor = RXNativeColor.warning.cgColor
            offlineBar.backgroundColor = RXNativeColor.danger.cgColor
        }
    }

    private func layoutSegments(animated: Bool) {
        let w = healthTrack.bounds.width
        let h = healthTrack.bounds.height
        guard w > 2 else { return }
        let ow = onlineFrac > 0 ? max(h, w * onlineFrac) : 0
        let cw = connFrac > 0 ? max(h, w * connFrac) : 0
        let fw = offFrac > 0 ? max(h, w * offFrac) : 0
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.38)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        onlineBar.frame = CGRect(x: 0, y: 0, width: min(w, ow), height: h)
        let cx = ow > 0 ? ow + 2 : 0
        connectingBar.frame = CGRect(x: min(w, cx), y: 0, width: max(0, min(w - cx, cw)), height: h)
        let fx = (ow > 0 ? ow + 2 : 0) + (cw > 0 ? cw + 2 : 0)
        offlineBar.frame = CGRect(x: min(w, fx), y: 0, width: max(0, min(w - fx, fw)), height: h)
        CATransaction.commit()
    }

    private func ensureSheenAnimation() {
        guard shouldPulseNow, sheen.animation(forKey: "sheen") == nil else { return }
        let trackW = healthTrack.bounds.width
        guard trackW > 24 else { return }
        sheen.opacity = 1
        let bandW: CGFloat = max(56, trackW * 0.28)
        sheen.frame = CGRect(x: -bandW, y: 0, width: bandW, height: healthTrack.bounds.height)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bandW * 0.5
        sweep.toValue = trackW + bandW * 0.5
        sweep.duration = 2.6
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheen.add(sweep, forKey: "sheen")
    }

    private func syncAnimations(shouldPulse: Bool) {
        for layer in [outerHalo, innerHalo, sheen] {
            layer.removeAllAnimations()
        }
        guard shouldPulse else {
            outerHalo.opacity = 0
            innerHalo.opacity = 0
            sheen.opacity = 0
            return
        }
        for (idx, halo) in [outerHalo, innerHalo].enumerated() {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.78
            scale.toValue = 2.1
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.78
            opacity.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = 1.9
            group.beginTime = CACurrentMediaTime() + Double(idx) * 0.95
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            halo.add(group, forKey: "sonar")
        }
        ensureSheenAnimation()
    }
}

private final class MacHomeBadgeLabel: NSTextField {
    private let insets: NSEdgeInsets

    init(insets: NSEdgeInsets) {
        self.insets = insets
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        lineBreakMode = .byClipping
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + insets.left + insets.right, height: base.height + insets.top + insets.bottom)
    }

    override func draw(_ dirtyRect: NSRect) {
        let target = bounds.insetBy(dx: insets.left, dy: insets.top)
        if let cell {
            cell.draw(withFrame: target, in: self)
        } else {
            super.draw(dirtyRect)
        }
    }
}

// MARK: - Pure AppKit Orbital Dashboard Toggle

private struct MacHomeOrbitalToggleHost: NSViewRepresentable {
    let isOn: Bool
    let orbiting: Bool
    let tooltip: String
    let action: () -> Void

    func makeNSView(context _: Context) -> MacHomeOrbitalToggleView {
        MacHomeOrbitalToggleView()
    }

    func updateNSView(_ nsView: MacHomeOrbitalToggleView, context _: Context) {
        nsView.onTap = action
        nsView.configure(isOn: isOn, orbiting: orbiting, tooltip: tooltip)
    }

    func sizeThatFits(_: ProposedViewSize, nsView: MacHomeOrbitalToggleView, context _: Context) -> CGSize? {
        nsView.preferredSize
    }
}

@MainActor
private final class MacHomeOrbitalToggleView: NSView {
    var onTap: (() -> Void)?
    private let bg = RXGlassSurfaceView(style: .regular, cornerRadius: 13, interactive: true)
    private let orbitHolder = NSView()
    private let orbitRing = CAShapeLayer()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: String(localized: "Dashboard"))
    private let clickBtn = NSButton(frame: .zero)
    private var isOn = false
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        bg.isCapsule = true
        bg.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bg)

        orbitHolder.wantsLayer = true
        orbitHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            orbitHolder.widthAnchor.constraint(equalToConstant: 18),
            orbitHolder.heightAnchor.constraint(equalToConstant: 18),
        ])
        orbitRing.fillColor = NSColor.clear.cgColor
        orbitRing.lineWidth = 1.3
        orbitRing.lineCap = .round
        orbitRing.strokeStart = 0.0
        orbitRing.strokeEnd = 0.34
        orbitRing.opacity = 0
        orbitHolder.layer?.addSublayer(orbitRing)

        icon.image = NSImage(systemSymbolName: "globe.asia.australia.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
        icon.translatesAutoresizingMaskIntoConstraints = false
        orbitHolder.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: orbitHolder.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: orbitHolder.centerYAnchor),
        ])

        label.font = .systemFont(ofSize: 11, weight: .semibold)

        let row = NSStackView(views: [orbitHolder, label])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        bg.contentView.addSubview(row)

        clickBtn.title = ""
        clickBtn.isBordered = false
        clickBtn.isTransparent = true
        clickBtn.target = self
        clickBtn.action = #selector(onPressed)
        clickBtn.translatesAutoresizingMaskIntoConstraints = false
        bg.contentView.addSubview(clickBtn)

        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: trailingAnchor),
            bg.topAnchor.constraint(equalTo: topAnchor),
            bg.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: bg.contentView.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: bg.contentView.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: bg.contentView.centerYAnchor),
            clickBtn.leadingAnchor.constraint(equalTo: bg.contentView.leadingAnchor),
            clickBtn.trailingAnchor.constraint(equalTo: bg.contentView.trailingAnchor),
            clickBtn.topAnchor.constraint(equalTo: bg.contentView.topAnchor),
            clickBtn.bottomAnchor.constraint(equalTo: bg.contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    var preferredSize: CGSize {
        let labelW = ceil(label.intrinsicContentSize.width)
        return CGSize(width: 8 + 18 + 4 + labelW + 10, height: 26)
    }

    override var intrinsicContentSize: NSSize { preferredSize }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) { isHovered = true; applyColors() }
    override func mouseExited(with _: NSEvent) { isHovered = false; applyColors() }

    override func layout() {
        super.layout()
        orbitRing.frame = orbitHolder.bounds
        orbitRing.path = CGPath(ellipseIn: orbitHolder.bounds.insetBy(dx: 1, dy: 1), transform: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    @objc private func onPressed() { onTap?() }

    func configure(isOn: Bool, orbiting: Bool, tooltip: String) {
        self.isOn = isOn
        toolTip = tooltip
        applyColors()
        orbitRing.removeAllAnimations()
        guard orbiting, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            orbitRing.opacity = 0
            return
        }
        orbitRing.opacity = 1
        let rot = CABasicAnimation(keyPath: "transform.rotation.z")
        rot.fromValue = 0
        rot.toValue = -Double.pi * 2
        rot.duration = 2.8
        rot.repeatCount = .infinity
        orbitRing.add(rot, forKey: "orbit")
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let tint = isOn ? RXNativeColor.accent : RXNativeColor.inkSecondary
            icon.contentTintColor = tint
            label.textColor = tint
            orbitRing.strokeColor = tint.withAlphaComponent(0.7).cgColor
            bg.setGlassTint(isOn ? RXNativeColor.accent.withAlphaComponent(isHovered ? 0.24 : 0.16) : nil)
        }
    }
}

// MARK: - Pure AppKit Sliding Card Style Switcher

private struct MacHomeSlidingStyleSwitcherHost: NSViewRepresentable {
    let selected: HomeCardStyle
    let reduceMotion: Bool
    let onSelect: (HomeCardStyle) -> Void

    func makeNSView(context _: Context) -> MacHomeSlidingStyleSwitcherView {
        MacHomeSlidingStyleSwitcherView()
    }

    func updateNSView(_ nsView: MacHomeSlidingStyleSwitcherView, context _: Context) {
        nsView.onSelect = onSelect
        nsView.configure(selected: selected, reduceMotion: reduceMotion)
    }

    func sizeThatFits(_: ProposedViewSize, nsView: MacHomeSlidingStyleSwitcherView, context _: Context) -> CGSize? {
        nsView.preferredSize
    }
}

@MainActor
private final class MacHomeSlidingStyleSwitcherView: NSView {
    var onSelect: ((HomeCardStyle) -> Void)?
    private let picker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private var current: HomeCardStyle = .standard
    private let items: [RXMailPickerItem] = [
        RXMailPickerItem(id: HomeCardStyle.standard.rawValue, title: String(localized: "Standard"), systemImage: "rectangle.grid.2x2.fill", tint: RXNativeColor.accent),
        RXMailPickerItem(id: HomeCardStyle.telemetry.rawValue, title: String(localized: "Telemetry"), systemImage: "waveform.path.ecg.rectangle.fill", tint: RXNativeColor.accent),
        RXMailPickerItem(id: HomeCardStyle.compact.rawValue, title: String(localized: "Compact"), systemImage: "square.grid.3x2.fill", tint: RXNativeColor.accent),
        RXMailPickerItem(id: HomeCardStyle.list.rawValue, title: String(localized: "List"), systemImage: "list.bullet.below.rectangle", tint: RXNativeColor.accent),
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.onSelect = { [weak self] id in
            guard let style = HomeCardStyle(rawValue: id) else { return }
            self?.onSelect?(style)
        }
        addSubview(picker)
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: trailingAnchor),
            picker.topAnchor.constraint(equalTo: topAnchor),
            picker.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        picker.configure(items: items, selectedID: current.rawValue, animated: false)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    var preferredSize: CGSize { picker.preferredSize }

    override var intrinsicContentSize: NSSize { picker.preferredSize }

    func configure(selected: HomeCardStyle, reduceMotion: Bool) {
        let changed = current != selected
        current = selected
        picker.configure(items: items, selectedID: selected.rawValue, animated: changed && !reduceMotion)
        if changed {
            invalidateIntrinsicContentSize()
        }
    }
}

// MARK: - Unified Pro Table List Style (AppKit NSTableView)

private struct MacServerListTableCard: View {
    let machines: [RDMachine]
    let allMachines: [RDMachine]
    @ObservedObject var live: LiveStatusCenter
    let redacted: RDMachine.RedactedLevel
    let selection: RDMachine.ID?
    @Binding var dropTargetID: RDMachine.ID?
    @Binding var draggingID: RDMachine.ID?
    let onSelect: (RDMachine.ID) -> Void
    let onMove: (RDMachine.ID, RDMachine.ID) -> Void
    let onMoveToTop: (RDMachine.ID) -> Void
    let onMoveToBottom: (RDMachine.ID) -> Void

    private static let headerHeight: CGFloat = 32
    private static let rowHeight: CGFloat = 58

    var body: some View {
        let totalHeight = Self.headerHeight + 1 + CGFloat(max(0, machines.count)) * Self.rowHeight
        HomeListTableBridge(
            machines: machines,
            liveEnabled: live.isEnabled,
            redacted: redacted,
            selection: selection,
            onSelect: onSelect,
            onMove: onMove,
            onMoveToTop: onMoveToTop,
            onMoveToBottom: onMoveToBottom,
            onDraggingChange: { id in draggingID = id },
            onDropTargetChange: { id in dropTargetID = id }
        )
        .frame(height: totalHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(RXCardBackground(radius: 14))
    }
}

private struct HomeListTableBridge: NSViewControllerRepresentable {
    let machines: [RDMachine]
    let liveEnabled: Bool
    let redacted: RDMachine.RedactedLevel
    let selection: RDMachine.ID?
    let onSelect: (RDMachine.ID) -> Void
    let onMove: (RDMachine.ID, RDMachine.ID) -> Void
    let onMoveToTop: (RDMachine.ID) -> Void
    let onMoveToBottom: (RDMachine.ID) -> Void
    let onDraggingChange: (RDMachine.ID?) -> Void
    let onDropTargetChange: (RDMachine.ID?) -> Void

    func makeNSViewController(context _: Context) -> HomeListTableViewController {
        let vc = HomeListTableViewController()
        apply(to: vc)
        return vc
    }

    func updateNSViewController(_ vc: HomeListTableViewController, context _: Context) {
        apply(to: vc)
    }

    private func apply(to vc: HomeListTableViewController) {
        vc.onSelect = onSelect
        vc.onMove = onMove
        vc.onMoveToTop = onMoveToTop
        vc.onMoveToBottom = onMoveToBottom
        vc.onDraggingChange = onDraggingChange
        vc.onDropTargetChange = onDropTargetChange
        vc.update(
            machines: machines,
            liveEnabled: liveEnabled,
            redacted: redacted,
            selection: selection
        )
    }
}

private final class HomeListNSTableView: NSTableView {
    var contextMenuProvider: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0 else { return nil }
        return contextMenuProvider?(row)
    }
}

@MainActor
private final class HomeListTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowID = NSUserInterfaceItemIdentifier("homeListRow")
    private static let dragType = NSPasteboard.PasteboardType.string

    private let headerView = NSView()
    private let hairline = RXNativeHairlineView()
    private let scrollView = NSScrollView()
    private let tableView = HomeListNSTableView()

    private var machines: [RDMachine] = []
    private var liveEnabled = true
    private var redacted: RDMachine.RedactedLevel = .none
    private var selection: RDMachine.ID?
    private var sessionCancellables: [RDMachine.ID: AnyCancellable] = [:]
    private var menuMachineID: RDMachine.ID?
    private var lastSnapshotSignature: [String] = []
    private var lastLiveEnabled = true
    private var lastRedacted: RDMachine.RedactedLevel = .none
    private var isSyncingSelection = false

    var onSelect: ((RDMachine.ID) -> Void)?
    var onMove: ((RDMachine.ID, RDMachine.ID) -> Void)?
    var onMoveToTop: ((RDMachine.ID) -> Void)?
    var onMoveToBottom: ((RDMachine.ID) -> Void)?
    var onDraggingChange: ((RDMachine.ID?) -> Void)?
    var onDropTargetChange: ((RDMachine.ID?) -> Void)?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        setupUI()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        sessionCancellables.removeAll()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        syncSessionObservers()
    }

    private func setupUI() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        headerView.layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.55).cgColor

        let serverHdr = makeHeaderLabel(String(localized: "Server"), alignment: .left)
        let cpuHdr = makeHeaderLabel(String(localized: "CPU"), alignment: .left)
        let memHdr = makeHeaderLabel(String(localized: "Memory"), alignment: .left)
        let diskHdr = makeHeaderLabel(String(localized: "Disk"), alignment: .left)
        let netHdr = makeHeaderLabel(String(localized: "Network"), alignment: .right)
        let loadHdr = makeHeaderLabel(String(localized: "Load"), alignment: .right)
        for v in [serverHdr, cpuHdr, memHdr, diskHdr, netHdr, loadHdr] {
            v.setContentHuggingPriority(.defaultLow, for: .horizontal)
            v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            headerView.addSubview(v)
        }
        NSLayoutConstraint.activate([
            serverHdr.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            serverHdr.widthAnchor.constraint(equalToConstant: 226),
            serverHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            cpuHdr.leadingAnchor.constraint(equalTo: serverHdr.trailingAnchor, constant: 14),
            cpuHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            memHdr.leadingAnchor.constraint(equalTo: cpuHdr.trailingAnchor, constant: 14),
            memHdr.widthAnchor.constraint(equalTo: cpuHdr.widthAnchor),
            memHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            diskHdr.leadingAnchor.constraint(equalTo: memHdr.trailingAnchor, constant: 14),
            diskHdr.widthAnchor.constraint(equalTo: cpuHdr.widthAnchor),
            diskHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            netHdr.leadingAnchor.constraint(equalTo: diskHdr.trailingAnchor, constant: 14),
            netHdr.widthAnchor.constraint(equalToConstant: 92),
            netHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            loadHdr.leadingAnchor.constraint(equalTo: netHdr.trailingAnchor, constant: 14),
            loadHdr.widthAnchor.constraint(equalToConstant: 86),
            loadHdr.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -(14 + 86 + 14)),
            loadHdr.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
        ])

        hairline.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        tableView.headerView = nil
        tableView.rowHeight = 58
        tableView.usesAutomaticRowHeights = false
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.gridStyleMask = []
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([Self.dragType])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)
        tableView.contextMenuProvider = { [weak self] row in self?.buildContextMenu(forRow: row) }

        let col = NSTableColumn(identifier: Self.rowID)
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        scrollView.documentView = tableView

        view.addSubview(headerView)
        view.addSubview(hairline)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32),

            hairline.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            hairline.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: hairline.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeHeaderLabel(_ text: String, alignment: NSTextAlignment) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = RXNativeColor.inkTertiary
        label.alignment = alignment
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    func update(
        machines: [RDMachine],
        liveEnabled: Bool,
        redacted: RDMachine.RedactedLevel,
        selection: RDMachine.ID?
    ) {
        let signature = machines.map { "\($0.id.uuidString)|\($0.name)|\($0.remoteAddress)|\($0.countryFlag ?? "")" }
        let selectionChanged = self.selection != selection
        let metaChanged = signature != lastSnapshotSignature || liveEnabled != lastLiveEnabled || redacted != lastRedacted

        self.machines = machines
        self.liveEnabled = liveEnabled
        self.redacted = redacted
        self.selection = selection

        if metaChanged {
            lastSnapshotSignature = signature
            lastLiveEnabled = liveEnabled
            lastRedacted = redacted
            tableView.reloadData()
            syncSessionObservers()
        } else if selectionChanged {
            for row in 0 ..< machines.count {
                if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HomeListRowCellView {
                    cell.setSelected(machines[row].id == selection)
                }
            }
        }

        isSyncingSelection = true
        if let selection, let idx = machines.firstIndex(where: { $0.id == selection }) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        isSyncingSelection = false
    }

    private func syncSessionObservers() {
        let validIDs = Set(machines.map(\.id))
        for key in Array(sessionCancellables.keys) where !validIDs.contains(key) {
            sessionCancellables.removeValue(forKey: key)
        }
        for machine in machines {
            guard sessionCancellables[machine.id] == nil else { continue }
            let id = machine.id
            let sftpChange = SFTPStatusCenter.shared.$connectedMachineIDs
                .map { $0.contains(id) }
                .removeDuplicates()
                .map { _ in () }
                .eraseToAnyPublisher()
            let combined: AnyPublisher<Void, Never>
            if let session = LiveStatusCenter.shared.session(for: id) {
                combined = Publishers.Merge4(
                    session.$lastUpdate.map { _ in () },
                    session.$phase.map { _ in () },
                    session.$metricsUnavailable.map { _ in () },
                    sftpChange
                )
                .eraseToAnyPublisher()
            } else {
                combined = sftpChange
            }
            sessionCancellables[id] = combined
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.refreshRow(for: id)
                }
        }
    }

    private func refreshRow(for id: RDMachine.ID) {
        guard let row = machines.firstIndex(where: { $0.id == id }),
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? HomeListRowCellView
        else { return }
        let machine = machines[row]
        cell.configure(
            machine: machine,
            session: LiveStatusCenter.shared.session(for: id),
            liveEnabled: liveEnabled,
            redacted: redacted,
            isSelected: selection == id,
            showsDivider: row < machines.count - 1
        )
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in _: NSTableView) -> Int {
        machines.count
    }

    func tableView(_: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0, row < machines.count else { return nil }
        let id = machines[row].id
        onDraggingChange?(id)
        return id.uuidString as NSString
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingPasteboard.string(forType: Self.dragType) != nil else { return [] }
        let clampedRow = max(0, min(row, machines.count - 1))
        if op == .on {
            tableView.setDropRow(clampedRow, dropOperation: .above)
        }
        if clampedRow >= 0, clampedRow < machines.count {
            onDropTargetChange?(machines[clampedRow].id)
        }
        return .move
    }

    func tableView(_: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation _: NSTableView.DropOperation) -> Bool {
        defer {
            onDraggingChange?(nil)
            onDropTargetChange?(nil)
        }
        guard let raw = info.draggingPasteboard.string(forType: Self.dragType),
              let sourceID = UUID(uuidString: raw),
              !machines.isEmpty
        else { return false }
        let targetIndex = max(0, min(row, machines.count - 1))
        let targetID = machines[targetIndex].id
        guard sourceID != targetID else { return false }
        onMove?(sourceID, targetID)
        return true
    }

    func tableView(_: NSTableView, draggingSession _: NSDraggingSession, endedAt _: NSPoint, operation _: NSDragOperation) {
        onDraggingChange?(nil)
        onDropTargetChange?(nil)
    }

    // MARK: NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < machines.count else { return nil }
        let machine = machines[row]
        let cell = (tableView.makeView(withIdentifier: Self.rowID, owner: self) as? HomeListRowCellView)
            ?? HomeListRowCellView(identifier: Self.rowID)
        cell.configure(
            machine: machine,
            session: LiveStatusCenter.shared.session(for: machine.id),
            liveEnabled: liveEnabled,
            redacted: redacted,
            isSelected: selection == machine.id,
            showsDivider: row < machines.count - 1
        )
        return cell
    }

    func tableViewSelectionDidChange(_: Notification) {
        guard !isSyncingSelection else { return }
        let row = tableView.selectedRow
        if row >= 0, row < machines.count {
            onSelect?(machines[row].id)
        }
    }

    // MARK: Context Menu

    private func buildContextMenu(forRow row: Int) -> NSMenu? {
        guard row >= 0, row < machines.count else { return nil }
        let machineID = machines[row].id
        menuMachineID = machineID
        let menu = NSMenu()

        func add(_ title: String, symbol: String, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }

        add(String(localized: "Open Terminal"), symbol: ServerTool.terminal.systemImage, action: #selector(menuTerminal))
        add(String(localized: "Open Files"), symbol: ServerTool.files.systemImage, action: #selector(menuFiles))
        add(String(localized: "Open Monitor"), symbol: ServerTool.monitor.systemImage, action: #selector(menuMonitor))
        add(String(localized: "New Terminal"), symbol: "plus.rectangle", action: #selector(menuNewTerminal))
        add(String(localized: "Show in Menu Bar"), symbol: "menubar.rectangle", action: #selector(menuMenuBar))
        menu.addItem(.separator())
        add(String(localized: "Edit…"), symbol: "pencil", action: #selector(menuEdit))
        add(String(localized: "Duplicate"), symbol: "plus.square.on.square", action: #selector(menuDuplicate))
        add(String(localized: "Copy Address"), symbol: "doc.on.doc", action: #selector(menuCopyAddress))
        add(String(localized: "Copy SSH Command"), symbol: "chevron.left.forwardslash.chevron.right", action: #selector(menuCopySSH))
        add(String(localized: "Forget Host Key…"), symbol: "key.slash", action: #selector(menuForgetHostKey))
        menu.addItem(.separator())
        add(String(localized: "Move to Top"), symbol: "arrow.up.to.line", action: #selector(menuMoveToTop))
        add(String(localized: "Move to Bottom"), symbol: "arrow.down.to.line", action: #selector(menuMoveToBottom))
        menu.addItem(.separator())
        add(String(localized: "Delete…"), symbol: "trash", action: #selector(menuDelete))
        return menu
    }

    @objc private func menuTerminal() { if let id = menuMachineID { ServerTool.terminal.show(id) } }
    @objc private func menuFiles() { if let id = menuMachineID { ServerTool.files.show(id) } }
    @objc private func menuMonitor() { if let id = menuMachineID { ServerTool.monitor.show(id) } }
    @objc private func menuNewTerminal() { if let id = menuMachineID { AppRouter.shared.openTerminal(machine: id) } }
    @objc private func menuMenuBar() { if let id = menuMachineID { AppRouter.shared.showInMenuBar(machine: id) } }
    @objc private func menuEdit() { if let id = menuMachineID { ServerActions.edit(id) } }
    @objc private func menuDuplicate() { if let id = menuMachineID { ServerActions.duplicate(id) } }
    @objc private func menuCopyAddress() { if let id = menuMachineID { ServerActions.copyAddress(id) } }
    @objc private func menuCopySSH() { if let id = menuMachineID { ServerActions.copyCommand(id) } }
    @objc private func menuForgetHostKey() { if let id = menuMachineID { ServerActions.forgetHostKey(id) } }
    @objc private func menuMoveToTop() { if let id = menuMachineID { onMoveToTop?(id) } }
    @objc private func menuMoveToBottom() { if let id = menuMachineID { onMoveToBottom?(id) } }
    @objc private func menuDelete() { if let id = menuMachineID { ServerActions.delete([id]) } }
}

private final class HomeListRowCellView: NSTableCellView {
    private let bgLayer = CALayer()
    private let rail = NSView()
    private let statusDot = NSView()
    private let statusHalo = CAShapeLayer()
    private let flagLabel = NSTextField(labelWithString: "")
    private let fallbackIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let osBadge = NSView()
    private let osIconView = NSImageView()
    private let subtitleLabel = NSTextField(labelWithString: "")

    private let metricsContainer = NSStackView()
    private let cpuMeter = HomeListMeterView(symbol: "cpu")
    private let memMeter = HomeListMeterView(symbol: "memorychip")
    private let diskMeter = HomeListMeterView(symbol: "internaldrive")
    private let netUpIcon = NSImageView()
    private let netUpLabel = NSTextField(labelWithString: "")
    private let netDownIcon = NSImageView()
    private let netDownLabel = NSTextField(labelWithString: "")
    private let loadBadge = NSView()
    private let loadIcon = NSImageView()
    private let loadLabel = NSTextField(labelWithString: "")

    private let statusContainer = NSStackView()
    private let statusSpinner = NSProgressIndicator()
    private let statusIcon = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let editButton = RXNativeButton(title: String(localized: "Edit Server"), style: .secondary, size: .small)

    private let terminalBtn = HomeListQuickButton(symbol: "terminal", help: String(localized: "Open Terminal"))
    private let filesBtn = HomeListQuickButton(symbol: "folder", help: String(localized: "Open Files"))
    private let monitorBtn = HomeListQuickButton(symbol: "waveform.path.ecg", help: String(localized: "Open Monitor"))
    private let divider = RXNativeHairlineView()

    private var machineID: RDMachine.ID?
    private var lastConfig: (machine: RDMachine, liveEnabled: Bool, redacted: RDMachine.RedactedLevel, showsDivider: Bool)?
    private weak var lastSession: MonitorSession?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isRowSelected = false
    private var isPulsing = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true
        layer?.addSublayer(bgLayer)

        rail.wantsLayer = true
        rail.layer?.cornerRadius = 1.5
        rail.translatesAutoresizingMaskIntoConstraints = false

        let dotHolder = NSView()
        dotHolder.wantsLayer = true
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        statusHalo.opacity = 0
        dotHolder.layer?.addSublayer(statusHalo)
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(statusDot)
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 12),
            dotHolder.heightAnchor.constraint(equalToConstant: 12),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),
            statusDot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])

        flagLabel.font = NSFont.systemFont(ofSize: 14)
        flagLabel.setContentHuggingPriority(.required, for: .horizontal)

        fallbackIcon.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        fallbackIcon.contentTintColor = RXNativeColor.accent
        fallbackIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            fallbackIcon.widthAnchor.constraint(equalToConstant: 16),
            fallbackIcon.heightAnchor.constraint(equalToConstant: 16),
        ])

        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        nameLabel.textColor = RXNativeColor.ink
        nameLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = NSFont.systemFont(ofSize: 11)
        subtitleLabel.textColor = RXNativeColor.inkSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail

        osBadge.wantsLayer = true
        osBadge.layer?.cornerRadius = 4
        osBadge.layer?.cornerCurve = .continuous
        osBadge.layer?.borderWidth = 0.5
        osBadge.translatesAutoresizingMaskIntoConstraints = false
        osIconView.imageScaling = .scaleProportionallyUpOrDown
        osIconView.translatesAutoresizingMaskIntoConstraints = false
        osBadge.addSubview(osIconView)
        osBadge.isHidden = true
        NSLayoutConstraint.activate([
            osBadge.widthAnchor.constraint(equalToConstant: 15),
            osBadge.heightAnchor.constraint(equalToConstant: 15),
            osIconView.widthAnchor.constraint(equalToConstant: 10),
            osIconView.heightAnchor.constraint(equalToConstant: 10),
            osIconView.centerXAnchor.constraint(equalTo: osBadge.centerXAnchor),
            osIconView.centerYAnchor.constraint(equalTo: osBadge.centerYAnchor),
        ])

        let titleLine = NSStackView(views: [dotHolder, nameLabel])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 4

        let subLine = NSStackView(views: [osBadge, subtitleLabel])
        subLine.orientation = .horizontal
        subLine.alignment = .centerY
        subLine.spacing = 4

        let titleStack = NSStackView(views: [titleLine, subLine])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1.5

        let leftStack = NSStackView(views: [rail, flagLabel, fallbackIcon, titleStack])
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 8
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        netUpIcon.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold))
        netUpIcon.contentTintColor = RXNativeColor.accent
        netDownIcon.image = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold))
        netDownIcon.contentTintColor = RXNativeColor.series2
        netUpIcon.setContentHuggingPriority(.required, for: .horizontal)
        netDownIcon.setContentHuggingPriority(.required, for: .horizontal)

        netUpLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netUpLabel.alignment = .right
        netDownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netDownLabel.alignment = .right

        let upRow = NSStackView(views: [netUpIcon, netUpLabel])
        upRow.orientation = .horizontal
        upRow.alignment = .centerY
        upRow.spacing = 3
        let downRow = NSStackView(views: [netDownIcon, netDownLabel])
        downRow.orientation = .horizontal
        downRow.alignment = .centerY
        downRow.spacing = 3
        let netStack = NSStackView(views: [upRow, downRow])
        netStack.orientation = .vertical
        netStack.alignment = .trailing
        netStack.spacing = 2
        netStack.translatesAutoresizingMaskIntoConstraints = false

        loadBadge.wantsLayer = true
        loadBadge.layer?.cornerRadius = 10
        loadBadge.layer?.cornerCurve = .continuous
        loadBadge.translatesAutoresizingMaskIntoConstraints = false
        loadIcon.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        loadIcon.contentTintColor = RXNativeColor.inkSecondary
        loadIcon.translatesAutoresizingMaskIntoConstraints = false
        loadLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        loadLabel.alignment = .right
        loadLabel.translatesAutoresizingMaskIntoConstraints = false
        let loadInner = NSStackView(views: [loadIcon, loadLabel])
        loadInner.orientation = .horizontal
        loadInner.alignment = .centerY
        loadInner.spacing = 4
        loadInner.translatesAutoresizingMaskIntoConstraints = false
        loadBadge.addSubview(loadInner)

        let barsStack = NSStackView(views: [cpuMeter, memMeter, diskMeter])
        barsStack.orientation = .horizontal
        barsStack.alignment = .centerY
        barsStack.distribution = .fillEqually
        barsStack.spacing = 14
        barsStack.translatesAutoresizingMaskIntoConstraints = false

        metricsContainer.orientation = .horizontal
        metricsContainer.alignment = .centerY
        metricsContainer.spacing = 14
        metricsContainer.translatesAutoresizingMaskIntoConstraints = false
        metricsContainer.addArrangedSubview(barsStack)
        metricsContainer.addArrangedSubview(netStack)
        metricsContainer.addArrangedSubview(loadBadge)

        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusSpinner.isDisplayedWhenStopped = false
        statusIcon.imageScaling = .scaleProportionallyDown
        statusLabel.font = NSFont.systemFont(ofSize: 11.5)
        statusLabel.textColor = RXNativeColor.inkSecondary
        statusLabel.lineBreakMode = .byTruncatingTail
        editButton.target = self
        editButton.action = #selector(tapEdit)

        statusContainer.orientation = .horizontal
        statusContainer.alignment = .centerY
        statusContainer.spacing = 6
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addArrangedSubview(statusSpinner)
        statusContainer.addArrangedSubview(statusIcon)
        statusContainer.addArrangedSubview(statusLabel)
        statusContainer.addArrangedSubview(NSView())
        statusContainer.addArrangedSubview(editButton)

        terminalBtn.target = self
        terminalBtn.action = #selector(tapTerminal)
        filesBtn.target = self
        filesBtn.action = #selector(tapFiles)
        monitorBtn.target = self
        monitorBtn.action = #selector(tapMonitor)

        let actionsStack = NSStackView(views: [terminalBtn, filesBtn, monitorBtn])
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 4
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        divider.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(metricsContainer)
        addSubview(statusContainer)
        addSubview(actionsStack)
        addSubview(divider)

        NSLayoutConstraint.activate([
            rail.widthAnchor.constraint(equalToConstant: 3),
            rail.heightAnchor.constraint(equalToConstant: 30),

            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftStack.widthAnchor.constraint(equalToConstant: 226),

            netStack.widthAnchor.constraint(equalToConstant: 92),
            loadBadge.widthAnchor.constraint(equalToConstant: 86),
            loadBadge.heightAnchor.constraint(equalToConstant: 21),
            loadInner.leadingAnchor.constraint(equalTo: loadBadge.leadingAnchor, constant: 7),
            loadInner.trailingAnchor.constraint(equalTo: loadBadge.trailingAnchor, constant: -7),
            loadInner.centerYAnchor.constraint(equalTo: loadBadge.centerYAnchor),

            metricsContainer.leadingAnchor.constraint(equalTo: leftStack.trailingAnchor, constant: 14),
            metricsContainer.trailingAnchor.constraint(equalTo: actionsStack.leadingAnchor, constant: -14),
            metricsContainer.centerYAnchor.constraint(equalTo: centerYAnchor),

            statusContainer.leadingAnchor.constraint(equalTo: leftStack.trailingAnchor, constant: 14),
            statusContainer.trailingAnchor.constraint(equalTo: actionsStack.leadingAnchor, constant: -14),
            statusContainer.centerYAnchor.constraint(equalTo: centerYAnchor),

            actionsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            actionsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionsStack.widthAnchor.constraint(equalToConstant: 86),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        bgLayer.frame = bounds
        statusHalo.frame = CGRect(x: 0, y: 0, width: 12, height: 12)
        statusHalo.path = CGPath(ellipseIn: CGRect(x: 3, y: 3, width: 6, height: 6), transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        updateHighlight()
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        updateHighlight()
    }

    func setSelected(_ selected: Bool) {
        isRowSelected = selected
        updateHighlight()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let lastConfig {
            configure(
                machine: lastConfig.machine,
                session: lastSession,
                liveEnabled: lastConfig.liveEnabled,
                redacted: lastConfig.redacted,
                isSelected: isRowSelected,
                showsDivider: lastConfig.showsDivider
            )
        } else {
            updateHighlight()
        }
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color: NSColor = isRowSelected
                ? RXNativeColor.accent.withAlphaComponent(0.10)
                : (isHovered ? RXNativeColor.rowHover.withAlphaComponent(0.75) : .clear)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bgLayer.backgroundColor = color.cgColor
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.16)
                bgLayer.backgroundColor = color.cgColor
                CATransaction.commit()
            }
        }
        let alpha: CGFloat = (isHovered || isRowSelected) ? 1.0 : 0.78
        terminalBtn.alphaValue = alpha
        filesBtn.alphaValue = alpha
        monitorBtn.alphaValue = alpha
    }

    private func updatePulse(_ active: Bool, color: NSColor) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusDot.layer?.backgroundColor = color.cgColor
            statusHalo.fillColor = color.withAlphaComponent(0.32).cgColor
        }
        guard active, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            isPulsing = false
            statusHalo.removeAllAnimations()
            statusHalo.opacity = 0
            return
        }
        guard !isPulsing else { return }
        isPulsing = true
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 2.2
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.65
        fade.toValue = 0.0
        let grp = CAAnimationGroup()
        grp.animations = [scale, fade]
        grp.duration = 2.0
        grp.repeatCount = .infinity
        grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
        statusHalo.add(grp, forKey: "pulse")
    }

    func configure(
        machine: RDMachine,
        session: MonitorSession?,
        liveEnabled: Bool,
        redacted: RDMachine.RedactedLevel,
        isSelected: Bool,
        showsDivider: Bool
    ) {
        let machineChanged = machineID != machine.id
        machineID = machine.id
        lastConfig = (machine, liveEnabled, redacted, showsDivider)
        lastSession = session
        divider.isHidden = !showsDivider
        flagLabel.stringValue = machine.countryFlag ?? ""
        flagLabel.isHidden = machine.countryFlag == nil
        fallbackIcon.isHidden = machine.countryFlag != nil
        nameLabel.stringValue = redacted == .all ? "••••••" : machine.name

        let addr = redacted != .none ? "••••••" : machine.remoteAddress
        if let session, session.phase == .connected, session.status.hasData {
            let status = session.status
            if let osImg = OSLogo.platformImage(for: status.system.releaseName) {
                let tint = OSLogo.platformTintColor(for: status.system.releaseName)
                osIconView.image = osImg
                osIconView.contentTintColor = tint
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    osBadge.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
                    osBadge.layer?.borderColor = tint.withAlphaComponent(0.24).cgColor
                }
                osBadge.toolTip = status.system.releaseName
                osBadge.isHidden = false
            } else {
                osBadge.isHidden = true
            }
            var parts: [String] = [addr]
            if !status.system.releaseName.isEmpty { parts.append(status.system.releaseName) }
            if status.system.uptimeSec > 0 { parts.append(RXFormat.duration(status.system.uptimeSec)) }
            subtitleLabel.stringValue = parts.joined(separator: " · ")
            effectiveAppearance.performAsCurrentDrawingAppearance {
                rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
            }
            updatePulse(true, color: RXNativeColor.success)

            metricsContainer.isHidden = false
            statusContainer.isHidden = true

            let cpu = Double(status.processor.summary.sumUsed)
            let mem = status.memoryUsedPercent
            let disk = status.primaryDiskUsedPercent
            cpuMeter.update(percent: cpu, base: RXNativeColor.accent, sub: "\(status.cores)c", reset: machineChanged)
            memMeter.update(percent: mem, base: RXNativeColor.series2, sub: status.memory.memTotal > 0 ? ShortBytes.string(status.memoryUsedKB * 1000) : nil, reset: machineChanged)
            diskMeter.update(percent: disk, base: .systemPurple, sub: nil, reset: machineChanged)

            let up = Double(status.physicalTransmitPerSecond)
            let down = Double(status.physicalReceivePerSecond)
            netUpLabel.rxSetNumericText("\(ShortBytes.string(up))/s", reset: machineChanged)
            netUpLabel.textColor = up > 0 ? RXNativeColor.ink : RXNativeColor.inkSecondary
            netDownLabel.rxSetNumericText("\(ShortBytes.string(down))/s", reset: machineChanged)
            netDownLabel.textColor = down > 0 ? RXNativeColor.ink : RXNativeColor.inkSecondary

            let load1 = Double(status.system.load1)
            let loadRatio = load1 / Double(max(1, status.cores))
            let loadTint: NSColor = loadRatio >= 1.0 ? .systemRed : (loadRatio >= 0.75 ? .systemOrange : RXNativeColor.inkSecondary)
            loadIcon.contentTintColor = loadTint
            loadLabel.rxSetNumericText(String(format: "%.2f · %.2f", load1, Double(status.system.load5)), reset: machineChanged)
            loadLabel.textColor = loadTint
            effectiveAppearance.performAsCurrentDrawingAppearance {
                loadBadge.layer?.backgroundColor = (loadRatio >= 0.75 ? loadTint.withAlphaComponent(0.12) : RXNativeColor.surfaceSunken.withAlphaComponent(0.8)).cgColor
            }
        } else {
            osBadge.isHidden = true
            subtitleLabel.stringValue = addr
            metricsContainer.isHidden = true
            statusContainer.isHidden = false

            let sftpConnected = SFTPStatusCenter.shared.isConnected(machine.id)
            statusContainer.toolTip = nil
            if sftpConnected {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
                }
                updatePulse(false, color: RXNativeColor.success)
                statusSpinner.stopAnimation(nil)
                statusSpinner.isHidden = true
                statusIcon.isHidden = false
                statusIcon.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
                statusIcon.contentTintColor = RXNativeColor.success
                statusLabel.stringValue = String(localized: "SFTP connected")
                editButton.isHidden = true
            } else if let session {
                switch session.phase {
                case .connected where session.metricsUnavailable:
                    effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
                    }
                    updatePulse(false, color: RXNativeColor.success)
                    statusSpinner.stopAnimation(nil)
                    statusSpinner.isHidden = true
                    statusIcon.isHidden = false
                    statusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
                    statusIcon.contentTintColor = RXNativeColor.success
                    statusLabel.stringValue = String(localized: "Connected · No metrics")
                    statusContainer.toolTip = String(localized: "SSH connected, but shell metrics are unavailable on this host.")
                    editButton.isHidden = true
                case .connected, .connecting:
                    effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.85).cgColor
                    }
                    updatePulse(true, color: .systemOrange)
                    statusSpinner.isHidden = false
                    statusSpinner.startAnimation(nil)
                    statusIcon.isHidden = true
                    statusLabel.stringValue = String(localized: "Connecting…")
                    editButton.isHidden = true
                case let .failed(reason):
                    effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.85).cgColor
                    }
                    updatePulse(false, color: .systemRed)
                    statusSpinner.stopAnimation(nil)
                    statusSpinner.isHidden = true
                    statusIcon.isHidden = false
                    statusIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
                    statusIcon.contentTintColor = .systemRed
                    statusLabel.stringValue = reason
                    editButton.isHidden = false
                case .closed:
                    effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.3).cgColor
                    }
                    updatePulse(false, color: RXNativeColor.inkTertiary)
                    statusSpinner.stopAnimation(nil)
                    statusSpinner.isHidden = true
                    statusIcon.isHidden = false
                    statusIcon.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: nil)
                    statusIcon.contentTintColor = RXNativeColor.inkTertiary
                    statusLabel.stringValue = String(localized: "Live status paused")
                    editButton.isHidden = true
                }
            } else {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    rail.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.30).cgColor
                }
                updatePulse(false, color: NSColor.secondaryLabelColor.withAlphaComponent(0.45))
                statusSpinner.stopAnimation(nil)
                statusSpinner.isHidden = true
                statusIcon.isHidden = false
                statusIcon.image = NSImage(systemSymbolName: liveEnabled ? "key" : "waveform.path.ecg", accessibilityDescription: nil)
                statusIcon.contentTintColor = RXNativeColor.inkTertiary
                statusLabel.stringValue = liveEnabled ? String(localized: "Add credentials to see live metrics") : String(localized: "Live status paused")
                editButton.isHidden = true
            }
        }
        setSelected(isSelected)
    }

    @objc private func tapTerminal() { if let id = machineID { ServerTool.terminal.show(id) } }
    @objc private func tapFiles() { if let id = machineID { ServerTool.files.show(id) } }
    @objc private func tapMonitor() { if let id = machineID { ServerTool.monitor.show(id) } }
    @objc private func tapEdit() { if let id = machineID { ServerActions.edit(id) } }
}

private final class HomeListMeterView: NSView {
    private let iconView = NSImageView()
    private let pctLabel = NSTextField(labelWithString: "0%")
    private let subLabel = NSTextField(labelWithString: "")
    private let trackLayer = CAShapeLayer()
    private let fillLayer = CAShapeLayer()
    private var fraction: CGFloat = 0

    init(symbol: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        iconView.contentTintColor = RXNativeColor.inkTertiary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 11),
            iconView.heightAnchor.constraint(equalToConstant: 11),
        ])

        pctLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        pctLabel.textColor = RXNativeColor.ink
        pctLabel.translatesAutoresizingMaskIntoConstraints = false

        subLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        subLabel.textColor = RXNativeColor.inkTertiary
        subLabel.alignment = .right
        subLabel.translatesAutoresizingMaskIntoConstraints = false

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 4.5
        trackLayer.lineCap = .round
        fillLayer.fillColor = NSColor.clear.cgColor
        fillLayer.lineWidth = 4.5
        fillLayer.lineCap = .round
        fillLayer.strokeStart = 0
        fillLayer.strokeEnd = 0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)

        addSubview(iconView)
        addSubview(pctLabel)
        addSubview(subLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: pctLabel.centerYAnchor),
            pctLabel.topAnchor.constraint(equalTo: topAnchor),
            pctLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 4),
            subLabel.centerYAnchor.constraint(equalTo: pctLabel.centerYAnchor),
            subLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            subLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pctLabel.trailingAnchor, constant: 2),
        ])
        updateTrackColor()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTrackColor()
    }

    private func updateTrackColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 4 else { return }
        let path = CGMutablePath()
        let y: CGFloat = 3.25
        path.move(to: CGPoint(x: 2.25, y: y))
        path.addLine(to: CGPoint(x: max(2.25, bounds.width - 2.25), y: y))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        fillLayer.frame = bounds
        fillLayer.path = path
        CATransaction.commit()
    }

    func update(percent: Double, base: NSColor, sub: String?, reset: Bool = false) {
        let clamped = max(0, min(100, percent))
        fraction = CGFloat(clamped / 100.0)
        pctLabel.rxSetNumericText("\(Int(clamped.rounded()))%", reset: reset)
        subLabel.stringValue = sub ?? ""
        subLabel.isHidden = sub == nil
        let color = RXNativeColor.usage(clamped, base: base)
        iconView.contentTintColor = color
        if reset || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.strokeColor = color.cgColor
            fillLayer.strokeEnd = fraction
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.28)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            fillLayer.strokeColor = color.cgColor
            fillLayer.strokeEnd = fraction
            CATransaction.commit()
        }
    }
}

private final class HomeListQuickButton: NSButton {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    init(symbol: String, help: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        isBordered = false
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold))
        imagePosition = .imageOnly
        contentTintColor = RXNativeColor.accent
        toolTip = help
        layer?.cornerRadius = 7.5
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.11).cgColor
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 26),
            heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        applyHover()
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        applyHover()
    }

    override func layout() {
        super.layout()
        if !isHovered {
            layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer?.position = CGPoint(x: frame.midX, y: frame.midY)
        }
    }

    private func applyHover() {
        let bg = RXNativeColor.accent.withAlphaComponent(isHovered ? 0.22 : 0.11).cgColor
        let scale: CGFloat = isHovered ? 1.07 : 1.0
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            layer?.backgroundColor = bg
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer?.backgroundColor = bg
        layer?.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
    }
}

// MARK: - AppKit NSCollectionView Card Grid (Standard / Telemetry / Compact)

private struct HomeCardsGridBridge: NSViewControllerRepresentable {
    let machines: [RDMachine]
    let style: HomeCardStyle
    let liveEnabled: Bool
    let redacted: RDMachine.RedactedLevel
    let showServerNotes: Bool
    let showRenewalReminder: Bool
    let selection: RDMachine.ID?
    let onSelect: (RDMachine.ID) -> Void
    let onMove: (RDMachine.ID, RDMachine.ID) -> Void
    let onMoveToTop: (RDMachine.ID) -> Void
    let onMoveToBottom: (RDMachine.ID) -> Void

    func makeNSViewController(context _: Context) -> HomeCardsGridViewController {
        let vc = HomeCardsGridViewController()
        apply(to: vc)
        return vc
    }

    func updateNSViewController(_ vc: HomeCardsGridViewController, context _: Context) {
        apply(to: vc)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController vc: HomeCardsGridViewController, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 920
        guard raw.isFinite, raw > 0 else { return nil }
        let width = max(280, raw)
        return CGSize(width: width, height: vc.measuredHeight(forWidth: width))
    }

    private func apply(to vc: HomeCardsGridViewController) {
        vc.onSelect = onSelect
        vc.onMove = onMove
        vc.onMoveToTop = onMoveToTop
        vc.onMoveToBottom = onMoveToBottom
        vc.update(
            machines: machines,
            style: style,
            liveEnabled: liveEnabled,
            redacted: redacted,
            showServerNotes: showServerNotes,
            showRenewalReminder: showRenewalReminder,
            selection: selection
        )
    }
}

@MainActor
private final class HomeCardsGridViewController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
    private static let itemID = NSUserInterfaceItemIdentifier("homeCardItem")
    private static let dragType = NSPasteboard.PasteboardType.string

    private let flowLayout = NSCollectionViewFlowLayout()
    private let collectionView = NSCollectionView()
    private let scrollView = NSScrollView()

    private var machines: [RDMachine] = []
    private var style: HomeCardStyle = .standard
    private var liveEnabled = true
    private var redacted: RDMachine.RedactedLevel = .none
    private var showServerNotes = true
    private var showRenewalReminder = true
    private var selection: RDMachine.ID?
    private var lastSignature = ""
    private var lastWidth: CGFloat = 0
    private var sessionKeys = Set<RDMachine.ID>()
    private var liveSessionsCancellable: AnyCancellable?

    var onSelect: ((RDMachine.ID) -> Void)?
    var onMove: ((RDMachine.ID, RDMachine.ID) -> Void)?
    var onMoveToTop: ((RDMachine.ID) -> Void)?
    var onMoveToBottom: ((RDMachine.ID) -> Void)?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root

        flowLayout.minimumInteritemSpacing = 12
        flowLayout.minimumLineSpacing = 12
        flowLayout.sectionInset = NSEdgeInsetsZero

        collectionView.collectionViewLayout = flowLayout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.allowsMultipleSelection = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(HomeServerCardItem.self, forItemWithIdentifier: Self.itemID)
        collectionView.registerForDraggedTypes([Self.dragType])
        collectionView.setDraggingSourceOperationMask(.move, forLocal: true)

        liveSessionsCancellable = LiveStatusCenter.shared.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] sessions in
                guard let self else { return }
                let keys = Set(sessions.keys)
                guard keys != self.sessionKeys else { return }
                self.sessionKeys = keys
                self.collectionView.reloadData()
            }

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = collectionView

        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        if w > 0, abs(w - lastWidth) > 0.5 {
            lastWidth = w
            let metrics = gridMetrics(forWidth: w)
            flowLayout.minimumInteritemSpacing = metrics.spacing
            flowLayout.minimumLineSpacing = metrics.spacing
            flowLayout.itemSize = NSSize(width: metrics.itemWidth, height: metrics.itemHeight)
            flowLayout.invalidateLayout()
        }
    }

    private func gridMetrics(forWidth width: CGFloat) -> (columns: Int, itemWidth: CGFloat, itemHeight: CGFloat, spacing: CGFloat) {
        let (minW, height, spacing): (CGFloat, CGFloat, CGFloat) = switch style {
        case .standard: (305, showServerNotes ? 162 : 146, 12)
        case .telemetry: (330, 178, 12)
        case .compact: (242, 110, 10)
        case .list: (320, 58, 0)
        }
        let cols = max(1, Int((width + spacing) / (minW + spacing)))
        let totalGap = spacing * CGFloat(cols - 1)
        let itemW = max(180, floor((width - totalGap) / CGFloat(cols)))
        return (cols, itemW, height, spacing)
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        guard !machines.isEmpty else { return 0 }
        let m = gridMetrics(forWidth: width)
        let rows = Int(ceil(Double(machines.count) / Double(m.columns)))
        return CGFloat(rows) * m.itemHeight + CGFloat(max(0, rows - 1)) * m.spacing
    }

    func update(
        machines: [RDMachine],
        style: HomeCardStyle,
        liveEnabled: Bool,
        redacted: RDMachine.RedactedLevel,
        showServerNotes: Bool,
        showRenewalReminder: Bool,
        selection: RDMachine.ID?
    ) {
        let sig = "\(style.rawValue)|\(liveEnabled)|\(redacted.rawValue)|\(showServerNotes)|\(showRenewalReminder)|"
            + machines.map { "\($0.id.uuidString):\($0.name):\($0.remoteAddress):\($0.trimmedComment):\($0.renewalEnabled)" }.joined(separator: ",")
        let selChanged = self.selection != selection

        self.machines = machines
        self.style = style
        self.liveEnabled = liveEnabled
        self.redacted = redacted
        self.showServerNotes = showServerNotes
        self.showRenewalReminder = showRenewalReminder
        self.selection = selection

        if sig != lastSignature {
            lastSignature = sig
            if lastWidth > 0 {
                let m = gridMetrics(forWidth: lastWidth)
                flowLayout.minimumInteritemSpacing = m.spacing
                flowLayout.minimumLineSpacing = m.spacing
                flowLayout.itemSize = NSSize(width: m.itemWidth, height: m.itemHeight)
            }
            collectionView.reloadData()
        } else if selChanged {
            for item in collectionView.visibleItems() {
                if let card = item as? HomeServerCardItem {
                    card.setSelected(card.machineID == selection)
                }
            }
        }
    }

    // MARK: DataSource & Drag/Drop

    func collectionView(_: NSCollectionView, numberOfItemsInSection _: Int) -> Int {
        machines.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.itemID, for: indexPath) as! HomeServerCardItem
        let machine = machines[indexPath.item]
        let tracksHover = machines.count <= 20
        item.configure(
            machine: machine,
            style: style,
            session: LiveStatusCenter.shared.session(for: machine.id),
            liveEnabled: liveEnabled,
            redacted: redacted,
            showServerNotes: showServerNotes,
            showRenewalReminder: showRenewalReminder,
            isSelected: selection == machine.id,
            tracksHover: tracksHover,
            itemIndex: indexPath.item,
            onSelect: { [weak self] in self?.onSelect?(machine.id) },
            onMoveToTop: { [weak self] in self?.onMoveToTop?(machine.id) },
            onMoveToBottom: { [weak self] in self?.onMoveToBottom?(machine.id) }
        )
        return item
    }

    func collectionView(_: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < machines.count else { return nil }
        return machines[indexPath.item].id.uuidString as NSString
    }

    func collectionView(_: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo, proposedIndexPath _: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation _: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        draggingInfo.draggingPasteboard.string(forType: Self.dragType) != nil ? .move : []
    }

    func collectionView(_: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo, indexPath: IndexPath, dropOperation _: NSCollectionView.DropOperation) -> Bool {
        guard let raw = draggingInfo.draggingPasteboard.string(forType: Self.dragType),
              let sourceID = UUID(uuidString: raw),
              !machines.isEmpty
        else { return false }
        let idx = max(0, min(indexPath.item, machines.count - 1))
        let targetID = machines[idx].id
        guard sourceID != targetID else { return false }
        onMove?(sourceID, targetID)
        return true
    }
}

private final class HomeServerCardItem: NSCollectionViewItem {
    private let cardView = RXNativeCardView()
    private let rail = NSView()
    private let dotHolder = NSView()
    private let statusDot = NSView()
    private let statusHalo = CAShapeLayer()
    private let flagLabel = NSTextField(labelWithString: "")
    private let fallbackIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let renewalPill = NSView()
    private let renewalIcon = NSImageView()
    private let renewalLabel = NSTextField(labelWithString: "")
    private let subtitleBadge = NSView()
    private let subtitleIcon = NSImageView()
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let noteIcon = NSImageView()
    private let noteLabel = NSTextField(labelWithString: "")
    private let noteRow = NSStackView()

    private let termBtn = HomeListQuickButton(symbol: "terminal", help: String(localized: "Open Terminal"))
    private let filesBtn = HomeListQuickButton(symbol: "folder", help: String(localized: "Open Files"))
    private let monBtn = HomeListQuickButton(symbol: "waveform.path.ecg", help: String(localized: "Open Monitor"))
    private let quickStack = NSStackView()

    private let bodyContainer = NSView()
    private let standardBars = NSStackView()
    private let cpuBar = HomeCardMiniBar(title: String(localized: "CPU"), symbol: "cpu", base: RXNativeColor.accent)
    private let memBar = HomeCardMiniBar(title: String(localized: "Memory"), symbol: "memorychip", base: RXNativeColor.series2)
    private let diskBar = HomeCardMiniBar(title: String(localized: "Disk"), symbol: "internaldrive", base: .systemPurple)

    private let telemetryRow = NSStackView()
    private let cpuRing = HomeCardRingView(title: "CPU", symbol: "cpu", base: RXNativeColor.accent)
    private let memRing = HomeCardRingView(title: "MEM", symbol: "memorychip", base: RXNativeColor.series2)
    private let diskRing = HomeCardRingView(title: "DISK", symbol: "internaldrive", base: .systemPurple)
    private let sparkline = HomeCardSparklineView()

    private let stateIcon = NSImageView()
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let stateRow = NSStackView()
    private let divider = RXNativeHairlineView()

    private let netUpIcon = NSImageView()
    private let netUpLabel = NSTextField(labelWithString: "")
    private let netDownIcon = NSImageView()
    private let netDownLabel = NSTextField(labelWithString: "")
    private let netGroup = NSStackView()
    private let offlineAddrIcon = NSImageView()
    private let offlineAddrLabel = NSTextField(labelWithString: "")
    private let offlineAddrGroup = NSStackView()
    private let loadBadge = NSView()
    private let loadIcon = NSImageView()
    private let footerRight = NSTextField(labelWithString: "")
    private let footerRow = NSStackView()

    private var sessionCancellable: AnyCancellable?
    private weak var currentSession: MonitorSession?
    private(set) var machineID: RDMachine.ID?
    private var currentMachine: RDMachine?
    private var currentStyle: HomeCardStyle = .standard
    private var currentLiveEnabled = true
    private var currentRedacted: RDMachine.RedactedLevel = .none
    private var currentShowNotes = true
    private var currentShowRenewal = true
    private var isCardSelected = false
    private var isHovered = false
    private var isPulsing = false
    private var hasAnimatedEntrance = false
    private var tracksHover = false
    private var showsSwap = false
    private var showsNetTotals = false
    private var trackingArea: NSTrackingArea?

    private var onSelect: (() -> Void)?
    private var onMoveToTop: (() -> Void)?
    private var onMoveToBottom: (() -> Void)?

    override func loadView() {
        let root = HomeCardInteractiveView()
        root.wantsLayer = true
        root.onClick = { [weak self] in self?.onSelect?() }
        root.onContextMenu = { [weak self] in self?.buildMenu() }
        root.onAppearanceChange = { [weak self] in
            guard let self else { return }
            self.updateBorder()
            self.render(session: self.currentSession, resetMetrics: false)
        }
        view = root

        cardView.cornerRadius = RX.Radius.card
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.layer?.shadowColor = NSColor.black.cgColor
        cardView.layer?.shadowOpacity = 0
        cardView.layer?.shadowRadius = 8
        cardView.layer?.shadowOffset = CGSize(width: 0, height: -2)
        root.addSubview(cardView)
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: root.topAnchor),
            cardView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            cardView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])

        rail.wantsLayer = true
        rail.layer?.cornerRadius = 1.5
        rail.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rail)

        dotHolder.wantsLayer = true
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        statusHalo.opacity = 0
        statusHalo.frame = CGRect(x: 0, y: 0, width: 14, height: 14)
        statusHalo.path = CGPath(ellipseIn: CGRect(x: 3.5, y: 3.5, width: 7, height: 7), transform: nil)
        dotHolder.layer?.addSublayer(statusHalo)
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(statusDot)
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 14),
            dotHolder.heightAnchor.constraint(equalToConstant: 14),
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
            statusDot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])

        flagLabel.font = NSFont.systemFont(ofSize: 12.5)
        flagLabel.setContentHuggingPriority(.required, for: .horizontal)

        fallbackIcon.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        fallbackIcon.contentTintColor = RXNativeColor.accent
        fallbackIcon.setContentHuggingPriority(.required, for: .horizontal)

        nameLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        nameLabel.textColor = RXNativeColor.ink
        nameLabel.lineBreakMode = .byTruncatingTail

        renewalPill.wantsLayer = true
        renewalPill.layer?.cornerRadius = 6.5
        renewalPill.layer?.cornerCurve = .continuous
        renewalPill.setContentHuggingPriority(.required, for: .horizontal)
        renewalIcon.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .semibold))
        renewalLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        let renewalInner = NSStackView(views: [renewalIcon, renewalLabel])
        renewalInner.orientation = .horizontal
        renewalInner.alignment = .centerY
        renewalInner.spacing = 3
        renewalInner.translatesAutoresizingMaskIntoConstraints = false
        renewalPill.addSubview(renewalInner)
        NSLayoutConstraint.activate([
            renewalInner.leadingAnchor.constraint(equalTo: renewalPill.leadingAnchor, constant: 5),
            renewalInner.trailingAnchor.constraint(equalTo: renewalPill.trailingAnchor, constant: -5),
            renewalInner.topAnchor.constraint(equalTo: renewalPill.topAnchor, constant: 2),
            renewalInner.bottomAnchor.constraint(equalTo: renewalPill.bottomAnchor, constant: -2),
        ])

        let titleLine = NSStackView(views: [dotHolder, flagLabel, fallbackIcon, nameLabel, renewalPill])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = 5

        subtitleBadge.wantsLayer = true
        subtitleBadge.layer?.cornerRadius = 4.5
        subtitleBadge.layer?.cornerCurve = .continuous
        subtitleBadge.layer?.borderWidth = 0.5
        subtitleBadge.translatesAutoresizingMaskIntoConstraints = false
        subtitleIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .medium))
        subtitleIcon.imageScaling = .scaleProportionallyUpOrDown
        subtitleIcon.contentTintColor = RXNativeColor.inkTertiary
        subtitleIcon.translatesAutoresizingMaskIntoConstraints = false
        subtitleBadge.addSubview(subtitleIcon)
        NSLayoutConstraint.activate([
            subtitleBadge.widthAnchor.constraint(equalToConstant: 16),
            subtitleBadge.heightAnchor.constraint(equalToConstant: 16),
            subtitleIcon.widthAnchor.constraint(equalToConstant: 11),
            subtitleIcon.heightAnchor.constraint(equalToConstant: 11),
            subtitleIcon.centerXAnchor.constraint(equalTo: subtitleBadge.centerXAnchor),
            subtitleIcon.centerYAnchor.constraint(equalTo: subtitleBadge.centerYAnchor),
        ])
        subtitleLabel.font = NSFont.systemFont(ofSize: 11)
        subtitleLabel.textColor = RXNativeColor.inkSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail
        let subLine = NSStackView(views: [subtitleBadge, subtitleLabel])
        subLine.orientation = .horizontal
        subLine.alignment = .centerY
        subLine.spacing = 5

        noteIcon.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        noteIcon.contentTintColor = RXNativeColor.inkTertiary
        noteIcon.setContentHuggingPriority(.required, for: .horizontal)
        noteLabel.font = NSFont.systemFont(ofSize: 10.5)
        noteLabel.textColor = RXNativeColor.inkSecondary
        noteLabel.lineBreakMode = .byTruncatingTail
        noteRow.orientation = .horizontal
        noteRow.alignment = .centerY
        noteRow.spacing = 4
        noteRow.addArrangedSubview(noteIcon)
        noteRow.addArrangedSubview(noteLabel)

        let titles = NSStackView(views: [titleLine, subLine, noteRow])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2

        termBtn.target = self; termBtn.action = #selector(tapTerminal)
        filesBtn.target = self; filesBtn.action = #selector(tapFiles)
        monBtn.target = self; monBtn.action = #selector(tapMonitor)
        quickStack.orientation = .horizontal
        quickStack.spacing = 4
        quickStack.addArrangedSubview(termBtn)
        quickStack.addArrangedSubview(filesBtn)
        quickStack.addArrangedSubview(monBtn)
        quickStack.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [titles, NSView(), quickStack])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        // Standard 3-bar row
        standardBars.orientation = .horizontal
        standardBars.distribution = .fillEqually
        standardBars.spacing = 10
        standardBars.translatesAutoresizingMaskIntoConstraints = false
        standardBars.addArrangedSubview(cpuBar)
        standardBars.addArrangedSubview(memBar)
        standardBars.addArrangedSubview(diskBar)
        let swapTap = NSClickGestureRecognizer(target: self, action: #selector(toggleSwap))
        memBar.addGestureRecognizer(swapTap)

        // Telemetry ring + sparkline row
        telemetryRow.orientation = .horizontal
        telemetryRow.alignment = .centerY
        telemetryRow.spacing = 8
        telemetryRow.translatesAutoresizingMaskIntoConstraints = false
        telemetryRow.addArrangedSubview(cpuRing)
        telemetryRow.addArrangedSubview(memRing)
        telemetryRow.addArrangedSubview(diskRing)
        telemetryRow.addArrangedSubview(sparkline)

        stateIcon.imageScaling = .scaleProportionallyDown
        stateIcon.setContentHuggingPriority(.required, for: .horizontal)
        stateIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stateIcon.widthAnchor.constraint(equalToConstant: 14),
            stateIcon.heightAnchor.constraint(equalToConstant: 14),
        ])
        stateLabel.font = RXNativeFont.help
        stateLabel.textColor = RXNativeColor.inkSecondary
        stateLabel.maximumNumberOfLines = 2
        stateRow.orientation = .horizontal
        stateRow.alignment = .centerY
        stateRow.spacing = 6
        stateRow.translatesAutoresizingMaskIntoConstraints = false
        stateRow.addArrangedSubview(stateIcon)
        stateRow.addArrangedSubview(stateLabel)

        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(standardBars)
        bodyContainer.addSubview(telemetryRow)
        bodyContainer.addSubview(stateRow)

        divider.translatesAutoresizingMaskIntoConstraints = false

        netUpIcon.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        netUpIcon.contentTintColor = RXNativeColor.accent
        netUpLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netUpLabel.textColor = RXNativeColor.inkSecondary

        netDownIcon.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        netDownIcon.contentTintColor = RXNativeColor.series2
        netDownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netDownLabel.textColor = RXNativeColor.inkSecondary

        netGroup.orientation = .horizontal
        netGroup.alignment = .centerY
        netGroup.spacing = 4
        netGroup.addArrangedSubview(netUpIcon)
        netGroup.addArrangedSubview(netUpLabel)
        let netSpacer = NSView()
        netSpacer.translatesAutoresizingMaskIntoConstraints = false
        netSpacer.widthAnchor.constraint(equalToConstant: 4).isActive = true
        netGroup.addArrangedSubview(netSpacer)
        netGroup.addArrangedSubview(netDownIcon)
        netGroup.addArrangedSubview(netDownLabel)
        let netTap = NSClickGestureRecognizer(target: self, action: #selector(toggleNetTotals))
        netGroup.addGestureRecognizer(netTap)

        offlineAddrIcon.image = NSImage(systemSymbolName: "network", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        offlineAddrIcon.contentTintColor = RXNativeColor.inkTertiary
        offlineAddrLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        offlineAddrLabel.textColor = RXNativeColor.inkSecondary
        offlineAddrGroup.orientation = .horizontal
        offlineAddrGroup.alignment = .centerY
        offlineAddrGroup.spacing = 4
        offlineAddrGroup.addArrangedSubview(offlineAddrIcon)
        offlineAddrGroup.addArrangedSubview(offlineAddrLabel)

        loadBadge.wantsLayer = true
        loadBadge.layer?.cornerRadius = 8
        loadBadge.layer?.cornerCurve = .continuous
        loadIcon.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        loadIcon.contentTintColor = RXNativeColor.inkSecondary
        footerRight.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        footerRight.textColor = RXNativeColor.inkSecondary
        footerRight.alignment = .right
        let loadInner = NSStackView(views: [loadIcon, footerRight])
        loadInner.orientation = .horizontal
        loadInner.alignment = .centerY
        loadInner.spacing = 3
        loadInner.translatesAutoresizingMaskIntoConstraints = false
        loadBadge.addSubview(loadInner)
        NSLayoutConstraint.activate([
            loadInner.leadingAnchor.constraint(equalTo: loadBadge.leadingAnchor, constant: 6),
            loadInner.trailingAnchor.constraint(equalTo: loadBadge.trailingAnchor, constant: -6),
            loadInner.topAnchor.constraint(equalTo: loadBadge.topAnchor, constant: 2),
            loadInner.bottomAnchor.constraint(equalTo: loadBadge.bottomAnchor, constant: -2),
        ])

        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 6
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        footerRow.addArrangedSubview(netGroup)
        footerRow.addArrangedSubview(offlineAddrGroup)
        footerRow.addArrangedSubview(NSView())
        footerRow.addArrangedSubview(loadBadge)

        cardView.addSubview(header)
        cardView.addSubview(bodyContainer)
        cardView.addSubview(divider)
        cardView.addSubview(footerRow)

        NSLayoutConstraint.activate([
            rail.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 6),
            rail.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            rail.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
            rail.widthAnchor.constraint(equalToConstant: 3),

            header.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            bodyContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            bodyContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            bodyContainer.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            bodyContainer.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -8),

            standardBars.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            standardBars.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            standardBars.centerYAnchor.constraint(equalTo: bodyContainer.centerYAnchor),

            telemetryRow.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            telemetryRow.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            telemetryRow.centerYAnchor.constraint(equalTo: bodyContainer.centerYAnchor),
            sparkline.heightAnchor.constraint(equalToConstant: 46),

            stateRow.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            stateRow.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            stateRow.centerYAnchor.constraint(equalTo: bodyContainer.centerYAnchor),

            divider.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            divider.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            divider.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -6),
            divider.heightAnchor.constraint(equalToConstant: 1),

            footerRow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            footerRow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            footerRow.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        sessionCancellable = nil
        isHovered = false
        isPulsing = false
        statusHalo.removeAllAnimations()
        statusHalo.opacity = 0
        cardView.layer?.transform = CATransform3DIdentity
        if let trackingArea { view.removeTrackingArea(trackingArea); self.trackingArea = nil }
    }

    func configure(
        machine: RDMachine,
        style: HomeCardStyle,
        session: MonitorSession?,
        liveEnabled: Bool,
        redacted: RDMachine.RedactedLevel,
        showServerNotes: Bool,
        showRenewalReminder: Bool,
        isSelected: Bool,
        tracksHover: Bool,
        itemIndex: Int,
        onSelect: @escaping () -> Void,
        onMoveToTop: @escaping () -> Void,
        onMoveToBottom: @escaping () -> Void
    ) {
        let machineChanged = machineID != machine.id
        machineID = machine.id
        currentMachine = machine
        currentSession = session
        currentStyle = style
        currentLiveEnabled = liveEnabled
        currentRedacted = redacted
        currentShowNotes = showServerNotes
        currentShowRenewal = showRenewalReminder
        self.tracksHover = tracksHover
        self.onSelect = onSelect
        self.onMoveToTop = onMoveToTop
        self.onMoveToBottom = onMoveToBottom

        if tracksHover, trackingArea == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            view.addTrackingArea(area)
            trackingArea = area
        }

        render(session: session, resetMetrics: machineChanged)
        setSelected(isSelected)

        if !hasAnimatedEntrance, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hasAnimatedEntrance = true
            let delay = Double(min(itemIndex, 8)) * 0.025
            let slide = CASpringAnimation(keyPath: "transform.translation.y")
            slide.fromValue = -10
            slide.toValue = 0
            slide.stiffness = 280
            slide.damping = 24
            slide.mass = 0.85
            slide.beginTime = CACurrentMediaTime() + delay
            slide.duration = slide.settlingDuration
            cardView.layer?.add(slide, forKey: "entrance")
        }

        let machineID = machine.id
        let sftpChange = SFTPStatusCenter.shared.$connectedMachineIDs
            .map { $0.contains(machineID) }
            .removeDuplicates()
            .map { _ in () }
            .eraseToAnyPublisher()
        let combined: AnyPublisher<Void, Never>
        if let session {
            combined = Publishers.Merge4(
                session.$lastUpdate.map { _ in () },
                session.$phase.map { _ in () },
                session.$metricsUnavailable.map { _ in () },
                sftpChange
            )
            .eraseToAnyPublisher()
        } else {
            combined = sftpChange
        }
        sessionCancellable = combined
            .receive(on: RunLoop.main)
            .sink { [weak self, weak session] _ in
                self?.render(session: session, resetMetrics: false)
            }
    }

    override func mouseEntered(with _: NSEvent) {
        guard tracksHover else { return }
        isHovered = true
        updateBorder()
    }

    override func mouseExited(with _: NSEvent) {
        guard tracksHover else { return }
        isHovered = false
        updateBorder()
    }

    func setSelected(_ selected: Bool) {
        isCardSelected = selected
        updateBorder()
    }

    private func updateBorder() {
        let border: CGColor
        let borderWidth: CGFloat
        var resolvedBorder: CGColor = NSColor.clear.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if isCardSelected {
                resolvedBorder = RXNativeColor.accent.withAlphaComponent(0.78).cgColor
            } else if isHovered {
                resolvedBorder = RXNativeColor.accent.withAlphaComponent(0.32).cgColor
            } else {
                resolvedBorder = RXNativeColor.hairline.cgColor
            }
        }
        border = resolvedBorder
        borderWidth = isCardSelected ? 1.5 : (isHovered ? 1.0 : 0.75)
        let targetShadow: Float = isHovered && !isCardSelected ? 0.06 : 0
        let targetTransform = (isHovered && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            ? CATransform3DMakeTranslation(0, 1.5, 0)
            : CATransform3DIdentity

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cardView.layer?.borderColor = border
            cardView.layer?.borderWidth = borderWidth
            cardView.layer?.shadowOpacity = targetShadow
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            cardView.layer?.borderColor = border
            cardView.layer?.borderWidth = borderWidth
            cardView.layer?.shadowOpacity = targetShadow
            cardView.layer?.transform = targetTransform
            CATransaction.commit()
        }
        quickStack.alphaValue = (isHovered || isCardSelected) ? 1.0 : 0.78
    }

    private func updateStatusPulse(_ active: Bool, color: NSColor) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            statusDot.layer?.backgroundColor = color.cgColor
            statusHalo.fillColor = color.withAlphaComponent(0.30).cgColor
        }
        guard active, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            isPulsing = false
            statusHalo.removeAllAnimations()
            statusHalo.opacity = 0
            return
        }
        guard !isPulsing else { return }
        isPulsing = true
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 2.35
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.65
        fade.toValue = 0.0
        let grp = CAAnimationGroup()
        grp.animations = [scale, fade]
        grp.duration = 2.0
        grp.repeatCount = .infinity
        grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
        statusHalo.add(grp, forKey: "pulse")
    }

    private func render(session: MonitorSession?, resetMetrics: Bool = false) {
        guard let machine = currentMachine else { return }
        let isCompact = currentStyle == .compact
        cardView.cornerRadius = isCompact ? 12 : RX.Radius.card
        rail.isHidden = !isCompact
        dotHolder.isHidden = isCompact
        filesBtn.isHidden = isCompact
        noteRow.isHidden = isCompact || !currentShowNotes || machine.trimmedComment.isEmpty
        if !noteRow.isHidden { noteLabel.stringValue = machine.trimmedComment }

        flagLabel.stringValue = machine.countryFlag ?? ""
        flagLabel.isHidden = machine.countryFlag == nil
        fallbackIcon.isHidden = machine.countryFlag != nil
        nameLabel.stringValue = currentRedacted == .all ? "••••••" : machine.name
        nameLabel.font = NSFont.systemFont(ofSize: isCompact ? 12.5 : 13.5, weight: .semibold)

        if !isCompact, currentShowRenewal, let badge = machine.renewalBadge() {
            let tint: NSColor = switch badge.urgency {
            case .expired: .systemRed
            case .urgent, .soon: .systemOrange
            case .normal: RXNativeColor.inkSecondary
            }
            renewalIcon.contentTintColor = tint
            renewalLabel.stringValue = badge.text
            renewalLabel.textColor = tint
            renewalPill.layer?.backgroundColor = {
                var color = NSColor.clear.cgColor
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    color = tint.withAlphaComponent(0.14).cgColor
                }
                return color
            }()
            renewalPill.isHidden = false
        } else {
            renewalPill.isHidden = true
        }

        let port = (machine.remotePort.isEmpty || machine.remotePort == "22") ? "" : ":\(machine.remotePort)"
        let addr = currentRedacted != .none ? "••••••" : "\(machine.remoteAddress)\(port)"

        if let session, session.phase == .connected, session.status.hasData {
            let status = session.status
            updateStatusPulse(!isCompact, color: RXNativeColor.success)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
            }
            let os = status.system.releaseName.replacingOccurrences(of: " GNU/Linux", with: "").replacingOccurrences(of: " Linux", with: "")
            let upText = status.system.uptimeSec > 0 ? "up \(RXFormat.duration(status.system.uptimeSec))" : ""
            if let osImg = OSLogo.platformImage(for: status.system.releaseName) {
                let tint = OSLogo.platformTintColor(for: status.system.releaseName)
                subtitleIcon.image = osImg
                subtitleIcon.contentTintColor = tint
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    subtitleBadge.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
                    subtitleBadge.layer?.borderColor = tint.withAlphaComponent(0.24).cgColor
                }
                subtitleBadge.layer?.borderWidth = 0.5
                subtitleBadge.toolTip = status.system.releaseName
            } else {
                subtitleIcon.image = NSImage(systemSymbolName: upText.isEmpty ? "desktopcomputer" : "clock", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 9.5, weight: .medium))
                subtitleIcon.contentTintColor = RXNativeColor.inkTertiary
                subtitleBadge.layer?.backgroundColor = NSColor.clear.cgColor
                subtitleBadge.layer?.borderWidth = 0
                subtitleBadge.toolTip = nil
            }
            subtitleBadge.isHidden = false
            subtitleLabel.stringValue = [os, upText].filter { !$0.isEmpty }.joined(separator: " · ")

            let cpu = Double(status.processor.summary.sumUsed)
            let mem = status.memoryUsedPercent
            let disk = status.primaryDiskUsedPercent
            let up = Double(status.physicalTransmitPerSecond)
            let down = Double(status.physicalReceivePerSecond)

            stateRow.isHidden = true
            netGroup.isHidden = false
            offlineAddrGroup.isHidden = true
            loadBadge.isHidden = false

            if currentStyle == .telemetry {
                standardBars.isHidden = true
                telemetryRow.isHidden = false
                cpuRing.update(percent: cpu, reset: resetMetrics)
                memRing.update(percent: mem, reset: resetMetrics)
                diskRing.update(percent: disk, reset: resetMetrics)
                sparkline.update(values: session.history.cpu, pulse: true)
            } else {
                standardBars.isHidden = false
                telemetryRow.isHidden = true
                cpuBar.update(title: String(localized: "CPU"), symbol: "cpu", percent: cpu, detail: isCompact ? nil : "\(status.cores)c", compact: isCompact, reset: resetMetrics)
                if showsSwap, status.memory.swapTotal > 0 {
                    let swapPct = status.memory.swapUsed * 100
                    memBar.update(title: String(localized: "Swap"), symbol: "arrow.left.arrow.right", percent: swapPct, detail: isCompact ? nil : ShortBytes.string(max(0, status.memory.swapTotal - status.memory.swapFree) * 1000), compact: isCompact, reset: resetMetrics)
                } else {
                    memBar.update(title: String(localized: "Memory"), symbol: "memorychip", percent: mem, detail: isCompact || status.memory.memTotal <= 0 ? nil : "\(ShortBytes.string(status.memoryUsedKB * 1000))/\(ShortBytes.string(status.memory.memTotal * 1000))", compact: isCompact, reset: resetMetrics)
                }
                diskBar.update(title: String(localized: "Disk"), symbol: "internaldrive", percent: disk, detail: nil, compact: isCompact, reset: resetMetrics)
            }

            if showsNetTotals {
                let phys = status.network.elements.filter { !NetworkFilter.isVirtual($0.device) }
                let txTot = Double(phys.map(\.txBytesTotal).reduce(0, +))
                let rxTot = Double(phys.map(\.rxBytesTotal).reduce(0, +))
                netUpLabel.rxSetNumericText(ShortBytes.string(txTot), reset: resetMetrics)
                netDownLabel.rxSetNumericText(ShortBytes.string(rxTot), reset: resetMetrics)
            } else {
                netUpLabel.rxSetNumericText("\(ShortBytes.string(up))/s", reset: resetMetrics)
                netDownLabel.rxSetNumericText("\(ShortBytes.string(down))/s", reset: resetMetrics)
            }
            let load1 = Double(status.system.load1)
            let loadRatio = load1 / Double(max(1, status.cores))
            let loadTint: NSColor = loadRatio >= 1.0 ? .systemRed : (loadRatio >= 0.75 ? .systemOrange : RXNativeColor.inkSecondary)
            loadIcon.contentTintColor = loadTint
            footerRight.textColor = loadTint
            footerRight.rxSetNumericText(String(format: "%.2f · %.2f", load1, Double(status.system.load5)), reset: resetMetrics)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                loadBadge.layer?.backgroundColor = (loadRatio >= 0.75 ? loadTint.withAlphaComponent(0.12) : RXNativeColor.surfaceSunken.withAlphaComponent(0.7)).cgColor
            }
        } else {
            subtitleIcon.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9.5, weight: .medium))
            subtitleIcon.contentTintColor = RXNativeColor.inkTertiary
            subtitleBadge.layer?.backgroundColor = NSColor.clear.cgColor
            subtitleBadge.layer?.borderWidth = 0
            subtitleBadge.toolTip = nil
            subtitleBadge.isHidden = false
            subtitleLabel.stringValue = addr
            standardBars.isHidden = true
            telemetryRow.isHidden = true
            stateRow.isHidden = false
            netGroup.isHidden = true
            offlineAddrGroup.isHidden = false
            loadBadge.isHidden = true
            sparkline.stopPulse()

            let sftpConnected = SFTPStatusCenter.shared.isConnected(machine.id)
            stateRow.toolTip = nil
            if sftpConnected {
                updateStatusPulse(false, color: RXNativeColor.success)
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
                }
                stateIcon.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
                stateIcon.contentTintColor = RXNativeColor.success
                stateLabel.stringValue = String(localized: "SFTP connected")
            } else if let session {
                switch session.phase {
                case .connected where session.metricsUnavailable:
                    updateStatusPulse(false, color: RXNativeColor.success)
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.9).cgColor
                    }
                    stateIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
                    stateIcon.contentTintColor = RXNativeColor.success
                    stateLabel.stringValue = String(localized: "Connected · No metrics")
                    stateRow.toolTip = String(localized: "SSH connected, but shell metrics are unavailable on this host.")
                case .connected, .connecting:
                    updateStatusPulse(!isCompact, color: .systemOrange)
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.85).cgColor
                    }
                    stateIcon.image = NSImage(systemSymbolName: "bolt.horizontal.circle", accessibilityDescription: nil)
                    stateIcon.contentTintColor = .systemOrange
                    stateLabel.stringValue = String(localized: "Connecting…")
                case let .failed(reason):
                    updateStatusPulse(false, color: .systemRed)
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.85).cgColor
                    }
                    stateIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
                    stateIcon.contentTintColor = .systemRed
                    stateLabel.stringValue = reason
                case .closed:
                    updateStatusPulse(false, color: RXNativeColor.inkTertiary)
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        rail.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.3).cgColor
                    }
                    stateIcon.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
                    stateIcon.contentTintColor = RXNativeColor.inkTertiary
                    stateLabel.stringValue = String(localized: "Live status paused")
                }
            } else {
                updateStatusPulse(false, color: NSColor.secondaryLabelColor.withAlphaComponent(0.45))
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    rail.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.3).cgColor
                }
                stateIcon.image = NSImage(systemSymbolName: currentLiveEnabled ? "key" : "pause.circle", accessibilityDescription: nil)
                stateIcon.contentTintColor = RXNativeColor.inkTertiary
                stateLabel.stringValue = currentLiveEnabled
                    ? String(localized: "Add credentials to see live metrics")
                    : String(localized: "Live status paused")
            }
            offlineAddrLabel.stringValue = addr
        }
    }

    private func buildMenu() -> NSMenu? {
        guard let id = machineID else { return nil }
        let menu = NSMenu()
        func add(_ title: String, symbol: String, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add(String(localized: "Open Terminal"), symbol: ServerTool.terminal.systemImage, action: #selector(menuTerminal))
        add(String(localized: "Open Files"), symbol: ServerTool.files.systemImage, action: #selector(menuFiles))
        add(String(localized: "Open Monitor"), symbol: ServerTool.monitor.systemImage, action: #selector(menuMonitor))
        add(String(localized: "New Terminal"), symbol: "plus.rectangle", action: #selector(menuNewTerminal))
        add(String(localized: "Show in Menu Bar"), symbol: "menubar.rectangle", action: #selector(menuMenuBar))
        menu.addItem(.separator())
        add(String(localized: "Edit…"), symbol: "pencil", action: #selector(menuEdit))
        add(String(localized: "Duplicate"), symbol: "plus.square.on.square", action: #selector(menuDuplicate))
        add(String(localized: "Copy Address"), symbol: "doc.on.doc", action: #selector(menuCopyAddress))
        add(String(localized: "Copy SSH Command"), symbol: "chevron.left.forwardslash.chevron.right", action: #selector(menuCopySSH))
        add(String(localized: "Forget Host Key…"), symbol: "key.slash", action: #selector(menuForgetHostKey))
        menu.addItem(.separator())
        add(String(localized: "Move to Top"), symbol: "arrow.up.to.line", action: #selector(menuMoveToTop))
        add(String(localized: "Move to Bottom"), symbol: "arrow.down.to.line", action: #selector(menuMoveToBottom))
        menu.addItem(.separator())
        add(String(localized: "Delete…"), symbol: "trash", action: #selector(menuDelete))
        _ = id
        return menu
    }

    @objc private func toggleSwap() { showsSwap.toggle(); if let id = machineID { render(session: LiveStatusCenter.shared.session(for: id)) } }
    @objc private func toggleNetTotals() { showsNetTotals.toggle(); if let id = machineID { render(session: LiveStatusCenter.shared.session(for: id)) } }
    @objc private func tapTerminal() { if let id = machineID { ServerTool.terminal.show(id) } }
    @objc private func tapFiles() { if let id = machineID { ServerTool.files.show(id) } }
    @objc private func tapMonitor() { if let id = machineID { ServerTool.monitor.show(id) } }
    @objc private func menuTerminal() { tapTerminal() }
    @objc private func menuFiles() { tapFiles() }
    @objc private func menuMonitor() { tapMonitor() }
    @objc private func menuNewTerminal() { if let id = machineID { AppRouter.shared.openTerminal(machine: id) } }
    @objc private func menuMenuBar() { if let id = machineID { AppRouter.shared.showInMenuBar(machine: id) } }
    @objc private func menuEdit() { if let id = machineID { ServerActions.edit(id) } }
    @objc private func menuDuplicate() { if let id = machineID { ServerActions.duplicate(id) } }
    @objc private func menuCopyAddress() { if let id = machineID { ServerActions.copyAddress(id) } }
    @objc private func menuCopySSH() { if let id = machineID { ServerActions.copyCommand(id) } }
    @objc private func menuForgetHostKey() { if let id = machineID { ServerActions.forgetHostKey(id) } }
    @objc private func menuMoveToTop() { onMoveToTop?() }
    @objc private func menuMoveToBottom() { onMoveToBottom?() }
    @objc private func menuDelete() { if let id = machineID { ServerActions.delete([id]) } }
}

private final class HomeCardInteractiveView: NSView {
    var onClick: (() -> Void)?
    var onContextMenu: (() -> NSMenu?)?
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p), event.clickCount == 1 {
            onClick?()
        }
        super.mouseUp(with: event)
    }

    override func menu(for _: NSEvent) -> NSMenu? {
        onContextMenu?()
    }
}

private final class HomeCardMiniBar: NSView {
    private let iconView = NSImageView()
    private let titleLbl = NSTextField(labelWithString: "")
    private let pctLbl = NSTextField(labelWithString: "0%")
    private let detailLbl = NSTextField(labelWithString: "")
    private let trackLayer = CAShapeLayer()
    private let fillLayer = CAShapeLayer()
    private let base: NSColor
    private var currentSymbol: String
    private var fraction: CGFloat = 0

    init(title: String, symbol: String, base: NSColor) {
        self.base = base
        self.currentSymbol = symbol
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        iconView.contentTintColor = base
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 11),
            iconView.heightAnchor.constraint(equalToConstant: 11),
        ])

        titleLbl.stringValue = title
        titleLbl.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        titleLbl.textColor = RXNativeColor.inkSecondary
        pctLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        pctLbl.textColor = RXNativeColor.ink
        pctLbl.alignment = .right
        detailLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
        detailLbl.textColor = RXNativeColor.inkTertiary
        detailLbl.lineBreakMode = .byTruncatingTail

        let titleGroup = NSStackView(views: [iconView, titleLbl])
        titleGroup.orientation = .horizontal
        titleGroup.alignment = .centerY
        titleGroup.spacing = 3

        let top = NSStackView(views: [titleGroup, NSView(), pctLbl])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.translatesAutoresizingMaskIntoConstraints = false
        detailLbl.translatesAutoresizingMaskIntoConstraints = false

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 4.5
        trackLayer.lineCap = .round
        fillLayer.fillColor = NSColor.clear.cgColor
        fillLayer.lineWidth = 4.5
        fillLayer.lineCap = .round
        fillLayer.strokeStart = 0
        fillLayer.strokeEnd = 0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)

        addSubview(top)
        addSubview(detailLbl)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 41),
            top.topAnchor.constraint(equalTo: topAnchor),
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailLbl.leadingAnchor.constraint(equalTo: leadingAnchor),
            detailLbl.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailLbl.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateTrackColor()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTrackColor()
    }

    private func updateTrackColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 4 else { return }
        let path = CGMutablePath()
        let y: CGFloat = 17.5
        path.move(to: CGPoint(x: 2.25, y: y))
        path.addLine(to: CGPoint(x: max(2.25, bounds.width - 2.25), y: y))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        fillLayer.frame = bounds
        fillLayer.path = path
        CATransaction.commit()
    }

    func update(title: String, symbol: String, percent: Double, detail: String?, compact: Bool = false, reset: Bool = false) {
        let clamped = max(0, min(100, percent))
        fraction = CGFloat(clamped / 100)
        if symbol != currentSymbol {
            currentSymbol = symbol
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        }
        titleLbl.stringValue = title
        titleLbl.isHidden = compact
        toolTip = compact ? title : nil
        pctLbl.rxSetNumericText("\(Int(clamped.rounded()))%", reset: reset)
        detailLbl.stringValue = detail ?? ""
        detailLbl.isHidden = detail == nil
        let color = RXNativeColor.usage(clamped, base: base)
        iconView.contentTintColor = color
        if reset || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.strokeColor = color.cgColor
            fillLayer.strokeEnd = fraction
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.28)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            fillLayer.strokeColor = color.cgColor
            fillLayer.strokeEnd = fraction
            CATransaction.commit()
        }
    }
}

private final class HomeCardRingView: NSView {
    private let base: NSColor
    private var fraction: CGFloat = 0
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let iconView = NSImageView()
    private let titleLbl = NSTextField(labelWithString: "")
    private let pctLbl = NSTextField(labelWithString: "0%")

    init(title: String, symbol: String, base: NSColor) {
        self.base = base
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 54), heightAnchor.constraint(equalToConstant: 64)])

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 4.5
        progressLayer.fillColor = NSColor.clear.cgColor
        progressLayer.lineWidth = 4.5
        progressLayer.lineCap = .round
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = 0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(progressLayer)

        pctLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        pctLbl.textColor = RXNativeColor.ink
        pctLbl.alignment = .center
        pctLbl.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .semibold))
        iconView.contentTintColor = base
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLbl.stringValue = title
        titleLbl.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        titleLbl.textColor = RXNativeColor.inkSecondary
        titleLbl.alignment = .center

        let caption = NSStackView(views: [iconView, titleLbl])
        caption.orientation = .horizontal
        caption.alignment = .centerY
        caption.spacing = 2
        caption.translatesAutoresizingMaskIntoConstraints = false

        addSubview(pctLbl)
        addSubview(caption)
        NSLayoutConstraint.activate([
            pctLbl.centerXAnchor.constraint(equalTo: centerXAnchor),
            pctLbl.centerYAnchor.constraint(equalTo: topAnchor, constant: 24),
            caption.centerXAnchor.constraint(equalTo: centerXAnchor),
            caption.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.height - 24)
        let path = CGMutablePath()
        path.addArc(center: center, radius: 19, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 2, clockwise: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.path = path
        progressLayer.frame = bounds
        progressLayer.path = path
        CATransaction.commit()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = RXNativeColor.usage(Double(fraction * 100), base: base)
            trackLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
            progressLayer.strokeColor = color.cgColor
            iconView.contentTintColor = color
        }
    }

    func update(percent: Double, reset: Bool = false) {
        let clamped = max(0, min(100, percent))
        fraction = CGFloat(clamped / 100)
        pctLbl.rxSetNumericText("\(Int(clamped.rounded()))%", reset: reset)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = RXNativeColor.usage(clamped, base: base)
            iconView.contentTintColor = color
            if reset || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                progressLayer.strokeColor = color.cgColor
                progressLayer.strokeEnd = fraction
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.32)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                progressLayer.strokeColor = color.cgColor
                progressLayer.strokeEnd = fraction
                CATransaction.commit()
            }
        }
    }
}

private final class HomeCardSparklineView: NSView {
    private var values: [Double] = []
    private let gradientLayer = CAGradientLayer()
    private let fillMask = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let dotHalo = CAShapeLayer()
    private let dotLayer = CAShapeLayer()
    private var isPulsing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        gradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.mask = fillMask
        layer?.addSublayer(gradientLayer)

        lineLayer.fillColor = NSColor.clear.cgColor
        lineLayer.lineWidth = 1.6
        lineLayer.lineCap = .round
        lineLayer.lineJoin = .round
        layer?.addSublayer(lineLayer)

        dotHalo.opacity = 0
        layer?.addSublayer(dotHalo)
        layer?.addSublayer(dotLayer)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            gradientLayer.colors = [
                RXNativeColor.accent.withAlphaComponent(0.24).cgColor,
                RXNativeColor.accent.withAlphaComponent(0.02).cgColor,
            ]
            lineLayer.strokeColor = RXNativeColor.accent.cgColor
            dotLayer.fillColor = RXNativeColor.accent.cgColor
            dotHalo.fillColor = RXNativeColor.accent.withAlphaComponent(0.32).cgColor
        }
    }

    func update(values: [Double], pulse: Bool = false) {
        self.values = Array(values.suffix(36))
        rebuildPaths()
        if pulse, self.values.count >= 2, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            startPulse()
        } else {
            stopPulse()
        }
    }

    func stopPulse() {
        isPulsing = false
        dotHalo.removeAllAnimations()
        dotHalo.opacity = 0
    }

    private func startPulse() {
        guard !isPulsing else { return }
        isPulsing = true
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 2.6
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.65
        fade.toValue = 0.0
        let grp = CAAnimationGroup()
        grp.animations = [scale, fade]
        grp.duration = 1.8
        grp.repeatCount = .infinity
        grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dotHalo.add(grp, forKey: "sparkPulse")
    }

    override func layout() {
        super.layout()
        rebuildPaths()
    }

    private func rebuildPaths() {
        let w = bounds.width
        let h = bounds.height
        guard values.count >= 2, w > 4, h > 4 else {
            lineLayer.path = nil
            fillMask.path = nil
            dotLayer.path = nil
            dotHalo.path = nil
            return
        }
        let plotW = w - 4
        let stepX = plotW / CGFloat(values.count - 1)
        let line = CGMutablePath()
        let fill = CGMutablePath()
        var lastPoint = CGPoint.zero
        for (i, raw) in values.enumerated() {
            let x = CGFloat(i) * stepX + 1
            let y = max(3, min(h - 3, CGFloat(max(0, min(100, raw)) / 100.0) * (h - 6) + 3))
            let pt = CGPoint(x: x, y: y)
            if i == 0 {
                line.move(to: pt)
                fill.move(to: CGPoint(x: x, y: 0))
                fill.addLine(to: pt)
            } else {
                line.addLine(to: pt)
                fill.addLine(to: pt)
            }
            lastPoint = pt
        }
        fill.addLine(to: CGPoint(x: lastPoint.x, y: 0))
        fill.closeSubpath()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        fillMask.frame = bounds
        fillMask.path = fill
        lineLayer.frame = bounds
        lineLayer.path = line
        dotLayer.frame = bounds
        dotLayer.path = CGPath(ellipseIn: CGRect(x: lastPoint.x - 2.5, y: lastPoint.y - 2.5, width: 5, height: 5), transform: nil)
        dotHalo.frame = CGRect(x: lastPoint.x - 6, y: lastPoint.y - 6, width: 12, height: 12)
        dotHalo.path = CGPath(ellipseIn: CGRect(x: 3, y: 3, width: 6, height: 6), transform: nil)
        CATransaction.commit()
    }
}
