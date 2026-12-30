//
//  MacAssistantView.swift
//  Tamio (macOS)
//
//  Refactored native macOS AI Fleet Assistant workspace:
//  - Integrates seamlessly into Tamio's native Liquid Glass window toolbar
//    (`.pageChrome()` + `.pageToolbar`), eliminating redundant stacked bars
//  - Inset frosted-glass Conversation History rail with live previews, relative
//    timestamps, pinned filter, full-text search, and hover resize handle
//  - Fleet-aware welcome view & brand-rich provider/model switcher
//  - Document-first transcript flowing into the floating glass composer dock
//    with live SSH execution ribbon, pinned skills bar, and in-place approval
//

import AppKit
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign
import TamioModule
import UniformTypeIdentifiers

struct MacAssistantView: View {
    @EnvironmentObject private var store: TamioStore
    @State private var assistant = ServerAssistant.shared
    @State private var providerStore = AIProviderStore.shared
    @State private var skillStore = ServerOpsSkillStore.shared
    @State private var bridge = AssistantAgentBridge.shared

    @AppStorage("sb.moe.tamio.assistantHistoryShown") private var showHistorySidebar = true
    @AppStorage("sb.moe.tamio.assistantHistoryWidth") private var historySidebarWidth: Double = 256
    @State private var searchFocusTrigger: UUID?
    @State private var showProvidersSheet = false
    @State private var showSkillsSheet = false
    @State private var showTemplatesSheet = false
    @State private var exportingImageConversation: AssistantConversation?
    @State private var showProviderModelPopover = false
    @State private var showHostScopePopover = false
    @State private var showContextPopover = false
    @State private var historySearch = ""
    @State private var matchedSearchIDs: Set<UUID>?
    @State private var toastMessage: String?
    @FocusState private var composerFocused: Bool
    @Namespace private var zoomNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    // Rename dialog state
    @State private var renamingConversation: AssistantConversation?
    @State private var renameTitle = ""
    @State private var renameEmoji = ""

    private var appleReady: Bool { providerStore.isAppleIntelligenceReady }
    private var pccReady: Bool { providerStore.isPrivateCloudComputeReady }
    private var activeConversation: AssistantConversation { assistant.activeConversation }
    private var activeSession: ConversationSession { assistant.activeSession }
    private var effectiveSelection: AIActiveSelection { assistant.effectiveSelection(for: activeConversation.id) }
    private var activeIconSource: MacAIProviderIconSource {
        MacAIProviderIconSource.from(selection: effectiveSelection, store: providerStore)
    }

    private var contextRefreshKey: String {
        let conv = activeConversation
        return "\(conv.id.uuidString)|\(activeSession.messages.count)|\(assistant.contextTokenBudget)|\(conv.compactedUpToMessageID?.uuidString ?? "")|\(conv.effectiveToolsEnabled)|\(conv.effectiveMode.rawValue)|\(assistant.enabledToolGroups.count)|\(conv.pinnedSkillIDs.count)|\(assistant.crossSessionMemoryEnabled)|\(assistant.includeDynamicSystemInfo)|\(assistant.additionalSystemPrompt.count)|\(assistant.mcpService.enabledToolCount)|\(store.machineGroup.machines.count)"
    }

    private var pinnedSkills: [ServerOpsSkill] {
        let ids = assistant.pinnedSkillIDs
        return skillStore.enabledSkills.filter { ids.contains($0.id) }
    }

