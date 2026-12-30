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
    private let tabPillStack = UIStackView()
    private var tabButtons: [SectionTab: UIButton] = [:]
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
        // Place the 5-tab switcher in a dedicated full-width iOS 26 Liquid Glass
        // bar directly beneath the navigation bar so the server title is never truncated.
        let barWrap = UIView()
        barWrap.translatesAutoresizingMaskIntoConstraints = false
        barWrap.backgroundColor = .clear

        let capsule: UIVisualEffectView
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            capsule = UIVisualEffectView(effect: glass)
            capsule.cornerConfiguration = .capsule()
        } else {
            capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
            capsule.layer.cornerRadius = 22
            capsule.layer.cornerCurve = .continuous
            capsule.clipsToBounds = true
        }
        capsule.translatesAutoresizingMaskIntoConstraints = false
        barWrap.addSubview(capsule)

        tabPillStack.axis = .horizontal
        tabPillStack.alignment = .fill
        tabPillStack.distribution = .fillEqually
        tabPillStack.spacing = 2
        tabPillStack.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(tabPillStack)

        for item in SectionTab.allCases {
            var cfg = UIButton.Configuration.plain()
            cfg.imagePlacement = .top
            cfg.imagePadding = 2
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2)
            cfg.cornerStyle = .capsule
            cfg.title = item.accessibilityTitle
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 10, weight: .medium)
                return out
            }
            let btn = UIButton(configuration: cfg)
            btn.accessibilityLabel = item.accessibilityTitle
            btn.titleLabel?.numberOfLines = 1
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.titleLabel?.minimumScaleFactor = 0.8
            btn.addAction(UIAction { [weak self] _ in
                self?.selectTab(item)
            }, for: .touchUpInside)
            tabButtons[item] = btn
            tabPillStack.addArrangedSubview(btn)
        }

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

            capsule.leadingAnchor.constraint(equalTo: barWrap.leadingAnchor, constant: 14),
            capsule.trailingAnchor.constraint(equalTo: barWrap.trailingAnchor, constant: -14),
            capsule.topAnchor.constraint(equalTo: barWrap.topAnchor, constant: 4),
            capsule.bottomAnchor.constraint(equalTo: barWrap.bottomAnchor, constant: -6),
            capsule.heightAnchor.constraint(equalToConstant: 46),

            tabPillStack.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: 4),
            tabPillStack.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -4),
            tabPillStack.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 3),
            tabPillStack.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -3),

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
        updateTabButtons(animated: false)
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
        updateTabButtons(animated: true)
        syncSession()
    }

    private func updateTabButtons(animated: Bool) {
        let apply = {
            for item in SectionTab.allCases {
                guard let btn = self.tabButtons[item] else { continue }
                let selected = (item == self.selectedTab)
                let symCfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: selected ? .semibold : .regular)
                var cfg = selected ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.plain()
                cfg.image = UIImage(systemName: item.systemImage, withConfiguration: symCfg)
                cfg.imagePlacement = .top
                cfg.imagePadding = 2
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2)
                cfg.cornerStyle = .capsule
                cfg.title = item.accessibilityTitle
                if selected {
                    cfg.baseBackgroundColor = RXNativeColor.accentSolid
                    cfg.baseForegroundColor = .white
                } else {
                    cfg.baseForegroundColor = .secondaryLabel
                }
                cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var out = incoming
                    out.font = .systemFont(ofSize: 10, weight: selected ? .semibold : .medium)
                    return out
                }
                btn.configuration = cfg
            }
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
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

// MARK: - Agents Tab (iOS 26 Liquid Glass Bento Redesign)

@MainActor
private final class MobileAgentsViewController: UIViewController {
    private enum Filter: Int { case all, ai, ops }

    private var session: MonitorSession
    private var machineID: RDMachine.ID
    private var phaseCancellable: AnyCancellable?
    private var filter: Filter = .all
    private var statuses: [ServerAgentStatus] = ServerAgentCatalog.all.map {
        ServerAgentStatus(descriptor: $0, isInstalled: false)
    }
    private var latestVersions: [String: String] = [:]
    private var hasLoaded = false
    private var loading = false

    private let scrollView = UIScrollView()
    private let refreshControl = UIRefreshControl()
    private let contentStack = UIStackView()
    private let heroCard = AgentHeroCardView()
    private let filterRow = UIStackView()
    private var filterButtons: [Filter: UIButton] = [:]
    private let sectionsStack = UIStackView()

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

        contentStack.axis = .vertical
        contentStack.spacing = 16
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        heroCard.onRefresh = { [weak self] in
            Task { await self?.refresh(forceLatest: true) }
        }
        heroCard.onUpdateAll = { [weak self] in
            self?.confirmUpdateAll()
        }

