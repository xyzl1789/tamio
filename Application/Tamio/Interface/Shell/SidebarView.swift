//
//  SidebarView.swift
//  Tamio (macOS)
//
//  Pure AppKit source-list sidebar matching AppKit's exact row heights,
//  icon centres, rounded grey selection pill, mouse-down selection, and
//  context menus, with zero SwiftUI row re-renders.
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioDesign
import TamioModule

struct SidebarView: View {
    var body: some View {
        SidebarViewBridge()
    }
}

private struct SidebarViewBridge: NSViewControllerRepresentable {
    func makeNSViewController(context _: Context) -> SidebarViewController {
        SidebarViewController()
    }

    func updateNSViewController(_: SidebarViewController, context _: Context) {}
}

// MARK: - Shared Types (preserved for callers)

struct SidebarMetrics: Equatable {
    var rowHeight: CGFloat
    var fontSize: CGFloat
    var iconSize: CGFloat
    var iconCenter: CGFloat
    var titleLeading: CGFloat
    var nameLeading: CGFloat { iconCenter - iconSize / 2 }

    static let inset: CGFloat = 10

    static let small = SidebarMetrics(rowHeight: 25, fontSize: 10, iconSize: 15, iconCenter: 18.5, titleLeading: 36)
    static let medium = SidebarMetrics(rowHeight: 32, fontSize: 13, iconSize: 17, iconCenter: 19.25, titleLeading: 36.5)
    static let large = SidebarMetrics(rowHeight: 40, fontSize: 15, iconSize: 19.5, iconCenter: 20.25, titleLeading: 38.5)

    static var current: SidebarMetrics {
        switch UserDefaults.standard.integer(forKey: "NSTableViewDefaultSizeMode") {
        case 1: return .small
        case 3: return .large
        default: return .medium
        }
    }
}

private struct SidebarMetricsKey: EnvironmentKey {
    static let defaultValue = SidebarMetrics.medium
}

private struct SidebarSelectedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var sidebarMetrics: SidebarMetrics {
        get { self[SidebarMetricsKey.self] }
        set { self[SidebarMetricsKey.self] = newValue }
    }

    var isSidebarRowSelected: Bool {
        get { self[SidebarSelectedKey.self] }
        set { self[SidebarSelectedKey.self] = newValue }
    }
}

/// Dynamic sidebar color tokens that avoid eagerly flattening
/// `NSColor.labelColor.withAlphaComponent(...)` into a static Light-mode color (#19).
private enum SidebarPalette {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func icon(selected: Bool) -> NSColor {
        dynamic(
            light: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: selected ? 1.0 : 0.82),
            dark: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: selected ? 1.0 : 0.90)
        )
    }

    static let toolIcon = dynamic(
        light: NSColor(srgbRed: 0.37, green: 0.38, blue: 0.41, alpha: 0.88),
        dark: NSColor(srgbRed: 0.82, green: 0.84, blue: 0.88, alpha: 0.90)
    )

    static let sectionTitle = dynamic(
        light: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.42),
        dark: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.99, alpha: 0.50)
    )

    static func badge(selected: Bool) -> NSColor {
        dynamic(
            light: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: selected ? 0.58 : 0.46),
            dark: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.99, alpha: selected ? 0.74 : 0.62)
        )
    }

    static func closeAll(hovered: Bool) -> NSColor {
        dynamic(
            light: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: hovered ? 0.78 : 0.40),
            dark: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.99, alpha: hovered ? 0.88 : 0.52)
        )
    }

    static let selectionFill = dynamic(
        light: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.095),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.145)
    )

    static let closeHoverFill = dynamic(
        light: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16)
    )

    static let closeIconResting = dynamic(
        light: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.52),
        dark: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.99, alpha: 0.68)
    )
}

enum SidebarIcon: String {
    case home = "house"
    case assistant = "sparkles"
    case mcp = "link"
    case servers = "server.rack"
    case identities = "key"
    case snippets = "chevron.left.forwardslash.chevron.right"
    case portForward = "arrow.left.arrow.right"
    case settings = "gearshape"
    case terminal
    case files = "folder"
    case monitor = "waveform.path.ecg"

