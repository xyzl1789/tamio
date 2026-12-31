//
//  ServerDetailView.swift
//  TamioMobile
//
//  Lightweight native iOS server inspector inspired by ServerCat + iOS 26
//  Liquid Glass toolbar icons:
//  - Top-right glass icon switcher: Overview | Processes | Containers
//  - Overview: OS line, CPU breakdown + 2-row dot-matrix history + Load rings,
//    Memory bar + dual ring, Network + TCP + physical/virtual interfaces,
//    per-mount Disk cards with vertical fill pill & I/O table.
//  - Processes: ultra-clean sortable Process | CPU% | Mem table.
//  - Containers: crisp Docker rows with CPU ring, MEM, R/W, ↑/↓ & actions.
//

import Combine
import MachineStatus
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import UIKit

struct ServerDetailView: View {
    let machineID: RDMachine.ID
    var embedded = false
    @Environment(\.serverActions) private var actions

    var body: some View {
        ServerDetailBridge(machineID: machineID, embedded: embedded, actions: actions)
            .ignoresSafeArea()
            .appleGroupedBackground()
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ServerDetailBridge: UIViewControllerRepresentable {
    let machineID: RDMachine.ID
    let embedded: Bool
    let actions: ServerActionHandlers

    func makeUIViewController(context _: Context) -> ServerDetailViewController {
        ServerDetailViewController(machineID: machineID, embedded: embedded, actions: actions)
    }

    func updateUIViewController(_ vc: ServerDetailViewController, context _: Context) {
        vc.update(machineID: machineID, actions: actions)
    }
}

@MainActor
final class ServerDetailViewController: UIViewController {
    enum SectionTab: Int, CaseIterable {
        case overview
        case charts
        case processes
        case containers
        case agents

        var systemImage: String {
            switch self {
            case .overview: "gauge.medium"
            case .charts: "chart.xyaxis.line"
            case .processes: "waveform.path.ecg"
            case .containers: "shippingbox"
            case .agents: "sparkles"
            }
        }

        var accessibilityTitle: String {
            switch self {
            case .overview: String(localized: "Overview")
            case .charts: String(localized: "Charts")
            case .processes: String(localized: "Processes")
            case .containers: String(localized: "Containers")
            case .agents: String(localized: "Agents")
            }
        }
    }

    private var machineID: RDMachine.ID
    private let embedded: Bool
    private var actions: ServerActionHandlers
    private let store = TamioStore.shared
    private let live = LiveStatusCenter.shared
    private var cancellables = Set<AnyCancellable>()

    private var selectedTab: SectionTab = .overview
    private var activeChild: UIViewController?
    private var activeSessionID: MonitorSession.ID?
    private var activeTab: SectionTab?
    private var heldSession: MonitorSession?
    private var isVisibleOnScreen = false

    private let contentHost = UIView()
    private var emptyView: UIContentUnavailableView?
    private let tabControl = UISegmentedControl(items: SectionTab.allCases.map(\.accessibilityTitle))
    private weak var actionsItem: UIBarButtonItem?
    private weak var switcherBarItem: UIBarButtonItem?

    private var machine: RDMachine { store.machineGroup[machineID] }

    init(machineID: RDMachine.ID, embedded: Bool = false, actions: ServerActionHandlers = .ios) {
        self.machineID = machineID
        self.embedded = embedded
        self.actions = actions
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(machineID nextID: RDMachine.ID, actions nextActions: ServerActionHandlers) {
        actions = nextActions
        guard nextID != machineID else {
            refreshToolbar()
            return
        }
        machineID = nextID
        activeSessionID = nil
        refreshTitle()
        refreshToolbar()
        syncSession()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = RXNativeColor.window
        navigationItem.largeTitleDisplayMode = .never

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentHost)
        NSLayoutConstraint.activate([
            contentHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentHost.topAnchor.constraint(equalTo: view.topAnchor),
            contentHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        setupToolbar()
        refreshTitle()
        bindStores()
        syncSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisibleOnScreen = true
        mirrorNavItem()
        syncHeldSession(live.session(for: machineID))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisibleOnScreen = false
        syncHeldSession(nil)
    }

    private func setupToolbar() {
        // Use native UISegmentedControl so iOS 26 provides the real interactive
        // Liquid Glass sliding selection lens directly beneath the navigation bar.
        let barWrap = UIView()
        barWrap.translatesAutoresizingMaskIntoConstraints = false
        barWrap.backgroundColor = .clear

        tabControl.selectedSegmentIndex = selectedTab.rawValue
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        tabControl.addAction(UIAction { [weak self] _ in
            guard let self,
                  let next = SectionTab(rawValue: self.tabControl.selectedSegmentIndex)
            else { return }
            self.selectTab(next)
        }, for: .valueChanged)
        barWrap.addSubview(tabControl)

        view.addSubview(barWrap)
        // Re-pin contentHost below the dedicated section strip.
        if let topConstraint = view.constraints.first(where: {
            ($0.firstItem as? UIView) === contentHost && $0.firstAttribute == .top
        }) {
            topConstraint.isActive = false
        }
        NSLayoutConstraint.activate([
            barWrap.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            barWrap.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            barWrap.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),

            tabControl.leadingAnchor.constraint(equalTo: barWrap.leadingAnchor, constant: 16),
            tabControl.trailingAnchor.constraint(equalTo: barWrap.trailingAnchor, constant: -16),
            tabControl.topAnchor.constraint(equalTo: barWrap.topAnchor, constant: 4),
            tabControl.bottomAnchor.constraint(equalTo: barWrap.bottomAnchor, constant: -8),

            contentHost.topAnchor.constraint(equalTo: barWrap.bottomAnchor),
        ])

        let actionsImage = UIImage(
            systemName: "ellipsis.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        )
        let actionsBtn = UIBarButtonItem(
            image: actionsImage,
            menu: makeServerActionsMenu()
        )
        actionsBtn.accessibilityLabel = String(localized: "Server Actions")
        switcherBarItem = nil
        actionsItem = actionsBtn
        navigationItem.rightBarButtonItems = [actionsBtn]
        mirrorNavItem()
    }

    private func mirrorNavItem() {
        guard let parent, !(parent is UINavigationController) else { return }
        parent.navigationItem.title = navigationItem.title
        parent.navigationItem.largeTitleDisplayMode = .never
        parent.navigationItem.rightBarButtonItems = navigationItem.rightBarButtonItems
    }

    private func bindStores() {
        store.$machineGroup
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTitle()
                self?.refreshToolbar()
            }
            .store(in: &cancellables)
        store.$machineRedacted
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshTitle() }
            .store(in: &cancellables)
        live.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncSession() }
            .store(in: &cancellables)
    }

    private func refreshTitle() {
        title = store.machineRedacted == .all ? String(localized: "Server") : machine.name
        navigationItem.title = title
        mirrorNavItem()
    }

    private func refreshToolbar() {
        actionsItem?.menu = makeServerActionsMenu()
        mirrorNavItem()
    }

    private func makeServerActionsMenu() -> UIMenu {
        let id = machineID
        let act = actions
        let tools = UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Open Terminal"), image: UIImage(systemName: "terminal")) { _ in act.openTerminal(id) },
            UIAction(title: String(localized: "Open Files"), image: UIImage(systemName: "folder")) { _ in act.openFiles(id) },
            UIAction(title: String(localized: "Open Monitor"), image: UIImage(systemName: "waveform.path.ecg")) { _ in act.openMonitor(id) },
            UIAction(title: String(localized: "New Terminal"), image: UIImage(systemName: "plus.rectangle")) { _ in
                TerminalManager.shared.begin(for: id, force: true)
            },
        ])
        let edit = UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Edit…"), image: UIImage(systemName: "pencil")) { _ in act.edit(id) },
            UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { _ in ServerActions.duplicate(id) },
            UIAction(title: String(localized: "Copy Address"), image: UIImage(systemName: "doc.on.doc")) { _ in ServerActions.copyAddress(id) },
            UIAction(title: String(localized: "Copy SSH Command"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in ServerActions.copyCommand(id) },
            UIAction(title: String(localized: "Forget Host Key…"), image: UIImage(systemName: "key.slash")) { _ in ServerActions.forgetHostKey(id) },
        ])
        let danger = UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Delete…"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in ServerActions.delete([id]) },
        ])
        return UIMenu(children: [tools, edit, danger])
    }

    private func selectTab(_ next: SectionTab) {
        guard next != selectedTab else { return }
        selectedTab = next
        if tabControl.selectedSegmentIndex != next.rawValue {
            tabControl.selectedSegmentIndex = next.rawValue
        }
        syncSession()
    }

    private func syncHeldSession(_ next: MonitorSession?) {
        if heldSession?.id == next?.id { return }
        heldSession?.releaseDetail()
        heldSession = next
        heldSession?.holdDetail()
    }

    private func syncSession() {
        guard let session = live.session(for: machineID) else {
            syncHeldSession(nil)
            removeActiveChild()
            showEmptyState()
            return
        }
        if isVisibleOnScreen { syncHeldSession(session) }
        hideEmptyState()

        if activeSessionID == session.id, activeTab == selectedTab, let existing = activeChild {
            switch existing {
            case let vc as DetailOverviewViewController: vc.update(session: session, machineID: machineID)
            case let vc as MobileChartsViewController: vc.update(session: session, machineID: machineID)
            case let vc as MobileProcessesViewController: vc.update(session: session, machineID: machineID, actions: actions)
            case let vc as MobileContainersViewController: vc.update(session: session, machineID: machineID, actions: actions)
            case let vc as MobileAgentsViewController: vc.update(session: session, machineID: machineID)
            default: break
            }
            return
        }

        removeActiveChild()
        let child: UIViewController
        switch selectedTab {
        case .overview:
            child = DetailOverviewViewController(session: session, machineID: machineID)
        case .charts:
            child = MobileChartsViewController(session: session, machineID: machineID)
        case .processes:
            child = MobileProcessesViewController(session: session, machineID: machineID, actions: actions)
        case .containers:
            child = MobileContainersViewController(session: session, machineID: machineID, actions: actions)
        case .agents:
            child = MobileAgentsViewController(session: session, machineID: machineID)
        }
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            child.view.topAnchor.constraint(equalTo: contentHost.topAnchor),
            child.view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        child.didMove(toParent: self)
        activeChild = child
        activeSessionID = session.id
        activeTab = selectedTab
    }

    private func removeActiveChild() {
        guard let activeChild else { return }
        activeChild.willMove(toParent: nil)
        activeChild.view.removeFromSuperview()
        activeChild.removeFromParent()
        self.activeChild = nil
        activeSessionID = nil
        activeTab = nil
    }

    private func showEmptyState() {
        guard emptyView == nil else { return }
        var cfg = UIContentUnavailableConfiguration.empty()
        cfg.image = UIImage(systemName: "waveform.path.ecg")
        cfg.text = String(localized: "No Live Status")
        cfg.secondaryText = String(localized: "Enable Live Server Status in Settings and assign credentials to inspect real-time metrics.")
        var btn = UIButton.Configuration.rxProminentGlass()
        btn.title = String(localized: "Open Terminal")
        btn.cornerStyle = .capsule
        cfg.button = btn
        cfg.buttonProperties.primaryAction = UIAction { [weak self] _ in
            guard let self else { return }
            self.actions.openTerminal(self.machineID)
        }
        let view = UIContentUnavailableView(configuration: cfg)
        view.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentHost.topAnchor),
            view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        emptyView = view
    }

    private func hideEmptyState() {
        emptyView?.removeFromSuperview()
        emptyView = nil
    }
}

// MARK: - Overview Tab (Pure UIKit + CoreGraphics)

@MainActor
private final class DetailOverviewViewController: UIViewController {
    private var session: MonitorSession
    private var machineID: RDMachine.ID
    private let store = TamioStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var virtualExpanded = false
    private var previousMetricValues: [String: String] = [:]

