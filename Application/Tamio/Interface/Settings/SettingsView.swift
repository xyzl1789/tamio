//
//  SettingsView.swift
//  Tamio (macOS)
//
//  Settings is a sidebar destination. Its categories and their order come from
//  TamioTerminal's ConfigLayout; this file supplies the rows for Tamio's own
//  preferences (General, Connection, About).
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import TamioTerminal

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
                ConfigHostSettingsSection(id: "general.sessions", keywords: "open sessions automatically ask before closing confirmation quit command history suggestions autocomplete session log record folder filename template ansi") {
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

private struct SettingsSectionBridge<VC: NSViewController & SettingsMeasurableController>: NSViewControllerRepresentable {
    let make: () -> VC

    func makeNSViewController(context _: Context) -> VC {
        make()
    }

    func updateNSViewController(_ vc: VC, context _: Context) {
        vc.refreshFromModel()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController vc: VC, context _: Context) -> CGSize? {
        let raw = proposal.width ?? 620
        guard raw.isFinite, raw > 0 else { return nil }
        let width = max(280, raw)
        return CGSize(width: width, height: vc.measuredHeight(forWidth: width))
    }
}

private struct AppearanceSettings: View {
    var body: some View { SettingsSectionBridge { AppearanceSettingsVC() } }
}

private struct SessionSettings: View {
    var body: some View { SettingsSectionBridge { SessionSettingsVC() } }
}

private struct FilesSettings: View {
    var body: some View { SettingsSectionBridge { FilesSettingsVC() } }
}

private struct SSHSettings: View {
    var body: some View { SettingsSectionBridge { SSHSettingsVC() } }
}

private struct MonitorSettings: View {
    var body: some View { SettingsSectionBridge { MonitorSettingsVC() } }
}

@MainActor
private final class AppearanceSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private let appearancePicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        appearancePicker.onSelect = { [weak self] id in
            self?.appearanceSelected(id)
        }
        appearancePicker.setContentHuggingPriority(.required, for: .horizontal)
        appearancePicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        let raw = UserDefaults.standard.string(forKey: AppearancePreference.key) ?? AppearancePreference.system.rawValue
        let mode = AppearancePreference(rawValue: raw) ?? .system
        updateAppearancePicker(mode: mode, animated: false)
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Light or dark"),
            description: String(localized: "Terminal colors are set under Colors."),
            control: appearancePicker
        ))

        let glassOn = UserDefaults.standard.object(forKey: RXGlass.key) as? Bool ?? false
        let glassToggle = RXNativeSettingsStack.makeSwitch(isOn: glassOn, target: self, action: #selector(glassChanged(_:)))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Frosted glass"),
            description: String(localized: "Your desktop shows through the window, its cards and the terminal, blurred. A background opacity set under Terminal stays as it is."),
            control: glassToggle
        ))
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    private func updateAppearancePicker(mode: AppearancePreference, animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: AppearancePreference.system.rawValue, title: String(localized: "System"), systemImage: "circle.lefthalf.filled", tint: .systemBlue, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: AppearancePreference.light.rawValue, title: String(localized: "Light"), systemImage: "sun.max.fill", tint: .systemOrange, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: AppearancePreference.dark.rawValue, title: String(localized: "Dark"), systemImage: "moon.fill", tint: .systemIndigo, showsTitleWhenUnselected: true),
        ]
        appearancePicker.configure(items: items, selectedID: mode.rawValue, animated: animated)
    }

    private func appearanceSelected(_ id: String) {
        guard let chosen = AppearancePreference(rawValue: id) else { return }
        UserDefaults.standard.set(chosen.rawValue, forKey: AppearancePreference.key)
        updateAppearancePicker(mode: chosen, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let latest = UserDefaults.standard.string(forKey: AppearancePreference.key) ?? AppearancePreference.system.rawValue
            guard latest == chosen.rawValue else { return }
            chosen.apply(crossFade: true)
        }
    }

    @objc private func glassChanged(_ sender: NSSwitch) {
        UserDefaults.standard.set(sender.state == .on, forKey: RXGlass.key)
        TerminalGlass.refresh()
        let raw = UserDefaults.standard.string(forKey: AppearancePreference.key) ?? AppearancePreference.system.rawValue
        (AppearancePreference(rawValue: raw) ?? .system).apply(crossFade: true)
    }
}

@MainActor
private final class SessionSettingsVC: NSViewController, SettingsMeasurableController, NSTextFieldDelegate {
    private let stack = RXNativeSettingsStack()
    private let store = TamioStore.shared
    private let templateField = NSTextField()
    private let previewLabel = NSTextField(wrappingLabelWithString: "")
    private let customKeywordsField = NSTextField()

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        templateField.delegate = self
        templateField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        templateField.placeholderString = SessionLogSettings.defaultFilenameTemplate
        templateField.translatesAutoresizingMaskIntoConstraints = false
        templateField.widthAnchor.constraint(equalToConstant: 240).isActive = true

        previewLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        previewLabel.textColor = RXNativeColor.inkSecondary

