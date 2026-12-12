//
//  AssistantIOSProvidersView.swift
//  AssistantUI
//
//  Apple-native iOS/iPadOS UI for managing AI providers (with vector brand
//  icons, Quick Add brand gallery, custom icon picker, always-visible API Key
//  field with show/hide toggle), vendor-grouped searchable model picker, and
//  Skills (SKILL.md) management and runbook inspection.
//

import AssistantKit
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import UIKit

// MARK: - Provider & Preferences List

public struct AssistantIOSProvidersView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager
    public var showsDoneButton: Bool

    private struct AddSheetContext: Identifiable {
        let id = UUID()
        let initialKind: AIProviderKind
        let zoomSourceID: String?
    }

    private struct EditSheetContext: Identifiable {
        let id = UUID()
        let provider: AIProviderConfig
        let zoomSourceID: String?
    }

    @State private var addSheetContext: AddSheetContext?
    @State private var showPresetGallerySheet = false
    @State private var presetSheetZoomSourceID: String?
    private struct MCPEditorContext: Identifiable {
        let id = UUID()
        let server: AssistantMCPServerConfig?
    }

    @State private var editSheetContext: EditSheetContext?
    @State private var providerPendingDelete: AIProviderConfig?
    @State private var showConfigExchangeSheet = false
    @State private var mcpEditorContext: MCPEditorContext?
    @State private var showTemplatesSheet = false
    @Namespace private var zoomNamespace

    public init(assistant: AssistantManager, showsDoneButton: Bool = false) {
        self.assistant = assistant
        self.showsDoneButton = showsDoneButton
    }

    private var store: AIProviderStore { assistant.providerStore }
    private var appleStatus: AppleIntelligenceStatus { store.appleIntelligenceStatus }
    private var appleReady: Bool { store.isAppleIntelligenceReady }
    private var pccStatus: ApplePrivateCloudComputeStatus { store.privateCloudComputeStatus }
    private var pccReady: Bool { store.isPrivateCloudComputeReady }

    private var effectiveSelection: AIActiveSelection {
        store.effectiveSelection(appleIntelligenceAvailable: appleReady, pccAvailable: pccReady)
    }

    private var activeCustomProvider: AIProviderConfig? {
        if case let .custom(id) = effectiveSelection {
            return store.provider(id: id)
        }
        return nil
    }

    public var body: some View {
        let appleAvailable = appleReady || pccReady

        List {
            activeOverviewSection
            if appleAvailable {
                appleIntelligenceSection
                if !store.providers.isEmpty {
                    configuredProvidersSection
                }
            } else {
                if !store.providers.isEmpty {
                    configuredProvidersSection
                }
            }
            quickAddSection
            if !appleAvailable {
                appleIntelligenceSection
            }
            mcpServersSection
            preferencesSection
        }
        .listStyle(.insetGrouped)
        .tint(theme.accentColor)
        .assistantHapticStrength(assistant.hapticStrength)
        .navigationTitle(String(localized: "AI Providers", bundle: .module))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refreshAppleIntelligenceAvailability()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    presetSheetZoomSourceID = nil
                    showPresetGallerySheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "Add AI Provider", bundle: .module))
            }
            if showsDoneButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showPresetGallerySheet, onDismiss: { presetSheetZoomSourceID = nil }) {
            AssistantIOSProviderPresetPickerSheet(store: store)
                .assistantZoomTransitionDestination(
                    id: presetSheetZoomSourceID ?? "quick-add-all",
                    in: presetSheetZoomSourceID != nil ? zoomNamespace : nil
                )
        }
        .sheet(item: $addSheetContext) { ctx in
            AssistantIOSProviderEditorView(store: store, existing: nil, initialKind: ctx.initialKind)
                .assistantZoomTransitionDestination(
                    id: ctx.zoomSourceID ?? ctx.initialKind.id,
                    in: ctx.zoomSourceID != nil ? zoomNamespace : nil
                )
        }
        .sheet(item: $editSheetContext) { ctx in
            AssistantIOSProviderEditorView(store: store, existing: ctx.provider)
                .assistantZoomTransitionDestination(
                    id: ctx.zoomSourceID ?? ctx.provider.id,
                    in: ctx.zoomSourceID != nil ? zoomNamespace : nil
                )
        }
        .sheet(isPresented: $showConfigExchangeSheet) {
            AssistantConfigExchangeSheet(assistant: assistant)
        }
        .sheet(item: $mcpEditorContext) { ctx in
            AssistantMCPServerEditorSheet(
                mcpService: assistant.mcpService,
                existing: ctx.server
            )
        }
        .sheet(isPresented: $showTemplatesSheet) {
            AssistantChatTemplatesSheet(assistant: assistant)
        }
        .alert(
            String(localized: "Delete AI Provider?", bundle: .module),
            isPresented: Binding(
                get: { providerPendingDelete != nil },
                set: { if !$0 { providerPendingDelete = nil } }
            )
        ) {
            if let target = providerPendingDelete {
                Button(String(localized: "Delete", bundle: .module), role: .destructive) {
                    store.deleteProvider(id: target.id)
                    providerPendingDelete = nil
                }
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {
                providerPendingDelete = nil
            }
        } message: {
            if let target = providerPendingDelete {
                Text(String(localized: "This will also remove the saved API key for \(target.name) from Keychain.", bundle: .module))
            }
        }
    }

    // MARK: Active Overview

    private var activeOverviewSection: some View {
        Section {
            HStack(spacing: 14) {
                AIProviderBadgeView(
                    source: AIProviderIconSource.from(selection: effectiveSelection, store: store),
                    badgeSize: .large,
                    isDimmed: activeCustomProvider == nil && !appleReady && !pccReady
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(String(localized: "Active", bundle: .module))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(theme.accentSolid, in: Capsule())

                        if let custom = activeCustomProvider {
                            Text(custom.resolvedWireFormat.displayBadgeText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }

                    Text(store.activeDisplayName(appleIntelligenceAvailable: appleReady))
                        .font(.headline)

                    if let custom = activeCustomProvider {
                        Text(custom.model.isEmpty ? "—" : custom.model)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !store.hasCredential(for: custom) {
                            Label(String(localized: "API Key required", bundle: .module), systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                    } else if effectiveSelection == .applePrivateCloudCompute {
                        Text(pccStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(appleStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 4)

                if let custom = activeCustomProvider {
                    Button(String(localized: "Edit", bundle: .module)) {
                        editSheetContext = EditSheetContext(
                            provider: custom,
                            zoomSourceID: "active-hero-\(custom.id)"
                        )
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 4)
            .assistantZoomTransitionSource(
                id: activeCustomProvider.map { "active-hero-\($0.id)" } ?? "active-hero-none",
                in: activeCustomProvider != nil ? zoomNamespace : nil
            )
        }
    }

    // MARK: Built-In Apple Intelligence (On-Device & PCC)

    private var appleIntelligenceSection: some View {
        Section {
            Button {
                if appleReady {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    store.selectActive(.appleIntelligence)
                }
            } label: {
                HStack(spacing: 12) {
                    AIProviderBadgeView(source: .appleIntelligence, badgeSize: .regular, isDimmed: !appleReady)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Apple Intelligence (On-Device)", bundle: .module))
                            .font(.body.weight(.medium))
                            .foregroundStyle(appleReady ? .primary : .secondary)
                        Text(appleStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if effectiveSelection == .appleIntelligence, appleReady {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(theme.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!appleReady)

            Button {
                if pccReady {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    store.selectActive(.applePrivateCloudCompute)
                }
            } label: {
                HStack(spacing: 12) {
                    AssistantIOSFeatureBadge(systemImage: "cloud.fill", tint: .indigo, size: 32)
                        .opacity(pccReady ? 1 : 0.45)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Apple Intelligence (PCC)", bundle: .module))
                            .font(.body.weight(.medium))
                            .foregroundStyle(pccReady ? .primary : .secondary)
                        Text(pccStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if effectiveSelection == .applePrivateCloudCompute, pccReady {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(theme.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!pccReady)

            Toggle(isOn: Binding(
                get: { store.privateCloudComputeEnabled },
                set: { store.privateCloudComputeEnabled = $0 }
            )) {
                HStack(spacing: 12) {
                    AssistantIOSFeatureBadge(systemImage: "lock.icloud.fill", tint: .blue, size: 28)
                    Text(String(localized: "Enable Private Cloud Compute", bundle: .module))
                }
            }
        } header: {
            Text(String(localized: "Apple Intelligence", bundle: .module))
        } footer: {
            Text(String(localized: "Private Cloud Compute runs larger Apple Intelligence models on Apple Silicon servers with verifiable privacy (requires iOS 27+ and entitlement).", bundle: .module))
        }
    }

    // MARK: Configured Providers

    private var configuredProvidersSection: some View {
        Section {
            ForEach(store.providers) { provider in
                let isActive = effectiveSelection == .custom(providerId: provider.id)
                let host = URL(string: provider.resolvedBaseURL)?.host()
                HStack(spacing: 10) {
                    Button {
                        if provider.isEnabled {
                            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                            store.selectActive(.custom(providerId: provider.id))
                        }
                    } label: {
                        HStack(spacing: 12) {
                            AIProviderBadgeView(config: provider, badgeSize: .regular, isDimmed: !provider.isEnabled)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(provider.isEnabled ? .primary : .secondary)
                                let shortModel = AIModelDisplayInfo(
                                    modelID: provider.model,
                                    providerKind: provider.kind,
                                    isRecommended: false,
                                    isPinned: false
                                ).shortName
                                Text([
                                    shortModel,
                                    provider.mergedModels.count > 1
                                        ? String(localized: "\(provider.mergedModels.count) models", bundle: .module)
                                        : host,
                                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !store.hasCredential(for: provider) {
                                    Label(String(localized: "API Key required", bundle: .module), systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if isActive {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(theme.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        editSheetContext = EditSheetContext(
                            provider: provider,
                            zoomSourceID: "provider-card-\(provider.id)"
                        )
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Edit", bundle: .module))
                }
                .assistantZoomTransitionSource(
                    id: "provider-card-\(provider.id)",
                    in: zoomNamespace
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // Deletion waits for confirmation; omit `role: .destructive` so UIKit
                    // does not trigger a conflicting UICollectionView row removal.
                    Button(String(localized: "Delete", bundle: .module)) {
                        providerPendingDelete = provider
                    }
                    .tint(.red)
                    Button(String(localized: "Edit", bundle: .module)) {
                        editSheetContext = EditSheetContext(provider: provider, zoomSourceID: nil)
                    }
                    .tint(.blue)
                }
            }
        } header: {
            Text(String(localized: "Configured Providers", bundle: .module))
        }
    }

    // MARK: Quick Add Strip

    private static let featuredQuickAddKinds: [AIProviderKind] = [.openAI, .anthropic, .gemini]

    private var quickAddSection: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(Self.featuredQuickAddKinds) { kind in
                    Button {
                        addSheetContext = AddSheetContext(initialKind: kind, zoomSourceID: kind.id)
                    } label: {
                        VStack(spacing: 7) {
                            AIProviderBadgeView(kind: kind, badgeSize: .regular)
                            Text(kind == .anthropic ? "Claude" : (kind == .gemini ? "Gemini" : kind.displayName))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 6)
                        .background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .assistantZoomTransitionSource(id: kind.id, in: zoomNamespace)
                }

                Button {
                    presetSheetZoomSourceID = "quick-add-all"
                    showPresetGallerySheet = true
                } label: {
                    VStack(spacing: 7) {
                        AIProviderBadgeView(source: .symbol("ellipsis.circle.fill", tint: .accent), badgeSize: .regular)
                        Text(String(localized: "All (\(AIProviderKind.allCases.count))", bundle: .module))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accentColor)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                    .background(
                        theme.accentFill,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .assistantZoomTransitionSource(id: "quick-add-all", in: zoomNamespace)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
        } header: {
            Text(String(localized: "Quick Add Provider", bundle: .module))
        }
    }

    // MARK: MCP Servers

    private var mcpServersSection: some View {
        Section {
            if assistant.mcpService.servers.isEmpty {
                Text(String(localized: "No MCP servers configured yet.", bundle: .module))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(assistant.mcpService.servers) { server in
                    HStack(spacing: 10) {
                        Button {
                            mcpEditorContext = MCPEditorContext(server: server)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(server.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(server.transport.shortBadgeText)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                    let count = assistant.mcpService.discoveredTools[server.id]?.count ?? 0
                                    if count > 0 {
                                        Text(String(localized: "\(count) tools", bundle: .module))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(theme.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(theme.accentFill, in: Capsule())
                                    }
                                }
                                Text(server.endpointURL)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let err = assistant.mcpService.lastErrors[server.id] {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Toggle(
                            "",
                            isOn: Binding(
                                get: { server.isEnabled },
                                set: { _ in assistant.mcpService.toggleEnabled(id: server.id) }
                            )
                        )
                        .labelsHidden()
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            assistant.mcpService.delete(id: server.id)
                        } label: {
                            Label(String(localized: "Delete", bundle: .module), systemImage: "trash")
                        }
                        Button {
                            Task { await assistant.mcpService.refreshTools(for: server.id) }
                        } label: {
                            Label(String(localized: "Refresh", bundle: .module), systemImage: "arrow.clockwise")
                        }
                        .tint(.blue)
                    }
                }
            }

            Button {
                mcpEditorContext = MCPEditorContext(server: nil)
            } label: {
                Label(String(localized: "Add MCP Server", bundle: .module), systemImage: "plus.circle")
            }

            if !assistant.mcpService.servers.isEmpty {
                Button {
                    Task { await assistant.mcpService.refreshAllEnabledServers() }
                } label: {
                    Label(String(localized: "Refresh MCP Tools", bundle: .module), systemImage: "arrow.clockwise")
                }
            }
        } header: {
            Text(String(localized: "MCP Servers", bundle: .module))
        } footer: {
            Text(String(localized: "Connect external Model Context Protocol servers over HTTP/SSE to extend Agent tools.", bundle: .module))
        }
    }

    // MARK: Memory & Context Preferences

    private var preferencesSection: some View {
        Section {
            Toggle(String(localized: "Cross-Session Memory", bundle: .module), isOn: $assistant.crossSessionMemoryEnabled)
            Toggle(String(localized: "Auto-Compact Long Chats", bundle: .module), isOn: $assistant.autoCompactContextEnabled)
            Toggle(String(localized: "Show Steps Inline", bundle: .module), isOn: $assistant.inlineActivityStepsEnabled)
            Toggle(String(localized: "Paste Large Text as File", bundle: .module), isOn: $assistant.pasteLargeTextAsAttachment)
            Toggle(String(localized: "Runtime System Prompt", bundle: .module), isOn: $assistant.includeDynamicSystemInfo)

            Picker(String(localized: "Context Budget", bundle: .module), selection: $assistant.contextTokenBudget) {
                ForEach(assistant.configuration.contextTokenBudgetPresets, id: \.self) { budget in
                    Text("\(budget / 1000)K").tag(budget)
                }
            }

            Toggle(
                String(localized: "Haptic Feedback", bundle: .module),
                isOn: Binding(
                    get: { assistant.hapticsEnabled },
                    set: { enabled in
                        assistant.hapticsEnabled = enabled
                        if enabled {
                            AssistantHaptics.play(.preview, strength: assistant.hapticStrength)
                        }
                    }
                )
            )

            if assistant.hapticsEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Haptic Strength", bundle: .module))
                        .font(.subheadline)
                    Picker(
                        String(localized: "Haptic Strength", bundle: .module),
                        selection: Binding(
                            get: { assistant.hapticStrength },
                            set: { next in
                                assistant.hapticStrength = next
                                AssistantHaptics.play(.preview, strength: next)
                            }
                        )
                    ) {
                        ForEach(AssistantHapticStrength.activeCases) { level in
                            Text(level.localizedTitle).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 2)
            }

            Button {
                showTemplatesSheet = true
            } label: {
                Label(String(localized: "Chat Templates…", bundle: .module), systemImage: "doc.text.magnifyingglass")
            }

            Button {
                showConfigExchangeSheet = true
            } label: {
                Label(String(localized: "Import / Export Configuration…", bundle: .module), systemImage: "arrow.up.arrow.down.circle")
            }
        } header: {
            Text(String(localized: "Memory & Context", bundle: .module))
        } footer: {
            if !assistant.configuration.privacyFootnote.isEmpty {
                Text(assistant.configuration.privacyFootnote)
            }
        }
    }
}

private struct AssistantIOSFeatureBadge: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: round(size * 0.28), style: .continuous)
                .fill(tint.opacity(0.14))
            Image(systemName: systemImage)
                .font(.system(size: round(size * 0.48), weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Two-Step Provider Preset Picker Sheet (iOS Native)

public struct AssistantIOSProviderPresetPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    let store: AIProviderStore

    @State private var searchText = ""

    public init(store: AIProviderStore) {
        self.store = store
    }

    private func filteredKinds(in category: AIProviderKind.Category) -> [AIProviderKind] {
        let base = AIProviderKind.kinds(in: category)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { item in
            let keyHint = item.requiresAPIKey ? "" : "no key local free"
            let haystack = "\(item.displayName) \(item.shortDescription) \(item.protocolBadgeText) \(keyHint)".lowercased()
            return haystack.contains(q)
        }
    }

    public var body: some View {
        let categories = AIProviderKind.Category.allCases.filter { !filteredKinds(in: $0).isEmpty }

        NavigationStack {
            List {
                if categories.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(categories) { category in
                        Section(category.localizedTitle) {
                            ForEach(filteredKinds(in: category)) { kind in
                                NavigationLink {
                                    AssistantIOSProviderEditorView(
                                        store: store,
                                        existing: nil,
                                        initialKind: kind,
                                        embedsNavigationStack: false,
                                        onFinished: { dismiss() }
                                    )
                                } label: {
                                    HStack(spacing: 12) {
                                        AIProviderBadgeView(kind: kind, badgeSize: .regular)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(kind.displayName)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(kind.shortDescription)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        if !kind.requiresAPIKey {
                                            Text(String(localized: "No API Key", bundle: .module))
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Search providers or protocols…", bundle: .module))
            )
            .navigationTitle(String(localized: "Add AI Provider", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                }
            }
        }
        .tint(theme.accentColor)
    }
}

// MARK: - Provider Editor Sheet

public struct AssistantIOSProviderEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantHapticStrength) private var hapticStrength

    let store: AIProviderStore
    let existing: AIProviderConfig?
    let embedsNavigationStack: Bool
    let onFinished: (() -> Void)?

    @State private var name: String
    @State private var kind: AIProviderKind
    @State private var baseURL: String
    @State private var appendV1Suffix: Bool
    @State private var wireFormatOverride: AIWireFormat?
    @State private var apiKey: String
    @State private var showKey = false
    @State private var model: String
    @State private var availableModels: [String]
    @State private var pinnedModels: [String]
    @State private var customUserAgent: String
    @State private var customIcon: AIProviderCustomIcon?
    @State private var headerRows: [AIProviderHeaderRow]
    @State private var additionalBodyJSON: String
    @State private var temperatureText: String
    @State private var maxOutputTokensText: String
    @State private var preservedCapabilitiesOverride: AssistantModelCapabilities?
    @State private var preservedCustomBackendID: String?
    @State private var isEnabled: Bool
    @State private var makeActive = true
    @State private var advancedExpanded = false

    @State private var isTesting = false
    @State private var testResult: AIProviderTestResult?
    @State private var showIconPicker = false
    @State private var showModelPicker = false
    @State private var saveError: String?
    @State private var iconZoomSourceID: String
    @Namespace private var zoomNamespace

    public init(
        store: AIProviderStore,
        existing: AIProviderConfig?,
        initialKind: AIProviderKind = .openAI,
        embedsNavigationStack: Bool = true,
        onFinished: (() -> Void)? = nil
    ) {
        self.store = store
        self.existing = existing
        self.embedsNavigationStack = embedsNavigationStack
        self.onFinished = onFinished
        let resolved = existing?.kind ?? initialKind
        self._name = State(initialValue: existing?.name ?? resolved.displayName)
        self._kind = State(initialValue: resolved)
        self._baseURL = State(initialValue: existing?.baseURL ?? resolved.defaultBaseURL)
        self._appendV1Suffix = State(initialValue: existing?.appendV1Suffix ?? resolved.defaultAppendV1Suffix)
        self._wireFormatOverride = State(initialValue: existing?.wireFormatOverride)
        self._apiKey = State(initialValue: existing.flatMap { store.apiKey(for: $0.id) } ?? "")
        self._model = State(initialValue: existing?.model ?? resolved.defaultModel)
        self._availableModels = State(initialValue: existing?.mergedModels ?? resolved.recommendedModels)
        self._pinnedModels = State(initialValue: existing?.pinnedModels ?? [])
        self._customUserAgent = State(initialValue: existing?.customUserAgent ?? "")
        self._customIcon = State(initialValue: existing?.customIcon)
        self._headerRows = State(initialValue: AIProviderHeaderRow.from(existing?.customHeaders ?? [:]))
        self._additionalBodyJSON = State(initialValue: AIProviderBodyFieldsJSONCodec.encode(existing?.additionalBodyFields ?? [:]))
        self._temperatureText = State(initialValue: AIProviderBodyFieldsJSONCodec.formatOptionalDouble(existing?.temperature))
        self._maxOutputTokensText = State(initialValue: AIProviderBodyFieldsJSONCodec.formatOptionalInt(existing?.maxOutputTokens))
        self._preservedCapabilitiesOverride = State(initialValue: existing?.capabilitiesOverride)
        self._preservedCustomBackendID = State(initialValue: existing?.customBackendID)
        self._isEnabled = State(initialValue: existing?.isEnabled ?? true)
        self._advancedExpanded = State(
            initialValue: !(existing?.customUserAgent ?? "").isEmpty
                || !(existing?.customHeaders ?? [:]).isEmpty
                || !(existing?.additionalBodyFields ?? [:]).isEmpty
                || existing?.capabilitiesOverride != nil
                || existing?.temperature != nil
                || existing?.maxOutputTokens != nil
                || existing?.isEnabled == false
        )
        self._iconZoomSourceID = State(initialValue: "provider-icon-\(existing?.id ?? UUID().uuidString)")
    }

    private var currentIconSource: AIProviderIconSource {
        AIProviderIconSource.from(kind: kind, customIcon: customIcon)
    }

    private var additionalBodyParseResult: Result<[String: AssistantJSONValue], AIProviderBodyFieldsJSONCodec.ParseError> {
        AIProviderBodyFieldsJSONCodec.parse(additionalBodyJSON)
    }

    private var canSave: Bool {
        let bodyValid: Bool = if case .success = additionalBodyParseResult { true } else { false }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && bodyValid
    }

    private var draftConfig: AIProviderConfig {
        let ua = customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedBodyFields: [String: AssistantJSONValue] = switch additionalBodyParseResult {
        case let .success(fields): fields
        case .failure: [:]
        }
        let resolvedOverride: AIWireFormat? = (wireFormatOverride == kind.wireFormat) ? nil : wireFormatOverride
        return AIProviderConfig(
            id: existing?.id ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            appendV1Suffix: appendV1Suffix,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            availableModels: availableModels,
            pinnedModels: pinnedModels,
            customUserAgent: ua.isEmpty ? nil : ua,
            customIcon: customIcon,
            wireFormatOverride: resolvedOverride,
            customHeaders: AIProviderHeaderRow.toDictionary(headerRows),
            additionalBodyFields: parsedBodyFields,
            capabilitiesOverride: preservedCapabilitiesOverride,
            temperature: AIProviderBodyFieldsJSONCodec.parseOptionalDouble(temperatureText, clampedTo: 0.0 ... 2.0),
            maxOutputTokens: AIProviderBodyFieldsJSONCodec.parseOptionalPositiveInt(maxOutputTokensText),
            customBackendID: preservedCustomBackendID,
            isEnabled: isEnabled,
            createdAt: existing?.createdAt ?? Date()
        )
    }

    private var quickModelPreview: [AIModelDisplayInfo] {
        let partitioned = AIModelCatalog.partitioned(
            models: [model] + availableModels,
            pinnedModels: pinnedModels,
            recommendedModels: kind.recommendedModels,
            providerKind: kind
        )
        var ordered = partitioned.all
        if let activeIdx = ordered.firstIndex(where: { $0.id.caseInsensitiveCompare(model) == .orderedSame }), activeIdx > 0 {
            let activeItem = ordered.remove(at: activeIdx)
            ordered.insert(activeItem, at: 0)
        }
        return Array(ordered.prefix(4))
    }

    public var body: some View {
        if embedsNavigationStack {
            NavigationStack {
                editorForm
            }
        } else {
            editorForm
        }
    }

    private var editorForm: some View {
        Form {
            // Compact Horizontal Identity Card
            Section {
                HStack(spacing: 14) {
                    Button {
                        showIconPicker = true
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            AIProviderBadgeView(source: currentIconSource, size: 46)
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.white, theme.accentColor)
                                .offset(x: 3, y: 3)
                        }
                    }
                    .buttonStyle(.plain)
                    .assistantZoomTransitionSource(id: iconZoomSourceID, in: zoomNamespace)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name)
                                .font(.headline)
                                .lineLimit(1)
                            Text(draftConfig.resolvedWireFormat.displayBadgeText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        Text(draftConfig.resolvedChatEndpointPreview)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }

            // Provider Identity, Endpoint & Verification Section
            Section {
                Picker(String(localized: "Provider Type", bundle: .module), selection: Binding(
                    get: { kind },
                    set: { selectKind($0) }
                )) {
                    ForEach(AIProviderKind.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }

                LabeledContent(String(localized: "Display Name", bundle: .module)) {
                    TextField(kind.displayName, text: $name)
                        .multilineTextAlignment(.trailing)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Base URL", bundle: .module))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(kind.defaultBaseURL, text: $baseURL)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .padding(.vertical, 1)

                Toggle(String(localized: "Append /v1 automatically", bundle: .module), isOn: $appendV1Suffix)

                if kind.wireFormat != .anthropicMessages {
                    Picker(
                        String(localized: "API Format", bundle: .module),
                        selection: Binding(
                            get: { wireFormatOverride ?? kind.wireFormat },
                            set: { next in
                                wireFormatOverride = (next == kind.wireFormat) ? nil : next
                            }
                        )
                    ) {
                        Text(AIWireFormat.openAIChatCompletions.localizedPickerTitle)
                            .tag(AIWireFormat.openAIChatCompletions)
                        Text(AIWireFormat.openAIResponses.localizedPickerTitle)
                            .tag(AIWireFormat.openAIResponses)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.requiresAPIKey
                        ? String(localized: "API Key", bundle: .module)
                        : String(localized: "API Key (optional)", bundle: .module))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Group {
                            if showKey {
                                TextField("sk-...", text: $apiKey)
                            } else {
                                SecureField("sk-...", text: $apiKey)
                            }
                        }
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)

                Button {
                    Task { await runConnectionTest() }
                } label: {
                    HStack(spacing: 8) {
                        if isTesting {
                            ProgressView().controlSize(.small)
                            Text(String(localized: "Testing connection…", bundle: .module))
                        } else {
                            Label(String(localized: "Test Connection & Fetch Models", bundle: .module), systemImage: "bolt.horizontal")
                        }
                    }
                }
                .disabled(isTesting || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let testResult {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: testResult.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(testResult.succeeded ? AssistantTheme.successColor : AssistantTheme.dangerColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(testResult.message)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            if testResult.latencyMs > 0 {
                                Text("\(testResult.latencyMs) ms")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text(String(localized: "Endpoint & Credentials", bundle: .module))
            }

            // Inline Model Selection + Full Model Browser
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Model ID", bundle: .module))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(kind.defaultModel, text: $model)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.vertical, 1)

                let showsBrandIcons = AIModelCatalog.vendorGroups(for: draftConfig.mergedModels)
                    .filter { $0.brandKind != nil }.count >= 2
                ForEach(quickModelPreview) { info in
                    let isSelected = model.caseInsensitiveCompare(info.id) == .orderedSame
                    Button {
                        AssistantHaptics.play(.selection, strength: hapticStrength)
                        model = info.id
                    } label: {
                        AIModelRowContent(
                            info: info,
                            showsVendorAvatar: showsBrandIcons,
                            isSelected: isSelected
                        ) {
                            toggleDraftPin(info.id)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading) {
                        Button {
                            toggleDraftPin(info.id)
                        } label: {
                            Label(
                                info.isPinned
                                    ? String(localized: "Unpin", bundle: .module)
                                    : String(localized: "Pin", bundle: .module),
                                systemImage: info.isPinned ? "star.slash" : "star.fill"
                            )
                        }
                        .tint(.orange)
                    }
                }

                Button {
                    showModelPicker = true
                } label: {
                    HStack {
                        Text(String(localized: "Browse All Models (\(draftConfig.mergedModels.count))", bundle: .module))
                            .foregroundStyle(theme.accentColor)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            } header: {
                Text(String(localized: "Model", bundle: .module))
            } footer: {
                let caps = preservedCapabilitiesOverride ?? AssistantModelCapabilities.inferred(modelID: model, providerKind: kind)
                let summary = AIModelCapabilityGlyphs.summaryText(for: caps)
                if !summary.isEmpty {
                    Text(String(localized: "Selected model capabilities: \(summary)", bundle: .module))
                }
            }

            // Collapsible Advanced Section
            Section {
                DisclosureGroup(String(localized: "Advanced", bundle: .module), isExpanded: $advancedExpanded) {
                    Toggle(String(localized: "Enabled", bundle: .module), isOn: $isEnabled)
                    if existing == nil {
                        Toggle(String(localized: "Set as Active Provider", bundle: .module), isOn: $makeActive)
                    }
                    LabeledContent(String(localized: "Temperature", bundle: .module)) {
                        TextField(String(localized: "Default", bundle: .module), text: $temperatureText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                    }
                    LabeledContent(String(localized: "Max Output Tokens", bundle: .module)) {
                        TextField(String(localized: "Default", bundle: .module), text: $maxOutputTokensText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                    }
                    TextField(String(localized: "Custom User-Agent (optional)", bundle: .module), text: $customUserAgent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    AIProviderCapabilitiesOverrideEditor(
                        override: $preservedCapabilitiesOverride,
                        inferred: AssistantModelCapabilities.inferred(modelID: model, providerKind: kind)
                    )
                    AIProviderCustomHeadersEditor(rows: $headerRows)
                    AIProviderAdditionalBodyEditor(jsonText: $additionalBodyJSON)
                }
            }

            if let existing {
                Section {
                    if store.activeSelection != .custom(providerId: existing.id) {
                        Button(String(localized: "Set as Active Provider", bundle: .module)) {
                            if saveWithoutDismiss() {
                                store.selectActive(.custom(providerId: existing.id))
                                finish()
                            }
                        }
                    }
                    Button(String(localized: "Delete Provider", bundle: .module), role: .destructive) {
                        store.deleteProvider(id: existing.id)
                        finish()
                    }
                }
            }
        }
        .navigationTitle(
            existing == nil
                ? String(localized: "Add AI Provider", bundle: .module)
                : String(localized: "Edit AI Provider", bundle: .module)
        )
        .navigationBarTitleDisplayMode(.inline)
        .tint(theme.accentColor)
        .toolbar {
            if embedsNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { finish() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Save", bundle: .module)) {
                    if saveWithoutDismiss() {
                        finish()
                    }
                }
                .fontWeight(.semibold)
                .disabled(!canSave)
            }
        }
        .sheet(isPresented: $showIconPicker) {
            AIProviderIconPickerSheet(kind: kind, customIcon: $customIcon)
                .assistantZoomTransitionDestination(id: iconZoomSourceID, in: zoomNamespace)
        }
        .sheet(isPresented: $showModelPicker) {
            AssistantIOSVendorModelPickerSheet(
                providerName: name.isEmpty ? kind.displayName : name,
                providerKind: kind,
                iconSource: currentIconSource,
                selectedModel: $model,
                availableModels: $availableModels,
                pinnedModels: $pinnedModels,
                recommendedModels: kind.recommendedModels,
                onRefreshModels: {
                    let keyOverride = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    return try await store.fetchModels(for: draftConfig, apiKeyOverride: keyOverride)
                }
            )
        }
        .alert(
            String(localized: "Error", bundle: .module),
            isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
        ) {
            Button(String(localized: "OK", bundle: .module), role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private func finish() {
        if let onFinished {
            onFinished()
        } else {
            dismiss()
        }
    }

    private func selectKind(_ newKind: AIProviderKind) {
        let oldKind = kind
        kind = newKind
        if name.isEmpty || name == oldKind.displayName { name = newKind.displayName }
        if baseURL.isEmpty || baseURL == oldKind.defaultBaseURL { baseURL = newKind.defaultBaseURL }
        appendV1Suffix = newKind.defaultAppendV1Suffix
        wireFormatOverride = nil
        if model.isEmpty || oldKind.recommendedModels.contains(model) { model = newKind.defaultModel }
        availableModels = newKind.recommendedModels
        testResult = nil
    }

    private func toggleDraftPin(_ modelID: String) {
        AssistantHaptics.play(.lightTap, strength: hapticStrength)
        if let idx = pinnedModels.firstIndex(where: { $0.caseInsensitiveCompare(modelID) == .orderedSame }) {
            pinnedModels.remove(at: idx)
        } else {
            pinnedModels.insert(modelID, at: 0)
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }
        let keyOverride = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = await store.testConnection(for: draftConfig, apiKeyOverride: keyOverride)
        testResult = result
        AssistantHaptics.play(result.succeeded ? .success : .error, strength: hapticStrength)
        if !result.discoveredModels.isEmpty {
            availableModels = result.discoveredModels
            if model.isEmpty, let first = result.discoveredModels.first {
                model = first
            }
        }
    }

    private func saveWithoutDismiss() -> Bool {
        do {
            if existing != nil {
                try store.updateProvider(draftConfig, apiKey: apiKey)
            } else {
                try store.addProvider(draftConfig, apiKey: apiKey, makeActive: makeActive)
            }
            AssistantHaptics.play(.success, strength: hapticStrength)
            return true
        } catch {
            saveError = error.localizedDescription
            AssistantHaptics.play(.error, strength: hapticStrength)
            return false
        }
    }
}

// MARK: - Searchable Vendor-Grouped Model Picker Sheet (Editor)

public struct AssistantIOSVendorModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantHapticStrength) private var hapticStrength

    let providerName: String
    let providerKind: AIProviderKind?
    let iconSource: AIProviderIconSource
    @Binding var selectedModel: String
    @Binding var availableModels: [String]
    @Binding var pinnedModels: [String]
    let recommendedModels: [String]
    let onRefreshModels: (() async throws -> [String])?

    @State private var searchText = ""
    @State private var selectedVendorKey: String?
    @State private var modelFilter: AIModelFilter = .all
    @State private var isRefreshing = false
    @State private var statusMessage: String?

    public init(
        providerName: String,
        providerKind: AIProviderKind? = nil,
        iconSource: AIProviderIconSource = .appleIntelligence,
        selectedModel: Binding<String>,
        availableModels: Binding<[String]>,
        pinnedModels: Binding<[String]> = .constant([]),
        recommendedModels: [String],
        onRefreshModels: (() async throws -> [String])? = nil
    ) {
        self.providerName = providerName
        self.providerKind = providerKind
        self.iconSource = iconSource
        self._selectedModel = selectedModel
        self._availableModels = availableModels
        self._pinnedModels = pinnedModels
        self.recommendedModels = recommendedModels
        self.onRefreshModels = onRefreshModels
    }

    private var allModels: [String] {
        let base = availableModels.isEmpty ? recommendedModels : availableModels
        return AIModelCatalog.deduplicated([selectedModel] + pinnedModels + base)
    }

    static func vendorGroup(for modelID: String) -> String {
        AIModelVendor.detect(for: modelID).key
    }

    static func displayGroup(_ key: String) -> String {
        AIModelVendor.vendor(forNormalizedKey: key).displayName
    }

    private var vendors: [AIModelVendor] {
        AIModelCatalog.vendorGroups(for: allModels)
    }

    private var partitioned: AIModelCatalog.PartitionedModels {
        AIModelCatalog.partitioned(
            models: [selectedModel] + availableModels,
            pinnedModels: pinnedModels,
            recommendedModels: recommendedModels,
            providerKind: providerKind,
            vendorKey: selectedVendorKey,
            filter: modelFilter,
            query: searchText
        )
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        let showsBrandIcons = vendors.filter { $0.brandKind != nil }.count >= 2
        let showsVendorFilter = vendors.count >= 2

        NavigationStack {
            List {
                // Native Segmented Filter Control
                Section {
                    Picker(String(localized: "Filter", bundle: .module), selection: $modelFilter) {
                        ForEach(AIModelFilter.allCases) { filter in
                            Text(filter.localizedTitle).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !trimmedQuery.isEmpty, !allModels.contains(where: { $0.caseInsensitiveCompare(trimmedQuery) == .orderedSame }) {
                    Section {
                        Button {
                            selectAndDismiss(trimmedQuery)
                        } label: {
                            Label(
                                String(localized: "Use custom model \"\(trimmedQuery)\"", bundle: .module),
                                systemImage: "plus.circle.fill"
                            )
                            .font(.callout.monospaced())
                        }
                    }
                }

                if partitioned.isEmpty {
                    Section {
                        ContentUnavailableView.search(text: trimmedQuery)
                            .listRowBackground(Color.clear)
                    }
                } else {
                    if !partitioned.pinned.isEmpty {
                        Section(String(localized: "Pinned", bundle: .module)) {
                            ForEach(partitioned.pinned) { info in
                                modelRow(info, showsVendorAvatar: showsBrandIcons)
                            }
                        }
                    }

                    if !partitioned.others.isEmpty {
                        Section {
                            ForEach(partitioned.others) { info in
                                modelRow(info, showsVendorAvatar: showsBrandIcons)
                            }
                        } header: {
                            HStack {
                                Text("\(providerName) · \(partitioned.others.count)")
                                Spacer()
                                if let key = selectedVendorKey,
                                   let vendor = vendors.first(where: { $0.key == key })
                                {
                                    Button {
                                        selectedVendorKey = nil
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(vendor.displayName)
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(theme.accentColor)
                                        .textCase(nil)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Search or enter custom model ID", bundle: .module))
            )
            .navigationTitle(String(localized: "Select Model", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close", bundle: .module)) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if showsVendorFilter {
                        Menu {
                            vendorMenuItems
                        } label: {
                            Image(systemName: selectedVendorKey == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        }
                        .accessibilityLabel(String(localized: "Filter by Vendor", bundle: .module))
                    }
                    if onRefreshModels != nil {
                        Button {
                            Task { await refresh() }
                        } label: {
                            if isRefreshing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(isRefreshing)
                        .accessibilityLabel(String(localized: "Refresh Models", bundle: .module))
                    }
                }
            }
        }
        .tint(theme.accentColor)
        .onChange(of: modelFilter) { _, _ in
            AssistantHaptics.play(.selection, strength: hapticStrength)
        }
        .onChange(of: selectedVendorKey) { _, _ in
            AssistantHaptics.play(.selection, strength: hapticStrength)
        }
    }

    private func modelRow(_ info: AIModelDisplayInfo, showsVendorAvatar: Bool) -> some View {
        Button {
            selectAndDismiss(info.id)
        } label: {
            AIModelRowContent(
                info: info,
                showsVendorAvatar: showsVendorAvatar,
                isSelected: info.id == selectedModel
            ) {
                togglePin(info.id)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading) {
            Button {
                togglePin(info.id)
            } label: {
                Label(
                    info.isPinned
                        ? String(localized: "Unpin", bundle: .module)
                        : String(localized: "Pin", bundle: .module),
                    systemImage: info.isPinned ? "star.slash" : "star.fill"
                )
            }
            .tint(.orange)
        }
    }

    @ViewBuilder
    private var vendorMenuItems: some View {
        Button {
            selectedVendorKey = nil
        } label: {
            if selectedVendorKey == nil {
                Label(String(localized: "All Vendors", bundle: .module), systemImage: "checkmark")
            } else {
                Text(String(localized: "All Vendors", bundle: .module))
            }
        }
        Divider()
        ForEach(vendors) { vendor in
            Button {
                selectedVendorKey = vendor.key
            } label: {
                if selectedVendorKey == vendor.key {
                    Label(vendor.displayName, systemImage: "checkmark")
                } else {
                    Text(vendor.displayName)
                }
            }
        }
    }

    private func togglePin(_ modelID: String) {
        AssistantHaptics.play(.lightTap, strength: hapticStrength)
        if let idx = pinnedModels.firstIndex(where: { $0.caseInsensitiveCompare(modelID) == .orderedSame }) {
            pinnedModels.remove(at: idx)
        } else {
            pinnedModels.insert(modelID, at: 0)
        }
    }

    private func selectAndDismiss(_ modelID: String) {
        AssistantHaptics.play(.selection, strength: hapticStrength)
        selectedModel = modelID
        if !availableModels.contains(modelID) {
            availableModels.insert(modelID, at: 0)
        }
        dismiss()
    }

    private func refresh() async {
        guard let onRefreshModels else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let fetched = try await onRefreshModels()
            if !fetched.isEmpty {
                availableModels = fetched
                statusMessage = String(localized: "Fetched \(fetched.count) models", bundle: .module)
            } else {
                statusMessage = String(localized: "Provider returned no models", bundle: .module)
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

// MARK: - In-Chat Model Picker Sheet (Multi-Provider + Capability Filter + Folding + Search)

public struct AssistantIOSModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    @Bindable var assistant: AssistantManager
    let conversationID: UUID
    let onManageProviders: () -> Void

    @State private var searchText = ""
    @State private var selectedVendorKey: String?
    @State private var modelFilter: AIModelFilter = .all
    @State private var expandedProviderIDs: Set<String> = []
    @State private var refreshingProviderID: String?
    @State private var statusMessage: String?

    private static let collapsedModelLimit = 5

    public init(
        assistant: AssistantManager,
        conversationID: UUID,
        onManageProviders: @escaping () -> Void
    ) {
        self.assistant = assistant
        self.conversationID = conversationID
        self.onManageProviders = onManageProviders
    }

    private var activeSelection: AIActiveSelection {
        assistant.effectiveSelection(for: conversationID)
    }

    private var activeCustomProvider: AIProviderConfig? {
        if case let .custom(providerId) = activeSelection {
            return assistant.providerStore.provider(id: providerId)
        }
        return nil
    }

    private var allEnabledModels: [String] {
        AIModelCatalog.deduplicated(
            assistant.providerStore.enabledProviders.flatMap(\.mergedModels)
        )
    }

    private var vendors: [AIModelVendor] {
        AIModelCatalog.vendorGroups(for: allEnabledModels)
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var orderedProviders: [AIProviderConfig] {
        assistant.providerStore.enabledProviders.sorted { a, b in
            let aActive = activeSelection == .custom(providerId: a.id)
            let bActive = activeSelection == .custom(providerId: b.id)
            if aActive != bActive { return aActive }
            return false
        }
    }

    private struct PinnedEntry: Identifiable {
        let provider: AIProviderConfig
        let info: AIModelDisplayInfo
        var id: String { "\(provider.id)::\(info.id)" }
    }

    private var pinnedEntries: [PinnedEntry] {
        orderedProviders.flatMap { provider in
            AIModelCatalog.partitioned(
                models: provider.mergedModels,
                pinnedModels: provider.pinnedModels,
                recommendedModels: provider.kind.recommendedModels,
                providerKind: provider.kind,
                providerName: provider.name,
                vendorKey: selectedVendorKey,
                filter: modelFilter,
                query: searchText
            ).pinned.map { PinnedEntry(provider: provider, info: $0) }
        }
    }

    private var visibleProviderGroups: [(provider: AIProviderConfig, items: [AIModelDisplayInfo])] {
        guard modelFilter != .pinned else { return [] }
        return orderedProviders.compactMap { provider in
            let partitioned = AIModelCatalog.partitioned(
                models: provider.mergedModels,
                pinnedModels: provider.pinnedModels,
                recommendedModels: provider.kind.recommendedModels,
                providerKind: provider.kind,
                providerName: provider.name,
                vendorKey: selectedVendorKey,
                filter: modelFilter,
                query: searchText
            )
            return partitioned.others.isEmpty ? nil : (provider, partitioned.others)
        }
    }

    public var body: some View {
        let showsVendorMenu = vendors.count >= 2
        let providerGroups = visibleProviderGroups
        let appleAvailable = assistant.providerStore.isAppleIntelligenceReady
            || assistant.providerStore.isPrivateCloudComputeReady
        let showsAppleSection = appleAvailable && trimmedQuery.isEmpty && selectedVendorKey == nil && modelFilter == .all
        let hasAnyVisibleModels = !pinnedEntries.isEmpty || !providerGroups.isEmpty || showsAppleSection

        NavigationStack {
            List {
                // Native Segmented Scope Filter
                Section {
                    Picker(String(localized: "Filter", bundle: .module), selection: $modelFilter) {
                        ForEach(AIModelFilter.allCases) { filter in
                            Text(filter.localizedTitle).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !trimmedQuery.isEmpty, let provider = activeCustomProvider,
                   !provider.mergedModels.contains(where: { $0.caseInsensitiveCompare(trimmedQuery) == .orderedSame })
                {
                    Section {
                        Button {
                            assistant.setActiveConversationModel(trimmedQuery, for: provider.id)
                            dismiss()
                        } label: {
                            Label(
                                String(localized: "Use custom model \"\(trimmedQuery)\"", bundle: .module),
                                systemImage: "plus.circle.fill"
                            )
                            .font(.callout.monospaced())
                        }
                    }
                }

                // Cross-provider Pinned Favorites Section
                if !pinnedEntries.isEmpty {
                    Section(String(localized: "Pinned", bundle: .module)) {
                        ForEach(pinnedEntries) { entry in
                            let activeModel = assistant.resolvedProviderConfig(for: conversationID, providerId: entry.provider.id)?.model ?? entry.provider.model
                            let selected = activeSelection == .custom(providerId: entry.provider.id) && activeModel == entry.info.id
                            let subtitle = entry.info.vendorPrefix.map { "\(entry.provider.name) · \($0)" } ?? entry.provider.name

                            Button {
                                AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                                assistant.setActiveConversationModel(entry.info.id, for: entry.provider.id)
                                dismiss()
                            } label: {
                                AIModelRowContent(
                                    info: entry.info,
                                    subtitle: subtitle,
                                    showsVendorAvatar: entry.info.vendor.brandKind != nil,
                                    isSelected: selected
                                ) {
                                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                                    assistant.providerStore.togglePinnedModel(entry.info.id, for: entry.provider.id)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .leading) {
                                Button {
                                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                                    assistant.providerStore.togglePinnedModel(entry.info.id, for: entry.provider.id)
                                } label: {
                                    Label(
                                        String(localized: "Unpin", bundle: .module),
                                        systemImage: "star.slash"
                                    )
                                }
                                .tint(.orange)
                            }
                        }
                    }
                }

                if !hasAnyVisibleModels {
                    Section {
                        if !trimmedQuery.isEmpty {
                            ContentUnavailableView.search(text: trimmedQuery)
                                .listRowBackground(Color.clear)
                        } else {
                            ContentUnavailableView(
                                String(localized: "No matching models", bundle: .module),
                                systemImage: modelFilter.systemImage
                            )
                            .listRowBackground(Color.clear)
                        }
                    }
                }

                if showsAppleSection {
                    Section(String(localized: "Apple Intelligence", bundle: .module)) {
                        Button {
                            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                            assistant.setActiveConversationProvider(.appleIntelligence)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                AIProviderBadgeView(source: .appleIntelligence, badgeSize: .compact, isDimmed: !assistant.providerStore.isAppleIntelligenceReady)
                                Text(String(localized: "On-Device Model", bundle: .module))
                                    .foregroundStyle(assistant.providerStore.isAppleIntelligenceReady ? .primary : .secondary)
                                Spacer()
                                if activeSelection == .appleIntelligence {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(theme.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!assistant.providerStore.isAppleIntelligenceReady)

                        if assistant.providerStore.isPrivateCloudComputeReady {
                            Button {
                                AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                                assistant.setActiveConversationProvider(.applePrivateCloudCompute)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    AssistantIOSFeatureBadge(systemImage: "cloud.fill", tint: .indigo, size: 24)
                                    Text(String(localized: "Private Cloud Compute", bundle: .module))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if activeSelection == .applePrivateCloudCompute {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(theme.accentColor)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Remote Providers (Active expanded, long inactive lists collapsed by default)
                ForEach(providerGroups, id: \.provider.id) { group in
                    let provider = group.provider
                    let items = group.items
                    let isActiveProvider = activeSelection == .custom(providerId: provider.id)
                    let isExpanded = isActiveProvider || !trimmedQuery.isEmpty || expandedProviderIDs.contains(provider.id)
                    let visibleItems = (!isExpanded && items.count > Self.collapsedModelLimit)
                        ? Array(items.prefix(Self.collapsedModelLimit))
                        : items
                    let showsBrandIcons = AIModelCatalog.vendorGroups(for: provider.mergedModels)
                        .filter { $0.brandKind != nil }.count >= 2
                    let activeModel = assistant.resolvedProviderConfig(for: conversationID, providerId: provider.id)?.model ?? provider.model

                    Section {
                        ForEach(visibleItems) { info in
                            let selected = isActiveProvider && activeModel == info.id
                            Button {
                                AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                                assistant.setActiveConversationModel(info.id, for: provider.id)
                                dismiss()
                            } label: {
                                AIModelRowContent(
                                    info: info,
                                    showsVendorAvatar: showsBrandIcons,
                                    isSelected: selected
                                ) {
                                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                                    assistant.providerStore.togglePinnedModel(info.id, for: provider.id)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .leading) {
                                Button {
                                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                                    assistant.providerStore.togglePinnedModel(info.id, for: provider.id)
                                } label: {
                                    Label(
                                        info.isPinned
                                            ? String(localized: "Unpin", bundle: .module)
                                            : String(localized: "Pin", bundle: .module),
                                        systemImage: info.isPinned ? "star.slash" : "star.fill"
                                    )
                                }
                                .tint(.orange)
                            }
                        }

                        if !isExpanded, items.count > Self.collapsedModelLimit {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    expandedProviderIDs.insert(provider.id)
                                }
                            } label: {
                                HStack {
                                    Spacer()
                                    Text(String(localized: "Show all \(items.count) models", bundle: .module))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(theme.accentColor)
                                    Spacer()
                                }
                            }
                        }
                    } header: {
                        HStack(spacing: 6) {
                            AIProviderInlineIcon(config: provider, size: 12)
                            Text("\(provider.name) · \(items.count)")
                            Spacer()
                            Button {
                                Task { await refreshModels(for: provider) }
                            } label: {
                                if refreshingProviderID == provider.id {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(refreshingProviderID != nil)
                            .textCase(nil)
                            .accessibilityLabel(String(localized: "Refresh Models", bundle: .module))
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Search or enter custom model ID", bundle: .module))
            )
            .navigationTitle(String(localized: "Switch Model", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if showsVendorMenu {
                        Menu {
                            Button {
                                selectedVendorKey = nil
                            } label: {
                                if selectedVendorKey == nil {
                                    Label(String(localized: "All Vendors", bundle: .module), systemImage: "checkmark")
                                } else {
                                    Text(String(localized: "All Vendors", bundle: .module))
                                }
                            }
                            Divider()
                            ForEach(vendors) { vendor in
                                Button {
                                    selectedVendorKey = vendor.key
                                } label: {
                                    if selectedVendorKey == vendor.key {
                                        Label(vendor.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(vendor.displayName)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: selectedVendorKey == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        }
                        .accessibilityLabel(String(localized: "Filter by Vendor", bundle: .module))
                    }
                    Button(String(localized: "Manage", bundle: .module)) {
                        dismiss()
                        onManageProviders()
                    }
                }
            }
        }
        .tint(theme.accentColor)
        .assistantHapticStrength(assistant.hapticStrength)
        .onChange(of: modelFilter) { _, _ in
            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
        }
        .onChange(of: selectedVendorKey) { _, _ in
            AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
        }
    }

    private func refreshModels(for provider: AIProviderConfig) async {
        refreshingProviderID = provider.id
        defer { refreshingProviderID = nil }
        do {
            let fetched = try await assistant.providerStore.fetchModels(for: provider)
            if !fetched.isEmpty {
                var updated = provider
                updated.availableModels = fetched
                try? assistant.providerStore.updateProvider(updated, apiKey: nil)
                statusMessage = String(localized: "Fetched \(fetched.count) models", bundle: .module)
            } else {
                statusMessage = String(localized: "Provider returned no models", bundle: .module)
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

// MARK: - iOS Skills Management

public struct AssistantIOSSkillsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager
    var showsDoneButton: Bool
    var onRunSkill: ((AssistantSkill) -> Void)?

    @State private var searchQuery = ""
    @State private var selectedCategoryID: String?
    @State private var showImportSheet = false
    @State private var showFileImporter = false
    @State private var importURL = ""
    @State private var importMarkdown = ""
    @State private var importError: String?
    @State private var isImporting = false

    public init(
        assistant: AssistantManager,
        showsDoneButton: Bool = false,
        onRunSkill: ((AssistantSkill) -> Void)? = nil
    ) {
        self.assistant = assistant
        self.showsDoneButton = showsDoneButton
        self.onRunSkill = onRunSkill
    }

    private var store: AssistantSkillStore { assistant.skillStore }

    private var filteredSkills: [AssistantSkill] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.skills.filter { skill in
            if let selectedCategoryID, skill.category != selectedCategoryID {
                return false
            }
            guard !query.isEmpty else { return true }
            let catName = store.categoryDescriptor(for: skill.category).displayName.lowercased()
            return skill.name.lowercased().contains(query)
                || skill.description.lowercased().contains(query)
                || catName.contains(query)
        }
    }

    public var body: some View {
        List {
            if store.categories.count > 1 {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            categoryChip(
                                String(localized: "All", bundle: .module),
                                icon: "square.grid.2x2",
                                active: selectedCategoryID == nil
                            ) {
                                selectedCategoryID = nil
                            }
                            ForEach(store.categories) { cat in
                                categoryChip(
                                    cat.displayName,
                                    icon: cat.systemImage,
                                    active: selectedCategoryID == cat.id
                                ) {
                                    selectedCategoryID = selectedCategoryID == cat.id ? nil : cat.id
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
            }

            Section {
                ForEach(filteredSkills) { skill in
                    let category = store.categoryDescriptor(for: skill.category)
                    let isPinned = assistant.pinnedSkillIDs.contains(skill.id)

                    NavigationLink {
                        AssistantIOSSkillDetailView(assistant: assistant, skill: skill) { chosen in
                            runSkill(chosen)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: category.systemImage)
                                .font(.body)
                                .foregroundStyle(skill.isEnabled ? theme.accentColor : .secondary)
                                .frame(width: 24)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(skill.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(skill.isEnabled ? .primary : .secondary)
                                    if isPinned {
                                        Text(String(localized: "Pinned", bundle: .module))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(theme.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(theme.accentFill, in: Capsule())
                                    }
                                    if !skill.isBuiltIn {
                                        Text(String(localized: "Custom", bundle: .module))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }
                                Text(skill.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: 4)

                            Toggle("", isOn: Binding(
                                get: { skill.isEnabled },
                                set: { _ in store.toggleEnabled(id: skill.id) }
                            ))
                            .labelsHidden()
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if skill.isEnabled {
                            Button {
                                runSkill(skill)
                            } label: {
                                Label(String(localized: "Run", bundle: .module), systemImage: "play.fill")
                            }
                            .tint(.green)

                            Button {
                                assistant.togglePinnedSkill(skill.id)
                            } label: {
                                Label(
                                    isPinned
                                        ? String(localized: "Unpin", bundle: .module)
                                        : String(localized: "Pin", bundle: .module),
                                    systemImage: isPinned ? "pin.slash" : "pin"
                                )
                            }
                            .tint(.orange)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if !skill.isBuiltIn {
                            Button(String(localized: "Delete", bundle: .module)) {
                                store.deleteSkill(id: skill.id)
                            }
                            .tint(.red)
                        }
                    }
                }
            } header: {
                Text("\(String(localized: "Skills", bundle: .module)) · \(filteredSkills.count)")
            } footer: {
                Text(String(localized: "Enabled skills guide the AI assistant with reusable runbooks. Tap any skill to inspect its instructions or run it immediately.", bundle: .module))
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchQuery, prompt: Text(String(localized: "Search skills…", bundle: .module)))
        .navigationTitle(String(localized: "Skills", bundle: .module))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    importError = nil
                    showImportSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "Import Skill", bundle: .module))
            }
        }
        .sheet(isPresented: $showImportSheet) {
            importSkillSheet
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .text],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let raw = try? String(contentsOf: url, encoding: .utf8) {
                        store.importFromMarkdown(raw)
                    }
                }
                showImportSheet = false
            }
        }
    }

    private func runSkill(_ skill: AssistantSkill) {
        if let onRunSkill {
            onRunSkill(skill)
        } else {
            if !assistant.pinnedSkillIDs.contains(skill.id) {
                assistant.togglePinnedSkill(skill.id)
            }
            assistant.send(skill.effectiveRunPrompt)
        }
        if showsDoneButton {
            dismiss()
        }
    }

    private var importSkillSheet: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Import from GitHub or URL", bundle: .module)) {
                    TextField("https://github.com/user/repo/blob/main/SKILL.md", text: $importURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        Task { await performURLImport() }
                    } label: {
                        if isImporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "Fetch SKILL.md", bundle: .module))
                        }
                    }
                    .disabled(isImporting || importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        showFileImporter = true
                    } label: {
                        Label(String(localized: "Import SKILL.md File…", bundle: .module), systemImage: "doc")
                    }
                }

                Section(String(localized: "Or Paste SKILL.md", bundle: .module)) {
                    TextEditor(text: $importMarkdown)
                        .font(.caption.monospaced())
                        .frame(minHeight: 160)
                    Button(String(localized: "Save Custom Skill", bundle: .module)) {
                        store.importFromMarkdown(importMarkdown)
                        importMarkdown = ""
                        showImportSheet = false
                    }
                    .disabled(importMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let importError {
                    Section {
                        Text(importError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(String(localized: "Import Skill", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) {
                        showImportSheet = false
                    }
                }
            }
        }
    }

    private func categoryChip(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? theme.accentSolid : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func performURLImport() async {
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            _ = try await store.importFromURL(importURL)
            importURL = ""
            showImportSheet = false
        } catch {
            importError = error.localizedDescription
        }
    }
}

// MARK: - Skill Detail View

private struct AssistantIOSSkillDetailView: View {
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager
    let skill: AssistantSkill
    let onRunSkill: (AssistantSkill) -> Void

    private var currentSkill: AssistantSkill {
        assistant.skillStore.skills.first(where: { $0.id == skill.id }) ?? skill
    }

    var body: some View {
        let category = assistant.skillStore.categoryDescriptor(for: currentSkill.category)

        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: category.systemImage)
                        .font(.title3)
                        .foregroundStyle(theme.accentColor)
                        .frame(width: 38, height: 38)
                        .background(theme.accentFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(currentSkill.name)
                            .font(.headline)
                        Text(category.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)

                Text(currentSkill.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if currentSkill.isEnabled {
                    Button {
                        onRunSkill(currentSkill)
                    } label: {
                        Label(String(localized: "Run This Skill Now", bundle: .module), systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!assistant.isReadyToChat)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }

            Section(String(localized: "Status", bundle: .module)) {
                Toggle(String(localized: "Enabled", bundle: .module), isOn: Binding(
                    get: { currentSkill.isEnabled },
                    set: { _ in assistant.skillStore.toggleEnabled(id: currentSkill.id) }
                ))
                Toggle(String(localized: "Pin in Chat", bundle: .module), isOn: Binding(
                    get: { assistant.pinnedSkillIDs.contains(currentSkill.id) },
                    set: { _ in assistant.togglePinnedSkill(currentSkill.id) }
                ))
                .disabled(!currentSkill.isEnabled)
            }

            Section(String(localized: "Runbook Instructions", bundle: .module)) {
                Text(currentSkill.instructions)
                    .font(.caption.monospaced())
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(currentSkill.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
