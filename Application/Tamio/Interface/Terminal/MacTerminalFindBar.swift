//
//  MacTerminalFindBar.swift
//  Tamio (macOS)
//
//  Terminal Find bar driving Ghostty's native `start_search`, `search:`,
//  `navigate_search:next`, `navigate_search:previous`, and `end_search` binding
//  actions. Rendered as a pure AppKit `NSVisualEffectView` dock with live match
//  count and recent query pills; a thin `NSViewRepresentable` bridge keeps
//  callers in `TerminalPage.swift` unchanged.
//

import AppKit
import Combine
import SwiftUI
import TamioDesign
import TamioTerminal

@MainActor
final class TerminalFindState: ObservableObject {
    @Published var isPresented = false
    @Published var query = ""
    @Published private(set) var matchCount = 0
    @Published private(set) var recentQueries: [String] = []

    private static let historyKey = "sb.moe.tamio.terminal.findHistory"
    private static let maxHistory = 8

    init() {
        recentQueries = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
    }

    func present(on terminal: TamioTerminalView) {
        isPresented = true
        _ = terminal.performBindingAction("start_search")
        if !query.isEmpty {
            applyQuery(on: terminal)
        }
    }

    func dismiss(on terminal: TamioTerminalView) {
        isPresented = false
        _ = terminal.performBindingAction("end_search")
    }

    func applyQuery(on terminal: TamioTerminalView) {
        let trimmed = query.trimmingCharacters(in: .newlines)
        if trimmed.isEmpty {
            matchCount = 0
            _ = terminal.performBindingAction("search:")
            return
        }
        _ = terminal.performBindingAction("search:\(trimmed)")
        recountMatches(needle: trimmed, in: terminal.readTranscript())
        recordHistory(trimmed)
    }

    func next(on terminal: TamioTerminalView) {
        guard !query.isEmpty else { return }
        _ = terminal.performBindingAction("navigate_search:next")
    }

    func previous(on terminal: TamioTerminalView) {
        guard !query.isEmpty else { return }
        _ = terminal.performBindingAction("navigate_search:previous")
    }

    private func recountMatches(needle: String, in haystack: String) {
        let lowerNeedle = needle.lowercased()
        let lowerHaystack = haystack.lowercased()
        var count = 0
        var searchRange = lowerHaystack.startIndex ..< lowerHaystack.endIndex
        while let found = lowerHaystack.range(of: lowerNeedle, range: searchRange) {
            count += 1
            searchRange = found.upperBound ..< lowerHaystack.endIndex
            if count >= 999 { break }
        }
        matchCount = count
    }

    private func recordHistory(_ term: String) {
        var next = recentQueries.filter { $0 != term }
        next.insert(term, at: 0)
        if next.count > Self.maxHistory { next = Array(next.prefix(Self.maxHistory)) }
        recentQueries = next
        UserDefaults.standard.set(next, forKey: Self.historyKey)
    }
}

struct MacTerminalFindBar: View {
    @ObservedObject var state: TerminalFindState
    let terminal: TamioTerminalView

    var body: some View {
        TerminalFindBarBridge(state: state, terminal: terminal)
            .fixedSize()
    }
}

private struct TerminalFindBarBridge: NSViewRepresentable {
    let state: TerminalFindState
    let terminal: TamioTerminalView

    func makeNSView(context _: Context) -> TerminalFindBarView {
        let view = TerminalFindBarView(state: state, terminal: terminal)
        view.focusField()
        return view
    }

    func updateNSView(_ nsView: TerminalFindBarView, context _: Context) {
        nsView.update(state: state, terminal: terminal)
    }
}

@MainActor
private final class TerminalFindBarView: NSView, NSTextFieldDelegate {
    private var state: TerminalFindState
    private var terminal: TamioTerminalView
    private var cancellables = Set<AnyCancellable>()
    private var isUpdatingFromModel = false

    private let outerStack = NSStackView()
    private let dock = NSVisualEffectView()
    private let field = NSTextField()
    private let countLabel = NSTextField(labelWithString: "")
    private let clearBtn = NSButton()
    private let prevBtn = NSButton()
    private let nextBtn = NSButton()
    private let closeBtn = NSButton()
    private let historyStack = NSStackView()

    init(state: TerminalFindState, terminal: TamioTerminalView) {
        self.state = state
        self.terminal = terminal
        super.init(frame: .zero)
        setupUI()
        bind()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        outerStack.fittingSize
    }

    func update(state: TerminalFindState, terminal: TamioTerminalView) {
        self.terminal = terminal
        if self.state !== state {
            self.state = state
            bind()
        }
        refresh()
    }

