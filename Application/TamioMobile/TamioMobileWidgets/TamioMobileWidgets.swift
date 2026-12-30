//
//  TamioMobileWidgets.swift
//  TamioMobileWidgets
//
//  Adaptive iOS 26 Liquid Glass Dynamic Island, Lock Screen / Notification
//  Banner Live Activity, and Swiss-minimalist Quick Launch Home & Lock Screen
//  widgets for Tamio (zero extra entitlements / App Groups required).
//

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TamioMobileWidgets: WidgetBundle {
    var body: some Widget {
        TamioSessionLiveActivity()
        TamioQuickLaunchWidget()
    }
}

// MARK: - Adaptive Palette (Dynamic UIColor for Live Display-Time Resolution)

private func dynamicActivityColor(dark: UIColor, light: UIColor) -> Color {
    Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? dark : light
    })
}

private struct TamioActivityPalette {
    let isDynamic: Bool
    let isApproval: Bool
    let isAOD: Bool

    static let islandDark = TamioActivityPalette(isDynamic: false, isApproval: false, isAOD: false)

    static func lockScreen(isApproval: Bool, isAOD: Bool) -> TamioActivityPalette {
        TamioActivityPalette(isDynamic: true, isApproval: isApproval, isAOD: isAOD)
    }

    var primaryText: Color {
        isDynamic
            ? dynamicActivityColor(dark: .white, light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 1))
            : .white
    }

    var secondaryText: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.68), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.60))
            : .white.opacity(0.64)
    }

    var tertiaryText: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.45), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.38))
            : .white.opacity(0.42)
    }

    var cardFill: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.08), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.045))
            : .white.opacity(0.075)
    }

    var pillFill: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.12), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.065))
            : .white.opacity(0.11)
    }

    var hairline: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.14), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.09))
            : .white.opacity(0.12)
    }

    var trackFill: Color {
        isDynamic
            ? dynamicActivityColor(dark: UIColor.white.withAlphaComponent(0.16), light: UIColor(red: 0.067, green: 0.071, blue: 0.102, alpha: 0.10))
            : .white.opacity(0.13)
    }

    var dotRingColor: Color {
        isDynamic
            ? dynamicActivityColor(
                dark: UIColor(red: 0.067, green: 0.075, blue: 0.110, alpha: 1),
                light: UIColor(red: 0.975, green: 0.978, blue: 0.992, alpha: 1)
            )
            : Color(red: 0.067, green: 0.075, blue: 0.110)
    }

    var reviewButtonText: Color {
        isDynamic
            ? dynamicActivityColor(dark: .black, light: .white)
            : .black
    }

    var sshCountTint: Color {
        isDynamic
            ? dynamicActivityColor(
                dark: UIColor(red: 0.48, green: 0.72, blue: 1.0, alpha: 1),
                light: UIColor(red: 0.26, green: 0.48, blue: 0.96, alpha: 1)
            )
            : Color(red: 0.48, green: 0.72, blue: 1.0)
    }
}

private let adaptiveActivityBackground = Color(uiColor: UIColor { traits in
    if traits.userInterfaceStyle == .dark {
        return UIColor(red: 0.067, green: 0.075, blue: 0.110, alpha: 0.88)
    }
    return UIColor(red: 0.975, green: 0.978, blue: 0.992, alpha: 0.90)
})

private let adaptiveApprovalBackground = Color(uiColor: UIColor { traits in
    if traits.userInterfaceStyle == .dark {
        return UIColor(red: 0.18, green: 0.12, blue: 0.05, alpha: 0.92)
    }
    return UIColor(red: 1.0, green: 0.96, blue: 0.90, alpha: 0.94)
})

private let widgetGroupedBackground = Color(uiColor: .systemGroupedBackground)
private let widgetCardBackground = Color(uiColor: .secondarySystemGroupedBackground)

// MARK: - Live Activity (Dynamic Island + Notification Banner / Lock Screen)

