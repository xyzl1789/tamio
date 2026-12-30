//
//  ServersView.swift
//  TamioMobile
//
//  Pure UIKit Redesign of the Servers Hub (Apple iOS 26 HIG):
//  - `UICollectionView` with `UICollectionViewCompositionalLayout`: opaque
//    `.secondarySystemGroupedBackground` cards on `.systemGroupedBackground`
//    (1-up on iPhone, 2-up on wide iPad) plus a persisted `Cards` / `List`
//    density switcher using a native `UISegmentedControl`
//  - Grouped Fleet Summary Hero: sonar pulse status dot, rolling online
//    counter, animated segmented health bar, hairline-divided metric strip,
//    and unified-accent capsule group filter bar
//  - Clean `ServerBentoCardCell`: 44pt squircle avatar + live status dot,
//    wrapped name/endpoint/note, equal-width CPU/MEM/DISK metric tiles, and
//    soft tonal `Terminal` / `Files` / `Monitor` footer action bar
//  - Full context menu, pull-to-refresh, search (mirrored to SwiftUI host),
//    redaction banner, `applySoftTopEdgeEffect()`, and `UIContentUnavailableConfiguration`
//

import Combine
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import UIKit

struct ServersView: View {
    var body: some View {
        ServersUIKitBridge()
            .ignoresSafeArea()
            .appleGroupedBackground()
            .navigationTitle("Servers")
            .navigationBarTitleDisplayMode(.large)
    }
}

private struct ServersUIKitBridge: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> ServersListViewController {
        ServersListViewController()
    }

    func updateUIViewController(_: ServersListViewController, context _: Context) {}
}

private enum ServersDisplayMode: String {
    case cards
    case list
    static let storageKey = "sb.moe.tamio.serversDisplayMode"
}

@MainActor
final class ServersListViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UISearchResultsUpdating {
    private let store = TamioStore.shared
    private let live = LiveStatusCenter.shared
    private var cancellables = Set<AnyCancellable>()
    private var sessionCancellables: [RDMachine.ID: AnyCancellable] = [:]
    private var reloadScheduled = false
    private var lastSessionIDs = Set<RDMachine.ID>()

    private var searchText = ""
    private var selectedGroup: String?
    private var allGroups: [String] = []
    private var sections: [(group: String, machines: [RDMachine])] = []
    private var displayMode: ServersDisplayMode = {
        let raw = UserDefaults.standard.string(forKey: ServersDisplayMode.storageKey) ?? ServersDisplayMode.cards.rawValue
        return ServersDisplayMode(rawValue: raw) ?? .cards
    }()

    private lazy var collectionView: UICollectionView = {
        let cv = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.backgroundColor = .systemGroupedBackground
        cv.alwaysBounceVertical = true
        cv.keyboardDismissMode = .onDrag
        cv.dataSource = self
        cv.delegate = self
        cv.applySoftTopEdgeEffect()
        cv.register(ServerBentoCardCell.self, forCellWithReuseIdentifier: ServerBentoCardCell.reuseID)
        cv.register(ServerCompactRowCell.self, forCellWithReuseIdentifier: ServerCompactRowCell.reuseID)
        cv.register(ServerRedactionBannerCell.self, forCellWithReuseIdentifier: ServerRedactionBannerCell.reuseID)
        cv.register(ServersHeroHeaderView.self, forSupplementaryViewOfKind: Self.heroKind, withReuseIdentifier: ServersHeroHeaderView.reuseID)
        cv.register(ServersGroupHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: ServersGroupHeaderView.reuseID)
        return cv
    }()

    private let searchController = UISearchController(searchResultsController: nil)
    private let refreshControl = UIRefreshControl()
    private var hasPlayedEntrance = false
    private var layoutHasHero = false
    private weak var cachedHero: ServersHeroHeaderView?

