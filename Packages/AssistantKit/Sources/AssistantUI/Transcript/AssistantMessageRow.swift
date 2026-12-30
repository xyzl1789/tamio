//
//  AssistantMessageRow.swift
//  AssistantUI
//
//  FlowDown-inspired transcript message rows:
//  - User message: right-aligned soft accent gradient bubble (`12pt` continuous
//    radius), attachment chips with zoom preview, macOS hover action bar
//    (Copy / Edit / Retry), full context menu, and Metal disintegration delete.
//  - AI message (Document-First): full reading width via `AssistantMarkdownView`,
//    model label, Rewriting indicator, hover Copy / Retry / Rewrite / View Raw
//    action strip, and context menu including Delete w/ After.
//  - Notice row: centered muted status notice with optional Continue button.
//  - `AssistantRawMessageSheetView`: full raw Markdown inspector sheet.
//

import AssistantKit
import SwiftUI

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

// MARK: - User Message Row

public struct AssistantUserMessageRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.assistantTheme) private var theme

    let message: AssistantChatMessage
    let session: AssistantSession
    let assistant: AssistantManager
    var compact: Bool
    var zoomNamespace: Namespace.ID?
    var disintegration: AssistantDisintegrationController?
    var onEditToComposer: ((String, [AssistantAttachment]) -> Void)?

    @State private var isHovered = false
    @State private var showEditSheet = false
    @State private var editedText = ""

    public init(
        message: AssistantChatMessage,
        session: AssistantSession,
        assistant: AssistantManager,
        compact: Bool = false,
        zoomNamespace: Namespace.ID? = nil,
        disintegration: AssistantDisintegrationController? = nil,
        onEditToComposer: ((String, [AssistantAttachment]) -> Void)? = nil
    ) {
        self.message = message
        self.session = session
        self.assistant = assistant
        self.compact = compact
        self.zoomNamespace = zoomNamespace
        self.disintegration = disintegration
        self.onEditToComposer = onEditToComposer
    }

    public var body: some View {
        let trimmedText = message.trimmedText
        HStack(alignment: .top) {
            Spacer(minLength: compact ? 20 : 48)

            VStack(alignment: .trailing, spacing: 6) {
                if !message.attachments.isEmpty {
                    MessageAttachmentsView(attachments: message.attachments, zoomNamespace: zoomNamespace)
                }

                if !trimmedText.isEmpty {
                    Text(trimmedText)
                        .font(compact ? .subheadline : .body)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, compact ? 11 : 13)
                        .padding(.vertical, compact ? 8 : 10)
                        .background(
                            LinearGradient(
                                colors: [
                                    theme.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14),
                                    theme.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(theme.accentColor.opacity(colorScheme == .dark ? 0.26 : 0.18), lineWidth: 0.5)
                        )
                }

                let userBranches = session.branchChoices(for: message.id)
                if !userBranches.isEmpty, !session.isStreaming {
                    AssistantBranchSwitcherPill(choices: userBranches, currentID: message.id) { nodeID in
                        AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                        session.switchBranch(to: nodeID)
                    }
                }

                #if os(macOS)
                    if isHovered {
                        UserMessageHoverActionsView(
                            messageID: message.id,
                            trimmedText: trimmedText,
                            session: session,
                            assistant: assistant,
                            onEdit: triggerEdit
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
                    }
                #endif
            }
            .modifier(OptionalDisintegrationTarget(id: message.id, controller: disintegration))
            .contextMenu {
                UserMessageContextMenu(
                    messageID: message.id,
                    trimmedText: trimmedText,
                    session: session,
                    assistant: assistant,
                    disintegration: disintegration,
                    reduceMotion: reduceMotion,
                    accentColor: theme.accentColor,
                    onEdit: triggerEdit
                )
            }
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) { isHovered = hovering }
        }
        #endif
        .sheet(isPresented: $showEditSheet) {
            editMessageSheet
        }
    }

    private func triggerEdit() {
        if let onEditToComposer,
           let popped = session.popForComposerEdit(messageID: message.id)
        {
            onEditToComposer(popped.text, popped.attachments)
        } else {
            editedText = message.text
            showEditSheet = true
        }
    }

    private var editMessageSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $editedText)
                    .font(.body)
                    .padding(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )
            }
            .padding(16)
            .navigationTitle(String(localized: "Edit Message", bundle: .module))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel", bundle: .module)) { showEditSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Send", bundle: .module)) {
                            session.editAndResend(messageID: message.id, newText: editedText)
                            showEditSheet = false
                        }
                        .disabled(editedText.allSatisfy(\.isWhitespace))
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 240)
        #endif
    }
}

