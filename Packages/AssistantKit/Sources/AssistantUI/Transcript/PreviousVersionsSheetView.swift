//
//  PreviousVersionsSheetView.swift
//  AssistantUI
//
//  Sheet presenting archived reply versions captured prior to regeneration or
//  rewrite, allowing users to inspect reasoning, copy text, or non-destructively
//  restore any previous version.
//

import AssistantKit
import SwiftUI

public struct AssistantPreviousVersionsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.assistantTheme) private var theme

    let versions: [AssistantReplyVersion]
    let compact: Bool
    let onRestore: (UUID) -> Void

    public init(
        versions: [AssistantReplyVersion],
        compact: Bool = false,
        onRestore: @escaping (UUID) -> Void
    ) {
        self.versions = versions
        self.compact = compact
        self.onRestore = onRestore
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(
                        String(
                            localized: "Switching to a previous version resets the prompt cache for subsequent turns in this conversation.",
                            bundle: .module
                        )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                    ForEach(versions) { version in
                        VersionCardView(
                            version: version,
                            compact: compact,
                            accentColor: theme.accentColor
                        ) {
                            onRestore(version.id)
                            dismiss()
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle(String(localized: "Previous Versions", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) {
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
    }
}

private struct VersionCardView: View {
    let version: AssistantReplyVersion
    let compact: Bool
    let accentColor: Color
    let onRestore: () -> Void

    @State private var showThoughts = false
    @State private var copied = false

    private static let timestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private var trimmedThoughts: String {
        version.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(Self.timestampFormatter.string(from: version.createdAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let model = version.modelLabel, !model.isEmpty {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(model)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            if !trimmedThoughts.isEmpty {
                DisclosureGroup(isExpanded: $showThoughts) {
                    Text(trimmedThoughts)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                } label: {
                    HStack(spacing: 5) {
                        Text(String(localized: "Thoughts", bundle: .module))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if version.thinkingDuration >= 1 {
                            Text("(\(Int(version.thinkingDuration.rounded()))s)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            AssistantMarkdownView(
                version.text,
                streamIdentity: "prev-\(version.id.uuidString)",
                isStreaming: false,
                compact: compact
            )

            Divider()

            HStack {
                Button {
                    AssistantPasteboard.copy(version.text)
                    withAnimation(.snappy(duration: 0.18)) { copied = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.snappy(duration: 0.18)) { copied = false }
                    }
                } label: {
                    Label(
                        copied
                            ? String(localized: "Copied", bundle: .module)
                            : String(localized: "Copy", bundle: .module),
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .green : .secondary)

                Spacer()

                Button(action: onRestore) {
                    Text(String(localized: "Use This Version", bundle: .module))
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentColor)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
    }
}
