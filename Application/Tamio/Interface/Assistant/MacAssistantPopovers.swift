//
//  MacAssistantPopovers.swift
//  Tamio
//
//  Wraps `AssistantUI`'s model switcher and context budget popovers while
//  implementing Tamio's server-scope filter (`MacHostScopePopover`) and model
//  presets (`MacModelPresetsPopover`) in pure virtualized AppKit (`NSTableView`).
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule

struct MacProviderModelPopover: View {
    let providerStore: AIProviderStore
    @Bindable var assistant: ServerAssistant
    let appleReady: Bool
    let pccReady: Bool
    let effectiveSelection: AIActiveSelection
    let onManageProviders: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        AssistantMacProviderModelPopover(
            assistant: assistant,
            conversationID: assistant.activeConversationID,
            onOpenProvidersSheet: onManageProviders
        )
        .tamioAssistantTheme()
        .onDisappear(perform: onDismiss)
    }
}

struct MacContextUsagePopover: View {
    @Bindable var assistant: ServerAssistant
    let activeConversationID: UUID
    let session: ConversationSession
    let usage: ServerAssistant.ContextUsageSnapshot
    let onDismiss: () -> Void

    static func formatCompactTokens(_ tokens: Int) -> String {
        AssistantMacContextUsagePopover.formatCompactTokens(tokens)
    }

    var body: some View {
        AssistantMacContextUsagePopover(
            assistant: assistant,
            conversationID: activeConversationID
        )
        .tamioAssistantTheme()
        .onDisappear(perform: onDismiss)
    }
}

// MARK: - Host Scope Popover (Pure AppKit NSTableView)

struct MacHostScopePopover: View {
    let machines: [RDMachine]
    @Binding var scope: AssistantTargetScope

    var body: some View {
        MacHostScopePopoverBridge(machines: machines, scope: scope) { next in
            scope = next
        }
        .frame(width: 310, height: 340)
    }
}

private struct MacHostScopePopoverBridge: NSViewRepresentable {
    let machines: [RDMachine]
    let scope: AssistantTargetScope
    let onScopeChange: (AssistantTargetScope) -> Void

    func makeNSView(context _: Context) -> MacHostScopePopoverNSView {
        MacHostScopePopoverNSView()
    }

    func updateNSView(_ nsView: MacHostScopePopoverNSView, context _: Context) {
        nsView.onScopeChange = onScopeChange
        nsView.configure(machines: machines, scope: scope)
    }
}

