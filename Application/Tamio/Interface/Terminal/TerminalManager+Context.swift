//
//  TerminalManager+Context.swift
//  Tamio (macOS)
//
//  The session core lives in TamioModule.TerminalContext; this shell keeps
//  the platform surface (TamioTerminalView) the core drives.
//

import Foundation
import TamioModule
import TamioTerminal

/// Bridges the shared terminal session core to the platform renderer.
final class TerminalSurfaceBridge: TerminalSessionSurface {
    let termInterface: TamioTerminalView

    init(localShell: Bool = false) {
        termInterface = TamioTerminalView(localShell: localShell)
    }

    func write(_ string: String) {
        termInterface.write(string)
    }

    func setupBellChain(_ callback: @escaping () -> Void) {
        termInterface.setupBellChain(callback: callback)
    }

    func setupBufferChain(_ callback: @escaping (String) -> Void) {
        termInterface.setupBufferChain(callback: callback)
    }

    func setupTitleChain(_ callback: @escaping (String) -> Void) {
        termInterface.setupTitleChain(callback: callback)
    }

    func setupSizeChain(_ callback: @escaping (CGSize) -> Void) {
        termInterface.setupSizeChain(callback: callback)
    }

    func setupCloseChain(_ callback: @escaping () -> Void) {
        termInterface.setupCloseChain(callback: callback)
    }

    func readViewportText() -> String? {
        guard Thread.isMainThread else { return nil }
        let view = termInterface
        return MainActor.assumeIsolated { view.readViewportText() }
    }
}

extension TerminalManager {
    final class Context: TamioModule.TerminalContext {
        private let surfaceBridge: TerminalSurfaceBridge
        var termInterface: TamioTerminalView { surfaceBridge.termInterface }
        /// Keeps SSH AI Copilot isolated per terminal across panel toggles and pop-out/dock-back.
        var copilotConversationID: UUID?

        init(machine: RDMachine) {
            surfaceBridge = TerminalSurfaceBridge()
            super.init(machine: machine, surface: surfaceBridge)
        }

        init(command: SSHCommandReader) {
            surfaceBridge = TerminalSurfaceBridge()
            super.init(command: command, surface: surfaceBridge)
        }

        /// A shell on this Mac.
        init(localShell _: Void) {
            surfaceBridge = TerminalSurfaceBridge(localShell: true)
            super.init(localSurface: surfaceBridge)
        }
    }
}