        let filterScroll = UIScrollView()
        filterScroll.showsHorizontalScrollIndicator = false
        filterScroll.clipsToBounds = false
        filterRow.axis = .horizontal
        filterRow.alignment = .center
        filterRow.spacing = 8
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        filterScroll.addSubview(filterRow)
        NSLayoutConstraint.activate([
            filterRow.leadingAnchor.constraint(equalTo: filterScroll.contentLayoutGuide.leadingAnchor),
            filterRow.trailingAnchor.constraint(equalTo: filterScroll.contentLayoutGuide.trailingAnchor),
            filterRow.topAnchor.constraint(equalTo: filterScroll.contentLayoutGuide.topAnchor),
            filterRow.bottomAnchor.constraint(equalTo: filterScroll.contentLayoutGuide.bottomAnchor),
            filterRow.heightAnchor.constraint(equalTo: filterScroll.frameLayoutGuide.heightAnchor),
        ])

        for target in [Filter.all, .ai, .ops] {
            let btn = UIButton(type: .system)
            btn.addAction(UIAction { [weak self] _ in
                guard let self, self.filter != target else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.filter = target
                self.updateFilterButtons(animated: true)
                self.rebuildSections(animated: true)
            }, for: .touchUpInside)
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            filterButtons[target] = btn
            filterRow.addArrangedSubview(btn)
        }

        sectionsStack.axis = .vertical
        sectionsStack.spacing = 20