@MainActor
private final class MacHostScopePopoverNSView: NSView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onScopeChange: ((AssistantTargetScope) -> Void)?

    private var machines: [RDMachine] = []
    private var filtered: [RDMachine] = []
    private var scope: AssistantTargetScope = .all
    private var query = ""
    private var lastMachineSig = ""
    private var liveCancellable: AnyCancellable?

    private let resetButton = RXNativeButton(title: String(localized: "Reset to All"), style: .tonal, size: .mini)
    private let chipsStack = NSStackView()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private static let colID = NSUserInterfaceItemIdentifier("HostScopeCol")
    private static let cellID = NSUserInterfaceItemIdentifier("HostScopeCell")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        liveCancellable = LiveStatusCenter.shared.objectWillChange
            .throttle(for: .milliseconds(400), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                self?.tableView.reloadData()
            }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        let title = NSTextField(labelWithString: String(localized: "Target Servers"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink

        resetButton.target = self
        resetButton.action = #selector(resetTapped)

        let head = NSStackView(views: [title, NSView(), resetButton])
        head.orientation = .horizontal
        head.alignment = .centerY

        chipsStack.orientation = .horizontal
        chipsStack.alignment = .centerY
        chipsStack.spacing = 6
        let chipsScroll = NSScrollView()
        chipsScroll.drawsBackground = false
        chipsScroll.hasHorizontalScroller = false
        chipsScroll.hasVerticalScroller = false
        chipsScroll.borderType = .noBorder
        let chipsDoc = NSView()
        chipsDoc.translatesAutoresizingMaskIntoConstraints = false
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        chipsDoc.addSubview(chipsStack)
        chipsScroll.documentView = chipsDoc
        chipsScroll.translatesAutoresizingMaskIntoConstraints = false
        chipsScroll.heightAnchor.constraint(equalToConstant: 26).isActive = true
        NSLayoutConstraint.activate([
            chipsStack.leadingAnchor.constraint(equalTo: chipsDoc.leadingAnchor),
            chipsStack.trailingAnchor.constraint(equalTo: chipsDoc.trailingAnchor),
            chipsStack.topAnchor.constraint(equalTo: chipsDoc.topAnchor),
            chipsStack.bottomAnchor.constraint(equalTo: chipsDoc.bottomAnchor),
            chipsDoc.heightAnchor.constraint(equalTo: chipsScroll.contentView.heightAnchor),
        ])

        searchField.placeholderString = String(localized: "Filter servers…")
        searchField.controlSize = .small
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)

        let col = NSTableColumn(identifier: Self.colID)
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 42
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let root = NSStackView(views: [head, chipsScroll, searchField, scrollView])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            head.widthAnchor.constraint(equalTo: root.widthAnchor),
            chipsScroll.widthAnchor.constraint(equalTo: root.widthAnchor),
            searchField.widthAnchor.constraint(equalTo: root.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: root.widthAnchor),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        ])
    }

    func configure(machines: [RDMachine], scope: AssistantTargetScope) {
        self.machines = machines
        self.scope = scope
        resetButton.isHidden = !scope.isFiltered
        let sig = "\(scope)|" + machines.map { "\($0.id):\($0.name):\($0.group)" }.joined(separator: ",")
        guard sig != lastMachineSig else { return }
        lastMachineSig = sig
        rebuildChips()
        applyFilter()
    }

    private var selectedIDs: Set<RDMachine.ID> {
        if case let .hosts(ids) = scope { return ids }
        return []
    }

    private func rebuildChips() {
        for sub in chipsStack.arrangedSubviews { chipsStack.removeArrangedSubview(sub); sub.removeFromSuperview() }
        let groups = Array(Set(machines.map(\.group).filter { !$0.isEmpty })).sorted()
        chipsStack.addArrangedSubview(makeChip(title: String(localized: "All (\(machines.count))"), selected: scope == .all) { [weak self] in
            self?.onScopeChange?(.all)
        })
        for group in groups {
            let count = machines.filter { $0.group == group }.count
            chipsStack.addArrangedSubview(makeChip(title: "\(group) (\(count))", selected: scope == .group(group)) { [weak self] in
                self?.onScopeChange?(.group(group))
            })
        }
    }

    private func makeChip(title: String, selected: Bool, action: @escaping () -> Void) -> NSButton {
        let btn = PopoverCallbackButton(title: title, action: action)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 11
        btn.layer?.borderWidth = selected ? 0.75 : 0
        btn.font = .systemFont(ofSize: 11, weight: .medium)
        btn.contentTintColor = selected ? RXNativeColor.accent : RXNativeColor.inkSecondary
        btn.effectiveAppearance.performAsCurrentDrawingAppearance {
            btn.layer?.backgroundColor = (selected ? RXNativeColor.accent.withAlphaComponent(0.14) : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
            btn.layer?.borderColor = RXNativeColor.accent.withAlphaComponent(0.32).cgColor
        }
        let s = btn.intrinsicContentSize
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: ceil(s.width) + 16),
            btn.heightAnchor.constraint(equalToConstant: 22),
        ])
        return btn
    }

    private func applyFilter() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? machines : machines.filter {
            $0.name.lowercased().contains(q)
                || $0.remoteAddress.lowercased().contains(q)
                || $0.group.lowercased().contains(q)
        }
        tableView.reloadData()
    }

    @objc private func resetTapped() { onScopeChange?(.all) }

    @objc private func searchChanged() {
        query = searchField.stringValue
        applyFilter()
    }

    func controlTextDidChange(_ obj: Notification) {
        if let f = obj.object as? NSSearchField {
            query = f.stringValue
            applyFilter()
        }
    }

    @objc private func rowClicked() {
        let idx = tableView.clickedRow
        guard filtered.indices.contains(idx) else { return }
        let machine = filtered[idx]
        var next = selectedIDs
        if next.contains(machine.id) { next.remove(machine.id) } else { next.insert(machine.id) }
        onScopeChange?(next.isEmpty ? .all : .hosts(next))
    }

    func numberOfRows(in _: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        let machine = filtered[row]
        let checked = selectedIDs.contains(machine.id)
        let online = LiveStatusCenter.shared.session(for: machine.id)?.phase == .connected
        let cell = (tableView.makeView(withIdentifier: Self.cellID, owner: self) as? HostScopeRowCell) ?? HostScopeRowCell()
        cell.identifier = Self.cellID
        cell.configure(machine: machine, checked: checked, online: online)
        return cell
    }
}