        customKeywordsField.delegate = self
        customKeywordsField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        customKeywordsField.placeholderString = "FATAL:#ff5555, TODO:#f1fa8c"
        customKeywordsField.translatesAutoresizingMaskIntoConstraints = false
        customKeywordsField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Show a session when it connects"),
            description: String(localized: "Switch to a terminal as soon as it opens."),
            control: RXNativeSettingsStack.makeSwitch(isOn: store.openInterfaceAutomatically, target: self, action: #selector(toggleAutoOpen(_:)))
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Ask before closing a session"),
            description: String(localized: "Confirm before closing a connected terminal or quitting."),
            control: RXNativeSettingsStack.makeSwitch(isOn: !store.disableConformation, target: self, action: #selector(toggleConfirmClose(_:)))
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Command suggestions"),
            description: String(localized: "Suggest previously run commands per server as you type, with inline preview and Tab completion."),
            control: RXNativeSettingsStack.makeSwitch(isOn: CommandHistoryStore.isEnabled, target: self, action: #selector(toggleCommandSuggestions(_:)))
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Terminal syntax highlighting"),
            description: String(localized: "Theme-aware ANSI coloring for logs, IPs, paths, and exceptions outside full-screen TUI apps. Toggleable per session from the right-click menu."),
            control: RXNativeSettingsStack.makeSwitch(isOn: TerminalSyntaxHighlightSettings.isEnabled, target: self, action: #selector(toggleSyntaxHighlight(_:)))
        ))
        customKeywordsField.stringValue = TerminalSyntaxHighlightSettings.customRules
            .map { "\($0.keyword):\($0.hexColor)" }
            .joined(separator: ", ")
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Custom highlight keywords"),
            description: String(localized: "Comma-separated keyword:#RRGGBB pairs merged into the active theme palette."),
            control: customKeywordsField
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Auto-record session logs"),
            description: String(localized: "Automatically create an independent log file when each SSH session connects."),
            control: RXNativeSettingsStack.makeSwitch(isOn: SessionLogSettings.autoStart, target: self, action: #selector(toggleAutoLog(_:)))
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Strip ANSI escape codes in logs"),
            description: String(localized: "Save clean readable text by stripping terminal color and control sequences."),
            control: RXNativeSettingsStack.makeSwitch(isOn: SessionLogSettings.stripANSI, target: self, action: #selector(toggleStripANSI(_:)))
        ))

        let folderURL = SessionLogSettings.resolvedDirectoryURL()
        let chooseBtn = RXNativeButton(title: String(localized: "Choose…"), style: .secondary, size: .small, target: self, action: #selector(chooseLogFolder))
        let openBtn = RXNativeButton(title: String(localized: "Open"), style: .secondary, size: .small, target: self, action: #selector(openLogFolder))
        let folderButtons = NSStackView(views: [chooseBtn, openBtn])
        folderButtons.orientation = .horizontal
        folderButtons.spacing = 6
        if SessionLogSettings.customDirectoryPath != nil {
            let resetBtn = RXNativeButton(title: String(localized: "Reset"), style: .secondary, size: .small, target: self, action: #selector(resetLogFolder))
            folderButtons.addArrangedSubview(resetBtn)
        }
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Session log folder"),
            description: folderURL.path,
            control: folderButtons
        ))

        templateField.stringValue = SessionLogSettings.filenameTemplate
        updatePreview()
        let templateBox = NSStackView(views: [templateField, previewLabel])
        templateBox.orientation = .vertical
        templateBox.alignment = .leading
        templateBox.spacing = 4
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Log filename format"),
            description: String(localized: "Supports {name}, {host}, {date}, and {time}."),
            control: templateBox
        ))
    }

    private func updatePreview() {
        let sample = SessionLogSettings.makeFilename(
            name: "prod-web",
            host: "192.0.2.10",
            template: templateField.stringValue
        )
        previewLabel.stringValue = String(localized: "Preview: \(sample)")
    }

    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as? NSTextField) === templateField {
            SessionLogSettings.filenameTemplate = templateField.stringValue
            updatePreview()
        } else if (obj.object as? NSTextField) === customKeywordsField {
            let parsed = customKeywordsField.stringValue
                .split(separator: ",")
                .compactMap { part -> TerminalSyntaxCustomRule? in
                    let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard pair.count == 2, !pair[0].isEmpty, pair[1].hasPrefix("#"), pair[1].count == 7 else { return nil }
                    return TerminalSyntaxCustomRule(keyword: pair[0], hexColor: pair[1])
                }
            TerminalSyntaxHighlightSettings.customRules = parsed
        }
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func toggleAutoOpen(_ sender: NSSwitch) {
        store.openInterfaceAutomatically = sender.state == .on
    }

    @objc private func toggleConfirmClose(_ sender: NSSwitch) {
        store.disableConformation = !(sender.state == .on)
    }

    @objc private func toggleCommandSuggestions(_ sender: NSSwitch) {
        CommandHistoryStore.isEnabled = sender.state == .on
    }

    @objc private func toggleSyntaxHighlight(_ sender: NSSwitch) {
        TerminalSyntaxHighlightSettings.isEnabled = sender.state == .on
    }

    @objc private func toggleAutoLog(_ sender: NSSwitch) {
        SessionLogSettings.autoStart = sender.state == .on
    }

    @objc private func toggleStripANSI(_ sender: NSSwitch) {
        SessionLogSettings.stripANSI = sender.state == .on
    }

    @objc private func chooseLogFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = SessionLogSettings.resolvedDirectoryURL()
        if panel.runModal() == .OK, let url = panel.url {
            SessionLogSettings.customDirectoryPath = url.path
            refreshFromModel()
        }
    }

    @objc private func openLogFolder() {
        let dir = SessionLogSettings.resolvedDirectoryURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func resetLogFolder() {
        SessionLogSettings.customDirectoryPath = nil
        refreshFromModel()
    }
}

@MainActor
private final class FilesSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private var editors: [ExternalRemoteEditor] = []

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        let showsHidden = UserDefaults.standard.bool(forKey: FilesPreference.showsHiddenKey)
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Show hidden files"),
            description: String(localized: "Files whose names start with a dot, on this Mac and on servers. Each pane's Actions menu turns them on and off too."),
            control: RXNativeSettingsStack.makeSwitch(isOn: showsHidden, target: self, action: #selector(toggleHidden(_:)))
        ))

        let follows = UserDefaults.standard.bool(forKey: FilesSyncPreference.terminalFollowsFilesKey)
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Terminal follows Files"),
            description: String(localized: "When you navigate folders in Files, automatically change directory in that server's active SSH terminal if it is sitting at an idle, empty prompt (requires Shell integration)."),
            control: RXNativeSettingsStack.makeSwitch(isOn: follows, target: self, action: #selector(toggleFollows(_:)))
        ))

        editors = ExternalRemoteEditor.installedOptions
        let currentRaw = UserDefaults.standard.string(forKey: ExternalRemoteEditor.preferenceKey) ?? ExternalRemoteEditor.none.rawValue
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for editor in editors {
            popup.addItem(withTitle: editor.title)
        }
        if let idx = editors.firstIndex(where: { $0.rawValue == currentRaw }) {
            popup.selectItem(at: idx)
        }
        popup.target = self
        popup.action = #selector(editorChanged(_:))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "External remote editor"),
            description: String(localized: "Hand a remote SFTP folder to an installed editor via its SSH URL scheme. Appears in the remote pane's Actions menu once selected."),
            control: popup
        ))
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func toggleHidden(_ sender: NSSwitch) {
        UserDefaults.standard.set(sender.state == .on, forKey: FilesPreference.showsHiddenKey)
    }

    @objc private func toggleFollows(_ sender: NSSwitch) {
        UserDefaults.standard.set(sender.state == .on, forKey: FilesSyncPreference.terminalFollowsFilesKey)
    }

    @objc private func editorChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < editors.count else { return }
        UserDefaults.standard.set(editors[idx].rawValue, forKey: ExternalRemoteEditor.preferenceKey)
    }
}

@MainActor
private final class SSHSettingsVC: NSViewController, SettingsMeasurableController, NSTextFieldDelegate {
    private let stack = RXNativeSettingsStack()
    private let store = TamioStore.shared
    private let timeoutField = NSTextField()
    private let stepper = NSStepper()

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        timeoutField.delegate = self
        timeoutField.alignment = .right
        timeoutField.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        timeoutField.translatesAutoresizingMaskIntoConstraints = false
        timeoutField.widthAnchor.constraint(equalToConstant: 48).isActive = true