        contentStack.addArrangedSubview(heroCard)
        contentStack.addArrangedSubview(filterScroll)
        contentStack.addArrangedSubview(sectionsStack)

        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 10),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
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
            rebuildHero()
            refreshControl.endRefreshing()
            return
        }
        loading = true
        rebuildHero()
        defer {
            loading = false
            refreshControl.endRefreshing()
            rebuildHero()
        }
        guard let output = await session.run(ServerAgentProbe.command(), timeout: 20) else {
            if !hasLoaded {
                rebuildHero(errorText: String(localized: "Could not scan agents right now."))
            }
            return
        }
        let parsed = ServerAgentProbe.parse(output)
        statuses = parsed.map { $0.withLatestVersion(latestVersions[$0.id]) }
        hasLoaded = true
        rebuildUI()

        if forceLatest || latestVersions.isEmpty {
            let installedDescriptors = statuses.filter(\.isInstalled).map(\.descriptor)
            if !installedDescriptors.isEmpty {
                let fetched = await ServerAgentLatestVersionChecker.fetchAll(for: installedDescriptors)
                latestVersions.merge(fetched) { _, new in new }
                statuses = statuses.map { $0.withLatestVersion(latestVersions[$0.id]) }
                rebuildUI()
            }
        }
    }

    private func rebuildUI() {
        rebuildHero()
        updateFilterButtons(animated: false)
        rebuildSections(animated: false)
    }

    private func rebuildHero(errorText: String? = nil) {
        let installed = statuses.filter(\.isInstalled)
        let updatesCount = installed.filter(\.hasUpdate).count
        let host = session.status.system.hostname
        let osName = session.status.system.releaseName
        let hostLine: String
        if let errorText {
            hostLine = errorText
        } else if !hasLoaded {
            hostLine = session.phase == .connected
                ? String(localized: "Scanning server…")
                : String(localized: "Waiting for SSH connection…")
        } else if !host.isEmpty && !osName.isEmpty {
            hostLine = "\(host) · \(osName)"
        } else if !osName.isEmpty {
            hostLine = osName
        } else {
            hostLine = TamioStore.shared.machineGroup[machineID].name
        }

        heroCard.configure(
            installedCount: installed.count,
            totalCount: statuses.count,
            updatesCount: updatesCount,
            installedIcons: installed.prefix(4).map(\.descriptor.iconAsset),
            subtitle: hostLine,
            isScanning: loading,
            hasLoaded: hasLoaded
        )
    }

    private func updateFilterButtons(animated: Bool) {
        let aiCount = statuses.filter { $0.descriptor.category == .ai }.count
        let opsCount = statuses.filter { $0.descriptor.category == .ops }.count
        let defs: [(Filter, String, String)] = [
            (.all, "\(String(localized: "All")) · \(statuses.count)", "square.grid.2x2"),
            (.ai, "\(String(localized: "AI Agents")) · \(aiCount)", "sparkles"),
            (.ops, "\(String(localized: "Ops Agents")) · \(opsCount)", "server.rack"),
        ]
        let apply = {
            for (target, title, symbol) in defs {
                guard let btn = self.filterButtons[target] else { continue }
                let selected = (self.filter == target)
                var cfg = selected ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.rxGlass()
                cfg.title = title
                cfg.image = UIImage(
                    systemName: symbol,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: selected ? .semibold : .medium)
                )
                cfg.imagePadding = 5
                cfg.cornerStyle = .capsule
                cfg.buttonSize = .small
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
                if selected {
                    cfg.baseBackgroundColor = RXNativeColor.accentSolid
                    cfg.baseForegroundColor = .white
                } else {
                    cfg.baseForegroundColor = .label
                }
                cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var out = incoming
                    out.font = .systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
                    return out
                }
                btn.configuration = cfg
            }
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
    }

    private func rebuildSections(animated: Bool) {
        let work = {
            self.sectionsStack.arrangedSubviews.forEach {
                self.sectionsStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }

            let visibleCategories: Set<ServerAgentCategory> = switch self.filter {
            case .all: [.ai, .ops]
            case .ai: [.ai]
            case .ops: [.ops]
            }
            let filtered = self.statuses.filter { visibleCategories.contains($0.descriptor.category) }
            let installed = filtered.filter(\.isInstalled)
                .sorted { lhs, rhs in
                    if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
                    return lhs.descriptor.name.localizedStandardCompare(rhs.descriptor.name) == .orderedAscending
                }

            if !installed.isEmpty {
                let header = self.makeSectionHeader(
                    title: String(localized: "Installed"),
                    count: installed.count,
                    tint: .systemGreen
                )
                let stack = UIStackView()
                stack.axis = .vertical
                stack.spacing = 12
                stack.addArrangedSubview(header)
                for item in installed {
                    let card = AgentInstalledCardView(
                        status: item,
                        onUpdate: { [weak self] st in self?.handlePrimaryAction(st) },
                        onDocs: { desc in UIApplication.shared.open(desc.docsURL) },
                        onUninstall: { [weak self] st in self?.handleUninstall(st) }
                    )
                    stack.addArrangedSubview(card)
                }
                self.sectionsStack.addArrangedSubview(stack)
            }

            let orderedCats: [ServerAgentCategory] = switch self.filter {
            case .all: [.ai, .ops]
            case .ai: [.ai]
            case .ops: [.ops]
            }
            for category in orderedCats {
                let available = filtered.filter { !$0.isInstalled && $0.descriptor.category == category }
                    .sorted { $0.descriptor.name.localizedStandardCompare($1.descriptor.name) == .orderedAscending }
                guard !available.isEmpty else { continue }

                let sectionTitle = installed.isEmpty
                    ? category.title
                    : "\(String(localized: "Available")) · \(category.title)"
                let sectionStack = UIStackView()
                sectionStack.axis = .vertical
                sectionStack.spacing = 12
                sectionStack.addArrangedSubview(self.makeSectionHeader(
                    title: sectionTitle,
                    count: available.count,
                    tint: category == .ai ? RXNativeColor.accent : .systemBlue
                ))

                var idx = 0
                while idx < available.count {
                    if idx + 1 < available.count {
                        let pairRow = UIStackView(arrangedSubviews: [
                            AgentBentoCardView(
                                status: available[idx],
                                compact: true,
                                onInstall: { [weak self] st in self?.handlePrimaryAction(st) },
                                onDocs: { desc in UIApplication.shared.open(desc.docsURL) }
                            ),
                            AgentBentoCardView(
                                status: available[idx + 1],
                                compact: true,
                                onInstall: { [weak self] st in self?.handlePrimaryAction(st) },
                                onDocs: { desc in UIApplication.shared.open(desc.docsURL) }
                            ),
                        ])
                        pairRow.axis = .horizontal
                        pairRow.spacing = 12
                        pairRow.distribution = .fillEqually
                        pairRow.alignment = .fill
                        sectionStack.addArrangedSubview(pairRow)
                        idx += 2
                    } else {
                        let wideCard = AgentBentoCardView(
                            status: available[idx],
                            compact: false,
                            onInstall: { [weak self] st in self?.handlePrimaryAction(st) },
                            onDocs: { desc in UIApplication.shared.open(desc.docsURL) }
                        )
                        sectionStack.addArrangedSubview(wideCard)
                        idx += 1
                    }
                }
                self.sectionsStack.addArrangedSubview(sectionStack)
            }
        }

        if animated {
            UIView.transition(with: sectionsStack, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: work)
        } else {
            work()
        }
    }

    private func makeSectionHeader(title: String, count: Int, tint: UIColor) -> UIView {
        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 15, weight: .bold)
        lbl.textColor = .label

        let countPill = UILabel()
        countPill.text = "\(count)"
        countPill.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        countPill.textColor = tint
        countPill.backgroundColor = tint.withAlphaComponent(0.14)
        countPill.textAlignment = .center
        countPill.layer.cornerRadius = 9
        countPill.layer.masksToBounds = true
        countPill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            countPill.heightAnchor.constraint(equalToConstant: 18),
            countPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
        ])

        let row = UIStackView(arrangedSubviews: [lbl, countPill, UIView()])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        row.layoutMargins = UIEdgeInsets(top: 2, left: 4, bottom: 0, right: 4)
        row.isLayoutMarginsRelativeArrangement = true
        return row
    }

    private func confirmUpdateAll() {
        let upgradable = statuses.filter(\.hasUpdate)
        guard !upgradable.isEmpty else { return }
        let machineName = TamioStore.shared.machineGroup[machineID].name
        let names = upgradable.map(\.descriptor.name).joined(separator: ", ")
        confirmCommand(
            title: String(localized: "Update \(upgradable.count) agents on \(machineName)?"),
            message: String(localized: "This opens a new SSH terminal session and updates: \(names)."),
            command: upgradable.map(\.updateCommand).joined(separator: " && ")
        )
    }

    private func handlePrimaryAction(_ status: ServerAgentStatus) {
        let desc = status.descriptor
        let machineName = TamioStore.shared.machineGroup[machineID].name
        if status.isInstalled {
            var message = String(localized: "This opens a new SSH terminal session and runs the update command matching how this agent was installed.")
            if let note = desc.installNote { message += "\n\n\(note)" }
            confirmCommand(
                title: String(localized: "Update \(desc.name) on \(machineName)?"),
                message: message,
                command: status.updateCommand
            )
        } else {
            var message = String(localized: "This opens a new SSH terminal session and runs the official install command.")
            if let note = desc.installNote { message += "\n\n\(note)" }
            confirmCommand(
                title: String(localized: "Install \(desc.name) on \(machineName)?"),
                message: message,
                command: desc.installCommand
            )
        }
    }

    private func handleUninstall(_ status: ServerAgentStatus) {
        guard let cmd = status.uninstallCommand else { return }
        let machineName = TamioStore.shared.machineGroup[machineID].name
        confirmCommand(
            title: String(localized: "Uninstall \(status.descriptor.name) from \(machineName)?"),
            message: String(localized: "This opens a new SSH terminal session and runs the uninstall command so you can review output."),
            command: cmd
        )
    }

    private func confirmCommand(title: String, message: String, command: String) {
        let alert = UIAlertController(
            title: title,
            message: "\(message)\n\n\(command)",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Run in Terminal"), style: .default) { [weak self] _ in
            guard let self else { return }
            TerminalManager.shared.begin(for: self.machineID, running: command)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Copy Command"), style: .default) { _ in
            UIPasteboard.general.string = command
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }
}

