//
//  MonitorCards.swift
//  MachineStatusView
//
//  Thin SwiftUI bridges over the pure AppKit (`MonitorNativeMac`) and pure
//  UIKit (`MonitorNativeIOS`) monitor card views. Public signatures match the
//  original SwiftUI cards so existing callers continue compiling unchanged.
//

import MachineStatus
import SwiftUI
import TamioDesign
import TamioModule

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit

    private struct CardNativeHost<V: NSView>: NSViewRepresentable {
        let make: () -> V
        var fixedHeight: CGFloat?

        func makeNSView(context _: Context) -> V { make() }
        func updateNSView(_: V, context _: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: V, context _: Context) -> CGSize? {
            let width = proposal.width ?? nsView.fittingSize.width
            guard width.isFinite, width > 10 else { return nil }
            if let fixedHeight { return CGSize(width: width, height: fixedHeight) }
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

    private struct CardNativeHost<V: UIView>: UIViewRepresentable {
        let make: () -> V
        var fixedHeight: CGFloat?

        func makeUIView(context _: Context) -> V { make() }
        func updateUIView(_: V, context _: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: V, context _: Context) -> CGSize? {
            let width = proposal.width ?? uiView.bounds.width
            guard width.isFinite, width > 10 else { return nil }
            if let fixedHeight { return CGSize(width: width, height: fixedHeight) }
            uiView.frame = CGRect(x: 0, y: 0, width: width, height: max(1, uiView.bounds.height))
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

// MARK: - System

public struct SystemCard: View {
    let session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: { SystemCardNSView(session: session) })
        #else
            CardNativeHost(make: { SystemCardUIView(session: session) })
        #endif
    }
}

// MARK: - Processor

public struct ProcessorCard: View {
    let session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: { ProcessorCardNSView(session: session) })
        #else
            CardNativeHost(make: { ProcessorCardUIView(session: session) })
        #endif
    }
}

public struct CoreGrid: View {
    let cores: [ServerStatus.ProcessPercentInfo]

    public init(cores: [ServerStatus.ProcessPercentInfo]) {
        self.cores = cores
    }

    public var body: some View {
        if cores.isEmpty {
            HelpText("No data")
        } else {
            let perRow = cores.count > 64 ? 16 : 8
            let tileHeight: CGFloat = cores.count > 64 ? 28 : 44
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: perRow), spacing: 6) {
                ForEach(Array(cores.enumerated()), id: \.offset) { index, core in
                    CoreTile(index: index, percent: Double(core.sumUsed), height: tileHeight)
                }
            }
        }
    }
}

// MARK: - Memory

public struct MemoryCard: View {
    let session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: { MemoryCardNSView(session: session) })
        #else
            CardNativeHost(make: { MemoryCardUIView(session: session) })
        #endif
    }
}

// MARK: - Disks

public struct DiskCard: View {
    let session: MonitorSession
    let limit: Int?

    public init(session: MonitorSession, limit: Int? = nil) {
        self.session = session
        self.limit = limit
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: { DiskCardNSView(session: session, limit: limit) })
        #else
            CardNativeHost(make: { DiskCardUIView(session: session, limit: limit) })
        #endif
    }
}

// MARK: - Throughput

public struct ThroughputCard: View {
    public enum Direction {
        case receive
        case transmit
    }

    let session: MonitorSession
    let direction: Direction
    let height: CGFloat

    public init(session: MonitorSession, direction: Direction, height: CGFloat = 200) {
        self.session = session
        self.direction = direction
        self.height = height
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: {
                ThroughputCardNSView(session: session, direction: direction == .receive ? .receive : .transmit, height: height)
            }, fixedHeight: height)
        #else
            CardNativeHost(make: {
                ThroughputCardUIView(session: session, direction: direction == .receive ? .receive : .transmit, height: height)
            }, fixedHeight: height)
        #endif
    }
}

// MARK: - Network

public struct NetworkCard: View {
    let session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            CardNativeHost(make: { NetworkCardNSView(session: session) })
        #else
            CardNativeHost(make: { NetworkCardUIView(session: session) })
        #endif
    }
}

// MARK: - Graphics

public struct GraphicsCard: View {
    @ObservedObject var session: MonitorSession

    public init(session: MonitorSession) {
        self.session = session
    }

    public var body: some View {
        if let graphics = session.status.graphics, !graphics.units.isEmpty {
            #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                CardNativeHost(make: { GraphicsCardNSView(session: session) })
            #else
                CardNativeHost(make: { GraphicsCardUIView(session: session) })
            #endif
        }
    }
}
