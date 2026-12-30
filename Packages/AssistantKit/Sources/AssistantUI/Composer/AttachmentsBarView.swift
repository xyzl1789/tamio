//
//  AttachmentsBarView.swift
//  AssistantUI
//
//  Horizontal attachment chip strips for both the active composer (removable
//  and previewable) and sent user messages (read-only preview with Zoom Transition).
//

import AssistantKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

// MARK: - Composer Attachments Strip

public struct AttachmentsBarView: View {
    let attachments: [AssistantAttachment]
    var zoomNamespace: Namespace.ID?
    let onRemove: (UUID) -> Void

    @State private var previewTarget: AssistantAttachment?

    public init(
        attachments: [AssistantAttachment],
        zoomNamespace: Namespace.ID? = nil,
        onRemove: @escaping (UUID) -> Void
    ) {
        self.attachments = attachments
        self.zoomNamespace = zoomNamespace
        self.onRemove = onRemove
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    AttachmentChip(
                        attachment: attachment,
                        zoomNamespace: zoomNamespace,
                        onPreview: { previewTarget = attachment },
                        onRemove: { onRemove(attachment.id) }
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .sheet(item: $previewTarget) { attachment in
            AttachmentPreviewSheet(attachment: attachment)
                .assistantZoomTransitionDestination(id: attachment.id, in: zoomNamespace)
        }
    }
}

// MARK: - Read-Only Sent Message Attachments

public struct MessageAttachmentsView: View {
    let attachments: [AssistantAttachment]
    var zoomNamespace: Namespace.ID?
    var onAddToInput: ((AssistantAttachment) -> Void)?

    @State private var previewTarget: AssistantAttachment?

    public init(
        attachments: [AssistantAttachment],
        zoomNamespace: Namespace.ID? = nil,
        onAddToInput: ((AssistantAttachment) -> Void)? = nil
    ) {
        self.attachments = attachments
        self.zoomNamespace = zoomNamespace
        self.onAddToInput = onAddToInput
    }

    public var body: some View {
        let row = HStack(spacing: 8) {
            ForEach(attachments) { attachment in
                AttachmentChip(
                    attachment: attachment,
                    zoomNamespace: zoomNamespace,
                    onPreview: { previewTarget = attachment },
                    onRemove: nil
                )
                .contextMenu {
                    Button {
                        previewTarget = attachment
                    } label: {
                        Label(String(localized: "Preview", bundle: .module), systemImage: "eye")
                    }
                    if let onAddToInput, attachment.kind == .generatedFile {
                        Button {
                            onAddToInput(attachment)
                        } label: {
                            Label(String(localized: "Add to Input", bundle: .module), systemImage: "plus.bubble")
                        }
                    }
                    #if os(macOS)
                        if attachment.kind == .generatedFile, let data = attachment.resolvedGeneratedFileData {
                            Button {
                                AssistantGeneratedFileExporter.saveWithPanel(name: attachment.name, data: data)
                            } label: {
                                Label(String(localized: "Save File…", bundle: .module), systemImage: "square.and.arrow.down")
                            }
                        }
                    #endif
                }
            }
        }

        // Hug attachment chips tightly when they fit so right-aligned user bubbles
        // do not stretch a horizontal ScrollView across the entire row on macOS.
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) {
                row
            }
        }
        .sheet(item: $previewTarget) { attachment in
            AttachmentPreviewSheet(attachment: attachment, onAddToInput: onAddToInput)
                .assistantZoomTransitionDestination(id: attachment.id, in: zoomNamespace)
        }
    }
}

// MARK: - Chip & Thumbnail

private struct AttachmentChip: View {
    let attachment: AssistantAttachment
    var zoomNamespace: Namespace.ID?
    let onPreview: () -> Void
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onPreview) {
                HStack(spacing: 7) {
                    thumbnail
                    VStack(alignment: .leading, spacing: 1) {
                        Text(attachment.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let subtitle = attachment.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: 160, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onRemove {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Remove attachment", bundle: .module))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
                )
        )
        .assistantZoomTransitionSource(id: attachment.id, in: zoomNamespace)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if attachment.kind == .image,
           let data = attachment.previewImageData ?? attachment.imageData
        {
            AssistantCachedImageView(
                id: attachment.id,
                data: data,
                maxPixelSize: 80,
                contentMode: .fill
            ) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            }
            .frame(width: 26, height: 26)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: attachment.systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                )
        }
    }
}

