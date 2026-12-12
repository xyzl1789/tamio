//
//  MacTerminalAIPanel.swift
//  Tamio (macOS)
//
//  Side panel & detachable floating window beside a macOS SSH terminal powered
//  by `TamioAssistantUI`:
//  - Scopes AI context to the active SSH server
//  - Displays inline SSH operation cards (`$ command`, target hosts, live
//    running pulse, collapsible output) so every SSH action taken by AI is
//    immediately visible without leaving the terminal
//  - Supports live width resizing, one-click expand/restore, and popping out
//    into a standalone resizable floating NSPanel (with Always-on-Top pin &
//    Dock Back controls)
//  - Uses `Lakr233/MarkdownView` with native Insert / Run in SSH / Save Snippet
//    buttons inside every shell code block header
//

import AppKit
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule
import TamioTerminal

// MARK: - Standalone Floating Window Controller

@MainActor
final class MacTerminalAIFloatingController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = MacTerminalAIFloatingController()

    @Published private(set) var activeContextID: UUID?
    @Published var isAlwaysOnTop: Bool = true {
        didSet {
            panel?.level = isAlwaysOnTop ? .floating : .normal
            panel?.isFloatingPanel = isAlwaysOnTop
        }
    }

    private var panel: NSPanel?
    private var dockBackHandler: (() -> Void)?

    func isPoppedOut(for contextID: UUID) -> Bool {
        activeContextID == contextID && panel?.isVisible == true
    }

    func popOut(context: TerminalManager.Context, onDockBack: @escaping () -> Void) {
        dockBackHandler = onDockBack
        activeContextID = context.id

        let rootView = MacTerminalAIPanel(
            context: context,
            presentation: .floating,
            isExpanded: false,
            availableWidth: 720,
            onToggleExpand: nil,
            onPopOut: nil,
            onDockBack: { [weak self] in self?.dockBack() },
            close: { [weak self] in self?.closeFloatingWindow(redock: false) }
        )
        .environmentObject(TamioStore.shared)

        if let existing = panel {
            existing.title = String(localized: "SSH AI Copilot — \(context.displayName)")
            if let hosting = existing.contentView?.subviews.compactMap({ $0 as? NSHostingView<AnyView> }).first {
                hosting.sizingOptions = []
                hosting.rootView = AnyView(rootView)
            } else {
                installContent(rootView, in: existing)
            }
            existing.level = isAlwaysOnTop ? .floating : .normal
            existing.isFloatingPanel = isAlwaysOnTop
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let initialRect = defaultFrame()
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
        let newPanel = NSPanel(
            contentRect: initialRect,
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        newPanel.title = String(localized: "SSH AI Copilot — \(context.displayName)")
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.isFloatingPanel = isAlwaysOnTop
        newPanel.level = isAlwaysOnTop ? .floating : .normal
        newPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newPanel.minSize = NSSize(width: 440, height: 500)
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.delegate = self
        newPanel.setFrameAutosaveName("sb.moe.tamio.sshAIFloatingPanel")

        installContent(rootView, in: newPanel)
        panel = newPanel
        newPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func focusFloatingWindow() {
        guard let panel, panel.isVisible else { return }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dockBack() {
        let handler = dockBackHandler
        closeFloatingWindow(redock: true)
        handler?()
    }

    func closeFloatingWindow(redock: Bool) {
        if !redock {
            dockBackHandler = nil
        }
        panel?.orderOut(nil)
        activeContextID = nil
    }

    func windowWillClose(_: Notification) {
        activeContextID = nil
        dockBackHandler = nil
    }

    private func installContent<V: View>(_ view: V, in target: NSPanel) {
        let contentSize = target.contentRect(forFrameRect: target.frame).size
        let container = NSView(frame: NSRect(origin: .zero, size: contentSize))
        container.autoresizingMask = [.width, .height]

        let backdrop = Mac.makeBackdrop(frame: container.bounds)
        container.addSubview(backdrop)

        let hosting = NSHostingView(rootView: AnyView(view))
        // Keep AppKit in charge of the floating panel's frame so tall commands
        // or approval cards never stretch the window beyond its bounds.
        hosting.sizingOptions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        target.contentView = container
    }

    private func defaultFrame() -> NSRect {
        let size = NSSize(width: 680, height: 740)
        if let mainFrame = Mac.mainWindow?.frame, let screen = Mac.mainWindow?.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            let preferredX = min(visible.maxX - size.width - 20, max(visible.minX + 20, mainFrame.maxX - size.width + 40))
            let preferredY = min(visible.maxY - size.height - 20, max(visible.minY + 20, mainFrame.midY - size.height / 2))
            return NSRect(origin: NSPoint(x: preferredX, y: preferredY), size: size)
        }
        return NSRect(x: 240, y: 140, width: size.width, height: size.height)
    }
}

// MARK: - Panel View

struct MacTerminalAIPanel: View {
    enum Presentation {
        case docked
        case floating
    }

    static let defaultWidth: CGFloat = 380
    static let minWidth: CGFloat = 330
    static let widthStorageKey = "sb.moe.tamio.terminalAIPanelWidth"

    @ObservedObject var context: TerminalManager.Context
    var presentation: Presentation = .docked
    var isExpanded: Bool = false
    var availableWidth: CGFloat = defaultWidth
    var onToggleExpand: (() -> Void)? = nil
    var onPopOut: (() -> Void)? = nil
    var onDockBack: (() -> Void)? = nil
    let close: () -> Void

    @State private var assistant = ServerAssistant.shared
    @State private var providerStore = AIProviderStore.shared
    @State private var bridge = AssistantAgentBridge.shared
    @ObservedObject private var floatingController = MacTerminalAIFloatingController.shared
    @AppStorage("sb.moe.tamio.terminalAIShowSSHOps") private var showSSHOperations = true
    @State private var inputText = ""
    @State private var pendingAttachments: [AssistantAttachment] = []
    @State private var autoAttachScreenContext = true
    @State private var showTemplatesSheet = false
    @State private var toastMessage: String?
    @Namespace private var zoomNamespace

    private var session: ConversationSession { assistant.activeSession }

    private var isCompactLayout: Bool {
        presentation == .docked && !isExpanded && availableWidth < 500
    }

    private var hasContent: Bool {
        session.hasVisibleMessages
            || session.isStreaming
            || session.approvalGate.hasPendingRequest
            || session.isLoadingMessages
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            panelHeader

            Hairline()

            if !assistant.isReadyToChat {
                configureProviderState
                    .layoutPriority(-1)
            } else {
                subControlBar

                Hairline()

                MacLiveSSHOperationStripHost(session: session)

                if !hasContent {
                    emptyQuickActions
                        .layoutPriority(-1)
                } else {
                    AssistantTranscriptView(
                        assistant: assistant,
                        session: session,
                        compact: isCompactLayout,
                        zoomNamespace: zoomNamespace,
                        maxReadingWidth: presentation == .floating ? 820 : (isExpanded ? 760 : nil),
                        horizontalPadding: isCompactLayout ? 12 : 18,
                        bottomPadding: isCompactLayout ? 12 : 16,
                        defaultExpandSSHOperations: showSSHOperations,
                        codeActions: AssistantMarkdownCodeActions(
                            contextID: context.id,
                            onInsertShellCommand: { cmd in
                                context.termInterface.sendInputText(cmd)
                                flashToast(String(localized: "Inserted into terminal"))
                            },
                            onRunShellCommand: { cmd in
                                context.termInterface.sendInputText(cmd + "\n")
                                flashToast(String(localized: "Executed in SSH terminal"))
                            },
                            onSaveSnippet: { code, language in
                                saveSnippet(code: code, language: language)
                            }
                        ),
                        onRefillComposer: { text, attachments in
                            inputText = text
                            pendingAttachments = attachments
                        }
                    )
                    .layoutPriority(-1)
                }

                UnifiedComposerView(
                    assistant: assistant,
                    session: session,
                    text: $inputText,
                    attachments: $pendingAttachments,
                    placeholder: String(localized: "Ask AI or generate command…"),
                    compact: isCompactLayout,
                    onAttachTerminalSnapshot: {
                        Task { @MainActor in
                            if let snap = await captureTerminalSnapshotAsync() {
                                pendingAttachments.append(snap)
                            } else {
                                flashToast(String(localized: "Terminal screen is empty"))
                            }
                        }
                    },
                    zoomNamespace: zoomNamespace,
                    onSend: { text, attachments in
                        sendPrompt(text, explicitAttachments: attachments)
                    }
                )
                .frame(maxWidth: presentation == .floating ? 820 : .infinity)
                .padding(isCompactLayout ? 10 : 14)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor, in: Capsule())
                    .padding(.top, presentation == .floating ? 52 : 46)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background {
            if presentation == .docked {
                RXCardBackground(radius: RX.Radius.card)
            } else {
                Color.rxWindow.opacity(0.68)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: presentation == .docked ? RX.Radius.card : 0, style: .continuous))
        .onAppear {
            bridge.install()
            bridge.inlineApprovalActive = true
            if context.remoteType == .machine, context.machine.isNotPlaceholder() {
                assistant.targetScope = .hosts([context.machine.id])
            }
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                createConversationFromTemplate(template)
            }
            .tamioAssistantTheme()
        }
        .tamioAssistantTheme()
    }

    // MARK: - Header & Controls

    private var panelHeader: some View {
        let selection = assistant.effectiveSelection(for: assistant.activeConversationID)
        let iconSource = MacAIProviderIconSource.from(selection: selection, store: providerStore)
        let model = assistant.activeModelLabel()

        return HStack(spacing: 8) {
            if presentation == .floating {
                // Leave breathing room for macOS traffic light buttons in transparent titlebar.
                Color.clear.frame(width: 58, height: 1)
            }

            MacAIProviderBadgeView(source: iconSource, size: .compact)

            VStack(alignment: .leading, spacing: 1) {
                Text("SSH AI Copilot")
                    .font(.rxBodyStrong)
                    .foregroundStyle(.rxInk)
                let subtitle: String = {
                    if presentation == .floating || isExpanded {
                        return model.isEmpty ? context.displayName : "\(context.displayName) · \(model)"
                    }
                    return model.isEmpty ? assistant.activeProviderLabel : model
                }()
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if presentation == .floating {
                headerIconButton(
                    floatingController.isAlwaysOnTop ? "pin.fill" : "pin",
                    active: floatingController.isAlwaysOnTop,
                    help: floatingController.isAlwaysOnTop
                        ? String(localized: "Always on Top (On)")
                        : String(localized: "Pin Window on Top")
                ) {
                    floatingController.isAlwaysOnTop.toggle()
                }

                if let onDockBack {
                    headerIconButton("sidebar.trailing", help: String(localized: "Dock Back to Terminal")) {
                        onDockBack()
                    }
                }
            } else {
                if let onToggleExpand {
                    headerIconButton(
                        isExpanded
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        active: isExpanded,
                        help: isExpanded
                            ? String(localized: "Restore Side Panel Width")
                            : String(localized: "Expand Side Panel")
                    ) {
                        onToggleExpand()
                    }
                }

                if let onPopOut {
                    headerIconButton(
                        "macwindow.on.rectangle",
                        help: String(localized: "Pop Out into Floating Window")
                    ) {
                        onPopOut()
                    }
                }
            }

            headerIconButton("arrow.up.forward.app", help: String(localized: "Open in Full AI Assistant")) {
                if presentation == .floating {
                    close()
                }
                AppRouter.shared.route = .assistant
            }

            Menu {
                Button {
                    createScopedNewConversation()
                } label: {
                    Label("New Conversation", systemImage: "square.and.pencil")
                }
                if !assistant.templateStore.templates.isEmpty {
                    Divider()
                    Section("Templates") {
                        ForEach(assistant.templateStore.templates) { template in
                            Button {
                                createConversationFromTemplate(template)
                            } label: {
                                Text("\(template.icon) \(template.name)")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    showTemplatesSheet = true
                } label: {
                    Label("Manage Templates…", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 24, height: 22)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            } primaryAction: {
                createScopedNewConversation()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "New Conversation"))

            if presentation == .docked {
                Button(action: close) {
                    Label("Close", rx: "xmark")
                }
                .buttonStyle(.rx(.plain, size: .small, iconOnly: true))
                .help(String(localized: "Close AI Panel"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, presentation == .floating ? 12 : 10)
        .padding(.bottom, 10)
    }

    private func headerIconButton(
        _ systemImage: String,
        active: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 22)
                .background(
                    active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var subControlBar: some View {
        HStack(spacing: 10) {
            Toggle("Auto-attach terminal screen", isOn: $autoAttachScreenContext)
                .toggleStyle(.checkbox)
                .font(.caption)
                .foregroundStyle(.rxInkSecondary)

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                    showSSHOperations.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10, weight: .semibold))
                    Text(String(localized: "SSH Ops"))
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(showSSHOperations ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    showSSHOperations ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(String(localized: "Show live SSH commands and output inline"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var configureProviderState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            Text("Configure an AI Provider")
                .font(.rxBodyStrong)
            Text("Open Assistant in the sidebar to configure Apple Intelligence or a remote AI provider.")
                .font(.caption)
                .foregroundStyle(.rxInkSecondary)
                .multilineTextAlignment(.center)
            Button("Open Assistant") {
                if presentation == .floating { close() }
                AppRouter.shared.route = .assistant
            }
            .buttonStyle(.rxPrimary)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyQuickActions: some View {
        VStack(alignment: .leading, spacing: 9) {
            CapsLabel("Quick Actions")
                .padding(.horizontal, 2)
                .padding(.top, 2)

            quickButton("Explain current screen & errors", "stethoscope", .rxSuccess,
                        String(localized: "Analyze the current SSH terminal screen output, explain any errors or warnings, and give me the exact fix commands."))
            quickButton("Check services & ports", "network", .rxSeries2,
                        String(localized: "Give me a concise shell command to inspect listening ports and failed systemd services on this server."))
            quickButton("Check disk & memory", "internaldrive", .orange,
                        String(localized: "Help me inspect disk usage, large log directories, and top memory processes on this server."))
            Spacer()
        }
        .padding(12)
    }

    private func quickButton(_ title: LocalizedStringKey, _ icon: String, _ tint: Color, _ prompt: String) -> some View {
        Button {
            sendPrompt(prompt, explicitAttachments: pendingAttachments)
            pendingAttachments = []
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.rxInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.rxInkTertiary)
            }
            .padding(9)
            .background(Color.rxSurfaceSunken.opacity(0.78), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func captureTerminalSnapshotAsync() async -> AssistantAttachment? {
        let termInterface = context.termInterface
        let displayName = context.displayName
        // Read transcript and redact off @MainActor; only query Ghostty's viewport on @MainActor if transcript is empty.
        let transcript = await Task.detached(priority: .userInitiated) {
            termInterface.readTranscript().trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        let screen: String
        if !transcript.isEmpty {
            screen = transcript
        } else {
            screen = (termInterface.readViewportText() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !screen.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let tail = String(screen.suffix(24_000))
            let redacted = SecretRedactor.redactIfEnabled(tail)
            let lineCount = redacted.text.components(separatedBy: .newlines).count
            let subtitle = redacted.didRedact
                ? String(localized: "\(lineCount) lines · redacted \(redacted.redactionCount)")
                : String(localized: "\(lineCount) lines")
            return AssistantAttachment(
                kind: .terminalSnapshot,
                name: displayName,
                textContent: redacted.text,
                subtitle: subtitle
            )
        }.value
    }

    private func sendPrompt(_ raw: String, explicitAttachments: [AssistantAttachment]) {
        if autoAttachScreenContext,
           !explicitAttachments.contains(where: { $0.kind == .terminalSnapshot })
        {
            Task { @MainActor in
                var attachments = explicitAttachments
                if let snap = await captureTerminalSnapshotAsync() {
                    attachments.append(snap)
                }
                session.send(raw, attachments: attachments)
            }
            return
        }
        session.send(raw, attachments: explicitAttachments)
    }

    private func saveSnippet(code: String, language: String?) {
        let firstLine = code.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "SSH Snippet"
        var snippet = RDSnippet()
        snippet.name = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(48))
        snippet.group = "AI Copilot"
        snippet.code = code
        if let language, !language.isEmpty {
            snippet.comment = "Saved from SSH AI Copilot (\(language))"
        }
        TamioStore.shared.snippetGroup.insert(snippet)
        flashToast(String(localized: "Saved to Snippets"))
    }

    private func createScopedNewConversation() {
        let scope: AssistantTargetScope = (context.remoteType == .machine && context.machine.isNotPlaceholder())
            ? .hosts([context.machine.id])
            : .all
        assistant.createNewConversation(targetScope: scope)
    }

    private func createConversationFromTemplate(_ template: AssistantChatTemplate) {
        let conv = assistant.createConversation(from: template)
        if context.remoteType == .machine, context.machine.isNotPlaceholder() {
            assistant.setTargetScope(.hosts([context.machine.id]), for: conv.id)
        }
    }

    private func flashToast(_ message: String) {
        withAnimation(.snappy) { toastMessage = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.snappy) {
                if toastMessage == message { toastMessage = nil }
            }
        }
    }
}

// MARK: - Isolated Live SSH Strip

private struct MacLiveSSHOperationStripHost: View {
    let session: ConversationSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var livePulse = false

    var body: some View {
        // Hide while awaiting approval: the command is not executing yet and is
        // already presented in the in-place approval card below.
        let activeOp = session.approvalGate.hasPendingRequest ? nil : session.activeSSHOperation
        Group {
            if let op = activeOp {
                let stripBackground: Color = Color.accentColor.opacity(0.08)
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        ZStack {
                            if !reduceMotion && scenePhase == .active {
                                Circle()
                                    .fill(Color.accentColor.opacity(0.28))
                                    .frame(width: 14, height: 14)
                                    .scaleEffect(livePulse ? 1.35 : 0.85)
                                    .opacity(livePulse ? 0.15 : 0.85)
                                    .onAppear {
                                        withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                                            livePulse = true
                                        }
                                    }
                                    .onDisappear { livePulse = false }
                            }
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 7, height: 7)
                        }
                        .frame(width: 14, height: 14)
                        .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(String(localized: "Running on SSH"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                if let firstHost = op.hosts.first {
                                    Text(firstHost)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let cmd = op.command, !cmd.isEmpty {
                                AssistantBoundedScrollView(maxHeight: 68) {
                                    Text("$ \(cmd)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.rxInk)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .help("$ \(cmd)")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(stripBackground)
                    Hairline()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: activeOp?.id)
    }
}

// MARK: - Resizable Panel Divider

struct MacPanelResizeHandle: View {
    @Binding var width: Double
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let defaultWidth: CGFloat
    var onDragBegan: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var cursorPushed = false
    @State private var dragStartWidth: CGFloat?

    private func syncCursor() {
        let shouldShow = isHovered || isDragging
        if shouldShow && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    var body: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(isDragging ? Color.accentColor : (isHovered ? Color.primary.opacity(0.32) : Color.primary.opacity(0.10)))
                .frame(width: isDragging || isHovered ? 3.5 : 2, height: isDragging || isHovered ? 48 : 28)
                .animation(.easeOut(duration: 0.14), value: isHovered || isDragging)
        }
        .frame(width: 10)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            syncCursor()
        }
        .onDisappear {
            isHovered = false
            isDragging = false
            syncCursor()
        }
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                width = Double(defaultWidth)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = CGFloat(width)
                        isDragging = true
                        syncCursor()
                        onDragBegan?()
                    }
                    let base = dragStartWidth ?? CGFloat(width)
                    let proposed = base - value.translation.width
                    width = Double(min(maxWidth, max(minWidth, proposed)))
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    isDragging = false
                    syncCursor()
                }
        )
        .help(String(localized: "Drag to resize · Double-click to reset"))
    }
}