@MainActor
private func applyAgentCardSurface(_ view: UIView, radius: CGFloat, traitCollection: UITraitCollection) {
    let isDark = traitCollection.userInterfaceStyle == .dark
    view.backgroundColor = .secondarySystemGroupedBackground
    view.layer.cornerRadius = radius
    view.layer.cornerCurve = .continuous
    view.layer.borderWidth = isDark ? 0.6 : 0.5
    view.layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.10) : UIColor.black.withAlphaComponent(0.06)).cgColor
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = isDark ? 0.0 : 0.045
    view.layer.shadowRadius = 10
    view.layer.shadowOffset = CGSize(width: 0, height: 3)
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
private func makeAgentPill(_ text: String, color: UIColor, monospaced: Bool = false) -> UIView {
    let wrap = UIView()
    wrap.backgroundColor = color.withAlphaComponent(0.14)
    wrap.layer.cornerRadius = 7
    wrap.layer.cornerCurve = .continuous
    wrap.setContentHuggingPriority(.required, for: .horizontal)
    wrap.setContentCompressionResistancePriority(.required, for: .horizontal)
    let lbl = UILabel()
    lbl.text = text
    lbl.font = monospaced
        ? .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        : .systemFont(ofSize: 10.5, weight: .semibold)
    lbl.textColor = color
    lbl.setContentHuggingPriority(.required, for: .horizontal)
    lbl.setContentCompressionResistancePriority(.required, for: .horizontal)
    lbl.translatesAutoresizingMaskIntoConstraints = false
    wrap.addSubview(lbl)
    NSLayoutConstraint.activate([
        lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 7),
        lbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -7),
        lbl.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2.5),
        lbl.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2.5),
    ])
    return wrap
}