    var image: Image { Image(rx: rawValue) }

    @MainActor
    func nsImage(size: CGFloat) -> NSImage? {
        let base = RXIcon.appKitImage(rawValue) ?? NSImage(systemSymbolName: rawValue, accessibilityDescription: nil)
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let configured = base?.withSymbolConfiguration(cfg) ?? base
        configured?.isTemplate = true
        return configured
    }

    init(_ tool: ServerTool) {
        switch tool {
        case .terminal: self = .terminal
        case .files: self = .files
        case .monitor: self = .monitor
        }
    }
}

// MARK: - Pure AppKit Sidebar Controller

@MainActor
private final class SidebarViewController: NSViewController {
    private enum Selection: Equatable {
        case place(Route)
        case owner(SessionOwner)
        case terminal(UUID)
    }

    private let store = TamioStore.shared
    private let router = AppRouter.shared
    private let terminals = TerminalManager.shared
    private let monitors = MonitorCenter.shared
    private let transfers = FileTransferManager.shared
    private let agentBridge = AgentBridge.shared
    private let updateCenter = UpdateCenter.shared
    private let assistant = ServerAssistant.shared

    private let scrollView = NSScrollView()
    private let docView = FlippedDocumentView()
    private let listStack = NSStackView()
    private let bottomStack = NSStackView()
    private let keyNoticeView = SidebarKeyNoticeView()
    private let updateNoticeView = SidebarUpdateNoticeView()
    private let settingsRowContainer = NSView()

    private var cancellables = Set<AnyCancellable>()
    private var assistantPulseTimer: Bool = false
    private var rebuildScheduled = false
    private var lastListSignature = ""

    private var currentSelection: Selection? {
        if case let .terminal(id) = router.route,
           let owner = router.owner(of: router.route),
           router.terminals(of: owner).count > 1
        {
            return .terminal(id)
        }
        if router.route.isSession {
            return router.owner(of: router.route).map(Selection.owner)
        }
        return .place(router.route)
    }

