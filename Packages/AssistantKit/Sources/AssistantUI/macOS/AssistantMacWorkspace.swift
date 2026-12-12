//
//  AssistantMacWorkspace.swift
//  AssistantUI
//
//  Full-featured drop-in macOS AI Assistant workspace:
//  - Inset frosted-glass collapsible conversation sidebar with hover resize handle
//  - Unified top toolbar with history activity badge, brand-rich provider/model
//    switcher pill, context usage ring pill, inline steps toggle, pinned skills
//    indicator, providers sheet trigger, and conversation actions menu
//  - Onboarding setup hero with featured multi-provider brand icon strip
//  - Rich welcome screen with radial accent glow halo, context pills, 2×2
//    hover-lift prompt cards, and horizontal Quick Skills chips
//  - Isolated canvas body (keeps toolbar & sidebar cold during streaming)
//  - Floating composer dock with live pulsing operation strip and removable
//    pinned skills context ribbon
//

import AssistantKit
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit

// MARK: - macOS Onboarding Setup Hero

public struct AssistantMacSetupView: View {
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager
    let onOpenProviders: () -> Void

    private let featuredBrands: [AIProviderKind] = [
        .anthropic, .openAI, .gemini, .deepSeek, .openRouter, .ollama,
    ]

    public init(assistant: AssistantManager, onOpenProviders: @escaping () -> Void) {
        self.assistant = assistant
        self.onOpenProviders = onOpenProviders
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 48)

                VStack(spacing: 16) {
                    HStack(spacing: 10) {
                        AIProviderBadgeView(source: .appleIntelligence, badgeSize: .regular)
                        ForEach(featuredBrands) { brand in
                            AIProviderBadgeView(kind: brand, badgeSize: .regular)
                        }
                    }
                    .assistantPop()

                    VStack(spacing: 6) {
                        Text(String(localized: "Configure an AI Provider", bundle: .module))
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.primary)

                        Text(String(localized: "Configure Apple Intelligence or add a remote AI provider to start chatting.", bundle: .module))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }

                    Button {
                        onOpenProviders()
                    } label: {
                        Label(String(localized: "Configure AI Providers…", bundle: .module), systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)

                    if !assistant.configuration.privacyFootnote.isEmpty {
                        Label(assistant.configuration.privacyFootnote, systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 32)
                .assistantCard(padding: 0, radius: 18)
                .frame(maxWidth: 560)

                Spacer(minLength: 40)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - macOS Rich Welcome Screen

public struct AssistantMacWelcomeView<SubtitleContent: View>: View {
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager
    let onSelectPrompt: (AssistantPromptPreset) -> Void
    let onTapModel: (() -> Void)?
    let onTapSkills: (() -> Void)?
    let subtitleContent: () -> SubtitleContent

    public init(
        assistant: AssistantManager,
        onSelectPrompt: @escaping (AssistantPromptPreset) -> Void,
        onTapModel: (() -> Void)? = nil,
        onTapSkills: (() -> Void)? = nil,
        @ViewBuilder subtitleContent: @escaping () -> SubtitleContent
    ) {
        self.assistant = assistant
        self.onSelectPrompt = onSelectPrompt
        self.onTapModel = onTapModel
        self.onTapSkills = onTapSkills
        self.subtitleContent = subtitleContent
    }

    private var prompts: [AssistantPromptPreset] {
        assistant.configuration.defaultWelcomePrompts
    }

    private var quickSkills: [AssistantSkill] {
        let pinnedIDs = assistant.pinnedSkillIDs
        let enabled = assistant.skillStore.enabledSkills
        let pinned = enabled.filter { pinnedIDs.contains($0.id) }
        let others = enabled.filter { !pinnedIDs.contains($0.id) }
        return Array((pinned + others).prefix(6))
    }

    private static var cardTints: [Color] {
        [
            AssistantTheme.successColor,
            .orange,
            AssistantTheme.secondarySeriesColor,
            .purple,
        ]
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 26)

                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [theme.accentColor.opacity(0.22), theme.accentColor.opacity(0.0)],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 42
                                )
                            )
                            .frame(width: 80, height: 80)

                        AIProviderBadgeView(
                            selection: assistant.effectiveSelection(),
                            providerStore: assistant.providerStore,
                            size: 48
                        )
                    }
                    .assistantPop()