private final class AgentHeroCardView: UIView {
    var onRefresh: (() -> Void)?
    var onUpdateAll: (() -> Void)?

    private let gradient = CAGradientLayer()
    private let statusDot = UIView()
    private let eyebrowLabel = UILabel()
    private let countLabel = UILabel()
    private let statusPill = UILabel()
    private let subtitleLabel = UILabel()
    private let iconStackView = UIStackView()
    private let refreshButton = UIButton(type: .system)
    private let updateAllButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var updatesCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 26
        layer.cornerCurve = .continuous
        clipsToBounds = false
        gradient.cornerRadius = 26
        gradient.cornerCurve = .continuous
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)

        statusDot.layer.cornerRadius = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
        ])

        eyebrowLabel.text = String(localized: "Agents")
        eyebrowLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        eyebrowLabel.textColor = .secondaryLabel

        let eyebrowRow = UIStackView(arrangedSubviews: [statusDot, eyebrowLabel])
        eyebrowRow.alignment = .center
        eyebrowRow.spacing = 6

        countLabel.font = .monospacedDigitSystemFont(ofSize: 32, weight: .bold)
        countLabel.textColor = .label

        statusPill.font = .systemFont(ofSize: 11, weight: .semibold)
        statusPill.layer.cornerRadius = 8
        statusPill.layer.cornerCurve = .continuous
        statusPill.layer.masksToBounds = true
        statusPill.setContentHuggingPriority(.required, for: .horizontal)

        let kpiRow = UIStackView(arrangedSubviews: [countLabel, statusPill, UIView()])
        kpiRow.alignment = .center
        kpiRow.spacing = 8

        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0

        let leftCol = UIStackView(arrangedSubviews: [eyebrowRow, kpiRow, subtitleLabel])
        leftCol.axis = .vertical
        leftCol.spacing = 4

        iconStackView.axis = .horizontal
        iconStackView.spacing = -10
        iconStackView.alignment = .center
        iconStackView.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [leftCol, iconStackView])
        topRow.alignment = .center
        topRow.spacing = 12

        refreshButton.addAction(UIAction { [weak self] _ in self?.onRefresh?() }, for: .touchUpInside)
        updateAllButton.addAction(UIAction { [weak self] _ in self?.onUpdateAll?() }, for: .touchUpInside)

        spinner.hidesWhenStopped = true

        let btnRow = UIStackView(arrangedSubviews: [updateAllButton, refreshButton, spinner, UIView()])
        btnRow.alignment = .center
        btnRow.spacing = 8

        let root = UIStackView(arrangedSubviews: [topRow, btnRow])
        root.axis = .vertical
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updatePalette()
        }
        updatePalette()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }

    private func updatePalette() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let accent: UIColor = updatesCount > 0 ? RXNativeColor.accent : .systemGreen
        if isDark {
            gradient.colors = [
                accent.withAlphaComponent(0.18).cgColor,
                UIColor.secondarySystemGroupedBackground.withAlphaComponent(0.96).cgColor,
                UIColor.secondarySystemGroupedBackground.cgColor,
            ]
            gradient.locations = [0.0, 0.52, 1.0]
            layer.borderWidth = 0.7
            layer.borderColor = accent.withAlphaComponent(0.28).cgColor
            layer.shadowOpacity = 0
        } else {
            gradient.colors = [
                accent.withAlphaComponent(0.09).cgColor,
                accent.withAlphaComponent(0.025).cgColor,
                UIColor.white.cgColor,
            ]
            gradient.locations = [0.0, 0.45, 1.0]
            layer.borderWidth = 0.6
            layer.borderColor = accent.withAlphaComponent(0.18).cgColor
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.05
            layer.shadowRadius = 14
            layer.shadowOffset = CGSize(width: 0, height: 5)
        }
    }

    func configure(
        installedCount: Int,
        totalCount: Int,
        updatesCount: Int,
        installedIcons: [String],
        subtitle: String,
        isScanning: Bool,
        hasLoaded: Bool
    ) {
        self.updatesCount = updatesCount
        countLabel.text = "\(installedCount)"
        subtitleLabel.text = subtitle

        let badgeColor: UIColor
        if !hasLoaded {
            badgeColor = .systemOrange
            statusPill.text = "  \(isScanning ? String(localized: "Scanning server…") : String(localized: "Waiting for SSH connection…"))  "
            statusPill.isHidden = true
        } else if updatesCount > 0 {
            badgeColor = RXNativeColor.accent
            statusPill.text = "  \(String(localized: "\(installedCount) installed · \(updatesCount) update available"))  "
            statusPill.isHidden = false
        } else {
            badgeColor = .systemGreen
            statusPill.text = "  \(String(localized: "Installed")) / \(totalCount)  "
            statusPill.isHidden = false
        }
        statusDot.backgroundColor = hasLoaded ? badgeColor : .systemOrange
        statusPill.textColor = badgeColor
        statusPill.backgroundColor = badgeColor.withAlphaComponent(0.14)

        iconStackView.arrangedSubviews.forEach {
            iconStackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        if installedIcons.isEmpty {
            let placeholder = UIView()
            placeholder.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.14)
            placeholder.layer.cornerRadius = 12
            placeholder.layer.cornerCurve = .continuous
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            let iv = UIImageView(image: UIImage(systemName: "sparkles"))
            iv.tintColor = RXNativeColor.accent
            iv.contentMode = .scaleAspectFit
            iv.translatesAutoresizingMaskIntoConstraints = false
            placeholder.addSubview(iv)
            NSLayoutConstraint.activate([
                placeholder.widthAnchor.constraint(equalToConstant: 42),
                placeholder.heightAnchor.constraint(equalToConstant: 42),
                iv.centerXAnchor.constraint(equalTo: placeholder.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: placeholder.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 20),
                iv.heightAnchor.constraint(equalToConstant: 20),
            ])
            iconStackView.addArrangedSubview(placeholder)
        } else {
            let isDark = traitCollection.userInterfaceStyle == .dark
            for asset in installedIcons {
                let wrap = UIView()
                wrap.backgroundColor = isDark ? UIColor(white: 0.14, alpha: 1) : .white
                wrap.layer.cornerRadius = 12
                wrap.layer.cornerCurve = .continuous
                wrap.layer.borderWidth = isDark ? 1.25 : 2
                wrap.layer.borderColor = (isDark ? UIColor(white: 1, alpha: 0.18) : UIColor.white).cgColor
                wrap.layer.shadowColor = UIColor.black.cgColor
                wrap.layer.shadowOpacity = isDark ? 0.25 : 0.08
                wrap.layer.shadowRadius = 4
                wrap.layer.shadowOffset = CGSize(width: 0, height: 1)
                let icon = makeAgentIconBox(asset: asset, size: 34, radius: 9)
                wrap.addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 2),
                    icon.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -2),
                    icon.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2),
                    icon.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
                ])
                iconStackView.addArrangedSubview(wrap)
            }
        }

        var rCfg = UIButton.Configuration.rxGlass()
        rCfg.title = String(localized: "Refresh")
        rCfg.image = UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        rCfg.imagePadding = 5
        rCfg.buttonSize = .small
        rCfg.cornerStyle = .capsule
        rCfg.baseForegroundColor = .label
        refreshButton.configuration = rCfg
        refreshButton.isEnabled = !isScanning

        if isScanning { spinner.startAnimating() } else { spinner.stopAnimating() }

        updateAllButton.isHidden = updatesCount == 0
        if updatesCount > 0 {
            var uCfg = UIButton.Configuration.rxProminentGlass()
            uCfg.title = String(localized: "Update All (\(updatesCount))")
            uCfg.image = UIImage(systemName: "arrow.up.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            uCfg.imagePadding = 5
            uCfg.buttonSize = .small
            uCfg.cornerStyle = .capsule
            uCfg.baseBackgroundColor = RXNativeColor.accentSolid
            uCfg.baseForegroundColor = .white
            updateAllButton.configuration = uCfg
        }

        updatePalette()
    }
}