    private static let heroKind = "servers-hero-header"

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        collectionView.backgroundColor = .systemGroupedBackground
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        refreshControl.addTarget(self, action: #selector(onPullRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchResultsUpdater = self
        searchController.searchBar.placeholder = String(localized: "Search servers")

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
                    self.collectionView.reloadData()
                }
            }
            .store(in: &cancellables)

        reloadData()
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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateBarButtons()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateBarButtons()
        syncSessionObservers()
        refreshHeroMetrics()
        cachedHero?.setAnimationsActive(true)
        if !hasPlayedEntrance {
            hasPlayedEntrance = true
            animateVisibleCards()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sessionCancellables.removeAll()
        cachedHero?.setAnimationsActive(false)
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        let showHero = !store.machineGroup.machines.isEmpty
        layoutHasHero = showHero
        let config = UICollectionViewCompositionalLayoutConfiguration()
        if showHero {
            let heroSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(184))
            let heroItem = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: heroSize, elementKind: Self.heroKind, alignment: .top)
            heroItem.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 6, trailing: 0)
            config.boundarySupplementaryItems = [heroItem]
        }

        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] sectionIndex, env in
            guard let self else { return nil }
            let width = env.container.effectiveContentSize.width
            let isRedactionSection = self.showsRedactionBanner && sectionIndex == 0
            let isCards = self.displayMode == .cards

            let section: NSCollectionLayoutSection
            if isRedactionSection {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52)), subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16)
            } else if isCards {
                let cols = width >= 680 ? 2 : 1
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .estimated(184)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(184)), repeatingSubitem: item, count: cols)
                group.interItemSpacing = .fixed(12)
                section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 12
                section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 18, trailing: 16)
            } else {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(68)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(68)), subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 8
                section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 16, trailing: 16)
            }

            if !isRedactionSection {
                let groupHeaderSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(34))
                let groupHeader = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: groupHeaderSize, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
                section.boundarySupplementaryItems = [groupHeader]
            }
            return section
        }, configuration: config)
    }

    private func animateVisibleCards() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let ordered = collectionView.visibleCells.sorted {
            guard let a = collectionView.indexPath(for: $0), let b = collectionView.indexPath(for: $1) else { return false }
            return a < b
        }
        for (idx, cell) in ordered.prefix(12).enumerated() {
            cell.alpha = 1
            cell.transform = CGAffineTransform(translationX: 0, y: 12).scaledBy(x: 0.98, y: 0.98)
            UIView.animate(
                withDuration: 0.40,
                delay: Double(idx) * 0.032,
                usingSpringWithDamping: 0.84,
                initialSpringVelocity: 0.30,
                options: [.allowUserInteraction]
            ) {
                cell.transform = .identity
            }
        }
    }

    private func updateBarButtons() {
        let current = store.machineRedacted
        let menu = UIMenu(children: [
            UIAction(title: String(localized: "Show All"), state: current == .none ? .on : .off) { [weak self] _ in
                self?.store.machineRedacted = .none
            },
            UIAction(title: String(localized: "Hide Addresses"), state: current == .sensitive ? .on : .off) { [weak self] _ in
                self?.store.machineRedacted = .sensitive
            },
            UIAction(title: String(localized: "Hide Names & Addresses"), state: current == .all ? .on : .off) { [weak self] _ in
                self?.store.machineRedacted = .all
            },
            UIMenu(options: .displayInline, children: [
                UIAction(
                    title: String(localized: "Open Multiple Terminals…"),
                    image: UIImage(systemName: "rectangle.stack.badge.plus"),
                    attributes: store.machineGroup.machines.isEmpty ? [.disabled] : []
                ) { _ in
                    ServerActions.openTerminals()
                },
            ]),
        ])
        let optionsItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        optionsItem.accessibilityLabel = String(localized: "More")
        let addItem = UIBarButtonItem(image: UIImage(systemName: "plus"), style: .plain, target: self, action: #selector(onAdd))
        addItem.accessibilityLabel = String(localized: "New Server")
        navigationItem.searchController = searchController
        navigationItem.rightBarButtonItems = [addItem, optionsItem]
        mirrorNavItem()
    }

    private func mirrorNavItem() {
        // SwiftUI's `NavigationStack` reads bar items and search from the hosting parent VC.
        guard let parent, !(parent is UINavigationController) else { return }
        parent.navigationItem.searchController = navigationItem.searchController
        parent.navigationItem.rightBarButtonItems = navigationItem.rightBarButtonItems
    }

    private func reloadData(animatedEntrance: Bool = false) {
        let all = store.machineGroup.machines
        allGroups = Set(all.map(\.group))
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if let selectedGroup, !allGroups.contains(selectedGroup) {
            self.selectedGroup = nil
        }

        let filtered = all.filter { machine in
            if let selectedGroup, machine.group != selectedGroup { return false }
            if !searchText.isEmpty { return machine.isQualifiedForSearch(text: searchText) }
            return true
        }

        let names = Set(filtered.map(\.group)).sorted { lhs, rhs in
            if lhs.isEmpty { return false }
            if rhs.isEmpty { return true }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        sections = names.map { name in
            (name, filtered.filter { $0.group == name }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }

        if all.isEmpty {
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "server.rack")
            config.text = String(localized: "No Servers Yet")
            config.secondaryText = String(localized: "Add your first SSH server to monitor live metrics, browse SFTP files, and open Ghostty terminals.")
            var btn = UIButton.Configuration.rxProminentGlass()
            btn.title = String(localized: "New Server")
            btn.cornerStyle = .capsule
            config.button = btn
            config.buttonProperties.primaryAction = UIAction { _ in
                HapticsPreference.impact()
                ServerActions.edit(nil)
            }
            contentUnavailableConfiguration = config
        } else if filtered.isEmpty {
            let config = UIContentUnavailableConfiguration.search()
            contentUnavailableConfiguration = config
        } else {
            contentUnavailableConfiguration = nil
        }

        if layoutHasHero != !all.isEmpty {
            collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        }
        updateBarButtons()
        syncSessionObservers()
        collectionView.reloadData()
        refreshHeroMetrics()
        if animatedEntrance {
            collectionView.layoutIfNeeded()
            animateVisibleCards()
        }
    }

    private func refreshHeroMetrics() {
        guard let hero = cachedHero else { return }
        let all = store.machineGroup.machines
        var online = 0
        var offline = 0
        var connecting = 0
        for machine in all {
            guard let s = live.session(for: machine.id) else { continue }
            if s.phase == .connected && s.status.hasData {
                online += 1
            } else if case .failed = s.phase {
                offline += 1
            } else {
                connecting += 1
            }
        }
        let counts = Dictionary(grouping: all, by: \.group).mapValues(\.count)
        hero.configure(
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

    private func syncSessionObservers() {
        guard view.window != nil else { return }
        let activeIDs = Set(sections.flatMap(\.machines).map(\.id))
        for id in sessionCancellables.keys where !activeIDs.contains(id) {
            sessionCancellables.removeValue(forKey: id)
        }
        for id in activeIDs where sessionCancellables[id] == nil {
            guard let session = live.session(for: id) else { continue }
            sessionCancellables[id] = session.$lastUpdate
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.refreshHeroMetrics()
                    guard let indexPath = self.indexPath(for: id) else { return }
                    let machine = self.sections[self.sectionIndex(indexPath.section)].machines[indexPath.item]
                    let s = self.live.session(for: machine.id)
                    let state = ServerLiveState.of(id)
                    if let bento = self.collectionView.cellForItem(at: indexPath) as? ServerBentoCardCell {
                        bento.updateLive(session: s, state: state)
                    } else if let row = self.collectionView.cellForItem(at: indexPath) as? ServerCompactRowCell {
                        row.updateLive(session: s, state: state)
                    }
                    if let header = self.collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: indexPath.section)) as? ServersGroupHeaderView {
                        let sec = self.sections[self.sectionIndex(indexPath.section)]
                        let onlineInSec = sec.machines.filter {
                            guard let ms = self.live.session(for: $0.id) else { return false }
                            return ms.phase == .connected && ms.status.hasData
                        }.count
                        header.configure(name: sec.group, online: onlineInSec, total: sec.machines.count)
                    }
                }
        }
    }

    private func indexPath(for id: RDMachine.ID) -> IndexPath? {
        for (sec, group) in sections.enumerated() {
            if let row = group.machines.firstIndex(where: { $0.id == id }) {
                return IndexPath(item: row, section: showsRedactionBanner ? sec + 1 : sec)
            }
        }
        return nil
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchText = searchController.searchBar.text ?? ""
        reloadData()
    }

    private var showsRedactionBanner: Bool { store.machineRedacted != .none && !sections.isEmpty }
    private func zoomProvider(for machineID: RDMachine.ID) -> @MainActor () -> UIView? {
        { [weak self] in
            guard let self else { return nil }
            for (secIdx, section) in self.sections.enumerated() {
                if let itemIdx = section.machines.firstIndex(where: { $0.id == machineID }) {
                    let cvSection = self.showsRedactionBanner ? secIdx + 1 : secIdx
                    return self.collectionView.cellForItem(at: IndexPath(item: itemIdx, section: cvSection))?.contentView
                }
            }
            return nil
        }
    }

    private func openTerminal(for machineID: RDMachine.ID) {
        ZoomSourceRegistry.register(channel: .terminal, id: machineID, provider: zoomProvider(for: machineID))
        TerminalManager.shared.begin(for: machineID)
    }

    private func openFiles(for machineID: RDMachine.ID) {
        ZoomSourceRegistry.register(channel: .transfer, id: machineID, provider: zoomProvider(for: machineID))
        FileTransferManager.shared.begin(for: machineID)
    }

    private func sectionIndex(_ cvSection: Int) -> Int { showsRedactionBanner ? cvSection - 1 : cvSection }

    // MARK: UICollectionViewDataSource

    func numberOfSections(in _: UICollectionView) -> Int {
        sections.count + (showsRedactionBanner ? 1 : 0)
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if showsRedactionBanner, section == 0 { return 1 }
        return sections[sectionIndex(section)].machines.count
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        if kind == Self.heroKind {
            let hero = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: ServersHeroHeaderView.reuseID, for: indexPath) as! ServersHeroHeaderView
            cachedHero = hero
            hero.onSelectGroup = { [weak self] group in
                guard let self else { return }
                HapticsPreference.impact()
                self.selectedGroup = group
                self.reloadData(animatedEntrance: true)
            }
            hero.onChangeMode = { [weak self] mode in
                guard let self, mode != self.displayMode else { return }
                HapticsPreference.impact()
                self.displayMode = mode
                UserDefaults.standard.set(mode.rawValue, forKey: ServersDisplayMode.storageKey)
                self.collectionView.setCollectionViewLayout(self.makeLayout(), animated: !UIAccessibility.isReduceMotionEnabled)
                self.collectionView.reloadData()
                self.refreshHeroMetrics()
                self.collectionView.layoutIfNeeded()
                self.animateVisibleCards()
            }
            hero.onOpenMultiple = {
                HapticsPreference.impact()
                ServerActions.openTerminals()
            }
            refreshHeroMetrics()
            hero.setAnimationsActive(view.window != nil)
            return hero
        }

        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: ServersGroupHeaderView.reuseID, for: indexPath) as! ServersGroupHeaderView
        let sec = sections[sectionIndex(indexPath.section)]
        let onlineInSec = sec.machines.filter {
            guard let ms = live.session(for: $0.id) else { return false }
            return ms.phase == .connected && ms.status.hasData
        }.count
        header.configure(name: sec.group, online: onlineInSec, total: sec.machines.count)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if showsRedactionBanner, indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ServerRedactionBannerCell.reuseID, for: indexPath) as! ServerRedactionBannerCell
            cell.onShow = { [weak self] in self?.store.machineRedacted = .none }
            return cell
        }

        let machine = sections[sectionIndex(indexPath.section)].machines[indexPath.item]
        let identity = machine.associatedIdentity.flatMap(UUID.init(uuidString:)).map { store.identityGroup[$0] }
        let user = machine.loginUsername(with: identity)
        let endpoint = "\(user.isEmpty ? "" : "\(user)@")\(machine.remoteAddress)"
        let note = store.showServerNotes ? machine.trimmedComment : ""
        let port = machine.remotePort == "22" ? nil : machine.remotePort
        let session = live.session(for: machine.id)
        let state = ServerLiveState.of(machine.id)
        let groupBadge = (selectedGroup == nil && !machine.group.isEmpty) ? machine.group : nil

        if displayMode == .cards {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ServerBentoCardCell.reuseID, for: indexPath) as! ServerBentoCardCell
            cell.configure(
                machine: machine,
                endpoint: endpoint,
                port: port,
                groupBadge: groupBadge,
                note: note,
                redacted: store.machineRedacted,
                session: session,
                state: state,
                onTerminal: { [weak self] in
                    HapticsPreference.impact()
                    if let self {
                        self.openTerminal(for: machine.id)
                    } else {
                        TerminalManager.shared.begin(for: machine.id)
                    }
                },
                onFiles: { [weak self] in
                    HapticsPreference.impact()
                    if let self {
                        self.openFiles(for: machine.id)
                    } else {
                        FileTransferManager.shared.begin(for: machine.id)
                    }
                },
                onMonitor: { [weak self] in
                    HapticsPreference.impact()
                    ServerActions.openMonitor(machine.id, sourceViewProvider: self?.zoomProvider(for: machine.id))
                }
            )
            return cell
        } else {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ServerCompactRowCell.reuseID, for: indexPath) as! ServerCompactRowCell
            cell.configure(
                machine: machine,
                endpoint: endpoint,
                port: port,
                redacted: store.machineRedacted,
                session: session,
                state: state,
                onFiles: { [weak self] in
                    HapticsPreference.impact()
                    if let self {
                        self.openFiles(for: machine.id)
                    } else {
                        FileTransferManager.shared.begin(for: machine.id)
                    }
                }
            )
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if showsRedactionBanner, indexPath.section == 0 { return }
        HapticsPreference.impact()
        let machine = sections[sectionIndex(indexPath.section)].machines[indexPath.item]
        openTerminal(for: machine.id)
    }

    func collectionView(_: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point _: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, !(showsRedactionBanner && indexPath.section == 0) else { return nil }
        let id = sections[sectionIndex(indexPath.section)].machines[indexPath.item].id
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Open Terminal"), image: UIImage(systemName: "terminal")) { _ in
                    if let self { self.openTerminal(for: id) } else { TerminalManager.shared.begin(for: id) }
                },
                UIAction(title: String(localized: "Open Files"), image: UIImage(systemName: "folder")) { _ in
                    if let self { self.openFiles(for: id) } else { FileTransferManager.shared.begin(for: id) }
                },
                UIAction(title: String(localized: "Open Monitor"), image: UIImage(systemName: "waveform.path.ecg")) { _ in
                    ServerActions.openMonitor(id, sourceViewProvider: self?.zoomProvider(for: id))
                },
                UIAction(title: String(localized: "New Terminal"), image: UIImage(systemName: "plus.rectangle")) { _ in
                    if let self {
                        ZoomSourceRegistry.register(channel: .terminal, id: id, provider: self.zoomProvider(for: id))
                    }
                    TerminalManager.shared.begin(for: id, force: true)
                },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: String(localized: "Edit…"), image: UIImage(systemName: "pencil")) { _ in
                        ServerActions.edit(id, sourceViewProvider: self?.zoomProvider(for: id))
                    },
                    UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { _ in ServerActions.duplicate(id) },
                    UIAction(title: String(localized: "Copy Address"), image: UIImage(systemName: "doc.on.doc")) { _ in ServerActions.copyAddress(id) },
                    UIAction(title: String(localized: "Copy SSH Command"), image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in ServerActions.copyCommand(id) },
                    UIAction(title: String(localized: "Forget Host Key…"), image: UIImage(systemName: "key.slash")) { _ in ServerActions.forgetHostKey(id) },
                ]),
                UIAction(title: String(localized: "Delete…"), image: UIImage(systemName: "trash"), attributes: [.destructive]) { _ in ServerActions.delete([id]) },
            ])
        }
    }

    @objc private func onAdd() { ServerActions.edit(nil) }

    @objc private func onPullRefresh() {
        HapticsPreference.impact()
        reloadData(animatedEntrance: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.refreshControl.endRefreshing()
        }
    }
}

