//
//  SettingsView.swift
//  Tamio (macOS)
//
//  Settings is a sidebar destination. Its categories and their order come from
//  TamioTerminal's ConfigLayout; this file supplies the rows for Tamio's own
//  preferences (General, Connection, About).
//

import TamioDesign
import TamioModule
import TamioTerminal
import MachineStatusView
import AppKit
import SwiftUI

struct SettingsView: View {
    /// Passed without `@ObservedObject` / `@EnvironmentObject` at the root so keeping
    /// Settings mounted while hidden never rebuilds all 12 host section closures on
    /// unrelated store or route updates; individual category rows subscribe to `TamioStore`.
    let navigation: ConfigNavigation
    /// False while Settings is kept out of sight.
    var active = true

    var body: some View {
        let store = TamioStore.shared
        GhosttyConfigurationView(
            embedded: true,
            // Each category's page is hosted on its own, so the rows carry the
            // store with them.
            hostSections: [
                ConfigHostSettingsSection(id: "general.appearance", keywords: "appearance dark light mode theme system frosted glass translucent transparent blur wallpaper") {
                    AppearanceSettings().environmentObject(store)
                },
                ConfigHostSettingsSection(id: "general.sessions", keywords: "open sessions automatically ask before closing confirmation quit") {
                    SessionSettings().environmentObject(store)
                },
                ConfigHostSettingsSection(id: "general.files", keywords: "files sftp hidden dot files show") {
                    FilesSettings()
                },
                ConfigHostSettingsSection(id: "general.sync", keywords: "icloud sync cloud encrypted passphrase servers identities credentials devices backup export import transfer") {
                    VStack(spacing: RX.Space.s4) {
                        CloudSyncSettings()
                        MacBackupTransferSettings()
                    }
                },
                ConfigHostSettingsSection(id: "connection.ssh", keywords: "ssh timeout connect wait host key known hosts fingerprint") {
                    SSHSettings().environmentObject(store)
                },
                ConfigHostSettingsSection(id: "connection.monitor", keywords: "monitor refresh interval status") {
                    MonitorSettings().environmentObject(store)
                },
                ConfigHostSettingsSection(id: "mcp.server", keywords: "mcp agent ai claude codex server model context protocol") {
                    AgentServerSettings()
                },
                ConfigHostSettingsSection(id: "mcp.setup", keywords: "mcp agent skill install prompt claude codex command") {
                    AgentSetupSettings()
                },
                ConfigHostSettingsSection(id: "mcp.activity", keywords: "mcp agent activity log history") {
                    AgentActivitySettings()
                },
                ConfigHostSettingsSection(id: "diagnostics.logs", keywords: "diagnostic logs console stdout stderr oslog crash debug error warning trace stream") {
                    MacDiagnosticLogView(active: active)
                },
                ConfigHostSettingsSection(id: "about.tamio", keywords: "version build license source github agreement privacy twitter telegram email feedback website diagnostics copy") {
                    AboutSettings().environmentObject(store)
                },
                ConfigHostSettingsSection(id: "about.updates", keywords: "update updates sparkle new version check automatically download releases") {
                    UpdateSettings()
                },
                ConfigHostSettingsSection(id: "about.acknowledgements", keywords: "acknowledgements credits libraries ghostty contributors nasa lucide rayon catussh") {
                    AcknowledgementSettings().environmentObject(store)
                },
            ],
            navigation: navigation,
            active: active,
            onApplied: { size in
                // One font size: the terminal's Font Size setting also sets the
                // size ⌘+ and ⌘− start from.
                if let size {
                    let rounded = Int(size.rounded())
                    if store.terminalFontSize != rounded {
                        store.terminalFontSize = rounded
                    }
                }
            }
        )
    }
}

/// Appearance follows the system unless the user picks Light or Dark.
enum AppearancePreference: String, CaseIterable {
    case system
    case light
    case dark

    static let key = "sb.moe.tamio.appearance"

