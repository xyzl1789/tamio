//
//  ServerEditorDialog.swift
//  Tamio (macOS)
//
//  Pure AppKit New / Edit Server dialog: Address; General (Label, Group, Tags,
//  Region with live IP detection); SSH (Username, Port); Credentials (Password,
//  SSH key, None); Notes & VPS Renewal; collapsible Advanced (SFTP start folder,
//  startup snippet, comment, ProxyCommand, Jump host, Shell integration, AI &
//  MCP access, last banner). Keeps a thin `NSViewControllerRepresentable` bridge.
//

import AppKit
import NSRemoteShell
import SwiftUI
import TamioDesign
import TamioModule

/// Everything the dialog edits, compared with what was loaded to tell whether
/// closing would lose changes.
struct ServerDraft: Equatable {
    enum Credential: Hashable {
        case password
        case key
        case none
    }

    var address = ""
    var label = ""
    var group = ""
    var tags = ""
    var regionCode: String?
    var port = "22"
    var username = ""
    var credential: Credential = .password
    var password = ""
    var key: RDIdentity.ID?
    var startFolder = ""
    var startupSnippet: RDSnippet.ID?
    var comment = ""
    var proxyCommand = ""
    var jumpHostID: RDMachine.ID?
    var shellIntegration = false
    var agentAccess: RDMachine.AgentAccess = .full
    var renewalEnabled = false
    var renewalDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    var renewalCycle: RDMachine.RenewalCycle = .monthly
    var renewalCurrency: RDMachine.RenewalCurrency = .usd
    var renewalPrice = ""
    var renewalRemindDays = 7
}

struct ServerEditorDialog: View {
    let target: ServerEditorTarget
    @EnvironmentObject var store: TamioStore
    @State private var addsKey = false
    @State private var createdKeyID: RDIdentity.ID?

    static let width: CGFloat = 540

    var body: some View {
        ServerEditorBridge(
            target: target,
            createdKeyID: $createdKeyID,
            onRequestNewKey: { addsKey = true }
        )
        .frame(width: Self.width, height: 680)
        .clipShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.22), radius: 40, y: 16)
        .sheet(isPresented: $addsKey) {
            IdentityEditorSheet { created in
                addsKey = false
                if let created { createdKeyID = created }
            }
            .environmentObject(store)
        }
    }
}

private struct ServerEditorBridge: NSViewControllerRepresentable {
    let target: ServerEditorTarget
    @Binding var createdKeyID: RDIdentity.ID?
    let onRequestNewKey: () -> Void

    func makeNSViewController(context _: Context) -> ServerEditorVC {
        let vc = ServerEditorVC(target: target)
        vc.onRequestNewKey = onRequestNewKey
        return vc
    }

    func updateNSViewController(_ vc: ServerEditorVC, context _: Context) {
        vc.onRequestNewKey = onRequestNewKey
        if let createdKeyID {
            vc.applyCreatedKey(createdKeyID)
            DispatchQueue.main.async { self.createdKeyID = nil }
        }
    }
}

@MainActor
private final class ServerEditorVC: NSViewController, NSTextFieldDelegate {
    private let target: ServerEditorTarget
    private let store = TamioStore.shared
    private let router = AppRouter.shared

    private var draft = ServerDraft()
    private var loaded = ServerDraft()
    private var banner = ""
    private var showsPassword = false
    private var showsAdvanced = false
    private var connecting = false
    private var detectingRegion = false
    private var addressError: String?
    private var credentialsError: String?
    private nonisolated(unsafe) var closeObserver: NSObjectProtocol?

    var onRequestNewKey: (() -> Void)?

    private let scrollView = NSScrollView()
    private let docView = EditorFlippedView()
    private let formStack = NSStackView()
    private let addressBox = NSView()

    private let addressField = NSTextField()
    private let addressErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let labelField = NSTextField()
    private let groupField = NSTextField()
    private let groupMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let tagsField = NSTextField()
    private let regionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let detectBtn = RXNativeButton(style: .secondary, size: .small, systemImage: "location.magnifyingglass")
    private let detectSpinner = NSProgressIndicator()

    private let usernameField = NSTextField()
    private let portField = NSTextField()
    private let portErrorLabel = NSTextField(labelWithString: "1–65535")

    private let credPicker = RXMailCategoryPickerView(compact: true, scrollEnabled: false)
    private let credBodyStack = NSStackView()
    private let credErrorLabel = NSTextField(wrappingLabelWithString: "")
    private weak var passwordTextField: NSTextField?
    private weak var passwordSecureField: NSSecureTextField?
    private var keyIDs: [RDIdentity.ID] = []

    private let notesField = NSTextField()
    private let renewalSwitch = NSSwitch()
    private let renewalDetailsStack = NSStackView()
    private let renewalDatePicker = NSDatePicker()
    private let renewalCyclePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let renewalCurrencyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let renewalPriceField = NSTextField()
    private let renewalPriceSuffix = NSTextField(labelWithString: "")
    private let renewalRemindPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let advToggleBtn = NSButton()
    private let advBodyStack = NSStackView()
    private let startFolderField = NSTextField()
    private let snippetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var snippetIDs: [RDSnippet.ID?] = []
    private let proxyField = NSTextField()
    private let jumpPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var jumpIDs: [RDMachine.ID?] = []
    private let shellIntSwitch = NSSwitch()
    private let agentAccessPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let connectSpinner = NSProgressIndicator()
    private let connectStatusLabel = NSTextField(labelWithString: String(localized: "Connecting…"))
    private let saveBtn = RXNativeButton(title: String(localized: "Save"), style: .secondary)
    private let connectBtn = RXNativeButton(title: String(localized: "Connect"), style: .primary)

    private static let labelWidth: CGFloat = 110
    private let remindOptions = [3, 7, 14, 30]