    private func animateMetric(_ label: UILabel, key: String, value: String) {
        let scoped = "\(machineID.uuidString):\(key)"
        let prev = previousMetricValues[scoped]
        previousMetricValues[scoped] = value
        label.rxAnimateNumericChange(from: prev, to: value)
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    init(session: MonitorSession, machineID: RDMachine.ID) {
        self.session = session
        self.machineID = machineID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.applySoftTopEdgeEffect()
        view.backgroundColor = RXNativeColor.window

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 12

        scrollView.addSubview(stack)
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -14),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -28),
        ])
        bind()
        render()
    }

    func update(session: MonitorSession, machineID: RDMachine.ID) {
        guard self.session.id != session.id || self.machineID != machineID else { return }
        self.session = session
        self.machineID = machineID
        bind()
        render()
    }

    private func bind() {
        cancellables.removeAll()
        session.$lastUpdate
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.render()
            }
            .store(in: &cancellables)
        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.render() }
            }
            .store(in: &cancellables)
    }

    private func render() {
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let machine = store.machineGroup[machineID]
        let status = session.status

        if !status.system.releaseName.isEmpty {
            let osRow = UIStackView()
            osRow.axis = .horizontal
            osRow.alignment = .center
            osRow.spacing = 8
            if let img = OSLogo.platformImage(for: status.system.releaseName) {
                let tint = OSLogo.platformTintColor(for: status.system.releaseName)
                let badge = UIView()
                badge.backgroundColor = tint.withAlphaComponent(0.14)
                badge.layer.cornerRadius = 6
                badge.layer.cornerCurve = .continuous
                badge.layer.borderWidth = 0.5
                badge.layer.borderColor = tint.withAlphaComponent(0.24).cgColor
                badge.translatesAutoresizingMaskIntoConstraints = false
                let iv = UIImageView(image: img)
                iv.tintColor = tint
                iv.contentMode = .scaleAspectFit
                iv.translatesAutoresizingMaskIntoConstraints = false
                badge.addSubview(iv)
                NSLayoutConstraint.activate([
                    badge.widthAnchor.constraint(equalToConstant: 24),
                    badge.heightAnchor.constraint(equalToConstant: 24),
                    iv.widthAnchor.constraint(equalToConstant: 14),
                    iv.heightAnchor.constraint(equalToConstant: 14),
                    iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                    iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
                ])
                osRow.addArrangedSubview(badge)
            }
            let osLbl = UILabel()
            osLbl.text = status.system.releaseName
            osLbl.font = UIFont.preferredFont(forTextStyle: .footnote)
            osLbl.textColor = RXNativeColor.inkSecondary
            osLbl.numberOfLines = 0
            osRow.addArrangedSubview(osLbl)
            stack.addArrangedSubview(osRow)
        }

        if let notesCard = makeNotesAndRenewalCard(machine: machine) {
            stack.addArrangedSubview(notesCard)
        }

        if status.hasData {
            stack.addArrangedSubview(makeCPUCard(status))
            stack.addArrangedSubview(makeMemoryCard(status))
            stack.addArrangedSubview(makeNetworkCard(status))
            for disk in status.fileSystem.elements {
                stack.addArrangedSubview(makeDiskCard(disk, io: ioDevice(for: disk, in: status)))
            }
        } else {
            let spin = UIActivityIndicatorView(style: .medium)
            spin.startAnimating()
            let lbl = UILabel()
            lbl.text = String(localized: "Loading metrics…")
            lbl.font = UIFont.preferredFont(forTextStyle: .subheadline)
            lbl.textColor = RXNativeColor.inkSecondary
            let row = UIStackView(arrangedSubviews: [spin, lbl])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 10
            let holder = UIView()
            row.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(row)
            NSLayoutConstraint.activate([
                holder.heightAnchor.constraint(equalToConstant: 120),
                row.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                row.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            ])
            stack.addArrangedSubview(holder)
        }
    }

    private func makeCard(_ views: [UIView]) -> UIView {
        let box = UIView()
        box.backgroundColor = RXNativeColor.surface
        box.layer.cornerRadius = 16
        box.layer.cornerCurve = .continuous
        let inner = UIStackView(arrangedSubviews: views)
        inner.axis = .vertical
        inner.spacing = 12
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 14),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14),
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
        ])
        return box
    }

    private func makeDivider() -> UIView {
        let d = UIView()
        d.backgroundColor = RXNativeColor.hairline
        d.translatesAutoresizingMaskIntoConstraints = false
        d.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)).isActive = true
        return d
    }

    private func makeStatCell(title: String, value: String, unit: String = "", dot: UIColor? = nil, metricKey: String? = nil) -> UIView {
        let top = UIStackView()
        top.axis = .horizontal
        top.alignment = .center
        top.spacing = 4
        if let dot {
            let pill = UIView()
            pill.backgroundColor = dot
            pill.layer.cornerRadius = 1.75
            pill.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([pill.widthAnchor.constraint(equalToConstant: 3.5), pill.heightAnchor.constraint(equalToConstant: 10)])
            top.addArrangedSubview(pill)
        }
        let titleLbl = UILabel()
        titleLbl.text = title
        titleLbl.font = RXNativeFont.caption
        titleLbl.textColor = RXNativeColor.inkSecondary
        titleLbl.setContentHuggingPriority(.required, for: .horizontal)
        top.addArrangedSubview(titleLbl)

        let valLbl = UILabel()
        valLbl.text = value
        valLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        valLbl.textColor = RXNativeColor.ink
        valLbl.setContentHuggingPriority(.required, for: .horizontal)
        if let metricKey { animateMetric(valLbl, key: metricKey, value: value) }

        let bottom = UIStackView(arrangedSubviews: [valLbl])
        bottom.axis = .horizontal
        bottom.alignment = .firstBaseline
        bottom.spacing = 2
        if !unit.isEmpty {
            let unitLbl = UILabel()
            unitLbl.text = unit
            unitLbl.font = UIFont.systemFont(ofSize: 10.5)
            unitLbl.textColor = RXNativeColor.inkSecondary
            unitLbl.setContentHuggingPriority(.required, for: .horizontal)
            bottom.addArrangedSubview(unitLbl)
        }

        let cell = UIStackView(arrangedSubviews: [top, bottom])
        cell.axis = .vertical
        cell.alignment = .leading
        cell.spacing = 4
        cell.setContentHuggingPriority(.required, for: .horizontal)
        return cell
    }

    private func makeNotesAndRenewalCard(machine: RDMachine) -> UIView? {
        let showNotes = store.showServerNotes && !machine.trimmedComment.isEmpty
        let showRenewal = store.showRenewalReminder && machine.renewalEnabled && machine.renewalDate != nil
        guard showNotes || showRenewal else { return nil }
        var sections: [UIView] = []

        if showRenewal, let date = machine.renewalDate, let badge = machine.renewalBadgeText(), let urgency = machine.renewalUrgency() {
            let tint: UIColor = switch urgency {
            case .expired: .systemRed
            case .urgent, .soon: .systemOrange
            case .normal: RXNativeColor.inkSecondary
            }
            let icon = UIImageView(image: UIImage(systemName: "calendar.badge.clock"))
            icon.tintColor = tint
            icon.contentMode = .scaleAspectFit
            icon.setContentHuggingPriority(.required, for: .horizontal)
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20)])
            let topText = machine.formattedRenewalPrice.isEmpty ? badge : "\(badge) · \(machine.formattedRenewalPrice)"
            let topLbl = UILabel(); topLbl.text = topText; topLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold); topLbl.textColor = tint
            let subLbl = UILabel(); subLbl.text = "\(date.formatted(date: .abbreviated, time: .omitted)) · \(machine.renewalCycle.localizedTitle)"; subLbl.font = RXNativeFont.caption; subLbl.textColor = RXNativeColor.inkSecondary
            let texts = UIStackView(arrangedSubviews: [topLbl, subLbl]); texts.axis = .vertical; texts.spacing = 2
            let row = UIStackView(arrangedSubviews: [icon, texts])
            row.axis = .horizontal; row.alignment = .center; row.spacing = 10
            if machine.renewalCycle != .custom {
                var cfg = UIButton.Configuration.rxGlass()
                cfg.title = String(localized: "Renewed")
                cfg.buttonSize = .small
                cfg.cornerStyle = .capsule
                let btn = UIButton(configuration: cfg)
                btn.addTarget(self, action: #selector(markRenewed), for: .touchUpInside)
                row.addArrangedSubview(btn)
            }
            sections.append(row)
        }
        if showNotes, showRenewal { sections.append(makeDivider()) }
        if showNotes {
            let head = UILabel(); head.text = String(localized: "Notes"); head.font = RXNativeFont.caption; head.textColor = RXNativeColor.inkSecondary
            let body = UILabel(); body.text = machine.trimmedComment; body.font = UIFont.preferredFont(forTextStyle: .subheadline); body.textColor = RXNativeColor.ink; body.numberOfLines = 0
            let notes = UIStackView(arrangedSubviews: [head, body]); notes.axis = .vertical; notes.spacing = 4
            sections.append(notes)
        }
        return makeCard(sections)
    }

    private func makeCPUCard(_ status: ServerStatus) -> UIView {
        let s = status.processor.summary
        let idle = max(0, 100 - Double(s.sumUsed))

        let pctLbl = UILabel()
        let cpuText = "\(Int(Double(s.sumUsed).rounded()))"
        pctLbl.text = cpuText
        pctLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 32, weight: .regular)
        pctLbl.textColor = RXNativeColor.ink
        pctLbl.setContentHuggingPriority(.required, for: .horizontal)
        animateMetric(pctLbl, key: "cpu.total", value: cpuText)
        let symLbl = UILabel()
        symLbl.text = "%"
        symLbl.font = RXNativeFont.caption
        symLbl.textColor = RXNativeColor.inkSecondary
        symLbl.setContentHuggingPriority(.required, for: .horizontal)
        let big = UIStackView(arrangedSubviews: [pctLbl, symLbl])
        big.axis = .horizontal; big.alignment = .firstBaseline; big.spacing = 2
        big.setContentHuggingPriority(.required, for: .horizontal)

        let topSpacer = UIView()
        topSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let topRow = UIStackView(arrangedSubviews: [
            big,
            topSpacer,
            makeStatCell(title: String(localized: "Sys"), value: "\(Int(Double(s.sumSystem).rounded()))", unit: "%", dot: .systemRed, metricKey: "cpu.sys"),
            makeStatCell(title: String(localized: "User"), value: "\(Int(Double(s.sumUser).rounded()))", unit: "%", dot: .systemGreen, metricKey: "cpu.user"),
            makeStatCell(title: String(localized: "Nice"), value: "\(Int(Double(s.sumNice).rounded()))", unit: "%", dot: .systemPurple, metricKey: "cpu.nice"),
            makeStatCell(title: String(localized: "I/O Wait"), value: "\(Int(Double(s.sumIOWait).rounded()))", unit: "%", dot: .systemYellow, metricKey: "cpu.io"),
        ])
        topRow.axis = .horizontal; topRow.alignment = .top; topRow.spacing = 10

        let dots = DotMatrixHistoryUIView(values: session.history.cpu)
        dots.translatesAutoresizingMaskIntoConstraints = false
        dots.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let loadLbl = UILabel(); loadLbl.text = String(localized: "Load"); loadLbl.font = RXNativeFont.caption; loadLbl.textColor = RXNativeColor.inkSecondary; loadLbl.textAlignment = .right
        let loadSub = UILabel(); loadSub.text = "1,5,15m"; loadSub.font = UIFont.systemFont(ofSize: 10); loadSub.textColor = RXNativeColor.inkTertiary; loadSub.textAlignment = .right
        let loadText = UIStackView(arrangedSubviews: [loadLbl, loadSub]); loadText.axis = .vertical; loadText.spacing = 1

        let rings = CleanLoadRingsUIView(load1: Double(status.system.load1), load5: Double(status.system.load5), load15: Double(status.system.load15), cores: status.cores)
        let loadGroup = UIStackView(arrangedSubviews: [loadText, rings]); loadGroup.axis = .horizontal; loadGroup.alignment = .center; loadGroup.spacing = 8
        loadGroup.setContentHuggingPriority(.required, for: .horizontal)

        let botSpacer = UIView()
        botSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let botRow = UIStackView(arrangedSubviews: [
            makeStatCell(title: String(localized: "Cores"), value: "\(status.cores)", metricKey: "cpu.cores"),
            makeStatCell(title: String(localized: "Idle"), value: "\(Int(idle.rounded()))", unit: "%", metricKey: "cpu.idle"),
            makeStatCell(title: String(localized: "Uptime"), value: RXFormat.duration(status.system.uptimeSec)),
            botSpacer,
            loadGroup,
        ])
        botRow.axis = .horizontal; botRow.alignment = .center; botRow.spacing = 14

        return makeCard([topRow, dots, botRow])
    }

    private func makeMemoryCard(_ status: ServerStatus) -> UIView {
        let mem = status.memory
        let free = RXFormat.bytes(mem.memFree * 1000)
        let used = RXFormat.bytes(status.memoryUsedKB * 1000)
        let cache = RXFormat.bytes(status.memoryCacheKB * 1000)
        let cacheFrac = mem.memTotal > 0 ? status.memoryCacheKB / mem.memTotal : 0
        let ring = CleanRingGaugeUIView(fraction: status.memoryUsedPercent / 100, secondaryFraction: cacheFrac, centerText: "\(Int(status.memoryUsedPercent.rounded()))%")
        let row = UIStackView(arrangedSubviews: [
            makeStatCell(title: String(localized: "Free"), value: free.value, unit: free.unit, metricKey: "mem.free"),
            makeStatCell(title: String(localized: "Used"), value: used.value, unit: used.unit, dot: .systemGreen, metricKey: "mem.used"),
            makeStatCell(title: String(localized: "Cache"), value: cache.value, unit: cache.unit, dot: RXNativeColor.inkTertiary, metricKey: "mem.cache"),
            ring,
        ])
        row.axis = .horizontal; row.alignment = .center; row.spacing = 8; row.distribution = .equalCentering
        return makeCard([row])
    }

    private func makeNetworkCard(_ status: ServerStatus) -> UIView {
        let physical = status.network.elements.filter { !NetworkFilter.isVirtual($0.device) }
        let virtual = status.network.elements.filter { NetworkFilter.isVirtual($0.device) }
        var views: [UIView] = physical.count > 1 ? [makeTrafficRow(physical, prefix: "all")] : []

        if status.tcp.outSegments > 0 {
            if !views.isEmpty { views.append(makeDivider()) }
            let tcp = UIStackView(arrangedSubviews: [
                makeStatCell(title: String(localized: "Retrans"), value: String(format: "%.0f", status.tcp.retransmitPercent), unit: "%"),
                makeStatCell(title: String(localized: "Active"), value: compactCount(status.tcp.activeOpens)),
                makeStatCell(title: String(localized: "Passive"), value: compactCount(status.tcp.passiveOpens)),
                makeStatCell(title: String(localized: "Fails"), value: compactCount(status.tcp.attemptFails)),
            ])
            tcp.axis = .horizontal; tcp.distribution = .fillEqually; tcp.spacing = 8
            views.append(tcp)
        }

        for iface in physical {
            if !views.isEmpty { views.append(makeDivider()) }
            let icon = UIImageView(image: UIImage(systemName: iface.device.hasPrefix("w") ? "wifi" : "network"))
            icon.tintColor = .systemGreen
            icon.contentMode = .scaleAspectFit
            icon.preferredSymbolConfiguration = .init(pointSize: 13, weight: .semibold)
            icon.setContentHuggingPriority(.required, for: .horizontal)
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16)])
            let name = UILabel(); name.text = iface.device; name.font = RXNativeFont.bodyStrong; name.textColor = RXNativeColor.ink
            name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            let head = UIStackView(arrangedSubviews: [icon, name])
            head.axis = .horizontal; head.alignment = .center; head.spacing = 6
            if let ip = status.addresses[iface.device] {
                let ipLbl = UILabel(); ipLbl.text = ip; ipLbl.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular); ipLbl.textColor = RXNativeColor.inkSecondary; ipLbl.textAlignment = .right
                head.addArrangedSubview(ipLbl)
            } else {
                head.addArrangedSubview(UIView())
            }
            let block = UIStackView(arrangedSubviews: [head, makeTrafficRow([iface], prefix: iface.device)])
            block.axis = .vertical; block.spacing = 8
            views.append(block)
        }

        if !virtual.isEmpty {
            views.append(makeDivider())
            let toggleBtn = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.title = "\(String(localized: "Virtual Interfaces")) (\(virtual.count))"
            cfg.image = UIImage(systemName: virtualExpanded ? "chevron.down" : "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            cfg.imagePlacement = .trailing
            cfg.imagePadding = 6
            cfg.baseForegroundColor = RXNativeColor.inkSecondary
            cfg.contentInsets = .zero
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
                return out
            }
            toggleBtn.configuration = cfg
            toggleBtn.contentHorizontalAlignment = .leading
            toggleBtn.addTarget(self, action: #selector(toggleVirtual), for: .touchUpInside)
            views.append(toggleBtn)
            if virtualExpanded {
                for iface in virtual {
                    let left = UILabel(); left.text = iface.device; left.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular); left.textColor = RXNativeColor.ink
                    let right = UILabel(); right.text = "↑ \(RXFormat.rateString(Double(iface.txBytesPerSec)))  ↓ \(RXFormat.rateString(Double(iface.rxBytesPerSec)))"; right.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular); right.textColor = RXNativeColor.inkSecondary
                    let r = UIStackView(arrangedSubviews: [left, right]); r.axis = .horizontal
                    views.append(r)
                }
            }
        }
        return makeCard(views)
    }

    private func makeTrafficRow(_ elements: [ServerStatus.NetworkInfo.NetworkInfoElement], prefix: String) -> UIView {
        let up = Double(elements.map(\.txBytesPerSec).reduce(0, +))
        let down = Double(elements.map(\.rxBytesPerSec).reduce(0, +))
        let upTotal = Double(elements.map(\.txBytesTotal).reduce(0, +))
        let downTotal = Double(elements.map(\.rxBytesTotal).reduce(0, +))
        let upRate = RXFormat.rate(up)
        let downRate = RXFormat.rate(down)
        let upBytes = RXFormat.bytes(upTotal)
        let downBytes = RXFormat.bytes(downTotal)

        let upTotText = "↑ \(upBytes.value) \(upBytes.unit)"
        let dnTotText = "↓ \(downBytes.value) \(downBytes.unit)"
        let upTotalLbl = UILabel(); upTotalLbl.text = upTotText; upTotalLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold); upTotalLbl.textColor = .systemOrange; upTotalLbl.textAlignment = .right
        let dnTotalLbl = UILabel(); dnTotalLbl.text = dnTotText; dnTotalLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold); dnTotalLbl.textColor = .systemGreen; dnTotalLbl.textAlignment = .right
        animateMetric(upTotalLbl, key: "net.\(prefix).upTot", value: upTotText)
        animateMetric(dnTotalLbl, key: "net.\(prefix).dnTot", value: dnTotText)
        let totals = UIStackView(arrangedSubviews: [upTotalLbl, dnTotalLbl]); totals.axis = .vertical; totals.alignment = .trailing; totals.spacing = 4

        let ring = NetworkShareRingUIView(up: upTotal, down: downTotal)
        let trafficSpacer = UIView()
        trafficSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        totals.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [
            makeStatCell(title: "↑/s", value: upRate.value, unit: upRate.unit, metricKey: "net.\(prefix).upRate"),
            makeStatCell(title: "↓/s", value: downRate.value, unit: downRate.unit, metricKey: "net.\(prefix).dnRate"),
            trafficSpacer,
            totals,
            ring,
        ])
        row.axis = .horizontal; row.alignment = .center; row.spacing = 12
        return row
    }

    private func makeDiskCard(_ disk: ServerStatus.FileSystemInfo.FileSystemInfoElement, io: ServerStatus.DiskIOInfo.Device?) -> UIView {
        let mount = UILabel(); mount.text = disk.mountPoint; mount.font = RXNativeFont.sectionTitle; mount.textColor = RXNativeColor.ink; mount.numberOfLines = 0
        let free = UILabel(); free.text = "\(disk.free) \(String(localized: "free"))"; free.font = RXNativeFont.caption; free.textColor = RXNativeColor.inkSecondary
        let left = UIStackView(arrangedSubviews: [mount, free]); left.axis = .vertical; left.spacing = 2

        let pctText = "\(Int(disk.percent))%"
        let capText = "\(disk.used)/\(disk.size)"
        let pct = UILabel(); pct.text = pctText; pct.font = RXNativeFont.caption; pct.textColor = RXNativeColor.inkSecondary; pct.textAlignment = .right
        let cap = UILabel(); cap.text = capText; cap.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold); cap.textColor = RXNativeColor.ink; cap.textAlignment = .right
        animateMetric(pct, key: "disk.\(disk.mountPoint).pct", value: pctText)
        animateMetric(cap, key: "disk.\(disk.mountPoint).cap", value: capText)
        let right = UIStackView(arrangedSubviews: [pct, cap]); right.axis = .vertical; right.alignment = .trailing; right.spacing = 2

        let pill = VerticalFillPillUIView(fraction: Double(disk.percent) / 100)
        let top = UIStackView(arrangedSubviews: [left, right, pill])
        top.axis = .horizontal; top.alignment = .center; top.spacing = 10

        var sections: [UIView] = [top]
        if let io {
            sections.append(makeDivider())
            sections.append(makeIORow("", String(localized: "Speed"), String(localized: "Bytes"), "IOPS", String(localized: "Wait"), muted: true))
            sections.append(makeIORow(String(localized: "Read"), RXFormat.rateString(Double(io.readBytesPerSec)), RXFormat.bytesString(Double(io.readBytesTotal)), "\(io.readOpsPerSec)", String(format: "%.0f", io.readWaitMs), muted: false))
            sections.append(makeIORow(String(localized: "Write"), RXFormat.rateString(Double(io.writeBytesPerSec)), RXFormat.bytesString(Double(io.writeBytesTotal)), "\(io.writeOpsPerSec)", String(format: "%.0f", io.writeWaitMs), muted: false))
        }
        return makeCard(sections)
    }

    private func makeIORow(_ label: String, _ speed: String, _ bytes: String, _ iops: String, _ wait: String, muted: Bool) -> UIView {
        func col(_ text: String, align: NSTextAlignment, bold: Bool) -> UILabel {
            let l = UILabel(); l.text = text; l.textAlignment = align
            l.font = muted ? UIFont.systemFont(ofSize: 11) : UIFont.monospacedDigitSystemFont(ofSize: 11, weight: bold ? .semibold : .regular)
            l.textColor = muted ? RXNativeColor.inkSecondary : RXNativeColor.ink
            return l
        }
        let row = UIStackView(arrangedSubviews: [col(label, align: .left, bold: false), col(speed, align: .right, bold: true), col(bytes, align: .right, bold: true), col(iops, align: .right, bold: true), col(wait, align: .right, bold: false)])
        row.axis = .horizontal; row.distribution = .fillEqually; row.spacing = 6
        return row
    }

    private func ioDevice(for disk: ServerStatus.FileSystemInfo.FileSystemInfoElement, in status: ServerStatus) -> ServerStatus.DiskIOInfo.Device? {
        let devices = status.diskIO.devices
        if devices.count == 1, disk.mountPoint == "/" { return devices.first }
        return nil
    }

    private func compactCount(_ value: Int) -> String {
        let number = Double(value)
        if number >= 1_000_000 { return String(format: "%.1fM", number / 1_000_000) }
        if number >= 1000 { return String(format: "%.1fK", number / 1000) }
        return "\(value)"
    }

    @objc private func markRenewed() {
        var updated = store.machineGroup[machineID]
        updated.advanceRenewalCycle()
        store.machineGroup.insert(updated)
    }

    @objc private func toggleVirtual() {
        virtualExpanded.toggle()
        render()
    }
}

