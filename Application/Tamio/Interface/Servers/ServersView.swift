//
//  ServersView.swift
//  Tamio (macOS)
//
//  Pure AppKit Bento Redesign of the Servers page:
//  - Kinetic Fleet Hero Header: drifting health aurora gradient, double-ring
//    sonar pulse dot, rolling online counter, animated segmented health bar
//    with glass sheen sweep, 3-up tinted stat tiles, and spring-sliding group
//    filter bar
//  - Adaptive `NSCollectionView` Bento server cards (1/2/3 columns) with
//    44pt squircle avatar + ringed status dot, wrapped name/endpoint/note,
//    inline animated CPU/MEM/DISK pill gauges, live Net ↑↓ readout, and
//    integrated one-tap Terminal / Files / Monitor footer buttons
//  - Persisted Cards / Table density switcher keeping the full virtualized
//    `NSTableView` available for dense row workflows
//

import AppKit
import Combine
import MachineStatusView
import QuartzCore
import SwiftUI
import TamioDesign
import TamioModule

struct ServersView: View {
    var body: some View {
        ServersViewBridge()
            .ignoresSafeArea(edges: [.bottom, .horizontal])
    }
}

private struct ServersViewBridge: NSViewControllerRepresentable {
    func makeNSViewController(context _: Context) -> ServersViewController {
        ServersViewController()
    }

    func updateNSViewController(_: ServersViewController, context _: Context) {}
}

private enum MacServersDisplayMode: String {
    case cards
    case table
    static let storageKey = "sb.moe.tamio.macServersDisplayMode"
}

// MARK: - Pure AppKit Servers Page