struct TamioSessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TamioSessionAttributes.self) { context in
            LockScreenLiveActivityView(context: context)
                .widgetURL(deepLinkURL(for: context.state))
                .activityBackgroundTint(backgroundTint(for: context.state))
                .activitySystemActionForegroundColor(
                    Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .label })
                )
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if context.state.mode == .aiAssistant {
                        aiExpandedLeading(state: context.state)
                    } else {
                        sshExpandedLeading(state: context.state)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.mode == .aiAssistant {
                        aiExpandedTrailing(context: context)
                    } else {
                        sshExpandedTrailing(context: context)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.mode == .aiAssistant {
                        aiExpandedBottom(state: context.state)
                    } else {
                        sshExpandedBottom(state: context.state)
                    }
                }
            } compactLeading: {
                if context.state.mode == .aiAssistant {
                    aiCompactLeading(state: context.state)
                } else {
                    sshCompactLeading(state: context.state)
                }
            } compactTrailing: {
                if context.state.mode == .aiAssistant {
                    aiCompactTrailing(context: context)
                } else {
                    sshCompactTrailing(state: context.state)
                }
            } minimal: {
                if context.state.mode == .aiAssistant {
                    aiMinimal(state: context.state)
                } else {
                    sshMinimal(state: context.state)
                }
            }
            .keylineTint(islandKeylineTint(for: context.state))
            .widgetURL(deepLinkURL(for: context.state))
        }
    }

    // MARK: - AI Assistant Dynamic Island

    private func aiExpandedLeading(state: TamioSessionAttributes.ContentState) -> some View {
        let phase = state.aiPhase ?? .thinking
        return HStack(spacing: 10) {
            aiBadgeIcon(
                phase: phase,
                hasCommand: isShellPreview(state.aiCommandPreview),
                size: 34,
                dotRingColor: .black,
                showsGlow: false
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(state.primaryHost)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                let subtitle = state.aiModelName ?? state.endpoint
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 2)
    }

    private func aiExpandedTrailing(context: ActivityViewContext<TamioSessionAttributes>) -> some View {
        let state = context.state
        let phase = state.aiPhase ?? .thinking
        let accent = aiPhaseAccentColor(phase, isDark: true)
        let startedAt = state.aiStartedAt ?? context.attributes.startedAt

        return VStack(alignment: .trailing, spacing: 4) {
            if isActiveAIPhase(phase) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(aiPhaseDotColor(phase))
                        .frame(width: 5.5, height: 5.5)

                    Text(startedAt, style: .timer)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 38, alignment: .trailing)
                }
            } else {
                HStack(spacing: 3.5) {
                    Image(systemName: phase == .failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(phase == .failed ? String(localized: "Failed") : String(localized: "Done"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }

            HStack(spacing: 4) {
                Text(isActiveAIPhase(phase) ? aiPhaseShortBadge(phase) : "Tamio AI")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.3)
                    .foregroundStyle(accent)
                    .minimumScaleFactor(0.85)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(accent.opacity(0.20), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.5)
                    }

                if state.activeCount > 1 {
                    Text("×\(state.activeCount)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.14), in: Capsule())
                }
            }
        }
        .padding(.trailing, 2)
    }

    private func aiExpandedBottom(state: TamioSessionAttributes.ContentState) -> some View {
        let phase = state.aiPhase ?? .thinking
        let accent = aiPhaseAccentColor(phase, isDark: true)
        let statusLine = (state.aiCommandPreview?.isEmpty == false) ? state.aiCommandPreview! : state.detail
        let isCommand = isShellPreview(state.aiCommandPreview)

        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: aiBottomStatusIcon(phase: phase, isCommand: isCommand))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)

                Text(statusLine)
                    .font(isCommand ? .caption.monospaced() : .caption)
                    .foregroundStyle(.white.opacity(phase == .awaitingApproval ? 0.96 : 0.86))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if phase == .awaitingApproval {
                HStack(spacing: 3) {
                    Text(String(localized: "Review"))
                        .font(.system(size: 10, weight: .bold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3)
                .background(accent, in: Capsule())
            } else if let hosts = state.aiTargetHosts, !hosts.isEmpty {
                HStack(spacing: 3.5) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                    Text(hosts)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                }
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(.white.opacity(0.11), in: Capsule())
            } else if let steps = state.aiStepCount, steps > 0 {
                Text(steps == 1 ? String(localized: "1 step") : String(localized: "\(steps) steps"))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.80))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            if phase != .awaitingApproval, state.backgroundSessionCount > 0 {
                Text(String(localized: "\(state.backgroundSessionCount) SSH"))
                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color(red: 0.45, green: 0.72, blue: 1.0))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color(red: 0.45, green: 0.72, blue: 1.0).opacity(0.18), in: Capsule())
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            phase == .awaitingApproval ? accent.opacity(0.18) : Color.white.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    phase == .awaitingApproval ? accent.opacity(0.48) : Color.white.opacity(0.10),
                    lineWidth: 0.65
                )
        }
        .padding(.top, 2)
    }

    private func aiCompactLeading(state: TamioSessionAttributes.ContentState) -> some View {
        let phase = state.aiPhase ?? .thinking
        return Image(systemName: aiPhaseSymbol(phase: phase, hasCommand: isShellPreview(state.aiCommandPreview)))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(aiPhaseAccentColor(phase, isDark: true))
            .padding(.leading, 2)
    }

    @ViewBuilder
    private func aiCompactTrailing(context: ActivityViewContext<TamioSessionAttributes>) -> some View {
        let state = context.state
        let phase = state.aiPhase ?? .thinking
        let accent = aiPhaseAccentColor(phase, isDark: true)
        let startedAt = state.aiStartedAt ?? context.attributes.startedAt

        switch phase {
        case .awaitingApproval:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(accent.opacity(0.24), in: Capsule())
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.trailing, 2)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.trailing, 2)
        case .thinking, .runningTool, .responding:
            Text(startedAt, style: .timer)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(accent)
                .contentTransition(.numericText())
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 32, maxWidth: 44, alignment: .trailing)
                .padding(.trailing, 2)
        }
    }

    private func aiMinimal(state: TamioSessionAttributes.ContentState) -> some View {
        let phase = state.aiPhase ?? .thinking
        return ZStack(alignment: .bottomTrailing) {
            Image(systemName: aiPhaseSymbol(phase: phase, hasCommand: isShellPreview(state.aiCommandPreview)))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(aiPhaseAccentColor(phase, isDark: true))
            Circle()
                .fill(aiPhaseDotColor(phase))
                .frame(width: 5, height: 5)
                .overlay {
                    Circle().stroke(.black, lineWidth: 1.2)
                }
                .offset(x: 2, y: 1.5)
        }
    }

    // MARK: - SSH / Ghost Remote Dynamic Island

    private func sshExpandedLeading(state: TamioSessionAttributes.ContentState) -> some View {
        HStack(spacing: 10) {
            sessionBadgeIcon(
                isGhostRemote: state.isGhostRemote,
                size: 34,
                dotRingColor: .black,
                showsGlow: false
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if !state.countryFlag.isEmpty {
                        Text(state.countryFlag)
                            .font(.caption)
                    }
                    Text(state.primaryHost)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if !state.endpoint.isEmpty {
                    Text(state.endpoint)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 2)
    }

    private func sshExpandedTrailing(context: ActivityViewContext<TamioSessionAttributes>) -> some View {
        let accent = sessionAccentColor(for: context.state, isDark: true)
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(red: 0.24, green: 0.86, blue: 0.52))
                    .frame(width: 5.5, height: 5.5)
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 38, alignment: .trailing)
            }

            Text(context.state.activeCount == 1 ? String(localized: "SSH LIVE") : String(localized: "\(context.state.activeCount) TABS"))
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.3)
                .foregroundStyle(accent)
                .minimumScaleFactor(0.85)
                .lineLimit(1)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(accent.opacity(0.20), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.5)
                }
        }
        .padding(.trailing, 2)
    }

    private func sshExpandedBottom(state: TamioSessionAttributes.ContentState) -> some View {
        let accent = sessionAccentColor(for: state, isDark: true)
        return Group {
            if let cpu = state.cpuPercent, let mem = state.memPercent {
                HStack(spacing: 8) {
                    telemetryMetricCard(
                        icon: "cpu",
                        label: "CPU",
                        percent: cpu,
                        palette: .islandDark,
                        compact: true
                    )
                    telemetryMetricCard(
                        icon: "memorychip",
                        label: String(localized: "MEM"),
                        percent: mem,
                        palette: .islandDark,
                        compact: true
                    )
                }
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: state.isGhostRemote ? "bolt.horizontal.fill" : "chevron.right.square.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                        Text(state.detail)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("Tamio")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                }
            }
        }
        .padding(.top, 2)
    }

    private func sshCompactLeading(state: TamioSessionAttributes.ContentState) -> some View {
        Image(systemName: state.isGhostRemote ? "bolt.horizontal.fill" : "terminal.fill")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(sessionAccentColor(for: state, isDark: true))
            .padding(.leading, 2)
    }

    @ViewBuilder
    private func sshCompactTrailing(state: TamioSessionAttributes.ContentState) -> some View {
        if let cpu = state.cpuPercent, state.activeCount == 1 {
            let clamped = min(max(cpu, 0), 100)
            let tint = metricColor(for: clamped, isDark: true)
            compactCPURing(percent: clamped, tint: tint)
                .padding(.trailing, 1)
        } else {
            Text("\(state.activeCount)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(sessionAccentColor(for: state, isDark: true).opacity(0.36), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(sessionAccentColor(for: state, isDark: true).opacity(0.45), lineWidth: 0.5)
                }
        }
    }

    private func sshMinimal(state: TamioSessionAttributes.ContentState) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: state.isGhostRemote ? "bolt.horizontal.fill" : "terminal.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(sessionAccentColor(for: state, isDark: true))
            Circle()
                .fill(Color(red: 0.24, green: 0.86, blue: 0.52))
                .frame(width: 5, height: 5)
                .overlay {
                    Circle().stroke(.black, lineWidth: 1.2)
                }
                .offset(x: 2, y: 1.5)
        }
    }

    // MARK: - Helpers

    private func deepLinkURL(for state: TamioSessionAttributes.ContentState) -> URL? {
        switch state.mode {
        case .aiAssistant:
            URL(string: "tamio://assistant/\(state.primarySessionID)")
        case .ssh, .ghostRemote:
            URL(string: "tamio://session/\(state.primarySessionID)")
        }
    }

    private func backgroundTint(for state: TamioSessionAttributes.ContentState) -> Color {
        if state.mode == .aiAssistant, state.aiPhase == .awaitingApproval {
            return adaptiveApprovalBackground
        }
        return adaptiveActivityBackground
    }

    private func islandKeylineTint(for state: TamioSessionAttributes.ContentState) -> Color {
        if state.mode == .aiAssistant {
            return aiPhaseAccentColor(state.aiPhase ?? .thinking, isDark: true).opacity(0.55)
        }
        return sessionAccentColor(for: state, isDark: true).opacity(0.45)
    }
}