    override func loadView() {
        let root = SlideBlockingView()
        root.translatesAutoresizingMaskIntoConstraints = false

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        docView.translatesAutoresizingMaskIntoConstraints = false
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0
        listStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(listStack)
        scrollView.documentView = docView

        bottomStack.orientation = .vertical
        bottomStack.alignment = .leading
        bottomStack.spacing = RX.Space.s2
        bottomStack.translatesAutoresizingMaskIntoConstraints = false

        settingsRowContainer.translatesAutoresizingMaskIntoConstraints = false
        settingsRowContainer.heightAnchor.constraint(equalToConstant: 48).isActive = true

        bottomStack.addArrangedSubview(keyNoticeView)
        bottomStack.addArrangedSubview(updateNoticeView)
        bottomStack.addArrangedSubview(settingsRowContainer)

        root.addSubview(scrollView)
        root.addSubview(bottomStack)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomStack.topAnchor, constant: -4),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            listStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: SidebarMetrics.inset),
            listStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -SidebarMetrics.inset),
            listStack.topAnchor.constraint(equalTo: docView.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -8),

            bottomStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: SidebarMetrics.inset),
            bottomStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -SidebarMetrics.inset),
            bottomStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            keyNoticeView.widthAnchor.constraint(equalTo: bottomStack.widthAnchor),
            updateNoticeView.widthAnchor.constraint(equalTo: bottomStack.widthAnchor),
            settingsRowContainer.widthAnchor.constraint(equalTo: bottomStack.widthAnchor),
        ])

        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        updateNoticeView.onTap = { [weak self] in
            self?.updateCenter.checkNow()
        }
        bindObservers()
        rebuild(force: true)
    }

    private func bindObservers() {
        let publishers: [AnyPublisher<Void, Never>] = [
            store.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            router.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            terminals.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            monitors.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            transfers.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            agentBridge.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            updateCenter.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(publishers)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.scheduleRebuild() }
            .store(in: &cancellables)
        observeAssistant()
    }

    private func observeAssistant() {
        withObservationTracking {
            _ = assistant.pendingApprovalConversationIDs.isEmpty
            _ = assistant.executingConversationIDs.isEmpty
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleRebuild()
                self.observeAssistant()
            }
        }
    }

    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rebuildScheduled = false
            self.rebuild(force: false)
        }
    }

    private func rebuild(force: Bool) {
        let metrics = SidebarMetrics.current
        let selection = currentSelection
        let openOwners = router.openOwners
        let hasApproval = !assistant.pendingApprovalConversationIDs.isEmpty
        let isRunning = !assistant.executingConversationIDs.isEmpty
        let mcpRunning = agentBridge.isRunning

        keyNoticeView.isHidden = TamioStore.savesChanges
        updateNoticeView.update(center: updateCenter)

        let signature = [
            "\(metrics.rowHeight)",
            "\(selection.debugDescription)",
            "\(store.machineGroup.count)",
            "\(store.identityGroup.shared.count)",
            "\(store.snippetGroup.count)",
            "\(store.portForwardGroup.count)",
            "\(store.machineRedacted)",
            "\(mcpRunning)",
            "\(hasApproval)",
            "\(isRunning)",
            openOwners.map { owner in
                let routes = router.routes(of: owner).map { "\($0)" }.joined(separator: ",")
                let terms = router.terminals(of: owner).map { "\($0.id)|\($0.closed)|\($0.sidebarTitle)" }.joined(separator: ",")
                return "\(ownerTitle(owner)):\(routes):\(terms)"
            }.joined(separator: ";"),
        ].joined(separator: "|")

        guard force || signature != lastListSignature else { return }
        lastListSignature = signature

        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        // Primary places
        addPlace(.home, String(localized: "Home"), icon: .home, metrics: metrics, selected: selection == .place(.home))

        let assistantTrailing: NSView? = {
            if hasApproval {
                let iv = NSImageView()
                iv.image = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: nil)
                iv.contentTintColor = .systemOrange
                iv.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
                iv.toolTip = String(localized: "AI Assistant is waiting for approval")
                return iv
            } else if isRunning {
                let dot = SidebarDotView(color: RXNativeColor.accent, size: 6, pulse: true)
                dot.toolTip = String(localized: "AI Assistant is running")
                return dot
            }
            return nil
        }()
        addPlace(.assistant, String(localized: "Assistant"), icon: .assistant, metrics: metrics, selected: selection == .place(.assistant), trailingView: assistantTrailing)

        let mcpDot = SidebarDotView(color: mcpRunning ? RXNativeColor.success : RXNativeColor.inkTertiary, size: 6, pulse: false)
        addPlace(.mcp, String(localized: "MCP"), icon: .mcp, metrics: metrics, selected: selection == .place(.mcp), trailingView: mcpDot)

        // Manage
        addHeader(String(localized: "Manage"))
        addPlace(.servers, String(localized: "Servers"), icon: .servers, badge: store.machineGroup.count, metrics: metrics, selected: selection == .place(.servers))
        addPlace(.identities, String(localized: "Identities"), icon: .identities, badge: store.identityGroup.shared.count, metrics: metrics, selected: selection == .place(.identities))
        addPlace(.snippets, String(localized: "Snippets"), icon: .snippets, badge: store.snippetGroup.count, metrics: metrics, selected: selection == .place(.snippets))
        addPlace(.portForward, String(localized: "Port Forward"), icon: .portForward, badge: store.portForwardGroup.count, metrics: metrics, selected: selection == .place(.portForward))

        // Sessions
        if !openOwners.isEmpty {
            addSessionsHeader(totalRoutes: router.sessionRoutes.count)
            for owner in openOwners {
                addOwnerRow(owner, metrics: metrics, selected: selection == .owner(owner))
                let ownerTerminals = router.terminals(of: owner)
                if ownerTerminals.count > 1 {
                    for context in ownerTerminals {
                        addTerminalRow(context, metrics: metrics, selected: selection == .terminal(context.id))
                    }
                }
            }
        }

        // Settings pinned row
        for sub in settingsRowContainer.subviews { sub.removeFromSuperview() }
        let settingsRow = SidebarRowView(height: metrics.rowHeight, isSelected: selection == .place(.settings))
        settingsRow.configurePlace(
            title: String(localized: "Settings"),
            icon: .settings,
            badge: 0,
            metrics: metrics,
            isSelected: selection == .place(.settings),
            trailingView: nil
        )
        settingsRow.toolTip = String(localized: "Settings (⌘,)")
        settingsRow.onSelect = { [weak self] in self?.router.route = .settings }
        settingsRow.translatesAutoresizingMaskIntoConstraints = false
        settingsRowContainer.addSubview(settingsRow)
        NSLayoutConstraint.activate([
            settingsRow.leadingAnchor.constraint(equalTo: settingsRowContainer.leadingAnchor),
            settingsRow.trailingAnchor.constraint(equalTo: settingsRowContainer.trailingAnchor),
            settingsRow.topAnchor.constraint(equalTo: settingsRowContainer.topAnchor),
        ])
    }

    private func addPlace(
        _ route: Route,
        _ title: String,
        icon: SidebarIcon,
        badge: Int = 0,
        metrics: SidebarMetrics,
        selected: Bool,
        trailingView: NSView? = nil
    ) {
        let row = SidebarRowView(height: metrics.rowHeight, isSelected: selected)
        row.configurePlace(title: title, icon: icon, badge: badge, metrics: metrics, isSelected: selected, trailingView: trailingView)
        row.onSelect = { [weak self] in self?.router.route = route }
        addRow(row)
    }

    private func addHeader(_ title: String) {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = SidebarPalette.sectionTitle
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 32),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -3),
        ])
        addRow(container)
    }

    private func addSessionsHeader(totalRoutes: Int) {
        let header = SidebarSessionsHeaderView(
            title: String(localized: "Sessions"),
            showsCloseAll: totalRoutes > 1
        )
        header.onCloseAll = { [weak self] in
            self?.closeAllSessionsWithConfirmation()
        }
        header.menuProvider = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            menu.addItem(self.makeMenuItem(String(localized: "Close All Sessions")) { [weak self] in
                self?.closeAllSessionsWithConfirmation()
            })
            return menu
        }
        addRow(header)
    }

    private func addOwnerRow(_ owner: SessionOwner, metrics: SidebarMetrics, selected: Bool) {
        let rawTitle = ownerTitle(owner)
        let displayed = store.machineRedacted == .all ? "••••••" : rawTitle
        let routes = router.routes(of: owner)
        let openTools = ServerTool.allCases.filter { tool in
            routes.contains { route in
                switch (tool, route) {
                case (.terminal, .terminal), (.files, .transfer), (.monitor, .monitor): return true
                default: return false
                }
            }
        }
        let isServer: Bool
        if case .server = owner { isServer = true } else { isServer = false }

        let row = SidebarRowView(height: metrics.rowHeight, isSelected: selected)
        row.configureOwner(title: displayed, openTools: isServer ? openTools : [], metrics: metrics, isSelected: selected)
        row.toolTip = String(localized: "\(rawTitle) · \(openTools.map(\.title).joined(separator: ", ")) open")
        row.closeToolTip = routes.count > 1 ? String(localized: "Close All") : String(localized: "Close \(rawTitle)")
        row.onSelect = { [weak self] in self?.router.show(owner) }
        row.onClose = { [weak self] in self?.closeOwner(owner, title: rawTitle) }
        row.menuProvider = { [weak self] in self?.makeOwnerMenu(owner, title: rawTitle) }
        addRow(row)
    }

    private func addTerminalRow(_ context: TerminalManager.Context, metrics: SidebarMetrics, selected: Bool) {
        let row = SidebarRowView(height: metrics.rowHeight, isSelected: selected)
        row.configureTerminal(title: context.sidebarTitle, closed: context.closed, metrics: metrics, isSelected: selected)
        row.toolTip = context.navigationSubtitle.isEmpty ? context.sidebarTitle : context.navigationSubtitle
        row.closeToolTip = String(localized: "Close \(context.sidebarTitle)")
        row.onSelect = { [weak self] in self?.router.route = .terminal(context.id) }
        row.onClose = { TerminalSessionActions.close(context) }
        row.menuProvider = { [weak self] in self?.makeTerminalMenu(context) }
        addRow(row)
    }

    private func closeOwner(_ owner: SessionOwner, title: String) {
        let routes = router.routes(of: owner)
        guard let only = routes.first else { return }
        if routes.count == 1 {
            switch only {
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalSessionActions.close(context)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferSessionActions.close(context)
                }
            case let .monitor(id):
                monitors.end(id)
            default:
                break
            }
            return
        }
        Dialogs.requiresConfirmation(
            message: String(localized: "Close everything open on \(title)?"),
            confirmTitle: String(localized: "Close All"),
            destructive: true
        ) { confirmed in
            if confirmed { AppRouter.shared.closeAll(owner) }
        }
    }

    private func closeAllSessionsWithConfirmation() {
        let hasLiveTerminal = terminals.sessionContexts.contains { !$0.closed }
        let hasActiveTransfer = transfers.transfers.contains(where: \.isProgressRunning) || !TransferQueue.shared.active.isEmpty
        if !hasLiveTerminal, !hasActiveTransfer {
            AppRouter.shared.closeAllSessions()
            return
        }
        Dialogs.requiresConfirmation(
            message: String(localized: "Close all open sessions?"),
            informative: String(localized: "Anything running in them is stopped."),
            confirmTitle: String(localized: "Close All"),
            destructive: true
        ) { confirmed in
            if confirmed { AppRouter.shared.closeAllSessions() }
        }
    }

    private func addRow(_ view: NSView) {
        listStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
    }

    private func ownerTitle(_ owner: SessionOwner) -> String {
        switch owner {
        case let .server(id):
            let machine = store.machineGroup[id]
            return [machine.countryFlag, machine.name].compactMap(\.self).joined(separator: " ")
        case let .command(id):
            return terminals.sessionContexts.first { $0.id == id }?.displayName ?? String(localized: "Terminal")
        }
    }

    private func makeOwnerMenu(_ owner: SessionOwner, title: String) -> NSMenu {
        let menu = NSMenu()
        let routes = router.routes(of: owner)
        if let terminal = router.terminals(of: owner).first {
            let dup = makeMenuItem(String(localized: "Duplicate Terminal")) { terminal.duplicate() }
            menu.addItem(dup)
            menu.addItem(.separator())
        }
        for route in routes {
            switch route {
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    if context.closed {
                        menu.addItem(makeMenuItem(String(localized: "Reconnect \(context.sidebarTitle)")) { context.reconnect() })
                    }
                    menu.addItem(makeMenuItem(String(localized: "Close \(context.sidebarTitle)")) { TerminalSessionActions.close(context) })
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    menu.addItem(makeMenuItem(String(localized: "Close Files")) { FileTransferSessionActions.close(context) })
                }
            case let .monitor(id):
                menu.addItem(makeMenuItem(String(localized: "Close Monitor")) { MonitorCenter.shared.end(id) })
            default:
                break
            }
        }
        if routes.count > 1 {
            menu.addItem(.separator())
            menu.addItem(makeMenuItem(String(localized: "Close All")) {
                Dialogs.requiresConfirmation(
                    message: String(localized: "Close everything open on \(title)?"),
                    confirmTitle: String(localized: "Close All"),
                    destructive: true
                ) { confirmed in
                    if confirmed { AppRouter.shared.closeAll(owner) }
                }
            })
        }
        if router.sessionRoutes.count > 1 {
            if routes.count <= 1 { menu.addItem(.separator()) }
            menu.addItem(makeMenuItem(String(localized: "Close All Sessions")) { [weak self] in
                self?.closeAllSessionsWithConfirmation()
            })
        }
        return menu
    }

    private func makeTerminalMenu(_ context: TerminalManager.Context) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(makeMenuItem(String(localized: "Duplicate Terminal")) { context.duplicate() })
        if context.closed {
            menu.addItem(makeMenuItem(String(localized: "Reconnect")) { context.reconnect() })
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(String(localized: "Close Terminal")) { TerminalSessionActions.close(context) })
        if router.sessionRoutes.count > 1 {
            menu.addItem(makeMenuItem(String(localized: "Close All Sessions")) { [weak self] in
                self?.closeAllSessionsWithConfirmation()
            })
        }
        return menu
    }

    private func makeMenuItem(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = SidebarMenuActionItem(title: title, handler: action)
        return item
    }
}

