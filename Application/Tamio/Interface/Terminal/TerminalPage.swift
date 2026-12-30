//
//  TerminalPage.swift
//  Tamio (macOS)
//
//  A terminal inside the main window: the Terminal · Files · Monitor switcher,
//  text size, the snippets panel and Reconnect. The sidebar lists a server's
//  terminals, and its menu duplicates and closes them. Status bar: the
//  endpoint, then live figures while monitored.
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule
import TamioTerminal

struct TerminalPage: View {
    @ObservedObject var context: TerminalManager.Context
    @EnvironmentObject var store: TamioStore

    @State private var interfaceToken = UUID()
    @StateObject private var findState = TerminalFindState()
    @ObservedObject private var floatingAI = MacTerminalAIFloatingController.shared
    @ObservedObject private var flightCoordinator = SSHFlightCoordinator.shared
    @Environment(\.isActivePage) private var isActive
    /// The snippets panel beside the terminal, shown or hidden for every terminal.
    @AppStorage(TerminalSnippetPanel.shownKey) private var snippetsShown = false
    @AppStorage(MacTerminalAIPanel.widthStorageKey) private var aiPanelWidth: Double = .init(MacTerminalAIPanel.defaultWidth)
    @State private var aiPanelShown = false
    @State private var aiPanelExpanded = false
    @State private var pageWidth: CGFloat = 1100
    @State private var themeObserver: NSObjectProtocol?

    private var isAIPoppedOutHere: Bool {
        floatingAI.isPoppedOut(for: context.id)
    }

    private var maxDockedAIWidth: CGFloat {
        max(500, min(860, pageWidth * 0.72))
    }

    private var effectiveAIWidth: CGFloat {
        if aiPanelExpanded {
            return max(560, min(840, pageWidth * 0.66))
        }
        return min(maxDockedAIWidth, max(MacTerminalAIPanel.minWidth, CGFloat(aiPanelWidth)))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    if context.closed {
                        disconnectedBanner
                    }
                    TerminalLiveAIBannerHost(
                        context: context,
                        isActive: isActive,
                        aiPanelShown: aiPanelShown,
                        isAIPoppedOutHere: isAIPoppedOutHere
                    ) {
                        if isAIPoppedOutHere {
                            floatingAI.focusFloatingWindow()
                        } else {
                            withAnimation(.snappy(duration: 0.22)) {
                                aiPanelShown = true
                                snippetsShown = false
                            }
                        }
                    }
                    ZStack(alignment: .topTrailing) {
                        surface
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let transfer = context.zmodemTransfer {
                            ZmodemTransferBanner(
                                transfer: transfer,
                                onCancel: { context.cancelZmodem() },
                                onDismiss: { context.dismissZmodemBanner() }
                            )
                            .padding(12)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            .zIndex(3)
                        }
                        if findState.isPresented {
                            MacTerminalFindBar(state: findState, terminal: context.termInterface)
                                .padding(12)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if let flight = flightCoordinator.activeFlights[context.id] {
                            SSHFlightOverlayView(flight: flight) {
                                withAnimation(.easeOut(duration: 0.28)) {
                                    flightCoordinator.dismiss(contextID: context.id)
                                }
                            }
                            .id(flight.id)
                            .transition(.opacity.combined(with: .scale(scale: 1.02)))
                            .zIndex(2)
                        }
                    }
                    .animation(.easeOut(duration: 0.28), value: flightCoordinator.activeFlights[context.id]?.id)
                }
                // No backdrop of our own: Ghostty paints its background with
                // `background-opacity`, so a translucent terminal shows the window
                // material underneath instead of an opaque fill.
                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                // The terminal ends level with the sidebar's Settings row; the
                // live figures, while a monitor is open, take the margin under it.
                TerminalStatusBar(context: context)
                    .frame(height: RX.Space.s6)
            }
            .frame(minWidth: 260, maxWidth: .infinity)