// MARK: - Attachment Preview Sheet

public struct AttachmentPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: AssistantAttachment
    var onAddToInput: ((AssistantAttachment) -> Void)?
    @State private var audioPlayer = AudioAttachmentPreviewPlayer()

    public init(
        attachment: AssistantAttachment,
        onAddToInput: ((AssistantAttachment) -> Void)? = nil
    ) {
        self.attachment = attachment
        self.onAddToInput = onAddToInput
    }

    private var resolvedTextContent: String {
        if !attachment.textContent.isEmpty { return attachment.textContent }
        if attachment.kind == .generatedFile, let data = attachment.resolvedGeneratedFileData {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }

    public var body: some View {
        NavigationStack {
            Group {
                if attachment.kind == .image,
                   let data = attachment.imageData ?? attachment.previewImageData
                {
                    ScrollView([.horizontal, .vertical]) {
                        AssistantCachedImageView(
                            id: attachment.id,
                            data: data,
                            maxPixelSize: 1600,
                            contentMode: .fit
                        ) {
                            ProgressView()
                                .frame(width: 200, height: 160)
                        }
                        .frame(maxWidth: 720, maxHeight: 560)
                        .padding(20)
                    }
                } else if attachment.kind == .audio {
                    audioPreviewBody
                } else if attachment.kind == .generatedFile,
                          attachment.isWebPreviewableHTML,
                          let data = attachment.resolvedGeneratedFileData,
                          let html = String(data: data, encoding: .utf8)
                {
                    AssistantSandboxedHTMLPreview(html: html)
                } else {
                    ScrollView {
                        Text(resolvedTextContent.isEmpty
                            ? String(localized: "Empty attachment", bundle: .module)
                            : resolvedTextContent)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                    }
                }
            }
            .navigationTitle(attachment.name)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    if let onAddToInput, attachment.kind == .generatedFile {
                        ToolbarItem(placement: .automatic) {
                            Button {
                                onAddToInput(attachment)
                                dismiss()
                            } label: {
                                Label(String(localized: "Add to Input", bundle: .module), systemImage: "plus.bubble")
                            }
                        }
                    }
                    #if os(macOS)
                        if attachment.kind == .generatedFile, let data = attachment.resolvedGeneratedFileData {
                            ToolbarItem(placement: .automatic) {
                                Button {
                                    AssistantGeneratedFileExporter.saveWithPanel(name: attachment.name, data: data)
                                } label: {
                                    Label(String(localized: "Save File…", bundle: .module), systemImage: "square.and.arrow.down")
                                }
                            }
                        }
                    #endif
                    if attachment.kind == .generatedFile, let data = attachment.resolvedGeneratedFileData {
                        ToolbarItem(placement: .automatic) {
                            ShareLink(
                                item: AssistantGeneratedFileTransferable(
                                    name: attachment.name,
                                    data: data
                                ),
                                preview: SharePreview(attachment.name)
                            ) {
                                Label(String(localized: "Share", bundle: .module), systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    if !resolvedTextContent.isEmpty {
                        ToolbarItem(placement: .automatic) {
                            Button {
                                AssistantPasteboard.copy(resolvedTextContent)
                            } label: {
                                Label(String(localized: "Copy", bundle: .module), systemImage: "doc.on.doc")
                            }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done", bundle: .module)) {
                            dismiss()
                        }
                    }
                }
        }
        .onDisappear {
            audioPlayer.stop()
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 400)
        #endif
    }

    private var audioPreviewBody: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 12)
            Image(systemName: audioPlayer.isPlaying ? "waveform.circle.fill" : "waveform.circle")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, isActive: audioPlayer.isPlaying)

            VStack(spacing: 4) {
                Text(attachment.name)
                    .font(.headline)
                if let subtitle = attachment.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let data = attachment.audioData, !data.isEmpty {
                Button {
                    audioPlayer.toggle(data: data)
                } label: {
                    Label(
                        audioPlayer.isPlaying
                            ? String(localized: "Stop", bundle: .module)
                            : String(localized: "Play Audio", bundle: .module),
                        systemImage: audioPlayer.isPlaying ? "stop.fill" : "play.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
            }

            if !attachment.textContent.isEmpty {
                Divider()
                ScrollView {
                    Text(attachment.textContent)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                }
            } else {
                Spacer(minLength: 12)
            }
        }
        .padding(20)
    }
}

@MainActor
@Observable
private final class AudioAttachmentPreviewPlayer: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(data: Data) {
        if isPlaying {
            stop()
            return
        }
        do {
            #if os(iOS)
                let audioSession = AVAudioSession.sharedInstance()
                try? audioSession.setCategory(.playback, mode: .default)
                try? audioSession.setActive(true)
            #endif
            let p = try AVAudioPlayer(data: data)
            p.delegate = self
            p.prepareToPlay()
            if p.play() {
                player = p
                isPlaying = true
            }
        } catch {
            stop()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.player = nil
        }
    }
}

// MARK: - Generated File Export & Sandboxed HTML Preview

struct AssistantGeneratedFileTransferable: Transferable, Sendable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { item in
            item.data
        }
        .suggestedFileName { $0.name }
    }
}