@MainActor
final class ServersViewController: NSViewController,
    NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout,
    NSSearchFieldDelegate, NSMenuDelegate
{
    private let store = TamioStore.shared
    private let live = LiveStatusCenter.shared
    private var cancellables = Set<AnyCancellable>()
    private var sessionCancellables: [RDMachine.ID: AnyCancellable] = [:]

    private var searchText = ""
    private var selectedGroup: String?
    private var allGroups: [String] = []
    private var machines: [RDMachine] = []
    private var sections: [(group: String, machines: [RDMachine])] = []
    private var selectedCardID: RDMachine.ID?
    private var lastCardLayoutWidth: CGFloat = 0
    private var hasPlayedEntrance = false
    private var reloadScheduled = false
    private var lastSessionIDs = Set<RDMachine.ID>()
    private var displayMode: MacServersDisplayMode = {
        let raw = UserDefaults.standard.string(forKey: MacServersDisplayMode.storageKey) ?? MacServersDisplayMode.cards.rawValue
        return MacServersDisplayMode(rawValue: raw) ?? .cards
    }()

    private let titleLabel = NSTextField(labelWithString: String(localized: "Servers"))
    private let redactionBanner = NSView()
    private let redactionBannerLabel = NSTextField(labelWithString: "")
    private let searchField = NSSearchField()
    private let importButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let redactButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let openTerminalsButton = RXNativeButton(title: String(localized: "Open Terminals…"), style: .secondary, size: .regular)
    private let newServerButton = RXNativeButton(title: String(localized: "New Server"), style: .primary, size: .regular, systemImage: "plus")

    private let heroView = MacServersHeroView()

    // Cards mode
    private let cardsScrollView = NSScrollView()
    private let flowLayout = NSCollectionViewFlowLayout()
    private let collectionView = MacServersCollectionView()

    // Table mode (preserved intact)
    private let tableCardView = RXNativeCardView()
    private let tableScrollView = NSScrollView()
    private let tableView = NSTableView()

    // Empty state
    private let emptyCard = RXNativeCardView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptySubtitle = NSTextField(wrappingLabelWithString: "")
    private let emptyAction = RXNativeButton(title: String(localized: "New Server"), style: .primary, size: .regular, systemImage: "plus")

    private let contentContainer = NSView()
    private let headerStack = NSStackView()
    private var heroTopConstraint: NSLayoutConstraint?
    private var bannerTopToHeader: NSLayoutConstraint?
    private var bannerTopToHero: NSLayoutConstraint?
    private var contentTopToHeader: NSLayoutConstraint?
    private var contentTopToHero: NSLayoutConstraint?
    private var contentTopToBanner: NSLayoutConstraint?

    private static let cardItemID = NSUserInterfaceItemIdentifier("macServerBentoCard")
    private static let groupHeaderID = NSUserInterfaceItemIdentifier("macServerGroupHeader")

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        setupUI()
        bindData()
        reloadData()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        updateColors()
        syncSessionObservers()
        refreshHeroMetrics()
        heroView.setAnimationsActive(true)
        updateCardItemSize(for: cardsScrollView.contentSize.width)
        if !hasPlayedEntrance, displayMode == .cards {
            hasPlayedEntrance = true
            animateVisibleCards()
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        sessionCancellables.removeAll()
        heroView.setAnimationsActive(false)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if displayMode == .cards {
            updateCardItemSize(for: cardsScrollView.contentSize.width)
        }
    }

    private func setupUI() {
        titleLabel.font = RXNativeFont.pageTitle
        titleLabel.textColor = RXNativeColor.ink

        searchField.placeholderString = String(localized: "Search servers")
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 210).isActive = true

        importButton.addItem(withTitle: String(localized: "Import…"))
        let sshItem = NSMenuItem(title: String(localized: "From SSH Config (~/.ssh/config)…"), action: #selector(onImportSSHConfig), keyEquivalent: "")
        sshItem.target = self
        importButton.menu?.addItem(sshItem)
        let thirdPartyItem = NSMenuItem(title: String(localized: "From Other Clients (Xshell, WindTerm, FinalShell, Termius, CSV)…"), action: #selector(onImportThirdParty), keyEquivalent: "")
        thirdPartyItem.target = self
        importButton.menu?.addItem(thirdPartyItem)

        redactButton.addItem(withTitle: String(localized: "Privacy"))
        for (title, level) in [
            (String(localized: "Show Everything"), RDMachine.RedactedLevel.none),
            (String(localized: "Hide Addresses"), RDMachine.RedactedLevel.sensitive),
            (String(localized: "Hide Names and Addresses"), RDMachine.RedactedLevel.all),
        ] {
            let item = NSMenuItem(title: title, action: #selector(onSetRedaction(_:)), keyEquivalent: "")
            item.tag = level.rawValue
            item.target = self
            redactButton.menu?.addItem(item)
        }

        openTerminalsButton.target = self
        openTerminalsButton.action = #selector(onOpenTerminals)

        newServerButton.keyEquivalent = "n"
        newServerButton.keyEquivalentModifierMask = [.command]
        newServerButton.target = self
        newServerButton.action = #selector(onNewServer)

        headerStack.setViews([titleLabel, NSView(), searchField, importButton, redactButton, openTerminalsButton, newServerButton], in: .leading)
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        heroView.translatesAutoresizingMaskIntoConstraints = false
        heroView.onSelectGroup = { [weak self] group in
            guard let self else { return }
            self.selectedGroup = group
            self.reloadData(animateCards: true)
        }
        heroView.onChangeMode = { [weak self] mode in
            guard let self, mode != self.displayMode else { return }
            self.displayMode = mode
            UserDefaults.standard.set(mode.rawValue, forKey: MacServersDisplayMode.storageKey)
            self.applyDisplayModeVisibility()
            self.refreshHeroMetrics()
            if mode == .cards {
                self.updateCardItemSize(for: self.cardsScrollView.contentSize.width)
                self.collectionView.reloadData()
                self.animateVisibleCards()
            } else {
                self.tableView.reloadData()
            }
        }

        redactionBanner.wantsLayer = true
        redactionBanner.layer?.cornerRadius = 10
        redactionBanner.layer?.cornerCurve = .continuous
        redactionBanner.translatesAutoresizingMaskIntoConstraints = false
        redactionBannerLabel.font = RXNativeFont.caption
        redactionBannerLabel.textColor = RXNativeColor.warning
        redactionBannerLabel.lineBreakMode = .byWordWrapping
        redactionBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        redactionBanner.addSubview(redactionBannerLabel)
        NSLayoutConstraint.activate([
            redactionBannerLabel.leadingAnchor.constraint(equalTo: redactionBanner.leadingAnchor, constant: 12),
            redactionBannerLabel.trailingAnchor.constraint(equalTo: redactionBanner.trailingAnchor, constant: -12),
            redactionBannerLabel.topAnchor.constraint(equalTo: redactionBanner.topAnchor, constant: 7),
            redactionBannerLabel.bottomAnchor.constraint(equalTo: redactionBanner.bottomAnchor, constant: -7),
        ])

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        setupCardsGrid()
        setupTable()
        setupEmptyState()

        view.addSubview(headerStack)
        view.addSubview(heroView)
        view.addSubview(redactionBanner)
        view.addSubview(contentContainer)

        let heroTop = heroView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12)
        let bannerToHeader = redactionBanner.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12)
        let bannerToHero = redactionBanner.topAnchor.constraint(equalTo: heroView.bottomAnchor, constant: 10)
        let contentToHeader = contentContainer.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12)
        let contentToHero = contentContainer.topAnchor.constraint(equalTo: heroView.bottomAnchor, constant: 12)
        let contentToBanner = contentContainer.topAnchor.constraint(equalTo: redactionBanner.bottomAnchor, constant: 12)
        heroTopConstraint = heroTop
        bannerTopToHeader = bannerToHeader
        bannerTopToHero = bannerToHero
        contentTopToHeader = contentToHeader
        contentTopToHero = contentToHero
        contentTopToBanner = contentToBanner

        NSLayoutConstraint.activate([
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),
            headerStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            headerStack.heightAnchor.constraint(equalToConstant: 36),

            heroView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            heroView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),

            redactionBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            redactionBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),

            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s6),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s6),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -RX.Space.s6),
        ])
        // Also keep explicit height on `redactionBanner` zeroed when hidden so no hidden view claims space.
        headerStack.setContentHuggingPriority(.required, for: .vertical)
        heroView.setContentHuggingPriority(.required, for: .vertical)
        contentContainer.setContentHuggingPriority(.init(1), for: .vertical)
        contentContainer.setContentCompressionResistancePriority(.init(1), for: .vertical)
        updateTopLayoutConstraints()
    }

    private func setupCardsGrid() {
        flowLayout.minimumInteritemSpacing = 12
        flowLayout.minimumLineSpacing = 12
        flowLayout.sectionInset = NSEdgeInsets(top: 6, left: 0, bottom: 18, right: 0)
        flowLayout.headerReferenceSize = NSSize(width: 200, height: 30)
        flowLayout.itemSize = NSSize(width: 320, height: 190)

        collectionView.collectionViewLayout = flowLayout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(MacServerBentoCardItem.self, forItemWithIdentifier: Self.cardItemID)
        collectionView.register(
            MacServersGroupHeaderView.self,
            forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: Self.groupHeaderID
        )
        collectionView.contextMenuProvider = { [weak self] indexPath in
            guard let self,
                  indexPath.section < self.sections.count,
                  indexPath.item < self.sections[indexPath.section].machines.count
            else { return nil }
            let id = self.sections[indexPath.section].machines[indexPath.item].id
            return self.makeContextMenu(for: id)
        }

        cardsScrollView.documentView = collectionView
        cardsScrollView.hasVerticalScroller = true
        cardsScrollView.hasHorizontalScroller = false
        cardsScrollView.autohidesScrollers = true
        cardsScrollView.drawsBackground = false
        cardsScrollView.borderType = .noBorder
        cardsScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(cardsScrollView)

        NSLayoutConstraint.activate([
            cardsScrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            cardsScrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            cardsScrollView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            cardsScrollView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private func setupTable() {
        tableCardView.translatesAutoresizingMaskIntoConstraints = false
        let columns: [(id: String, title: String, width: CGFloat, min: CGFloat)] = [
            ("name", String(localized: "Name"), 168, 120),
            ("address", String(localized: "Address"), 124, 92),
            ("identity", String(localized: "Identity"), 72, 56),
            ("cpu", String(localized: "CPU"), 52, 46),
            ("mem", String(localized: "Mem"), 52, 46),
            ("disk", String(localized: "Disk"), 52, 46),
            ("net", String(localized: "Net ↑ ↓"), 108, 86),
            ("lastUsed", String(localized: "Last used"), 68, 54),
            ("tools", String(localized: "Tools"), 188, 188),
        ]
        for col in columns {
            let tc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(col.id))
            tc.title = col.title
            tc.width = col.width
            tc.minWidth = col.min
            tc.resizingMask = (col.id == "name") ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            tableView.addTableColumn(tc)
        }

        tableView.usesAlternatingRowBackgroundColors = false
        tableView.rowHeight = 44
        tableView.style = .plain
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClickRow)
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        tableCardView.cornerRadius = RX.Radius.card
        tableCardView.translatesAutoresizingMaskIntoConstraints = false
        tableScrollView.documentView = tableView
        tableScrollView.hasVerticalScroller = true
        tableScrollView.hasHorizontalScroller = true
        tableScrollView.autohidesScrollers = true
        tableScrollView.drawsBackground = false
        tableScrollView.translatesAutoresizingMaskIntoConstraints = false
        tableCardView.addSubview(tableScrollView)
        contentContainer.addSubview(tableCardView)

        NSLayoutConstraint.activate([
            tableCardView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            tableCardView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            tableCardView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            tableCardView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            tableScrollView.leadingAnchor.constraint(equalTo: tableCardView.leadingAnchor, constant: 8),
            tableScrollView.trailingAnchor.constraint(equalTo: tableCardView.trailingAnchor, constant: -8),
            tableScrollView.topAnchor.constraint(equalTo: tableCardView.topAnchor, constant: 8),
            tableScrollView.bottomAnchor.constraint(equalTo: tableCardView.bottomAnchor, constant: -8),
        ])
    }

    private func setupEmptyState() {
        emptyCard.cornerRadius = RX.Radius.card
        emptyCard.translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 32, weight: .light))
        icon.contentTintColor = RXNativeColor.inkTertiary

        emptyTitle.font = RXNativeFont.sheetTitle
        emptyTitle.textColor = RXNativeColor.ink
        emptySubtitle.font = RXNativeFont.body
        emptySubtitle.textColor = RXNativeColor.inkSecondary
        emptySubtitle.alignment = .center
        emptySubtitle.maximumNumberOfLines = 2
        emptyAction.target = self
        emptyAction.action = #selector(onNewServer)

        let stack = NSStackView(views: [icon, emptyTitle, emptySubtitle, emptyAction])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        emptyCard.addSubview(stack)
        contentContainer.addSubview(emptyCard)

        NSLayoutConstraint.activate([
            emptyCard.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            emptyCard.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            emptyCard.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            emptyCard.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: emptyCard.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: emptyCard.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    private func updateTopLayoutConstraints() {
        let showHero = !heroView.isHidden
        let showBanner = !redactionBanner.isHidden
        heroTopConstraint?.isActive = showHero
        bannerTopToHeader?.isActive = showBanner && !showHero
        bannerTopToHero?.isActive = showBanner && showHero
        contentTopToBanner?.isActive = showBanner
        contentTopToHero?.isActive = !showBanner && showHero
        contentTopToHeader?.isActive = !showBanner && !showHero
    }

    private func updateColors() {
        view.layer?.backgroundColor = NSColor.clear.cgColor
        tableCardView.updateColors()
        emptyCard.updateColors()
        heroView.updateAppearance()
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            redactionBanner.layer?.backgroundColor = RXNativeColor.warning.withAlphaComponent(0.12).cgColor
        }
    }

    private func applyDisplayModeVisibility() {
        let isEmptyFiltered = machines.isEmpty
        emptyCard.isHidden = !isEmptyFiltered
        cardsScrollView.isHidden = isEmptyFiltered || displayMode != .cards
        tableCardView.isHidden = isEmptyFiltered || displayMode != .table
    }

    private func updateCardItemSize(for width: CGFloat) {
        let effective = width > 20 ? width : contentContainer.bounds.width
        guard effective > 40, abs(effective - lastCardLayoutWidth) > 1.0 else { return }
        lastCardLayoutWidth = effective
        let spacing: CGFloat = 12
        let cols: CGFloat = effective >= 1020 ? 3 : (effective >= 620 ? 2 : 1)
        let cardW = max(260, floor((effective - (cols - 1) * spacing) / cols))
        let cardH: CGFloat = store.showServerNotes ? 168 : 160
        flowLayout.minimumInteritemSpacing = spacing
        flowLayout.minimumLineSpacing = spacing
        flowLayout.itemSize = NSSize(width: cardW, height: cardH)
        flowLayout.headerReferenceSize = NSSize(width: effective, height: 30)
        flowLayout.invalidateLayout()
    }

    private func animateVisibleCards() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let ordered = collectionView.indexPathsForVisibleItems().sorted { lhs, rhs in
            if lhs.section != rhs.section { return lhs.section < rhs.section }
            return lhs.item < rhs.item
        }
        for (idx, indexPath) in ordered.prefix(15).enumerated() {
            guard let item = collectionView.item(at: indexPath) else { continue }
            let layer = item.view.layer
            layer?.opacity = 0
            layer?.transform = CATransform3DMakeTranslation(0, -12, 0)
            let delay = Double(idx) * 0.03
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let layer = item.view.layer else { return }
                let anim = CABasicAnimation(keyPath: "transform")
                anim.fromValue = CATransform3DMakeTranslation(0, -12, 0)
                anim.toValue = CATransform3DIdentity
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                let group = CAAnimationGroup()
                group.animations = [anim, fade]
                group.duration = 0.34
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.transform = CATransform3DIdentity
                layer.opacity = 1
                layer.add(group, forKey: "entrance")
            }
        }
    }

    private func scheduleReloadData() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadScheduled = false
            self.reloadData()
        }
    }

    private func bindData() {
        store.$machineGroup
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleReloadData() }
            .store(in: &cancellables)

        store.$identityGroup
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleReloadData() }
            .store(in: &cancellables)

        store.$machineRedacted
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleReloadData() }
            .store(in: &cancellables)

        store.$showServerNotes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.lastCardLayoutWidth = 0
                self.scheduleReloadData()
            }
            .store(in: &cancellables)

        live.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] sessions in
                guard let self else { return }
                let ids = Set(sessions.keys)
                let changed = ids != self.lastSessionIDs
                self.lastSessionIDs = ids
                self.syncSessionObservers()
                self.refreshHeroMetrics()
                if changed {
                    if self.displayMode == .cards {
                        self.collectionView.reloadData()
                    } else {
                        self.tableView.reloadData()
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func syncSessionObservers() {
        guard view.window != nil else { return }
        let activeIDs = Set(machines.map(\.id))
        for id in sessionCancellables.keys where !activeIDs.contains(id) {
            sessionCancellables.removeValue(forKey: id)
        }
        for id in activeIDs where sessionCancellables[id] == nil {
            let sftpChange = SFTPStatusCenter.shared.$connectedMachineIDs
                .map { $0.contains(id) }
                .removeDuplicates()
                .map { _ in () }
                .eraseToAnyPublisher()
            let combined: AnyPublisher<Void, Never>
            if let session = live.session(for: id) {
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
                    guard let self else { return }
                    self.refreshHeroMetrics()
                    if self.displayMode == .cards {
                        if let ip = self.cardIndexPath(for: id),
                           let item = self.collectionView.item(at: ip) as? MacServerBentoCardItem
                        {
                            let machine = self.sections[ip.section].machines[ip.item]
                            item.updateLive(
                                session: self.live.session(for: machine.id),
                                state: ServerLiveState.of(machine.id)
                            )
                        }
                        if let ip = self.cardIndexPath(for: id),
                           let hdr = self.collectionView.supplementaryView(
                               forElementKind: NSCollectionView.elementKindSectionHeader,
                               at: IndexPath(item: 0, section: ip.section)
                           ) as? MacServersGroupHeaderView
                        {
                            let sec = self.sections[ip.section]
                            let onlineInSec = sec.machines.filter {
                                guard let ms = self.live.session(for: $0.id) else { return false }
                                return ms.phase == .connected && ms.status.hasData
                            }.count
                            hdr.configure(name: sec.group, online: onlineInSec, total: sec.machines.count)
                        }
                    } else if let row = self.machines.firstIndex(where: { $0.id == id }) {
                        let colIndexes = IndexSet(integersIn: 3 ..< 7)
                        self.tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: colIndexes)
                    }
                }
        }
    }

    private func cardIndexPath(for id: RDMachine.ID) -> IndexPath? {
        for (sec, group) in sections.enumerated() {
            if let idx = group.machines.firstIndex(where: { $0.id == id }) {
                return IndexPath(item: idx, section: sec)
            }
        }
        return nil
    }

    private func reloadData(animateCards: Bool = false) {
        let all = store.machineGroup.machines
        allGroups = Set(all.map(\.group))
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if let selectedGroup, !allGroups.contains(selectedGroup) {
            self.selectedGroup = nil
        }

        let key = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = all.filter { machine in
            if let selectedGroup, machine.group != selectedGroup { return false }
            if !key.isEmpty { return machine.isQualifiedForSearch(text: key) }
            return true
        }
        machines = filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let groupNames = Set(filtered.map(\.group)).sorted { lhs, rhs in
            if lhs.isEmpty { return false }
            if rhs.isEmpty { return true }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        sections = groupNames.map { name in
            (name, filtered.filter { $0.group == name }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }

        if let selectedCardID, !machines.contains(where: { $0.id == selectedCardID }) {
            self.selectedCardID = nil
        }

        openTerminalsButton.isEnabled = !all.isEmpty
        heroView.isHidden = all.isEmpty
        redactionBanner.isHidden = (store.machineRedacted == .none)
        redactionBannerLabel.stringValue = store.machineRedacted.tooltip
        updateTopLayoutConstraints()

        if let menu = redactButton.menu {
            for item in menu.items where item.action == #selector(onSetRedaction(_:)) {
                item.state = (item.tag == store.machineRedacted.rawValue) ? .on : .off
            }
        }

        if all.isEmpty {
            emptyTitle.stringValue = String(localized: "No Servers Yet")
            emptySubtitle.stringValue = String(localized: "Add your first SSH server to monitor live metrics, browse SFTP files, and open Ghostty terminals.")
            emptyAction.isHidden = false
        } else if machines.isEmpty {
            emptyTitle.stringValue = String(localized: "No matches")
            emptySubtitle.stringValue = String(localized: "Try adjusting your search or selected group.")
            emptyAction.isHidden = true
        }

        applyDisplayModeVisibility()
        syncSessionObservers()
        refreshHeroMetrics()
        if displayMode == .cards {
            updateCardItemSize(for: cardsScrollView.contentSize.width)
            collectionView.reloadData()
            if animateCards {
                view.layoutSubtreeIfNeeded()
                animateVisibleCards()
            }
        } else {
            tableView.reloadData()
        }
    }

    private func refreshHeroMetrics() {
        let all = store.machineGroup.machines
        var online = 0
        var offline = 0
        var connecting = 0
        let sftpConnected = SFTPStatusCenter.shared.connectedMachineIDs
        for machine in all {
            if sftpConnected.contains(machine.id) {
                online += 1
                continue
            }
            guard let s = live.session(for: machine.id) else { continue }
            if s.phase == .connected && (s.status.hasData || s.metricsUnavailable) {
                online += 1
            } else if case .failed = s.phase {
                offline += 1
            } else if s.phase == .connecting || s.phase == .connected {
                connecting += 1
            }
        }
        let counts = Dictionary(grouping: all, by: \.group).mapValues(\.count)
        heroView.configure(
            total: all.count,
            online: online,
            connecting: connecting,
            offline: offline,
            groups: allGroups,
            groupCounts: counts,
            selectedGroup: selectedGroup,
            mode: displayMode,
            liveEnabled: live.isEnabled
        )
    }

    private func identityName(for machine: RDMachine) -> String {
        if machine.signsInWithoutCredentials { return String(localized: "None") }
        guard let raw = machine.associatedIdentity, let id = UUID(uuidString: raw) else {
            return String(localized: "Automatic")
        }
        let identity = store.identityGroup[id]
        return identity.hasCredentials || identity.usesAgent ? identity.displayName : String(localized: "Missing")
    }

    // MARK: - NSCollectionViewDataSource / Delegate

    func numberOfSections(in _: NSCollectionView) -> Int {
        sections.count
    }

    func collectionView(_: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        guard section < sections.count else { return 0 }
        return sections[section].machines.count
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> NSView {
        guard kind == NSCollectionView.elementKindSectionHeader else { return NSView() }
        let hdr = collectionView.makeSupplementaryView(
            ofKind: kind,
            withIdentifier: Self.groupHeaderID,
            for: indexPath
        ) as! MacServersGroupHeaderView
        if indexPath.section < sections.count {
            let sec = sections[indexPath.section]
            let onlineInSec = sec.machines.filter {
                guard let ms = live.session(for: $0.id) else { return false }
                return ms.phase == .connected && ms.status.hasData
            }.count
            hdr.configure(name: sec.group, online: onlineInSec, total: sec.machines.count)
        }
        return hdr
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.cardItemID, for: indexPath) as! MacServerBentoCardItem
        let machine = sections[indexPath.section].machines[indexPath.item]
        let identity = machine.associatedIdentity.flatMap(UUID.init(uuidString:)).map { store.identityGroup[$0] }
        let user = machine.loginUsername(with: identity)
        let endpoint = "\(user.isEmpty ? "" : "\(user)@")\(machine.remoteAddress)"
        let note = store.showServerNotes ? machine.trimmedComment : ""
        let port = machine.remotePort == "22" ? nil : machine.remotePort
        let groupBadge = (selectedGroup == nil && !machine.group.isEmpty) ? machine.group : nil

        item.configure(
            machine: machine,
            endpoint: endpoint,
            port: port,
            groupBadge: groupBadge,
            identityLabel: identityName(for: machine),
            note: note,
            redacted: store.machineRedacted,
            session: live.session(for: machine.id),
            state: ServerLiveState.of(machine.id),
            isSelectedCard: selectedCardID == machine.id,
            onSelectCard: { [weak self] in
                guard let self else { return }
                self.selectedCardID = machine.id
                self.refreshCardSelectionBorders()
            },
            onDoubleClick: { ServerTool.terminal.show(machine.id) },
            onTerminal: { ServerTool.terminal.show(machine.id) },
            onFiles: { ServerTool.files.show(machine.id) },
            onMonitor: { ServerTool.monitor.show(machine.id) }
        )
        return item
    }

    private func refreshCardSelectionBorders() {
        for ip in collectionView.indexPathsForVisibleItems() {
            guard let item = collectionView.item(at: ip) as? MacServerBentoCardItem,
                  ip.section < sections.count,
                  ip.item < sections[ip.section].machines.count
            else { continue }
            item.setCardSelected(sections[ip.section].machines[ip.item].id == selectedCardID)
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in _: NSTableView) -> Int { machines.count }

    func tableView(_: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < machines.count, let colID = tableColumn?.identifier.rawValue else { return nil }
        let machine = machines[row]
        let state = ServerLiveState.of(machine.id)
        let redact = store.machineRedacted

        if colID == "tools" {
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 4
            stack.alignment = .centerY
            for (tool, key, tip) in [
                (ServerTool.files, "files", String(localized: "Open Files")),
                (.monitor, "monitor", String(localized: "Open Monitor")),
                (.terminal, "terminal", String(localized: "Open Terminal")),
            ] {
                let btn = RXNativeButton(
                    title: tool.title,
                    style: key == "terminal" ? .tonal : .secondary,
                    size: .small,
                    target: self,
                    action: #selector(onToolButton(_:))
                )
                btn.toolTip = tip
                btn.identifier = NSUserInterfaceItemIdentifier("\(key)|\(machine.id.uuidString)")
                stack.addArrangedSubview(btn)
            }
            return stack
        }

        if colID == "name" {
            let cell = NSView()
            let titleText = (machine.countryFlag.map { "\($0) " } ?? "") + (redact == .all ? "••••" : machine.name)
            let nameLbl = NSTextField(labelWithString: titleText)
            nameLbl.font = RXNativeFont.bodyStrong
            nameLbl.textColor = RXNativeColor.ink
            nameLbl.lineBreakMode = .byWordWrapping
            nameLbl.maximumNumberOfLines = 1
            nameLbl.toolTip = titleText

            let release = LiveStatusCenter.shared.session(for: machine.id)?.status.system.releaseName ?? ""
            let subText = (!machine.group.isEmpty ? "[\(machine.group)] " : "") + (redact == .none ? (machine.comment.isEmpty ? release : machine.comment) : "")
            let subLbl = NSTextField(labelWithString: subText.trimmingCharacters(in: .whitespaces))
            subLbl.font = RXNativeFont.help
            subLbl.textColor = RXNativeColor.inkSecondary
            subLbl.lineBreakMode = .byWordWrapping
            subLbl.maximumNumberOfLines = 1
            subLbl.toolTip = subLbl.stringValue
            subLbl.isHidden = subLbl.stringValue.isEmpty

            let subRow = NSStackView()
            subRow.orientation = .horizontal
            subRow.alignment = .centerY
            subRow.spacing = 4
            if let img = OSLogo.platformImage(for: release) {
                let tint = OSLogo.platformTintColor(for: release)
                let badge = NSView()
                badge.wantsLayer = true
                badge.layer?.cornerRadius = 4
                badge.layer?.cornerCurve = .continuous
                badge.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
                badge.layer?.borderWidth = 0.5
                badge.layer?.borderColor = tint.withAlphaComponent(0.24).cgColor
                badge.translatesAutoresizingMaskIntoConstraints = false
                let iv = NSImageView(image: img)
                iv.imageScaling = .scaleProportionallyUpOrDown
                iv.contentTintColor = tint
                iv.translatesAutoresizingMaskIntoConstraints = false
                badge.addSubview(iv)
                badge.toolTip = release
                NSLayoutConstraint.activate([
                    badge.widthAnchor.constraint(equalToConstant: 14),
                    badge.heightAnchor.constraint(equalToConstant: 14),
                    iv.widthAnchor.constraint(equalToConstant: 9.5),
                    iv.heightAnchor.constraint(equalToConstant: 9.5),
                    iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                    iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
                ])
                subRow.addArrangedSubview(badge)
            }
            subRow.addArrangedSubview(subLbl)
            subRow.isHidden = subLbl.isHidden && subRow.arrangedSubviews.isEmpty

            let stack = NSStackView(views: [nameLbl, subRow])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 1
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        let cellID = NSUserInterfaceItemIdentifier("srv.cell.\(colID)")
        let cell: NSTableCellView
        let label: NSTextField
        if let reused = tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView,
           let tf = reused.textField
        {
            cell = reused
            label = tf
        } else {
            cell = NSTableCellView()
            cell.identifier = cellID
            label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byClipping
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.textField = label
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        switch colID {
        case "address":
            label.font = RXNativeFont.mono
            label.textColor = RXNativeColor.ink
            label.stringValue = redact != .none ? "••••:••" : machine.remoteAddress
        case "identity":
            label.font = RXNativeFont.body
            label.textColor = (machine.associatedIdentity == nil && !machine.signsInWithoutCredentials) ? RXNativeColor.inkSecondary : RXNativeColor.ink
            label.stringValue = identityName(for: machine)
        case "cpu":
            applyPercent(label, value: state.cpu)
        case "mem":
            applyPercent(label, value: state.memory)
        case "disk":
            applyPercent(label, value: state.disk)
        case "net":
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = RXNativeColor.inkSecondary
            if let tx = state.transmit, let rx = state.receive {
                label.stringValue = "↑\(ShortBytes.string(tx)) ↓\(ShortBytes.string(rx))"
            } else {
                label.stringValue = "—"
            }
        case "lastUsed":
            label.font = RXNativeFont.body
            label.textColor = RXNativeColor.inkSecondary
            label.stringValue = RXFormat.relative(machine.lastConnection)
        default:
            label.stringValue = ""
        }
        cell.toolTip = label.stringValue
        return cell
    }

    private func applyPercent(_ label: NSTextField, value: Double?) {
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        guard let value else {
            label.textColor = RXNativeColor.inkTertiary
            label.stringValue = "—"
            return
        }
        label.textColor = RXNativeColor.usage(value, base: RXNativeColor.ink)
        label.stringValue = "\(Int(value.rounded()))%"
    }

    // MARK: - Search, Shortcuts & Context Menu

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField, field === searchField else { return }
        searchText = field.stringValue
        reloadData()
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.keyCode == 51 { // ⌘⌫
            if displayMode == .cards, let id = selectedCardID {
                ServerActions.delete([id])
                return
            }
            let row = tableView.selectedRow
            if row >= 0, row < machines.count {
                ServerActions.delete([machines[row].id])
                return
            }
        }
        super.keyDown(with: event)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < machines.count else { return }
        populateContextMenu(menu, for: machines[row].id)
    }

    private func makeContextMenu(for id: RDMachine.ID) -> NSMenu {
        let menu = NSMenu()
        populateContextMenu(menu, for: id)
        return menu
    }

    private func populateContextMenu(_ menu: NSMenu, for id: RDMachine.ID) {
        func add(_ title: String, _ sel: Selector) {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        add(String(localized: "Open Terminal"), #selector(onMenuTerminal(_:)))
        add(String(localized: "Open Files"), #selector(onMenuFiles(_:)))
        add(String(localized: "Open Monitor"), #selector(onMenuMonitor(_:)))
        add(String(localized: "New Terminal"), #selector(onMenuNewTerminal(_:)))
        add(String(localized: "Show in Menu Bar"), #selector(onMenuMenubar(_:)))
        menu.addItem(.separator())
        add(String(localized: "Edit…"), #selector(onMenuEdit(_:)))
        add(String(localized: "Duplicate"), #selector(onMenuDuplicate(_:)))
        add(String(localized: "Copy Address"), #selector(onMenuCopyAddress(_:)))
        add(String(localized: "Copy SSH Command"), #selector(onMenuCopyCommand(_:)))
        add(String(localized: "Forget Host Key…"), #selector(onMenuForgetHostKey(_:)))
        menu.addItem(.separator())
        add(String(localized: "Delete…"), #selector(onMenuDelete(_:)))
    }

    @objc private func onDoubleClickRow() {
        let row = tableView.clickedRow
        guard row >= 0, row < machines.count else { return }
        ServerTool.terminal.show(machines[row].id)
    }

    @objc private func onToolButton(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue else { return }
        let parts = raw.split(separator: "|")
        guard parts.count == 2,
              let id = UUID(uuidString: String(parts[1]))
        else { return }
        let tool: ServerTool
        switch parts[0] {
        case "files": tool = .files
        case "monitor": tool = .monitor
        case "terminal": tool = .terminal
        default: return
        }
        tool.show(id)
    }

    @objc private func onImportSSHConfig() {
        weak var vc: SSHConfigImportVC?
        let sheet = SSHConfigImportVC { [weak self] in
            if let vc { self?.dismiss(vc) }
        }
        vc = sheet
        presentAsSheet(sheet)
    }

    @objc private func onImportThirdParty() {
        weak var vc: ThirdPartyImportVC?
        let sheet = ThirdPartyImportVC { [weak self] in
            if let vc { self?.dismiss(vc) }
        }
        vc = sheet
        presentAsSheet(sheet)
    }

    @objc private func onSetRedaction(_ sender: NSMenuItem) {
        if let level = RDMachine.RedactedLevel(rawValue: sender.tag) {
            store.machineRedacted = level
        }
    }

    @objc private func onOpenTerminals() { AppRouter.shared.openTerminals() }
    @objc private func onNewServer() { AppRouter.shared.presentNewServer = true }

    @objc private func onMenuTerminal(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerTool.terminal.show(id) } }
    @objc private func onMenuFiles(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerTool.files.show(id) } }
    @objc private func onMenuMonitor(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerTool.monitor.show(id) } }
    @objc private func onMenuNewTerminal(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { AppRouter.shared.openTerminal(machine: id) } }
    @objc private func onMenuMenubar(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { AppRouter.shared.showInMenuBar(machine: id) } }
    @objc private func onMenuEdit(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.edit(id) } }
    @objc private func onMenuDuplicate(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.duplicate(id) } }
    @objc private func onMenuCopyAddress(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.copyAddress(id) } }
    @objc private func onMenuCopyCommand(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.copyCommand(id) } }
    @objc private func onMenuForgetHostKey(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.forgetHostKey(id) } }
    @objc private func onMenuDelete(_ sender: NSMenuItem) { if let id = sender.representedObject as? RDMachine.ID { ServerActions.delete([id]) } }
}

private final class MacServersCollectionView: NSCollectionView {
    var contextMenuProvider: ((IndexPath) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let ip = indexPathForItem(at: pt) else { return nil }
        return contextMenuProvider?(ip)
    }
}

// MARK: - Kinetic Fleet Hero Header (AppKit)

@MainActor
private final class MacServersHeroView: NSView {
    var onSelectGroup: ((String?) -> Void)?
    var onChangeMode: ((MacServersDisplayMode) -> Void)?

    private let card = RXNativeCardView()
    private let outerHalo = CAShapeLayer()
    private let innerHalo = CAShapeLayer()
    private let statusDot = NSView()
    private let headlineLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let modeSwitch = MacServersModeSegmentView()

    private let barTrack = NSView()
    private let onlineBar = CALayer()
    private let connBar = CALayer()
    private let offBar = CALayer()
    private let sheen = CAGradientLayer()

    private let totalVal = NSTextField(labelWithString: "0")
    private let groupsVal = NSTextField(labelWithString: "0")
    private let offlineVal = NSTextField(labelWithString: "0")
    private var statBoxes: [(box: NSView, tint: NSColor, icon: NSImageView)] = []

    private let groupPicker = RXMailCategoryPickerView(compact: false, scrollEnabled: true)
    private var cardOnlyBottomConstraint: NSLayoutConstraint?
    private var withGroupsBottomConstraint: NSLayoutConstraint?

    private var onlineFrac: CGFloat = 0
    private var connFrac: CGFloat = 0
    private var offFrac: CGFloat = 0
    private var statusColor: NSColor = RXNativeColor.accent
    private var animActive = false
    private var shouldPulse = false
    private var lastGroupSig = ""
    private var lastHeadline = ""
    private var selectedGroup: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        card.cornerRadius = RX.Radius.card
        card.translatesAutoresizingMaskIntoConstraints = false

        let dotHolder = NSView()
        dotHolder.wantsLayer = true
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 18),
            dotHolder.heightAnchor.constraint(equalToConstant: 18),
        ])
        for halo in [outerHalo, innerHalo] {
            halo.frame = CGRect(x: 0, y: 0, width: 18, height: 18)
            halo.path = CGPath(ellipseIn: CGRect(x: 4, y: 4, width: 10, height: 10), transform: nil)
            halo.fillColor = NSColor.clear.cgColor
            halo.lineWidth = 1.4
            halo.opacity = 0
            dotHolder.layer?.addSublayer(halo)
        }
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(statusDot)
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 9),
            statusDot.heightAnchor.constraint(equalToConstant: 9),
            statusDot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])

        headlineLabel.font = .systemFont(ofSize: 16, weight: .bold)
        headlineLabel.textColor = RXNativeColor.ink
        headlineLabel.lineBreakMode = .byWordWrapping
        headlineLabel.wantsLayer = true
        subtitleLabel.font = RXNativeFont.caption
        subtitleLabel.textColor = RXNativeColor.inkSecondary
        subtitleLabel.lineBreakMode = .byWordWrapping
        let textCol = NSStackView(views: [headlineLabel, subtitleLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 1

        modeSwitch.translatesAutoresizingMaskIntoConstraints = false
        modeSwitch.onChange = { [weak self] mode in self?.onChangeMode?(mode) }

        let topRow = NSStackView(views: [dotHolder, textCol, NSView(), modeSwitch])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 10

        barTrack.wantsLayer = true
        barTrack.layer?.cornerRadius = 2
        barTrack.layer?.masksToBounds = true
        barTrack.translatesAutoresizingMaskIntoConstraints = false
        barTrack.heightAnchor.constraint(equalToConstant: 4).isActive = true

        for seg in [onlineBar, connBar, offBar] {
            seg.cornerRadius = 2
            barTrack.layer?.addSublayer(seg)
        }
        sheen.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.45).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor,
        ]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.opacity = 0
        barTrack.layer?.addSublayer(sheen)

        func makeStatChip(_ val: NSTextField, title: String, icon: String, tint: NSColor) -> NSView {
            let box = NSView()
            let iv = NSImageView()
            iv.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
            iv.contentTintColor = tint
            val.font = .monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
            val.textColor = RXNativeColor.ink
            let t = NSTextField(labelWithString: title)
            t.font = .systemFont(ofSize: 11, weight: .medium)
            t.textColor = RXNativeColor.inkSecondary
            let textS = NSStackView(views: [val, t])
            textS.orientation = .horizontal
            textS.alignment = .lastBaseline
            textS.spacing = 6
            let row = NSStackView(views: [iv, textS, NSView()])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
                row.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -12),
                row.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            ])
            statBoxes.append((box, tint, iv))
            return box
        }

        let statsTopRule = RXNativeHairlineView()
        statsTopRule.translatesAutoresizingMaskIntoConstraints = false
        let div1 = RXNativeHairlineView()
        div1.translatesAutoresizingMaskIntoConstraints = false
        let div2 = RXNativeHairlineView()
        div2.translatesAutoresizingMaskIntoConstraints = false

        let chipTotal = makeStatChip(totalVal, title: String(localized: "Servers"), icon: "server.rack", tint: RXNativeColor.accent)
        let chipGroups = makeStatChip(groupsVal, title: String(localized: "Groups"), icon: "square.stack.3d.up.fill", tint: .systemIndigo)
        let chipOffline = makeStatChip(offlineVal, title: String(localized: "Offline"), icon: "wifi.slash", tint: RXNativeColor.danger)

        let statsRow = NSStackView(views: [chipTotal, div1, chipGroups, div2, chipOffline])
        statsRow.orientation = .horizontal
        statsRow.alignment = .centerY
        statsRow.spacing = 0
        NSLayoutConstraint.activate([
            div1.widthAnchor.constraint(equalToConstant: 1),
            div1.heightAnchor.constraint(equalToConstant: 24),
            div2.widthAnchor.constraint(equalToConstant: 1),
            div2.heightAnchor.constraint(equalToConstant: 24),
            chipGroups.widthAnchor.constraint(equalTo: chipTotal.widthAnchor),
            chipOffline.widthAnchor.constraint(equalTo: chipTotal.widthAnchor),
        ])

        card.addSubview(topRow)
        card.addSubview(barTrack)
        card.addSubview(statsTopRule)
        card.addSubview(statsRow)
        topRow.translatesAutoresizingMaskIntoConstraints = false
        statsRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            topRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            topRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            topRow.heightAnchor.constraint(equalToConstant: 36),

            barTrack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            barTrack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            barTrack.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 12),

            statsTopRule.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            statsTopRule.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            statsTopRule.topAnchor.constraint(equalTo: barTrack.bottomAnchor, constant: 14),

            statsRow.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            statsRow.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            statsRow.topAnchor.constraint(equalTo: statsTopRule.bottomAnchor),
            statsRow.heightAnchor.constraint(equalToConstant: 44),
            statsRow.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        groupPicker.translatesAutoresizingMaskIntoConstraints = false
        groupPicker.heightAnchor.constraint(equalToConstant: 36).isActive = true
        groupPicker.onSelect = { [weak self] id in
            self?.onSelectGroup?(id == "__ALL__" ? nil : id)
        }

        addSubview(card)
        addSubview(groupPicker)
        let cardOnlyBottom = card.bottomAnchor.constraint(equalTo: bottomAnchor)
        let withGroupsBottom = groupPicker.bottomAnchor.constraint(equalTo: bottomAnchor)
        cardOnlyBottomConstraint = cardOnlyBottom
        withGroupsBottomConstraint = withGroupsBottom
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),

            groupPicker.leadingAnchor.constraint(equalTo: leadingAnchor),
            groupPicker.trailingAnchor.constraint(equalTo: trailingAnchor),
            groupPicker.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 10),
        ])
        cardOnlyBottom.isActive = true
        withGroupsBottom.isActive = false

        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func layout() {
        super.layout()
        layoutSegments(animated: false)
        ensureSheenAnimation()
    }

    func setAnimationsActive(_ active: Bool) {
        animActive = active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        syncAnimations()
    }

    func configure(
        total: Int,
        online: Int,
        connecting: Int,
        offline: Int,
        groups: [String],
        groupCounts: [String: Int],
        selectedGroup: String?,
        mode: MacServersDisplayMode,
        liveEnabled: Bool
    ) {
        let denom = max(1, total)
        onlineFrac = CGFloat(online) / CGFloat(denom)
        connFrac = CGFloat(connecting) / CGFloat(denom)
        offFrac = CGFloat(offline) / CGFloat(denom)
        shouldPulse = liveEnabled && (online > 0 || connecting > 0)

        let allOnline = total > 0 && online == total
        statusColor = !liveEnabled ? RXNativeColor.inkTertiary
            : (allOnline ? RXNativeColor.success : (online > 0 ? RXNativeColor.warning : (connecting > 0 ? RXNativeColor.accent : (offline > 0 ? RXNativeColor.danger : RXNativeColor.inkTertiary))))

        let nextHeadline = liveEnabled
            ? String(localized: "\(online) of \(total) servers online")
            : String(localized: "Active SSH nodes")
        if nextHeadline != lastHeadline {
            let hadPrior = !lastHeadline.isEmpty
            lastHeadline = nextHeadline
            headlineLabel.rxSetNumericText(nextHeadline, animated: animActive && hadPrior)
        }
        subtitleLabel.stringValue = String(localized: "Double-click to open terminal · Right-click for actions")
        totalVal.rxSetNumericText("\(total)", animated: animActive)
        groupsVal.rxSetNumericText("\(groups.count)", animated: animActive)
        offlineVal.rxSetNumericText("\(offline)", animated: animActive)
        offlineVal.textColor = offline > 0 ? RXNativeColor.danger : RXNativeColor.ink

        modeSwitch.setSelected(mode, animated: animActive)
        barTrack.isHidden = !liveEnabled
        updateAppearance()
        layoutSegments(animated: animActive)
        syncAnimations()

        let hideGroups = groups.isEmpty
        groupPicker.isHidden = hideGroups
        if hideGroups {
            withGroupsBottomConstraint?.isActive = false
            cardOnlyBottomConstraint?.isActive = true
        } else {
            cardOnlyBottomConstraint?.isActive = false
            withGroupsBottomConstraint?.isActive = true
        }
        let selectionChanged = self.selectedGroup != selectedGroup
        self.selectedGroup = selectedGroup
        let sig = groups.map { "\($0):\(groupCounts[$0] ?? 0)" }.joined(separator: ",")
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: "__ALL__", title: String(localized: "All Groups"), systemImage: "tray.full.fill", tint: RXNativeColor.accent, badge: "\(total)", showsTitleWhenUnselected: true),
        ] + groups.map { grp in
            RXMailPickerItem(id: grp, title: grp, systemImage: "square.stack.3d.up.fill", tint: RXNativeColor.accent, badge: "\(groupCounts[grp] ?? 0)", showsTitleWhenUnselected: true)
        }
        if sig != lastGroupSig || selectionChanged {
            lastGroupSig = sig
            groupPicker.configure(items: items, selectedID: selectedGroup ?? "__ALL__", animated: animActive && selectionChanged)
        }
    }

    func updateAppearance() {
        card.updateColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            card.layer?.shadowColor = NSColor.black.cgColor
            card.layer?.shadowOpacity = isDark ? 0 : 0.04
            card.layer?.shadowRadius = 4
            card.layer?.shadowOffset = CGSize(width: 0, height: -1)
            statusDot.layer?.backgroundColor = statusColor.cgColor
            outerHalo.strokeColor = statusColor.withAlphaComponent(0.55).cgColor
            innerHalo.strokeColor = statusColor.withAlphaComponent(0.42).cgColor
            barTrack.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            onlineBar.backgroundColor = RXNativeColor.success.cgColor
            connBar.backgroundColor = RXNativeColor.warning.cgColor
            offBar.backgroundColor = RXNativeColor.danger.cgColor
            for entry in statBoxes {
                entry.icon.contentTintColor = entry.tint
            }
        }
        modeSwitch.updateAppearance()
    }

    private func layoutSegments(animated: Bool) {
        let w = barTrack.bounds.width
        let h = barTrack.bounds.height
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
        connBar.frame = CGRect(x: min(w, cx), y: 0, width: max(0, min(w - cx, cw)), height: h)
        let fx = (ow > 0 ? ow + 2 : 0) + (cw > 0 ? cw + 2 : 0)
        offBar.frame = CGRect(x: min(w, fx), y: 0, width: max(0, min(w - fx, fw)), height: h)
        CATransaction.commit()
    }

    private func ensureSheenAnimation() {
        guard animActive, shouldPulse, sheen.animation(forKey: "sheen") == nil else { return }
        let trackW = barTrack.bounds.width
        guard trackW > 24 else { return }
        sheen.opacity = 1
        let bandW = max(56, trackW * 0.28)
        sheen.frame = CGRect(x: -bandW, y: 0, width: bandW, height: barTrack.bounds.height)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bandW * 0.5
        sweep.toValue = trackW + bandW * 0.5
        sweep.duration = 2.8
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheen.add(sweep, forKey: "sheen")
    }

    private func syncAnimations() {
        for layer in [outerHalo, innerHalo, sheen] {
            layer.removeAllAnimations()
        }
        guard animActive, shouldPulse else {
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

private final class MacServersModeSegmentView: NSView {
    var onChange: ((MacServersDisplayMode) -> Void)?
    private let picker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private var current: MacServersDisplayMode = .cards
    private let items: [RXMailPickerItem] = [
        RXMailPickerItem(id: MacServersDisplayMode.cards.rawValue, title: String(localized: "Cards"), systemImage: "rectangle.grid.2x2.fill", tint: RXNativeColor.accent),
        RXMailPickerItem(id: MacServersDisplayMode.table.rawValue, title: String(localized: "Table"), systemImage: "list.bullet", tint: RXNativeColor.accent),
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.onSelect = { [weak self] id in
            guard let mode = MacServersDisplayMode(rawValue: id) else { return }
            self?.onChange?(mode)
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

    func setSelected(_ mode: MacServersDisplayMode, animated: Bool) {
        current = mode
        picker.configure(items: items, selectedID: mode.rawValue, animated: animated)
    }

    func updateAppearance() {}
}

// MARK: - Group Header View

private final class MacServersGroupHeaderView: NSView, NSCollectionViewElement {
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let pill = MacBadgeLabel(insets: NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        icon.image = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        icon.contentTintColor = RXNativeColor.inkSecondary
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = RXNativeColor.inkSecondary
        pill.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 8
        pill.layer?.masksToBounds = true

        let row = NSStackView(views: [icon, titleLabel, NSView(), pill])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(name: String, online: Int, total: Int) {
        titleLabel.stringValue = (name.isEmpty ? String(localized: "Ungrouped") : name).uppercased()
        pill.stringValue = online > 0 ? "\(online)/\(total)" : "\(total)"
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pill.textColor = online > 0 ? RXNativeColor.success : RXNativeColor.inkSecondary
            pill.layer?.backgroundColor = (online > 0 ? RXNativeColor.success.withAlphaComponent(0.14) : RXNativeColor.surfaceSunken).cgColor
        }
    }
}

// MARK: - Bento Server Card Item (AppKit)

@MainActor
private final class MacServerBentoCardItem: NSCollectionViewItem {
    private let cardView = MacServerBentoCardView()

    override func loadView() {
        view = cardView
    }

    func configure(
        machine: RDMachine,
        endpoint: String,
        port: String?,
        groupBadge: String?,
        identityLabel: String,
        note: String,
        redacted: RDMachine.RedactedLevel,
        session: MonitorSession?,
        state: ServerLiveState,
        isSelectedCard: Bool,
        onSelectCard: @escaping () -> Void,
        onDoubleClick: @escaping () -> Void,
        onTerminal: @escaping () -> Void,
        onFiles: @escaping () -> Void,
        onMonitor: @escaping () -> Void
    ) {
        cardView.configure(
            machine: machine,
            endpoint: endpoint,
            port: port,
            groupBadge: groupBadge,
            identityLabel: identityLabel,
            note: note,
            redacted: redacted,
            session: session,
            state: state,
            isSelectedCard: isSelectedCard,
            onSelectCard: onSelectCard,
            onDoubleClick: onDoubleClick,
            onTerminal: onTerminal,
            onFiles: onFiles,
            onMonitor: onMonitor
        )
    }

    func updateLive(session: MonitorSession?, state: ServerLiveState) {
        cardView.updateLive(session: session, state: state)
    }

    func setCardSelected(_ selected: Bool) {
        cardView.setCardSelected(selected)
    }
}

@MainActor
private final class MacServerBentoCardView: NSView {
    private let cardView = RXNativeCardView()
    private let avatarBox = NSView()
    private let flagLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let dotRing = NSView()
    private let statusDot = NSView()

    private let nameLabel = NSTextField(labelWithString: "")
    private let portBadge = MacBadgeLabel(insets: NSEdgeInsets(top: 1.5, left: 6, bottom: 1.5, right: 6))
    private let groupBadge = MacBadgeLabel(insets: NSEdgeInsets(top: 1.5, left: 6, bottom: 1.5, right: 6))
    private let addrLabel = NSTextField(labelWithString: "")
    private let osBadge = NSView()
    private let osIconView = NSImageView()
    private let noteLabel = NSTextField(wrappingLabelWithString: "")
    private let netLabel = NSTextField(labelWithString: "")

    private let metricsRow = NSStackView()
    private let cpuPill = MacInlineMetricBar(title: "CPU", tint: RXNativeColor.accent)
    private let memPill = MacInlineMetricBar(title: "MEM", tint: RXNativeColor.series2)
    private let diskPill = MacInlineMetricBar(title: "DISK", tint: .systemPurple)
    private let statePill = MacBadgeLabel(insets: NSEdgeInsets(top: 2.5, left: 8, bottom: 2.5, right: 8))

    private let divider = RXNativeHairlineView()
    private let termBtn = RXNativeButton(title: String(localized: "Terminal"), style: .tonal, size: .small, systemImage: "terminal.fill")
    private let filesBtn = RXNativeButton(title: String(localized: "Files"), style: .secondary, size: .small, systemImage: "folder.fill")
    private let monitorBtn = RXNativeButton(title: String(localized: "Monitor"), style: .secondary, size: .small, systemImage: "waveform.path.ecg")

    private var onSelectCard: (() -> Void)?
    private var onDoubleClick: (() -> Void)?
    private var onTerminal: (() -> Void)?
    private var onFiles: (() -> Void)?
    private var onMonitor: (() -> Void)?

    private var currentTint: NSColor = RXNativeColor.inkTertiary
    private var isHovered = false
    private var isCardSelected = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        cardView.cornerRadius = RX.Radius.card
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)
        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        avatarBox.wantsLayer = true
        avatarBox.layer?.cornerRadius = 12
        avatarBox.layer?.cornerCurve = .continuous
        avatarBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarBox.widthAnchor.constraint(equalToConstant: 44),
            avatarBox.heightAnchor.constraint(equalToConstant: 44),
        ])

        flagLabel.font = .systemFont(ofSize: 22)
        flagLabel.alignment = .center
        flagLabel.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        iconView.contentTintColor = RXNativeColor.inkSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        avatarBox.addSubview(flagLabel)
        avatarBox.addSubview(iconView)
        NSLayoutConstraint.activate([
            flagLabel.centerXAnchor.constraint(equalTo: avatarBox.centerXAnchor),
            flagLabel.centerYAnchor.constraint(equalTo: avatarBox.centerYAnchor),
            iconView.centerXAnchor.constraint(equalTo: avatarBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: avatarBox.centerYAnchor),
        ])

        dotRing.wantsLayer = true
        dotRing.layer?.cornerRadius = 6.5
        dotRing.translatesAutoresizingMaskIntoConstraints = false
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotRing.addSubview(statusDot)
        avatarBox.addSubview(dotRing)
        NSLayoutConstraint.activate([
            dotRing.widthAnchor.constraint(equalToConstant: 13),
            dotRing.heightAnchor.constraint(equalToConstant: 13),
            dotRing.trailingAnchor.constraint(equalTo: avatarBox.trailingAnchor, constant: 2),
            dotRing.bottomAnchor.constraint(equalTo: avatarBox.bottomAnchor, constant: 2),
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),
            statusDot.centerXAnchor.constraint(equalTo: dotRing.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotRing.centerYAnchor),
        ])

        nameLabel.font = .systemFont(ofSize: 15, weight: .bold)
        nameLabel.textColor = RXNativeColor.ink
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.maximumNumberOfLines = 2

        for b in [portBadge, groupBadge] {
            b.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            b.textColor = RXNativeColor.inkSecondary
            b.wantsLayer = true
            b.layer?.cornerRadius = 6
            b.layer?.masksToBounds = true
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        let nameRow = NSStackView(views: [nameLabel, portBadge, NSView(), groupBadge])
        nameRow.orientation = .horizontal
        nameRow.alignment = .centerY
        nameRow.spacing = 6

        addrLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        addrLabel.textColor = RXNativeColor.inkSecondary
        addrLabel.lineBreakMode = .byWordWrapping
        addrLabel.maximumNumberOfLines = 1

        let titleCol = NSStackView(views: [nameRow, addrLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 3

        let head = NSStackView(views: [avatarBox, titleCol])
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 12

        noteLabel.font = RXNativeFont.help
        noteLabel.textColor = RXNativeColor.inkTertiary
        noteLabel.maximumNumberOfLines = 1
        noteLabel.lineBreakMode = .byWordWrapping

        netLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        netLabel.textColor = RXNativeColor.inkSecondary
        netLabel.setContentHuggingPriority(.required, for: .horizontal)

        osBadge.wantsLayer = true
        osBadge.layer?.cornerRadius = 4.5
        osBadge.layer?.cornerCurve = .continuous
        osBadge.layer?.borderWidth = 0.5
        osBadge.translatesAutoresizingMaskIntoConstraints = false
        osIconView.imageScaling = .scaleProportionallyUpOrDown
        osIconView.translatesAutoresizingMaskIntoConstraints = false
        osBadge.addSubview(osIconView)
        osBadge.isHidden = true
        NSLayoutConstraint.activate([
            osBadge.widthAnchor.constraint(equalToConstant: 16),
            osBadge.heightAnchor.constraint(equalToConstant: 16),
            osIconView.widthAnchor.constraint(equalToConstant: 11),
            osIconView.heightAnchor.constraint(equalToConstant: 11),
            osIconView.centerXAnchor.constraint(equalTo: osBadge.centerXAnchor),
            osIconView.centerYAnchor.constraint(equalTo: osBadge.centerYAnchor),
        ])

        let metaRow = NSStackView(views: [osBadge, noteLabel, NSView(), netLabel])
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 8

        statePill.font = .systemFont(ofSize: 11, weight: .semibold)
        statePill.wantsLayer = true
        statePill.layer?.cornerRadius = 8
        statePill.layer?.masksToBounds = true

        metricsRow.orientation = .horizontal
        metricsRow.alignment = .centerY
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = 12
        metricsRow.addArrangedSubview(cpuPill)
        metricsRow.addArrangedSubview(memPill)
        metricsRow.addArrangedSubview(diskPill)
        metricsRow.addArrangedSubview(statePill)

        termBtn.customHeight = 26
        filesBtn.customHeight = 26
        monitorBtn.customHeight = 26
        termBtn.target = self; termBtn.action = #selector(onTapTerminal)
        filesBtn.target = self; filesBtn.action = #selector(onTapFiles)
        monitorBtn.target = self; monitorBtn.action = #selector(onTapMonitor)

        let actionsRow = NSStackView(views: [termBtn, filesBtn, monitorBtn])
        actionsRow.orientation = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 8

        let stack = NSStackView(views: [head, metaRow, metricsRow, divider, actionsRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -12),
            head.widthAnchor.constraint(equalTo: stack.widthAnchor),
            nameRow.widthAnchor.constraint(equalTo: titleCol.widthAnchor),
            metaRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            metricsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actionsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        applyAppearance()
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
        applyAppearance()
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onSelectCard?()
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func setCardSelected(_ selected: Bool) {
        isCardSelected = selected
        applyAppearance()
    }

    private func applyAppearance() {
        cardView.updateColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            cardView.layer?.borderWidth = isCardSelected ? 1.5 : 0.75
            cardView.layer?.borderColor = (isCardSelected
                ? RXNativeColor.accent
                : (isHovered ? RXNativeColor.controlBorder.withAlphaComponent(0.45) : RXNativeColor.hairline)).cgColor
            cardView.layer?.shadowColor = NSColor.black.cgColor
            cardView.layer?.shadowOpacity = isDark ? 0 : (isHovered ? 0.08 : 0.035)
            cardView.layer?.shadowRadius = isHovered ? 8 : 4
            cardView.layer?.shadowOffset = CGSize(width: 0, height: -1)
            avatarBox.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            dotRing.layer?.backgroundColor = RXNativeColor.surface.cgColor
            statusDot.layer?.backgroundColor = currentTint.cgColor
            portBadge.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            groupBadge.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
        }
    }

    func configure(
        machine: RDMachine,
        endpoint: String,
        port: String?,
        groupBadge group: String?,
        identityLabel: String,
        note: String,
        redacted: RDMachine.RedactedLevel,
        session: MonitorSession?,
        state: ServerLiveState,
        isSelectedCard: Bool,
        onSelectCard: @escaping () -> Void,
        onDoubleClick: @escaping () -> Void,
        onTerminal: @escaping () -> Void,
        onFiles: @escaping () -> Void,
        onMonitor: @escaping () -> Void
    ) {
        self.onSelectCard = onSelectCard
        self.onDoubleClick = onDoubleClick
        self.onTerminal = onTerminal
        self.onFiles = onFiles
        self.onMonitor = onMonitor
        isCardSelected = isSelectedCard

        if let flag = machine.countryFlag {
            flagLabel.stringValue = flag
            flagLabel.isHidden = false
            iconView.isHidden = true
        } else {
            flagLabel.isHidden = true
            iconView.isHidden = false
        }

        let displayName = redacted == .all ? "••••" : machine.name
        nameLabel.stringValue = displayName
        nameLabel.toolTip = displayName
        let displayAddr = redacted != .none ? "••••" : endpoint
        addrLabel.stringValue = displayAddr
        addrLabel.toolTip = displayAddr

        if let port, redacted == .none {
            portBadge.stringValue = ":\(port)"
            portBadge.isHidden = false
        } else {
            portBadge.isHidden = true
        }
        if let group, redacted != .all {
            groupBadge.stringValue = group
            groupBadge.isHidden = false
        } else {
            groupBadge.isHidden = true
        }

        let metaText = (!note.isEmpty && redacted == .none) ? note : identityLabel
        noteLabel.stringValue = metaText
        noteLabel.toolTip = metaText

        let changed = (lastMachineID != machine.id)
        lastMachineID = machine.id
        updateLive(session: session, state: state, reset: changed)
    }

    private var lastMachineID: RDMachine.ID?

    func updateLive(session: MonitorSession?, state: ServerLiveState, reset: Bool = false) {
        let phase = session?.phase
        let release = session?.status.system.releaseName ?? ""
        if let osImg = OSLogo.platformImage(for: release) {
            let tint = OSLogo.platformTintColor(for: release)
            osIconView.image = osImg
            osIconView.contentTintColor = tint
            osBadge.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
            osBadge.layer?.borderColor = tint.withAlphaComponent(0.24).cgColor
            osBadge.toolTip = release
            osBadge.isHidden = false
        } else {
            osBadge.isHidden = true
        }
        let sftpConnected = lastMachineID.map { SFTPStatusCenter.shared.isConnected($0) } ?? false
        statePill.toolTip = nil
        if let cpu = state.cpu, let mem = state.memory {
            currentTint = RXNativeColor.success
            cpuPill.update(percent: cpu, color: RXNativeColor.usage(cpu, base: RXNativeColor.accent), reset: reset)
            memPill.update(percent: mem, color: RXNativeColor.usage(mem, base: RXNativeColor.series2), reset: reset)
            if let disk = state.disk {
                diskPill.update(percent: disk, color: RXNativeColor.usage(disk, base: .systemPurple), reset: reset)
                diskPill.isHidden = false
            } else {
                diskPill.isHidden = true
            }
            if let tx = state.transmit, let rx = state.receive {
                netLabel.rxSetNumericText("↑\(ShortBytes.string(tx)) ↓\(ShortBytes.string(rx))", reset: reset)
                netLabel.isHidden = false
            } else {
                netLabel.isHidden = true
            }
            cpuPill.isHidden = false
            memPill.isHidden = false
            statePill.isHidden = true
            metricsRow.isHidden = false
        } else if sftpConnected {
            currentTint = RXNativeColor.success
            cpuPill.isHidden = true
            memPill.isHidden = true
            diskPill.isHidden = true
            netLabel.isHidden = true
            statePill.stringValue = "● \(String(localized: "SFTP connected"))"
            effectiveAppearance.performAsCurrentDrawingAppearance {
                statePill.textColor = RXNativeColor.success
                statePill.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.14).cgColor
            }
            statePill.isHidden = false
            metricsRow.isHidden = false
        } else if let session, session.phase == .connected, session.metricsUnavailable {
            currentTint = RXNativeColor.success
            cpuPill.isHidden = true
            memPill.isHidden = true
            diskPill.isHidden = true
            netLabel.isHidden = true
            statePill.stringValue = "● \(String(localized: "Connected · No metrics"))"
            statePill.toolTip = String(localized: "SSH connected, but shell metrics are unavailable on this host.")
            effectiveAppearance.performAsCurrentDrawingAppearance {
                statePill.textColor = RXNativeColor.success
                statePill.layer?.backgroundColor = RXNativeColor.success.withAlphaComponent(0.14).cgColor
            }
            statePill.isHidden = false
            metricsRow.isHidden = false
        } else if case .failed = phase {
            currentTint = RXNativeColor.danger
            cpuPill.isHidden = true
            memPill.isHidden = true
            diskPill.isHidden = true
            netLabel.isHidden = true
            statePill.stringValue = "● \(String(localized: "Offline"))"
            effectiveAppearance.performAsCurrentDrawingAppearance {
                statePill.textColor = RXNativeColor.danger
                statePill.layer?.backgroundColor = RXNativeColor.danger.withAlphaComponent(0.14).cgColor
            }
            statePill.isHidden = false
            metricsRow.isHidden = false
        } else if session != nil {
            currentTint = RXNativeColor.warning
            cpuPill.isHidden = true
            memPill.isHidden = true
            diskPill.isHidden = true
            netLabel.isHidden = true
            statePill.stringValue = String(localized: "Connecting…")
            effectiveAppearance.performAsCurrentDrawingAppearance {
                statePill.textColor = RXNativeColor.inkSecondary
                statePill.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            }
            statePill.isHidden = false
            metricsRow.isHidden = false
        } else {
            currentTint = RXNativeColor.inkTertiary
            netLabel.isHidden = true
            metricsRow.isHidden = true
        }
        applyAppearance()
    }

    @objc private func onTapTerminal() { onTerminal?() }
    @objc private func onTapFiles() { onFiles?() }
    @objc private func onTapMonitor() { onMonitor?() }
}

private final class MacBadgeLabel: NSTextField {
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
        let insetRect = NSRect(
            x: dirtyRect.origin.x,
            y: dirtyRect.origin.y,
            width: dirtyRect.width,
            height: dirtyRect.height
        )
        let target = bounds.insetBy(dx: insets.left, dy: insets.top)
        if let cell {
            cell.draw(withFrame: target, in: self)
        } else {
            super.draw(insetRect)
        }
    }
}

private final class MacInlineMetricBar: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private let track = NSView()
    private let fill = CALayer()
    private var fraction: CGFloat = 0

    init(title: String, tint: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        titleLabel.textColor = RXNativeColor.inkSecondary
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        valueLabel.textColor = RXNativeColor.ink
        valueLabel.alignment = .right
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        let head = NSStackView(views: [titleLabel, NSView(), valueLabel])
        head.orientation = .horizontal
        head.alignment = .lastBaseline
        head.spacing = 4

        track.wantsLayer = true
        track.layer?.cornerRadius = 1.75
        track.layer?.masksToBounds = true
        track.translatesAutoresizingMaskIntoConstraints = false
        track.heightAnchor.constraint(equalToConstant: 3.5).isActive = true
        fill.cornerRadius = 1.75
        fill.backgroundColor = tint.cgColor
        track.layer?.addSublayer(fill)

        let col = NSStackView(views: [head, track])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 4
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: leadingAnchor),
            col.trailingAnchor.constraint(equalTo: trailingAnchor),
            col.topAnchor.constraint(equalTo: topAnchor),
            col.bottomAnchor.constraint(equalTo: bottomAnchor),
            head.widthAnchor.constraint(equalTo: col.widthAnchor),
            track.widthAnchor.constraint(equalTo: col.widthAnchor),
        ])
        updateTrack()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func updateTrack() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.layer?.backgroundColor = RXNativeColor.ink.withAlphaComponent(0.08).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTrack()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: 0, y: 0, width: max(0, track.bounds.width * fraction), height: track.bounds.height)
        CATransaction.commit()
    }

    func update(percent: Double, color: NSColor, reset: Bool = false) {
        let clamped = max(0, min(100, percent))
        fraction = CGFloat(clamped / 100.0)
        valueLabel.rxSetNumericText("\(Int(clamped.rounded()))%", reset: reset)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            valueLabel.textColor = RXNativeColor.usage(clamped, base: RXNativeColor.ink)
            fill.backgroundColor = color.cgColor
        }
        CATransaction.begin()
        if reset || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            CATransaction.setDisableActions(true)
        } else {
            CATransaction.setAnimationDuration(0.28)
        }
        fill.frame = CGRect(x: 0, y: 0, width: max(0, track.bounds.width * fraction), height: track.bounds.height)
        CATransaction.commit()
    }
}
