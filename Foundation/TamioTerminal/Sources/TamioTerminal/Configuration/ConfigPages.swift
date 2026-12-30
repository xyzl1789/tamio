import Combine
import SwiftUI
import TamioDesign

#if os(macOS)
    import AppKit
#elseif os(iOS) || targetEnvironment(macCatalyst)
    import UIKit
#endif

/// Which category Settings shows, and the ones it showed before. The app can
/// hold one to open Settings at a category. Used on the main thread only.
public final class ConfigNavigation: ObservableObject, @unchecked Sendable {
    @Published public private(set) var selection: String
    private var history: [String]
    private var index = 0
    /// What the window toolbar shows of this.
    let chrome = Chrome()
    private var pendingChrome = Chrome.State()

    /// The toolbar's share of the selection. It changes far less often than
    /// the selection does, and a toolbar item that is told of a change is
    /// handed to AppKit again whether or not it looks different.
    final class Chrome: ObservableObject {
        struct State: Equatable {
            var canGoBack = false
            var canGoForward = false
            var terminal = false
            var previews = false
        }

        @Published fileprivate(set) var state = State()
    }

    public init(_ selection: String = "general") {
        self.selection = selection
        history = [selection]
        updateChrome(now: true)
    }

    public func go(_ id: String) {
        guard id != selection else { return }
        history = Array(history.prefix(index + 1)) + [id]
        index = history.count - 1
        selection = id
        updateChrome()
    }

    func step(_ delta: Int) {
        let next = index + delta
        guard history.indices.contains(next) else { return }
        index = next
        selection = history[next]
        updateChrome()
    }

    /// The toolbar follows a moment after the page: handing its items to
    /// AppKit again costs more than showing the page, and need not delay it.
    private func updateChrome(now: Bool = false) {
        let category = ConfigLayout.categories.first { $0.id == selection }
        let state = Chrome.State(
            canGoBack: index > 0,
            canGoForward: index + 1 < history.count,
            terminal: category?.section == .terminal,
            previews: category?.previews == true
        )
        pendingChrome = state
        if now {
            chrome.state = state
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, pendingChrome == state, chrome.state != state else { return }
                chrome.state = state
            }
        }
    }
}

/// What the pages of Settings share with the view that holds them.
@MainActor
final class ConfigPageState: ObservableObject {
    struct Jump: Equatable {
        let category: String
        let key: String
        /// Asking for the same setting again is a new request.
        let id = UUID()
    }

    /// The live preview goes above the settings when there is no room beside them.
    @Published var previewAbove = false
    /// A setting to scroll to, in the category it belongs to.
    @Published var jump: Jump?
}

/// A group: its caption, then its rows on one card.
struct ConfigGroupCard: View {
    let group: ConfigLayout.Group
    var keys: [String]?
    let hostSections: [String: ConfigHostSettingsSection]
    let model: ConfigEditorModel
    var query = ""

