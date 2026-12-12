//
//  AssistantZoomTransition.swift
//  AssistantUI
//
//  iOS 18+ native Zoom Transition ViewModifiers with graceful fallback on
//  iOS 17 / macOS, plus an Environment key for sharing `Namespace.ID` cleanly
//  across child views in separate files.
//

import SwiftUI

// MARK: - Shared Namespace Environment Key

private struct AssistantZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

public extension EnvironmentValues {
    var assistantZoomNamespace: Namespace.ID? {
        get { self[AssistantZoomNamespaceKey.self] }
        set { self[AssistantZoomNamespaceKey.self] = newValue }
    }
}

// MARK: - Custom Availability-Guarded ViewModifiers

public struct AssistantZoomTransitionSourceModifier<ID: Hashable>: ViewModifier {
    public let id: ID
    public let namespace: Namespace.ID?

    public init(id: ID, in namespace: Namespace.ID?) {
        self.id = id
        self.namespace = namespace
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if let namespace {
            if #available(iOS 18.0, macOS 15.0, *) {
                content.matchedTransitionSource(id: id, in: namespace)
            } else {
                content
            }
        } else {
            content
        }
    }
}

public struct AssistantZoomTransitionDestinationModifier<ID: Hashable>: ViewModifier {
    public let id: ID
    public let namespace: Namespace.ID?

    public init(id: ID, in namespace: Namespace.ID?) {
        self.id = id
        self.namespace = namespace
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if let namespace {
            #if os(iOS)
            if #available(iOS 18.0, *) {
                content.navigationTransition(.zoom(sourceID: id, in: namespace))
            } else {
                content
            }
            #else
            content
            #endif
        } else {
            content
        }
    }
}

private struct AssistantEnvironmentZoomSourceModifier<ID: Hashable>: ViewModifier {
    @Environment(\.assistantZoomNamespace) private var namespace
    let id: ID

    func body(content: Content) -> some View {
        content.modifier(AssistantZoomTransitionSourceModifier(id: id, in: namespace))
    }
}

private struct AssistantEnvironmentZoomDestinationModifier<ID: Hashable>: ViewModifier {
    @Environment(\.assistantZoomNamespace) private var namespace
    let id: ID

    func body(content: Content) -> some View {
        content.modifier(AssistantZoomTransitionDestinationModifier(id: id, in: namespace))
    }
}

// MARK: - View Extensions

public extension View {
    /// Shares a parent `@Namespace` with descendant views via SwiftUI Environment.
    func assistantZoomNamespace(_ namespace: Namespace.ID?) -> some View {
        environment(\.assistantZoomNamespace, namespace)
    }

    /// Marks a visual source card or thumbnail for an iOS 18+ Zoom Transition using an explicit namespace.
    func assistantZoomTransitionSource(id: some Hashable, in namespace: Namespace.ID?) -> some View {
        modifier(AssistantZoomTransitionSourceModifier(id: id, in: namespace))
    }

    /// Marks a visual source card or thumbnail using the nearest `\.assistantZoomNamespace` environment value.
    func assistantZoomTransitionSource(id: some Hashable) -> some View {
        modifier(AssistantEnvironmentZoomSourceModifier(id: id))
    }

    /// Applies `.navigationTransition(.zoom(sourceID:in:))` on iOS 18+ using an explicit namespace,
    /// falling back to the default system presentation on older OS versions or when `namespace == nil`.
    func assistantZoomTransitionDestination(id: some Hashable, in namespace: Namespace.ID?) -> some View {
        modifier(AssistantZoomTransitionDestinationModifier(id: id, in: namespace))
    }

    /// Applies `.navigationTransition(.zoom(sourceID:in:))` on iOS 18+ using the environment namespace.
    func assistantZoomTransitionDestination(id: some Hashable) -> some View {
        modifier(AssistantEnvironmentZoomDestinationModifier(id: id))
    }
}