    @MainActor
    func apply(crossFade: Bool = false) {
        // Every window draws itself again in the new appearance, which takes
        // a moment; meanwhile each shows a picture of what it was, which then
        // fades into the new one, so nothing is seen half done.
        var covers: [NSView] = []
        if crossFade {
            for window in Mac.ordinaryWindows where window.isVisible {
                guard let content = window.contentView,
                      let picture = content.bitmapImageRepForCachingDisplay(in: content.bounds)
                else { continue }
                content.cacheDisplay(in: content.bounds, to: picture)
                let image = NSImage(size: content.bounds.size)
                image.addRepresentation(picture)
                let cover = NSImageView(frame: content.bounds)
                cover.image = image
                cover.imageScaling = .scaleAxesIndependently
                cover.autoresizingMask = [.width, .height]
                content.addSubview(cover, positioned: .above, relativeTo: nil)
                covers.append(cover)
            }
        }
        Mac.setAppearance(self == .system ? nil : rawValue)
        guard !covers.isEmpty else { return }
        // On the next turn, once the windows have drawn themselves again.
        DispatchQueue.main.async {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                covers.forEach { $0.animator().alphaValue = 0 }
            } completionHandler: {
                covers.forEach { $0.removeFromSuperview() }
            }
        }
    }

    @MainActor
    static func applyStored() {
        let raw = UserDefaults.standard.string(forKey: key) ?? AppearancePreference.system.rawValue
        (AppearancePreference(rawValue: raw) ?? .system).apply()
    }
}

private struct AppearanceSettings: View {
    @AppStorage(AppearancePreference.key) private var appearance = AppearancePreference.system.rawValue
    @AppStorage(RXGlass.key) private var glass = true

    var body: some View {
        RXDividedStack {
            RXFormRow("Light or dark", description: "Terminal colors are set under Colors.") {
                RXSegmented(selection: $appearance, options: [
                    .init(AppearancePreference.system.rawValue, "System"),
                    .init(AppearancePreference.light.rawValue, "Light"),
                    .init(AppearancePreference.dark.rawValue, "Dark"),
                ], caps: false)
            }
            SwitchRow(
                "Frosted glass",
                description: "Your desktop shows through the window, its cards and the terminal, blurred. A background opacity set under Terminal stays as it is.",
                isOn: $glass
            )
        }
        .onChange(of: glass) { _ in
            TerminalGlass.refresh()
            // Text colours on glass differ; drawing every window again in its
            // appearance picks them up.
            (AppearancePreference(rawValue: appearance) ?? .system).apply(crossFade: true)
        }
        .onChange(of: appearance) { raw in
            // Once the selection has slid over: the whole app draws itself
            // again in the new appearance, which would stop it halfway.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                guard raw == appearance else { return }
                (AppearancePreference(rawValue: raw) ?? .system).apply(crossFade: true)
            }
        }
    }
}

private struct SessionSettings: View {
    @EnvironmentObject var store: TamioStore

    var body: some View {
        RXDividedStack {
            SwitchRow(
                "Show a session when it connects",
                description: "Switch to a terminal as soon as it opens.",
                isOn: $store.openInterfaceAutomatically
            )
            SwitchRow(
                "Ask before closing a session",
                description: "Confirm before closing a connected terminal or quitting.",
                isOn: Binding(get: { !store.disableConformation }, set: { store.disableConformation = !$0 })
            )
        }
    }
}

private struct FilesSettings: View {
    @AppStorage(FilesPreference.showsHiddenKey) private var showsHidden = false
    @AppStorage(FilesSyncPreference.terminalFollowsFilesKey) private var terminalFollowsFiles = false
    @AppStorage(ExternalRemoteEditor.preferenceKey) private var externalEditorRaw = ExternalRemoteEditor.none.rawValue

    private var installedEditors: [ExternalRemoteEditor] {
        ExternalRemoteEditor.installedOptions
    }