    var body: some View {
        let hosts = group.items.compactMap { item -> ConfigHostSettingsSection? in
            if case let .host(id) = item { return hostSections[id] }
            return nil
        }
        let settings = (keys ?? group.items.compactMap { item -> String? in
            if case let .setting(key) = item { return key }
            return nil
        }).compactMap { ConfigCatalog.shared.setting(key: $0) }
        if !hosts.isEmpty || !settings.isEmpty {
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                    Text(group.title.uppercased())
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 14)
                    VStack(spacing: 0) {
                        ForEach(hosts) { $0.content }
                        if !settings.isEmpty {
                            RXDividedStack {
                                ForEach(settings) { setting in
                                    ConfigSettingRow(model: model, setting: setting, query: query).id(setting.key)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(
                        Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                #else
                    CapsLabel(group.title)
                        .padding(.leading, RX.Space.s4)
                    VStack(spacing: 0) {
                        ForEach(hosts) { $0.content }
                        if !settings.isEmpty {
                            RXDividedStack {
                                ForEach(settings) { setting in
                                    ConfigSettingRow(model: model, setting: setting, query: query).id(setting.key)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, RX.Space.s4)
                    .background(Color.clear.rxCard(padding: 0))
                #endif
            }
        }
    }
}

/// One category: its title, then its groups as cards, scrolling.
struct ConfigCategoryContent: View {
    let category: ConfigLayout.Category
    let hostSections: [String: ConfigHostSettingsSection]
    let model: ConfigEditorModel
    @ObservedObject var state: ConfigPageState

    var body: some View {
        if category.id == "diagnostics", let host = hostSections["diagnostics.logs"] {
            host.content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: RX.Space.s6) {
                        HStack(alignment: .center, spacing: RX.Space.s2) {
                            PageTitle(category.title)
                            Spacer(minLength: RX.Space.s2)
                            if category.section == .terminal {
                                ConfigPageActions(model: model)
                            }
                        }
                        if state.previewAbove, category.previews {
                            ConfigPreview(model: model)
                                .rxCard(padding: 0)
                                .transition(.opacity)
                        }
                        if category.id == "keyboard" {
                            ConfigKeybindingList(model: model)
                        } else {
                            ForEach(category.groups) { group in
                                ConfigGroupCard(group: group, hostSections: hostSections, model: model)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RX.Space.s6)
                    .padding(.top, RX.Space.s3)
                    .padding(.bottom, RX.Space.s6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: state.jump) {
                    guard let jump = state.jump, jump.category == category.id else { return }
                    await Task.yield()
                    proxy.scrollTo(jump.key, anchor: .top)
                }
            }
        }
    }
}

/// Undo, redo, and Reset in a menu, beside a terminal category's title: they
/// act on the terminal's settings, so they are on its pages, not in the
/// window toolbar. Plain symbols, rendered natively in AppKit / UIKit.
struct ConfigPageActions: View {
    let model: ConfigEditorModel
    @ObservedObject private var history: ConfigEditorModel.History

    init(model: ConfigEditorModel) {
        self.model = model
        history = model.history
    }

    var body: some View {
        #if os(macOS)
            ConfigPageActionsMacBridge(model: model, canUndo: history.canUndo, canRedo: history.canRedo)
        #else
            ConfigPageActionsIOSBridge(model: model, canUndo: history.canUndo, canRedo: history.canRedo)
        #endif
    }
}

#if os(macOS)
    private struct ConfigPageActionsMacBridge: NSViewRepresentable {
        let model: ConfigEditorModel
        let canUndo: Bool
        let canRedo: Bool

        func makeNSView(context _: Context) -> ConfigPageActionsNSView {
            ConfigPageActionsNSView(model: model)
        }

        func updateNSView(_ nsView: ConfigPageActionsNSView, context _: Context) {
            nsView.configure(canUndo: canUndo, canRedo: canRedo)
        }

        func sizeThatFits(_: ProposedViewSize, nsView: ConfigPageActionsNSView, context _: Context) -> CGSize? {
            let s = nsView.fittingSize
            return CGSize(width: max(84, s.width), height: max(24, s.height))
        }
    }

    @MainActor
    final class ConfigPageActionsNSView: NSView {
        private let model: ConfigEditorModel
        private let undoButton = NSButton()
        private let redoButton = NSButton()
        private let moreButton = NSButton()

        init(model: ConfigEditorModel) {
            self.model = model
            super.init(frame: .zero)
            configureButton(undoButton, symbol: "arrow.uturn.backward", tooltip: ConfigLayout.tr("help.undo_change", default: "Undo the last terminal setting change"), action: #selector(undoTapped))
            configureButton(redoButton, symbol: "arrow.uturn.forward", tooltip: ConfigLayout.tr("help.redo_change", default: "Redo"), action: #selector(redoTapped))
            configureButton(moreButton, symbol: "ellipsis", tooltip: ConfigLayout.tr("action.more", default: "More"), action: #selector(moreTapped))

            let stack = NSStackView(views: [undoButton, redoButton, moreButton])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = RX.Space.s3
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        private func configureButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector) {
            let img = RXIcon.appKitImage(symbol) ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            img?.isTemplate = true
            btn.image = img
            btn.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            btn.isBordered = false
            btn.bezelStyle = .inline
            btn.contentTintColor = RXNativeColor.inkSecondary
            btn.toolTip = tooltip
            btn.setAccessibilityLabel(tooltip)
            btn.target = self
            btn.action = action
        }

        func configure(canUndo: Bool, canRedo: Bool) {
            undoButton.isEnabled = canUndo
            redoButton.isEnabled = canRedo
            undoButton.alphaValue = canUndo ? 1 : 0.35
            redoButton.alphaValue = canRedo ? 1 : 0.35
        }

        @objc private func undoTapped() { model.undo() }
        @objc private func redoTapped() { model.redo() }

        @objc private func moreTapped() {
            let menu = NSMenu()
            let reset = NSMenuItem(
                title: ConfigLayout.tr("action.reset_terminal_settings", default: "Reset Terminal Settings…"),
                action: #selector(confirmReset),
                keyEquivalent: ""
            )
            reset.target = self
            menu.addItem(reset)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height), in: moreButton)
        }

        @objc private func confirmReset() {
            guard let hostWindow = window else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = ConfigLayout.tr("dialog.reset_terminal.title", default: "Reset every terminal setting to its default?")
            alert.informativeText = ConfigLayout.tr("dialog.reset_terminal.message", default: "Tamio's General and Connection preferences are kept.")
            alert.addButton(withTitle: ConfigLayout.tr("action.reset", default: "Reset"))
            alert.addButton(withTitle: ConfigLayout.tr("action.cancel", default: "Cancel"))
            alert.buttons.first?.hasDestructiveAction = true
            alert.beginSheetModal(for: hostWindow) { [weak self] response in
                if response == .alertFirstButtonReturn {
                    self?.model.edit { $0 = ConfigDocument() }
                }
            }
        }
    }
#else
    private struct ConfigPageActionsIOSBridge: UIViewRepresentable {
        let model: ConfigEditorModel
        let canUndo: Bool
        let canRedo: Bool

        func makeUIView(context _: Context) -> ConfigPageActionsUIView {
            ConfigPageActionsUIView(model: model)
        }

        func updateUIView(_ uiView: ConfigPageActionsUIView, context _: Context) {
            uiView.configure(canUndo: canUndo, canRedo: canRedo)
        }

        func sizeThatFits(_: ProposedViewSize, uiView: ConfigPageActionsUIView, context _: Context) -> CGSize? {
            let s = uiView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            return CGSize(width: max(88, s.width), height: max(28, s.height))
        }
    }

    @MainActor
    private final class ConfigPageActionsUIView: UIView {
        private let model: ConfigEditorModel
        private let undoButton = UIButton(type: .system)
        private let redoButton = UIButton(type: .system)
        private let moreButton = UIButton(type: .system)

        init(model: ConfigEditorModel) {
            self.model = model
            super.init(frame: .zero)
            let symCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            undoButton.setImage(UIImage(systemName: "arrow.uturn.backward", withConfiguration: symCfg), for: .normal)
            undoButton.tintColor = RXNativeColor.inkSecondary
            undoButton.addAction(UIAction { [weak self] _ in self?.model.undo() }, for: .touchUpInside)

            redoButton.setImage(UIImage(systemName: "arrow.uturn.forward", withConfiguration: symCfg), for: .normal)
            redoButton.tintColor = RXNativeColor.inkSecondary
            redoButton.addAction(UIAction { [weak self] _ in self?.model.redo() }, for: .touchUpInside)

            moreButton.setImage(UIImage(systemName: "ellipsis", withConfiguration: symCfg), for: .normal)
            moreButton.tintColor = RXNativeColor.inkSecondary
            moreButton.showsMenuAsPrimaryAction = true
            moreButton.menu = UIMenu(children: [
                UIAction(title: ConfigLayout.tr("action.reset_terminal_settings", default: "Reset Terminal Settings…"), attributes: .destructive) { [weak self] _ in
                    self?.confirmReset()
                },
            ])

            let stack = UIStackView(arrangedSubviews: [undoButton, redoButton, moreButton])
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = RX.Space.s3
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor),
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func configure(canUndo: Bool, canRedo: Bool) {
            undoButton.isEnabled = canUndo
            redoButton.isEnabled = canRedo
        }

        private func confirmReset() {
            var r: UIResponder? = next
            while let cur = r {
                if let vc = cur as? UIViewController {
                    let alert = UIAlertController(
                        title: ConfigLayout.tr("dialog.reset_terminal.title", default: "Reset every terminal setting to its default?"),
                        message: ConfigLayout.tr("dialog.reset_terminal.message", default: "Tamio's General and Connection preferences are kept."),
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: ConfigLayout.tr("action.cancel", default: "Cancel"), style: .cancel))
                    alert.addAction(UIAlertAction(title: ConfigLayout.tr("action.reset", default: "Reset"), style: .destructive) { [weak self] _ in
                        self?.model.edit { $0 = ConfigDocument() }
                    })
                    vc.present(alert, animated: true)
                    return
                }
                r = cur.next
            }
        }
    }
#endif

#if os(macOS) || targetEnvironment(macCatalyst)
    /// The categories, in their sections; pure AppKit source list on macOS.
    struct ConfigCategoryColumn: View {
        let categories: [ConfigLayout.Category]
        @ObservedObject var navigation: ConfigNavigation
        @ObservedObject var model: ConfigEditorModel
        @Binding var search: String

        var body: some View {
            #if os(macOS)
                let counts = model.document.overrides.keys.reduce(into: [String: Int]()) { counts, key in
                    if let id = ConfigLayout.categoryOfKey[key]?.id { counts[id, default: 0] += 1 }
                }
                ConfigCategoryColumnMacBridge(
                    categories: categories,
                    selection: navigation.selection,
                    searchActive: !search.isEmpty,
                    counts: counts,
                    onSelect: { id in
                        search = ""
                        navigation.go(id)
                    }
                )
            #else
                let counts = model.document.overrides.keys.reduce(into: [String: Int]()) { counts, key in
                    if let id = ConfigLayout.categoryOfKey[key]?.id { counts[id, default: 0] += 1 }
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach([ConfigLayout.Category.Section.app, .terminal, .info], id: \.self) { section in
                            let members = categories.filter { $0.section == section }
                            if !members.isEmpty {
                                if section.rawValue.isEmpty {
                                    Spacer().frame(height: RX.Space.s4)
                                } else {
                                    Text(section.localizedTitle)
                                        .font(.rxSectionLabel)
                                        .foregroundStyle(.rxInkSecondary)
                                        .padding(.horizontal, RX.Space.s3)
                                        .padding(.top, RX.Space.s4)
                                        .padding(.bottom, RX.Space.s1)
                                }
                                ForEach(members) { category in
                                    ConfigCategoryRow(
                                        category: category,
                                        selected: navigation.selection == category.id && search.isEmpty,
                                        count: counts[category.id] ?? 0
                                    ) {
                                        search = ""
                                        navigation.go(category.id)
                                    }
                                    .equatable()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, RX.Space.s2)
                    .padding(.top, RX.Space.s3)
                    .padding(.bottom, RX.Space.s4)
                }
            #endif
        }
    }

    #if os(macOS)
        private struct ConfigCategoryColumnMacBridge: NSViewRepresentable {
            let categories: [ConfigLayout.Category]
            let selection: String
            let searchActive: Bool
            let counts: [String: Int]
            let onSelect: (String) -> Void

            func makeNSView(context _: Context) -> ConfigCategoryColumnNSView {
                ConfigCategoryColumnNSView()
            }

            func updateNSView(_ nsView: ConfigCategoryColumnNSView, context _: Context) {
                nsView.onSelect = onSelect
                nsView.configure(categories: categories, selection: selection, searchActive: searchActive, counts: counts)
            }
        }

        @MainActor
        private final class ConfigCategoryColumnNSView: NSScrollView {
            var onSelect: ((String) -> Void)?
            private let doc = FlippedCategoryDocView()
            private let stack = NSStackView()
            private var lastSig = ""

            override init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                drawsBackground = false
                hasVerticalScroller = false
                borderType = .noBorder
                doc.translatesAutoresizingMaskIntoConstraints = false
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 2
                stack.translatesAutoresizingMaskIntoConstraints = false
                doc.addSubview(stack)
                documentView = doc
                NSLayoutConstraint.activate([
                    doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    doc.topAnchor.constraint(equalTo: contentView.topAnchor),
                    doc.widthAnchor.constraint(equalTo: contentView.widthAnchor),
                    stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: RX.Space.s2),
                    stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -RX.Space.s2),
                    stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: RX.Space.s3),
                    stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -RX.Space.s4),
                ])
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }

            func configure(categories: [ConfigLayout.Category], selection: String, searchActive: Bool, counts: [String: Int]) {
                let sig = "\(selection)|\(searchActive)|" + categories.map { "\($0.id):\(counts[$0.id] ?? 0)" }.joined(separator: ",")
                guard sig != lastSig else { return }
                lastSig = sig

                for sub in stack.arrangedSubviews { stack.removeArrangedSubview(sub); sub.removeFromSuperview() }
                for section in [ConfigLayout.Category.Section.app, .terminal, .info] {
                    let members = categories.filter { $0.section == section }
                    guard !members.isEmpty else { continue }
                    if section.rawValue.isEmpty {
                        let gap = NSView(); gap.translatesAutoresizingMaskIntoConstraints = false
                        gap.heightAnchor.constraint(equalToConstant: RX.Space.s4).isActive = true
                        stack.addArrangedSubview(gap)
                    } else {
                        let hdr = NSTextField(labelWithString: section.localizedTitle)
                        hdr.font = .systemFont(ofSize: 11, weight: .semibold)
                        hdr.textColor = RXNativeColor.inkSecondary
                        let wrap = NSView(); wrap.translatesAutoresizingMaskIntoConstraints = false
                        hdr.translatesAutoresizingMaskIntoConstraints = false
                        wrap.addSubview(hdr)
                        NSLayoutConstraint.activate([
                            hdr.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: RX.Space.s3),
                            hdr.topAnchor.constraint(equalTo: wrap.topAnchor, constant: RX.Space.s4),
                            hdr.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -RX.Space.s1),
                        ])
                        stack.addArrangedSubview(wrap)
                        wrap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    }
                    for category in members {
                        let selected = selection == category.id && !searchActive
                        let count = counts[category.id] ?? 0
                        let row = CategoryRowNSView(category: category, selected: selected, count: count) { [weak self] in
                            self?.onSelect?(category.id)
                        }
                        stack.addArrangedSubview(row)
                        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    }
                }
            }
        }