// MARK: - Lock Screen, StandBy & Notification Banner View

private struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<TamioSessionAttributes>
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var palette: TamioActivityPalette {
        .lockScreen(
            isApproval: context.state.mode == .aiAssistant && context.state.aiPhase == .awaitingApproval,
            isAOD: isLuminanceReduced
        )
    }

    var body: some View {
        Group {
            if context.state.mode == .aiAssistant {
                aiLockScreenBody
            } else {
                sshLockScreenBody
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .opacity(isLuminanceReduced ? 0.82 : 1)
    }

    private var aiLockScreenBody: some View {
        let state = context.state
        let p = palette
        let phase = state.aiPhase ?? .thinking
        let accent = aiPhaseAccentColor(phase, isDark: nil)
        let startedAt = state.aiStartedAt ?? context.attributes.startedAt
        let isCommand = isShellPreview(state.aiCommandPreview)
        let primaryStatus = (state.aiCommandPreview?.isEmpty == false) ? state.aiCommandPreview! : state.detail

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 11) {
                aiBadgeIcon(
                    phase: phase,
                    hasCommand: isCommand,
                    size: 40,
                    dotRingColor: p.dotRingColor,
                    showsGlow: !p.isAOD
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(state.primaryHost)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.primaryText)
                            .lineLimit(1)

                        Text(aiPhaseShortBadge(phase))
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.35)
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: true)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(accent.opacity(0.18), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 0.5)
                            }
                    }

                    HStack(spacing: 5) {
                        let modelText = state.aiModelName ?? state.endpoint
                        if !modelText.isEmpty {
                            Text(modelText)
                                .font(.caption)
                                .foregroundStyle(p.secondaryText)
                                .lineLimit(1)
                        }
                        if let hosts = state.aiTargetHosts, !hosts.isEmpty {
                            Text("·")
                                .font(.caption)
                                .foregroundStyle(p.tertiaryText)
                            HStack(spacing: 3) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 9))
                                    .foregroundStyle(p.secondaryText)
                                Text(hosts)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(p.primaryText.opacity(0.84))
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(aiPhaseDotColor(phase))
                        .frame(width: 6, height: 6)
                    if isActiveAIPhase(phase) {
                        Text(startedAt, style: .timer)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(p.primaryText)
                            .contentTransition(.numericText())
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 40, alignment: .trailing)
                            .fixedSize(horizontal: true, vertical: true)
                    } else {
                        Text(phase == .failed ? String(localized: "Failed") : String(localized: "Done"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                }
                .padding(.horizontal, 9.5)
                .padding(.vertical, 5.5)
                .background(p.pillFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(p.hairline, lineWidth: 0.5)
                }
                .fixedSize(horizontal: true, vertical: true)
            }

            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: aiBottomStatusIcon(phase: phase, isCommand: isCommand))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(primaryStatus)
                        .font(isCommand ? .caption.monospaced() : .caption)
                        .foregroundStyle(p.primaryText.opacity(phase == .awaitingApproval ? 0.96 : 0.88))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if phase == .awaitingApproval {
                    HStack(spacing: 3) {
                        Text(String(localized: "Review"))
                            .font(.caption2.weight(.bold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(p.reviewButtonText)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .background(accent, in: Capsule())
                } else {
                    if let steps = state.aiStepCount, steps > 0 {
                        Text(steps == 1 ? String(localized: "1 step") : String(localized: "\(steps) steps"))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(p.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(p.pillFill, in: Capsule())
                    }

                    if state.activeCount > 1 {
                        Text(String(localized: "\(state.activeCount) tasks"))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(accent.opacity(0.18), in: Capsule())
                    } else if state.backgroundSessionCount > 0 {
                        let sshTint = p.sshCountTint
                        Text(String(localized: "\(state.backgroundSessionCount) SSH"))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(sshTint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(sshTint.opacity(0.18), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                phase == .awaitingApproval ? accent.opacity(0.15) : p.cardFill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        phase == .awaitingApproval ? accent.opacity(0.45) : p.hairline,
                        lineWidth: phase == .awaitingApproval ? 0.8 : 0.55
                    )
            }
        }
    }

    private var sshLockScreenBody: some View {
        let state = context.state
        let p = palette
        let accent = sessionAccentColor(for: state, isDark: nil)

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 11) {
                sessionBadgeIcon(
                    isGhostRemote: state.isGhostRemote,
                    size: 40,
                    dotRingColor: p.dotRingColor,
                    showsGlow: !p.isAOD
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if !state.countryFlag.isEmpty {
                            Text(state.countryFlag)
                                .font(.footnote)
                        }
                        Text(state.primaryHost)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.primaryText)
                            .lineLimit(1)

                        Text(state.isGhostRemote ? String(localized: "REMOTE") : String(localized: "SSH"))
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.4)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.18), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 0.5)
                            }
                    }

                    if !state.endpoint.isEmpty {
                        Text(state.endpoint)
                            .font(.caption.monospaced())
                            .foregroundStyle(p.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 0.20, green: 0.82, blue: 0.48))
                        .frame(width: 6, height: 6)
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(p.primaryText)
                        .contentTransition(.numericText())
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 40, alignment: .trailing)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(p.pillFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(p.hairline, lineWidth: 0.5)
                }
            }

            HStack(spacing: 8) {
                if let cpu = state.cpuPercent, let mem = state.memPercent {
                    telemetryMetricCard(
                        icon: "cpu",
                        label: "CPU",
                        percent: cpu,
                        palette: p,
                        compact: false
                    )
                    telemetryMetricCard(
                        icon: "memorychip",
                        label: String(localized: "MEM"),
                        percent: mem,
                        palette: p,
                        compact: false
                    )
                } else {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                        Text(state.detail)
                            .font(.caption)
                            .foregroundStyle(p.primaryText.opacity(0.82))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(p.cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(p.hairline, lineWidth: 0.55)
                    }
                }

                if state.activeCount > 1 || state.cpuPercent == nil {
                    VStack(spacing: 1) {
                        Text("\(state.activeCount)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(p.primaryText)
                        Text(state.activeCount == 1 ? String(localized: "session") : String(localized: "sessions"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(p.secondaryText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(p.cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(p.hairline, lineWidth: 0.55)
                    }
                }
            }
        }
    }
}

// MARK: - Home Screen & Lock Screen Quick Launch Widget (Zero Entitlements)

struct TamioQuickLaunchEntry: TimelineEntry {
    let date: Date
}

struct TamioQuickLaunchProvider: TimelineProvider {
    func placeholder(in _: Context) -> TamioQuickLaunchEntry {
        TamioQuickLaunchEntry(date: .now)
    }

    func getSnapshot(in _: Context, completion: @escaping (TamioQuickLaunchEntry) -> Void) {
        completion(TamioQuickLaunchEntry(date: .now))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<TamioQuickLaunchEntry>) -> Void) {
        completion(Timeline(entries: [TamioQuickLaunchEntry(date: .now)], policy: .never))
    }
}

struct TamioQuickLaunchWidget: Widget {
    static let kind = "sb.moe.tamio.quicklaunch"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TamioQuickLaunchProvider()) { _ in
            TamioQuickLaunchWidgetView()
        }
        .configurationDisplayName(String(localized: "Tamio Quick Launch"))
        .description(String(localized: "Jump straight into your servers, sessions, overview, or AI assistant."))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

private struct TamioQuickLaunchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { Color(uiColor: .label) }
    private var secondaryInk: Color { Color(uiColor: .secondaryLabel) }
    private var tileFill: Color { widgetCardBackground }
    private var tileBorder: Color {
        dynamicActivityColor(
            dark: UIColor.white.withAlphaComponent(0.08),
            light: UIColor.black.withAlphaComponent(0.05)
        )
    }

    var body: some View {
        switch family {
        case .systemSmall:
            smallBody
                .containerBackground(for: .widget) {
                    widgetGroupedBackground
                }
        case .systemMedium:
            mediumBody
                .containerBackground(for: .widget) {
                    widgetGroupedBackground
                }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                TamioBrandMarkView(isDark: true, monochrome: true)
                    .frame(width: 28, height: 28)
                    .widgetAccentable()
            }
            .widgetURL(URL(string: "tamio://servers"))
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                TamioBrandMarkView(isDark: true, monochrome: true)
                    .frame(width: 26, height: 26)
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text("Tamio")
                        .font(.headline.weight(.semibold))
                    Text(String(localized: "SSH · SFTP · AI"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .widgetURL(URL(string: "tamio://servers"))
            .containerBackground(for: .widget) { Color.clear }
        default:
            smallBody
                .containerBackground(for: .widget) {
                    widgetGroupedBackground
                }
        }
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                TamioBrandMarkView(isDark: isDark, monochrome: false)
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0.5) {
                    Text("Tamio")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(ink)
                    Text("SSH · SFTP · AI")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                }
            }

            Spacer(minLength: 8)

            VStack(spacing: 7) {
                Link(destination: URL(string: "tamio://servers")!) {
                    compactActionPill(
                        title: String(localized: "Servers"),
                        symbol: "server.rack",
                        tint: Color(red: 0.24, green: 0.42, blue: 0.96)
                    )
                }
                Link(destination: URL(string: "tamio://assistant")!) {
                    compactActionPill(
                        title: String(localized: "AI Assistant"),
                        symbol: "sparkles",
                        tint: Color(red: 0.48, green: 0.34, blue: 0.96)
                    )
                }
            }
        }
        .padding(2)
    }

    private var mediumBody: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                TamioBrandMarkView(isDark: isDark, monochrome: false)
                    .frame(width: 38, height: 38)
                Spacer(minLength: 4)
                Text("Tamio")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(ink)
                Text(String(localized: "Quick Launch"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
            }
            .frame(width: 82, alignment: .leading)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    widgetTile(
                        title: String(localized: "Overview"),
                        symbol: "square.grid.2x2.fill",
                        tint: Color(red: 0.14, green: 0.56, blue: 0.98),
                        url: "tamio://home"
                    )
                    widgetTile(
                        title: String(localized: "Servers"),
                        symbol: "server.rack",
                        tint: Color(red: 0.24, green: 0.38, blue: 0.94),
                        url: "tamio://servers"
                    )
                }
                HStack(spacing: 8) {
                    widgetTile(
                        title: String(localized: "AI Assistant"),
                        symbol: "sparkles",
                        tint: Color(red: 0.50, green: 0.32, blue: 0.96),
                        url: "tamio://assistant"
                    )
                    widgetTile(
                        title: String(localized: "Sessions"),
                        symbol: "terminal.fill",
                        tint: Color(red: 0.08, green: 0.72, blue: 0.44),
                        url: "tamio://sessions"
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(2)
    }

    private func compactActionPill(title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: "arrow.up.right")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(secondaryInk)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9.5)
        .background(tileFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tileBorder, lineWidth: 0.5)
        }
        .shadow(color: isDark ? .clear : .black.opacity(0.03), radius: 2, y: 1)
    }

    private func widgetTile(title: String, symbol: String, tint: Color, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tint.opacity(isDark ? 0.22 : 0.13))
                            .frame(width: 24, height: 24)
                        Image(systemName: symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(secondaryInk)
                }
                Spacer(minLength: 4)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(tileFill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(tileBorder, lineWidth: 0.5)
            }
            .shadow(color: isDark ? .clear : .black.opacity(0.03), radius: 2, y: 1)
        }
    }
}

