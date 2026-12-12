//
//  AIProviderAdvancedConfigComponents.swift
//  AssistantUI
//
//  Cross-platform SwiftUI components and codecs for configuring advanced
//  provider protocol options (OpenAI Responses API vs Chat Completions,
//  custom HTTP headers, additional JSON body fields, sampling caps) and
//  importing/exporting `AssistantConfigExchangeBundle` JSON snapshots.
//

import AssistantKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Editable Header Row Model & Codec

public nonisolated struct AIProviderHeaderRow: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var key: String
    public var value: String

    public init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }

    public static func from(_ dictionary: [String: String]) -> [AIProviderHeaderRow] {
        dictionary.keys.sorted().map { k in
            AIProviderHeaderRow(key: k, value: dictionary[k] ?? "")
        }
    }

    public static func toDictionary(_ rows: [AIProviderHeaderRow]) -> [String: String] {
        var result: [String: String] = [:]
        for row in rows {
            let trimmedKey = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            result[trimmedKey] = row.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}

// MARK: - Additional Body JSON & Numeric Field Codecs

public nonisolated enum AIProviderBodyFieldsJSONCodec {
    public nonisolated struct ParseError: LocalizedError, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    public static func encode(_ fields: [String: AssistantJSONValue]) -> String {
        guard !fields.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(AssistantJSONValue.object(fields)),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    public static func parse(_ rawText: String) -> Result<[String: AssistantJSONValue], ParseError> {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .success([:]) }
        guard let data = trimmed.data(using: .utf8) else {
            return .failure(ParseError(String(localized: "Additional body fields must be valid UTF-8 JSON.", bundle: .module)))
        }
        do {
            let decoded = try JSONDecoder().decode(AssistantJSONValue.self, from: data)
            guard case let .object(dict) = decoded else {
                return .failure(ParseError(String(localized: "Must be a JSON object, e.g. {\"reasoning_effort\": \"high\"}.", bundle: .module)))
            }
            return .success(dict)
        } catch {
            return .failure(ParseError(String(localized: "Invalid JSON syntax.", bundle: .module)))
        }
    }

    public static func parseOptionalDouble(_ rawText: String, clampedTo range: ClosedRange<Double>) -> Double? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed) else { return nil }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    public static func parseOptionalPositiveInt(_ rawText: String) -> Int? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    public static func formatOptionalDouble(_ value: Double?) -> String {
        guard let value else { return "" }
        if value.rounded() == value {
            return String(format: "%.1f", value)
        }
        return String(value)
    }

    public static func formatOptionalInt(_ value: Int?) -> String {
        guard let value, value > 0 else { return "" }
        return String(value)
    }
}

// MARK: - Wire Format Display Helpers

public extension AIWireFormat {
    var localizedPickerTitle: String {
        switch self {
        case .openAIChatCompletions:
            return String(localized: "Chat Completions (/chat/completions)", bundle: .module)
        case .openAIResponses:
            return String(localized: "Responses API (/responses)", bundle: .module)
        case .anthropicMessages:
            return String(localized: "Anthropic Messages (/messages)", bundle: .module)
        }
    }
}

// MARK: - Custom HTTP Headers Editor

public struct AIProviderCustomHeadersEditor: View {
    @Binding var rows: [AIProviderHeaderRow]

