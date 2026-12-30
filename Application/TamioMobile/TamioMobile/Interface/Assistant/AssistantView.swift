//
//  AssistantView.swift
//  TamioMobile
//
//  iOS & iPadOS AI Server Assistant built on `TamioAssistant` & `TamioAssistantUI`:
//  - Preserves iOS 26.1+ Liquid Glass `.assistantBottomAccessory` tab-bar morphing
//    (automatically expanding to the full composer when typing OR when a tool
//    waits for in-place approval!)
//  - Document-first `Lakr233/MarkdownView` transcript with streaming fade-in,
//    folded `ActivitySummaryRow`, live `TraceSheetView`, Rewrite presets,
//    Redo-in-Composer, and smart sticky-bottom scrolling
//  - Unified FlowDown composer with file attachments, tool group toggles,
//    floating cache hint, and in-place spring-morphed `ToolApprovalCardView`
//

import CoreTransferable
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioModule
import UIKit
import UniformTypeIdentifiers

struct AssistantView: View {
    @EnvironmentObject private var store: TamioStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var assistant = ServerAssistant.shared
    @State private var providerStore = AIProviderStore.shared
    @State private var skillStore = ServerOpsSkillStore.shared
    @State private var bridge = AssistantAgentBridge.shared
    @State private var disintegration = AssistantDisintegrationController()

    @State private var inputText = ""
    @State private var attachments: [AssistantAttachment] = []
    @State private var isComposerFocused = false
    @State private var focusRequestToken = 0

    @State private var showHistorySheet = false
    @State private var showProvidersSheet = false
    @State private var showSkillsSheet = false
    @State private var showTemplatesSheet = false
    @State private var showExportImageSheet = false
    @State private var showModelPicker = false
    @State private var modelPickerZoomSourceID: String?
    @State private var pendingOpenProvidersAfterModelPicker = false
    @State private var showScopePicker = false
    @State private var showRenameSheet = false
    @State private var toastMessage: String?
    @Namespace private var zoomNamespace

    private var appleReady: Bool { providerStore.isAppleIntelligenceReady }
    private var pccReady: Bool { providerStore.isPrivateCloudComputeReady }
    private var activeConversation: AssistantConversation { assistant.activeConversation }
    private var activeSession: ConversationSession { assistant.activeSession }