/// Swiss geometric Tamio mark mirroring `Resources/Tamio.icon` (Light/Dark/Monochrome).
private struct TamioBrandMarkView: View {
    let isDark: Bool
    let monochrome: Bool

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let strokeW = s * 0.175

            let chevronColor: Color = monochrome ? .primary : (isDark ? .white : Color(red: 0.067, green: 0.071, blue: 0.102))
            let linkColor: Color = monochrome ? .primary.opacity(0.65) : (isDark ? Color(red: 0.36, green: 0.44, blue: 0.98) : Color(red: 0.22, green: 0.28, blue: 0.80))
            let blueDot: Color = monochrome ? .primary : Color(red: 0.10, green: 0.60, blue: 0.98)
            let greenDot: Color = monochrome ? .primary.opacity(0.8) : Color(red: 0.09, green: 0.72, blue: 0.42)

            // Smooth curved bridge from bottom chevron tip up to the primary blue node.
            var link = Path()
            link.move(to: CGPoint(x: s * 0.22, y: s * 0.78))
            link.addQuadCurve(
                to: CGPoint(x: s * 0.66, y: s * 0.43),
                control: CGPoint(x: s * 0.52, y: s * 0.79)
            )
            ctx.stroke(link, with: .color(linkColor), style: StrokeStyle(lineWidth: strokeW * 0.82, lineCap: .round, lineJoin: .round))

