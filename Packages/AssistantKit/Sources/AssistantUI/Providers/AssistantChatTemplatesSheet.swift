//
//  AssistantChatTemplatesSheet.swift
//  AssistantUI
//
//  Cross-platform macOS / iOS sheet for browsing, creating, editing, deleting,
//  and launching reusable `AssistantChatTemplate` role presets.
//

import AssistantKit
import SwiftUI

public struct AssistantChatTemplatesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    let assistant: AssistantManager
    var onStartFromTemplate: ((AssistantChatTemplate) -> Void)?

    private struct EditorContext: Identifiable {
        let id = UUID()
        let template: AssistantChatTemplate?
    }

    @State private var editorContext: EditorContext?

    public init(
        assistant: AssistantManager,
        onStartFromTemplate: ((AssistantChatTemplate) -> Void)? = nil
    ) {
        self.assistant = assistant
        self.onStartFromTemplate = onStartFromTemplate
    }

    public var body: some View {
        NavigationStack {
            List {
                if assistant.templateStore.templates.isEmpty {
                    ContentUnavailableView(
                        String(localized: "No Chat Templates", bundle: .module),
                        systemImage: "doc.text.magnifyingglass",
                        description: Text(String(localized: "Create reusable role prompts to start focused chats in one tap.", bundle: .module))
                    )
                    #if os(iOS)
                    .listRowBackground(Color.clear)
                    #endif
                } else {
                    ForEach(assistant.templateStore.templates) { template in
                        HStack(alignment: .top, spacing: 10) {
                            Text(template.icon.isEmpty ? "💬" : template.icon)
                                .font(.title3)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(template.name)
                                        .font(.body.weight(.medium))
                                    if template.isBuiltIn {
                                        Text(String(localized: "Built-in", bundle: .module))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }

                                Text(template.systemPrompt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)

                                if !template.inheritDefaultPrompt {
                                    Text(String(localized: "Replaces default system prompt", bundle: .module))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            Spacer(minLength: 6)

                            HStack(spacing: 6) {
                                if let onStartFromTemplate {
                                    Button {
                                        dismiss()
                                        onStartFromTemplate(template)
                                    } label: {
                                        Text(String(localized: "Use", bundle: .module))
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                Button {
                                    editorContext = EditorContext(template: template)
                                } label: {
                                    Image(systemName: "pencil")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(String(localized: "Edit Template", bundle: .module))

                                if !template.isBuiltIn {
                                    Button(role: .destructive) {
                                        assistant.templateStore.delete(id: template.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(String(localized: "Delete Template", bundle: .module))
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .swipeActions(edge: .trailing) {
                            if !template.isBuiltIn {
                                Button(role: .destructive) {
                                    assistant.templateStore.delete(id: template.id)
                                } label: {
                                    Label(String(localized: "Delete", bundle: .module), systemImage: "trash")
                                }
                            }
                            Button {
                                editorContext = EditorContext(template: template)
                            } label: {
                                Label(String(localized: "Edit", bundle: .module), systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Chat Templates", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editorContext = EditorContext(template: nil)
                    } label: {
                        Label(String(localized: "New Template", bundle: .module), systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                }
            }
        }
        .tint(theme.accentColor)
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 540, minHeight: 400, idealHeight: 460)
        #endif
        .sheet(item: $editorContext) { ctx in
            AssistantChatTemplateEditorSheet(
                store: assistant.templateStore,
                existing: ctx.template
            )
        }
    }
}

public struct AssistantChatTemplateEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    let store: AssistantChatTemplateStore
    let existing: AssistantChatTemplate?

    @State private var name: String
    @State private var icon: String
    @State private var systemPrompt: String
    @State private var inheritDefaultPrompt: Bool

    private static let quickIcons = ["💬", "🔍", "✍️", "🌐", "⚡️", "🧪", "🗄️", "🎨"]

    public init(
        store: AssistantChatTemplateStore,
        existing: AssistantChatTemplate? = nil
    ) {
        self.store = store
        self.existing = existing
        self._name = State(initialValue: existing?.name ?? "")
        self._icon = State(initialValue: existing?.icon ?? "💬")
        self._systemPrompt = State(initialValue: existing?.systemPrompt ?? "")
        self._inheritDefaultPrompt = State(initialValue: existing?.inheritDefaultPrompt ?? true)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        TextField("💬", text: $icon)
                            .frame(width: 48)
                            .multilineTextAlignment(.center)
                        TextField(String(localized: "Template Name", bundle: .module), text: $name)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.quickIcons, id: \.self) { emoji in
                                Button {
                                    icon = emoji
                                } label: {
                                    Text(emoji)
                                        .font(.body)
                                        .frame(width: 30, height: 28)
                                        .background(
                                            icon == emoji ? theme.accentFill : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: {
                    Text(String(localized: "Identity", bundle: .module))
                }

                Section {
                    Toggle(
                        String(localized: "Inherit Default System Prompt", bundle: .module),
                        isOn: $inheritDefaultPrompt
                    )

                    TextEditor(text: $systemPrompt)
                        .font(.body)
                        .frame(minHeight: 110, maxHeight: 200)
                } header: {
                    Text(String(localized: "System Prompt", bundle: .module))
                } footer: {
                    Text(inheritDefaultPrompt
                        ? String(localized: "Appended after the app's base system prompt.", bundle: .module)
                        : String(localized: "Replaces the app's base system prompt entirely for conversations created from this template.", bundle: .module))
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle(
                existing == nil
                    ? String(localized: "New Template", bundle: .module)
                    : String(localized: "Edit Template", bundle: .module)
            )
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save", bundle: .module)) {
                        saveTemplate()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
        }
        .tint(theme.accentColor)
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 380, idealHeight: 430)
        #endif
    }

    private func saveTemplate() {
        let trimmedIcon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = AssistantChatTemplate(
            id: existing?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            icon: trimmedIcon.isEmpty ? "💬" : trimmedIcon,
            systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            inheritDefaultPrompt: inheritDefaultPrompt,
            isBuiltIn: existing?.isBuiltIn ?? false
        )
        store.upsert(saved)
        dismiss()
    }
}