    var body: some View {
        RXDividedStack {
            SwitchRow(
                "Show hidden files",
                description: "Files whose names start with a dot, on this Mac and on servers. Each pane's Actions menu turns them on and off too.",
                isOn: $showsHidden
            )
            SwitchRow(
                "Terminal follows Files",
                description: "When you navigate folders in Files, automatically change directory in that server's active SSH terminal if it is sitting at an idle, empty prompt (requires Shell integration).",
                isOn: $terminalFollowsFiles
            )
            RXFormRow(
                "External remote editor",
                description: "Hand a remote SFTP folder to an installed editor via its SSH URL scheme. Appears in the remote pane's Actions menu once selected."
            ) {
                Picker("External remote editor", selection: $externalEditorRaw) {
                    ForEach(installedEditors) { editor in
                        Text(editor.title).tag(editor.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
        }
    }
}

private struct SSHSettings: View {
    @EnvironmentObject var store: TamioStore

    var body: some View {
        RXDividedStack {
            NumberFieldRow(
                "Connection timeout",
                description: "How long to wait for a server before giving up.",
                value: $store.timeout,
                in: 2 ... 30,
                unit: "s"
            )
            HostKeysRow()
        }
    }
}

/// How many host keys are saved, and a way to start over.
private struct HostKeysRow: View {
    @State private var count = KnownHosts.shared.count

    var body: some View {
        RXFormRow(
            "Saved host keys",
            description: "A server's key is saved the first time you connect; a server that later presents another key is refused. \(count) saved."
        ) {
            Button("Forget All…") {
                Dialogs.requiresConfirmation(
                    message: String(localized: "Forget all saved host keys?"),
                    informative: String(localized: "The key each server presents on its next connection is saved as its key."),
                    confirmTitle: String(localized: "Forget All")
                ) { confirmed in
                    guard confirmed else { return }
                    KnownHosts.shared.forgetAll()
                    count = KnownHosts.shared.count
                }
            }
            .buttonStyle(.rx)
            .disabled(count == 0)
        }
        .onAppear { count = KnownHosts.shared.count }
    }
}

/// Live status on the server cards and the Servers table.
private struct MonitorSettings: View {
    @EnvironmentObject var store: TamioStore
    @ObservedObject private var live = LiveStatusCenter.shared
    @AppStorage(HomeOverviewDashboard.enabledKey) private var showOverviewDashboard = true
    @AppStorage(SSHFlightCoordinator.enabledKey) private var showSSHFlightAnimation = true
    private let intervals = [3, 5, 10, 15, 30, 60]

    var body: some View {
        RXDividedStack {
            SwitchRow(
                "Live server status",
                description: "Show the latest load, CPU, memory, disk and traffic for servers that can sign in.",
                isOn: $live.isEnabled
            )
            SwitchRow(
                "Show fleet overview dashboard",
                description: "Display a live summary dashboard with node counts, average CPU and memory, an interactive 3D region globe, and aggregated network traffic above the Home server cards.",
                isOn: $showOverviewDashboard
            )
            SwitchRow(
                "SSH flight route animation",
                description: "Show a brief 3D Earth flight animation from your location to the server when connecting to a remote SSH terminal.",
                isOn: $showSSHFlightAnimation
            )
            SwitchRow(
                "Show server notes",
                description: "Display each server's notes on Home cards and inside the Server Inspector.",
                isOn: $store.showServerNotes
            )
            SwitchRow(
                "Show VPS renewal reminders",
                description: "Display renewal countdown badges and billing details on Home cards and in the Server Inspector.",
                isOn: $store.showRenewalReminder
            )
            RXFormRow("Refresh", description: "Visible monitors use this interval. Each server card refreshes at most once every 15 seconds, and less often for larger fleets or when another app is active.") {
                Picker("Refresh", selection: Binding(get: { max(3, store.monitorInterval) }, set: { store.monitorInterval = $0 })) {
                    ForEach(intervals, id: \.self) { seconds in
                        Text("Every \(seconds) s").tag(seconds)
                    }
                    if !intervals.contains(max(3, store.monitorInterval)) {
                        Text("Every \(store.monitorInterval) s").tag(store.monitorInterval)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}

private struct AboutSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var document: AboutDocument?
    @State private var showWhatsNew = false
    @State private var showPrivacy = false
    @State private var iconTapCount = 0
    @State private var iconBouncing = false
    @State private var copiedVersion = false
    @State private var copiedDiagnostics = false

    private struct CapabilityTile: Identifiable {
        let id: String
        let icon: String
        let tint: Color
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    private var capabilities: [CapabilityTile] {
        [
            CapabilityTile(
                id: "terminal",
                icon: "terminal.fill",
                tint: .indigo,
                title: "Ghostty Terminal",
                detail: "GPU-accelerated shell, themes & split panes"
            ),
            CapabilityTile(
                id: "globe",
                icon: "globe.asia.australia.fill",
                tint: .rxSuccess,
                title: "3D Globe & Live Status",
                detail: "Agentless telemetry, charts & 4K fleet map"
            ),
            CapabilityTile(
                id: "ai",
                icon: "sparkles",
                tint: .purple,
                title: "AI Assistant & MCP",
                detail: "Multi-provider Copilot & approval-gated tools"
            ),
            CapabilityTile(
                id: "sftp",
                icon: "folder.fill",
                tint: .rxSeries2,
                title: "Dual-Pane SFTP",
                detail: "Concurrent transfers & remote code editor"
            ),
            CapabilityTile(
                id: "sync",
                icon: "lock.shield.fill",
                tint: .teal,
                title: "Encrypted Sync & Backup",
                detail: "Zero-knowledge iCloud & AES-256-GCM export"
            ),
            CapabilityTile(
                id: "tunnel",
                icon: "arrow.left.arrow.right",
                tint: .orange,
                title: "Port Forwarding",
                detail: "Local, remote & SOCKS5 SSH tunnels"
            ),
        ]
    }

    var body: some View {
        RXDividedStack {
            heroHeader
            capabilitiesGrid
            RXFormRow("Source code", description: "zxfccmm4/tamio on GitHub · forked from missuo/tamio") {
                HStack(spacing: RX.Space.s2) {
                    Link(destination: URL(string: "https://tamio.sh")!) {
                        Label("Website", rx: "arrow.up.right.square")
                    }
                    .buttonStyle(.rx)
                    Link(destination: URL(string: "https://github.com/zxfccmm4/tamio")!) {
                        Label { Text("GitHub") } icon: { Image("github") }
                    }
                    .buttonStyle(.rx)
                }
            }
            RXFormRow("Community & feedback", description: "Follow updates, chat, or report bugs and feature requests.") {
                HStack(spacing: RX.Space.s2) {
                    Link(destination: URL(string: "https://twitter.com/st7evechou")!) {
                        Text("X")
                    }
                    .buttonStyle(.rx)
                    .help("@st7evechou")
                    Link(destination: URL(string: "https://t.me/st7eve")!) {
                        Text("Telegram")
                    }
                    .buttonStyle(.rx)
                    .help("@st7eve")
                    Link(destination: URL(string: "mailto:zxfccmm@gmail.com?subject=Feedback%20for%20Tamio")!) {
                        Text("Email")
                    }
                    .buttonStyle(.rx)
                    .help("zxfccmm@gmail.com")
                    Link(destination: URL(string: "https://github.com/zxfccmm4/tamio/issues")!) {
                        Label("Issues", rx: "arrow.up.right.square")
                    }
                    .buttonStyle(.rx)
                }
            }
            RXFormRow("Legal & privacy", description: "SSH credentials, private keys, and AI API keys stay strictly in your Mac Keychain.") {
                HStack(spacing: RX.Space.s2) {
                    Button("Privacy…") { showPrivacy = true }
                        .buttonStyle(.rx)
                    Button("License…") { document = .license }
                        .buttonStyle(.rx)
                    Button("Agreement…") { document = .agreement }
                        .buttonStyle(.rx)
                        .help("End user license agreement")
                }
            }
        }
        .sheet(item: $document) { item in
            LicenseSheet(document: item) { document = nil }
        }
        .background(
            Color.clear
                .sheet(isPresented: $showWhatsNew) {
                    MacWhatsNewSheet(showsCloseButton: true)
                }
        )
        .background(
            Color.clear
                .sheet(isPresented: $showPrivacy) {
                    MacPrivacySheet { showPrivacy = false }
                }
        )
        .task(id: iconTapCount) {
            guard iconTapCount > 0, !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.45, bounce: 0.5)) {
                iconBouncing = false
            }
        }
    }

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: RX.Space.s4) {
            HStack(alignment: .center, spacing: RX.Space.s4) {
                Button {
                    iconTapCount += 1
                    guard !reduceMotion else { return }
                    withAnimation(.spring(duration: 0.22, bounce: 0.5)) {
                        iconBouncing = true
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color.rxAccent.opacity(colorScheme == .dark ? 0.28 : 0.14),
                                        Color.clear,
                                    ],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 38
                                )
                            )
                            .frame(width: 82, height: 82)

                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 64, height: 64)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 8, y: 3)
                            .rotationEffect(.degrees(iconBouncing && !reduceMotion ? 7 : 0))
                            .scaleEffect(iconBouncing && !reduceMotion ? 1.05 : 1.0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                        Text("Tamio")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.rxInk)

                        Button {
                            copyToPasteboard(MacAboutMetadata.versionClipboardString)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copiedVersion = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copiedVersion = false }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("v\(MacAboutMetadata.displayVersion)")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                Image(systemName: copiedVersion ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedVersion ? Color.rxSuccess : Color.rxInkTertiary)
                                if copiedVersion {
                                    Text("Copied")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.rxSuccess)
                                }
                            }
                            .foregroundStyle(.rxInkSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.rxSurfaceSunken, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.rxHairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy version")
                    }

                    Text("Native SSH Client & AI Fleet Ops")
                        .font(.rxBody.weight(.medium))
                        .foregroundStyle(.rxInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("GPU-accelerated Ghostty terminal, 4K 3D Globe live telemetry, dual-pane SFTP, end-to-end encrypted iCloud sync, and approval-gated MCP AI tools.")
                        .font(.rxCaption)
                        .foregroundStyle(.rxInkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: RX.Space.s2) {
                Button {
                    showWhatsNew = true
                } label: {
                    Label("What’s New…", rx: "sparkles")
                }
                .buttonStyle(.rxPrimary)

                Link(destination: UpdateCenter.releaseNotesURL) {
                    Label("Release Notes", rx: "arrow.up.right.square")
                }
                .buttonStyle(.rx)

                Button {
                    copyToPasteboard(MacAboutMetadata.diagnosticsString)
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copiedDiagnostics = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copiedDiagnostics = false }
                    }
                } label: {
                    Label(
                        copiedDiagnostics ? String(localized: "Copied") : String(localized: "Copy System Info"),
                        rx: copiedDiagnostics ? "checkmark.circle.fill" : "doc.on.clipboard"
                    )
                }
                .buttonStyle(.rx)
                .help(MacAboutMetadata.diagnosticsString)

                Button {
                    AppRouter.shared.openSettings(SettingsCategory.diagnostics)
                } label: {
                    Label("Diagnostic Logs", rx: "doc.text")
                }
                .buttonStyle(.rx)
            }
        }
        .padding(.vertical, 14)
    }