            if aiPanelShown, !isAIPoppedOutHere {
                MacPanelResizeHandle(
                    width: $aiPanelWidth,
                    minWidth: MacTerminalAIPanel.minWidth,
                    maxWidth: maxDockedAIWidth,
                    defaultWidth: MacTerminalAIPanel.defaultWidth,
                    onDragBegan: {
                        if aiPanelExpanded {
                            aiPanelWidth = Double(effectiveAIWidth)
                            aiPanelExpanded = false
                        }
                    }
                )
                .padding(.bottom, RX.Space.s6)

                MacTerminalAIPanel(
                    context: context,
                    presentation: .docked,
                    isExpanded: aiPanelExpanded,
                    availableWidth: effectiveAIWidth,
                    onToggleExpand: {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            aiPanelExpanded.toggle()
                        }
                    },
                    onPopOut: {
                        withAnimation(.snappy(duration: 0.22)) {
                            aiPanelShown = false
                            aiPanelExpanded = false
                        }
                        floatingAI.popOut(context: context) {
                            withAnimation(.snappy(duration: 0.24)) {
                                aiPanelShown = true
                                snippetsShown = false
                            }
                        }
                    },
                    close: {
                        withAnimation(.snappy(duration: 0.2)) {
                            aiPanelShown = false
                            aiPanelExpanded = false
                        }
                    }
                )
                .frame(width: effectiveAIWidth)
                .padding(.bottom, RX.Space.s6)
                .transition(.move(edge: .trailing).combined(with: .opacity)
                    .animation(.spring(response: 0.3, dampingFraction: 0.9)))
            } else if snippetsShown {
                TerminalSnippetPanel(context: context) { snippetsShown = false }
                    .frame(width: TerminalSnippetPanel.width)
                    .padding(.leading, RX.Space.s3)
                    .padding(.bottom, RX.Space.s6)
                    // Only the panel moves: the terminal takes its new width at
                    // once, not frame by frame, so its text never stutters.
                    .transition(.move(edge: .trailing).combined(with: .opacity)
                        .animation(.spring(response: 0.3, dampingFraction: 0.9)))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if abs(width - pageWidth) > 1 { pageWidth = width }
        }
        .padding(.horizontal, RX.Space.s6)
        .padding(.top, RX.Space.s3)
        .pageChrome()
        // Closing and duplicating are in the sidebar's menu.
        .pageToolbar(
            primary: context.closed
                ? ToolbarAction(context.remoteType == .local ? LocalizedStringKey("New Shell") : LocalizedStringKey("Reconnect"), systemImage: "arrow.clockwise", primary: true) { context.reconnect() }
                : nil,
            trailingMetrics: .controlGroup
        ) {
            EmptyView()
        } trailing: {
            Group {
                Button {
                    store.terminalFontSize -= 1
                } label: {
                    Label("Smaller Text", rx: "textformat.size.smaller")
                }
                .disabled(store.terminalFontSize <= 4)
                .keyboardShortcut("-", modifiers: .command)
                .help(String(localized: "Smaller Text (\(store.terminalFontSize) pt)"))
                Button {
                    store.terminalFontSize += 1
                } label: {
                    Label("Larger Text", rx: "textformat.size.larger")
                }
                .disabled(store.terminalFontSize >= 30)
                .keyboardShortcut("+", modifiers: .command)
                .help(String(localized: "Larger Text (\(store.terminalFontSize) pt)"))
            }
            if context.remoteType != .local {
                Toggle(isOn: Binding(
                    get: { context.isLoggingSession },
                    set: { _ in TerminalSessionActions.toggleLogging(context) }
                )) {
                    Label(
                        context.isLoggingSession ? String(localized: "Stop Logging") : String(localized: "Start Logging"),
                        systemImage: context.isLoggingSession ? "record.circle.fill" : "record.circle"
                    )
                }
                .tint(context.isLoggingSession ? .red : nil)
                .keyboardShortcut("l", modifiers: [.command, .option])
                .help(context.isLoggingSession
                    ? String(localized: "Stop session logging (⌥⌘L)")
                    : String(localized: "Start session logging (⌥⌘L)"))
            }
            Toggle(isOn: Binding(
                get: { findState.isPresented },
                set: { next in
                    withAnimation(.snappy(duration: 0.18)) {
                        if next {
                            findState.present(on: context.termInterface)
                        } else {
                            findState.dismiss(on: context.termInterface)
                        }
                    }
                }
            )) {
                Label("Find", systemImage: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            .help(String(localized: "Find in terminal (⌘F)"))
            Toggle(isOn: Binding(
                get: { aiPanelShown || isAIPoppedOutHere },
                set: { next in
                    if isAIPoppedOutHere {
                        if next {
                            floatingAI.focusFloatingWindow()
                        } else {
                            floatingAI.closeFloatingWindow(redock: false)
                        }
                        return
                    }
                    withAnimation(.snappy(duration: 0.2)) {
                        aiPanelShown = next
                        if next { snippetsShown = false }
                    }
                }
            )) {
                Label("AI Copilot", systemImage: "sparkles")
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .help(String(localized: "Show or hide SSH AI Copilot (⇧⌘A)"))
            Toggle(isOn: Binding(
                get: { snippetsShown },
                set: { next in
                    withAnimation(.snappy(duration: 0.2)) {
                        snippetsShown = next
                        if next { aiPanelShown = false }
                    }
                }
            )) {
                // The Mac's own symbol, the mirror of the sidebar button's.
                Label("Snippets", systemImage: "sidebar.trailing")
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .help(String(localized: "Show or hide the snippets panel (⌥⌘S)"))
        }
        .serverToolSwitcher(
            machine: context.remoteType == .machine && context.machine.isNotPlaceholder() ? context.machine.id : nil,
            current: .terminal
        )
        .onAppear {
            context.interfaceToken = interfaceToken
            context.termInterface.setActive(isActive)
            wireTerminalEnhancements()
        }
        .onChange(of: isActive) { active in
            context.termInterface.setActive(active)
            if !active { context.termInterface.dismissCommandSuggestions() }
        }
        .onDisappear {
            if let themeObserver {
                NotificationCenter.default.removeObserver(themeObserver)
                self.themeObserver = nil
            }
            context.termInterface.setActive(false)
            context.termInterface.dismissCommandSuggestions()
        }
        .sheet(item: $context.passwordPrompt) { prompt in
            TerminalPasswordPromptSheet(
                prompt: prompt,
                onCancel: { context.dismissPasswordPrompt() },
                onSubmit: { password, save in
                    context.submitManualPassword(password, saveToServer: save)
                }
            )
        }
    }

    private func wireTerminalEnhancements() {
        let menuActions = TerminalContextMenuActions()
        menuActions.isConnected = { [weak context] in
            guard let context else { return false }
            return context.remoteType == .local ? !context.closed : !context.closed
        }
        menuActions.canReconnect = { [weak context] in
            guard let context else { return false }
            return context.closed
        }
        menuActions.allowsEncodingSwitch = { [weak context] in
            guard let context else { return false }
            return context.remoteType != .local
        }
        menuActions.currentEncoding = { [weak context] in
            guard let context else { return .utf8 }
            return TerminalTextEncoding.from(context.textEncoding)
        }
        menuActions.onSelectEncoding = { [weak context] encoding in
            context?.updateTextEncoding(encoding.stringEncoding)
        }
        menuActions.onReconnect = { [weak context] in
            context?.reconnect()
        }
        menuActions.onSearch = { [weak context, weak findState] in
            guard let context, let findState else { return }
            withAnimation(.snappy(duration: 0.18)) {
                findState.present(on: context.termInterface)
            }
        }
        menuActions.allowsSessionLogging = { [weak context] in
            guard let context else { return false }
            return context.remoteType != .local
        }
        menuActions.isLoggingSession = { [weak context] in
            context?.isLoggingSession ?? false
        }
        menuActions.currentLogPath = { [weak context] in
            context?.currentLogURL?.path ?? context?.lastSessionLogURL?.path
        }
        menuActions.onToggleSessionLog = { [weak context] in
            guard let context else { return }
            TerminalSessionActions.toggleLogging(context)
        }
        menuActions.onRevealLogFolder = { [weak context] in
            guard let context else { return }
            TerminalSessionActions.revealLog(context)
        }
        menuActions.onCopyLogPath = { [weak context] in
            guard let path = context?.currentLogURL?.path ?? context?.lastSessionLogURL?.path else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
        menuActions.allowsSyntaxHighlight = { [weak context] in
            guard let context else { return false }
            return context.remoteType != .local
        }
        menuActions.isSyntaxHighlighting = { [weak context] in
            context?.syntaxHighlightEnabled ?? false
        }
        menuActions.onToggleSyntaxHighlight = { [weak context] in
            guard let context else { return }
            context.syntaxHighlightEnabled.toggle()
        }
        context.termInterface.configureContextMenu(menuActions)

        if context.remoteType != .local {
            // Keep a lock-protected snapshot of the active Ghostty theme so the
            // SSH worker thread never touches @MainActor state.
            let themeBox = TerminalThemeHintBox()
            let refreshTheme: @MainActor () -> Void = {
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hint = TerminalThemeHint(
                    themeName: TamioTerminalAppearance.activeThemeName(dark: dark),
                    isDark: TamioTerminalAppearance.isDark(dark: dark)
                )
                themeBox.set(hint)
            }
            refreshTheme()
            context.syntaxThemeProvider = { themeBox.get() }
            if let themeObserver {
                NotificationCenter.default.removeObserver(themeObserver)
            }
            themeObserver = NotificationCenter.default.addObserver(forName: TamioTerminalAppearance.didChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { refreshTheme() }
            }

            context.onRequestZmodemUpload = { [weak context] completion in
                guard let context, !context.closed else {
                    completion([])
                    return
                }
                let panel = NSOpenPanel()
                panel.message = String(localized: "Select files to upload via Zmodem (rz)")
                panel.prompt = String(localized: "Upload")
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = true
                panel.begin { response in
                    completion(response == .OK ? panel.urls : [])
                }
            }
            context.onRequestZmodemDownload = { [weak context] suggestedName, _, completion in
                guard let context, !context.closed else {
                    completion(nil)
                    return
                }
                let panel = NSSavePanel()
                panel.message = String(localized: "Save file received via Zmodem (sz)")
                panel.prompt = String(localized: "Save")
                panel.nameFieldStringValue = suggestedName
                panel.begin { response in
                    completion(response == .OK ? panel.url : nil)
                }
            }

            let completionSeq = CompletionSequenceBox()
            let acceptSuggestion: @MainActor (TerminalCommandSuggestion, String) -> Void = { [weak context] picked, typed in
                guard let context, !context.closed else { return }
                if picked.isPrefix, picked.command.lowercased().hasPrefix(typed.lowercased()) {
                    let suffix = String(picked.command.dropFirst(typed.count))
                    context.insertBuffer(suffix)
                } else {
                    context.insertBuffer("\u{15}" + picked.command)
                }
                context.replaceTrackedCommandLine(picked.command)
            }

            context.onCommandInputChanged = { [weak context] query in
                guard let context else { return }
                guard CommandHistoryStore.isEnabled, !context.closed, !query.isEmpty else {
                    completionSeq.next()
                    context.termInterface.dismissCommandSuggestions()
                    return
                }
                let seq = completionSeq.next()
                let historyMatches = CommandHistoryStore.shared.suggestions(for: query, in: context.historyScopeKey)
                    .map {
                        TerminalCommandSuggestion(
                            command: $0.command,
                            count: $0.count,
                            isPrefix: $0.isPrefix,
                            matchedIndices: $0.matchedIndices,
                            kind: .history
                        )
                    }
                if !historyMatches.isEmpty {
                    context.termInterface.updateCommandSuggestions(query: query, items: historyMatches, onAccept: acceptSuggestion)
                } else {
                    context.termInterface.dismissCommandSuggestions()
                }

                // Dynamic remote filesystem path completion for SSH machine sessions (#11).
                guard context.remoteType == .machine,
                      let pathQuery = RemotePathQuery.parse(commandLine: query, workingDirectory: context.workingDirectory)
                else { return }
                let machine = context.machine
                Task { @MainActor [weak context] in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    guard let context, !context.closed, completionSeq.current == seq else { return }
                    let entries = await RemotePathCompleter.shared.entries(for: machine, directory: pathQuery.parentDirectory)
                    guard completionSeq.current == seq, !context.closed else { return }
                    let pathItems = RemotePathCompletionBuilder.buildSuggestions(for: pathQuery, entries: entries, limit: 6)
                        .map { item -> TerminalCommandSuggestion in
                            let mappedKind: TerminalCommandSuggestion.Kind = switch item.kind {
                            case .history: .history
                            case .directory: .directory
                            case .file: .file
                            }
                            return TerminalCommandSuggestion(
                                command: item.command,
                                count: item.count,
                                isPrefix: item.isPrefix,
                                matchedIndices: item.matchedIndices,
                                kind: mappedKind
                            )
                        }
                    guard !pathItems.isEmpty else { return }
                    // Merge history + remote path candidates while avoiding duplicates.
                    var seen = Set<String>()
                    var merged: [TerminalCommandSuggestion] = []
                    for item in historyMatches + pathItems {
                        if seen.insert(item.command).inserted {
                            merged.append(item)
                        }
                        if merged.count >= 8 { break }
                    }
                    context.termInterface.updateCommandSuggestions(query: query, items: merged, onAccept: acceptSuggestion)
                }
            }
        } else {
            context.onCommandInputChanged = nil
            context.onRequestZmodemUpload = nil
            context.onRequestZmodemDownload = nil
            context.syntaxThemeProvider = nil
        }
    }

    @ViewBuilder var surface: some View {
        if context.interfaceToken == interfaceToken {
            context.termInterface
                .onChange(of: store.terminalFontSize) { newValue in
                    context.termInterface.setTerminalFontSize(with: newValue)
                }
                .onAppear {
                    context.termInterface.setTerminalFontSize(with: store.terminalFontSize, preferConfigured: false)
                }
        } else {
            EmptyStateView(
                "Terminal moved to another window",
                systemImage: "macwindow",
                actionTitle: "Bring Back Here"
            ) {
                context.interfaceToken = interfaceToken
            }
            .environment(\.colorScheme, .dark)
            .background(Color.rxTerminalBackground)
        }
    }

    var disconnectedBanner: some View {
        HStack(spacing: RX.Space.s2) {
            Text(context.remoteType == .local ? String(localized: "Shell exited") : String(localized: "Connection closed"))
                .foregroundStyle(.rxInk)
            Spacer()
        }
        .font(.rxBody)
        .padding(.horizontal, RX.Space.s3)
        .frame(height: 36)
        // Over the terminal, which is light in Light mode on glass.
        .background(Color.primary.opacity(0.1))
    }
}

/// Isolates live SSH operation observation to the active terminal page so inactive
/// mounted terminals never re-evaluate when AI streams or runs tools.
private struct TerminalLiveAIBannerHost: View {
    @ObservedObject var context: TerminalManager.Context
    let isActive: Bool
    let aiPanelShown: Bool
    let isAIPoppedOutHere: Bool
    let onInspect: () -> Void

    @State private var assistant = ServerAssistant.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeOperation: AssistantActivitySummary.SSHOperation? {
        let session = assistant.activeSession
        if session.approvalGate.hasPendingRequest, aiPanelShown || isAIPoppedOutHere {
            return nil
        }
        guard isActive, let op = session.activeSSHOperation else { return nil }
        if context.remoteType == .machine, context.machine.isNotPlaceholder() {
            if op.hosts.isEmpty || op.hosts.contains(context.machine.name) || op.hosts.contains(String(localized: "All Hosts")) {
                return op
            }
            return nil
        }
        return aiPanelShown || isAIPoppedOutHere ? op : nil
    }

    var body: some View {
        let op = activeOperation
        Group {
            if let op {
                TerminalLiveAIBanner(operation: op, onInspect: onInspect)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: op?.id)
    }
}

/// Non-intrusive live banner above the SSH terminal while AI executes a remote command (Pure AppKit).
private struct TerminalLiveAIBanner: View {
    let operation: AssistantActivitySummary.SSHOperation
    let onInspect: () -> Void

    var body: some View {
        TerminalLiveAIBannerBridge(
            command: operation.command,
            reason: operation.reason,
            onInspect: onInspect
        )
    }
}

private struct TerminalLiveAIBannerBridge: NSViewRepresentable {
    let command: String?
    let reason: String?
    let onInspect: () -> Void

    func makeNSView(context _: Context) -> TerminalLiveAIBannerNSView {
        TerminalLiveAIBannerNSView()
    }

    func updateNSView(_ nsView: TerminalLiveAIBannerNSView, context _: Context) {
        nsView.configure(command: command, reason: reason, onInspect: onInspect)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TerminalLiveAIBannerNSView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 600
        guard raw.isFinite, raw > 0 else { return nil }
        let w = max(240, raw)
        return CGSize(width: w, height: nsView.preferredHeight(forWidth: w))
    }
}

@MainActor
private final class TerminalLiveAIBannerNSView: NSView {
    private let pulseRing = NSView()
    private let dot = NSView()
    private let textLabel = NSTextField(wrappingLabelWithString: "")
    private let textScroll = NSScrollView()
    private let inspectBtn = NSButton(title: String(localized: "Inspect"), target: nil, action: nil)
    private var onInspect: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12).cgColor
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        let dotWrap = NSView()
        dotWrap.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dotWrap.widthAnchor.constraint(equalToConstant: 14), dotWrap.heightAnchor.constraint(equalToConstant: 14)])
        pulseRing.wantsLayer = true
        pulseRing.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.32).cgColor
        pulseRing.layer?.cornerRadius = 7
        pulseRing.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
        dot.wantsLayer = true
        dot.layer?.backgroundColor = RXNativeColor.accent.cgColor
        dot.layer?.cornerRadius = 3.5
        dot.frame = NSRect(x: 3.5, y: 3.5, width: 7, height: 7)
        dotWrap.addSubview(pulseRing)
        dotWrap.addSubview(dot)

        let spark = NSImageView(image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)!)
        spark.contentTintColor = RXNativeColor.accent
        spark.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        spark.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: String(localized: "AI running on SSH:"))
        title.font = .systemFont(ofSize: 11.5, weight: .semibold)
        title.textColor = RXNativeColor.ink
        title.setContentHuggingPriority(.required, for: .horizontal)

        textLabel.textColor = RXNativeColor.inkSecondary
        textLabel.isSelectable = true
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textScroll.drawsBackground = false
        textScroll.borderType = .noBorder
        textScroll.hasVerticalScroller = false
        textScroll.documentView = textLabel
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        textScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 36).isActive = true

        inspectBtn.isBordered = false
        inspectBtn.font = .systemFont(ofSize: 11, weight: .semibold)
        inspectBtn.contentTintColor = RXNativeColor.accent
        inspectBtn.wantsLayer = true
        inspectBtn.layer?.cornerRadius = 9
        inspectBtn.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.14).cgColor
        inspectBtn.target = self
        inspectBtn.action = #selector(onInspectTapped)
        inspectBtn.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [dotWrap, spark, title, textScroll, NSView(), inspectBtn])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pulseRing.layer?.removeAnimation(forKey: "pulse")
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 0.85
        anim.toValue = 0.15
        anim.duration = 0.95
        anim.autoreverses = true
        anim.repeatCount = .infinity
        pulseRing.layer?.add(anim, forKey: "pulse")
    }

    func configure(command: String?, reason: String?, onInspect: @escaping () -> Void) {
        self.onInspect = onInspect
        if let command, !command.isEmpty {
            textScroll.isHidden = false
            textLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            textLabel.stringValue = "$ \(command)"
            toolTip = "$ \(command)"
        } else if let reason, !reason.isEmpty {
            textScroll.isHidden = false
            textLabel.font = .systemFont(ofSize: 11.5)
            textLabel.stringValue = reason
            toolTip = reason
        } else {
            textScroll.isHidden = true
            toolTip = nil
        }
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        if textScroll.isHidden { return 30 }
        // Measure without mutating frame or Auto Layout constraints during sizeThatFits.
        let maxTextWidth = max(120, width - 250)
        let font = textLabel.font ?? .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let rect = (textLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return min(56, max(30, 12 + ceil(rect.height)))
    }

    @objc private func onInspectTapped() { onInspect?() }
}