// MARK: - AppKit Helper Views

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SlideBlockingView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        if SidebarSlide.shared.sliding { return nil }
        return super.hitTest(point)
    }
}

private final class SidebarMenuActionItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) { fatalError() }

    @objc private func invoke() { handler() }
}

private final class SidebarDotView: NSView {
    init(color: NSColor, size: CGFloat, pulse: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = size * 0.5
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
        if pulse, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 0.45
            anim.toValue = 1.0
            anim.duration = 0.9
            anim.autoreverses = true
            anim.repeatCount = .infinity
            layer?.add(anim, forKey: "pulse")
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
}

@MainActor
private final class SidebarCloseButton: NSButton {
    var onPress: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .inline
        title = ""
        image = NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Close"))?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold))
        imagePosition = .imageOnly
        contentTintColor = SidebarPalette.closeIconResting
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        target = self
        action = #selector(handleClick)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func handleClick() {
        onPress?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isHovered ? SidebarPalette.closeHoverFill.cgColor : nil
            contentTintColor = isHovered ? RXNativeColor.ink : SidebarPalette.closeIconResting
        }
    }
}

@MainActor
private final class SidebarSessionsHeaderView: NSView {
    var onCloseAll: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private let closeAllButton = NSButton()
    private let headerLabel = NSTextField(labelWithString: "")
    private var isCloseHovered = false
    private var trackingArea: NSTrackingArea?