    private var capabilitiesGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: RX.Space.s2, alignment: .top),
            GridItem(.flexible(), spacing: RX.Space.s2, alignment: .top),
        ]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: RX.Space.s2) {
            ForEach(capabilities) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(item.tint)
                        .frame(width: 28, height: 28)
                        .background(
                            item.tint.opacity(colorScheme == .dark ? 0.18 : 0.12),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.rxInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.rxInkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    Color.rxSurfaceSunken.opacity(colorScheme == .dark ? 0.72 : 0.85),
                    in: RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 0.6)
                )
            }
        }
        .padding(.vertical, 12)
    }

    private func copyToPasteboard(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}

/// Native GitHub Releases updater preferences.
private struct UpdateSettings: View {
    @ObservedObject private var center = UpdateCenter.shared

    private var statusDescription: LocalizedStringKey {
        switch center.state {
        case .checking:
            return "Checking GitHub Releases…"
        case let .available(release):
            return "Tamio \(release.version) is available."
        case let .downloading(release, progress, _, _, _):
            let pct = Int((progress * 100).rounded())
            return "Downloading Tamio \(release.version) (\(pct)%)…"
        case let .installing(_, stage):
            return LocalizedStringKey(stage.title)
        case let .readyToRelaunch(release, _):
            return "Tamio \(release.version) is ready to install and relaunch."
        case let .relaunching(release):
            return "Restarting to install Tamio \(release.version)…"
        case .upToDate:
            return "Up to date (Tamio \(UpdateCenter.currentVersion))."
        case let .failed(message):
            return LocalizedStringKey(message)
        case .idle:
            if let version = center.available {
                return "Tamio \(version) is available."
            }
            if let last = center.lastUpdateCheck {
                return "Last checked \(RXFormat.relative(last))."
            }
            return "Not checked yet."
        }
    }