        private final class FlippedCategoryDocView: NSView {
            override var isFlipped: Bool { true }
        }

        @MainActor
        private final class CategoryRowNSView: NSView {
            private let selected: Bool
            private let onSelect: () -> Void

            init(category: ConfigLayout.Category, selected: Bool, count: Int, onSelect: @escaping () -> Void) {
                self.selected = selected
                self.onSelect = onSelect
                super.init(frame: .zero)
                wantsLayer = true
                layer?.cornerRadius = 15
                layer?.cornerCurve = .continuous
                translatesAutoresizingMaskIntoConstraints = false
                heightAnchor.constraint(equalToConstant: 30).isActive = true

                let iv = NSImageView()
                let img = RXIcon.appKitImage(category.icon) ?? NSImage(systemSymbolName: category.icon, accessibilityDescription: nil)
                img?.isTemplate = true
                iv.image = img
                iv.symbolConfiguration = .init(pointSize: 13, weight: .regular)
                iv.contentTintColor = selected ? RXNativeColor.accent : RXNativeColor.inkSecondary
                iv.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([iv.widthAnchor.constraint(equalToConstant: 18), iv.heightAnchor.constraint(equalToConstant: 18)])

                let title = NSTextField(labelWithString: category.title)
                title.font = .systemFont(ofSize: 13, weight: selected ? .medium : .regular)
                title.textColor = RXNativeColor.ink
                title.lineBreakMode = .byTruncatingTail

                let row = NSStackView(views: [iv, title, NSView()])
                row.orientation = .horizontal; row.alignment = .centerY; row.spacing = RX.Space.s2
                row.translatesAutoresizingMaskIntoConstraints = false
                if count > 0 {
                    let badge = NSTextField(labelWithString: "\(count)")
                    badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                    badge.textColor = RXNativeColor.accent
                    badge.toolTip = String(format: ConfigLayout.tr("help.changed_from_default", default: "%d changed from the default"), count)
                    badge.setContentHuggingPriority(.required, for: .horizontal)
                    row.addArrangedSubview(badge)
                }
                addSubview(row)
                NSLayoutConstraint.activate([
                    row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
                    row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s3),
                    row.centerYAnchor.constraint(equalTo: centerYAnchor),
                ])
                updateBg()
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }

            override func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                updateBg()
            }

            private func updateBg() {
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    layer?.backgroundColor = selected ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil
                }
            }

            override func mouseDown(with _: NSEvent) { onSelect() }
        }
    #endif

    /// A category in the column. Equal rows are left alone, so another
    /// selection draws two of them.
    struct ConfigCategoryRow: View, Equatable {
        let category: ConfigLayout.Category
        let selected: Bool
        /// Settings of the category changed from their defaults.
        let count: Int
        let select: () -> Void

        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.category.id == b.category.id && a.selected == b.selected && a.count == b.count
        }

        var body: some View {
            Button(action: select) {
                HStack(spacing: RX.Space.s2) {
                    Image(rx: category.icon)
                        .font(.system(size: 13))
                        .foregroundStyle(selected ? Color.rxAccent : Color.rxInkSecondary)
                        .frame(width: 18)
                    Text(category.title)
                        .font(.system(size: 13, weight: selected ? .medium : .regular))
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.rxAccent)
                            .help(String(format: ConfigLayout.tr("help.changed_from_default", default: "%d changed from the default"), count))
                    }
                }
                .padding(.horizontal, RX.Space.s3)
                .frame(height: 30)
                .background(
                    // Only the mark fades; text that changes weight over
                    // several frames is drawn again on each of them.
                    Capsule()
                        .fill(selected ? Color.primary.opacity(0.09) : .clear)
                        .animation(.easeOut(duration: 0.18), value: selected)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// The live preview beside the settings, for the categories it illustrates.
    struct ConfigPreviewBeside: View {
        let categories: [ConfigLayout.Category]
        @ObservedObject var navigation: ConfigNavigation
        let model: ConfigEditorModel
        let visible: Bool

        var body: some View {
            if visible, categories.first(where: { $0.id == navigation.selection })?.previews == true {
                #if os(macOS)
                    ConfigPreviewBesideMacBridge(model: model)
                        .frame(minWidth: 300, idealWidth: 340, maxWidth: 400)
                        .padding(.trailing, RX.Space.s6)
                        .padding(.top, RX.Space.s3)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                #else
                    ScrollView {
                        ConfigPreview(model: model)
                            .rxCard(padding: 0)
                            .padding(.bottom, RX.Space.s6)
                    }
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 400)
                    .padding(.trailing, RX.Space.s6)
                    .padding(.top, RX.Space.s3)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                #endif
            }
        }
    }

    #if os(macOS)
        private struct ConfigPreviewBesideMacBridge: NSViewRepresentable {
            let model: ConfigEditorModel

            func makeNSView(context _: Context) -> ConfigPreviewBesideNSView {
                ConfigPreviewBesideNSView(model: model)
            }

            func updateNSView(_: ConfigPreviewBesideNSView, context _: Context) {}
        }

        @MainActor
        private final class ConfigPreviewBesideNSView: NSScrollView {
            private let preview = ConfigPreviewNSView()
            private var docCancellable: AnyCancellable?

            init(model: ConfigEditorModel) {
                super.init(frame: .zero)
                drawsBackground = false
                hasVerticalScroller = true
                autohidesScrollers = true
                borderType = .noBorder

                let doc = FlippedCategoryDocView()
                doc.translatesAutoresizingMaskIntoConstraints = false
                let card = RXNativeCardView()
                card.cornerRadius = RX.Radius.card
                card.translatesAutoresizingMaskIntoConstraints = false
                preview.translatesAutoresizingMaskIntoConstraints = false
                preview.configure(document: model.document)

                card.addSubview(preview)
                doc.addSubview(card)
                documentView = doc

                NSLayoutConstraint.activate([
                    doc.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                    doc.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                    doc.topAnchor.constraint(equalTo: contentView.topAnchor),
                    doc.widthAnchor.constraint(equalTo: contentView.widthAnchor),

                    card.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
                    card.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
                    card.topAnchor.constraint(equalTo: doc.topAnchor),
                    card.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -RX.Space.s6),

                    preview.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                    preview.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                    preview.topAnchor.constraint(equalTo: card.topAnchor),
                    preview.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                ])

                docCancellable = model.$document
                    .receive(on: RunLoop.main)
                    .sink { [weak self] document in
                        self?.preview.configure(document: document)
                    }
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }
        }
    #endif