            // Primary prompt chevron (`>`).
            var chevron = Path()
            chevron.move(to: CGPoint(x: s * 0.22, y: s * 0.22))
            chevron.addLine(to: CGPoint(x: s * 0.47, y: s * 0.49))
            chevron.addLine(to: CGPoint(x: s * 0.22, y: s * 0.78))
            ctx.stroke(chevron, with: .color(chevronColor), style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round))

            // Primary endpoint dot.
            let blueR = s * 0.135
            ctx.fill(
                Path(ellipseIn: CGRect(x: s * 0.69 - blueR, y: s * 0.40 - blueR, width: blueR * 2, height: blueR * 2)),
                with: .color(blueDot)
            )

            // Live status green dot.
            let greenR = s * 0.095
            ctx.fill(
                Path(ellipseIn: CGRect(x: s * 0.75 - greenR, y: s * 0.72 - greenR, width: greenR * 2, height: greenR * 2)),
                with: .color(greenDot)
            )
        }
    }
}

// MARK: - Shared Styling Helpers

private func isActiveAIPhase(_ phase: TamioSessionAttributes.AIPhase) -> Bool {
    switch phase {
    case .thinking, .runningTool, .awaitingApproval, .responding:
        true
    case .completed, .failed:
        false
    }
}

private func isShellPreview(_ text: String?) -> Bool {
    guard let text else { return false }
    return text.hasPrefix("$ ")
}