// MARK: - Grouped Fleet Summary Hero Header (Apple iOS 26 HIG)

@MainActor
private final class ServersHeroHeaderView: UICollectionReusableView {
    static let reuseID = "ServersHeroHeaderView"

    var onSelectGroup: ((String?) -> Void)?
    var onChangeMode: ((ServersDisplayMode) -> Void)?
    var onOpenMultiple: (() -> Void)?

    private let card = UIView()
    private let outerHalo = CAShapeLayer()
    private let innerHalo = CAShapeLayer()
    private let statusDot = UIView()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let modeCapsule: UIVisualEffectView = {
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            let v = UIVisualEffectView(effect: glass)
            v.cornerConfiguration = .capsule()
            return v
        }
        let v = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        v.layer.cornerRadius = 16
        v.layer.cornerCurve = .continuous
        v.clipsToBounds = true
        return v
    }()
    private let cardsModeBtn = UIButton(type: .system)
    private let listModeBtn = UIButton(type: .system)
    private var currentDisplayMode: ServersDisplayMode = .cards
    private let multiBtn = UIButton(type: .system)

    private let barTrack = UIView()
    private let onlineBar = CALayer()
    private let connBar = CALayer()
    private let offBar = CALayer()

    private let totalVal = UILabel()
    private let groupsVal = UILabel()
    private let offlineVal = UILabel()
    private let div1 = UIView()
    private let div2 = UIView()

    private let groupBar = ServersGroupFilterBar()

    private var onlineFrac: CGFloat = 0
    private var connFrac: CGFloat = 0
    private var offFrac: CGFloat = 0
    private var statusColor: UIColor = RXNativeColor.accent
    private var animActive = false
    private var shouldPulse = false
    private var lastHeadline = ""
    private var lastCardBounds: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        // Content cards use opaque grouped surfaces rather than Liquid Glass so
        // glass stays reserved for navigation bars, tab bars, and floating controls.
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.masksToBounds = false

        let dotHolder = UIView()
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 16),
            dotHolder.heightAnchor.constraint(equalToConstant: 16),
        ])
        for halo in [outerHalo, innerHalo] {
            halo.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
            halo.path = UIBezierPath(ovalIn: CGRect(x: 3.5, y: 3.5, width: 9, height: 9)).cgPath
            halo.fillColor = UIColor.clear.cgColor
            halo.lineWidth = 1.25
            halo.opacity = 0
            dotHolder.layer.addSublayer(halo)
        }
        statusDot.layer.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(statusDot)
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),
            statusDot.centerXAnchor.constraint(equalTo: dotHolder.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotHolder.centerYAnchor),
        ])

        headlineLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 0
        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        let textCol = UIStackView(arrangedSubviews: [headlineLabel, subtitleLabel])
        textCol.axis = .vertical
        textCol.spacing = 1.5
        textCol.setContentCompressionResistancePriority(.required, for: .horizontal)

        let modeStack = UIStackView(arrangedSubviews: [cardsModeBtn, listModeBtn])
        modeStack.axis = .horizontal
        modeStack.distribution = .fillEqually
        modeStack.spacing = 2
        modeStack.translatesAutoresizingMaskIntoConstraints = false
        modeCapsule.contentView.addSubview(modeStack)
        modeCapsule.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            modeCapsule.widthAnchor.constraint(equalToConstant: 78),
            modeCapsule.heightAnchor.constraint(equalToConstant: 32),
            modeStack.leadingAnchor.constraint(equalTo: modeCapsule.contentView.leadingAnchor, constant: 2),
            modeStack.trailingAnchor.constraint(equalTo: modeCapsule.contentView.trailingAnchor, constant: -2),
            modeStack.topAnchor.constraint(equalTo: modeCapsule.contentView.topAnchor, constant: 2),
            modeStack.bottomAnchor.constraint(equalTo: modeCapsule.contentView.bottomAnchor, constant: -2),
        ])
        cardsModeBtn.accessibilityLabel = String(localized: "Cards")
        listModeBtn.accessibilityLabel = String(localized: "List")
        cardsModeBtn.addAction(UIAction { [weak self] _ in
            guard let self, self.currentDisplayMode != .cards else { return }
            self.currentDisplayMode = .cards
            self.updateModeButtons(animated: true)
            self.onChangeMode?(.cards)
        }, for: .touchUpInside)
        listModeBtn.addAction(UIAction { [weak self] _ in
            guard let self, self.currentDisplayMode != .list else { return }
            self.currentDisplayMode = .list
            self.updateModeButtons(animated: true)
            self.onChangeMode?(.list)
        }, for: .touchUpInside)
        updateModeButtons(animated: false)
        modeCapsule.setContentHuggingPriority(.required, for: .horizontal)
        modeCapsule.setContentCompressionResistancePriority(.required, for: .horizontal)

        var btnCfg = UIButton.Configuration.rxGlass()
        btnCfg.image = UIImage(systemName: "rectangle.stack.badge.plus")
        btnCfg.preferredSymbolConfigurationForImage = .init(pointSize: 12, weight: .semibold)
        btnCfg.cornerStyle = .capsule
        if #available(iOS 26.0, *) {
            btnCfg.baseBackgroundColor = nil
        } else {
            btnCfg.baseBackgroundColor = .tertiarySystemFill
        }
        btnCfg.baseForegroundColor = .label
        btnCfg.contentInsets = .zero
        multiBtn.configuration = btnCfg
        multiBtn.accessibilityLabel = String(localized: "Open Multiple Terminals…")
        multiBtn.addAction(UIAction { [weak self] _ in self?.onOpenMultiple?() }, for: .touchUpInside)
        multiBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            multiBtn.widthAnchor.constraint(equalToConstant: 32),
            multiBtn.heightAnchor.constraint(equalToConstant: 32),
        ])
        multiBtn.setContentHuggingPriority(.required, for: .horizontal)
        multiBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let controlsRow = UIStackView(arrangedSubviews: [modeCapsule, multiBtn])
        controlsRow.axis = .horizontal
        controlsRow.alignment = .center
        controlsRow.spacing = 6
        controlsRow.setContentHuggingPriority(.required, for: .horizontal)
        controlsRow.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [dotHolder, textCol, controlsRow])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 10

        barTrack.backgroundColor = .tertiarySystemFill
        barTrack.layer.cornerRadius = 2.5
        barTrack.clipsToBounds = true
        barTrack.translatesAutoresizingMaskIntoConstraints = false
        barTrack.heightAnchor.constraint(equalToConstant: 5).isActive = true

        onlineBar.backgroundColor = UIColor.systemGreen.cgColor
        connBar.backgroundColor = UIColor.systemOrange.cgColor
        offBar.backgroundColor = UIColor.systemRed.cgColor
        for seg in [onlineBar, connBar, offBar] {
            seg.cornerRadius = 2.5
            barTrack.layer.addSublayer(seg)
        }

        let topHairline = UIView()
        topHairline.backgroundColor = UIColor.separator.withAlphaComponent(0.32)
        topHairline.translatesAutoresizingMaskIntoConstraints = false
        topHairline.heightAnchor.constraint(equalToConstant: 0.5).isActive = true

        func statItem(_ val: UILabel, title: String, icon: String, tint: UIColor) -> UIView {
            let wrap = UIView()
            val.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
            val.textColor = .label
            val.textAlignment = .center

            let iv = UIImageView(image: UIImage(systemName: icon))
            iv.tintColor = tint
            iv.preferredSymbolConfiguration = .init(pointSize: 10.5, weight: .semibold)
            iv.contentMode = .scaleAspectFit
            let t = UILabel()
            t.text = title
            t.font = .systemFont(ofSize: 11.5, weight: .medium)
            t.textColor = .secondaryLabel
            let captionRow = UIStackView(arrangedSubviews: [iv, t])
            captionRow.axis = .horizontal
            captionRow.alignment = .center
            captionRow.spacing = 4

            let col = UIStackView(arrangedSubviews: [val, captionRow])
            col.axis = .vertical
            col.alignment = .center
            col.spacing = 2
            col.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(col)
            NSLayoutConstraint.activate([
                col.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
                col.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 2),
                col.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
                col.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor, constant: 4),
                col.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor, constant: -4),
            ])
            return wrap
        }

        for div in [div1, div2] {
            div.backgroundColor = UIColor.separator.withAlphaComponent(0.32)
            div.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                div.widthAnchor.constraint(equalToConstant: 0.5),
                div.heightAnchor.constraint(equalToConstant: 26),
            ])
        }

        let s0 = statItem(totalVal, title: String(localized: "Servers"), icon: "server.rack", tint: RXNativeColor.accent)
        let s1 = statItem(groupsVal, title: String(localized: "Groups"), icon: "square.stack.3d.up", tint: .secondaryLabel)
        let s2 = statItem(offlineVal, title: String(localized: "Offline"), icon: "wifi.slash", tint: .secondaryLabel)

        let statsRow = UIStackView(arrangedSubviews: [s0, div1, s1, div2, s2])
        statsRow.axis = .horizontal
        statsRow.alignment = .center
        statsRow.distribution = .fill
        NSLayoutConstraint.activate([
            s1.widthAnchor.constraint(equalTo: s0.widthAnchor),
            s2.widthAnchor.constraint(equalTo: s0.widthAnchor),
        ])

        let inner = UIStackView(arrangedSubviews: [topRow, barTrack, topHairline, statsRow])
        inner.axis = .vertical
        inner.spacing = 12
        inner.setCustomSpacing(10, after: barTrack)
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])

        groupBar.translatesAutoresizingMaskIntoConstraints = false
        groupBar.heightAnchor.constraint(equalToConstant: 36).isActive = true
        groupBar.onSelect = { [weak self] id in
            self?.onSelectGroup?(id)
        }

        let cardWrap = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        cardWrap.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: cardWrap.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: cardWrap.trailingAnchor, constant: -16),
            card.topAnchor.constraint(equalTo: cardWrap.topAnchor),
            card.bottomAnchor.constraint(equalTo: cardWrap.bottomAnchor),
        ])

        let outer = UIStackView(arrangedSubviews: [cardWrap, groupBar])
        outer.axis = .vertical
        outer.spacing = 12
        outer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: leadingAnchor),
            outer.trailingAnchor.constraint(equalTo: trailingAnchor),
            outer.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            outer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])

        applyColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if card.bounds != lastCardBounds {
            lastCardBounds = card.bounds
            card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 22).cgPath
        }
        layoutSegments(animated: false)
    }

    func setAnimationsActive(_ active: Bool) {
        animActive = active && !UIAccessibility.isReduceMotionEnabled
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
        mode: ServersDisplayMode,
        liveEnabled: Bool
    ) {
        let denom = max(1, total)
        onlineFrac = CGFloat(online) / CGFloat(denom)
        connFrac = CGFloat(connecting) / CGFloat(denom)
        offFrac = CGFloat(offline) / CGFloat(denom)
        shouldPulse = liveEnabled && (online > 0 || connecting > 0)

        let allOnline = total > 0 && online == total
        statusColor = !liveEnabled ? .secondaryLabel : (allOnline ? .systemGreen : (online > 0 ? .systemOrange : (connecting > 0 ? RXNativeColor.accent : (offline > 0 ? .systemRed : .secondaryLabel))))

        let nextHeadline = liveEnabled
            ? String(localized: "\(online) of \(total) servers online")
            : String(localized: "Active SSH nodes")
        if nextHeadline != lastHeadline {
            let hadPrior = !lastHeadline.isEmpty
            lastHeadline = nextHeadline
            headlineLabel.rxSetNumericText(nextHeadline, animated: animActive && hadPrior)
        }
        subtitleLabel.text = String(localized: "Tap to connect · Hold for actions")
        totalVal.rxSetNumericText("\(total)", animated: animActive)
        groupsVal.rxSetNumericText("\(groups.count)", animated: animActive)
        offlineVal.rxSetNumericText("\(offline)", animated: animActive)
        offlineVal.textColor = offline > 0 ? .systemRed : .label

        if currentDisplayMode != mode {
            currentDisplayMode = mode
            updateModeButtons(animated: animActive)
        }
        barTrack.isHidden = !liveEnabled
        applyColors()
        layoutSegments(animated: animActive)
        syncAnimations()

        groupBar.isHidden = groups.isEmpty
        var pills: [ServersGroupFilterBar.Item] = [
            .init(id: nil, title: String(localized: "All Groups"), count: total),
        ]
        for grp in groups {
            pills.append(.init(id: grp, title: grp, count: groupCounts[grp] ?? 0))
        }
        groupBar.configure(items: pills, selectedID: selectedGroup, animated: animActive)
    }

    private func updateModeButtons(animated: Bool) {
        let apply = {
            let items: [(UIButton, String, Bool)] = [
                (self.cardsModeBtn, "square.grid.2x2", self.currentDisplayMode == .cards),
                (self.listModeBtn, "list.bullet", self.currentDisplayMode == .list),
            ]
            for (btn, symbol, selected) in items {
                var cfg = selected ? UIButton.Configuration.rxProminentGlass() : UIButton.Configuration.plain()
                cfg.image = UIImage(
                    systemName: symbol,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: selected ? .semibold : .medium)
                )
                cfg.cornerStyle = .capsule
                cfg.contentInsets = .zero
                if selected {
                    cfg.baseBackgroundColor = RXNativeColor.accentSolid
                    cfg.baseForegroundColor = .white
                } else {
                    cfg.baseForegroundColor = .secondaryLabel
                }
                btn.configuration = cfg
            }
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
    }

    private func applyColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.borderWidth = 0.5
        card.layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.045)).resolvedColor(with: traitCollection).cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = isDark ? 0.0 : 0.04
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 2)
        statusDot.backgroundColor = statusColor
        outerHalo.strokeColor = statusColor.withAlphaComponent(0.45).resolvedColor(with: traitCollection).cgColor
        innerHalo.strokeColor = statusColor.withAlphaComponent(0.32).resolvedColor(with: traitCollection).cgColor
    }

    private func layoutSegments(animated: Bool) {
        let w = barTrack.bounds.width
        let h = barTrack.bounds.height
        guard w > 2 else { return }
        let ow = onlineFrac > 0 ? max(h, w * onlineFrac) : 0
        let cw = connFrac > 0 ? max(h, w * connFrac) : 0
        let fw = offFrac > 0 ? max(h, w * offFrac) : 0
        let apply = {
            self.onlineBar.frame = CGRect(x: 0, y: 0, width: min(w, ow), height: h)
            let cx = ow > 0 ? ow + 2 : 0
            self.connBar.frame = CGRect(x: min(w, cx), y: 0, width: max(0, min(w - cx, cw)), height: h)
            let fx = (ow > 0 ? ow + 2 : 0) + (cw > 0 ? cw + 2 : 0)
            self.offBar.frame = CGRect(x: min(w, fx), y: 0, width: max(0, min(w - fx, fw)), height: h)
        }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.36)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        apply()
        CATransaction.commit()
    }

    private func syncAnimations() {
        for layer in [outerHalo, innerHalo] {
            layer.removeAllAnimations()
        }
        guard animActive, shouldPulse else {
            outerHalo.opacity = 0
            innerHalo.opacity = 0
            return
        }
        for (idx, halo) in [outerHalo, innerHalo].enumerated() {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.80
            scale.toValue = 2.05
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.65
            opacity.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = 2.1
            group.beginTime = CACurrentMediaTime() + Double(idx) * 1.05
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            halo.add(group, forKey: "sonar")
        }
    }
}