#endif

/// Settings save automatically; only a failed save needs a word (and a quick retry).
struct ConfigErrorBar: View {
    @ObservedObject var model: ConfigEditorModel

    var body: some View {
        if !model.message.isEmpty {
            #if os(macOS)
                ConfigErrorBarMacBridge(
                    message: model.message,
                    showRetry: model.isDirty,
                    onRetry: { _ = model.saveNow() },
                    onDismiss: { model.message = "" }
                )
            #else
                ConfigErrorBarIOSBridge(
                    message: model.message,
                    showRetry: model.isDirty,
                    onRetry: { _ = model.saveNow() },
                    onDismiss: { model.message = "" }
                )
            #endif
        }
    }
}

#if os(macOS)
    private struct ConfigErrorBarMacBridge: NSViewRepresentable {
        let message: String
        let showRetry: Bool
        let onRetry: () -> Void
        let onDismiss: () -> Void

        func makeNSView(context _: Context) -> ConfigErrorBarNSView {
            ConfigErrorBarNSView()
        }

        func updateNSView(_ nsView: ConfigErrorBarNSView, context _: Context) {
            nsView.onRetry = onRetry
            nsView.onDismiss = onDismiss
            nsView.configure(message: message, showRetry: showRetry)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: ConfigErrorBarNSView, context _: Context) -> CGSize? {
            let width = proposal.width ?? 600
            guard width > 0, width.isFinite else { return nil }
            let h: CGFloat
            if nsView.window != nil || abs(nsView.bounds.width - width) < 1.0 {
                h = nsView.fittingSize.height
            } else {
                let c = nsView.widthAnchor.constraint(equalToConstant: width)
                c.priority = .init(999)
                c.isActive = true
                h = nsView.fittingSize.height
                c.isActive = false
            }
            return CGSize(width: width, height: max(h, 40))
        }
    }

    @MainActor
    private final class ConfigErrorBarNSView: NSView {
        var onRetry: (() -> Void)?
        var onDismiss: (() -> Void)?

        private let card = RXNativeCardView()
        private let iconView = NSImageView()
        private let messageLabel = NSTextField(wrappingLabelWithString: "")
        private let retryButton = RXNativeButton(title: ConfigLayout.tr("action.retry", default: "Retry"), style: .tonal, size: .small)
        private let dismissButton = NSButton()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            card.cornerRadius = 18
            card.translatesAutoresizingMaskIntoConstraints = false
            addSubview(card)

            let warnImg = RXIcon.appKitImage("exclamationmark.triangle") ?? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            warnImg?.isTemplate = true
            iconView.image = warnImg
            iconView.contentTintColor = RXNativeColor.warning
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16),
            ])

            messageLabel.font = RXNativeFont.body
            messageLabel.textColor = RXNativeColor.ink
            messageLabel.isSelectable = true
            messageLabel.lineBreakMode = .byWordWrapping
            messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

            retryButton.target = self
            retryButton.action = #selector(retryTapped)
            retryButton.setContentHuggingPriority(.required, for: .horizontal)

            let closeImg = RXIcon.appKitImage("xmark") ?? NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            closeImg?.isTemplate = true
            dismissButton.image = closeImg
            dismissButton.isBordered = false
            dismissButton.bezelStyle = .inline
            dismissButton.contentTintColor = RXNativeColor.inkSecondary
            dismissButton.setAccessibilityLabel(ConfigLayout.tr("action.dismiss", default: "Dismiss"))
            dismissButton.target = self
            dismissButton.action = #selector(dismissTapped)
            dismissButton.setContentHuggingPriority(.required, for: .horizontal)

            let stack = NSStackView(views: [iconView, messageLabel, retryButton, dismissButton])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = RX.Space.s2
            stack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(stack)

            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s6),
                card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s6),
                card.topAnchor.constraint(equalTo: topAnchor),
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s4),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s4),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s4),
                stack.topAnchor.constraint(equalTo: card.topAnchor, constant: RX.Space.s3),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -RX.Space.s3),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func configure(message: String, showRetry: Bool) {
            if messageLabel.stringValue != message {
                messageLabel.stringValue = message
            }
            retryButton.isHidden = !showRetry
            invalidateIntrinsicContentSize()
        }

        @objc private func retryTapped() { onRetry?() }
        @objc private func dismissTapped() { onDismiss?() }
    }
#else
    private struct ConfigErrorBarIOSBridge: UIViewRepresentable {
        let message: String
        let showRetry: Bool
        let onRetry: () -> Void
        let onDismiss: () -> Void

        func makeUIView(context _: Context) -> ConfigErrorBarUIView {
            ConfigErrorBarUIView()
        }

        func updateUIView(_ uiView: ConfigErrorBarUIView, context _: Context) {
            uiView.onRetry = onRetry
            uiView.onDismiss = onDismiss
            uiView.configure(message: message, showRetry: showRetry)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: ConfigErrorBarUIView, context _: Context) -> CGSize? {
            let width = proposal.width ?? 390
            guard width > 0, width.isFinite else { return nil }
            let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
            let fitted = uiView.systemLayoutSizeFitting(
                target,
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            return CGSize(width: width, height: max(fitted.height, 44))
        }
    }

    @MainActor
    final class ConfigErrorBarUIView: UIView {
        var onRetry: (() -> Void)?
        var onDismiss: (() -> Void)?

        private let card = UIView()
        private let iconView = UIImageView()
        private let messageLabel = UILabel()
        private let retryButton = UIButton(type: .system)
        private let dismissButton = UIButton(type: .system)

        override init(frame: CGRect) {
            super.init(frame: frame)
            card.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.12)
            card.layer.cornerRadius = 12
            card.layer.cornerCurve = .continuous
            card.translatesAutoresizingMaskIntoConstraints = false
            addSubview(card)

            iconView.image = UIImage(systemName: "exclamationmark.triangle")
            iconView.tintColor = RXNativeColor.warning
            iconView.contentMode = .scaleAspectFit
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 18),
                iconView.heightAnchor.constraint(equalToConstant: 18),
            ])
            iconView.setContentHuggingPriority(.required, for: .horizontal)

            messageLabel.font = RXNativeFont.body
            messageLabel.textColor = RXNativeColor.ink
            messageLabel.numberOfLines = 0
            messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

            var retryConfig = UIButton.Configuration.filled()
            retryConfig.title = ConfigLayout.tr("action.retry", default: "Retry")
            retryConfig.buttonSize = .small
            retryConfig.baseBackgroundColor = RXNativeColor.accentSolid
            retryConfig.baseForegroundColor = RXNativeColor.onAccent
            retryButton.configuration = retryConfig
            retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
            retryButton.setContentHuggingPriority(.required, for: .horizontal)

            dismissButton.setImage(UIImage(systemName: "xmark"), for: .normal)
            dismissButton.tintColor = RXNativeColor.inkSecondary
            dismissButton.accessibilityLabel = ConfigLayout.tr("action.dismiss", default: "Dismiss")
            dismissButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
            dismissButton.setContentHuggingPriority(.required, for: .horizontal)

            let stack = UIStackView(arrangedSubviews: [iconView, messageLabel, retryButton, dismissButton])
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = RX.Space.s2
            stack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(stack)

            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
                card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                card.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s4),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s4),
                stack.topAnchor.constraint(equalTo: card.topAnchor, constant: RX.Space.s3),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -RX.Space.s3),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func configure(message: String, showRetry: Bool) {
            if messageLabel.text != message {
                messageLabel.text = message
            }
            retryButton.isHidden = !showRetry
            invalidateIntrinsicContentSize()
        }

        @objc private func retryTapped() { onRetry?() }
        @objc private func dismissTapped() { onDismiss?() }
    }