    private var machine: RDMachine.ID? { target.machine }
    private var isNew: Bool { machine == nil }
    private var trimmedAddress: String { draft.address.trimmingCharacters(in: .whitespaces) }
    private var portIsValid: Bool { UInt16(draft.port).map { $0 > 0 } ?? false }
    private var canSave: Bool { !trimmedAddress.isEmpty && portIsValid }
    private var isDirty: Bool { draft != loaded }
    private var trimmedUsername: String {
        let typed = draft.username.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? RDMachine.defaultUsername : typed
    }

    private var keys: [RDIdentity] {
        store.identityGroup.shared.filter { !$0.privateKey.isEmpty || $0.usesAgent }
    }

    private var existingGroups: [String] {
        Set(store.machineGroup.machines.map(\.group)).filter { !$0.isEmpty }.sorted()
    }

    init(target: ServerEditorTarget) {
        self.target = target
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func loadView() {
        let root = EditorAppearanceView(frame: NSRect(x: 0, y: 0, width: ServerEditorDialog.width, height: 680))
        root.wantsLayer = true
        root.onAppearanceChange = { [weak self] in self?.updateLayerColors() }
        view = root
        loadDraft()
        setupUI()
        updateLayerColors()
        syncAllControls()
        closeObserver = NotificationCenter.default.addObserver(
            forName: .serverEditorWantsClose,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.requestClose()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        updateLayerColors()
        if isNew {
            view.window?.makeFirstResponder(addressField)
        }
    }

    private func updateLayerColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = RXNativeColor.surface.cgColor
            addressBox.layer?.backgroundColor = RXNativeColor.surfaceSunken.cgColor
        }
    }