// MARK: - Unified Accent Group Filter Bar

private final class ServersGroupFilterBar: UIView {
    struct Item: Equatable {
        let id: String?
        let title: String
        let count: Int
    }

    var onSelect: ((String?) -> Void)?

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var pills: [PillControl] = []
    private var lastItems: [Item] = []
    private var selectedID: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(items: [Item], selectedID: String?, animated: Bool) {
        let itemsChanged = items != lastItems
        let selChanged = selectedID != self.selectedID
        lastItems = items
        self.selectedID = selectedID

        if itemsChanged {
            pills.removeAll()
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for item in items {
                let pill = PillControl(item: item) { [weak self] id in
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
                pill.setActive(pill.item.id == selectedID)
            }
        }
        if allowAnim {
            UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: apply)
        } else {
            apply()
        }

        if selChanged, let active = pills.first(where: { $0.item.id == selectedID }) {
            let rect = active.convert(active.bounds, to: scrollView)
            if rect.width > 1 {
                scrollView.scrollRectToVisible(rect.insetBy(dx: -16, dy: 0), animated: allowAnim)
            }
        }
    }

    private final class PillControl: UIControl {
        let item: Item
        private let onTap: (String?) -> Void
        private let titleLabel = UILabel()
        private let countBadge = UIView()
        private let countLabel = UILabel()
        private var isActive = false