    private var usesTabBarAccessoryComposer: Bool {
        if #available(iOS 26.1, *) {
            return sizeClass == .compact
        }
        return false
    }

    private var effectiveSelection: AIActiveSelection {
        assistant.effectiveSelection(for: activeConversation.id)
    }

    private var activeIconSource: AIProviderIconSource {
        AIProviderIconSource.from(selection: effectiveSelection, store: providerStore)
    }

    private var activeCustomProvider: AIProviderConfig? {
        if case let .custom(id) = effectiveSelection {
            return assistant.resolvedProviderConfig(for: activeConversation.id, providerId: id)
        }
        return nil
    }

    private var hasContent: Bool {
        activeSession.hasVisibleMessages
            || activeSession.approvalGate.hasPendingRequest
            || activeSession.isStreaming
            || activeSession.isLoadingMessages
    }

    private var groups: [String] {
        Set(store.machineGroup.machines.map(\.group))
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        Group {
            if !assistant.isReadyToChat {
                setupRequiredView
            } else {
                chatContent
            }
        }
        .appleGroupedBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showHistorySheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "clock.arrow.circlepath")
                        if assistant.backgroundActivityCount > 0 {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 7, height: 7)
                                .offset(x: 3, y: -2)
                        }
                    }
                }
                .accessibilityLabel("Conversations")
            }

            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarLeading)
            }

            ToolbarItem(placement: .topBarLeading) {
                providerSwitcherMenu
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showSkillsSheet = true
                    } label: {
                        Label(
                            assistant.pinnedSkillIDs.isEmpty
                                ? String(localized: "Ops Skills")
                                : String(localized: "Ops Skills (\(assistant.pinnedSkillIDs.count))"),
                            systemImage: assistant.pinnedSkillIDs.isEmpty ? "wand.and.stars" : "wand.and.stars.inverse"
                        )
                    }

                    if hasContent {
                        Divider()

                        Button {
                            showRenameSheet = true
                        } label: {
                            Label("Rename…", systemImage: "pencil")
                        }

                        Button {
                            assistant.togglePin(activeConversation.id)
                        } label: {
                            Label(
                                activeConversation.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                                systemImage: activeConversation.isPinned ? "pin.slash" : "pin"
                            )
                        }

                        Button {
                            activeSession.compactContextNow()
                        } label: {
                            Label("Compact Context", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(activeSession.isStreaming || activeSession.isCompactingContext)

                        Button {
                            assistant.compressConversation(activeConversation.id)
                        } label: {
                            Label("Compress into New Chat", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        .disabled(activeSession.isStreaming)

                        Button {
                            _ = assistant.duplicateConversation(activeConversation.id)
                        } label: {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }

                        ShareLink(
                            item: ConversationMarkdownTransferable(
                                assistant: assistant,
                                conversationID: activeConversation.id,
                                title: activeConversation.title
                            ),
                            preview: SharePreview(activeConversation.title)
                        ) {
                            Label("Export Markdown", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            let targetID = activeConversation.id
                            Task { @MainActor in
                                let md = await assistant.exportMarkdownAsync(for: targetID)
                                AssistantPasteboard.copy(md)
                                flashToast(String(localized: "Copied as Markdown"))
                            }
                        } label: {
                            Label("Copy as Markdown", systemImage: "doc.on.doc")
                        }

                        Button {
                            let msgs = assistant.session(for: activeConversation.id).messages
                            let title = activeConversation.title
                            let subtitle = assistant.activeModelLabel(for: activeConversation.id)
                            let currentScheme = colorScheme
                            Task { @MainActor in
                                if let png = await AssistantConversationCapture.renderPNGDataAsync(
                                    title: title,
                                    subtitle: subtitle,
                                    messages: msgs,
                                    theme: TamioAssistantTheme.theme,
                                    colorScheme: currentScheme
                                ) {
                                    AssistantPasteboard.copyImage(png)
                                    AssistantHaptics.play(.impact, strength: assistant.hapticStrength)
                                    flashToast(String(localized: "Copied as Image"))
                                }
                            }
                        } label: {
                            Label("Copy as Image", systemImage: "photo")
                        }

                        Button {
                            showExportImageSheet = true
                        } label: {
                            Label("Export Image…", systemImage: "photo.badge.arrow.down")
                        }

                        Divider()

                        Button(role: .destructive) {
                            let targetID = activeConversation.id
                            disintegration.disintegrate(
                                id: targetID,
                                reduceMotion: reduceMotion,
                                toast: AssistantDisintegrationController.conversationDeletedToast
                            ) {
                                assistant.deleteConversation(targetID)
                            }
                        } label: {
                            Label("Delete Conversation", systemImage: "trash")
                        }
                    } else {
                        Divider()

                        Button {
                            showTemplatesSheet = true
                        } label: {
                            Label("Manage Templates…", systemImage: "slider.horizontal.3")
                        }

                        Button {
                            showProvidersSheet = true
                        } label: {
                            Label("Manage AI Providers…", systemImage: "cpu")
                        }
                    }
                } label: {
                    Label("Conversation Actions", systemImage: {
                        if #available(iOS 26.0, *) { return "ellipsis" }
                        return "ellipsis.circle"
                    }())
                }
                .accessibilityLabel("Conversation Actions")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        assistant.createNewConversation()
                    } label: {
                        Label("New Conversation", systemImage: "square.and.pencil")
                    }
                    if !assistant.templateStore.templates.isEmpty {
                        Divider()
                        Section("Templates") {
                            ForEach(assistant.templateStore.templates) { template in
                                Button {
                                    assistant.createConversation(from: template)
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
                    Label("New Conversation", systemImage: "square.and.pencil")
                } primaryAction: {
                    assistant.createNewConversation()
                }
                .accessibilityLabel("New Conversation")
            }
        }
        .onAppear {
            bridge.inlineApprovalActive = true
            inputText = assistant.draftText
            attachments = assistant.draftAttachments
            Task { await providerStore.refreshAppleIntelligenceAvailability() }
            if !assistant.mcpService.servers.isEmpty, assistant.mcpService.enabledToolCount == 0 {
                Task { await assistant.mcpService.refreshAllEnabledServers() }
            }
        }
        .assistantKeepAwake(while: !assistant.executingConversationIDs.isEmpty)
        .onDisappear {
            bridge.inlineApprovalActive = false
            assistant.draftText = inputText
            assistant.draftAttachments = attachments
            assistant.flushDraft()
            assistant.isComposerActive = false
            isComposerFocused = false
        }
        .onChange(of: assistant.isComposerActive) { _, active in
            if active {
                inputText = assistant.draftText
                attachments = assistant.draftAttachments
                if !isComposerFocused {
                    focusRequestToken &+= 1
                }
            }
        }
        .onChange(of: assistant.activeConversationID) { _, _ in
            inputText = assistant.draftText
            attachments = assistant.draftAttachments
        }
        .onChange(of: inputText) { _, next in
            if assistant.draftText != next {
                assistant.draftText = next
            }
        }
        .onChange(of: attachments) { _, next in
            if assistant.draftAttachments != next {
                assistant.draftAttachments = next
            }
        }
        .sheet(isPresented: $showHistorySheet) {
            ConversationHistoryView(assistant: assistant)
        }
        .sheet(isPresented: $showProvidersSheet) {
            NavigationStack {
                AIProviderSettingsView(store: providerStore, showsDoneButton: true)
            }
        }
        .sheet(isPresented: $showSkillsSheet) {
            NavigationStack {
                ServerOpsSkillsView(
                    store: skillStore,
                    assistant: assistant,
                    showsDoneButton: true,
                    onRunSkill: { skill in
                        if !assistant.pinnedSkillIDs.contains(skill.id) {
                            assistant.togglePinnedSkill(skill.id)
                        }
                        assistant.send(skill.effectiveRunPrompt)
                    }
                )
            }
        }
        .sheet(
            isPresented: $showModelPicker,
            onDismiss: {
                modelPickerZoomSourceID = nil
                if pendingOpenProvidersAfterModelPicker {
                    pendingOpenProvidersAfterModelPicker = false
                    showProvidersSheet = true
                }
            }
        ) {
            AssistantIOSModelPickerSheet(
                assistant: assistant,
                conversationID: activeConversation.id,
                onManageProviders: {
                    pendingOpenProvidersAfterModelPicker = true
                    showModelPicker = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .assistantZoomTransitionDestination(
                id: modelPickerZoomSourceID ?? "welcome-model-pill",
                in: modelPickerZoomSourceID != nil ? zoomNamespace : nil
            )
            .tamioAssistantTheme()
        }
        .sheet(isPresented: $showScopePicker) {
            TargetScopePickerSheet(
                machines: store.machineGroup.machines,
                groups: groups,
                scope: Binding(
                    get: { assistant.targetScope },
                    set: { assistant.targetScope = $0 }
                )
            )
        }
        .sheet(isPresented: $showRenameSheet) {
            AssistantIOSRenameSheet(assistant: assistant, conversation: activeConversation)
                .tamioAssistantTheme()
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                _ = assistant.createConversation(from: template)
            }
            .tamioAssistantTheme()
        }
        .sheet(isPresented: $showExportImageSheet) {
            AssistantConversationExportSheet(
                title: activeConversation.title,
                subtitle: assistant.activeModelLabel(for: activeConversation.id),
                messages: assistant.session(for: activeConversation.id).messages
            )
            .tamioAssistantTheme()
        }
        .tamioAssistantTheme()
    }

    // MARK: - Provider Switcher Menu

    private var providerSwitcherMenu: some View {
        let title = assistant.activeProviderLabel

        return Menu {
            if let active = activeCustomProvider {
                Section(active.name) {
                    Button {
                        modelPickerZoomSourceID = nil
                        showModelPicker = true
                    } label: {
                        Label("Switch Model (\(active.model))…", systemImage: "cpu")
                    }
                }
            } else if !providerStore.enabledProviders.isEmpty {
                Button {
                    modelPickerZoomSourceID = nil
                    showModelPicker = true
                } label: {
                    Label("Switch Model", systemImage: "cpu")
                }
            }

            if appleReady {
                Button {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    assistant.setActiveConversationProvider(.appleIntelligence)
                } label: {
                    Label(
                        "Apple Intelligence (On-Device)",
                        systemImage: effectiveSelection == .appleIntelligence ? "checkmark" : "sparkles"
                    )
                }
            }

            if pccReady {
                Button {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    assistant.setActiveConversationProvider(.applePrivateCloudCompute)
                } label: {
                    Label(
                        "Apple Intelligence (PCC)",
                        systemImage: effectiveSelection == .applePrivateCloudCompute ? "checkmark" : "cloud"
                    )
                }
            }

            if !providerStore.enabledProviders.isEmpty {
                Section("AI Providers") {
                    ForEach(providerStore.enabledProviders) { provider in
                        Button {
                            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                            assistant.setActiveConversationProvider(.custom(providerId: provider.id), modelOverride: provider.model)
                        } label: {
                            AIProviderMenuLabel(
                                title: "\(provider.name) (\(provider.model))",
                                provider: provider,
                                isSelected: effectiveSelection == .custom(providerId: provider.id)
                            )
                        }
                    }
                }
            }

            Divider()

            Button {
                showProvidersSheet = true
            } label: {
                Label("Manage AI Providers…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 5) {
                AIProviderInlineIcon(source: activeIconSource, length: 15)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: sizeClass == .compact ? 128 : 220, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - First-Run Setup View

    private var setupRequiredView: some View {
        VStack(spacing: 24) {
            Spacer()

            HStack(spacing: 10) {
                AIProviderBadgeView(kind: .openAI, size: .regular)
                AIProviderBadgeView(kind: .anthropic, size: .regular)
                AIProviderBadgeView(kind: .gemini, size: .regular)
                AIProviderBadgeView(kind: .deepSeek, size: .regular)
                AIProviderBadgeView(kind: .ollama, size: .regular)
            }

            VStack(spacing: 8) {
                Text("Configure an AI Provider")
                    .font(.title3.bold())
                    .foregroundStyle(.primary)

                Text("Connect OpenAI, Anthropic Claude, Gemini, DeepSeek, Ollama, or enable Apple Intelligence to batch-manage your SSH servers with live metrics and approval-gated commands.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                showProvidersSheet = true
            } label: {
                Label("Manage AI Providers", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .appleProminentButton()

            Label("Passwords and SSH private keys are never sent to AI.", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Chat Content

    private var chatContent: some View {
        let session = activeSession
        let scopedCount = assistant.resolvedScopedMachines(for: activeConversation.id).count
        let showExpandedComposer = !usesTabBarAccessoryComposer
            || assistant.isComposerActive
            || !attachments.isEmpty
            || session.approvalGate.hasPendingRequest

        return VStack(spacing: 0) {
            if !store.machineGroup.machines.isEmpty {
                targetScopeBar
            }

            if usesTabBarAccessoryComposer, !skillStore.enabledSkills.isEmpty {
                pinnedSkillsStrip
                    .padding(.bottom, 6)
            }

            if !hasContent {
                emptyChatState
            } else {
                AssistantTranscriptView(
                    assistant: assistant,
                    session: session,
                    compact: false,
                    zoomNamespace: zoomNamespace,
                    maxReadingWidth: sizeClass == .regular ? 780 : nil,
                    horizontalPadding: 16,
                    bottomPadding: 28,
                    defaultExpandSSHOperations: assistant.inlineActivityStepsEnabled,
                    codeActions: AssistantMarkdownCodeActions(
                        onSaveSnippet: { code, language in
                            saveSnippet(code: code, language: language)
                        }
                    ),
                    onRefillComposer: { text, restored in
                        inputText = text
                        assistant.draftText = text
                        attachments = restored
                        assistant.isComposerActive = true
                        focusRequestToken &+= 1
                    }
                )
                .assistantDisintegrationTarget(id: activeConversation.id, controller: disintegration)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .assistantDisintegrationHost(
            disintegration,
            toastAlignment: .bottom,
            toastBottomPadding: 20
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showExpandedComposer {
                VStack(spacing: 6) {
                    if !assistant.inlineActivityStepsEnabled {
                        AssistantIOSLiveOperationStrip(session: session)
                    }

                    if !usesTabBarAccessoryComposer,
                       !skillStore.enabledSkills.isEmpty,
                       !isComposerFocused,
                       !session.approvalGate.hasPendingRequest
                    {
                        pinnedSkillsStrip
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    UnifiedComposerView(
                        assistant: assistant,
                        session: session,
                        text: $inputText,
                        attachments: $attachments,
                        compact: false,
                        scopeLabel: store.machineGroup.machines.isEmpty ? nil : "\(scopedCount)",
                        isScopeFiltered: assistant.targetScope.isFiltered,
                        onTapScope: store.machineGroup.machines.isEmpty ? nil : { showScopePicker = true },
                        onTapSkills: { showSkillsSheet = true },
                        autoFocusOnAppear: usesTabBarAccessoryComposer && assistant.isComposerActive,
                        focusRequestToken: focusRequestToken,
                        zoomNamespace: zoomNamespace,
                        onDismissKeyboard: {
                            isComposerFocused = false
                            if attachments.isEmpty {
                                assistant.isComposerActive = false
                            }
                        },
                        onFocusChanged: { focused in
                            isComposerFocused = focused
                            let hasModalSheet = showHistorySheet
                                || showModelPicker
                                || showProvidersSheet
                                || showSkillsSheet
                                || showTemplatesSheet
                                || showExportImageSheet
                                || showScopePicker
                                || showRenameSheet
                            if !focused, assistant.isComposerActive, attachments.isEmpty, !hasModalSheet {
                                assistant.isComposerActive = false
                            }
                        },
                        onSend: { text, attached in
                            assistant.draftText = ""
                            assistant.draftAttachments = []
                            assistant.flushDraft()
                            isComposerFocused = false
                            assistant.isComposerActive = false
                            session.send(text, attachments: attached)
                        }
                    )
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                }
                .animation(.snappy(duration: 0.2), value: isComposerFocused)
                .frame(maxWidth: sizeClass == .regular ? 780 : .infinity)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Batch Target Scope Strip

    private var targetScopeBar: some View {
        let scopedCount = assistant.resolvedScopedMachines(for: activeConversation.id).count
        let totalCount = store.machineGroup.machines.count

        return ScrollView(.horizontal, showsIndicators: false) {
            targetScopePillsRow(scopedCount: scopedCount, totalCount: totalCount)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func targetScopePillsRow(scopedCount: Int, totalCount: Int) -> some View {
        let pills = HStack(spacing: 7) {
            Button {
                showScopePicker = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "server.rack")
                        .font(.caption2.weight(.semibold))
                    Text(scopeLabel(scopedCount: scopedCount, totalCount: totalCount))
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(assistant.targetScope.isFiltered ? Color.accentColor : .primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .appleGlassCapsule(
                    tint: assistant.targetScope.isFiltered
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16)
                        : nil
                )
            }
            .buttonStyle(.plain)

            if assistant.targetScope.isFiltered {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { assistant.targetScope = .all }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset Target Scope")
            }

            ForEach(groups, id: \.self) { group in
                let isSelected = assistant.targetScope == .group(group)
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        assistant.targetScope = isSelected ? .all : .group(group)
                    }
                } label: {
                    Text(group)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .appleGlassCapsule(
                            tint: isSelected
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16)
                                : nil
                        )
                }
                .buttonStyle(.plain)
            }
        }
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 7) { pills }
        } else {
            pills
        }
    }

    private func scopeLabel(scopedCount: Int, totalCount: Int) -> String {
        switch assistant.targetScope {
        case .all:
            String(localized: "All Servers (\(totalCount))")
        case let .group(group):
            "\(group) (\(scopedCount))"
        case .hosts:
            String(localized: "\(scopedCount) Selected")
        }
    }

    // MARK: - Empty Chat State

    private struct QuickPrompt: Identifiable {
        var id: String { title }
        let title: String
        let subtitle: String
        let systemImage: String
        let tint: Color
        let prompt: String
    }

    private var quickPrompts: [QuickPrompt] {
        [
            QuickPrompt(
                title: String(localized: "Fleet Health Check"),
                subtitle: String(localized: "CPU, memory, disk & load across servers"),
                systemImage: "heart.text.square",
                tint: .green,
                prompt: String(localized: "Run a fleet health check across my servers: summarize CPU, memory, disk usage, load average, and flag any anomalies.")
            ),
            QuickPrompt(
                title: String(localized: "Batch Disk & Log Audit"),
                subtitle: String(localized: "Large dirs, journalctl & Docker space"),
                systemImage: "internaldrive",
                tint: .orange,
                prompt: String(localized: "Check disk usage across my servers and find the largest directories, systemd journal size, and reclaimable Docker space.")
            ),
            QuickPrompt(
                title: String(localized: "Docker Fleet Audit"),
                subtitle: String(localized: "Exited, restarting & unhealthy containers"),
                systemImage: "shippingbox",
                tint: .blue,
                prompt: String(localized: "Check Docker containers across my servers and highlight any exited, restarting, or unhealthy containers.")
            ),
            QuickPrompt(
                title: String(localized: "Security & SSH Baseline"),
                subtitle: String(localized: "Open ports, SSH policy & failed logins"),
                systemImage: "lock.shield",
                tint: .purple,
                prompt: String(localized: "Audit open listening ports, SSH authentication policy, and recent failed login attempts across my servers.")
            ),
        ]
    }

    private var emptyChatState: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    AIProviderBadgeView(source: activeIconSource, size: .large)

                    Text("Tamio AI Assistant")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    if let active = activeCustomProvider {
                        Button {
                            modelPickerZoomSourceID = "welcome-model-pill"
                            showModelPicker = true
                        } label: {
                            HStack(spacing: 5) {
                                if let kind = AIModelVendor.detect(for: active.model).brandKind {
                                    AIProviderInlineIcon(kind: kind, size: 13)
                                }
                                Text(active.model)
                                    .font(.caption.monospaced().weight(.medium))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .appleGlassCapsule(tint: Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14))
                        }
                        .buttonStyle(.plain)
                        .assistantZoomTransitionSource(id: "welcome-model-pill", in: zoomNamespace)
                    } else if !providerStore.enabledProviders.isEmpty {
                        Button {
                            modelPickerZoomSourceID = "welcome-model-pill"
                            showModelPicker = true
                        } label: {
                            HStack(spacing: 5) {
                                Text(
                                    effectiveSelection == .applePrivateCloudCompute
                                        ? String(localized: "Apple Intelligence · PCC")
                                        : String(localized: "Apple Intelligence · On-Device")
                                )
                                .font(.caption.weight(.medium))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .appleGlassCapsule()
                        }
                        .buttonStyle(.plain)
                        .assistantZoomTransitionSource(id: "welcome-model-pill", in: zoomNamespace)
                    } else {
                        Text(
                            effectiveSelection == .applePrivateCloudCompute
                                ? String(localized: "Apple Intelligence · PCC")
                                : String(localized: "Apple Intelligence · On-Device")
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
                .padding(.top, 18)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 11),
                        GridItem(.flexible(), spacing: 11),
                    ],
                    spacing: 11
                ) {
                    ForEach(quickPrompts) { sample in
                        Button {
                            assistant.send(sample.prompt)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: sample.systemImage)
                                        .font(.system(size: 16, weight: .semibold))
                                        .symbolRenderingMode(.hierarchical)
                                        .foregroundStyle(sample.tint)
                                        .frame(width: 32, height: 32)
                                        .background(sample.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.tertiary)
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sample.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(sample.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(
                                Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                browseAndHistoryRow

                Label(
                    "Passwords and SSH private keys are never sent to AI.",
                    systemImage: "lock.shield"
                )
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: sizeClass == .regular ? 720 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .appleSoftTopEdgeEffect()
    }

    // MARK: - Browse & History Pills

    @ViewBuilder
    private var browseAndHistoryRow: some View {
        let row = HStack(spacing: 10) {
            Button {
                showSkillsSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.caption.weight(.semibold))
                    Text("Browse \(skillStore.enabledSkills.count) Ops Skills")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .appleGlassCapsule()
            }
            .buttonStyle(.plain)

            if assistant.conversations.count > 1 {
                Button {
                    showHistorySheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                        Text("History (\(assistant.conversations.count))")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .appleGlassCapsule()
                }
                .buttonStyle(.plain)
            }
        }
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 10) { row }
        } else {
            row
        }
    }

    // MARK: - Pinned Skills Strip

    private var pinnedSkillsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            pinnedSkillsPillsRow
                .padding(.horizontal, 16)
                .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var pinnedSkillsPillsRow: some View {
        let row = HStack(spacing: 7) {
            ForEach(skillStore.enabledSkills) { skill in
                let pinned = assistant.pinnedSkillIDs.contains(skill.id)
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        assistant.togglePinnedSkill(skill.id)
                    }
                } label: {
                    Label(skill.name, systemImage: pinned ? "checkmark.circle.fill" : skill.opsCategory.systemImage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pinned ? Color.accentColor : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .appleGlassCapsule(
                            tint: pinned
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16)
                                : nil
                        )
                }
                .buttonStyle(.plain)
            }
        }
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 7) { row }
        } else {
            row
        }
    }

    // MARK: - Helpers

    private func saveSnippet(code: String, language: String?) {
        let firstLine = code.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "AI Snippet"
        var snippet = RDSnippet()
        snippet.name = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(48))
        snippet.group = "AI Assistant"
        snippet.code = code
        if let language, !language.isEmpty {
            snippet.comment = "Saved from Tamio AI (\(language))"
        }
        store.snippetGroup.insert(snippet)
        HapticsPreference.impact()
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

// MARK: - iOS 26.1+ TabView Bottom Accessory Composer

extension View {
    @ViewBuilder
    func assistantBottomAccessory(isEnabled: Bool) -> some View {
        if #available(iOS 26.1, *) {
            modifier(AssistantTabBarAccessoryModifier(isEnabled: isEnabled))
        } else {
            self
        }
    }
}

@available(iOS 26.1, *)
private struct AssistantTabBarAccessoryModifier: ViewModifier {
    let isEnabled: Bool
    @State private var assistant = ServerAssistant.shared

    func body(content: Content) -> some View {
        content
            .tabViewBottomAccessory(
                isEnabled: isEnabled
                    && assistant.isReadyToChat
                    && !assistant.isComposerActive
                    && assistant.draftAttachments.isEmpty
                    && !assistant.activeSession.approvalGate.hasPendingRequest
            ) {
                AssistantTabBarAccessoryComposer()
            }
    }
}

@available(iOS 26.1, *)
private struct AssistantTabBarAccessoryComposer: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var assistant = ServerAssistant.shared

    private var session: ConversationSession { assistant.activeSession }
    private var isInline: Bool { placement == .inline }
    private var trimmedDraft: String { assistant.draftText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !session.isStreaming && !trimmedDraft.isEmpty }

    private var displayPromptText: String {
        if !trimmedDraft.isEmpty {
            return trimmedDraft
        }
        if session.isStreaming {
            return session.activeToolStatus ?? String(localized: "Thinking…")
        }
        return isInline
            ? String(localized: "Ask Tamio AI…")
            : String(localized: "Ask to check metrics, run commands, or manage servers…")
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                assistant.isComposerActive = true
            } label: {
                HStack(spacing: 6) {
                    if session.isStreaming {
                        ProgressView().controlSize(.mini)
                    }
                    Text(displayPromptText)
                        .font(.subheadline)
                        .foregroundStyle(trimmedDraft.isEmpty && !session.isStreaming ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if session.isStreaming {
                Button {
                    session.stopGenerating()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .glassEffect(.regular.tint(.red).interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop Generating")
            } else {
                Button {
                    if canSend {
                        let text = trimmedDraft
                        assistant.draftText = ""
                        assistant.flushDraft()
                        session.send(text)
                    } else {
                        assistant.isComposerActive = true
                    }
                } label: {
                    Image(systemName: canSend ? "arrow.up" : "keyboard")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 28, height: 28)
                        .glassEffect(
                            canSend ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                            in: .circle
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(canSend ? String(localized: "Send") : String(localized: "Type a message"))
            }
        }
        .padding(.horizontal, isInline ? 12 : 14)
        .padding(.vertical, isInline ? 6 : 8)
    }
}

// MARK: - Target Scope Picker Sheet (Pure UIKit)

private struct TargetScopePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let machines: [RDMachine]
    let groups: [String]
    @Binding var scope: AssistantTargetScope

    var body: some View {
        TargetScopePickerBridge(
            machines: machines,
            groups: groups,
            initialScope: scope,
            onApply: { next in
                scope = next
                dismiss()
            },
            onCancel: { dismiss() }
        )
        .ignoresSafeArea()
    }
}

private struct TargetScopePickerBridge: UIViewControllerRepresentable {
    let machines: [RDMachine]
    let groups: [String]
    let initialScope: AssistantTargetScope
    let onApply: (AssistantTargetScope) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context _: Context) -> UINavigationController {
        UINavigationController(rootViewController: TargetScopePickerViewController(
            machines: machines,
            groups: groups,
            initialScope: initialScope,
            onApply: onApply,
            onCancel: onCancel
        ))
    }

    func updateUIViewController(_: UINavigationController, context _: Context) {}
}

@MainActor
private final class TargetScopePickerViewController: UITableViewController {
    private let sortedMachines: [RDMachine]
    private let groups: [String]
    private let currentScope: AssistantTargetScope
    private var selectedIDs: Set<RDMachine.ID>
    private let onApply: (AssistantTargetScope) -> Void
    private let onCancel: () -> Void
    private weak var applyItem: UIBarButtonItem?

    init(
        machines: [RDMachine],
        groups: [String],
        initialScope: AssistantTargetScope,
        onApply: @escaping (AssistantTargetScope) -> Void,
        onCancel: @escaping () -> Void
    ) {
        sortedMachines = machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.groups = groups
        currentScope = initialScope
        if case let .hosts(ids) = initialScope {
            selectedIDs = ids
        } else {
            selectedIDs = []
        }
        self.onApply = onApply
        self.onCancel = onCancel
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Target Servers")
        tableView.applySoftTopEdgeEffect()
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: String(localized: "Cancel"), style: .plain, target: self, action: #selector(handleCancel))
        let apply = UIBarButtonItem(title: String(localized: "Apply"), style: .done, target: self, action: #selector(handleApply))
        apply.isEnabled = !selectedIDs.isEmpty
        applyItem = apply
        navigationItem.rightBarButtonItem = apply
    }

    override func numberOfSections(in _: UITableView) -> Int { 2 }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? String(localized: "Quick Scope") : String(localized: "Select Specific Servers")
    }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? (1 + groups.count) : sortedMachines.count
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        var cfg = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            if indexPath.row == 0 {
                cfg.text = String(localized: "All Servers (\(sortedMachines.count))")
                cfg.image = UIImage(systemName: "server.rack")
                cell.accessoryType = (currentScope == .all) ? .checkmark : .none
            } else {
                let g = groups[indexPath.row - 1]
                let count = sortedMachines.filter { $0.group == g }.count
                cfg.text = "\(g) (\(count))"
                cfg.image = UIImage(systemName: "folder")
                cell.accessoryType = (currentScope == .group(g)) ? .checkmark : .none
            }
        } else {
            let m = sortedMachines[indexPath.row]
            let picked = selectedIDs.contains(m.id)
            cfg.text = m.name
            cfg.secondaryText = m.remoteAddress
            cfg.secondaryTextProperties.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            cfg.secondaryTextProperties.color = .secondaryLabel
            cfg.image = UIImage(systemName: picked ? "checkmark.circle.fill" : "circle")
            cfg.imageProperties.tintColor = picked ? .tintColor : .secondaryLabel
        }
        cell.contentConfiguration = cfg
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            onApply(indexPath.row == 0 ? .all : .group(groups[indexPath.row - 1]))
        } else {
            let id = sortedMachines[indexPath.row].id
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
            applyItem?.isEnabled = !selectedIDs.isEmpty
            tableView.reloadRows(at: [indexPath], with: .none)
        }
    }

    @objc private func handleCancel() { onCancel() }
    @objc private func handleApply() { onApply(selectedIDs.isEmpty ? .all : .hosts(selectedIDs)) }
}

private struct ConversationMarkdownTransferable: Transferable, Sendable {
    let conversationID: UUID
    let suggestedFilename: String
    private let exportHandler: @Sendable () async -> String

    @MainActor
    init(assistant: ServerAssistant, conversationID: UUID, title: String) {
        self.conversationID = conversationID
        let sanitized = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        suggestedFilename = (sanitized.isEmpty ? "Conversation" : sanitized) + ".md"
        exportHandler = { [weak assistant] in
            guard let assistant else { return "" }
            return await assistant.exportMarkdownAsync(for: conversationID)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .utf8PlainText) { item in
            let markdown = await item.exportHandler()
            return Data(markdown.utf8)
        }
        .suggestedFileName { $0.suggestedFilename }
    }
}
