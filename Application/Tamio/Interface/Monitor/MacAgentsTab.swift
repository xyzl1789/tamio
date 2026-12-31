//
//  MacAgentsTab.swift
//  Tamio (macOS)
//
//  Magpie-inspired pure AppKit Agents tab inside MonitorPage focused strictly
//  on agent scanning, 1-to-1 brand icons, installation, and version management.
//

import AppKit
import Combine
import MachineStatusView
import TamioDesign
import TamioModule

@MainActor
private final class MacAgentOperation {
    enum Phase {
        case running
        case succeeded
        case failed
        case cancelled
    }

    let id: String
    let kind: MacAgentActionKind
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
    var onFinished: ((MacAgentOperation) -> Void)?
    private var task: Task<Void, Never>?

    init(
        id: String,
        kind: MacAgentActionKind,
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
final class MacAgentsViewController: NSViewController {
    private enum Filter: String {
        case all
        case ai
        case ops
        case apps
    }

    private var session: MonitorSession
    private var phaseCancellable: AnyCancellable?
    private var filter: Filter = .all
    private var statuses: [ServerAgentStatus] = ServerAgentCatalog.all.map {
        ServerAgentStatus(descriptor: $0, isInstalled: false)
    }
    private var latestVersions: [String: String] = [:]
    private var operations: [String: MacAgentOperation] = [:]
    private var rowViews: [String: MacAgentRowView] = [:]
    private var hasLoaded = false
    private var loading = false
    private var checkingLatest = false
    private weak var presentedLogVC: MacAgentExecutionSheetController?

    private let filterPicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let installButton = RXNativeButton(title: String(localized: "Install Agents"), style: .secondary, size: .small, systemImage: "plus")
    private let updateAllButton = RXNativeButton(title: String(localized: "Update All"), style: .primary, size: .small, systemImage: "arrow.up.circle.fill")
    private let spinner = NSProgressIndicator()
    private let scrollView = NSScrollView()
    private let docView = AgentsFlippedView()
    private let sectionsStack = NSStackView()
    private weak var catalogSheetVC: MacAgentCatalogSheetController?

    init(session: MonitorSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
        bindPhase()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func updateSession(_ next: MonitorSession) {
        let changed = next.id != session.id
        session = next
        if changed {
            hasLoaded = false
            statuses = ServerAgentCatalog.all.map { ServerAgentStatus(descriptor: $0, isInstalled: false) }
            bindPhase()
            rebuildList()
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

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        setupUI()
        rebuildList()
        Task { await refresh() }
    }

    private func setupUI() {
        filterPicker.onSelect = { [weak self] id in
            guard let self else { return }
            self.filter = Filter(rawValue: id) ?? .all
            self.updateFilterPicker(animated: true)
            self.rebuildList()
        }
        filterPicker.setContentHuggingPriority(.required, for: .horizontal)
        filterPicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateFilterPicker(animated: false)

        summaryLabel.font = RXNativeFont.caption
        summaryLabel.textColor = RXNativeColor.inkSecondary

        updateAllButton.target = self
        updateAllButton.action = #selector(onUpdateAllTapped)
        updateAllButton.isHidden = true

        installButton.target = self
        installButton.action = #selector(onInstallCatalogTapped)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let refreshBtn = RXNativeButton(
            title: String(localized: "Refresh"),
            style: .secondary,
            size: .small,
            systemImage: "arrow.clockwise",
            target: self,
            action: #selector(onRefreshTapped)
        )

        let toolbar = NSStackView(views: [filterPicker, summaryLabel, NSView(), spinner, updateAllButton, installButton, refreshBtn])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 10
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 18
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false

        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(sectionsStack)

        scrollView.documentView = docView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(toolbar)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),

            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            sectionsStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            sectionsStack.topAnchor.constraint(equalTo: docView.topAnchor),
            sectionsStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -16),
        ])
    }

    private func updateFilterPicker(animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: Filter.all.rawValue, title: String(localized: "All"), systemImage: "square.grid.2x2", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: Filter.ai.rawValue, title: String(localized: "AI Agents"), systemImage: "sparkles", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: Filter.ops.rawValue, title: String(localized: "Ops Agents"), systemImage: "server.rack", tint: RXNativeColor.series2, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: Filter.apps.rawValue, title: String(localized: "Desktop & IDE"), systemImage: "macwindow", tint: RXNativeColor.inkSecondary, showsTitleWhenUnselected: true),
        ]
        filterPicker.configure(items: items, selectedID: filter.rawValue, animated: animated)
    }

    @objc private func onRefreshTapped() {
        Task { await refresh(forceLatest: true) }
    }

    @objc private func onInstallCatalogTapped() {
        let vc = MacAgentCatalogSheetController(
            machine: session.machine,
            statuses: statuses,
            initialFilter: filter.rawValue,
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
        presentAsSheet(vc)
    }

    @objc private func onUpdateAllTapped() {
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

    private func refresh(forceLatest: Bool = false) async {
        guard !loading else { return }
        guard session.phase == .connected else {
            if !hasLoaded {
                summaryLabel.stringValue = String(localized: "Waiting for SSH connection…")
            }
            return
        }
        loading = true
        spinner.startAnimation(nil)
        if !hasLoaded {
            summaryLabel.stringValue = String(localized: "Scanning server…")
        }
        defer {
            loading = false
            spinner.stopAnimation(nil)
        }
        let output = await session.run(ServerAgentProbe.command(), timeout: 20)
        guard let output else {
            if !hasLoaded {
                summaryLabel.stringValue = String(localized: "Could not scan agents right now.")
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
        rebuildList()
        catalogSheetVC?.updateStatuses(statuses)

        if forceLatest || latestVersions.isEmpty || statuses.contains(where: { $0.isInstalled && $0.latestVersion == nil && $0.descriptor.latestSource != nil }) {
            let installedDescriptors = statuses.filter(\.isInstalled).map(\.descriptor)
            if !installedDescriptors.isEmpty {
                checkingLatest = true
                rebuildList()
                let fetched = await ServerAgentLatestVersionChecker.fetchAll(for: installedDescriptors)
                latestVersions.merge(fetched) { _, new in new }
                checkingLatest = false
                statuses = statuses.map { $0.withLatestVersion(latestVersions[$0.id] ?? $0.latestVersion) }
                rebuildList()
                catalogSheetVC?.updateStatuses(statuses)
            }
        }
    }

    private func rebuildList() {
        rowViews.removeAll()
        for sub in sectionsStack.arrangedSubviews {
            sectionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let visibleCategories: Set<ServerAgentCategory> = switch filter {
        case .all: [.ai, .ops, .apps]
        case .ai: [.ai]
        case .ops: [.ops]
        case .apps: [.apps]
        }
        let filtered = statuses.filter { visibleCategories.contains($0.descriptor.category) }
        let installed = filtered.filter(\.isInstalled)
            .sorted { lhs, rhs in
                if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
                return lhs.descriptor.name.localizedStandardCompare(rhs.descriptor.name) == .orderedAscending
            }
        let updatesCount = statuses.filter(\.hasUpdate).count
        updateAllButton.isHidden = updatesCount == 0
        if updatesCount > 0 {
            updateAllButton.title = String(localized: "Update All (\(updatesCount))")
        }

        if hasLoaded {
            let totalInstalled = statuses.filter(\.isInstalled).count
            if totalInstalled == 0 {
                summaryLabel.stringValue = String(localized: "No agents installed")
            } else if checkingLatest {
                summaryLabel.stringValue = String(localized: "\(totalInstalled) installed · Checking updates…")
            } else if updatesCount > 0 {
                summaryLabel.stringValue = String(localized: "\(totalInstalled) installed · \(updatesCount) update available")
            } else {
                summaryLabel.stringValue = String(localized: "\(totalInstalled) installed · All up to date")
            }
        } else if !loading && session.phase != .connected {
            summaryLabel.stringValue = String(localized: "Waiting for SSH connection…")
        }

        let availableCount = filtered.filter { !$0.isInstalled && $0.descriptor.installCommand != nil }.count
        if !installed.isEmpty {
            sectionsStack.addArrangedSubview(makeSection(title: String(localized: "Installed"), items: installed))
            if let last = sectionsStack.arrangedSubviews.last {
                last.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
            }
        } else if hasLoaded {
            let emptyCard = makeEmptyCard(availableCount: availableCount)
            sectionsStack.addArrangedSubview(emptyCard)
            emptyCard.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
        }

        if !installed.isEmpty, availableCount > 0 {
            let browseCard = makeBrowseCard(availableCount: availableCount)
            sectionsStack.addArrangedSubview(browseCard)
            browseCard.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
        }
    }

    private func makeEmptyCard(availableCount: Int) -> NSView {
        let card = RXNativeCardView()
        card.cornerRadius = 16
        let title = NSTextField(labelWithString: String(localized: "No installed agents in this view"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink
        let sub = NSTextField(wrappingLabelWithString: String(localized: "Choose from \(availableCount) available AI, Ops, and Desktop agents to install or browse."))
        sub.font = RXNativeFont.caption
        sub.textColor = RXNativeColor.inkSecondary
        sub.alignment = .center
        let btn = RXNativeButton(
            title: String(localized: "Install Agents"),
            style: .primary,
            size: .regular,
            systemImage: "plus",
            target: self,
            action: #selector(onInstallCatalogTapped)
        )
        let stack = NSStackView(views: [title, sub, btn])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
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

    private func makeBrowseCard(availableCount: Int) -> NSView {
        let card = RXNativeCardView()
        card.cornerRadius = 16
        let plus = NSImageView()
        plus.image = NSImage(systemSymbolName: "plus.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .semibold))
        plus.contentTintColor = RXNativeColor.accent
        let title = NSTextField(labelWithString: String(localized: "Install Agents"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink
        let sub = NSTextField(labelWithString: String(localized: "Browse \(availableCount) more agents"))
        sub.font = RXNativeFont.caption
        sub.textColor = RXNativeColor.inkSecondary
        let texts = NSStackView(views: [title, sub])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        let openBtn = RXNativeButton(
            title: String(localized: "Install Agents"),
            style: .secondary,
            size: .small,
            systemImage: "plus",
            target: self,
            action: #selector(onInstallCatalogTapped)
        )
        let row = NSStackView(views: [plus, texts, NSView(), openBtn])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }

    private func makeSection(title: String, items: [ServerAgentStatus]) -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 8
        section.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title)
        header.font = RXNativeFont.sectionTitle
        header.textColor = RXNativeColor.inkSecondary
        section.addArrangedSubview(header)

        let card = RXNativeCardView()
        card.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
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
            let row = MacAgentRowView(
                status: item,
                checkingLatest: checkingLatest,
                onPrimaryAction: { [weak self] st in
                    self?.handlePrimaryAction(st)
                },
                onOpenLog: { [weak self] op in
                    self?.presentLogSheet(for: op)
                },
                onUninstall: { [weak self] st in
                    self?.handleUninstall(st)
                },
                onDocs: { desc in
                    NSWorkspace.shared.open(desc.docsURL)
                }
            )
            row.apply(operation: operations[item.id])
            rowViews[item.id] = row
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            if idx + 1 < items.count {
                let divWrap = NSView()
                divWrap.translatesAutoresizingMaskIntoConstraints = false
                let div = RXNativeHairlineView()
                div.translatesAutoresizingMaskIntoConstraints = false
                divWrap.addSubview(div)
                rowsStack.addArrangedSubview(divWrap)
                NSLayoutConstraint.activate([
                    divWrap.widthAnchor.constraint(equalTo: rowsStack.widthAnchor),
                    div.leadingAnchor.constraint(equalTo: divWrap.leadingAnchor, constant: 62),
                    div.trailingAnchor.constraint(equalTo: divWrap.trailingAnchor, constant: -16),
                    div.topAnchor.constraint(equalTo: divWrap.topAnchor),
                    div.bottomAnchor.constraint(equalTo: divWrap.bottomAnchor),
                ])
            }
        }

        section.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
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
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Uninstall \(status.descriptor.name) from \(session.machine.name)?")
        alert.informativeText = cmd
        alert.addButton(withTitle: String(localized: "Uninstall"))
        alert.addButton(withTitle: String(localized: "Run in Terminal"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.startOperation(
                    id: status.id,
                    kind: .uninstall,
                    title: String(localized: "Uninstalling \(status.descriptor.name)"),
                    iconAsset: status.descriptor.iconAsset,
                    command: cmd
                )
            case .alertSecondButtonReturn:
                AppRouter.shared.openTerminal(machine: self.session.machine.id, initialCommand: cmd)
            default:
                break
            }
        }
        if let win = view.window {
            alert.beginSheetModal(for: win, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    @discardableResult
    private func startOperation(
        id: String,
        kind: MacAgentActionKind,
        title: String,
        iconAsset: String?,
        command: String
    ) -> MacAgentOperation {
        guard !command.isEmpty else {
            let empty = MacAgentOperation(id: id, kind: kind, title: title, subtitle: "", iconAsset: iconAsset, command: "", machine: session.machine)
            empty.phase = .failed
            return empty
        }
        if let existing = operations[id], existing.phase == .running {
            return existing
        }
        let op = MacAgentOperation(
            id: id,
            kind: kind,
            title: title,
            subtitle: session.machine.name,
            iconAsset: iconAsset,
            command: command,
            machine: session.machine
        )
        op.onStateChange = { [weak self] in
            self?.syncRow(agentID: id)
        }
        op.onFinished = { [weak self] finishedOp in
            self?.handleOperationFinished(finishedOp)
        }
        operations[id] = op
        op.start()
        syncRow(agentID: id)
        return op
    }

    private func syncRow(agentID: String) {
        let op = operations[agentID]
        rowViews[agentID]?.apply(operation: op)
        catalogSheetVC?.syncRow(agentID: agentID, operation: op)
    }

    private func handleOperationFinished(_ op: MacAgentOperation) {
        syncRow(agentID: op.id)
        switch op.phase {
        case .succeeded:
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
            if presentedLogVC?.operation.id != op.id {
                presentLogSheet(for: op)
            }
        case .running:
            break
        }
    }

    private func presentLogSheet(for op: MacAgentOperation) {
        if presentedLogVC?.operation === op { return }
        let presenter: NSViewController = (catalogSheetVC?.presentingViewController != nil)
            ? (catalogSheetVC ?? self)
            : self
        let vc = MacAgentExecutionSheetController(
            operation: op,
            onOpenInTerminal: { [weak self] in
                guard let self else { return }
                let id = self.session.machine.id
                if let catalog = self.catalogSheetVC, catalog.presentingViewController != nil {
                    catalog.dismiss(nil)
                }
                AppRouter.shared.openTerminal(machine: id, initialCommand: op.command)
            }
        )
        presentedLogVC = vc
        presenter.presentAsSheet(vc)
    }
}

@MainActor
private final class MacAgentRowView: NSView, NSGestureRecognizerDelegate {
    private let status: ServerAgentStatus
    private let checkingLatest: Bool
    private let onPrimaryAction: (ServerAgentStatus) -> Void
    private let onOpenLog: (MacAgentOperation) -> Void
    private let onUninstall: (ServerAgentStatus) -> Void
    private let onDocs: (ServerAgentDescriptor) -> Void
    private let iconBox = NSView()
    private let methodBg = NSView()
    private let methodLabel = NSTextField(labelWithString: "")
    private let versionBg = NSView()
    private let versionLabel = NSTextField(labelWithString: "")
    private let offPathBg = NSView()
    private let offPathLabel = NSTextField(labelWithString: "")

    private var currentOperation: MacAgentOperation?
    private var actionBtn: RXNativeButton!
    private let ringSlot = NSView()
    private let ringView = MacAppStoreRingView(tint: RXNativeColor.accent)
    private var logBtn: RXNativeButton!

    init(
        status: ServerAgentStatus,
        checkingLatest: Bool = false,
        onPrimaryAction: @escaping (ServerAgentStatus) -> Void,
        onOpenLog: @escaping (MacAgentOperation) -> Void,
        onUninstall: @escaping (ServerAgentStatus) -> Void,
        onDocs: @escaping (ServerAgentDescriptor) -> Void
    ) {
        self.status = status
        self.checkingLatest = checkingLatest
        self.onPrimaryAction = onPrimaryAction
        self.onOpenLog = onOpenLog
        self.onUninstall = onUninstall
        self.onDocs = onDocs
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupUI()
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func gestureRecognizer(_: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        guard currentOperation != nil else { return false }
        let pt = convert(event.locationInWindow, from: nil)
        var target = hitTest(pt)
        while let cur = target {
            if cur is NSControl { return false }
            target = cur.superview
        }
        return true
    }

    func apply(operation: MacAgentOperation?) {
        currentOperation = operation
        if let op = operation {
            actionBtn.isHidden = true
            ringSlot.isHidden = false
            logBtn.isHidden = false
            switch op.phase {
            case .running: ringView.transition(to: .running)
            case .succeeded: ringView.transition(to: .succeeded)
            case .failed: ringView.transition(to: .failed)
            case .cancelled: ringView.transition(to: .cancelled)
            }
        } else {
            ringSlot.isHidden = true
            logBtn.isHidden = true
            actionBtn.isHidden = false
        }
    }

    private func setupUI() {
        let desc = status.descriptor
        let logoMeta = ServerAgentLogo.appearance(for: desc.iconAsset)

        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 10
        iconBox.layer?.cornerCurve = .continuous
        iconBox.layer?.masksToBounds = true
        iconBox.translatesAutoresizingMaskIntoConstraints = false

        let img = ServerAgentLogo.platformImage(for: desc.iconAsset)
        let iv = AgentBrandIconNSView(
            image: img,
            tintColor: ServerAgentLogo.platformTintColor(for: desc.iconAsset),
            inset: logoMeta.isFullBleed ? 0 : 7
        )
        iv.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iv)
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 36),
            iconBox.heightAnchor.constraint(equalToConstant: 36),
            iv.leadingAnchor.constraint(equalTo: iconBox.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: iconBox.trailingAnchor),
            iv.topAnchor.constraint(equalTo: iconBox.topAnchor),
            iv.bottomAnchor.constraint(equalTo: iconBox.bottomAnchor),
        ])

        let nameLabel = NSTextField(labelWithString: desc.name)
        nameLabel.font = RXNativeFont.bodyStrong
        nameLabel.textColor = RXNativeColor.ink

        let titleRow = NSStackView(views: [nameLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6

        if status.isInstalled, let method = status.installMethod {
            styleBadge(bg: methodBg, label: methodLabel, text: method.title)
            titleRow.addArrangedSubview(methodBg)
        }
        if status.isInstalled {
            var verParts: [String] = []
            if let ver = status.version {
                verParts.append(ver.hasPrefix("v") ? ver : "v\(ver)")
            }
            if status.hasUpdate, let latest = status.latestVersion {
                let latText = latest.hasPrefix("v") ? latest : "v\(latest)"
                verParts.append(String(localized: "Latest \(latText)"))
            } else if status.isUpToDate {
                verParts.append(String(localized: "Up to date"))
            } else if checkingLatest && status.descriptor.latestSource != nil {
                verParts.append(String(localized: "Checking latest…"))
            } else {
                verParts.append(String(localized: "Latest unknown"))
            }
            styleBadge(bg: versionBg, label: versionLabel, text: verParts.joined(separator: " · "), monospaced: true)
            titleRow.addArrangedSubview(versionBg)
        }
        if status.isInstalled, status.offPath {
            styleBadge(bg: offPathBg, label: offPathLabel, text: String(localized: "Off PATH"))
            titleRow.addArrangedSubview(offPathBg)
        }

        let summaryLabel = NSTextField(wrappingLabelWithString: desc.summary)
        summaryLabel.font = RXNativeFont.caption
        summaryLabel.textColor = RXNativeColor.inkSecondary
        summaryLabel.maximumNumberOfLines = 0

        let textStack = NSStackView(views: [titleRow, summaryLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3

        if status.isInstalled, let loc = status.locationLine {
            let locRow = NSStackView()
            locRow.orientation = .horizontal
            locRow.alignment = .centerY
            locRow.spacing = 5

            let folderIcon = NSImageView()
            folderIcon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9.5, weight: .medium))
            folderIcon.contentTintColor = RXNativeColor.inkTertiary
            locRow.addArrangedSubview(folderIcon)

            let locLabel = NSTextField(wrappingLabelWithString: loc)
            locLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
            locLabel.textColor = RXNativeColor.inkTertiary
            locLabel.maximumNumberOfLines = 0
            locRow.addArrangedSubview(locLabel)

            let copyBtn = RXNativeButton(
                style: .ghost,
                size: .mini,
                systemImage: "doc.on.doc",
                target: self,
                action: #selector(copyLocationTapped)
            )
            copyBtn.toolTip = String(localized: "Copy Path")
            locRow.addArrangedSubview(copyBtn)

            textStack.addArrangedSubview(locRow)
        } else if !status.isInstalled, let note = desc.installNote {
            let noteLabel = NSTextField(wrappingLabelWithString: note)
            noteLabel.font = RXNativeFont.help
            noteLabel.textColor = RXNativeColor.inkTertiary
            noteLabel.maximumNumberOfLines = 0
            textStack.addArrangedSubview(noteLabel)
        }

        let docsBtn = RXNativeButton(
            style: .ghost,
            size: .small,
            systemImage: "arrow.up.right.square",
            target: self,
            action: #selector(docsTapped)
        )
        docsBtn.toolTip = desc.docsURL.absoluteString

        let logButton = RXNativeButton(
            style: .ghost,
            size: .small,
            systemImage: "doc.text.magnifyingglass",
            target: self,
            action: #selector(logTapped)
        )
        logButton.toolTip = String(localized: "View Log")
        logButton.isHidden = true
        logBtn = logButton

        var rightButtons: [NSView] = [logButton, docsBtn]
        if status.isInstalled, status.uninstallCommand != nil {
            let uninstallBtn = RXNativeButton(
                style: .ghost,
                size: .small,
                systemImage: "trash",
                target: self,
                action: #selector(uninstallTapped)
            )
            uninstallBtn.toolTip = String(localized: "Uninstall")
            rightButtons.append(uninstallBtn)
        }

        let actionTitle: String
        let actionStyle: RXNativeButtonStyle
        let actionIcon: String
        let actionEnabled: Bool
        if !status.isInstalled {
            actionTitle = String(localized: "Install")
            actionStyle = .primary
            actionIcon = "arrow.down.circle"
            actionEnabled = desc.installCommand != nil
        } else if status.hasUpdate, status.updateCommand != nil {
            actionTitle = String(localized: "Update")
            actionStyle = .primary
            actionIcon = "arrow.up.circle.fill"
            actionEnabled = true
        } else if status.isUpToDate {
            actionTitle = String(localized: "Up to date")
            actionStyle = .secondary
            actionIcon = "checkmark.circle.fill"
            actionEnabled = false
        } else if status.updateCommand == nil {
            actionTitle = String(localized: "Installed")
            actionStyle = .secondary
            actionIcon = "checkmark.circle"
            actionEnabled = false
        } else {
            actionTitle = String(localized: "Update")
            actionStyle = .secondary
            actionIcon = "arrow.clockwise"
            actionEnabled = true
        }
        let btn = RXNativeButton(
            title: actionTitle,
            style: actionStyle,
            size: .small,
            systemImage: actionIcon,
            target: self,
            action: #selector(primaryTapped)
        )
        btn.isEnabled = actionEnabled
        btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 86).isActive = true
        actionBtn = btn
        rightButtons.append(btn)

        ringSlot.isHidden = true
        ringSlot.translatesAutoresizingMaskIntoConstraints = false
        ringSlot.addSubview(ringView)
        NSLayoutConstraint.activate([
            ringSlot.widthAnchor.constraint(equalToConstant: 86),
            ringSlot.heightAnchor.constraint(equalToConstant: 28),
            ringView.centerXAnchor.constraint(equalTo: ringSlot.centerXAnchor),
            ringView.centerYAnchor.constraint(equalTo: ringSlot.centerYAnchor),
        ])
        ringView.target = self
        ringView.action = #selector(ringTapped)
        rightButtons.append(ringSlot)

        let buttons = NSStackView(views: rightButtons)
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 6
        buttons.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [iconBox, textStack, NSView(), buttons])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(rowClicked))
        click.delegate = self
        addGestureRecognizer(click)
    }

    private func styleBadge(bg: NSView, label: NSTextField, text: String, monospaced: Bool = false) {
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 6
        bg.layer?.cornerCurve = .continuous
        label.font = monospaced
            ? .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
            : .systemFont(ofSize: 10.5, weight: .semibold)
        label.stringValue = text
        label.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: bg.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -2),
        ])
    }

    private func updateColors() {
        let desc = status.descriptor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconBox.layer?.backgroundColor = ServerAgentLogo.platformSurfaceColor(for: desc.iconAsset).cgColor
            methodBg.layer?.backgroundColor = RXNativeColor.inkTertiary.withAlphaComponent(0.14).cgColor
            methodLabel.textColor = RXNativeColor.inkSecondary
            let verColor: NSColor
            if status.hasUpdate {
                verColor = RXNativeColor.accent
            } else if status.isUpToDate {
                verColor = RXNativeColor.success
            } else {
                verColor = RXNativeColor.inkSecondary
            }
            versionBg.layer?.backgroundColor = verColor.withAlphaComponent(0.14).cgColor
            versionLabel.textColor = verColor
            offPathBg.layer?.backgroundColor = RXNativeColor.warning.withAlphaComponent(0.16).cgColor
            offPathLabel.textColor = RXNativeColor.warning
        }
    }

    @objc private func primaryTapped() { onPrimaryAction(status) }
    @objc private func logTapped() {
        guard let op = currentOperation else { return }
        onOpenLog(op)
    }
    @objc private func rowClicked() {
        guard let op = currentOperation else { return }
        onOpenLog(op)
    }
    @objc private func ringTapped() {
        guard let op = currentOperation else { return }
        if op.phase == .running {
            op.cancel()
        } else {
            onOpenLog(op)
        }
    }
    @objc private func uninstallTapped() { onUninstall(status) }
    @objc private func docsTapped() { onDocs(status.descriptor) }
    @objc private func copyLocationTapped() {
        guard let loc = status.locationLine else { return }
        Dialogs.sendPasteboard(str: loc)
    }
}

private final class AgentBrandIconNSView: NSView {
    private let image: NSImage?
    private let tintColor: NSColor?
    private let inset: CGFloat

    init(image: NSImage?, tintColor: NSColor?, inset: CGFloat) {
        self.image = image
        self.tintColor = tintColor
        self.inset = inset
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
        layer?.contentsScale = 2
        updateContents()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContents()
    }

    private func updateContents() {
        guard let image else {
            layer?.contents = nil
            return
        }
        let canvasPx = 72
        let padPx = Int((inset * 2).rounded())
        let targetW = max(16, canvasPx - padPx * 2)
        let targetH = max(16, canvasPx - padPx * 2)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: canvasPx,
            pixelsHigh: canvasPx,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = NSSize(width: canvasPx, height: canvasPx)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            ctx.cgContext.clear(CGRect(x: 0, y: 0, width: canvasPx, height: canvasPx))

            let src = image.size
            let drawRect: NSRect
            if src.width > 0, src.height > 0 {
                let scale = min(CGFloat(targetW) / src.width, CGFloat(targetH) / src.height)
                let w = src.width * scale
                let h = src.height * scale
                drawRect = NSRect(x: (CGFloat(canvasPx) - w) / 2, y: (CGFloat(canvasPx) - h) / 2, width: w, height: h)
            } else {
                drawRect = NSRect(x: padPx, y: padPx, width: targetW, height: targetH)
            }

            image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            if let tintColor {
                tintColor.setFill()
                drawRect.fill(using: .sourceAtop)
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        layer?.contents = rep.cgImage
    }
}

private final class AgentsFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class MacAgentCatalogSheetController: NSViewController, NSSearchFieldDelegate {
    private let machine: RDMachine
    private var statuses: [ServerAgentStatus]
    private var filter: String
    private var query = ""
    private let operationFor: (String) -> MacAgentOperation?
    private let onStartOperation: (ServerAgentStatus, String) -> Void
    private let onOpenLog: (MacAgentOperation) -> Void

    private let filterPicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let docView = AgentsFlippedView()
    private let sectionsStack = NSStackView()
    private var rowViews: [String: MacAgentRowView] = [:]

    init(
        machine: RDMachine,
        statuses: [ServerAgentStatus],
        initialFilter: String,
        operationFor: @escaping (String) -> MacAgentOperation?,
        onStartOperation: @escaping (ServerAgentStatus, String) -> Void,
        onOpenLog: @escaping (MacAgentOperation) -> Void
    ) {
        self.machine = machine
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
        if isViewLoaded { rebuild() }
    }

    func syncRow(agentID: String, operation: MacAgentOperation?) {
        rowViews[agentID]?.apply(operation: operation)
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        root.wantsLayer = true
        view = root

        let title = NSTextField(labelWithString: String(localized: "Install Agents"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = RXNativeColor.ink

        let closeBtn = RXNativeButton(
            title: String(localized: "Done"),
            style: .secondary,
            size: .small,
            target: self,
            action: #selector(closeTapped)
        )

        let topRow = NSStackView(views: [title, NSView(), closeBtn])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = String(localized: "Search agents…")
        searchField.delegate = self
        searchField.controlSize = .regular
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        filterPicker.onSelect = { [weak self] id in
            guard let self else { return }
            self.filter = id
            self.updatePicker(animated: true)
            self.rebuild()
        }
        updatePicker(animated: false)

        let controlsRow = NSStackView(views: [filterPicker, searchField])
        controlsRow.orientation = .horizontal
        controlsRow.alignment = .centerY
        controlsRow.spacing = 12
        controlsRow.translatesAutoresizingMaskIntoConstraints = false

        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 16
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false

        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(sectionsStack)

        scrollView.documentView = docView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(topRow)
        view.addSubview(controlsRow)
        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 660),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 500),

            topRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            topRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            topRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),

            controlsRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            controlsRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            controlsRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 12),

            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),

            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            scrollView.topAnchor.constraint(equalTo: controlsRow.bottomAnchor, constant: 14),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            sectionsStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            sectionsStack.topAnchor.constraint(equalTo: docView.topAnchor),
            sectionsStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -12),
        ])

        rebuild()
    }

    func controlTextDidChange(_ obj: Notification) {
        query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        rebuild()
    }

    private func updatePicker(animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: "all", title: String(localized: "All"), systemImage: "square.grid.2x2", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "ai", title: String(localized: "AI Agents"), systemImage: "sparkles", tint: RXNativeColor.accent, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "ops", title: String(localized: "Ops Agents"), systemImage: "server.rack", tint: RXNativeColor.series2, showsTitleWhenUnselected: true),
        ]
        filterPicker.configure(items: items, selectedID: filter == "apps" ? "all" : filter, animated: animated)
    }

    private func rebuild() {
        rowViews.removeAll()
        sectionsStack.arrangedSubviews.forEach {
            sectionsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let cats: [ServerAgentCategory] = switch filter {
        case "ai": [.ai]
        case "ops": [.ops]
        default: [.ai, .ops]
        }
        var shown = 0
        for cat in cats {
            let items = statuses
                .filter { !$0.isInstalled && $0.descriptor.installCommand != nil && $0.descriptor.category == cat }
                .filter {
                    guard !query.isEmpty else { return true }
                    let d = $0.descriptor
                    return d.name.lowercased().contains(query)
                        || d.id.lowercased().contains(query)
                        || d.summary.lowercased().contains(query)
                }
                .sorted { $0.descriptor.name.localizedStandardCompare($1.descriptor.name) == .orderedAscending }
            guard !items.isEmpty else { continue }
            shown += items.count

            let header = NSTextField(labelWithString: cat.title)
            header.font = RXNativeFont.sectionTitle
            header.textColor = RXNativeColor.inkSecondary

            let card = RXNativeCardView()
            card.cornerRadius = 16
            let rows = NSStackView()
            rows.orientation = .vertical
            rows.alignment = .leading
            rows.spacing = 0
            rows.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(rows)
            NSLayoutConstraint.activate([
                rows.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                rows.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                rows.topAnchor.constraint(equalTo: card.topAnchor),
                rows.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])

            for (idx, item) in items.enumerated() {
                let row = MacAgentRowView(
                    status: item,
                    onPrimaryAction: { [weak self] st in self?.handleInstall(st) },
                    onOpenLog: self.onOpenLog,
                    onUninstall: { _ in },
                    onDocs: { desc in NSWorkspace.shared.open(desc.docsURL) }
                )
                row.apply(operation: operationFor(item.id))
                rowViews[item.id] = row
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                if idx + 1 < items.count {
                    let div = RXNativeHairlineView()
                    let wrap = NSView()
                    div.translatesAutoresizingMaskIntoConstraints = false
                    wrap.addSubview(div)
                    rows.addArrangedSubview(wrap)
                    NSLayoutConstraint.activate([
                        wrap.widthAnchor.constraint(equalTo: rows.widthAnchor),
                        div.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 62),
                        div.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -16),
                        div.topAnchor.constraint(equalTo: wrap.topAnchor),
                        div.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                    ])
                }
            }

            let section = NSStackView(views: [header, card])
            section.orientation = .vertical
            section.alignment = .leading
            section.spacing = 8
            sectionsStack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
            card.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        }

        if shown == 0 {
            let empty = NSTextField(labelWithString: query.isEmpty
                ? String(localized: "All agents in this category are installed.")
                : String(localized: "No matching agents found."))
            empty.font = RXNativeFont.body
            empty.textColor = RXNativeColor.inkSecondary
            sectionsStack.addArrangedSubview(empty)
        }
    }

    private func handleInstall(_ status: ServerAgentStatus) {
        let desc = status.descriptor
        if desc.installOptions.count > 1 {
            let menu = NSMenu(title: String(localized: "Choose Install Method"))
            for (idx, opt) in desc.installOptions.enumerated() {
                let item = NSMenuItem(title: opt.label, action: #selector(installOptionPicked(_:)), keyEquivalent: "")
                item.target = self
                item.toolTip = opt.command
                item.representedObject = (status, opt)
                item.tag = idx
                menu.addItem(item)
            }
            if let anchor = rowViews[status.id] {
                let point = NSPoint(x: anchor.bounds.maxX - 96, y: anchor.bounds.midY)
                menu.popUp(positioning: nil, at: point, in: anchor)
            } else {
                NSMenu.popUpContextMenu(menu, with: NSApp.currentEvent ?? NSEvent(), for: view)
            }
            return
        }
        guard let cmd = desc.installCommand else {
            NSWorkspace.shared.open(desc.docsURL)
            return
        }
        executeInstall(status: status, command: cmd, isInteractive: desc.isInteractive, note: desc.installNote)
    }

    @objc private func installOptionPicked(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (ServerAgentStatus, ServerAgentInstallOption) else { return }
        executeInstall(
            status: pair.0,
            command: pair.1.command,
            isInteractive: pair.1.isInteractive,
            note: pair.1.note ?? pair.0.descriptor.installNote
        )
    }

    private func executeInstall(status: ServerAgentStatus, command cmd: String, isInteractive: Bool, note: String?) {
        if isInteractive {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = String(localized: "Interactive Setup Required")
            alert.informativeText = "\(note ?? String(localized: "This installer prompts for configuration values in a terminal."))\n\n\(cmd)"
            alert.addButton(withTitle: String(localized: "Open in Terminal"))
            alert.addButton(withTitle: String(localized: "Copy Command"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                switch response {
                case .alertFirstButtonReturn:
                    let id = self.machine.id
                    self.dismiss(nil)
                    AppRouter.shared.openTerminal(machine: id, initialCommand: cmd)
                case .alertSecondButtonReturn:
                    Dialogs.sendPasteboard(str: cmd)
                default:
                    break
                }
            }
            if let win = view.window { alert.beginSheetModal(for: win, completionHandler: handle) }
            else { handle(alert.runModal()) }
            return
        }

        onStartOperation(status, cmd)
    }

    @objc private func closeTapped() {
        dismiss(nil)
    }
}

private enum MacAgentActionKind {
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

    var accentColor: NSColor {
        switch self {
        case .install, .update: RXNativeColor.accent
        case .uninstall: RXNativeColor.warning
        }
    }
}

@MainActor
private final class MacAppStoreRingView: NSControl {
    enum Phase {
        case running
        case succeeded
        case failed
        case cancelled
    }

    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()
    private let stopSquare = NSView()
    private let resultImageView = NSImageView()
    private let tintAccent: NSColor
    private var currentPhase: Phase = .running

    init(tint: NSColor) {
        tintAccent = tint
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 28),
        ])

        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 2.0
        layer?.addSublayer(trackLayer)

        arcLayer.fillColor = NSColor.clear.cgColor
        arcLayer.lineWidth = 2.0
        arcLayer.lineCap = .round
        arcLayer.strokeEnd = 0.72
        layer?.addSublayer(arcLayer)

        stopSquare.wantsLayer = true
        stopSquare.layer?.cornerRadius = 1.6
        stopSquare.layer?.cornerCurve = .continuous
        stopSquare.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stopSquare)
        NSLayoutConstraint.activate([
            stopSquare.widthAnchor.constraint(equalToConstant: 7),
            stopSquare.heightAnchor.constraint(equalToConstant: 7),
            stopSquare.centerXAnchor.constraint(equalTo: centerXAnchor),
            stopSquare.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        resultImageView.isHidden = true
        resultImageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resultImageView)
        NSLayoutConstraint.activate([
            resultImageView.widthAnchor.constraint(equalToConstant: 24),
            resultImageView.heightAnchor.constraint(equalToConstant: 24),
            resultImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            resultImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func mouseDown(with _: NSEvent) {
        guard (currentPhase == .running || currentPhase == .failed), isEnabled, let action else { return }
        NSApp.sendAction(action, to: target, from: self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func layout() {
        super.layout()
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let circle = CGPath(ellipseIn: CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22), transform: nil)
        trackLayer.frame = bounds
        trackLayer.path = circle
        arcLayer.frame = bounds
        arcLayer.path = circle

        if currentPhase == .running && arcLayer.animation(forKey: "spin") == nil {
            startSpinning()
        }
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackLayer.strokeColor = tintAccent.withAlphaComponent(0.18).cgColor
            arcLayer.strokeColor = tintAccent.cgColor
            stopSquare.layer?.backgroundColor = tintAccent.cgColor
        }
    }

    private func startSpinning() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -CGFloat.pi * 2
        spin.duration = 1.0
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        arcLayer.add(spin, forKey: "spin")
    }

    func transition(to phase: Phase) {
        currentPhase = phase
        arcLayer.removeAllAnimations()
        let isRunning = phase == .running
        isEnabled = (phase == .running || phase == .failed)
        trackLayer.isHidden = !isRunning
        arcLayer.isHidden = !isRunning
        stopSquare.isHidden = !isRunning
        resultImageView.isHidden = isRunning

        let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        switch phase {
        case .running:
            startSpinning()
        case .succeeded:
            resultImageView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            resultImageView.contentTintColor = RXNativeColor.success
        case .failed:
            resultImageView.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            resultImageView.contentTintColor = RXNativeColor.warning
        case .cancelled:
            resultImageView.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            resultImageView.contentTintColor = RXNativeColor.inkSecondary
        }
    }
}

@MainActor
private final class MacAgentExecutionSheetController: NSViewController {
    let operation: MacAgentOperation
    private let onOpenInTerminal: () -> Void
    private var timer: Timer?

    private let statusRing: MacAppStoreRingView
    private let statusLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let copyButton = RXNativeButton(title: String(localized: "Copy Log"), style: .secondary, size: .small)
    private let terminalButton = RXNativeButton(title: String(localized: "Open in Terminal"), style: .secondary, size: .small, systemImage: "terminal")
    private let cancelButton = RXNativeButton(title: String(localized: "Cancel"), style: .destructive, size: .small)
    private let doneButton = RXNativeButton(title: String(localized: "Close"), style: .primary, size: .small)

    init(
        operation: MacAgentOperation,
        onOpenInTerminal: @escaping () -> Void
    ) {
        self.operation = operation
        self.onOpenInTerminal = onOpenInTerminal
        statusRing = MacAppStoreRingView(tint: operation.kind.accentColor)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 480))
        view = root

        let iconHolder = NSView()
        iconHolder.wantsLayer = true
        iconHolder.layer?.cornerRadius = 10
        iconHolder.layer?.cornerCurve = .continuous
        iconHolder.layer?.masksToBounds = true
        iconHolder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconHolder.widthAnchor.constraint(equalToConstant: 40),
            iconHolder.heightAnchor.constraint(equalToConstant: 40),
        ])
        if let iconAsset = operation.iconAsset {
            iconHolder.layer?.backgroundColor = ServerAgentLogo.platformSurfaceColor(for: iconAsset).cgColor
            let iv = AgentBrandIconNSView(
                image: ServerAgentLogo.platformImage(for: iconAsset),
                tintColor: ServerAgentLogo.platformTintColor(for: iconAsset),
                inset: ServerAgentLogo.appearance(for: iconAsset).isFullBleed ? 0 : 7
            )
            iv.translatesAutoresizingMaskIntoConstraints = false
            iconHolder.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: iconHolder.leadingAnchor),
                iv.trailingAnchor.constraint(equalTo: iconHolder.trailingAnchor),
                iv.topAnchor.constraint(equalTo: iconHolder.topAnchor),
                iv.bottomAnchor.constraint(equalTo: iconHolder.bottomAnchor),
            ])
        } else {
            iconHolder.layer?.backgroundColor = operation.kind.accentColor.withAlphaComponent(0.14).cgColor
            let iv = NSImageView()
            iv.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
            iv.contentTintColor = operation.kind.accentColor
            iv.translatesAutoresizingMaskIntoConstraints = false
            iconHolder.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: iconHolder.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: iconHolder.centerYAnchor),
            ])
        }

        let titleField = NSTextField(labelWithString: operation.title)
        titleField.font = .systemFont(ofSize: 15, weight: .semibold)
        titleField.textColor = RXNativeColor.ink

        statusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        statusLabel.textColor = RXNativeColor.inkSecondary

        let subField = NSTextField(labelWithString: operation.subtitle)
        subField.font = RXNativeFont.caption
        subField.textColor = RXNativeColor.inkTertiary

        let metaRow = NSStackView(views: [statusLabel, subField])
        metaRow.orientation = .horizontal
        metaRow.spacing = 8

        let textStack = NSStackView(views: [titleField, metaRow])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        statusRing.target = self
        statusRing.action = #selector(cancelTapped)

        let headerRow = NSStackView(views: [iconHolder, textStack, NSView(), statusRing])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 12
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let cmdLabel = NSTextField(wrappingLabelWithString: "$ \(operation.command)")
        cmdLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cmdLabel.textColor = RXNativeColor.inkSecondary
        cmdLabel.translatesAutoresizingMaskIntoConstraints = false

        let logScroll = NSScrollView()
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .bezelBorder
        logScroll.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.string = operation.log.isEmpty ? String(localized: "Waiting for output…") : operation.log
        textView.autoresizingMask = [.width]
        logScroll.documentView = textView

        copyButton.target = self
        copyButton.action = #selector(copyLogTapped)

        terminalButton.target = self
        terminalButton.action = #selector(openTerminalTapped)

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)

        doneButton.target = self
        doneButton.action = #selector(doneTapped)

        let btnRow = NSStackView(views: [copyButton, terminalButton, NSView(), cancelButton, doneButton])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 8
        btnRow.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(headerRow)
        view.addSubview(cmdLabel)
        view.addSubview(logScroll)
        view.addSubview(btnRow)

        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 580),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 440),

            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            headerRow.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),

            cmdLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            cmdLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            cmdLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 12),

            logScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            logScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            logScroll.topAnchor.constraint(equalTo: cmdLabel.bottomAnchor, constant: 10),
            logScroll.bottomAnchor.constraint(equalTo: btnRow.topAnchor, constant: -14),

            btnRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            btnRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            btnRow.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
        ])

        operation.onSheetLogChunk = { [weak self] _ in
            guard let self else { return }
            self.textView.string = self.operation.log
            self.textView.scrollToEndOfDocument(nil)
        }
        operation.onSheetStateChange = { [weak self] in
            self?.syncUI()
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.operation.phase == .running, !self.operation.isCancelling else { return }
                let secs = Int(Date().timeIntervalSince(self.operation.startedAt))
                self.statusLabel.stringValue = String(localized: "Running… \(secs)s")
            }
        }

        syncUI()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        timer?.invalidate()
        timer = nil
        operation.onSheetLogChunk = nil
        operation.onSheetStateChange = nil
    }

    private func syncUI() {
        if operation.phase != .running {
            timer?.invalidate()
            timer = nil
            textView.string = operation.log.isEmpty ? String(localized: "(No output)") : operation.log
            textView.scrollToEndOfDocument(nil)
        }

        switch operation.phase {
        case .running:
            statusRing.transition(to: .running)
            if operation.isCancelling {
                statusLabel.stringValue = String(localized: "Cancelling…")
                statusRing.isEnabled = false
                cancelButton.isEnabled = false
            } else {
                let secs = Int(Date().timeIntervalSince(operation.startedAt))
                statusLabel.stringValue = secs > 0 ? String(localized: "Running… \(secs)s") : String(localized: "Running…")
                statusLabel.textColor = RXNativeColor.inkSecondary
                cancelButton.isEnabled = true
            }
            cancelButton.isHidden = false
            doneButton.title = String(localized: "Close")
            doneButton.isHidden = false
            copyButton.isHidden = operation.log.isEmpty
            terminalButton.isHidden = true

        case .succeeded, .cancelled, .failed:
            let secs = operation.result.map { String(format: "%.1fs", $0.seconds) } ?? ""
            if operation.phase == .succeeded {
                statusRing.transition(to: .succeeded)
                statusLabel.stringValue = secs.isEmpty ? String(localized: "Completed") : String(localized: "Completed in \(secs)")
                statusLabel.textColor = RXNativeColor.success
            } else if operation.phase == .cancelled {
                statusRing.transition(to: .cancelled)
                statusLabel.stringValue = String(localized: "Cancelled")
                statusLabel.textColor = RXNativeColor.inkSecondary
            } else {
                statusRing.transition(to: .failed)
                let codeText = operation.result?.exitCode.map { " (exit \($0))" } ?? ""
                statusLabel.stringValue = String(localized: "Failed\(codeText)")
                statusLabel.textColor = RXNativeColor.warning
            }
            copyButton.isHidden = false
            let needsTerminal = (operation.phase != .succeeded) || (operation.result?.needsTerminalHint == true)
            terminalButton.isHidden = !needsTerminal
            cancelButton.isHidden = true
            doneButton.title = String(localized: "Done")
            doneButton.isHidden = false
        }
    }

    @objc private func copyLogTapped() {
        Dialogs.sendPasteboard(str: operation.log.isEmpty ? operation.command : operation.log)
    }

    @objc private func openTerminalTapped() {
        dismiss(nil)
        onOpenInTerminal()
    }

    @objc private func cancelTapped() {
        operation.cancel()
    }

    @objc private func doneTapped() {
        dismiss(nil)
    }
}