    init(title: String, showsCloseAll: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        headerLabel.stringValue = title
        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = SidebarPalette.sectionTitle
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            headerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            headerLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])

        if showsCloseAll {
            closeAllButton.isBordered = false
            closeAllButton.title = ""
            closeAllButton.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: String(localized: "Close All Sessions"))?
                .withSymbolConfiguration(.init(pointSize: 11.5, weight: .regular))
            closeAllButton.imagePosition = .imageOnly
            closeAllButton.contentTintColor = SidebarPalette.closeAll(hovered: false)
            closeAllButton.toolTip = String(localized: "Close All Sessions")
            closeAllButton.target = self
            closeAllButton.action = #selector(handleCloseAll)
            closeAllButton.translatesAutoresizingMaskIntoConstraints = false
            addSubview(closeAllButton)
            NSLayoutConstraint.activate([
                closeAllButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                closeAllButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
                closeAllButton.widthAnchor.constraint(equalToConstant: 18),
                closeAllButton.heightAnchor.constraint(equalToConstant: 18),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            headerLabel.textColor = SidebarPalette.sectionTitle
            closeAllButton.contentTintColor = SidebarPalette.closeAll(hovered: isCloseHovered)
        }
    }

    @objc private func handleCloseAll() {
        onCloseAll?()
    }

    override func menu(for _: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with _: NSEvent) {
        isCloseHovered = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            closeAllButton.contentTintColor = SidebarPalette.closeAll(hovered: true)
        }
    }

    override func mouseExited(with _: NSEvent) {
        isCloseHovered = false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            closeAllButton.contentTintColor = SidebarPalette.closeAll(hovered: false)
        }
    }
}

