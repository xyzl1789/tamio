//
//  UnifiedComposerView.swift
//  AssistantUI
//
//  Unified FlowDown-style composer across macOS & iOS:
//  - Single continuous card container (iOS 26+ Liquid Glass interactive card,
//    macOS frosted/solid card with animated accent focus halo and drop overlay).
//  - Multiline editor on top, `QuickSettingBarView` + pulsing
//    `AssistantSendStopButton` below.
//  - Floats `toolsChangeHintText` 30pt above the card with zero layout shift.
//  - Morphs smoothly in place into `ToolApprovalCardView` when awaiting approval.
//  - Supports file/image import and macOS drag-and-drop.
//

import AssistantKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import PhotosUI
import UIKit
#endif

private struct PendingPDFImport: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let pageCount: Int
    let conversationID: UUID
}

public struct UnifiedComposerView<LeadingSettings: View, ExtraAttachActions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.assistantTheme) private var theme

    @Bindable var assistant: AssistantManager
    let session: AssistantSession
    let placeholder: String
    @Binding var text: String
    @Binding var attachments: [AssistantAttachment]
    var compact: Bool
    var focusBinding: FocusState<Bool>.Binding?
    var autoFocusOnAppear: Bool
    var focusRequestToken: Int
    var zoomNamespace: Namespace.ID?
    let onOpenSkills: (() -> Void)?
    let onTapContext: (() -> Void)?
    let onCustomAttach: (() -> Void)?
    let onDismissKeyboard: (() -> Void)?
    let onFocusChanged: ((Bool) -> Void)?
    let onSend: ((String, [AssistantAttachment]) -> Void)?
    let leadingSettings: () -> LeadingSettings
    let extraAttachActions: () -> ExtraAttachActions

    @State private var showFileImporter = false
    @State private var isDropTargeted = false
    @State private var pendingPDFImport: PendingPDFImport?
    @State private var isProcessingAttachment = false
    @State private var speechController = AssistantSpeechController()
    @FocusState private var internalFocused: Bool
    #if os(macOS)
    @State private var macEditorController = MacComposerEditorController()
    @State private var macEditorFocused = false
    @State private var macHasLiveText = false
    #elseif os(iOS)
    @State private var iosEditorController = IOSComposerEditorController()
    @State private var iosEditorFocused = false
    @State private var showPhotosPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    #endif

    public init(
        assistant: AssistantManager,
        session: AssistantSession,
        placeholder: String? = nil,
        text: Binding<String>,
        attachments: Binding<[AssistantAttachment]>,
        compact: Bool = false,
        focusBinding: FocusState<Bool>.Binding? = nil,
        autoFocusOnAppear: Bool = false,
        focusRequestToken: Int = 0,
        zoomNamespace: Namespace.ID? = nil,
        onOpenSkills: (() -> Void)? = nil,
        onTapContext: (() -> Void)? = nil,
        onCustomAttach: (() -> Void)? = nil,
        onDismissKeyboard: (() -> Void)? = nil,
        onFocusChanged: ((Bool) -> Void)? = nil,
        onSend: ((String, [AssistantAttachment]) -> Void)? = nil,
        @ViewBuilder leadingSettings: @escaping () -> LeadingSettings,
        @ViewBuilder extraAttachActions: @escaping () -> ExtraAttachActions
    ) {
        self.assistant = assistant
        self.session = session
        self.placeholder = placeholder ?? String(localized: "Ask anything…", bundle: .module)
        self._text = text
        self._attachments = attachments
        self.compact = compact
        self.focusBinding = focusBinding
        self.autoFocusOnAppear = autoFocusOnAppear
        self.focusRequestToken = focusRequestToken
        self.zoomNamespace = zoomNamespace
        self.onOpenSkills = onOpenSkills
        self.onTapContext = onTapContext
        self.onCustomAttach = onCustomAttach
        self.onDismissKeyboard = onDismissKeyboard
        self.onFocusChanged = onFocusChanged
        self.onSend = onSend
        self.leadingSettings = leadingSettings
        self.extraAttachActions = extraAttachActions
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasUnsupportedVisualInput: Bool {
        assistant.hasUnsupportedVisualAttachments(attachments, for: session.conversationID)
    }

    private var hasUnsupportedAudioInput: Bool {
        assistant.hasUnsupportedAudioAttachments(attachments, for: session.conversationID)
    }

    private var canSend: Bool {
        guard !hasUnsupportedVisualInput && !hasUnsupportedAudioInput else { return false }
        #if os(macOS)
        return assistant.isReadyToChat && !session.isStreaming && (!trimmedText.isEmpty || macHasLiveText || !attachments.isEmpty)
        #else
        return assistant.isReadyToChat && !session.isStreaming && (!trimmedText.isEmpty || !attachments.isEmpty)
        #endif
    }

    private var effectiveFocus: FocusState<Bool>.Binding {
        focusBinding ?? $internalFocused
    }

    private var isFocused: Bool {
        #if os(macOS)
        macEditorFocused || effectiveFocus.wrappedValue
        #else
        iosEditorFocused
        #endif
    }

    private var showKeyboardDismissButton: Bool {
        #if os(iOS)
        return iosEditorFocused
        #else
        return false
        #endif
    }

    public var body: some View {
        let pendingApproval = session.approvalGate.pendingRequest

        ZStack(alignment: .top) {
            cardContainer {
                if let approval = pendingApproval {
                    ToolApprovalCardView(
                        request: approval,
                        compact: compact
                    ) { decision in
                        session.approvalGate.resolve(approval.id, with: decision)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else {
                    editorContent
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: pendingApproval?.id)
        }
        .overlay(alignment: .top) {
            if let hint = assistant.toolsChangeHintText, !hint.isEmpty, pendingApproval == nil {
                Text(hint)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .offset(y: -30)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: assistant.toolsChangeHintText)
        .onDrop(of: [.fileURL, .plainText, .image, .audio], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.text, .sourceCode, .json, .yaml, .xml, .image, .audio, .pdf, .log, .plainText, .data],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                loadAttachments(from: urls)
            }
        }
        .confirmationDialog(
            String(localized: "Import PDF", bundle: .module),
            isPresented: Binding(
                get: { pendingPDFImport != nil },
                set: { if !$0 { pendingPDFImport = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingPDFImport
        ) { pdf in
            Button(String(localized: "Import as Text", bundle: .module)) {
                importPDFAsText(pdf)
            }
            Button(String(localized: "Convert Pages to Images (\(min(pdf.pageCount, 16)))", bundle: .module)) {
                importPDFAsImages(pdf)
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {
                pendingPDFImport = nil
            }
        } message: { pdf in
            Text(String(localized: "\(pdf.url.lastPathComponent) has \(pdf.pageCount) page(s). Choose whether to extract text or render pages as images.", bundle: .module))
        }
        #if os(iOS)
        .photosPicker(
            isPresented: $showPhotosPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: 4,
            matching: .images
        )
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            selectedPhotoItems = []
            loadPhotosPickerItems(picked)
        }
        #endif
        .onDisappear {
            if speechController.isRecording {
                speechController.stop(commit: false)
            }
        }
    }

    private var editorContent: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            if !attachments.isEmpty {
                AttachmentsBarView(
                    attachments: attachments,
                    zoomNamespace: zoomNamespace
                ) { id in
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    attachments.removeAll { $0.id == id }
                }
            }

            #if os(macOS)
            MacComposerTextView(
                text: $text,
                placeholder: placeholder,
                compact: compact,
                maxLines: compact ? 5 : 7,
                accentColor: theme.accentColor,
                conversationID: session.conversationID,
                requestedFocus: effectiveFocus.wrappedValue,
                sendBehavior: assistant.composerSendBehavior,
                pasteLargeTextAsAttachment: assistant.pasteLargeTextAsAttachment,
                largeTextPasteThreshold: assistant.largeTextPasteThreshold,
                controller: macEditorController,
                onFocusChanged: { focused in
                    macEditorFocused = focused
                    if effectiveFocus.wrappedValue != focused {
                        effectiveFocus.wrappedValue = focused
                    }
                },
                onHasLiveTextChanged: { hasLive in
                    if macHasLiveText != hasLive {
                        macHasLiveText = hasLive
                    }
                },
                onPasteImageData: { rawData in
                    importImageData(rawData, name: String(localized: "Pasted Image", bundle: .module))
                },
                onPasteFileURLs: { urls in
                    loadAttachments(from: urls)
                },
                onPasteLargeText: { pasted in
                    attachments.append(AssistantAttachment.makePastedTextAttachment(pasted))
                },
                onSubmit: submit
            )
            .focused(effectiveFocus)
            .focusEffectDisabled()
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: session.conversationID) { _, _ in
                macHasLiveText = !trimmedText.isEmpty
            }
            .onChange(of: text) { _, next in
                let hasTrimmed = !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if hasTrimmed {
                    if !macHasLiveText { macHasLiveText = true }
                } else if macHasLiveText && !macEditorController.hasLiveNonWhitespaceText {
                    macHasLiveText = false
                }
            }
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.top, attachments.isEmpty ? (compact ? 10 : 12) : 4)
            #else
            IOSComposerTextView(
                text: $text,
                placeholder: placeholder,
                compact: compact,
                hasAttachments: !attachments.isEmpty,
                maxLines: compact ? 5 : 7,
                accentColor: theme.accentColor,
                focusRequestToken: focusRequestToken,
                autoFocusOnAppear: autoFocusOnAppear,
                pasteLargeTextAsAttachment: assistant.pasteLargeTextAsAttachment,
                largeTextPasteThreshold: assistant.largeTextPasteThreshold,
                controller: iosEditorController,
                onFocusChanged: { focused in
                    if iosEditorFocused != focused {
                        iosEditorFocused = focused
                    }
                    let presentingComposerModal = showPhotosPicker || showFileImporter || pendingPDFImport != nil
                    if focused || !presentingComposerModal {
                        onFocusChanged?(focused)
                    }
                },
                onPasteImageData: { rawData in
                    importImageData(rawData, name: String(localized: "Pasted Image", bundle: .module))
                },
                onPasteLargeText: { pasted in
                    attachments.append(AssistantAttachment.makePastedTextAttachment(pasted))
                },
                onSubmit: submit
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif

            if hasUnsupportedVisualInput {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(String(localized: "The selected model does not support image inputs. Switch to a vision-capable model or remove the image.", bundle: .module))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compact ? 11 : 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if hasUnsupportedAudioInput {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(String(localized: "The selected model does not support audio inputs. Switch to an audio-capable model or remove the audio attachment.", bundle: .module))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compact ? 11 : 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isProcessingAttachment {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(String(localized: "Processing attachment…", bundle: .module))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compact ? 11 : 14)
                .transition(.opacity)
            }

            if speechController.isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                    Text(speechController.liveTranscript.isEmpty
                        ? String(localized: "Listening…", bundle: .module)
                        : speechController.liveTranscript)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compact ? 11 : 14)
                .transition(.opacity)
            }

            QuickSettingBarView(
                assistant: assistant,
                conversationID: session.conversationID,
                isStreaming: session.isStreaming,
                canSend: canSend,
                compact: compact,
                onAttachFiles: {
                    if let onCustomAttach {
                        onCustomAttach()
                    } else {
                        showFileImporter = true
                    }
                },
                onPickPhotos: {
                    #if os(iOS)
                    return { showPhotosPicker = true }
                    #else
                    return nil
                    #endif
                }(),
                onOpenSkills: onOpenSkills,
                onTapContext: onTapContext,
                showDismissKeyboard: showKeyboardDismissButton,
                onDismissKeyboard: {
                    #if os(iOS)
                    iosEditorController.dismissKeyboard()
                    iosEditorFocused = false
                    #endif
                    effectiveFocus.wrappedValue = false
                    onDismissKeyboard?()
                },
                showVoiceButton: assistant.configuration.enableVoiceInput,
                isVoiceRecording: speechController.isRecording,
                onToggleVoice: {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    speechController.toggle { spoken in
                        if text.isEmpty {
                            text = spoken
                        } else if text.hasSuffix(" ") || text.hasSuffix("\n") {
                            text += spoken
                        } else {
                            text += " " + spoken
                        }
                    }
                },
                onSend: submit,
                onStop: {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    session.stopGenerating()
                },
                leadingContent: leadingSettings,
                extraAttachContent: extraAttachActions
            )
        }
    }

    @ViewBuilder
    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let radius: CGFloat = compact ? 14 : max(18, theme.composerCornerRadius)
        let hasApproval = session.approvalGate.pendingRequest != nil
        let approvalBorderColor: Color = {
            guard let req = session.approvalGate.pendingRequest else {
                return isDropTargeted ? theme.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
            }
            switch req.risk.level {
            case .readOnly: return Color.green.opacity(0.45)
            case .modify: return Color.orange.opacity(0.55)
            case .destructive: return Color.red.opacity(0.65)
            }
        }()

        #if os(iOS)
        if #available(iOS 26.0, *) {
            content()
                .background {
                    Color.clear
                        .glassEffect(.regular, in: .rect(cornerRadius: radius))
                        .allowsHitTesting(false)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(approvalBorderColor, lineWidth: hasApproval ? 1.0 : 0.5)
                        .allowsHitTesting(false)
                )
        } else {
            content()
                .background(
                    theme.surfaceColor,
                    in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(approvalBorderColor, lineWidth: hasApproval ? 1.0 : 0.5)
                        .allowsHitTesting(false)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.2 : 0.05), radius: 10, y: 3)
        }
        #else
        content()
            .background {
                if hasApproval {
                    AssistantCardBackground(radius: radius, forceSolid: true)
                } else {
                    AssistantCardBackground(radius: radius)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        hasApproval
                            ? approvalBorderColor
                            : (isDropTargeted
                                ? theme.accentColor
                                : (isFocused ? theme.accentColor.opacity(0.45) : Color.clear)),
                        lineWidth: (hasApproval || isDropTargeted) ? 1.4 : (isFocused ? 1.0 : 0)
                    )
            )
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(theme.accentColor.opacity(0.08))
                        .overlay {
                            Label(String(localized: "Drop files or images to attach", bundle: .module), systemImage: "paperclip.badge.ellipsis")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accentColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .shadow(
                color: isFocused
                    ? theme.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : Color.black.opacity(colorScheme == .dark ? 0.18 : 0.04),
                radius: isFocused ? 14 : 8,
                y: 2
            )
            .scaleEffect(isDropTargeted ? 1.01 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isFocused)
            .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isDropTargeted)
        #endif
    }

    private func submit() {
        guard assistant.isReadyToChat, !session.isStreaming, !hasUnsupportedVisualInput, !hasUnsupportedAudioInput else { return }
        if speechController.isRecording {
            speechController.stop(commit: true)
        }
        #if os(macOS)
        let rawText = macEditorController.commitAndReadText() ?? text
        let messageText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !messageText.isEmpty || !attachments.isEmpty else { return }
        let attached = attachments
        macEditorController.clearText()
        macHasLiveText = false
        text = ""
        attachments = []
        #else
        let rawText = iosEditorController.commitAndReadText() ?? text
        let messageText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !messageText.isEmpty || !attachments.isEmpty else { return }
        let attached = attachments
        iosEditorController.clearText()
        iosEditorController.dismissKeyboard()
        iosEditorFocused = false
        text = ""
        attachments = []
        #endif
        AssistantHaptics.play(.impact, strength: assistant.hapticStrength)
        if let onSend {
            onSend(messageText, attached)
        } else {
            session.send(messageText, attachments: attached)
        }
    }

    private func loadAttachments(from urls: [URL]) {
        let targetConversationID = session.conversationID
        var standardURLs: [URL] = []
        for url in urls {
            if url.pathExtension.lowercased() == "pdf",
               let pageCount = AssistantAttachmentBuilder.pdfPageCount(at: url),
               pageCount > 0,
               pendingPDFImport == nil
            {
                pendingPDFImport = PendingPDFImport(url: url, pageCount: pageCount, conversationID: targetConversationID)
            } else {
                standardURLs.append(url)
            }
        }
        guard !standardURLs.isEmpty else { return }
        isProcessingAttachment = true
        Task.detached(priority: .userInitiated) {
            var built: [AssistantAttachment] = []
            for url in standardURLs {
                if let attachment = AssistantAttachmentBuilder.load(from: url) {
                    built.append(attachment)
                }
            }
            await MainActor.run {
                isProcessingAttachment = false
                guard session.conversationID == targetConversationID else { return }
                attachments.append(contentsOf: built)
            }
        }
    }

    private func importImageData(_ rawData: Data, name: String) {
        let targetConversationID = session.conversationID
        isProcessingAttachment = true
        Task.detached(priority: .userInitiated) {
            let built = AssistantAttachmentBuilder.buildImageAttachment(from: rawData, name: name)
            await MainActor.run {
                isProcessingAttachment = false
                guard let built, session.conversationID == targetConversationID else { return }
                attachments.append(built)
            }
        }
    }

    private func importPDFAsText(_ pdf: PendingPDFImport) {
        pendingPDFImport = nil
        let pdfURL = pdf.url
        let targetConversationID = pdf.conversationID
        isProcessingAttachment = true
        Task {
            let built = await AssistantAttachmentBuilder.buildPDFTextAttachmentAsync(from: pdfURL)
            isProcessingAttachment = false
            guard let built, session.conversationID == targetConversationID else { return }
            attachments.append(built)
        }
    }

    private func importPDFAsImages(_ pdf: PendingPDFImport) {
        pendingPDFImport = nil
        let pdfURL = pdf.url
        let targetConversationID = pdf.conversationID
        isProcessingAttachment = true
        Task {
            let built = await AssistantAttachmentBuilder.renderPDFPagesAsImageAttachmentsAsync(from: pdfURL, maxPages: 16)
            isProcessingAttachment = false
            guard !built.isEmpty, session.conversationID == targetConversationID else { return }
            attachments.append(contentsOf: built)
        }
    }

    #if os(iOS)
    private func loadPhotosPickerItems(_ items: [PhotosPickerItem]) {
        let targetConversationID = session.conversationID
        let fallbackName = String(localized: "Photo", bundle: .module)
        isProcessingAttachment = true
        Task {
            var built: [AssistantAttachment] = []
            for (idx, item) in items.enumerated() {
                if let rawData = try? await item.loadTransferable(type: Data.self) {
                    let name = items.count > 1 ? "\(fallbackName) \(idx + 1)" : fallbackName
                    let att = await Task.detached(priority: .userInitiated) {
                        AssistantAttachmentBuilder.buildImageAttachment(from: rawData, name: name)
                    }.value
                    if let att {
                        built.append(att)
                    }
                }
            }
            await MainActor.run {
                isProcessingAttachment = false
                guard session.conversationID == targetConversationID else { return }
                attachments.append(contentsOf: built)
            }
        }
    }
    #endif

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let targetConversationID = session.conversationID
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { return }
                    Task { @MainActor in
                        guard session.conversationID == targetConversationID else { return }
                        loadAttachments(from: [url])
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                let fallbackName = String(localized: "Dropped Image", bundle: .module)
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        guard session.conversationID == targetConversationID else { return }
                        importImageData(data, name: fallbackName)
                    }
                }
            }
        }
        return accepted
    }

    public static func buildAttachment(from url: URL) -> AssistantAttachment? {
        AssistantAttachmentBuilder.buildAttachment(from: url)
    }
}

