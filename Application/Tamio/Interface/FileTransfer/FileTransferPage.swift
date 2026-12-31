//
//  FileTransferPage.swift
//  Tamio (macOS)
//
//  SFTP, as two panes side by side: this Mac on the left and the server on
//  the right to begin with, each able to show this Mac or any server. Drag
//  files from one pane to the other (or from Finder) to copy them; the
//  transfers run in a queue at the bottom with their progress, and browsing
//  goes on meanwhile.
//

import AppKit
import Combine
import SwiftUI
import TamioDesign
import TamioModule
import UniformTypeIdentifiers
import UserNotifications

struct FileTransferPage: View {
    @ObservedObject var context: FileTransferContext
    /// False while another page is shown in its place.
    var active = true

    var body: some View {
        FileTransferPageBridge(context: context, active: active)
            .pageChrome()
            .pageToolbar(leading: { EmptyView() }, trailing: { EmptyView() })
            .serverToolSwitcher(machine: context.machine.id, current: .files)
    }
}

private struct FileTransferPageBridge: NSViewRepresentable {
    let context: FileTransferContext
    let active: Bool

    func makeNSView(context _: Context) -> FileTransferPageNSView {
        FileTransferPageNSView(context: context, active: active)
    }

    func updateNSView(_ nsView: FileTransferPageNSView, context _: Context) {
        nsView.setActive(active)
    }

    static func dismantleNSView(_ nsView: FileTransferPageNSView, coordinator _: ()) {
        nsView.teardown()
    }
}

// MARK: - Model

/// One pane: what it shows (this Mac, a server, or nothing yet), its filter,
/// sort and selection.
@MainActor
final class PaneModel: ObservableObject {
    @Published var browser: FileBrowser?
    @Published var filter = ""
    @Published var selection: Set<String> = []
    @Published var sort: SortColumn = .name
    @Published var ascending = true
    /// Drag hovering the pane (not a folder in it).
    @Published var dropTargeted = false
    /// Counts the times the page asked this pane to take the keyboard.
    @Published var focusRequest = 0

    private struct EntriesCacheKey: Equatable {
        let browserID: UUID
        let entriesRevision: UInt64
        let filter: String
        let sort: SortColumn
        let ascending: Bool
        let showsHidden: Bool
    }

    private var cachedEntriesKey: EntriesCacheKey?
    private var cachedEntries: [FileEntry] = []

    enum SortColumn: Equatable { case name, modified, size, kind }

    init(browser: FileBrowser?) {
        self.browser = browser
        browser?.reload()
    }

    func show(_ browser: FileBrowser?) {
        if let previous = self.browser as? RemoteBrowser, previous !== browser {
            previous.disconnect()
        }
        selection = []
        filter = ""
        cachedEntriesKey = nil
        cachedEntries = []
        self.browser = browser
        browser?.reload()
    }

    func entries(for browser: FileBrowser, showsHidden: Bool) -> [FileEntry] {
        let key = EntriesCacheKey(
            browserID: browser.id,
            entriesRevision: browser.entriesRevision,
            filter: filter,
            sort: sort,
            ascending: ascending,
            showsHidden: showsHidden
        )
        if cachedEntriesKey == key {
            return cachedEntries
        }
        let all = browser.entries
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = showsHidden ? all : all.filter { !$0.name.hasPrefix(".") }
        let shown = needle.isEmpty ? visible : visible.filter { $0.name.lowercased().contains(needle) }
        let sorted = shown.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            let ordered: Bool = switch sort {
            case .name: lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .modified: (lhs.modified ?? .distantPast) < (rhs.modified ?? .distantPast)
            case .size: (lhs.size ?? 0) < (rhs.size ?? 0)
            case .kind: lhs.kind.localizedStandardCompare(rhs.kind) == .orderedAscending
            }
            return ascending ? ordered : !ordered
        }
        cachedEntriesKey = key
        cachedEntries = sorted
        return sorted
    }
}

/// Whether Files lists files whose names start with a dot: off unless the
/// user turns it on, in Settings or a pane's Actions menu.
enum FilesPreference {
    static let showsHiddenKey = "sb.moe.tamio.files.showsHidden"
}

/// What a drag between panes carries: where the files are, and which.
struct FileDragPayload: Codable {
    /// nil for this Mac, else the server's id.
    var machine: String?
    var paths: [String]

    static let type = UTType(exportedAs: "sb.moe.tamio.file-selection")
}

extension Notification.Name {
    /// A transfer ended; panes showing its destination reload.
    static let transferFinished = Notification.Name("sb.moe.tamio.transferFinished")
}

// MARK: - Pure AppKit Dual-Pane SFTP Page

@MainActor
final class FileTransferPageNSView: NSView {
    private let context: FileTransferContext
    private var active: Bool
    private let leftModel = PaneModel(browser: LocalBrowser())
    private let rightModel: PaneModel
    private let leftPane: FilePaneNSView
    private let rightPane: FilePaneNSView
    private let hairline = NSView()
    private let transferBar = TransferBarNSView()
    private var transferBarHeight: NSLayoutConstraint?
    private var directoriesCancellable: AnyCancellable?
    private var followed: Int?

    init(context: FileTransferContext, active: Bool) {
        self.context = context
        self.active = active
        rightModel = PaneModel(browser: RemoteBrowser(machine: context.machine))
        leftPane = FilePaneNSView(model: leftModel, peer: rightModel, context: context)
        rightPane = FilePaneNSView(model: rightModel, peer: leftModel, context: context)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = RXNativeColor.surface.withAlphaComponent(0.4).cgColor

        hairline.wantsLayer = true
        hairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        hairline.translatesAutoresizingMaskIntoConstraints = false

        let split = NSStackView(views: [leftPane, hairline, rightPane])
        split.orientation = .horizontal
        split.alignment = .top
        split.spacing = 0
        split.translatesAutoresizingMaskIntoConstraints = false
        leftPane.translatesAutoresizingMaskIntoConstraints = false
        rightPane.translatesAutoresizingMaskIntoConstraints = false

        transferBar.translatesAutoresizingMaskIntoConstraints = false
        let barH = transferBar.heightAnchor.constraint(equalToConstant: transferBar.preferredHeight)
        barH.isActive = true
        transferBarHeight = barH
        transferBar.isHidden = transferBar.preferredHeight == 0
        transferBar.onHeightChange = { [weak self] in
            guard let self else { return }
            let h = self.transferBar.preferredHeight
            self.transferBar.isHidden = (h == 0)
            self.transferBarHeight?.constant = h
        }

        addSubview(split)
        addSubview(transferBar)

        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: leadingAnchor),
            split.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.topAnchor.constraint(equalTo: topAnchor),
            split.bottomAnchor.constraint(equalTo: transferBar.topAnchor),

            leftPane.heightAnchor.constraint(equalTo: split.heightAnchor),
            rightPane.heightAnchor.constraint(equalTo: split.heightAnchor),
            leftPane.widthAnchor.constraint(equalTo: rightPane.widthAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 1),
            hairline.heightAnchor.constraint(equalTo: split.heightAnchor),

            transferBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            transferBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            transferBar.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        directoriesCancellable = TerminalDirectories.shared.$latest
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.active else { return }
                self.followTerminalDirectory()
            }

        if active {
            arrive()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RXNativeColor.surface.withAlphaComponent(0.4).cgColor
            hairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        }
    }

    func setActive(_ next: Bool) {
        guard next != active else { return }
        active = next
        if next { arrive() }
    }

    func teardown() {
        directoriesCancellable?.cancel()
        directoriesCancellable = nil
        leftPane.teardown()
        rightPane.teardown()
    }

    private func arrive() {
        guard active else { return }
        if let serverPane = [rightPane, leftPane].first(where: { $0.model.browser?.machine?.id == context.machine.id }) {
            serverPane.focusTable()
        }
        followTerminalDirectory()
    }

    private func followTerminalDirectory() {
        guard let report = TerminalDirectories.shared.latest[context.machine.id],
              report.serial != followed else { return }
        followed = report.serial
        if let serverPane = [rightPane, leftPane].first(where: { $0.model.browser?.machine?.id == context.machine.id }) {
            serverPane.model.browser?.open(report.path, syncTerminal: false)
        }
    }
}

@MainActor
private enum FilePanePathHistory {
    private static let keyPrefix = "sb.moe.tamio.files.pathHistory."
    private static let maxItems = 25

    static func scopeKey(for browser: FileBrowser) -> String {
        if let machine = browser.machine {
            return "machine:\(machine.id.uuidString)"
        }
        return "local"
    }

    static func list(for browser: FileBrowser) -> [String] {
        let key = keyPrefix + scopeKey(for: browser)
        return UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func record(_ path: String, for browser: FileBrowser) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key = keyPrefix + scopeKey(for: browser)
        var items = UserDefaults.standard.stringArray(forKey: key) ?? []
        items.removeAll { $0 == trimmed }
        items.insert(trimmed, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        UserDefaults.standard.set(items, forKey: key)
    }

    static func clear(for browser: FileBrowser) {
        UserDefaults.standard.removeObject(forKey: keyPrefix + scopeKey(for: browser))
    }
}

@MainActor
private final class FilePaneNSView: NSView, NSSearchFieldDelegate {
    let model: PaneModel
    private let peer: PaneModel
    private let context: FileTransferContext
    private let tableVC = FilePaneTableViewController()

    private var cancellables = Set<AnyCancellable>()
    private var browserCancellable: AnyCancellable?
    private var observedBrowserID: UUID?
    private var noteObserver: NSObjectProtocol?
    private var renderScheduled = false
    private var problem: String?
    private var lastCrumbsKey = ""
    private var lastRecordedPathKey = ""
    private var awaitingPathSubmission: (browserID: UUID, path: String)?
    private var pathCompletionToken = 0

    private let headerRow = NSStackView()
    private let sourceBtn = NSButton()
    private let sudoBtn = NSButton()
    private let connectSpinner = NSProgressIndicator()
    private let searchField = NSSearchField()
    private let actionsBtn = NSButton()

    private let navRow = NSStackView()
    private let backBtn = NSButton()
    private let forwardBtn = NSButton()
    private let crumbsScroll = NSScrollView()
    private let crumbsStack = NSStackView()
    private let pathRow = NSStackView()
    private let pathBox = NSView()
    private let pathIcon = NSImageView()
    private let pathField = NSTextField()
    private let pathHistoryBtn = NSButton()
    private let pathGoBtn = NSButton()
    private let navHairline = NSView()

    private let emptyBox = NSView()
    private let problemBox = NSView()
    private let problemLabel = NSTextField(wrappingLabelWithString: "")

    private var isLocal: Bool { model.browser?.machine == nil }
    private var showsHidden: Bool {
        get { UserDefaults.standard.bool(forKey: FilesPreference.showsHiddenKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: FilesPreference.showsHiddenKey)
            scheduleRender()
        }
    }

    private var externalEditorRaw: String {
        UserDefaults.standard.string(forKey: ExternalRemoteEditor.preferenceKey) ?? ExternalRemoteEditor.none.rawValue
    }

