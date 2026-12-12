//
//  AssistantMacProvidersSheet.swift
//  AssistantUI
//
//  Apple-native macOS NavigationSplitView + grouped Form sheet for configuring
//  Apple Intelligence (On-Device & PCC), two-step remote AI provider setup
//  (one-screen categorized 2-column preset gallery -> streamlined native Form
//  with live endpoint preview & embedded searchable/pinnable model list), and
//  Assistant preferences + MCP servers.
//

import AssistantKit
import SwiftUI

#if os(macOS)

public struct AssistantMacProvidersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme
    @Bindable var assistant: AssistantManager

    private enum Selection: Hashable {
        case appleIntelligence
        case provider(String)
        case addNew
        case preferences
    }

    private enum AddStep: Equatable {
        case choosePreset
        case configure
    }

    private struct ExchangeSheetContext: Identifiable {
        let id = UUID()
        let mode: AssistantConfigExchangeSheet.Mode
        let scopedProviderID: String?
    }

    @State private var selection: Selection? = .appleIntelligence
    @State private var addStep: AddStep = .choosePreset
    @State private var presetSearch = ""
    @State private var hoveredPresetKind: AIProviderKind?
    @State private var hoveredModelID: String?

    @State private var kind: AIProviderKind = .anthropic
    @State private var name = ""
    @State private var baseURL = ""
    @State private var appendV1Suffix = true
    @State private var wireFormatOverride: AIWireFormat?
    @State private var model = ""
    @State private var apiKey = ""
    @State private var showAPIKey = false
    @State private var customUserAgent = ""
    @State private var customIcon: AIProviderCustomIcon?
    @State private var headerRows: [AIProviderHeaderRow] = []
    @State private var additionalBodyJSON = ""
    @State private var temperatureText = ""
    @State private var maxOutputTokensText = ""
    @State private var preservedCapabilitiesOverride: AssistantModelCapabilities?
    @State private var preservedCustomBackendID: String?
    @State private var isEnabled = true
    @State private var discoveredModels: [String] = []
    @State private var pinnedModels: [String] = []
    @State private var advancedExpanded = false

    @State private var modelSearch = ""
    @State private var modelFilter: AIModelFilter = .all
    @State private var selectedVendorKey: String?

    private struct MCPEditorContext: Identifiable {
        let id = UUID()
        let server: AssistantMCPServerConfig?
    }

    @State private var showIconPicker = false
    @State private var exchangeContext: ExchangeSheetContext?
    @State private var mcpEditorContext: MCPEditorContext?
    @State private var showTemplatesSheet = false
    @State private var isTesting = false
    @State private var isFetchingModels = false
    @State private var testResult: AIProviderTestResult?
    @State private var fetchMessage: String?
    @State private var fetchError: String?
    @State private var saveError: String?

    @State private var newMCPName = ""
    @State private var newMCPEndpoint = ""

    public init(assistant: AssistantManager) {
        self.assistant = assistant
    }

    private var store: AIProviderStore { assistant.providerStore }
    private var appleStatus: AppleIntelligenceStatus { store.appleIntelligenceStatus }
    private var pccStatus: ApplePrivateCloudComputeStatus { store.privateCloudComputeStatus }

    private var editingProviderID: String? {
        if case let .provider(id) = selection { return id }
        return nil
    }

    private var editingExistingProvider: AIProviderConfig? {
        editingProviderID.flatMap { store.provider(id: $0) }
    }

    private var isInEditorForm: Bool {
        switch selection {
        case .provider:
            return editingExistingProvider != nil
        case .addNew:
            return addStep == .configure
        default:
            return false
        }
    }

    private var baseModelIDs: [String] {
        discoveredModels.isEmpty ? kind.recommendedModels : discoveredModels
    }

    private var allModelIDs: [String] {
        AIModelCatalog.deduplicated([model] + pinnedModels + baseModelIDs)
    }

    private var vendorGroups: [AIModelVendor] {
        AIModelCatalog.vendorGroups(for: allModelIDs)
    }

    private var showsBrandIcons: Bool {
        vendorGroups.filter { $0.brandKind != nil }.count >= 2
    }

    private var hasActiveModelFilter: Bool {
        modelFilter != .all || selectedVendorKey != nil
    }

    private var partitionedModels: AIModelCatalog.PartitionedModels {
        AIModelCatalog.partitioned(
            models: [model] + baseModelIDs,
            pinnedModels: pinnedModels,
            recommendedModels: kind.recommendedModels,
            providerKind: kind,
            vendorKey: selectedVendorKey,
            filter: modelFilter,
            query: modelSearch
        )
    }

    private var additionalBodyParseResult: Result<[String: AssistantJSONValue], AIProviderBodyFieldsJSONCodec.ParseError> {
        AIProviderBodyFieldsJSONCodec.parse(additionalBodyJSON)
    }

    private var canSave: Bool {
        let bodyValid: Bool = if case .success = additionalBodyParseResult { true } else { false }
        return !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && bodyValid
    }

    private var draftConfig: AIProviderConfig {
        let trimmedUA = customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedBodyFields: [String: AssistantJSONValue] = switch additionalBodyParseResult {
        case let .success(fields): fields
        case .failure: [:]
        }
        let resolvedOverride: AIWireFormat? = (wireFormatOverride == kind.wireFormat) ? nil : wireFormatOverride
        return AIProviderConfig(
            id: editingProviderID ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name,
            kind: kind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultBaseURL : baseURL,
            appendV1Suffix: appendV1Suffix,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultModel : model,
            availableModels: discoveredModels.isEmpty ? kind.recommendedModels : discoveredModels,
            pinnedModels: pinnedModels,
            customUserAgent: trimmedUA.isEmpty ? nil : trimmedUA,
            customIcon: customIcon,
            wireFormatOverride: resolvedOverride,
            customHeaders: AIProviderHeaderRow.toDictionary(headerRows),
            additionalBodyFields: parsedBodyFields,
            capabilitiesOverride: preservedCapabilitiesOverride,
            temperature: AIProviderBodyFieldsJSONCodec.parseOptionalDouble(temperatureText, clampedTo: 0.0 ... 2.0),
            maxOutputTokens: AIProviderBodyFieldsJSONCodec.parseOptionalPositiveInt(maxOutputTokensText),
            customBackendID: preservedCustomBackendID,
            isEnabled: isEnabled,
            createdAt: editingExistingProvider?.createdAt ?? Date()
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 230, ideal: 248, max: 272)
            } detail: {
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationSplitViewStyle(.balanced)
            .toolbar(removing: .sidebarToggle)

            Divider()

            unifiedBottomBar
        }
        .frame(width: 840, height: 690)
        .tint(theme.accentColor)
        .assistantHapticStrength(assistant.hapticStrength)
        .onAppear {
            selectInitialItem()
        }
        .task {
            await store.refreshAppleIntelligenceAvailability()
        }
        .onChange(of: selection) { _, next in
            guard let next else { return }
            switch next {
            case let .provider(id):
                if let provider = store.provider(id: id) {
                    loadForEditing(provider)
                }
            case .addNew:
                addStep = .choosePreset
                presetSearch = ""
                resetModelFilters()
            case .appleIntelligence, .preferences:
                break
            }
        }
        .sheet(isPresented: $showIconPicker) {
            AIProviderIconPickerSheet(kind: kind, customIcon: $customIcon)
        }
        .sheet(item: $exchangeContext) { ctx in
            AssistantConfigExchangeSheet(
                assistant: assistant,
                initialMode: ctx.mode,
                scopedProviderID: ctx.scopedProviderID
            )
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
            String(localized: "Error", bundle: .module),
            isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
        ) {
            Button(String(localized: "OK", bundle: .module), role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: - Unified Sheet Bottom Bar

    private var unifiedBottomBar: some View {
        HStack(spacing: 10) {
            Button {
                selection = .addNew
                addStep = .choosePreset
                presetSearch = ""
            } label: {
                Label(String(localized: "Add Provider", bundle: .module), systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            if !assistant.configuration.privacyFootnote.isEmpty {
                Text(assistant.configuration.privacyFootnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 4)
            }

            Spacer(minLength: 10)

            if isInEditorForm {
                Button(String(localized: "Done", bundle: .module)) {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button(editingExistingProvider == nil
                    ? String(localized: "Add Provider", bundle: .module)
                    : String(localized: "Save", bundle: .module))
                {
                    _ = saveProvider(existing: editingExistingProvider)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            } else {
                Button(String(localized: "Done", bundle: .module)) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Native Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section(String(localized: "On-Device", bundle: .module)) {
                sidebarRow(
                    title: String(localized: "Apple Intelligence", bundle: .module),
                    subtitle: appleStatus == .available
                        ? String(localized: "Ready", bundle: .module)
                        : String(localized: "Unavailable", bundle: .module),
                    source: .appleIntelligence,
                    count: nil,
                    statusColor: (store.activeSelection == .appleIntelligence || store.activeSelection == .applePrivateCloudCompute)
                        ? AssistantTheme.successColor
                        : nil,
                    isDimmed: false
                )
                .tag(Selection.appleIntelligence)
            }

            Section(String(localized: "Remote Providers", bundle: .module)) {
                if store.providers.isEmpty {
                    Text(String(localized: "No remote providers configured yet.", bundle: .module))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.providers) { provider in
                        let isActive = store.activeSelection == .custom(providerId: provider.id)
                        let missingKey = !store.hasCredential(for: provider)
                        let dotColor: Color? = isActive
                            ? AssistantTheme.successColor
                            : (missingKey ? .orange : nil)

                        sidebarRow(
                            title: provider.name,
                            subtitle: provider.model,
                            source: .from(provider: provider),
                            count: provider.mergedModels.count,
                            statusColor: dotColor,
                            isDimmed: !provider.isEnabled
                        )
                        .tag(Selection.provider(provider.id))
                        .contextMenu {
                            if !isActive, provider.isEnabled {
                                Button(String(localized: "Set Active", bundle: .module)) {
                                    store.selectActive(.custom(providerId: provider.id))
                                }
                            }
                            Button(String(localized: "Refresh Models", bundle: .module)) {
                                Task {
                                    _ = try? await store.fetchModels(for: provider)
                                    if editingProviderID == provider.id,
                                       let updated = store.provider(id: provider.id)
                                    {
                                        discoveredModels = updated.availableModels
                                    }
                                }
                            }
                            Divider()
                            Button(String(localized: "Delete Provider", bundle: .module), role: .destructive) {
                                store.deleteProvider(id: provider.id)
                                selectInitialItem()
                            }
                        }
                    }
                }
            }

            Section(String(localized: "General", bundle: .module)) {
                HStack(spacing: 9) {
                    AIProviderBadgeView(
                        source: .symbol("slider.horizontal.3", tint: .neutral),
                        badgeSize: .compact
                    )
                    Text(String(localized: "Assistant Preferences", bundle: .module))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .tag(Selection.preferences)
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(
        title: String,
        subtitle: String,
        source: AIProviderIconSource,
        count: Int?,
        statusColor: Color?,
        isDimmed: Bool
    ) -> some View {
        HStack(spacing: 9) {
            AIProviderBadgeView(source: source, badgeSize: .compact, isDimmed: isDimmed)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isDimmed ? .secondary : .primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let count, count > 0 {
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let statusColor {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6.5, height: 6.5)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailPane: some View {
        switch selection ?? .appleIntelligence {
        case .appleIntelligence:
            appleIntelligenceDetail
        case let .provider(id):
            if let provider = store.provider(id: id) {
                providerEditorDetail(existing: provider)
            } else {
                addProviderDetail
            }
        case .addNew:
            addProviderDetail
        case .preferences:
            preferencesDetail
        }
    }

    // MARK: - Apple Intelligence Detail

    private var appleIntelligenceDetail: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AIProviderBadgeView(source: .appleIntelligence, badgeSize: .large)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Apple Intelligence", bundle: .module))
                            .font(.title3.weight(.semibold))
                        Text(String(localized: "Private, zero-configuration local inference powered by Apple Foundation Models.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section(String(localized: "On-Device", bundle: .module)) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Apple Intelligence (On-Device)", bundle: .module))
                            .fontWeight(.medium)
                        Text(appleStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.activeSelection == .appleIntelligence {
                        activeBadge
                    } else {
                        Button(String(localized: "Use On-Device", bundle: .module)) {
                            store.selectActive(.appleIntelligence)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appleStatus != .available)
                    }
                }
            }

            Section(String(localized: "Private Cloud Compute", bundle: .module)) {
                Toggle(String(localized: "Enable Private Cloud Compute", bundle: .module), isOn: Binding(
                    get: { store.privateCloudComputeEnabled },
                    set: { store.privateCloudComputeEnabled = $0 }
                ))

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Apple Intelligence (PCC)", bundle: .module))
                            .fontWeight(.medium)
                        Text(pccStatus.localizedDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.activeSelection == .applePrivateCloudCompute {
                        activeBadge
                    } else {
                        Button(String(localized: "Use Private Cloud Compute", bundle: .module)) {
                            store.selectActive(.applePrivateCloudCompute)
                        }
                        .buttonStyle(.bordered)
                        .disabled(pccStatus != .available || !store.privateCloudComputeEnabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Add Provider (Two-Step Flow)

    @ViewBuilder
    private var addProviderDetail: some View {
        switch addStep {
        case .choosePreset:
            presetGalleryStep
        case .configure:
            providerEditorDetail(existing: nil)
        }
    }

    private func filteredKinds(in category: AIProviderKind.Category) -> [AIProviderKind] {
        let base = AIProviderKind.kinds(in: category)
        let q = presetSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { item in
            let keyHint = item.requiresAPIKey ? "" : "no key local free"
            let haystack = "\(item.displayName) \(item.shortDescription) \(item.protocolBadgeText) \(keyHint)".lowercased()
            return haystack.contains(q)
        }
    }

    private var presetGalleryStep: some View {
        let matchedCategories = AIProviderKind.Category.allCases.filter { !filteredKinds(in: $0).isEmpty }

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(String(localized: "Add Remote Provider", bundle: .module))
                            .font(.title2.weight(.semibold))
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            TextField(
                                "",
                                text: $presetSearch,
                                prompt: Text(String(localized: "Search providers…", bundle: .module))
                            )
                            .labelsHidden()
                            .multilineTextAlignment(.leading)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            if !presetSearch.isEmpty {
                                Button { presetSearch = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .frame(width: 204)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    Text(String(localized: "Choose a provider preset or configure any OpenAI-compatible or Anthropic Messages endpoint.", bundle: .module))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if matchedCategories.isEmpty {
                    ContentUnavailableView.search(text: presetSearch)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                } else {
                    ForEach(matchedCategories) { category in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(category.localizedTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8),
                                ],
                                spacing: 8
                            ) {
                                ForEach(filteredKinds(in: category)) { item in
                                    presetTile(item)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func presetTile(_ item: AIProviderKind) -> some View {
        let isHovered = hoveredPresetKind == item
        return Button {
            beginConfiguringNew(item)
        } label: {
            HStack(spacing: 10) {
                AIProviderBadgeView(kind: item, badgeSize: .compact)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.shortDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if !item.requiresAPIKey {
                    Text(String(localized: "No API Key", bundle: .module))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? Color.secondary : Color.secondary.opacity(0.45))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                isHovered
                    ? Color.primary.opacity(0.08)
                    : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.16 : 0.08), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredPresetKind = hovering ? item : (hoveredPresetKind == item ? nil : hoveredPresetKind)
        }
    }

    // MARK: - Provider Editor (Add Step 2 & Edit Existing)

    private func providerEditorDetail(existing: AIProviderConfig?) -> some View {
        let isActive = existing.map { store.activeSelection == .custom(providerId: $0.id) } ?? false

        return Form {
            // Identity Header Section
            Section {
                HStack(spacing: 12) {
                    Button {
                        showIconPicker = true
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            AIProviderBadgeView(
                                source: AIProviderIconSource.from(kind: kind, customIcon: customIcon),
                                badgeSize: .large
                            )
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white, theme.accentColor)
                                .offset(x: 3, y: 3)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Customize Icon", bundle: .module))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name)
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)
                            if isActive {
                                activeBadge
                            }
                            Text(draftConfig.resolvedWireFormat.displayBadgeText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text(draftConfig.resolvedChatEndpointPreview)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    if existing == nil {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                addStep = .choosePreset
                            }
                        } label: {
                            Label(String(localized: "Change", bundle: .module), systemImage: "chevron.left")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        if !isActive {
                            Button(String(localized: "Set Active", bundle: .module)) {
                                if saveProvider(existing: existing) {
                                    store.selectActive(.custom(providerId: existing!.id))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!isEnabled || !canSave)
                        }

                        Button {
                            exchangeContext = ExchangeSheetContext(mode: .export, scopedProviderID: existing!.id)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(String(localized: "Export Provider Config…", bundle: .module))

                        Button(role: .destructive) {
                            store.deleteProvider(id: existing!.id)
                            selectInitialItem()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(String(localized: "Delete Provider", bundle: .module))
                    }
                }
                .padding(.vertical, 2)
            }

            // Connection & Credentials Section
            Section {
                TextField(String(localized: "Display Name", bundle: .module), text: $name)

                TextField(String(localized: "Base URL", bundle: .module), text: $baseURL)
                    .font(.body.monospaced())

                Toggle(String(localized: "Append /v1 suffix", bundle: .module), isOn: $appendV1Suffix)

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

                HStack(spacing: 8) {
                    let keyLabel = kind.requiresAPIKey
                        ? String(localized: "API Key", bundle: .module)
                        : String(localized: "API Key (optional)", bundle: .module)
                    if showAPIKey {
                        TextField(keyLabel, text: $apiKey)
                            .font(.body.monospaced())
                    } else {
                        SecureField(keyLabel, text: $apiKey)
                            .font(.body.monospaced())
                    }

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showAPIKey
                        ? String(localized: "Hide API Key", bundle: .module)
                        : String(localized: "Show API Key", bundle: .module))
                }

                // Inline connection verification & model fetch status
                HStack(spacing: 10) {
                    Button {
                        runConnectionTest()
                    } label: {
                        if isTesting {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(String(localized: "Testing connection…", bundle: .module))
                            }
                        } else {
                            Label(
                                String(localized: "Test Connection & Fetch Models", bundle: .module),
                                systemImage: "bolt.horizontal"
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isTesting || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    if let result = testResult {
                        HStack(spacing: 5) {
                            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(result.succeeded ? AssistantTheme.successColor : AssistantTheme.dangerColor)
                            Text(result.succeeded ? "\(result.message) (\(result.latencyMs) ms)" : result.message)
                                .font(.caption)
                                .foregroundStyle(result.succeeded ? AssistantTheme.successColor : AssistantTheme.dangerColor)
                                .lineLimit(2)
                        }
                    } else if let fetchError {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(AssistantTheme.dangerColor)
                            Text(fetchError)
                                .font(.caption)
                                .foregroundStyle(AssistantTheme.dangerColor)
                                .lineLimit(2)
                        }
                    } else if let fetchMessage {
                        Text(fetchMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(String(localized: "Endpoint & Credentials", bundle: .module))
            }

            // Embedded Native Models Section
            embeddedModelsSection(existing: existing)

            // Collapsed Advanced Section
            Section {
                DisclosureGroup(String(localized: "Advanced", bundle: .module), isExpanded: $advancedExpanded) {
                    TextField(
                        String(localized: "Custom User-Agent (optional)", bundle: .module),
                        text: $customUserAgent
                    )

                    TextField(
                        String(localized: "Temperature (0.0 – 2.0, optional)", bundle: .module),
                        text: $temperatureText
                    )
                    .font(.body.monospacedDigit())

                    TextField(
                        String(localized: "Max Output Tokens (optional)", bundle: .module),
                        text: $maxOutputTokensText
                    )
                    .font(.body.monospacedDigit())

                    AIProviderCapabilitiesOverrideEditor(
                        override: $preservedCapabilitiesOverride,
                        inferred: AssistantModelCapabilities.inferred(modelID: model, providerKind: kind)
                    )

                    AIProviderCustomHeadersEditor(rows: $headerRows)

                    AIProviderAdditionalBodyEditor(jsonText: $additionalBodyJSON)

                    if existing != nil {
                        Toggle(String(localized: "Enabled", bundle: .module), isOn: $isEnabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func embeddedModelsSection(existing: AIProviderConfig?) -> some View {
        let trimmedQuery = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let exactMatch = allModelIDs.contains { $0.caseInsensitiveCompare(trimmedQuery) == .orderedSame }

        Section {
            // Default Model input (full width for long provider-prefixed IDs)
            TextField(String(localized: "Model ID", bundle: .module), text: $model)
                .font(.body.monospaced())

            // Clean left-aligned inline search + neutral filter menu
            if allModelIDs.count > 4 {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 11.5))
                        TextField(
                            "",
                            text: $modelSearch,
                            prompt: Text(String(localized: "Filter or enter custom model ID…", bundle: .module))
                        )
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        if !modelSearch.isEmpty {
                            Button {
                                modelSearch = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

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
                        if showsBrandIcons {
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
                                ForEach(vendorGroups) { vendor in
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
                        if hasActiveModelFilter {
                            Divider()
                            Button(String(localized: "Reset Filters", bundle: .module)) {
                                resetModelFilters()
                            }
                        }
                    } label: {
                        Image(systemName: hasActiveModelFilter
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(hasActiveModelFilter ? theme.accentColor : Color.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(hasActiveModelFilter ? theme.accentColor : .secondary)
                    .fixedSize()
                    .help(String(localized: "Filter", bundle: .module))
                }
            }

            if !trimmedQuery.isEmpty, !exactMatch {
                Button {
                    addAndSelectCustomModel(trimmedQuery, existing: existing)
                } label: {
                    Label(
                        String(localized: "Use custom model \"\(trimmedQuery)\"", bundle: .module),
                        systemImage: "plus.circle"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accentColor)
                }
                .buttonStyle(.plain)
            }

            // Embedded model list (renders inline when <= 6 items to avoid clipping; scrolls when long)
            if partitionedModels.isEmpty {
                VStack(spacing: 6) {
                    Text(String(localized: "No matching models", bundle: .module))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if hasActiveModelFilter || !modelSearch.isEmpty {
                        Button(String(localized: "Reset Filters", bundle: .module)) {
                            resetModelFilters()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                let totalVisible = partitionedModels.pinned.count + partitionedModels.others.count
                let rows = LazyVStack(alignment: .leading, spacing: 1) {
                    if !partitionedModels.pinned.isEmpty {
                        modelSubheader(String(localized: "Pinned", bundle: .module))
                        ForEach(partitionedModels.pinned) { info in
                            embeddedModelRow(info: info, existing: existing)
                        }
                    }

                    if !partitionedModels.others.isEmpty {
                        if !partitionedModels.pinned.isEmpty {
                            modelSubheader(String(localized: "All Models", bundle: .module))
                                .padding(.top, 6)
                        }
                        ForEach(partitionedModels.others) { info in
                            embeddedModelRow(info: info, existing: existing)
                        }
                    }
                }
                .padding(.vertical, 2)

                if totalVisible > 6 {
                    ScrollView {
                        rows
                    }
                    .frame(height: 224)
                } else {
                    rows
                }
            }
        } header: {
            HStack(spacing: 8) {
                Text(String(localized: "Models", bundle: .module))
                Text("(\(allModelIDs.count))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if !pinnedModels.isEmpty {
                    Label("\(pinnedModels.count)", systemImage: "star.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.orange)
                }
                Button {
                    fetchModels()
                } label: {
                    if isFetchingModels {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .disabled(isFetchingModels || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(String(localized: "Fetch Models", bundle: .module))
            }
        } footer: {
            let caps = preservedCapabilitiesOverride ?? AssistantModelCapabilities.inferred(modelID: model, providerKind: kind)
            let summary = AIModelCapabilityGlyphs.summaryText(for: caps)
            if !summary.isEmpty {
                Text(String(localized: "Selected model capabilities: \(summary)", bundle: .module))
            }
        }
    }

    private func modelSubheader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
    }

    private func embeddedModelRow(
        info: AIModelDisplayInfo,
        existing: AIProviderConfig?
    ) -> some View {
        let isSelected = model.caseInsensitiveCompare(info.id) == .orderedSame
        let isHovered = hoveredModelID == info.id
        return Button {
            model = info.id
        } label: {
            AIModelRowContent(
                info: info,
                showsVendorAvatar: showsBrandIcons,
                isSelected: isSelected,
                isHovered: isHovered
            ) {
                toggleDraftPin(info.id, existing: existing)
            }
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
            hoveredModelID = hovering ? info.id : (hoveredModelID == info.id ? nil : hoveredModelID)
        }
    }

    // MARK: - Preferences Detail

    private var preferencesDetail: some View {
        Form {
            Section(String(localized: "Display & Behavior", bundle: .module)) {
                Toggle(isOn: $assistant.inlineActivityStepsEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Show Activity Steps Inline", bundle: .module))
                        Text(String(localized: "List reasoning steps and tool calls directly inside each reply instead of folding them.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $assistant.pasteLargeTextAsAttachment) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Paste Large Text as File", bundle: .module))
                        Text(String(localized: "Automatically convert long clipboard text into a text attachment instead of crowding the input box.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(String(localized: "Send Shortcut", bundle: .module), selection: $assistant.composerSendBehavior) {
                    ForEach(AssistantComposerSendBehavior.allCases, id: \.self) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    isOn: Binding(
                        get: { assistant.hapticsEnabled },
                        set: { enabled in
                            assistant.hapticsEnabled = enabled
                            if enabled {
                                AssistantHaptics.play(.preview, strength: assistant.hapticStrength)
                            }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Haptic Feedback", bundle: .module))
                        Text(String(localized: "Provide subtle tactile feedback when sending messages, approving tools, or switching models.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if assistant.hapticsEnabled {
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
            }

            Section(String(localized: "Memory & Context", bundle: .module)) {
                Toggle(isOn: $assistant.autoCompactContextEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Auto-Compact Long Context", bundle: .module))
                        Text(String(localized: "Summarize older turns in place automatically as a conversation approaches the token budget.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $assistant.crossSessionMemoryEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Cross-Session Memory", bundle: .module))
                        Text(String(localized: "Include concise summaries from recent conversations as background context.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker(String(localized: "Context Token Budget", bundle: .module), selection: $assistant.contextTokenBudget) {
                    ForEach(assistant.configuration.contextTokenBudgetPresets, id: \.self) { preset in
                        Text(AssistantMacContextUsagePopover.formatCompactTokens(preset)).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(isOn: $assistant.includeDynamicSystemInfo) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Runtime System Prompt", bundle: .module))
                        Text(String(localized: "Include current date and active model in system instructions. Turn off to maximize provider Prompt Caching.", bundle: .module))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                TextEditor(text: $assistant.additionalSystemPrompt)
                    .font(.body)
                    .frame(minHeight: 72, maxHeight: 120)
            } header: {
                Text(String(localized: "Additional System Prompt", bundle: .module))
            } footer: {
                Text(String(localized: "Appended to the system prompt on every conversation (e.g. reply language or formatting preferences).", bundle: .module))
            }

            mcpServersSection

            Section {
                HStack(spacing: 10) {
                    Button {
                        showTemplatesSheet = true
                    } label: {
                        Label(String(localized: "Manage Chat Templates…", bundle: .module), systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        exchangeContext = ExchangeSheetContext(mode: .export, scopedProviderID: nil)
                    } label: {
                        Label(String(localized: "Export Config…", bundle: .module), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        exchangeContext = ExchangeSheetContext(mode: .import, scopedProviderID: nil)
                    } label: {
                        Label(String(localized: "Import Config…", bundle: .module), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                }
            } header: {
                Text(String(localized: "Templates & Configuration Exchange", bundle: .module))
            } footer: {
                Text(String(localized: "Export or import providers, MCP servers, and custom templates as JSON. API keys are omitted by default.", bundle: .module))
            }
        }
        .formStyle(.grouped)
    }

    private var mcpServersSection: some View {
        Section {
            if assistant.mcpService.servers.isEmpty {
                Text(String(localized: "No MCP servers configured yet.", bundle: .module))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(assistant.mcpService.servers) { server in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { server.isEnabled },
                            set: { _ in assistant.mcpService.toggleEnabled(id: server.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(server.name)
                                    .font(.body.weight(.medium))
                                Text(server.transport.shortBadgeText)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                if server.requireApproval {
                                    Image(systemName: "checkmark.shield")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .help(String(localized: "Require Approval Before Tool Calls", bundle: .module))
                                }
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
                            if let err = assistant.mcpService.lastErrors[server.id] {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .lineLimit(2)
                            }
                        }

                        Spacer()

                        Button {
                            mcpEditorContext = MCPEditorContext(server: server)
                        } label: {
                            Image(systemName: "pencil")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Edit MCP Server", bundle: .module))

                        Button {
                            Task { await assistant.mcpService.refreshTools(for: server.id) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            assistant.mcpService.delete(id: server.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("", text: $newMCPName, prompt: Text(String(localized: "Server Name", bundle: .module)))
                    .labelsHidden()
                    .frame(width: 120)
                TextField("", text: $newMCPEndpoint, prompt: Text("https://example.com/mcp"))
                    .labelsHidden()
                Button(String(localized: "Add", bundle: .module)) {
                    let trimmedURL = newMCPEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedURL.isEmpty else { return }
                    let trimmedName = newMCPName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let created = assistant.mcpService.upsert(
                        AssistantMCPServerConfig(
                            name: trimmedName.isEmpty ? "MCP" : trimmedName,
                            endpointURL: trimmedURL
                        )
                    )
                    newMCPName = ""
                    newMCPEndpoint = ""
                    Task { await assistant.mcpService.refreshTools(for: created.id) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newMCPEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    mcpEditorContext = MCPEditorContext(server: nil)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(String(localized: "Add MCP Server", bundle: .module))
            }
        } header: {
            HStack {
                Text(String(localized: "MCP Servers", bundle: .module))
                Spacer()
                if !assistant.mcpService.servers.isEmpty {
                    Button {
                        Task { await assistant.mcpService.refreshAllEnabledServers() }
                    } label: {
                        Label(String(localized: "Refresh", bundle: .module), systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            }
        } footer: {
            Text(String(localized: "Connect external Model Context Protocol servers over HTTP/SSE to extend Agent tools.", bundle: .module))
        }
    }

    private var activeBadge: some View {
        Text(String(localized: "Active", bundle: .module))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(theme.accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(theme.accentFill, in: Capsule())
    }

    // MARK: - Actions

    private func selectInitialItem() {
        switch store.activeSelection {
        case let .custom(id):
            if let provider = store.provider(id: id) {
                selection = .provider(provider.id)
                loadForEditing(provider)
                return
            }
        case .appleIntelligence, .applePrivateCloudCompute:
            if store.isAppleIntelligenceReady || store.isPrivateCloudComputeReady {
                selection = .appleIntelligence
                return
            }
        }
        if let first = store.providers.first {
            selection = .provider(first.id)
            loadForEditing(first)
        } else {
            selection = .addNew
            addStep = .choosePreset
        }
    }

    private func beginConfiguringNew(_ next: AIProviderKind) {
        let oldKind = kind
        kind = next
        if name.isEmpty || name == oldKind.displayName {
            name = next.displayName
        }
        baseURL = next.defaultBaseURL
        appendV1Suffix = next.defaultAppendV1Suffix
        wireFormatOverride = nil
        model = next.defaultModel
        customUserAgent = ""
        customIcon = nil
        headerRows = []
        additionalBodyJSON = ""
        temperatureText = ""
        maxOutputTokensText = ""
        preservedCapabilitiesOverride = nil
        preservedCustomBackendID = nil
        isEnabled = true
        discoveredModels = next.recommendedModels
        pinnedModels = []
        testResult = nil
        fetchMessage = nil
        fetchError = nil
        advancedExpanded = false
        resetModelFilters()
        withAnimation(.snappy(duration: 0.2)) {
            addStep = .configure
        }
    }

    private func resetModelFilters() {
        modelSearch = ""
        modelFilter = .all
        selectedVendorKey = nil
    }

    private func loadForEditing(_ provider: AIProviderConfig) {
        kind = provider.kind
        name = provider.name
        baseURL = provider.baseURL
        appendV1Suffix = provider.appendV1Suffix
        wireFormatOverride = provider.wireFormatOverride
        model = provider.model
        customUserAgent = provider.customUserAgent ?? ""
        customIcon = provider.customIcon
        headerRows = AIProviderHeaderRow.from(provider.customHeaders)
        additionalBodyJSON = AIProviderBodyFieldsJSONCodec.encode(provider.additionalBodyFields)
        temperatureText = AIProviderBodyFieldsJSONCodec.formatOptionalDouble(provider.temperature)
        maxOutputTokensText = AIProviderBodyFieldsJSONCodec.formatOptionalInt(provider.maxOutputTokens)
        preservedCapabilitiesOverride = provider.capabilitiesOverride
        preservedCustomBackendID = provider.customBackendID
        isEnabled = provider.isEnabled
        discoveredModels = provider.availableModels
        pinnedModels = provider.pinnedModels
        apiKey = ""
        showAPIKey = false
        testResult = nil
        fetchMessage = nil
        fetchError = nil
        advancedExpanded = !(provider.customUserAgent ?? "").isEmpty
            || !provider.customHeaders.isEmpty
            || !provider.additionalBodyFields.isEmpty
            || provider.capabilitiesOverride != nil
            || provider.temperature != nil
            || provider.maxOutputTokens != nil
            || !provider.isEnabled
        resetModelFilters()

        let targetID = provider.id
        Task { @MainActor in
            let fetched = await store.apiKeyAsync(for: targetID)
            guard editingProviderID == targetID, apiKey.isEmpty else { return }
            apiKey = fetched ?? ""
        }
    }

    private func toggleDraftPin(_ modelID: String, existing: AIProviderConfig?) {
        AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
        if let idx = pinnedModels.firstIndex(where: { $0.caseInsensitiveCompare(modelID) == .orderedSame }) {
            pinnedModels.remove(at: idx)
        } else {
            pinnedModels.insert(modelID, at: 0)
        }
        if let existing {
            store.togglePinnedModel(modelID, for: existing.id)
        }
    }

    private func addAndSelectCustomModel(_ modelID: String, existing: AIProviderConfig?) {
        model = modelID
        if !discoveredModels.contains(where: { $0.caseInsensitiveCompare(modelID) == .orderedSame }) {
            discoveredModels.insert(modelID, at: 0)
        }
        if let existing {
            store.addCustomModel(modelID, for: existing.id, selectAsDefault: true)
        }
        modelSearch = ""
    }

    @discardableResult
    private func saveProvider(existing: AIProviderConfig?) -> Bool {
        let cfg = draftConfig
        do {
            if existing != nil {
                try store.updateProvider(cfg, apiKey: apiKey)
                selection = .provider(cfg.id)
            } else {
                try store.addProvider(cfg, apiKey: apiKey, makeActive: true)
                selection = .provider(cfg.id)
                if let created = store.provider(id: cfg.id) {
                    loadForEditing(created)
                }
            }
            AssistantHaptics.play(.success, strength: assistant.hapticStrength)
            return true
        } catch {
            saveError = error.localizedDescription
            AssistantHaptics.play(.error, strength: assistant.hapticStrength)
            return false
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testResult = nil
        fetchMessage = nil
        fetchError = nil
        let cfg = draftConfig
        let keyOverride = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let result = await store.testConnection(for: cfg, apiKeyOverride: keyOverride)
            testResult = result
            AssistantHaptics.play(result.succeeded ? .success : .error, strength: assistant.hapticStrength)
            if !result.discoveredModels.isEmpty {
                discoveredModels = result.discoveredModels
                if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let first = result.discoveredModels.first
                {
                    model = first
                }
            }
            isTesting = false
        }
    }

    private func fetchModels() {
        isFetchingModels = true
        fetchError = nil
        fetchMessage = nil
        let cfg = draftConfig
        let keyOverride = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let models = try await store.fetchModels(for: cfg, apiKeyOverride: keyOverride)
                if !models.isEmpty {
                    discoveredModels = models
                    fetchMessage = String(localized: "Fetched \(models.count) models", bundle: .module)
                    if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        model = models[0]
                    }
                } else {
                    fetchMessage = String(localized: "Provider returned no models", bundle: .module)
                }
            } catch {
                fetchError = error.localizedDescription
            }
            isFetchingModels = false
        }
    }
}
#endif
