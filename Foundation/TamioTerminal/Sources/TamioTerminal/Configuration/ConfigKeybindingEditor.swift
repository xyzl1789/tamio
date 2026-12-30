#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import Foundation
import SwiftUI
import TamioDesign

// MARK: - Names

/// How keys, shortcuts and actions read in the interface: ⇧⌘K and "Clear Screen"
/// rather than `super+shift+k=clear_screen`.
enum KeybindingNames {
    /// Modifiers in the order macOS menus draw them.
    static let modifiers: [(id: String, symbol: String, name: String)] = [
        ("ctrl", "⌃", "Control"), ("alt", "⌥", "Option"), ("shift", "⇧", "Shift"), ("super", "⌘", "Command"),
    ]

    static func modifierName(_ id: String, bundle: Bundle = .module) -> String {
        let name = modifiers.first { $0.id == id }?.name ?? id
        return ConfigLayout.tr("keybinding.modifier.\(id)", default: name, bundle: bundle)
    }

    private static let symbols: [String: String] = [
        "arrow_up": "↑", "arrow_down": "↓", "arrow_left": "←", "arrow_right": "→",
        "enter": "↩", "tab": "⇥", "space": "Space", "backspace": "⌫", "delete": "⌦", "escape": "⎋",
        "page_up": "Page Up", "page_down": "Page Down", "home": "Home", "end": "End", "insert": "Insert",
        "equal": "=", "minus": "-", "plus": "+", "comma": ",", "period": ".", "slash": "/", "backslash": "\\",
        "semicolon": ";", "quote": "'", "backquote": "`", "bracket_left": "[", "bracket_right": "]",
    ]

    private static let numberWords = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    static func key(_ raw: String, bundle: Bundle = .module) -> String {
        var name = raw
        if name.hasPrefix("physical:") { name.removeFirst("physical:".count) }
        if let symbol = symbols[name] {
            if ["space", "page_up", "page_down", "home", "end", "insert"].contains(name) {
                return ConfigLayout.tr("keybinding.key.\(name)", default: symbol, bundle: bundle)
            }
            return symbol
        }
        if let digit = numberWords.firstIndex(of: name) { return "\(digit)" }
        if name.hasPrefix("key_"), name.count == 5 { return name.dropFirst(4).uppercased() }
        if name.hasPrefix("digit_") { return String(name.dropFirst(6)) }
        if name.hasPrefix("f"), Int(name.dropFirst()) != nil { return name.uppercased() }
        if name.hasPrefix("numpad_") {
            let subkey = key(String(name.dropFirst(7)), bundle: bundle)
            let format = ConfigLayout.tr("keybinding.key.keypad_format", default: "Keypad %@", bundle: bundle)
            return String(format: format, subkey)
        }
        if name.unicodeScalars.count == 1 { return name.uppercased() }
        let english = name.split(separator: "_").map(\.capitalized).joined(separator: " ")
        return ConfigLayout.tr("keybinding.key.\(name)", default: english, bundle: bundle)
    }

    static func step(_ step: String, bundle: Bundle = .module) -> String {
        let (mods, key) = ConfigKeybinding.splitStep(step)
        return modifiers.filter { mods.contains($0.id) }.map(\.symbol).joined() + self.key(key, bundle: bundle)
    }

    static func trigger(_ binding: ConfigKeybinding, bundle: Bundle = .module) -> String {
        let sep = ConfigLayout.tr("keybinding.sequence_separator", default: " then ", bundle: bundle)
        return binding.steps.map { step($0, bundle: bundle) }.joined(separator: sep)
    }

    // MARK: Actions

    static let groups: [(title: String, actions: [String])] = [
        ("Clipboard", ["copy_to_clipboard", "paste_from_clipboard", "paste_from_selection", "copy_url_to_clipboard", "copy_title_to_clipboard"]),
        ("Text Size", ["increase_font_size", "decrease_font_size", "reset_font_size", "set_font_size"]),
        ("Scrolling", ["scroll_page_up", "scroll_page_down", "scroll_to_top", "scroll_to_bottom", "scroll_to_selection",
                       "scroll_to_row", "scroll_page_fractional", "scroll_page_lines", "jump_to_prompt"]),
        ("Selection", ["select_all", "adjust_selection"]),
        ("Send to Terminal", ["text", "esc", "csi", "cursor_key"]),
        ("Terminal", ["clear_screen", "reset", "toggle_readonly", "toggle_mouse_reporting"]),
        ("Key Handling", ["ignore", "unbind", "end_key_sequence"]),
    ]

    static func groupTitle(_ english: String, bundle: Bundle = .module) -> String {
        let key = "keybinding.group." + english.lowercased().replacingOccurrences(of: " ", with: "_")
        return ConfigLayout.tr(key, default: english, bundle: bundle)
    }

    private static let titles: [String: String] = [
        "copy_to_clipboard": "Copy", "paste_from_clipboard": "Paste", "paste_from_selection": "Paste Selection",
        "copy_url_to_clipboard": "Copy Link", "copy_title_to_clipboard": "Copy Title",
        "increase_font_size": "Make Text Bigger", "decrease_font_size": "Make Text Smaller",
        "reset_font_size": "Reset Text Size", "set_font_size": "Set Text Size",
        "scroll_page_up": "Scroll Up a Page", "scroll_page_down": "Scroll Down a Page",
        "scroll_to_top": "Scroll to Top", "scroll_to_bottom": "Scroll to Bottom", "scroll_to_selection": "Scroll to Selection",
        "scroll_to_row": "Scroll to Row", "scroll_page_fractional": "Scroll by Part of a Page", "scroll_page_lines": "Scroll by Lines",
        "jump_to_prompt": "Jump to Prompt", "select_all": "Select All", "adjust_selection": "Extend Selection",
        "text": "Type Text", "esc": "Send Escape Sequence", "csi": "Send Control Sequence", "cursor_key": "Send Cursor Key",
        "clear_screen": "Clear Screen", "reset": "Reset Terminal", "toggle_readonly": "Toggle Read-Only",
        "toggle_mouse_reporting": "Toggle Mouse Reporting",
        "ignore": "Do Nothing", "unbind": "Remove Default Shortcut", "end_key_sequence": "End Key Sequence",
    ]

    static func action(_ name: String, bundle: Bundle = .module) -> String {
        let english = titles[name] ?? name.split(separator: "_").map(\.capitalized).joined(separator: " ")
        return ConfigLayout.tr("keybinding.action.\(name)", default: english, bundle: bundle)
    }

    static func option(_ value: String, bundle: Bundle = .module) -> String {
        let english = [
            "plain": "Plain text", "vt": "Text with terminal styling", "html": "HTML", "mixed": "Plain and HTML",
            "page_up": "Page up", "page_down": "Page down", "beginning_of_line": "Start of line", "end_of_line": "End of line",
        ][value] ?? value.replacingOccurrences(of: "_", with: " ").capitalized
        return ConfigLayout.tr("keybinding.option.\(value)", default: english, bundle: bundle)
    }

    private static let sequenceKeyMap: [String: String] = [
        "text:\\x01": "keybinding.sequence.line_start",
        "text:\\x05": "keybinding.sequence.line_end",
        "text:\\x15": "keybinding.sequence.delete_line_start",
        "text:\\x0b": "keybinding.sequence.delete_line_end",
        "text:\\x17": "keybinding.sequence.delete_prev_word",
        "esc:b": "keybinding.sequence.word_backward",
        "esc:f": "keybinding.sequence.word_forward",
        "esc:d": "keybinding.sequence.delete_next_word",
        "jump_to_prompt:-1": "keybinding.sequence.prev_prompt",
        "jump_to_prompt:1": "keybinding.sequence.next_prompt",
    ]

    /// Shell editing keys the defaults send as raw bytes, by what they do.
    private static let knownSequences: [String: String] = [
        "text:\\x01": "Move to Start of Line", "text:\\x05": "Move to End of Line",
        "text:\\x15": "Delete to Start of Line", "text:\\x0b": "Delete to End of Line",
        "text:\\x17": "Delete Previous Word", "esc:b": "Move Back a Word", "esc:f": "Move Forward a Word",
        "esc:d": "Delete Next Word", "jump_to_prompt:-1": "Jump to Previous Prompt", "jump_to_prompt:1": "Jump to Next Prompt",
    ]

