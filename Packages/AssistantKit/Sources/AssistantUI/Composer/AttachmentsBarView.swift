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

    @State private var previewTarget: AssistantAttachment?

    public init(attachments: [AssistantAttachment], zoomNamespace: Namespace.ID? = nil) {
        self.attachments = attachments
        self.zoomNamespace = zoomNamespace
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    AttachmentChip(
                        attachment: attachment,
                        zoomNamespace: zoomNamespace,
                        onPreview: { previewTarget = attachment },
                        onRemove: nil
                    )
                }
            }
        }
        .sheet(item: $previewTarget) { attachment in
            AttachmentPreviewSheet(attachment: attachment)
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
           let data = attachment.previewImageData ?? attachment.imageData,
           let image = platformImage(from: data)
        {
            image
                .resizable()
                .scaledToFill()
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

    private func platformImage(from data: Data) -> Image? {
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #elseif canImport(UIKit)
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #else
        return nil
        #endif
    }
}

// MARK: - Attachment Preview Sheet

public struct AttachmentPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: AssistantAttachment
    @State private var audioPlayer = AudioAttachmentPreviewPlayer()

    public init(attachment: AssistantAttachment) {
        self.attachment = attachment
    }

    public var body: some View {
        NavigationStack {
            Group {
                if attachment.kind == .image,
                   let data = attachment.imageData ?? attachment.previewImageData,
                   let image = platformImage(from: data)
                {
                    ScrollView([.horizontal, .vertical]) {
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 720, maxHeight: 560)
                            .padding(20)
                    }
                } else if attachment.kind == .audio {
                    audioPreviewBody
                } else {
                    ScrollView {
                        Text(attachment.textContent.isEmpty
                            ? String(localized: "Empty attachment", bundle: .module)
                            : attachment.textContent)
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
                if !attachment.textContent.isEmpty {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            AssistantPasteboard.copy(attachment.textContent)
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
        .frame(minWidth: 520, minHeight: 360)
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

    private func platformImage(from data: Data) -> Image? {
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #elseif canImport(UIKit)
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #else
        return nil
        #endif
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

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.player = nil
        }
    }
}
