//
//  AssistantIOSView.swift
//  AssistantUI
//
//  Drop-in iOS / iPadOS Assistant view, iOS 26.1+ Liquid Glass floating
//  `.assistantBottomAccessory(...)` tab-bar composer, and half-sheet
//  `AssistantIOSCopilotSheet`:
//  - Navigation toolbar with background activity badge, brand-rich Provider
//    Switcher menu, pinned Skills indicator, Conversation Actions menu
//    (Rename, Pin, Compact, Compress, Duplicate, ShareLink Markdown, Metal
//    disintegration Delete), and New Conversation button
//  - Onboarding setup view with featured 5-brand icon strip
//  - Rich welcome screen with model picker pill, 2×2 tinted prompt cards,
//    Skills & History pills, and privacy footnote
//  - Horizontal pinned skills strip, live pulsing operation banner, and
//    seamless Liquid Glass tab-bar accessory morphing
//

import AssistantKit
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import UIKit

// MARK: - Bottom Accessory Environment Propagation

private struct AssistantBottomAccessoryActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var assistantBottomAccessoryActive: Bool {
        get { self[AssistantBottomAccessoryActiveKey.self] }
        set { self[AssistantBottomAccessoryActiveKey.self] = newValue }
    }
}

// MARK: - iOS Onboarding Setup View

public struct AssistantIOSSetupView: View {
    @Bindable var assistant: AssistantManager
    let onConfigure: () -> Void