    init(model: PaneModel, peer: PaneModel, context: FileTransferContext) {
        self.model = model
        self.peer = peer
        self.context = context
        super.init(frame: .zero)
        buildUI()
        wireTable()
        bind()
        render()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func teardown() {
        cancellables.removeAll()
        browserCancellable?.cancel()
        browserCancellable = nil
        if let noteObserver {
            NotificationCenter.default.removeObserver(noteObserver)
            self.noteObserver = nil
        }
    }

    func focusTable() {
        window?.makeFirstResponder(tableVC.view)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            navHairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            problemBox.layer?.backgroundColor = RXNativeColor.surface.cgColor
            pathBox.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
            pathBox.layer?.borderColor = RXNativeColor.hairline.cgColor
        }
    }

    private func bind() {
        model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.scheduleRender()
        }.store(in: &cancellables)
        peer.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.scheduleRender()
        }.store(in: &cancellables)
        TerminalDirectories.shared.$latest.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.scheduleRender()
        }.store(in: &cancellables)
        noteObserver = NotificationCenter.default.addObserver(forName: .transferFinished, object: nil, queue: .main) { [weak self] note in
            guard let job = note.object as? TransferJob else { return }
            MainActor.assumeIsolated {
                guard let self, let browser = self.model.browser else { return }
                let machine = job.direction == .download ? nil : job.to
                if machine?.id == browser.machine?.id, job.destination == browser.path { browser.reload() }
                if job.direction == .download, self.isLocal, job.destination == browser.path { browser.reload() }
            }
        }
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
        sourceBtn.isBordered = false
        sourceBtn.imagePosition = .imageLeading
        sourceBtn.font = RXNativeFont.bodyStrong
        sourceBtn.contentTintColor = RXNativeColor.ink
        sourceBtn.toolTip = String(localized: "Show this Mac or another server")
        sourceBtn.target = self
        sourceBtn.action = #selector(sourceMenuTapped(_:))
        sourceBtn.setContentHuggingPriority(.required, for: .horizontal)

        sudoBtn.isBordered = false
        sudoBtn.wantsLayer = true
        sudoBtn.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        sudoBtn.layer?.cornerRadius = 10
        sudoBtn.target = self
        sudoBtn.action = #selector(sudoTapped)
        sudoBtn.translatesAutoresizingMaskIntoConstraints = false
        sudoBtn.heightAnchor.constraint(equalToConstant: 20).isActive = true

        connectSpinner.style = .spinning
        connectSpinner.controlSize = .small
        connectSpinner.isDisplayedWhenStopped = false

        searchField.placeholderString = String(localized: "Filter")
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 140).isActive = true

        actionsBtn.title = String(localized: "Actions")
        actionsBtn.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        actionsBtn.imagePosition = .imageTrailing
        actionsBtn.isBordered = false
        actionsBtn.font = RXNativeFont.body
        actionsBtn.contentTintColor = RXNativeColor.ink
        actionsBtn.target = self
        actionsBtn.action = #selector(actionsMenuTapped(_:))
        actionsBtn.setContentHuggingPriority(.required, for: .horizontal)

        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = RX.Space.s3
        headerRow.edgeInsets = NSEdgeInsets(top: 0, left: RX.Space.s3, bottom: 0, right: RX.Space.s3)
        headerRow.setViews([sourceBtn, sudoBtn, connectSpinner, NSView(), searchField, actionsBtn], in: .leading)
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.heightAnchor.constraint(equalToConstant: 44).isActive = true

        // Navigation row
        configureNavBtn(backBtn, symbol: "chevron.left", tip: String(localized: "Back"), action: #selector(backTapped))
        configureNavBtn(forwardBtn, symbol: "chevron.right", tip: String(localized: "Forward"), action: #selector(forwardTapped))

        crumbsScroll.drawsBackground = false
        crumbsScroll.hasHorizontalScroller = false
        crumbsScroll.hasVerticalScroller = false
        crumbsScroll.borderType = .noBorder
        crumbsScroll.translatesAutoresizingMaskIntoConstraints = false
        let crumbsDoc = NSView()
        crumbsDoc.translatesAutoresizingMaskIntoConstraints = false
        crumbsStack.orientation = .horizontal
        crumbsStack.alignment = .centerY
        crumbsStack.spacing = 2
        crumbsStack.translatesAutoresizingMaskIntoConstraints = false
        crumbsDoc.addSubview(crumbsStack)
        crumbsScroll.documentView = crumbsDoc
        NSLayoutConstraint.activate([
            crumbsScroll.heightAnchor.constraint(equalToConstant: 26),
            crumbsDoc.leadingAnchor.constraint(equalTo: crumbsScroll.contentView.leadingAnchor),
            crumbsDoc.topAnchor.constraint(equalTo: crumbsScroll.contentView.topAnchor),
            crumbsDoc.bottomAnchor.constraint(equalTo: crumbsScroll.contentView.bottomAnchor),
            crumbsDoc.heightAnchor.constraint(equalToConstant: 26),
            crumbsStack.leadingAnchor.constraint(equalTo: crumbsDoc.leadingAnchor),
            crumbsStack.trailingAnchor.constraint(equalTo: crumbsDoc.trailingAnchor),
            crumbsStack.centerYAnchor.constraint(equalTo: crumbsDoc.centerYAnchor),
        ])

        navRow.orientation = .horizontal
        navRow.alignment = .centerY
        navRow.spacing = RX.Space.s1
        navRow.edgeInsets = NSEdgeInsets(top: 0, left: RX.Space.s2, bottom: 0, right: RX.Space.s2)
        navRow.setViews([backBtn, forwardBtn, crumbsScroll], in: .leading)
        navRow.translatesAutoresizingMaskIntoConstraints = false
        navRow.heightAnchor.constraint(equalToConstant: 32).isActive = true

        // Editable FileZilla-style directory address bar (independent per pane)
        pathBox.wantsLayer = true
        pathBox.layer?.cornerRadius = 7
        pathBox.layer?.cornerCurve = .continuous
        pathBox.layer?.borderWidth = 0.75
        pathBox.layer?.borderColor = RXNativeColor.hairline.cgColor
        pathBox.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
        pathBox.translatesAutoresizingMaskIntoConstraints = false

        pathIcon.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        pathIcon.contentTintColor = RXNativeColor.inkSecondary
        pathIcon.translatesAutoresizingMaskIntoConstraints = false
        pathIcon.setContentHuggingPriority(.required, for: .horizontal)

        pathField.isBordered = false
        pathField.isBezeled = false
        pathField.drawsBackground = false
        pathField.focusRingType = .none
        pathField.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        pathField.textColor = RXNativeColor.ink
        pathField.placeholderString = String(localized: "Enter directory path…")
        pathField.cell?.usesSingleLineMode = true
        pathField.cell?.isScrollable = true
        pathField.delegate = self
        pathField.target = self
        pathField.action = #selector(pathFieldSubmitted)
        pathField.toolTip = String(localized: "Type or paste a path, press Return to jump, or Tab to complete")
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureNavBtn(pathHistoryBtn, symbol: "clock.arrow.circlepath", tip: String(localized: "Recent directories"), action: #selector(pathHistoryTapped(_:)))
        configureNavBtn(pathGoBtn, symbol: "arrow.right.circle", tip: String(localized: "Go to path"), action: #selector(pathFieldSubmitted))

        let pathInner = NSStackView(views: [pathIcon, pathField, pathHistoryBtn, pathGoBtn])
        pathInner.orientation = .horizontal
        pathInner.alignment = .centerY
        pathInner.spacing = 4
        pathInner.translatesAutoresizingMaskIntoConstraints = false
        pathBox.addSubview(pathInner)
        NSLayoutConstraint.activate([
            pathBox.heightAnchor.constraint(equalToConstant: 26),
            pathIcon.widthAnchor.constraint(equalToConstant: 14),
            pathIcon.heightAnchor.constraint(equalToConstant: 14),
            pathInner.leadingAnchor.constraint(equalTo: pathBox.leadingAnchor, constant: 8),
            pathInner.trailingAnchor.constraint(equalTo: pathBox.trailingAnchor, constant: -4),
            pathInner.topAnchor.constraint(equalTo: pathBox.topAnchor),
            pathInner.bottomAnchor.constraint(equalTo: pathBox.bottomAnchor),
        ])

        pathRow.orientation = .horizontal
        pathRow.alignment = .centerY
        pathRow.edgeInsets = NSEdgeInsets(top: 0, left: RX.Space.s2, bottom: 5, right: RX.Space.s2)
        pathRow.setViews([pathBox], in: .leading)
        pathRow.translatesAutoresizingMaskIntoConstraints = false
        pathRow.heightAnchor.constraint(equalToConstant: 31).isActive = true

        navHairline.wantsLayer = true
        navHairline.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        navHairline.translatesAutoresizingMaskIntoConstraints = false
        navHairline.heightAnchor.constraint(equalToConstant: 1).isActive = true

        // Empty state ("Connect to host")
        let emptyIcon = NSImageView(image: NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)!)
        emptyIcon.symbolConfiguration = .init(pointSize: 32, weight: .light)
        emptyIcon.contentTintColor = RXNativeColor.inkTertiary
        let emptyTitle = NSTextField(labelWithString: String(localized: "Connect to host"))
        emptyTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        emptyTitle.textColor = RXNativeColor.ink
        let emptyMsg = NSTextField(wrappingLabelWithString: String(localized: "Start by connecting to a saved host to manage your files with SFTP."))
        emptyMsg.font = RXNativeFont.body
        emptyMsg.textColor = RXNativeColor.inkSecondary
        emptyMsg.alignment = .center
        let selectBtn = RXNativeButton(title: String(localized: "Select host"), style: .primary, target: self, action: #selector(selectHostTapped))
        let emptyStack = NSStackView(views: [emptyIcon, emptyTitle, emptyMsg, selectBtn])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = RX.Space.s2
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyBox.translatesAutoresizingMaskIntoConstraints = false
        emptyBox.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            emptyStack.centerXAnchor.constraint(equalTo: emptyBox.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyBox.centerYAnchor),
            emptyStack.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
        ])

        // Problem banner overlay
        problemBox.wantsLayer = true
        problemBox.layer?.cornerRadius = 12
        problemBox.layer?.cornerCurve = .continuous
        problemBox.layer?.backgroundColor = RXNativeColor.surface.cgColor
        problemBox.layer?.shadowOpacity = 0.22
        problemBox.layer?.shadowRadius = 8
        problemBox.layer?.shadowOffset = CGSize(width: 0, height: -2)
        problemBox.translatesAutoresizingMaskIntoConstraints = false
        let warnIcon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)!)
        warnIcon.contentTintColor = RXNativeColor.warning
        problemLabel.font = RXNativeFont.body
        problemLabel.textColor = RXNativeColor.ink
        let okBtn = RXNativeButton(title: String(localized: "OK"), style: .secondary, size: .small, target: self, action: #selector(dismissProblem))
        let pRow = NSStackView(views: [warnIcon, problemLabel, NSView(), okBtn])
        pRow.orientation = .horizontal
        pRow.alignment = .centerY
        pRow.spacing = RX.Space.s2
        pRow.translatesAutoresizingMaskIntoConstraints = false
        problemBox.addSubview(pRow)
        NSLayoutConstraint.activate([
            pRow.leadingAnchor.constraint(equalTo: problemBox.leadingAnchor, constant: RX.Space.s3),
            pRow.trailingAnchor.constraint(equalTo: problemBox.trailingAnchor, constant: -RX.Space.s3),
            pRow.topAnchor.constraint(equalTo: problemBox.topAnchor, constant: RX.Space.s3),
            pRow.bottomAnchor.constraint(equalTo: problemBox.bottomAnchor, constant: -RX.Space.s3),
        ])

        let listView = tableVC.view
        listView.translatesAutoresizingMaskIntoConstraints = false

        let bodyStack = NSStackView(views: [headerRow, navRow, pathRow, navHairline, listView])
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 0
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bodyStack)
        addSubview(emptyBox)
        addSubview(problemBox)

        NSLayoutConstraint.activate([
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyStack.topAnchor.constraint(equalTo: topAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            headerRow.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            navRow.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            pathRow.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            pathBox.widthAnchor.constraint(equalTo: pathRow.widthAnchor, constant: -(RX.Space.s2 * 2)),
            navHairline.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            listView.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),

            emptyBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            emptyBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyBox.topAnchor.constraint(equalTo: navHairline.bottomAnchor),
            emptyBox.bottomAnchor.constraint(equalTo: bottomAnchor),

            problemBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
            problemBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s3),
            problemBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -RX.Space.s3),
        ])
    }

    private func configureNavBtn(_ button: NSButton, symbol: String, tip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        button.isBordered = false
        button.contentTintColor = RXNativeColor.inkSecondary
        button.toolTip = tip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    private func wireTable() {
        tableVC.onFocus = { [weak self] in self?.focusTable() }
        tableVC.onSortChange = { [weak self] col, asc in
            self?.model.sort = col
            self?.model.ascending = asc
        }
        tableVC.onSelectionChange = { [weak self] next in
            if self?.model.selection != next { self?.model.selection = next }
        }
        tableVC.onDropTargetedChange = { [weak self] targeted in
            if self?.model.dropTargeted != targeted { self?.model.dropTargeted = targeted }
        }
        tableVC.onActivate = { [weak self] parent, entry, path in
            self?.activate(parent: parent, entry: entry, path: path)
        }
        tableVC.onCopyToPeer = { [weak self] targets in
            guard let self, let target = self.peer.browser else { return }
            self.copy(targets, to: self.peer, folder: target.path)
        }
        tableVC.onRename = { [weak self] entry in
            guard let self, let browser = self.model.browser else { return }
            self.ask(String(localized: "Rename"), value: entry.name) { name in
                Task { await self.report(browser.rename(entry, to: name)) }
            }
        }
        tableVC.onDelete = { [weak self] targets in
            guard let self, let browser = self.model.browser, let first = targets.first else { return }
            Dialogs.requiresConfirmation(
                message: targets.count == 1 ? String(localized: "Delete \(first.name)?") : String(localized: "Delete \(targets.count) items?"),
                informative: self.isLocal ? String(localized: "They go to the Trash.") : String(localized: "Deleting on \(browser.title) cannot be undone."),
                confirmTitle: String(localized: "Delete"),
                destructive: true
            ) { confirmed in
                guard confirmed else { return }
                Task { await self.report(browser.delete(targets)) }
            }
        }
        tableVC.onNewFolder = { [weak self] in
            guard let self, let browser = self.model.browser else { return }
            self.ask(String(localized: "New folder"), value: String(localized: "untitled folder")) { name in
                Task { await self.report(browser.makeFolder(named: name)) }
            }
        }
        tableVC.onUpload = { [weak self] in
            guard let self, !self.isLocal else { return }
            self.uploadFromPanel()
        }
        tableVC.onRefresh = { [weak self] in self?.model.browser?.reload() }
        tableVC.onArrive = { [weak self] payload, folder in
            self?.arrive(payload, into: folder)
        }
    }

    private func render() {
        let browser = model.browser
        if browser?.id != observedBrowserID {
            observedBrowserID = browser?.id
            browserCancellable?.cancel()
            browserCancellable = browser?.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.scheduleRender() }
        }

        let hasBrowser = (browser != nil)
        navRow.isHidden = !hasBrowser
        pathRow.isHidden = !hasBrowser
        searchField.isHidden = !hasBrowser
        actionsBtn.isHidden = !hasBrowser
        tableVC.view.isHidden = !hasBrowser
        emptyBox.isHidden = hasBrowser

        let sourceTitle = browser?.title ?? String(localized: "No server")
        let sourceSym = (browser == nil || browser?.machine != nil) ? "server.rack" : "laptopcomputer"
        sourceBtn.title = "  \(sourceTitle)  ▾"
        sourceBtn.image = NSImage(systemSymbolName: sourceSym, accessibilityDescription: sourceTitle)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        sourceBtn.contentTintColor = RXNativeColor.ink

        if let remote = browser as? RemoteBrowser {
            sudoBtn.isHidden = false
            sudoBtn.title = "  sudo  "
            sudoBtn.image = NSImage(systemSymbolName: remote.isSudoActive ? "lock.open.fill" : "shield", accessibilityDescription: "sudo")?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
            sudoBtn.imagePosition = .imageLeading
            sudoBtn.contentTintColor = remote.isSudoActive ? .systemOrange : RXNativeColor.inkSecondary
            sudoBtn.layer?.backgroundColor = (remote.isSudoActive ? NSColor.systemOrange.withAlphaComponent(0.16) : RXNativeColor.surfaceSunken).cgColor
            sudoBtn.toolTip = remote.isSudoActive
                ? String(localized: "Privileged SFTP active (click to return to normal mode)")
                : String(localized: "Use sudo for remote files (session-only, never saved)")
            if remote.connecting {
                connectSpinner.startAnimation(nil)
            } else {
                connectSpinner.stopAnimation(nil)
            }
        } else {
            sudoBtn.isHidden = true
            connectSpinner.stopAnimation(nil)
        }

        if let problem, !problem.isEmpty {
            problemBox.isHidden = false
            problemLabel.stringValue = problem
        } else {
            problemBox.isHidden = true
        }

        guard let browser else { return }

        if searchField.stringValue != model.filter {
            searchField.stringValue = model.filter
        }

        backBtn.isEnabled = !browser.back.isEmpty
        forwardBtn.isEnabled = !browser.forward.isEmpty
        pathIcon.image = NSImage(systemSymbolName: isLocal ? "laptopcomputer" : "folder", accessibilityDescription: nil)
        if !isEditingPathField(), pathField.stringValue != browser.path {
            pathField.stringValue = browser.path
            setPathErrorHighlight(false)
        }
        if !browser.isLoading, browser.error == nil {
            let recordKey = "\(browser.id.uuidString)|\(browser.path)"
            if recordKey != lastRecordedPathKey {
                lastRecordedPathKey = recordKey
                FilePanePathHistory.record(browser.path, for: browser)
            }
            if let pending = awaitingPathSubmission, pending.browserID == browser.id, pending.path == browser.path {
                awaitingPathSubmission = nil
                problem = nil
                problemBox.isHidden = true
                setPathErrorHighlight(false)
            }
        } else if !browser.isLoading, let err = browser.error,
                  let pending = awaitingPathSubmission, pending.browserID == browser.id, pending.path == browser.path
        {
            awaitingPathSubmission = nil
            problem = err
            problemBox.isHidden = false
            problemLabel.stringValue = err
            setPathErrorHighlight(true)
        }
        rebuildCrumbsIfNeeded(browser: browser)

        let shown = model.entries(for: browser, showsHidden: showsHidden)
        tableVC.update(
            browserID: browser.id,
            browserPath: browser.path,
            machine: browser.machine,
            entries: shown,
            selection: model.selection,
            sort: model.sort,
            ascending: model.ascending,
            peerTitle: peer.browser?.title,
            peerIsLocal: peer.browser?.machine == nil,
            isLoading: browser.isLoading,
            error: browser.error
        )
    }

    private func rebuildCrumbsIfNeeded(browser: FileBrowser) {
        var result = [("/", "/")]
        var running = ""
        for part in browser.path.split(separator: "/") {
            running += "/" + part
            result.append((String(part), running))
        }
        if isLocal, result.count > 1 { result.removeFirst() }
        let key = result.map(\.1).joined(separator: "|")
        guard key != lastCrumbsKey else { return }
        lastCrumbsKey = key

        for sub in crumbsStack.arrangedSubviews {
            crumbsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        for (index, crumb) in result.enumerated() {
            if index > 0 {
                let chev = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)!)
                chev.symbolConfiguration = .init(pointSize: 9, weight: .bold)
                chev.contentTintColor = RXNativeColor.inkTertiary
                crumbsStack.addArrangedSubview(chev)
            }
            let view = FileCrumbNSView(name: crumb.0, path: crumb.1) { [weak self] target in
                self?.model.browser?.open(target)
            } onDrop: { [weak self] payload, target in
                self?.arrive(payload, into: target)
            }
            crumbsStack.addArrangedSubview(view)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let doc = self.crumbsScroll.documentView else { return }
            let endX = max(0, doc.bounds.width - self.crumbsScroll.contentView.bounds.width)
            self.crumbsScroll.contentView.scroll(to: NSPoint(x: endX, y: 0))
            self.crumbsScroll.reflectScrolledClipView(self.crumbsScroll.contentView)
        }
    }

    // MARK: Actions

    private func isEditingPathField() -> Bool {
        guard let editor = window?.firstResponder as? NSText else { return false }
        return editor === pathField.currentEditor()
    }

    private func setPathErrorHighlight(_ hasError: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            pathBox.layer?.borderColor = (hasError ? NSColor.systemRed.withAlphaComponent(0.75) : RXNativeColor.hairline).cgColor
            pathBox.layer?.borderWidth = hasError ? 1.1 : 0.75
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        if let sf = obj.object as? NSSearchField, sf === searchField {
            model.filter = sf.stringValue
        } else if let tf = obj.object as? NSTextField, tf === pathField {
            setPathErrorHighlight(false)
        }
    }

    func control(_ control: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === pathField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if let browser = model.browser {
                pathField.stringValue = browser.path
            }
            setPathErrorHighlight(false)
            focusTable()
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            completePathInput()
            return true
        }
        return false
    }

    @objc private func pathFieldSubmitted() {
        guard let browser = model.browser else { return }
        let raw = pathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            pathField.stringValue = browser.path
            return
        }
        let target: String
        if isLocal {
            let expanded = (raw as NSString).expandingTildeInPath
            target = expanded.hasPrefix("/") ? (expanded as NSString).standardizingPath : ((browser.path as NSString).appendingPathComponent(expanded) as NSString).standardizingPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target, isDirectory: &isDir) else {
                problem = String(localized: "Directory does not exist: \(target)")
                setPathErrorHighlight(true)
                scheduleRender()
                return
            }
            guard isDir.boolValue else {
                problem = String(localized: "Not a directory: \(target)")
                setPathErrorHighlight(true)
                scheduleRender()
                return
            }
            guard FileManager.default.isReadableFile(atPath: target) else {
                problem = String(localized: "Permission denied: \(target)")
                setPathErrorHighlight(true)
                scheduleRender()
                return
            }
        } else {
            if raw.hasPrefix("/") {
                target = (raw as NSString).standardizingPath
            } else {
                target = ((browser.path as NSString).appendingPathComponent(raw) as NSString).standardizingPath
            }
        }
        problem = nil
        setPathErrorHighlight(false)
        awaitingPathSubmission = (browser.id, target)
        pathField.stringValue = target
        browser.open(target)
        focusTable()
    }

    @objc private func pathHistoryTapped(_ sender: NSButton) {
        guard let browser = model.browser else { return }
        let menu = NSMenu()
        let history = FilePanePathHistory.list(for: browser)
        if history.isEmpty {
            let empty = NSMenuItem(title: String(localized: "No recent directories"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for itemPath in history {
                let item = FilePaneMenuItem(title: itemPath) { [weak self] in
                    guard let self, let current = self.model.browser else { return }
                    self.pathField.stringValue = itemPath
                    self.awaitingPathSubmission = (current.id, itemPath)
                    current.open(itemPath)
                }
                item.image = NSImage(systemSymbolName: isLocal ? "folder" : "folder.badge.gearshape", accessibilityDescription: nil)
                item.state = itemPath == browser.path ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(FilePaneMenuItem(title: String(localized: "Clear Recent Directories")) {
                FilePanePathHistory.clear(for: browser)
            })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    private func completePathInput() {
        guard let browser = model.browser else { return }
        let raw = pathField.stringValue
        let expanded = isLocal ? (raw as NSString).expandingTildeInPath : raw
        let working = expanded.hasPrefix("/") ? expanded : (browser.path as NSString).appendingPathComponent(expanded)

        let parentDir: String
        let prefix: String
        if working.hasSuffix("/") {
            parentDir = working == "/" ? "/" : String(working.dropLast())
            prefix = ""
        } else {
            parentDir = (working as NSString).deletingLastPathComponent.isEmpty ? "/" : (working as NSString).deletingLastPathComponent
            prefix = (working as NSString).lastPathComponent
        }

        pathCompletionToken += 1
        let token = pathCompletionToken
        Task { [weak self] in
            guard let self, let entries = await browser.contents(of: parentDir) else { return }
            guard token == self.pathCompletionToken, self.model.browser?.id == browser.id else { return }
            let dirs = entries
                .filter { $0.isDirectory && (prefix.isEmpty || $0.name.lowercased().hasPrefix(prefix.lowercased())) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !dirs.isEmpty else { return }
            if dirs.count == 1 {
                let completed = dirs[0].path.hasSuffix("/") ? dirs[0].path : dirs[0].path + "/"
                self.pathField.stringValue = completed
                self.pathField.currentEditor()?.selectedRange = NSRange(location: (completed as NSString).length, length: 0)
                return
            }
            let menu = NSMenu()
            for dir in dirs.prefix(20) {
                let completed = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
                let item = FilePaneMenuItem(title: dir.name + "/") { [weak self] in
                    guard let self else { return }
                    self.pathField.stringValue = completed
                    self.pathField.currentEditor()?.selectedRange = NSRange(location: (completed as NSString).length, length: 0)
                }
                item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: self.pathBox)
        }
    }

    @objc private func selectHostTapped() {
        ServerPickerPanel.present(title: "Select Host", confirmTitle: "Connect", allowsMany: false) { [weak self] picked in
            guard let self, let id = picked.first else { return }
            self.model.show(RemoteBrowser(machine: TamioStore.shared.machineGroup[id]))
        }
    }

    @objc private func sourceMenuTapped(_ sender: NSButton) {
        let menu = NSMenu()
        let localItem = FilePaneMenuItem(title: String(localized: "Local")) { [weak self] in
            self?.model.show(LocalBrowser())
        }
        localItem.image = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: nil)
        menu.addItem(localItem)

        let machines = TamioStore.shared.machineGroup.machines
        if !machines.isEmpty {
            menu.addItem(.separator())
            for machine in machines {
                let title = [machine.countryFlag, machine.name].compactMap(\.self).joined(separator: " ")
                let item = FilePaneMenuItem(title: title) { [weak self] in
                    self?.model.show(RemoteBrowser(machine: machine))
                }
                item.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)
                menu.addItem(item)
            }
        }
        if model.browser != nil {
            menu.addItem(.separator())
            menu.addItem(FilePaneMenuItem(title: String(localized: "Disconnect")) { [weak self] in
                self?.model.show(nil)
            })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func sudoTapped() {
        guard let remote = model.browser as? RemoteBrowser else { return }
        if remote.isSudoActive {
            Task { await remote.disableSudo() }
            return
        }
        var currentPW = ""
        let vc = SudoElevationSheetVC(
            serverName: remote.title,
            initialPassword: "",
            onPasswordChanged: { currentPW = $0 },
            onConfirm: {},
            onCancel: {}
        )
        let hostVC = tableVC
        vc.configureCallbacks(
            onConfirm: { [weak self, weak vc, weak hostVC] in
                guard let self, let vc else { return }
                let pw = currentPW
                vc.update(password: "", busy: true)
                Task {
                    let err = await remote.enableSudo(password: pw.isEmpty ? nil : pw)
                    vc.update(password: "", busy: false)
                    hostVC?.dismiss(vc)
                    if let err { self.problem = err.message; self.scheduleRender() }
                }
            },
            onCancel: { [weak vc, weak hostVC] in
                if let vc { hostVC?.dismiss(vc) }
            }
        )
        hostVC.presentAsSheet(vc)
    }

    @objc private func actionsMenuTapped(_ sender: NSButton) {
        guard let browser = model.browser else { return }
        let menu = NSMenu()
        menu.addItem(FilePaneMenuItem(title: String(localized: "New Folder…")) { [weak self] in
            guard let self else { return }
            self.ask(String(localized: "New folder"), value: String(localized: "untitled folder")) { name in
                Task { await self.report(browser.makeFolder(named: name)) }
            }
        })
        if !isLocal {
            menu.addItem(FilePaneMenuItem(title: String(localized: "Upload Files…")) { [weak self] in
                self?.uploadFromPanel()
            })
        }
        let selected = browser.entries.filter { model.selection.contains($0.path) }
        if !selected.isEmpty, let target = peer.browser {
            menu.addItem(FilePaneMenuItem(title: String(localized: "Copy \(selected.count) to \(target.title)")) { [weak self] in
                guard let self else { return }
                self.copy(selected, to: self.peer, folder: target.path)
            })
        }
        menu.addItem(.separator())
        menu.addItem(FilePaneMenuItem(title: String(localized: "Go to Folder…")) { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.pathField)
            self.pathField.selectText(nil)
        })
        if let machine = browser.machine, let folder = TerminalDirectories.shared.latest[machine.id]?.path {
            let item = FilePaneMenuItem(title: String(localized: "Go to Terminal's Folder")) { browser.open(folder) }
            item.toolTip = folder
            menu.addItem(item)
        }
        menu.addItem(FilePaneMenuItem(title: String(localized: "Refresh")) { browser.reload() })
        let hiddenItem = FilePaneMenuItem(title: String(localized: "Show Hidden Files")) { [weak self] in
            self?.showsHidden.toggle()
        }
        hiddenItem.state = showsHidden ? .on : .off
        menu.addItem(hiddenItem)
        menu.addItem(FilePaneMenuItem(title: String(localized: "Copy Path")) { Dialogs.sendPasteboard(str: browser.path) })

        if isLocal {
            menu.addItem(FilePaneMenuItem(title: String(localized: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: browser.path)])
            })
        } else if let machine = browser.machine {
            menu.addItem(FilePaneMenuItem(title: String(localized: "Open Terminal Here")) { [weak self] in
                guard let self else { return }
                AppRouter.shared.openTerminal(machine: machine.id, initialCommand: "cd \(self.shellQuote(browser.path))")
            })
            let editor = ExternalRemoteEditor(rawValue: externalEditorRaw) ?? .none
            if editor != .none, editor.isInstalled {
                menu.addItem(FilePaneMenuItem(title: String(localized: "Open in \(editor.title)")) { [weak self] in
                    if let err = ExternalEditorLauncher.open(machine: machine, remotePath: browser.path, in: editor) {
                        self?.problem = err
                        self?.scheduleRender()
                    }
                })
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func backTapped() { model.browser?.goBack() }
    @objc private func forwardTapped() { model.browser?.goForward() }
    @objc private func dismissProblem() { problem = nil; scheduleRender() }

    private func activate(parent: Bool, entry: FileEntry?, path: String) {
        guard let browser = model.browser else { return }
        if parent || entry?.isDirectory == true { return browser.open(path) }
        guard let entry else { return }
        if isLocal {
            NSWorkspace.shared.open(URL(fileURLWithPath: entry.path))
        }
    }

    private func report(_ error: FileBrowserError?) {
        if let error {
            problem = error.message
            scheduleRender()
        }
    }

    private func ask(_ title: String, value: String, completion: @escaping (String) -> Void) {
        Mac.alert(message: title, informative: nil, buttons: [String(localized: "OK"), String(localized: "Cancel")], destructiveFirstButton: false, textField: value) { index, text in
            guard index == 0, let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return }
            completion(text)
        }
    }

    private func uploadFromPanel() {
        guard let browser = model.browser else { return }
        Mac.openPanel(
            message: String(localized: "Choose files or folders to upload to \(browser.path)"),
            prompt: String(localized: "Upload"),
            directory: nil,
            canChooseFiles: true,
            canChooseDirectories: true,
            allowsMultipleSelection: true,
            canCreateDirectories: false,
            showsHiddenFiles: false
        ) { [weak self] urls in
            guard let self, !urls.isEmpty, let machine = browser.machine else { return }
            let folder = browser.path
            let remote = browser as? RemoteBrowser
            self.settleNames(urls.map(\.path), into: folder, on: browser) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .upload, sources: urls.map(\.path), from: nil, to: machine,
                    destination: folder, collision: collision,
                    useSudoTo: remote?.isSudoActive ?? false,
                    sudoPasswordTo: remote?.activeSudoPassword
                ))
            }
        }
    }

    private func settleNames(
        _ paths: [String], into folder: String, on destination: FileBrowser,
        mergesFolders: Bool = true, proceed: @escaping (TransferJob.Collision) -> Void
    ) {
        Task {
            let names = Set(paths.map { ($0 as NSString).lastPathComponent })
            let taken = await (destination.contents(of: folder) ?? []).filter { names.contains($0.name) }
            guard !taken.isEmpty else { return proceed(.replace) }
            let skips = names.count > taken.count
            let message = taken.count == 1
                ? String(localized: "“\(taken[0].name)” already exists in \(folder).")
                : String(localized: "\(taken.count) items already exist in \(folder).")
            var informative = [taken.count == 1
                ? String(localized: "Replace it with the one you are copying, or keep both and give the copy a new name?")
                : String(localized: "Replace them with the ones you are copying, or keep both and give the copies new names?")]
            if skips { informative.append(String(localized: "Skip copies only the others.")) }
            if taken.contains(where: \.isDirectory) {
                informative.append(mergesFolders
                    ? String(localized: "A folder copied onto a folder is merged with it: files of the same name are replaced, and the rest are kept.")
                    : String(localized: "A folder that is replaced goes to the Trash."))
            }
            var buttons = [String(localized: "Keep Both"), String(localized: "Replace")]
            if skips { buttons.append(String(localized: "Skip")) }
            buttons.append(String(localized: "Cancel"))
            Mac.alert(message: message, informative: informative.joined(separator: " "), buttons: buttons) { index, _ in
                switch index {
                case 0: proceed(.keepBoth)
                case 1: proceed(.replace)
                case 2 where skips: proceed(.skip)
                default: break
                }
            }
        }
    }

    private func arrive(_ payload: FileDragPayload, into folder: String) {
        guard let browser = model.browser else { return }
        let from = payload.machine.flatMap(UUID.init(uuidString:)).map { TamioStore.shared.machineGroup[$0] }
        let to = browser.machine
        let paths = payload.paths.filter { ($0 as NSString).deletingLastPathComponent != folder || from?.id != to?.id }
        guard !paths.isEmpty else { return }
        let selfRemote = browser as? RemoteBrowser
        let peerRemote = peer.browser as? RemoteBrowser
        switch (from, to) {
        case (nil, nil):
            copyLocally(paths, into: folder, on: browser)
        case let (nil, server?):
            settleNames(paths, into: folder, on: browser) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .upload, sources: paths, from: nil, to: server, destination: folder, collision: collision,
                    useSudoTo: selfRemote?.isSudoActive ?? false, sudoPasswordTo: selfRemote?.activeSudoPassword
                ))
            }
        case let (server?, nil):
            let sourceRemote = peerRemote?.server.id == server.id ? peerRemote : nil
            settleNames(paths, into: folder, on: browser) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .download, sources: paths, from: server, to: nil, destination: folder, collision: collision,
                    useSudoFrom: sourceRemote?.isSudoActive ?? false, sudoPasswordFrom: sourceRemote?.activeSudoPassword
                ))
            }
        case let (source?, target?) where source.id == target.id:
            Task {
                for path in paths {
                    let name = (path as NSString).lastPathComponent
                    await report(browser.move(path, to: (folder as NSString).appendingPathComponent(name)))
                }
            }
        case let (source?, target?):
            let sourceRemote = peerRemote?.server.id == source.id ? peerRemote : nil
            settleNames(paths, into: folder, on: browser) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .relay, sources: paths, from: source, to: target, destination: folder, collision: collision,
                    useSudoFrom: sourceRemote?.isSudoActive ?? false, sudoPasswordFrom: sourceRemote?.activeSudoPassword,
                    useSudoTo: selfRemote?.isSudoActive ?? false, sudoPasswordTo: selfRemote?.activeSudoPassword
                ))
            }
        }
    }

    private func copy(_ entries: [FileEntry], to peer: PaneModel, folder: String) {
        guard let browser = model.browser, let target = peer.browser else { return }
        let paths = entries.map(\.path)
        let sourceRemote = browser as? RemoteBrowser
        let targetRemote = target as? RemoteBrowser
        switch (browser.machine, target.machine) {
        case (nil, nil):
            copyLocally(paths, into: folder, on: target)
        case let (nil, server?):
            settleNames(paths, into: folder, on: target) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .upload, sources: paths, from: nil, to: server, destination: folder, collision: collision,
                    useSudoTo: targetRemote?.isSudoActive ?? false, sudoPasswordTo: targetRemote?.activeSudoPassword
                ))
            }
        case let (server?, nil):
            settleNames(paths, into: folder, on: target) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .download, sources: paths, from: server, to: nil, destination: folder, collision: collision,
                    useSudoFrom: sourceRemote?.isSudoActive ?? false, sudoPasswordFrom: sourceRemote?.activeSudoPassword
                ))
            }
        case let (source?, other?):
            settleNames(paths, into: folder, on: target) { collision in
                TransferQueue.shared.enqueue(TransferJob(
                    direction: .relay, sources: paths, from: source, to: other, destination: folder, collision: collision,
                    useSudoFrom: sourceRemote?.isSudoActive ?? false, sudoPasswordFrom: sourceRemote?.activeSudoPassword,
                    useSudoTo: targetRemote?.isSudoActive ?? false, sudoPasswordTo: targetRemote?.activeSudoPassword
                ))
            }
        }
    }

    private func copyLocally(_ paths: [String], into folder: String, on destination: FileBrowser) {
        settleNames(paths, into: folder, on: destination, mergesFolders: false) { [weak self] collision in
            do {
                try TransferPlacement.copyLocally(paths, into: folder, collision)
            } catch {
                self?.problem = error.localizedDescription
                self?.scheduleRender()
            }
            destination.reload()
        }
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .numeric, time: .shortened)
    }

    private func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private final class FilePaneMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

