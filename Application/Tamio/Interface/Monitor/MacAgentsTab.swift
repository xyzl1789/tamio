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
    private var hasLoaded = false
    private var loading = false

    private let filterPicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let updateAllButton = RXNativeButton(title: String(localized: "Update All"), style: .primary, size: .small, systemImage: "arrow.up.circle.fill")
    private let spinner = NSProgressIndicator()
    private let scrollView = NSScrollView()
    private let docView = AgentsFlippedView()
    private let sectionsStack = NSStackView()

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

        let toolbar = NSStackView(views: [filterPicker, summaryLabel, NSView(), spinner, updateAllButton, refreshBtn])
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

    @objc private func onUpdateAllTapped() {
        let upgradable = statuses.filter { $0.hasUpdate }
        guard !upgradable.isEmpty else { return }
        let combined = upgradable.compactMap(\.updateCommand).joined(separator: " && ")
        guard !combined.isEmpty else { return }
        let names = upgradable.map(\.descriptor.name).joined(separator: ", ")
        confirmCommand(
            title: String(localized: "Update \(upgradable.count) agents on \(session.machine.name)?"),
            message: String(localized: "This opens a new SSH terminal session and updates: \(names)."),
            command: combined,
            primaryTitle: String(localized: "Run in Terminal")
        )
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
        statuses = parsed.map { $0.withLatestVersion(latestVersions[$0.id]) }
        hasLoaded = true
        rebuildList()

        if forceLatest || latestVersions.isEmpty {
            let installedDescriptors = statuses.filter(\.isInstalled).map(\.descriptor)
            if !installedDescriptors.isEmpty {
                let fetched = await ServerAgentLatestVersionChecker.fetchAll(for: installedDescriptors)
                latestVersions.merge(fetched) { _, new in new }
                statuses = statuses.map { $0.withLatestVersion(latestVersions[$0.id]) }
                rebuildList()
            }
        }
    }

    private func rebuildList() {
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
                summaryLabel.stringValue = String(localized: "No agents installed · Install below")
            } else if updatesCount > 0 {
                summaryLabel.stringValue = String(localized: "\(totalInstalled) installed · \(updatesCount) update available")
            } else {
                summaryLabel.stringValue = String(localized: "\(totalInstalled) installed · All up to date")
            }
        } else if !loading && session.phase != .connected {
            summaryLabel.stringValue = String(localized: "Waiting for SSH connection…")
        }

        if !installed.isEmpty {
            sectionsStack.addArrangedSubview(makeSection(title: String(localized: "Installed"), items: installed))
            if let last = sectionsStack.arrangedSubviews.last {
                last.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
            }
        }

        let orderedCats: [ServerAgentCategory] = switch filter {
        case .all: [.ai, .ops, .apps]
        case .ai: [.ai]
        case .ops: [.ops]
        case .apps: [.apps]
        }
        for category in orderedCats {
            let available = filtered.filter { !$0.isInstalled && $0.descriptor.category == category }
                .sorted { $0.descriptor.name.localizedStandardCompare($1.descriptor.name) == .orderedAscending }
            guard !available.isEmpty else { continue }
            let sectionTitle = installed.isEmpty
                ? category.title
                : "\(String(localized: "Available")) · \(category.title)"
            sectionsStack.addArrangedSubview(makeSection(title: sectionTitle, items: available))
            if let last = sectionsStack.arrangedSubviews.last {
                last.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
            }
        }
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
                onPrimaryAction: { [weak self] st in
                    self?.handlePrimaryAction(st)
                },
                onUninstall: { [weak self] st in
                    self?.handleUninstall(st)
                },
                onDocs: { desc in
                    NSWorkspace.shared.open(desc.docsURL)
                }
            )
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
        if status.isInstalled {
            guard let cmd = status.updateCommand else {
                NSWorkspace.shared.open(desc.docsURL)
                return
            }
            var lines = [String(localized: "This opens a new SSH terminal session and runs the update command matching how this agent was installed.")]
            if let note = desc.installNote { lines.append(note) }
            confirmCommand(
                title: String(localized: "Update \(desc.name) on \(session.machine.name)?"),
                message: lines.joined(separator: "\n\n"),
                command: cmd,
                primaryTitle: String(localized: "Run in Terminal")
            )
        } else {
            guard let cmd = desc.installCommand else {
                NSWorkspace.shared.open(desc.docsURL)
                return
            }
            var lines = [String(localized: "This opens a new SSH terminal session and runs the official install command.")]
            if let note = desc.installNote { lines.append(note) }
            confirmCommand(
                title: String(localized: "Install \(desc.name) on \(session.machine.name)?"),
                message: lines.joined(separator: "\n\n"),
                command: cmd,
                primaryTitle: String(localized: "Run in Terminal")
            )
        }
    }

    private func handleUninstall(_ status: ServerAgentStatus) {
        guard let cmd = status.uninstallCommand else { return }
        confirmCommand(
            title: String(localized: "Uninstall \(status.descriptor.name) from \(session.machine.name)?"),
            message: String(localized: "This opens a new SSH terminal session and runs the uninstall command so you can review output."),
            command: cmd,
            primaryTitle: String(localized: "Run in Terminal"),
            isDestructive: true
        )
    }

    private func confirmCommand(
        title: String,
        message: String,
        command: String,
        primaryTitle: String,
        isDestructive: Bool = false
    ) {
        let alert = NSAlert()
        alert.alertStyle = isDestructive ? .warning : .informational
        alert.messageText = title
        alert.informativeText = message

        let cmdBox = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 78))
        cmdBox.hasVerticalScroller = true
        cmdBox.borderType = .bezelBorder
        let tv = NSTextView(frame: cmdBox.bounds)
        tv.string = command
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.autoresizingMask = [.width]
        cmdBox.documentView = tv
        alert.accessoryView = cmdBox

        alert.addButton(withTitle: primaryTitle)
        alert.addButton(withTitle: String(localized: "Copy Command"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                AppRouter.shared.openTerminal(machine: self.session.machine.id, initialCommand: command)
            case .alertSecondButtonReturn:
                Dialogs.sendPasteboard(str: command)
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
}

@MainActor
private final class MacAgentRowView: NSView {
    private let status: ServerAgentStatus
    private let onPrimaryAction: (ServerAgentStatus) -> Void
    private let onUninstall: (ServerAgentStatus) -> Void
    private let onDocs: (ServerAgentDescriptor) -> Void
    private let iconBox = NSView()
    private let methodBg = NSView()
    private let methodLabel = NSTextField(labelWithString: "")
    private let versionBg = NSView()
    private let versionLabel = NSTextField(labelWithString: "")
    private let offPathBg = NSView()
    private let offPathLabel = NSTextField(labelWithString: "")

    init(
        status: ServerAgentStatus,
        onPrimaryAction: @escaping (ServerAgentStatus) -> Void,
        onUninstall: @escaping (ServerAgentStatus) -> Void,
        onDocs: @escaping (ServerAgentDescriptor) -> Void
    ) {
        self.status = status
        self.onPrimaryAction = onPrimaryAction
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
        if status.isInstalled, let ver = status.version {
            let verText: String
            if status.hasUpdate, let latest = status.latestVersion {
                verText = "v\(ver) → v\(latest)"
            } else {
                verText = ver.hasPrefix("v") ? ver : "v\(ver)"
            }
            styleBadge(bg: versionBg, label: versionLabel, text: verText, monospaced: true)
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

        var rightButtons: [NSView] = [docsBtn]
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
        if !status.isInstalled {
            if desc.installCommand != nil {
                actionTitle = String(localized: "Install")
                actionStyle = .primary
                actionIcon = "arrow.down.circle"
            } else {
                actionTitle = String(localized: "Site")
                actionStyle = .secondary
                actionIcon = "arrow.up.right"
            }
        } else if status.updateCommand == nil {
            actionTitle = String(localized: "Site")
            actionStyle = .secondary
            actionIcon = "arrow.up.right"
        } else if status.hasUpdate {
            actionTitle = String(localized: "Update")
            actionStyle = .primary
            actionIcon = "arrow.up.circle.fill"
        } else {
            actionTitle = String(localized: "Update")
            actionStyle = .secondary
            actionIcon = "arrow.clockwise"
        }
        let actionBtn = RXNativeButton(
            title: actionTitle,
            style: actionStyle,
            size: .small,
            systemImage: actionIcon,
            target: self,
            action: #selector(primaryTapped)
        )
        actionBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 86).isActive = true
        rightButtons.append(actionBtn)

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
            let verColor = status.hasUpdate ? RXNativeColor.accent : RXNativeColor.success
            versionBg.layer?.backgroundColor = verColor.withAlphaComponent(0.14).cgColor
            versionLabel.textColor = verColor
            offPathBg.layer?.backgroundColor = RXNativeColor.warning.withAlphaComponent(0.16).cgColor
            offPathLabel.textColor = RXNativeColor.warning
        }
    }

    @objc private func primaryTapped() { onPrimaryAction(status) }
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