private final class AgentInstalledCardView: UIView {
    private let status: ServerAgentStatus
    private let onUpdate: (ServerAgentStatus) -> Void
    private let onDocs: (ServerAgentDescriptor) -> Void
    private let onUninstall: (ServerAgentStatus) -> Void
    private let pathBtn = UIButton(type: .system)

    init(
        status: ServerAgentStatus,
        onUpdate: @escaping (ServerAgentStatus) -> Void,
        onDocs: @escaping (ServerAgentDescriptor) -> Void,
        onUninstall: @escaping (ServerAgentStatus) -> Void
    ) {
        self.status = status
        self.onUpdate = onUpdate
        self.onDocs = onDocs
        self.onUninstall = onUninstall
        super.init(frame: .zero)
        setupUI()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            applyAgentCardSurface(self, radius: 22, traitCollection: self.traitCollection)
        }
        applyAgentCardSurface(self, radius: 22, traitCollection: traitCollection)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        let desc = status.descriptor
        let icon = makeAgentIconBox(asset: desc.iconAsset, size: 46, radius: 13)

        let nameLabel = UILabel()
        nameLabel.text = desc.name
        nameLabel.font = .systemFont(ofSize: 16, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [nameLabel])
        titleRow.alignment = .center
        titleRow.spacing = 7
        if let ver = status.version {
            let verText: String = if status.hasUpdate, let latest = status.latestVersion {
                "v\(ver) → v\(latest)"
            } else {
                ver.hasPrefix("v") ? ver : "v\(ver)"
            }
            titleRow.addArrangedSubview(makeAgentPill(verText, color: status.hasUpdate ? RXNativeColor.accent : .systemGreen, monospaced: true))
        }
        titleRow.addArrangedSubview(UIView())

