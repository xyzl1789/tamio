//
//  MonitorDashboard.swift
//  MachineStatusView
//
//  Thin SwiftUI bridges over the pure AppKit (`MonitorNativeMac`) and pure
//  UIKit (`MonitorNativeIOS`) monitor dashboard, facts strip, and placeholder.
//

import MachineStatus
import SwiftUI
import TamioDesign
import TamioModule

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit

    private struct MonitorNativeHost<V: NSView>: NSViewRepresentable {
        let make: () -> V
        var update: ((V) -> Void)?

        func makeNSView(context _: Context) -> V { make() }
        func updateNSView(_ nsView: V, context _: Context) { update?(nsView) }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: V, context _: Context) -> CGSize? {
            let width = proposal.width ?? nsView.fittingSize.width
            guard width.isFinite, width > 10 else { return nil }
            let height: CGFloat
            if nsView.window != nil || abs(nsView.bounds.width - width) < 1.0 {
                height = max(1, nsView.fittingSize.height)
            } else {
                let constraint = nsView.widthAnchor.constraint(equalToConstant: width)
                constraint.priority = .init(999)
                constraint.isActive = true
                height = max(1, nsView.fittingSize.height)
                constraint.isActive = false
            }
            return CGSize(width: width, height: height)
        }
    }
#else
    import UIKit

    private struct MonitorNativeHost<V: UIView>: UIViewRepresentable {
        let make: () -> V
        var update: ((V) -> Void)?

        func makeUIView(context _: Context) -> V { make() }
        func updateUIView(_ uiView: V, context _: Context) { update?(uiView) }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: V, context _: Context) -> CGSize? {
            let width = proposal.width ?? uiView.bounds.width
            guard width.isFinite, width > 10 else { return nil }
            uiView.frame = CGRect(x: 0, y: 0, width: width, height: max(1, uiView.bounds.height))
            uiView.setNeedsLayout()
            uiView.layoutIfNeeded()
            let fitted = uiView.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            return CGSize(width: width, height: max(1, fitted.height))
        }
    }
#endif

public struct MonitorDashboard: View {
    let session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            MonitorNativeHost(make: { MonitorDashboardNSView(session: session) })
        #else
            MonitorNativeHost(make: { MonitorDashboardUIView(session: session) })
        #endif
    }
}

public struct MonitorFacts: View {
    let session: MonitorSession
    let redactAddress: Bool

    public init(session: MonitorSession, redactAddress: Bool = false) {
        self.session = session
        self.redactAddress = redactAddress
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            MonitorNativeHost(make: { MonitorFactsNSView(session: session, redactAddress: redactAddress) })
        #else
            MonitorNativeHost(make: { MonitorFactsNativeUIView(session: session, redactAddress: redactAddress) })
        #endif
    }
}

public struct MonitorPlaceholder: View {
    let session: MonitorSession
    let retry: (() -> Void)?

    public init(session: MonitorSession, retry: (() -> Void)? = nil) {
        self.session = session
        self.retry = retry
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            MonitorNativeHost(make: { MonitorPlaceholderNSView(session: session, retry: retry) })
        #else
            MonitorNativeHost(make: { MonitorPlaceholderUIView(session: session, retry: retry) })
        #endif
    }
}