        stepper.minValue = 2
        stepper.maxValue = 30
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepperChanged(_:))
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        let timeout = max(2, min(30, store.timeout))
        timeoutField.integerValue = timeout
        stepper.integerValue = timeout

        let unit = NSTextField(labelWithString: "s")
        unit.font = RXNativeFont.help
        unit.textColor = RXNativeColor.inkSecondary
        let timeoutControl = NSStackView(views: [timeoutField, stepper, unit])
        timeoutControl.orientation = .horizontal
        timeoutControl.alignment = .centerY
        timeoutControl.spacing = 6

        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Connection timeout"),
            description: String(localized: "How long to wait for a server before giving up."),
            control: timeoutControl
        ))

        let count = KnownHosts.shared.count
        let forgetBtn = RXNativeSettingsStack.makeButton(String(localized: "Forget All…"), target: self, action: #selector(forgetHostKeys))
        forgetBtn.isEnabled = count > 0
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Saved host keys"),
            description: String(localized: "A server's key is saved the first time you connect; a server that later presents another key is refused. \(count) saved."),
            control: forgetBtn
        ))
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        let val = max(2, min(30, sender.integerValue))
        store.timeout = val
        timeoutField.integerValue = val
    }

    func controlTextDidEndEditing(_: Notification) {
        let val = max(2, min(30, timeoutField.integerValue))
        store.timeout = val
        timeoutField.integerValue = val
        stepper.integerValue = val
    }

    @objc private func forgetHostKeys() {
        Dialogs.requiresConfirmation(
            message: String(localized: "Forget all saved host keys?"),
            informative: String(localized: "The key each server presents on its next connection is saved as its key."),
            confirmTitle: String(localized: "Forget All")
        ) { [weak self] confirmed in
            guard confirmed else { return }
            KnownHosts.shared.forgetAll()
            self?.refreshFromModel()
        }
    }
}

@MainActor
private final class MonitorSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private let store = TamioStore.shared
    private let live = LiveStatusCenter.shared
    private var intervalOptions: [Int] = []

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Live server status"),
            description: String(localized: "Show the latest load, CPU, memory, disk and traffic for servers that can sign in."),
            control: RXNativeSettingsStack.makeSwitch(isOn: live.isEnabled, target: self, action: #selector(toggleLive(_:)))
        ))

        let showOverview = UserDefaults.standard.object(forKey: HomeOverviewDashboard.enabledKey) as? Bool ?? true
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Show fleet overview dashboard"),
            description: String(localized: "Display a live summary dashboard with node counts, average CPU and memory, an interactive 3D region globe, and aggregated network traffic above the Home server cards."),
            control: RXNativeSettingsStack.makeSwitch(isOn: showOverview, target: self, action: #selector(toggleOverview(_:)))
        ))

        let showFlight = UserDefaults.standard.object(forKey: SSHFlightCoordinator.enabledKey) as? Bool ?? true
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "SSH flight route animation"),
            description: String(localized: "Show a brief 3D Earth flight animation from your location to the server when connecting to a remote SSH terminal."),
            control: RXNativeSettingsStack.makeSwitch(isOn: showFlight, target: self, action: #selector(toggleFlight(_:)))
        ))

        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Show server notes"),
            description: String(localized: "Display each server's notes on Home cards and inside the Server Inspector."),
            control: RXNativeSettingsStack.makeSwitch(isOn: store.showServerNotes, target: self, action: #selector(toggleNotes(_:)))
        ))

        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Show VPS renewal reminders"),
            description: String(localized: "Display renewal countdown badges and billing details on Home cards and in the Server Inspector."),
            control: RXNativeSettingsStack.makeSwitch(isOn: store.showRenewalReminder, target: self, action: #selector(toggleRenewal(_:)))
        ))

        let current = max(3, store.monitorInterval)
        var opts = [3, 5, 10, 15, 30, 60]
        if !opts.contains(current) { opts.append(current) }
        intervalOptions = opts
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for sec in opts {
            popup.addItem(withTitle: String(localized: "Every \(sec) s"))
        }
        if let idx = opts.firstIndex(of: current) {
            popup.selectItem(at: idx)
        }
        popup.target = self
        popup.action = #selector(intervalChanged(_:))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Refresh"),
            description: String(localized: "Visible monitors use this interval. Each server card refreshes at most once every 15 seconds, and less often for larger fleets or when another app is active."),
            control: popup
        ))
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func toggleLive(_ sender: NSSwitch) { live.isEnabled = sender.state == .on }
    @objc private func toggleOverview(_ sender: NSSwitch) { UserDefaults.standard.set(sender.state == .on, forKey: HomeOverviewDashboard.enabledKey) }
    @objc private func toggleFlight(_ sender: NSSwitch) { UserDefaults.standard.set(sender.state == .on, forKey: SSHFlightCoordinator.enabledKey) }
    @objc private func toggleNotes(_ sender: NSSwitch) { store.showServerNotes = sender.state == .on }
    @objc private func toggleRenewal(_ sender: NSSwitch) { store.showRenewalReminder = sender.state == .on }
    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < intervalOptions.count else { return }
        store.monitorInterval = intervalOptions[idx]
    }
}

private struct AboutSettings: View {
    var body: some View { SettingsSectionBridge { AboutSettingsVC() } }
}