    private var statusTint: Color {
        switch center.state {
        case .upToDate: return .rxSuccess
        case .available, .downloading, .installing, .readyToRelaunch, .relaunching: return .rxAccent
        case .failed: return .rxDanger
        case .checking: return .rxInkSecondary
        case .idle: return center.available != nil ? .rxAccent : .rxInkTertiary
        }
    }

    private var actionTitle: LocalizedStringKey {
        switch center.state {
        case .readyToRelaunch: return "Install & Relaunch…"
        case .available: return "View Update…"
        case .downloading, .installing, .relaunching: return "Show Progress…"
        default: return "Check for Updates…"
        }
    }

    var body: some View {
        RXDividedStack {
            SwitchRow(
                "Check for updates automatically",
                description: "Checks zxfccmm4/tamio GitHub Releases once a day and shows a notice at the bottom of the sidebar.",
                isOn: $center.automaticallyChecksForUpdates
            )
            SwitchRow(
                "Download updates automatically",
                description: "Downloads new disk images in the background so installation is ready immediately.",
                isOn: $center.automaticallyDownloadsUpdates
            )
            .disabled(!center.automaticallyChecksForUpdates)
            RXRowLayout {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if case .checking = center.state {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 10, height: 10)
                        } else {
                            Circle()
                                .fill(statusTint)
                                .frame(width: 7, height: 7)
                        }
                        Text("Check now")
                            .font(.rxBody)
                            .foregroundStyle(.rxInk)
                    }
                    HelpText(statusDescription)
                    if case let .downloading(_, progress, _, _, _) = center.state {
                        ProgressView(value: progress)
                            .tint(.rxAccent)
                            .frame(maxWidth: 260)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: RX.Space.s2) {
                    Link(destination: UpdateCenter.releasesPageURL) {
                        Label("Releases", rx: "arrow.up.right.square")
                    }
                    .buttonStyle(.rx)
                    Button(actionTitle) {
                        center.checkNow()
                    }
                    .buttonStyle(.rxPrimary)
                }
            }
            .padding(.vertical, 10)
            .frame(minHeight: RX.formRowMinHeight)
        }
    }
}