private final class DotMatrixHistoryUIView: UIView {
    private let values: [Double]

    init(values: [Double]) {
        self.values = values
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let count = max(12, Int(rect.width / 8))
        let shown = Array(values.suffix(count))
        let emptyColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
        let highColor = UIColor.systemRed.resolvedColor(with: traitCollection).cgColor
        let okColor = UIColor.systemGreen.resolvedColor(with: traitCollection).cgColor
        for index in 0 ..< count {
            let offset = index - (count - shown.count)
            let value = offset >= 0 ? shown[offset] : 0
            let active = offset >= 0 && value > 1
            let high = offset >= 0 && value >= 50
            let x = CGFloat(index) * 8
            ctx.setFillColor(high ? highColor : ((active && value >= 25) ? okColor : emptyColor))
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: 0, width: 4, height: 8), cornerRadius: 2).cgPath)
            ctx.fillPath()
            ctx.setFillColor(active ? (value >= 80 ? highColor : okColor) : emptyColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: 11, width: 4, height: 8), cornerRadius: 2).cgPath)
            ctx.fillPath()
        }
    }
}

private final class CleanLoadRingsUIView: UIView {
    private let loads: [Double]
    private let cores: Double

    init(load1: Double, load5: Double, load15: Double, cores: Int) {
        loads = [load1, load5, load15]
        self.cores = max(1, Double(cores))
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 42), heightAnchor.constraint(equalToConstant: 42)])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radii: [CGFloat] = [18, 13, 8]
        let track = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
        for (idx, load) in loads.enumerated() {
            let r = radii[idx]
            let frac = min(1, max(0, load / cores))
            ctx.setLineWidth(3.5)
            ctx.setStrokeColor(track)
            ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
            if frac > 0 {
                let tint: UIColor = frac >= 0.9 ? .systemRed : (frac >= 0.7 ? .systemOrange : .systemGreen)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(tint.resolvedColor(with: traitCollection).cgColor)
                ctx.addArc(center: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + CGFloat(frac) * .pi * 2, clockwise: false)
                ctx.strokePath()
            }
        }
    }
}

private final class CleanRingGaugeUIView: UIView {
    private let fraction: Double
    private let secondaryFraction: Double
    private let label = UILabel()

    init(fraction: Double, secondaryFraction: Double, centerText: String) {
        self.fraction = min(1, max(0, fraction))
        self.secondaryFraction = min(1, max(0, secondaryFraction))
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 42), heightAnchor.constraint(equalToConstant: 42)])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
        label.text = centerText
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        label.textColor = RXNativeColor.ink
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: centerXAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2 - 3
        ctx.setLineWidth(5)
        ctx.setStrokeColor(UIColor.label.withAlphaComponent(0.09).resolvedColor(with: traitCollection).cgColor)
        ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.setLineCap(.round)
        if secondaryFraction > 0 {
            ctx.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.45).resolvedColor(with: traitCollection).cgColor)
            ctx.addArc(center: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + CGFloat(min(1, fraction + secondaryFraction)) * .pi * 2, clockwise: false)
            ctx.strokePath()
        }
        if fraction > 0 {
            let tint: UIColor = fraction >= 0.9 ? .systemRed : (fraction >= 0.75 ? .systemOrange : .systemGreen)
            ctx.setStrokeColor(tint.resolvedColor(with: traitCollection).cgColor)
            ctx.addArc(center: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + CGFloat(min(1, fraction)) * .pi * 2, clockwise: false)
            ctx.strokePath()
        }
    }
}

private final class NetworkShareRingUIView: UIView {
    private let up: Double
    private let down: Double

    init(up: Double, down: Double) {
        self.up = up
        self.down = down
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 36), heightAnchor.constraint(equalToConstant: 36)])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2 - 3
        ctx.setLineWidth(5)
        ctx.setStrokeColor(UIColor.label.withAlphaComponent(0.09).resolvedColor(with: traitCollection).cgColor)
        ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        let total = up + down
        guard total > 0 else { return }
        let upAngle = CGFloat(up / total) * .pi * 2
        ctx.setStrokeColor(UIColor.systemOrange.resolvedColor(with: traitCollection).cgColor)
        ctx.addArc(center: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + upAngle, clockwise: false)
        ctx.strokePath()
        ctx.setStrokeColor(UIColor.systemGreen.resolvedColor(with: traitCollection).cgColor)
        ctx.addArc(center: center, radius: r, startAngle: -.pi / 2 + upAngle, endAngle: -.pi / 2 + .pi * 2, clockwise: false)
        ctx.strokePath()
    }
}

private final class VerticalFillPillUIView: UIView {
    private let fraction: Double
    private let fillLayer = CALayer()

    init(fraction: Double) {
        self.fraction = min(1, max(0, fraction))
        super.init(frame: .zero)
        backgroundColor = RXNativeColor.window
        layer.cornerRadius = 5
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: traitCollection).cgColor
        clipsToBounds = true
        fillLayer.cornerRadius = 5
        layer.addSublayer(fillLayer)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 18), heightAnchor.constraint(equalToConstant: 38)])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.layer.borderColor = UIColor.label.withAlphaComponent(0.08).resolvedColor(with: view.traitCollection).cgColor
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let fillH = max(4, bounds.height * CGFloat(fraction))
        fillLayer.frame = CGRect(x: 0, y: bounds.height - fillH, width: bounds.width, height: fillH)
        fillLayer.backgroundColor = (fraction >= 0.85 ? UIColor.systemRed : UIColor.systemGreen).resolvedColor(with: traitCollection).cgColor
    }
}

// MARK: - Processes Tab (Clean Table)

@MainActor
private final class MobileProcessStore: ObservableObject {
    private static let maxCachedMachines = 10
    private static var cache: [RDMachine.ID: MobileProcessStore] = [:]
    private static var accessOrder: [RDMachine.ID] = []
    private static var memoryObserver: NSObjectProtocol?

    static func of(_ id: RDMachine.ID) -> MobileProcessStore {
        installMemoryObserverIfNeeded()
        if let existing = cache[id] {
            touch(id)
            return existing
        }
        let created = MobileProcessStore()
        cache[id] = created
        touch(id)
        evictIfNeeded()
        return created
    }

    private static func touch(_ id: RDMachine.ID) {
        if let idx = accessOrder.firstIndex(of: id) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(id)
    }

    private static func evictIfNeeded() {
        while accessOrder.count > maxCachedMachines {
            let oldest = accessOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private static func installMemoryObserverIfNeeded() {
        guard memoryObserver == nil else { return }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                cache.removeAll()
                accessOrder.removeAll()
            }
        }
    }

    struct Row: Identifiable, Equatable {
        let pid: Int
        let cpu: Double
        let rssKB: Double
        let command: String
        var id: Int { pid }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var loaded = false
    private var busy = false

    func refresh(_ session: MonitorSession) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let cmd = """
        if [ "$(uname -s)" = Darwin ]; then ps -Ao pid=,%cpu=,rss=,command= -r | head -100; \
        else ps -eo pid=,pcpu=,rss=,args= --sort=-pcpu | head -100; fi
        """
        guard let output = await session.run(cmd) else { return }
        let parsed = output.split(separator: "\n").compactMap { line -> Row? in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int(fields[0]) else { return nil }
            return Row(pid: pid, cpu: Double(fields[1]) ?? 0, rssKB: Double(fields[2]) ?? 0, command: String(fields[3]))
        }
        if parsed != rows { rows = parsed }
        loaded = true
    }
}

@MainActor
private final class MobileProcessesViewController: UITableViewController {
    private enum SortKey { case name, cpu, mem }

    private var session: MonitorSession
    private var model: MobileProcessStore
    private var actions: ServerActionHandlers
    private var sortKey: SortKey = .cpu
    private var sortedRows: [MobileProcessStore.Row] = []
    private var cancellable: AnyCancellable?
    private var pollTask: Task<Void, Never>?

    private let sortPicker = RXMailCategoryPickerView(compact: true, scrollEnabled: true, horizontalPadding: 16)