@MainActor
private final class AboutSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private var copiedVersion = false
    private var copiedDiagnostics = false

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        stack.appendDividedRow(buildHeroHeader())
        stack.appendDividedRow(buildCapabilitiesGrid())

        let sourceButtons = NSStackView(views: [
            RXNativeSettingsStack.makeButton(String(localized: "Website"), target: self, action: #selector(openWebsite)),
            RXNativeSettingsStack.makeButton(String(localized: "GitHub"), target: self, action: #selector(openGitHub)),
        ])
        sourceButtons.orientation = .horizontal
        sourceButtons.spacing = RX.Space.s2
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Source code"),
            description: String(localized: "zxfccmm4/tamio on GitHub · forked from missuo/tamio"),
            control: sourceButtons
        ))

        let xBtn = RXNativeSettingsStack.makeButton("X", target: self, action: #selector(openX)); xBtn.toolTip = "@st7evechou"
        let tgBtn = RXNativeSettingsStack.makeButton("Telegram", target: self, action: #selector(openTelegram)); tgBtn.toolTip = "@st7eve"
        let mailBtn = RXNativeSettingsStack.makeButton(String(localized: "Email"), target: self, action: #selector(openMail)); mailBtn.toolTip = "zxfccmm@gmail.com"
        let issuesBtn = RXNativeSettingsStack.makeButton(String(localized: "Issues"), target: self, action: #selector(openIssues))
        let socialButtons = NSStackView(views: [xBtn, tgBtn, mailBtn, issuesBtn])
        socialButtons.orientation = .horizontal
        socialButtons.spacing = RX.Space.s2
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Community & feedback"),
            description: String(localized: "Follow updates, chat, or report bugs and feature requests."),
            control: socialButtons
        ))

        let privacyBtn = RXNativeSettingsStack.makeButton(String(localized: "Privacy…"), target: self, action: #selector(showPrivacy))
        let licenseBtn = RXNativeSettingsStack.makeButton(String(localized: "License…"), target: self, action: #selector(showLicense))
        let eulaBtn = RXNativeSettingsStack.makeButton(String(localized: "Agreement…"), target: self, action: #selector(showAgreement))
        eulaBtn.toolTip = String(localized: "End user license agreement")
        let legalButtons = NSStackView(views: [privacyBtn, licenseBtn, eulaBtn])
        legalButtons.orientation = .horizontal
        legalButtons.spacing = RX.Space.s2
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Legal & privacy"),
            description: String(localized: "SSH credentials, private keys, and AI API keys stay strictly in your Mac Keychain."),
            control: legalButtons
        ))
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    private func buildHeroHeader() -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = RX.Space.s4

        let iconBtn = NSButton()
        iconBtn.isBordered = false
        iconBtn.image = NSApp.applicationIconImage
        iconBtn.imageScaling = .scaleProportionallyUpOrDown
        iconBtn.target = self
        iconBtn.action = #selector(bounceIcon(_:))
        iconBtn.wantsLayer = true
        iconBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconBtn.widthAnchor.constraint(equalToConstant: 64),
            iconBtn.heightAnchor.constraint(equalToConstant: 64),
        ])

        let titleLbl = NSTextField(labelWithString: "Tamio")
        titleLbl.font = NSFont.systemFont(ofSize: 20, weight: .bold)
        titleLbl.textColor = RXNativeColor.ink

        let verTitle = copiedVersion ? String(localized: "Copied") : "v\(MacAboutMetadata.displayVersion)"
        let verBtn = RXNativeButton(
            title: verTitle,
            style: .secondary,
            size: .small,
            systemImage: copiedVersion ? "checkmark.circle.fill" : "doc.on.doc",
            target: self,
            action: #selector(copyVersion)
        )
        verBtn.imagePosition = .imageTrailing
        verBtn.contentTintColor = copiedVersion ? RXNativeColor.success : RXNativeColor.inkSecondary
        verBtn.toolTip = String(localized: "Click to copy version")

        let titleRow = NSStackView(views: [titleLbl, verBtn])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = RX.Space.s2

        let subtitle = NSTextField(wrappingLabelWithString: String(localized: "Native SSH Client & AI Fleet Ops"))
        subtitle.font = RXNativeFont.bodyStrong
        subtitle.textColor = RXNativeColor.inkSecondary

        let summary = NSTextField(wrappingLabelWithString: String(localized: "GPU-accelerated Ghostty terminal, 4K 3D Globe live telemetry, dual-pane SFTP, end-to-end encrypted iCloud sync, and approval-gated MCP AI tools."))
        summary.font = RXNativeFont.caption
        summary.textColor = RXNativeColor.inkTertiary
        summary.maximumNumberOfLines = 0

        let textStack = NSStackView(views: [titleRow, subtitle, summary])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4

        let topRow = NSStackView(views: [iconBtn, textStack])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = RX.Space.s4

        let whatsNewBtn = RXNativeSettingsStack.makeButton(String(localized: "What’s New…"), primary: true, target: self, action: #selector(openWhatsNew))
        let notesBtn = RXNativeSettingsStack.makeButton(String(localized: "Release Notes"), target: self, action: #selector(openReleaseNotes))
        let copyInfoBtn = RXNativeSettingsStack.makeButton(copiedDiagnostics ? String(localized: "Copied") : String(localized: "Copy System Info"), target: self, action: #selector(copyDiagnostics))
        copyInfoBtn.toolTip = MacAboutMetadata.diagnosticsString
        let logsBtn = RXNativeSettingsStack.makeButton(String(localized: "Diagnostic Logs"), target: self, action: #selector(openLogs))

        let actionsRow = NSStackView(views: [whatsNewBtn, notesBtn, copyInfoBtn, logsBtn])
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = RX.Space.s2

        container.addArrangedSubview(topRow)
        container.addArrangedSubview(actionsRow)

        let wrapper = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 14),
            container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -14),
            topRow.widthAnchor.constraint(equalTo: container.widthAnchor),
        ])
        return wrapper
    }

    private func buildCapabilitiesGrid() -> NSView {
        let items: [(String, NSColor, String, String)] = [
            ("terminal.fill", .systemIndigo, String(localized: "Ghostty Terminal"), String(localized: "GPU-accelerated shell, themes & split panes")),
            ("globe.asia.australia.fill", RXNativeColor.success, String(localized: "3D Globe & Live Status"), String(localized: "Agentless telemetry, charts & 4K fleet map")),
            ("sparkles", .systemPurple, String(localized: "AI Assistant & MCP"), String(localized: "Multi-provider Copilot & approval-gated tools")),
            ("folder.fill", RXNativeColor.series2, String(localized: "Dual-Pane SFTP"), String(localized: "Concurrent transfers & remote code editor")),
            ("lock.shield.fill", .systemTeal, String(localized: "Encrypted Sync & Backup"), String(localized: "Zero-knowledge iCloud & AES-256-GCM export")),
            ("arrow.left.arrow.right", .systemOrange, String(localized: "Port Forwarding"), String(localized: "Local, remote & SOCKS5 SSH tunnels")),
        ]

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.spacing = RX.Space.s2
        grid.translatesAutoresizingMaskIntoConstraints = false

        var idx = 0
        while idx < items.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.alignment = .top
            row.spacing = RX.Space.s2
            for col in 0 ..< 2 where idx + col < items.count {
                let item = items[idx + col]
                row.addArrangedSubview(makeCapabilityTile(symbol: item.0, tint: item.1, title: item.2, detail: item.3))
            }
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
            idx += 2
        }

        let wrapper = NSView()
        wrapper.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 12),
            grid.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -12),
        ])
        return wrapper
    }

    private func makeCapabilityTile(symbol: String, tint: NSColor, title: String, detail: String) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = RX.Radius.lg
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.8).cgColor
        box.layer?.borderWidth = 0.6
        box.layer?.borderColor = RXNativeColor.hairline.cgColor

        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 7
        badge.layer?.cornerCurve = .continuous
        badge.layer?.backgroundColor = tint.withAlphaComponent(0.15).cgColor
        badge.translatesAutoresizingMaskIntoConstraints = false
        let iv = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        iv.contentTintColor = tint
        iv.symbolConfiguration = .init(pointSize: 12.5, weight: .semibold)
        iv.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(iv)

        let titleLbl = NSTextField(wrappingLabelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLbl.textColor = RXNativeColor.ink

        let detailLbl = NSTextField(wrappingLabelWithString: detail)
        detailLbl.font = NSFont.systemFont(ofSize: 11.5)
        detailLbl.textColor = RXNativeColor.inkSecondary
        detailLbl.maximumNumberOfLines = 0

        let text = NSStackView(views: [titleLbl, detailLbl])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2

        let row = NSStackView(views: [badge, text])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)

        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 28),
            badge.heightAnchor.constraint(equalToConstant: 28),
            iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),

            row.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
            row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
        ])
        return box
    }

    private func presentSheet(_ controller: NSViewController) {
        if let parentWindow = view.window {
            let sheet = NSWindow(contentViewController: controller)
            sheet.styleMask = [.titled, .closable]
            parentWindow.beginSheet(sheet)
        }
    }

    @objc private func bounceIcon(_ sender: NSButton) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = sender.layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [1.0, 1.07, 0.98, 1.0]
        anim.duration = 0.35
        layer.add(anim, forKey: "bounce")
    }

    @objc private func copyVersion() {
        Dialogs.sendPasteboard(str: MacAboutMetadata.versionClipboardString)
        copiedVersion = true
        refreshFromModel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.copiedVersion = false
            self?.refreshFromModel()
        }
    }

    @objc private func copyDiagnostics() {
        Dialogs.sendPasteboard(str: MacAboutMetadata.diagnosticsString)
        copiedDiagnostics = true
        refreshFromModel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.copiedDiagnostics = false
            self?.refreshFromModel()
        }
    }

    @objc private func openWhatsNew() {
        guard let parentWindow = view.window else { return }
        weak var weakSheet: NSWindow?
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: MacWhatsNewSheet(showsCloseButton: true) { [weak parentWindow] in
            if let sheet = weakSheet { parentWindow?.endSheet(sheet) }
        }))
        weakSheet = sheet
        sheet.styleMask = [.titled, .closable]
        parentWindow.beginSheet(sheet)
    }

    @objc private func openReleaseNotes() { NSWorkspace.shared.open(UpdateCenter.releaseNotesURL) }
    @objc private func openLogs() { AppRouter.shared.openSettings(SettingsCategory.diagnostics) }
    @objc private func openWebsite() { if let u = URL(string: "https://tamio.sh") { NSWorkspace.shared.open(u) } }
    @objc private func openGitHub() { if let u = URL(string: "https://github.com/zxfccmm4/tamio") { NSWorkspace.shared.open(u) } }
    @objc private func openX() { if let u = URL(string: "https://twitter.com/st7evechou") { NSWorkspace.shared.open(u) } }
    @objc private func openTelegram() { if let u = URL(string: "https://t.me/st7eve") { NSWorkspace.shared.open(u) } }
    @objc private func openMail() { if let u = URL(string: "mailto:zxfccmm@gmail.com?subject=Feedback%20for%20Tamio") { NSWorkspace.shared.open(u) } }
    @objc private func openIssues() { if let u = URL(string: "https://github.com/zxfccmm4/tamio/issues") { NSWorkspace.shared.open(u) } }

    @objc private func showPrivacy() {
        guard let win = view.window else { return }
        let sheet = NSWindow(contentViewController: MacPrivacyVC(close: {}))
        (sheet.contentViewController as? MacPrivacyVC)?.onClose = { [weak win, weak sheet] in
            if let sheet { win?.endSheet(sheet) }
        }
        sheet.styleMask = [.titled]
        win.beginSheet(sheet)
    }

    @objc private func showLicense() { presentDoc(.license) }
    @objc private func showAgreement() { presentDoc(.agreement) }

    private func presentDoc(_ doc: AboutDocument) {
        guard let win = view.window else { return }
        let vc = LicenseSheetVC(document: doc, onClose: {})
        let sheet = NSWindow(contentViewController: vc)
        vc.onClose = { [weak win, weak sheet] in
            if let sheet { win?.endSheet(sheet) }
        }
        sheet.styleMask = [.titled]
        win.beginSheet(sheet)
    }
}