@MainActor
private final class FileCrumbNSView: NSView {
    private let path: String
    private let onOpen: (String) -> Void
    private let onDrop: (FileDragPayload, String) -> Void
    private let btn = NSButton()
    private static let dragType = NSPasteboard.PasteboardType(FileDragPayload.type.identifier)

    init(name: String, path: String, onOpen: @escaping (String) -> Void, onDrop: @escaping (FileDragPayload, String) -> Void) {
        self.path = path
        self.onOpen = onOpen
        self.onDrop = onDrop
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6

        btn.title = name
        btn.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        btn.imagePosition = .imageLeading
        btn.isBordered = false
        btn.font = RXNativeFont.body
        btn.contentTintColor = RXNativeColor.ink
        btn.target = self
        btn.action = #selector(tapped)
        btn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(btn)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            btn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            btn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            btn.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        registerForDraggedTypes([Self.dragType, .fileURL])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func tapped() { onOpen(path) }

    override func draggingEntered(_: NSDraggingInfo) -> NSDragOperation {
        layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.14).cgColor
        return .copy
    }

    override func draggingExited(_: NSDraggingInfo?) {
        layer?.backgroundColor = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        layer?.backgroundColor = nil
        let pb = sender.draggingPasteboard
        if let data = pb.data(forType: Self.dragType),
           let payload = try? JSONDecoder().decode(FileDragPayload.self, from: data) {
            onDrop(payload, path)
            return true
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onDrop(FileDragPayload(machine: nil, paths: urls.map(\.path)), path)
            return true
        }
        return false
    }
}