    func focusField() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self.field)
        }
    }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false

        outerStack.orientation = .vertical
        outerStack.alignment = .trailing
        outerStack.spacing = 6
        outerStack.translatesAutoresizingMaskIntoConstraints = false

        dock.material = .popover
        dock.blendingMode = .withinWindow
        dock.state = .active
        dock.wantsLayer = true
        dock.layer?.cornerRadius = 10
        dock.layer?.cornerCurve = .continuous
        dock.layer?.borderWidth = 0.75
        dock.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        dock.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.18)
            s.shadowBlurRadius = 8
            s.shadowOffset = NSSize(width: 0, height: -3)
            return s
        }()
        dock.translatesAutoresizingMaskIntoConstraints = false

        let searchIcon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        searchIcon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        searchIcon.contentTintColor = RXNativeColor.inkSecondary

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = String(localized: "Find in terminal")
        field.font = NSFont.systemFont(ofSize: 13)
        field.textColor = RXNativeColor.ink
        field.delegate = self
        field.target = self
        field.action = #selector(submitNext)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 210).isActive = true

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

        configureIconButton(clearBtn, symbol: "xmark.circle.fill", size: 12, help: String(localized: "Clear"), action: #selector(clearQuery))
        clearBtn.contentTintColor = .secondaryLabelColor

        let sep = RXNativeHairlineView()
        sep.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sep.widthAnchor.constraint(equalToConstant: 1),
            sep.heightAnchor.constraint(equalToConstant: 14),
        ])

        configureIconButton(prevBtn, symbol: "chevron.up", size: 11, help: String(localized: "Previous Match (⇧⌘G)"), action: #selector(goPrev))
        prevBtn.keyEquivalent = "g"
        prevBtn.keyEquivalentModifierMask = [.command, .shift]

        configureIconButton(nextBtn, symbol: "chevron.down", size: 11, help: String(localized: "Next Match (⌘G)"), action: #selector(goNext))
        nextBtn.keyEquivalent = "g"
        nextBtn.keyEquivalentModifierMask = [.command]

        configureIconButton(closeBtn, symbol: "xmark", size: 11, help: String(localized: "Close Find (Esc)"), action: #selector(dismissBar))
        closeBtn.keyEquivalent = "\u{1b}"
        closeBtn.keyEquivalentModifierMask = []

        for btn in [prevBtn, nextBtn, closeBtn] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 22),
                btn.heightAnchor.constraint(equalToConstant: 22),
            ])
        }

        let row = NSStackView(views: [searchIcon, field, countLabel, clearBtn, sep, prevBtn, nextBtn, closeBtn])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: dock.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: dock.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: dock.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: dock.trailingAnchor, constant: -10),
        ])

        historyStack.orientation = .horizontal
        historyStack.alignment = .centerY
        historyStack.spacing = 4

        outerStack.addArrangedSubview(dock)
        outerStack.addArrangedSubview(historyStack)
        addSubview(outerStack)
        NSLayoutConstraint.activate([
            outerStack.topAnchor.constraint(equalTo: topAnchor),
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            outerStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func configureIconButton(_ btn: NSButton, symbol: String, size: CGFloat, help: String, action: Selector) {
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
        btn.imagePosition = .imageOnly
        btn.contentTintColor = RXNativeColor.ink
        btn.toolTip = help
        btn.target = self
        btn.action = action
    }

    private func bind() {
        cancellables.removeAll()
        state.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)
    }

    private func refresh() {
        if !isUpdatingFromModel, field.stringValue != state.query {
            field.stringValue = state.query
        }
        let empty = state.query.isEmpty
        countLabel.isHidden = empty
        clearBtn.isHidden = empty
        if !empty {
            countLabel.rxSetNumericText(state.matchCount >= 999 ? "999+" : "\(state.matchCount)")
            countLabel.textColor = state.matchCount == 0 ? RXNativeColor.warning : .secondaryLabelColor
        }
        prevBtn.isEnabled = !empty
        nextBtn.isEnabled = !empty

        for v in historyStack.arrangedSubviews {
            historyStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let recents = Array(state.recentQueries.prefix(5))
        historyStack.isHidden = !empty || recents.isEmpty
        if !historyStack.isHidden {
            for (index, term) in recents.enumerated() {
                let pill = RXNativeButton(title: term, style: .secondary, size: .mini, target: self, action: #selector(pickRecent(_:)))
                pill.tag = index
                pill.customHeight = 20
                historyStack.addArrangedSubview(pill)
            }
        }
        invalidateIntrinsicContentSize()
    }

    func controlTextDidChange(_: Notification) {
        isUpdatingFromModel = true
        state.query = field.stringValue
        state.applyQuery(on: terminal)
        isUpdatingFromModel = false
    }

    func control(_: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            state.dismiss(on: terminal)
            return true
        }
        return false
    }

    @objc private func submitNext() { state.next(on: terminal) }
    @objc private func goNext() { state.next(on: terminal) }
    @objc private func goPrev() { state.previous(on: terminal) }
    @objc private func dismissBar() { state.dismiss(on: terminal) }
    @objc private func clearQuery() {
        state.query = ""
        state.applyQuery(on: terminal)
        field.stringValue = ""
        focusField()
    }

    @objc private func pickRecent(_ sender: NSButton) {
        let recents = Array(state.recentQueries.prefix(5))
        guard sender.tag >= 0, sender.tag < recents.count else { return }
        state.query = recents[sender.tag]
        state.applyQuery(on: terminal)
        focusField()
    }
}