        init(item: Item, onTap: @escaping (String?) -> Void) {
            self.item = item
            self.onTap = onTap
            super.init(frame: .zero)

            layer.cornerRadius = 17
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.5
            translatesAutoresizingMaskIntoConstraints = false
            heightAnchor.constraint(equalToConstant: 34).isActive = true

            titleLabel.text = item.title
            titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            titleLabel.numberOfLines = 1
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            countBadge.layer.cornerRadius = 8.5
            countBadge.layer.cornerCurve = .continuous
            countBadge.isUserInteractionEnabled = false
            countLabel.text = "\(item.count)"
            countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            countLabel.translatesAutoresizingMaskIntoConstraints = false
            countBadge.addSubview(countLabel)
            NSLayoutConstraint.activate([
                countLabel.leadingAnchor.constraint(equalTo: countBadge.leadingAnchor, constant: 6),
                countLabel.trailingAnchor.constraint(equalTo: countBadge.trailingAnchor, constant: -6),
                countLabel.topAnchor.constraint(equalTo: countBadge.topAnchor, constant: 1.5),
                countLabel.bottomAnchor.constraint(equalTo: countBadge.bottomAnchor, constant: -1.5),
            ])

            let row = UIStackView(arrangedSubviews: [titleLabel, countBadge])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 6
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
                row.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])

            accessibilityLabel = "\(item.title), \(item.count)"
            addAction(UIAction { [weak self] _ in
                UIView.animate(withDuration: 0.10, delay: 0, options: [.allowUserInteraction]) {
                    self?.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
                }
            }, for: [.touchDown, .touchDragEnter])
            addAction(UIAction { [weak self] _ in
                UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.5, options: [.allowUserInteraction]) {
                    self?.transform = .identity
                }
            }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onTap(self.item.id)
            }, for: .touchUpInside)

            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PillControl, _) in
                view.updateAppearance()
            }
            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func setActive(_ active: Bool) {
            isActive = active
            accessibilityTraits = active ? [.button, .selected] : [.button]
            updateAppearance()
        }

        private func updateAppearance() {
            let isDark = traitCollection.userInterfaceStyle == .dark
            let accent = RXNativeColor.accent.resolvedColor(with: traitCollection)
            if isActive {
                backgroundColor = accent
                layer.borderColor = UIColor.clear.cgColor
                titleLabel.textColor = .white
                countBadge.backgroundColor = UIColor.white.withAlphaComponent(0.24)
                countLabel.textColor = .white
            } else {
                backgroundColor = .secondarySystemGroupedBackground
                layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.06)).resolvedColor(with: traitCollection).cgColor
                titleLabel.textColor = .label
                countBadge.backgroundColor = .tertiarySystemFill
                countLabel.textColor = .secondaryLabel
            }
        }
    }
}

// MARK: - Group Section Header

private final class ServersGroupHeaderView: UICollectionReusableView {
    static let reuseID = "ServersGroupHeaderView"
    private let iconView = UIImageView(image: UIImage(systemName: "square.stack.3d.up"))
    private let titleLabel = UILabel()
    private let pill = ServerBadgeLabel(insets: UIEdgeInsets(top: 2.5, left: 8, bottom: 2.5, right: 8))

    override init(frame: CGRect) {
        super.init(frame: frame)
        iconView.tintColor = .secondaryLabel
        iconView.preferredSymbolConfiguration = .init(pointSize: 11.5, weight: .semibold)
        iconView.contentMode = .scaleAspectFit
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .secondaryLabel
        pill.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        pill.layer.cornerRadius = 8.5
        pill.layer.masksToBounds = true
        let row = UIStackView(arrangedSubviews: [iconView, titleLabel, UIView(), pill])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(name: String, online: Int, total: Int) {
        titleLabel.text = name.isEmpty ? String(localized: "Ungrouped") : name
        pill.text = online > 0 ? "\(online)/\(total)" : "\(total)"
        pill.textColor = online > 0 ? .systemGreen : .secondaryLabel
        pill.backgroundColor = online > 0 ? UIColor.systemGreen.withAlphaComponent(0.13) : .tertiarySystemFill
    }
}

// MARK: - Redaction Banner Cell

private final class ServerRedactionBannerCell: UICollectionViewCell {
    static let reuseID = "ServerRedactionBannerCell"
    var onShow: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.12)
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.systemOrange.withAlphaComponent(0.24).cgColor
        let icon = UIImageView(image: UIImage(systemName: "eye.slash.fill"))
        icon.tintColor = .systemOrange
        icon.contentMode = .scaleAspectFit
        let lbl = UILabel()
        lbl.text = String(localized: "Sensitive server details are hidden")
        lbl.font = .preferredFont(forTextStyle: .subheadline)
        lbl.numberOfLines = 0
        var cfg = UIButton.Configuration.rxGlass()
        cfg.title = String(localized: "Show")
        cfg.cornerStyle = .capsule
        cfg.buttonSize = .small
        let btn = UIButton(configuration: cfg)
        btn.tintColor = .systemOrange
        btn.addAction(UIAction { [weak self] _ in self?.onShow?() }, for: .touchUpInside)
        btn.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, lbl, btn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
}

// MARK: - Grouped Server Card Cell (Apple iOS 26 HIG)

private final class ServerBentoCardCell: UICollectionViewCell {
    static let reuseID = "ServerBentoCardCell"

    private let card = UIView()
    private let highlightOverlay = UIView()
    private let avatarBox = UIView()
    private let flagLabel = UILabel()
    private let iconView = UIImageView(image: UIImage(systemName: "server.rack"))
    private let dotRing = UIView()
    private let statusDot = UIView()