// MARK: - Virtualized AppKit File List

private final class FilePaneTableView: NSTableView {
    var contextMenuProvider: ((Int) -> NSMenu?)?
    var onFocus: (() -> Void)?
    var onActivateSelected: (() -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onPasteFiles: (() -> Void)?
    var onDragExited: (() -> Void)?

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        onDragExited?()
    }

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onFocus?()
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return contextMenuProvider?(row)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 36 || event.keyCode == 76 {
            onActivateSelected?()
            return
        }
        if event.keyCode == 51, flags == .command {
            onDeleteSelected?()
            return
        }
        if event.keyCode == 9, flags == .command {
            onPasteFiles?()
            return
        }
        super.keyDown(with: event)
    }

    @objc func paste(_: Any?) {
        onPasteFiles?()
    }
}

@MainActor
private final class FilePaneTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private static let fileColID = NSUserInterfaceItemIdentifier("name")
    private static let dateColID = NSUserInterfaceItemIdentifier("modified")
    private static let sizeColID = NSUserInterfaceItemIdentifier("size")
    private static let kindColID = NSUserInterfaceItemIdentifier("kind")
    private static let folderBlue = NSColor(srgbRed: 0.42, green: 0.71, blue: 0.96, alpha: 1.0)
    private static let dragType = NSPasteboard.PasteboardType(FileDragPayload.type.identifier)

    private struct RenderSnapshot: Equatable {
        let browserID: UUID
        let browserPath: String
        let entriesSignature: [String]
        let sort: PaneModel.SortColumn
        let ascending: Bool
        let isLoading: Bool
        let error: String?
    }

    private let scrollView = NSScrollView()
    private let tableView = FilePaneTableView()
    private let statusContainer = NSStackView()
    private let spinner = NSProgressIndicator()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = RXNativeButton(title: String(localized: "Try Again"), style: .tonal, size: .small)

    private var browserID = UUID()
    private var browserPath = "/"
    private var machine: RDMachine?
    private var entries: [FileEntry] = []
    private var peerTitle: String?
    private var peerIsLocal = false
    private var sort: PaneModel.SortColumn = .name
    private var ascending = true
    private var lastSnapshot: RenderSnapshot?
    private var isSyncingSelection = false
    private var isUpdatingSort = false
    private var isDropTargeted = false

    private var isLocal: Bool { machine == nil }
    private var showsParentRow: Bool { browserPath != "/" }

    var onFocus: (() -> Void)?
    var onSortChange: ((PaneModel.SortColumn, Bool) -> Void)?
    var onSelectionChange: ((Set<String>) -> Void)?
    var onDropTargetedChange: ((Bool) -> Void)?
    var onActivate: ((Bool, FileEntry?, String) -> Void)?
    var onCopyToPeer: (([FileEntry]) -> Void)?
    var onRename: ((FileEntry) -> Void)?
    var onDelete: (([FileEntry]) -> Void)?
    var onNewFolder: (() -> Void)?
    var onUpload: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onArrive: ((FileDragPayload, String) -> Void)?

    private var menuRowTarget: Int = -1

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root
        setupUI()
    }

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        tableView.headerView = NSTableHeaderView()
        tableView.usesAutomaticRowHeights = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.rowSizeStyle = .custom
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.gridStyleMask = []
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.registerForDraggedTypes([Self.dragType, .fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)

        let nameCol = NSTableColumn(identifier: Self.fileColID)
        nameCol.title = String(localized: "Name")
        nameCol.minWidth = 180
        nameCol.width = 280
        nameCol.resizingMask = .autoresizingMask
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: "name", ascending: true)
        tableView.addTableColumn(nameCol)

        let dateCol = NSTableColumn(identifier: Self.dateColID)
        dateCol.title = String(localized: "Date Modified")
        dateCol.minWidth = 110
        dateCol.width = 136
        dateCol.maxWidth = 220
        dateCol.resizingMask = .userResizingMask
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: "modified", ascending: true)
        tableView.addTableColumn(dateCol)

        let sizeCol = NSTableColumn(identifier: Self.sizeColID)
        sizeCol.title = String(localized: "Size")
        sizeCol.minWidth = 64
        sizeCol.width = 78
        sizeCol.maxWidth = 140
        sizeCol.resizingMask = .userResizingMask
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: "size", ascending: true)
        tableView.addTableColumn(sizeCol)

        let kindCol = NSTableColumn(identifier: Self.kindColID)
        kindCol.title = String(localized: "Kind")
        kindCol.minWidth = 56
        kindCol.width = 74
        kindCol.maxWidth = 160
        kindCol.resizingMask = .userResizingMask
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: "kind", ascending: true)
        tableView.addTableColumn(kindCol)

        tableView.onFocus = { [weak self] in self?.onFocus?() }
        tableView.onActivateSelected = { [weak self] in self?.activateSelected() }
        tableView.onDeleteSelected = { [weak self] in self?.deleteSelected() }
        tableView.onPasteFiles = { [weak self] in self?.pasteFilesFromClipboard() }
        tableView.onDragExited = { [weak self] in self?.setDropTargeted(false) }
        tableView.contextMenuProvider = { [weak self] row in self?.buildMenu(forRow: row) }

        scrollView.documentView = tableView
        view.addSubview(scrollView)

        statusContainer.orientation = .vertical
        statusContainer.alignment = .centerX
        statusContainer.spacing = RX.Space.s2
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false

        errorLabel.font = RXNativeFont.body
        errorLabel.textColor = RXNativeColor.inkSecondary
        errorLabel.alignment = .center
        errorLabel.maximumNumberOfLines = 0
        errorLabel.preferredMaxLayoutWidth = 280

        retryButton.target = self
        retryButton.action = #selector(handleRetry)

        statusContainer.addArrangedSubview(spinner)
        statusContainer.addArrangedSubview(errorLabel)
        statusContainer.addArrangedSubview(retryButton)
        view.addSubview(statusContainer)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            statusContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusContainer.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: RX.Space.s6),
            statusContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -RX.Space.s6),
        ])
    }

    func update(
        browserID: UUID,
        browserPath: String,
        machine: RDMachine?,
        entries: [FileEntry],
        selection: Set<String>,
        sort: PaneModel.SortColumn,
        ascending: Bool,
        peerTitle: String?,
        peerIsLocal: Bool,
        isLoading: Bool,
        error: String?
    ) {
        self.peerTitle = peerTitle
        self.peerIsLocal = peerIsLocal
        self.machine = machine

        let signature = entries.map { "\($0.path)|\($0.size ?? -1)|\($0.modified?.timeIntervalSince1970 ?? 0)|\($0.permissions)" }
        let snapshot = RenderSnapshot(
            browserID: browserID,
            browserPath: browserPath,
            entriesSignature: signature,
            sort: sort,
            ascending: ascending,
            isLoading: isLoading,
            error: error
        )

        let needsReload = snapshot != lastSnapshot
        if needsReload {
            let pathChanged = browserID != self.browserID || browserPath != self.browserPath
            self.browserID = browserID
            self.browserPath = browserPath
            self.entries = entries
            self.sort = sort
            self.ascending = ascending
            lastSnapshot = snapshot

            isUpdatingSort = true
            let key: String = switch sort {
            case .name: "name"
            case .modified: "modified"
            case .size: "size"
            case .kind: "kind"
            }
            tableView.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
            isUpdatingSort = false

            tableView.reloadData()
            if pathChanged {
                tableView.scrollRowToVisible(0)
            }
            updateStatusOverlay(isLoading: isLoading, error: error, isEmpty: entries.isEmpty)
        }

        syncSelection(to: selection)
    }

    private func updateStatusOverlay(isLoading: Bool, error: String?, isEmpty: Bool) {
        if let error {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            errorLabel.stringValue = error
            errorLabel.isHidden = false
            retryButton.isHidden = false
            statusContainer.isHidden = false
        } else if isLoading, isEmpty {
            errorLabel.isHidden = true
            retryButton.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
            statusContainer.isHidden = false
        } else {
            spinner.stopAnimation(nil)
            statusContainer.isHidden = true
        }
    }

    private func entry(forRow row: Int) -> FileEntry? {
        guard row >= 0 else { return nil }
        let index = showsParentRow ? row - 1 : row
        guard index >= 0, index < entries.count else { return nil }
        return entries[index]
    }

    private func isParentRow(_ row: Int) -> Bool {
        showsParentRow && row == 0
    }

    private func selectedEntries() -> [FileEntry] {
        tableView.selectedRowIndexes.compactMap { entry(forRow: $0) }
    }

    private func syncSelection(to selection: Set<String>) {
        var indexes = IndexSet()
        let offset = showsParentRow ? 1 : 0
        for (i, item) in entries.enumerated() where selection.contains(item.path) {
            indexes.insert(i + offset)
        }
        guard tableView.selectedRowIndexes != indexes else { return }
        isSyncingSelection = true
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
        isSyncingSelection = false
    }

    private func setDropTargeted(_ targeted: Bool) {
        guard isDropTargeted != targeted else { return }
        isDropTargeted = targeted
        view.layer?.backgroundColor = targeted ? RXNativeColor.accent.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        onDropTargetedChange?(targeted)
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in _: NSTableView) -> Int {
        entries.count + (showsParentRow ? 1 : 0)
    }

    func tableView(_: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !isUpdatingSort, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else { return }
        _ = oldDescriptors
        let col: PaneModel.SortColumn = switch key {
        case "modified": .modified
        case "size": .size
        case "kind": .kind
        default: .name
        }
        onSortChange?(col, descriptor.ascending)
    }

    // MARK: NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colID = tableColumn?.identifier else { return nil }
        let parent = isParentRow(row)
        let item = parent ? nil : entry(forRow: row)

        if colID == Self.fileColID {
            let cellID = NSUserInterfaceItemIdentifier("fileNameCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? FileNameCellView)
                ?? FileNameCellView(identifier: cellID)
            if parent {
                cell.configure(
                    symbol: "folder.fill",
                    iconColor: Self.folderBlue,
                    name: "..",
                    permissions: ""
                )
            } else if let item {
                let isDir = item.isDirectory
                cell.configure(
                    symbol: isDir ? "folder.fill" : FileIcon.symbol(for: item),
                    iconColor: isDir ? Self.folderBlue : RXNativeColor.inkSecondary,
                    name: item.name,
                    permissions: item.permissions
                )
            }
            return cell
        }

        let cellID = NSUserInterfaceItemIdentifier("fileTextCell-\(colID.rawValue)")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? FileTextCellView)
            ?? FileTextCellView(identifier: cellID, monospacedDigits: colID == Self.sizeColID)

        if parent || item == nil {
            cell.setText("")
        } else if let item {
            switch colID {
            case Self.dateColID:
                cell.setText(item.modified.map(FilePaneNSView.date) ?? "")
            case Self.sizeColID:
                cell.setText(item.isDirectory ? "- -" : RXFormat.bytesString(Double(item.size ?? 0)))
            case Self.kindColID:
                cell.setText(NSLocalizedString(item.kind, comment: ""))
            default:
                cell.setText("")
            }
        }
        return cell
    }

    func tableViewSelectionDidChange(_: Notification) {
        guard !isSyncingSelection else { return }
        let paths = Set(tableView.selectedRowIndexes.compactMap { entry(forRow: $0)?.path })
        onSelectionChange?(paths)
    }

    // MARK: Actions

    @objc private func handleDoubleClick() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }
        if isParentRow(row) {
            let parentPath = (browserPath as NSString).deletingLastPathComponent
            onActivate?(true, nil, parentPath.isEmpty ? "/" : parentPath)
        } else if let item = entry(forRow: row) {
            onActivate?(false, item, item.path)
        }
    }

    @objc private func handleRetry() {
        onRefresh?()
    }

    private func activateSelected() {
        let rows = tableView.selectedRowIndexes
        guard rows.count == 1, let row = rows.first else { return }
        if isParentRow(row) {
            let parentPath = (browserPath as NSString).deletingLastPathComponent
            onActivate?(true, nil, parentPath.isEmpty ? "/" : parentPath)
        } else if let item = entry(forRow: row) {
            onActivate?(false, item, item.path)
        }
    }

    private func deleteSelected() {
        let targets = selectedEntries()
        guard !targets.isEmpty else { return }
        onDelete?(targets)
    }

    private func pasteFilesFromClipboard() {
        let pb = NSPasteboard.general
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty
        else { return }
        onArrive?(FileDragPayload(machine: nil, paths: urls.map(\.path)), browserPath)
    }

    // MARK: Context Menu

    private func buildMenu(forRow row: Int) -> NSMenu? {
        menuRowTarget = row
        let menu = NSMenu()
        menu.delegate = self

        // 1. Parent row ("..")
        if isParentRow(row) {
            let enter = NSMenuItem(title: String(localized: "Enter Directory"), action: #selector(menuOpenParent), keyEquivalent: "")
            enter.target = self
            menu.addItem(enter)
            let copyPath = NSMenuItem(title: String(localized: "Copy Path"), action: #selector(menuCopyParentPath), keyEquivalent: "")
            copyPath.target = self
            menu.addItem(copyPath)
            menu.addItem(.separator())
            appendDirectoryMenuItems(to: menu)
            return menu
        }

        // 2. Empty area
        guard row >= 0, let item = entry(forRow: row) else {
            let newFolder = NSMenuItem(title: String(localized: "New Folder…"), action: #selector(menuNewFolder), keyEquivalent: "")
            newFolder.target = self
            menu.addItem(newFolder)
            if !isLocal {
                let upload = NSMenuItem(title: String(localized: "Upload Files…"), action: #selector(menuUpload), keyEquivalent: "")
                upload.target = self
                menu.addItem(upload)
            }
            menu.addItem(.separator())
            let refresh = NSMenuItem(title: String(localized: "Refresh"), action: #selector(menuRefresh), keyEquivalent: "")
            refresh.target = self
            menu.addItem(refresh)
            let copyPath = NSMenuItem(title: String(localized: "Copy Path"), action: #selector(menuCopyCurrentPath), keyEquivalent: "")
            copyPath.target = self
            menu.addItem(copyPath)
            return menu
        }

        // 3. Selected file / folder row(s)
        let sel = selectedEntries()
        let targets = sel.contains(where: { $0.path == item.path }) ? sel : [item]
        let isSingle = targets.count == 1
        var addedPrimary = false

        if isSingle, item.isDirectory || isLocal {
            let title = item.isDirectory ? String(localized: "Enter Directory") : String(localized: "Open")
            let open = NSMenuItem(title: title, action: #selector(menuOpen), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
            addedPrimary = true
        }
        if let peerTitle {
            let transferTitle: String = switch (isLocal, peerIsLocal) {
            case (true, false): String(localized: "Upload")
            case (false, true): String(localized: "Download")
            default: String(localized: "Copy to \(peerTitle)")
            }
            let copyPeer = NSMenuItem(title: transferTitle, action: #selector(menuCopyToPeer), keyEquivalent: "")
            copyPeer.target = self
            menu.addItem(copyPeer)
            addedPrimary = true
        }
        if addedPrimary {
            menu.addItem(.separator())
        }

        appendDirectoryMenuItems(to: menu)
        menu.addItem(.separator())

        if isSingle {
            let rename = NSMenuItem(title: String(localized: "Rename…"), action: #selector(menuRename), keyEquivalent: "")
            rename.target = self
            menu.addItem(rename)
        }
        let copyPath = NSMenuItem(title: String(localized: "Copy Path"), action: #selector(menuCopyPath), keyEquivalent: "")
        copyPath.target = self
        menu.addItem(copyPath)
        menu.addItem(.separator())

        let deleteTitle = isSingle ? String(localized: "Delete…") : String(localized: "Delete \(targets.count) Items…")
        let delete = NSMenuItem(title: deleteTitle, action: #selector(menuDelete), keyEquivalent: "")
        delete.target = self
        menu.addItem(delete)
        return menu
    }

    private func appendDirectoryMenuItems(to menu: NSMenu) {
        let newFolder = NSMenuItem(title: String(localized: "New Folder…"), action: #selector(menuNewFolder), keyEquivalent: "")
        newFolder.target = self
        menu.addItem(newFolder)
        if !isLocal {
            let upload = NSMenuItem(title: String(localized: "Upload Files…"), action: #selector(menuUpload), keyEquivalent: "")
            upload.target = self
            menu.addItem(upload)
        }
        let refresh = NSMenuItem(title: String(localized: "Refresh"), action: #selector(menuRefresh), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
    }

    private func parentDirectoryPath() -> String {
        let parent = (browserPath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    private func targetEntriesForMenu() -> [FileEntry] {
        guard let item = entry(forRow: menuRowTarget) else { return [] }
        let sel = selectedEntries()
        return sel.contains(where: { $0.path == item.path }) ? sel : [item]
    }

    @objc private func menuOpen() {
        guard let item = entry(forRow: menuRowTarget) else { return }
        onActivate?(false, item, item.path)
    }

    @objc private func menuOpenParent() {
        onActivate?(true, nil, parentDirectoryPath())
    }

    @objc private func menuCopyToPeer() {
        let targets = targetEntriesForMenu()
        guard !targets.isEmpty else { return }
        onCopyToPeer?(targets)
    }

    @objc private func menuRename() {
        guard let item = entry(forRow: menuRowTarget) else { return }
        onRename?(item)
    }

    @objc private func menuCopyPath() {
        let targets = targetEntriesForMenu()
        guard !targets.isEmpty else { return }
        Dialogs.sendPasteboard(str: targets.map(\.path).joined(separator: "\n"))
    }

    @objc private func menuCopyParentPath() {
        Dialogs.sendPasteboard(str: parentDirectoryPath())
    }

    @objc private func menuCopyCurrentPath() {
        Dialogs.sendPasteboard(str: browserPath)
    }

    @objc private func menuDelete() {
        let targets = targetEntriesForMenu()
        guard !targets.isEmpty else { return }
        onDelete?(targets)
    }

    @objc private func menuNewFolder() {
        onNewFolder?()
    }

    @objc private func menuUpload() {
        onUpload?()
    }

    @objc private func menuRefresh() {
        onRefresh?()
    }

    // MARK: Drag and Drop

    func tableView(_: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let item = entry(forRow: row) else { return nil }
        let pbItem = NSPasteboardItem()
        let payload = FileDragPayload(machine: machine?.id.uuidString, paths: [item.path])
        if let data = try? JSONEncoder().encode(payload) {
            pbItem.setData(data, forType: Self.dragType)
        }
        if isLocal {
            pbItem.setString(URL(fileURLWithPath: item.path).absoluteString, forType: .fileURL)
        }
        return pbItem
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        let pb = info.draggingPasteboard
        let hasTamio = pb.availableType(from: [Self.dragType]) != nil
        let hasFile = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        guard hasTamio || hasFile else { return [] }

        if op == .on, row >= 0 {
            if isParentRow(row) || entry(forRow: row)?.isDirectory == true {
                setDropTargeted(false)
                return .copy
            }
        }
        tableView.setDropRow(-1, dropOperation: .on)
        setDropTargeted(true)
        return .copy
    }

    func tableView(_: NSTableView, draggingSession _: NSDraggingSession, endedAt _: NSPoint, operation _: NSDragOperation) {
        setDropTargeted(false)
    }

    func tableView(_: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
        defer { setDropTargeted(false) }
        let targetFolder: String
        if op == .on, row >= 0 {
            if isParentRow(row) {
                let parent = (browserPath as NSString).deletingLastPathComponent
                targetFolder = parent.isEmpty ? "/" : parent
            } else if let item = entry(forRow: row), item.isDirectory {
                targetFolder = item.path
            } else {
                targetFolder = browserPath
            }
        } else {
            targetFolder = browserPath
        }

        let pb = info.draggingPasteboard
        if let items = pb.pasteboardItems {
            var mergedPaths: [String] = []
            var sourceMachine: String?
            for pbItem in items {
                if let data = pbItem.data(forType: Self.dragType),
                   let payload = try? JSONDecoder().decode(FileDragPayload.self, from: data)
                {
                    if sourceMachine == nil { sourceMachine = payload.machine }
                    mergedPaths.append(contentsOf: payload.paths)
                }
            }
            if !mergedPaths.isEmpty {
                var seen = Set<String>()
                let unique = mergedPaths.filter { seen.insert($0).inserted }
                onArrive?(FileDragPayload(machine: sourceMachine, paths: unique), targetFolder)
                return true
            }
        }

        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onArrive?(FileDragPayload(machine: nil, paths: urls.map(\.path)), targetFolder)
            return true
        }
        return false
    }
}

private final class FileNameCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let permLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = RXNativeFont.body
        nameLabel.textColor = RXNativeColor.ink
        nameLabel.lineBreakMode = .byCharWrapping
        nameLabel.maximumNumberOfLines = 0
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        permLabel.translatesAutoresizingMaskIntoConstraints = false
        permLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        permLabel.textColor = RXNativeColor.inkSecondary
        permLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [nameLabel, permLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        textStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(textStack)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: RX.Space.s2),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s2),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(symbol: String, iconColor: NSColor, name: String, permissions: String) {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        iconView.image = img
        iconView.contentTintColor = iconColor
        nameLabel.stringValue = name
        permLabel.stringValue = permissions
        permLabel.isHidden = permissions.isEmpty
    }
}

private final class FileTextCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, monospacedDigits: Bool) {
        super.init(frame: .zero)
        self.identifier = identifier

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = monospacedDigits ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: 12)
        label.textColor = RXNativeColor.inkSecondary
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func setText(_ text: String) {
        label.stringValue = text
    }
}

@MainActor
private final class SudoElevationSheetVC: NSViewController, NSTextFieldDelegate {
    private let serverName: String
    private var initialPassword: String
    private let onPasswordChanged: (String) -> Void
    private var onConfirm: () -> Void
    private var onCancel: () -> Void

    func configureCallbacks(onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    private let passwordField = NSSecureTextField()
    private let spinner = NSProgressIndicator()
    private let busyLabel = NSTextField(labelWithString: String(localized: "Elevating SFTP…"))
    private let cancelBtn = RXNativeButton(title: String(localized: "Cancel"), style: .secondary)
    private let confirmBtn = RXNativeButton(title: String(localized: "Enable sudo"), style: .primary)

    init(
        serverName: String,
        initialPassword: String,
        onPasswordChanged: @escaping (String) -> Void,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.serverName = serverName
        self.initialPassword = initialPassword
        self.onPasswordChanged = onPasswordChanged
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 196))
        view = root

        let icon = NSImageView(image: NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil)!)
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
        let title = NSTextField(labelWithString: String(localized: "Use sudo for remote files"))
        title.font = RXNativeFont.sheetTitle
        title.textColor = RXNativeColor.ink
        let head = NSStackView(views: [icon, title])
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 8

        let desc = NSTextField(wrappingLabelWithString: String(localized: "Switches this SFTP pane on \(serverName) to a privileged sftp-server without elevating your SSH terminal. The password is kept only in memory for this session and is never saved."))
        desc.font = RXNativeFont.help
        desc.textColor = RXNativeColor.inkSecondary

        passwordField.placeholderString = String(localized: "Sudo password (leave empty if passwordless)")
        passwordField.stringValue = initialPassword
        passwordField.font = RXNativeFont.mono
        passwordField.delegate = self
        passwordField.target = self
        passwordField.action = #selector(onSubmit)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        busyLabel.font = RXNativeFont.help
        busyLabel.textColor = RXNativeColor.inkSecondary
        busyLabel.isHidden = true

        cancelBtn.keyEquivalent = "\u{1b}"
        cancelBtn.target = self
        cancelBtn.action = #selector(onCancelTapped)

        confirmBtn.keyEquivalent = "\r"
        confirmBtn.target = self
        confirmBtn.action = #selector(onSubmit)

        let footer = NSStackView(views: [spinner, busyLabel, NSView(), cancelBtn, confirmBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8

        let stack = NSStackView(views: [head, desc, passwordField, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = RX.Space.s4
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: RX.Space.s5),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -RX.Space.s5),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: RX.Space.s5),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -RX.Space.s5),
            desc.widthAnchor.constraint(equalTo: stack.widthAnchor),
            passwordField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    func update(password: String, busy: Bool) {
        if passwordField.stringValue != password { passwordField.stringValue = password }
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        busyLabel.isHidden = !busy
        cancelBtn.isEnabled = !busy
        confirmBtn.isEnabled = !busy
    }

    func controlTextDidChange(_: Notification) {
        onPasswordChanged(passwordField.stringValue)
    }

    @objc private func onSubmit() {
        if confirmBtn.isEnabled { onConfirm() }
    }

    @objc private func onCancelTapped() {
        if cancelBtn.isEnabled { onCancel() }
    }
}

/// Gathers the URLs of a Finder drop, which arrive one at a time.
private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    private var remaining: Int
    private let done: ([URL]) -> Void

    init(count: Int, done: @escaping ([URL]) -> Void) {
        remaining = count
        self.done = done
    }

    func add(_ url: URL?) {
        lock.lock()
        if let url { urls.append(url) }
        remaining -= 1
        let finished = remaining == 0
        let all = urls
        lock.unlock()
        if finished, !all.isEmpty { done(all) }
    }
}

enum FileIcon {
    static func symbol(for entry: FileEntry) -> String {
        switch entry.kind {
        case "image": "photo"
        case "archive": "doc.zipper"
        case "video": "film"
        case "audio": "waveform"
        case "pdf": "doc.richtext"
        case "script": "chevron.left.forwardslash.chevron.right"
        case "alias": "arrowshape.turn.up.right"
        default: "doc.text"
        }
    }
}

// MARK: - Transfers (Pure AppKit)

@MainActor
private final class TransferBarNSView: NSView {
    private let queue = TransferQueue.shared
    private var expanded = false
    private var cancellables = Set<AnyCancellable>()
    private var jobCancellable: AnyCancellable?
    private weak var observedJob: TransferJob?

    private let rootStack = NSStackView()
    private let topHair = NSView()
    private let listScroll = NSScrollView()
    private let listStack = NSStackView()
    private let toggleBtn = NSButton(title: "", target: nil, action: nil)
    private let statusIcon = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let pctLabel = NSTextField(labelWithString: "")
    private let rateLabel = NSTextField(labelWithString: "")
    private let etaLabel = NSTextField(labelWithString: "")
    private let cancelBtn = NSButton()
    private let clearBtn = RXNativeButton(title: String(localized: "Clear"), style: .secondary, size: .small)
    private var rowCache: [TransferJob.ID: TransferRowNSView] = [:]
    private var lastRenderedJobIDs: [TransferJob.ID] = []

    var onHeightChange: (() -> Void)?

    var preferredHeight: CGFloat {
        if queue.jobs.isEmpty { return 0 }
        let listH: CGFloat = expanded ? min(220, CGFloat(queue.jobs.count) * 51) : 0
        return 45 + listH
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = RXNativeColor.surface.cgColor
        setupUI()
        queue.onFinish = { job in
            NotificationCenter.default.post(name: .transferFinished, object: job)
            TransferNotifier.finished(job)
        }
        queue.$jobs
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refresh()
            }
            .store(in: &cancellables)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RXNativeColor.surface.cgColor
            topHair.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            for sub in listStack.arrangedSubviews where !(sub is TransferRowNSView) {
                sub.layer?.backgroundColor = RXNativeColor.hairline.cgColor
            }
        }
    }

    private func setupUI() {
        topHair.wantsLayer = true
        topHair.layer?.backgroundColor = RXNativeColor.hairline.cgColor
        topHair.translatesAutoresizingMaskIntoConstraints = false
        topHair.heightAnchor.constraint(equalToConstant: 1).isActive = true

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let doc = TransferFlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(listStack)
        listScroll.documentView = doc
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.borderType = .noBorder
        listScroll.isHidden = true
        listScroll.translatesAutoresizingMaskIntoConstraints = false

        toggleBtn.isBordered = false
        toggleBtn.font = RXNativeFont.bodyStrong
        toggleBtn.imagePosition = .imageLeading
        toggleBtn.target = self
        toggleBtn.action = #selector(onToggle)

        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([statusIcon.widthAnchor.constraint(equalToConstant: 14), statusIcon.heightAnchor.constraint(equalToConstant: 14)])
        statusLabel.font = RXNativeFont.body
        statusLabel.lineBreakMode = .byTruncatingMiddle

        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.style = .bar
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true

        pctLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        rateLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        rateLabel.textColor = RXNativeColor.inkSecondary
        etaLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        etaLabel.textColor = RXNativeColor.inkSecondary

        cancelBtn.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: String(localized: "Cancel"))
        cancelBtn.isBordered = false
        cancelBtn.target = self
        cancelBtn.action = #selector(onCancelCurrent)

        clearBtn.target = self
        clearBtn.action = #selector(onClear)

        let summary = NSStackView(views: [toggleBtn, statusIcon, statusLabel, progressBar, pctLabel, rateLabel, etaLabel, cancelBtn, NSView(), clearBtn])
        summary.orientation = .horizontal
        summary.alignment = .centerY
        summary.spacing = RX.Space.s3
        summary.edgeInsets = NSEdgeInsets(top: 0, left: RX.Space.s4, bottom: 0, right: RX.Space.s4)
        summary.translatesAutoresizingMaskIntoConstraints = false
        summary.heightAnchor.constraint(equalToConstant: 44).isActive = true

        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(topHair)
        rootStack.addArrangedSubview(listScroll)
        rootStack.addArrangedSubview(summary)
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            topHair.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            listScroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            summary.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            doc.leadingAnchor.constraint(equalTo: listScroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: listScroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: listScroll.contentView.topAnchor),
            listStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: doc.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])
    }

    private func refresh() {
        toggleBtn.title = String(localized: "Transfers (\(queue.jobs.count))")
        toggleBtn.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))

        let current = queue.jobs.first(where: { $0.state == .running })
        if observedJob !== current {
            observedJob = current
            jobCancellable = current?.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.updateSummaryOnly()
                }
        }
        updateSummaryOnly()

        listScroll.isHidden = !expanded || queue.jobs.isEmpty
        if expanded {
            let reversedIDs = queue.jobs.reversed().map(\.id)
            let validIDs = Set(reversedIDs)
            for id in rowCache.keys where !validIDs.contains(id) {
                rowCache.removeValue(forKey: id)
            }
            if reversedIDs != lastRenderedJobIDs || listStack.arrangedSubviews.isEmpty {
                lastRenderedJobIDs = reversedIDs
                listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
                for job in queue.jobs.reversed() {
                    let row = rowCache[job.id] ?? {
                        let v = TransferRowNSView(job: job)
                        rowCache[job.id] = v
                        return v
                    }()
                    row.refresh()
                    listStack.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                    let hair = NSView()
                    hair.wantsLayer = true
                    hair.layer?.backgroundColor = RXNativeColor.hairline.cgColor
                    hair.translatesAutoresizingMaskIntoConstraints = false
                    hair.heightAnchor.constraint(equalToConstant: 1).isActive = true
                    listStack.addArrangedSubview(hair)
                    hair.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
                }
            } else {
                for job in queue.jobs {
                    rowCache[job.id]?.refresh()
                }
            }
        }
        invalidateIntrinsicContentSize()
        onHeightChange?()
    }

    private func updateSummaryOnly() {
        if let current = observedJob {
            statusIcon.isHidden = false
            statusIcon.image = NSImage(systemSymbolName: current.direction == .download ? "arrow.down" : "arrow.up", accessibilityDescription: nil)
            statusIcon.contentTintColor = RXNativeColor.accent
            statusLabel.stringValue = current.currentFile.isEmpty ? current.title : current.currentFile
            statusLabel.textColor = RXNativeColor.ink
            progressBar.isHidden = false
            progressBar.doubleValue = current.fraction
            pctLabel.isHidden = false
            pctLabel.rxSetNumericText("\(Int(current.fraction * 100))%")
            rateLabel.isHidden = false
            rateLabel.rxSetNumericText(RXFormat.rateString(Double(current.bytesPerSecond)))
            if let left = current.secondsLeft {
                etaLabel.isHidden = false
                etaLabel.rxSetNumericText(String(localized: "\(RXFormat.duration(left)) left"))
            } else {
                etaLabel.isHidden = true
            }
            cancelBtn.isHidden = false
            clearBtn.isHidden = true
        } else {
            statusIcon.isHidden = true
            statusLabel.stringValue = queue.jobs.contains { $0.state == .failed } ? String(localized: "Some transfers failed") : String(localized: "All done")
            statusLabel.textColor = RXNativeColor.inkSecondary
            progressBar.isHidden = true
            pctLabel.isHidden = true
            rateLabel.isHidden = true
            etaLabel.isHidden = true
            cancelBtn.isHidden = true
            clearBtn.isHidden = false
        }
    }

    @objc private func onToggle() { expanded.toggle(); refresh() }
    @objc private func onCancelCurrent() { if let observedJob { queue.cancel(observedJob) } }
    @objc private func onClear() { queue.clearFinished() }
}