// MARK: - Downstream Branch Switcher Pill

private struct AssistantBranchSwitcherPill: View {
    let choices: [AssistantBranchChoice]
    let currentID: UUID
    let onSelect: (UUID) -> Void

    private var currentIndex: Int {
        choices.firstIndex(where: { $0.nodeID == currentID }) ?? max(0, choices.count - 1)
    }

    var body: some View {
        HStack(spacing: 3) {
            Button {
                let prev = currentIndex - 1
                if prev >= 0 { onSelect(choices[prev].nodeID) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex <= 0)

            Text("\(currentIndex + 1)/\(choices.count)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)

            Button {
                let next = currentIndex + 1
                if next < choices.count { onSelect(choices[next].nodeID) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(currentIndex >= choices.count - 1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(Color.primary.opacity(0.05), in: Capsule())
        .help(String(localized: "Switch conversation branch", bundle: .module))
    }
}

#if os(macOS)
    private struct UserMessageHoverActionsView: View {
        let messageID: UUID
        let trimmedText: String
        let session: AssistantSession
        let assistant: AssistantManager
        let onEdit: () -> Void

        var body: some View {
            if !session.isStreaming {
                HStack(spacing: 4) {
                    subtleActionButton(String(localized: "Copy", bundle: .module), systemImage: "doc.on.doc") {
                        AssistantPasteboard.copy(trimmedText)
                        AssistantHaptics.play(.success, strength: assistant.hapticStrength)
                    }
                    subtleActionButton(String(localized: "Edit", bundle: .module), systemImage: "pencil", action: onEdit)
                    subtleActionButton(String(localized: "Retry", bundle: .module), systemImage: "arrow.clockwise") {
                        AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                        session.retry(from: messageID)
                    }
                }
            }
        }

        private func subtleActionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
        }
    }
#endif

private struct UserMessageContextMenu: View {
    let messageID: UUID
    let trimmedText: String
    let session: AssistantSession
    let assistant: AssistantManager
    let disintegration: AssistantDisintegrationController?
    let reduceMotion: Bool
    let accentColor: Color
    let onEdit: () -> Void

    var body: some View {
        let canMutate = !session.isStreaming
        Button {
            AssistantPasteboard.copy(trimmedText)
            AssistantHaptics.play(.success, strength: assistant.hapticStrength)
        } label: {
            Label(String(localized: "Copy", bundle: .module), systemImage: "doc.on.doc")
        }

        if canMutate {
            Button(action: onEdit) {
                Label(String(localized: "Edit & Resend…", bundle: .module), systemImage: "pencil")
            }

            Button {
                AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                session.retry(from: messageID)
            } label: {
                Label(String(localized: "Retry From Here", bundle: .module), systemImage: "arrow.clockwise")
            }
        }

        Button {
            assistant.duplicateConversation(session.conversationID, upToMessageID: messageID)
        } label: {
            Label(String(localized: "Fork Conversation Here", bundle: .module), systemImage: "arrow.triangle.branch")
        }

        if canMutate {
            Divider()
            Button(role: .destructive) {
                if let disintegration {
                    disintegration.disintegrate(
                        id: messageID,
                        reduceMotion: reduceMotion,
                        fallbackColor: accentColor,
                        toast: String(localized: "Message deleted", bundle: .module)
                    ) {
                        session.deleteMessage(messageID)
                    }
                } else {
                    session.deleteMessage(messageID)
                }
            } label: {
                Label(String(localized: "Delete Message", bundle: .module), systemImage: "trash")
            }
            Button(role: .destructive) {
                if let disintegration {
                    let ids: [UUID] = if let startIdx = session.messages.firstIndex(where: { $0.id == messageID }) {
                        session.messages[startIdx...].map(\.id)
                    } else {
                        [messageID]
                    }
                    disintegration.disintegrateMultiple(
                        ids: ids,
                        reduceMotion: reduceMotion,
                        fallbackColor: accentColor,
                        toast: String(localized: "Messages deleted", bundle: .module)
                    ) {
                        session.deleteMessageAndAfter(messageID)
                    }
                } else {
                    session.deleteMessageAndAfter(messageID)
                }
            } label: {
                Label(String(localized: "Delete From Here Onward", bundle: .module), systemImage: "trash.slash")
            }
        }
    }
}

// MARK: - AI Message Row (Document-First Prose)

public struct AssistantAssistantMessageRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.assistantTheme) private var theme
    let message: AssistantChatMessage
    let isStreaming: Bool
    let session: AssistantSession
    let assistant: AssistantManager
    var compact: Bool
    var codeActions: AssistantMarkdownCodeActions
    var disintegration: AssistantDisintegrationController?
    var onViewRaw: ((String) -> Void)?

    @State private var isHovered = false
    @State private var copied = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var showPreviousVersions = false
    @State private var previewAttachment: AssistantAttachment?

    public init(
        message: AssistantChatMessage,
        isStreaming: Bool,
        session: AssistantSession,
        assistant: AssistantManager,
        compact: Bool = false,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions(),
        disintegration: AssistantDisintegrationController? = nil,
        onViewRaw: ((String) -> Void)? = nil
    ) {
        self.message = message
        self.isStreaming = isStreaming
        self.session = session
        self.assistant = assistant
        self.compact = compact
        self.codeActions = codeActions
        self.disintegration = disintegration
        self.onViewRaw = onViewRaw
    }

    private var isRewriting: Bool {
        session.rewritingMessageID == message.id
    }

    public var body: some View {
        let trimmedText = message.trimmedText
        let rewriting = isRewriting

        VStack(alignment: .leading, spacing: 6) {
            AssistantMessageMarkdownBody(
                messageID: message.id,
                trimmedText: trimmedText,
                isPlaceholder: message.isPlaceholderText,
                isStreaming: isStreaming || rewriting,
                compact: compact,
                codeActions: codeActions
            )
            .equatable()

            if !message.attachments.isEmpty {
                AssistantMessageAttachmentsBlock(
                    attachments: message.attachments,
                    compact: compact,
                    hapticStrength: assistant.hapticStrength,
                    onPreview: { previewAttachment = $0 },
                    onAddToInput: { attachment in
                        let converted: AssistantAttachment
                        if attachment.kind == .generatedFile, let data = attachment.resolvedGeneratedFileData {
                            let text = String(decoding: data, as: UTF8.self)
                            converted = AssistantAttachment(
                                kind: .textFile,
                                name: attachment.name,
                                textContent: text,
                                subtitle: attachment.subtitle
                            )
                        } else {
                            converted = attachment
                        }
                        assistant.draftAttachments.append(converted)
                    }
                )
            }

            if !isStreaming, message.stopReason == .lengthLimit {
                Label(
                    String(localized: "Reply stopped at the length limit.", bundle: .module),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if !isStreaming, !rewriting {
                AssistantMessageFooterView(
                    message: message,
                    trimmedText: trimmedText,
                    session: session,
                    assistant: assistant,
                    isHovered: isHovered,
                    copied: copied,
                    onCopy: { copyText(trimmedText) },
                    onShowPreviousVersions: { showPreviousVersions = true },
                    onViewRaw: onViewRaw
                )
            } else if rewriting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(String(localized: "Rewriting…", bundle: .module))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(OptionalDisintegrationTarget(id: message.id, controller: disintegration))
        #if os(macOS)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.14)) { isHovered = hovering }
            }
        #endif
            .onDisappear {
                copyFeedbackTask?.cancel()
                copyFeedbackTask = nil
            }
            .contextMenu {
                AssistantMessageContextMenu(
                    messageID: message.id,
                    trimmedText: trimmedText,
                    session: session,
                    assistant: assistant,
                    onCopy: { copyText(trimmedText) },
                    onCopyAsImage: copyAsImage,
                    onViewRaw: onViewRaw,
                    onDelete: deleteMessage,
                    onDeleteAndAfter: deleteMessageAndAfter
                )
            }
            .sheet(isPresented: $showPreviousVersions) {
                AssistantPreviousVersionsSheetView(
                    versions: message.previousVersions,
                    compact: compact
                ) { versionID in
                    session.restorePreviousVersion(id: versionID, for: message.id)
                }
            }
            .sheet(item: $previewAttachment) { attachment in
                AttachmentPreviewSheet(
                    attachment: attachment,
                    onAddToInput: attachment.kind == .generatedFile ? { selected in
                        if let data = selected.resolvedGeneratedFileData {
                            let text = String(decoding: data, as: UTF8.self)
                            assistant.draftAttachments.append(
                                AssistantAttachment(
                                    kind: .textFile,
                                    name: selected.name,
                                    textContent: text,
                                    subtitle: selected.subtitle
                                )
                            )
                        }
                    } : nil
                )
            }
    }

    private func triggerCopyFeedback() {
        copyFeedbackTask?.cancel()
        withAnimation(.snappy(duration: 0.18)) { copied = true }
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.18)) { copied = false }
        }
    }

    private func copyText(_ text: String) {
        AssistantPasteboard.copy(text)
        AssistantHaptics.play(.success, strength: assistant.hapticStrength)
        triggerCopyFeedback()
    }

    private func copyAsImage() {
        let title = assistant.conversation(id: session.conversationID)?.title
            ?? assistant.configuration.assistantName
        let msg = message
        let currentTheme = theme
        let currentScheme = colorScheme
        Task { @MainActor in
            if let png = await AssistantConversationCapture.renderPNGDataAsync(
                title: title,
                subtitle: msg.modelLabel,
                messages: [msg],
                theme: currentTheme,
                colorScheme: currentScheme
            ) {
                AssistantPasteboard.copyImage(png)
                AssistantHaptics.play(.success, strength: assistant.hapticStrength)
                triggerCopyFeedback()
            }
        }
    }

    private func deleteMessage() {
        if let disintegration {
            disintegration.disintegrate(
                id: message.id,
                reduceMotion: reduceMotion,
                toast: String(localized: "Message deleted", bundle: .module)
            ) {
                session.deleteMessage(message.id)
            }
        } else {
            session.deleteMessage(message.id)
        }
    }

    private func deleteMessageAndAfter() {
        if let disintegration {
            let ids: [UUID] = if let startIdx = session.messages.firstIndex(where: { $0.id == message.id }) {
                session.messages[startIdx...].map(\.id)
            } else {
                [message.id]
            }
            disintegration.disintegrateMultiple(
                ids: ids,
                reduceMotion: reduceMotion,
                toast: String(localized: "Messages deleted", bundle: .module)
            ) {
                session.deleteMessageAndAfter(message.id)
            }
        } else {
            session.deleteMessageAndAfter(message.id)
        }
    }
}

/// Equatable wrapper around `AssistantMarkdownView` so hover, copy feedback, or sheet
/// toggles on the enclosing message row never re-evaluate Markdown rendering.
private struct AssistantMessageMarkdownBody: View, Equatable {
    let messageID: UUID
    let trimmedText: String
    let isPlaceholder: Bool
    let isStreaming: Bool
    let compact: Bool
    let codeActions: AssistantMarkdownCodeActions

    nonisolated static func == (lhs: AssistantMessageMarkdownBody, rhs: AssistantMessageMarkdownBody) -> Bool {
        lhs.messageID == rhs.messageID
            && lhs.trimmedText == rhs.trimmedText
            && lhs.isPlaceholder == rhs.isPlaceholder
            && lhs.isStreaming == rhs.isStreaming
            && lhs.compact == rhs.compact
            && lhs.codeActions.contextID == rhs.codeActions.contextID
            && lhs.codeActions.hasAnyAction == rhs.codeActions.hasAnyAction
    }

    var body: some View {
        if !trimmedText.isEmpty, !isPlaceholder {
            AssistantMarkdownView(
                trimmedText,
                streamIdentity: messageID,
                isStreaming: isStreaming,
                compact: compact,
                codeActions: codeActions
            )
        }
    }
}

private struct AssistantMessageAttachmentsBlock: View {
    let attachments: [AssistantAttachment]
    let compact: Bool
    let hapticStrength: AssistantHapticStrength
    let onPreview: (AssistantAttachment) -> Void
    var onAddToInput: ((AssistantAttachment) -> Void)?

    var body: some View {
        let partitioned = partitionAttachments()

        if !partitioned.images.isEmpty {
            let maxWidth: CGFloat = compact ? 280 : 380
            let maxHeight: CGFloat = compact ? 240 : 320
            let targetPixels = Int(max(maxWidth, maxHeight) * 2)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(partitioned.images) { att in
                    if let displayData = att.previewImageData ?? att.imageData {
                        let copyData = att.imageData ?? displayData
                        Button {
                            onPreview(att)
                        } label: {
                            AssistantCachedImageView(
                                id: att.id,
                                data: displayData,
                                maxPixelSize: targetPixels,
                                contentMode: .fit
                            ) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                                    .frame(width: min(maxWidth, 200), height: 140)
                                    .overlay(ProgressView().controlSize(.small))
                            }
                            .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                onPreview(att)
                            } label: {
                                Label(String(localized: "View Full Size", bundle: .module), systemImage: "arrow.up.left.and.arrow.down.right")
                            }
                            Button {
                                AssistantPasteboard.copyImage(copyData)
                                AssistantHaptics.play(.success, strength: hapticStrength)
                            } label: {
                                Label(String(localized: "Copy Image", bundle: .module), systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            }
        }

        if !partitioned.others.isEmpty {
            MessageAttachmentsView(attachments: partitioned.others, onAddToInput: onAddToInput)
        }
    }

    private func partitionAttachments() -> (images: [AssistantAttachment], others: [AssistantAttachment]) {
        var images: [AssistantAttachment] = []
        var others: [AssistantAttachment] = []
        for att in attachments {
            if att.kind == .image, att.previewImageData != nil || att.imageData != nil {
                images.append(att)
            } else {
                others.append(att)
            }
        }
        return (images, others)
    }
}

/// Isolated footer row so `session.isStreaming` and `assistant.effectiveSelection`
/// (which tracks `assistant.conversations` on draft persistence) never invalidate the
/// parent `AssistantAssistantMessageRow` or its `AssistantMarkdownView`.
private struct AssistantMessageFooterView: View {
    let message: AssistantChatMessage
    let trimmedText: String
    let session: AssistantSession
    let assistant: AssistantManager
    let isHovered: Bool
    let copied: Bool
    let onCopy: () -> Void
    let onShowPreviousVersions: () -> Void
    let onViewRaw: ((String) -> Void)?

    private var canMutate: Bool {
        !session.isStreaming
    }

    private var canRewrite: Bool {
        if case .custom = assistant.effectiveSelection(for: session.conversationID) {
            return !assistant.configuration.rewriteActions.isEmpty
        }
        return false
    }

    var body: some View {
        HStack(spacing: 8) {
            if let label = message.modelLabel, !label.isEmpty {
                let vendor = AIModelVendor.detect(for: label)
                HStack(spacing: 4) {
                    if let kind = vendor.brandKind {
                        AIProviderInlineIcon(kind: kind, size: 11)
                    }
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let usage = message.tokenUsage {
                let summary = usage.compactSummaryText
                if !summary.isEmpty {
                    Text(summary)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            let branches = session.branchChoices(for: message.id)
            if !branches.isEmpty, canMutate {
                AssistantBranchSwitcherPill(choices: branches, currentID: message.id) { nodeID in
                    AssistantHaptics.play(.selection, strength: assistant.hapticStrength)
                    session.switchBranch(to: nodeID)
                }
            }

            if !message.previousVersions.isEmpty, canMutate {
                Button(action: onShowPreviousVersions) {
                    HStack(spacing: 3) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10, weight: .medium))
                        Text(String(localized: "Previous versions (\(message.previousVersions.count))", bundle: .module))
                            .font(.caption2.weight(.medium))
                            .underline()
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            #if os(macOS)
                if isHovered || copied {
                    actionStrip
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
                }
            #else
                actionStrip
            #endif

            Spacer(minLength: 0)
        }
        .frame(minHeight: 18)
    }

    private var actionStrip: some View {
        HStack(spacing: 4) {
            actionIcon(
                copied ? "checkmark" : "doc.on.doc",
                tint: copied ? .green : .secondary,
                help: String(localized: "Copy", bundle: .module),
                action: onCopy
            )

            if canMutate {
                actionIcon("arrow.clockwise", help: String(localized: "Regenerate", bundle: .module)) {
                    AssistantHaptics.play(.lightTap, strength: assistant.hapticStrength)
                    session.retry(from: message.id)
                }

                if canRewrite {
                    Menu {
                        ForEach(assistant.configuration.rewriteActions) { action in
                            Button {
                                session.rewriteMessage(message.id, action: action)
                            } label: {
                                Label(action.title, systemImage: action.systemImage)
                            }
                        }
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    #endif
                    .help(String(localized: "Rewrite", bundle: .module))
                }
            }

            if let onViewRaw {
                actionIcon("doc.plaintext", help: String(localized: "View Raw", bundle: .module)) {
                    onViewRaw(trimmedText)
                }
            }
        }
    }

    private func actionIcon(_ systemImage: String, tint: Color = .secondary, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 22)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct AssistantMessageContextMenu: View {
    let messageID: UUID
    let trimmedText: String
    let session: AssistantSession
    let assistant: AssistantManager
    let onCopy: () -> Void
    let onCopyAsImage: () -> Void
    let onViewRaw: ((String) -> Void)?
    let onDelete: () -> Void
    let onDeleteAndAfter: () -> Void

    private var canRewrite: Bool {
        if case .custom = assistant.effectiveSelection(for: session.conversationID) {
            return !assistant.configuration.rewriteActions.isEmpty
        }
        return false
    }

    var body: some View {
        let canMutate = !session.isStreaming
        Button(action: onCopy) {
            Label(String(localized: "Copy", bundle: .module), systemImage: "doc.on.doc")
        }

        Button(action: onCopyAsImage) {
            Label(String(localized: "Copy as Image", bundle: .module), systemImage: "photo")
        }

        if let onViewRaw {
            Button {
                onViewRaw(trimmedText)
            } label: {
                Label(String(localized: "View Raw", bundle: .module), systemImage: "doc.plaintext")
            }
        }

        if canMutate {
            Button {
                session.retry(from: messageID)
            } label: {
                Label(String(localized: "Regenerate", bundle: .module), systemImage: "arrow.clockwise")
            }

            if canRewrite {
                Menu {
                    ForEach(assistant.configuration.rewriteActions) { action in
                        Button {
                            session.rewriteMessage(messageID, action: action)
                        } label: {
                            Label(action.title, systemImage: action.systemImage)
                        }
                    }
                } label: {
                    Label(String(localized: "Rewrite", bundle: .module), systemImage: "wand.and.stars")
                }
            }
        }

        Button {
            assistant.duplicateConversation(session.conversationID, upToMessageID: messageID)
        } label: {
            Label(String(localized: "Fork Conversation Here", bundle: .module), systemImage: "arrow.triangle.branch")
        }

        if canMutate {
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label(String(localized: "Delete", bundle: .module), systemImage: "trash")
            }
            Button(role: .destructive, action: onDeleteAndAfter) {
                Label(String(localized: "Delete From Here Onward", bundle: .module), systemImage: "trash.slash")
            }
        }
    }
}

// MARK: - Notice Row

public struct AssistantNoticeRowView: View, Equatable {
    public let text: String
    public let showContinue: Bool
    public let onContinue: (() -> Void)?
    private let hasContinueAction: Bool

    public init(_ text: String, showContinue: Bool = false, onContinue: (() -> Void)? = nil) {
        self.text = text
        self.showContinue = showContinue
        self.onContinue = onContinue
        hasContinueAction = onContinue != nil
    }

    public nonisolated static func == (lhs: AssistantNoticeRowView, rhs: AssistantNoticeRowView) -> Bool {
        lhs.text == rhs.text && lhs.showContinue == rhs.showContinue && lhs.hasContinueAction == rhs.hasContinueAction
    }

    public var body: some View {
        VStack(spacing: 8) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if showContinue, let onContinue {
                Button(action: onContinue) {
                    Label(String(localized: "Continue", bundle: .module), systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

// MARK: - Raw Markdown Sheet

public struct AssistantRawMessageSheetView: View {
    public let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle(String(localized: "Raw Markdown", bundle: .module))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            AssistantPasteboard.copy(text)
                            copyResetTask?.cancel()
                            copied = true
                            copyResetTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.5))
                                guard !Task.isCancelled else { return }
                                copied = false
                            }
                        } label: {
                            Label(
                                copied ? String(localized: "Copied", bundle: .module) : String(localized: "Copy", bundle: .module),
                                systemImage: copied ? "checkmark" : "doc.on.doc"
                            )
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done", bundle: .module)) { dismiss() }
                    }
                }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 580, minHeight: 380, idealHeight: 480)
        #endif
    }
}

private struct OptionalDisintegrationTarget: ViewModifier {
    let id: UUID
    let controller: AssistantDisintegrationController?

    func body(content: Content) -> some View {
        if let controller {
            content.assistantDisintegrationTarget(id: id, controller: controller)
        } else {
            content
        }
    }
}
