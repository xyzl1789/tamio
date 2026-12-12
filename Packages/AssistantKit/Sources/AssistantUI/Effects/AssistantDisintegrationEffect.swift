//
//  AssistantDisintegrationEffect.swift
//  AssistantUI
//
//  Telegram-inspired GPU fluid + pixel-dust disintegration effect for deleting
//  conversations and messages across iOS 17+ and macOS 14+:
//  - Captures the target card or message's live pixels (`UICollectionViewCell` /
//    `UIWindow` on iOS, `NSView` on macOS)
//  - Hands the snapshot straight to `AssistantDustMetalHostView` (2D Stable Fluids
//    velocity solver + per-point instanced Metal grains with pre-break shiver,
//    wandering Perlin release front, RK2 eddy advection, and firework-crackle glint)
//  - Honors `accessibilityReduceMotion`, fires soft iOS haptics, and presents a
//    subtle Telegram-style confirmation toast
//

import CoreGraphics
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Controller

@MainActor
@Observable
public final class AssistantDisintegrationController {
    public private(set) var deletingIDs: Set<UUID> = []
    public private(set) var toastMessage: String?
    private(set) var emissionSequence: UInt64 = 0

    @ObservationIgnored private var pendingEmissions: [AssistantDustEmission] = []
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    #if os(iOS)
    @ObservationIgnored weak var metalOverlayView: AssistantDustMetalHostView?
    @ObservationIgnored var targetViews: [UUID: WeakUIViewBox] = [:]
    #elseif os(macOS)
    @ObservationIgnored weak var metalOverlayView: AssistantDustMetalHostView?
    @ObservationIgnored var targetViews: [UUID: WeakNSViewBox] = [:]
    #endif

    public init() {}

    public static var conversationDeletedToast: String {
        String(localized: "Conversation deleted", bundle: .module)
    }

    public static var allConversationsErasedToast: String {
        String(localized: "All conversations erased", bundle: .module)
    }

    public static var messageDeletedToast: String {
        String(localized: "Message deleted", bundle: .module)
    }

    public static var messagesDeletedToast: String {
        String(localized: "Messages deleted", bundle: .module)
    }

    public func isDeleting(_ id: UUID) -> Bool {
        deletingIDs.contains(id)
    }