    private var scopedCountLabel: String {
        let count = assistant.resolvedScopedMachines(for: activeConversation.id).count
        switch assistant.targetScope {
        case .all: return String(localized: "All (\(count))")
        case let .group(group): return "\(group) (\(count))"
        case .hosts: return String(localized: "\(count) Hosts")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showHistorySidebar {
                MacAssistantSidebar(
                    assistant: assistant,
                    bridge: bridge,
                    searchText: $historySearch,
                    searchFocusTrigger: searchFocusTrigger,
                    matchedSearchIDs: matchedSearchIDs,
                    onNewConversation: createNewConversation,
                    onNewFromTemplate: createConversation(from:),
                    onManageTemplates: { showTemplatesSheet = true },
                    onRequestRename: { conv in
                        renameTitle = conv.title
                        renameEmoji = conv.icon
                        renamingConversation = conv
                    },
                    onExportMarkdown: exportConversationMarkdown,
                    onCopyAsImage: copyConversationAsImage,
                    onExportImage: { conv in
                        exportingImageConversation = conv
                    }
                )
                .frame(width: min(340, max(212, CGFloat(historySidebarWidth))))
                .padding(.leading, RX.Space.s3)
                .padding(.top, 10)
                .padding(.bottom, RX.Space.s3)
                .transition(.move(edge: .leading).combined(with: .opacity))

                AssistantSidebarResizeHandle(
                    width: $historySidebarWidth,
                    minWidth: 212,
                    maxWidth: 340,
                    defaultWidth: 256
                )
                .padding(.vertical, RX.Space.s3)
            }

            mainChatColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: showHistorySidebar)
        .background(keyboardShortcutBridge)
        .pageChrome()
        .pageToolbar(
            primary: ToolbarAction("New Conversation", systemImage: "plus", primary: true) {
                createNewConversation()
            }
        ) {
            AlignedWithContent(margin: RX.Space.s3) {
                HStack(spacing: 6) {
                    historyToggleButton
                    providerAndModelToolbarPill
                }
            }
        } trailing: {
            contextUsageToolbarButton

            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                    assistant.inlineActivityStepsEnabled.toggle()
                }
            } label: {
                Label("Inline Steps", rx: "terminal")
                    .foregroundStyle(assistant.inlineActivityStepsEnabled ? Color.rxAccent : Color.rxInkSecondary)
            }
            .help(String(localized: "Show thinking and SSH tool operations inline"))