@MainActor
private final class SidebarRowView: NSView {
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)? {
        didSet {
            guard onClose != nil else { return }
            installCloseButtonIfNeeded()
        }
    }

    var closeToolTip: String? {
        didSet {
            closeButton.toolTip = closeToolTip
            closeButton.setAccessibilityLabel(closeToolTip)
        }
    }

    var menuProvider: (() -> NSMenu?)?

    private let isSelected: Bool
    private let closeButton = SidebarCloseButton()
    private weak var trailingAccessoriesView: NSView?
    private weak var primaryIconView: NSImageView?
    private weak var primaryBadgeLabel: NSTextField?
    private var toolIconViews: [NSImageView] = []
    private var titleTrailingConstraint: NSLayoutConstraint?
    private var restingTitleTrailing: CGFloat = -10
    private var hoverTitleTrailing: CGFloat = -28
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var hasCloseButton = false

    init(height: CGFloat, isSelected: Bool) {
        self.isSelected = isSelected
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
        updateHighlight()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func installCloseButtonIfNeeded() {
        guard !hasCloseButton else { return }
        hasCloseButton = true
        closeButton.alphaValue = 0
        closeButton.isHidden = true
        closeButton.onPress = { [weak self] in self?.onClose?() }
        addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        if let window {
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(local)
            if inside != isHovered {
                isHovered = inside
                updateHoverState(animated: false)
            }
        }
    }

    override func mouseEntered(with _: NSEvent) {
        guard onClose != nil else { return }
        isHovered = true
        updateHoverState(animated: true)
    }

    override func mouseExited(with _: NSEvent) {
        guard onClose != nil else { return }
        isHovered = false
        updateHoverState(animated: true)
    }

    private func updateHoverState(animated: Bool) {
        guard hasCloseButton else { return }
        let showClose = isHovered
        let targetTitleTrailing = showClose ? hoverTitleTrailing : restingTitleTrailing
        if showClose { closeButton.isHidden = false }
        let apply = {
            self.closeButton.alphaValue = showClose ? 1 : 0
            self.trailingAccessoriesView?.alphaValue = showClose ? 0 : 1
            self.titleTrailingConstraint?.constant = targetTitleTrailing
        }
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.allowsImplicitAnimation = true
                apply()
            } completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.isHovered else { return }
                    self.closeButton.isHidden = true
                }
            }
        } else {
            apply()
            if !showClose { closeButton.isHidden = true }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelected ? SidebarPalette.selectionFill.cgColor : nil
            primaryIconView?.contentTintColor = SidebarPalette.icon(selected: isSelected)
            primaryBadgeLabel?.textColor = SidebarPalette.badge(selected: isSelected)
            for iv in toolIconViews {
                iv.contentTintColor = SidebarPalette.toolIcon
            }
        }
    }

    override func mouseDown(with _: NSEvent) {
        onSelect?()
    }

    override func menu(for _: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    func configurePlace(
        title: String,
        icon: SidebarIcon,
        badge: Int,
        metrics: SidebarMetrics,
        isSelected: Bool,
        trailingView: NSView?
    ) {
        let iconView = NSImageView()
        iconView.image = icon.nsImage(size: metrics.iconSize * 0.92)
        iconView.contentTintColor = SidebarPalette.icon(selected: isSelected)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        primaryIconView = iconView

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: metrics.fontSize, weight: isSelected ? .semibold : .regular)
        label.textColor = RXNativeColor.ink
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(label)

        var trailingAnchorRef = trailingAnchor
        var trailingConstant: CGFloat = -10

        if let trailingView {
            trailingView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(trailingView)
            NSLayoutConstraint.activate([
                trailingView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                trailingView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            trailingAnchorRef = trailingView.leadingAnchor
            trailingConstant = -6
        } else if badge > 0 {
            let badgeLabel = NSTextField(labelWithString: "\(badge)")
            badgeLabel.font = .systemFont(ofSize: 11, weight: isSelected ? .semibold : .regular)
            badgeLabel.textColor = SidebarPalette.badge(selected: isSelected)
            badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            primaryBadgeLabel = badgeLabel
            addSubview(badgeLabel)
            NSLayoutConstraint.activate([
                badgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            trailingAnchorRef = badgeLabel.leadingAnchor
            trailingConstant = -4
        }

        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: leadingAnchor, constant: metrics.iconCenter),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: metrics.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: metrics.iconSize),

            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.titleLeading),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchorRef, constant: trailingConstant),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configureOwner(
        title: String,
        openTools: [ServerTool],
        metrics: SidebarMetrics,
        isSelected: Bool
    ) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: metrics.fontSize, weight: isSelected ? .semibold : .regular)
        label.textColor = RXNativeColor.ink
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        let trailingConstraint: NSLayoutConstraint
        if !openTools.isEmpty {
            let icons = NSStackView()
            icons.orientation = .horizontal
            icons.spacing = 3
            icons.translatesAutoresizingMaskIntoConstraints = false
            for tool in openTools {
                let iv = NSImageView()
                iv.image = SidebarIcon(tool).nsImage(size: 11)
                iv.contentTintColor = SidebarPalette.toolIcon
                iv.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    iv.widthAnchor.constraint(equalToConstant: 12),
                    iv.heightAnchor.constraint(equalToConstant: 12),
                ])
                toolIconViews.append(iv)
                icons.addArrangedSubview(iv)
            }
            addSubview(icons)
            trailingAccessoriesView = icons
            NSLayoutConstraint.activate([
                icons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                icons.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            trailingConstraint = label.trailingAnchor.constraint(lessThanOrEqualTo: icons.leadingAnchor, constant: -4)
            restingTitleTrailing = -4
            hoverTitleTrailing = -4
        } else {
            trailingConstraint = label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)
            restingTitleTrailing = -10
            hoverTitleTrailing = -28
        }
        titleTrailingConstraint = trailingConstraint

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.nameLeading),
            trailingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configureTerminal(
        title: String,
        closed: Bool,
        metrics: SidebarMetrics,
        isSelected: Bool
    ) {
        let dot = SidebarDotView(color: closed ? RXNativeColor.inkTertiary : RXNativeColor.success, size: 6, pulse: false)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: metrics.fontSize - 1, weight: isSelected ? .semibold : .regular)
        label.textColor = RXNativeColor.ink
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        addSubview(label)
        let trailingConstraint = label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)
        titleTrailingConstraint = trailingConstraint
        restingTitleTrailing = -10
        hoverTitleTrailing = -28
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.nameLeading + RX.Space.s3),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            trailingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
}