    deinit {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    func applyCreatedKey(_ id: RDIdentity.ID) {
        draft.credential = .key
        draft.key = id
        updateCredPicker(animated: true)
        rebuildCredentialsBody()
    }

    // MARK: UI Setup

    private func setupUI() {
        let title = NSTextField(labelWithString: isNew ? String(localized: "New Server") : String(localized: "Edit Server"))
        title.font = RXNativeFont.sheetTitle
        title.textColor = RXNativeColor.ink

        let closeBtn = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Close")) ?? NSImage(), target: self, action: #selector(requestClose))
        closeBtn.isBordered = false
        closeBtn.contentTintColor = RXNativeColor.inkSecondary
        closeBtn.keyEquivalent = "\u{1b}"
        closeBtn.toolTip = String(localized: "Close (Esc)")

        let header = NSStackView(views: [title, NSView(), closeBtn])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false

        let topLine = RXNativeHairlineView()
        topLine.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        docView.translatesAutoresizingMaskIntoConstraints = false
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = RX.Space.s5
        formStack.translatesAutoresizingMaskIntoConstraints = false

        buildAddressSection()
        buildGeneralSection()
        buildSSHSection()
        buildCredentialsSection()
        buildNotesAndRenewalSection()
        buildAdvancedSection()

        docView.addSubview(formStack)
        scrollView.documentView = docView

        let bottomLine = RXNativeHairlineView()
        bottomLine.translatesAutoresizingMaskIntoConstraints = false

        connectSpinner.style = .spinning
        connectSpinner.controlSize = .small
        connectSpinner.isDisplayedWhenStopped = false
        connectStatusLabel.font = RXNativeFont.body
        connectStatusLabel.textColor = RXNativeColor.inkSecondary
        connectStatusLabel.isHidden = true

        saveBtn.target = self
        saveBtn.action = #selector(saveAndClose)
        saveBtn.keyEquivalent = "s"
        saveBtn.keyEquivalentModifierMask = .command
        saveBtn.toolTip = String(localized: "Save without connecting (⌘S)")

        connectBtn.target = self
        connectBtn.action = #selector(connectTapped)
        connectBtn.keyEquivalent = "\r"
        connectBtn.toolTip = String(localized: "Check the connection, save, and open a terminal (↩)")

        let footer = NSStackView(views: [connectSpinner, connectStatusLabel, NSView(), saveBtn, connectBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = RX.Space.s2
        footer.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(header)
        view.addSubview(topLine)
        view.addSubview(scrollView)
        view.addSubview(bottomLine)
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s5),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s5),
            header.heightAnchor.constraint(equalToConstant: 52),

            topLine.topAnchor.constraint(equalTo: header.bottomAnchor),
            topLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),

            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            formStack.topAnchor.constraint(equalTo: docView.topAnchor, constant: RX.Space.s5),
            formStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: RX.Space.s5),
            formStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -RX.Space.s5),
            formStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -RX.Space.s5),

            bottomLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: footer.topAnchor),
            bottomLine.heightAnchor.constraint(equalToConstant: 1),

            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: RX.Space.s5),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -RX.Space.s5),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 56),
        ])
    }

    private func buildAddressSection() {
        addressBox.wantsLayer = true
        addressBox.layer?.cornerRadius = 10
        addressBox.translatesAutoresizingMaskIntoConstraints = false

        addressField.isBordered = false
        addressField.drawsBackground = false
        addressField.focusRingType = .none
        addressField.placeholderString = String(localized: "IP or hostname")
        addressField.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        addressField.textColor = RXNativeColor.ink
        addressField.delegate = self
        addressField.target = self
        addressField.action = #selector(connectTapped)
        addressField.translatesAutoresizingMaskIntoConstraints = false
        addressBox.addSubview(addressField)
        NSLayoutConstraint.activate([
            addressBox.heightAnchor.constraint(equalToConstant: 38),
            addressField.leadingAnchor.constraint(equalTo: addressBox.leadingAnchor, constant: RX.Space.s3),
            addressField.trailingAnchor.constraint(equalTo: addressBox.trailingAnchor, constant: -RX.Space.s3),
            addressField.centerYAnchor.constraint(equalTo: addressBox.centerYAnchor),
        ])

        addressErrorLabel.font = RXNativeFont.help
        addressErrorLabel.textColor = RXNativeColor.danger
        addressErrorLabel.maximumNumberOfLines = 0
        addressErrorLabel.isHidden = true

        let stack = NSStackView(views: [addressBox, addressErrorLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        formStack.addArrangedSubview(stack)
        stack.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
        addressBox.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func buildGeneralSection() {
        let sec = makeSection(String(localized: "General"))

        labelField.placeholderString = "prod-web-01"
        labelField.delegate = self
        addRow(String(localized: "Label"), control: labelField, to: sec)

        groupField.placeholderString = String(localized: "None")
        groupField.delegate = self
        groupMenu.translatesAutoresizingMaskIntoConstraints = false
        groupMenu.widthAnchor.constraint(equalToConstant: 34).isActive = true
        groupMenu.toolTip = String(localized: "Choose an existing group")
        let groupRow = NSStackView(views: [groupField, groupMenu])
        groupRow.orientation = .horizontal
        groupRow.spacing = RX.Space.s1
        addRow(String(localized: "Group"), control: groupRow, to: sec)

        tagsField.placeholderString = "prod, tokyo"
        tagsField.delegate = self
        addRow(String(localized: "Tags"), control: tagsField, to: sec)

        regionPopup.target = self
        regionPopup.action = #selector(regionChanged(_:))
        detectBtn.toolTip = String(localized: "Detect region from server IP")
        detectBtn.target = self
        detectBtn.action = #selector(detectRegion)
        detectSpinner.style = .spinning
        detectSpinner.controlSize = .small
        detectSpinner.isDisplayedWhenStopped = false
        let regionRow = NSStackView(views: [regionPopup, detectBtn, detectSpinner, NSView()])
        regionRow.orientation = .horizontal
        regionRow.alignment = .centerY
        regionRow.spacing = RX.Space.s2
        addRow(String(localized: "Region"), control: regionRow, to: sec)

        formStack.addArrangedSubview(sec)
        sec.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
    }

    private func buildSSHSection() {
        let sec = makeSection("SSH")
        usernameField.placeholderString = RDMachine.defaultUsername
        usernameField.font = RXNativeFont.mono
        usernameField.delegate = self
        addRow(String(localized: "Username"), control: usernameField, to: sec)

        portField.placeholderString = "22"
        portField.font = RXNativeFont.mono
        portField.delegate = self
        portField.translatesAutoresizingMaskIntoConstraints = false
        portField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        portErrorLabel.font = RXNativeFont.help
        portErrorLabel.textColor = RXNativeColor.danger
        portErrorLabel.isHidden = true
        let portRow = NSStackView(views: [portField, portErrorLabel, NSView()])
        portRow.orientation = .horizontal
        portRow.alignment = .centerY
        portRow.spacing = RX.Space.s2
        addRow(String(localized: "Port"), control: portRow, to: sec)

        formStack.addArrangedSubview(sec)
        sec.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
    }

    private func buildCredentialsSection() {
        let sec = makeSection(String(localized: "Credentials"))
        credPicker.onSelect = { [weak self] id in
            self?.credentialTypeSelected(id)
        }
        let credRow = NSStackView(views: [credPicker, NSView()])
        credRow.orientation = .horizontal
        credRow.alignment = .centerY
        addRow(String(localized: "Sign in with"), control: credRow, to: sec)

        credBodyStack.orientation = .vertical
        credBodyStack.alignment = .leading
        credBodyStack.spacing = RX.Space.s2
        sec.addArrangedSubview(credBodyStack)
        credBodyStack.widthAnchor.constraint(equalTo: sec.widthAnchor).isActive = true

        credErrorLabel.font = RXNativeFont.help
        credErrorLabel.textColor = RXNativeColor.danger
        credErrorLabel.maximumNumberOfLines = 0
        credErrorLabel.isHidden = true
        addNote(credErrorLabel, to: sec)

        formStack.addArrangedSubview(sec)
        sec.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
    }

    private func buildNotesAndRenewalSection() {
        let sec = makeSection(String(localized: "Notes & VPS Renewal"))
        notesField.placeholderString = String(localized: "Optional notes (shown on card & inspector)")
        notesField.delegate = self
        addRow(String(localized: "Notes"), control: notesField, to: sec)

        renewalSwitch.target = self
        renewalSwitch.action = #selector(toggleRenewal(_:))
        addRow(String(localized: "Renewal reminder"), control: renewalSwitch, to: sec)

        renewalDetailsStack.orientation = .vertical
        renewalDetailsStack.alignment = .leading
        renewalDetailsStack.spacing = RX.Space.s3

        renewalDatePicker.datePickerStyle = .textFieldAndStepper
        renewalDatePicker.datePickerElements = .yearMonthDay
        renewalDatePicker.target = self
        renewalDatePicker.action = #selector(renewalDateChanged(_:))
        addRow(String(localized: "Renewal date"), control: renewalDatePicker, to: renewalDetailsStack)

        for cycle in RDMachine.RenewalCycle.allCases { renewalCyclePopup.addItem(withTitle: cycle.localizedTitle) }
        renewalCyclePopup.target = self
        renewalCyclePopup.action = #selector(renewalCycleChanged(_:))
        addRow(String(localized: "Billing cycle"), control: renewalCyclePopup, to: renewalDetailsStack)

        for cur in RDMachine.RenewalCurrency.allCases { renewalCurrencyPopup.addItem(withTitle: cur.pickerLabel) }
        renewalCurrencyPopup.target = self
        renewalCurrencyPopup.action = #selector(renewalCurrencyChanged(_:))
        renewalPriceField.delegate = self
        renewalPriceSuffix.font = RXNativeFont.help
        renewalPriceSuffix.textColor = RXNativeColor.inkSecondary
        let priceRow = NSStackView(views: [renewalCurrencyPopup, renewalPriceField, renewalPriceSuffix])
        priceRow.orientation = .horizontal
        priceRow.alignment = .centerY
        priceRow.spacing = RX.Space.s2
        addRow(String(localized: "Price"), control: priceRow, to: renewalDetailsStack)

        for days in remindOptions { renewalRemindPopup.addItem(withTitle: String(localized: "\(days) days")) }
        renewalRemindPopup.target = self
        renewalRemindPopup.action = #selector(renewalRemindChanged(_:))
        addRow(String(localized: "Remind before"), control: renewalRemindPopup, to: renewalDetailsStack)

        sec.addArrangedSubview(renewalDetailsStack)
        renewalDetailsStack.widthAnchor.constraint(equalTo: sec.widthAnchor).isActive = true

        formStack.addArrangedSubview(sec)
        sec.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
    }

    private func buildAdvancedSection() {
        let sec = NSStackView()
        sec.orientation = .vertical
        sec.alignment = .leading
        sec.spacing = RX.Space.s3

        advToggleBtn.isBordered = false
        advToggleBtn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        advToggleBtn.contentTintColor = RXNativeColor.inkSecondary
        advToggleBtn.target = self
        advToggleBtn.action = #selector(toggleAdvanced)
        sec.addArrangedSubview(advToggleBtn)

        advBodyStack.orientation = .vertical
        advBodyStack.alignment = .leading
        advBodyStack.spacing = RX.Space.s3

        startFolderField.placeholderString = String(localized: "Home folder")
        startFolderField.font = RXNativeFont.mono
        startFolderField.delegate = self
        addRow(String(localized: "SFTP start folder"), control: startFolderField, to: advBodyStack)

        snippetPopup.target = self
        snippetPopup.action = #selector(snippetChanged(_:))
        addRow(String(localized: "Startup snippet"), control: snippetPopup, to: advBodyStack)

        proxyField.placeholderString = "cloudflared access ssh --hostname %h"
        proxyField.font = RXNativeFont.mono
        proxyField.delegate = self
        addRow(String(localized: "Proxy command"), control: proxyField, to: advBodyStack)
        addNote(makeHelp(String(localized: "The connection goes through this command instead of directly to the address. %h is the address and %p the port. Leave empty to connect directly.")), to: advBodyStack)

        jumpPopup.target = self
        jumpPopup.action = #selector(jumpChanged(_:))
        addRow(String(localized: "Jump host"), control: jumpPopup, to: advBodyStack)
        addNote(makeHelp(String(localized: "Connect through another saved server (ProxyJump). Works natively on both macOS and iOS, verifying each hop's host key independently.")), to: advBodyStack)

        shellIntSwitch.target = self
        shellIntSwitch.action = #selector(shellIntegrationChanged(_:))
        addRow(String(localized: "Shell integration"), control: shellIntSwitch, to: advBodyStack)
        addNote(makeHelp(String(localized: "Files follows the terminal's folder. Each new terminal types a line that has bash, zsh or fish tell Tamio its folder at every prompt; nothing is changed on the server.")), to: advBodyStack)

        for access in RDMachine.AgentAccess.allCases { agentAccessPopup.addItem(withTitle: access.localizedTitle) }
        agentAccessPopup.target = self
        agentAccessPopup.action = #selector(agentAccessChanged(_:))
        addRow(String(localized: "AI & MCP access"), control: agentAccessPopup, to: advBodyStack)
        addNote(makeHelp(String(localized: "Read-Only lets agents inspect status and metrics without running commands; Disabled hides this server from MCP.")), to: advBodyStack)

        if !isNew {
            let bannerLbl = NSTextField(wrappingLabelWithString: banner.isEmpty ? String(localized: "None") : banner)
            bannerLbl.font = RXNativeFont.mono
            bannerLbl.textColor = RXNativeColor.inkSecondary
            bannerLbl.isSelectable = true
            addRow(String(localized: "Last banner"), control: bannerLbl, to: advBodyStack)
        }

        sec.addArrangedSubview(advBodyStack)
        advBodyStack.widthAnchor.constraint(equalTo: sec.widthAnchor).isActive = true

        formStack.addArrangedSubview(sec)
        sec.widthAnchor.constraint(equalTo: formStack.widthAnchor).isActive = true
    }

    // MARK: Helpers

    private func makeSection(_ title: String) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = RX.Space.s3
        let lbl = NSTextField(labelWithString: title.uppercased())
        lbl.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        lbl.textColor = RXNativeColor.inkSecondary
        stack.addArrangedSubview(lbl)
        return stack
    }

    private func addRow(_ title: String, control: NSView, to parent: NSStackView) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = RX.Space.s3
        let lbl = NSTextField(labelWithString: title)
        lbl.font = RXNativeFont.body
        lbl.textColor = RXNativeColor.inkSecondary
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        row.addArrangedSubview(lbl)
        row.addArrangedSubview(control)
        parent.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: parent.widthAnchor).isActive = true
    }

    private func addNote(_ view: NSView, to parent: NSStackView) {
        let wrap = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: wrap.topAnchor),
            view.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: Self.labelWidth + RX.Space.s3),
            view.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
        ])
        parent.addArrangedSubview(wrap)
        wrap.widthAnchor.constraint(equalTo: parent.widthAnchor).isActive = true
    }

    private func makeHelp(_ text: String) -> NSTextField {
        let lbl = NSTextField(wrappingLabelWithString: text)
        lbl.font = RXNativeFont.help
        lbl.textColor = RXNativeColor.inkSecondary
        lbl.maximumNumberOfLines = 0
        return lbl
    }

    private func syncAllControls() {
        addressField.stringValue = draft.address
        labelField.stringValue = draft.label
        labelField.placeholderString = trimmedAddress.isEmpty ? "prod-web-01" : trimmedAddress
        groupField.stringValue = draft.group
        tagsField.stringValue = draft.tags
        usernameField.stringValue = draft.username
        portField.stringValue = draft.port
        notesField.stringValue = draft.comment
        renewalSwitch.state = draft.renewalEnabled ? .on : .off
        renewalDetailsStack.isHidden = !draft.renewalEnabled
        renewalDatePicker.dateValue = draft.renewalDate
        if let idx = RDMachine.RenewalCycle.allCases.firstIndex(of: draft.renewalCycle) { renewalCyclePopup.selectItem(at: idx) }
        if let idx = RDMachine.RenewalCurrency.allCases.firstIndex(of: draft.renewalCurrency) { renewalCurrencyPopup.selectItem(at: idx) }
        renewalPriceField.stringValue = draft.renewalPrice
        renewalPriceField.placeholderString = draft.renewalCurrency == .custom ? "$5/mo" : "9.99"
        renewalPriceSuffix.stringValue = draft.renewalCurrency == .custom ? "" : draft.renewalCycle.shortSuffix
        renewalPriceSuffix.isHidden = renewalPriceSuffix.stringValue.isEmpty
        if let idx = remindOptions.firstIndex(of: draft.renewalRemindDays) { renewalRemindPopup.selectItem(at: idx) }

        startFolderField.stringValue = draft.startFolder
        proxyField.stringValue = draft.proxyCommand
        shellIntSwitch.state = draft.shellIntegration ? .on : .off
        if let idx = RDMachine.AgentAccess.allCases.firstIndex(of: draft.agentAccess) { agentAccessPopup.selectItem(at: idx) }

        advToggleBtn.title = (showsAdvanced ? "▾  " : "▸  ") + String(localized: "ADVANCED")
        advBodyStack.isHidden = !showsAdvanced

        let groups = existingGroups
        groupMenu.isHidden = groups.isEmpty
        groupMenu.removeAllItems()
        groupMenu.addItem(withTitle: "")
        for g in groups {
            let item = NSMenuItem(title: g, action: #selector(pickGroup(_:)), keyEquivalent: "")
            item.target = self
            groupMenu.menu?.addItem(item)
        }

        rebuildRegionPopup()
        rebuildSnippetPopup()
        rebuildJumpPopup()

        updateCredPicker(animated: false)
        rebuildCredentialsBody()
        updateValidationAndFooter()
    }

    private func rebuildRegionPopup() {
        regionPopup.removeAllItems()
        regionPopup.addItem(withTitle: autoRegionLabel())
        regionPopup.menu?.addItem(.separator())
        for code in RDMachine.commonRegionCodes {
            regionPopup.addItem(withTitle: regionOptionTitle(for: code))
        }
        if let code = draft.regionCode, let idx = RDMachine.commonRegionCodes.firstIndex(of: code) {
            regionPopup.selectItem(at: idx + 2)
        } else {
            regionPopup.selectItem(at: 0)
        }
    }

    private func rebuildSnippetPopup() {
        snippetPopup.removeAllItems()
        snippetIDs = [nil]
        snippetPopup.addItem(withTitle: String(localized: "None"))
        for snip in store.snippetGroup.snippets {
            snippetPopup.addItem(withTitle: snip.name)
            snippetIDs.append(snip.id)
        }
        if let idx = snippetIDs.firstIndex(of: draft.startupSnippet) { snippetPopup.selectItem(at: idx) }
    }

    private func rebuildJumpPopup() {
        jumpPopup.removeAllItems()
        jumpIDs = [nil]
        jumpPopup.addItem(withTitle: String(localized: "None (Direct)"))
        let candidates = store.machineGroup.machines
            .filter { $0.id != machine }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for host in candidates {
            jumpPopup.addItem(withTitle: host.name)
            jumpIDs.append(host.id)
        }
        if let idx = jumpIDs.firstIndex(of: draft.jumpHostID) { jumpPopup.selectItem(at: idx) }
    }

    private func rebuildCredentialsBody() {
        for v in credBodyStack.arrangedSubviews {
            credBodyStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        passwordTextField = nil
        passwordSecureField = nil

        switch draft.credential {
        case .none:
            addNote(makeHelp(String(localized: "Signs in as \(trimmedUsername) with no password or key, for a server that trusts the connection itself, such as Tailscale SSH.")), to: credBodyStack)
        case .password:
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = RX.Space.s1
            if showsPassword {
                let tf = NSTextField()
                tf.placeholderString = String(localized: "Required")
                tf.font = RXNativeFont.mono
                tf.stringValue = draft.password
                tf.delegate = self
                passwordTextField = tf
                row.addArrangedSubview(tf)
            } else {
                let sf = NSSecureTextField()
                sf.placeholderString = String(localized: "Required")
                sf.font = RXNativeFont.mono
                sf.stringValue = draft.password
                sf.delegate = self
                passwordSecureField = sf
                row.addArrangedSubview(sf)
            }
            let eye = NSButton(image: NSImage(systemSymbolName: showsPassword ? "eye.slash" : "eye", accessibilityDescription: nil) ?? NSImage(), target: self, action: #selector(toggleShowPassword))
            eye.isBordered = false
            eye.contentTintColor = RXNativeColor.inkSecondary
            eye.toolTip = showsPassword ? String(localized: "Hide") : String(localized: "Show")
            row.addArrangedSubview(eye)
            addRow(String(localized: "Password"), control: row, to: credBodyStack)
            addNote(makeHelp(String(localized: "Kept with this server only.")), to: credBodyStack)
        case .key:
            let available = keys
            keyIDs = available.map(\.id)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            if available.isEmpty {
                popup.addItem(withTitle: String(localized: "No keys yet"))
                popup.isEnabled = false
            } else {
                popup.addItem(withTitle: String(localized: "Choose a key"))
                for key in available { popup.addItem(withTitle: keyTitle(key)) }
                if let id = draft.key, let idx = keyIDs.firstIndex(of: id) {
                    popup.selectItem(at: idx + 1)
                } else {
                    popup.selectItem(at: 0)
                }
            }
            popup.target = self
            popup.action = #selector(keyChanged(_:))
            let newKeyBtn = RXNativeSettingsStack.makeButton(String(localized: "New Key…"), target: self, action: #selector(newKeyTapped))
            let row = NSStackView(views: [popup, newKeyBtn])
            row.orientation = .horizontal
            row.spacing = RX.Space.s2
            addRow(String(localized: "Key"), control: row, to: credBodyStack)

            if let id = draft.key {
                let key = store.identityGroup[id]
                let desc = key.usesAgent
                    ? String(localized: "Signs in as \(trimmedUsername) with a key the SSH agent holds.")
                    : String(localized: "Signs in as \(trimmedUsername). The key is kept in Identities, for other servers too.")
                let noteRow = NSStackView(views: [makeHelp(desc)])
                noteRow.orientation = .horizontal
                noteRow.alignment = .top
                noteRow.spacing = RX.Space.s2
                if !key.publicKey.isEmpty {
                    noteRow.addArrangedSubview(RXNativeSettingsStack.makeButton(String(localized: "Copy Public Key"), small: true, target: self, action: #selector(copyPublicKey)))
                }
                addNote(noteRow, to: credBodyStack)
            }
        }
    }

    private func updateValidationAndFooter() {
        portErrorLabel.isHidden = portIsValid
        addressErrorLabel.stringValue = addressError ?? ""
        addressErrorLabel.isHidden = addressError == nil
        credErrorLabel.stringValue = credentialsError ?? ""
        credErrorLabel.isHidden = credentialsError == nil
        detectBtn.isEnabled = !trimmedAddress.isEmpty && !detectingRegion
        if detectingRegion { detectSpinner.startAnimation(nil) } else { detectSpinner.stopAnimation(nil) }
        saveBtn.isEnabled = canSave && !connecting
        connectBtn.isEnabled = canSave && !connecting
        if connecting {
            connectSpinner.startAnimation(nil)
            connectStatusLabel.isHidden = false
        } else {
            connectSpinner.stopAnimation(nil)
            connectStatusLabel.isHidden = true
        }
    }

    private func autoRegionLabel() -> String {
        var preview = RDMachine(
            remoteAddress: trimmedAddress,
            name: draft.label.trimmingCharacters(in: .whitespaces).isEmpty ? trimmedAddress : draft.label,
            group: draft.group.trimmingCharacters(in: .whitespaces)
        )
        preview.tags = draft.tags.split(separator: ",").map(String.init)
        if let code = preview.detectedRegionCode {
            return "\(String(localized: "Auto")) · \(regionOptionTitle(for: code))"
        }
        return String(localized: "Auto")
    }

    private func regionOptionTitle(for code: String) -> String {
        let flag = RDMachine.flag(for: code) ?? ""
        let name = Locale.current.localizedString(forRegionCode: code) ?? code
        return flag.isEmpty ? name : "\(flag) \(name)"
    }

    private func keyTitle(_ identity: RDIdentity) -> String {
        let agent = identity.agentName.flatMap { identity.displayName.contains($0) ? nil : $0 }
        return [identity.displayName, agent, identity.keyAlgorithm?.uppercased()].compactMap(\.self).joined(separator: " · ")
    }

    // MARK: Delegate & Actions

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === addressField {
            draft.address = field.stringValue
            labelField.placeholderString = trimmedAddress.isEmpty ? "prod-web-01" : trimmedAddress
            rebuildRegionPopup()
        } else if field === labelField {
            draft.label = field.stringValue
            rebuildRegionPopup()
        } else if field === groupField {
            draft.group = field.stringValue
            rebuildRegionPopup()
        } else if field === tagsField {
            draft.tags = field.stringValue
            rebuildRegionPopup()
        } else if field === usernameField {
            draft.username = field.stringValue
        } else if field === portField {
            draft.port = field.stringValue
        } else if field === passwordTextField || field === passwordSecureField {
            draft.password = field.stringValue
        } else if field === notesField {
            draft.comment = field.stringValue
        } else if field === renewalPriceField {
            draft.renewalPrice = field.stringValue
        } else if field === startFolderField {
            draft.startFolder = field.stringValue
        } else if field === proxyField {
            draft.proxyCommand = field.stringValue
        }
        updateValidationAndFooter()
    }

    @objc private func pickGroup(_ sender: NSMenuItem) {
        draft.group = sender.title
        groupField.stringValue = sender.title
        rebuildRegionPopup()
    }

    @objc private func regionChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 2, idx - 2 < RDMachine.commonRegionCodes.count {
            draft.regionCode = RDMachine.commonRegionCodes[idx - 2]
        } else {
            draft.regionCode = nil
        }
    }

    @objc private func detectRegion() {
        let host = trimmedAddress
        guard !host.isEmpty, !detectingRegion else { return }
        detectingRegion = true
        updateValidationAndFooter()
        Task { [weak self] in
            let detected = await MachineGeoLocator.shared.lookupRegionCode(for: host)
            guard let self else { return }
            self.detectingRegion = false
            if let detected {
                self.draft.regionCode = detected
                self.rebuildRegionPopup()
            }
            self.updateValidationAndFooter()
        }
    }

    private func updateCredPicker(animated: Bool) {
        let items: [RXMailPickerItem] = [
            RXMailPickerItem(id: "password", title: String(localized: "Password"), systemImage: "key.fill", tint: .systemOrange, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "key", title: String(localized: "SSH key"), systemImage: "key.horizontal.fill", tint: .systemBlue, showsTitleWhenUnselected: true),
            RXMailPickerItem(id: "none", title: String(localized: "None"), systemImage: "lock.open.fill", tint: .systemGray, showsTitleWhenUnselected: true),
        ]
        let selected: String = switch draft.credential {
        case .password: "password"
        case .key: "key"
        case .none: "none"
        }
        credPicker.configure(items: items, selectedID: selected, animated: animated)
    }

    private func credentialTypeSelected(_ id: String) {
        draft.credential = switch id {
        case "key": .key
        case "none": .none
        default: .password
        }
        credentialsError = nil
        updateCredPicker(animated: true)
        rebuildCredentialsBody()
        updateValidationAndFooter()
    }

    @objc private func toggleShowPassword() {
        showsPassword.toggle()
        rebuildCredentialsBody()
    }

    @objc private func keyChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        draft.key = (idx > 0 && idx - 1 < keyIDs.count) ? keyIDs[idx - 1] : nil
        rebuildCredentialsBody()
    }

    @objc private func newKeyTapped() { onRequestNewKey?() }

    @objc private func copyPublicKey() {
        if let id = draft.key {
            let pub = store.identityGroup[id].publicKey
            if !pub.isEmpty { Dialogs.sendPasteboard(str: pub) }
        }
    }

    @objc private func toggleRenewal(_ sender: NSSwitch) {
        draft.renewalEnabled = sender.state == .on
        renewalDetailsStack.isHidden = !draft.renewalEnabled
    }

    @objc private func renewalDateChanged(_ sender: NSDatePicker) { draft.renewalDate = sender.dateValue }
    @objc private func renewalCycleChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < RDMachine.RenewalCycle.allCases.count {
            draft.renewalCycle = RDMachine.RenewalCycle.allCases[idx]
            renewalPriceSuffix.stringValue = draft.renewalCurrency == .custom ? "" : draft.renewalCycle.shortSuffix
            renewalPriceSuffix.isHidden = renewalPriceSuffix.stringValue.isEmpty
        }
    }

    @objc private func renewalCurrencyChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < RDMachine.RenewalCurrency.allCases.count {
            draft.renewalCurrency = RDMachine.RenewalCurrency.allCases[idx]
            renewalPriceField.placeholderString = draft.renewalCurrency == .custom ? "$5/mo" : "9.99"
            renewalPriceSuffix.stringValue = draft.renewalCurrency == .custom ? "" : draft.renewalCycle.shortSuffix
            renewalPriceSuffix.isHidden = renewalPriceSuffix.stringValue.isEmpty
        }
    }

    @objc private func renewalRemindChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < remindOptions.count { draft.renewalRemindDays = remindOptions[idx] }
    }

    @objc private func toggleAdvanced() {
        showsAdvanced.toggle()
        advToggleBtn.title = (showsAdvanced ? "▾  " : "▸  ") + String(localized: "ADVANCED")
        advBodyStack.isHidden = !showsAdvanced
    }

    @objc private func snippetChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < snippetIDs.count { draft.startupSnippet = snippetIDs[idx] }
    }

    @objc private func jumpChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < jumpIDs.count { draft.jumpHostID = jumpIDs[idx] }
    }

    @objc private func shellIntegrationChanged(_ sender: NSSwitch) { draft.shellIntegration = sender.state == .on }
    @objc private func agentAccessChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        if idx >= 0, idx < RDMachine.AgentAccess.allCases.count { draft.agentAccess = RDMachine.AgentAccess.allCases[idx] }
    }

    // MARK: Load / Save / Connect

    private func loadDraft() {
        defer { loaded = draft }
        guard let machine else {
            if let first = keys.first {
                draft.credential = .key
                draft.key = first.id
            }
            return
        }
        let read = store.machineGroup[machine]
        draft.address = read.remoteAddress
        draft.label = read.name == read.remoteAddress ? "" : read.name
        draft.port = read.remotePort.isEmpty ? "22" : read.remotePort
        draft.group = read.group
        draft.tags = read.tags.joined(separator: ", ")
        draft.regionCode = read.regionCode
        draft.comment = read.comment
        draft.startFolder = read.startsInHomeFolder ? "" : read.fileTransferLoginPath
        draft.startupSnippet = read.startupSnippet
        draft.proxyCommand = read.proxyCommand
        draft.jumpHostID = read.jumpHostIDs.first
        draft.shellIntegration = read.shellIntegration
        draft.agentAccess = read.agentAccess
        draft.renewalEnabled = read.renewalEnabled
        if let date = read.renewalDate { draft.renewalDate = date }
        draft.renewalCycle = read.renewalCycle
        draft.renewalCurrency = read.renewalCurrency
        draft.renewalPrice = read.renewalPrice
        draft.renewalRemindDays = read.renewalRemindDays
        banner = read.lastBanner
        showsAdvanced = read.startupSnippet != nil || !read.startsInHomeFolder || !read.proxyCommand.isEmpty || !read.jumpHostIDs.isEmpty || read.shellIntegration || read.agentAccess != .full
        let identity = read.associatedIdentity.flatMap(UUID.init(uuidString:)).map { store.identityGroup[$0] }
        let user = read.loginUsername(with: identity)
        draft.username = user == RDMachine.defaultUsername && read.username.isEmpty ? "" : user
        if read.signsInWithoutCredentials {
            draft.credential = .none
            return
        }
        guard let identity, identity.hasCredentials else { return }
        if identity.privateKey.isEmpty, !identity.usesAgent {
            draft.password = identity.password
            draft.credential = .password
        } else {
            draft.key = identity.id
            draft.credential = .key
        }
    }

    private var existingPrivateIdentity: RDIdentity? {
        guard let machine,
              let raw = store.machineGroup[machine].associatedIdentity,
              let id = UUID(uuidString: raw)
        else { return nil }
        let identity = store.identityGroup[id]
        return identity.isPrivate ? identity : nil
    }

    private func credentialsToUse() -> RDIdentity? {
        switch draft.credential {
        case .none: return nil
        case .key: return draft.key.map { store.identityGroup[$0] }
        case .password:
            guard !draft.password.isEmpty else { return nil }
            var identity = existingPrivateIdentity ?? RDIdentity(authenticAutomatically: false)
            identity.username = ""
            identity.password = draft.password
            identity.privateKey = ""
            identity.publicKey = ""
            identity.authenticAutomatically = false
            identity.isPrivate = true
            return identity
        }
    }

    private func credentialsProblem() -> String? {
        switch draft.credential {
        case .password where draft.password.isEmpty:
            String(localized: "Type the password.")
        case .key where draft.key == nil:
            keys.isEmpty
                ? String(localized: "Add a key with New Key…")
                : String(localized: "Choose a key, or add one with New Key…")
        default:
            nil
        }
    }

    @discardableResult
    private func save(banner capturedBanner: String? = nil) -> RDMachine {
        var target = machine.map { store.machineGroup[$0] } ?? RDMachine(lastConnection: Date(timeIntervalSince1970: 0))
        if target.remoteAddress != trimmedAddress { target.clearGeoLocation() }
        target.remoteAddress = trimmedAddress
        target.remotePort = draft.port
        target.username = trimmedUsername
        target.name = draft.label.trimmingCharacters(in: .whitespaces).isEmpty ? trimmedAddress : draft.label
        target.group = draft.group.trimmingCharacters(in: .whitespaces)
        target.tags = draft.tags.split(separator: ",").map(String.init)
        target.regionCode = draft.regionCode
        target.comment = draft.comment
        target.fileTransferLoginPath = draft.startFolder.trimmingCharacters(in: .whitespaces)
        target.startupSnippet = draft.startupSnippet
        target.proxyCommand = draft.proxyCommand
        target.jumpHostIDs = draft.jumpHostID.map { [$0] } ?? []
        target.shellIntegration = draft.shellIntegration
        target.agentAccess = draft.agentAccess
        target.renewalEnabled = draft.renewalEnabled
        target.renewalDate = draft.renewalEnabled ? draft.renewalDate : nil
        target.renewalCycle = draft.renewalCycle
        target.renewalCurrency = draft.renewalCurrency
        target.renewalPrice = draft.renewalPrice
        target.renewalRemindDays = draft.renewalRemindDays

        let previousPrivate = existingPrivateIdentity
        let identity = credentialsToUse()
        if let identity, identity.isPrivate { store.identityGroup.insert(identity) }
        if let previousPrivate, previousPrivate.id != identity?.id { store.identityGroup.delete(previousPrivate.id) }
        target.associatedIdentity = identity?.id.uuidString
        target.signsInWithoutCredentials = draft.credential == .none

        if let capturedBanner {
            target.lastBanner = capturedBanner
            target.lastConnection = Date()
        }
        store.machineGroup.insert(target)
        loaded = draft
        if !target.isLocalOrPrivateAddress, target.detectedRegionCode == nil || target.geoLocation == nil {
            let savedID = target.id
            let targetStore = store
            Task { await MachineGeoLocator.shared.resolveAndPersistIfNeeded(machineID: savedID, in: targetStore) }
        }
        return target
    }

    @objc private func saveAndClose() {
        guard canSave else { return }
        save()
        close()
    }

    @objc private func requestClose() {
        guard isDirty else { return close() }
        Dialogs.requiresConfirmation(
            message: isNew ? String(localized: "Discard this new server?") : String(localized: "Discard your changes?"),
            confirmTitle: String(localized: "Discard"),
            destructive: true,
            always: true
        ) { [weak self] confirmed in
            if confirmed { self?.close() }
        }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.2)) { router.serverEditor = nil }
    }

    @objc private func connectTapped() {
        guard canSave, !connecting else { return }
        addressError = nil
        credentialsError = credentialsProblem()
        updateValidationAndFooter()
        guard credentialsError == nil else { return }
        connecting = true
        updateValidationAndFooter()
        let host = trimmedAddress
        let port = draft.port
        let username = trimmedUsername
        let proxyCommand = draft.proxyCommand
        let chosen = credentialsToUse()
        let timeout = store.timeoutNumber
        DispatchQueue.global().async {
            let shell = NSRemoteShell.configured(host: host, port: port, timeout: timeout)
                .setupProxyCommand(proxyCommand)
            shell.requestConnectAndWait()
            guard shell.isConnected else {
                let refusal = shell.hostKeyRefusal
                let proxyFailure = shell.getLastError()
                onMainThread { [weak self] in
                    guard let self else { return }
                    self.connecting = false
                    self.addressError = refusal ?? proxyFailure ?? String(localized: "Could not reach \(host) on port \(port).")
                    self.updateValidationAndFooter()
                }
                return
            }
            if let chosen {
                chosen.callAuthenticationWith(remote: shell, username: username)
            } else {
                shell.authenticateWithoutCredentials(username)
            }
            let authenticated = shell.isAuthenticated
            let wanted = authenticated ? nil : shell.getLastError()
            let banner = shell.remoteBanner ?? ""
            shell.requestDisconnectAndWait()
            onMainThread { [weak self] in
                guard let self else { return }
                self.connecting = false
                if authenticated {
                    let created = self.save(banner: banner)
                    self.close()
                    onMainThread(delay: 0.2) { AppRouter.shared.openTerminal(machine: created.id) }
                } else if let chosen {
                    let refused = String(localized: "\(host) did not accept this key for \(username). Add its public key to ~/.ssh/authorized_keys there.")
                    if chosen.usesAgent {
                        self.credentialsError = wanted ?? refused
                    } else {
                        let base = chosen.privateKey.isEmpty
                            ? String(localized: "\(username) could not sign in to \(host) with this password.")
                            : refused
                        self.credentialsError = [base, wanted].compactMap { m in
                            guard let m, !m.isEmpty else { return nil }
                            return m
                        }.joined(separator: " ")
                    }
                } else {
                    self.credentialsError = [String(localized: "\(host) did not let \(username) in without a password or key."), wanted]
                        .compactMap(\.self).joined(separator: " ")
                }
                self.updateValidationAndFooter()
            }
        }
    }
}

private final class EditorAppearanceView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

private final class EditorFlippedView: NSView {
    override var isFlipped: Bool { true }
}

extension Notification.Name {
    static let serverEditorWantsClose = Notification.Name("sb.moe.tamio.serverEditorWantsClose")
}
