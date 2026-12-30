//
//  SnippetEditorSheet.swift
//  Tamio (macOS)
//
//  Pure AppKit snippet editor sheet:
//  - Name, Group, 24-symbol SF Symbol grid (optional full SymbolPicker sheet),
//    terminal-styled `NSTextView` command editor, Comment, Delete / Cancel / Save.
//

import AppKit
import SwiftUI
import SymbolPicker
import TamioDesign
import TamioModule

/// SF Symbols offered in the editor's icon grid.
let snippetSymbolChoices = [
    "terminal", "chevron.left.forwardslash.chevron.right", "arrow.clockwise", "power",
    "trash", "externaldrive", "cpu", "memorychip", "network", "globe", "lock", "key",
    "shippingbox", "hammer", "wrench.and.screwdriver", "doc.text", "folder", "clock",
    "bolt", "flame", "ladybug", "chart.bar", "server.rack", "magnifyingglass",
]

struct SnippetEditorSheet: View {
    let snippet: RDSnippet.ID?
    let onClose: () -> Void

    var body: some View {
        SnippetEditorBridge(snippet: snippet, onClose: onClose)
            .frame(width: 560, height: 470)
    }
}

private struct SnippetEditorBridge: NSViewControllerRepresentable {
    let snippet: RDSnippet.ID?
    let onClose: () -> Void

    func makeNSViewController(context _: Context) -> SnippetEditorViewController {
        SnippetEditorViewController(snippetID: snippet, onClose: onClose)
    }

    func updateNSViewController(_: SnippetEditorViewController, context _: Context) {}
}

// MARK: - Pure AppKit Editor View Controller

@MainActor
final class SnippetEditorViewController: NSViewController, NSTextFieldDelegate {
    private let store = TamioStore.shared
    private let snippetID: RDSnippet.ID?
    private let onClose: (() -> Void)?

    private var selectedSymbol = "terminal"
    private var symbolButtons: [String: NSButton] = [:]

    private let titleLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField()
    private let groupField = NSTextField()
    private let symbolGrid = NSStackView()
    private let codeTextView = NSTextView()
    private let commentField = NSTextField()
    private let saveButton = RXNativeButton(title: "", style: .primary)