    init(session: MonitorSession, machineID: RDMachine.ID, actions: ServerActionHandlers) {
        self.session = session
        model = MobileProcessStore.of(machineID)
        self.actions = actions
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(session next: MonitorSession, machineID: RDMachine.ID, actions: ServerActionHandlers) {
        self.actions = actions
        guard next.id != session.id else { return }
        session = next
        model = MobileProcessStore.of(machineID)
        bind()
        restartPolling()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.applySoftTopEdgeEffect()
        tableView.register(MobileProcessCell.self, forCellReuseIdentifier: "procCell")
        sortPicker.onSelect = { [weak self] id in
            guard let self else { return }
            self.sortKey = switch id {
            case "mem": .mem
            case "name": .name
            default: .cpu
            }
            self.updateSortPicker(animated: true)
            self.resort()
        }
        updateSortPicker(animated: false)

        let header = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 52))
        sortPicker.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(sortPicker)
        NSLayoutConstraint.activate([
            sortPicker.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            sortPicker.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            sortPicker.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            sortPicker.heightAnchor.constraint(equalToConstant: 40),
        ])
        tableView.tableHeaderView = header
        bind()
    }

    private func updateSortPicker(animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: "cpu", title: String(localized: "CPU%"), systemImage: "cpu", tint: .systemOrange, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "mem", title: String(localized: "Mem"), systemImage: "memorychip", tint: .systemBlue, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "name", title: String(localized: "Process"), systemImage: "textformat.abc", tint: .systemPurple, showsTitleWhenUnselected: true),
        ]
        let selected: String = switch sortKey {
        case .cpu: "cpu"
        case .mem: "mem"
        case .name: "name"
        }
        sortPicker.configure(items: items, selectedID: selected, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        restartPolling()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        pollTask?.cancel()
        pollTask = nil
    }

    private func bind() {
        cancellable = model.$rows
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.resort() }
        resort()
    }

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.model.refresh(self.session)
                try? await Task.sleep(nanoseconds: 3 * NSEC_PER_SEC)
            }
        }
    }

    private func resort() {
        switch sortKey {
        case .cpu: sortedRows = model.rows.sorted { $0.cpu > $1.cpu }
        case .mem: sortedRows = model.rows.sorted { $0.rssKB > $1.rssKB }
        case .name: sortedRows = model.rows.sorted { $0.command.localizedStandardCompare($1.command) == .orderedAscending }
        }
        tableView.reloadData()
    }

    override func numberOfSections(in _: UITableView) -> Int { 1 }
    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int { sortedRows.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "procCell", for: indexPath) as! MobileProcessCell
        cell.configure(sortedRows[indexPath.row])
        return cell
    }

    override func tableView(_: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point _: CGPoint) -> UIContextMenuConfiguration? {
        let row = sortedRows[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let copyPID = UIAction(title: String(localized: "Copy PID"), image: UIImage(systemName: "number")) { _ in
                self.actions.copy("\(row.pid)")
            }
            let copyCmd = UIAction(title: String(localized: "Copy Command"), image: UIImage(systemName: "doc.on.doc")) { _ in
                self.actions.copy(row.command)
            }
            let kill = UIAction(title: String(localized: "Kill…"), image: UIImage(systemName: "xmark.circle"), attributes: [.destructive]) { _ in
                self.sendSignal("TERM", to: row)
            }
            let kill9 = UIAction(title: String(localized: "Kill -9…"), image: UIImage(systemName: "exclamationmark.octagon"), attributes: [.destructive]) { _ in
                self.sendSignal("KILL", to: row)
            }
            return UIMenu(children: [copyPID, copyCmd, kill, kill9])
        }
    }

    private func sendSignal(_ signal: String, to row: MobileProcessStore.Row) {
        actions.confirm(
            String(localized: "Send SIG\(signal) to \(row.pid)?"),
            row.command,
            signal == "KILL" ? String(localized: "Kill -9") : String(localized: "Kill"),
            true
        ) { [weak self] confirmed in
            guard confirmed, let self else { return }
            Task {
                _ = await self.session.run("kill -\(signal) \(row.pid) 2>&1")
                await self.model.refresh(self.session)
            }
        }
    }
}

private final class MobileProcessCell: UITableViewCell {
    private let cmdLabel = UILabel()
    private let cpuLabel = UILabel()
    private let memLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        cmdLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        cmdLabel.lineBreakMode = .byTruncatingMiddle

        cpuLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        cpuLabel.textAlignment = .right
        cpuLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true

        memLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        memLabel.textColor = .secondaryLabel
        memLabel.textAlignment = .right
        memLabel.widthAnchor.constraint(equalToConstant: 56).isActive = true

        let stack = UIStackView(arrangedSubviews: [cmdLabel, cpuLabel, memLabel])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(_ row: MobileProcessStore.Row) {
        cmdLabel.text = row.command
        cpuLabel.text = "\(Int(row.cpu.rounded()))%"
        cpuLabel.textColor = row.cpu >= 50 ? .systemOrange : .label
        let pair = RXFormat.bytes(row.rssKB * 1024)
        memLabel.text = "\(pair.value)\(pair.unit.replacingOccurrences(of: "B", with: ""))"
    }
}

// MARK: - Containers Tab (Clean List)

@MainActor
private final class MobileContainerStore: ObservableObject {
    private static let maxCachedMachines = 10
    private static var cache: [RDMachine.ID: MobileContainerStore] = [:]
    private static var accessOrder: [RDMachine.ID] = []
    private static var memoryObserver: NSObjectProtocol?

    static func of(_ id: RDMachine.ID) -> MobileContainerStore {
        installMemoryObserverIfNeeded()
        if let existing = cache[id] {
            touch(id)
            return existing
        }
        let created = MobileContainerStore(machineID: id)
        cache[id] = created
        touch(id)
        evictIfNeeded()
        return created
    }

    private static func touch(_ id: RDMachine.ID) {
        if let idx = accessOrder.firstIndex(of: id) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(id)
    }

    private static func evictIfNeeded() {
        while accessOrder.count > maxCachedMachines {
            let oldest = accessOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private static func installMemoryObserverIfNeeded() {
        guard memoryObserver == nil else { return }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                cache.removeAll()
                accessOrder.removeAll()
            }
        }
    }

    struct Container: Identifiable, Equatable {
        let id: String
        let name: String
        let state: String
        let status: String
        var cpu = ""
        var memory = ""
        var blockIO = ""
        var netIO = ""
        var running: Bool { state == "running" }
        var unhealthy: Bool { status.contains("unhealthy") }
    }

    let machineID: RDMachine.ID
    @Published private(set) var containers: [Container] = []
    @Published private(set) var problem: String?
    @Published private(set) var loaded = false
    private var busy = false

    init(machineID: RDMachine.ID) {
        self.machineID = machineID
    }

    func refresh(_ session: MonitorSession) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let listing = """
        if ! command -v docker >/dev/null 2>&1; then echo 'TAMIO:NODOCKER'; \
        else docker ps -a --format '{{.ID}}\t{{.Names}}\t{{.State}}\t{{.Status}}' 2>&1; fi
        """
        guard let output = await session.run(listing, timeout: 20) else { return }
        if output.contains("TAMIO:NODOCKER") {
            problem = String(localized: "Docker isn't installed on this server.")
            loaded = true
            return
        }
        if output.contains("permission denied") || output.contains("Got permission denied") {
            problem = String(localized: "Permission denied accessing the Docker socket.")
            loaded = true
            return
        }

        let prev = Dictionary(containers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var list = output.split(separator: "\n").compactMap { line -> Container? in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4 else { return nil }
            var c = Container(id: fields[0], name: fields[1], state: fields[2], status: fields[3])
            if let old = prev[c.id], c.running {
                c.cpu = old.cpu; c.memory = old.memory; c.blockIO = old.blockIO; c.netIO = old.netIO
            }
            return c
        }
        publish(list)
        guard list.contains(where: \.running) else { return }

        let stats = "docker stats --no-stream --format '{{.ID}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.BlockIO}}\t{{.NetIO}}' 2>/dev/null"
        guard let figures = await session.run(stats, timeout: 30) else { return }
        for line in figures.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5,
                  let idx = list.firstIndex(where: { fields[0].hasPrefix($0.id) || $0.id.hasPrefix(fields[0]) })
            else { continue }
            list[idx].cpu = fields[1]
            list[idx].memory = fields[2]
            list[idx].blockIO = fields[3]
            list[idx].netIO = fields[4]
        }
        publish(list)
    }

    private func publish(_ list: [Container]) {
        problem = list.isEmpty ? String(localized: "No containers on this server.") : nil
        let sorted = list.sorted { lhs, rhs in
            if lhs.running != rhs.running { return lhs.running }
            let l = Double(lhs.cpu.replacingOccurrences(of: "%", with: "")) ?? 0
            let r = Double(rhs.cpu.replacingOccurrences(of: "%", with: "")) ?? 0
            if l != r { return l > r }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        if sorted != containers { containers = sorted }
        loaded = true
    }
}

@MainActor
private final class MobileContainersViewController: UITableViewController {
    private var session: MonitorSession
    private var machineID: RDMachine.ID
    private var model: MobileContainerStore
    private var actions: ServerActionHandlers
    private var cancellables = Set<AnyCancellable>()
    private var pollTask: Task<Void, Never>?
    private let emptyLabel = UILabel()

    init(session: MonitorSession, machineID: RDMachine.ID, actions: ServerActionHandlers) {
        self.session = session
        self.machineID = machineID
        model = MobileContainerStore.of(machineID)
        self.actions = actions
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(session next: MonitorSession, machineID nextID: RDMachine.ID, actions: ServerActionHandlers) {
        self.actions = actions
        guard next.id != session.id || nextID != machineID else { return }
        session = next
        machineID = nextID
        model = MobileContainerStore.of(nextID)
        bind()
        restartPolling()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.applySoftTopEdgeEffect()
        tableView.register(MobileContainerCell.self, forCellReuseIdentifier: "containerCell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 84

        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.textColor = .secondaryLabel
        tableView.backgroundView = emptyLabel
        bind()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        restartPolling()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        pollTask?.cancel()
        pollTask = nil
    }

    private func bind() {
        cancellables.removeAll()
        model.$containers
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)
        model.$problem
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)
        model.$loaded
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)
        refreshUI()
    }

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.model.refresh(self.session)
                try? await Task.sleep(nanoseconds: 5 * NSEC_PER_SEC)
            }
        }
    }

    private func refreshUI() {
        if !model.loaded {
            emptyLabel.text = String(localized: "Loading containers…")
            emptyLabel.isHidden = false
        } else if let problem = model.problem {
            emptyLabel.text = problem
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
        tableView.reloadData()
    }

    override func numberOfSections(in _: UITableView) -> Int {
        model.containers.isEmpty ? 0 : 1
    }

    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        model.containers.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "containerCell", for: indexPath) as! MobileContainerCell
        let container = model.containers[indexPath.row]
        cell.configure(container: container, menu: makeMenu(for: container))
        return cell
    }

    override func tableView(_: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point _: CGPoint) -> UIContextMenuConfiguration? {
        let container = model.containers[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.makeMenu(for: container)
        }
    }

    private func makeMenu(for container: MobileContainerStore.Container) -> UIMenu {
        var actionsList: [UIAction] = []
        if container.running {
            actionsList.append(UIAction(title: String(localized: "Restart"), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                self?.runDocker("restart", container)
            })
            actionsList.append(UIAction(title: String(localized: "Stop"), image: UIImage(systemName: "stop.circle")) { [weak self] _ in
                self?.runDocker("stop", container)
            })
        } else {
            actionsList.append(UIAction(title: String(localized: "Start"), image: UIImage(systemName: "play.circle")) { [weak self] _ in
                self?.runDocker("start", container)
            })
        }
        let tools = UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Logs"), image: UIImage(systemName: "doc.text")) { [weak self] _ in
                guard let self else { return }
                self.actions.openTerminalRunning(self.machineID, "docker logs -f --tail 200 \(container.name)")
            },
            UIAction(title: String(localized: "Shell"), image: UIImage(systemName: "terminal"), attributes: container.running ? [] : [.disabled]) { [weak self] _ in
                guard let self else { return }
                self.actions.openTerminalRunning(self.machineID, "docker exec -it \(container.name) sh -c 'command -v bash >/dev/null && exec bash || exec sh'")
            },
            UIAction(title: String(localized: "Copy ID"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.actions.copy(container.id)
            },
        ])
        return UIMenu(children: actionsList + [tools])
    }

    private func runDocker(_ verb: String, _ container: MobileContainerStore.Container) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.session.run("docker \(verb) \(container.name) 2>&1", timeout: 60)
            await self.model.refresh(self.session)
        }
    }
}

private final class MobileContainerCell: UITableViewCell {
    private let dotView = UIView()
    private let nameLabel = UILabel()
    private let statusLabel = UILabel()
    private let metricsLabel = UILabel()
    private let menuButton = UIButton(type: .system)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        dotView.layer.cornerRadius = 4
        dotView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dotView.widthAnchor.constraint(equalToConstant: 8), dotView.heightAnchor.constraint(equalToConstant: 8)])

        nameLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0

        metricsLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        metricsLabel.textColor = .secondaryLabel
        metricsLabel.numberOfLines = 0

        menuButton.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        menuButton.showsMenuAsPrimaryAction = true

        let topRow = UIStackView(arrangedSubviews: [dotView, nameLabel, UIView(), menuButton])
        topRow.alignment = .center
        topRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [topRow, statusLabel, metricsLabel])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(container: MobileContainerStore.Container, menu: UIMenu) {
        let healthy = container.running && !container.unhealthy
        dotView.backgroundColor = healthy ? .systemGreen : (container.running ? .systemOrange : .systemRed)
        nameLabel.text = container.name
        statusLabel.text = container.status
        statusLabel.textColor = healthy ? .secondaryLabel : .systemRed
        if container.running {
            let mem = container.memory.components(separatedBy: " / ").first ?? "—"
            metricsLabel.text = "CPU \(container.cpu.isEmpty ? "—" : container.cpu)  ·  MEM \(mem.isEmpty ? "—" : mem)  ·  NET \(container.netIO.isEmpty ? "—" : container.netIO)"
            metricsLabel.isHidden = false
        } else {
            metricsLabel.isHidden = true
        }
        menuButton.menu = menu
    }
}

// MARK: - Agents Tab (Native iOS 26 Installed List + In-Place Runner + Install Sheet)

private enum MobileAgentFilter: Int, CaseIterable {
    case all, ai, ops, apps

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .ai: "AI"
        case .ops: String(localized: "Ops")
        case .apps: String(localized: "Apps")
        }
    }

    var categories: [ServerAgentCategory] {
        switch self {
        case .all: [.ai, .ops, .apps]
        case .ai: [.ai]
        case .ops: [.ops]
        case .apps: [.apps]
        }
    }
}