private func aiPhaseAccentColor(_ phase: TamioSessionAttributes.AIPhase, isDark: Bool?) -> Color {
    let dark: UIColor
    let light: UIColor
    switch phase {
    case .thinking:
        dark = UIColor(red: 0.70, green: 0.56, blue: 1.0, alpha: 1)
        light = UIColor(red: 0.42, green: 0.26, blue: 0.88, alpha: 1)
    case .runningTool:
        dark = UIColor(red: 0.34, green: 0.82, blue: 0.98, alpha: 1)
        light = UIColor(red: 0.06, green: 0.48, blue: 0.78, alpha: 1)
    case .awaitingApproval:
        dark = UIColor(red: 1.0, green: 0.68, blue: 0.24, alpha: 1)
        light = UIColor(red: 0.82, green: 0.42, blue: 0.02, alpha: 1)
    case .responding:
        dark = UIColor(red: 0.44, green: 0.84, blue: 0.94, alpha: 1)
        light = UIColor(red: 0.06, green: 0.50, blue: 0.70, alpha: 1)
    case .completed:
        dark = UIColor(red: 0.30, green: 0.88, blue: 0.56, alpha: 1)
        light = UIColor(red: 0.06, green: 0.56, blue: 0.32, alpha: 1)
    case .failed:
        dark = UIColor(red: 1.0, green: 0.44, blue: 0.46, alpha: 1)
        light = UIColor(red: 0.82, green: 0.16, blue: 0.18, alpha: 1)
    }
    if let isDark {
        return Color(uiColor: isDark ? dark : light)
    }
    return dynamicActivityColor(dark: dark, light: light)
}

