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

    private func installContent(_ view: some View, in target: NSPanel) {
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
    var onToggleExpand: (() -> Void)?
    var onPopOut: (() -> Void)?
    var onDockBack: (() -> Void)?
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
    @State private var copilotConversationID: UUID?
    @Namespace private var zoomNamespace

    private var scopedTarget: AssistantTargetScope {
        (context.remoteType == .machine && context.machine.isNotPlaceholder())
            ? .hosts([context.machine.id])
            : .all
    }

    private var effectiveConversationID: UUID? {
        if let id = copilotConversationID, assistant.conversation(id: id) != nil {
            return id
        }
        if let id = context.copilotConversationID, assistant.conversation(id: id) != nil {
            return id
        }
        return nil
    }

    private var session: ConversationSession {
        if let id = effectiveConversationID {
            return assistant.session(for: id)
        }
        return assistant.activeSession
    }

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
                    .id(session.conversationID)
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
                .id(session.conversationID)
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
            ensureScopedConversation(forceNew: false)
        }
        .onChange(of: context.id) { _, _ in
            inputText = ""
            pendingAttachments = []
            copilotConversationID = nil
            ensureScopedConversation(forceNew: false)
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                createConversationFromTemplate(template)
            }
            .tamioAssistantTheme()
        }
        .tamioAssistantTheme()
    }

    // MARK: - Header & Controls (Pure AppKit)

    private var panelHeader: some View {
        let headerConversationID = effectiveConversationID ?? assistant.activeConversationID
        let selection = assistant.effectiveSelection(for: headerConversationID)
        let iconSource = MacAIProviderIconSource.from(selection: selection, store: providerStore)
        let model = assistant.activeModelLabel(for: headerConversationID)
        let subtitle: String = {
            if presentation == .floating || isExpanded {
                return model.isEmpty ? context.displayName : "\(context.displayName) · \(model)"
            }
            return model.isEmpty ? assistant.activeProviderLabel : model
        }()

        return MacAIPanelHeaderBridge(
            iconSource: iconSource,
            subtitle: subtitle,
            isFloating: presentation == .floating,
            isExpanded: isExpanded,
            isAlwaysOnTop: floatingController.isAlwaysOnTop,
            hasToggleExpand: onToggleExpand != nil,
            hasPopOut: onPopOut != nil,
            hasDockBack: onDockBack != nil,
            templates: assistant.templateStore.templates,
            onTogglePin: { floatingController.isAlwaysOnTop.toggle() },
            onDockBack: { onDockBack?() },
            onToggleExpand: { onToggleExpand?() },
            onPopOut: { onPopOut?() },
            onOpenFullAssistant: {
                if presentation == .floating { close() }
                AppRouter.shared.route = .assistant
            },
            onNewConversation: { createScopedNewConversation() },
            onNewFromTemplate: { createConversationFromTemplate($0) },
            onManageTemplates: { showTemplatesSheet = true },
            onClose: close
        )
        .frame(height: presentation == .floating ? 48 : 46)
    }

    private var subControlBar: some View {
        MacAIPanelSubBarBridge(
            autoAttach: autoAttachScreenContext,
            showSSHOps: showSSHOperations,
            onToggleAutoAttach: { autoAttachScreenContext = $0 },
            onToggleSSHOps: { showSSHOperations.toggle() }
        )
        .frame(height: 36)
    }

    private var configureProviderState: some View {
        MacAIPanelSetupBridge(onOpenAssistant: {
            if presentation == .floating { close() }
            AppRouter.shared.route = .assistant
        })
    }

    private var emptyQuickActions: some View {
        MacAIPanelQuickActionsBridge { prompt in
            sendPrompt(prompt, explicitAttachments: pendingAttachments)
            pendingAttachments = []
        }
    }

    private func captureTerminalSnapshotAsync() async -> AssistantAttachment? {
        let termInterface = context.termInterface
        let displayName = context.displayName
        // Read transcript and redact off @MainActor; only query Ghostty's viewport on @MainActor if transcript is empty.
        let transcript = await Task.detached(priority: .userInitiated) {
            termInterface.readTranscript().trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        let screen: String = if !transcript.isEmpty {
            transcript
        } else {
            (termInterface.readViewportText() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !screen.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let tail = String(screen.suffix(24000))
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

    private func ensureScopedConversation(forceNew: Bool) {
        let conv = assistant.ensureTerminalConversation(
            existingID: forceNew ? nil : context.copilotConversationID,
            targetScope: scopedTarget,
            terminalSessionID: context.id,
            forceNew: forceNew
        )
        context.copilotConversationID = conv.id
        copilotConversationID = conv.id
    }

    private func createScopedNewConversation() {
        inputText = ""
        pendingAttachments = []
        ensureScopedConversation(forceNew: true)
    }

    private func createConversationFromTemplate(_ template: AssistantChatTemplate) {
        inputText = ""
        pendingAttachments = []
        let conv = assistant.createConversation(from: template)
        if context.remoteType == .machine, context.machine.isNotPlaceholder() {
            assistant.setTargetScope(.hosts([context.machine.id]), for: conv.id)
        }
        context.copilotConversationID = conv.id
        copilotConversationID = conv.id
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

// MARK: - Pure AppKit Panel Chrome

private struct MacAIPanelHeaderBridge: NSViewRepresentable {
    let iconSource: MacAIProviderIconSource
    let subtitle: String
    let isFloating: Bool
    let isExpanded: Bool
    let isAlwaysOnTop: Bool
    let hasToggleExpand: Bool
    let hasPopOut: Bool
    let hasDockBack: Bool
    let templates: [AssistantChatTemplate]
    let onTogglePin: () -> Void
    let onDockBack: () -> Void
    let onToggleExpand: () -> Void
    let onPopOut: () -> Void
    let onOpenFullAssistant: () -> Void
    let onNewConversation: () -> Void
    let onNewFromTemplate: (AssistantChatTemplate) -> Void
    let onManageTemplates: () -> Void
    let onClose: () -> Void

    func makeNSView(context _: Context) -> MacAIPanelHeaderNSView {
        MacAIPanelHeaderNSView(isFloating: isFloating)
    }

    func updateNSView(_ nsView: MacAIPanelHeaderNSView, context _: Context) {
        nsView.onTogglePin = onTogglePin
        nsView.onDockBack = onDockBack
        nsView.onToggleExpand = onToggleExpand
        nsView.onPopOut = onPopOut
        nsView.onOpenFullAssistant = onOpenFullAssistant
        nsView.onNewConversation = onNewConversation
        nsView.onNewFromTemplate = onNewFromTemplate
        nsView.onManageTemplates = onManageTemplates
        nsView.onClose = onClose
        nsView.configure(
            iconSource: iconSource,
            subtitle: subtitle,
            isExpanded: isExpanded,
            isAlwaysOnTop: isAlwaysOnTop,
            hasToggleExpand: hasToggleExpand,
            hasPopOut: hasPopOut,
            hasDockBack: hasDockBack,
            templates: templates
        )
    }
}

@MainActor
private final class MacAIPanelHeaderNSView: NSView {
    var onTogglePin: (() -> Void)?
    var onDockBack: (() -> Void)?
    var onToggleExpand: (() -> Void)?
    var onPopOut: (() -> Void)?
    var onOpenFullAssistant: (() -> Void)?
    var onNewConversation: (() -> Void)?
    var onNewFromTemplate: ((AssistantChatTemplate) -> Void)?
    var onManageTemplates: (() -> Void)?
    var onClose: (() -> Void)?

    private let isFloating: Bool
    private var templates: [AssistantChatTemplate] = []
    private let badgeView = AIProviderBadgeNSView(source: .appleIntelligence, size: 26)
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let pinButton = AIPanelIconButton()
    private let dockButton = AIPanelIconButton()
    private let expandButton = AIPanelIconButton()
    private let popOutButton = AIPanelIconButton()
    private let fullAppButton = AIPanelIconButton()
    private let newButton = AIPanelIconButton()
    private let menuButton = AIPanelIconButton()
    private let closeButton = AIPanelIconButton()

    init(isFloating: Bool) {
        self.isFloating = isFloating
        super.init(frame: .zero)

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false

        if isFloating {
            let spacer = NSView()
            spacer.translatesAutoresizingMaskIntoConstraints = false
            spacer.widthAnchor.constraint(equalToConstant: 58).isActive = true
            row.addArrangedSubview(spacer)
        }

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([badgeView.widthAnchor.constraint(equalToConstant: 26), badgeView.heightAnchor.constraint(equalToConstant: 26)])
        row.addArrangedSubview(badgeView)

        let titleLabel = NSTextField(labelWithString: "SSH AI Copilot")
        titleLabel.font = RXNativeFont.bodyStrong
        titleLabel.textColor = RXNativeColor.ink

        subtitleLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        subtitleLabel.textColor = RXNativeColor.inkSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let titles = NSStackView(views: [titleLabel, subtitleLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 1
        row.addArrangedSubview(titles)
        row.addArrangedSubview(NSView())

        if isFloating {
            pinButton.onTap = { [weak self] in self?.onTogglePin?() }
            dockButton.configure(symbol: "sidebar.trailing", active: false, tooltip: String(localized: "Dock Back to Terminal"))
            dockButton.onTap = { [weak self] in self?.onDockBack?() }
            row.addArrangedSubview(pinButton)
            row.addArrangedSubview(dockButton)
        } else {
            expandButton.onTap = { [weak self] in self?.onToggleExpand?() }
            popOutButton.configure(symbol: "macwindow.on.rectangle", active: false, tooltip: String(localized: "Pop Out into Floating Window"))
            popOutButton.onTap = { [weak self] in self?.onPopOut?() }
            row.addArrangedSubview(expandButton)
            row.addArrangedSubview(popOutButton)
        }

        fullAppButton.configure(symbol: "arrow.up.forward.app", active: false, tooltip: String(localized: "Open in Full AI Assistant"))
        fullAppButton.onTap = { [weak self] in self?.onOpenFullAssistant?() }
        row.addArrangedSubview(fullAppButton)

        newButton.configure(symbol: "square.and.pencil", active: false, tooltip: String(localized: "New Conversation"))
        newButton.onTap = { [weak self] in self?.onNewConversation?() }
        row.addArrangedSubview(newButton)

        menuButton.configure(symbol: "chevron.down", active: false, tooltip: String(localized: "Templates & New Chat Options"), width: 16, pointSize: 9, borderlessPlain: true)
        menuButton.onTap = { [weak self] in self?.showTemplatesMenu() }
        row.addArrangedSubview(menuButton)

        if !isFloating {
            closeButton.configure(symbol: "xmark", active: false, tooltip: String(localized: "Close AI Panel"), width: 22, pointSize: 11, borderlessPlain: true)
            closeButton.onTap = { [weak self] in self?.onClose?() }
            row.addArrangedSubview(closeButton)
        }

        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: isFloating ? 12 : 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(
        iconSource: MacAIProviderIconSource,
        subtitle: String,
        isExpanded: Bool,
        isAlwaysOnTop: Bool,
        hasToggleExpand: Bool,
        hasPopOut: Bool,
        hasDockBack: Bool,
        templates: [AssistantChatTemplate]
    ) {
        badgeView.configure(source: iconSource, size: 26)
        subtitleLabel.stringValue = subtitle
        subtitleLabel.toolTip = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        self.templates = templates

        if isFloating {
            pinButton.configure(
                symbol: isAlwaysOnTop ? "pin.fill" : "pin",
                active: isAlwaysOnTop,
                tooltip: isAlwaysOnTop ? String(localized: "Always on Top (On)") : String(localized: "Pin Window on Top")
            )
            dockButton.isHidden = !hasDockBack
        } else {
            expandButton.isHidden = !hasToggleExpand
            expandButton.configure(
                symbol: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                active: isExpanded,
                tooltip: isExpanded ? String(localized: "Restore Side Panel Width") : String(localized: "Expand Side Panel")
            )
            popOutButton.isHidden = !hasPopOut
        }
    }

    private func showTemplatesMenu() {
        let menu = NSMenu()
        menu.addItem(AIPanelMenuItem(title: String(localized: "New Conversation")) { [weak self] in self?.onNewConversation?() })
        if !templates.isEmpty {
            menu.addItem(.separator())
            let hdr = NSMenuItem(title: String(localized: "Templates"), action: nil, keyEquivalent: "")
            hdr.isEnabled = false
            menu.addItem(hdr)
            for template in templates {
                menu.addItem(AIPanelMenuItem(title: "\(template.icon) \(template.name)") { [weak self] in
                    self?.onNewFromTemplate?(template)
                })
            }
        }
        menu.addItem(.separator())
        menu.addItem(AIPanelMenuItem(title: String(localized: "Manage Templates…")) { [weak self] in self?.onManageTemplates?() })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.height), in: menuButton)
    }
}

@MainActor
private final class AIPanelIconButton: NSButton {
    var onTap: (() -> Void)?
    private var isActive = false
    private var plain = false
    private var widthConstraint: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        target = self
        action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        let wc = widthAnchor.constraint(equalToConstant: 24)
        wc.isActive = true
        widthConstraint = wc
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(symbol: String, active: Bool, tooltip: String, width: CGFloat = 24, pointSize: CGFloat = 11.5, borderlessPlain: Bool = false) {
        isActive = active
        plain = borderlessPlain
        widthConstraint?.constant = width
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        img?.isTemplate = true
        image = img
        symbolConfiguration = .init(pointSize: pointSize, weight: .medium)
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
        updateStyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        contentTintColor = isActive ? RXNativeColor.accent : RXNativeColor.inkSecondary
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if plain {
                layer?.backgroundColor = nil
            } else {
                layer?.backgroundColor = (isActive ? RXNativeColor.accent.withAlphaComponent(0.14) : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
            }
        }
    }

    @objc private func fire() { onTap?() }
}

@MainActor
private final class AIPanelMenuItem: NSMenuItem {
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

private struct MacAIPanelSubBarBridge: NSViewRepresentable {
    let autoAttach: Bool
    let showSSHOps: Bool
    let onToggleAutoAttach: (Bool) -> Void
    let onToggleSSHOps: () -> Void

    func makeNSView(context _: Context) -> MacAIPanelSubBarNSView {
        MacAIPanelSubBarNSView()
    }

    func updateNSView(_ nsView: MacAIPanelSubBarNSView, context _: Context) {
        nsView.onToggleAutoAttach = onToggleAutoAttach
        nsView.onToggleSSHOps = onToggleSSHOps
        nsView.configure(autoAttach: autoAttach, showSSHOps: showSSHOps)
    }
}

@MainActor
private final class MacAIPanelSubBarNSView: NSView {
    var onToggleAutoAttach: ((Bool) -> Void)?
    var onToggleSSHOps: (() -> Void)?

    private let check = NSButton(checkboxWithTitle: String(localized: "Auto-attach terminal screen"), target: nil, action: nil)
    private let opsButton = NSButton(title: String(localized: "SSH Ops"), target: nil, action: nil)
    private var showSSHOps = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        check.controlSize = .small
        check.font = .systemFont(ofSize: 11.5)
        check.target = self
        check.action = #selector(checkToggled)

        let img = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
        img?.isTemplate = true
        opsButton.image = img
        opsButton.imagePosition = .imageLeading
        opsButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        opsButton.isBordered = false
        opsButton.wantsLayer = true
        opsButton.layer?.cornerRadius = 10
        opsButton.font = .systemFont(ofSize: 10.5, weight: .semibold)
        opsButton.toolTip = String(localized: "Show live SSH commands and output inline")
        opsButton.target = self
        opsButton.action = #selector(opsTapped)
        opsButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            opsButton.heightAnchor.constraint(equalToConstant: 20),
            opsButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 70),
        ])

        let row = NSStackView(views: [check, NSView(), opsButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(autoAttach: Bool, showSSHOps: Bool) {
        check.state = autoAttach ? .on : .off
        self.showSSHOps = showSSHOps
        updateOpsStyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateOpsStyle()
    }

    private func updateOpsStyle() {
        opsButton.contentTintColor = showSSHOps ? RXNativeColor.accent : RXNativeColor.inkSecondary
        effectiveAppearance.performAsCurrentDrawingAppearance {
            opsButton.layer?.backgroundColor = (showSSHOps ? RXNativeColor.accent.withAlphaComponent(0.14) : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        }
    }

    @objc private func checkToggled() { onToggleAutoAttach?(check.state == .on) }
    @objc private func opsTapped() { onToggleSSHOps?() }
}

private struct MacAIPanelSetupBridge: NSViewRepresentable {
    let onOpenAssistant: () -> Void

    func makeNSView(context _: Context) -> MacAIPanelSetupNSView {
        MacAIPanelSetupNSView()
    }

    func updateNSView(_ nsView: MacAIPanelSetupNSView, context _: Context) {
        nsView.onOpenAssistant = onOpenAssistant
    }
}

@MainActor
private final class MacAIPanelSetupNSView: NSView {
    var onOpenAssistant: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView()
        let img = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        img?.isTemplate = true
        icon.image = img
        icon.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        icon.contentTintColor = RXNativeColor.accent

        let title = NSTextField(labelWithString: String(localized: "Configure an AI Provider"))
        title.font = RXNativeFont.bodyStrong
        title.textColor = RXNativeColor.ink

        let desc = NSTextField(wrappingLabelWithString: String(localized: "Open Assistant in the sidebar to configure Apple Intelligence or a remote AI provider."))
        desc.font = RXNativeFont.help
        desc.textColor = RXNativeColor.inkSecondary
        desc.alignment = .center

        let btn = RXNativeButton(title: String(localized: "Open Assistant"), style: .primary, target: self, action: #selector(openTapped))

        let stack = NSStackView(views: [icon, title, desc, btn])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    @objc private func openTapped() { onOpenAssistant?() }
}

private struct MacAIPanelQuickActionsBridge: NSViewRepresentable {
    let onSelectPrompt: (String) -> Void

    func makeNSView(context _: Context) -> MacAIPanelQuickActionsNSView {
        MacAIPanelQuickActionsNSView()
    }

    func updateNSView(_ nsView: MacAIPanelQuickActionsNSView, context _: Context) {
        nsView.onSelectPrompt = onSelectPrompt
    }
}

@MainActor
private final class MacAIPanelQuickActionsNSView: NSView {
    var onSelectPrompt: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let cap = NSTextField(labelWithString: String(localized: "Quick Actions").uppercased())
        cap.font = .systemFont(ofSize: 10.5, weight: .semibold)
        cap.textColor = RXNativeColor.inkSecondary

        let c1 = makeCard(
            title: String(localized: "Explain current screen & errors"),
            icon: "stethoscope",
            tint: RXNativeColor.success,
            prompt: String(localized: "Analyze the current SSH terminal screen output, explain any errors or warnings, and give me the exact fix commands.")
        )
        let c2 = makeCard(
            title: String(localized: "Check services & ports"),
            icon: "network",
            tint: RXNativeColor.series2,
            prompt: String(localized: "Give me a concise shell command to inspect listening ports and failed systemd services on this server.")
        )
        let c3 = makeCard(
            title: String(localized: "Check disk & memory"),
            icon: "internaldrive",
            tint: .systemOrange,
            prompt: String(localized: "Help me inspect disk usage, large log directories, and top memory processes on this server.")
        )

        let stack = NSStackView(views: [cap, c1, c2, c3])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            c1.widthAnchor.constraint(equalTo: stack.widthAnchor),
            c2.widthAnchor.constraint(equalTo: stack.widthAnchor),
            c3.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func makeCard(title: String, icon: String, tint: NSColor, prompt: String) -> NSView {
        AIPanelQuickCardNSView(title: title, icon: icon, tint: tint) { [weak self] in
            self?.onSelectPrompt?(prompt)
        }
    }
}

@MainActor
private final class AIPanelQuickCardNSView: NSView {
    private let tint: NSColor
    private let action: () -> Void
    private var isHovered = false
    private var tracking: NSTrackingArea?

    init(title: String, icon: String, tint: NSColor, action: @escaping () -> Void) {
        self.tint = tint
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5

        let iconBox = NSView()
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7
        iconBox.layer?.cornerCurve = .continuous
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([iconBox.widthAnchor.constraint(equalToConstant: 26), iconBox.heightAnchor.constraint(equalToConstant: 26)])
        let iv = NSImageView()
        let img = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        img?.isTemplate = true
        iv.image = img
        iv.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        iv.contentTintColor = tint
        iv.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iv)
        NSLayoutConstraint.activate([iv.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor), iv.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor)])

        let lbl = NSTextField(wrappingLabelWithString: title)
        lbl.font = .systemFont(ofSize: 12, weight: .medium)
        lbl.textColor = RXNativeColor.ink
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let arrow = NSImageView()
        let aImg = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        aImg?.isTemplate = true
        arrow.image = aImg
        arrow.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        arrow.contentTintColor = RXNativeColor.inkTertiary
        arrow.setContentHuggingPriority(.required, for: .horizontal)

        let row = NSStackView(views: [iconBox, lbl, NSView(), arrow])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconBox.layer?.backgroundColor = tint.withAlphaComponent(0.13).cgColor
        }
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private var isSubmittingQuickAction = false
    private var lastTriggerAt: Date = .distantPast

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with _: NSEvent) { isHovered = true; updateColors() }
    override func mouseExited(with _: NSEvent) { isHovered = false; updateColors() }
    override func mouseDown(with _: NSEvent) {
        let now = Date()
        guard now.timeIntervalSince(lastTriggerAt) > 0.35, !isSubmittingQuickAction else { return }
        lastTriggerAt = now
        isSubmittingQuickAction = true
        alphaValue = 0.72
        action()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.isSubmittingQuickAction = false
            self?.alphaValue = 1.0
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isHovered ? RXNativeColor.rowHover : RXNativeColor.surfaceSunken.withAlphaComponent(0.78)).cgColor
            layer?.borderColor = (isHovered ? tint.withAlphaComponent(0.45) : RXNativeColor.hairline).cgColor
        }
    }
}

// MARK: - Isolated Live SSH Strip (Pure AppKit)

private struct MacLiveSSHOperationStripHost: View {
    let session: ConversationSession

    var body: some View {
        // Hide while awaiting approval: the command is not executing yet and is
        // already presented in the in-place approval card below.
        let activeOp = session.approvalGate.hasPendingRequest ? nil : session.activeSSHOperation
        if let op = activeOp {
            MacLiveSSHOperationStripBridge(host: op.hosts.first, command: op.command)
        }
    }
}

private struct MacLiveSSHOperationStripBridge: NSViewRepresentable {
    let host: String?
    let command: String?

    func makeNSView(context _: Context) -> MacLiveSSHOperationStripNSView {
        MacLiveSSHOperationStripNSView()
    }

    func updateNSView(_ nsView: MacLiveSSHOperationStripNSView, context _: Context) {
        nsView.configure(host: host, command: command)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacLiveSSHOperationStripNSView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 360
        guard raw.isFinite, raw > 0 else { return nil }
        let w = max(240, raw)
        return CGSize(width: w, height: nsView.preferredHeight(forWidth: w))
    }
}

@MainActor
private final class MacLiveSSHOperationStripNSView: NSView {
    private let pulseRing = NSView()
    private let dot = NSView()
    private let hostLabel = NSTextField(labelWithString: "")
    private let commandScroll = NSScrollView()
    private let commandLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        let dotWrap = NSView()
        dotWrap.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dotWrap.widthAnchor.constraint(equalToConstant: 14), dotWrap.heightAnchor.constraint(equalToConstant: 14)])

        pulseRing.wantsLayer = true
        pulseRing.layer?.cornerRadius = 7
        pulseRing.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.frame = NSRect(x: 3.5, y: 3.5, width: 7, height: 7)
        dotWrap.addSubview(pulseRing)
        dotWrap.addSubview(dot)

        let caption = NSTextField(labelWithString: String(localized: "Running on SSH"))
        caption.font = .systemFont(ofSize: 10.5, weight: .semibold)
        caption.textColor = RXNativeColor.accent

        hostLabel.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        hostLabel.textColor = RXNativeColor.inkSecondary

        let titleRow = NSStackView(views: [caption, hostLabel, NSView()])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 5

        commandLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        commandLabel.textColor = RXNativeColor.ink
        commandLabel.isSelectable = true
        commandLabel.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedSSHStripDocView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(commandLabel)
        commandScroll.documentView = doc
        commandScroll.drawsBackground = false
        commandScroll.hasVerticalScroller = true
        commandScroll.autohidesScrollers = true
        commandScroll.borderType = .noBorder
        commandScroll.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [titleRow, commandScroll])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let row = NSStackView(views: [dotWrap, textStack])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 8

        let hair = RXNativeHairlineView()
        row.translatesAutoresizingMaskIntoConstraints = false
        hair.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        addSubview(hair)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: hair.topAnchor, constant: -8),
            hair.leadingAnchor.constraint(equalTo: leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: trailingAnchor),
            hair.bottomAnchor.constraint(equalTo: bottomAnchor),
            titleRow.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            commandScroll.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            commandScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 68),
            doc.leadingAnchor.constraint(equalTo: commandScroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: commandScroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: commandScroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: commandScroll.contentView.widthAnchor),
            commandLabel.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            commandLabel.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            commandLabel.topAnchor.constraint(equalTo: doc.topAnchor),
            commandLabel.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulse()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.08).cgColor
            pulseRing.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.28).cgColor
            dot.layer?.backgroundColor = RXNativeColor.accent.cgColor
        }
    }

    private func updatePulse() {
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

    func configure(host: String?, command: String?) {
        hostLabel.stringValue = host ?? ""
        hostLabel.isHidden = (host ?? "").isEmpty
        if let command, !command.isEmpty {
            commandLabel.stringValue = "$ \(command)"
            commandScroll.isHidden = false
            commandScroll.toolTip = "$ \(command)"
        } else {
            commandScroll.isHidden = true
        }
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        if commandScroll.isHidden { return 34 }
        // Measure text purely with boundingRect; activating constraints or calling
        // fittingSize during SwiftUI sizeThatFits dirties the window constraint engine
        // and crashes AppKit when dragging/resizing the AI Assistant window.
        let maxTextWidth = max(120, width - 48)
        let font = commandLabel.font ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
        let rect = (commandLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return min(104, max(44, 34 + ceil(rect.height)))
    }
}

private final class FlippedSSHStripDocView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Resizable Panel Divider (Pure AppKit)

struct MacPanelResizeHandle: View {
    @Binding var width: Double
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let defaultWidth: CGFloat
    var onDragBegan: (() -> Void)?

    var body: some View {
        NativeVerticalResizeHandleBridge(
            width: width,
            minWidth: minWidth,
            maxWidth: maxWidth,
            defaultWidth: defaultWidth,
            inverted: true,
            onDragBegan: onDragBegan,
            onWidthChange: { width = $0 }
        )
        .frame(width: 10)
    }
}