    public init(rows: Binding<[AIProviderHeaderRow]>) {
        self._rows = rows
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "Custom HTTP Headers", bundle: .module))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button {
                    rows.append(AIProviderHeaderRow())
                } label: {
                    Label(String(localized: "Add Header", bundle: .module), systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                #if os(macOS)
                .buttonStyle(.borderless)
                #else
                .buttonStyle(.borderless)
                #endif
            }

            if rows.isEmpty {
                Text(String(localized: "Optional headers sent on every request (e.g. HTTP-Referer, X-Title, anthropic-beta).", bundle: .module))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($rows) { $row in
                    HStack(spacing: 6) {
                        TextField(
                            String(localized: "Header Name", bundle: .module),
                            text: $row.key
                        )
                        .font(.caption.monospaced())
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 110, maxWidth: 170)
                        #else
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif

                        TextField(
                            String(localized: "Value", bundle: .module),
                            text: $row.value
                        )
                        .font(.caption.monospaced())
                        #if os(macOS)
                        .textFieldStyle(.roundedBorder)
                        #else
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif

                        Button(role: .destructive) {
                            let targetID = row.id
                            rows.removeAll { $0.id == targetID }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Remove Header", bundle: .module))
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Additional Body Fields (JSON) Editor

public struct AIProviderAdditionalBodyEditor: View {
    @Binding var jsonText: String

    public init(jsonText: Binding<String>) {
        self._jsonText = jsonText
    }

    private var parseResult: Result<[String: AssistantJSONValue], AIProviderBodyFieldsJSONCodec.ParseError> {
        AIProviderBodyFieldsJSONCodec.parse(jsonText)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(String(localized: "Additional Body Fields (JSON)", bundle: .module))
                    .font(.subheadline.weight(.medium))
                Spacer()
                switch parseResult {
                case let .success(dict):
                    if !dict.isEmpty {
                        Button(String(localized: "Format", bundle: .module)) {
                            jsonText = AIProviderBodyFieldsJSONCodec.encode(dict)
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)

                        Label(String(localized: "Valid JSON", bundle: .module), systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                    }
                case .failure:
                    Label(String(localized: "Invalid JSON", bundle: .module), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.red)
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $jsonText)
                    .font(.system(.caption, design: .monospaced))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                    .frame(minHeight: 74, maxHeight: 132)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 0.75)
                    )

                if jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("{\"reasoning_effort\": \"high\"}")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }

            if case let .failure(parseError) = parseResult {
                Text(parseError.message)
                    .font(.caption2)
                    .foregroundStyle(.red)
            } else {
                Text(String(localized: "Merged into top-level request payloads (e.g. reasoning_effort, thinking, seed).", bundle: .module))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var borderColor: Color {
        if case .failure = parseResult {
            return .red.opacity(0.6)
        }
        return Color.primary.opacity(0.12)
    }
}

// MARK: - Model Capabilities Override Editor

public struct AIProviderCapabilitiesOverrideEditor: View {
    @Binding var override: AssistantModelCapabilities?
    let inferred: AssistantModelCapabilities

    public init(
        override: Binding<AssistantModelCapabilities?>,
        inferred: AssistantModelCapabilities
    ) {
        self._override = override
        self.inferred = inferred
    }

    private var isCustomEnabled: Binding<Bool> {
        Binding(
            get: { override != nil },
            set: { enabled in
                if enabled {
                    if override == nil {
                        override = inferred
                    }
                } else {
                    override = nil
                }
            }
        )
    }

    private func flagBinding(_ flag: AssistantModelCapabilities) -> Binding<Bool> {
        Binding(
            get: { (override ?? inferred).contains(flag) },
            set: { isOn in
                var current = override ?? inferred
                if isOn {
                    current.insert(flag)
                } else {
                    current.remove(flag)
                }
                override = current
            }
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                String(localized: "Override Model Capabilities", bundle: .module),
                isOn: isCustomEnabled
            )

            if override != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(String(localized: "Vision (Image Input)", bundle: .module), isOn: flagBinding(.visual))
                    Toggle(String(localized: "Audio Input", bundle: .module), isOn: flagBinding(.auditory))
                    Toggle(String(localized: "Tool Calling", bundle: .module), isOn: flagBinding(.tools))
                    Toggle(String(localized: "Reasoning", bundle: .module), isOn: flagBinding(.reasoning))
                    Toggle(String(localized: "Developer System Role", bundle: .module), isOn: flagBinding(.developerRole))
                    Toggle(String(localized: "Preserved Thinking Replay", bundle: .module), isOn: flagBinding(.preservedThinking))
                }
                .font(.caption)
                .padding(.leading, 8)
            } else {
                let summary = AIModelCapabilityGlyphs.summaryText(for: inferred)
                Text(summary.isEmpty
                    ? String(localized: "Automatically inferred from model ID.", bundle: .module)
                    : String(localized: "Auto-inferred: \(summary)", bundle: .module))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Token Usage Formatting Helper

public extension LLMTokenUsage {
    /// Formats token counts compactly (e.g. `1.2K in · 340 out · 820 cached`).
    var compactSummaryText: String {
        var parts: [String] = []
        if promptTokens > 0 {
            parts.append("\(Self.formatCompact(promptTokens)) in")
        }
        if completionTokens > 0 {
            parts.append("\(Self.formatCompact(completionTokens)) out")
        }
        if cachedTokens > 0 {
            if promptTokens > 0 {
                let pct = min(100, Int((Double(cachedTokens) / Double(promptTokens) * 100).rounded()))
                parts.append("\(Self.formatCompact(cachedTokens)) cached (\(pct)%)")
            } else {
                parts.append("\(Self.formatCompact(cachedTokens)) cached")
            }
        }
        return parts.joined(separator: " · ")
    }

    private static func formatCompact(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        return "\(count)"
    }
}

// MARK: - Config Exchange Sheet (Export / Import)

private struct ConfigExchangeJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8)
        {
            text = str
        } else {
            text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

public struct AssistantConfigExchangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    public enum Mode: String, CaseIterable, Identifiable {
        case export
        case `import`

        public var id: String { rawValue }
    }

    let assistant: AssistantManager
    let scopedProviderID: String?

    @State private var mode: Mode
    @State private var includeSecrets = false
    @State private var exportedJSON = ""
    @State private var exportBundle: AssistantConfigExchangeBundle?
    @State private var copiedExport = false
    @State private var showFileExporter = false

    @State private var importJSON = ""
    @State private var replaceExisting = true
    @State private var showFileImporter = false
    @State private var statusBanner: (isError: Bool, message: String)?

    public init(
        assistant: AssistantManager,
        initialMode: Mode = .export,
        scopedProviderID: String? = nil
    ) {
        self.assistant = assistant
        self.scopedProviderID = scopedProviderID
        self._mode = State(initialValue: initialMode)
    }

    private var parsedImportBundle: Result<AssistantConfigExchangeBundle, Error>? {
        let trimmed = importJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Result { try AssistantConfigExchangeBundle.decodeJSONString(trimmed) }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $mode) {
                    Text(String(localized: "Export", bundle: .module)).tag(Mode.export)
                    Text(String(localized: "Import", bundle: .module)).tag(Mode.import)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                if mode == .export {
                    exportTab
                } else {
                    importTab
                }
            }
            .navigationTitle(String(localized: "Config Exchange", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
            }
        }
        .tint(theme.accentColor)
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 460, idealHeight: 520)
        #endif
        .task(id: includeSecrets) {
            await refreshExportPreview()
        }
        .fileExporter(
            isPresented: $showFileExporter,
            document: ConfigExchangeJSONDocument(text: exportedJSON),
            contentType: .json,
            defaultFilename: "assistant-config"
        ) { result in
            if case let .failure(error) = result {
                statusBanner = (true, error.localizedDescription)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url),
                   let text = String(data: data, encoding: .utf8)
                {
                    importJSON = text
                    statusBanner = nil
                }
            case let .failure(error):
                statusBanner = (true, error.localizedDescription)
            }
        }
    }

    private var exportTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                String(localized: "Include API Keys & Sensitive Headers", bundle: .module),
                isOn: $includeSecrets
            )

            Text(includeSecrets
                ? String(localized: "Warning: The exported JSON contains plaintext credentials. Store and share securely.", bundle: .module)
                : String(localized: "API keys and Authorization headers are stripped by default so you can share this config safely.", bundle: .module))
                .font(.caption)
                .foregroundStyle(includeSecrets ? .orange : .secondary)

            if let bundle = exportBundle {
                Text(String(
                    localized: "Includes \(bundle.providers.count) provider(s), \(bundle.mcpServers.count) MCP server(s), and \(bundle.templates.count) custom template(s).",
                    bundle: .module
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(exportedJSON)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
            )

            HStack(spacing: 10) {
                Button {
                    AssistantPasteboard.copy(exportedJSON)
                    AssistantHaptics.play(.success, strength: assistant.hapticStrength)
                    copiedExport = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedExport = false
                    }
                } label: {
                    Label(
                        copiedExport
                            ? String(localized: "Copied", bundle: .module)
                            : String(localized: "Copy JSON", bundle: .module),
                        systemImage: copiedExport ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(exportedJSON.isEmpty)

                Button {
                    showFileExporter = true
                } label: {
                    Label(String(localized: "Save JSON File…", bundle: .module), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .disabled(exportedJSON.isEmpty)

                Spacer()
            }
        }
        .padding(16)
    }

    private var importTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    showFileImporter = true
                } label: {
                    Label(String(localized: "Open JSON File…", bundle: .module), systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Button {
                    if let pasted = readClipboardString(), !pasted.isEmpty {
                        importJSON = pasted
                        statusBanner = nil
                    }
                } label: {
                    Label(String(localized: "Paste", bundle: .module), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)

                Spacer()

                if !importJSON.isEmpty {
                    Button(String(localized: "Clear", bundle: .module)) {
                        importJSON = ""
                        statusBanner = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            TextEditor(text: $importJSON)
                .font(.system(.caption, design: .monospaced))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .padding(6)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                )

            Toggle(
                String(localized: "Update existing items with matching IDs", bundle: .module),
                isOn: $replaceExisting
            )

            if let parsed = parsedImportBundle {
                switch parsed {
                case let .success(bundle):
                    Label(
                        String(
                            localized: "Ready to import \(bundle.providers.count) provider(s), \(bundle.mcpServers.count) MCP server(s), \(bundle.templates.count) template(s).",
                            bundle: .module
                        ),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.green)
                case let .failure(error):
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            if let banner = statusBanner {
                Text(banner.message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(banner.isError ? .red : .green)
            }

            HStack {
                Spacer()
                Button {
                    performImport()
                } label: {
                    Label(String(localized: "Import Configuration", bundle: .module), systemImage: "square.and.arrow.down.on.square")
                }
                .buttonStyle(.borderedProminent)
                .disabled({
                    if case .success = parsedImportBundle { return false }
                    return true
                }())
            }
        }
        .padding(16)
    }

    private func refreshExportPreview() async {
        let providerScope = scopedProviderID.map { Set([$0]) }
        let mcpScope: Set<UUID>? = scopedProviderID == nil ? nil : []
        let templateScope: Set<UUID>? = scopedProviderID == nil ? nil : []
        let bundle = await assistant.exportConfigBundle(
            providerIDs: providerScope,
            mcpServerIDs: mcpScope,
            templateIDs: templateScope,
            includeSecrets: includeSecrets
        )
        exportBundle = bundle
        exportedJSON = (try? bundle.encodeJSONString(pretty: true)) ?? ""
    }

    private func performImport() {
        guard case let .success(bundle) = parsedImportBundle else { return }
        do {
            let summary = try assistant.importConfigBundle(bundle, replaceExisting: replaceExisting)
            AssistantHaptics.play(.success, strength: assistant.hapticStrength)
            statusBanner = (
                false,
                String(
                    localized: "Imported \(summary.totalCount) item(s) successfully.",
                    bundle: .module
                )
            )
            Task { await refreshExportPreview() }
        } catch {
            AssistantHaptics.play(.error, strength: assistant.hapticStrength)
            statusBanner = (true, error.localizedDescription)
        }
    }

    private func readClipboardString() -> String? {
        #if os(macOS)
        NSPasteboard.general.string(forType: .string)
        #elseif canImport(UIKit)
        UIPasteboard.general.string
        #else
        nil
        #endif
    }
}