private final class SidebarKeyNoticeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        icon.contentTintColor = RXNativeColor.danger
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: String(localized: "Servers can't be shown"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink

        let body = NSTextField(wrappingLabelWithString: String(localized: "Tamio couldn't read its key from your keychain. Quit Tamio, open it again, and click Allow when asked."))
        body.font = RXNativeFont.help
        body.textColor = RXNativeColor.inkSecondary

        let textStack = NSStackView(views: [title, body])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let row = NSStackView(views: [icon, textStack])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = RX.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: RX.Space.s2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s2),
        ])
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
            layer?.backgroundColor = RXNativeColor.danger.withAlphaComponent(0.12).cgColor
        }
    }
}

@MainActor
private final class SidebarUpdateNoticeView: NSView {
    var onTap: (() -> Void)?

    private let iconView = NSImageView()
    private let headlineLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var isReady = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        toolTip = String(localized: "Show what is new and update")

        iconView.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        headlineLabel.font = RXNativeFont.bodyStrong
        headlineLabel.textColor = RXNativeColor.ink

        subtitleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = RXNativeColor.inkSecondary

        let textStack = NSStackView(views: [headlineLabel, subtitleLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        let row = NSStackView(views: [iconView, textStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = RX.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: RX.Space.s2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s2),
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func mouseDown(with _: NSEvent) {
        onTap?()
    }

    func update(center: UpdateCenter) {
        guard let version = center.available else {
            isHidden = true
            return
        }
        isHidden = false
        if case .readyToRelaunch = center.state {
            isReady = true
            iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        } else {
            isReady = false
            iconView.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        }
        switch center.state {
        case .downloading:
            headlineLabel.stringValue = String(localized: "Downloading update…")
        case .installing:
            headlineLabel.stringValue = String(localized: "Preparing update…")
        case .readyToRelaunch:
            headlineLabel.stringValue = String(localized: "Ready to restart")
        case .relaunching:
            headlineLabel.stringValue = String(localized: "Restarting…")
        default:
            headlineLabel.stringValue = String(localized: "New version available")
        }
        if case let .downloading(_, progress, _, _, _) = center.state {
            subtitleLabel.stringValue = "Tamio \(version) · \(Int((progress * 100).rounded()))%"
        } else {
            subtitleLabel.stringValue = "Tamio \(version)"
        }
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = isReady ? RXNativeColor.success : RXNativeColor.accent
            iconView.contentTintColor = accent
            layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
        }
    }
}