    /// "Make Text Bigger (2 pt)" for a binding with an argument.
    static func summary(_ binding: ConfigKeybinding, bundle: Bundle = .module) -> String {
        let seq = "\(binding.action):\(binding.argument ?? "")"
        if let known = knownSequences[seq] {
            let key = sequenceKeyMap[seq] ?? "keybinding.sequence.\(seq)"
            return ConfigLayout.tr(key, default: known, bundle: bundle)
        }
        let title = action(binding.action, bundle: bundle)
        guard let argument = binding.argument, !argument.isEmpty else { return title }
        if binding.action.hasSuffix("font_size") {
            let format = ConfigLayout.tr("keybinding.summary.font_size_format", default: "%@ (%@ pt)", bundle: bundle)
            return String(format: format, title, argument)
        }
        let definition = ConfigKeybindingCatalog.shared.actions.first { $0.name == binding.action }
        let argStr = definition?.type == "enum" ? option(argument, bundle: bundle) : argument
        let format = ConfigLayout.tr("keybinding.summary.arg_format", default: "%@ (%@)", bundle: bundle)
        return String(format: format, title, argStr)
    }

    /// Tamio applies a binding only if its action exists here and it is not global.
    static func group(of action: String) -> String {
        groups.first { $0.actions.contains(action) }?.title ?? "Other"
    }

    static func applies(_ binding: ConfigKeybinding) -> Bool {
        TamioTerminalConfiguration.supportedActions.contains(binding.action)
            && !binding.prefixes.contains("global") && !binding.prefixes.contains("all")
    }

    // MARK: Keys

    static func keyGroupTitle(_ english: String, bundle: Bundle = .module) -> String {
        let key = "keybinding.key_group." + english.lowercased().replacingOccurrences(of: " ", with: "_")
        return ConfigLayout.tr(key, default: english, bundle: bundle)
    }

    static let keyGroups: [(title: String, keys: [String])] = {
        let all = ConfigKeybindingCatalog.shared.keys
        return [
            ("Letters", all.filter { $0.hasPrefix("key_") }),
            ("Numbers", all.filter { $0.hasPrefix("digit_") }),
            ("Punctuation", ["backquote", "minus", "equal", "bracket_left", "bracket_right", "backslash", "semicolon", "quote", "comma", "period", "slash"]),
            ("Navigation", ["arrow_up", "arrow_down", "arrow_left", "arrow_right", "home", "end", "page_up", "page_down"]),
            ("Editing", ["enter", "tab", "space", "backspace", "delete", "escape", "insert"]),
            ("Function Keys", all.filter { $0.hasPrefix("f") && Int($0.dropFirst()) != nil }),
            ("Keypad", all.filter { $0.hasPrefix("numpad_") }),
        ]
    }()
}

// MARK: - Shared Listing & Helpers

private struct KeybindingListing {
    var visible: [(index: Int, binding: ConfigKeybinding)] = []
    var hiddenCount = 0
    var repeated: Set<String> = []

    init(entries: [String], filter: String) {
        var seen: [String: Int] = [:]
        for (index, entry) in entries.enumerated() {
            let binding = ConfigKeybinding(entry)
            seen[binding.canonical, default: 0] += 1
            guard KeybindingNames.applies(binding) else { hiddenCount += 1; continue }
            if !filter.isEmpty {
                let text = "\(KeybindingNames.trigger(binding)) \(KeybindingNames.summary(binding)) \(entry)"
                guard text.localizedCaseInsensitiveContains(filter) else { continue }
            }
            visible.append((index, binding))
        }
        repeated = Set(seen.filter { $0.value > 1 }.keys)
    }
}

private func formatNumericStep(_ number: Double) -> String {
    guard number.isFinite, abs(number) <= 9e15 else { return String(number) }
    return number.rounded() == number ? String(Int(number)) : String(number)
}

// MARK: - SwiftUI Bridges

/// Key caps for a shortcut.
struct KeyCaps: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.rxInk)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.rxSurfaceSunken))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.rxHairline))
    }
}

struct ConfigKeybindingList: View {
    let model: ConfigEditorModel
    /// Drawn again when the shortcuts change, not when any setting does.
    @ObservedObject private var scope: ConfigEditorModel.Scope

    init(model: ConfigEditorModel) {
        self.model = model
        scope = model.scope("keybind")
    }

    var body: some View {
        #if os(macOS)
            ConfigKeybindingListMacBridge(model: model, revision: scope.revision)
        #else
            ConfigKeybindingListIOSBridge(model: model, revision: scope.revision)
        #endif
    }
}

struct ConfigKeybindingBuilder: View {
    @Binding var raw: String
    let save: () -> Void

    var body: some View {
        #if os(macOS)
            ConfigKeybindingBuilderMacBridge(raw: $raw, save: save)
                .frame(width: 580, height: 520)
        #else
            ConfigKeybindingBuilderIOSBridge(raw: $raw, save: save)
        #endif
    }
}

// MARK: - macOS AppKit Implementation

