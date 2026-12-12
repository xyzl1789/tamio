//
//  ToolApprovalCardView.swift
//  AssistantUI
//
//  FlowDown-style in-place Tool Approval card:
//  - Renders inside the composer card container when a tool awaits approval.
//  - Displays tool icon, title, source, color-coded risk badge, risk warnings,
//    "Why" pill + model reason, target chips with live green dot, scrollable
//    full command/parameters (with Raw JSON toggle), and fixed decision footer
//    (`Don't Allow`, optional `Allow 1 Hour`, and `Allow` / `Allow Destructive`).
//

import AssistantKit
import SwiftUI

public struct ToolApprovalCardView: View {
    public let request: AssistantApprovalRequest
    public let compact: Bool
    public let onDecision: (AssistantApprovalDecision) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantHapticStrength) private var hapticStrength
    @State private var showRawArguments = false

    public init(
        request: AssistantApprovalRequest,
        compact: Bool = false,
        onDecision: @escaping (AssistantApprovalDecision) -> Void
    ) {
        self.request = request
        self.compact = compact
        self.onDecision = onDecision
    }

    private var riskTint: Color {
        switch request.risk.level {
        case .readOnly: .green
        case .modify: .orange
        case .destructive: .red
        }
    }

    private var extraArgumentRows: [ToolArgumentLabel.Row] {
        let rows = ToolArgumentLabel.rows(
            of: request.argumentsJSON,
            order: request.argumentOrder,
            title: request.title
        )
        let trimmedDetail = request.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            if row.label == ToolArgumentLabel.known("reason") { return false }
            if !trimmedDetail.isEmpty && row.value.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedDetail {
                return false
            }
            return true
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            // Header: Icon + Title + Source + Risk Badge + Raw JSON toggle
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: request.isDestructive ? "exclamationmark.shield.fill" : request.icon)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .foregroundStyle(riskTint)

                VStack(alignment: .leading, spacing: 1) {
                    Text(request.title)
                        .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let source = request.source, !source.isEmpty {
                        Text(source)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 6)

                if !request.argumentsJSON.isEmpty, request.argumentsJSON != "{}" {
                    Button {
                        showRawArguments.toggle()
                    } label: {
                        Image(systemName: showRawArguments ? "list.bullet.rectangle" : "curlybraces")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(5)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .help(showRawArguments
                        ? String(localized: "Show Formatted Parameters", bundle: .module)
                        : String(localized: "Show Raw JSON", bundle: .module))
                }

                Text(request.risk.level.localizedLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(riskTint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(riskTint.opacity(colorScheme == .dark ? 0.22 : 0.14), in: Capsule())
            }

            // Risk classifier reasons
            if !request.risk.reasons.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: request.isDestructive ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(riskTint)
                        .padding(.top, 1.5)
                    Text(request.risk.reasons.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(request.isDestructive ? riskTint : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Model-supplied `reason`
            if let reason = request.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text(String(localized: "Why", bundle: .module))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    AssistantBoundedScrollView(maxHeight: compact ? 54 : 72, showsIndicators: false) {
                        Text(reason)
                            .font(compact ? .caption : .callout)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            // Target Chips
            if !request.targets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(request.targets, id: \.self) { target in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                                Text(target)
                                    .font(.caption2.monospaced().weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }
                }
            }

            // Scrollable Command / Parameter Detail Block (bounded height, never truncated)
            let trimmedDetail = request.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            if showRawArguments {
                AssistantBoundedScrollView(maxHeight: compact ? 150 : 210) {
                    Text(request.argumentsJSON)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(riskTint.opacity(0.22), lineWidth: 0.5)
                )
            } else if !trimmedDetail.isEmpty || !extraArgumentRows.isEmpty {
                AssistantBoundedScrollView(maxHeight: compact ? 150 : 210) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !trimmedDetail.isEmpty {
                            Text(trimmedDetail)
                                .font(.system(compact ? .caption2 : .caption, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !extraArgumentRows.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(extraArgumentRows) { row in
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let label = row.label {
                                            Text(label)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(row.value)
                                            .font(row.isMonospaced ? .system(.caption2, design: .monospaced) : .caption)
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(.top, trimmedDetail.isEmpty ? 0 : 4)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(riskTint.opacity(0.22), lineWidth: 0.5)
                )
            }

            // Fixed Decision Footer
            HStack(spacing: 8) {
                Button(role: .destructive) {
                    AssistantHaptics.play(.warning, strength: hapticStrength)
                    onDecision(.deny)
                } label: {
                    Text(String(localized: "Don't Allow", bundle: .module))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: compact ? .infinity : nil)
                }
                .buttonStyle(.bordered)
                .controlSize(compact ? .small : .regular)
                #if os(macOS)
                .keyboardShortcut(.escape, modifiers: [])
                #endif

                if request.allowsOneHourTrust, !request.isDestructive {
                    Button {
                        AssistantHaptics.play(.success, strength: hapticStrength)
                        onDecision(.approveForOneHour)
                    } label: {
                        Text(String(localized: "Allow 1 Hour", bundle: .module))
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(compact ? .small : .regular)
                }

                Spacer(minLength: 4)

                Button {
                    AssistantHaptics.play(request.isDestructive ? .warning : .success, strength: hapticStrength)
                    onDecision(.approve)
                } label: {
                    Label(
                        request.isDestructive
                            ? String(localized: "Allow Destructive", bundle: .module)
                            : String(localized: "Allow", bundle: .module),
                        systemImage: request.isDestructive ? "exclamationmark.triangle.fill" : "checkmark"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(request.isDestructive ? .red : theme.accentColor)
                .controlSize(compact ? .small : .regular)
            }
            .padding(.top, 2)
        }
        .padding(compact ? 11 : 14)
    }
}