public typealias AssistantAttachmentLoader = AssistantAttachmentBuilder

public nonisolated enum AssistantAttachmentBuilder {
    public static func load(from url: URL) -> AssistantAttachment? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return buildAttachment(from: url)
    }

    public static func buildAttachment(from url: URL) -> AssistantAttachment? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            return buildPDFTextAttachment(from: url)
        }
        if AssistantAudioProcessor.isAudioURL(url),
           let audioAttachment = AssistantAudioProcessor.makeAttachment(from: url)
        {
            return audioAttachment
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        let name = url.lastPathComponent
        if AssistantImageProcessor.isImageData(data),
           let imageAttachment = buildImageAttachment(from: data, name: name)
        {
            return imageAttachment
        }
        if AssistantAudioProcessor.isAudioData(data, fileExtension: ext),
           let audioAttachment = AssistantAudioProcessor.makeAttachment(from: data, name: name, suggestedExtension: ext)
        {
            return audioAttachment
        }
        let maxTextBytes = 256_000
        let clipped = data.count > maxTextBytes ? data.prefix(maxTextBytes) : Data(data)
        let text = String(decoding: clipped, as: UTF8.self)
        let lines = text.components(separatedBy: .newlines).count
        let subtitle = data.count > maxTextBytes
            ? String(localized: "\(lines)+ lines (clipped)", bundle: .module)
            : String(localized: "\(lines) lines", bundle: .module)
        return AssistantAttachment(
            kind: .textFile,
            name: name,
            textContent: text,
            subtitle: subtitle
        )
    }

    public static func buildImageAttachment(from rawData: Data, name: String) -> AssistantAttachment? {
        guard let processed = AssistantImageProcessor.process(data: rawData) else { return nil }
        let preview = AssistantImageProcessor.previewData(for: processed.data)
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(processed.data.count), countStyle: .file)
        let dimensions = "\(Int(processed.pixelSize.width))×\(Int(processed.pixelSize.height))"
        return AssistantAttachment(
            kind: .image,
            name: name,
            imageData: processed.data,
            previewImageData: preview,
            mimeType: processed.mimeType,
            subtitle: "\(dimensions) · \(sizeText)"
        )
    }

    public static func pdfPageCount(at url: URL) -> Int? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return PDFDocument(url: url)?.pageCount
    }

    public static func buildPDFTextAttachment(from url: URL) -> AssistantAttachment? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let doc = PDFDocument(url: url) else { return nil }
        let rawText = doc.string ?? ""
        let maxChars = 256_000
        let clipped = rawText.count > maxChars ? String(rawText.prefix(maxChars)) : rawText
        let subtitle = String(localized: "\(doc.pageCount) pages · PDF", bundle: .module)
        return AssistantAttachment(
            kind: .textFile,
            name: url.lastPathComponent,
            textContent: clipped,
            subtitle: subtitle,
            iconName: "doc.richtext"
        )
    }

    public static func renderPDFPagesAsImageAttachments(from url: URL, maxPages: Int = 16) -> [AssistantAttachment] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return [] }

        let count = min(doc.pageCount, max(1, maxPages))
        let baseName = url.deletingPathExtension().lastPathComponent
        var results: [AssistantAttachment] = []

        for pageIndex in 0 ..< count {
            guard let page = doc.page(at: pageIndex) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let longest = max(bounds.width, bounds.height)
            guard longest > 0 else { continue }
            let scale = min(2.0, CGFloat(AssistantImageProcessor.maxPixelSize) / longest)
            let width = max(1, Int((bounds.width * scale).rounded()))
            let height = max(1, Int((bounds.height * scale).rounded()))

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { continue }

            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            page.draw(with: .mediaBox, to: ctx)

            guard let cgImage = ctx.makeImage(),
                  let processed = AssistantImageProcessor.process(cgImage: cgImage)
            else { continue }
            let preview = AssistantImageProcessor.previewData(for: processed.data)
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(processed.data.count), countStyle: .file)
            results.append(
                AssistantAttachment(
                    kind: .image,
                    name: "\(baseName) p.\(pageIndex + 1).\(processed.fileExtension)",
                    imageData: processed.data,
                    previewImageData: preview,
                    mimeType: processed.mimeType,
                    subtitle: sizeText
                )
            )
        }
        return results
    }

    public static func buildPDFTextAttachmentAsync(from url: URL) async -> AssistantAttachment? {
        await Task.detached(priority: .userInitiated) {
            buildPDFTextAttachment(from: url)
        }.value
    }

    public static func renderPDFPagesAsImageAttachmentsAsync(from url: URL, maxPages: Int = 16) async -> [AssistantAttachment] {
        await Task.detached(priority: .userInitiated) {
            renderPDFPagesAsImageAttachments(from: url, maxPages: maxPages)
        }.value
    }

    public static func normalizedPNGOrJPEG(from rawData: Data) -> (data: Data, mimeType: String)? {
        guard let processed = AssistantImageProcessor.process(data: rawData) else { return nil }
        return (processed.data, processed.mimeType)
    }
}