private struct AcknowledgementSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loveCount = 0

    var body: some View {
        RXDividedStack {
            RXFormRow("Upstream repository", description: "missuo/tamio — Original Tamio macOS & Foundation project (MIT).") {
                Link(destination: URL(string: "https://github.com/missuo/tamio")!) {
                    Label { Text("GitHub") } icon: { Image("github") }
                }
                .buttonStyle(.rx)
            }
            // Everyone who has contributed on GitHub, preserving the upstream
            // contributor order (gh api repos/missuo/tamio/contributors) per AGENTS.md.
            RXFormRow("Contributors", description: "@zxfccmm4 · @mizorewww · @missuo · @Lakr233 · @sarkrui · @SukkaW · @thedavidweng · @delete-cloud · @FahimFBA · @NyaMisty · @FaiChou · @dong4j · @pengpercy") {
                Link(destination: URL(string: "https://github.com/zxfccmm4/tamio/graphs/contributors")!) {
                    Label("Contributors", rx: "arrow.up.right.square")
                }
                .buttonStyle(.rx)
            }
            RXFormRow("Based on", description: "mizorewww/catussh · Lakr233/Rayon — Originally created by Lakr Aream (@Lakr233) with @__oquery, @zlind0, @unixzii, @82flex and @xnth97. This version is not affiliated with or endorsed by them.") {
                EmptyView()
            }
            RXFormRow("Terminal", description: "Ghostty, its configuration catalog and app icon presets (MIT, Ghostty contributors).") {
                Link(destination: URL(string: "https://ghostty.org")!) {
                    Label("ghostty.org", rx: "arrow.up.right.square")
                }
                .buttonStyle(.rx)
            }
            RXFormRow("Libraries & imagery", description: "libssh2 · NSRemoteShell · XMLCoder · SymbolPicker · Keychain · MarkdownView · NASA Blue & Black Marble (Public Domain)") {
                Link(destination: URL(string: "https://libssh2.org")!) {
                    Label("libssh2.org", rx: "arrow.up.right.square")
                }
                .buttonStyle(.rx)
            }
            RXFormRow("Icons", description: "The sidebar's icons are Lucide's (ISC, Lucide contributors; portions MIT, Cole Bemis, from Feather).") {
                Link(destination: URL(string: "https://lucide.dev")!) {
                    Label("lucide.dev", rx: "arrow.up.right.square")
                }
                .buttonStyle(.rx)
            }
            HStack(alignment: .center, spacing: RX.Space.s3) {
                Button {
                    loveCount += 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.red)
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : loveCount)
                        Text("Made with love by Steve")
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .font(.rxCaption)
                }
                .buttonStyle(.plain)

                Spacer(minLength: RX.Space.s2)

                Text("© 2026 MOE AI LLC · MIT License")
                    .font(.rxCaption)
                    .foregroundStyle(.rxInkTertiary)
            }
            .padding(.vertical, 12)
        }
    }
}