#endif

#if !targetEnvironment(macCatalyst)
    /// The selected category's page, built when it is selected.
    struct ConfigSelectedCategory: View {
        let categories: [ConfigLayout.Category]
        @ObservedObject var navigation: ConfigNavigation
        let hostSections: [String: ConfigHostSettingsSection]
        let model: ConfigEditorModel
        @ObservedObject var state: ConfigPageState

        var body: some View {
            #if os(macOS)
                ConfigSelectedCategoryMacBridge(
                    category: categories.first { $0.id == navigation.selection },
                    hostSections: hostSections,
                    model: model,
                    previewAbove: state.previewAbove,
                    jump: state.jump
                )
            #else
                if let category = categories.first(where: { $0.id == navigation.selection }) {
                    ConfigCategoryContent(category: category, hostSections: hostSections, model: model, state: state)
                        .id(category.id)
                } else {
                    EmptyStateView(ConfigLayout.tr("empty.choose_category", default: "Choose a category"), systemImage: "slider.horizontal.3")
                        .frame(maxHeight: .infinity)
                }
            #endif
        }
    }

    #if os(macOS)
        private struct ConfigSelectedCategoryMacBridge: NSViewRepresentable {
            let category: ConfigLayout.Category?
            let hostSections: [String: ConfigHostSettingsSection]
            let model: ConfigEditorModel
            let previewAbove: Bool
            let jump: ConfigPageState.Jump?

            func makeNSView(context _: Context) -> ConfigCategoryPageNSView {
                ConfigCategoryPageNSView(model: model)
            }

            func updateNSView(_ nsView: ConfigCategoryPageNSView, context _: Context) {
                nsView.configure(category: category, hostSections: hostSections, previewAbove: previewAbove, jump: jump)
            }
        }

        @MainActor
        private final class ConfigCategoryPageNSView: NSView {
            private let model: ConfigEditorModel
            private let scrollView = NSScrollView()
            private let docView = FlippedCategoryDocView()
            private let stack = NSStackView()
            private var fullHostView: NSView?
            private var emptyView: NSView?

            private var lastCategoryID: String?
            private var lastPreviewAbove = false
            private var lastJumpID: UUID?
            private var rowViewsByKey: [String: NSView] = [:]
            private var revision = 0
            private var actionsCancellable: AnyCancellable?
            private var docCancellable: AnyCancellable?
            private weak var actionsView: ConfigPageActionsNSView?
            private weak var previewView: ConfigPreviewNSView?
            private weak var keybindingView: ConfigKeybindingListNSView?

            init(model: ConfigEditorModel) {
                self.model = model
                super.init(frame: .zero)
                scrollView.drawsBackground = false
                scrollView.hasVerticalScroller = true
                scrollView.autohidesScrollers = true
                scrollView.borderType = .noBorder
                scrollView.translatesAutoresizingMaskIntoConstraints = false

                docView.translatesAutoresizingMaskIntoConstraints = false
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = RX.Space.s6
                stack.translatesAutoresizingMaskIntoConstraints = false
                docView.addSubview(stack)
                scrollView.documentView = docView
                addSubview(scrollView)

                NSLayoutConstraint.activate([
                    scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                    scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                    scrollView.topAnchor.constraint(equalTo: topAnchor),
                    scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

                    docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
                    docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
                    docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
                    docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

                    stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: RX.Space.s6),
                    stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -RX.Space.s6),
                    stack.topAnchor.constraint(equalTo: docView.topAnchor, constant: RX.Space.s3),
                    stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -RX.Space.s6),
                ])

                actionsCancellable = Publishers.CombineLatest(model.history.$canUndo, model.history.$canRedo)
                    .receive(on: RunLoop.main)
                    .sink { [weak self] canUndo, canRedo in
                        self?.actionsView?.configure(canUndo: canUndo, canRedo: canRedo)
                    }

                docCancellable = model.$document
                    .receive(on: RunLoop.main)
                    .sink { [weak self] document in
                        guard let self else { return }
                        self.revision &+= 1
                        self.previewView?.configure(document: document)
                        self.keybindingView?.configure(revision: self.revision)
                    }
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }

            func configure(
                category: ConfigLayout.Category?,
                hostSections: [String: ConfigHostSettingsSection],
                previewAbove: Bool,
                jump: ConfigPageState.Jump?
            ) {
                let categoryID = category?.id
                let needsRebuild = categoryID != lastCategoryID || previewAbove != lastPreviewAbove
                if needsRebuild {
                    lastCategoryID = categoryID
                    lastPreviewAbove = previewAbove
                    rebuild(category: category, hostSections: hostSections, previewAbove: previewAbove)
                }

                if let jump, jump.id != lastJumpID, jump.category == categoryID {
                    lastJumpID = jump.id
                    DispatchQueue.main.async { [weak self] in
                        self?.scrollToSetting(key: jump.key)
                    }
                }
            }

            private func scrollToSetting(key: String) {
                guard let target = rowViewsByKey[key] else { return }
                layoutSubtreeIfNeeded()
                let rect = target.convert(target.bounds, to: docView)
                let clipHeight = scrollView.contentView.bounds.height
                let maxY = max(0, docView.bounds.height - clipHeight)
                let y = min(max(0, rect.minY - RX.Space.s4), maxY)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }

            private func rebuild(
                category: ConfigLayout.Category?,
                hostSections: [String: ConfigHostSettingsSection],
                previewAbove: Bool
            ) {
                fullHostView?.removeFromSuperview()
                fullHostView = nil
                emptyView?.removeFromSuperview()
                emptyView = nil
                actionsView = nil
                previewView = nil
                keybindingView = nil
                rowViewsByKey.removeAll()
                for sub in stack.arrangedSubviews {
                    stack.removeArrangedSubview(sub)
                    sub.removeFromSuperview()
                }

                guard let category else {
                    scrollView.isHidden = true
                    let empty = makeEmptyView()
                    empty.translatesAutoresizingMaskIntoConstraints = false
                    addSubview(empty)
                    NSLayoutConstraint.activate([
                        empty.centerXAnchor.constraint(equalTo: centerXAnchor),
                        empty.centerYAnchor.constraint(equalTo: centerYAnchor),
                    ])
                    emptyView = empty
                    return
                }

                if category.id == "diagnostics", let host = hostSections["diagnostics.logs"] {
                    scrollView.isHidden = true
                    let hostView = NSHostingView(rootView: host.content)
                    hostView.sizingOptions = []
                    hostView.translatesAutoresizingMaskIntoConstraints = false
                    addSubview(hostView)
                    NSLayoutConstraint.activate([
                        hostView.leadingAnchor.constraint(equalTo: leadingAnchor),
                        hostView.trailingAnchor.constraint(equalTo: trailingAnchor),
                        hostView.topAnchor.constraint(equalTo: topAnchor),
                        hostView.bottomAnchor.constraint(equalTo: bottomAnchor),
                    ])
                    fullHostView = hostView
                    return
                }

                scrollView.isHidden = false

                let titleLabel = NSTextField(labelWithString: category.title)
                titleLabel.font = RXNativeFont.pageTitle
                titleLabel.textColor = RXNativeColor.ink

                let header = NSStackView(views: [titleLabel, NSView()])
                header.orientation = .horizontal
                header.alignment = .centerY
                header.spacing = RX.Space.s2
                if category.section == .terminal {
                    let actions = ConfigPageActionsNSView(model: model)
                    actions.configure(canUndo: model.history.canUndo, canRedo: model.history.canRedo)
                    actions.setContentHuggingPriority(.required, for: .horizontal)
                    header.addArrangedSubview(actions)
                    actionsView = actions
                }
                stack.addArrangedSubview(header)
                header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

                if previewAbove, category.previews {
                    let card = RXNativeCardView()
                    card.cornerRadius = RX.Radius.card
                    let preview = ConfigPreviewNSView()
                    preview.configure(document: model.document)
                    preview.translatesAutoresizingMaskIntoConstraints = false
                    card.addSubview(preview)
                    NSLayoutConstraint.activate([
                        preview.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                        preview.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                        preview.topAnchor.constraint(equalTo: card.topAnchor),
                        preview.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                    ])
                    stack.addArrangedSubview(card)
                    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    previewView = preview
                }

                if category.id == "keyboard" {
                    let list = ConfigKeybindingListNSView(model: model)
                    stack.addArrangedSubview(list)
                    list.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                    keybindingView = list
                } else {
                    for group in category.groups {
                        if let cardSection = makeGroupSection(group: group, hostSections: hostSections) {
                            stack.addArrangedSubview(cardSection)
                            cardSection.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                        }
                    }
                }

                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }

            private func makeGroupSection(
                group: ConfigLayout.Group,
                hostSections: [String: ConfigHostSettingsSection]
            ) -> NSView? {
                let hosts = group.items.compactMap { item -> ConfigHostSettingsSection? in
                    if case let .host(id) = item { return hostSections[id] }
                    return nil
                }
                let settings = group.items.compactMap { item -> ConfigSetting? in
                    guard case let .setting(key) = item else { return nil }
                    return ConfigCatalog.shared.setting(key: key)
                }
                guard !hosts.isEmpty || !settings.isEmpty else { return nil }

                let groupStack = NSStackView()
                groupStack.orientation = .vertical
                groupStack.alignment = .leading
                groupStack.spacing = RX.Space.s2

                let cap = NSTextField(labelWithString: group.title.uppercased())
                cap.font = .systemFont(ofSize: 10.5, weight: .semibold)
                cap.textColor = RXNativeColor.inkTertiary
                let capWrap = NSView()
                cap.translatesAutoresizingMaskIntoConstraints = false
                capWrap.addSubview(cap)
                NSLayoutConstraint.activate([
                    cap.leadingAnchor.constraint(equalTo: capWrap.leadingAnchor, constant: RX.Space.s4),
                    cap.topAnchor.constraint(equalTo: capWrap.topAnchor),
                    cap.bottomAnchor.constraint(equalTo: capWrap.bottomAnchor),
                    cap.trailingAnchor.constraint(lessThanOrEqualTo: capWrap.trailingAnchor),
                ])
                groupStack.addArrangedSubview(capWrap)
                capWrap.widthAnchor.constraint(equalTo: groupStack.widthAnchor).isActive = true

                let card = RXNativeCardView()
                card.cornerRadius = RX.Radius.card
                let rows = NSStackView()
                rows.orientation = .vertical
                rows.alignment = .leading
                rows.spacing = 0
                rows.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(rows)
                NSLayoutConstraint.activate([
                    rows.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s4),
                    rows.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s4),
                    rows.topAnchor.constraint(equalTo: card.topAnchor),
                    rows.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                ])

                for host in hosts {
                    let hostView = NSHostingView(rootView: host.content)
                    hostView.sizingOptions = [.intrinsicContentSize]
                    hostView.translatesAutoresizingMaskIntoConstraints = false
                    rows.addArrangedSubview(hostView)
                    hostView.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                }

                for (idx, setting) in settings.enumerated() {
                    if idx > 0 {
                        let hairline = RXNativeHairlineView()
                        rows.addArrangedSubview(hairline)
                        hairline.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                    }
                    let row = ConfigSettingRowNSView(model: model, setting: setting, query: "")
                    rows.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                    rowViewsByKey[setting.key] = row
                }

                groupStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: groupStack.widthAnchor).isActive = true
                return groupStack
            }

            private func makeEmptyView() -> NSView {
                let icon = NSImageView()
                let img = RXIcon.appKitImage("slider.horizontal.3") ?? NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
                img?.isTemplate = true
                icon.image = img
                icon.symbolConfiguration = .init(pointSize: 28, weight: .regular)
                icon.contentTintColor = RXNativeColor.inkTertiary

                let title = NSTextField(labelWithString: ConfigLayout.tr("empty.choose_category", default: "Choose a category"))
                title.font = RXNativeFont.bodyStrong
                title.textColor = RXNativeColor.inkSecondary

                let emptyStack = NSStackView(views: [icon, title])
                emptyStack.orientation = .vertical
                emptyStack.alignment = .centerX
                emptyStack.spacing = RX.Space.s2
                return emptyStack
            }
        }
    #endif