    init(snippetID: RDSnippet.ID?, onClose: (() -> Void)? = nil) {
        self.snippetID = snippetID
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 470))
        view = root
        setupForm()
        loadInitialValues()
        rebuildSymbolGrid()
        refreshSaveState()
    }

    private func setupForm() {
        titleLabel.font = RXNativeFont.sheetTitle
        titleLabel.textColor = RXNativeColor.ink

        nameField.placeholderString = String(localized: "Restart nginx")
        nameField.delegate = self

        groupField.placeholderString = String(localized: "Default")

        let topRow = NSStackView(views: [
            makeLabeled(String(localized: "Name"), view: nameField),
            makeLabeled(String(localized: "Group"), view: groupField),
        ])
        topRow.orientation = .horizontal
        topRow.distribution = .fillEqually
        topRow.spacing = 12

        symbolGrid.orientation = .vertical
        symbolGrid.spacing = 4
        symbolGrid.alignment = .leading

        let moreBtn = RXNativeButton(title: String(localized: "More Symbols…"), style: .tonal, size: .small, target: self, action: #selector(onMoreSymbols))

        let codeScroll = NSScrollView()
        codeScroll.hasVerticalScroller = true
        codeScroll.borderType = .noBorder
        codeScroll.wantsLayer = true
        codeScroll.layer?.cornerRadius = 8
        codeScroll.layer?.backgroundColor = NSColor(srgbRed: 0.086, green: 0.090, blue: 0.102, alpha: 1).cgColor
        codeScroll.translatesAutoresizingMaskIntoConstraints = false
        codeScroll.heightAnchor.constraint(equalToConstant: 155).isActive = true

        codeTextView.isRichText = false
        codeTextView.isAutomaticQuoteSubstitutionEnabled = false
        codeTextView.isAutomaticDashSubstitutionEnabled = false
        codeTextView.isAutomaticSpellingCorrectionEnabled = false
        codeTextView.font = RXNativeFont.mono
        codeTextView.textColor = NSColor(srgbRed: 0.902, green: 0.906, blue: 0.918, alpha: 1)
        codeTextView.backgroundColor = NSColor(srgbRed: 0.086, green: 0.090, blue: 0.102, alpha: 1)
        codeTextView.insertionPointColor = NSColor(srgbRed: 0.66, green: 0.65, blue: 1.0, alpha: 1)
        codeTextView.textContainerInset = NSSize(width: 8, height: 8)
        codeTextView.isVerticallyResizable = true
        codeTextView.isHorizontallyResizable = false
        codeTextView.autoresizingMask = [.width]
        codeScroll.documentView = codeTextView

        commentField.placeholderString = String(localized: "Optional")

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8

        if snippetID != nil {
            let delBtn = RXNativeButton(title: String(localized: "Delete…"), style: .destructive, target: self, action: #selector(onDelete))
            footer.addArrangedSubview(delBtn)
        }
        footer.addArrangedSubview(NSView())

        let cancelBtn = RXNativeButton(title: String(localized: "Cancel"), style: .secondary, target: self, action: #selector(onCancel))
        cancelBtn.keyEquivalent = "\u{1b}"
        saveButton.title = snippetID == nil ? String(localized: "Create") : String(localized: "Save")
        saveButton.target = self
        saveButton.action = #selector(onSave)
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = [.command]
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(saveButton)

        let stack = NSStackView(views: [
            titleLabel,
            topRow,
            makeLabeled(String(localized: "Icon"), view: symbolGrid),
            moreBtn,
            makeLabeled(String(localized: "Command"), view: codeScroll),
            makeLabeled(String(localized: "Comment"), view: commentField),
            footer,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            symbolGrid.widthAnchor.constraint(equalTo: stack.widthAnchor),
            codeScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private func makeLabeled(_ title: String, view control: NSView) -> NSView {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = RXNativeFont.caption
        lbl.textColor = RXNativeColor.inkSecondary
        let stack = NSStackView(views: [lbl, control])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        control.translatesAutoresizingMaskIntoConstraints = false
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func loadInitialValues() {
        titleLabel.stringValue = snippetID == nil ? String(localized: "New Snippet") : String(localized: "Edit Snippet")
        if let snippetID {
            let read = store.snippetGroup[snippetID]
            nameField.stringValue = read.name
            groupField.stringValue = read.group
            codeTextView.string = read.code
            commentField.stringValue = read.comment
            selectedSymbol = read.getSFAvatar()
        } else {
            codeTextView.string = "#!/bin/bash\n"
        }
    }

    private var currentChoices: [String] {
        snippetSymbolChoices.contains(selectedSymbol)
            ? snippetSymbolChoices
            : [selectedSymbol] + snippetSymbolChoices.dropLast()
    }

    private func rebuildSymbolGrid() {
        symbolGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        symbolButtons.removeAll()

        let choices = currentChoices
        for rowStart in stride(from: 0, to: choices.count, by: 12) {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 4
            for idx in rowStart ..< min(rowStart + 12, choices.count) {
                let sym = choices[idx]
                let btn = NSButton(frame: .zero)
                btn.isBordered = false
                btn.wantsLayer = true
                btn.layer?.cornerRadius = 6
                btn.image = NSImage(systemSymbolName: sym, accessibilityDescription: sym)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
                btn.toolTip = sym
                btn.identifier = NSUserInterfaceItemIdentifier(sym)
                btn.target = self
                btn.action = #selector(onSymbolPicked(_:))
                btn.translatesAutoresizingMaskIntoConstraints = false
                btn.heightAnchor.constraint(equalToConstant: 28).isActive = true
                row.addArrangedSubview(btn)
                symbolButtons[sym] = btn
            }
            symbolGrid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: symbolGrid.widthAnchor).isActive = true
        }
        updateSymbolSelection()
    }

    private func updateSymbolSelection() {
        for (sym, btn) in symbolButtons {
            let active = (sym == selectedSymbol)
            btn.layer?.backgroundColor = active ? RXNativeColor.accentSolid.cgColor : NSColor.clear.cgColor
            btn.contentTintColor = active ? .white : RXNativeColor.inkSecondary
        }
    }

    private func refreshSaveState() {
        saveButton.isEnabled = !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func controlTextDidChange(_: Notification) { refreshSaveState() }

    @objc private func onSymbolPicked(_ sender: NSButton) {
        guard let sym = sender.identifier?.rawValue else { return }
        selectedSymbol = sym
        updateSymbolSelection()
    }

    @objc private func onMoreSymbols() {
        let binding = Binding<String>(
            get: { [weak self] in self?.selectedSymbol ?? "terminal" },
            set: { [weak self] newValue in
                guard let self else { return }
                self.selectedSymbol = newValue
                self.rebuildSymbolGrid()
            }
        )
        presentAsSheet(NSHostingController(rootView: SymbolPicker(symbol: binding)))
    }

    @objc private func onDelete() {
        guard let snippetID else { return }
        SnippetActions.delete(snippetID)
        closeSheet()
    }

    @objc private func onCancel() { closeSheet() }

    @objc private func onSave() {
        var target = snippetID.map { store.snippetGroup[$0] } ?? RDSnippet(name: "", group: "", code: "", comment: "")
        target.name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        target.group = groupField.stringValue
        target.code = codeTextView.string
        target.comment = commentField.stringValue
        target.setSFAvatar(sfSymbol: selectedSymbol)
        store.snippetGroup.insert(target)
        closeSheet()
    }

    private func closeSheet() {
        if let onClose {
            onClose()
        } else {
            dismiss(nil)
        }
    }
}