public extension UnifiedComposerView where LeadingSettings == EmptyView, ExtraAttachActions == EmptyView {
    init(
        assistant: AssistantManager,
        session: AssistantSession,
        placeholder: String? = nil,
        text: Binding<String>,
        attachments: Binding<[AssistantAttachment]>,
        compact: Bool = false,
        focusBinding: FocusState<Bool>.Binding? = nil,
        autoFocusOnAppear: Bool = false,
        focusRequestToken: Int = 0,
        zoomNamespace: Namespace.ID? = nil,
        onOpenSkills: (() -> Void)? = nil,
        onTapContext: (() -> Void)? = nil,
        onCustomAttach: (() -> Void)? = nil,
        onDismissKeyboard: (() -> Void)? = nil,
        onFocusChanged: ((Bool) -> Void)? = nil,
        onSend: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        self.init(
            assistant: assistant,
            session: session,
            placeholder: placeholder,
            text: text,
            attachments: attachments,
            compact: compact,
            focusBinding: focusBinding,
            autoFocusOnAppear: autoFocusOnAppear,
            focusRequestToken: focusRequestToken,
            zoomNamespace: zoomNamespace,
            onOpenSkills: onOpenSkills,
            onTapContext: onTapContext,
            onCustomAttach: onCustomAttach,
            onDismissKeyboard: onDismissKeyboard,
            onFocusChanged: onFocusChanged,
            onSend: onSend,
            leadingSettings: { EmptyView() },
            extraAttachActions: { EmptyView() }
        )
    }
}

