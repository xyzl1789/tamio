//
//  AssistantHaptics.swift
//  AssistantUI
//
//  User-configurable cross-platform tactile feedback helper:
//  - Supports Off / Light / Medium / Strong intensity levels from
//    `AssistantManager.hapticStrength`.
//  - Scales iOS `UIImpactFeedbackGenerator` styles & intensities so each level
//    feels distinctly calibrated, and stays completely silent when `.off`.
//  - Provides subtle `NSHapticFeedbackManager` alignment taps on macOS trackpads.
//

import AssistantKit
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - SwiftUI Environment Key

private struct AssistantHapticStrengthKey: EnvironmentKey {
    static let defaultValue: AssistantHapticStrength = .medium
}

public extension EnvironmentValues {
    var assistantHapticStrength: AssistantHapticStrength {
        get { self[AssistantHapticStrengthKey.self] }
        set { self[AssistantHapticStrengthKey.self] = newValue }
    }
}

// MARK: - Haptics Engine

@MainActor
public enum AssistantHaptics {
    public enum Event: Hashable, Sendable {
        /// Subtle tick for model/provider/filter/segment selection or disclosure toggles.
        case selection
        /// Soft confirmation tap for pinning, stopping generation, removing attachments, or switching chats.
        case lightTap
        /// Confident confirmation tap for sending a message or approving standard actions.
        case impact
        /// Positive completion cue for copy success, saving a provider, or connection verification.
        case success
        /// Cautionary cue for destructive approval or denied actions.
        case warning
        /// Error notification cue for failed connection tests or save failures.
        case error
        /// Tactile pulse synchronized with GPU fluid dust disintegration.
        case disintegrate
        /// Live preview pulse when adjusting haptic strength in Settings.
        case preview
    }

    /// Mirrors the active manager's configured strength so non-View controllers
    /// (such as `AssistantDisintegrationController`) honor the same setting.
    public static var currentStrength: AssistantHapticStrength = .medium

    public static func sync(strength: AssistantHapticStrength) {
        currentStrength = strength
    }

    public static func play(_ event: Event, strength override: AssistantHapticStrength? = nil) {
        let level = override ?? currentStrength
        guard level.isEnabled else { return }

        #if os(iOS)
        playIOS(event, level: level)
        #elseif os(macOS)
        playMacOS(event)
        #endif
    }

    #if os(iOS)
    private static func playIOS(_ event: Event, level: AssistantHapticStrength) {
        switch level {
        case .off:
            return

        case .light:
            switch event {
            case .selection:
                triggerImpact(style: .light, intensity: 0.42)
            case .lightTap:
                triggerImpact(style: .soft, intensity: 0.50)
            case .impact:
                triggerImpact(style: .light, intensity: 0.62)
            case .disintegrate:
                triggerImpact(style: .soft, intensity: 0.55)
            case .success:
                triggerImpact(style: .light, intensity: 0.58)
            case .warning:
                triggerImpact(style: .soft, intensity: 0.72)
            case .error:
                triggerNotification(.error)
            case .preview:
                triggerImpact(style: .light, intensity: 0.52)
            }

        case .medium:
            switch event {
            case .selection:
                let generator = UISelectionFeedbackGenerator()
                generator.prepare()
                generator.selectionChanged()
            case .lightTap:
                triggerImpact(style: .light, intensity: 0.78)
            case .impact:
                triggerImpact(style: .medium, intensity: 0.80)
            case .disintegrate:
                triggerImpact(style: .soft, intensity: 0.85)
            case .success:
                triggerNotification(.success)
            case .warning:
                triggerNotification(.warning)
            case .error:
                triggerNotification(.error)
            case .preview:
                triggerImpact(style: .medium, intensity: 0.82)
            }

        case .strong:
            switch event {
            case .selection:
                triggerImpact(style: .rigid, intensity: 0.65)
            case .lightTap:
                triggerImpact(style: .medium, intensity: 0.95)
            case .impact:
                triggerImpact(style: .heavy, intensity: 1.0)
            case .disintegrate:
                triggerImpact(style: .rigid, intensity: 1.0)
            case .success:
                triggerNotification(.success)
            case .warning:
                triggerNotification(.warning)
            case .error:
                triggerNotification(.error)
            case .preview:
                triggerImpact(style: .heavy, intensity: 1.0)
            }
        }
    }

    private static func triggerImpact(style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: CGFloat) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: intensity)
    }

    private static func triggerNotification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }
    #elseif os(macOS)
    private static func playMacOS(_ event: Event) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = switch event {
        case .selection, .lightTap:
            .alignment
        case .impact, .disintegrate, .preview:
            .levelChange
        case .success, .warning, .error:
            .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
    }
    #endif
}

// MARK: - View Helper

private struct AssistantHapticStrengthSyncModifier: ViewModifier {
    let strength: AssistantHapticStrength

    func body(content: Content) -> some View {
        content
            .environment(\.assistantHapticStrength, strength)
            .onAppear {
                AssistantHaptics.sync(strength: strength)
            }
            .onChange(of: strength) { _, next in
                AssistantHaptics.sync(strength: next)
            }
    }
}

public extension View {
    /// Propagates the configured `AssistantHapticStrength` through SwiftUI
    /// environment and keeps `AssistantHaptics.currentStrength` in sync.
    func assistantHapticStrength(_ strength: AssistantHapticStrength) -> some View {
        modifier(AssistantHapticStrengthSyncModifier(strength: strength))
    }
}
