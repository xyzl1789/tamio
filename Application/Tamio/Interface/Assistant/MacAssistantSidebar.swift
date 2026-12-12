//
//  MacAssistantSidebar.swift
//  Tamio (macOS)
//
//  Floating frosted-glass conversation history rail with debounced full-text
//  search, pinned filter, 2-line preview cards, live running / approval badges,
//  and a hover-revealed resize handle.
//

import AppKit
import SwiftUI
import TamioAssistant
import TamioAssistantUI
import TamioDesign

struct MacAssistantSidebar: View {
    @Bindable var assistant: ServerAssistant
    @Bindable var bridge: AssistantAgentBridge
    @Binding var searchText: String
    var searchFocusTrigger: UUID? = nil
    let matchedSearchIDs: Set<UUID>?
    let onNewConversation: () -> Void
    let onNewFromTemplate: (AssistantChatTemplate) -> Void
    let onManageTemplates: () -> Void
    let onRequestRename: (AssistantConversation) -> Void
    let onExportMarkdown: (AssistantConversation) -> Void
    let onCopyAsImage: (AssistantConversation) -> Void
    let onExportImage: (AssistantConversation) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pinnedOnly = false
    @State private var disintegration = AssistantDisintegrationController()
    @FocusState private var searchFieldFocused: Bool

    private var hasPinnedConversations: Bool {
        assistant.conversations.contains(where: \.isPinned)
    }

    private var visibleConversations: [AssistantConversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [AssistantConversation]
        if !query.isEmpty, let matchedSearchIDs {
            list = assistant.conversations.filter { matchedSearchIDs.contains($0.id) }
        } else {
            list = assistant.conversations
        }
        if pinnedOnly {
            list = list.filter(\.isPinned)
        }
        return list
    }

    private var historySections: [AssistantHistorySection] {
        AssistantHistoryGrouping.sections(for: visibleConversations)
    }