#if os(macOS)
    private struct ConfigKeybindingListMacBridge: NSViewRepresentable {
        let model: ConfigEditorModel
        let revision: Int

        func makeNSView(context _: Context) -> ConfigKeybindingListNSView {
            ConfigKeybindingListNSView(model: model)
        }

        func updateNSView(_ nsView: ConfigKeybindingListNSView, context _: Context) {
            nsView.configure(revision: revision)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: ConfigKeybindingListNSView, context _: Context) -> CGSize? {
            let width = max(360, proposal.width ?? 640)
            guard width.isFinite else { return nil }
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
            return CGSize(width: width, height: max(80, h))
        }
    }

    @MainActor
    final class ConfigKeybindingListNSView: NSView, NSSearchFieldDelegate {
        private let model: ConfigEditorModel
        private var filter = ""
        private var lastSig = ""

        private let searchField = NSSearchField()
        private let restoreButton = RXNativeButton(title: ConfigLayout.tr("action.restore_defaults", default: "Restore Defaults…"), style: .secondary)
        private let addButton = RXNativeButton(title: ConfigLayout.tr("action.add_shortcut", default: "Add Shortcut"), style: .primary, systemImage: "plus")
        private let groupsStack = NSStackView()
        private let hiddenNote = NSTextField(wrappingLabelWithString: "")

        init(model: ConfigEditorModel) {
            self.model = model
            super.init(frame: .zero)
            setupUI()
            rebuild(force: true)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        private func setupUI() {
            searchField.placeholderString = ConfigLayout.tr("search.shortcuts", default: "Search shortcuts")
            searchField.delegate = self
            searchField.target = self
            searchField.action = #selector(searchChanged)
            searchField.translatesAutoresizingMaskIntoConstraints = false
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true

            restoreButton.target = self
            restoreButton.action = #selector(restoreTapped)

            addButton.target = self
            addButton.action = #selector(addTapped)

            let header = NSStackView(views: [searchField, NSView(), restoreButton, addButton])
            header.orientation = .horizontal
            header.alignment = .centerY
            header.spacing = RX.Space.s2

            groupsStack.orientation = .vertical
            groupsStack.alignment = .leading
            groupsStack.spacing = RX.Space.s4

            hiddenNote.font = RXNativeFont.help
            hiddenNote.textColor = RXNativeColor.inkSecondary
            hiddenNote.lineBreakMode = .byWordWrapping
            hiddenNote.isHidden = true

            let root = NSStackView(views: [header, groupsStack, hiddenNote])
            root.orientation = .vertical
            root.alignment = .leading
            root.spacing = RX.Space.s3
            root.translatesAutoresizingMaskIntoConstraints = false
            addSubview(root)

            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: leadingAnchor),
                root.trailingAnchor.constraint(equalTo: trailingAnchor),
                root.topAnchor.constraint(equalTo: topAnchor),
                root.bottomAnchor.constraint(equalTo: bottomAnchor),
                header.widthAnchor.constraint(equalTo: root.widthAnchor),
                groupsStack.widthAnchor.constraint(equalTo: root.widthAnchor),
                hiddenNote.widthAnchor.constraint(equalTo: root.widthAnchor),
            ])
        }

        func configure(revision _: Int) {
            rebuild(force: false)
        }

        private func rebuild(force: Bool) {
            let entries = model.document.values("keybind")
            let hasOverrides = model.document.overrides["keybind"] != nil
            restoreButton.isEnabled = hasOverrides
            let sig = "\(filter)|\(hasOverrides)|" + entries.joined(separator: "\u{1F}")
            guard force || sig != lastSig else { return }
            lastSig = sig

            for sub in groupsStack.arrangedSubviews { groupsStack.removeArrangedSubview(sub); sub.removeFromSuperview() }

            let listing = KeybindingListing(entries: entries, filter: filter)
            for group in KeybindingNames.groups.map(\.title) + ["Other"] {
                let members = listing.visible.filter { KeybindingNames.group(of: $0.binding.action) == group }
                guard !members.isEmpty else { continue }

                let cap = NSTextField(labelWithString: KeybindingNames.groupTitle(group).uppercased())
                cap.font = .systemFont(ofSize: 11, weight: .semibold)
                cap.textColor = RXNativeColor.inkSecondary

                let capWrap = NSView()
                cap.translatesAutoresizingMaskIntoConstraints = false
                capWrap.addSubview(cap)
                NSLayoutConstraint.activate([
                    cap.leadingAnchor.constraint(equalTo: capWrap.leadingAnchor, constant: RX.Space.s4),
                    cap.topAnchor.constraint(equalTo: capWrap.topAnchor),
                    cap.bottomAnchor.constraint(equalTo: capWrap.bottomAnchor),
                ])

                let card = RXNativeCardView()
                let rowsStack = NSStackView()
                rowsStack.orientation = .vertical
                rowsStack.alignment = .leading
                rowsStack.spacing = 0
                rowsStack.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(rowsStack)

                NSLayoutConstraint.activate([
                    rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: RX.Space.s4),
                    rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -RX.Space.s4),
                    rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
                    rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                ])

                for (pos, member) in members.enumerated() {
                    if pos > 0 {
                        let sep = RXNativeHairlineView()
                        rowsStack.addArrangedSubview(sep)
                        sep.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
                    }
                    let row = makeRow(index: member.index, raw: entries[member.index], binding: member.binding, duplicate: listing.repeated.contains(member.binding.canonical))
                    rowsStack.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
                }

                let groupBox = NSStackView(views: [capWrap, card])
                groupBox.orientation = .vertical
                groupBox.alignment = .leading
                groupBox.spacing = RX.Space.s2
                groupsStack.addArrangedSubview(groupBox)
                groupBox.widthAnchor.constraint(equalTo: groupsStack.widthAnchor).isActive = true
                capWrap.widthAnchor.constraint(equalTo: groupBox.widthAnchor).isActive = true
                card.widthAnchor.constraint(equalTo: groupBox.widthAnchor).isActive = true
            }

            if listing.hiddenCount > 0 {
                hiddenNote.stringValue = String(format: ConfigLayout.tr("keybinding.help.hidden_count", default: "%d of Ghostty's shortcuts are for windows, tabs and splits, which Tamio manages itself; they are not shown."), listing.hiddenCount)
                hiddenNote.isHidden = false
            } else {
                hiddenNote.isHidden = true
            }
            invalidateIntrinsicContentSize()
        }

        private func makeRow(index: Int, raw: String, binding: ConfigKeybinding, duplicate: Bool) -> NSView {
            let keysRow = NSStackView()
            keysRow.orientation = .horizontal
            keysRow.alignment = .centerY
            keysRow.spacing = 4
            keysRow.translatesAutoresizingMaskIntoConstraints = false
            keysRow.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true

            for (offset, step) in binding.steps.enumerated() {
                if offset > 0 {
                    let thenLbl = NSTextField(labelWithString: ConfigLayout.tr("keybinding.then", default: "then"))
                    thenLbl.font = RXNativeFont.help
                    thenLbl.textColor = RXNativeColor.inkSecondary
                    keysRow.addArrangedSubview(thenLbl)
                }
                keysRow.addArrangedSubview(KeyCapNSView(text: KeybindingNames.step(step)))
            }

            let titleLbl = NSTextField(labelWithString: KeybindingNames.summary(binding))
            titleLbl.font = RXNativeFont.body
            titleLbl.textColor = RXNativeColor.ink
            titleLbl.lineBreakMode = .byWordWrapping

            let infoStack = NSStackView(views: [titleLbl])
            infoStack.orientation = .vertical
            infoStack.alignment = .leading
            infoStack.spacing = 2
            if !binding.errors.isEmpty {
                let errLbl = NSTextField(wrappingLabelWithString: binding.errors.joined(separator: "; "))
                errLbl.font = RXNativeFont.help
                errLbl.textColor = RXNativeColor.danger
                infoStack.addArrangedSubview(errLbl)
            }

            let row = NSStackView(views: [keysRow, infoStack, NSView()])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = RX.Space.s3

            if duplicate {
                let warn = NSTextField(labelWithString: ConfigLayout.tr("keybinding.duplicate_warning", default: "Same keys as another shortcut"))
                warn.font = .systemFont(ofSize: 10.5, weight: .semibold)
                warn.textColor = RXNativeColor.warning
                let pill = NSView()
                pill.wantsLayer = true
                pill.layer?.cornerRadius = 6
                pill.layer?.backgroundColor = RXNativeColor.warning.withAlphaComponent(0.14).cgColor
                warn.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(warn)
                NSLayoutConstraint.activate([
                    warn.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
                    warn.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
                    warn.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
                    warn.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),
                ])
                row.addArrangedSubview(pill)
            }

            let editBtn = CallbackButton(title: ConfigLayout.tr("action.edit", default: "Edit"), size: .small) { [weak self] in
                self?.presentBuilder(editIndex: index, initialRaw: raw)
            }

            let deleteBtn = CallbackButton(title: "") { [weak self] in
                guard let self else { return }
                let entries = self.model.document.values("keybind")
                self.model.edit { $0.set("keybind", entries.enumerated().filter { $0.offset != index }.map(\.element)) }
                self.rebuild(force: true)
            }
            let trashImg = RXIcon.appKitImage("trash") ?? NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            trashImg?.isTemplate = true
            deleteBtn.image = trashImg
            deleteBtn.isBordered = false
            deleteBtn.bezelStyle = .inline
            deleteBtn.contentTintColor = RXNativeColor.inkSecondary
            deleteBtn.toolTip = ConfigLayout.tr("action.delete_shortcut", default: "Delete Shortcut")
            deleteBtn.setAccessibilityLabel(ConfigLayout.tr("action.delete_shortcut", default: "Delete Shortcut"))

            row.addArrangedSubview(editBtn)
            row.addArrangedSubview(deleteBtn)

            let container = NSView()
            container.toolTip = raw
            container.translatesAutoresizingMaskIntoConstraints = false
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: RX.tableRowHeight).isActive = true
            row.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                row.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
                row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
            ])
            return container
        }

        private func presentBuilder(editIndex: Int?, initialRaw: String) {
            guard let hostWindow = window else { return }
            let vc = ConfigKeybindingBuilderMacController(raw: initialRaw) { [weak self] updatedRaw in
                guard let self else { return }
                self.model.edit { document in
                    var values = document.values("keybind")
                    if let editIndex, values.indices.contains(editIndex) {
                        values[editIndex] = updatedRaw
                    } else {
                        values.append(updatedRaw)
                    }
                    document.set("keybind", values)
                }
                self.rebuild(force: true)
            }
            let sheet = NSWindow(contentViewController: vc)
            sheet.styleMask = [.titled, .closable]
            vc.onClose = { [weak hostWindow, weak sheet] in
                guard let sheet else { return }
                hostWindow?.endSheet(sheet)
            }
            hostWindow.beginSheet(sheet)
        }

        @objc private func addTapped() {
            presentBuilder(editIndex: nil, initialRaw: ConfigKeybinding().rendered)
        }

        @objc private func restoreTapped() {
            guard let hostWindow = window else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = ConfigLayout.tr("dialog.restore_shortcuts.title", default: "Restore the default shortcuts?")
            alert.addButton(withTitle: ConfigLayout.tr("action.restore", default: "Restore"))
            alert.addButton(withTitle: ConfigLayout.tr("action.cancel", default: "Cancel"))
            alert.buttons.first?.hasDestructiveAction = true
            alert.beginSheetModal(for: hostWindow) { [weak self] response in
                if response == .alertFirstButtonReturn {
                    self?.model.reset("keybind")
                    self?.rebuild(force: true)
                }
            }
        }

        @objc private func searchChanged() {
            filter = searchField.stringValue
            rebuild(force: true)
        }

        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSSearchField {
                filter = field.stringValue
                rebuild(force: true)
            }
        }
    }

    @MainActor
    private final class KeyCapNSView: NSView {
        private let label = NSTextField(labelWithString: "")

        init(text: String) {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 5
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 0.75
            label.stringValue = text
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.alignment = .center
            label.textColor = RXNativeColor.ink
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                widthAnchor.constraint(greaterThanOrEqualToConstant: 26),
                heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            updateColors()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
        }

        private func updateColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
                layer?.borderColor = RXNativeColor.hairline.cgColor
            }
        }
    }

    private struct ConfigKeybindingBuilderMacBridge: NSViewControllerRepresentable {
        @Binding var raw: String
        let save: () -> Void

        func makeNSViewController(context _: Context) -> ConfigKeybindingBuilderMacController {
            ConfigKeybindingBuilderMacController(raw: raw) { updated in
                raw = updated
                save()
            }
        }

        func updateNSViewController(_: ConfigKeybindingBuilderMacController, context _: Context) {}
    }

    @MainActor
    private final class ConfigKeybindingBuilderMacController: NSViewController, NSTextFieldDelegate {
        private var raw: String
        private let onSave: (String) -> Void
        var onClose: (() -> Void)?

        private var recordingStep: Int?
        nonisolated(unsafe) private var keyMonitor: Any?
        private var showsSyntax = false

        private let titleLabel = NSTextField(labelWithString: "")
        private let formStack = NSStackView()
        private let saveButton = RXNativeButton(title: ConfigLayout.tr("action.save", default: "Save"), style: .primary)
        private let syntaxField = NSTextField(string: "")

        init(raw: String, onSave: @escaping (String) -> Void) {
            self.raw = raw
            self.onSave = onSave
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        deinit {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        }

        private var parsed: ConfigKeybinding { ConfigKeybinding(raw) }
        private var definition: ConfigAction? { ConfigKeybindingCatalog.shared.actions.first { $0.name == parsed.action } }

        private func edit(_ mutation: (inout ConfigKeybinding) -> Void) {
            var next = parsed
            mutation(&next)
            raw = next.rendered
            rebuild()
        }

        override func loadView() {
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 500))

            titleLabel.font = RXNativeFont.sheetTitle
            titleLabel.textColor = RXNativeColor.ink

            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder

            let doc = FlippedBuilderDocView()
            doc.translatesAutoresizingMaskIntoConstraints = false
            formStack.orientation = .vertical
            formStack.alignment = .leading
            formStack.spacing = RX.Space.s4
            formStack.translatesAutoresizingMaskIntoConstraints = false
            doc.addSubview(formStack)
            scroll.documentView = doc

            let cancelButton = CallbackButton(title: ConfigLayout.tr("action.cancel", default: "Cancel")) { [weak self] in
                self?.stopRecording()
                self?.onClose?()
            }
            cancelButton.keyEquivalent = "\u{1b}"

            saveButton.keyEquivalent = "\r"
            saveButton.target = self
            saveButton.action = #selector(saveTapped)

            let footer = NSStackView(views: [NSView(), cancelButton, saveButton])
            footer.orientation = .horizontal
            footer.alignment = .centerY
            footer.spacing = RX.Space.s2

            let hairTop = RXNativeHairlineView()
            let hairBot = RXNativeHairlineView()

            let main = NSStackView(views: [titleLabel, hairTop, scroll, hairBot, footer])
            main.orientation = .vertical
            main.alignment = .leading
            main.spacing = RX.Space.s3
            main.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(main)

            NSLayoutConstraint.activate([
                root.widthAnchor.constraint(equalToConstant: 580),
                root.heightAnchor.constraint(greaterThanOrEqualToConstant: 440),
                main.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
                main.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
                main.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
                main.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
                hairTop.widthAnchor.constraint(equalTo: main.widthAnchor),
                hairBot.widthAnchor.constraint(equalTo: main.widthAnchor),
                scroll.widthAnchor.constraint(equalTo: main.widthAnchor),
                scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
                footer.widthAnchor.constraint(equalTo: main.widthAnchor),
                doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
                doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                formStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
                formStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -12),
                formStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
                formStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -4),
            ])

            syntaxField.font = RXNativeFont.mono
            syntaxField.delegate = self

            view = root
            rebuild()
        }

        private func rebuild() {
            let p = parsed
            titleLabel.stringValue = p.steps.isEmpty
                ? ConfigLayout.tr("keybinding.title_shortcut", default: "Shortcut")
                : KeybindingNames.trigger(p)
            saveButton.isEnabled = p.errors.isEmpty && recordingStep == nil

            for sub in formStack.arrangedSubviews { formStack.removeArrangedSubview(sub); sub.removeFromSuperview() }

            for (index, step) in p.steps.enumerated() {
                let label = p.steps.count > 1
                    ? String(format: ConfigLayout.tr("keybinding.keys_step_format", default: "Keys · step %d"), index + 1)
                    : ConfigLayout.tr("keybinding.keys", default: "Keys")
                addField(label: label, help: nil, control: makeStepEditor(index: index, step: step, total: p.steps.count))
            }

            let addStepBtn = CallbackButton(title: ConfigLayout.tr("keybinding.action.add_step", default: "Add Step"), style: .tonal, size: .small) { [weak self] in
                self?.edit { $0.steps.append("key_k") }
            }
            addStepBtn.isEnabled = p.steps.count < 4
            addStepBtn.toolTip = ConfigLayout.tr("keybinding.help.make_sequence", default: "Make a sequence: press the first keys, release, then the next")
            formStack.addArrangedSubview(addStepBtn)

            let actionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
            for (gIdx, group) in KeybindingNames.groups.enumerated() {
                if gIdx > 0 { actionPopup.menu?.addItem(.separator()) }
                let hdr = NSMenuItem(title: KeybindingNames.groupTitle(group.title), action: nil, keyEquivalent: "")
                hdr.isEnabled = false
                actionPopup.menu?.addItem(hdr)
                for name in group.actions {
                    let item = MenuCallbackItem(title: KeybindingNames.action(name)) { [weak self] in
                        self?.edit { $0.action = name; $0.argument = nil }
                    }
                    actionPopup.menu?.addItem(item)
                    if name == p.action { actionPopup.select(item) }
                }
            }
            addField(label: ConfigLayout.tr("keybinding.field.action", default: "Action"), help: definition?.description, control: actionPopup)

            if let argControl = makeArgumentEditor(parsed: p) {
                addField(label: argControl.label, help: argControl.help, control: argControl.view)
            }

            let unconsumedBtn = CallbackCheckBox(title: ConfigLayout.tr("keybinding.toggle.unconsumed", default: "Also send the keys to the program"), isOn: p.prefixes.contains("unconsumed")) { [weak self] on in
                self?.setPrefix("unconsumed", on: on)
            }
            let performableBtn = CallbackCheckBox(title: ConfigLayout.tr("keybinding.toggle.performable", default: "Only when the action can run"), isOn: p.prefixes.contains("performable")) { [weak self] on in
                self?.setPrefix("performable", on: on)
            }
            let whenStack = NSStackView(views: [unconsumedBtn, performableBtn])
            whenStack.orientation = .vertical
            whenStack.alignment = .leading
            whenStack.spacing = 6
            addField(label: ConfigLayout.tr("keybinding.field.when", default: "When"), help: nil, control: whenStack)

            let syntaxToggle = CallbackButton(title: (showsSyntax ? "▾ " : "▸ ") + ConfigLayout.tr("keybinding.syntax", default: "Ghostty syntax")) { [weak self] in
                self?.showsSyntax.toggle()
                self?.rebuild()
            }
            syntaxToggle.isBordered = false
            syntaxToggle.bezelStyle = .inline
            syntaxToggle.font = RXNativeFont.help
            syntaxToggle.contentTintColor = RXNativeColor.inkSecondary
            formStack.addArrangedSubview(syntaxToggle)

            if showsSyntax {
                if syntaxField.currentEditor() == nil { syntaxField.stringValue = raw }
                formStack.addArrangedSubview(syntaxField)
                syntaxField.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
            }

            if !p.errors.isEmpty {
                let err = NSTextField(wrappingLabelWithString: p.errors.joined(separator: "\n"))
                err.font = RXNativeFont.help
                err.textColor = RXNativeColor.danger
                formStack.addArrangedSubview(err)
                err.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
            }
        }

        private func setPrefix(_ name: String, on: Bool) {
            edit {
                $0.prefixes.removeAll { $0 == name || $0 == "global" || $0 == "all" }
                if on { $0.prefixes.append(name) }
            }
        }

        private func addField(label: String, help: String?, control: NSView) {
            let lbl = NSTextField(labelWithString: label)
            lbl.font = RXNativeFont.bodyStrong
            lbl.textColor = RXNativeColor.ink
            lbl.alignment = .right
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.widthAnchor.constraint(equalToConstant: 110).isActive = true

            let right = NSStackView(views: [control])
            right.orientation = .vertical
            right.alignment = .leading
            right.spacing = 4
            if let help, !help.isEmpty {
                let h = NSTextField(wrappingLabelWithString: help)
                h.font = RXNativeFont.help
                h.textColor = RXNativeColor.inkSecondary
                right.addArrangedSubview(h)
                h.widthAnchor.constraint(lessThanOrEqualToConstant: 400).isActive = true
            }

            let row = NSStackView(views: [lbl, right])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = RX.Space.s3
            formStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
        }

        private func makeStepEditor(index: Int, step: String, total: Int) -> NSView {
            let (mods, key) = ConfigKeybinding.splitStep(step)
            let isRec = recordingStep == index
            let cap = KeyCapNSView(text: isRec ? ConfigLayout.tr("keybinding.press_keys", default: "Press keys…") : KeybindingNames.step(step))
            let recBtn = CallbackButton(title: isRec ? ConfigLayout.tr("action.cancel", default: "Cancel") : ConfigLayout.tr("action.record", default: "Record")) { [weak self] in
                guard let self else { return }
                if self.recordingStep == index {
                    self.stopRecording()
                } else {
                    self.startRecording(index: index)
                }
                self.rebuild()
            }
            recBtn.controlSize = .small
            recBtn.toolTip = ConfigLayout.tr("keybinding.help.press_shortcut", default: "Press the shortcut on the keyboard")

            let top = NSStackView(views: [cap, recBtn, NSView()])
            top.orientation = .horizontal
            top.alignment = .centerY
            top.spacing = RX.Space.s2
            if total > 1 {
                let rm = CallbackButton(title: "") { [weak self] in
                    self?.edit { $0.steps.remove(at: index) }
                }
                let img = RXIcon.appKitImage("minus.circle") ?? NSImage(systemSymbolName: "minus.circle", accessibilityDescription: nil)
                img?.isTemplate = true
                rm.image = img
                rm.isBordered = false
                rm.contentTintColor = RXNativeColor.inkSecondary
                rm.toolTip = ConfigLayout.tr("action.remove_step", default: "Remove Step")
                top.addArrangedSubview(rm)
            }

            let chipsWrap = ConfigChipWrapNSView()
            let chipItems: [(String, Bool, String?, () -> Void)] = KeybindingNames.modifiers.map { mod in
                ("\(mod.symbol) \(KeybindingNames.modifierName(mod.id))", mods.contains(mod.id), nil, { [weak self] in
                    self?.edit {
                        var (cur, k) = ConfigKeybinding.splitStep($0.steps[index])
                        if cur.contains(mod.id) { cur.removeAll { $0 == mod.id } } else { cur.append(mod.id) }
                        $0.steps[index] = (cur.sorted() + [k]).joined(separator: "+")
                    }
                })
            }
            chipsWrap.setChips(chipItems)
            chipsWrap.translatesAutoresizingMaskIntoConstraints = false
            chipsWrap.heightAnchor.constraint(equalToConstant: 24).isActive = true

            var keyBtnRef: NSButton?
            let keyBtn = CallbackButton(title: String(format: ConfigLayout.tr("keybinding.key_prefix", default: "Key: %@"), KeybindingNames.key(key))) { [weak self] in
                guard let self, let anchor = keyBtnRef else { return }
                let menu = NSMenu()
                for group in KeybindingNames.keyGroups {
                    let sub = NSMenu()
                    for name in group.keys {
                        sub.addItem(MenuCallbackItem(title: KeybindingNames.key(name)) { [weak self] in
                            self?.edit { $0.steps[index] = (mods.sorted() + [name]).joined(separator: "+") }
                        })
                    }
                    let parent = NSMenuItem(title: KeybindingNames.keyGroupTitle(group.title), action: nil, keyEquivalent: "")
                    parent.submenu = sub
                    menu.addItem(parent)
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height), in: anchor)
            }
            keyBtnRef = keyBtn
            keyBtn.controlSize = .small

            let bottom = NSStackView(views: [chipsWrap, keyBtn])
            bottom.orientation = .horizontal
            bottom.alignment = .centerY
            bottom.spacing = 6

            let box = NSStackView(views: [top, bottom])
            box.orientation = .vertical
            box.alignment = .leading
            box.spacing = RX.Space.s2
            return box
        }

        private func makeArgumentEditor(parsed p: ConfigKeybinding) -> (label: String, help: String?, view: NSView)? {
            guard let definition, definition.type != "none" else { return nil }
            switch definition.type {
            case "enum":
                let popup = NSPopUpButton(frame: .zero, pullsDown: false)
                if definition.allowEmpty == true {
                    let item = MenuCallbackItem(title: ConfigLayout.tr("option.default", default: "Default")) { [weak self] in
                        self?.edit { $0.argument = nil }
                    }
                    popup.menu?.addItem(item)
                    if (p.argument ?? "").isEmpty { popup.select(item) }
                }
                for opt in definition.options ?? [] {
                    let item = MenuCallbackItem(title: KeybindingNames.option(opt)) { [weak self] in
                        self?.edit { $0.argument = opt }
                    }
                    popup.menu?.addItem(item)
                    if opt == p.argument { popup.select(item) }
                }
                return (ConfigLayout.tr("keybinding.field.option", default: "Option"), nil, popup)
            case "number", "integer", "unsignedInteger":
                let label = definition.name.contains("font")
                    ? ConfigLayout.tr("keybinding.field.points", default: "Points")
                    : ConfigLayout.tr("keybinding.field.amount", default: "Amount")
                let field = NSTextField(string: p.argument ?? "")
                field.placeholderString = "1"
                field.alignment = .right
                field.font = RXNativeFont.body
                field.translatesAutoresizingMaskIntoConstraints = false
                field.widthAnchor.constraint(equalToConstant: 80).isActive = true
                let stepper = NSStepper()
                stepper.minValue = definition.type == "unsignedInteger" ? 0 : -1e9
                stepper.maxValue = 1e9
                stepper.doubleValue = Double(p.argument ?? "") ?? 0
                let holder = ArgumentFieldHolder(field: field, stepper: stepper) { [weak self] text in
                    self?.edit { $0.argument = text.isEmpty ? nil : text }
                }
                holder.attach()
                return (label, nil, holder.stack)
            default:
                let label = definition.type == "text"
                    ? ConfigLayout.tr("keybinding.field.text_to_type", default: "Text to type")
                    : ConfigLayout.tr("keybinding.field.sequence", default: "Sequence")
                let help = definition.type == "text"
                    ? ConfigLayout.tr("keybinding.help.escapes_allowed", default: "Escapes such as \\n and \\x1b are allowed.")
                    : nil
                let field = InlineTextCallbackField(
                    text: p.argument ?? "",
                    placeholder: definition.type == "text"
                        ? ConfigLayout.tr("keybinding.placeholder.text", default: "Text")
                        : ConfigLayout.tr("keybinding.placeholder.sequence", default: "Sequence")
                ) { [weak self] text in
                    self?.edit { $0.argument = text.isEmpty ? nil : text }
                }
                field.font = RXNativeFont.mono
                field.translatesAutoresizingMaskIntoConstraints = false
                field.widthAnchor.constraint(equalToConstant: 260).isActive = true
                return (label, help, field)
            }
        }

        private func startRecording(index: Int) {
            stopRecording()
            recordingStep = index
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let step = Self.recordedStep(for: event) else { return event }
                self.stopRecording()
                self.edit { if $0.steps.indices.contains(index) { $0.steps[index] = step } }
                return nil
            }
        }

        private func stopRecording() {
            recordingStep = nil
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }

        private static let specialKeys: [UInt16: String] = [
            36: "enter", 48: "tab", 49: "space", 51: "backspace", 53: "escape", 117: "delete",
            115: "home", 119: "end", 116: "page_up", 121: "page_down",
            123: "arrow_left", 124: "arrow_right", 125: "arrow_down", 126: "arrow_up",
            122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
            101: "f9", 109: "f10", 103: "f11", 111: "f12",
        ]

        private static func recordedStep(for event: NSEvent) -> String? {
            let flags = event.modifierFlags
            var mods: [String] = []
            if flags.contains(.control) { mods.append("ctrl") }
            if flags.contains(.option) { mods.append("alt") }
            if flags.contains(.shift) { mods.append("shift") }
            if flags.contains(.command) { mods.append("super") }
            let key: String
            if let special = specialKeys[event.keyCode] {
                key = special
            } else if let character = event.characters(byApplyingModifiers: [])?.lowercased(), character.unicodeScalars.count == 1 {
                key = character
            } else {
                return nil
            }
            return (mods.sorted() + [key]).joined(separator: "+")
        }

        func controlTextDidChange(_ obj: Notification) {
            if let f = obj.object as? NSTextField, f === syntaxField {
                raw = f.stringValue
                saveButton.isEnabled = parsed.errors.isEmpty && recordingStep == nil
            }
        }

        @objc private func saveTapped() {
            stopRecording()
            onSave(raw)
            onClose?()
        }
    }

    private final class FlippedBuilderDocView: NSView {
        override var isFlipped: Bool { true }
    }

    @MainActor
    private final class MenuCallbackItem: NSMenuItem {
        private let handler: () -> Void

        init(title: String, action: @escaping () -> Void) {
            handler = action
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        @available(*, unavailable)
        required init(coder _: NSCoder) { fatalError() }

        @objc private func fire() { handler() }
    }

    @MainActor
    private final class CallbackCheckBox: NSButton {
        private let handler: (Bool) -> Void

        init(title: String, isOn: Bool, action: @escaping (Bool) -> Void) {
            handler = action
            super.init(frame: .zero)
            setButtonType(.switch)
            self.title = title
            state = isOn ? .on : .off
            font = RXNativeFont.body
            target = self
            self.action = #selector(toggled)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        @objc private func toggled() { handler(state == .on) }
    }

    @MainActor
    private final class InlineTextCallbackField: NSTextField, NSTextFieldDelegate {
        private let onText: (String) -> Void

        init(text: String, placeholder: String, onText: @escaping (String) -> Void) {
            self.onText = onText
            super.init(frame: .zero)
            stringValue = text
            placeholderString = placeholder
            delegate = self
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func controlTextDidChange(_: Notification) { onText(stringValue) }
    }

    @MainActor
    private final class ArgumentFieldHolder: NSObject, NSTextFieldDelegate {
        let field: NSTextField
        let stepper: NSStepper
        let stack: NSStackView
        private let onText: (String) -> Void

        init(field: NSTextField, stepper: NSStepper, onText: @escaping (String) -> Void) {
            self.field = field
            self.stepper = stepper
            self.onText = onText
            stack = NSStackView(views: [field, stepper])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = RX.Space.s1
        }

        func attach() {
            field.delegate = self
            stepper.target = self
            stepper.action = #selector(stepped)
        }

        @objc private func stepped() {
            let text = formatNumericStep(stepper.doubleValue)
            field.stringValue = text
            onText(text)
        }

        func controlTextDidChange(_: Notification) {
            onText(field.stringValue)
        }
    }
#else

    // MARK: - iOS UIKit Implementation

    private struct ConfigKeybindingListIOSBridge: UIViewRepresentable {
        let model: ConfigEditorModel
        let revision: Int

        func makeUIView(context _: Context) -> ConfigKeybindingListUIView {
            ConfigKeybindingListUIView(model: model)
        }

        func updateUIView(_ uiView: ConfigKeybindingListUIView, context _: Context) {
            uiView.configure(revision: revision)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: ConfigKeybindingListUIView, context _: Context) -> CGSize? {
            let width = max(260, proposal.width ?? 360)
            guard width.isFinite else { return nil }
            let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
            let fitted = uiView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            return CGSize(width: width, height: max(90, fitted.height))
        }
    }

    @MainActor
    final class ConfigKeybindingListUIView: UIView, UISearchBarDelegate {
        private let model: ConfigEditorModel
        private var filter = ""
        private var lastSig = ""

        private let searchBar = UISearchBar()
        private let restoreButton = UIButton(type: .system)
        private let addButton = UIButton(type: .system)
        private let groupsStack = UIStackView()
        private let hiddenNote = UILabel()

        init(model: ConfigEditorModel) {
            self.model = model
            super.init(frame: .zero)
            setupUI()
            rebuild(force: true)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        private func setupUI() {
            searchBar.searchBarStyle = .minimal
            searchBar.placeholder = ConfigLayout.tr("search.shortcuts", default: "Search shortcuts")
            searchBar.delegate = self

            var restoreCfg = UIButton.Configuration.gray()
            restoreCfg.title = ConfigLayout.tr("action.restore_defaults", default: "Restore Defaults…")
            restoreCfg.buttonSize = .small
            restoreButton.configuration = restoreCfg
            restoreButton.addTarget(self, action: #selector(restoreTapped), for: .touchUpInside)

            var addCfg = UIButton.Configuration.filled()
            addCfg.title = ConfigLayout.tr("action.add_shortcut", default: "Add Shortcut")
            addCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            addCfg.imagePadding = 4
            addCfg.buttonSize = .small
            addCfg.baseBackgroundColor = RXNativeColor.accentSolid
            addCfg.baseForegroundColor = RXNativeColor.onAccent
            addButton.configuration = addCfg
            addButton.addTarget(self, action: #selector(addTapped), for: .touchUpInside)

            let actions = UIStackView(arrangedSubviews: [restoreButton, addButton, UIView()])
            actions.axis = .horizontal
            actions.spacing = RX.Space.s2

            groupsStack.axis = .vertical
            groupsStack.spacing = RX.Space.s4

            hiddenNote.font = RXNativeFont.help
            hiddenNote.textColor = RXNativeColor.inkSecondary
            hiddenNote.numberOfLines = 0
            hiddenNote.isHidden = true

            let root = UIStackView(arrangedSubviews: [searchBar, actions, groupsStack, hiddenNote])
            root.axis = .vertical
            root.spacing = RX.Space.s3
            root.translatesAutoresizingMaskIntoConstraints = false
            addSubview(root)

            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: leadingAnchor),
                root.trailingAnchor.constraint(equalTo: trailingAnchor),
                root.topAnchor.constraint(equalTo: topAnchor),
                root.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        func configure(revision _: Int) { rebuild(force: false) }

        private func rebuild(force: Bool) {
            let entries = model.document.values("keybind")
            let hasOverrides = model.document.overrides["keybind"] != nil
            restoreButton.isEnabled = hasOverrides
            let sig = "\(filter)|\(hasOverrides)|" + entries.joined(separator: "\u{1F}")
            guard force || sig != lastSig else { return }
            lastSig = sig

            for sub in groupsStack.arrangedSubviews { groupsStack.removeArrangedSubview(sub); sub.removeFromSuperview() }

            let listing = KeybindingListing(entries: entries, filter: filter)
            for group in KeybindingNames.groups.map(\.title) + ["Other"] {
                let members = listing.visible.filter { KeybindingNames.group(of: $0.binding.action) == group }
                guard !members.isEmpty else { continue }

                let cap = UILabel()
                cap.text = KeybindingNames.groupTitle(group).uppercased()
                cap.font = .systemFont(ofSize: 11, weight: .semibold)
                cap.textColor = RXNativeColor.inkSecondary

                let card = UIView()
                card.backgroundColor = .secondarySystemGroupedBackground
                card.layer.cornerRadius = 14
                card.layer.cornerCurve = .continuous

                let rowsStack = UIStackView()
                rowsStack.axis = .vertical
                rowsStack.spacing = 0
                rowsStack.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(rowsStack)
                NSLayoutConstraint.activate([
                    rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
                    rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
                    rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
                    rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                ])

                for (pos, member) in members.enumerated() {
                    if pos > 0 {
                        let sep = UIView()
                        sep.backgroundColor = RXNativeColor.hairline
                        sep.translatesAutoresizingMaskIntoConstraints = false
                        sep.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true
                        rowsStack.addArrangedSubview(sep)
                    }
                    rowsStack.addArrangedSubview(makeRow(index: member.index, raw: entries[member.index], binding: member.binding, duplicate: listing.repeated.contains(member.binding.canonical)))
                }

                let box = UIStackView(arrangedSubviews: [cap, card])
                box.axis = .vertical
                box.spacing = 6
                groupsStack.addArrangedSubview(box)
            }

            if listing.hiddenCount > 0 {
                hiddenNote.text = String(format: ConfigLayout.tr("keybinding.help.hidden_count", default: "%d of Ghostty's shortcuts are for windows, tabs and splits, which Tamio manages itself; they are not shown."), listing.hiddenCount)
                hiddenNote.isHidden = false
            } else {
                hiddenNote.isHidden = true
            }
            invalidateIntrinsicContentSize()
        }

        private func makeRow(index: Int, raw: String, binding: ConfigKeybinding, duplicate: Bool) -> UIView {
            let keysRow = UIStackView()
            keysRow.axis = .horizontal
            keysRow.alignment = .center
            keysRow.spacing = 4
            for (offset, step) in binding.steps.enumerated() {
                if offset > 0 {
                    let thenLbl = UILabel()
                    thenLbl.text = ConfigLayout.tr("keybinding.then", default: "then")
                    thenLbl.font = RXNativeFont.help
                    thenLbl.textColor = RXNativeColor.inkSecondary
                    keysRow.addArrangedSubview(thenLbl)
                }
                keysRow.addArrangedSubview(KeyCapUIView(text: KeybindingNames.step(step)))
            }
            keysRow.addArrangedSubview(UIView())

            let editBtn = UIButton(type: .system, primaryAction: UIAction(title: ConfigLayout.tr("action.edit", default: "Edit")) { [weak self] _ in
                self?.presentBuilder(editIndex: index, initialRaw: raw)
            })
            editBtn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            let delBtn = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "trash")) { [weak self] _ in
                guard let self else { return }
                let entries = self.model.document.values("keybind")
                self.model.edit { $0.set("keybind", entries.enumerated().filter { $0.offset != index }.map(\.element)) }
                self.rebuild(force: true)
            })
            delBtn.tintColor = RXNativeColor.inkSecondary

            keysRow.addArrangedSubview(editBtn)
            keysRow.addArrangedSubview(delBtn)

            let summaryLbl = UILabel()
            summaryLbl.text = KeybindingNames.summary(binding)
            summaryLbl.font = RXNativeFont.body
            summaryLbl.textColor = RXNativeColor.ink
            summaryLbl.numberOfLines = 0

            let stack = UIStackView(arrangedSubviews: [keysRow, summaryLbl])
            stack.axis = .vertical
            stack.spacing = 4
            stack.isLayoutMarginsRelativeArrangement = true
            stack.layoutMargins = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)

            if duplicate {
                let dup = UILabel()
                dup.text = ConfigLayout.tr("keybinding.duplicate_warning", default: "Same keys as another shortcut")
                dup.font = .systemFont(ofSize: 11, weight: .semibold)
                dup.textColor = RXNativeColor.warning
                dup.numberOfLines = 0
                stack.addArrangedSubview(dup)
            }
            if !binding.errors.isEmpty {
                let err = UILabel()
                err.text = binding.errors.joined(separator: "; ")
                err.font = RXNativeFont.help
                err.textColor = RXNativeColor.danger
                err.numberOfLines = 0
                stack.addArrangedSubview(err)
            }
            return stack
        }

        private func presentBuilder(editIndex: Int?, initialRaw: String) {
            guard let hostVC = nearestViewController() else { return }
            let builder = ConfigKeybindingBuilderIOSController(raw: initialRaw) { [weak self] updatedRaw in
                guard let self else { return }
                self.model.edit { document in
                    var values = document.values("keybind")
                    if let editIndex, values.indices.contains(editIndex) {
                        values[editIndex] = updatedRaw
                    } else {
                        values.append(updatedRaw)
                    }
                    document.set("keybind", values)
                }
                self.rebuild(force: true)
            }
            let nav = UINavigationController(rootViewController: builder)
            hostVC.present(nav, animated: true)
        }

        @objc private func addTapped() {
            presentBuilder(editIndex: nil, initialRaw: ConfigKeybinding().rendered)
        }

        @objc private func restoreTapped() {
            guard let hostVC = nearestViewController() else { return }
            let alert = UIAlertController(
                title: ConfigLayout.tr("dialog.restore_shortcuts.title", default: "Restore the default shortcuts?"),
                message: nil,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: ConfigLayout.tr("action.cancel", default: "Cancel"), style: .cancel))
            alert.addAction(UIAlertAction(title: ConfigLayout.tr("action.restore", default: "Restore"), style: .destructive) { [weak self] _ in
                self?.model.reset("keybind")
                self?.rebuild(force: true)
            })
            hostVC.present(alert, animated: true)
        }

        func searchBar(_: UISearchBar, textDidChange searchText: String) {
            filter = searchText
            rebuild(force: true)
        }

        private func nearestViewController() -> UIViewController? {
            var r: UIResponder? = next
            while let cur = r {
                if let vc = cur as? UIViewController { return vc }
                r = cur.next
            }
            return nil
        }
    }

    @MainActor
    private final class KeyCapUIView: UIView {
        init(text: String) {
            super.init(frame: .zero)
            backgroundColor = RXNativeColor.surfaceSunken
            layer.cornerRadius = 5
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.75
            layer.borderColor = RXNativeColor.hairline.cgColor
            let label = UILabel()
            label.text = text
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = RXNativeColor.ink
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(greaterThanOrEqualToConstant: 26),
                heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }
    }

    private struct ConfigKeybindingBuilderIOSBridge: UIViewControllerRepresentable {
        @Binding var raw: String
        let save: () -> Void

        func makeUIViewController(context _: Context) -> UINavigationController {
            UINavigationController(rootViewController: ConfigKeybindingBuilderIOSController(raw: raw) { updated in
                raw = updated
                save()
            })
        }

        func updateUIViewController(_: UINavigationController, context _: Context) {}
    }

    @MainActor
    private final class ConfigKeybindingBuilderIOSController: UIViewController {
        private var raw: String
        private let onSave: (String) -> Void
        private var showsSyntax = false
        private let stack = UIStackView()
        private let syntaxField = UITextField()

        init(raw: String, onSave: @escaping (String) -> Void) {
            self.raw = raw
            self.onSave = onSave
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        private var parsed: ConfigKeybinding { ConfigKeybinding(raw) }
        private var definition: ConfigAction? { ConfigKeybindingCatalog.shared.actions.first { $0.name == parsed.action } }

        private func edit(_ mutation: (inout ConfigKeybinding) -> Void) {
            var next = parsed
            mutation(&next)
            raw = next.rendered
            rebuild()
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemGroupedBackground
            navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))
            navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(saveTapped))

            let scroll = UIScrollView()
            scroll.applySoftTopEdgeEffect()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            stack.axis = .vertical
            stack.spacing = RX.Space.s4
            stack.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)
            view.addSubview(scroll)

            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            ])

            syntaxField.font = RXNativeFont.mono
            syntaxField.borderStyle = .roundedRect
            syntaxField.autocapitalizationType = .none
            syntaxField.autocorrectionType = .no
            syntaxField.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.raw = self.syntaxField.text ?? ""
                self.navigationItem.rightBarButtonItem?.isEnabled = self.parsed.errors.isEmpty
            }, for: .editingChanged)

            rebuild()
        }

        private func rebuild() {
            let p = parsed
            title = p.steps.isEmpty
                ? ConfigLayout.tr("keybinding.title_shortcut", default: "Shortcut")
                : KeybindingNames.trigger(p)
            navigationItem.rightBarButtonItem?.isEnabled = p.errors.isEmpty

            for sub in stack.arrangedSubviews { stack.removeArrangedSubview(sub); sub.removeFromSuperview() }

            for (index, step) in p.steps.enumerated() {
                let (mods, key) = ConfigKeybinding.splitStep(step)
                let label = p.steps.count > 1
                    ? String(format: ConfigLayout.tr("keybinding.keys_step_format", default: "Keys · step %d"), index + 1)
                    : ConfigLayout.tr("keybinding.keys", default: "Keys")
                let cap = KeyCapUIView(text: KeybindingNames.step(step))
                let head = UIStackView(arrangedSubviews: [cap, UIView()])
                head.axis = .horizontal
                head.alignment = .center
                if p.steps.count > 1 {
                    let rm = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                        self?.edit { $0.steps.remove(at: index) }
                    })
                    rm.tintColor = RXNativeColor.inkSecondary
                    head.addArrangedSubview(rm)
                }
                let chips = ConfigChipWrapUIView()
                chips.setChips(KeybindingNames.modifiers.map { mod in
                    ("\(mod.symbol) \(KeybindingNames.modifierName(mod.id))", mods.contains(mod.id), { [weak self] in
                        self?.edit {
                            var (cur, k) = ConfigKeybinding.splitStep($0.steps[index])
                            if cur.contains(mod.id) { cur.removeAll { $0 == mod.id } } else { cur.append(mod.id) }
                            $0.steps[index] = (cur.sorted() + [k]).joined(separator: "+")
                        }
                    })
                })
                chips.translatesAutoresizingMaskIntoConstraints = false
                chips.heightAnchor.constraint(equalToConstant: max(30, chips.requiredHeight(forWidth: 320))).isActive = true

                var kCfg = UIButton.Configuration.gray()
                kCfg.title = String(format: ConfigLayout.tr("keybinding.key_prefix", default: "Key: %@"), KeybindingNames.key(key))
                kCfg.buttonSize = .small
                let keyBtn = UIButton(configuration: kCfg)
                keyBtn.showsMenuAsPrimaryAction = true
                keyBtn.menu = UIMenu(children: KeybindingNames.keyGroups.map { group in
                    UIMenu(title: KeybindingNames.keyGroupTitle(group.title), children: group.keys.map { name in
                        UIAction(title: KeybindingNames.key(name)) { [weak self] _ in
                            self?.edit { $0.steps[index] = (mods.sorted() + [name]).joined(separator: "+") }
                        }
                    })
                })

                let box = UIStackView(arrangedSubviews: [head, chips, keyBtn])
                box.axis = .vertical
                box.alignment = .leading
                box.spacing = 8
                addSection(title: label, view: box)
            }

            if p.steps.count < 4 {
                var aCfg = UIButton.Configuration.plain()
                aCfg.title = ConfigLayout.tr("keybinding.action.add_step", default: "Add Step")
                aCfg.image = UIImage(systemName: "plus")
                aCfg.buttonSize = .small
                stack.addArrangedSubview(UIButton(configuration: aCfg, primaryAction: UIAction { [weak self] _ in
                    self?.edit { $0.steps.append("key_k") }
                }))
            }

            var actCfg = UIButton.Configuration.gray()
            actCfg.title = KeybindingNames.action(p.action)
            actCfg.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
            actCfg.imagePlacement = .trailing
            actCfg.imagePadding = 6
            let actionBtn = UIButton(configuration: actCfg)
            actionBtn.showsMenuAsPrimaryAction = true
            actionBtn.menu = UIMenu(children: KeybindingNames.groups.map { group in
                UIMenu(title: KeybindingNames.groupTitle(group.title), children: group.actions.map { name in
                    UIAction(title: KeybindingNames.action(name), state: name == p.action ? .on : .off) { [weak self] _ in
                        self?.edit { $0.action = name; $0.argument = nil }
                    }
                })
            })
            addSection(title: ConfigLayout.tr("keybinding.field.action", default: "Action"), help: definition?.description, view: actionBtn)

            if let definition, definition.type != "none" {
                switch definition.type {
                case "enum":
                    var oCfg = UIButton.Configuration.gray()
                    oCfg.title = (p.argument ?? "").isEmpty ? ConfigLayout.tr("option.default", default: "Default") : KeybindingNames.option(p.argument ?? "")
                    let optBtn = UIButton(configuration: oCfg)
                    optBtn.showsMenuAsPrimaryAction = true
                    var actions: [UIAction] = []
                    if definition.allowEmpty == true {
                        actions.append(UIAction(title: ConfigLayout.tr("option.default", default: "Default")) { [weak self] _ in self?.edit { $0.argument = nil } })
                    }
                    actions.append(contentsOf: (definition.options ?? []).map { opt in
                        UIAction(title: KeybindingNames.option(opt), state: opt == p.argument ? .on : .off) { [weak self] _ in
                            self?.edit { $0.argument = opt }
                        }
                    })
                    optBtn.menu = UIMenu(children: actions)
                    addSection(title: ConfigLayout.tr("keybinding.field.option", default: "Option"), view: optBtn)
                default:
                    let field = UITextField()
                    field.text = p.argument ?? ""
                    field.font = definition.type == "text" ? RXNativeFont.mono : RXNativeFont.body
                    field.borderStyle = .roundedRect
                    field.autocapitalizationType = .none
                    field.autocorrectionType = .no
                    field.addAction(UIAction { [weak self, weak field] _ in
                        let v = field?.text ?? ""
                        self?.edit { $0.argument = v.isEmpty ? nil : v }
                    }, for: .editingChanged)
                    addSection(
                        title: definition.type == "text" ? ConfigLayout.tr("keybinding.field.text_to_type", default: "Text to type") : ConfigLayout.tr("keybinding.field.amount", default: "Amount"),
                        help: definition.type == "text" ? ConfigLayout.tr("keybinding.help.escapes_allowed", default: "Escapes such as \\n and \\x1b are allowed.") : nil,
                        view: field
                    )
                }
            }

            let whenStack = UIStackView(arrangedSubviews: [
                makeSwitchRow(title: ConfigLayout.tr("keybinding.toggle.unconsumed", default: "Also send the keys to the program"), isOn: p.prefixes.contains("unconsumed")) { [weak self] on in
                    self?.setPrefix("unconsumed", on: on)
                },
                makeSwitchRow(title: ConfigLayout.tr("keybinding.toggle.performable", default: "Only when the action can run"), isOn: p.prefixes.contains("performable")) { [weak self] on in
                    self?.setPrefix("performable", on: on)
                },
            ])
            whenStack.axis = .vertical
            whenStack.spacing = 8
            addSection(title: ConfigLayout.tr("keybinding.field.when", default: "When"), view: whenStack)

            let syntaxBtn = UIButton(type: .system, primaryAction: UIAction(title: (showsSyntax ? "▾ " : "▸ ") + ConfigLayout.tr("keybinding.syntax", default: "Ghostty syntax")) { [weak self] _ in
                self?.showsSyntax.toggle()
                self?.rebuild()
            })
            stack.addArrangedSubview(syntaxBtn)
            if showsSyntax {
                if !syntaxField.isFirstResponder { syntaxField.text = raw }
                stack.addArrangedSubview(syntaxField)
            }
            if !p.errors.isEmpty {
                let err = UILabel()
                err.text = p.errors.joined(separator: "\n")
                err.font = RXNativeFont.help
                err.textColor = RXNativeColor.danger
                err.numberOfLines = 0
                stack.addArrangedSubview(err)
            }
        }

        private func setPrefix(_ name: String, on: Bool) {
            edit {
                $0.prefixes.removeAll { $0 == name || $0 == "global" || $0 == "all" }
                if on { $0.prefixes.append(name) }
            }
        }

        private func addSection(title: String, help: String? = nil, view: UIView) {
            let lbl = UILabel()
            lbl.text = title.uppercased()
            lbl.font = .systemFont(ofSize: 11, weight: .semibold)
            lbl.textColor = RXNativeColor.inkSecondary
            let box = UIStackView(arrangedSubviews: [lbl, view])
            box.axis = .vertical
            box.spacing = 6
            if let help, !help.isEmpty {
                let h = UILabel()
                h.text = help
                h.font = RXNativeFont.help
                h.textColor = RXNativeColor.inkSecondary
                h.numberOfLines = 0
                box.addArrangedSubview(h)
            }
            stack.addArrangedSubview(box)
        }

        private func makeSwitchRow(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> UIView {
            let lbl = UILabel()
            lbl.text = title
            lbl.font = RXNativeFont.body
            lbl.textColor = RXNativeColor.ink
            lbl.numberOfLines = 0
            let sw = UISwitch()
            sw.isOn = isOn
            sw.onTintColor = RXNativeColor.accent
            sw.addAction(UIAction { [weak sw] _ in onToggle(sw?.isOn ?? false) }, for: .valueChanged)
            sw.setContentHuggingPriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [lbl, sw])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 8
            return row
        }

        @objc private func cancelTapped() { dismiss(animated: true) }

        @objc private func saveTapped() {
            onSave(raw)
            dismiss(animated: true)
        }
    }
#endif