    private let nameLabel = UILabel()
    private let portBadge = ServerBadgeLabel(insets: UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6))
    private let groupBadge = ServerBadgeLabel(insets: UIEdgeInsets(top: 2.5, left: 7, bottom: 2.5, right: 7))
    private let addrLabel = UILabel()
    private let osBadge = UIView()
    private let osIconView = UIImageView()
    private let noteLabel = UILabel()

    private let metricsWrap = UIStackView()
    private let gaugesRow = UIStackView()
    private let cpuTile = ServerMetricTile(title: "CPU", baseColor: RXNativeColor.accent)
    private let memTile = ServerMetricTile(title: "MEM", baseColor: RXNativeColor.series2)
    private let diskTile = ServerMetricTile(title: "DISK", baseColor: .systemPurple)
    private let statePill = ServerBadgeLabel(insets: UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10))
    private let stateRow = UIStackView()

    private let divider = UIView()
    private let termBtn = UIButton(type: .system)
    private let filesBtn = UIButton(type: .system)
    private let monitorBtn = UIButton(type: .system)

    private var onTerminal: (() -> Void)?
    private var onFiles: (() -> Void)?
    private var onMonitor: (() -> Void)?
    private var lastMachineID: RDMachine.ID?
    private var lastCardBounds: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.masksToBounds = false
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        highlightOverlay.backgroundColor = UIColor.label.withAlphaComponent(0.035)
        highlightOverlay.layer.cornerRadius = 22
        highlightOverlay.layer.cornerCurve = .continuous
        highlightOverlay.alpha = 0
        highlightOverlay.isUserInteractionEnabled = false
        highlightOverlay.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(highlightOverlay)
        NSLayoutConstraint.activate([
            highlightOverlay.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            highlightOverlay.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            highlightOverlay.topAnchor.constraint(equalTo: card.topAnchor),
            highlightOverlay.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        avatarBox.layer.cornerRadius = 12
        avatarBox.layer.cornerCurve = .continuous
        avatarBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarBox.widthAnchor.constraint(equalToConstant: 44),
            avatarBox.heightAnchor.constraint(equalToConstant: 44),
        ])

        flagLabel.font = .systemFont(ofSize: 23)
        flagLabel.textAlignment = .center
        iconView.tintColor = .secondaryLabel
        iconView.preferredSymbolConfiguration = .init(pointSize: 18, weight: .medium)
        iconView.contentMode = .scaleAspectFit
        flagLabel.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        avatarBox.addSubview(flagLabel)
        avatarBox.addSubview(iconView)
        NSLayoutConstraint.activate([
            flagLabel.centerXAnchor.constraint(equalTo: avatarBox.centerXAnchor),
            flagLabel.centerYAnchor.constraint(equalTo: avatarBox.centerYAnchor),
            iconView.centerXAnchor.constraint(equalTo: avatarBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: avatarBox.centerYAnchor),
        ])

        dotRing.layer.cornerRadius = 7.5
        dotRing.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 4.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotRing.addSubview(statusDot)
        avatarBox.addSubview(dotRing)
        NSLayoutConstraint.activate([
            dotRing.widthAnchor.constraint(equalToConstant: 15),
            dotRing.heightAnchor.constraint(equalToConstant: 15),
            dotRing.trailingAnchor.constraint(equalTo: avatarBox.trailingAnchor, constant: 3),
            dotRing.bottomAnchor.constraint(equalTo: avatarBox.bottomAnchor, constant: 3),
            statusDot.widthAnchor.constraint(equalToConstant: 9),
            statusDot.heightAnchor.constraint(equalToConstant: 9),
            statusDot.centerXAnchor.constraint(equalTo: dotRing.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotRing.centerYAnchor),
        ])

        nameLabel.font = .systemFont(ofSize: 16.5, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 0

        for b in [portBadge, groupBadge] {
            b.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
            b.textColor = .secondaryLabel
            b.cornerRadius = 6.5
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        let nameRow = UIStackView(arrangedSubviews: [nameLabel, portBadge, UIView(), groupBadge])
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = 6

        addrLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        addrLabel.textColor = .secondaryLabel
        addrLabel.numberOfLines = 0

        osBadge.layer.cornerRadius = 4.5
        osBadge.layer.cornerCurve = .continuous
        osBadge.layer.borderWidth = 0.5
        osBadge.isHidden = true
        osBadge.translatesAutoresizingMaskIntoConstraints = false
        osIconView.contentMode = .scaleAspectFit
        osIconView.translatesAutoresizingMaskIntoConstraints = false
        osBadge.addSubview(osIconView)
        NSLayoutConstraint.activate([
            osBadge.widthAnchor.constraint(equalToConstant: 16),
            osBadge.heightAnchor.constraint(equalToConstant: 16),
            osIconView.widthAnchor.constraint(equalToConstant: 11),
            osIconView.heightAnchor.constraint(equalToConstant: 11),
            osIconView.centerXAnchor.constraint(equalTo: osBadge.centerXAnchor),
            osIconView.centerYAnchor.constraint(equalTo: osBadge.centerYAnchor),
        ])

        let addrRow = UIStackView(arrangedSubviews: [osBadge, addrLabel])
        addrRow.axis = .horizontal
        addrRow.alignment = .center
        addrRow.spacing = 5

        let titleCol = UIStackView(arrangedSubviews: [nameRow, addrRow])
        titleCol.axis = .vertical
        titleCol.spacing = 2.5

        let head = UIStackView(arrangedSubviews: [avatarBox, titleCol])
        head.axis = .horizontal
        head.alignment = .center
        head.spacing = 12

        noteLabel.font = .preferredFont(forTextStyle: .caption1)
        noteLabel.textColor = .tertiaryLabel
        noteLabel.numberOfLines = 0

        gaugesRow.axis = .horizontal
        gaugesRow.distribution = .fillEqually
        gaugesRow.spacing = 8
        gaugesRow.addArrangedSubview(cpuTile)
        gaugesRow.addArrangedSubview(memTile)
        gaugesRow.addArrangedSubview(diskTile)

        statePill.font = .systemFont(ofSize: 12, weight: .semibold)
        statePill.cornerRadius = 9
        stateRow.axis = .horizontal
        stateRow.alignment = .center
        stateRow.addArrangedSubview(statePill)
        stateRow.addArrangedSubview(UIView())

        metricsWrap.axis = .vertical
        metricsWrap.spacing = 6
        metricsWrap.addArrangedSubview(gaugesRow)
        metricsWrap.addArrangedSubview(stateRow)

        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.30)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true

        func wireAction(_ btn: UIButton, title: String, symbol: String, action: @escaping () -> Void) {
            var cfg = UIButton.Configuration.rxGlass()
            cfg.title = title
            cfg.image = UIImage(systemName: symbol)
            cfg.imagePadding = 5
            cfg.preferredSymbolConfigurationForImage = .init(pointSize: 11.5, weight: .semibold)
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 7.5, leading: 10, bottom: 7.5, trailing: 10)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 12.5, weight: .semibold)
                return out
            }
            btn.configuration = cfg
            btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        }

        wireAction(termBtn, title: String(localized: "Terminal"), symbol: "terminal.fill") { [weak self] in self?.onTerminal?() }
        wireAction(filesBtn, title: String(localized: "Files"), symbol: "folder.fill") { [weak self] in self?.onFiles?() }
        wireAction(monitorBtn, title: String(localized: "Monitor"), symbol: "waveform.path.ecg") { [weak self] in self?.onMonitor?() }

        let actionsRow = UIStackView(arrangedSubviews: [termBtn, filesBtn, monitorBtn])
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [head, noteLabel, metricsWrap, divider, actionsRow])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(10, after: metricsWrap)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Self, _) in
            cell.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if card.bounds != lastCardBounds {
            lastCardBounds = card.bounds
            card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 22).cgPath
        }
    }

    override var isHighlighted: Bool {
        didSet {
            let target = isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
            UIView.animate(withDuration: isHighlighted ? 0.10 : 0.30, delay: 0, usingSpringWithDamping: 0.76, initialSpringVelocity: 0.45, options: [.allowUserInteraction]) {
                self.card.transform = target
                self.highlightOverlay.alpha = self.isHighlighted ? 1 : 0
            }
        }
    }

    private func applyAppearance() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let accent = RXNativeColor.accent.resolvedColor(with: traitCollection)
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.borderWidth = 0.5
        card.layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.045)).resolvedColor(with: traitCollection).cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = isDark ? 0.0 : 0.038
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 2)

        let badgeBg = UIColor.tertiarySystemFill
        portBadge.backgroundColor = badgeBg
        groupBadge.backgroundColor = badgeBg
        portBadge.textColor = .secondaryLabel
        groupBadge.textColor = .secondaryLabel
        avatarBox.backgroundColor = .tertiarySystemGroupedBackground
        dotRing.backgroundColor = .secondarySystemGroupedBackground

        var tCfg = UIButton.Configuration.rxProminentGlass()
        tCfg.title = termBtn.configuration?.title
        tCfg.image = termBtn.configuration?.image
        tCfg.imagePadding = 5
        tCfg.preferredSymbolConfigurationForImage = .init(pointSize: 11.5, weight: .semibold)
        tCfg.cornerStyle = .capsule
        tCfg.contentInsets = NSDirectionalEdgeInsets(top: 7.5, leading: 10, bottom: 7.5, trailing: 10)
        tCfg.titleTextAttributesTransformer = termBtn.configuration?.titleTextAttributesTransformer
        tCfg.baseBackgroundColor = accent.withAlphaComponent(isDark ? 0.30 : 0.14)
        tCfg.baseForegroundColor = accent
        termBtn.configuration = tCfg

        for secBtn in [filesBtn, monitorBtn] {
            var cfg = secBtn.configuration
            if #available(iOS 26.0, *) {
                cfg?.baseBackgroundColor = nil
            } else {
                cfg?.baseBackgroundColor = .tertiarySystemFill
            }
            cfg?.baseForegroundColor = .label
            secBtn.configuration = cfg
        }
    }

    func configure(
        machine: RDMachine,
        endpoint: String,
        port: String?,
        groupBadge group: String?,
        note: String,
        redacted: RDMachine.RedactedLevel,
        session: MonitorSession?,
        state: ServerLiveState,
        onTerminal: @escaping () -> Void,
        onFiles: @escaping () -> Void,
        onMonitor: @escaping () -> Void
    ) {
        self.onTerminal = onTerminal
        self.onFiles = onFiles
        self.onMonitor = onMonitor

        if let flag = machine.countryFlag {
            flagLabel.text = flag
            flagLabel.isHidden = false
            iconView.isHidden = true
        } else {
            flagLabel.isHidden = true
            iconView.isHidden = false
        }
        nameLabel.text = redacted == .all ? "••••" : machine.name
        addrLabel.text = redacted != .none ? "••••" : endpoint

        if let port, redacted == .none {
            portBadge.text = ":\(port)"
            portBadge.isHidden = false
        } else {
            portBadge.isHidden = true
        }

        if let group, redacted != .all {
            groupBadge.text = group
            groupBadge.isHidden = false
        } else {
            groupBadge.isHidden = true
        }

        if !note.isEmpty, redacted == .none {
            noteLabel.text = note
            noteLabel.isHidden = false
        } else {
            noteLabel.isHidden = true
        }

        let changed = (lastMachineID != machine.id)
        lastMachineID = machine.id
        updateLive(session: session, state: state, reset: changed)
    }

    func updateLive(session: MonitorSession?, state: ServerLiveState, reset: Bool = false) {
        let phase = session?.phase
        let release = session?.status.system.releaseName ?? ""
        if let osImg = OSLogo.platformImage(for: release) {
            let tint = OSLogo.platformTintColor(for: release)
            osIconView.image = osImg
            osIconView.tintColor = tint
            osBadge.backgroundColor = tint.withAlphaComponent(0.14)
            osBadge.layer.borderColor = tint.withAlphaComponent(0.24).cgColor
            osBadge.isHidden = false
        } else {
            osBadge.isHidden = true
        }
        if let cpu = state.cpu, let mem = state.memory {
            statusDot.backgroundColor = .systemGreen
            cpuTile.update(percent: cpu, reset: reset)
            memTile.update(percent: mem, reset: reset)
            if let disk = state.disk ?? (session?.status.fileSystem.elements.first(where: { $0.mountPoint == "/" })
                ?? session?.status.fileSystem.elements.max(by: { $0.percent < $1.percent })).map({ Double($0.percent) })
            {
                diskTile.update(percent: disk, reset: reset)
                diskTile.isHidden = false
            } else {
                diskTile.isHidden = true
            }
            gaugesRow.isHidden = false
            stateRow.isHidden = true
            metricsWrap.isHidden = false
        } else if case .failed = phase {
            statusDot.backgroundColor = .systemRed
            statePill.text = "● \(String(localized: "Offline"))"
            statePill.textColor = .systemRed
            statePill.backgroundColor = UIColor.systemRed.withAlphaComponent(0.12)
            gaugesRow.isHidden = true
            stateRow.isHidden = false
            metricsWrap.isHidden = false
        } else if session != nil {
            statusDot.backgroundColor = .systemOrange
            statePill.text = String(localized: "Connecting…")
            statePill.textColor = .secondaryLabel
            statePill.backgroundColor = .tertiarySystemFill
            gaugesRow.isHidden = true
            stateRow.isHidden = false
            metricsWrap.isHidden = false
        } else {
            statusDot.backgroundColor = .tertiaryLabel
            metricsWrap.isHidden = true
        }
    }
}

