//
//  TamioMobileApp.swift
//  TamioMobile
//
//  Created by Lakr Aream on 2022/3/2.
//

import CodeEditorUI
import MachineStatusView
import SPIndicator
import SwiftUI
import TamioAssistant
import TamioDesign
import TamioModule
import TamioTerminal

@main
struct TamioMobileApp: App {
    // Non-observing reference so TamioStore edits do not re-evaluate the entire
    // WindowGroup root; individual views subscribe via @EnvironmentObject.
    private let store = TamioStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingAgreement = false
    @State private var showingWhatsNew = false
    @State private var incomingBackup: PendingBackupImport?

    init() {
        #if DEBUG
            NSLog("\nCommand Arguments:\n" + CommandLine.arguments.joined(separator: "\n"))
        #endif

        FileTransferInterface.uiHandler = IOSFileTransferUIHandler()

        _ = LogRedirect.shared
        _ = TamioStore.shared
        CloudSync.shared.preferences = SyncedSettings.all
        CloudSync.shared.start()
        LiveStatusCenter.shared.start()
        AssistantPlatformHooks.shared.onExecutingSessionsChanged = { _ in
            BackgroundGraceController.noteSessionsChanged()
            SessionActivityController.shared.sync()
        }
        AssistantPlatformHooks.shared.fallbackApprove = { request in
            await withCheckedContinuation { continuation in
                let hosts = request.hosts.isEmpty ? "" : "\n\nServers: " + request.hosts.prefix(10).joined(separator: ", ")
                let detail = request.detail.count > 800 ? String(request.detail.prefix(800)) + "…" : request.detail
                UIBridge.requiresConfirmation(
                    message: String(localized: "\(request.client) wants to: \(request.title)"),
                    informative: detail + hosts,
                    confirmTitle: String(localized: "Allow"),
                    destructive: request.risk?.isDestructive ?? false
                ) { confirmed in
                    continuation.resume(returning: confirmed)
                }
            }
        }
        AssistantAgentBridge.shared.install()
        PortForwardBackend.shared.reportProblem = { UIBridge.presentError(with: $0) }
        NetworkPathWatcher.shared.start()
        BackgroundGraceController.install()
        MobileUpdateCenter.shared.start()

        #if DEBUG
            Self.addPreviewServer()
        #endif
        NSLog("static main completed")
    }