@MainActor
private final class HostScopeRowCell: NSTableCellView {
    private let checkIcon = NSImageView()
    private let flagLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let addrLabel = NSTextField(labelWithString: "")
    private let dot = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        checkIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([checkIcon.widthAnchor.constraint(equalToConstant: 14), checkIcon.heightAnchor.constraint(equalToConstant: 14)])
        flagLabel.font = .systemFont(ofSize: 12)
        nameLabel.textColor = RXNativeColor.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        addrLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        addrLabel.textColor = RXNativeColor.inkSecondary
        addrLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [nameLabel, addrLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 6), dot.heightAnchor.constraint(equalToConstant: 6)])

        let row = NSStackView(views: [checkIcon, flagLabel, textStack, NSView(), dot])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(machine: RDMachine, checked: Bool, online: Bool) {
        let symName = checked ? "checkmark.square.fill" : "square"
        let img = NSImage(systemSymbolName: symName, accessibilityDescription: nil)
        img?.isTemplate = true
        checkIcon.image = img
        checkIcon.contentTintColor = checked ? RXNativeColor.accent : RXNativeColor.inkTertiary

        if let flag = machine.countryFlag, !flag.isEmpty {
            flagLabel.stringValue = flag
            flagLabel.isHidden = false
        } else {
            flagLabel.isHidden = true
        }
        nameLabel.stringValue = machine.name
        nameLabel.font = .systemFont(ofSize: 12.5, weight: checked ? .semibold : .regular)
        addrLabel.stringValue = machine.remoteAddress
        toolTip = "\(machine.name) (\(machine.remoteAddress))"
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = checked ? RXNativeColor.accent.withAlphaComponent(0.12).cgColor : nil
            dot.layer?.backgroundColor = (online ? RXNativeColor.success : RXNativeColor.inkTertiary.withAlphaComponent(0.4)).cgColor
        }
    }
}

// MARK: - Model Presets Popover (Pure AppKit NSTableView)

struct MacModelPresetsPopover: View {
    let models: [String]
    let recommended: Set<String>
    @Binding var selectedModel: String
    let onSelect: () -> Void

    var body: some View {
        MacModelPresetsPopoverBridge(models: models, recommended: recommended, selectedModel: selectedModel) { next in
            selectedModel = next
            onSelect()
        }
        .frame(width: 320, height: 340)
    }
}

private struct MacModelPresetsPopoverBridge: NSViewRepresentable {
    let models: [String]
    let recommended: Set<String>
    let selectedModel: String
    let onSelect: (String) -> Void

    func makeNSView(context _: Context) -> MacModelPresetsPopoverNSView {
        MacModelPresetsPopoverNSView()
    }

    func updateNSView(_ nsView: MacModelPresetsPopoverNSView, context _: Context) {
        nsView.onSelect = onSelect
        nsView.configure(models: models, recommended: recommended, selectedModel: selectedModel)
    }
}