@MainActor
private final class MobileAgentOperation {
    enum Phase {
        case running
        case succeeded
        case failed
        case cancelled
    }

    let id: String
    let kind: MobileAgentActionKind
    let title: String
    let subtitle: String
    let iconAsset: String?
    let command: String
    let machine: RDMachine
    let cancellation = ServerAgentCancellationFlag()
    let startedAt = Date()

    var phase: Phase = .running
    var log: String = ""
    var result: ServerAgentExecutionResult?
    var isCancelling = false

    var onStateChange: (() -> Void)?
    var onSheetStateChange: (() -> Void)?
    var onSheetLogChunk: ((String) -> Void)?
    var onFinished: ((MobileAgentOperation) -> Void)?
    private var task: Task<Void, Never>?

    init(
        id: String,
        kind: MobileAgentActionKind,
        title: String,
        subtitle: String,
        iconAsset: String?,
        command: String,
        machine: RDMachine
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.iconAsset = iconAsset
        self.command = command
        self.machine = machine
    }

    func start() {
        guard task == nil else { return }
        phase = .running
        onStateChange?()
        task = Task { [weak self] in
            guard let self else { return }
            let result = await ServerAgentCommandRunner.run(
                command: self.command,
                on: self.machine,
                timeout: 300,
                cancellation: self.cancellation
            ) { chunk in
                Task { @MainActor [weak self] in
                    guard let self, self.phase == .running else { return }
                    self.log += chunk
                    self.onSheetLogChunk?(chunk)
                }
            }
            self.finish(with: result)
        }
    }

    func waitUntilFinished() async {
        await task?.value
    }

    func cancel() {
        guard phase == .running, !isCancelling else { return }
        isCancelling = true
        cancellation.cancel()
        onStateChange?()
        onSheetStateChange?()
    }

    private func finish(with result: ServerAgentExecutionResult) {
        self.result = result
        var finalText = result.output.trimmingCharacters(in: .newlines)
        if let err = result.error, !err.isEmpty {
            finalText = finalText.isEmpty ? err : "\(finalText)\n\n\(err)"
        }
        log = finalText
        if result.succeeded {
            phase = .succeeded
        } else if result.cancelled {
            phase = .cancelled
        } else {
            phase = .failed
        }
        onStateChange?()
        onSheetStateChange?()
        onFinished?(self)
    }
}

@MainActor
private func makeAgentGroupedSection(
    title: String?,
    items: [ServerAgentStatus],
    checkingLatest: Bool,
    operationFor: @escaping (String) -> MobileAgentOperation?,
    onRowCreated: ((String, NativeAgentRowView) -> Void)? = nil,
    onPrimaryAction: @escaping (ServerAgentStatus) -> Void,
    onOpenLog: @escaping (MobileAgentOperation) -> Void,
    onRunInTerminal: @escaping (ServerAgentStatus, String) -> Void,
    onCopyPath: @escaping (String) -> Void,
    onDocs: @escaping (ServerAgentDescriptor) -> Void,
    onUninstall: @escaping (ServerAgentStatus) -> Void
) -> UIView {
    let section = UIStackView()
    section.axis = .vertical
    section.spacing = 7

    if let title, !title.isEmpty {
        let header = UILabel()
        header.text = title
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = .secondaryLabel
        let headerWrap = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        headerWrap.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: headerWrap.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: headerWrap.trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: headerWrap.topAnchor),
            header.bottomAnchor.constraint(equalTo: headerWrap.bottomAnchor),
        ])
        section.addArrangedSubview(headerWrap)
    }

    let card = UIView()
    card.backgroundColor = .secondarySystemGroupedBackground
    card.layer.cornerRadius = 26
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true

    let rowsStack = UIStackView()
    rowsStack.axis = .vertical
    rowsStack.spacing = 0
    rowsStack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(rowsStack)
    NSLayoutConstraint.activate([
        rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
        rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
        rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
    ])

    for (idx, item) in items.enumerated() {
        let row = NativeAgentRowView(
            status: item,
            checkingLatest: checkingLatest,
            onPrimaryAction: onPrimaryAction,
            onOpenLog: onOpenLog,
            onRunInTerminal: onRunInTerminal,
            onCopyPath: onCopyPath,
            onDocs: onDocs,
            onUninstall: onUninstall
        )
        row.apply(operation: operationFor(item.id))
        onRowCreated?(item.id, row)
        rowsStack.addArrangedSubview(row)
        if idx + 1 < items.count {
            let divWrap = UIView()
            let div = UIView()
            div.backgroundColor = .separator.withAlphaComponent(0.55)
            div.translatesAutoresizingMaskIntoConstraints = false
            divWrap.addSubview(div)
            NSLayoutConstraint.activate([
                divWrap.heightAnchor.constraint(equalToConstant: 0.5),
                div.leadingAnchor.constraint(equalTo: divWrap.leadingAnchor, constant: 72),
                div.trailingAnchor.constraint(equalTo: divWrap.trailingAnchor, constant: -16),
                div.topAnchor.constraint(equalTo: divWrap.topAnchor),
                div.bottomAnchor.constraint(equalTo: divWrap.bottomAnchor),
            ])
            rowsStack.addArrangedSubview(divWrap)
        }
    }

    section.addArrangedSubview(card)
    return section
}

@MainActor
private final class MobileAgentsViewController: UIViewController {
    private var session: MonitorSession
    private var machineID: RDMachine.ID
    private var phaseCancellable: AnyCancellable?
    private var filter: MobileAgentFilter = .all
    private var statuses: [ServerAgentStatus] = ServerAgentCatalog.all.map {
        ServerAgentStatus(descriptor: $0, isInstalled: false)
    }
    private var latestVersions: [String: String] = [:]
    private var operations: [String: MobileAgentOperation] = [:]
    private var rowViews: [String: NativeAgentRowView] = [:]
    private var hasLoaded = false
    private var loading = false
    private var checkingLatest = false
    private weak var presentedLogVC: MobileAgentExecutionSheetController?

    private let scrollView = UIScrollView()
    private let refreshControl = UIRefreshControl()
    private let contentStack = UIStackView()
    private let filterControl = UISegmentedControl(items: MobileAgentFilter.allCases.map(\.title))
    private let summaryLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let refreshButton = UIButton(type: .system)
    private let addAgentButton = UIButton(type: .system)
    private let updateAllButton = UIButton(type: .system)
    private let sectionsStack = UIStackView()
    private weak var catalogSheetVC: MobileAgentCatalogSheetController?