/// Shared version and platform diagnostics formatting for Settings › About and the About panel.
enum MacAboutMetadata {
    static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    static var displayVersion: String {
        let base = (buildNumber == shortVersion || buildNumber.isEmpty) ? shortVersion : "\(shortVersion) (\(buildNumber))"
        #if DEBUG
            return "\(base) · Debug"
        #else
            return base
        #endif
    }

    static var versionClipboardString: String {
        "Tamio \(displayVersion)"
    }

    static var architecture: String {
        #if arch(arm64)
            return "Apple Silicon"
        #elseif arch(x86_64)
            return "Intel"
        #else
            return "macOS"
        #endif
    }

    static var diagnosticsString: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return "Tamio \(displayVersion) · macOS \(osString) (\(architecture))"
    }
}

private struct MacPrivacySheet: View {
    let close: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private struct Commitment: Identifiable {
        let id: Int
        let icon: String
        let tint: Color
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    private var commitments: [Commitment] {
        [
            .init(
                id: 1,
                icon: "key.fill",
                tint: .orange,
                title: "Local Keychain storage",
                detail: "All SSH passwords, private keys, passphrases, and AI API keys stay exclusively in your Mac Keychain and never leave your control."
            ),
            .init(
                id: 2,
                icon: "network",
                tint: .rxSeries2,
                title: "Direct server connections",
                detail: "SSH, SFTP, and live monitoring traffic goes directly from your Mac to your servers with no relay or third-party proxy."
            ),
            .init(
                id: 3,
                icon: "sparkles",
                tint: .purple,
                title: "Approval-gated AI & MCP",
                detail: "Only your prompts and explicitly approved command outputs are sent to the AI provider you configure—never passwords or private keys."
            ),
            .init(
                id: 4,
                icon: "icloud.fill",
                tint: .teal,
                title: "End-to-end encrypted iCloud Sync",
                detail: "Optional iCloud Sync seals your server inventory under your own passphrase before storing it in your private Apple iCloud account."
            ),
            .init(
                id: 5,
                icon: "hand.raised.fill",
                tint: .rxSuccess,
                title: "Zero tracking",
                detail: "Tamio collects zero analytics, zero crash tracking, and zero advertising telemetry."
            ),
        ]
    }

    var body: some View {
        SheetScaffold("Privacy Policy") {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                ForEach(commitments) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(item.tint)
                            .frame(width: 30, height: 30)
                            .background(
                                item.tint.opacity(colorScheme == .dark ? 0.18 : 0.12),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .padding(.top, 1)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.rxBody.weight(.semibold))
                                .foregroundStyle(.rxInk)
                            Text(item.detail)
                                .font(.rxCaption)
                                .foregroundStyle(.rxInkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(
                        Color.rxSurfaceSunken.opacity(colorScheme == .dark ? 0.72 : 0.85),
                        in: RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 0.6)
                    )
                }
            }
        } footer: {
            Spacer()
            Button("Done", action: close)
                .buttonStyle(.rxPrimary)
                .keyboardShortcut(.defaultAction)
        }
        .frame(width: 540)
    }
}

/// Native floating About panel shown from the Tamio menu bar item (`Tamio › About Tamio`).
struct MacAboutPanelView: View {
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var iconTapCount = 0
    @State private var iconBouncing = false
    @State private var copied = false
    @State private var showWhatsNew = false
    @State private var loveCount = 0