                    VStack(spacing: 5) {
                        Text(assistant.configuration.assistantName)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.primary)
                            .assistantRise(0)

                        subtitleContent()
                            .assistantRise(1)
                    }

                    if let onTapModel {
                        Button(action: onTapModel) {
                            HStack(spacing: 6) {
                                AIProviderInlineIcon(
                                    selection: assistant.effectiveSelection(),
                                    providerStore: assistant.providerStore,
                                    size: 13
                                )
                                let model = assistant.activeModelLabel()
                                Text(model.isEmpty ? assistant.activeProviderLabel : model)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(AssistantCardBackground(radius: 999))
                        }
                        .buttonStyle(.plain)
                        .assistantRise(2)
                    }
                }

                if !prompts.isEmpty {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ],
                        spacing: 12
                    ) {
                        ForEach(Array(prompts.enumerated()), id: \.element.id) { index, preset in
                            let tint = Self.cardTints[index % Self.cardTints.count]
                            AssistantMacQuickPromptCard(
                                title: preset.title,
                                subtitle: preset.subtitle,
                                icon: preset.systemImage,
                                tint: tint
                            ) {
                                onSelectPrompt(preset)
                            }
                            .assistantRise(index + 2)
                        }
                    }
                    .frame(maxWidth: 740)
                }

                if !quickSkills.isEmpty {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            AssistantCapsLabel(String(localized: "Skills", bundle: .module))
                            Spacer()
                            if let onTapSkills {
                                Button(action: onTapSkills) {
                                    HStack(spacing: 3) {
                                        Text(String(localized: "Browse all (\(assistant.skillStore.enabledSkills.count))", bundle: .module))
                                            .font(.system(size: 11, weight: .medium))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                    .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickSkills) { skill in
                                    let isPinned = assistant.pinnedSkillIDs.contains(skill.id)
                                    let catIcon = assistant.skillStore.categoryDescriptor(for: skill.category).systemImage
                                    AssistantMacQuickSkillChip(
                                        skill: skill,
                                        categoryIcon: catIcon,
                                        isPinned: isPinned
                                    ) {
                                        assistant.activeSession.send(skill.effectiveRunPrompt)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .frame(maxWidth: 740)
                    .assistantRise(6)
                }

                Spacer(minLength: 16)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
    }
}

public extension AssistantMacWelcomeView where SubtitleContent == EmptyView {
    init(
        assistant: AssistantManager,
        onSelectPrompt: @escaping (AssistantPromptPreset) -> Void,
        onTapModel: (() -> Void)? = nil,
        onTapSkills: (() -> Void)? = nil
    ) {
        self.init(
            assistant: assistant,
            onSelectPrompt: onSelectPrompt,
            onTapModel: onTapModel,
            onTapSkills: onTapSkills,
            subtitleContent: { EmptyView() }
        )
    }
}

private struct AssistantMacQuickPromptCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .opacity(isHovered ? 1 : 0)
                    .offset(x: isHovered ? 0 : -4, y: isHovered ? 0 : 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(AssistantCardBackground(radius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isHovered ? tint.opacity(0.42) : Color.clear, lineWidth: 1)
            )
            .offset(y: isHovered ? -1.5 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                isHovered = hovering
            }
        }
    }
}

private struct AssistantMacQuickSkillChip: View {
    @Environment(\.assistantTheme) private var theme
    let skill: AssistantSkill
    let categoryIcon: String
    let isPinned: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isPinned ? "pin.fill" : categoryIcon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isPinned ? .orange : theme.accentColor)
                Text(skill.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(AssistantCardBackground(radius: 999))
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? theme.accentColor.opacity(0.4) : Color.clear,
                        lineWidth: 0.8
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(skill.description)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }
}

// MARK: - Complete Drop-In macOS Workspace

public struct AssistantMacView<
    ScopeToolbarContent: View,
    LeadingComposerSettings: View,
    ExtraAttachActions: View,
    WelcomeSubtitle: View