private final class TerminalThemeHintBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = TerminalThemeHint(themeName: nil, isDark: true)

    func get() -> TerminalThemeHint {
        lock.withLock { value }
    }

    func set(_ next: TerminalThemeHint) {
        lock.withLock { value = next }
    }
}

@MainActor
private final class CompletionSequenceBox {
    private(set) var current: UInt64 = 0

    @discardableResult
    func next() -> UInt64 {
        current &+= 1
        return current
    }
}

private struct ZmodemTransferBanner: View {
    let transfer: ZmodemTransferState
    let onCancel: () -> Void
    let onDismiss: () -> Void

    private var title: String {
        switch transfer.status {
        case .waitingForUser:
            transfer.direction == .upload
                ? String(localized: "Zmodem Upload (rz)")
                : String(localized: "Zmodem Download (sz)")
        case .transferring:
            transfer.direction == .upload
                ? String(localized: "Uploading \(transfer.filename)")
                : String(localized: "Downloading \(transfer.filename)")
        case .completed:
            transfer.direction == .upload
                ? String(localized: "Uploaded \(transfer.filename)")
                : String(localized: "Downloaded \(transfer.filename)")
        case .cancelled:
            String(localized: "Zmodem transfer cancelled")
        case .failed:
            transfer.errorMessage ?? String(localized: "Zmodem transfer failed")
        }
    }

