//
//  MonitorPage.swift
//  Tamio (macOS)
//
//  Pure AppKit Monitor page shell:
//  - Header with flag, server name (respecting redaction), live status badge,
//    `Overview` / `Charts` / `Processes` / `Containers` `RXMailCategoryPickerView`,
//    Show in Menu Bar, and Close Monitor buttons
//  - Directly embeds AppKit `MacChartsViewController`, `MacProcessesViewController`,
//    and `MacContainersViewController`; hosts `MonitorDashboard` for Overview.
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

struct MonitorPage: View {
    let session: MonitorSession
    @Environment(\.isActivePage) private var isActive

    var body: some View {
        if isActive {
            MonitorPageBridge(session: session)
                .ignoresSafeArea(edges: [.bottom, .horizontal])
                .serverToolSwitcher(machine: session.machine.id, current: .monitor)
                .onAppear { session.holdDetail() }
                .onDisappear { session.releaseDetail() }
        }
    }
}

private struct MonitorPageBridge: NSViewControllerRepresentable {
    let session: MonitorSession

    func makeNSViewController(context _: Context) -> MonitorPageViewController {
        MonitorPageViewController(session: session)
    }

    func updateNSViewController(_ vc: MonitorPageViewController, context _: Context) {
        vc.updateSession(session)
    }
}

@MainActor
final class MonitorPageViewController: NSViewController {
    private enum Mode: Int { case overview, charts, processes, containers, agents }

    private var session: MonitorSession
    private let store = TamioStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var mode: Mode = .overview

    private let titleLabel = NSTextField(labelWithString: "")
    private let liveDot = NSView()
    private let liveText = NSTextField(labelWithString: "")
    private let liveBadge = NSView()
    private let modePicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let factsContainer = NSView()
    private let contentScroll = NSScrollView()
    private let contentContainer = MonitorFlippedView()
    private let nativeContainer = NSView()

    private var factsView: MonitorFactsNSView?
    private var dashboardView: MonitorDashboardNSView?
    private var placeholderView: MonitorPlaceholderNSView?
    private var chartsVC: MacChartsViewController?
    private var processesVC: MacProcessesViewController?
    private var containersVC: MacContainersViewController?
    private var agentsVC: MacAgentsViewController?

    init(session: MonitorSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func updateSession(_ next: MonitorSession) {
        guard next.id != session.id else { return }
        session = next
        bindSession()
        updateHeader()
        refreshFactsHost()
        renderContent()
    }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        setupUI()
        bindSession()
        updateHeader()
        refreshFactsHost()
        renderContent()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.layer?.backgroundColor = NSColor.clear.cgColor
    }