        let metaRow = UIStackView()
        metaRow.alignment = .center
        metaRow.spacing = 6
        if let method = status.installMethod {
            metaRow.addArrangedSubview(makeAgentPill(method.title, color: .secondaryLabel))
        }
        if status.offPath {
            metaRow.addArrangedSubview(makeAgentPill(String(localized: "Off PATH"), color: .systemOrange))
        }
        metaRow.addArrangedSubview(UIView())

        let headText = UIStackView(arrangedSubviews: [titleRow, metaRow])
        headText.axis = .vertical
        headText.spacing = 5

        let headRow = UIStackView(arrangedSubviews: [icon, headText])
        headRow.alignment = .center
        headRow.spacing = 12

        let summaryLabel = UILabel()
        summaryLabel.text = desc.summary
        summaryLabel.font = .preferredFont(forTextStyle: .footnote)
        summaryLabel.textColor = .secondaryLabel
        summaryLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [headRow, summaryLabel])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let loc = status.locationLine {
            var pCfg = UIButton.Configuration.filled()
            pCfg.baseBackgroundColor = .tertiarySystemFill
            pCfg.baseForegroundColor = .secondaryLabel
            pCfg.cornerStyle = .medium
            pCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 9, bottom: 6, trailing: 9)
            pCfg.title = loc
            pCfg.image = UIImage(systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium))
            pCfg.imagePlacement = .trailing
            pCfg.imagePadding = 6
            pCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                return out
            }
            pathBtn.configuration = pCfg
            pathBtn.contentHorizontalAlignment = .fill
            pathBtn.titleLabel?.numberOfLines = 0
            pathBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                UIPasteboard.general.string = loc
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                var flash = self.pathBtn.configuration
                flash?.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
                flash?.baseForegroundColor = .systemGreen
                self.pathBtn.configuration = flash
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    self?.pathBtn.configuration = pCfg
                }
            }, for: .touchUpInside)
            stack.addArrangedSubview(pathBtn)
        }

        let divider = UIView()
        divider.backgroundColor = .separator.withAlphaComponent(0.45)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        stack.addArrangedSubview(divider)

        var docsCfg = UIButton.Configuration.rxGlass()
        docsCfg.image = UIImage(systemName: "arrow.up.right.square", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        docsCfg.buttonSize = .small
        docsCfg.cornerStyle = .capsule
        docsCfg.baseForegroundColor = .secondaryLabel
        let docsBtn = UIButton(configuration: docsCfg)
        docsBtn.accessibilityLabel = String(localized: "Open Documentation")
        docsBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onDocs(self.status.descriptor)
        }, for: .touchUpInside)

        let footer = UIStackView(arrangedSubviews: [docsBtn])
        footer.alignment = .center
        footer.spacing = 8

        if status.uninstallCommand != nil {
            var rmCfg = UIButton.Configuration.rxGlass()
            rmCfg.image = UIImage(systemName: "trash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
            rmCfg.buttonSize = .small
            rmCfg.cornerStyle = .capsule
            rmCfg.baseForegroundColor = .systemRed
            let rmBtn = UIButton(configuration: rmCfg)
            rmBtn.accessibilityLabel = String(localized: "Uninstall")
            rmBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onUninstall(self.status)
            }, for: .touchUpInside)
            footer.addArrangedSubview(rmBtn)
        }

        footer.addArrangedSubview(UIView())

        var upCfg = status.hasUpdate ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.rxGlass()
        upCfg.title = String(localized: "Update")
        upCfg.image = UIImage(
            systemName: status.hasUpdate ? "arrow.up.circle.fill" : "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        )
        upCfg.imagePadding = 5
        upCfg.buttonSize = .small
        upCfg.cornerStyle = .capsule
        if status.hasUpdate {
            upCfg.baseBackgroundColor = RXNativeColor.accentSolid
            upCfg.baseForegroundColor = .white
        } else {
            upCfg.baseForegroundColor = .label
        }
        let upBtn = UIButton(configuration: upCfg)
        upBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onUpdate(self.status)
        }, for: .touchUpInside)
        footer.addArrangedSubview(upBtn)

        stack.addArrangedSubview(footer)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13),
        ])
    }
}