// MARK: - Equal-Width Metric Tile (Apple iOS 26 style)

private final class ServerMetricTile: UIView {
    private let baseColor: UIColor
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let track = UIView()
    private let fill = CALayer()
    private var fraction: CGFloat = 0
    private var lastPercent: Double = 0

    init(title: String, baseColor: UIColor) {
        self.baseColor = baseColor
        super.init(frame: .zero)
        backgroundColor = .tertiarySystemGroupedBackground
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous

        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabel

        valueLabel.text = "—"
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        valueLabel.textColor = .label
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        let top = UIStackView(arrangedSubviews: [titleLabel, UIView(), valueLabel])
        top.axis = .horizontal
        top.alignment = .firstBaseline
        top.spacing = 4

        track.layer.cornerRadius = 2
        track.clipsToBounds = true
        track.translatesAutoresizingMaskIntoConstraints = false
        track.heightAnchor.constraint(equalToConstant: 4).isActive = true

        fill.cornerRadius = 2
        track.layer.addSublayer(fill)

        let col = UIStackView(arrangedSubviews: [top, track])
        col.axis = .vertical
        col.spacing = 5
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            col.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            col.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            col.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (tile: ServerMetricTile, _) in
            tile.applyColor()
        }
        applyColor()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.28)
        let w = track.bounds.width
        let fillW = fraction > 0 ? max(4, w * fraction) : 0
        fill.frame = CGRect(x: 0, y: 0, width: min(w, fillW), height: track.bounds.height)
        CATransaction.commit()
    }

    private func applyColor() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        track.backgroundColor = UIColor.label.withAlphaComponent(isDark ? 0.14 : 0.08)
        let semantic = RXNativeColor.usage(lastPercent, base: baseColor).resolvedColor(with: traitCollection)
        fill.backgroundColor = semantic.cgColor
        valueLabel.textColor = lastPercent >= 75 ? semantic : .label
    }

    func update(percent: Double, reset: Bool = false) {
        let clamped = max(0, min(100, percent))
        lastPercent = clamped
        fraction = CGFloat(clamped / 100.0)
        valueLabel.rxSetNumericText("\(Int(clamped.rounded()))%", reset: reset)
        applyColor()
        setNeedsLayout()
    }
}

// MARK: - Compact Row Cell (List Density)

private final class ServerCompactRowCell: UICollectionViewCell {
    static let reuseID = "ServerCompactRowCell"

    private let flagLabel = UILabel()
    private let iconView = UIImageView(image: UIImage(systemName: "server.rack"))
    private let dotRing = UIView()
    private let statusDot = UIView()
    private let nameLabel = UILabel()
    private let addrLabel = UILabel()
    private let cpuBadge = ServerBadgeLabel(insets: UIEdgeInsets(top: 3.5, left: 7.5, bottom: 3.5, right: 7.5))
    private let filesBtn = UIButton(type: .system)
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
    private var onFiles: (() -> Void)?
    private var lastMachineID: RDMachine.ID?
    private var lastBounds: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.masksToBounds = false

        let avatar = UIView()
        avatar.backgroundColor = .tertiarySystemGroupedBackground
        avatar.layer.cornerRadius = 9
        avatar.layer.cornerCurve = .continuous
        avatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([avatar.widthAnchor.constraint(equalToConstant: 36), avatar.heightAnchor.constraint(equalToConstant: 36)])
        flagLabel.font = .systemFont(ofSize: 20)
        iconView.tintColor = .secondaryLabel
        iconView.preferredSymbolConfiguration = .init(pointSize: 15.5, weight: .medium)
        flagLabel.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        avatar.addSubview(flagLabel)
        avatar.addSubview(iconView)
        dotRing.backgroundColor = .secondarySystemGroupedBackground
        dotRing.layer.cornerRadius = 6
        dotRing.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        dotRing.addSubview(statusDot)
        avatar.addSubview(dotRing)
        NSLayoutConstraint.activate([
            flagLabel.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            flagLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            iconView.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            dotRing.widthAnchor.constraint(equalToConstant: 12),
            dotRing.heightAnchor.constraint(equalToConstant: 12),
            dotRing.trailingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 2),
            dotRing.bottomAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 2),
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),
            statusDot.centerXAnchor.constraint(equalTo: dotRing.centerXAnchor),
            statusDot.centerYAnchor.constraint(equalTo: dotRing.centerYAnchor),
        ])

        nameLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        nameLabel.numberOfLines = 0
        addrLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        addrLabel.textColor = .secondaryLabel
        addrLabel.numberOfLines = 0
        let ts = UIStackView(arrangedSubviews: [nameLabel, addrLabel])
        ts.axis = .vertical
        ts.spacing = 1.5

        cpuBadge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        cpuBadge.cornerRadius = 7.5
        cpuBadge.backgroundColor = .tertiarySystemGroupedBackground
        cpuBadge.setContentHuggingPriority(.required, for: .horizontal)
        cpuBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        var cfg = UIButton.Configuration.rxGlass()
        cfg.image = UIImage(systemName: "folder.fill")
        cfg.preferredSymbolConfigurationForImage = .init(pointSize: 11.5, weight: .semibold)
        cfg.cornerStyle = .capsule
        cfg.contentInsets = .zero
        if #available(iOS 26.0, *) {
            cfg.baseBackgroundColor = nil
        } else {
            cfg.baseBackgroundColor = .tertiarySystemFill
        }
        cfg.baseForegroundColor = .secondaryLabel
        filesBtn.configuration = cfg
        filesBtn.addAction(UIAction { [weak self] _ in self?.onFiles?() }, for: .touchUpInside)
        filesBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            filesBtn.widthAnchor.constraint(equalToConstant: 30),
            filesBtn.heightAnchor.constraint(equalToConstant: 30),
        ])
        filesBtn.setContentHuggingPriority(.required, for: .horizontal)
        filesBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevron.tintColor = .tertiaryLabel
        chevron.preferredSymbolConfiguration = .init(pointSize: 11.5, weight: .semibold)
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [avatar, ts, cpuBadge, filesBtn, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Self, _) in
            cell.updateBorder()
        }
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if contentView.bounds != lastBounds {
            lastBounds = contentView.bounds
            contentView.layer.shadowPath = UIBezierPath(roundedRect: contentView.bounds, cornerRadius: 16).cgPath
        }
    }

    private func updateBorder() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        contentView.layer.borderColor = (isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.045)).resolvedColor(with: traitCollection).cgColor
        contentView.layer.shadowColor = UIColor.black.cgColor
        contentView.layer.shadowOpacity = isDark ? 0.0 : 0.032
        contentView.layer.shadowRadius = 7
        contentView.layer.shadowOffset = CGSize(width: 0, height: 1.5)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: isHighlighted ? 0.1 : 0.26, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.5) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(
        machine: RDMachine,
        endpoint: String,
        port: String?,
        redacted: RDMachine.RedactedLevel,
        session: MonitorSession?,
        state: ServerLiveState,
        onFiles: @escaping () -> Void
    ) {
        self.onFiles = onFiles
        if let flag = machine.countryFlag {
            flagLabel.text = flag
            flagLabel.isHidden = false
            iconView.isHidden = true
        } else {
            flagLabel.isHidden = true
            iconView.isHidden = false
        }
        nameLabel.text = redacted == .all ? "••••" : machine.name
        let suffix = (port != nil && redacted == .none) ? ":\(port!)" : ""
        addrLabel.text = redacted != .none ? "••••" : (endpoint + suffix)
        let changed = (lastMachineID != machine.id)
        lastMachineID = machine.id
        updateLive(session: session, state: state, reset: changed)
    }

    func updateLive(session: MonitorSession?, state: ServerLiveState, reset: Bool = false) {
        if let cpu = state.cpu {
            let clamped = max(0, min(100, cpu))
            let color = RXNativeColor.usage(clamped, base: RXNativeColor.accent)
            statusDot.backgroundColor = .systemGreen
            cpuBadge.setNumericText("CPU \(Int(clamped.rounded()))%", reset: reset)
            cpuBadge.textColor = clamped >= 75 ? color : .label
            cpuBadge.isHidden = false
        } else if case .failed = session?.phase {
            statusDot.backgroundColor = .systemRed
            cpuBadge.isHidden = true
        } else if session != nil {
            statusDot.backgroundColor = .systemOrange
            cpuBadge.isHidden = true
        } else {
            statusDot.backgroundColor = .tertiaryLabel
            cpuBadge.isHidden = true
        }
    }
}