    private func setupUI() {
        titleLabel.font = RXNativeFont.pageTitle
        titleLabel.textColor = RXNativeColor.ink

        liveBadge.wantsLayer = true
        liveBadge.layer?.cornerRadius = 11
        liveDot.wantsLayer = true
        liveDot.layer?.cornerRadius = 3.5
        liveDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([liveDot.widthAnchor.constraint(equalToConstant: 7), liveDot.heightAnchor.constraint(equalToConstant: 7)])
        liveText.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let badgeStack = NSStackView(views: [liveDot, liveText])
        badgeStack.orientation = .horizontal
        badgeStack.alignment = .centerY
        badgeStack.spacing = 6
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        liveBadge.addSubview(badgeStack)
        NSLayoutConstraint.activate([
            badgeStack.leadingAnchor.constraint(equalTo: liveBadge.leadingAnchor, constant: 10),
            badgeStack.trailingAnchor.constraint(equalTo: liveBadge.trailingAnchor, constant: -10),
            badgeStack.topAnchor.constraint(equalTo: liveBadge.topAnchor, constant: 4),
            badgeStack.bottomAnchor.constraint(equalTo: liveBadge.bottomAnchor, constant: -4),
        ])

        modePicker.onSelect = { [weak self] id in
            guard let self else { return }
            self.mode = switch id {
            case "charts": .charts
            case "processes": .processes
            case "containers": .containers
            case "agents": .agents
            default: .overview
            }
            self.updateModePicker(animated: true)
            self.renderContent()
        }
        modePicker.setContentHuggingPriority(.required, for: .horizontal)
        modePicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateModePicker(animated: false)

        let menubarBtn = RXNativeButton(title: String(localized: "Show in Menu Bar"), style: .secondary, size: .small, target: self, action: #selector(onShowInMenuBar))
        let closeBtn = RXNativeButton(title: String(localized: "Close Monitor"), style: .destructive, size: .small, target: self, action: #selector(onCloseMonitor))

        let titleRow = NSStackView(views: [titleLabel, liveBadge, NSView(), modePicker, menubarBtn, closeBtn])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 10
        titleRow.translatesAutoresizingMaskIntoConstraints = false

        factsContainer.translatesAutoresizingMaskIntoConstraints = false

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentScroll.documentView = contentContainer
        contentScroll.hasVerticalScroller = true
        contentScroll.drawsBackground = false
        contentScroll.translatesAutoresizingMaskIntoConstraints = false

        nativeContainer.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(titleRow)
        view.addSubview(factsContainer)
        view.addSubview(contentScroll)
        view.addSubview(nativeContainer)

        NSLayoutConstraint.activate([
            titleRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            titleRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),
            titleRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),

            factsContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            factsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),
            factsContainer.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 12),

            contentScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentScroll.topAnchor.constraint(equalTo: factsContainer.bottomAnchor, constant: 14),
            contentScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentContainer.leadingAnchor.constraint(equalTo: contentScroll.contentView.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: contentScroll.contentView.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: contentScroll.contentView.topAnchor),
            contentContainer.widthAnchor.constraint(equalTo: contentScroll.widthAnchor),

            nativeContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            nativeContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),
            nativeContainer.topAnchor.constraint(equalTo: factsContainer.bottomAnchor, constant: 14),
            nativeContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -RX.Space.s6),
        ])
    }

    private func bindSession() {
        cancellables.removeAll()
        session.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateHeader()
                self?.renderContent()
            }
            .store(in: &cancellables)
        session.$metricsUnavailable
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateHeader()
                self?.renderContent()
            }
            .store(in: &cancellables)
        SFTPStatusCenter.shared.$connectedMachineIDs
            .map { [machineID = session.machine.id] in $0.contains(machineID) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateHeader()
            }
            .store(in: &cancellables)
        session.$lastUpdate
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateHeader()
                if self?.mode == .overview {
                    self?.renderContent()
                }
            }
            .store(in: &cancellables)
        store.$machineRedacted
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateHeader()
                self?.refreshFactsHost()
            }
            .store(in: &cancellables)
    }

    private func updateHeader() {
        let name = store.machineRedacted == .all ? String(localized: "Server") : session.machine.name
        titleLabel.stringValue = (session.machine.countryFlag.map { "\($0) " } ?? "") + name

        let isLive = session.phase == .connected && session.status.hasData
        let sftpConnected = SFTPStatusCenter.shared.isConnected(session.machine.id)
        let color: NSColor
        let label: String
        var tip: String?
        if isLive {
            color = RXNativeColor.success
            label = String(localized: "Live · \(session.refreshInterval)s")
        } else if sftpConnected {
            color = RXNativeColor.success
            label = String(localized: "SFTP connected")
        } else {
            switch session.phase {
            case .connected where session.metricsUnavailable:
                color = RXNativeColor.success
                label = String(localized: "Connected · No metrics")
                tip = String(localized: "SSH connected, but shell metrics are unavailable on this host.")
            case .connected, .connecting:
                color = RXNativeColor.warning
                label = String(localized: "Connecting…")
            case .failed:
                color = RXNativeColor.danger
                label = String(localized: "Offline")
            case .closed:
                color = RXNativeColor.danger
                label = String(localized: "Closed")
            }
        }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            liveDot.layer?.backgroundColor = color.cgColor
            liveBadge.layer?.backgroundColor = color.withAlphaComponent(0.13).cgColor
        }
        liveText.textColor = color
        liveText.stringValue = label
        liveBadge.toolTip = tip
    }

    private func refreshFactsHost() {
        factsContainer.subviews.forEach { $0.removeFromSuperview() }
        let fv = MonitorFactsNSView(session: session, redactAddress: store.machineRedacted != .none)
        fv.translatesAutoresizingMaskIntoConstraints = false
        factsContainer.addSubview(fv)
        NSLayoutConstraint.activate([
            fv.leadingAnchor.constraint(equalTo: factsContainer.leadingAnchor),
            fv.trailingAnchor.constraint(equalTo: factsContainer.trailingAnchor),
            fv.topAnchor.constraint(equalTo: factsContainer.topAnchor),
            fv.bottomAnchor.constraint(equalTo: factsContainer.bottomAnchor),
        ])
        factsView = fv
    }

    private func renderContent() {
        let ready = (session.phase == .connected && session.status.hasData)
        nativeContainer.subviews.forEach { $0.removeFromSuperview() }

        guard ready else {
            contentScroll.isHidden = false
            nativeContainer.isHidden = true
            let pv = placeholderView ?? MonitorPlaceholderNSView(session: session)
            if pv.session?.id != session.id {
                let fresh = MonitorPlaceholderNSView(session: session)
                placeholderView = fresh
                embedOverviewView(fresh)
            } else {
                placeholderView = pv
                embedOverviewView(pv)
            }
            return
        }

        switch mode {
        case .overview:
            contentScroll.isHidden = false
            nativeContainer.isHidden = true
            let dv = dashboardView ?? MonitorDashboardNSView(session: session)
            dashboardView = dv
            embedOverviewView(dv)
        case .charts:
            contentScroll.isHidden = true
            nativeContainer.isHidden = false
            let vc = chartsVC ?? MacChartsViewController(session: session)
            chartsVC = vc
            vc.updateSession(session)
            embedNative(vc)
        case .processes:
            contentScroll.isHidden = true
            nativeContainer.isHidden = false
            let vc = processesVC ?? MacProcessesViewController(session: session)
            processesVC = vc
            vc.updateSession(session)
            embedNative(vc)
        case .containers:
            contentScroll.isHidden = true
            nativeContainer.isHidden = false
            let vc = containersVC ?? MacContainersViewController(session: session)
            containersVC = vc
            vc.updateSession(session)
            embedNative(vc)
        case .agents:
            contentScroll.isHidden = true
            nativeContainer.isHidden = false
            let vc = agentsVC ?? MacAgentsViewController(session: session)
            agentsVC = vc
            vc.updateSession(session)
            embedNative(vc)
        }
    }

    private func embedOverviewView(_ subview: NSView) {
        if subview.superview === contentContainer { return }
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        subview.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(subview)
        NSLayoutConstraint.activate([
            subview.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: RX.Space.s6),
            subview.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -RX.Space.s6),
            subview.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            subview.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -RX.Space.s6),
        ])
    }

    private func embedNative(_ vc: NSViewController) {
        if vc.parent !== self {
            addChild(vc)
        }
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        nativeContainer.addSubview(vc.view)
        NSLayoutConstraint.activate([
            vc.view.leadingAnchor.constraint(equalTo: nativeContainer.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: nativeContainer.trailingAnchor),
            vc.view.topAnchor.constraint(equalTo: nativeContainer.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: nativeContainer.bottomAnchor),
        ])
    }

    private func updateModePicker(animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: "overview", title: String(localized: "Overview"), systemImage: "gauge.with.dots.needle.33percent", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "charts", title: String(localized: "Charts"), systemImage: "chart.xyaxis.line", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "processes", title: String(localized: "Processes"), systemImage: "list.bullet.rectangle", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "containers", title: String(localized: "Containers"), systemImage: "shippingbox.fill", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "agents", title: String(localized: "Agents"), systemImage: "sparkles", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
        ]
        let selected: String = switch mode {
        case .overview: "overview"
        case .charts: "charts"
        case .processes: "processes"
        case .containers: "containers"
        case .agents: "agents"
        }
        modePicker.configure(items: items, selectedID: selected, animated: animated)
    }

    @objc private func onShowInMenuBar() {
        AppRouter.shared.showInMenuBar(machine: session.machine.id)
    }

    @objc private func onCloseMonitor() {
        MonitorCenter.shared.end(session.id)
    }
}

private final class MonitorFlippedView: NSView {
    override var isFlipped: Bool { true }
}