private final class AgentBentoCardView: UIView {
    private let status: ServerAgentStatus
    private let compact: Bool
    private let onInstall: (ServerAgentStatus) -> Void
    private let onDocs: (ServerAgentDescriptor) -> Void

    init(
        status: ServerAgentStatus,
        compact: Bool,
        onInstall: @escaping (ServerAgentStatus) -> Void,
        onDocs: @escaping (ServerAgentDescriptor) -> Void
    ) {
        self.status = status
        self.compact = compact
        self.onInstall = onInstall
        self.onDocs = onDocs
        super.init(frame: .zero)
        setupUI()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            applyAgentCardSurface(self, radius: 22, traitCollection: self.traitCollection)
        }
        applyAgentCardSurface(self, radius: 22, traitCollection: traitCollection)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        let desc = status.descriptor
        let icon = makeAgentIconBox(asset: desc.iconAsset, size: 42, radius: 12)

        var docsCfg = UIButton.Configuration.rxGlass()
        docsCfg.image = UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        docsCfg.buttonSize = .mini
        docsCfg.cornerStyle = .capsule
        docsCfg.baseForegroundColor = .secondaryLabel
        let docsBtn = UIButton(configuration: docsCfg)
        docsBtn.accessibilityLabel = String(localized: "Open Documentation")
        docsBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            docsBtn.widthAnchor.constraint(equalToConstant: 28),
            docsBtn.heightAnchor.constraint(equalToConstant: 28),
        ])
        docsBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onDocs(self.status.descriptor)
        }, for: .touchUpInside)

        let nameLabel = UILabel()
        nameLabel.text = desc.name
        nameLabel.font = .systemFont(ofSize: 15, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 0

        let summaryLabel = UILabel()
        summaryLabel.text = desc.summary
        summaryLabel.font = .systemFont(ofSize: 12, weight: .regular)
        summaryLabel.textColor = .secondaryLabel
        summaryLabel.numberOfLines = 0

        var installCfg = UIButton.Configuration.rxProminentGlass()
        installCfg.title = String(localized: "Install")
        installCfg.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        installCfg.imagePadding = 5
        installCfg.buttonSize = .small
        installCfg.cornerStyle = .capsule
        installCfg.baseBackgroundColor = RXNativeColor.accentSolid
        installCfg.baseForegroundColor = .white
        let installBtn = UIButton(configuration: installCfg)
        installBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onInstall(self.status)
        }, for: .touchUpInside)

        let root = UIStackView()
        root.translatesAutoresizingMaskIntoConstraints = false

        if compact {
            let topRow = UIStackView(arrangedSubviews: [icon, UIView(), docsBtn])
            topRow.alignment = .top

            let textCol = UIStackView(arrangedSubviews: [nameLabel, summaryLabel])
            textCol.axis = .vertical
            textCol.spacing = 3

            if let note = desc.installNote {
                let noteLabel = UILabel()
                noteLabel.text = note
                noteLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
                noteLabel.textColor = UIColor.secondaryLabel.withAlphaComponent(0.78)
                noteLabel.numberOfLines = 0
                textCol.addArrangedSubview(noteLabel)
            }

            let flexSpacer = UIView()
            flexSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)

            root.axis = .vertical
            root.spacing = 10
            root.addArrangedSubview(topRow)
            root.addArrangedSubview(textCol)
            root.addArrangedSubview(flexSpacer)
            root.addArrangedSubview(installBtn)
        } else {
            let textCol = UIStackView(arrangedSubviews: [nameLabel, summaryLabel])
            textCol.axis = .vertical
            textCol.spacing = 2
            if let note = desc.installNote {
                let noteLabel = UILabel()
                noteLabel.text = note
                noteLabel.font = .systemFont(ofSize: 11, weight: .regular)
                noteLabel.textColor = .tertiaryLabel
                noteLabel.numberOfLines = 0
                textCol.addArrangedSubview(noteLabel)
            }
            installBtn.setContentHuggingPriority(.required, for: .horizontal)
            installBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

            let actions = UIStackView(arrangedSubviews: [docsBtn, installBtn])
            actions.alignment = .center
            actions.spacing = 8

            root.axis = .horizontal
            root.alignment = .center
            root.spacing = 12
            root.addArrangedSubview(icon)
            root.addArrangedSubview(textCol)
            root.addArrangedSubview(actions)
        }

        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let desc = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: desc, size: pointSize)
    }
}