/// Native GitHub Releases updater preferences (AppKit).
private struct UpdateSettings: View {
    var body: some View { SettingsSectionBridge { UpdateSettingsVC() } }
}

private struct AcknowledgementSettings: View {
    var body: some View { SettingsSectionBridge { AcknowledgementSettingsVC() } }
}

@MainActor
private final class UpdateSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private let center = UpdateCenter.shared
    private var cancellables = Set<AnyCancellable>()

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        refreshFromModel()
        center.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshFromModel() }
            }
            .store(in: &cancellables)
    }

    func refreshFromModel() {
        stack.clearRows()
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Check for updates automatically"),
            description: String(localized: "Checks zxfccmm4/tamio GitHub Releases once a day and shows a notice at the bottom of the sidebar."),
            control: RXNativeSettingsStack.makeSwitch(isOn: center.automaticallyChecksForUpdates, target: self, action: #selector(toggleAutoCheck(_:)))
        ))

        let dlSwitch = RXNativeSettingsStack.makeSwitch(isOn: center.automaticallyDownloadsUpdates, target: self, action: #selector(toggleAutoDownload(_:)))
        dlSwitch.isEnabled = center.automaticallyChecksForUpdates
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Download updates automatically"),
            description: String(localized: "Downloads new disk images in the background so installation is ready immediately."),
            control: dlSwitch
        ))

        let (desc, tint, actionTitle): (String, NSColor, String) = {
            switch center.state {
            case .checking:
                (String(localized: "Checking GitHub Releases…"), RXNativeColor.inkSecondary, String(localized: "Check for Updates…"))
            case let .available(release):
                (String(localized: "Tamio \(release.version) is available."), RXNativeColor.accent, String(localized: "View Update…"))
            case let .downloading(release, progress, _, _, _):
                (String(localized: "Downloading Tamio \(release.version) (\(Int((progress * 100).rounded()))%)…"), RXNativeColor.accent, String(localized: "Show Progress…"))
            case let .installing(_, stage):
                (stage.title, RXNativeColor.accent, String(localized: "Show Progress…"))
            case let .readyToRelaunch(release, _):
                (String(localized: "Tamio \(release.version) is ready to install and relaunch."), RXNativeColor.accent, String(localized: "Install & Relaunch…"))
            case let .relaunching(release):
                (String(localized: "Restarting to install Tamio \(release.version)…"), RXNativeColor.accent, String(localized: "Show Progress…"))
            case .upToDate:
                (String(localized: "Up to date (Tamio \(UpdateCenter.currentVersion))."), RXNativeColor.success, String(localized: "Check for Updates…"))
            case let .failed(message):
                (message, RXNativeColor.danger, String(localized: "Check for Updates…"))
            case .idle:
                if let version = center.available {
                    (String(localized: "Tamio \(version) is available."), RXNativeColor.accent, String(localized: "Check for Updates…"))
                } else if let last = center.lastUpdateCheck {
                    (String(localized: "Last checked \(RXFormat.relative(last))."), RXNativeColor.inkTertiary, String(localized: "Check for Updates…"))
                } else {
                    (String(localized: "Not checked yet."), RXNativeColor.inkTertiary, String(localized: "Check for Updates…"))
                }
            }
        }()

        let statusRow = NSView()
        let left = NSStackView()
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 4
        left.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSStackView()
        heading.orientation = .horizontal
        heading.alignment = .centerY
        heading.spacing = 6
        if case .checking = center.state {
            let spin = NSProgressIndicator()
            spin.style = .spinning
            spin.controlSize = .small
            spin.startAnimation(nil)
            heading.addArrangedSubview(spin)
        } else {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dot.layer?.backgroundColor = tint.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 7), dot.heightAnchor.constraint(equalToConstant: 7)])
            heading.addArrangedSubview(dot)
        }
        let titleLbl = NSTextField(labelWithString: String(localized: "Check now"))
        titleLbl.font = RXNativeFont.body
        titleLbl.textColor = RXNativeColor.ink
        heading.addArrangedSubview(titleLbl)
        left.addArrangedSubview(heading)

        let descLbl = NSTextField(wrappingLabelWithString: desc)
        descLbl.font = RXNativeFont.help
        descLbl.textColor = RXNativeColor.inkSecondary
        descLbl.maximumNumberOfLines = 0
        left.addArrangedSubview(descLbl)

        if case let .downloading(_, progress, _, _, _) = center.state {
            let bar = NSProgressIndicator()
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = progress
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
            left.addArrangedSubview(bar)
        }

        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.spacing = RX.Space.s2
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.addArrangedSubview(RXNativeSettingsStack.makeButton(String(localized: "Releases"), target: self, action: #selector(openReleases)))
        controls.addArrangedSubview(RXNativeSettingsStack.makeButton(actionTitle, primary: true, target: self, action: #selector(checkNow)))

        statusRow.addSubview(left)
        statusRow.addSubview(controls)
        NSLayoutConstraint.activate([
            statusRow.heightAnchor.constraint(greaterThanOrEqualToConstant: RX.formRowMinHeight),
            left.leadingAnchor.constraint(equalTo: statusRow.leadingAnchor),
            left.centerYAnchor.constraint(equalTo: statusRow.centerYAnchor),
            left.topAnchor.constraint(greaterThanOrEqualTo: statusRow.topAnchor, constant: 10),
            left.bottomAnchor.constraint(lessThanOrEqualTo: statusRow.bottomAnchor, constant: -10),
            left.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -RX.Space.s4),
            controls.trailingAnchor.constraint(equalTo: statusRow.trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: statusRow.centerYAnchor),
        ])
        stack.appendDividedRow(statusRow)
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func toggleAutoCheck(_ sender: NSSwitch) {
        center.automaticallyChecksForUpdates = sender.state == .on
    }

    @objc private func toggleAutoDownload(_ sender: NSSwitch) {
        center.automaticallyDownloadsUpdates = sender.state == .on
    }

    @objc private func openReleases() {
        NSWorkspace.shared.open(UpdateCenter.releasesPageURL)
    }

    @objc private func checkNow() {
        center.checkNow()
    }
}

@MainActor
private final class AcknowledgementSettingsVC: NSViewController, SettingsMeasurableController {
    private let stack = RXNativeSettingsStack()
    private let links: [String] = [
        "https://github.com/missuo/tamio",
        "https://github.com/zxfccmm4/tamio/graphs/contributors",
        "https://ghostty.org",
        "https://libssh2.org",
        "https://lucide.dev",
    ]

    override func loadView() {
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        refreshFromModel()
    }

    func refreshFromModel() {
        stack.clearRows()
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Upstream repository"),
            description: String(localized: "missuo/tamio — Original Tamio macOS & Foundation project (MIT)."),
            control: RXNativeSettingsStack.makeButton(String(localized: "GitHub"), target: self, action: #selector(openLink(_:)), tag: 0)
        ))
        // Preserve upstream contributor order (gh api repos/missuo/tamio/contributors) per AGENTS.md.
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Contributors"),
            description: "@zxfccmm4 · @mizorewww · @missuo · @Lakr233 · @sarkrui · @SukkaW · @thedavidweng · @delete-cloud · @FahimFBA · @NyaMisty · @FaiChou · @dong4j · @pengpercy · @wedfkewn",
            control: RXNativeSettingsStack.makeButton(String(localized: "Contributors"), target: self, action: #selector(openLink(_:)), tag: 1)
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Based on"),
            description: "mizorewww/catussh · Lakr233/Rayon — Originally created by Lakr Aream (@Lakr233) with @__oquery, @zlind0, @unixzii, @82flex and @xnth97. This version is not affiliated with or endorsed by them."
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Terminal"),
            description: String(localized: "Ghostty, its configuration catalog and app icon presets (MIT, Ghostty contributors)."),
            control: RXNativeSettingsStack.makeButton("ghostty.org", target: self, action: #selector(openLink(_:)), tag: 2)
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Libraries & imagery"),
            description: "libssh2 · NSRemoteShell · SymbolPicker · Keychain · MarkdownView · NASA Blue & Black Marble (Public Domain)",
            control: RXNativeSettingsStack.makeButton("libssh2.org", target: self, action: #selector(openLink(_:)), tag: 3)
        ))
        stack.appendDividedRow(RXNativeSettingsStack.makeRow(
            title: String(localized: "Icons"),
            description: String(localized: "The sidebar's icons are Lucide's (ISC, Lucide contributors; portions MIT, Cole Bemis, from Feather)."),
            control: RXNativeSettingsStack.makeButton("lucide.dev", target: self, action: #selector(openLink(_:)), tag: 4)
        ))

        let footer = NSView()
        let heart = NSImageView(image: NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil) ?? NSImage())
        heart.contentTintColor = .systemRed
        let love = NSTextField(labelWithString: String(localized: "Made with love by Steve"))
        love.font = RXNativeFont.caption
        love.textColor = RXNativeColor.inkSecondary
        let leftStack = NSStackView(views: [heart, love])
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 5
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let copy = NSTextField(labelWithString: "© 2026 MOE AI LLC · MIT License")
        copy.font = RXNativeFont.caption
        copy.textColor = RXNativeColor.inkTertiary
        copy.translatesAutoresizingMaskIntoConstraints = false

        footer.addSubview(leftStack)
        footer.addSubview(copy)
        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            leftStack.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            copy.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            copy.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            footer.heightAnchor.constraint(equalToConstant: 36),
        ])
        stack.appendDividedRow(footer)
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        stack.rxMeasureFittingHeight(forWidth: width)
    }

    @objc private func openLink(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < links.count, let url = URL(string: links[sender.tag]) else { return }
        NSWorkspace.shared.open(url)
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
            "Apple Silicon"
        #elseif arch(x86_64)
            "Intel"
        #else
            "macOS"
        #endif
    }

    static var diagnosticsString: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return "Tamio \(displayVersion) · macOS \(osString) (\(architecture))"
    }
}