private func aiPhaseDotColor(_ phase: TamioSessionAttributes.AIPhase) -> Color {
    switch phase {
    case .thinking:
        Color(red: 0.72, green: 0.56, blue: 1.0)
    case .runningTool:
        Color(red: 0.24, green: 0.80, blue: 1.0)
    case .awaitingApproval:
        Color.orange
    case .responding, .completed:
        Color(red: 0.20, green: 0.82, blue: 0.48)
    case .failed:
        Color.red
    }
}

private func aiPhaseGradient(_ phase: TamioSessionAttributes.AIPhase) -> [Color] {
    switch phase {
    case .thinking:
        [Color(red: 0.50, green: 0.34, blue: 0.98), Color(red: 0.30, green: 0.54, blue: 0.98)]
    case .runningTool:
        [Color(red: 0.16, green: 0.42, blue: 0.96), Color(red: 0.06, green: 0.70, blue: 0.84)]
    case .awaitingApproval:
        [Color(red: 0.96, green: 0.45, blue: 0.10), Color(red: 0.92, green: 0.68, blue: 0.12)]
    case .responding:
        [Color(red: 0.38, green: 0.40, blue: 0.96), Color(red: 0.10, green: 0.72, blue: 0.66)]
    case .completed:
        [Color(red: 0.08, green: 0.72, blue: 0.48), Color(red: 0.08, green: 0.64, blue: 0.86)]
    case .failed:
        [Color(red: 0.92, green: 0.26, blue: 0.28), Color(red: 0.96, green: 0.46, blue: 0.16)]
    }
}

private func aiPhaseSymbol(phase: TamioSessionAttributes.AIPhase, hasCommand: Bool) -> String {
    switch phase {
    case .thinking, .responding:
        "sparkles"
    case .runningTool:
        hasCommand ? "terminal.fill" : "wrench.and.screwdriver.fill"
    case .awaitingApproval:
        "hand.raised.fill"
    case .completed:
        "checkmark.circle.fill"
    case .failed:
        "exclamationmark.triangle.fill"
    }
}

private func aiBottomStatusIcon(phase: TamioSessionAttributes.AIPhase, isCommand: Bool) -> String {
    switch phase {
    case .thinking:
        "brain.head.profile"
    case .runningTool:
        isCommand ? "terminal.fill" : "gearshape.2.fill"
    case .awaitingApproval:
        "hand.raised.fill"
    case .responding:
        "text.bubble.fill"
    case .completed:
        "checkmark.circle.fill"
    case .failed:
        "exclamationmark.triangle.fill"
    }
}

private func aiPhaseShortBadge(_ phase: TamioSessionAttributes.AIPhase) -> String {
    switch phase {
    case .thinking:
        String(localized: "THINKING")
    case .runningTool:
        String(localized: "RUNNING")
    case .awaitingApproval:
        String(localized: "APPROVAL")
    case .responding:
        String(localized: "REPLYING")
    case .completed:
        String(localized: "DONE")
    case .failed:
        String(localized: "FAILED")
    }
}

private func aiBadgeIcon(
    phase: TamioSessionAttributes.AIPhase,
    hasCommand: Bool,
    size: CGFloat,
    dotRingColor: Color,
    showsGlow: Bool
) -> some View {
    let gradient = aiPhaseGradient(phase)
    return ZStack(alignment: .bottomTrailing) {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .shadow(color: showsGlow ? gradient[0].opacity(0.32) : .clear, radius: 6, y: 2)
            .overlay {
                Image(systemName: aiPhaseSymbol(phase: phase, hasCommand: hasCommand))
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(.white.opacity(0.24), lineWidth: 0.7)
            }

        Circle()
            .fill(aiPhaseDotColor(phase))
            .frame(width: size * 0.24, height: size * 0.24)
            .overlay {
                Circle().stroke(dotRingColor, lineWidth: 1.5)
            }
            .offset(x: 2, y: 2)
    }
}