    init(session: MonitorSession, machineID: RDMachine.ID) {
        self.session = session
        self.machineID = machineID
        super.init(nibName: nil, bundle: nil)
        bindPhase()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func update(session nextSession: MonitorSession, machineID nextID: RDMachine.ID) {
        let changed = nextSession.id != session.id || nextID != machineID
        session = nextSession
        machineID = nextID
        if changed {
            hasLoaded = false
            statuses = ServerAgentCatalog.all.map { ServerAgentStatus(descriptor: $0, isInstalled: false) }
            bindPhase()
            rebuildUI()
            Task { await refresh() }
        } else if !hasLoaded {
            Task { await refresh() }
        }
    }

    private func bindPhase() {
        phaseCancellable?.cancel()
        phaseCancellable = session.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self, phase == .connected, !self.hasLoaded, !self.loading else { return }
                Task { await self.refresh() }
            }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = RXNativeColor.window

        scrollView.backgroundColor = RXNativeColor.window
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.applySoftTopEdgeEffect()

        refreshControl.addAction(UIAction { [weak self] _ in
            Task { await self?.refresh(forceLatest: true) }
        }, for: .valueChanged)
        scrollView.refreshControl = refreshControl

        filterControl.selectedSegmentIndex = MobileAgentFilter.allCases.firstIndex(of: filter) ?? 0
        filterControl.addAction(UIAction { [weak self] _ in
            guard let self,
                  self.filterControl.selectedSegmentIndex >= 0,
                  self.filterControl.selectedSegmentIndex < MobileAgentFilter.allCases.count
            else { return }
            let target = MobileAgentFilter.allCases[self.filterControl.selectedSegmentIndex]
            guard self.filter != target else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            self.filter = target
            self.rebuildSections(animated: true)
        }, for: .valueChanged)

        summaryLabel.font = .preferredFont(forTextStyle: .footnote)
        summaryLabel.textColor = .secondaryLabel
        summaryLabel.numberOfLines = 0

        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.hidesWhenStopped = true

        var refCfg = UIButton.Configuration.rxGlass()
        refCfg.image = UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold))
        refCfg.baseForegroundColor = .label
        refCfg.cornerStyle = .capsule
        refCfg.contentInsets = .zero
        refreshButton.configuration = refCfg
        refreshButton.accessibilityLabel = String(localized: "Refresh")
        refreshButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            refreshButton.widthAnchor.constraint(equalToConstant: 30),
            refreshButton.heightAnchor.constraint(equalToConstant: 30),
        ])
        refreshButton.addAction(UIAction { [weak self] _ in
            Task { await self?.refresh(forceLatest: true) }
        }, for: .touchUpInside)

        var addCfg = UIButton.Configuration.rxGlass()
        addCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        addCfg.baseForegroundColor = RXNativeColor.accent
        addCfg.cornerStyle = .capsule
        addCfg.contentInsets = .zero
        addAgentButton.configuration = addCfg
        addAgentButton.accessibilityLabel = String(localized: "Install Agents")
        addAgentButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            addAgentButton.widthAnchor.constraint(equalToConstant: 30),
            addAgentButton.heightAnchor.constraint(equalToConstant: 30),
        ])
        addAgentButton.addAction(UIAction { [weak self] _ in
            self?.presentInstallCatalog()
        }, for: .touchUpInside)

        var upCfg = UIButton.Configuration.rxProminentGlass()
        upCfg.cornerStyle = .capsule
        upCfg.buttonSize = .mini
        upCfg.baseBackgroundColor = RXNativeColor.accent
        upCfg.baseForegroundColor = .white
        upCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        updateAllButton.configuration = upCfg
        updateAllButton.isHidden = true
        updateAllButton.addAction(UIAction { [weak self] _ in
            self?.confirmUpdateAll()
        }, for: .touchUpInside)

        let metaRow = UIStackView(arrangedSubviews: [summaryLabel, UIView(), updateAllButton, spinner, refreshButton, addAgentButton])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 6
        metaRow.layoutMargins = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 2)
        metaRow.isLayoutMarginsRelativeArrangement = true

        let headerStack = UIStackView(arrangedSubviews: [filterControl, metaRow])
        headerStack.axis = .vertical
        headerStack.spacing = 10

        sectionsStack.axis = .vertical
        sectionsStack.spacing = 16

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(headerStack)
        contentStack.addArrangedSubview(sectionsStack)
        scrollView.addSubview(contentStack)

        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 10),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -96),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        rebuildUI()
        Task { await refresh() }
    }

    private func refresh(forceLatest: Bool = false) async {
        guard !loading else {
            refreshControl.endRefreshing()
            return
        }
        guard session.phase == .connected else {
            updateSummary()
            refreshControl.endRefreshing()
            return
        }
        loading = true
        updateSummary()
        defer {
            loading = false
            refreshControl.endRefreshing()
            updateSummary()
        }
        guard let output = await session.run(ServerAgentProbe.command(), timeout: 20) else {
            if !hasLoaded {
                summaryLabel.text = String(localized: "Could not scan agents right now.")
            }
            return
        }
        let parsed = ServerAgentProbe.parse(output)
        for item in parsed {
            if let remoteLatest = item.latestVersion, !remoteLatest.isEmpty {
                latestVersions[item.id] = remoteLatest
            }
        }
        statuses = parsed.map { $0.withLatestVersion(latestVersions[$0.id] ?? $0.latestVersion) }
        hasLoaded = true
        rebuildUI()
        catalogSheetVC?.updateStatuses(statuses)

        if forceLatest || latestVersions.isEmpty || statuses.contains(where: { $0.isInstalled && $0.latestVersion == nil && $0.descriptor.latestSource != nil }) {
            let installedDescriptors = statuses.filter(\.isInstalled).map(\.descriptor)
            if !installedDescriptors.isEmpty {
                checkingLatest = true
                rebuildUI()
                let fetched = await ServerAgentLatestVersionChecker.fetchAll(for: installedDescriptors)
                latestVersions.merge(fetched) { _, new in new }
                checkingLatest = false
                statuses = statuses.map { $0.withLatestVersion(latestVersions[$0.id] ?? $0.latestVersion) }
                rebuildUI()
                catalogSheetVC?.updateStatuses(statuses)
            }
        }
    }

    private func rebuildUI() {
        filterControl.selectedSegmentIndex = MobileAgentFilter.allCases.firstIndex(of: filter) ?? 0
        updateSummary()
        rebuildSections(animated: false)
    }

    private func updateSummary() {
        let totalInstalled = statuses.filter(\.isInstalled).count
        let updatesCount = statuses.filter(\.hasUpdate).count

        if loading {
            spinner.startAnimating()
            refreshButton.isHidden = true
        } else {
            spinner.stopAnimating()
            refreshButton.isHidden = false
        }

        if !hasLoaded {
            summaryLabel.text = session.phase == .connected
                ? String(localized: "Scanning server…")
                : String(localized: "Waiting for SSH connection…")
        } else if totalInstalled == 0 {
            summaryLabel.text = String(localized: "No agents installed")
        } else if checkingLatest {
            summaryLabel.text = String(localized: "\(totalInstalled) installed · Checking updates…")
        } else if updatesCount > 0 {
            summaryLabel.text = String(localized: "\(totalInstalled) installed · \(updatesCount) update available")
        } else {
            summaryLabel.text = String(localized: "\(totalInstalled) installed · All up to date")
        }

        updateAllButton.isHidden = updatesCount == 0
        if updatesCount > 0, var cfg = updateAllButton.configuration {
            cfg.title = String(localized: "Update All (\(updatesCount))")
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 12, weight: .semibold)
                return out
            }
            updateAllButton.configuration = cfg
        }
    }

    private func rebuildSections(animated: Bool) {
        let work = {
            self.sectionsStack.arrangedSubviews.forEach {
                self.sectionsStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }

            let visibleCategories = Set(self.filter.categories)
            let filtered = self.statuses.filter { visibleCategories.contains($0.descriptor.category) }
            let installed = filtered.filter(\.isInstalled)
                .sorted { lhs, rhs in
                    if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
                    return lhs.descriptor.name.localizedStandardCompare(rhs.descriptor.name) == .orderedAscending
                }
            let availableCount = filtered.filter { !$0.isInstalled && $0.descriptor.installCommand != nil }.count

            self.rowViews.removeAll()
            if !installed.isEmpty {
                self.sectionsStack.addArrangedSubview(makeAgentGroupedSection(
                    title: String(localized: "Installed"),
                    items: installed,
                    checkingLatest: self.checkingLatest,
                    operationFor: { [weak self] id in self?.operations[id] },
                    onRowCreated: { [weak self] id, row in self?.rowViews[id] = row },
                    onPrimaryAction: { [weak self] st in self?.handlePrimaryAction(st) },
                    onOpenLog: { [weak self] op in self?.presentLogSheet(for: op) },
                    onRunInTerminal: { [weak self] _, cmd in
                        guard let self else { return }
                        TerminalManager.shared.begin(for: self.machineID, running: cmd)
                    },
                    onCopyPath: { loc in
                        UIPasteboard.general.string = loc
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    },
                    onDocs: { desc in UIApplication.shared.open(desc.docsURL) },
                    onUninstall: { [weak self] st in self?.handleUninstall(st) }
                ))
            } else if self.hasLoaded {
                self.sectionsStack.addArrangedSubview(self.makeEmptyInstalledCard(availableCount: availableCount))
            }

            if !installed.isEmpty, availableCount > 0 {
                self.sectionsStack.addArrangedSubview(self.makeBrowseCatalogCard(availableCount: availableCount))
            }
        }

        if animated {
            UIView.transition(with: sectionsStack, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: work)
        } else {
            work()
        }
    }

    private func makeEmptyInstalledCard(availableCount: Int) -> UIView {
        let card = UIView()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 26
        card.layer.cornerCurve = .continuous

        let iconWrap = UIView()
        iconWrap.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12)
        iconWrap.layer.cornerRadius = 14
        iconWrap.layer.cornerCurve = .continuous
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: "plus.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)))
        icon.tintColor = RXNativeColor.accent
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.addSubview(icon)
        NSLayoutConstraint.activate([
            iconWrap.widthAnchor.constraint(equalToConstant: 48),
            iconWrap.heightAnchor.constraint(equalToConstant: 48),
            icon.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
        ])

        let title = UILabel()
        title.text = String(localized: "No installed agents in this view")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = .label
        title.textAlignment = .center
        title.numberOfLines = 0

        let sub = UILabel()
        sub.text = String(localized: "Choose from \(availableCount) available AI, Ops, and Desktop agents to install or browse.")
        sub.font = .systemFont(ofSize: 13.5, weight: .regular)
        sub.textColor = .secondaryLabel
        sub.textAlignment = .center
        sub.numberOfLines = 0

        var btnCfg = UIButton.Configuration.rxProminentGlass()
        btnCfg.title = String(localized: "Install Agents")
        btnCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold))
        btnCfg.imagePadding = 6
        btnCfg.cornerStyle = .capsule
        btnCfg.baseBackgroundColor = RXNativeColor.accent
        btnCfg.baseForegroundColor = .white
        btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
        let btn = UIButton(configuration: btnCfg)
        btn.addAction(UIAction { [weak self] _ in
            self?.presentInstallCatalog()
        }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconWrap, title, sub, btn])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: sub)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -28),
        ])
        return card
    }

    private func makeBrowseCatalogCard(availableCount: Int) -> UIView {
        let card = UIControl()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 26
        card.layer.cornerCurve = .continuous
        card.addAction(UIAction { [weak self] _ in
            self?.presentInstallCatalog()
        }, for: .touchUpInside)

        let badge = UIView()
        badge.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.14)
        badge.layer.cornerRadius = 11
        badge.layer.cornerCurve = .continuous
        badge.isUserInteractionEnabled = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        let plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
        plus.tintColor = RXNativeColor.accent
        plus.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(plus)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 44),
            badge.heightAnchor.constraint(equalToConstant: 44),
            plus.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            plus.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])

        let title = UILabel()
        title.text = String(localized: "Install Agents")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = .label
        title.numberOfLines = 0

        let sub = UILabel()
        sub.text = String(localized: "Browse \(availableCount) more agents")
        sub.font = .systemFont(ofSize: 13, weight: .regular)
        sub.textColor = .secondaryLabel
        sub.numberOfLines = 0

        let texts = UIStackView(arrangedSubviews: [title, sub])
        texts.axis = .vertical
        texts.spacing = 2
        texts.isUserInteractionEnabled = false

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false

        let row = UIStackView(arrangedSubviews: [badge, texts, chevron])
        row.alignment = .center
        row.spacing = 12
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13),
        ])
        return card
    }

    private func presentInstallCatalog() {
        let vc = MobileAgentCatalogSheetController(
            machineID: machineID,
            statuses: statuses,
            initialFilter: filter,
            operationFor: { [weak self] id in self?.operations[id] },
            onStartOperation: { [weak self] status, command in
                self?.startOperation(
                    id: status.id,
                    kind: .install,
                    title: String(localized: "Installing \(status.descriptor.name)"),
                    iconAsset: status.descriptor.iconAsset,
                    command: command
                )
            },
            onOpenLog: { [weak self] op in
                self?.presentLogSheet(for: op)
            }
        )
        catalogSheetVC = vc
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    private func confirmUpdateAll() {
        let upgradable = statuses.filter { $0.hasUpdate && $0.updateCommand != nil }
        guard !upgradable.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            for status in upgradable {
                guard let cmd = status.updateCommand else { continue }
                if let existing = self.operations[status.id], existing.phase == .running {
                    await existing.waitUntilFinished()
                    continue
                }
                let op = self.startOperation(
                    id: status.id,
                    kind: .update,
                    title: String(localized: "Updating \(status.descriptor.name)"),
                    iconAsset: status.descriptor.iconAsset,
                    command: cmd
                )
                await op.waitUntilFinished()
                if op.phase != .succeeded {
                    break
                }
            }
        }
    }

    private func handlePrimaryAction(_ status: ServerAgentStatus) {
        let desc = status.descriptor
        guard let cmd = status.updateCommand else { return }
        startOperation(
            id: status.id,
            kind: .update,
            title: String(localized: "Updating \(desc.name)"),
            iconAsset: desc.iconAsset,
            command: cmd
        )
    }

    private func handleUninstall(_ status: ServerAgentStatus) {
        guard let cmd = status.uninstallCommand else { return }
        let machine = TamioStore.shared.machineGroup[machineID]
        let alert = UIAlertController(
            title: String(localized: "Uninstall \(status.descriptor.name) from \(machine.name)?"),
            message: cmd,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Uninstall"), style: .destructive) { [weak self] _ in
            self?.startOperation(
                id: status.id,
                kind: .uninstall,
                title: String(localized: "Uninstalling \(status.descriptor.name)"),
                iconAsset: status.descriptor.iconAsset,
                command: cmd
            )
        })
        alert.addAction(UIAlertAction(title: String(localized: "Run in Terminal"), style: .default) { [weak self] _ in
            guard let self else { return }
            TerminalManager.shared.begin(for: self.machineID, running: cmd)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    @discardableResult
    private func startOperation(
        id: String,
        kind: MobileAgentActionKind,
        title: String,
        iconAsset: String?,
        command: String
    ) -> MobileAgentOperation {
        guard !command.isEmpty else {
            let empty = MobileAgentOperation(id: id, kind: kind, title: title, subtitle: "", iconAsset: iconAsset, command: "", machine: TamioStore.shared.machineGroup[machineID])
            empty.phase = .failed
            return empty
        }
        if let existing = operations[id], existing.phase == .running {
            return existing
        }
        let machine = TamioStore.shared.machineGroup[machineID]
        let op = MobileAgentOperation(
            id: id,
            kind: kind,
            title: title,
            subtitle: machine.name,
            iconAsset: iconAsset,
            command: command,
            machine: machine
        )
        op.onStateChange = { [weak self] in
            self?.syncRow(agentID: id)
        }
        op.onFinished = { [weak self] finishedOp in
            self?.handleOperationFinished(finishedOp)
        }
        operations[id] = op
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        op.start()
        syncRow(agentID: id)
        return op
    }

    private func syncRow(agentID: String) {
        let op = operations[agentID]
        rowViews[agentID]?.apply(operation: op)
        catalogSheetVC?.syncRow(agentID: agentID, operation: op)
    }

    private func handleOperationFinished(_ op: MobileAgentOperation) {
        syncRow(agentID: op.id)
        switch op.phase {
        case .succeeded:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            Task { await refresh(forceLatest: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                guard let self, self.operations[op.id] === op else { return }
                self.operations[op.id] = nil
                self.syncRow(agentID: op.id)
            }
        case .cancelled:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, self.operations[op.id] === op else { return }
                self.operations[op.id] = nil
                self.syncRow(agentID: op.id)
            }
        case .failed:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            if presentedLogVC?.operation.id != op.id {
                presentLogSheet(for: op)
            }
        case .running:
            break
        }
    }

    private func presentLogSheet(for op: MobileAgentOperation) {
        if presentedLogVC?.operation === op { return }
        let presenter: UIViewController = (catalogSheetVC?.presentingViewController != nil)
            ? (catalogSheetVC ?? self)
            : self
        let vc = MobileAgentExecutionSheetController(
            operation: op,
            onOpenInTerminal: { [weak self] in
                guard let self else { return }
                if let catalog = self.catalogSheetVC, catalog.presentingViewController != nil {
                    catalog.dismiss(animated: true) {
                        TerminalManager.shared.begin(for: self.machineID, running: op.command)
                    }
                } else {
                    TerminalManager.shared.begin(for: self.machineID, running: op.command)
                }
            }
        )
        presentedLogVC = vc
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("agentExec")) { ctx in
                    max(440, ctx.maximumDetentValue * 0.60)
                },
                .large(),
            ]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(nav, animated: true)
    }
}

@MainActor
private final class MobileAgentCatalogSheetController: UIViewController, UISearchResultsUpdating {
    private let machineID: RDMachine.ID
    private var statuses: [ServerAgentStatus]
    private var filter: MobileAgentFilter
    private var searchQuery = ""
    private let operationFor: (String) -> MobileAgentOperation?
    private let onStartOperation: (ServerAgentStatus, String) -> Void
    private let onOpenLog: (MobileAgentOperation) -> Void

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let catalogFilters: [MobileAgentFilter] = [.all, .ai, .ops]
    private let filterControl = UISegmentedControl(items: [MobileAgentFilter.all, .ai, .ops].map(\.title))
    private let sectionsStack = UIStackView()
    private let searchController = UISearchController(searchResultsController: nil)
    private var rowViews: [String: NativeAgentRowView] = [:]

    init(
        machineID: RDMachine.ID,
        statuses: [ServerAgentStatus],
        initialFilter: MobileAgentFilter,
        operationFor: @escaping (String) -> MobileAgentOperation?,
        onStartOperation: @escaping (ServerAgentStatus, String) -> Void,
        onOpenLog: @escaping (MobileAgentOperation) -> Void
    ) {
        self.machineID = machineID
        self.statuses = statuses
        filter = initialFilter
        self.operationFor = operationFor
        self.onStartOperation = onStartOperation
        self.onOpenLog = onOpenLog
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func updateStatuses(_ next: [ServerAgentStatus]) {
        statuses = next
        if isViewLoaded {
            rebuildList(animated: true)
        }
    }

    func syncRow(agentID: String, operation: MobileAgentOperation?) {
        rowViews[agentID]?.apply(operation: operation)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Install Agents")
        view.backgroundColor = RXNativeColor.window

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Search agents…")
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        scrollView.backgroundColor = RXNativeColor.window
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.applySoftTopEdgeEffect()

        let initialIdx = catalogFilters.firstIndex(of: filter == .apps ? .all : filter) ?? 0
        filterControl.selectedSegmentIndex = initialIdx
        filterControl.addAction(UIAction { [weak self] _ in
            guard let self,
                  self.filterControl.selectedSegmentIndex >= 0,
                  self.filterControl.selectedSegmentIndex < self.catalogFilters.count
            else { return }
            let target = self.catalogFilters[self.filterControl.selectedSegmentIndex]
            guard self.filter != target else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            self.filter = target
            self.rebuildList(animated: true)
        }, for: .valueChanged)

        sectionsStack.axis = .vertical
        sectionsStack.spacing = 20

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(filterControl)
        contentStack.addArrangedSubview(sectionsStack)
        scrollView.addSubview(contentStack)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -88),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        rebuildList(animated: false)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let next = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard next != searchQuery else { return }
        searchQuery = next
        rebuildList(animated: false)
    }