    private var isFinished: Bool {
        switch transfer.status {
        case .completed, .cancelled, .failed: true
        case .waitingForUser, .transferring: false
        }
    }

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Image(systemName: transfer.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(transfer.status == .failed ? Color.red : (transfer.status == .completed ? Color.green : Color.rxAccent))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.rxBody.weight(.medium))
                    .foregroundStyle(.rxInk)
                if transfer.status == .transferring {
                    if let progress = transfer.progress {
                        ProgressView(value: progress)
                            .frame(width: 180)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(ByteCountFormatter.string(fromByteCount: transfer.bytesTransferred, countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.rxInkSecondary)
                }
            }
            if isFinished {
                Button(String(localized: "Done"), action: onDismiss)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button(String(localized: "Cancel"), action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                .strokeBorder(Color.rxHairline, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

/// Live session recording status plus CPU, memory and traffic while monitored (Pure AppKit).
private struct TerminalStatusBar: View {
    @ObservedObject var context: TerminalManager.Context

    var body: some View {
        TerminalStatusBarBridge(
            machineID: context.machine.id,
            isLogging: context.isLoggingSession,
            logURL: context.currentLogURL,
            onRevealLog: { TerminalSessionActions.revealLog(context) },
            onStopLog: { context.stopSessionLog() }
        )
        .frame(height: 18)
    }
}

private struct TerminalStatusBarBridge: NSViewRepresentable {
    let machineID: RDMachine.ID
    let isLogging: Bool
    let logURL: URL?
    let onRevealLog: () -> Void
    let onStopLog: () -> Void

    func makeNSView(context _: Context) -> TerminalStatusBarNSView {
        TerminalStatusBarNSView(machineID: machineID)
    }

    func updateNSView(_ nsView: TerminalStatusBarNSView, context _: Context) {
        nsView.update(
            machineID: machineID,
            isLogging: isLogging,
            logURL: logURL,
            onRevealLog: onRevealLog,
            onStopLog: onStopLog
        )
    }
}

@MainActor
private final class TerminalStatusBarNSView: NSView {
    private var machineID: RDMachine.ID
    private var sessionsCancellable: AnyCancellable?
    private var updateCancellable: AnyCancellable?
    private let recPill = NSView()
    private let recDot = NSView()
    private let recButton = NSButton(title: "", target: nil, action: nil)
    private let stopButton = NSButton(title: "", target: nil, action: nil)
    private let label = NSTextField(labelWithString: "")
    private var onRevealLog: (() -> Void)?
    private var onStopLog: (() -> Void)?
    private var isLogging = false

    init(machineID: RDMachine.ID) {
        self.machineID = machineID
        super.init(frame: .zero)

        recPill.wantsLayer = true
        recPill.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.14).cgColor
        recPill.layer?.cornerRadius = 8
        recPill.translatesAutoresizingMaskIntoConstraints = false
        recPill.isHidden = true

        recDot.wantsLayer = true
        recDot.layer?.backgroundColor = NSColor.systemRed.cgColor
        recDot.layer?.cornerRadius = 3
        recDot.translatesAutoresizingMaskIntoConstraints = false

        recButton.isBordered = false
        recButton.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        recButton.contentTintColor = .systemRed
        recButton.target = self
        recButton.action = #selector(revealLogTapped)
        recButton.translatesAutoresizingMaskIntoConstraints = false
        recButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stopButton.isBordered = false
        stopButton.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: String(localized: "Stop Logging"))
        stopButton.symbolConfiguration = .init(pointSize: 8.5, weight: .bold)
        stopButton.contentTintColor = .systemRed
        stopButton.toolTip = String(localized: "Stop Logging")
        stopButton.target = self
        stopButton.action = #selector(stopLogTapped)
        stopButton.translatesAutoresizingMaskIntoConstraints = false

        recPill.addSubview(recDot)
        recPill.addSubview(recButton)
        recPill.addSubview(stopButton)
        addSubview(recPill)

        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = RXNativeColor.inkSecondary
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            recPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RX.Space.s1),
            recPill.centerYAnchor.constraint(equalTo: centerYAnchor),
            recPill.heightAnchor.constraint(equalToConstant: 16),

            recDot.leadingAnchor.constraint(equalTo: recPill.leadingAnchor, constant: 6),
            recDot.centerYAnchor.constraint(equalTo: recPill.centerYAnchor),
            recDot.widthAnchor.constraint(equalToConstant: 6),
            recDot.heightAnchor.constraint(equalToConstant: 6),

            recButton.leadingAnchor.constraint(equalTo: recDot.trailingAnchor, constant: 5),
            recButton.centerYAnchor.constraint(equalTo: recPill.centerYAnchor),

            stopButton.leadingAnchor.constraint(equalTo: recButton.trailingAnchor, constant: 4),
            stopButton.trailingAnchor.constraint(equalTo: recPill.trailingAnchor, constant: -5),
            stopButton.centerYAnchor.constraint(equalTo: recPill.centerYAnchor),
            stopButton.widthAnchor.constraint(equalToConstant: 12),
            stopButton.heightAnchor.constraint(equalToConstant: 12),

            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RX.Space.s1),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: recPill.trailingAnchor, constant: RX.Space.s2),
        ])
        sessionsCancellable = MonitorCenter.shared.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.bindSession() }
        bindSession()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulseAnimation()
    }

    func update(
        machineID next: RDMachine.ID,
        isLogging: Bool,
        logURL: URL?,
        onRevealLog: @escaping () -> Void,
        onStopLog: @escaping () -> Void
    ) {
        self.onRevealLog = onRevealLog
        self.onStopLog = onStopLog
        let loggingChanged = self.isLogging != isLogging
        self.isLogging = isLogging

        recPill.isHidden = !isLogging
        if isLogging {
            let name = logURL?.lastPathComponent ?? ""
            recButton.title = name.isEmpty ? "REC" : "REC · \(name)"
            recButton.toolTip = logURL?.path
        } else {
            recButton.title = ""
            recButton.toolTip = nil
        }
        if loggingChanged {
            updatePulseAnimation()
        }

        if next != machineID {
            machineID = next
            bindSession()
        }
    }

    private func updatePulseAnimation() {
        recDot.layer?.removeAnimation(forKey: "recPulse")
        guard isLogging, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            recDot.layer?.opacity = 1
            return
        }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.25
        anim.duration = 0.85
        anim.autoreverses = true
        anim.repeatCount = .infinity
        recDot.layer?.add(anim, forKey: "recPulse")
    }

    @objc private func revealLogTapped() { onRevealLog?() }
    @objc private func stopLogTapped() { onStopLog?() }

    private func bindSession() {
        updateCancellable = nil
        guard let session = MonitorCenter.shared.session(for: machineID) else {
            label.stringValue = ""
            return
        }
        updateCancellable = session.$lastUpdate
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.render(session) }
        render(session)
    }

    private func render(_ session: MonitorSession) {
        guard session.status.hasData else {
            label.stringValue = ""
            return
        }
        let cpu = RXFormat.percent(Double(session.status.processor.summary.sumUsed))
        let mem = RXFormat.percent(session.status.memoryUsedPercent)
        let rx = RXFormat.rateString(Double(session.status.totalReceivePerSecond))
        let tx = RXFormat.rateString(Double(session.status.totalTransmitPerSecond))
        label.stringValue = "CPU \(cpu)%    Mem \(mem)%    ↓ \(rx) ↑ \(tx)"
    }
}

