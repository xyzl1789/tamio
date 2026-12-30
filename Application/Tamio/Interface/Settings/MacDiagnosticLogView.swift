//
//  MacDiagnosticLogView.swift
//  Tamio (macOS)
//
//  Native macOS diagnostic log inspector matching Tamio's frosted-glass design
//  system and the clean high-density inspection list layout:
//  - Header with live status badge, inline search, pause/sort/refresh, and actions
//  - Composable `+ Add Filter` capsule menu with removable active filter chips
//    and Current / Previous / System Log (OSLog) session switcher
//  - Edge-to-edge plain stream rows (framed icon, colored status dot + inline
//    module/context metadata, full unwrapped headline, bottom tag + `#seq HH:mm:ss`)
//  - Split-pane trailing Detail Inspector with selectable raw payload, metadata
//    rows, copy actions, and Reveal in Finder / Save export.
//

import AppKit
import Combine
import SwiftUI
import TamioDesign
import TamioModule
import UniformTypeIdentifiers

struct MacDiagnosticLogView: NSViewRepresentable {
    /// False while Settings is kept mounted in the background.
    var active = true

    func makeNSView(context _: Context) -> MacDiagnosticLogNSView {
        MacDiagnosticLogNSView(active: active)
    }

    func updateNSView(_ nsView: MacDiagnosticLogNSView, context _: Context) {
        nsView.setActive(active)
    }

    static func dismantleNSView(_ nsView: MacDiagnosticLogNSView, coordinator _: ()) {
        nsView.teardown()
    }
}

// MARK: - Pure AppKit Diagnostic Log Screen

@MainActor
final class MacDiagnosticLogNSView: NSView, NSSearchFieldDelegate {
    private let model = DiagnosticLogStore()
    private var active: Bool
    private var selectedEntryID: Int?
    private var copiedAll = false
    nonisolated(unsafe) private var copyResetTask: Task<Void, Never>?
    nonisolated(unsafe) private var cancellable: AnyCancellable?
    private var renderScheduled = false

    private let tableVC = DiagnosticLogTableViewController()
    private let inspector = MacDiagnosticLogInspectorNSView()
    private let inspectorHairline = NSView()
    private var inspectorWidthConstraint: NSLayoutConstraint?

    private let statusPill = NSView()
    private let statusDot = NSView()
    private let statusStateLabel = NSTextField(labelWithString: "")
    private let statusMetaLabel = NSTextField(labelWithString: "")
    private let errorPill = RXNativeButton(title: "", style: .destructive, size: .mini)
    private let warningPill = RXNativeButton(title: "", style: .tonal, size: .mini)
    private let searchField = NSSearchField()
    private let liveBtn = RXNativeButton(style: .secondary, systemImage: "pause.fill")
    private let sortBtn = RXNativeButton(style: .secondary, systemImage: "arrow.up.arrow.down")
    private let refreshBtn = RXNativeButton(style: .secondary, systemImage: "arrow.clockwise")
    private let actionsBtn = RXNativeButton(style: .secondary, systemImage: "ellipsis")
    private let chipsStack = NSStackView()
    private let sourcePicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let card = RXNativeCardView()
    private let emptyBox = NSView()
    private let emptyIcon = NSImageView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyMsg = NSTextField(wrappingLabelWithString: "")
    private let emptyResetBtn = RXNativeButton(title: String(localized: "Reset Filters"), style: .secondary, size: .small)

    private var lastSourcesKey = ""
    private var lastChipsKey = ""

    init(active: Bool) {
        self.active = active
        super.init(frame: .zero)
        buildUI()
        cancellable = model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.scheduleRender()
            }
        if active {
            model.start()
        }
        render()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    deinit {
        cancellable?.cancel()
        copyResetTask?.cancel()
    }