    func takePendingEmissions() -> [AssistantDustEmission] {
        let items = pendingEmissions
        pendingEmissions.removeAll()
        return items
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.snappy(duration: 0.22)) {
            toastMessage = message
        }
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                if self?.toastMessage == message {
                    self?.toastMessage = nil
                }
            }
        }
    }

    /// Triggers a Telegram-style GPU fluid dust disintegration for a single item,
    /// commits the underlying deletion once the organic sweep crosses the card,
    /// and optionally presents a confirmation toast.
    public func disintegrate(
        id: UUID,
        reduceMotion: Bool = false,
        fallbackColor: Color = .secondary,
        toast: String? = nil,
        duration: TimeInterval = 2.7,
        commitDelay: TimeInterval = 0.50,
        onCommit: @escaping @MainActor () -> Void
    ) {
        disintegrateMultiple(
            ids: [id],
            reduceMotion: reduceMotion,
            fallbackColor: fallbackColor,
            toast: toast,
            duration: duration,
            commitDelay: commitDelay,
            stagger: 0,
            onCommit: onCommit
        )
    }

    /// Triggers a synchronized (optionally staggered) GPU fluid dust disintegration
    /// across multiple visible rows/messages before committing a batch deletion.
    public func disintegrateMultiple(
        ids: [UUID],
        reduceMotion: Bool = false,
        fallbackColor _: Color = .secondary,
        toast: String? = nil,
        duration: TimeInterval = 2.7,
        commitDelay: TimeInterval = 0.50,
        stagger: TimeInterval = 0.04,
        onCommit: @escaping @MainActor () -> Void
    ) {
        let uniqueIDs = ids.filter { !deletingIDs.contains($0) }
        guard !uniqueIDs.isEmpty else {
            onCommit()
            return
        }

        if reduceMotion || AssistantDustMetalPipelines.shared == nil {
            withAnimation(.easeOut(duration: 0.2)) {
                onCommit()
            }
            if let toast { showToast(toast) }
            return
        }

        AssistantHaptics.play(.disintegrate)

        var launchedCount = 0
        for (idx, id) in uniqueIDs.enumerated() {
            deletingIDs.insert(id)
            if let captured = captureTarget(id: id), let image = captured.image {
                let emission = AssistantDustEmission(
                    frame: captured.rect,
                    image: image,
                    delay: Double(idx) * stagger
                )
                pendingEmissions.append(emission)
                launchedCount += 1
            }
        }

        if launchedCount > 0 {
            emissionSequence &+= 1
            // Push straight into the live CAMetalLayer on this very runloop tick so frame 0
            // renders immediately with zero flicker when the underlying SwiftUI row hides.
            metalOverlayView?.drainPendingEmissions(from: self)
        }

        if let toast {
            showToast(toast)
        }

        let totalStagger = Double(max(0, uniqueIDs.count - 1)) * stagger
        let effectiveCommitDelay = launchedCount == 0 ? 0 : (commitDelay + min(totalStagger, 0.16))

        Task { @MainActor in
            if effectiveCommitDelay > 0 {
                try? await Task.sleep(for: .milliseconds(Int(effectiveCommitDelay * 1000)))
            }
            withAnimation(.smooth(duration: 0.36)) {
                onCommit()
            }
        }

        // Keep `deletingIDs` active until well after the collapse transition completes
        // so UIKit/SwiftUI never flashes the departing row back to opacity 1 mid-removal.
        let cleanupDelay = max(duration + totalStagger + 0.2, effectiveCommitDelay + 0.65)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(cleanupDelay * 1000)))
            for id in uniqueIDs {
                self?.deletingIDs.remove(id)
            }
        }
    }

    // MARK: - Platform Snapshot Capture

    private struct CapturedTarget {
        let rect: CGRect
        let image: CGImage?
    }

    private func captureTarget(id: UUID) -> CapturedTarget? {
        #if os(iOS)
        guard let overlay = metalOverlayView,
              let target = targetViews[id]?.view,
              target.window != nil,
              overlay.window != nil
        else {
            return nil
        }

        // Inside SwiftUI `List`, capture the enclosing `UICollectionViewCell` so the
        // rounded insetGrouped card surface and full row pixels disintegrate cleanly
        // with transparent rounded corners and zero surrounding bleed.
        if let cell = enclosingCollectionViewCell(from: target) {
            let rect = cell.convert(cell.bounds, to: overlay)
            guard rect.width > 4, rect.height > 4 else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = min(overlay.window?.screen.scale ?? UIScreen.main.scale, 2.0)
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(bounds: cell.bounds, format: format)
            let uiImage = renderer.image { _ in
                cell.drawHierarchy(in: cell.bounds, afterScreenUpdates: false)
            }
            return CapturedTarget(rect: rect, image: uiImage.cgImage)
        }

        // Non-List targets (message bubbles, MarkdownStreamView, chat canvas):
        // crop from the hosting window at the target's exact frame.
        let rectInOverlay = target.convert(target.bounds, to: overlay)
        guard rectInOverlay.width > 4, rectInOverlay.height > 4,
              let window = target.window
        else { return nil }
        let rectInWindow = target.convert(target.bounds, to: window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 2.0)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: rectInWindow.size, format: format)
        let uiImage = renderer.image { ctx in
            ctx.cgContext.translateBy(x: -rectInWindow.minX, y: -rectInWindow.minY)
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return CapturedTarget(rect: rectInOverlay, image: uiImage.cgImage)

        #elseif os(macOS)
        guard let overlay = metalOverlayView,
              let target = targetViews[id]?.view,
              target.window != nil,
              overlay.window != nil
        else {
            return nil
        }

        // `AssistantDustMetalHostView.isFlipped == true`, so `convert` returns top-left coordinates.
        let rectInOverlay = target.convert(target.bounds, to: overlay)
        guard rectInOverlay.width > 4, rectInOverlay.height > 4 else { return nil }

        let host = overlay.superview ?? overlay
        let rectInHost = target.convert(target.bounds, to: host)
        var captured: CGImage?
        if let rep = host.bitmapImageRepForCachingDisplay(in: rectInHost) {
            host.cacheDisplay(in: rectInHost, to: rep)
            captured = rep.cgImage
        }
        return CapturedTarget(rect: rectInOverlay, image: captured)
        #else
        return nil
        #endif
    }

    #if os(iOS)
    private func enclosingCollectionViewCell(from view: UIView) -> UICollectionViewCell? {
        var current: UIView? = view
        for _ in 0 ..< 10 {
            if let cell = current as? UICollectionViewCell {
                return cell
            }
            current = current?.superview
        }
        return nil
    }
    #endif
}