@MainActor
private final class MacPrivacyVC: NSViewController {
    var onClose: () -> Void

    init(close: @escaping () -> Void) {
        onClose = close
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 420))
        let title = NSTextField(labelWithString: String(localized: "Privacy Policy"))
        title.font = RXNativeFont.sheetTitle
        title.textColor = RXNativeColor.ink

        let items: [(String, NSColor, String, String)] = [
            ("key.fill", .systemOrange, String(localized: "Local Keychain storage"), String(localized: "All SSH passwords, private keys, passphrases, and AI API keys stay exclusively in your Mac Keychain and never leave your control.")),
            ("network", RXNativeColor.series2, String(localized: "Direct server connections"), String(localized: "SSH, SFTP, and live monitoring traffic goes directly from your Mac to your servers with no relay or third-party proxy.")),
            ("sparkles", .systemPurple, String(localized: "Approval-gated AI & MCP"), String(localized: "Only your prompts and explicitly approved command outputs are sent to the AI provider you configure—never passwords or private keys.")),
            ("icloud.fill", .systemTeal, String(localized: "End-to-end encrypted iCloud Sync"), String(localized: "Optional iCloud Sync seals your server inventory under your own passphrase before storing it in your private Apple iCloud account.")),
            ("hand.raised.fill", RXNativeColor.success, String(localized: "Zero tracking"), String(localized: "Tamio collects zero analytics, zero crash tracking, and zero advertising telemetry.")),
        ]

        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = RX.Space.s3

        for (icon, tint, heading, detail) in items {
            let box = NSView()
            box.wantsLayer = true
            box.layer?.cornerRadius = RX.Radius.lg
            box.layer?.cornerCurve = .continuous
            box.layer?.backgroundColor = RXNativeColor.surfaceSunken.withAlphaComponent(0.8).cgColor
            box.layer?.borderWidth = 0.6
            box.layer?.borderColor = RXNativeColor.hairline.cgColor

            let badge = NSView()
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 8
            badge.layer?.backgroundColor = tint.withAlphaComponent(0.15).cgColor
            badge.translatesAutoresizingMaskIntoConstraints = false
            let iv = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil) ?? NSImage())
            iv.contentTintColor = tint
            iv.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(iv)

            let h = NSTextField(wrappingLabelWithString: heading)
            h.font = RXNativeFont.bodyStrong
            h.textColor = RXNativeColor.ink
            let d = NSTextField(wrappingLabelWithString: detail)
            d.font = RXNativeFont.caption
            d.textColor = RXNativeColor.inkSecondary
            d.maximumNumberOfLines = 0
            let text = NSStackView(views: [h, d])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 2

            let row = NSStackView(views: [badge, text])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 12
            row.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(row)
            NSLayoutConstraint.activate([
                badge.widthAnchor.constraint(equalToConstant: 30),
                badge.heightAnchor.constraint(equalToConstant: 30),
                iv.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
                row.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
                row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
                row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
            ])
            list.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }

        let done = RXNativeSettingsStack.makeButton(String(localized: "Done"), primary: true, target: self, action: #selector(closeTapped))
        done.keyEquivalent = "\r"
        let footer = NSStackView(views: [NSView(), done])
        footer.orientation = .horizontal

        let main = NSStackView(views: [title, list, footer])
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = RX.Space.s4
        main.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(main)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 540),
            list.widthAnchor.constraint(equalTo: main.widthAnchor),
            footer.widthAnchor.constraint(equalTo: main.widthAnchor),
            main.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            main.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            main.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            main.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])
        view = root
    }

    @objc private func closeTapped() { onClose() }
}