    func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        if isActive {
            model.start()
        } else {
            model.stop()
        }
    }

    func teardown() {
        cancellable?.cancel()
        cancellable = nil
        copyResetTask?.cancel()
        copyResetTask = nil
        model.stop()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        render()
    }

    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.render()
        }
    }

    private func buildUI() {
        // Header row
        let titleLabel = NSTextField(labelWithString: String(localized: "Diagnostic Logs"))
        titleLabel.font = RXNativeFont.pageTitle
        titleLabel.textColor = RXNativeColor.ink

        statusPill.wantsLayer = true
        statusPill.layer?.cornerRadius = 11
        statusPill.layer?.cornerCurve = .continuous
        statusPill.layer?.borderWidth = 0.6
        statusPill.layer?.borderColor = RXNativeColor.hairline.cgColor
        statusPill.layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.85).cgColor
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.25
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([statusDot.widthAnchor.constraint(equalToConstant: 6.5), statusDot.heightAnchor.constraint(equalToConstant: 6.5)])
        statusStateLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        statusMetaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusMetaLabel.textColor = RXNativeColor.inkSecondary
        let statusInner = NSStackView(views: [statusDot, statusStateLabel, statusMetaLabel])
        statusInner.orientation = .horizontal
        statusInner.alignment = .centerY
        statusInner.spacing = 5
        statusInner.translatesAutoresizingMaskIntoConstraints = false
        statusPill.addSubview(statusInner)
        NSLayoutConstraint.activate([
            statusInner.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 9),
            statusInner.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -9),
            statusInner.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 4),
            statusInner.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -4),
        ])

        configureCountPill(errorPill, target: self, action: #selector(toggleErrorFilter))
        configureCountPill(warningPill, target: self, action: #selector(toggleWarningFilter))

        let titleGroup = NSStackView(views: [titleLabel, statusPill, errorPill, warningPill])
        titleGroup.orientation = .horizontal
        titleGroup.alignment = .centerY
        titleGroup.spacing = RX.Space.s2

        searchField.placeholderString = String(localized: "Filter logs, module, or #line")
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 210).isActive = true

        configureIconBtn(liveBtn, symbol: "pause.fill", tip: String(localized: "Pause Live Updates"), action: #selector(toggleLive))
        configureIconBtn(sortBtn, symbol: "arrow.up.arrow.down", tip: String(localized: "Oldest First"), action: #selector(toggleSort))
        configureIconBtn(refreshBtn, symbol: "arrow.clockwise", tip: String(localized: "Refresh"), action: #selector(refreshTapped))
        configureIconBtn(actionsBtn, symbol: "ellipsis", tip: String(localized: "Actions"), action: #selector(actionsMenuTapped))

        let headerRight = NSStackView(views: [searchField, liveBtn, sortBtn, refreshBtn, actionsBtn])
        headerRight.orientation = .horizontal
        headerRight.alignment = .centerY
        headerRight.spacing = RX.Space.s2

        let headerRow = NSStackView(views: [titleGroup, NSView(), headerRight])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = RX.Space.s3
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        // Filter strip + source RXMailCategoryPickerView
        let chipScroll = NSScrollView()
        chipScroll.drawsBackground = false
        chipScroll.hasHorizontalScroller = false
        chipScroll.hasVerticalScroller = false
        chipScroll.borderType = .noBorder
        chipScroll.translatesAutoresizingMaskIntoConstraints = false
        chipsStack.orientation = .horizontal
        chipsStack.alignment = .centerY
        chipsStack.spacing = 7
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        let chipDoc = NSView()
        chipDoc.translatesAutoresizingMaskIntoConstraints = false
        chipDoc.addSubview(chipsStack)
        chipScroll.documentView = chipDoc
        NSLayoutConstraint.activate([
            chipScroll.heightAnchor.constraint(equalToConstant: 30),
            chipDoc.leadingAnchor.constraint(equalTo: chipScroll.contentView.leadingAnchor),
            chipDoc.topAnchor.constraint(equalTo: chipScroll.contentView.topAnchor),
            chipDoc.bottomAnchor.constraint(equalTo: chipScroll.contentView.bottomAnchor),
            chipDoc.heightAnchor.constraint(equalToConstant: 30),
            chipsStack.leadingAnchor.constraint(equalTo: chipDoc.leadingAnchor),
            chipsStack.trailingAnchor.constraint(equalTo: chipDoc.trailingAnchor),
            chipsStack.centerYAnchor.constraint(equalTo: chipDoc.centerYAnchor),
        ])

        sourcePicker.setContentHuggingPriority(.required, for: .horizontal)
        sourcePicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        sourcePicker.onSelect = { [weak self] id in
            guard let self, let src = DiagnosticLogSource.allCases.first(where: { $0.rawValue == id }), src != self.model.source else { return }
            self.model.source = src
        }

        let filterRow = NSStackView(views: [chipScroll, sourcePicker])
        filterRow.orientation = .horizontal
        filterRow.alignment = .centerY
        filterRow.spacing = RX.Space.s3
        filterRow.translatesAutoresizingMaskIntoConstraints = false

        // Master-detail card
        card.cornerRadius = RX.Radius.card
        card.translatesAutoresizingMaskIntoConstraints = false

        let tableView = tableVC.view
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableVC.onSelect = { [weak self] id in
            guard let self else { return }
            self.selectedEntryID = (self.selectedEntryID == id) ? nil : id
            self.render()
        }
        tableVC.onFilterLevel = { [weak self] level in self?.model.filter.levels = [level] }
        tableVC.onFilterSubsystem = { [weak self] sub in self?.model.filter.subsystems = [sub] }
        tableVC.onRevealFile = { [weak self] in self?.revealActiveLogFile() }

        // Empty state
        emptyIcon.symbolConfiguration = .init(pointSize: 32, weight: .light)
        emptyIcon.contentTintColor = RXNativeColor.inkTertiary
        emptyTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        emptyTitle.textColor = RXNativeColor.ink
        emptyTitle.alignment = .center
        emptyMsg.font = RXNativeFont.body
        emptyMsg.textColor = RXNativeColor.inkSecondary
        emptyMsg.alignment = .center
        emptyResetBtn.target = self
        emptyResetBtn.action = #selector(resetFiltersTapped)
        let emptyStack = NSStackView(views: [emptyIcon, emptyTitle, emptyMsg, emptyResetBtn])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = RX.Space.s2
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyBox.translatesAutoresizingMaskIntoConstraints = false
        emptyBox.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            emptyStack.centerXAnchor.constraint(equalTo: emptyBox.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyBox.centerYAnchor),
            emptyStack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])

        let listHolder = NSView()
        listHolder.translatesAutoresizingMaskIntoConstraints = false
        listHolder.addSubview(tableView)
        listHolder.addSubview(emptyBox)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: listHolder.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: listHolder.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: listHolder.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: listHolder.bottomAnchor),
            emptyBox.leadingAnchor.constraint(equalTo: listHolder.leadingAnchor),
            emptyBox.trailingAnchor.constraint(equalTo: listHolder.trailingAnchor),
            emptyBox.topAnchor.constraint(equalTo: listHolder.topAnchor),
            emptyBox.bottomAnchor.constraint(equalTo: listHolder.bottomAnchor),
        ])

        inspectorHairline.wantsLayer = true
        inspectorHairline.translatesAutoresizingMaskIntoConstraints = false
        inspector.translatesAutoresizingMaskIntoConstraints = false
        let iw = inspector.widthAnchor.constraint(equalToConstant: 0)
        iw.isActive = true
        inspectorWidthConstraint = iw

        card.addSubview(listHolder)
        card.addSubview(inspectorHairline)
        card.addSubview(inspector)
        NSLayoutConstraint.activate([
            listHolder.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            listHolder.topAnchor.constraint(equalTo: card.topAnchor),
            listHolder.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            listHolder.trailingAnchor.constraint(equalTo: inspectorHairline.leadingAnchor),

            inspectorHairline.topAnchor.constraint(equalTo: card.topAnchor),
            inspectorHairline.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            inspectorHairline.widthAnchor.constraint(equalToConstant: 1),
            inspectorHairline.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),

            inspector.topAnchor.constraint(equalTo: card.topAnchor),
            inspector.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            inspector.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])

        addSubview(headerRow)
        addSubview(filterRow)
        addSubview(card)
        NSLayoutConstraint.activate([
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s6),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s6),
            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: RX.Space.s3),

            filterRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s6),
            filterRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s6),
            filterRow.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: RX.Space.s3),

            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s6),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s6),
            card.topAnchor.constraint(equalTo: filterRow.bottomAnchor, constant: RX.Space.s3),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s5),
        ])
    }

    private func configureCountPill(_ button: RXNativeButton, target: AnyObject, action: Selector) {
        button.customHeight = 22
        button.target = target
        button.action = action
    }

    private func configureIconBtn(_ button: RXNativeButton, symbol: String, tip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium))
        button.customHeight = RX.controlHeight
        button.horizontalPaddingOverride = 8
        button.toolTip = tip
        button.target = targetSelf
        button.action = action
    }

    private var targetSelf: AnyObject { self }

    private func render() {
        let shown = model.filteredEntries
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusPill.layer?.borderColor = RXNativeColor.hairline.cgColor
            statusPill.layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.85).cgColor
            inspectorHairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            let liveColor = model.liveFollow ? RXNativeColor.success : RXNativeColor.warning
            statusDot.layer?.backgroundColor = liveColor.cgColor
            statusStateLabel.stringValue = model.liveFollow ? String(localized: "Live") : String(localized: "Paused")
            statusStateLabel.textColor = liveColor

            let sizeText = ByteCountFormatter.string(fromByteCount: model.fileSizeBytes, countStyle: .file)
            let countText = shown.count == model.entries.count ? "\(model.entries.count)" : "\(shown.count)/\(model.entries.count)"
            statusMetaLabel.rxSetNumericText("· \(countText) · \(sizeText)")

            updateCountPill(
                errorPill,
                count: model.errorCount,
                label: String(localized: "Errors"),
                tint: RXNativeColor.danger,
                active: model.filter.levels.contains(.error),
                isDark: isDark
            )
            updateCountPill(
                warningPill,
                count: model.warningCount,
                label: String(localized: "Warnings"),
                tint: RXNativeColor.warning,
                active: model.filter.levels.contains(.warning),
                isDark: isDark
            )
        }

        liveBtn.image = NSImage(systemSymbolName: model.liveFollow ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        liveBtn.toolTip = model.liveFollow ? String(localized: "Pause Live Updates") : String(localized: "Resume Live Updates")
        sortBtn.toolTip = model.newestFirst ? String(localized: "Oldest First") : String(localized: "Newest First")

        if searchField.stringValue != model.searchText {
            searchField.stringValue = model.searchText
        }

        let sources = DiagnosticLogSource.allCases.filter { src in
            src != .previous || model.hasPreviousLog || model.source == .previous
        }
        let sKey = sources.map(\.rawValue).joined(separator: ",") + "|" + model.source.rawValue
        if sKey != lastSourcesKey {
            lastSourcesKey = sKey
            let items = sources.map { src -> RXMailPickerItem in
                let tint: NSColor = switch src {
                case .current: RXNativeColor.accent
                case .previous: RXNativeColor.series2
                case .osLog: RXNativeColor.warning
                }
                return RXMailPickerItem(
                    id: src.rawValue,
                    title: src.localizedTitle,
                    systemImage: src.systemImage,
                    tint: tint,
                    showsTitleWhenUnselected: true
                )
            }
            sourcePicker.configure(items: items, selectedID: model.source.rawValue, animated: true)
        }

        rebuildFilterChipsIfNeeded(isDark: isDark)

        // Empty state vs virtualized table
        let isEmpty = shown.isEmpty
        tableVC.view.isHidden = isEmpty
        emptyBox.isHidden = !isEmpty
        if isEmpty {
            let canReset = !model.entries.isEmpty && (model.filter.isActive || !model.searchText.isEmpty)
            emptyIcon.image = NSImage(systemSymbolName: model.entries.isEmpty ? "doc.text" : "magnifyingglass", accessibilityDescription: nil)
            emptyTitle.stringValue = model.entries.isEmpty ? String(localized: "No Diagnostic Logs") : String(localized: "No Matching Entries")
            emptyMsg.stringValue = model.entries.isEmpty
                ? String(localized: "Runtime events, SSH diagnostics, and sync logs will appear here.")
                : String(localized: "Try clearing the active filter or search query.")
            emptyResetBtn.isHidden = !canReset
        } else {
            tableVC.onRevealFile = model.activeFileURL != nil ? { [weak self] in self?.revealActiveLogFile() } : nil
            tableVC.apply(entries: shown, selectedID: selectedEntryID)
        }

        // Inspector split pane
        let selected = selectedEntryID.flatMap { id in
            model.filteredEntries.first(where: { $0.id == id }) ?? model.entries.first(where: { $0.id == id })
        }
        if let selected {
            inspectorHairline.isHidden = false
            inspector.isHidden = false
            inspectorWidthConstraint?.constant = 332
            inspector.configure(
                entry: selected,
                source: model.source,
                onClose: { [weak self] in
                    self?.selectedEntryID = nil
                    self?.render()
                },
                onFilterLevel: { [weak self] level in self?.model.filter.levels = [level] },
                onFilterSubsystem: { [weak self] sub in self?.model.filter.subsystems = [sub] },
                onRevealFile: { [weak self] in self?.revealActiveLogFile() }
            )
        } else {
            inspectorHairline.isHidden = true
            inspector.isHidden = true
            inspectorWidthConstraint?.constant = 0
        }
    }

    private func updateCountPill(_ button: RXNativeButton, count: Int, label: String, tint: NSColor, active: Bool, isDark _: Bool) {
        button.isHidden = count <= 0
        guard count > 0 else { return }
        button.title = "● \(count) \(label)"
        button.customTint = tint
        button.rxStyle = active ? .primary : .tonal
    }

    private func rebuildFilterChipsIfNeeded(isDark: Bool) {
        let chips = model.filter.activeChips
        let key = "\(isDark)|\(model.filter.isActive)|" + chips.map { "\($0.id)" }.joined(separator: ",")
        guard key != lastChipsKey else { return }
        lastChipsKey = key

        for sub in chipsStack.arrangedSubviews {
            chipsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let addBtn = RXNativeButton(
            title: String(localized: "Add Filter"),
            style: .tonal,
            size: .small,
            systemImage: "plus",
            target: self,
            action: #selector(addFilterMenuTapped(_:))
        )
        addBtn.customHeight = 26
        chipsStack.addArrangedSubview(addBtn)

        for chip in chips {
            let (title, tint, symbol): (String, NSColor, String) = switch chip {
            case let .level(level): (level.localizedTitle, level.macNSColor, "circle.fill")
            case let .subsystem(sub): (sub.localizedTitle, RXNativeColor.accent, sub.systemImage)
            case .stderrOnly: ("stderr", RXNativeColor.warning, "exclamationmark.triangle")
            }
            let pill = RXNativeButton(
                title: "\(title)  ✕",
                style: .tonal,
                size: .small,
                systemImage: symbol,
                target: self,
                action: #selector(removeChipTapped(_:))
            )
            pill.customTint = tint
            pill.customHeight = 26
            pill.identifier = NSUserInterfaceItemIdentifier(String(describing: chip))
            chipsStack.addArrangedSubview(pill)
        }

        if model.filter.isActive {
            let reset = RXNativeButton(title: String(localized: "Reset"), style: .ghost, size: .small, target: self, action: #selector(resetFiltersTapped))
            chipsStack.addArrangedSubview(reset)
        }
    }

    // MARK: - Actions & Search

    func controlTextDidChange(_ obj: Notification) {
        guard let sf = obj.object as? NSSearchField, sf === searchField else { return }
        model.searchText = sf.stringValue
    }

    @objc private func toggleErrorFilter() { model.filter.toggle(.error) }
    @objc private func toggleWarningFilter() { model.filter.toggle(.warning) }
    @objc private func toggleLive() { model.liveFollow.toggle() }
    @objc private func toggleSort() { model.newestFirst.toggle() }
    @objc private func refreshTapped() { model.reload(force: true) }
    @objc private func resetFiltersTapped() { model.resetFilters() }

    @objc private func removeChipTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue else { return }
        if let chip = model.filter.activeChips.first(where: { String(describing: $0) == raw }) {
            model.filter.remove(chip)
        }
    }

    @objc private func addFilterMenuTapped(_ sender: NSButton) {
        let menu = NSMenu()
        let levelHeader = NSMenuItem(title: String(localized: "Level"), action: nil, keyEquivalent: "")
        levelHeader.isEnabled = false
        menu.addItem(levelHeader)
        for level in DiagnosticLogEntry.Level.allCases {
            let count = countForLevel(level)
            let label = count > 0 ? "\(level.localizedTitle) (\(count))" : level.localizedTitle
            let item = LogMenuClosureItem(title: label) { [weak self] in self?.model.filter.toggle(level) }
            item.state = model.filter.levels.contains(level) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let subHeader = NSMenuItem(title: String(localized: "Module"), action: nil, keyEquivalent: "")
        subHeader.isEnabled = false
        menu.addItem(subHeader)
        let counts = model.subsystemCounts
        for sub in DiagnosticLogEntry.Subsystem.allCases {
            let count = counts[sub] ?? 0
            let selected = model.filter.subsystems.contains(sub)
            guard count > 0 || selected else { continue }
            let label = count > 0 ? "\(sub.localizedTitle) (\(count))" : sub.localizedTitle
            let item = LogMenuClosureItem(title: label) { [weak self] in self?.model.filter.toggle(sub) }
            item.image = NSImage(systemSymbolName: sub.systemImage, accessibilityDescription: nil)
            item.state = selected ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let stderrItem = LogMenuClosureItem(title: "stderr") { [weak self] in self?.model.filter.stderrOnly.toggle() }
        stderrItem.state = model.filter.stderrOnly ? .on : .off
        menu.addItem(stderrItem)

        if model.filter.isActive {
            menu.addItem(.separator())
            menu.addItem(LogMenuClosureItem(title: String(localized: "Reset Filters")) { [weak self] in self?.model.filter.reset() })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func actionsMenuTapped(_ sender: NSButton) {
        let menu = NSMenu()
        let hasEntries = !model.filteredEntries.isEmpty
        let copyItem = LogMenuClosureItem(title: copiedAll ? String(localized: "Copied") : String(localized: "Copy Visible Logs")) { [weak self] in
            guard let self else { return }
            let text = self.model.rawTextForExport()
            guard !text.isEmpty else { return }
            Dialogs.sendPasteboard(str: text)
            self.copiedAll = true
            self.copyResetTask?.cancel()
            self.copyResetTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.copiedAll = false
            }
        }
        copyItem.image = NSImage(systemSymbolName: copiedAll ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
        copyItem.isEnabled = hasEntries
        menu.addItem(copyItem)

        let exportItem = LogMenuClosureItem(title: String(localized: "Export Log File…")) { [weak self] in self?.exportVisibleLogs() }
        exportItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        exportItem.isEnabled = hasEntries
        menu.addItem(exportItem)

        if let url = model.activeFileURL, FileManager.default.fileExists(atPath: url.path) {
            let revealItem = LogMenuClosureItem(title: String(localized: "Reveal in Finder")) { [weak self] in self?.revealActiveLogFile() }
            revealItem.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            menu.addItem(revealItem)
        }

        if model.source == .current, !model.entries.isEmpty {
            menu.addItem(.separator())
            let clearItem = LogMenuClosureItem(title: String(localized: "Clear Current Log…")) { [weak self] in self?.confirmClearCurrentLog() }
            clearItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            menu.addItem(clearItem)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    private func countForLevel(_ level: DiagnosticLogEntry.Level) -> Int {
        switch level {
        case .error: model.snapshot.errorCount
        case .warning: model.snapshot.warningCount
        case .info: model.snapshot.infoCount
        case .debug: model.snapshot.debugCount
        }
    }

    private func revealActiveLogFile() {
        guard let url = model.activeFileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private static let exportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private func exportVisibleLogs() {
        let text = model.rawTextForExport()
        guard !text.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Tamio-Diagnostics-\(Self.exportDateFormatter.string(from: Date())).log"
        panel.allowedContentTypes = [.plainText, .log]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            Dialogs.presentError(with: error.localizedDescription)
        }
    }

    private func confirmClearCurrentLog() {
        Dialogs.requiresConfirmation(
            message: String(localized: "Clear Current Log?"),
            informative: String(localized: "This empties the current session log file. Previous session logs are kept."),
            confirmTitle: String(localized: "Clear"),
            destructive: true
        ) { [weak self] confirmed in
            guard confirmed else { return }
            MainActor.assumeIsolated {
                self?.selectedEntryID = nil
                self?.model.clearCurrentLog()
            }
        }
    }
}

private final class LogMenuClosureItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

// MARK: - Virtualized AppKit Diagnostic Log Table

@MainActor
private final class DiagnosticLogTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var onSelect: ((Int) -> Void)?
    var onFilterLevel: ((DiagnosticLogEntry.Level) -> Void)?
    var onFilterSubsystem: ((DiagnosticLogEntry.Subsystem) -> Void)?
    var onRevealFile: (() -> Void)?

    private var entries: [DiagnosticLogEntry] = []
    private var selectedID: Int?
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    override func loadView() {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("log"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.usesAutomaticRowHeights = true
        tableView.style = .plain
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(onRowClicked)

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        view = scrollView
    }

    func apply(entries: [DiagnosticLogEntry], selectedID: Int?) {
        let countChanged = (entries.count != self.entries.count)
        let firstOrLastChanged = (entries.first?.id != self.entries.first?.id) || (entries.last?.id != self.entries.last?.id)
        let selectionChanged = (selectedID != self.selectedID)
        self.entries = entries
        self.selectedID = selectedID
        if countChanged || firstOrLastChanged || selectionChanged {
            tableView.reloadData()
        }
    }

    func numberOfRows(in _: NSTableView) -> Int { entries.count }

    func tableView(_: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < entries.count else { return nil }
        let entry = entries[row]
        let cellID = NSUserInterfaceItemIdentifier("diag.log.cell")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? DiagnosticLogCellView) ?? DiagnosticLogCellView(identifier: cellID)
        cell.configure(entry: entry, isSelected: entry.id == selectedID)
        return cell
    }

    @objc private func onRowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < entries.count else { return }
        onSelect?(entries[row].id)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < entries.count else { return }
        let entry = entries[row]

        let copyMsg = NSMenuItem(title: String(localized: "Copy Message"), action: #selector(onCopyMsg(_:)), keyEquivalent: "")
        copyMsg.target = self
        copyMsg.representedObject = entry.headline
        menu.addItem(copyMsg)

        let copyRaw = NSMenuItem(title: String(localized: "Copy Raw Line"), action: #selector(onCopyMsg(_:)), keyEquivalent: "")
        copyRaw.target = self
        copyRaw.representedObject = entry.rawLine
        menu.addItem(copyRaw)

        menu.addItem(.separator())

        let filterSub = NSMenuItem(title: String(localized: "Filter by \(entry.subsystem.localizedTitle)"), action: #selector(onFilterSub(_:)), keyEquivalent: "")
        filterSub.target = self
        filterSub.representedObject = entry.subsystem
        menu.addItem(filterSub)

        let filterLvl = NSMenuItem(title: String(localized: "Filter by \(entry.level.localizedTitle)"), action: #selector(onFilterLvl(_:)), keyEquivalent: "")
        filterLvl.target = self
        filterLvl.representedObject = entry.level
        menu.addItem(filterLvl)

        if onRevealFile != nil {
            menu.addItem(.separator())
            let reveal = NSMenuItem(title: String(localized: "Reveal in Finder"), action: #selector(onReveal), keyEquivalent: "")
            reveal.target = self
            menu.addItem(reveal)
        }
    }

    @objc private func onCopyMsg(_ sender: NSMenuItem) {
        if let str = sender.representedObject as? String { Dialogs.sendPasteboard(str: str) }
    }

    @objc private func onFilterSub(_ sender: NSMenuItem) {
        if let sub = sender.representedObject as? DiagnosticLogEntry.Subsystem { onFilterSubsystem?(sub) }
    }

    @objc private func onFilterLvl(_ sender: NSMenuItem) {
        if let lvl = sender.representedObject as? DiagnosticLogEntry.Level { onFilterLevel?(lvl) }
    }

    @objc private func onReveal() { onRevealFile?() }
}

private final class DiagnosticLogCellView: NSTableCellView {
    private let metaLabel = NSTextField(labelWithString: "")
    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let badgeDot = NSView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true

        badgeDot.wantsLayer = true
        badgeDot.layer?.cornerRadius = 3.5
        badgeDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            badgeDot.widthAnchor.constraint(equalToConstant: 7),
            badgeDot.heightAnchor.constraint(equalToConstant: 7),
        ])

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        headlineLabel.font = .systemFont(ofSize: 13, weight: .regular)
        headlineLabel.textColor = RXNativeColor.ink
        footerLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        footerLabel.textColor = RXNativeColor.inkTertiary

        let metaRow = NSStackView(views: [badgeDot, metaLabel, NSView()])
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 6

        let stack = NSStackView(views: [metaRow, headlineLabel, footerLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            metaRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            headlineLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(entry: DiagnosticLogEntry, isSelected: Bool) {
        layer?.backgroundColor = isSelected ? RXNativeColor.rowSelected.cgColor : NSColor.clear.cgColor
        let tint: NSColor = switch entry.level {
        case .error: RXNativeColor.danger
        case .warning: RXNativeColor.warning
        case .info, .debug: RXNativeColor.inkSecondary
        }
        badgeDot.layer?.backgroundColor = tint.cgColor
        metaLabel.textColor = tint
        let ctx = entry.contextLabel.map { " · \($0)" } ?? (entry.stream == .stderr ? " · stderr" : "")
        metaLabel.stringValue = "\(entry.level.localizedTitle) · \(entry.subsystem.localizedTitle)\(ctx) · \(entry.formattedByteCount)"
        headlineLabel.stringValue = entry.headline
        footerLabel.stringValue = "[\(entry.sourceTag)]  \(entry.sequenceAndTimeText)"
    }
}

// MARK: - Pure AppKit Detail Inspector Pane

private final class InspectorFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class MacDiagnosticLogInspectorNSView: NSView {
    private let badgeBox = NSView()
    private let badgeIcon = NSImageView()
    private let dot = NSView()
    private let levelLabel = NSTextField(labelWithString: "")
    private let seqLabel = NSTextField(labelWithString: "")
    private let tsLabel = NSTextField(labelWithString: "")
    private let closeBtn = NSButton()
    private let messageField = NSTextField(wrappingLabelWithString: "")
    private let copyMsgBtn = RXNativeButton(title: String(localized: "Copy"), style: .secondary, size: .mini)
    private let metaStack = NSStackView()
    private let rawField = NSTextField(wrappingLabelWithString: "")
    private let copyRawBtn = RXNativeButton(title: String(localized: "Copy Raw Line"), style: .secondary, size: .mini)
    private let filterSubBtn = RXNativeButton(title: "", style: .secondary, size: .small)
    private let filterLevelBtn = RXNativeButton(title: "", style: .secondary, size: .small)
    private let revealBtn = RXNativeButton(title: String(localized: "Reveal in Finder"), style: .secondary, size: .small)

    private let headerHairline = NSView()
    private var styledBoxes: [NSView] = []
    private var entry: DiagnosticLogEntry?
    private var onClose: (() -> Void)?
    private var onFilterLevel: ((DiagnosticLogEntry.Level) -> Void)?
    private var onFilterSubsystem: ((DiagnosticLogEntry.Subsystem) -> Void)?
    private var onRevealFile: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.45).cgColor
            headerHairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            for box in styledBoxes {
                box.layer?.backgroundColor = RXNativeColor.surface.cgColor
                box.layer?.borderColor = RXNativeColor.hairline.cgColor
            }
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        badgeBox.wantsLayer = true
        badgeBox.layer?.cornerRadius = 7
        badgeBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([badgeBox.widthAnchor.constraint(equalToConstant: 26), badgeBox.heightAnchor.constraint(equalToConstant: 26)])
        badgeIcon.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badgeIcon)
        NSLayoutConstraint.activate([
            badgeIcon.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            badgeIcon.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor),
        ])

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.25
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 6.5), dot.heightAnchor.constraint(equalToConstant: 6.5)])

        levelLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        seqLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        seqLabel.textColor = RXNativeColor.inkTertiary
        tsLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        tsLabel.textColor = RXNativeColor.inkSecondary

        let titleTop = NSStackView(views: [dot, levelLabel, seqLabel])
        titleTop.orientation = .horizontal
        titleTop.alignment = .centerY
        titleTop.spacing = 5
        let titleCol = NSStackView(views: [titleTop, tsLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 1

        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Close"))
        closeBtn.isBordered = false
        closeBtn.contentTintColor = RXNativeColor.inkSecondary
        closeBtn.target = self
        closeBtn.action = #selector(onCloseTapped)

        let header = NSStackView(views: [badgeBox, titleCol, NSView(), closeBtn])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = RX.Space.s2
        header.translatesAutoresizingMaskIntoConstraints = false

        headerHairline.wantsLayer = true
        headerHairline.translatesAutoresizingMaskIntoConstraints = false
        headerHairline.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let hair = headerHairline

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = InspectorFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        copyMsgBtn.target = self
        copyMsgBtn.action = #selector(onCopyMessage)

        messageField.font = RXNativeFont.body
        messageField.textColor = RXNativeColor.ink
        messageField.isSelectable = true
        messageField.maximumNumberOfLines = 0

        let msgHeader = NSStackView(views: [makeCaps(String(localized: "Message")), NSView(), copyMsgBtn])
        msgHeader.orientation = .horizontal
        msgHeader.alignment = .centerY

        metaStack.orientation = .vertical
        metaStack.alignment = .leading
        metaStack.spacing = 0

        copyRawBtn.target = self
        copyRawBtn.action = #selector(onCopyRaw)

        rawField.font = RXNativeFont.mono
        rawField.textColor = RXNativeColor.inkSecondary
        rawField.isSelectable = true
        rawField.maximumNumberOfLines = 0

        let rawHeader = NSStackView(views: [makeCaps(String(localized: "Raw Entry")), NSView(), copyRawBtn])
        rawHeader.orientation = .horizontal
        rawHeader.alignment = .centerY

        for btn in [filterSubBtn, filterLevelBtn, revealBtn] {
            btn.target = self
        }
        filterSubBtn.action = #selector(onFilterSubTapped)
        filterLevelBtn.action = #selector(onFilterLevelTapped)
        revealBtn.action = #selector(onRevealTapped)

        let filterCol = NSStackView(views: [filterSubBtn, filterLevelBtn, revealBtn])
        filterCol.orientation = .vertical
        filterCol.alignment = .leading
        filterCol.spacing = 6

        let msgCard = makeBox(messageField)
        let metaCard = makeBox(metaStack, vPad: 4)
        let rawCard = makeBox(rawField)

        let content = NSStackView(views: [
            msgHeader, msgCard,
            makeCaps(String(localized: "Metadata")), metaCard,
            rawHeader, rawCard,
            makeCaps(String(localized: "Quick Filters")), filterCol,
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        content.setCustomSpacing(16, after: msgCard)
        content.setCustomSpacing(16, after: metaCard)
        content.setCustomSpacing(16, after: rawCard)

        doc.addSubview(content)
        scroll.documentView = doc

        addSubview(header)
        addSubview(hair)
        addSubview(scroll)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            hair.leadingAnchor.constraint(equalTo: leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: trailingAnchor),
            hair.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: hair.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: doc.topAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -14),
            msgHeader.widthAnchor.constraint(equalTo: content.widthAnchor),
            msgCard.widthAnchor.constraint(equalTo: content.widthAnchor),
            metaCard.widthAnchor.constraint(equalTo: content.widthAnchor),
            rawHeader.widthAnchor.constraint(equalTo: content.widthAnchor),
            rawCard.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
    }

    private func makeCaps(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text.uppercased())
        lbl.font = .systemFont(ofSize: 10.5, weight: .semibold)
        lbl.textColor = RXNativeColor.inkTertiary
        return lbl
    }

    private func makeBox(_ inner: NSView, vPad: CGFloat = 10) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = RXNativeColor.surface.cgColor
        box.layer?.cornerRadius = RX.Radius.lg
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 0.6
        box.layer?.borderColor = RXNativeColor.hairline.cgColor
        styledBoxes.append(box)
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            inner.topAnchor.constraint(equalTo: box.topAnchor, constant: vPad),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -vPad),
        ])
        return box
    }

    func configure(
        entry: DiagnosticLogEntry,
        source: DiagnosticLogSource,
        onClose: @escaping () -> Void,
        onFilterLevel: @escaping (DiagnosticLogEntry.Level) -> Void,
        onFilterSubsystem: @escaping (DiagnosticLogEntry.Subsystem) -> Void,
        onRevealFile: @escaping () -> Void
    ) {
        let changed = (self.entry?.id != entry.id)
        self.entry = entry
        self.onClose = onClose
        self.onFilterLevel = onFilterLevel
        self.onFilterSubsystem = onFilterSubsystem
        self.onRevealFile = onRevealFile

        let tint: NSColor = switch entry.level {
        case .error: RXNativeColor.danger
        case .warning: RXNativeColor.warning
        case .info: RXNativeColor.success
        case .debug: RXNativeColor.inkTertiary
        }
        badgeBox.layer?.backgroundColor = tint.withAlphaComponent(0.14).cgColor
        badgeIcon.image = NSImage(systemSymbolName: entry.subsystem.systemImage, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        badgeIcon.contentTintColor = tint
        dot.layer?.backgroundColor = tint.cgColor
        levelLabel.stringValue = entry.level.localizedTitle
        levelLabel.textColor = tint
        seqLabel.stringValue = "#\(entry.sequence)"
        tsLabel.stringValue = entry.fullTimestampString ?? ""
        tsLabel.isHidden = (entry.fullTimestampString ?? "").isEmpty

        if changed {
            copyMsgBtn.title = String(localized: "Copy")
            copyRawBtn.title = String(localized: "Copy Raw Line")
        }
        messageField.stringValue = entry.headline
        rawField.stringValue = entry.rawLine

        metaStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var pairs: [(String, String)] = [
            (String(localized: "Line"), "#\(entry.sequence)"),
            (String(localized: "Module"), entry.subsystem.localizedTitle),
            (String(localized: "Tag"), entry.sourceTag),
            (String(localized: "Stream"), entry.stream.localizedTitle),
        ]
        if let ctx = entry.contextLabel, !ctx.isEmpty {
            pairs.append((String(localized: "Context"), ctx))
        }
        pairs.append((String(localized: "Size"), entry.formattedByteCount))
        pairs.append((String(localized: "Session"), source.localizedFullTitle))
        for (idx, pair) in pairs.enumerated() {
            if idx > 0 {
                let h = NSView()
                h.wantsLayer = true
                h.layer?.backgroundColor = RXNativeColor.hairline.cgColor
                h.translatesAutoresizingMaskIntoConstraints = false
                h.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                metaStack.addArrangedSubview(h)
                h.widthAnchor.constraint(equalTo: metaStack.widthAnchor).isActive = true
            }
            let k = NSTextField(labelWithString: pair.0)
            k.font = .systemFont(ofSize: 11.5)
            k.textColor = RXNativeColor.inkSecondary
            let v = NSTextField(wrappingLabelWithString: pair.1)
            v.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            v.textColor = RXNativeColor.ink
            v.alignment = .right
            v.isSelectable = true
            let r = NSStackView(views: [k, NSView(), v])
            r.orientation = .horizontal
            r.alignment = .firstBaseline
            r.edgeInsets = NSEdgeInsets(top: 5, left: 0, bottom: 5, right: 0)
            metaStack.addArrangedSubview(r)
            r.widthAnchor.constraint(equalTo: metaStack.widthAnchor).isActive = true
        }

        filterSubBtn.title = String(localized: "Filter by \(entry.subsystem.localizedTitle)")
        filterSubBtn.image = NSImage(systemSymbolName: entry.subsystem.systemImage, accessibilityDescription: nil)
        filterLevelBtn.title = String(localized: "Filter by \(entry.level.localizedTitle)")
        filterLevelBtn.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        revealBtn.isHidden = (source == .osLog)
    }

    @objc private func onCloseTapped() { onClose?() }
    @objc private func onCopyMessage() {
        guard let entry else { return }
        Dialogs.sendPasteboard(str: entry.headline)
        copyMsgBtn.title = String(localized: "Copied")
    }
    @objc private func onCopyRaw() {
        guard let entry else { return }
        Dialogs.sendPasteboard(str: entry.rawLine)
        copyRawBtn.title = String(localized: "Copied")
    }
    @objc private func onFilterSubTapped() { if let entry { onFilterSubsystem?(entry.subsystem) } }
    @objc private func onFilterLevelTapped() { if let entry { onFilterLevel?(entry.level) } }
    @objc private func onRevealTapped() { onRevealFile?() }
}

// MARK: - macOS Level Colors

private extension DiagnosticLogEntry.Level {
    var macNSColor: NSColor {
        switch self {
        case .error: RXNativeColor.danger
        case .warning: RXNativeColor.warning
        case .info: RXNativeColor.success
        case .debug: RXNativeColor.inkTertiary
        }
    }
}