    public init(assistant: AssistantManager, onConfigure: @escaping () -> Void) {
        self.assistant = assistant
        self.onConfigure = onConfigure
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer()

            HStack(spacing: 10) {
                AIProviderBadgeView(kind: .openAI, badgeSize: .regular)
                AIProviderBadgeView(kind: .anthropic, badgeSize: .regular)
                AIProviderBadgeView(kind: .gemini, badgeSize: .regular)
                AIProviderBadgeView(kind: .deepSeek, badgeSize: .regular)
                AIProviderBadgeView(kind: .ollama, badgeSize: .regular)
            }
            .assistantPop()

            VStack(spacing: 8) {
                Text(String(localized: "Configure an AI Provider", bundle: .module))
                    .font(.title3.bold())
                    .foregroundStyle(.primary)

                Text(String(localized: "Configure Apple Intelligence or add a remote AI provider to start chatting.", bundle: .module))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button(action: onConfigure) {
                Label(String(localized: "Configure AI Providers…", bundle: .module), systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)

            if !assistant.configuration.privacyFootnote.isEmpty {
                Label(assistant.configuration.privacyFootnote, systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Complete Drop-In iOS / iPadOS View

public struct AssistantIOSView<
    ScopeLeadingSettings: View,
    ExtraAttachActions: View,
    WelcomeSubtitle: View
>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantBottomAccessoryActive) private var hasBottomAccessory

    @Bindable var assistant: AssistantManager
    var codeActions: AssistantMarkdownCodeActions
    let leadingComposerSettings: () -> ScopeLeadingSettings
    let extraAttachActions: () -> ExtraAttachActions
    let welcomeSubtitle: () -> WelcomeSubtitle

    @State private var inputText = ""
    @State private var attachments: [AssistantAttachment] = []
    @State private var disintegration = AssistantDisintegrationController()
    @State private var showHistorySheet = false
    @State private var showModelPicker = false
    @State private var modelPickerZoomSourceID: String?
    @State private var pendingOpenProvidersAfterModelPicker = false
    @State private var showProvidersSheet = false
    @State private var showSkillsSheet = false
    @State private var showTemplatesSheet = false
    @State private var showExportImageSheet = false
    @State private var showRenameSheet = false
    @State private var toastMessage: String?
    @State private var isComposerFocused = false
    @State private var focusRequestToken = 0
    @Namespace private var zoomNamespace

    public init(
        assistant: AssistantManager,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions(),
        @ViewBuilder leadingComposerSettings: @escaping () -> ScopeLeadingSettings,
        @ViewBuilder extraAttachActions: @escaping () -> ExtraAttachActions,
        @ViewBuilder welcomeSubtitle: @escaping () -> WelcomeSubtitle
    ) {
        self.assistant = assistant
        self.codeActions = codeActions
        self.leadingComposerSettings = leadingComposerSettings
        self.extraAttachActions = extraAttachActions
        self.welcomeSubtitle = welcomeSubtitle
    }

    private var activeConversation: AssistantConversation { assistant.activeConversation }
    private var activeSession: AssistantSession { assistant.activeSession }
    private var providerStore: AIProviderStore { assistant.providerStore }
    private var skillStore: AssistantSkillStore { assistant.skillStore }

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

    private var usesTabBarAccessoryComposer: Bool {
        if #available(iOS 26.1, *) {
            return hasBottomAccessory && sizeClass == .compact
        }
        return false
    }

    private static var cardTints: [Color] { [.green, .orange, .blue, .purple] }

    public var body: some View {
        NavigationStack {
            Group {
                if !assistant.isReadyToChat {
                    AssistantIOSSetupView(assistant: assistant) {
                        showProvidersSheet = true
                    }
                } else {
                    chatContent
                }
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(theme.accentSolid, in: Capsule())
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
                    .accessibilityLabel(String(localized: "Conversations", bundle: .module))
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
                                    ? String(localized: "Skills", bundle: .module)
                                    : String(localized: "Skills (\(assistant.pinnedSkillIDs.count))", bundle: .module),
                                systemImage: assistant.pinnedSkillIDs.isEmpty ? "wand.and.stars" : "wand.and.stars.inverse"
                            )
                        }

                        if hasContent {
                            Divider()

                            Button {
                                showRenameSheet = true
                            } label: {
                                Label(String(localized: "Rename…", bundle: .module), systemImage: "pencil")
                            }

                            Button {
                                assistant.togglePin(activeConversation.id)
                            } label: {
                                Label(
                                    activeConversation.isPinned
                                        ? String(localized: "Unpin", bundle: .module)
                                        : String(localized: "Pin", bundle: .module),
                                    systemImage: activeConversation.isPinned ? "pin.slash" : "pin"
                                )
                            }

                            Button {
                                activeSession.compactContextNow()
                            } label: {
                                Label(String(localized: "Compact Context", bundle: .module), systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(activeSession.isStreaming || activeSession.isCompactingContext)

                            Button {
                                assistant.compressConversation(activeConversation.id)
                            } label: {
                                Label(String(localized: "Compress into New Chat", bundle: .module), systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                            .disabled(activeSession.isStreaming)

                            Button {
                                _ = assistant.duplicateConversation(activeConversation.id)
                            } label: {
                                Label(String(localized: "Duplicate", bundle: .module), systemImage: "plus.square.on.square")
                            }

                            ShareLink(item: assistant.exportMarkdown(for: activeConversation.id)) {
                                Label(String(localized: "Export Markdown", bundle: .module), systemImage: "square.and.arrow.up")
                            }

                            Button {
                                AssistantPasteboard.copy(assistant.exportMarkdown(for: activeConversation.id))
                                flashToast(String(localized: "Copied as Markdown", bundle: .module))
                            } label: {
                                Label(String(localized: "Copy as Markdown", bundle: .module), systemImage: "doc.on.doc")
                            }

                            Button {
                                let msgs = assistant.session(for: activeConversation.id).messages
                                if let png = AssistantConversationCapture.renderPNGData(
                                    title: activeConversation.title,
                                    subtitle: assistant.activeModelLabel(for: activeConversation.id),
                                    messages: msgs,
                                    theme: theme,
                                    colorScheme: colorScheme
                                ) {
                                    AssistantPasteboard.copyImage(png)
                                    flashToast(String(localized: "Copied as Image", bundle: .module))
                                }
                            } label: {
                                Label(String(localized: "Copy as Image", bundle: .module), systemImage: "photo")
                            }

                            Button {
                                showExportImageSheet = true
                            } label: {
                                Label(String(localized: "Export Image…", bundle: .module), systemImage: "photo.badge.arrow.down")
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
                                Label(String(localized: "Delete Conversation", bundle: .module), systemImage: "trash")
                            }
                        } else {
                            Divider()

                            Button {
                                showTemplatesSheet = true
                            } label: {
                                Label(String(localized: "Manage Templates…", bundle: .module), systemImage: "slider.horizontal.3")
                            }

                            Button {
                                showProvidersSheet = true
                            } label: {
                                Label(String(localized: "Manage AI Providers…", bundle: .module), systemImage: "cpu")
                            }
                        }
                    } label: {
                        Label(
                            String(localized: "Conversation Actions", bundle: .module),
                            systemImage: "ellipsis.circle"
                        )
                    }
                    .accessibilityLabel(String(localized: "Conversation Actions", bundle: .module))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            assistant.createNewConversation()
                        } label: {
                            Label(String(localized: "New Conversation", bundle: .module), systemImage: "square.and.pencil")
                        }
                        if !assistant.templateStore.templates.isEmpty {
                            Divider()
                            Section(String(localized: "Templates", bundle: .module)) {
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
                            Label(String(localized: "Manage Templates…", bundle: .module), systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Label(
                            String(localized: "New Conversation", bundle: .module),
                            systemImage: "square.and.pencil"
                        )
                    } primaryAction: {
                        assistant.createNewConversation()
                    }
                    .accessibilityLabel(String(localized: "New Conversation", bundle: .module))
                }
            }
            .onAppear {
                inputText = assistant.draftText
                attachments = assistant.draftAttachments
                Task { await providerStore.refreshAppleIntelligenceAvailability() }
            }
            .onDisappear {
                assistant.draftText = inputText
                assistant.draftAttachments = attachments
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
                AssistantIOSHistoryView(assistant: assistant)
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
            }
            .sheet(isPresented: $showProvidersSheet) {
                NavigationStack {
                    AssistantIOSProvidersView(assistant: assistant, showsDoneButton: true)
                }
            }
            .sheet(isPresented: $showSkillsSheet) {
                NavigationStack {
                    AssistantIOSSkillsView(assistant: assistant, showsDoneButton: true)
                }
            }
            .sheet(isPresented: $showRenameSheet) {
                AssistantIOSRenameSheet(assistant: assistant, conversation: activeConversation)
            }
            .sheet(isPresented: $showTemplatesSheet) {
                AssistantChatTemplatesSheet(assistant: assistant) { template in
                    _ = assistant.createConversation(from: template)
                }
            }
            .sheet(isPresented: $showExportImageSheet) {
                AssistantConversationExportSheet(
                    title: activeConversation.title,
                    subtitle: assistant.activeModelLabel(for: activeConversation.id),
                    messages: assistant.session(for: activeConversation.id).messages
                )
            }
        }
        .assistantHapticStrength(assistant.hapticStrength)
    }

    // MARK: - Provider Switcher Menu

    private var providerSwitcherMenu: some View {
        Menu {
            if let active = activeCustomProvider {
                Section(active.name) {
                    Button {
                        modelPickerZoomSourceID = nil
                        showModelPicker = true
                    } label: {
                        Label(
                            String(localized: "Switch Model (\(active.model))…", bundle: .module),
                            systemImage: "cpu"
                        )
                    }
                }
            } else if !providerStore.enabledProviders.isEmpty {
                Button {
                    modelPickerZoomSourceID = nil
                    showModelPicker = true
                } label: {
                    Label(
                        String(localized: "Switch Model", bundle: .module),
                        systemImage: "cpu"
                    )
                }
            }

            if providerStore.isAppleIntelligenceReady {
                Button {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    assistant.setActiveConversationProvider(.appleIntelligence)
                } label: {
                    Label(
                        String(localized: "Apple Intelligence (On-Device)", bundle: .module),
                        systemImage: effectiveSelection == .appleIntelligence ? "checkmark" : "sparkles"
                    )
                }
            }

            if providerStore.isPrivateCloudComputeReady {
                Button {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    assistant.setActiveConversationProvider(.applePrivateCloudCompute)
                } label: {
                    Label(
                        String(localized: "Apple Intelligence (PCC)", bundle: .module),
                        systemImage: effectiveSelection == .applePrivateCloudCompute ? "checkmark" : "cloud"
                    )
                }
            }

            if !providerStore.enabledProviders.isEmpty {
                Section(String(localized: "AI Providers", bundle: .module)) {
                    ForEach(providerStore.enabledProviders) { provider in
                        let selected = effectiveSelection == .custom(providerId: provider.id)
                        Button {
                            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                            assistant.setActiveConversationProvider(
                                .custom(providerId: provider.id),
                                modelOverride: provider.model
                            )
                        } label: {
                            AIProviderMenuLabel(
                                title: selected ? "✓ \(provider.name) (\(provider.model))" : "\(provider.name) (\(provider.model))",
                                selection: .custom(providerId: provider.id),
                                providerStore: providerStore
                            )
                        }
                    }
                }
            }

            Divider()

            Button {
                showProvidersSheet = true
            } label: {
                Label(String(localized: "Manage AI Providers…", bundle: .module), systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 5) {
                AIProviderInlineIcon(source: activeIconSource, size: 15)
                Text(assistant.activeProviderLabel)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: sizeClass == .compact ? 128 : 220, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Chat Content

    private var chatContent: some View {
        let session = activeSession
        let showExpandedComposer = !usesTabBarAccessoryComposer
            || assistant.isComposerActive
            || !attachments.isEmpty
            || session.approvalGate.hasPendingRequest

        return VStack(spacing: 0) {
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
                    codeActions: codeActions,
                    zoomNamespace: zoomNamespace,
                    maxReadingWidth: sizeClass == .regular ? 780 : nil,
                    horizontalPadding: 16,
                    bottomInset: 28,
                    compact: false,
                    defaultExpandOperations: assistant.inlineActivityStepsEnabled,
                    onEditToComposer: { text, restored in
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
                        autoFocusOnAppear: usesTabBarAccessoryComposer && assistant.isComposerActive,
                        focusRequestToken: focusRequestToken,
                        zoomNamespace: zoomNamespace,
                        onOpenSkills: { showSkillsSheet = true },
                        onTapContext: nil,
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
                        },
                        leadingSettings: leadingComposerSettings,
                        extraAttachActions: extraAttachActions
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

    // MARK: - Empty Chat State

    private var emptyChatState: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 7) {
                    AIProviderBadgeView(source: activeIconSource, badgeSize: .large)
                        .assistantPop()

                    Text(assistant.configuration.assistantName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    welcomeSubtitle()

                    if let active = activeCustomProvider {
                        Button {
                            modelPickerZoomSourceID = "welcome-model-pill"
                            showModelPicker = true
                        } label: {
                            HStack(spacing: 5) {
                                Text(active.model)
                                    .font(.caption.monospaced().weight(.medium))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.accentFill, in: Capsule())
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
                                        ? String(localized: "Apple Intelligence · PCC", bundle: .module)
                                        : String(localized: "Apple Intelligence · On-Device", bundle: .module)
                                )
                                .font(.caption.weight(.medium))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .assistantZoomTransitionSource(id: "welcome-model-pill", in: zoomNamespace)
                    } else {
                        Text(
                            effectiveSelection == .applePrivateCloudCompute
                                ? String(localized: "Apple Intelligence · PCC", bundle: .module)
                                : String(localized: "Apple Intelligence · On-Device", bundle: .module)
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
                .padding(.top, 6)

                let prompts = assistant.configuration.defaultWelcomePrompts
                if !prompts.isEmpty {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 11),
                            GridItem(.flexible(), spacing: 11),
                        ],
                        spacing: 11
                    ) {
                        ForEach(Array(prompts.enumerated()), id: \.element.id) { index, sample in
                            let tint = Self.cardTints[index % Self.cardTints.count]
                            Button {
                                AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                                activeSession.send(sample.prompt)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Image(systemName: sample.systemImage)
                                            .font(.system(size: 16, weight: .semibold))
                                            .symbolRenderingMode(.hierarchical)
                                            .foregroundStyle(tint)
                                            .frame(width: 30, height: 30)
                                            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                                .padding(12)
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
                }

                HStack(spacing: 10) {
                    if !skillStore.enabledSkills.isEmpty {
                        Button {
                            showSkillsSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "wand.and.stars")
                                    .font(.caption.weight(.semibold))
                                Text(String(localized: "Browse \(skillStore.enabledSkills.count) Skills", bundle: .module))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if assistant.conversations.count > 1 {
                        Button {
                            showHistorySheet = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.caption.weight(.semibold))
                                Text(String(localized: "History (\(assistant.conversations.count))", bundle: .module))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !assistant.configuration.privacyFootnote.isEmpty {
                    Label(assistant.configuration.privacyFootnote, systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: sizeClass == .regular ? 720 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Pinned Skills Strip

    private var pinnedSkillsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(skillStore.enabledSkills) { skill in
                    let pinned = assistant.pinnedSkillIDs.contains(skill.id)
                    let catIcon = skillStore.categoryDescriptor(for: skill.category).systemImage
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            assistant.togglePinnedSkill(skill.id)
                        }
                    } label: {
                        Label(skill.name, systemImage: pinned ? "checkmark.circle.fill" : catIcon)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(pinned ? theme.accentColor : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                pinned
                                    ? theme.accentFill
                                    : Color(uiColor: .secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        pinned ? theme.accentColor.opacity(0.3) : Color.primary.opacity(0.05),
                                        lineWidth: 0.5
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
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

public extension AssistantIOSView
where ScopeLeadingSettings == EmptyView,
      ExtraAttachActions == EmptyView,
      WelcomeSubtitle == EmptyView
{
    init(
        assistant: AssistantManager,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions()
    ) {
        self.init(
            assistant: assistant,
            codeActions: codeActions,
            leadingComposerSettings: { EmptyView() },
            extraAttachActions: { EmptyView() },
            welcomeSubtitle: { EmptyView() }
        )
    }
}

// MARK: - Live Pulsing Operation Strip (iOS)

public struct AssistantIOSLiveOperationStrip: View {
    let session: AssistantSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.assistantTheme) private var theme
    @State private var livePulse = false

    public init(session: AssistantSession) {
        self.session = session
    }

    public var body: some View {
        let activeOp = session.approvalGate.hasPendingRequest ? nil : session.activeOperation
        Group {
            if let op = activeOp {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        ZStack {
                            if !reduceMotion && scenePhase == .active {
                                Circle()
                                    .fill(theme.accentColor.opacity(0.28))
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
                                .fill(theme.accentColor)
                                .frame(width: 7, height: 7)
                        }
                        .frame(width: 14, height: 14)
                        .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(op.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.accentColor)
                                if let firstTarget = op.targets.first {
                                    Text(op.targets.count > 1 ? "\(firstTarget) +\(op.targets.count - 1)" : firstTarget)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let cmd = op.command, !cmd.isEmpty {
                                AssistantBoundedScrollView(maxHeight: 60) {
                                    Text("$ \(cmd)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(theme.accentColor.opacity(0.08))
                    Divider()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: activeOp?.id)
    }
}

// MARK: - iOS 26.1+ Liquid Glass TabView Bottom Accessory Composer

public extension View {
    /// Attaches a floating Liquid Glass AI Assistant composer above an iOS `TabView`
    /// on iOS 26.1+, automatically hiding when the full composer or an inline tool
    /// approval card is active. On earlier iOS releases, returns the view unchanged.
    @ViewBuilder
    func assistantBottomAccessory(
        assistant: AssistantManager,
        isEnabled: Bool = true,
        placeholder: String? = nil,
        onOpenAssistant: (() -> Void)? = nil
    ) -> some View {
        if #available(iOS 26.1, *) {
            self
                .environment(\.assistantBottomAccessoryActive, isEnabled)
                .modifier(
                    AssistantTabBarAccessoryModifier(
                        assistant: assistant,
                        isEnabled: isEnabled,
                        placeholder: placeholder,
                        onOpenAssistant: onOpenAssistant
                    )
                )
        } else {
            self
        }
    }
}

@available(iOS 26.1, *)
private struct AssistantTabBarAccessoryModifier: ViewModifier {
    @Bindable var assistant: AssistantManager
    let isEnabled: Bool
    let placeholder: String?
    let onOpenAssistant: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .tabViewBottomAccessory(
                isEnabled: isEnabled
                    && assistant.isReadyToChat
                    && !assistant.isComposerActive
                    && assistant.draftAttachments.isEmpty
                    && !assistant.activeSession.approvalGate.hasPendingRequest
            ) {
                AssistantTabBottomAccessoryContent(
                    assistant: assistant,
                    placeholder: placeholder,
                    onOpenAssistant: onOpenAssistant
                )
            }
    }
}

@available(iOS 26.1, *)
private struct AssistantTabBottomAccessoryContent: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.assistantTheme) private var theme

    @Bindable var assistant: AssistantManager
    let placeholder: String?
    let onOpenAssistant: (() -> Void)?

    private var session: AssistantSession { assistant.activeSession }
    private var isInline: Bool { placement == .inline }
    private var trimmedDraft: String { assistant.draftText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !session.isStreaming && !trimmedDraft.isEmpty }

    private var displayPromptText: String {
        if !trimmedDraft.isEmpty {
            return trimmedDraft
        }
        if session.isStreaming {
            return session.activeToolStatus ?? String(localized: "Thinking…", bundle: .module)
        }
        if let placeholder, !placeholder.isEmpty {
            return placeholder
        }
        return isInline
            ? String(localized: "Ask \(assistant.configuration.assistantName)…", bundle: .module)
            : String(localized: "Ask anything…", bundle: .module)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                assistant.isComposerActive = true
                onOpenAssistant?()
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
                        .background(Color.red, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Stop Generating", bundle: .module))
            } else {
                Button {
                    if canSend {
                        let text = trimmedDraft
                        assistant.draftText = ""
                        assistant.flushDraft()
                        session.send(text)
                        onOpenAssistant?()
                    } else {
                        assistant.isComposerActive = true
                        onOpenAssistant?()
                    }
                } label: {
                    Image(systemName: canSend ? "arrow.up" : "keyboard")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            canSend ? theme.accentSolid : Color.primary.opacity(0.08),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    canSend
                        ? String(localized: "Send", bundle: .module)
                        : String(localized: "Type a message", bundle: .module)
                )
            }
        }
        .padding(.horizontal, isInline ? 12 : 14)
        .padding(.vertical, isInline ? 6 : 8)
    }
}

// MARK: - Reusable Half-Sheet AI Copilot

public struct AssistantIOSCopilotSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    @Bindable var assistant: AssistantManager
    let title: String
    let contextBadgeTitle: String?
    let contextBadgeIcon: String
    let emptySubtitle: String?
    let quickPrompts: [AssistantPromptPreset]
    let placeholder: String?
    var codeActions: AssistantMarkdownCodeActions
    let onCaptureContext: (@MainActor () async -> AssistantAttachment?)?

    @State private var inputText = ""
    @State private var pendingAttachments: [AssistantAttachment] = []
    @State private var autoAttachContext = true
    @State private var showTemplatesSheet = false
    @State private var toastMessage: String?
    @Namespace private var zoomNamespace

    public init(
        assistant: AssistantManager,
        title: String? = nil,
        contextBadgeTitle: String? = nil,
        contextBadgeIcon: String = "sparkles",
        emptySubtitle: String? = nil,
        quickPrompts: [AssistantPromptPreset]? = nil,
        placeholder: String? = nil,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions(),
        onCaptureContext: (@MainActor () async -> AssistantAttachment?)? = nil
    ) {
        self.assistant = assistant
        self.title = title ?? assistant.configuration.assistantName
        self.contextBadgeTitle = contextBadgeTitle
        self.contextBadgeIcon = contextBadgeIcon
        self.emptySubtitle = emptySubtitle
        self.quickPrompts = quickPrompts ?? assistant.configuration.defaultWelcomePrompts
        self.placeholder = placeholder
        self.codeActions = codeActions
        self.onCaptureContext = onCaptureContext
    }

    private var session: AssistantSession { assistant.activeSession }

    private var hasContent: Bool {
        session.hasVisibleMessages
            || session.isStreaming
            || session.approvalGate.hasPendingRequest
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !assistant.isReadyToChat {
                    ContentUnavailableView {
                        Label(String(localized: "Configure an AI Provider", bundle: .module), systemImage: "sparkles")
                    } description: {
                        Text(String(localized: "Configure Apple Intelligence or add a remote AI provider to start chatting.", bundle: .module))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    contextHeaderBar
                    Divider()

                    if !hasContent {
                        emptyQuickActions
                    } else {
                        AssistantTranscriptView(
                            assistant: assistant,
                            session: session,
                            codeActions: codeActions,
                            zoomNamespace: zoomNamespace,
                            maxReadingWidth: nil,
                            horizontalPadding: 14,
                            bottomInset: 16,
                            compact: true,
                            defaultExpandOperations: assistant.inlineActivityStepsEnabled,
                            onEditToComposer: { text, restored in
                                inputText = text
                                pendingAttachments = restored
                            }
                        )
                    }

                    AssistantIOSLiveOperationStrip(session: session)

                    UnifiedComposerView(
                        assistant: assistant,
                        session: session,
                        placeholder: placeholder,
                        text: $inputText,
                        attachments: $pendingAttachments,
                        compact: true,
                        zoomNamespace: zoomNamespace,
                        onSend: { text, attached in
                            sendPrompt(text, explicitAttachments: attached)
                        },
                        leadingSettings: { EmptyView() },
                        extraAttachActions: {
                            if let onCaptureContext {
                                Button {
                                    Task { @MainActor in
                                        if let snap = await onCaptureContext() {
                                            pendingAttachments.append(snap)
                                        }
                                    }
                                } label: {
                                    Label(String(localized: "Attach Context", bundle: .module), systemImage: "text.viewfinder")
                                }
                            }
                        }
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        Button {
                            assistant.createNewConversation()
                        } label: {
                            Label(String(localized: "New Conversation", bundle: .module), systemImage: "square.and.pencil")
                        }
                        if !assistant.templateStore.templates.isEmpty {
                            Divider()
                            Section(String(localized: "Templates", bundle: .module)) {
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
                            Label(String(localized: "Manage Templates…", bundle: .module), systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Label(
                            String(localized: "New Conversation", bundle: .module),
                            systemImage: "square.and.pencil"
                        )
                    } primaryAction: {
                        assistant.createNewConversation()
                    }
                    .accessibilityLabel(String(localized: "New Conversation", bundle: .module))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(theme.accentSolid, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .assistantHapticStrength(assistant.hapticStrength)
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                _ = assistant.createConversation(from: template)
            }
        }
    }

    private var contextHeaderBar: some View {
        HStack(spacing: 8) {
            if let contextBadgeTitle, !contextBadgeTitle.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: contextBadgeIcon)
                        .font(.caption2)
                        .foregroundStyle(theme.accentColor)
                    Text(contextBadgeTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.accentFill, in: Capsule())
            }

            Spacer()

            Toggle(isOn: Binding(
                get: { assistant.inlineActivityStepsEnabled },
                set: { assistant.inlineActivityStepsEnabled = $0 }
            )) {
                Label(String(localized: "Inline Steps", bundle: .module), systemImage: "list.bullet.indent")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.button)
            .controlSize(.mini)
            .tint(assistant.inlineActivityStepsEnabled ? theme.accentColor : .secondary)

            if onCaptureContext != nil {
                Toggle(isOn: $autoAttachContext) {
                    Label(String(localized: "Auto Context", bundle: .module), systemImage: "text.viewfinder")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.button)
                .controlSize(.mini)
                .tint(autoAttachContext ? theme.accentColor : .secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private var emptyQuickActions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let emptySubtitle, !emptySubtitle.isEmpty {
                    Text(emptySubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }

                ForEach(quickPrompts) { preset in
                    Button {
                        sendPrompt(preset.prompt, explicitAttachments: pendingAttachments)
                        pendingAttachments = []
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: preset.systemImage)
                                .foregroundStyle(theme.accentColor)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                if !preset.subtitle.isEmpty {
                                    Text(preset.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    private func sendPrompt(_ raw: String, explicitAttachments: [AssistantAttachment]) {
        if autoAttachContext, let onCaptureContext {
            Task { @MainActor in
                var all = explicitAttachments
                if let snap = await onCaptureContext() {
                    all.append(snap)
                }
                session.send(raw, attachments: all)
            }
            return
        }
        session.send(raw, attachments: explicitAttachments)
    }
}
#endif