@MainActor
private final class MacModelPresetsPopoverNSView: NSView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((String) -> Void)?
    private var models: [String] = []
    private var filtered: [String] = []
    private var recommended: Set<String> = []
    private var selectedModel = ""
    private var query = ""
    private var lastSig = ""

    private let countLabel = NSTextField(labelWithString: "0")
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private static let colID = NSUserInterfaceItemIdentifier("ModelCol")
    private static let cellID = NSUserInterfaceItemIdentifier("ModelCell")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = NSTextField(labelWithString: String(localized: "Select Model"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink

        countLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.textColor = RXNativeColor.inkTertiary

        let head = NSStackView(views: [title, NSView(), countLabel])
        head.orientation = .horizontal
        head.alignment = .centerY

        searchField.placeholderString = String(localized: "Filter models…")
        searchField.controlSize = .small
        searchField.delegate = self

        let col = NSTableColumn(identifier: Self.colID)
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let root = NSStackView(views: [head, searchField, scrollView])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            head.widthAnchor.constraint(equalTo: root.widthAnchor),
            searchField.widthAnchor.constraint(equalTo: root.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: root.widthAnchor),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(models: [String], recommended: Set<String>, selectedModel: String) {
        let sig = "\(selectedModel)|\(models.count)|\(recommended.count)"
        guard sig != lastSig else { return }
        lastSig = sig
        self.models = models
        self.recommended = recommended
        self.selectedModel = selectedModel
        applyFilter()
    }

    private func applyFilter() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? models : models.filter { $0.lowercased().contains(q) }
        countLabel.stringValue = "\(filtered.count)"
        tableView.reloadData()
    }

    func controlTextDidChange(_ obj: Notification) {
        if let f = obj.object as? NSSearchField {
            query = f.stringValue
            applyFilter()
        }
    }

    @objc private func rowClicked() {
        let idx = tableView.clickedRow
        guard filtered.indices.contains(idx) else { return }
        onSelect?(filtered[idx])
    }

    func numberOfRows(in _: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        let model = filtered[row]
        let isCurrent = model == selectedModel
        let cell = (tableView.makeView(withIdentifier: Self.cellID, owner: self) as? ModelPresetRowCell) ?? ModelPresetRowCell()
        cell.identifier = Self.cellID
        cell.configure(model: model, isCurrent: isCurrent, isRecommended: recommended.contains(model))
        return cell
    }
}

@MainActor
private final class ModelPresetRowCell: NSTableCellView {
    private let icon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: String(localized: "Recommended"))
    private let badgeBox = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 14), icon.heightAnchor.constraint(equalToConstant: 14)])
        nameLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail

        badge.font = .systemFont(ofSize: 10, weight: .medium)
        badge.textColor = RXNativeColor.accent
        badgeBox.wantsLayer = true
        badgeBox.layer?.cornerRadius = 7
        badge.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: badgeBox.leadingAnchor, constant: 5),
            badge.trailingAnchor.constraint(equalTo: badgeBox.trailingAnchor, constant: -5),
            badge.topAnchor.constraint(equalTo: badgeBox.topAnchor, constant: 1.5),
            badge.bottomAnchor.constraint(equalTo: badgeBox.bottomAnchor, constant: -1.5),
        ])

        let row = NSStackView(views: [icon, nameLabel, NSView(), badgeBox])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(model: String, isCurrent: Bool, isRecommended: Bool) {
        let img = NSImage(systemSymbolName: isCurrent ? "checkmark" : "cpu", accessibilityDescription: nil)
        img?.isTemplate = true
        icon.image = img
        icon.contentTintColor = isCurrent ? RXNativeColor.accent : RXNativeColor.inkSecondary
        nameLabel.stringValue = model
        nameLabel.textColor = isCurrent ? RXNativeColor.accent : RXNativeColor.ink
        badgeBox.isHidden = !isRecommended
        toolTip = model
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isCurrent ? RXNativeColor.accent.withAlphaComponent(0.12).cgColor : nil
            badgeBox.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12).cgColor
        }
    }
}

@MainActor
private final class PopoverCallbackButton: NSButton {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        self.title = title
        target = self
        self.action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}