    var body: some View {
        VStack(spacing: 0) {
            sidebarHeader
            searchBar

            if hasPinnedConversations {
                filterBar
            }

            Hairline()

            if visibleConversations.isEmpty {
                emptyListState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(historySections) { section in
                            VStack(alignment: .leading, spacing: 3) {
                                CapsLabel(section.title, color: .rxInkTertiary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 2)

                                ForEach(section.conversations) { conv in
                                    MacConversationSidebarRow(
                                        conversation: conv,
                                        isSelected: conv.id == assistant.activeConversationID,
                                        isRunning: assistant.executingConversationIDs.contains(conv.id),
                                        needsApproval: bridge.hasPendingApproval(for: conv.id),
                                        onSelect: {
                                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                                assistant.selectConversation(conv.id)
                                            }
                                        },
                                        onTogglePin: {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                                assistant.togglePin(conv.id)
                                            }
                                        },
                                        onDelete: {
                                            deleteWithDisintegration(conv.id)
                                        }
                                    )
                                    .assistantDisintegrationTarget(id: conv.id, controller: disintegration)
                                    .contextMenu {
                                        contextMenuItems(for: conv)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                }
                .assistantDisintegrationHost(
                    disintegration,
                    toastAlignment: .bottom,
                    toastBottomPadding: 12
                )
            }
        }
        .rxCardChrome(radius: RX.Radius.card)
        .onChange(of: hasPinnedConversations) { _, hasPinned in
            if !hasPinned { pinnedOnly = false }
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: 8) {
            Text("Chats")
                .font(.rxSectionTitle)
                .foregroundStyle(.rxInk)

            Text("\(assistant.conversations.count)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.rxInkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06), in: Capsule())

            Spacer()

            Menu {
                Button(action: onNewConversation) {
                    Label("New Conversation", systemImage: "square.and.pencil")
                }
                if !assistant.templateStore.templates.isEmpty {
                    Divider()
                    Section("Templates") {
                        ForEach(assistant.templateStore.templates) { template in
                            Button {
                                onNewFromTemplate(template)
                            } label: {
                                Text("\(template.icon) \(template.name)")
                            }
                        }
                    }
                }
                Divider()
                Button(action: onManageTemplates) {
                    Label("Manage Templates…", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.rxInkSecondary)
                    .frame(width: 26, height: 24)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            } primaryAction: {
                onNewConversation()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(String(localized: "New Conversation"))
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.rxInkTertiary)
            TextField("Search conversations…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFieldFocused)
                .onChange(of: searchFocusTrigger) { _, next in
                    if next != nil {
                        searchFieldFocused = true
                    }
                }
            if !searchText.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { searchText = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.rxInkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.rxSurfaceSunken.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, hasPinnedConversations ? 8 : 10)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            filterChip(title: String(localized: "All"), active: !pinnedOnly) {
                pinnedOnly = false
            }
            filterChip(title: String(localized: "Pinned"), icon: "pin.fill", active: pinnedOnly) {
                pinnedOnly = true
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func filterChip(title: String, icon: String? = nil, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { action() }
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.rxAccent : .rxInkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                active ? Color.rxAccentFill : Color.primary.opacity(0.05),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private var emptyListState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: searchText.isEmpty ? "pin.slash" : "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.rxInkTertiary)
            Text(searchText.isEmpty ? String(localized: "No pinned chats") : String(localized: "No matching chats"))
                .font(.rxBodyStrong)
                .foregroundStyle(.rxInkSecondary)
            if !searchText.isEmpty || pinnedOnly {
                Button("Reset Filters") {
                    searchText = ""
                    pinnedOnly = false
                }
                .buttonStyle(.rx(size: .small))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    @ViewBuilder
    private func contextMenuItems(for conv: AssistantConversation) -> some View {
        Button {
            onRequestRename(conv)
        } label: {
            Label("Rename…", systemImage: "pencil")
        }

        Button {
            assistant.togglePin(conv.id)
        } label: {
            Label(
                conv.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                systemImage: conv.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            _ = assistant.duplicateConversation(conv.id)
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        Button {
            assistant.compressConversation(conv.id)
        } label: {
            Label("Compress into New Chat", systemImage: "arrow.down.right.and.arrow.up.left")
        }

        Button {
            onExportMarkdown(conv)
        } label: {
            Label("Export Markdown…", systemImage: "square.and.arrow.up")
        }

        Button {
            onCopyAsImage(conv)
        } label: {
            Label("Copy as Image", systemImage: "photo")
        }

        Button {
            onExportImage(conv)
        } label: {
            Label("Export Image…", systemImage: "photo.badge.arrow.down")
        }

        Divider()

        Button(role: .destructive) {
            deleteWithDisintegration(conv.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func deleteWithDisintegration(_ id: UUID) {
        disintegration.disintegrate(
            id: id,
            reduceMotion: reduceMotion,
            toast: AssistantDisintegrationController.conversationDeletedToast
        ) {
            assistant.deleteConversation(id)
        }
    }
}

// MARK: - Conversation Row

private struct MacConversationSidebarRow: View {
    let conversation: AssistantConversation
    let isSelected: Bool
    let isRunning: Bool
    let needsApproval: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @State private var runningPulse = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private var customEmoji: String? {
        let trimmed = conversation.icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "💬" else { return nil }
        return trimmed
    }

    private var previewText: String {
        let raw = conversation.lastMessagePreview
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { return raw }
        return String(localized: "Empty conversation")
    }

    private var relativeTime: String {
        let interval = Date().timeIntervalSince(conversation.updatedAt)
        if interval < 60 { return String(localized: "Now") }
        return Self.relativeFormatter.localizedString(for: conversation.updatedAt, relativeTo: Date())
    }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Capsule()
                .fill(isSelected ? Color.rxAccent : Color.clear)
                .frame(width: 2.5, height: isSelected ? 26 : 8)
                .padding(.top, 3)
                .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isSelected)

            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 5) {
                        if conversation.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        if let emoji = customEmoji {
                            Text(emoji)
                                .font(.system(size: 11.5))
                        }
                        Text(conversation.title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .rxInk : .rxInk.opacity(0.86))
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        if needsApproval {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.orange)
                        } else if isRunning {
                            Circle()
                                .fill(Color.rxAccent)
                                .frame(width: 6.5, height: 6.5)
                                .scaleEffect(runningPulse ? 1.3 : 0.78)
                                .opacity(runningPulse ? 1 : 0.45)
                                .onAppear {
                                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                                        runningPulse = true
                                    }
                                }
                                .onDisappear { runningPulse = false }
                        } else if !isHovered {
                            Text(relativeTime)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.rxInkTertiary)
                        }
                    }

                    HStack(spacing: 5) {
                        if needsApproval {
                            Text("Approval needed")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.orange)
                        } else if isRunning {
                            Text("Running…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.rxAccent)
                        } else {
                            Text(previewText)
                                .font(.system(size: 11))
                                .foregroundStyle(.rxInkSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered && !isRunning {
                HStack(spacing: 2) {
                    rowActionButton(
                        conversation.isPinned ? "pin.slash" : "pin",
                        help: conversation.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                        action: onTogglePin
                    )
                    rowActionButton(
                        "trash",
                        help: String(localized: "Delete"),
                        action: onDelete
                    )
                }
                .padding(.top, 1)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(
            isSelected
                ? Color.rxAccentFill
                : (isHovered ? Color.primary.opacity(0.05) : Color.clear),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.rxAccent.opacity(0.22) : Color.clear, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }

    private func rowActionButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.rxInkSecondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Subtle Hover Resize Handle

struct AssistantSidebarResizeHandle: View {
    @Binding var width: Double
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let defaultWidth: CGFloat

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var cursorPushed = false
    @State private var startWidth: CGFloat?

    private func syncCursor() {
        let shouldShow = isHovered || isDragging
        if shouldShow && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    var body: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(isDragging ? Color.rxAccent : (isHovered ? Color.primary.opacity(0.28) : Color.clear))
                .frame(width: isDragging || isHovered ? 3 : 2, height: isDragging || isHovered ? 44 : 24)
                .animation(.easeOut(duration: 0.14), value: isHovered || isDragging)
        }
        .frame(width: 10)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            syncCursor()
        }
        .onDisappear {
            isHovered = false
            isDragging = false
            syncCursor()
        }
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                width = Double(defaultWidth)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if startWidth == nil {
                        startWidth = CGFloat(width)
                        isDragging = true
                        syncCursor()
                    }
                    let proposed = (startWidth ?? CGFloat(width)) + value.translation.width
                    width = Double(min(maxWidth, max(minWidth, proposed)))
                }
                .onEnded { _ in
                    startWidth = nil
                    isDragging = false
                    syncCursor()
                }
        )
        .help(String(localized: "Drag to resize · Double-click to reset"))
    }
}