    private func rebuildList(animated: Bool) {
        let work = {
            self.sectionsStack.arrangedSubviews.forEach {
                self.sectionsStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }
            self.rowViews.removeAll()
            let query = self.searchQuery.lowercased()
            let activeCategories: [ServerAgentCategory] = self.filter == .apps ? [.ai, .ops] : self.filter.categories
            var totalShown = 0
            for category in activeCategories {
                let items = self.statuses
                    .filter { !$0.isInstalled && $0.descriptor.installCommand != nil && $0.descriptor.category == category }
                    .filter {
                        guard !query.isEmpty else { return true }
                        let d = $0.descriptor
                        return d.name.lowercased().contains(query)
                            || d.id.lowercased().contains(query)
                            || d.summary.lowercased().contains(query)
                    }
                    .sorted { $0.descriptor.name.localizedStandardCompare($1.descriptor.name) == .orderedAscending }
                guard !items.isEmpty else { continue }
                totalShown += items.count
                self.sectionsStack.addArrangedSubview(makeAgentGroupedSection(
                    title: category.title,
                    items: items,
                    checkingLatest: false,
                    operationFor: self.operationFor,
                    onRowCreated: { [weak self] id, row in self?.rowViews[id] = row },
                    onPrimaryAction: { [weak self] st in self?.handleInstall(st) },
                    onOpenLog: self.onOpenLog,
                    onRunInTerminal: { [weak self] _, cmd in
                        guard let self else { return }
                        self.dismiss(animated: true) {
                            TerminalManager.shared.begin(for: self.machineID, running: cmd)
                        }
                    },
                    onCopyPath: { _ in },
                    onDocs: { desc in UIApplication.shared.open(desc.docsURL) },
                    onUninstall: { _ in }
                ))
            }

            if totalShown == 0 {
                let lbl = UILabel()
                lbl.text = self.searchQuery.isEmpty
                    ? String(localized: "All agents in this category are installed.")
                    : String(localized: "No matching agents found.")
                lbl.font = .preferredFont(forTextStyle: .subheadline)
                lbl.textColor = .secondaryLabel
                lbl.textAlignment = .center
                lbl.numberOfLines = 0
                let wrap = UIView()
                lbl.translatesAutoresizingMaskIntoConstraints = false
                wrap.addSubview(lbl)
                NSLayoutConstraint.activate([
                    lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 24),
                    lbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -24),
                    lbl.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 48),
                    lbl.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -24),
                ])
                self.sectionsStack.addArrangedSubview(wrap)
            }
        }
        if animated {
            UIView.transition(with: sectionsStack, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction], animations: work)
        } else {
            work()
        }
    }

    private func handleInstall(_ status: ServerAgentStatus) {
        let desc = status.descriptor
        if desc.installOptions.count > 1 {
            let sheet = UIAlertController(
                title: String(localized: "Choose Install Method"),
                message: desc.name,
                preferredStyle: .actionSheet
            )
            for opt in desc.installOptions {
                sheet.addAction(UIAlertAction(title: opt.label, style: .default) { [weak self] _ in
                    self?.executeInstall(status: status, command: opt.command, isInteractive: opt.isInteractive, note: opt.note ?? desc.installNote)
                })
            }
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            if let pop = sheet.popoverPresentationController {
                pop.sourceView = rowViews[status.id] ?? view
                pop.sourceRect = (rowViews[status.id] ?? view).bounds
            }
            present(sheet, animated: true)
            return
        }
        guard let cmd = desc.installCommand else {
            UIApplication.shared.open(desc.docsURL)
            return
        }
        executeInstall(status: status, command: cmd, isInteractive: desc.isInteractive, note: desc.installNote)
    }

    private func executeInstall(status: ServerAgentStatus, command cmd: String, isInteractive: Bool, note: String?) {
        if isInteractive {
            let alert = UIAlertController(
                title: String(localized: "Interactive Setup Required"),
                message: (note ?? String(localized: "This installer prompts for configuration values in a terminal.")) + "\n\n\(cmd)",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: String(localized: "Open in Terminal"), style: .default) { [weak self] _ in
                guard let self else { return }
                self.dismiss(animated: true) {
                    TerminalManager.shared.begin(for: self.machineID, running: cmd)
                }
            })
            alert.addAction(UIAlertAction(title: String(localized: "Copy Command"), style: .default) { _ in
                UIPasteboard.general.string = cmd
            })
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            present(alert, animated: true)
            return
        }

        onStartOperation(status, cmd)
    }
}

private enum MobileAgentActionKind {
    case install
    case update
    case uninstall

    var badgeSymbol: String {
        switch self {
        case .install: "arrow.down"
        case .update: "arrow.up"
        case .uninstall: "trash"
        }
    }

    var accentColor: UIColor {
        switch self {
        case .install, .update: RXNativeColor.accent
        case .uninstall: .systemOrange
        }
    }
}

@MainActor
private final class MobileAppStoreRingView: UIControl {
    enum Phase {
        case running
        case succeeded
        case failed
        case cancelled
    }

    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()
    private let stopSquare = UIView()
    private let resultImageView = UIImageView()
    private let tintAccent: UIColor
    private var currentPhase: Phase = .running

    init(tint: UIColor) {
        tintAccent = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 30),
            heightAnchor.constraint(equalToConstant: 30),
        ])

        trackLayer.fillColor = UIColor.clear.cgColor
        trackLayer.lineWidth = 2.0
        layer.addSublayer(trackLayer)

        arcLayer.fillColor = UIColor.clear.cgColor
        arcLayer.lineWidth = 2.0
        arcLayer.lineCap = .round
        arcLayer.strokeEnd = 0.72
        layer.addSublayer(arcLayer)

        stopSquare.isUserInteractionEnabled = false
        stopSquare.layer.cornerRadius = 1.8
        stopSquare.layer.cornerCurve = .continuous
        stopSquare.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stopSquare)
        NSLayoutConstraint.activate([
            stopSquare.widthAnchor.constraint(equalToConstant: 8),
            stopSquare.heightAnchor.constraint(equalToConstant: 8),
            stopSquare.centerXAnchor.constraint(equalTo: centerXAnchor),
            stopSquare.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        resultImageView.contentMode = .scaleAspectFit
        resultImageView.isHidden = true
        resultImageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resultImageView)
        NSLayoutConstraint.activate([
            resultImageView.widthAnchor.constraint(equalToConstant: 26),
            resultImageView.heightAnchor.constraint(equalToConstant: 26),
            resultImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            resultImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        accessibilityLabel = String(localized: "Cancel")
        accessibilityTraits = .button

        updateColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateColors()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = UIBezierPath(
            arcCenter: center,
            radius: 12,
            startAngle: -.pi / 2,
            endAngle: .pi * 1.5,
            clockwise: true
        ).cgPath
        trackLayer.frame = bounds
        trackLayer.path = path
        arcLayer.frame = bounds
        arcLayer.path = path

        if currentPhase == .running && arcLayer.animation(forKey: "spin") == nil {
            startSpinning()
        }
    }

    private func updateColors() {
        trackLayer.strokeColor = tintAccent.withAlphaComponent(0.18).cgColor
        arcLayer.strokeColor = tintAccent.cgColor
        stopSquare.backgroundColor = tintAccent
    }

    private func startSpinning() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = CGFloat.pi * 2
        spin.duration = 1.0
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        arcLayer.add(spin, forKey: "spin")
    }

    func transition(to phase: Phase) {
        currentPhase = phase
        arcLayer.removeAllAnimations()
        let isRunning = phase == .running
        isUserInteractionEnabled = (phase == .running || phase == .failed)
        trackLayer.isHidden = !isRunning
        arcLayer.isHidden = !isRunning
        stopSquare.isHidden = !isRunning
        resultImageView.isHidden = isRunning

        switch phase {
        case .running:
            startSpinning()
            accessibilityLabel = String(localized: "Cancel")
        case .succeeded:
            resultImageView.image = UIImage(systemName: "checkmark.circle.fill")
            resultImageView.tintColor = .systemGreen
            accessibilityLabel = String(localized: "Completed")
        case .failed:
            resultImageView.image = UIImage(systemName: "exclamationmark.circle.fill")
            resultImageView.tintColor = .systemOrange
            accessibilityLabel = String(localized: "Failed")
        case .cancelled:
            resultImageView.image = UIImage(systemName: "xmark.circle.fill")
            resultImageView.tintColor = .secondaryLabel
            accessibilityLabel = String(localized: "Cancelled")
        }
    }
}

@MainActor
private final class MobileAgentExecutionSheetController: UIViewController {
    let operation: MobileAgentOperation
    private let onOpenInTerminal: () -> Void
    private var timer: Timer?

    private let statusRing: MobileAppStoreRingView
    private let statusLabel = UILabel()
    private let logView = UITextView()
    private let primaryButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let terminalButton = UIButton(type: .system)

    init(
        operation: MobileAgentOperation,
        onOpenInTerminal: @escaping () -> Void
    ) {
        self.operation = operation
        self.onOpenInTerminal = onOpenInTerminal
        statusRing = MobileAppStoreRingView(tint: operation.kind.accentColor)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = operation.title
        view.backgroundColor = RXNativeColor.window
        isModalInPresentation = false

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )

        let iconView: UIView
        if let iconAsset = operation.iconAsset {
            iconView = makeAgentIconBox(asset: iconAsset, size: 44, radius: 11)
        } else {
            let wrap = UIView()
            wrap.backgroundColor = operation.kind.accentColor.withAlphaComponent(0.14)
            wrap.layer.cornerRadius = 11
            wrap.layer.cornerCurve = .continuous
            wrap.translatesAutoresizingMaskIntoConstraints = false
            let iv = UIImageView(image: UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)))
            iv.tintColor = operation.kind.accentColor
            iv.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(iv)
            NSLayoutConstraint.activate([
                wrap.widthAnchor.constraint(equalToConstant: 44),
                wrap.heightAnchor.constraint(equalToConstant: 44),
                iv.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            ])
            iconView = wrap
        }

        statusLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        statusLabel.textColor = .label
        statusLabel.numberOfLines = 0

        let subLabel = UILabel()
        subLabel.text = operation.subtitle
        subLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        subLabel.textColor = .secondaryLabel
        subLabel.numberOfLines = 0

        let textStack = UIStackView(arrangedSubviews: [statusLabel, subLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        statusRing.addAction(UIAction { [weak self] _ in
            guard let self, self.operation.phase == .running else { return }
            self.operation.cancel()
        }, for: .touchUpInside)

        let headerCard = UIView()
        headerCard.backgroundColor = .secondarySystemGroupedBackground
        headerCard.layer.cornerRadius = 16
        headerCard.layer.cornerCurve = .continuous
        let headerRow = UIStackView(arrangedSubviews: [iconView, textStack, statusRing])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 12
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerCard.addSubview(headerRow)
        NSLayoutConstraint.activate([
            headerRow.leadingAnchor.constraint(equalTo: headerCard.leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: headerCard.trailingAnchor, constant: -14),
            headerRow.topAnchor.constraint(equalTo: headerCard.topAnchor, constant: 11),
            headerRow.bottomAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: -11),
        ])

        let cmdWrap = UIView()
        cmdWrap.backgroundColor = .secondarySystemGroupedBackground
        cmdWrap.layer.cornerRadius = 14
        cmdWrap.layer.cornerCurve = .continuous
        let cmdLabel = UILabel()
        cmdLabel.text = "$ \(operation.command)"
        cmdLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        cmdLabel.textColor = .secondaryLabel
        cmdLabel.numberOfLines = 0
        cmdLabel.translatesAutoresizingMaskIntoConstraints = false
        cmdWrap.addSubview(cmdLabel)
        NSLayoutConstraint.activate([
            cmdLabel.leadingAnchor.constraint(equalTo: cmdWrap.leadingAnchor, constant: 12),
            cmdLabel.trailingAnchor.constraint(equalTo: cmdWrap.trailingAnchor, constant: -12),
            cmdLabel.topAnchor.constraint(equalTo: cmdWrap.topAnchor, constant: 9),
            cmdLabel.bottomAnchor.constraint(equalTo: cmdWrap.bottomAnchor, constant: -9),
        ])

        let logCard = UIView()
        logCard.backgroundColor = .secondarySystemGroupedBackground
        logCard.layer.cornerRadius = 18
        logCard.layer.cornerCurve = .continuous
        logCard.clipsToBounds = true

        logView.isEditable = false
        logView.isSelectable = true
        logView.alwaysBounceVertical = true
        logView.backgroundColor = .clear
        logView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        logView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        logView.textColor = .label
        logView.text = operation.log.isEmpty ? String(localized: "Waiting for output…") : operation.log
        logView.translatesAutoresizingMaskIntoConstraints = false

        logCard.addSubview(logView)
        NSLayoutConstraint.activate([
            logView.leadingAnchor.constraint(equalTo: logCard.leadingAnchor),
            logView.trailingAnchor.constraint(equalTo: logCard.trailingAnchor),
            logView.topAnchor.constraint(equalTo: logCard.topAnchor),
            logView.bottomAnchor.constraint(equalTo: logCard.bottomAnchor),
        ])

        var copyCfg = UIButton.Configuration.rxGlass()
        copyCfg.image = UIImage(systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        copyCfg.cornerStyle = .capsule
        copyCfg.baseForegroundColor = .label
        copyCfg.contentInsets = .zero
        copyButton.configuration = copyCfg
        copyButton.accessibilityLabel = String(localized: "Copy Log")
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            copyButton.widthAnchor.constraint(equalToConstant: 36),
            copyButton.heightAnchor.constraint(equalToConstant: 36),
        ])
        copyButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = self.operation.log.isEmpty ? self.operation.command : self.operation.log
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }, for: .touchUpInside)

        var termCfg = UIButton.Configuration.rxGlass()
        termCfg.title = String(localized: "Open in Terminal")
        termCfg.cornerStyle = .capsule
        termCfg.baseForegroundColor = .label
        termCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        terminalButton.configuration = termCfg
        terminalButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        terminalButton.setContentHuggingPriority(.required, for: .horizontal)
        terminalButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.dismiss(animated: true) {
                self.onOpenInTerminal()
            }
        }, for: .touchUpInside)

        primaryButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.operation.phase == .running {
                self.operation.cancel()
            } else {
                self.dismiss(animated: true)
            }
        }, for: .touchUpInside)

        let btnRow = UIStackView(arrangedSubviews: [copyButton, terminalButton, UIView(), primaryButton])
        btnRow.alignment = .center
        btnRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [headerCard, cmdWrap, logCard, btnRow])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])

        operation.onSheetLogChunk = { [weak self] _ in
            guard let self else { return }
            self.logView.text = self.operation.log
            let bottom = NSRange(location: max(0, (self.logView.text as NSString).length - 1), length: 1)
            self.logView.scrollRangeToVisible(bottom)
        }
        operation.onSheetStateChange = { [weak self] in
            self?.syncUI()
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.operation.phase == .running, !self.operation.isCancelling else { return }
                let secs = Int(Date().timeIntervalSince(self.operation.startedAt))
                self.statusLabel.text = String(localized: "Running… \(secs)s")
            }
        }

        syncUI()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        timer?.invalidate()
        timer = nil
        if isBeingDismissed {
            operation.onSheetLogChunk = nil
            operation.onSheetStateChange = nil
        }
    }

    private func syncUI() {
        if operation.phase != .running {
            timer?.invalidate()
            timer = nil
            logView.text = operation.log.isEmpty ? String(localized: "(No output)") : operation.log
            if !logView.text.isEmpty {
                let bottom = NSRange(location: max(0, (logView.text as NSString).length - 1), length: 1)
                logView.scrollRangeToVisible(bottom)
            }
        }

        switch operation.phase {
        case .running:
            statusRing.transition(to: .running)
            if operation.isCancelling {
                statusLabel.text = String(localized: "Cancelling…")
                statusRing.isUserInteractionEnabled = false
                primaryButton.isEnabled = false
            } else {
                let secs = Int(Date().timeIntervalSince(operation.startedAt))
                statusLabel.text = secs > 0 ? String(localized: "Running… \(secs)s") : String(localized: "Running…")
                statusLabel.textColor = .label
                primaryButton.isEnabled = true
            }
            copyButton.isHidden = operation.log.isEmpty
            terminalButton.isHidden = true
            var primCfg = UIButton.Configuration.rxGlass()
            primCfg.title = String(localized: "Cancel")
            primCfg.cornerStyle = .capsule
            primCfg.baseForegroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1.0, green: 0.44, blue: 0.40, alpha: 1.0)
                    : .systemRed
            }
            primaryButton.configuration = primCfg

        case .succeeded, .cancelled, .failed:
            let secs = operation.result.map { String(format: "%.1fs", $0.seconds) } ?? ""
            if operation.phase == .succeeded {
                statusRing.transition(to: .succeeded)
                statusLabel.text = secs.isEmpty ? String(localized: "Completed") : String(localized: "Completed in \(secs)")
                statusLabel.textColor = .systemGreen
            } else if operation.phase == .cancelled {
                statusRing.transition(to: .cancelled)
                statusLabel.text = String(localized: "Cancelled")
                statusLabel.textColor = .secondaryLabel
            } else {
                statusRing.transition(to: .failed)
                let codeText = operation.result?.exitCode.map { " (exit \($0))" } ?? ""
                statusLabel.text = String(localized: "Failed\(codeText)")
                statusLabel.textColor = .systemOrange
            }

            copyButton.isHidden = false
            let needsTerminal = (operation.phase != .succeeded) || (operation.result?.needsTerminalHint == true)
            terminalButton.isHidden = !needsTerminal
            if needsTerminal {
                var tCfg = UIButton.Configuration.rxGlass()
                tCfg.title = String(localized: "Open in Terminal")
                tCfg.cornerStyle = .capsule
                tCfg.baseForegroundColor = .systemOrange
                tCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var out = incoming
                    out.font = .systemFont(ofSize: 14, weight: .semibold)
                    return out
                }
                terminalButton.configuration = tCfg
            }

            var doneCfg = UIButton.Configuration.rxProminentGlass()
            doneCfg.title = String(localized: "Done")
            doneCfg.cornerStyle = .capsule
            doneCfg.baseBackgroundColor = RXNativeColor.accent
            doneCfg.baseForegroundColor = .white
            primaryButton.configuration = doneCfg
            primaryButton.isEnabled = true
        }
    }
}