            Button {
                showSkillsSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Label("Ops Skills", systemImage: assistant.pinnedSkillIDs.isEmpty ? "wand.and.stars" : "wand.and.stars.inverse")
                        .foregroundStyle(assistant.pinnedSkillIDs.isEmpty ? Color.rxInkSecondary : Color.rxAccent)
                    if !assistant.pinnedSkillIDs.isEmpty {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: 2, y: -1)
                    }
                }
            }
            .help(String(localized: "Ops Skills (\(skillStore.enabledSkills.count))"))

            Button {
                showProvidersSheet = true
            } label: {
                Label("AI Providers", systemImage: "slider.horizontal.3")
            }
            .help(String(localized: "AI Providers & Preferences"))

            Menu {
                activeConversationMenuItems
            } label: {
                Label("Conversation Actions", systemImage: "ellipsis.circle")
            }
            .help(String(localized: "Conversation Actions"))
        }
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.rxOnAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.rxAccentSolid, in: Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: "\(historySearch)|\(assistant.searchIncludesReasoning)") {
            let query = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                matchedSearchIDs = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            matchedSearchIDs = await assistant.searchConversationIDs(query: query)
        }
        .task(id: contextRefreshKey) {
            assistant.scheduleContextUsageRefresh(for: activeConversation.id)
        }
        .onAppear {
            bridge.install()
            bridge.inlineApprovalActive = true
            Task { await providerStore.refreshAppleIntelligenceAvailability() }
            if !assistant.mcpService.servers.isEmpty, assistant.mcpService.enabledToolCount == 0 {
                Task { await assistant.mcpService.refreshAllEnabledServers() }
            }
        }
        .onDisappear {
            bridge.inlineApprovalActive = false
            assistant.flushDraft()
        }
        .sheet(isPresented: $showProvidersSheet) {
            MacAIProvidersSheet(store: providerStore, assistant: assistant) {
                showProvidersSheet = false
            }
        }
        .sheet(isPresented: $showSkillsSheet) {
            MacOpsSkillsSheet(store: skillStore, assistant: assistant) {
                showSkillsSheet = false
            }
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                createConversation(from: template)
            }
            .tamioAssistantTheme()
        }
        .sheet(item: $exportingImageConversation) { conv in
            AssistantConversationExportSheet(
                title: conv.title,
                subtitle: assistant.activeModelLabel(for: conv.id),
                messages: assistant.session(for: conv.id).messages
            )
            .tamioAssistantTheme()
        }
        .sheet(item: $renamingConversation) { conv in
            SheetScaffold("Rename Conversation") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        TextField("Emoji", text: $renameEmoji)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 56)
                        TextField("Conversation Title", text: $renameTitle)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding()
                .frame(width: 380)
            } footer: {
                Spacer()
                Button("Cancel") { renamingConversation = nil }
                    .buttonStyle(.rx)
                Button("Save") {
                    assistant.renameConversation(conv.id, title: renameTitle, icon: renameEmoji.isEmpty ? nil : renameEmoji)
                    renamingConversation = nil
                }
                .buttonStyle(.rxPrimary)
                .disabled(renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .tamioAssistantTheme()
    }

    // MARK: - Native Toolbar Items

    private var historyToggleButton: some View {
        let backgroundCount = assistant.backgroundActivityCount
        let hasBackgroundApproval = assistant.pendingApprovalConversationIDs.contains { $0 != assistant.activeConversationID }

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                showHistorySidebar.toggle()
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(showHistorySidebar ? Color.rxAccent : Color.rxInkSecondary)
                    .frame(width: 26, height: 24)
                    .background(
                        showHistorySidebar ? Color.rxAccentFill : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )

                if backgroundCount > 0 {
                    Circle()
                        .fill(hasBackgroundApproval ? Color.orange : Color.rxAccent)
                        .frame(width: 7, height: 7)
                        .offset(x: 2, y: -1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .help(String(localized: "Toggle Conversation History"))
    }

    private var providerAndModelToolbarPill: some View {
        Button {
            showProviderModelPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                MacAIProviderInlineIcon(source: activeIconSource, length: 14)

                Text(assistant.activeProviderLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.rxInk)

                let model = assistant.activeModelLabel()
                if !model.isEmpty {
                    HStack(spacing: 4) {
                        if let kind = AIModelVendor.detect(for: model).brandKind {
                            AIProviderInlineIcon(kind: kind, size: 11)
                        }
                        Text(model)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.rxInkTertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showProviderModelPopover, arrowEdge: .bottom) {
            MacProviderModelPopover(
                providerStore: providerStore,
                assistant: assistant,
                appleReady: appleReady,
                pccReady: pccReady,
                effectiveSelection: effectiveSelection,
                onManageProviders: {
                    showProviderModelPopover = false
                    showProvidersSheet = true
                },
                onDismiss: {
                    showProviderModelPopover = false
                }
            )
        }
    }

    private var contextUsageToolbarButton: some View {
        let usage = assistant.cachedContextUsage(for: activeConversation.id)
        let ratio = usage.budget > 0 ? min(1.0, max(0.0, Double(usage.usedTokens) / Double(usage.budget))) : 0
        let ringColor: Color = ratio >= 0.90 ? .rxDanger : (ratio >= 0.75 ? .rxWarning : .rxAccent)
        let textColor: Color = ratio >= 0.90 ? .rxDanger : (ratio >= 0.75 ? .rxWarning : .rxInkSecondary)

        return Button {
            showContextPopover.toggle()
        } label: {
            HStack(spacing: 5.5) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1.75)
                    Circle()
                        .trim(from: 0, to: max(0.06, ratio))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 12, height: 12)

                Text("\(MacContextUsagePopover.formatCompactTokens(usage.usedTokens)) / \(MacContextUsagePopover.formatCompactTokens(usage.budget))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(textColor)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                ratio >= 0.75 ? ringColor.opacity(0.14) : Color.primary.opacity(0.05),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Context window usage and memory settings"))
        .popover(isPresented: $showContextPopover, arrowEdge: .bottom) {
            MacContextUsagePopover(
                assistant: assistant,
                activeConversationID: activeConversation.id,
                session: activeSession,
                usage: usage
            ) {
                showContextPopover = false
            }
        }
    }

    @ViewBuilder
    private var activeConversationMenuItems: some View {
        let conv = activeConversation
        Button {
            renameTitle = conv.title
            renameEmoji = conv.icon
            renamingConversation = conv
        } label: {
            Label("Rename…", systemImage: "pencil")
        }

        Button {
            assistant.togglePin(conv.id)
        } label: {
            Label(
                conv.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                systemImage: conv.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            _ = assistant.duplicateConversation(conv.id)
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        Button {
            activeSession.compactContextNow()
        } label: {
            Label("Compact Context", systemImage: "arrow.triangle.2.circlepath")
        }
        .disabled(activeSession.isStreaming || activeSession.isCompactingContext)

        Button {
            assistant.compressConversation(conv.id)
        } label: {
            Label("Compress into New Chat", systemImage: "arrow.down.right.and.arrow.up.left")
        }
        .disabled(activeSession.isStreaming)

        Button {
            exportConversationMarkdown(conv)
        } label: {
            Label("Export Markdown…", systemImage: "square.and.arrow.up")
        }

        Button {
            let targetID = conv.id
            Task { @MainActor in
                let md = await assistant.exportMarkdownAsync(for: targetID)
                AssistantPasteboard.copy(md)
                flashToast(String(localized: "Copied as Markdown"))
            }
        } label: {
            Label("Copy as Markdown", systemImage: "doc.on.doc")
        }

        Button {
            copyConversationAsImage(conv)
        } label: {
            Label("Copy as Image", systemImage: "photo")
        }

        Button {
            exportingImageConversation = conv
        } label: {
            Label("Export Image…", systemImage: "photo.badge.arrow.down")
        }

        Divider()

        Button {
            showTemplatesSheet = true
        } label: {
            Label("Manage Templates…", systemImage: "slider.horizontal.3")
        }

        Divider()

        Button(role: .destructive) {
            assistant.deleteConversation(conv.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    // MARK: - Main Chat Column

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            if !assistant.isReadyToChat {
                MacAssistantSetupView {
                    showProvidersSheet = true
                }
                .transition(.opacity)
            } else {
                MacAssistantCanvasBody(
                    assistant: assistant,
                    providerStore: providerStore,
                    skillStore: skillStore,
                    session: activeSession,
                    zoomNamespace: zoomNamespace,
                    scopedCountLabel: scopedCountLabel,
                    onSelectPrompt: { prompt in
                        activeSession.send(prompt)
                    },
                    onTapScope: { showHostScopePopover = true },
                    onTapModel: { showProviderModelPopover = true },
                    onTapSkills: { showSkillsSheet = true },
                    onSaveSnippet: { code, lang in
                        saveSnippet(code: code, language: lang)
                    },
                    onRefillComposer: { text, attachments in
                        assistant.draftText = text
                        assistant.draftAttachments = attachments
                        composerFocused = true
                    }
                )
                .layoutPriority(-1)

                composerDock
            }
        }
    }

    private var composerDock: some View {
        VStack(spacing: 7) {
            if !assistant.inlineActivityStepsEnabled {
                MacAssistantLiveSSHStrip(session: activeSession)
            }

            if assistant.targetScope.isFiltered || !pinnedSkills.isEmpty {
                activeContextRibbon
            }

            UnifiedComposerView(
                assistant: assistant,
                session: activeSession,
                text: Binding(
                    get: { assistant.draftText },
                    set: { assistant.draftText = $0 }
                ),
                attachments: Binding(
                    get: { assistant.draftAttachments },
                    set: { assistant.draftAttachments = $0 }
                ),
                compact: false,
                scopeLabel: store.machineGroup.machines.isEmpty ? nil : scopedCountLabel,
                isScopeFiltered: assistant.targetScope.isFiltered,
                onTapScope: store.machineGroup.machines.isEmpty ? nil : { showHostScopePopover.toggle() },
                onTapSkills: { showSkillsSheet = true },
                externalFocus: $composerFocused,
                zoomNamespace: zoomNamespace,
                onSend: { text, attachments in
                    assistant.draftText = ""
                    assistant.draftAttachments = []
                    assistant.flushDraft()
                    activeSession.send(text, attachments: attachments)
                }
            )
            .popover(isPresented: $showHostScopePopover, arrowEdge: .top) {
                MacHostScopePopover(
                    machines: store.machineGroup.machines,
                    scope: Binding(
                        get: { assistant.targetScope },
                        set: { assistant.targetScope = $0 }
                    )
                )
            }
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    private var activeContextRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if assistant.targetScope.isFiltered {
                    HStack(spacing: 5) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.rxAccent)
                        Text(scopedCountLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.rxAccent)
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                assistant.targetScope = .all
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.rxAccent.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Reset target scope to all servers"))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.rxAccentFill, in: Capsule())
                }

                ForEach(pinnedSkills) { skill in
                    HStack(spacing: 4.5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text(skill.name)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.rxInk)
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                assistant.togglePinnedSkill(skill.id)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.rxInkSecondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Unpin skill"))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.13), in: Capsule())
                }
            }
            .padding(.horizontal, 4)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - Actions & Keyboard Shortcuts

    private var keyboardShortcutBridge: some View {
        Group {
            Button("") { createNewConversation() }
                .keyboardShortcut("n", modifiers: .command)
            Button("") {
                if !showHistorySidebar {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                        showHistorySidebar = true
                    }
                }
                searchFocusTrigger = UUID()
            }
            .keyboardShortcut("k", modifiers: .command)
            Button("") {
                if activeSession.isStreaming {
                    activeSession.stopGenerating()
                }
            }
            .keyboardShortcut(".", modifiers: .command)
            Button("") {
                copyLatestAssistantReply()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("") {
                _ = assistant.duplicateConversation(activeConversation.id)
            }
            .keyboardShortcut("d", modifiers: .command)
            Button("") {
                exportConversationMarkdown(activeConversation)
            }
            .keyboardShortcut("e", modifiers: .command)
            Button("") {
                renameTitle = activeConversation.title
                renameEmoji = activeConversation.icon
                renamingConversation = activeConversation
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("") {
                assistant.togglePin(activeConversation.id)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("") {
                if !activeSession.isStreaming {
                    activeSession.regenerateLastReply()
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            Button("") {
                composerFocused = true
            }
            .keyboardShortcut("l", modifiers: .command)
        }
        .labelsHidden()
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func createNewConversation() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
            _ = assistant.createNewConversation()
        }
        composerFocused = true
    }

    private func createConversation(from template: AssistantChatTemplate) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
            _ = assistant.createConversation(from: template)
        }
        composerFocused = true
    }

    private func copyLatestAssistantReply() {
        guard let last = activeSession.messages.last(where: {
            $0.role == .assistant && !$0.trimmedText.isEmpty && !$0.isPlaceholderText
        }) else { return }
        AssistantPasteboard.copy(last.trimmedText)
        flashToast(String(localized: "Copied latest reply"))
    }

    private func copyConversationAsImage(_ conv: AssistantConversation) {
        let msgs = assistant.session(for: conv.id).messages
        let title = conv.title
        let subtitle = assistant.activeModelLabel(for: conv.id)
        let currentScheme = colorScheme
        Task { @MainActor in
            guard let png = await AssistantConversationCapture.renderPNGDataAsync(
                title: title,
                subtitle: subtitle,
                messages: msgs,
                theme: TamioAssistantTheme.theme,
                colorScheme: currentScheme
            ) else { return }
            AssistantPasteboard.copyImage(png)
            flashToast(String(localized: "Copied as Image"))
        }
    }

    private func exportConversationMarkdown(_ conv: AssistantConversation) {
        let convID = conv.id
        let title = conv.title
        Task { @MainActor in
            let md = await assistant.exportMarkdownAsync(for: convID)
            let panel = NSSavePanel()
            let safeTitle = title
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            panel.nameFieldStringValue = "\(safeTitle.isEmpty ? "Conversation" : safeTitle).md"
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
            panel.canCreateDirectories = true
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                Task.detached(priority: .utility) {
                    try? md.write(to: url, atomically: true, encoding: .utf8)
                }
            }
            if let window = NSApp.keyWindow ?? Mac.mainWindow {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }
    }

    private func saveSnippet(code: String, language: String?) {
        let firstLine = code.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "AI Snippet"
        let cleanName = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(48))
        var snippet = RDSnippet()
        snippet.name = cleanName.isEmpty ? "AI Snippet" : cleanName
        snippet.group = "AI Assistant"
        snippet.code = code
        if let language, !language.isEmpty {
            snippet.comment = "Saved from Tamio AI (\(language))"
        }
        store.snippetGroup.insert(snippet)
        flashToast(String(localized: "Saved to Snippets"))
    }

    private func flashToast(_ message: String) {
        withAnimation(.snappy) { toastMessage = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.snappy) {
                if toastMessage == message { toastMessage = nil }
            }
        }
    }
}

// MARK: - Isolated Canvas Body (Prevents Streaming Invalidations on Toolbar & Sidebar)

private struct MacAssistantCanvasBody: View {
    let assistant: ServerAssistant
    let providerStore: AIProviderStore
    let skillStore: ServerOpsSkillStore
    let session: ConversationSession
    let zoomNamespace: Namespace.ID
    let scopedCountLabel: String
    let onSelectPrompt: (String) -> Void
    let onTapScope: () -> Void
    let onTapModel: () -> Void
    let onTapSkills: () -> Void
    let onSaveSnippet: @MainActor @Sendable (String, String?) -> Void
    let onRefillComposer: (String, [AssistantAttachment]) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasContent: Bool {
        session.hasVisibleMessages
            || session.approvalGate.hasPendingRequest
            || session.isStreaming
            || session.isLoadingMessages
    }

    var body: some View {
        Group {
            if session.isLoadingMessages {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !hasContent {
                MacAssistantWelcomeView(
                    assistant: assistant,
                    providerStore: providerStore,
                    skillStore: skillStore,
                    scopedCountLabel: scopedCountLabel,
                    onSelectPrompt: onSelectPrompt,
                    onTapScope: onTapScope,
                    onTapModel: onTapModel,
                    onTapSkills: onTapSkills
                )
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
            } else {
                AssistantTranscriptView(
                    assistant: assistant,
                    session: session,
                    compact: false,
                    zoomNamespace: zoomNamespace,
                    maxReadingWidth: 820,
                    horizontalPadding: 24,
                    bottomPadding: 20,
                    defaultExpandSSHOperations: assistant.inlineActivityStepsEnabled,
                    codeActions: AssistantMarkdownCodeActions(
                        onSaveSnippet: onSaveSnippet
                    ),
                    onRefillComposer: onRefillComposer
                )
                .id(session.conversationID)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hasContent)
    }
}

// MARK: - Isolated Live SSH Strip (Pure AppKit)

private struct MacAssistantLiveSSHStrip: View {
    let session: ConversationSession

    var body: some View {
        let activeOp = session.approvalGate.hasPendingRequest ? nil : session.activeSSHOperation
        if let op = activeOp {
            MacAssistantLiveSSHStripBridge(hosts: op.hosts, command: op.command)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct MacAssistantLiveSSHStripBridge: NSViewRepresentable {
    let hosts: [String]
    let command: String?

    func makeNSView(context _: Context) -> MacAssistantLiveSSHStripNSView {
        MacAssistantLiveSSHStripNSView()
    }

    func updateNSView(_ nsView: MacAssistantLiveSSHStripNSView, context _: Context) {
        nsView.configure(hosts: hosts, command: command)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacAssistantLiveSSHStripNSView, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 480
        guard raw.isFinite, raw > 0 else { return nil }
        let w = max(240, raw)
        return CGSize(width: w, height: nsView.preferredHeight(forWidth: w))
    }
}

@MainActor
private final class MacAssistantLiveSSHStripNSView: NSView {
    private let pulseRing = NSView()
    private let dot = NSView()
    private let hostBadge = NSView()
    private let hostLabel = NSTextField(labelWithString: "")
    private let cmdScroll = NSScrollView()
    private let cmdLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = RXNativeColor.surface.cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = RXNativeColor.accent.withAlphaComponent(0.28).cgColor
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func setupUI() {
        let dotWrap = NSView()
        dotWrap.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dotWrap.widthAnchor.constraint(equalToConstant: 14), dotWrap.heightAnchor.constraint(equalToConstant: 14)])
        pulseRing.wantsLayer = true
        pulseRing.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.28).cgColor
        pulseRing.layer?.cornerRadius = 7
        pulseRing.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
        dot.wantsLayer = true
        dot.layer?.backgroundColor = RXNativeColor.accent.cgColor
        dot.layer?.cornerRadius = 3.5
        dot.frame = NSRect(x: 3.5, y: 3.5, width: 7, height: 7)
        dotWrap.addSubview(pulseRing)
        dotWrap.addSubview(dot)

        let caption = NSTextField(labelWithString: String(localized: "Running on SSH"))
        caption.font = .systemFont(ofSize: 10.5, weight: .semibold)
        caption.textColor = RXNativeColor.accent
        caption.setContentHuggingPriority(.required, for: .horizontal)

        hostBadge.wantsLayer = true
        hostBadge.layer?.cornerRadius = 8
        hostBadge.layer?.backgroundColor = RXNativeColor.ink.withAlphaComponent(0.06).cgColor
        hostLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        hostLabel.textColor = RXNativeColor.inkSecondary
        hostLabel.translatesAutoresizingMaskIntoConstraints = false
        hostBadge.addSubview(hostLabel)
        NSLayoutConstraint.activate([
            hostLabel.leadingAnchor.constraint(equalTo: hostBadge.leadingAnchor, constant: 6),
            hostLabel.trailingAnchor.constraint(equalTo: hostBadge.trailingAnchor, constant: -6),
            hostLabel.topAnchor.constraint(equalTo: hostBadge.topAnchor, constant: 2),
            hostLabel.bottomAnchor.constraint(equalTo: hostBadge.bottomAnchor, constant: -2),
        ])

        cmdLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cmdLabel.textColor = RXNativeColor.ink
        cmdLabel.isSelectable = true
        cmdLabel.translatesAutoresizingMaskIntoConstraints = false
        cmdScroll.drawsBackground = false
        cmdScroll.borderType = .noBorder
        cmdScroll.hasVerticalScroller = false
        cmdScroll.documentView = cmdLabel
        cmdScroll.translatesAutoresizingMaskIntoConstraints = false
        cmdScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 48).isActive = true

        let row = NSStackView(views: [dotWrap, caption, hostBadge, cmdScroll, NSView()])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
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

    func configure(hosts: [String], command: String?) {
        if let host = hosts.first {
            hostBadge.isHidden = false
            hostLabel.stringValue = hosts.count > 1 ? "\(host) +\(hosts.count - 1)" : host
        } else {
            hostBadge.isHidden = true
        }
        if let command, !command.isEmpty {
            cmdScroll.isHidden = false
            cmdLabel.stringValue = "$ \(command)"
            toolTip = "$ \(command)"
        } else {
            cmdScroll.isHidden = true
            toolTip = nil
        }
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        if cmdScroll.isHidden { return 32 }
        // Measure without mutating frame or Auto Layout constraints during sizeThatFits.
        let maxTextWidth = max(120, width - 220)
        let font = cmdLabel.font ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
        let rect = (cmdLabel.stringValue as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return min(84, max(32, 14 + ceil(rect.height)))
    }
}