private func sessionAccentColor(for state: TamioSessionAttributes.ContentState, isDark: Bool?) -> Color {
    let dark = state.isGhostRemote
        ? UIColor(red: 0.72, green: 0.56, blue: 1.0, alpha: 1)
        : UIColor(red: 0.45, green: 0.70, blue: 1.0, alpha: 1)
    let light = state.isGhostRemote
        ? UIColor(red: 0.44, green: 0.24, blue: 0.88, alpha: 1)
        : UIColor(red: 0.16, green: 0.38, blue: 0.90, alpha: 1)
    if let isDark {
        return Color(uiColor: isDark ? dark : light)
    }
    return dynamicActivityColor(dark: dark, light: light)
}

private func metricColor(for percent: Int, isDark: Bool?) -> Color {
    let dark: UIColor
    let light: UIColor
    if percent >= 85 {
        dark = UIColor(red: 1.0, green: 0.40, blue: 0.40, alpha: 1)
        light = UIColor(red: 0.84, green: 0.18, blue: 0.20, alpha: 1)
    } else if percent >= 65 {
        dark = UIColor(red: 1.0, green: 0.68, blue: 0.24, alpha: 1)
        light = UIColor(red: 0.84, green: 0.44, blue: 0.04, alpha: 1)
    } else {
        dark = UIColor(red: 0.30, green: 0.86, blue: 0.54, alpha: 1)
        light = UIColor(red: 0.06, green: 0.58, blue: 0.32, alpha: 1)
    }
    if let isDark {
        return Color(uiColor: isDark ? dark : light)
    }
    return dynamicActivityColor(dark: dark, light: light)
}

private func sessionBadgeIcon(
    isGhostRemote: Bool,
    size: CGFloat,
    dotRingColor: Color,
    showsGlow: Bool
) -> some View {
    let colors: [Color] = isGhostRemote
        ? [Color(red: 0.55, green: 0.32, blue: 0.96), Color(red: 0.36, green: 0.44, blue: 0.98)]
        : [Color(red: 0.24, green: 0.44, blue: 0.96), Color(red: 0.12, green: 0.70, blue: 0.86)]

    return ZStack(alignment: .bottomTrailing) {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .shadow(color: showsGlow ? colors[0].opacity(0.32) : .clear, radius: 6, y: 2)
            .overlay {
                Image(systemName: isGhostRemote ? "bolt.horizontal.fill" : "terminal.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(.white.opacity(0.24), lineWidth: 0.7)
            }

        Circle()
            .fill(Color(red: 0.20, green: 0.82, blue: 0.48))
            .frame(width: size * 0.24, height: size * 0.24)
            .overlay {
                Circle().stroke(dotRingColor, lineWidth: 1.5)
            }
            .offset(x: 2, y: 2)
    }
}

private func compactCPURing(percent: Int, tint: Color) -> some View {
    let clamped = min(max(percent, 0), 100)
    return ZStack {
        Circle()
            .stroke(.white.opacity(0.18), lineWidth: 2.2)
        Circle()
            .trim(from: 0, to: CGFloat(clamped) / 100)
            .stroke(tint, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .rotationEffect(.degrees(-90))
        Text("\(clamped)")
            .font(.system(size: 7.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .minimumScaleFactor(0.75)
            .lineLimit(1)
    }
    .frame(width: 21, height: 21)
}

private func telemetryMetricCard(
    icon: String,
    label: String,
    percent: Int,
    palette: TamioActivityPalette,
    compact: Bool
) -> some View {
    let clamped = min(max(percent, 0), 100)
    let tint = metricColor(for: clamped, isDark: palette.isDynamic ? nil : true)

    return VStack(alignment: .leading, spacing: compact ? 4 : 5) {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: compact ? 9 : 9.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text("\(clamped)%")
                .font(.system(size: compact ? 10.5 : 11, weight: .bold).monospacedDigit())
                .foregroundStyle(palette.primaryText)
                .contentTransition(.numericText())
        }

        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.trackFill)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.82), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(5, geo.size.width * CGFloat(clamped) / 100))
            }
        }
        .frame(height: compact ? 4.5 : 5)
    }
    .padding(.horizontal, compact ? 9 : 10)
    .padding(.vertical, compact ? 6.5 : 7.5)
    .frame(maxWidth: .infinity)
    .background(palette.cardFill, in: RoundedRectangle(cornerRadius: compact ? 11 : 12, style: .continuous))
    .overlay {
        RoundedRectangle(cornerRadius: compact ? 11 : 12, style: .continuous)
            .strokeBorder(palette.hairline, lineWidth: 0.55)
    }
}