private final class TransferFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class TransferRowNSView: NSView {
    private let job: TransferJob
    private var cancellable: AnyCancellable?
    private let icon = NSImageView()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let bar = NSProgressIndicator()
    private let actionBtn = RXNativeButton(title: "", style: .secondary, size: .small)

    init(job: TransferJob) {
        self.job = job
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true

        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18)])
        titleLabel.font = RXNativeFont.body
        titleLabel.textColor = RXNativeColor.ink
        subtitleLabel.font = RXNativeFont.help

        let col = NSStackView(views: [titleLabel, subtitleLabel])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 2

        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.style = .bar
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.widthAnchor.constraint(equalToConstant: 120).isActive = true

        actionBtn.target = self
        actionBtn.action = #selector(onAction)

        let row = NSStackView(views: [icon, col, NSView(), bar, actionBtn])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = RX.Space.s3
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s4),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])

        cancellable = job.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func refresh() {
        titleLabel.stringValue = job.title
        let sub: String = switch job.state {
        case .queued: String(localized: "Waiting")
        case .running: String(localized: "\(RXFormat.bytesString(Double(job.doneBytes))) of \(RXFormat.bytesString(Double(job.totalBytes))) · \(RXFormat.rateString(Double(job.bytesPerSecond)))")
        case .done: String(localized: "Done · \(RXFormat.bytesString(Double(job.totalBytes))) into \(job.destination)")
        case .failed: String(localized: "Failed")
        case .cancelled: String(localized: "Cancelled")
        }
        subtitleLabel.stringValue = job.error ?? sub
        subtitleLabel.textColor = job.error == nil ? RXNativeColor.inkSecondary : RXNativeColor.danger

        let sym: String = switch job.state {
        case .done: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.circle"
        default: job.direction == .download ? "arrow.down.circle" : "arrow.up.circle"
        }
        let tint: NSColor = switch job.state {
        case .done: RXNativeColor.success
        case .failed: RXNativeColor.danger
        default: RXNativeColor.accent
        }
        icon.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)
        icon.contentTintColor = tint

        if job.state == .running || job.state == .queued {
            bar.isHidden = false
            bar.doubleValue = job.fraction
            actionBtn.isHidden = false
            actionBtn.title = String(localized: "Cancel")
        } else if job.state == .failed || job.state == .cancelled {
            bar.isHidden = true
            actionBtn.isHidden = false
            actionBtn.title = String(localized: "Retry")
        } else {
            bar.isHidden = true
            actionBtn.isHidden = true
        }
    }

    @objc private func onAction() {
        if job.state == .running || job.state == .queued {
            TransferQueue.shared.cancel(job)
        } else {
            TransferQueue.shared.retry(job)
        }
    }
}