    var body: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 16)

            Button {
                iconTapCount += 1
                guard !reduceMotion else { return }
                withAnimation(.spring(duration: 0.22, bounce: 0.5)) {
                    iconBouncing = true
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.rxAccent.opacity(colorScheme == .dark ? 0.30 : 0.15),
                                    Color.clear,
                                ],
                                center: .center,
                                startRadius: 12,
                                endRadius: 54
                            )
                        )
                        .frame(width: 116, height: 116)

                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 84, height: 84)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 12, y: 5)
                        .rotationEffect(.degrees(iconBouncing && !reduceMotion ? 8 : 0))
                        .scaleEffect(iconBouncing && !reduceMotion ? 1.05 : 1.0)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("Tamio")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.rxInk)

                Text("Native SSH Client & AI Fleet Ops")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.rxInkSecondary)
            }

            Button {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(MacAboutMetadata.diagnosticsString, forType: .string)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { copied = false }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Version \(MacAboutMetadata.displayVersion)")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.rxInkSecondary)
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(copied ? Color.rxSuccess : Color.rxInkTertiary)
                    if copied {
                        Text("Copied")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.rxSuccess)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Color.rxSurfaceSunken.opacity(0.85), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        copied ? Color.rxSuccess.opacity(0.45) : Color.rxHairline,
                        lineWidth: 0.75
                    )
                )
            }
            .buttonStyle(.plain)
            .help(MacAboutMetadata.diagnosticsString)

            HStack(spacing: RX.Space.s2) {
                Button {
                    showWhatsNew = true
                } label: {
                    Label("What’s New", rx: "sparkles")
                }
                .buttonStyle(.rxPrimary)

                Button("Check for Updates") {
                    MainWindow.show()
                    UpdateCenter.shared.checkNow()
                    close()
                }
                .buttonStyle(.rx)

                Link(destination: URL(string: "https://github.com/zxfccmm4/tamio")!) {
                    Label { Text("GitHub") } icon: { Image("github") }
                }
                .buttonStyle(.rx)
            }
            .padding(.top, 4)

            Hairline()
                .padding(.horizontal, 24)
                .padding(.top, 6)

            VStack(spacing: 4) {
                Button {
                    loveCount += 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.red)
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : loveCount)
                        Text("Made with love by Steve")
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)

                Text("Copyright © 2026 MOE AI LLC")
                    .font(.system(size: 11))
                    .foregroundStyle(.rxInkTertiary)

                Text("Based on Rayon · © 2022 Lakr Aream · © 2026 mizorewww & catussh contributors")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.rxInkTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            }
            .padding(.bottom, 18)
        }
        .frame(width: 340)
        .task(id: iconTapCount) {
            guard iconTapCount > 0, !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.45, bounce: 0.5)) {
                iconBouncing = false
            }
        }
        .sheet(isPresented: $showWhatsNew) {
            MacWhatsNewSheet(showsCloseButton: true)
        }
    }
}

enum AboutDocument: String, Identifiable {
    case license = "LICENSE"
    case agreement = "EULA"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .license: return String(localized: "License")
        case .agreement: return String(localized: "End User License Agreement")
        }
    }

    var text: String {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: nil),
              let string = try? String(contentsOf: url, encoding: .utf8)
        else { return String(localized: "The text could not be loaded.") }
        return string
    }
}

struct LicenseSheet: View {
    let document: AboutDocument
    let close: () -> Void

    var body: some View {
        SheetScaffold(document.title) {
            ScrollView {
                Text(document.text)
                    .font(.system(size: 12))
                    .foregroundStyle(.rxInkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RX.Space.s4)
            }
            .frame(height: 320)
            .background(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        } footer: {
            Spacer()
            Button("Done", action: close)
                .buttonStyle(.rxPrimary)
                .keyboardShortcut(.defaultAction)
        }
        .frame(width: 600)
    }
}

/// First launch: the license in a scroll card, the agree checkbox, Quit and Continue.
struct AgreementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var agreed = false

    var body: some View {
        SheetScaffold("Welcome to Tamio") {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                ScrollView {
                    Text(AboutDocument.agreement.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.rxInkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s4)
                }
                .frame(height: 240)
                .background(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
                Toggle("I have read and agree to the license", isOn: $agreed)
                    .rxCheckboxToggle()
                    .font(.rxBody)
            }
        } footer: {
            Button("Quit") { Mac.terminate() }
                .buttonStyle(.rx)
            Spacer()
            Button("Continue") {
                TamioStore.shared.licenseAgreed = true
                dismiss()
            }
            .buttonStyle(.rxPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(!agreed)
        }
        .frame(width: 560)
        .interactiveDismissDisabled()
    }
}