/// Native floating About panel shown from the Tamio menu bar item (`Tamio › About Tamio`).
struct MacAboutPanelView: View {
    let close: () -> Void

    var body: some View {
        MacAboutPanelBridge(close: close)
            .frame(width: 340)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MacAboutPanelBridge: NSViewControllerRepresentable {
    let close: () -> Void

    func makeNSViewController(context _: Context) -> MacAboutPanelVC {
        MacAboutPanelVC(close: close)
    }

    func updateNSViewController(_ vc: MacAboutPanelVC, context _: Context) {
        vc.onClose = close
    }
}

@MainActor
private final class MacAboutPanelVC: NSViewController {
    var onClose: () -> Void
    private var copied = false
    private weak var verButton: NSButton?

    init(close: @escaping () -> Void) {
        onClose = close
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 320))
        let icon = NSButton()
        icon.isBordered = false
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.target = self
        icon.action = #selector(bounceIcon(_:))
        icon.wantsLayer = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 84), icon.heightAnchor.constraint(equalToConstant: 84)])

        let title = NSTextField(labelWithString: "Tamio")
        title.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        title.textColor = RXNativeColor.ink

        let sub = NSTextField(labelWithString: String(localized: "Native SSH Client & AI Fleet Ops"))
        sub.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        sub.textColor = RXNativeColor.inkSecondary

        let verBtn = RXNativeButton(
            title: String(localized: "Version \(MacAboutMetadata.displayVersion)"),
            style: .secondary,
            size: .small,
            systemImage: "doc.on.doc",
            target: self,
            action: #selector(copyVersion)
        )
        verBtn.imagePosition = .imageTrailing
        verBtn.toolTip = MacAboutMetadata.diagnosticsString
        verButton = verBtn

        let buttons = NSStackView(views: [
            RXNativeSettingsStack.makeButton(String(localized: "What’s New"), primary: true, target: self, action: #selector(openWhatsNew)),
            RXNativeSettingsStack.makeButton(String(localized: "Check for Updates"), target: self, action: #selector(checkUpdates)),
            RXNativeSettingsStack.makeButton(String(localized: "GitHub"), target: self, action: #selector(openGitHub)),
        ])
        buttons.orientation = .horizontal
        buttons.spacing = RX.Space.s2

        let line = RXNativeHairlineView()
        line.translatesAutoresizingMaskIntoConstraints = false

        let heart = NSImageView(image: NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil) ?? NSImage())
        heart.contentTintColor = .systemRed
        let love = NSTextField(labelWithString: String(localized: "Made with love by Steve"))
        love.font = NSFont.systemFont(ofSize: 11.5)
        love.textColor = RXNativeColor.inkSecondary
        let loveRow = NSStackView(views: [heart, love])
        loveRow.orientation = .horizontal
        loveRow.spacing = 5

        let copy = NSTextField(labelWithString: "Copyright © 2026 MOE AI LLC")
        copy.font = NSFont.systemFont(ofSize: 11)
        copy.textColor = RXNativeColor.inkTertiary

        let credit = NSTextField(wrappingLabelWithString: "Based on Rayon · © 2022 Lakr Aream · © 2026 mizorewww & catussh contributors")
        credit.font = NSFont.systemFont(ofSize: 10.5)
        credit.textColor = RXNativeColor.inkTertiary
        credit.alignment = .center
        credit.preferredMaxLayoutWidth = 300

        let stack = NSStackView(views: [icon, title, sub, verBtn, buttons, line, loveRow, copy, credit])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 340),
            line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            line.heightAnchor.constraint(equalToConstant: 1),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
        ])
        view = root
    }

    @objc private func bounceIcon(_ sender: NSButton) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = sender.layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [1.0, 1.07, 0.98, 1.0]
        anim.duration = 0.35
        layer.add(anim, forKey: "bounce")
    }

    @objc private func copyVersion() {
        Dialogs.sendPasteboard(str: MacAboutMetadata.diagnosticsString)
        verButton?.title = String(localized: "Copied")
        verButton?.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        verButton?.contentTintColor = RXNativeColor.success
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.verButton?.title = String(localized: "Version \(MacAboutMetadata.displayVersion)")
            self?.verButton?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            self?.verButton?.contentTintColor = nil
        }
    }

    @objc private func openWhatsNew() {
        guard let win = view.window else { return }
        weak var weakSheet: NSWindow?
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: MacWhatsNewSheet(showsCloseButton: true) { [weak win] in
            if let sheet = weakSheet { win?.endSheet(sheet) }
        }))
        weakSheet = sheet
        sheet.styleMask = [.titled, .closable]
        win.beginSheet(sheet)
    }

    @objc private func checkUpdates() {
        MainWindow.show()
        UpdateCenter.shared.checkNow()
        onClose()
    }

    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/zxfccmm4/tamio") { NSWorkspace.shared.open(url) }
    }
}

