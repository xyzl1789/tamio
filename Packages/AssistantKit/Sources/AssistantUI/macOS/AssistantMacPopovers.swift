//
//  AssistantMacPopovers.swift
//  AssistantUI
//
//  Apple-native macOS popovers for Provider/Model switching (cross-provider
//  search, non-destructive left-rail preview, hover-revealed pinning, understated
//  capability glyphs), Context Window & Memory controls, and Model Presets.
//

import AssistantKit
import SwiftUI

#if os(macOS)

    // MARK: - Searchable Dual-Pane Provider & Model Popover

    public struct AssistantMacProviderModelPopover: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.assistantTheme) private var theme

        @Bindable var assistant: AssistantManager
        let conversationID: UUID
        let onOpenProvidersSheet: () -> Void

        @State private var inspectedProviderID: String?
        @State private var modelSearch = ""
        @State private var modelFilter: AIModelFilter = .all
        @State private var selectedVendorKey: String?
        @State private var isRefreshing = false
        @State private var refreshStatus: String?
        @State private var refreshTask: Task<Void, Never>?
        @FocusState private var searchFocused: Bool

        public init(
            assistant: AssistantManager,
            conversationID: UUID,
            onOpenProvidersSheet: @escaping () -> Void
        ) {
            self.assistant = assistant
            self.conversationID = conversationID
            self.onOpenProvidersSheet = onOpenProvidersSheet
        }

        private var providerStore: AIProviderStore { assistant.providerStore }
        private var appleReady: Bool { providerStore.isAppleIntelligenceReady }
        private var pccReady: Bool { providerStore.isPrivateCloudComputeReady }

        private var effectiveSelection: AIActiveSelection {
            assistant.effectiveSelection(for: conversationID)
        }

        private var activeCustomProviderID: String? {
            if case let .custom(id) = effectiveSelection { return id }
            return nil
        }

        private var inspectedProvider: AIProviderConfig? {
            let targetID = inspectedProviderID ?? activeCustomProviderID ?? providerStore.enabledProviders.first?.id
            return targetID.flatMap { providerStore.provider(id: $0) }
        }

        private var trimmedSearch: String {
            modelSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private var isSearchingGlobally: Bool {
            !trimmedSearch.isEmpty
        }

        private var hasActiveFilter: Bool {
            modelFilter != .all || selectedVendorKey != nil
        }

        private var activeCapabilities: AssistantModelCapabilities {
            assistant.activeModelCapabilities(for: conversationID)
        }

        public static func formatCompactTokens(_ tokens: Int) -> String {
            AssistantMacContextUsagePopover.formatCompactTokens(tokens)
        }

        public var body: some View {
            let currentInspected = inspectedProvider
            let currentVendors: [AIModelVendor] = currentInspected.map {
                AIModelCatalog.vendorGroups(for: $0.mergedModels)
            } ?? []
            let minBrands = currentInspected.map { $0.kind.category == .cloud ? 2 : 1 } ?? 2
            let showsBrandIcons = currentVendors.filter { $0.brandKind != nil }.count >= minBrands
            let searching = isSearchingGlobally

            VStack(spacing: 0) {
                topSearchBar(
                    inspected: currentInspected,
                    currentVendors: currentVendors,
                    showVendorMenu: showsBrandIcons,
                    isSearching: searching
                )

                Divider()

                if searching {
                    globalSearchResultsView
                        .frame(height: 316)
                } else {
                    dualPaneContent(
                        inspected: currentInspected,
                        vendorGroups: currentVendors,
                        showsBrandIcons: showsBrandIcons
                    )
                    .frame(height: 316)
                }

                Divider()

                footerBar
            }
            .frame(width: 536)
            .tint(theme.accentColor)
            .assistantHapticStrength(assistant.hapticStrength)
            .onAppear {
                inspectedProviderID = activeCustomProviderID ?? providerStore.enabledProviders.first?.id
                Task { @MainActor in
                    searchFocused = true
                }
            }
            .onDisappear {
                refreshTask?.cancel()
                refreshTask = nil
            }
            .onChange(of: inspectedProviderID) { _, _ in
                selectedVendorKey = nil
                modelFilter = .all
                refreshStatus = nil
            }
        }

        // MARK: - Top Search & Filter Bar

        private func topSearchBar(
            inspected: AIProviderConfig?,
            currentVendors: [AIModelVendor],
            showVendorMenu: Bool,
            isSearching: Bool
        ) -> some View {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(
                        "",
                        text: $modelSearch,
                        prompt: Text(String(localized: "Search providers & models…", bundle: .module))
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)

                    if !modelSearch.isEmpty {
                        Button {
                            modelSearch = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                if !isSearching, inspected != nil {
                    Menu {
                        Section(String(localized: "Filter", bundle: .module)) {
                            ForEach(AIModelFilter.allCases) { filter in
                                Button {
                                    modelFilter = filter
                                } label: {
                                    Label(
                                        filter.localizedTitle,
                                        systemImage: modelFilter == filter ? "checkmark" : filter.systemImage
                                    )
                                }
                            }
                        }

                        if showVendorMenu {
                            Section(String(localized: "All Vendors", bundle: .module)) {
                                Button {
                                    selectedVendorKey = nil
                                } label: {
                                    if selectedVendorKey == nil {
                                        Label(String(localized: "All Vendors", bundle: .module), systemImage: "checkmark")
                                    } else {
                                        Text(String(localized: "All Vendors", bundle: .module))
                                    }
                                }
                                ForEach(currentVendors) { vendor in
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
                        }

                        if hasActiveFilter {
                            Divider()
                            Button(String(localized: "Reset Filters", bundle: .module)) {
                                modelFilter = .all
                                selectedVendorKey = nil
                            }
                        }
                    } label: {
                        Image(systemName: hasActiveFilter
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(hasActiveFilter ? theme.accentColor : Color.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(hasActiveFilter ? theme.accentColor : .secondary)
                    .fixedSize()
                    .help(String(localized: "Filter", bundle: .module))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }

        // MARK: - Dual Pane View

        private func dualPaneContent(
            inspected: AIProviderConfig?,
            vendorGroups: [AIModelVendor],
            showsBrandIcons: Bool
        ) -> some View {
            HStack(spacing: 0) {
                leftProviderRail(inspectedID: inspected?.id)
                    .frame(width: 224)

                Divider()

                rightModelPane(
                    provider: inspected,
                    vendorGroups: vendorGroups,
                    showsBrandIcons: showsBrandIcons
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }

        private func leftProviderRail(inspectedID: String?) -> some View {
            let enabledProviders = providerStore.enabledProviders
            let selection = effectiveSelection
            return ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if appleReady || pccReady {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "On-Device", bundle: .module))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 8)
                                .padding(.bottom, 2)

                            if appleReady {
                                PopoverRailProviderRow(
                                    title: String(localized: "Apple Intelligence", bundle: .module),
                                    source: .appleIntelligence,
                                    count: nil,
                                    isActive: selection == .appleIntelligence,
                                    isInspecting: false
                                ) {
                                    assistant.setActiveConversationProvider(.appleIntelligence)
                                    dismiss()
                                }
                            }
                            if pccReady {
                                PopoverRailProviderRow(
                                    title: String(localized: "Apple Intelligence (PCC)", bundle: .module),
                                    source: .appleIntelligence,
                                    count: nil,
                                    isActive: selection == .applePrivateCloudCompute,
                                    isInspecting: false
                                ) {
                                    assistant.setActiveConversationProvider(.applePrivateCloudCompute)
                                    dismiss()
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Providers", bundle: .module))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)

                        if enabledProviders.isEmpty {
                            Text(String(localized: "No remote providers configured yet.", bundle: .module))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(enabledProviders) { provider in
                                PopoverRailProviderRow(
                                    title: provider.name,
                                    source: .from(provider: provider),
                                    count: provider.mergedModels.count,
                                    isActive: selection == .custom(providerId: provider.id),
                                    isInspecting: inspectedID == provider.id
                                ) {
                                    inspectedProviderID = provider.id
                                }
                            }
                        }
                    }
                }
                .padding(8)
            }
            .background(Color.primary.opacity(0.02))
        }

        @ViewBuilder
        private func rightModelPane(
            provider: AIProviderConfig?,
            vendorGroups: [AIModelVendor],
            showsBrandIcons: Bool
        ) -> some View {
            if let provider {
                let partitioned = AIModelCatalog.partitioned(
                    models: provider.mergedModels,
                    pinnedModels: provider.pinnedModels,
                    recommendedModels: provider.kind.recommendedModels,
                    providerKind: provider.kind,
                    vendorKey: selectedVendorKey,
                    filter: modelFilter
                )
                let isProviderActive = effectiveSelection == .custom(providerId: provider.id)
                let activeModel = isProviderActive
                    ? assistant.activeModelLabel(for: conversationID)
                    : provider.model

                VStack(alignment: .leading, spacing: 0) {
                    // Quiet single-line header
                    HStack(spacing: 6) {
                        Text(provider.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)

                        if hasActiveFilter {
                            Button {
                                modelFilter = .all
                                selectedVendorKey = nil
                            } label: {
                                HStack(spacing: 3) {
                                    Text(activeFilterSummary(vendors: vendorGroups))
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                }
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(theme.accentFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 4)

                        if let refreshStatus {
                            Text(refreshStatus)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Button {
                            refreshTask?.cancel()
                            refreshTask = Task { await refreshModels(for: provider) }
                        } label: {
                            if isRefreshing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isRefreshing)
                        .help(String(localized: "Refresh Models", bundle: .module))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider()

                    if partitioned.isEmpty {
                        VStack(spacing: 6) {
                            Text(String(localized: "No matching models", bundle: .module))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if hasActiveFilter {
                                Button(String(localized: "Reset Filters", bundle: .module)) {
                                    modelFilter = .all
                                    selectedVendorKey = nil
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                if !partitioned.pinned.isEmpty {
                                    sectionCaption(String(localized: "Pinned", bundle: .module))
                                    ForEach(partitioned.pinned) { info in
                                        popoverModelButton(
                                            info: info,
                                            provider: provider,
                                            showsVendorAvatar: showsBrandIcons,
                                            isCurrent: isProviderActive && activeModel == info.id
                                        )
                                    }
                                }

                                if !partitioned.others.isEmpty {
                                    if !partitioned.pinned.isEmpty {
                                        sectionCaption(String(localized: "All Models", bundle: .module))
                                            .padding(.top, 6)
                                    }
                                    ForEach(partitioned.others) { info in
                                        popoverModelButton(
                                            info: info,
                                            provider: provider,
                                            showsVendorAvatar: showsBrandIcons,
                                            isCurrent: isProviderActive && activeModel == info.id
                                        )
                                    }
                                }
                            }
                            .padding(6)
                        }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Text(String(localized: "No remote providers configured yet.", bundle: .module))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button(String(localized: "Add Provider", bundle: .module)) {
                        dismiss()
                        onOpenProvidersSheet()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }

        private func activeFilterSummary(vendors: [AIModelVendor]) -> String {
            var parts: [String] = []
            if modelFilter != .all {
                parts.append(modelFilter.localizedTitle)
            }
            if let key = selectedVendorKey,
               let vendor = vendors.first(where: { $0.key == key })
            {
                parts.append(vendor.displayName)
            }
            return parts.joined(separator: " · ")
        }

        // MARK: - Cross-Provider Search Results

        private var globalSearchResultsView: some View {
            let groupedResults: [(provider: AIProviderConfig, models: [AIModelDisplayInfo])] = providerStore.enabledProviders.compactMap { provider in
                let partitioned = AIModelCatalog.partitioned(
                    models: provider.mergedModels,
                    pinnedModels: provider.pinnedModels,
                    recommendedModels: provider.kind.recommendedModels,
                    providerKind: provider.kind,
                    providerName: provider.name,
                    query: trimmedSearch
                )
                let items = partitioned.all
                return items.isEmpty ? nil : (provider, items)
            }

            let targetCustomProvider = inspectedProvider ?? providerStore.enabledProviders.first
            let exactMatchExists = groupedResults.contains { group in
                group.models.contains { $0.id.caseInsensitiveCompare(trimmedSearch) == .orderedSame }
            }

            return ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let target = targetCustomProvider, !exactMatchExists {
                        Button {
                            assistant.setActiveConversationModel(trimmedSearch, for: target.id)
                            dismiss()
                        } label: {
                            Label(
                                String(localized: "Use custom model \"\(trimmedSearch)\" on \(target.name)", bundle: .module),
                                systemImage: "plus.circle"
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.accentFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    if groupedResults.isEmpty {
                        ContentUnavailableView.search(text: trimmedSearch)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(groupedResults, id: \.provider.id) { group in
                            let minBrands = group.provider.kind.category == .cloud ? 2 : 1
                            let showsBrandIcons = AIModelCatalog.vendorGroups(for: group.provider.mergedModels)
                                .filter { $0.brandKind != nil }.count >= minBrands
                            HStack(spacing: 6) {
                                AIProviderInlineIcon(config: group.provider, size: 12)
                                Text(group.provider.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                            .padding(.bottom, 2)

                            let activeModel = effectiveSelection == .custom(providerId: group.provider.id)
                                ? assistant.activeModelLabel(for: conversationID)
                                : group.provider.model
                            ForEach(group.models) { info in
                                popoverModelButton(
                                    info: info,
                                    provider: group.provider,
                                    showsVendorAvatar: showsBrandIcons,
                                    isCurrent: effectiveSelection == .custom(providerId: group.provider.id) && activeModel == info.id
                                )
                            }
                        }
                    }
                }
                .padding(8)
            }
        }

        // MARK: - Footer

        private var footerBar: some View {
            HStack(spacing: 8) {
                footerLeadingStatus
                Spacer(minLength: 8)
                Button {
                    dismiss()
                    onOpenProvidersSheet()
                } label: {
                    HStack(spacing: 4) {
                        Text(String(localized: "Manage AI Providers…", bundle: .module))
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }

        @ViewBuilder
        private var footerLeadingStatus: some View {
            switch effectiveSelection {
            case .appleIntelligence:
                Text(String(localized: "Apple Intelligence · On-Device", bundle: .module))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            case .applePrivateCloudCompute:
                Text(String(localized: "Apple Intelligence · PCC", bundle: .module))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            case .custom:
                HStack(spacing: 6) {
                    AIModelCapabilityGlyphs(capabilities: activeCapabilities)
                    let summary = AIModelCapabilityGlyphs.summaryText(for: activeCapabilities)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }

        private func sectionCaption(_ title: String) -> some View {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
        }

        private func popoverModelButton(
            info: AIModelDisplayInfo,
            provider: AIProviderConfig,
            showsVendorAvatar: Bool,
            isCurrent: Bool
        ) -> some View {
            PopoverSelectableModelRow(
                info: info,
                showsVendorAvatar: showsVendorAvatar,
                isSelected: isCurrent,
                onSelect: {
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    assistant.setActiveConversationModel(info.id, for: provider.id)
                    dismiss()
                },
                onTogglePin: {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    providerStore.togglePinnedModel(info.id, for: provider.id)
                }
            )
        }

        private func refreshModels(for provider: AIProviderConfig) async {
            let targetID = provider.id
            isRefreshing = true
            defer { isRefreshing = false }
            do {
                let fetched = try await providerStore.fetchModels(for: provider)
                guard !Task.isCancelled, inspectedProviderID == targetID else { return }
                refreshStatus = fetched.isEmpty
                    ? String(localized: "Provider returned no models", bundle: .module)
                    : String(localized: "Fetched \(fetched.count) models", bundle: .module)
            } catch {
                guard !Task.isCancelled, inspectedProviderID == targetID else { return }
                refreshStatus = error.localizedDescription
            }
        }
    }

    private struct PopoverRailProviderRow: View {
        @Environment(\.assistantTheme) private var theme
        let title: String
        let source: AIProviderIconSource
        let count: Int?
        let isActive: Bool
        let isInspecting: Bool
        let action: () -> Void

        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    AIProviderBadgeView(source: source, size: 20)

                    Text(title)
                        .font(.system(size: 12.5, weight: isInspecting ? .semibold : .regular))
                        .foregroundStyle(isInspecting ? theme.accentColor : .primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let count {
                        Text("\(count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    if isActive {
                        Circle()
                            .fill(AssistantTheme.successColor)
                            .frame(width: 6, height: 6)
                            .help(String(localized: "Active", bundle: .module))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    isInspecting
                        ? theme.accentFill
                        : (isHovered ? Color.primary.opacity(0.05) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }

    private struct PopoverSelectableModelRow: View {
        @Environment(\.assistantTheme) private var theme
        let info: AIModelDisplayInfo
        let showsVendorAvatar: Bool
        let isSelected: Bool
        let onSelect: () -> Void
        let onTogglePin: (() -> Void)?

        @State private var isHovered = false

        var body: some View {
            Button(action: onSelect) {
                AIModelRowContent(
                    info: info,
                    showsVendorAvatar: showsVendorAvatar,
                    isSelected: isSelected,
                    isHovered: isHovered,
                    onTogglePin: onTogglePin
                )
                .equatable()
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    isSelected
                        ? theme.accentFill
                        : (isHovered ? Color.primary.opacity(0.055) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovered = hovering
            }
        }
    }

    // MARK: - Context Window & Memory Popover

    public struct AssistantMacContextUsagePopover: View {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.assistantTheme) private var theme

        @Bindable var assistant: AssistantManager
        let conversationID: UUID

        public init(assistant: AssistantManager, conversationID: UUID) {
            self.assistant = assistant
            self.conversationID = conversationID
        }

        private var usage: AssistantManager.ContextUsageSnapshot {
            assistant.cachedContextUsage(for: conversationID)
        }

        private var ratio: Double {
            usage.budget > 0 ? min(1.0, max(0.0, Double(usage.usedTokens) / Double(usage.budget))) : 0
        }

        private var tint: Color {
            if ratio >= 0.90 { return AssistantTheme.dangerColor }
            if ratio >= 0.75 { return AssistantTheme.warningColor }
            return theme.accentColor
        }

        private var session: AssistantSession {
            assistant.session(for: conversationID)
        }

        public static func formatCompactTokens(_ count: Int) -> String {
            if count >= 1_000_000 {
                let m = Double(count) / 1_000_000
                return m == floor(m) ? "\(Int(m))M" : String(format: "%.1fM", m)
            }
            if count >= 1000 {
                return "\(Int((Double(count) / 1000).rounded()))K"
            }
            return "\(count)"
        }

        public var body: some View {
            let currentUsage = assistant.cachedContextUsage(for: conversationID)
            let currentRatio: Double = currentUsage.budget > 0
                ? min(1.0, max(0.0, Double(currentUsage.usedTokens) / Double(currentUsage.budget)))
                : 0
            let currentTint: Color = currentRatio >= 0.90
                ? AssistantTheme.dangerColor
                : (currentRatio >= 0.75 ? AssistantTheme.warningColor : theme.accentColor)
            let currentSession = assistant.session(for: conversationID)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.10), lineWidth: 3.5)
                        Circle()
                            .trim(from: 0, to: max(0.02, currentRatio))
                            .stroke(currentTint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((currentRatio * 100).rounded()))%")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(String(localized: "Context Window", bundle: .module))
                                .font(.system(size: 13, weight: .semibold))
                            if currentUsage.isCompacted {
                                Text(String(localized: "Compacted", bundle: .module))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(theme.accentFill, in: Capsule())
                            }
                        }
                        Text(String(localized: "Estimated \(Self.formatCompactTokens(currentUsage.usedTokens)) tokens of \(Self.formatCompactTokens(currentUsage.budget)) budget", bundle: .module))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if let lastUsage = currentSession.lastTokenUsage {
                            let summary = lastUsage.compactSummaryText
                            if !summary.isEmpty {
                                Text(String(localized: "Last turn: \(summary)", bundle: .module))
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(lastUsage.cachedTokens > 0 ? theme.accentColor : .secondary)
                            }
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    AssistantCapsLabel(String(localized: "Token Budget", bundle: .module))
                    HStack(spacing: 4) {
                        ForEach(assistant.configuration.contextTokenBudgetPresets, id: \.self) { preset in
                            let selected = assistant.contextTokenBudget == preset
                            Button {
                                assistant.contextTokenBudget = preset
                            } label: {
                                Text(Self.formatCompactTokens(preset))
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(
                                        selected ? theme.accentSolid : theme.secondarySurfaceColor,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Toggle(String(localized: "Auto-Compact Long Context", bundle: .module), isOn: $assistant.autoCompactContextEnabled)
                        .font(.system(size: 13))
                    Toggle(String(localized: "Cross-Session Memory", bundle: .module), isOn: $assistant.crossSessionMemoryEnabled)
                        .font(.system(size: 13))
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        dismiss()
                        currentSession.compactContextNow()
                    } label: {
                        Label(String(localized: "Compact In-Place", bundle: .module), systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentSession.isStreaming || currentSession.isCompactingContext || currentSession.messages.count < 10)

                    Spacer()

                    Button {
                        dismiss()
                        assistant.compressConversation(conversationID)
                    } label: {
                        Text(String(localized: "New Compressed Chat", bundle: .module))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentSession.isStreaming || currentSession.messages.isEmpty)
                }
            }
            .padding(14)
            .frame(width: 340)
            .tint(theme.accentColor)
            .onAppear {
                assistant.scheduleContextUsageRefresh(for: conversationID)
            }
        }
    }

    // MARK: - Searchable Model Presets Popover

    public struct AssistantMacModelPresetsPopover: View {
        @Environment(\.assistantTheme) private var theme

        public let models: [String]
        public let recommended: Set<String>
        @Binding public var selectedModel: String
        public let onSelect: () -> Void

        @State private var search = ""

        public init(
            models: [String],
            recommended: Set<String>,
            selectedModel: Binding<String>,
            onSelect: @escaping () -> Void
        ) {
            self.models = models
            self.recommended = recommended
            _selectedModel = selectedModel
            self.onSelect = onSelect
        }

        private var partitioned: AIModelCatalog.PartitionedModels {
            AIModelCatalog.partitioned(
                models: models,
                pinnedModels: [],
                recommendedModels: Array(recommended),
                providerKind: nil,
                query: search
            )
        }

        public var body: some View {
            let items = partitioned.all
            let showsBrandIcons = AIModelCatalog.vendorGroups(for: models).filter { $0.brandKind != nil }.count >= 2
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(String(localized: "Select Model", bundle: .module))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(items.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        "",
                        text: $search,
                        prompt: Text(String(localized: "Filter models…", bundle: .module))
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(items) { info in
                            PopoverSelectableModelRow(
                                info: info,
                                showsVendorAvatar: showsBrandIcons,
                                isSelected: selectedModel == info.id,
                                onSelect: {
                                    selectedModel = info.id
                                    onSelect()
                                },
                                onTogglePin: nil
                            )
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(12)
            .frame(width: 330)
            .tint(theme.accentColor)
        }
    }
#endif
