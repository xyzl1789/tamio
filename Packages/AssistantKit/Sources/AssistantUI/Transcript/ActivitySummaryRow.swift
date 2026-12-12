//
//  ActivitySummaryRow.swift
//  AssistantUI
//
//  FlowDown-style ActivitySummaryRow + Operation Card visibility:
//  - Clean clickable header ("Thought for 6s and called 2 tools") with live
//    shimmer, rotating chevron, in-place disclosure, and hover-revealed Trace trigger.
//  - Live single-line reasoning tail or tool reason banner while collapsed.
//  - Gradient vertical timeline guide when expanded inline.
//  - Structured `AssistantOperationCardView` with pulsing status dot, target
//    chips, `sudo` badge, `$ command` strip, hover Copy/Insert/Run buttons, and
//    collapsible output preview with Full Trace link.
//

import AssistantKit
import SwiftUI

public struct ActivitySummaryRow: View, Equatable {
    public let summary: AssistantActivitySummary
    public let compact: Bool
    public let defaultExpandOperations: Bool
    public let onInspectTrace: () -> Void
    public let onInsertCommand: ((String) -> Void)?
    public let onRunCommand: ((String) -> Void)?
    private let hasInsertAction: Bool
    private let hasRunAction: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantHapticStrength) private var hapticStrength
    @State private var isExpandedLocally = false
    @State private var isHeaderHovered = false

    public init(
        summary: AssistantActivitySummary,
        compact: Bool = false,
        defaultExpandOperations: Bool = false,
        onInspectTrace: @escaping () -> Void,
        onInsertCommand: ((String) -> Void)? = nil,
        onRunCommand: ((String) -> Void)? = nil
    ) {
        self.summary = summary
        self.compact = compact
        self.defaultExpandOperations = defaultExpandOperations
        self.onInspectTrace = onInspectTrace
        self.onInsertCommand = onInsertCommand
        self.onRunCommand = onRunCommand
        self.hasInsertAction = onInsertCommand != nil
        self.hasRunAction = onRunCommand != nil
    }

    public nonisolated static func == (lhs: ActivitySummaryRow, rhs: ActivitySummaryRow) -> Bool {
        lhs.summary == rhs.summary
            && lhs.compact == rhs.compact
            && lhs.defaultExpandOperations == rhs.defaultExpandOperations
            && lhs.hasInsertAction == rhs.hasInsertAction
            && lhs.hasRunAction == rhs.hasRunAction
    }

    private var showsAllInline: Bool {
        summary.showsSteps || isExpandedLocally
    }

    public var body: some View {
        let showsInline = showsAllInline
        let prominentOps = (defaultExpandOperations && !showsInline) ? summary.operations : []
        let inlineSteps = showsInline ? summary.allInlineSteps : []

        VStack(alignment: .leading, spacing: 6) {
            headerBar

            if !prominentOps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(prominentOps) { op in
                        AssistantOperationCardView(
                            operation: op,
                            compact: compact,
                            onInsertCommand: onInsertCommand,
                            onRunCommand: onRunCommand,
                            onInspectTrace: onInspectTrace
                        )
                        .equatable()
                    }
                }
            }

            if !showsInline {
                if let banner = summary.banner, !banner.isEmpty, prominentOps.isEmpty {
                    liveBannerView(icon: "terminal", text: banner)
                } else if let tail = summary.liveReasoningTail, !tail.isEmpty {
                    liveBannerView(icon: "brain.head.profile", text: tail)
                }
            }

            if showsInline, !inlineSteps.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(inlineSteps) { step in
                        inlineStepView(step)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(
                            LinearGradient(
                                colors: [
                                    theme.accentColor.opacity(summary.isRunning ? 0.45 : 0.22),
                                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 2)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                AssistantHaptics.play(.selection, strength: hapticStrength)
                if summary.steps.isEmpty || summary.showsSteps {
                    onInspectTrace()
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.84)) {
                        isExpandedLocally.toggle()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if summary.isRunning {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: summary.failedToolCount > 0 ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.system(size: compact ? 11 : 12, weight: .medium))
                            .foregroundStyle(summary.failedToolCount > 0 ? Color.orange : Color.secondary.opacity(0.78))
                    }

                    ShimmerThinkingText(
                        summary.title,
                        isActive: summary.isRunning,
                        font: compact ? .caption.weight(.medium) : .subheadline.weight(.medium)
                    )

                    Image(systemName: "chevron.right")
                        .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showsAllInline ? 90 : 0))

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !summary.steps.isEmpty {
                Button(action: onInspectTrace) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                        .foregroundStyle(isHeaderHovered ? .primary : .tertiary)
                        .frame(width: 22, height: 20)
                        .background(
                            isHeaderHovered ? Color.primary.opacity(0.06) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(String(localized: "Inspect Activity Trace", bundle: .module))
                .opacity(isHeaderHovered || showsAllInline ? 1 : 0.45)
            }
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHeaderHovered = hovering }
        }
        #endif
    }

    private func liveBannerView(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(text)
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
        )
        .onTapGesture {
            if summary.steps.isEmpty {
                onInspectTrace()
            } else {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.84)) {
                    isExpandedLocally.toggle()
                }
            }
        }
    }

    @ViewBuilder
    private func inlineStepView(_ step: AssistantActivitySummary.InlineStep) -> some View {
        switch step.kind {
        case .thought:
            Text(step.text)
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(.secondary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case let .call(status, durationMs, targets):
            if let op = step.operation, op.isProminentOperation {
                AssistantOperationCardView(
                    operation: op,
                    compact: compact,
                    onInsertCommand: onInsertCommand,
                    onRunCommand: onRunCommand,
                    onInspectTrace: onInspectTrace
                )
                .equatable()
            } else {
                Button(action: onInspectTrace) {
                    HStack(alignment: .top, spacing: 6) {
                        statusGlyph(status)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.text)
                                .font(compact ? .caption2.weight(.medium) : .caption.weight(.medium))
                                .foregroundStyle(.primary.opacity(0.84))
                                .fixedSize(horizontal: false, vertical: true)

                            if !targets.isEmpty || durationMs > 0 {
                                HStack(spacing: 6) {
                                    ForEach(targets.prefix(4), id: \.self) { target in
                                        Text(target)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    if targets.count > 4 {
                                        Text("+\(targets.count - 4)")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.tertiary)
                                    }
                                    if durationMs > 0 {
                                        Text(formatDuration(durationMs))
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func statusGlyph(_ status: AssistantToolExecutionStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(_ ms: Int) -> String {
        ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms"
    }
}

// MARK: - Inline Structured Operation Card

public struct AssistantOperationCardView: View, Equatable {
    public let operation: AssistantActivitySummary.Operation
    public let compact: Bool
    public let onInsertCommand: ((String) -> Void)?
    public let onRunCommand: ((String) -> Void)?
    public let onInspectTrace: (() -> Void)?
    private let hasInsertAction: Bool
    private let hasRunAction: Bool
    private let hasInspectTraceAction: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.assistantTheme) private var theme
    @Environment(\.assistantHapticStrength) private var hapticStrength
    @State private var showOutput = false
    @State private var isHovered = false
    @State private var copied = false
    @State private var pulse = false

    public init(
        operation: AssistantActivitySummary.Operation,
        compact: Bool = false,
        onInsertCommand: ((String) -> Void)? = nil,
        onRunCommand: ((String) -> Void)? = nil,
        onInspectTrace: (() -> Void)? = nil
    ) {
        self.operation = operation
        self.compact = compact
        self.onInsertCommand = onInsertCommand
        self.onRunCommand = onRunCommand
        self.onInspectTrace = onInspectTrace
        self.hasInsertAction = onInsertCommand != nil
        self.hasRunAction = onRunCommand != nil
        self.hasInspectTraceAction = onInspectTrace != nil
    }

    public nonisolated static func == (lhs: AssistantOperationCardView, rhs: AssistantOperationCardView) -> Bool {
        lhs.operation == rhs.operation
            && lhs.compact == rhs.compact
            && lhs.hasInsertAction == rhs.hasInsertAction
            && lhs.hasRunAction == rhs.hasRunAction
            && lhs.hasInspectTraceAction == rhs.hasInspectTraceAction
    }

    private var statusColor: Color {
        switch operation.status {
        case .running: theme.accentColor
        case .succeeded: .green
        case .failed: .red
        case .denied: .orange
        case .cancelled: .secondary
        }
    }

    private var displayOutput: String {
        guard showOutput, operation.hasOutput else { return "" }
        let preview = operation.outputPreview(maxLines: 60)
        if preview.remainingLines > 0 {
            return preview.text + "\n" + String(localized: "+\(preview.remainingLines) more lines (open Trace for full output)", bundle: .module)
        }
        return preview.text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                statusBadge

                Text(operation.reason?.isEmpty == false ? operation.reason! : operation.title)
                    .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if operation.durationMs > 0 {
                    Text(formatDuration(operation.durationMs))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                #if os(macOS)
                if isHovered, let cmd = operation.command, !cmd.isEmpty {
                    HStack(spacing: 3) {
                        miniActionButton(copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy", bundle: .module)) {
                            AssistantPasteboard.copy(cmd)
                            AssistantHaptics.play(.success, strength: hapticStrength)
                            withAnimation(.snappy(duration: 0.18)) { copied = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.4))
                                withAnimation(.snappy(duration: 0.18)) { copied = false }
                            }
                        }
                        if let onInsertCommand {
                            miniActionButton("text.insert", help: String(localized: "Insert", bundle: .module)) {
                                onInsertCommand(cmd)
                            }
                        }
                        if let onRunCommand {
                            miniActionButton("play.fill", help: String(localized: "Run", bundle: .module)) {
                                onRunCommand(cmd)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
                #else
                if let cmd = operation.command, !cmd.isEmpty {
                    HStack(spacing: 4) {
                        miniActionButton(copied ? "checkmark" : "doc.on.doc", help: String(localized: "Copy", bundle: .module)) {
                            AssistantPasteboard.copy(cmd)
                            AssistantHaptics.play(.success, strength: hapticStrength)
                            withAnimation(.snappy(duration: 0.18)) { copied = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.4))
                                withAnimation(.snappy(duration: 0.18)) { copied = false }
                            }
                        }
                        if let onInsertCommand {
                            miniActionButton("text.insert", help: String(localized: "Insert", bundle: .module)) {
                                onInsertCommand(cmd)
                            }
                        }
                        if let onRunCommand {
                            miniActionButton("play.fill", help: String(localized: "Run", bundle: .module)) {
                                onRunCommand(cmd)
                            }
                        }
                    }
                }
                #endif
            }

            if !operation.targets.isEmpty || operation.elevated {
                HStack(spacing: 5) {
                    if operation.elevated {
                        Text("sudo")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    ForEach(operation.targets.prefix(4), id: \.self) { target in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(statusColor.opacity(0.85))
                                .frame(width: 5, height: 5)
                            Text(target)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                    }
                    if operation.targets.count > 4 {
                        Text("+\(operation.targets.count - 4)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            if let cmd = operation.command, !cmd.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("$")
                        .font(.system(size: compact ? 11 : 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(statusColor)
                    Text(cmd)
                        .font(.system(size: compact ? 11 : 11.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.92))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }

            if operation.hasOutput {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Button {
                            AssistantHaptics.play(.selection, strength: hapticStrength)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                                showOutput.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(showOutput ? 90 : 0))
                                Text(showOutput
                                    ? String(localized: "Hide Output", bundle: .module)
                                    : String(localized: "Output (\(operation.outputLineCount) lines)", bundle: .module))
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if let onInspectTrace {
                            Button(action: onInspectTrace) {
                                Text(String(localized: "Full Trace", bundle: .module))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.accentColor.opacity(0.9))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if showOutput {
                        ScrollView([.horizontal, .vertical], showsIndicators: false) {
                            Text(displayOutput)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(operation.isError ? Color.red.opacity(0.92) : Color.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 210)
                        .padding(8)
                        .background(
                            Color.black.opacity(colorScheme == .dark ? 0.28 : 0.045),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .padding(9)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    operation.status == .running
                        ? statusColor.opacity(0.42)
                        : (isHovered ? Color.primary.opacity(0.16) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)),
                    lineWidth: operation.status == .running ? 1.0 : 0.6
                )
        )
        #if os(macOS)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
        #endif
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch operation.status {
        case .running:
            ZStack {
                if !reduceMotion && scenePhase == .active {
                    Circle()
                        .fill(theme.accentColor.opacity(0.28))
                        .frame(width: 14, height: 14)
                        .scaleEffect(pulse ? 1.35 : 0.85)
                        .opacity(pulse ? 0.15 : 0.8)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                                pulse = true
                            }
                        }
                        .onDisappear { pulse = false }
                }
                Circle()
                    .fill(theme.accentColor)
                    .frame(width: 7, height: 7)
            }
            .frame(width: 14, height: 14)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
        case .denied:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func miniActionButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 20)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func formatDuration(_ ms: Int) -> String {
        ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms"
    }
}