enum FileTransferSessionActions {
    /// Closes a server's SFTP session.
    @MainActor
    static func close(_ context: FileTransferContext) {
        if context.isProgressRunning || !TransferQueue.shared.active.isEmpty {
            Dialogs.requiresConfirmation(
                message: String(localized: "Close the file transfer on \(context.machine.name)?"),
                informative: String(localized: "A transfer is still running and will be interrupted."),
                confirmTitle: String(localized: "Close"),
                destructive: true
            ) { confirmed in
                if confirmed { FileTransferManager.shared.end(for: context.id) }
            }
        } else {
            FileTransferManager.shared.end(for: context.id)
        }
    }
}

/// A transfer that ends while Tamio is in the background says so in a
/// notification; one in front of the user shows in the transfer bar.
@MainActor
enum TransferNotifier {
    private static var asked = false

    static func finished(_ job: TransferJob) {
        let inFront = Mac.isFrontmost
        guard !inFront, job.state != .cancelled else { return log("in front: no notification") }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        switch job.state {
        case .done:
            content.title = job.direction == .download ? String(localized: "Download finished") : String(localized: "Upload finished")
            content.body = job.title
        default:
            content.title = String(localized: "Transfer failed")
            content.body = [job.title, job.error].compactMap(\.self).joined(separator: "\n")
        }
        content.sound = .default
        let title = content.title
        let body = content.body
        let request = UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil)
        let post: @MainActor () -> Void = {
            center.add(request) { error in
                log("\(title): \(body) -> \(error.map { "\($0)" } ?? "posted")")
            }
        }
        if asked {
            post()
        } else {
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                log("authorization: \(granted)\(error.map { " \($0)" } ?? "")")
                guard granted else { return }
                Task { @MainActor in
                    post()
                }
            }
        }
    }

    /// TAMIO_NOTIFY_LOG=<file>, in debug builds, records what happens to each
    /// notification, to check one was posted.
    private nonisolated static func log(_ line: String) {
        #if DEBUG
            guard let path = ProcessInfo.processInfo.environment["TAMIO_NOTIFY_LOG"],
                  let handle = FileHandle(forWritingAtPath: path)
            else { return }
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            handle.closeFile()
        #endif
    }
}