enum TerminalSessionActions {
    @MainActor
    static func toggleLogging(_ context: TerminalManager.Context) {
        do {
            _ = try context.toggleSessionLog()
        } catch {
            Dialogs.presentError(with: error.localizedDescription)
        }
    }

    @MainActor
    static func revealLog(_ context: TerminalManager.Context) {
        if let url = context.currentLogURL ?? context.lastSessionLogURL,
           FileManager.default.fileExists(atPath: url.path)
        {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        let dir = SessionLogSettings.resolvedDirectoryURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @MainActor
    static func close(_ context: TerminalManager.Context) {
        let manager = TerminalManager.shared
        if manager.sessionAlive(forContext: context.id) {
            Dialogs.requiresConfirmation(
                message: String(localized: "Close the session on \(context.displayName)?"),
                confirmTitle: String(localized: "Close Session"),
                destructive: true
            ) { confirmed in
                if confirmed { manager.closeSession(withContextID: context.id) }
            }
        } else {
            manager.closeSession(withContextID: context.id)
        }
    }
}

extension TerminalManager.Context {
    /// The server's name, or `user@host` for a Quick Connect session.
    var displayName: String {
        if remoteType == .machine { return machine.name }
        if let command { return "\(command.username)@\(command.remoteAddress)" }
        return navigationTitle
    }

    /// A new terminal on the same server, with the same Quick Connect
    /// command, or on this Mac.
    @MainActor
    func duplicate() {
        if remoteType == .machine {
            AppRouter.shared.openTerminal(machine: machine.id, force: true)
        } else if remoteType == .local {
            AppRouter.shared.openLocalTerminal()
        } else if let command {
            AppRouter.shared.openTerminal(command: command)
        }
    }

    /// "Terminal" and its place among the server's terminals; the shell's
    /// own title (user@host: path) is too long for a row, so it is the
    /// row's tooltip.
    @MainActor
    var sidebarTitle: String {
        let siblings = TerminalManager.shared.sessionContexts.filter { $0.remoteType == .machine && $0.machine.id == machine.id }
        if let index = siblings.firstIndex(where: { $0.id == id }), siblings.count > 1 { return String(localized: "Terminal \(index + 1)") }
        return String(localized: "Terminal")
    }

    /// Reconnects with the details from when this session started. A local
    /// terminal gets a new shell in its place instead.
    @MainActor
    func reconnect() {
        guard closed else { return }
        if remoteType == .local {
            let fresh = TerminalManager.shared.restartLocalSession(self)
            if AppRouter.shared.route == .terminal(id) { AppRouter.shared.route = .terminal(fresh.id) }
            return
        }
        DispatchQueue.global().async {
            self.putInformation(String(localized: "[i] Reconnecting with the details from when this session started."))
            self.putInformation(String(localized: "    If the server was edited, open a new terminal instead."))
            self.processBootstrap()
        }
    }
}

private struct TerminalPasswordPromptSheet: View {
    let prompt: TerminalPasswordPrompt
    let onCancel: () -> Void
    let onSubmit: (String, Bool) -> Void

    @State private var password = ""
    @State private var saveToServer = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enter SSH Password")
                        .font(.headline)
                    Text("\(prompt.username)@\(prompt.host):\(prompt.port)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            if let detail = prompt.detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit(submit)

            if prompt.canSaveToServer {
                Toggle("Save password to this server", isOn: $saveToServer)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Connect", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { fieldFocused = true }
    }

    private func submit() {
        guard !password.isEmpty else { return }
        onSubmit(password, prompt.canSaveToServer && saveToServer)
    }
}