#endif

#if targetEnvironment(macCatalyst)
    /// The categories' pages, each built once and kept: going to a category
    /// shows its page instead of building it again, and the pages not yet
    /// visited are built one at a time while Settings sits idle.
    struct ConfigPageDeck: UIViewControllerRepresentable {
        let categories: [ConfigLayout.Category]
        let navigation: ConfigNavigation
        let hostSections: [String: ConfigHostSettingsSection]
        let model: ConfigEditorModel
        let previewAbove: Bool
        let jump: ConfigPageState.Jump?
        /// Whether Settings is the page in the window.
        let active: Bool

        func makeUIViewController(context _: Context) -> Deck { Deck() }

        func updateUIViewController(_ deck: Deck, context: Context) {
            let hostSections = hostSections, model = model, state = deck.state
            if state.previewAbove != previewAbove { state.previewAbove = previewAbove }
            if state.jump != jump { state.jump = jump }
            deck.categories = categories
            deck.make = { category in
                AnyView(ConfigCategoryContent(category: category, hostSections: hostSections, model: model, state: state))
            }
            deck.animated = !context.environment.accessibilityReduceMotion
            deck.follow(navigation)
            if deck.active != active { deck.active = active }
        }

        final class Deck: UIViewController {
            var categories: [ConfigLayout.Category] = []
            var make: ((ConfigLayout.Category) -> AnyView)?
            private var pages: [String: UIHostingController<AnyView>] = [:]
            private var shown: String?
            private var warming: DispatchWorkItem?
            /// What the pages share; they are made once, with this.
            let state = ConfigPageState()
            var animated = true
            /// Out of sight, Settings keeps no field being typed in and
            /// builds no more pages.
            var active = true {
                didSet {
                    guard active != oldValue else { return }
                    if active {
                        warm(after: 0.5)
                    } else {
                        warming?.cancel()
                        view.endEditing(true)
                    }
                }
            }

            private weak var navigation: ConfigNavigation?
            private var following: AnyCancellable?

            /// The page changes as the selection does, without waiting for
            /// SwiftUI to come round to it.
            func follow(_ navigation: ConfigNavigation) {
                guard navigation !== self.navigation else { return }
                self.navigation = navigation
                following = navigation.$selection.sink { [weak self] id in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.show(id, animated: self.animated)
                    }
                }
            }

            override func viewDidLoad() {
                super.viewDidLoad()
                view.backgroundColor = .clear
            }

            func show(_ id: String, animated: Bool) {
                guard id != shown, let page = page(id) else { return }
                let previous = shown.flatMap { pages[$0] }
                shown = id
                // Its size is settled with the deck's, which may be about to change.
                view.setNeedsLayout()
                // A field left with the caret in it would go on taking keys.
                previous?.view.endEditing(true)
                previous.map { set($0, visible: false) }
                set(page, visible: true)
                if animated, previous != nil {
                    page.view.alpha = 0
                    UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                        page.view.alpha = 1
                    }
                }
                warm(after: 0.5)
            }

            /// A page out of sight is transparent, not hidden: a hidden hosting
            /// view draws itself again from nothing when it comes back. It keeps
            /// the light or dark it had, too: every page drawing itself again
            /// at a change of appearance held the app up for a second. Shown,
            /// it follows the window again, and catches up alone.
            private func set(_ page: UIHostingController<AnyView>, visible: Bool) {
                page.overrideUserInterfaceStyle = visible ? .unspecified : view.traitCollection.userInterfaceStyle
                page.view.layer.removeAllAnimations()
                page.view.alpha = visible ? 1 : 0
                page.view.isUserInteractionEnabled = visible
                page.view.accessibilityElementsHidden = !visible
            }

            private func page(_ id: String) -> UIHostingController<AnyView>? {
                if let page = pages[id] { return page }
                guard let category = categories.first(where: { $0.id == id }), let make else { return nil }
                let page = UIHostingController(rootView: make(category))
                page.view.backgroundColor = .clear
                set(page, visible: false)
                addChild(page)
                page.view.frame = view.bounds
                view.addSubview(page.view)
                page.didMove(toParent: self)
                pages[id] = page
                return page
            }

            override func viewDidLayoutSubviews() {
                super.viewDidLayoutSubviews()
                // Only the page on screen follows the window; the others take
                // its size when they are shown.
                if let shown, let page = pages[shown], page.view.frame != view.bounds {
                    page.view.frame = view.bounds
                }
            }

            /// Builds the pages not yet visited, one at a time, while the
            /// selection rests: each takes about as long as a visit used to.
            private func warm(after delay: TimeInterval) {
                warming?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, active, view.window != nil,
                          let next = categories.first(where: { self.pages[$0.id] == nil })
                    else { return }
                    page(next.id)?.view.layoutIfNeeded()
                    warm(after: 0.15)
                }
                warming = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
    }
#endif