    #if DEBUG
        private static func addPreviewServer() {
            let environment = ProcessInfo.processInfo.environment
            guard let server = environment["TAMIO_PREVIEW_SERVER"], let keyPath = environment["TAMIO_PREVIEW_KEY"],
                  let command = SSHCommandReader(command: "ssh \(server)")
            else { return }
            let store = TamioStore.shared
            guard !store.machineGroup.machines.contains(where: { $0.remoteAddress == command.remoteAddress && $0.remotePort == command.remotePort }),
                  let privateKey = try? String(contentsOfFile: keyPath, encoding: .utf8)
            else { return }
            let publicKey = (try? String(contentsOfFile: keyPath + ".pub", encoding: .utf8)) ?? ""
            var identity = RDIdentity(privateKey: privateKey, publicKey: publicKey, authenticAutomatically: true)
            identity.name = "Preview key"
            var machine = RDMachine(remoteAddress: command.remoteAddress, remotePort: command.remotePort, name: "Preview server")
            machine.username = command.username
            machine.associatedIdentity = identity.id.uuidString
            store.identityGroup.insert(identity)
            store.machineGroup.insert(machine)
            if store.snippetGroup.snippets.isEmpty {
                var snippet = RDSnippet()
                snippet.name = "Disk usage"
                snippet.group = "Checks"
                snippet.comment = "Every mounted file system"
                snippet.code = "df -h"
                store.snippetGroup.insert(snippet)
            }
            if store.portForwardGroup.forwards.isEmpty {
                var forward = RDPortForward()
                forward.forwardOrientation = .listenLocal
                forward.bindPort = 8080
                forward.usingMachine = machine.id
                forward.targetHost = "127.0.0.1"
                forward.targetPort = 80
                store.portForwardGroup.insert(forward)
            }
            if environment["TAMIO_PREVIEW_OPEN"] == "terminal" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    TerminalManager.shared.begin(for: machine.id)
                }
            }
        }
    #endif

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                    .environmentObject(store)
                    .environment(\.serverActions, .ios)
                AppLockOverlay()
            }
            #if DEBUG
            .fullScreenCover(isPresented: .constant(ProcessInfo.processInfo.environment["TAMIO_PREVIEW_EDITOR"] != nil)) {
                EditorPreviewScreen()
            }
            #endif
            .onOpenURL { url in
                handleIncomingURL(url)
            }
            .onAppear {
                AppearancePreference.applyStored()
                showingAgreement = !store.licenseAgreed
                SessionActivityController.shared.sync()
                presentWhatsNewIfNeeded()
            }
            .onReceive(store.$licenseAgreed.removeDuplicates()) { agreed in
                showingAgreement = !agreed
            }
            .onChange(of: showingAgreement) { _, isShowing in
                guard !isShowing, store.licenseAgreed else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    presentWhatsNewIfNeeded()
                }
            }
            .sheet(isPresented: $showingAgreement) {
                AgreementView()
                    .interactiveDismissDisabled(true)
            }
            .background(
                Color.clear
                    .sheet(isPresented: $showingWhatsNew, onDismiss: {
                        WhatsNewStore.markSeen()
                    }) {
                        MobileWhatsNewSheet(showsCloseButton: false)
                    }
            )
            .background(
                Color.clear
                    .sheet(item: $incomingBackup) { item in
                        BackupImportModalView(initialResult: item.result) {
                            let indicator = SPIndicatorView(title: String(localized: "Configuration Imported"), preset: .done)
                            indicator.presentWindow = UIWindow.shutUpKeyWindow
                            indicator.present(haptic: .success, completion: nil)
                        }
                    }
            )
            .mobileUpdateSheetHost()
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    LiveStatusCenter.shared.setWindowVisible(true)
                    LiveStatusCenter.shared.setPaused(false)
                    MonitorCenter.shared.setPaused(false)
                    LiveStatusCenter.shared.setApplicationActive(true)
                case .inactive:
                    // Keep active sessions alive across transient interruptions
                    // (Control Center, Face ID, App Switcher) at a slower pace
                    // instead of tearing down and re-handshaking the whole fleet.
                    LiveStatusCenter.shared.setApplicationActive(false)
                case .background:
                    LiveStatusCenter.shared.setApplicationActive(false)
                    LiveStatusCenter.shared.setPaused(true)
                    MonitorCenter.shared.setPaused(true)
                @unknown default:
                    break
                }
                AppLockManager.shared.handleScenePhase(phase)
                if phase == .active {
                    if MobileTerminalPreferences.autoReconnect {
                        TerminalManager.shared.reconnectDroppedSessions()
                    }
                    MobileUpdateCenter.shared.checkInBackgroundIfStale()
                }
                SessionActivityController.shared.sync()
            }
        }
    }

    private func presentWhatsNewIfNeeded() {
        guard store.licenseAgreed, !showingAgreement, incomingBackup == nil else { return }
        #if DEBUG
            let env = ProcessInfo.processInfo.environment
            guard env["TAMIO_PREVIEW_EDITOR"] == nil,
                  env["TAMIO_PREVIEW_IOS_UPDATE_STATE"] == nil
            else { return }
        #endif
        guard WhatsNewStore.shouldPresent() else { return }
        showingWhatsNew = true
    }

    private func handleIncomingURL(_ url: URL) {
        if url.scheme == "tamio", url.host == "assistant" {
            if let rawID = url.pathComponents.dropFirst().first,
               let uuid = UUID(uuidString: rawID)
            {
                ServerAssistant.shared.selectConversation(uuid)
            }
            if let root = UIWindow.shutUpKeyWindow?.rootViewController,
               root.presentedViewController != nil
            {
                root.dismiss(animated: true)
            }
            NotificationCenter.default.post(name: .tamioOpenAssistant, object: nil)
            return
        }
        if url.scheme == "tamio",
           let rawID = url.pathComponents.dropFirst().first,
           let uuid = UUID(uuidString: rawID)
        {
            if url.host == "session",
               let existing = TerminalManager.shared.terminals.first(where: { $0.id == uuid })
            {
                TerminalManager.shared.activeTerminalID = existing.id
                let host = UIHostingController(rootView: TerminalContext.DefaultPresent(context: existing))
                host.modalTransitionStyle = .coverVertical
                host.modalPresentationStyle = UIDevice.current.userInterfaceIdiom == .phone ? .fullScreen : .formSheet
                host.preferredContentSize = preferredPopOverSize
                PresentationQueue.present(next: host)
                return
            }
            if url.host == "server", store.machineGroup[uuid].isNotPlaceholder() {
                TerminalManager.shared.begin(for: uuid, force: true)
                return
            }
        }
        if url.pathExtension.lowercased() == "vtrpsc" {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                _ = try GhostRemoteStore.shared.importRelay(data: data)
            } catch {
                UIBridge.presentError(with: error.localizedDescription)
            }
            return
        }
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            let name = url.lastPathComponent.lowercased()
            if ext == "json" || ext == "tamiobackup" || name.hasSuffix(".tamiobackup.json") {
                do {
                    let data = try TamioBackupManager.readBackupData(from: url)
                    let inspected = try TamioBackupManager.inspect(data: data)
                    incomingBackup = PendingBackupImport(result: inspected)
                } catch {
                    UIBridge.presentError(with: error.localizedDescription)
                }
            }
        }
    }
}