// MARK: - Overlay Modifier

public struct AssistantDisintegrationHostModifier: ViewModifier {
    @Bindable var controller: AssistantDisintegrationController
    var toastAlignment: Alignment
    var toastBottomPadding: CGFloat

    public init(
        controller: AssistantDisintegrationController,
        toastAlignment: Alignment = .bottom,
        toastBottomPadding: CGFloat = 20
    ) {
        self.controller = controller
        self.toastAlignment = toastAlignment
        self.toastBottomPadding = toastBottomPadding
    }

    public func body(content: Content) -> some View {
        content
            .overlay {
                AssistantDustMetalOverlayRepresentable(controller: controller)
                    .allowsHitTesting(false)
                    .ignoresSafeArea(.keyboard)
            }
            .overlay(alignment: toastAlignment) {
                if let toast = controller.toastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(toast)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    .padding(.bottom, toastBottomPadding)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
    }
}

// MARK: - Platform Target Anchors

#if os(iOS)
final class WeakUIViewBox {
    weak var view: UIView?
    init(_ view: UIView) { self.view = view }
}

private struct DisintegrationTargetAnchor: UIViewRepresentable {
    let id: UUID
    let controller: AssistantDisintegrationController

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        controller.targetViews[id] = WeakUIViewBox(view)
        return view
    }

    func updateUIView(_ uiView: UIView, context _: Context) {
        if controller.targetViews[id]?.view !== uiView {
            controller.targetViews[id] = WeakUIViewBox(uiView)
        }
    }
}

#elseif os(macOS)
final class WeakNSViewBox {
    weak var view: NSView?
    init(_ view: NSView) { self.view = view }
}

private final class PassiveNSView: NSView {
    override func hitTest(_: NSPoint) -> NSView? { nil }
}

private struct DisintegrationTargetAnchor: NSViewRepresentable {
    let id: UUID
    let controller: AssistantDisintegrationController

    func makeNSView(context _: Context) -> NSView {
        let view = PassiveNSView()
        controller.targetViews[id] = WeakNSViewBox(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        if controller.targetViews[id]?.view !== nsView {
            controller.targetViews[id] = WeakNSViewBox(nsView)
        }
    }
}
#endif

// MARK: - View Modifiers

public extension View {
    /// Hosts the GPU Metal fluid-driven dust overlay and optional confirmation toast
    /// above a list, sidebar, or transcript.
    func assistantDisintegrationHost(
        _ controller: AssistantDisintegrationController,
        toastAlignment: Alignment = .bottom,
        toastBottomPadding: CGFloat = 20
    ) -> some View {
        modifier(
            AssistantDisintegrationHostModifier(
                controller: controller,
                toastAlignment: toastAlignment,
                toastBottomPadding: toastBottomPadding
            )
        )
    }

    /// Registers a row, card, or message bubble as a disintegration target and
    /// hides it cleanly the instant the Metal layer takes over.
    func assistantDisintegrationTarget(
        id: UUID,
        controller: AssistantDisintegrationController
    ) -> some View {
        let deleting = controller.isDeleting(id)
        return self
            .background(DisintegrationTargetAnchor(id: id, controller: controller))
            .opacity(deleting ? 0 : 1)
            .allowsHitTesting(!deleting)
    }
}