enum AboutDocument: String, Identifiable {
    case license = "LICENSE"
    case agreement = "EULA"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .license: String(localized: "License")
        case .agreement: String(localized: "End User License Agreement")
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
        LicenseSheetBridge(document: document, close: close)
            .frame(width: 600, height: 420)
    }
}

private struct LicenseSheetBridge: NSViewControllerRepresentable {
    let document: AboutDocument
    let close: () -> Void

    func makeNSViewController(context _: Context) -> LicenseSheetVC {
        LicenseSheetVC(document: document, onClose: close)
    }

    func updateNSViewController(_ vc: LicenseSheetVC, context _: Context) {
        vc.onClose = close
    }
}

@MainActor
private final class LicenseSheetVC: NSViewController {
    private let document: AboutDocument
    var onClose: () -> Void

    init(document: AboutDocument, onClose: @escaping () -> Void) {
        self.document = document
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
        let title = NSTextField(labelWithString: document.title)
        title.font = RXNativeFont.sheetTitle
        title.textColor = RXNativeColor.ink

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = RX.Radius.lg
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = RXNativeColor.hairline.cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 12)
        textView.textColor = RXNativeColor.inkSecondary
        textView.textContainerInset = NSSize(width: RX.Space.s4, height: RX.Space.s4)
        textView.string = document.text
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        scroll.documentView = textView

        let done = RXNativeSettingsStack.makeButton(String(localized: "Done"), primary: true, target: self, action: #selector(closeTapped))
        done.keyEquivalent = "\r"
        let footer = NSStackView(views: [NSView(), done])
        footer.orientation = .horizontal

        let stack = NSStackView(views: [title, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = RX.Space.s4
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 600),
            root.heightAnchor.constraint(equalToConstant: 420),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 320),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])
        view = root
    }

    @objc private func closeTapped() { onClose() }
}

/// First launch: the license in a scroll card, the agree checkbox, Quit and Continue.
struct AgreementSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AgreementSheetBridge(onContinue: {
            TamioStore.shared.licenseAgreed = true
            dismiss()
        })
        .frame(width: 560, height: 376)
        .interactiveDismissDisabled()
    }
}

private struct AgreementSheetBridge: NSViewControllerRepresentable {
    let onContinue: () -> Void

    func makeNSViewController(context _: Context) -> AgreementSheetVC {
        AgreementSheetVC(onContinue: onContinue)
    }

    func updateNSViewController(_ vc: AgreementSheetVC, context _: Context) {
        vc.onContinue = onContinue
    }
}

@MainActor
private final class AgreementSheetVC: NSViewController {
    var onContinue: () -> Void
    private weak var continueButton: NSButton?

    init(onContinue: @escaping () -> Void) {
        self.onContinue = onContinue
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 376))
        let title = NSTextField(labelWithString: String(localized: "Welcome to Tamio"))
        title.font = RXNativeFont.sheetTitle
        title.textColor = RXNativeColor.ink

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = RX.Radius.lg
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = RXNativeColor.hairline.cgColor
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 12)
        textView.textColor = RXNativeColor.inkSecondary
        textView.textContainerInset = NSSize(width: RX.Space.s4, height: RX.Space.s4)
        textView.string = AboutDocument.agreement.text
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        scroll.documentView = textView

        let agreeCheck = NSButton(checkboxWithTitle: String(localized: "I have read and agree to the license"), target: self, action: #selector(toggleAgree(_:)))
        agreeCheck.font = RXNativeFont.body

        let quitBtn = RXNativeSettingsStack.makeButton(String(localized: "Quit"), target: self, action: #selector(quitTapped))
        let contBtn = RXNativeSettingsStack.makeButton(String(localized: "Continue"), primary: true, target: self, action: #selector(continueTapped))
        contBtn.keyEquivalent = "\r"
        contBtn.isEnabled = false
        continueButton = contBtn

        let footer = NSStackView(views: [quitBtn, NSView(), contBtn])
        footer.orientation = .horizontal

        let stack = NSStackView(views: [title, scroll, agreeCheck, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = RX.Space.s3
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 560),
            root.heightAnchor.constraint(equalToConstant: 376),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 240),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
        ])
        view = root
    }

    @objc private func toggleAgree(_ sender: NSButton) {
        continueButton?.isEnabled = sender.state == .on
    }

    @objc private func quitTapped() { Mac.terminate() }
    @objc private func continueTapped() { onContinue() }
}