>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.assistantTheme) private var theme

    @Bindable var assistant: AssistantManager
    var codeActions: AssistantMarkdownCodeActions

    let scopeToolbarContent: () -> ScopeToolbarContent
    let leadingComposerSettings: () -> LeadingComposerSettings
    let extraAttachActions: () -> ExtraAttachActions
    let welcomeSubtitle: () -> WelcomeSubtitle

    @State private var sidebarWidth: CGFloat = 256
    @State private var showSidebar = true
    @State private var searchFocusTrigger: UUID?
    @State private var showProvidersSheet = false
    @State private var showSkillsSheet = false
    @State private var showTemplatesSheet = false
    @State private var exportingImageConversation: AssistantConversation?
    @State private var showModelPopover = false
    @State private var showContextPopover = false
    @State private var renamingConversation: AssistantConversation?
    @State private var renameTitle = ""
    @State private var renameEmoji = ""
    @State private var toastMessage: String?
    @FocusState private var composerFocused: Bool
    @Namespace private var zoomNamespace

    public init(
        assistant: AssistantManager,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions(),
        @ViewBuilder scopeToolbarContent: @escaping () -> ScopeToolbarContent,
        @ViewBuilder leadingComposerSettings: @escaping () -> LeadingComposerSettings,
        @ViewBuilder extraAttachActions: @escaping () -> ExtraAttachActions,
        @ViewBuilder welcomeSubtitle: @escaping () -> WelcomeSubtitle
    ) {
        self.assistant = assistant
        self.codeActions = codeActions
        self.scopeToolbarContent = scopeToolbarContent
        self.leadingComposerSettings = leadingComposerSettings
        self.extraAttachActions = extraAttachActions
        self.welcomeSubtitle = welcomeSubtitle
    }

    private var activeConversation: AssistantConversation { assistant.activeConversation }
    private var activeSession: AssistantSession { assistant.activeSession }

    private var pinnedSkills: [AssistantSkill] {
        let ids = assistant.pinnedSkillIDs
        return assistant.skillStore.enabledSkills.filter { ids.contains($0.id) }
    }

    private var contextRefreshKey: String {
        let conv = activeConversation
        return "\(conv.id.uuidString)|\(activeSession.messages.count)|\(assistant.contextTokenBudget)|\(conv.compactedUpToMessageID?.uuidString ?? "")|\(conv.effectiveToolsEnabled)|\(conv.effectiveMode.rawValue)|\(assistant.enabledToolGroupIDs.count)|\(conv.pinnedSkillIDs.count)|\(assistant.crossSessionMemoryEnabled)"
    }

    public var body: some View {
        HStack(spacing: 0) {
            if showSidebar {
                AssistantMacSidebar(
                    assistant: assistant,
                    showsFooterBar: false,
                    searchFocusTrigger: searchFocusTrigger,
                    onNewChat: createNewConversation,
                    onOpenProviders: { showProvidersSheet = true },
                    onOpenSkills: { showSkillsSheet = true }
                )
                .frame(width: min(340, max(212, sidebarWidth)))
                .padding(.leading, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .transition(.move(edge: .leading).combined(with: .opacity))

                AssistantSidebarResizeHandle(
                    width: $sidebarWidth,
                    minWidth: 212,
                    maxWidth: 340,
                    defaultWidth: 256
                )
                .padding(.vertical, 12)
            }

            VStack(spacing: 0) {
                topBar
                AssistantHairline()
                mainStage
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: showSidebar)
        .overlay(alignment: .top) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.accentSolid, in: Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: contextRefreshKey) {
            assistant.scheduleContextUsageRefresh(for: activeConversation.id)
        }
        .assistantHapticStrength(assistant.hapticStrength)
        .onAppear {
            Task { await assistant.providerStore.refreshAppleIntelligenceAvailability() }
        }
        .onDisappear {
            assistant.flushDraft()
        }
        .background {
            keyboardShortcutBridge
        }
        .sheet(isPresented: $showProvidersSheet) {
            AssistantMacProvidersSheet(assistant: assistant)
        }
        .sheet(isPresented: $showSkillsSheet) {
            AssistantMacSkillsSheet(assistant: assistant)
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant) { template in
                createConversation(from: template)
            }
        }
        .sheet(item: $exportingImageConversation) { conv in
            AssistantConversationExportSheet(
                title: conv.title,
                subtitle: assistant.activeModelLabel(for: conv.id),
                messages: assistant.session(for: conv.id).messages
            )
        }
        .sheet(item: $renamingConversation) { conv in
            VStack(alignment: .leading, spacing: 14) {
                Text(String(localized: "Rename Conversation", bundle: .module))
                    .font(.headline)
                HStack(spacing: 10) {
                    TextField("💬", text: $renameEmoji)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                    TextField(String(localized: "Conversation Title", bundle: .module), text: $renameTitle)
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Spacer()
                    Button(String(localized: "Cancel", bundle: .module)) { renamingConversation = nil }
                    Button(String(localized: "Save", bundle: .module)) {
                        assistant.renameConversation(conv.id, title: renameTitle, icon: renameEmoji.isEmpty ? nil : renameEmoji)
                        renamingConversation = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 380)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            historyToggleButton
            providerAndModelPill
            scopeToolbarContent()

            Spacer(minLength: 8)

            contextUsageButton

            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                    assistant.inlineActivityStepsEnabled.toggle()
                }
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(assistant.inlineActivityStepsEnabled ? theme.accentColor : .secondary)
                    .frame(width: 26, height: 24)
                    .background(
                        assistant.inlineActivityStepsEnabled ? theme.accentFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .help(String(localized: "Show Activity Steps Inline", bundle: .module))

            Button {
                showSkillsSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: assistant.pinnedSkillIDs.isEmpty ? "wand.and.stars" : "wand.and.stars.inverse")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(assistant.pinnedSkillIDs.isEmpty ? .secondary : theme.accentColor)
                        .frame(width: 26, height: 24)
                    if !assistant.pinnedSkillIDs.isEmpty {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .offset(x: -1, y: 1)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(String(localized: "Skills", bundle: .module))

            Button {
                showProvidersSheet = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(.plain)
            .help(String(localized: "AI Providers & Preferences", bundle: .module))

            Menu {
                activeConversationMenuItems
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "Conversation Actions", bundle: .module))

            Menu {
                Button(action: createNewConversation) {
                    Label(String(localized: "New Conversation", bundle: .module), systemImage: "square.and.pencil")
                }
                if !assistant.templateStore.templates.isEmpty {
                    Divider()
                    Section(String(localized: "Templates", bundle: .module)) {
                        ForEach(assistant.templateStore.templates) { template in
                            Button {
                                createConversation(from: template)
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
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 24)
                    .background(theme.accentSolid, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            } primaryAction: {
                createNewConversation()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "New Conversation", bundle: .module))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var historyToggleButton: some View {
        let backgroundCount = assistant.backgroundActivityCount
        let hasBackgroundApproval = assistant.pendingApprovalConversationIDs.contains { $0 != assistant.activeConversationID }

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                showSidebar.toggle()
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(showSidebar ? theme.accentColor : .secondary)
                    .frame(width: 26, height: 24)
                    .background(
                        showSidebar ? theme.accentFill : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )

                if backgroundCount > 0 {
                    Circle()
                        .fill(hasBackgroundApproval ? Color.orange : theme.accentColor)
                        .frame(width: 7, height: 7)
                        .offset(x: 2, y: -1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .help(String(localized: "Toggle Sidebar", bundle: .module))
    }

    private var providerAndModelPill: some View {
        Button {
            showModelPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                AIProviderInlineIcon(
                    selection: assistant.effectiveSelection(),
                    providerStore: assistant.providerStore,
                    size: 14
                )

                Text(assistant.activeProviderLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)

                let model = assistant.activeModelLabel()
                if !model.isEmpty {
                    Text(model)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showModelPopover, arrowEdge: .bottom) {
            AssistantMacProviderModelPopover(
                assistant: assistant,
                conversationID: assistant.activeConversationID,
                onOpenProvidersSheet: { showProvidersSheet = true }
            )
        }
    }

    private var contextUsageButton: some View {
        let usage = assistant.cachedContextUsage(for: activeConversation.id)
        let ratio = usage.budget > 0 ? min(1.0, max(0.0, Double(usage.usedTokens) / Double(usage.budget))) : 0
        let ringColor: Color = ratio >= 0.90
            ? AssistantTheme.dangerColor
            : (ratio >= 0.75 ? AssistantTheme.warningColor : theme.accentColor)
        let textColor: Color = ratio >= 0.90
            ? AssistantTheme.dangerColor
            : (ratio >= 0.75 ? AssistantTheme.warningColor : .secondary)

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

                Text("\(AssistantMacContextUsagePopover.formatCompactTokens(usage.usedTokens)) / \(AssistantMacContextUsagePopover.formatCompactTokens(usage.budget))")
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
        .help(String(localized: "Context Budget", bundle: .module))
        .popover(isPresented: $showContextPopover, arrowEdge: .bottom) {
            AssistantMacContextUsagePopover(
                assistant: assistant,
                conversationID: assistant.activeConversationID
            )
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
            Label(String(localized: "Rename…", bundle: .module), systemImage: "pencil")
        }

        Button {
            assistant.togglePin(conv.id)
        } label: {
            Label(
                conv.isPinned ? String(localized: "Unpin", bundle: .module) : String(localized: "Pin", bundle: .module),
                systemImage: conv.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            _ = assistant.duplicateConversation(conv.id)
        } label: {
            Label(String(localized: "Duplicate", bundle: .module), systemImage: "plus.square.on.square")
        }

        Button {
            assistant.compressConversation(conv.id)
        } label: {
            Label(String(localized: "Compress into New Chat", bundle: .module), systemImage: "arrow.down.right.and.arrow.up.left")
        }

        Button {
            exportConversationMarkdown(conv)
        } label: {
            Label(String(localized: "Export Markdown…", bundle: .module), systemImage: "square.and.arrow.up")
        }

        Button {
            copyConversationAsImage(conv)
        } label: {
            Label(String(localized: "Copy as Image", bundle: .module), systemImage: "photo")
        }

        Button {
            exportingImageConversation = conv
        } label: {
            Label(String(localized: "Export Image…", bundle: .module), systemImage: "photo.badge.arrow.down")
        }

        Divider()

        Button(role: .destructive) {
            assistant.deleteConversation(conv.id)
        } label: {
            Label(String(localized: "Delete", bundle: .module), systemImage: "trash")
        }
    }

    // MARK: - Main Stage & Composer Dock

    @ViewBuilder
    private var mainStage: some View {
        VStack(spacing: 0) {
            if !assistant.isReadyToChat {
                AssistantMacSetupView(assistant: assistant) {
                    showProvidersSheet = true
                }
                .transition(.opacity)
            } else {
                AssistantMacCanvasBody(
                    assistant: assistant,
                    session: activeSession,
                    codeActions: codeActions,
                    zoomNamespace: zoomNamespace,
                    welcomeSubtitle: welcomeSubtitle,
                    onSelectPrompt: { preset in
                        activeSession.send(preset.prompt)
                    },
                    onTapModel: { showModelPopover = true },
                    onTapSkills: { showSkillsSheet = true },
                    onEditToComposer: { text, restored in
                        assistant.draftText = text
                        assistant.draftAttachments = restored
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
                AssistantMacLiveOperationStrip(session: activeSession)
            }

            if !pinnedSkills.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(pinnedSkills) { skill in
                            HStack(spacing: 4.5) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.orange)
                                Text(skill.name)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Button {
                                    withAnimation(.snappy(duration: 0.18)) {
                                        assistant.togglePinnedSkill(skill.id)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(String(localized: "Unpin from Chat", bundle: .module))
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
                focusBinding: $composerFocused,
                zoomNamespace: zoomNamespace,
                onOpenSkills: { showSkillsSheet = true },
                onTapContext: nil,
                onSend: { text, attached in
                    assistant.draftText = ""
                    assistant.draftAttachments = []
                    assistant.flushDraft()
                    activeSession.send(text, attachments: attached)
                },
                leadingSettings: leadingComposerSettings,
                extraAttachActions: extraAttachActions
            )
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    // MARK: - Actions & Keyboard Shortcuts

    private var keyboardShortcutBridge: some View {
        Group {
            Button("") { createNewConversation() }
                .keyboardShortcut("n", modifiers: .command)
            Button("") {
                if !showSidebar {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                        showSidebar = true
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
        flashToast(String(localized: "Copied latest reply", bundle: .module))
    }

    private func copyConversationAsImage(_ conv: AssistantConversation) {
        let msgs = assistant.session(for: conv.id).messages
        guard let png = AssistantConversationCapture.renderPNGData(
            title: conv.title,
            subtitle: assistant.activeModelLabel(for: conv.id),
            messages: msgs,
            theme: theme,
            colorScheme: colorScheme
        ) else { return }
        AssistantPasteboard.copyImage(png)
        flashToast(String(localized: "Copied as Image", bundle: .module))
    }

    private func saveConversationAsImage(_ conv: AssistantConversation) {
        let msgs = assistant.session(for: conv.id).messages
        guard let png = AssistantConversationCapture.renderPNGData(
            title: conv.title,
            subtitle: assistant.activeModelLabel(for: conv.id),
            messages: msgs,
            theme: theme,
            colorScheme: colorScheme
        ) else { return }

        let panel = NSSavePanel()
        let safeTitle = conv.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(safeTitle.isEmpty ? "Conversation" : safeTitle).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task.detached(priority: .utility) {
                try? png.write(to: url, options: .atomic)
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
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

    private func exportConversationMarkdown(_ conv: AssistantConversation) {
        let md = assistant.exportMarkdown(for: conv.id)
        let panel = NSSavePanel()
        let safeTitle = conv.title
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
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
}

public extension AssistantMacView
where ScopeToolbarContent == EmptyView,
      LeadingComposerSettings == EmptyView,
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
            scopeToolbarContent: { EmptyView() },
            leadingComposerSettings: { EmptyView() },
            extraAttachActions: { EmptyView() },
            welcomeSubtitle: { EmptyView() }
        )
    }
}

// MARK: - Isolated Canvas Body

private struct AssistantMacCanvasBody<WelcomeSubtitle: View>: View {
    let assistant: AssistantManager
    let session: AssistantSession
    let codeActions: AssistantMarkdownCodeActions
    let zoomNamespace: Namespace.ID
    let welcomeSubtitle: () -> WelcomeSubtitle
    let onSelectPrompt: (AssistantPromptPreset) -> Void
    let onTapModel: () -> Void
    let onTapSkills: () -> Void
    let onEditToComposer: (String, [AssistantAttachment]) -> Void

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
                AssistantMacWelcomeView(
                    assistant: assistant,
                    onSelectPrompt: onSelectPrompt,
                    onTapModel: onTapModel,
                    onTapSkills: onTapSkills,
                    subtitleContent: welcomeSubtitle
                )
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
            } else {
                AssistantTranscriptView(
                    assistant: assistant,
                    session: session,
                    codeActions: codeActions,
                    zoomNamespace: zoomNamespace,
                    maxReadingWidth: 820,
                    horizontalPadding: 24,
                    bottomInset: 20,
                    compact: false,
                    defaultExpandOperations: assistant.inlineActivityStepsEnabled,
                    onEditToComposer: onEditToComposer
                )
                .id(session.conversationID)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hasContent)
    }
}

// MARK: - Isolated Live Operation Strip

private struct AssistantMacLiveOperationStrip: View {
    let session: AssistantSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.assistantTheme) private var theme
    @State private var pulse = false

    var body: some View {
        let activeOp = session.approvalGate.hasPendingRequest ? nil : session.activeOperation
        Group {
            if let op = activeOp {
                HStack(alignment: .top, spacing: 9) {
                    ZStack {
                        if !reduceMotion && scenePhase == .active {
                            Circle()
                                .fill(theme.accentColor.opacity(0.28))
                                .frame(width: 14, height: 14)
                                .scaleEffect(pulse ? 1.35 : 0.85)
                                .opacity(pulse ? 0.15 : 0.85)
                                .onAppear {
                                    withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                                        pulse = true
                                    }
                                }
                                .onDisappear { pulse = false }
                        }
                        Circle()
                            .fill(theme.accentColor)
                            .frame(width: 7, height: 7)
                    }
                    .frame(width: 14, height: 14)
                    .padding(.top, 1)

                    Text(op.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accentColor)
                        .fixedSize()
                        .padding(.top, 1)

                    if let target = op.targets.first {
                        Text(op.targets.count > 1 ? "\(target) +\(op.targets.count - 1)" : target)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }

                    if let cmd = op.command, !cmd.isEmpty {
                        AssistantBoundedScrollView(maxHeight: 48, showsIndicators: false) {
                            Text("$ \(cmd)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .help("$ \(cmd)")
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AssistantCardBackground(radius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.accentColor.opacity(0.28), lineWidth: 0.75)
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: activeOp?.id)
    }
}
#endif