enum AssistantGeneratedFileExporter {
    #if os(macOS)
        @MainActor
        static func saveWithPanel(name: String, data: Data) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            if let ext = (name as NSString).pathExtension.nilIfEmpty,
               let type = UTType(filenameExtension: ext)
            {
                panel.allowedContentTypes = [type]
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
        }
    #endif
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Isolated `WKWebView` preview for model-generated HTML artifacts:
/// uses a non-persistent data store, exposes zero native script bridges,
/// blocks external navigation, and caps JS dialogs so pages cannot trap the UI.
@MainActor
final class SandboxedWebPreviewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    var lastLoadedHTML: String = ""
    private var dialogCount = 0
    private let maxDialogs = 3

    func webView(
        _: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .other,
           let url = navigationAction.request.url,
           url.scheme == "about"
        {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(
        _: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame _: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        guard dialogCount < maxDialogs else {
            completionHandler()
            return
        }
        dialogCount += 1
        #if os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "OK", bundle: .module))
            alert.runModal()
            completionHandler()
        #else
            completionHandler()
        #endif
    }

    func webView(
        _: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame _: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        guard dialogCount < maxDialogs else {
            completionHandler(false)
            return
        }
        dialogCount += 1
        #if os(macOS)
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: String(localized: "OK", bundle: .module))
            alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        #else
            completionHandler(false)
        #endif
    }

    func webView(
        _: WKWebView,
        runJavaScriptTextInputPanelWithPrompt _: String,
        defaultText _: String?,
        initiatedByFrame _: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        completionHandler(nil)
    }
}

@MainActor
private func makeSandboxedWebView(coordinator: SandboxedWebPreviewCoordinator) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.defaultWebpagePreferences.allowsContentJavaScript = true
    let webView = WKWebView(frame: .zero, configuration: config)
    webView.navigationDelegate = coordinator
    webView.uiDelegate = coordinator
    return webView
}

#if os(macOS)
    struct AssistantSandboxedHTMLPreview: NSViewRepresentable {
        let html: String

        func makeCoordinator() -> SandboxedWebPreviewCoordinator {
            SandboxedWebPreviewCoordinator()
        }

        func makeNSView(context: Context) -> WKWebView {
            let view = makeSandboxedWebView(coordinator: context.coordinator)
            context.coordinator.lastLoadedHTML = html
            view.loadHTMLString(html, baseURL: nil)
            return view
        }

        func updateNSView(_ nsView: WKWebView, context: Context) {
            if context.coordinator.lastLoadedHTML != html {
                context.coordinator.lastLoadedHTML = html
                nsView.loadHTMLString(html, baseURL: nil)
            }
        }
    }
#elseif canImport(UIKit)
    struct AssistantSandboxedHTMLPreview: UIViewRepresentable {
        let html: String

        func makeCoordinator() -> SandboxedWebPreviewCoordinator {
            SandboxedWebPreviewCoordinator()
        }

        func makeUIView(context: Context) -> WKWebView {
            let view = makeSandboxedWebView(coordinator: context.coordinator)
            context.coordinator.lastLoadedHTML = html
            view.loadHTMLString(html, baseURL: nil)
            return view
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {
            if context.coordinator.lastLoadedHTML != html {
                context.coordinator.lastLoadedHTML = html
                uiView.loadHTMLString(html, baseURL: nil)
            }
        }
    }
#endif