public extension UnifiedComposerView where ExtraAttachActions == EmptyView {
    init(
        assistant: AssistantManager,
        session: AssistantSession,
        placeholder: String? = nil,
        text: Binding<String>,
        attachments: Binding<[AssistantAttachment]>,
        compact: Bool = false,
        focusBinding: FocusState<Bool>.Binding? = nil,
        autoFocusOnAppear: Bool = false,
        focusRequestToken: Int = 0,
        zoomNamespace: Namespace.ID? = nil,
        onOpenSkills: (() -> Void)? = nil,
        onTapContext: (() -> Void)? = nil,
        onCustomAttach: (() -> Void)? = nil,
        onDismissKeyboard: (() -> Void)? = nil,
        onFocusChanged: ((Bool) -> Void)? = nil,
        onSend: ((String, [AssistantAttachment]) -> Void)? = nil,
        @ViewBuilder leadingSettings: @escaping () -> LeadingSettings
    ) {
        self.init(
            assistant: assistant,
            session: session,
            placeholder: placeholder,
            text: text,
            attachments: attachments,
            compact: compact,
            focusBinding: focusBinding,
            autoFocusOnAppear: autoFocusOnAppear,
            focusRequestToken: focusRequestToken,
            zoomNamespace: zoomNamespace,
            onOpenSkills: onOpenSkills,
            onTapContext: onTapContext,
            onCustomAttach: onCustomAttach,
            onDismissKeyboard: onDismissKeyboard,
            onFocusChanged: onFocusChanged,
            onSend: onSend,
            leadingSettings: leadingSettings,
            extraAttachActions: { EmptyView() }
        )
    }
}