@MainActor
private func makeAgentIconBox(asset: String, size: CGFloat, radius: CGFloat) -> UIView {
    let box = UIView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.layer.cornerRadius = radius
    box.layer.cornerCurve = .continuous
    box.clipsToBounds = true
    box.backgroundColor = ServerAgentLogo.platformSurfaceColor(for: asset)

    let meta = ServerAgentLogo.appearance(for: asset)
    let iv = UIImageView(image: ServerAgentLogo.platformImage(for: asset))
    iv.contentMode = .scaleAspectFit
    if let tint = ServerAgentLogo.platformTintColor(for: asset) {
        iv.tintColor = tint
    }
    iv.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(iv)
    let pad: CGFloat = meta.isFullBleed ? 0 : round(size * 0.19)
    NSLayoutConstraint.activate([
        box.widthAnchor.constraint(equalToConstant: size),
        box.heightAnchor.constraint(equalToConstant: size),
        iv.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: pad),
        iv.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -pad),
        iv.topAnchor.constraint(equalTo: box.topAnchor, constant: pad),
        iv.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -pad),
    ])
    return box
}

@MainActor
private final class NativeAgentRowView: UIView, UIGestureRecognizerDelegate {
    private let status: ServerAgentStatus
    private let checkingLatest: Bool
    private let onPrimaryAction: (ServerAgentStatus) -> Void
    private let onOpenLog: (MobileAgentOperation) -> Void
    private let onRunInTerminal: (ServerAgentStatus, String) -> Void
    private let onCopyPath: (String) -> Void
    private let onDocs: (ServerAgentDescriptor) -> Void
    private let onUninstall: (ServerAgentStatus) -> Void

    private var currentOperation: MobileAgentOperation?
    private var actionBtn: UIButton!
    private let ringSlot = UIView()
    private let ringView = MobileAppStoreRingView(tint: RXNativeColor.accent)
    private var moreBtn: UIButton!

    init(
        status: ServerAgentStatus,
        checkingLatest: Bool = false,
        onPrimaryAction: @escaping (ServerAgentStatus) -> Void,
        onOpenLog: @escaping (MobileAgentOperation) -> Void,
        onRunInTerminal: @escaping (ServerAgentStatus, String) -> Void,
        onCopyPath: @escaping (String) -> Void,
        onDocs: @escaping (ServerAgentDescriptor) -> Void,
        onUninstall: @escaping (ServerAgentStatus) -> Void
    ) {
        self.status = status
        self.checkingLatest = checkingLatest
        self.onPrimaryAction = onPrimaryAction
        self.onOpenLog = onOpenLog
        self.onRunInTerminal = onRunInTerminal
        self.onCopyPath = onCopyPath
        self.onDocs = onDocs
        self.onUninstall = onUninstall
        super.init(frame: .zero)
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func rowTapped() {
        guard let op = currentOperation else { return }
        onOpenLog(op)
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard currentOperation != nil else { return false }
        var view = touch.view
        while let current = view {
            if current is UIControl { return false }
            view = current.superview
        }
        return true
    }

    func apply(operation: MobileAgentOperation?) {
        currentOperation = operation
        if let op = operation {
            actionBtn.isHidden = true
            ringSlot.isHidden = false
            switch op.phase {
            case .running:
                ringView.transition(to: .running)
            case .succeeded:
                ringView.transition(to: .succeeded)
            case .failed:
                ringView.transition(to: .failed)
            case .cancelled:
                ringView.transition(to: .cancelled)
            }
        } else {
            ringSlot.isHidden = true
            actionBtn.isHidden = false
        }
        rebuildMoreMenu()
    }

    private func rebuildMoreMenu() {
        let desc = status.descriptor
        var menuActions: [UIAction] = []
        if let op = currentOperation {
            menuActions.append(UIAction(title: String(localized: "View Log"), image: UIImage(systemName: "doc.text.magnifyingglass")) { [weak self] _ in
                self?.onOpenLog(op)
            })
        }
        if status.isInstalled, let loc = status.locationLine {
            menuActions.append(UIAction(title: String(localized: "Copy Path"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.onCopyPath(loc)
            })
        } else if let cmd = desc.installCommand {
            menuActions.append(UIAction(title: String(localized: "Copy Command"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = cmd
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            })
        }
        if status.isInstalled, let cmd = status.updateCommand {
            menuActions.append(UIAction(title: String(localized: "Run in Terminal"), image: UIImage(systemName: "terminal")) { [weak self] _ in
                guard let self else { return }
                self.onRunInTerminal(self.status, cmd)
            })
        } else if !status.isInstalled, let cmd = desc.installCommand {
            menuActions.append(UIAction(title: String(localized: "Run in Terminal"), image: UIImage(systemName: "terminal")) { [weak self] _ in
                guard let self else { return }
                self.onRunInTerminal(self.status, cmd)
            })
        }
        menuActions.append(UIAction(title: String(localized: "Open Documentation"), image: UIImage(systemName: "arrow.up.right.square")) { [weak self] _ in
            guard let self else { return }
            self.onDocs(self.status.descriptor)
        })
        if status.isInstalled, status.uninstallCommand != nil {
            menuActions.append(UIAction(title: String(localized: "Uninstall"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                self.onUninstall(self.status)
            })
        }
        moreBtn.menu = UIMenu(children: menuActions)
    }

    private func setupUI() {
        let desc = status.descriptor
        let icon = makeAgentIconBox(asset: desc.iconAsset, size: 44, radius: 11)

        let nameLabel = UILabel()
        nameLabel.text = desc.name
        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 0

        let textCol = UIStackView(arrangedSubviews: [nameLabel])
        textCol.axis = .vertical
        textCol.spacing = 2.5

        if status.isInstalled {
            var segments: [(text: String, color: UIColor, mono: Bool, weight: UIFont.Weight)] = []
            if let ver = status.version {
                let curText = ver.hasPrefix("v") ? ver : "v\(ver)"
                segments.append((curText, .secondaryLabel, true, .regular))
            }
            if status.hasUpdate, let latest = status.latestVersion {
                let latText = latest.hasPrefix("v") ? latest : "v\(latest)"
                segments.append((String(localized: "Latest \(latText)"), RXNativeColor.accent, true, .semibold))
            } else if status.isUpToDate {
                segments.append((String(localized: "Up to date"), .systemGreen, false, .medium))
            } else if checkingLatest && status.descriptor.latestSource != nil {
                segments.append((String(localized: "Checking latest…"), .tertiaryLabel, false, .regular))
            } else {
                segments.append((String(localized: "Latest unknown"), .tertiaryLabel, false, .regular))
            }
            if !segments.isEmpty {
                let metaLbl = UILabel()
                let attr = NSMutableAttributedString()
                for (i, seg) in segments.enumerated() {
                    if i > 0 {
                        attr.append(NSAttributedString(string: " · ", attributes: [
                            .font: UIFont.systemFont(ofSize: 12, weight: .regular),
                            .foregroundColor: UIColor.tertiaryLabel,
                        ]))
                    }
                    attr.append(NSAttributedString(string: seg.text, attributes: [
                        .font: seg.mono
                            ? UIFont.monospacedSystemFont(ofSize: 12, weight: seg.weight)
                            : UIFont.systemFont(ofSize: 12, weight: seg.weight),
                        .foregroundColor: seg.color,
                    ]))
                }
                metaLbl.attributedText = attr
                metaLbl.numberOfLines = 0
                textCol.addArrangedSubview(metaLbl)
            }
            if let method = status.installMethod, method != .unknown {
                let methodLbl = UILabel()
                methodLbl.text = method.title
                methodLbl.font = .systemFont(ofSize: 11.5, weight: .regular)
                methodLbl.textColor = .tertiaryLabel
                methodLbl.numberOfLines = 0
                if !status.offPath {
                    textCol.addArrangedSubview(methodLbl)
                } else {
                    let row = UIStackView(arrangedSubviews: [methodLbl])
                    row.spacing = 6
                    let offLbl = UILabel()
                    offLbl.text = "· \(String(localized: "Off PATH"))"
                    offLbl.font = .systemFont(ofSize: 11.5, weight: .medium)
                    offLbl.textColor = .systemOrange
                    row.addArrangedSubview(offLbl)
                    row.addArrangedSubview(UIView())
                    textCol.addArrangedSubview(row)
                }
            } else if status.offPath {
                let offLbl = UILabel()
                offLbl.text = String(localized: "Off PATH")
                offLbl.font = .systemFont(ofSize: 11.5, weight: .medium)
                offLbl.textColor = .systemOrange
                offLbl.numberOfLines = 0
                textCol.addArrangedSubview(offLbl)
            }
            if let loc = status.locationLine {
                let locLbl = UILabel()
                locLbl.text = loc
                locLbl.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                locLbl.textColor = .tertiaryLabel
                locLbl.numberOfLines = 0
                textCol.addArrangedSubview(locLbl)
            }
        } else {
            let summaryLbl = UILabel()
            summaryLbl.text = desc.summary
            summaryLbl.font = .systemFont(ofSize: 13, weight: .regular)
            summaryLbl.textColor = .secondaryLabel
            summaryLbl.numberOfLines = 0
            textCol.addArrangedSubview(summaryLbl)

            if let note = desc.installNote {
                let noteLbl = UILabel()
                noteLbl.text = note
                noteLbl.font = .systemFont(ofSize: 11.5, weight: .regular)
                noteLbl.textColor = .tertiaryLabel
                noteLbl.numberOfLines = 0
                textCol.addArrangedSubview(noteLbl)
            }
        }

        let actionTitle: String
        let useProminentGlass: Bool
        let actionEnabled: Bool
        if status.isInstalled {
            if status.hasUpdate, status.updateCommand != nil {
                actionTitle = String(localized: "Update")
                useProminentGlass = true
                actionEnabled = true
            } else if status.isUpToDate {
                actionTitle = String(localized: "Up to date")
                useProminentGlass = false
                actionEnabled = false
            } else if status.updateCommand != nil {
                actionTitle = String(localized: "Update")
                useProminentGlass = false
                actionEnabled = true
            } else {
                actionTitle = String(localized: "Installed")
                useProminentGlass = false
                actionEnabled = false
            }
        } else {
            actionTitle = String(localized: "Install")
            useProminentGlass = false
            actionEnabled = desc.installCommand != nil
        }

        var actionCfg = useProminentGlass ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.rxGlass()
        actionCfg.cornerStyle = .capsule
        actionCfg.title = actionTitle
        actionCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        if useProminentGlass {
            actionCfg.baseBackgroundColor = RXNativeColor.accent
            actionCfg.baseForegroundColor = .white
        } else {
            actionCfg.baseForegroundColor = actionEnabled ? RXNativeColor.accent : .secondaryLabel
        }
        actionCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: .semibold)
            return out
        }
        let btn = UIButton(configuration: actionCfg)
        btn.isEnabled = actionEnabled
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        btn.translatesAutoresizingMaskIntoConstraints = false
        let preferredWidth = btn.widthAnchor.constraint(equalToConstant: 76)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredWidth,
            btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),
            btn.heightAnchor.constraint(equalToConstant: 30),
        ])
        btn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onPrimaryAction(self.status)
        }, for: .touchUpInside)
        actionBtn = btn

        ringSlot.isHidden = true
        ringSlot.translatesAutoresizingMaskIntoConstraints = false
        ringSlot.addSubview(ringView)
        NSLayoutConstraint.activate([
            ringSlot.widthAnchor.constraint(equalToConstant: 76),
            ringSlot.heightAnchor.constraint(equalToConstant: 30),
            ringView.centerXAnchor.constraint(equalTo: ringSlot.centerXAnchor),
            ringView.centerYAnchor.constraint(equalTo: ringSlot.centerYAnchor),
        ])
        ringView.addAction(UIAction { [weak self] _ in
            guard let self, let op = self.currentOperation else { return }
            switch op.phase {
            case .running:
                op.cancel()
            case .failed, .succeeded, .cancelled:
                self.onOpenLog(op)
            }
        }, for: .touchUpInside)

        var moreCfg = UIButton.Configuration.rxGlass()
        moreCfg.image = UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        moreCfg.baseForegroundColor = .secondaryLabel
        moreCfg.cornerStyle = .capsule
        moreCfg.contentInsets = .zero
        let more = UIButton(configuration: moreCfg)
        more.showsMenuAsPrimaryAction = true
        more.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            more.widthAnchor.constraint(equalToConstant: 28),
            more.heightAnchor.constraint(equalToConstant: 28),
        ])
        moreBtn = more
        rebuildMoreMenu()

        let trailingStack = UIStackView(arrangedSubviews: [actionBtn, ringSlot, moreBtn])
        trailingStack.alignment = .center
        trailingStack.spacing = 8
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [icon, textCol, trailingStack])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(rowTapped))
        tap.delegate = self
        addGestureRecognizer(tap)
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let desc = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: desc, size: pointSize)
    }
}
