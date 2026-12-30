//
//  AssistantIOSModelPickers.swift
//  AssistantUI
//
//  Searchable vendor-grouped and multi-provider model picker sheets for iOS/iPadOS.
//

import AssistantKit
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
    import UIKit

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
            _selectedModel = selectedModel
            _availableModels = availableModels
            _pinnedModels = pinnedModels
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
            let models = allModels
            let currentVendors = AIModelCatalog.vendorGroups(for: models)
            let currentPartitioned = AIModelCatalog.partitioned(
                models: [selectedModel] + availableModels,
                pinnedModels: pinnedModels,
                recommendedModels: recommendedModels,
                providerKind: providerKind,
                vendorKey: selectedVendorKey,
                filter: modelFilter,
                query: searchText
            )
            let query = trimmedQuery
            let showsBrandIcons = currentVendors.filter { $0.brandKind != nil }.count >= 2
            let showsVendorFilter = currentVendors.count >= 2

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

                    if !query.isEmpty, !models.contains(where: { $0.caseInsensitiveCompare(query) == .orderedSame }) {
                        Section {
                            Button {
                                selectAndDismiss(query)
                            } label: {
                                Label(
                                    String(localized: "Use custom model \"\(query)\"", bundle: .module),
                                    systemImage: "plus.circle.fill"
                                )
                                .font(.callout.monospaced())
                            }
                        }
                    }

                    if currentPartitioned.isEmpty {
                        Section {
                            ContentUnavailableView.search(text: query)
                                .listRowBackground(Color.clear)
                        }
                    } else {
                        if !currentPartitioned.pinned.isEmpty {
                            Section(String(localized: "Pinned", bundle: .module)) {
                                ForEach(currentPartitioned.pinned) { info in
                                    modelRow(info, showsVendorAvatar: showsBrandIcons)
                                }
                            }
                        }

                        if !currentPartitioned.others.isEmpty {
                            Section {
                                ForEach(currentPartitioned.others) { info in
                                    modelRow(info, showsVendorAvatar: showsBrandIcons)
                                }
                            } header: {
                                HStack {
                                    Text("\(providerName) · \(currentPartitioned.others.count)")
                                    Spacer()
                                    if let key = selectedVendorKey,
                                       let vendor = currentVendors.first(where: { $0.key == key })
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
                                vendorMenuItems(vendors: currentVendors)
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
                .equatable()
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
        private func vendorMenuItems(vendors: [AIModelVendor]) -> some View {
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

        private struct ProviderModelGroup {
            let provider: AIProviderConfig
            let items: [AIModelDisplayInfo]
            let showsBrandIcons: Bool
        }

        private func buildModelListing(
            selection: AIActiveSelection
        ) -> (vendors: [AIModelVendor], pinned: [PinnedEntry], groups: [ProviderModelGroup]) {
            let enabled = assistant.providerStore.enabledProviders
            let ordered = enabled.sorted { a, b in
                let aActive = selection == .custom(providerId: a.id)
                let bActive = selection == .custom(providerId: b.id)
                if aActive != bActive { return aActive }
                return false
            }

            var allModelIDs: [String] = []
            var pinnedList: [PinnedEntry] = []
            var groups: [ProviderModelGroup] = []
            groups.reserveCapacity(ordered.count)

            for provider in ordered {
                let merged = provider.mergedModels
                allModelIDs.append(contentsOf: merged)
                let partitioned = AIModelCatalog.partitioned(
                    models: merged,
                    pinnedModels: provider.pinnedModels,
                    recommendedModels: provider.kind.recommendedModels,
                    providerKind: provider.kind,
                    providerName: provider.name,
                    vendorKey: selectedVendorKey,
                    filter: modelFilter,
                    query: searchText
                )
                for info in partitioned.pinned {
                    pinnedList.append(PinnedEntry(provider: provider, info: info))
                }
                if modelFilter != .pinned, !partitioned.others.isEmpty {
                    let minBrands = provider.kind.category == .cloud ? 2 : 1
                    let showsIcons = AIModelCatalog.vendorGroups(for: merged).filter { $0.brandKind != nil }.count >= minBrands
                    groups.append(ProviderModelGroup(provider: provider, items: partitioned.others, showsBrandIcons: showsIcons))
                }
            }

            let allVendors = AIModelCatalog.vendorGroups(for: AIModelCatalog.deduplicated(allModelIDs))
            return (allVendors, pinnedList, groups)
        }

        public var body: some View {
            let currentSelection = activeSelection
            let listing = buildModelListing(selection: currentSelection)
            let currentVendors = listing.vendors
            let currentPinned = listing.pinned
            let providerGroups = listing.groups
            let query = trimmedQuery
            let showsVendorMenu = currentVendors.count >= 2
            let appleAvailable = assistant.providerStore.isAppleIntelligenceReady
                || assistant.providerStore.isPrivateCloudComputeReady
            let showsAppleSection = appleAvailable && query.isEmpty && selectedVendorKey == nil && modelFilter == .all
            let hasAnyVisibleModels = !currentPinned.isEmpty || !providerGroups.isEmpty || showsAppleSection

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

                    if !query.isEmpty, let provider = activeCustomProvider,
                       !provider.mergedModels.contains(where: { $0.caseInsensitiveCompare(query) == .orderedSame })
                    {
                        Section {
                            Button {
                                assistant.setActiveConversationModel(query, for: provider.id)
                                dismiss()
                            } label: {
                                Label(
                                    String(localized: "Use custom model \"\(query)\"", bundle: .module),
                                    systemImage: "plus.circle.fill"
                                )
                                .font(.callout.monospaced())
                            }
                        }
                    }

                    // Cross-provider Pinned Favorites Section
                    if !currentPinned.isEmpty {
                        pinnedModelsSection(entries: currentPinned, selection: currentSelection)
                    }

                    if !hasAnyVisibleModels {
                        Section {
                            if !query.isEmpty {
                                ContentUnavailableView.search(text: query)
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
                        appleIntelligenceSection(selection: currentSelection)
                    }

                    // Remote Providers (Active expanded, long inactive lists collapsed by default)
                    ForEach(providerGroups, id: \.provider.id) { group in
                        providerGroupSection(group: group, selection: currentSelection, query: query)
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
                            vendorFilterMenu(vendors: currentVendors)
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

        private func pinnedModelsSection(
            entries: [PinnedEntry],
            selection currentSelection: AIActiveSelection
        ) -> some View {
            Section(String(localized: "Pinned", bundle: .module)) {
                ForEach(entries) { entry in
                    let activeModel = assistant.resolvedProviderConfig(for: conversationID, providerId: entry.provider.id)?.model ?? entry.provider.model
                    let selected = currentSelection == .custom(providerId: entry.provider.id) && activeModel == entry.info.id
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
                        .equatable()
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

        private func appleIntelligenceSection(
            selection currentSelection: AIActiveSelection
        ) -> some View {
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
                        if currentSelection == .appleIntelligence {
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
                            if currentSelection == .applePrivateCloudCompute {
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

        @ViewBuilder
        private func providerGroupSection(
            group: ProviderModelGroup,
            selection currentSelection: AIActiveSelection,
            query: String
        ) -> some View {
            let provider = group.provider
            let items = group.items
            let isActiveProvider = currentSelection == .custom(providerId: provider.id)
            let isExpanded = isActiveProvider || !query.isEmpty || expandedProviderIDs.contains(provider.id)
            let visibleItems = (!isExpanded && items.count > Self.collapsedModelLimit)
                ? Array(items.prefix(Self.collapsedModelLimit))
                : items
            let activeModel = assistant.resolvedProviderConfig(for: conversationID, providerId: provider.id)?.model ?? provider.model

            Section {
                ForEach(visibleItems) { info in
                    providerModelRow(
                        info: info,
                        provider: provider,
                        showsBrandIcons: group.showsBrandIcons,
                        isSelected: isActiveProvider && activeModel == info.id
                    )
                }

                if !isExpanded, items.count > Self.collapsedModelLimit {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            _ = expandedProviderIDs.insert(provider.id)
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

        @ViewBuilder
        private func providerModelRow(
            info: AIModelDisplayInfo,
            provider: AIProviderConfig,
            showsBrandIcons: Bool,
            isSelected: Bool
        ) -> some View {
            let pinTitle: String = info.isPinned
                ? String(localized: "Unpin", bundle: .module)
                : String(localized: "Pin", bundle: .module)
            let pinSymbol = info.isPinned ? "star.slash" : "star.fill"

            Button {
                AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                assistant.setActiveConversationModel(info.id, for: provider.id)
                dismiss()
            } label: {
                AIModelRowContent(
                    info: info,
                    showsVendorAvatar: showsBrandIcons,
                    isSelected: isSelected
                ) {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    assistant.providerStore.togglePinnedModel(info.id, for: provider.id)
                }
                .equatable()
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .leading) {
                Button {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    assistant.providerStore.togglePinnedModel(info.id, for: provider.id)
                } label: {
                    Label(pinTitle, systemImage: pinSymbol)
                }
                .tint(.orange)
            }
        }

        private func vendorFilterMenu(vendors currentVendors: [AIModelVendor]) -> some View {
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
            } label: {
                Image(systemName: selectedVendorKey == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel(String(localized: "Filter by Vendor", bundle: .module))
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

#endif