private final class ServerBadgeLabel: UIView {
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { label.text = newValue }
    }

    var font: UIFont! {
        get { label.font }
        set { label.font = newValue }
    }

    var textColor: UIColor! {
        get { label.textColor }
        set { label.textColor = newValue }
    }

    var cornerRadius: CGFloat {
        get { layer.cornerRadius }
        set { layer.cornerRadius = newValue }
    }

    func setNumericText(_ newText: String, reset: Bool = false) {
        label.rxSetNumericText(newText, reset: reset)
    }

    init(insets: UIEdgeInsets) {
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        clipsToBounds = true
        label.backgroundColor = .clear
        label.numberOfLines = 1
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            label.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
}

/// Terminal, Files, Monitor, New Terminal; Edit, Duplicate, Copy Address,
/// Copy SSH Command, Forget Host Key; Delete.
struct ServerMenuItems: View {
    let machine: RDMachine.ID
    var includesTools = true
    @Environment(\.serverActions) private var actions

    var body: some View {
        if includesTools {
            Button { actions.openTerminal(machine) } label: {
                Label("Open Terminal", systemImage: "terminal")
            }
            Button { actions.openFiles(machine) } label: {
                Label("Open Files", systemImage: "folder")
            }
            Button { actions.openMonitor(machine) } label: {
                Label("Open Monitor", systemImage: "waveform.path.ecg")
            }
        }
        Button { TerminalManager.shared.begin(for: machine, force: true) } label: {
            Label("New Terminal", systemImage: "plus.rectangle")
        }
        Divider()
        Button { actions.edit(machine) } label: {
            Label("Edit…", systemImage: "pencil")
        }
        Button { ServerActions.duplicate(machine) } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        Button { ServerActions.copyAddress(machine) } label: {
            Label("Copy Address", systemImage: "doc.on.doc")
        }
        Button { ServerActions.copyCommand(machine) } label: {
            Label("Copy SSH Command", systemImage: "chevron.left.forwardslash.chevron.right")
        }
        Button { ServerActions.forgetHostKey(machine) } label: {
            Label("Forget Host Key…", systemImage: "key.slash")
        }
        Divider()
        Button(role: .destructive) { ServerActions.delete([machine]) } label: {
            Label("Delete…", systemImage: "trash")
        }
    }
}

@MainActor
enum ServerActions {
    static func edit(_ machine: RDMachine.ID?, sourceViewProvider: (@MainActor () -> UIView?)? = nil) {
        let nav = UINavigationController()
        let vc = EditMachineTableController(editID: machine) { [weak nav] in
            nav?.dismissModalSheet(animated: true)
        }
        nav.viewControllers = [vc]
        nav.modalPresentationStyle = .formSheet
        nav.preferredContentSize = preferredPopOverSize
        nav.isModalInPresentation = false
        if let sourceViewProvider {
            nav.applyZoomTransition(sourceViewProvider: sourceViewProvider)
        } else {
            nav.modalTransitionStyle = .coverVertical
        }
        nav.presentationController?.delegate = vc
        PresentationQueue.present(nav)
    }

    static func openMonitor(_ machine: RDMachine.ID, sourceViewProvider: (@MainActor () -> UIView?)? = nil) {
        do {
            let existing = MonitorCenter.shared.session(for: machine)
            let session = try MonitorCenter.shared.begin(for: machine)
            guard existing != nil || TamioStore.shared.openInterfaceAutomatically else { return }
            let host = UIHostingController(rootView: DefaultModalPresenter {
                MonitorView(session: session)
            }.environmentObject(TamioStore.shared))
            if let sourceViewProvider {
                host.applyZoomTransition(sourceViewProvider: sourceViewProvider)
            } else {
                host.modalTransitionStyle = .coverVertical
            }
            host.modalPresentationStyle = .formSheet
            host.preferredContentSize = preferredPopOverSize
            PresentationQueue.present(next: host)
        } catch {
            UIBridge.presentError(with: String(localized: "Cannot open monitor"))
        }
    }

    static func duplicate(_ machine: RDMachine.ID) {
        let store = TamioStore.shared
        let original = store.machineGroup[machine]
        guard original.isNotPlaceholder() else { return }
        UIBridge.requiresConfirmation(
            message: String(localized: "Duplicate \(original.name)?"),
            confirmTitle: String(localized: "Duplicate"),
            destructive: false
        ) { confirmed in
            guard confirmed else { return }
            var copy = original
            copy.id = UUID()
            copy.name = original.name + " " + String(localized: "copy")
            if let raw = original.associatedIdentity, let id = UUID(uuidString: raw),
               store.identityGroup[id].isPrivate
            {
                var identity = store.identityGroup[id]
                identity.id = UUID()
                store.identityGroup.insert(identity)
                copy.associatedIdentity = identity.id.uuidString
            }
            store.machineGroup.insert(copy)
        }
    }

    static func delete(_ machines: [RDMachine.ID], onDeleted: (() -> Void)? = nil) {
        let store = TamioStore.shared
        guard !machines.isEmpty else { return }
        let message = machines.count == 1
            ? String(localized: "Delete \(store.machineGroup[machines[0]].name)?")
            : String(localized: "Delete \(machines.count) servers?")
        UIBridge.requiresConfirmation(
            message: message,
            informative: String(localized: "Port forwards through it stop working."),
            confirmTitle: String(localized: "Delete"),
            destructive: true
        ) { confirmed in
            guard confirmed else { return }
            var candidatePrivateIdentities: [RDIdentity.ID] = []
            var nextMachines = store.machineGroup
            for machine in machines {
                if let session = MonitorCenter.shared.session(for: machine) {
                    MonitorCenter.shared.end(session.id)
                }
                let record = nextMachines[machine]
                if record.isNotPlaceholder(),
                   let raw = record.associatedIdentity,
                   let id = UUID(uuidString: raw),
                   store.identityGroup[id].isPrivate
                {
                    candidatePrivateIdentities.append(id)
                }
                nextMachines.delete(machine)
            }
            store.machineGroup = nextMachines
            if !candidatePrivateIdentities.isEmpty {
                var nextIdentities = store.identityGroup
                var identitiesChanged = false
                for id in candidatePrivateIdentities {
                    let raw = id.uuidString
                    let stillReferenced = nextMachines.machines.contains { $0.associatedIdentity == raw }
                    if !stillReferenced {
                        nextIdentities.delete(id)
                        identitiesChanged = true
                    }
                }
                if identitiesChanged {
                    store.identityGroup = nextIdentities
                }
            }
            store.cleanRecentIfNeeded()
            onDeleted?()
        }
    }

    static func forgetHostKey(_ machine: RDMachine.ID) {
        let read = TamioStore.shared.machineGroup[machine]
        guard read.isNotPlaceholder() else { return }
        UIBridge.requiresConfirmation(
            message: String(localized: "Forget the host key of \(read.name)?"),
            informative: String(localized: "The key the server presents on the next connection is saved as its key. Do this only when you know its keys were replaced."),
            confirmTitle: String(localized: "Forget"),
            destructive: false
        ) { confirmed in
            guard confirmed else { return }
            read.forgetHostKey()
        }
    }

    static func copyAddress(_ machine: RDMachine.ID) {
        let read = TamioStore.shared.machineGroup[machine]
        UIBridge.sendPasteboard(str: read.remoteAddress)
    }

    static func copyCommand(_ machine: RDMachine.ID) {
        UIBridge.sendPasteboard(str: TamioStore.shared.machineGroup[machine].getCommand())
    }

    static func openTerminals() {
        Task {
            let machines = await TamioUtil.selectMachine()
            await MainActor.run {
                for machine in machines {
                    TerminalManager.shared.begin(for: machine, force: true)
                }
            }
        }
    }
}

@MainActor
extension ServerActionHandlers {
    static var ios: ServerActionHandlers {
        ServerActionHandlers(
            openTerminal: { TerminalManager.shared.begin(for: $0) },
            openTerminalRunning: { TerminalManager.shared.begin(for: $0, running: $1) },
            openFiles: { FileTransferManager.shared.begin(for: $0) },
            openMonitor: { ServerActions.openMonitor($0) },
            edit: { ServerActions.edit($0) },
            newServer: { ServerActions.edit(nil) },
            copy: { UIBridge.sendPasteboard(str: $0) },
            confirm: { message, informative, confirmTitle, destructive, completion in
                UIBridge.requiresConfirmation(message: message, informative: informative, confirmTitle: confirmTitle, destructive: destructive, confirmation: completion)
            }
        )
    }
}
