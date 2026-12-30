import GhosttyTerminal
import SwiftUI

#if os(macOS)
    import AppKit

    /// Enhanced Ghostty AppKit terminal view adding:
    /// - Full dynamic right-click context menu (issue #8)
    /// - Keyboard navigation/acceptance for command history suggestions (issue #7)
    @MainActor
    public final class TamioAppTerminalView: AppTerminalView {
        var contextMenuActions = TerminalContextMenuActions()
        var suggestionController: CommandSuggestionController?
        var sendRawInput: ((String) -> Void)?
        var receiveLocalOutput: ((Data) -> Void)?
        var readViewportTextProvider: (() -> String?)?
        private var lastRightClickPoint: CGPoint?

        override public func keyDown(with event: NSEvent) {
            if let controller = suggestionController, controller.isVisible {
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if mods.isEmpty {
                    switch event.keyCode {
                    case 125: // Down Arrow
                        controller.moveSelection(delta: 1)
                        return
                    case 126: // Up Arrow
                        controller.moveSelection(delta: -1)
                        return
                    case 48: // Tab
                        if controller.acceptSelected() { return }
                    case 36, 76: // Return / Keypad Enter
                        if controller.userMovedSelection, controller.acceptSelected() { return }
                    case 53: // Escape
                        controller.dismiss()
                        return
                    default:
                        break
                    }
                }
            }
            super.keyDown(with: event)
        }

        override public func rightMouseDown(with event: NSEvent) {
            lastRightClickPoint = convert(event.locationInWindow, from: nil)
            if !event.modifierFlags.contains(.shift) {
                window?.makeFirstResponder(self)
                return
            }
            super.rightMouseDown(with: event)
        }

        override public func rightMouseUp(with event: NSEvent) {
            lastRightClickPoint = convert(event.locationInWindow, from: nil)
            // Always show the full terminal context menu on right-click unless Shift is held
            // (Shift bypasses to remote mouse reporting).
            if !event.modifierFlags.contains(.shift) {
                let menu = selectionContextMenu()
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            super.rightMouseUp(with: event)
        }

        override public func menu(for event: NSEvent) -> NSMenu? {
            lastRightClickPoint = convert(event.locationInWindow, from: nil)
            return selectionContextMenu()
        }

        override public func selectionContextMenu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            let connected = contextMenuActions.isConnected()
            let hasSelection = selectionRegion != nil || selectionMenuPoint(at: lastRightClickPoint ?? .zero) != nil
            let hasClipboardText = !(NSPasteboard.general.string(forType: .string) ?? "").isEmpty
            let currentLine = resolveCurrentLine()
            let currentCommand = resolveCurrentCommand()

            func addItem(_ title: String, action: Selector, key: String = "", mods: NSEvent.ModifierFlags = [.command], enabled: Bool = true, symbol: String? = nil) -> NSMenuItem {
                let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
                if !key.isEmpty { item.keyEquivalentModifierMask = mods }
                item.target = self
                item.isEnabled = enabled
                if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
                    item.image = img
                }
                menu.addItem(item)
                return item
            }

            // 1. Clipboard & selection (WindTerm order, macOS shortcuts)
            _ = addItem(ConfigLayout.tr("terminal.menu.copy", default: "Copy"), action: #selector(copy(_:)), key: "c", enabled: hasSelection, symbol: "doc.on.doc")
            _ = addItem(ConfigLayout.tr("terminal.menu.copy_command", default: "Copy Command"), action: #selector(copyCommandAction(_:)), enabled: currentCommand != nil, symbol: "terminal")
            _ = addItem(ConfigLayout.tr("terminal.menu.copy_line", default: "Copy Current Line"), action: #selector(copyCurrentLineAction(_:)), enabled: currentLine != nil, symbol: "text.line.first.and.arrowtriangle.forward")
            _ = addItem(ConfigLayout.tr("terminal.menu.paste", default: "Paste"), action: #selector(paste(_:)), key: "v", enabled: hasClipboardText, symbol: "doc.on.clipboard")
            _ = addItem(ConfigLayout.tr("terminal.menu.paste_selected", default: "Paste Selected Text"), action: #selector(pasteSelectedTextAction(_:)), enabled: hasSelection && connected, symbol: "arrow.turn.down.right")

            menu.addItem(.separator())

            // 2. Highlight color dots bar + Highlight Text + Find + Search Online
            let colorItem = NSMenuItem()
            let colorBar = TerminalHighlightSwatchBar(
                colors: [
                    .systemRed,
                    .systemOrange,
                    .systemYellow,
                    .systemGreen,
                    .systemBlue,
                    .systemCyan,
                    .systemPurple,
                ],
                enabled: hasSelection
            ) { [weak self, weak menu] in
                guard let self else { return }
                menu?.cancelTracking()
                self.highlightSelectionAction(nil)
            }
            colorItem.view = colorBar
            menu.addItem(colorItem)

            _ = addItem(ConfigLayout.tr("terminal.menu.highlight_text", default: "Highlight Text…"), action: #selector(highlightTextAction(_:)), enabled: true, symbol: "highlighter")
            _ = addItem(ConfigLayout.tr("terminal.menu.clear_highlight", default: "Clear Highlight"), action: #selector(clearHighlightAction(_:)), enabled: true, symbol: "xmark.diamond")
            _ = addItem(ConfigLayout.tr("terminal.menu.search", default: "Find…"), action: #selector(searchAction(_:)), key: "f", enabled: true, symbol: "magnifyingglass")

            let onlineItem = NSMenuItem(title: ConfigLayout.tr("terminal.menu.search_online", default: "Search Online"), action: nil, keyEquivalent: "")
            onlineItem.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            onlineItem.isEnabled = hasSelection
            if hasSelection {
                let sub = NSMenu()
                sub.autoenablesItems = false
                let engines: [(String, String)] = [
                    ("Google", "https://www.google.com/search?q="),
                    ("GitHub", "https://github.com/search?q="),
                    ("Stack Overflow", "https://stackoverflow.com/search?q="),
                    ("DuckDuckGo", "https://duckduckgo.com/?q="),
                ]
                for (name, prefix) in engines {
                    let choice = NSMenuItem(title: name, action: #selector(searchOnlineAction(_:)), keyEquivalent: "")
                    choice.target = self
                    choice.representedObject = prefix
                    sub.addItem(choice)
                }
                onlineItem.submenu = sub
            }
            menu.addItem(onlineItem)

            menu.addItem(.separator())

            // 3. Buffer clearing & selection
            _ = addItem(ConfigLayout.tr("terminal.menu.clear_scrollback", default: "Clear Scrollback"), action: #selector(clearScrollbackAction(_:)), enabled: true, symbol: "eraser")
            _ = addItem(ConfigLayout.tr("terminal.menu.clear", default: "Clear Screen"), action: #selector(clearScreenAction(_:)), key: "l", mods: [.control], enabled: true, symbol: "trash")
            _ = addItem(ConfigLayout.tr("terminal.menu.clear_all", default: "Clear All"), action: #selector(clearAllAction(_:)), enabled: true, symbol: "trash.slash")
            _ = addItem(ConfigLayout.tr("terminal.menu.select_all", default: "Select All"), action: #selector(selectAll(_:)), key: "a", enabled: true, symbol: "selection.pin.in.out")

            menu.addItem(.separator())

            // 4. Command navigation (OSC 133 prompts via Ghostty)
            _ = addItem(ConfigLayout.tr("terminal.menu.prev_command", default: "Previous Command"), action: #selector(prevCommandAction(_:)), enabled: true, symbol: "arrow.up.to.line")
            _ = addItem(ConfigLayout.tr("terminal.menu.next_command", default: "Next Command"), action: #selector(nextCommandAction(_:)), enabled: true, symbol: "arrow.down.to.line")

            menu.addItem(.separator())

            // 5. Signals & encoding
            _ = addItem(ConfigLayout.tr("terminal.menu.ctrl_c", default: "Send Ctrl+C"), action: #selector(sendCtrlCAction(_:)), enabled: connected, symbol: "xmark.circle")
            _ = addItem(ConfigLayout.tr("terminal.menu.ctrl_d", default: "Send Ctrl+D"), action: #selector(sendCtrlDAction(_:)), enabled: connected, symbol: "rectangle.portrait.and.arrow.right")

            let encodingItem = NSMenuItem(title: ConfigLayout.tr("terminal.menu.encoding", default: "Encoding"), action: nil, keyEquivalent: "")
            encodingItem.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
            let canSwitchEncoding = contextMenuActions.allowsEncodingSwitch()
            encodingItem.isEnabled = canSwitchEncoding
            if canSwitchEncoding {
                let sub = NSMenu()
                sub.autoenablesItems = false
                let active = contextMenuActions.currentEncoding()
                for enc in TerminalTextEncoding.allCases {
                    let choice = NSMenuItem(title: enc.displayName, action: #selector(selectEncodingAction(_:)), keyEquivalent: "")
                    choice.target = self
                    choice.representedObject = enc.rawValue
                    choice.state = (enc == active) ? .on : .off
                    sub.addItem(choice)
                }
                encodingItem.submenu = sub
            }
            menu.addItem(encodingItem)

            menu.addItem(.separator())

            // 6. Session log & actions
            let logItem = NSMenuItem(title: ConfigLayout.tr("terminal.menu.log", default: "Session Log"), action: nil, keyEquivalent: "")
            let canLog = contextMenuActions.allowsSessionLogging()
            let loggingNow = contextMenuActions.isLoggingSession()
            let activeLogPath = contextMenuActions.currentLogPath()
            logItem.image = NSImage(
                systemSymbolName: loggingNow ? "record.circle.fill" : "record.circle",
                accessibilityDescription: nil
            )
            logItem.isEnabled = canLog
            if canLog {
                let logSub = NSMenu()
                logSub.autoenablesItems = false
                let toggleItem = NSMenuItem(
                    title: loggingNow
                        ? ConfigLayout.tr("terminal.menu.log_stop", default: "Stop Logging")
                        : ConfigLayout.tr("terminal.menu.log_start", default: "Start Logging"),
                    action: #selector(toggleSessionLogAction(_:)),
                    keyEquivalent: ""
                )
                toggleItem.target = self
                toggleItem.image = NSImage(
                    systemSymbolName: loggingNow ? "stop.circle.fill" : "record.circle",
                    accessibilityDescription: nil
                )
                logSub.addItem(toggleItem)

                logSub.addItem(.separator())

                let openFolderItem = NSMenuItem(
                    title: ConfigLayout.tr("terminal.menu.log_open_folder", default: "Show Log Folder"),
                    action: #selector(revealLogFolderAction(_:)),
                    keyEquivalent: ""
                )
                openFolderItem.target = self
                openFolderItem.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                logSub.addItem(openFolderItem)

                let copyPathItem = NSMenuItem(
                    title: ConfigLayout.tr("terminal.menu.log_copy_path", default: "Copy Log Path"),
                    action: #selector(copyLogPathAction(_:)),
                    keyEquivalent: ""
                )
                copyPathItem.target = self
                copyPathItem.isEnabled = (activeLogPath != nil)
                copyPathItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                logSub.addItem(copyPathItem)

                logItem.submenu = logSub
            }
            menu.addItem(logItem)

            if contextMenuActions.allowsSyntaxHighlight() {
                let syntaxItem = NSMenuItem(
                    title: ConfigLayout.tr("terminal.menu.syntax_highlight", default: "Syntax Highlighting"),
                    action: #selector(toggleSyntaxHighlightAction(_:)),
                    keyEquivalent: ""
                )
                syntaxItem.target = self
                syntaxItem.state = contextMenuActions.isSyntaxHighlighting() ? .on : .off
                syntaxItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
                menu.addItem(syntaxItem)
            }

            menu.addItem(.separator())

            _ = addItem(ConfigLayout.tr("terminal.menu.reconnect", default: "Reconnect"), action: #selector(reconnectAction(_:)), enabled: contextMenuActions.canReconnect(), symbol: "arrow.clockwise")
            _ = addItem(ConfigLayout.tr("terminal.menu.reset", default: "Reset"), action: #selector(resetTerminalAction(_:)), enabled: true, symbol: "arrow.counterclockwise")
            return menu
        }

        private func readSelectedTextPreservingPasteboard() -> String? {
            let pb = NSPasteboard.general
            let saved = pb.string(forType: .string)
            guard copySelectedTextToPasteboard() else { return nil }
            let selected = pb.string(forType: .string)
            pb.clearContents()
            if let saved {
                pb.setString(saved, forType: .string)
            }
            guard let selected, !selected.isEmpty else { return nil }
            return selected
        }

        private func resolveCurrentLine() -> String? {
            guard let text = readViewportTextProvider?(), !text.isEmpty else { return nil }
            let lines = text.components(separatedBy: "\n")
            if let point = lastRightClickPoint, let cell = viewportCell(at: point), lines.indices.contains(cell.row) {
                let line = lines[cell.row].trimmingCharacters(in: CharacterSet.whitespaces.union(.newlines))
                if !line.isEmpty { return line }
            }
            return lines.reversed()
                .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(.newlines)) }
                .first { !$0.isEmpty }
        }

        private func resolveCurrentCommand() -> String? {
            guard let line = resolveCurrentLine() else { return nil }
            let markers = ["# ", "$ ", "% ", "> "]
            for marker in markers {
                if let range = line.range(of: marker) {
                    let cmd = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !cmd.isEmpty { return cmd }
                }
            }
            return nil
        }

        @objc private func copyCommandAction(_: Any?) {
            guard let cmd = resolveCurrentCommand() else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cmd, forType: .string)
        }

        @objc private func copyCurrentLineAction(_: Any?) {
            guard let line = resolveCurrentLine() else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(line, forType: .string)
        }

        @objc private func pasteSelectedTextAction(_: Any?) {
            guard let text = readSelectedTextPreservingPasteboard() else { return }
            sendRawInput?(text)
        }

        @objc private func highlightSelectionAction(_: Any?) {
            guard let text = readSelectedTextPreservingPasteboard()?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { return }
            _ = performBindingAction("search:\(text)")
        }

        @objc private func highlightTextAction(_: Any?) {
            if let text = readSelectedTextPreservingPasteboard()?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty
            {
                _ = performBindingAction("search:\(text)")
                return
            }
            let alert = NSAlert()
            alert.messageText = ConfigLayout.tr("terminal.menu.highlight_text", default: "Highlight Text…")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            alert.accessoryView = field
            alert.addButton(withTitle: ConfigLayout.tr("terminal.menu.ok", default: "OK"))
            alert.addButton(withTitle: ConfigLayout.tr("terminal.menu.cancel", default: "Cancel"))
            alert.window.initialFirstResponder = field
            if alert.runModal() == .alertFirstButtonReturn {
                let needle = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !needle.isEmpty {
                    _ = performBindingAction("search:\(needle)")
                }
            }
        }

        @objc private func clearHighlightAction(_: Any?) {
            _ = performBindingAction("end_search")
        }

        @objc private func searchOnlineAction(_ sender: NSMenuItem) {
            guard let prefix = sender.representedObject as? String,
                  let text = readSelectedTextPreservingPasteboard()?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty,
                  let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: prefix + encoded)
            else { return }
            NSWorkspace.shared.open(url)
        }

        @objc private func prevCommandAction(_: Any?) {
            _ = performBindingAction("jump_to_prompt:-1")
        }

        @objc private func nextCommandAction(_: Any?) {
            _ = performBindingAction("jump_to_prompt:1")
        }

        @objc private func sendCtrlCAction(_: Any?) {
            sendRawInput?("\u{03}")
        }

        @objc private func sendCtrlDAction(_: Any?) {
            sendRawInput?("\u{04}")
        }

        @objc private func clearScrollbackAction(_: Any?) {
            if let receiveLocalOutput {
                // ED 3 clears saved scrollback lines locally without touching the remote shell.
                receiveLocalOutput(Data("\u{1b}[3J".utf8))
            } else {
                _ = performBindingAction("clear_screen")
            }
        }

        @objc private func clearScreenAction(_: Any?) {
            if let receiveLocalOutput {
                // Clear the visible viewport locally even when the remote process ignores ^L.
                receiveLocalOutput(Data("\u{1b}[2J\u{1b}[H".utf8))
                _ = performBindingAction("scroll_to_bottom")
            } else {
                _ = performBindingAction("clear_screen")
            }
            if contextMenuActions.isConnected() {
                sendRawInput?("\u{0c}")
            }
        }

        @objc private func clearAllAction(_: Any?) {
            _ = performBindingAction("clear_screen")
            _ = performBindingAction("end_search")
            _ = performBindingAction("scroll_to_bottom")
            if let receiveLocalOutput {
                receiveLocalOutput(Data("\u{1b}[3J\u{1b}[2J\u{1b}[H".utf8))
            }
            if contextMenuActions.isConnected() {
                sendRawInput?("\u{0c}")
            }
        }

        @objc private func resetTerminalAction(_: Any?) {
            if let receiveLocalOutput {
                receiveLocalOutput(Data("\u{1b}c".utf8))
            } else {
                _ = performBindingAction("reset")
            }
            _ = performBindingAction("clear_screen")
            _ = performBindingAction("end_search")
            _ = performBindingAction("scroll_to_bottom")
        }

        @objc private func searchAction(_: Any?) {
            contextMenuActions.onSearch()
        }

        @objc private func selectEncodingAction(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String,
                  let encoding = TerminalTextEncoding(rawValue: raw)
            else { return }
            contextMenuActions.onSelectEncoding(encoding)
        }

        @objc private func reconnectAction(_: Any?) {
            contextMenuActions.onReconnect()
        }

        @objc private func toggleSessionLogAction(_: Any?) {
            contextMenuActions.onToggleSessionLog()
        }

        @objc private func revealLogFolderAction(_: Any?) {
            contextMenuActions.onRevealLogFolder()
        }

        @objc private func copyLogPathAction(_: Any?) {
            contextMenuActions.onCopyLogPath()
        }

        @objc private func toggleSyntaxHighlightAction(_: Any?) {
            contextMenuActions.onToggleSyntaxHighlight()
        }
    }

    @MainActor
    private final class TerminalHighlightSwatchBar: NSView {
        private let onSelect: () -> Void
        private var buttons: [NSButton] = []

        init(colors: [NSColor], enabled: Bool, onSelect: @escaping () -> Void) {
            self.onSelect = onSelect
            super.init(frame: NSRect(x: 0, y: 0, width: 224, height: 26))
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .equalCentering
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            for color in colors {
                let dot = NSButton(frame: .zero)
                dot.wantsLayer = true
                dot.isBordered = false
                dot.title = ""
                dot.isEnabled = enabled
                dot.target = self
                dot.action = #selector(tapSwatch)
                dot.layer?.cornerRadius = 6
                dot.layer?.backgroundColor = (enabled ? color : color.withAlphaComponent(0.35)).cgColor
                dot.layer?.borderWidth = 0.5
                dot.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
                dot.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    dot.widthAnchor.constraint(equalToConstant: 12),
                    dot.heightAnchor.constraint(equalToConstant: 12),
                ])
                row.addArrangedSubview(dot)
                buttons.append(dot)
            }
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                row.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        @objc private func tapSwatch() {
            onSelect()
        }
    }

    /// Ghostty's native terminal view on this platform.
    public typealias PlatformTerminalView = TamioAppTerminalView
#else
    import UIKit

    /// Lockable Ghostty terminal view on iOS (inspired by iGhostVT's LockableTerminalView):
    /// - `isInteractionLocked`: refuses touch hit testing and first responder to prevent accidental taps.
    /// - `isSoftwareKeyboardLocked`: keeps touches, scrolling, selection, and hardware keys working while suppressing the on-screen keyboard.
    @MainActor
    public final class TamioUITerminalView: UITerminalView {
        public var isInteractionLocked = false {
            didSet {
                guard isInteractionLocked, isFirstResponder else { return }
                resignFirstResponder()
            }
        }

        #if !targetEnvironment(macCatalyst)
            private lazy var suppressedInputView = UIView(frame: .zero)

            public var isSoftwareKeyboardLocked = false {
                didSet {
                    guard isSoftwareKeyboardLocked != oldValue else { return }
                    if isSoftwareKeyboardLocked {
                        inputAssistantItem.leadingBarButtonGroups = []
                        inputAssistantItem.trailingBarButtonGroups = []
                    }
                    if isFirstResponder { reloadInputViews() }
                }
            }

            override public var inputView: UIView? {
                isSoftwareKeyboardLocked ? suppressedInputView : super.inputView
            }

            override public var inputAccessoryView: UIView? {
                isSoftwareKeyboardLocked ? nil : super.inputAccessoryView
            }

            override public func toggleSoftwareKeyboard() {
                guard !isInteractionLocked, !isSoftwareKeyboardLocked else { return }
                super.toggleSoftwareKeyboard()
            }
        #endif

        override public var canBecomeFirstResponder: Bool {
            !isInteractionLocked && super.canBecomeFirstResponder
        }

        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            isInteractionLocked ? nil : super.hitTest(point, with: event)
        }
    }

    public typealias PlatformTerminalView = TamioUITerminalView
#endif

/// One native terminal per SSH context. Copies of this SwiftUI value share the
/// same view/session, preserving scrollback when a terminal moves between windows.
public struct TamioTerminalView: Sendable {
    nonisolated let session: TamioTerminalSession

    public nonisolated init() { session = TamioTerminalSession() }

    /// A terminal running a shell on this Mac, Ghostty's own way, instead of
    /// showing an SSH session's output: the user's login shell in their home
    /// folder. Input and output never pass through Tamio.
    public nonisolated init(localShell: Bool) { session = TamioTerminalSession(localShell: localShell) }

    public nonisolated func write(_ string: String) {
        guard !string.isEmpty else { return }
        let data = Data(string.utf8)
        session.transcript.append(data)
        session.output.write(data)
    }

    public nonisolated func write(_ data: Data) {
        guard !data.isEmpty else { return }
        session.transcript.append(data)
        session.output.write(data)
    }

    public nonisolated func setTerminalFontSize(with size: Int, preferConfigured: Bool = false) {
        session.callbacks.setFontSize(size)
        let session = session
        DispatchQueue.main.async { session.applyFontSize(preferConfigured: preferConfigured) }
    }

    public nonisolated func requestTerminalSize() -> CGSize { session.callbacks.terminalSize }

    /// For a terminal kept mounted while another page is shown: a hidden
    /// terminal stops rendering and gives up keyboard focus (so typing never
    /// lands in a session you can't see); shown again, it takes focus back.
    @MainActor public func setActive(_ active: Bool) { session.setActive(active) }

    /// Executes a Ghostty binding action (e.g. `search:needle`, `navigate_search:next`, `end_search`, `scroll_to_bottom`).
    @MainActor @discardableResult
    public func performBindingAction(_ action: String) -> Bool {
        session.platformView().performBindingAction(action)
    }

    /// Reads the currently visible terminal viewport text from Ghostty.
    @MainActor public func readViewportText() -> String? {
        session.backend.readViewportText()
    }

    /// Returns the recent plain-text transcript captured from this session's output.
    public nonisolated func readTranscript() -> String {
        session.transcript.snapshot()
    }

    /// Sends text through the terminal's input callback (e.g. from a snippet panel or custom bar).
    public nonisolated func sendInputText(_ text: String) {
        session.callbacks.receiveInput(Data(text.utf8))
    }

    #if os(macOS)
        @MainActor public func configureContextMenu(_ actions: TerminalContextMenuActions) {
            session.platformView().contextMenuActions = actions
        }

        @MainActor public func updateCommandSuggestions(
            query: String,
            items: [TerminalCommandSuggestion],
            onAccept: @escaping (TerminalCommandSuggestion, String) -> Void
        ) {
            session.suggestionController.onAccept = onAccept
            session.suggestionController.update(query: query, items: items)
        }

        @MainActor public func dismissCommandSuggestions() {
            session.suggestionController.dismiss()
        }
    #endif

    #if os(iOS) && !targetEnvironment(macCatalyst)
        @MainActor public func snapshotImage() -> UIImage? {
            session.platformView().snapshotImage()
        }

        @MainActor public func setInteractionLocked(_ locked: Bool) {
            session.platformView().isInteractionLocked = locked
        }

        @MainActor public func setSoftwareKeyboardLocked(_ locked: Bool) {
            session.platformView().isSoftwareKeyboardLocked = locked
        }

        @MainActor public func setInputAccessoryItems(_ items: [TerminalInputAccessoryItem]) {
            session.platformView().inputAccessoryItems = items
        }
    #endif

    /// Returns the underlying Ghostty platform view for direct AppKit/UIKit mounting.
    @MainActor public func makePlatformView() -> PlatformTerminalView {
        session.platformView()
    }

    @discardableResult
    public nonisolated func setupBufferChain(callback: ((String) -> Void)?) -> Self {
        session.callbacks.setInput(callback)
        return self
    }

    @discardableResult
    public nonisolated func setupTitleChain(callback: ((String) -> Void)?) -> Self {
        session.callbacks.setTitle(callback)
        return self
    }

    @discardableResult
    public nonisolated func setupBellChain(callback: (() -> Void)?) -> Self {
        session.callbacks.setBell(callback)
        return self
    }

    @discardableResult
    public nonisolated func setupSizeChain(callback: ((CGSize) -> Void)?) -> Self {
        session.callbacks.setResize(callback)
        return self
    }

    /// Called when a local shell has exited.
    @discardableResult
    public nonisolated func setupCloseChain(callback: (() -> Void)?) -> Self {
        session.callbacks.setClose(callback)
        return self
    }

    /// Called when the user changes font size directly on the surface (for
    /// example via pinch zoom or hardware keyboard shortcuts).
    @discardableResult
    public nonisolated func setupFontSizeChain(callback: ((Int) -> Void)?) -> Self {
        session.callbacks.setFontSizeChanged(callback)
        return self
    }
}

extension TamioTerminalView: View {
    public var body: some View {
        TerminalSurfaceHost(session: session)
    }
}

/// Hosts the Ghostty terminal surface and mounts the native OSC 52 notice bar
/// directly in AppKit/UIKit with zero SwiftUI overlay overhead.
private struct TerminalSurfaceHost {
    let session: TamioTerminalSession
}

#if os(macOS)
    extension TerminalSurfaceHost: NSViewRepresentable {
        func makeNSView(context _: Context) -> TerminalContainerNSView {
            TerminalContainerNSView(session: session)
        }

        func updateNSView(_: TerminalContainerNSView, context _: Context) {}
    }

    @MainActor
    private final class TerminalContainerNSView: NSView {
        private let terminalView: TamioAppTerminalView
        private let noticeBar: RemoteClipboardNoticeBarNSView
        private let suggestionController: CommandSuggestionController
        private let inlineGhostLabel = NSTextField(frame: .zero)
        private let suggestionPopup: CommandSuggestionPopupNSView
        private var cachedGhostFontPt: CGFloat = -1
        private var cachedGhostFont: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)
        private var lastCaretRect: NSRect?

        init(session: TamioTerminalSession) {
            terminalView = session.platformView()
            noticeBar = RemoteClipboardNoticeBarNSView(notice: session.clipboardNotice)
            suggestionController = session.suggestionController
            suggestionPopup = CommandSuggestionPopupNSView(controller: session.suggestionController)
            super.init(frame: .zero)
            terminalView.translatesAutoresizingMaskIntoConstraints = false
            noticeBar.translatesAutoresizingMaskIntoConstraints = false
            suggestionPopup.translatesAutoresizingMaskIntoConstraints = true
            inlineGhostLabel.translatesAutoresizingMaskIntoConstraints = true
            inlineGhostLabel.isBezeled = false
            inlineGhostLabel.isBordered = false
            inlineGhostLabel.drawsBackground = false
            inlineGhostLabel.isEditable = false
            inlineGhostLabel.isSelectable = false
            inlineGhostLabel.maximumNumberOfLines = 1
            inlineGhostLabel.usesSingleLineMode = true
            inlineGhostLabel.preferredMaxLayoutWidth = 0
            inlineGhostLabel.lineBreakMode = .byTruncatingTail
            inlineGhostLabel.font = cachedGhostFont
            inlineGhostLabel.isHidden = true
            updateGhostAppearance()

            addSubview(terminalView)
            addSubview(inlineGhostLabel)
            addSubview(suggestionPopup)
            addSubview(noticeBar)
            NSLayoutConstraint.activate([
                terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
                terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
                terminalView.topAnchor.constraint(equalTo: topAnchor),
                terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
                noticeBar.leadingAnchor.constraint(equalTo: leadingAnchor),
                noticeBar.trailingAnchor.constraint(equalTo: trailingAnchor),
                noticeBar.topAnchor.constraint(equalTo: topAnchor),
            ])

            suggestionPopup.onReload = { [weak self] itemsChanged in
                self?.repositionSuggestionsAtCaret(queryCaret: itemsChanged)
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleTerminalAppearanceChange),
                name: TamioTerminalAppearance.didChangeNotification,
                object: nil
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateGhostAppearance()
        }

        @objc private func handleTerminalAppearanceChange() {
            updateGhostAppearance()
        }

        private func updateGhostAppearance() {
            let systemDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let darkSurface = TamioTerminalAppearance.isDark(dark: systemDark)
            inlineGhostLabel.textColor = CommandSuggestionPalette.resolve(dark: darkSurface).inlineGhostText
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            guard suggestionController.isVisible else { return }
            repositionSuggestionsAtCaret(queryCaret: true)
        }

        private func currentCaretRectInSelf() -> NSRect? {
            guard let window = terminalView.window else { return nil }
            let screenRect = terminalView.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)
            guard screenRect != .zero, screenRect.origin.x.isFinite, screenRect.origin.y.isFinite else { return nil }
            let winRect = window.convertFromScreen(screenRect)
            let local = convert(winRect, from: nil)
            guard bounds.insetBy(dx: -4, dy: -4).contains(local.origin) else { return nil }
            return local
        }

        private func repositionSuggestionsAtCaret(queryCaret: Bool) {
            guard suggestionController.isVisible, let active = suggestionController.selectedItem else {
                inlineGhostLabel.isHidden = true
                suggestionPopup.isHidden = true
                lastCaretRect = nil
                return
            }

            let fontPt = CGFloat(TamioTerminalConfiguration.appliedFontSize ?? 13)
            if fontPt != cachedGhostFontPt {
                cachedGhostFontPt = fontPt
                cachedGhostFont = .monospacedSystemFont(ofSize: fontPt, weight: .regular)
                inlineGhostLabel.font = cachedGhostFont
            }

            let caret: NSRect?
            if queryCaret || lastCaretRect == nil {
                caret = currentCaretRectInSelf()
                lastCaretRect = caret
            } else {
                caret = lastCaretRect
            }

            // 1. Inline grey ghost text directly on the active input row after the cursor.
            let suffix: String
            if active.isPrefix, active.command.lowercased().hasPrefix(suggestionController.query.lowercased()) {
                suffix = String(active.command.dropFirst(suggestionController.query.count))
            } else {
                suffix = "  →  " + active.command
            }

            if let caret, !suffix.isEmpty {
                if inlineGhostLabel.stringValue != suffix {
                    inlineGhostLabel.stringValue = suffix
                }
                let size = (suffix as NSString).size(withAttributes: [.font: cachedGhostFont])
                let maxW = max(24, bounds.width - caret.maxX - 10)
                let h = max(ceil(size.height), caret.height)
                let y = caret.minY + (caret.height - size.height) * 0.5
                let nextFrame = NSRect(x: caret.maxX + 1, y: max(0, y), width: min(ceil(size.width) + 4, maxW), height: h)
                if inlineGhostLabel.frame != nextFrame {
                    inlineGhostLabel.frame = nextFrame
                }
                inlineGhostLabel.isHidden = false
            } else {
                inlineGhostLabel.isHidden = true
            }

            // 2. Compact candidate list positioned directly from arithmetic size (zero Auto Layout pass).
            guard queryCaret || suggestionPopup.isHidden else { return }
            suggestionPopup.isHidden = false
            let fit = suggestionPopup.preferredSize
            let popW = min(max(260, ceil(fit.width)), max(260, bounds.width - 24))
            let popH = min(ceil(fit.height), max(80, bounds.height - 24))

            let nextPopFrame: NSRect
            if let caret {
                let x = max(8, min(caret.minX, bounds.width - popW - 8))
                let belowY = caret.minY - popH - 4
                let aboveY = caret.maxY + 4
                let y: CGFloat
                if belowY >= 8 {
                    y = belowY
                } else if aboveY + popH <= bounds.height - 8 {
                    y = aboveY
                } else {
                    y = max(8, min(belowY, bounds.height - popH - 8))
                }
                nextPopFrame = NSRect(x: x, y: y, width: popW, height: popH)
            } else {
                nextPopFrame = NSRect(x: 12, y: 12, width: popW, height: popH)
            }
            if suggestionPopup.frame != nextPopFrame {
                suggestionPopup.frame = nextPopFrame
            }
        }
    }
#else
    extension TerminalSurfaceHost: UIViewRepresentable {
        func makeUIView(context _: Context) -> TerminalContainerUIView {
            TerminalContainerUIView(session: session)
        }

        func updateUIView(_: TerminalContainerUIView, context _: Context) {}
    }

    @MainActor
    private final class TerminalContainerUIView: UIView {
        private let terminalView: PlatformTerminalView
        private let noticeBar: RemoteClipboardNoticeBarUIView

        init(session: TamioTerminalSession) {
            terminalView = session.platformView()
            noticeBar = RemoteClipboardNoticeBarUIView(notice: session.clipboardNotice)
            super.init(frame: .zero)
            terminalView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(terminalView)
            addSubview(noticeBar)
            NSLayoutConstraint.activate([
                terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
                terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
                terminalView.topAnchor.constraint(equalTo: topAnchor),
                terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
                noticeBar.leadingAnchor.constraint(equalTo: leadingAnchor),
                noticeBar.trailingAnchor.constraint(equalTo: trailingAnchor),
                noticeBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }
    }
#endif

/// Bounded raw-output ring buffer that strips ANSI escapes lazily on `snapshot()`,
/// keeping high-throughput terminal streaming O(1) per chunk without per-chunk parsing.
final class TerminalTranscriptBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [Data] = []
    private var headIndex = 0
    private var totalBytes = 0
    private let maxBytes = 512_000

    func append(_ raw: String) {
        guard !raw.isEmpty else { return }
        append(Data(raw.utf8))
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if data.count >= maxBytes {
            chunks.removeAll(keepingCapacity: true)
            headIndex = 0
            let tail = Data(data.suffix(maxBytes))
            chunks.append(tail)
            totalBytes = tail.count
            return
        }
        chunks.append(data)
        totalBytes += data.count
        while totalBytes > maxBytes, headIndex < chunks.count {
            totalBytes -= chunks[headIndex].count
            chunks[headIndex] = Data()
            headIndex += 1
        }
        if headIndex > 64, headIndex * 2 >= chunks.count {
            chunks.removeFirst(headIndex)
            headIndex = 0
        }
    }

    func snapshot() -> String {
        let combined: Data = lock.withLock {
            guard totalBytes > 0 else { return Data() }
            var out = Data()
            out.reserveCapacity(totalBytes)
            for idx in headIndex ..< chunks.count {
                out.append(chunks[idx])
            }
            return out
        }
        guard !combined.isEmpty else { return "" }
        return Self.stripANSIBytes(combined)
    }

    private static func stripANSIBytes(_ data: Data) -> String {
        var cleaned = [UInt8]()
        cleaned.reserveCapacity(data.count)
        data.withUnsafeBytes { rawBuf in
            guard let bytes = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuf.count
            var i = 0
            // Skip any orphaned UTF-8 continuation bytes left after ring eviction.
            while i < count, (bytes[i] & 0xC0) == 0x80 {
                i += 1
            }
            while i < count {
                let b = bytes[i]
                if b == 0x1B {
                    let next = i + 1
                    if next < count {
                        let intro = bytes[next]
                        if intro == 0x5B { // '[' CSI sequence: ESC [ ... final byte 0x40-0x7E
                            var j = next + 1
                            while j < count {
                                let c = bytes[j]
                                j += 1
                                if c >= 0x40, c <= 0x7E { break }
                            }
                            i = j
                            continue
                        } else if intro == 0x5D { // ']' OSC sequence: ESC ] ... BEL or ESC \
                            var j = next + 1
                            while j < count {
                                let c = bytes[j]
                                if c == 0x07 {
                                    j += 1
                                    break
                                }
                                if c == 0x1B, j + 1 < count, bytes[j + 1] == 0x5C {
                                    j += 2
                                    break
                                }
                                j += 1
                            }
                            i = j
                            continue
                        }
                    }
                    i = min(count, next + 1)
                    continue
                }
                if b != 0x0D { // Strip CR
                    cleaned.append(b)
                }
                i += 1
            }
        }
        return String(decoding: cleaned, as: UTF8.self)
    }
}

/// Keeps a main-actor object whose teardown must happen on the main actor.
///
/// An SSH worker may drop the last reference to a session, and Ghostty's
/// coordinator tears its surface down from `deinit`; releasing the view on a
/// worker thread traps. The box hands the value back to the main actor first.
private final class MainActorBox<T: AnyObject>: @unchecked Sendable {
    private var value: T?

    init(_ value: T) { self.value = value }

    @MainActor var current: T? { value }

    deinit {
        guard let value else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { _ = value }
        } else {
            nonisolated(unsafe) let handoff = value
            DispatchQueue.main.async {
                MainActor.assumeIsolated { _ = handoff }
            }
        }
    }
}

/// Only the immutable/thread-safe transport objects cross queues. AppKit storage
/// and all Ghostty view operations are explicitly main-actor isolated.
final class TamioTerminalSession: @unchecked Sendable {
    let callbacks: TerminalCallbacks
    let backend: InMemoryTerminalSession
    let output: TerminalOutputBuffer
    let transcript = TerminalTranscriptBuffer()
    let localShell: Bool
    let clipboardNotice = RemoteClipboardNotice()
    #if os(macOS)
        @MainActor private var _suggestionController: CommandSuggestionController?
        @MainActor var suggestionController: CommandSuggestionController {
            if let existing = _suggestionController { return existing }
            let created = CommandSuggestionController()
            _suggestionController = created
            return created
        }
    #endif
    @MainActor private var presentation: MainActorBox<TerminalPresentation>?

    init(localShell: Bool = false) {
        self.localShell = localShell
        let callbacks = TerminalCallbacks()
        self.callbacks = callbacks
        let backend = InMemoryTerminalSession(
            write: { callbacks.receiveInput($0) },
            resize: { callbacks.receiveSize(columns: Int($0.columns), rows: Int($0.rows)) }
        )
        self.backend = backend
        output = TerminalOutputBuffer { backend.receive($0) }
    }

    @MainActor func platformView() -> PlatformTerminalView {
        if let presentation = presentation?.current { return presentation.view }
        let presentation = TerminalPresentation(session: self)
        self.presentation = MainActorBox(presentation)
        return presentation.view
    }

    @MainActor func applyFontSize(preferConfigured: Bool) {
        presentation?.current?.applyFontSize(preferConfigured: preferConfigured)
    }

    @MainActor func setActive(_ active: Bool) {
        let view = platformView()
        view.setSurfaceVisible(active)
        #if os(macOS)
            if active {
                // After SwiftUI has shown the page, so the view is in its window.
                DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
            } else if view.window?.firstResponder === view {
                view.window?.makeFirstResponder(nil)
            }
        #elseif targetEnvironment(macCatalyst)
            if active {
                DispatchQueue.main.async { view.becomeFirstResponder() }
            } else if view.isFirstResponder {
                view.resignFirstResponder()
            }
        #else
            // Taking focus would raise the software keyboard; only let it go.
            if !active, view.isFirstResponder { view.resignFirstResponder() }
        #endif
    }
}

@MainActor
private final class TerminalPresentation: NSObject, TerminalSurfaceTitleDelegate,
    TerminalSurfaceBellDelegate, TerminalSurfaceLifecycleDelegate,
    TerminalSurfaceCloseDelegate, TerminalSurfaceClipboardConfirmationDelegate,
    TerminalSurfaceFontSizeDelegate
{
    let view: PlatformTerminalView
    private let callbacks: TerminalCallbacks
    private let output: TerminalOutputBuffer
    private let clipboardNotice: RemoteClipboardNotice
    private var initialFontPreferenceApplied = false
    private var hasExplicitFontOverride = false
    private var applyingHostFontSize = false
    private var didAttach = false

    /// Reached through the session's `MainActorBox`, so this runs on the main
    /// actor even when an SSH worker released the session's last reference.
    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        clipboardNotice.cancel()
    }

    init(session: TamioTerminalSession) {
        callbacks = session.callbacks
        output = session.output
        clipboardNotice = session.clipboardNotice
        view = PlatformTerminalView(frame: .zero)
        super.init()
        #if os(macOS)
            view.suggestionController = session.suggestionController
            view.sendRawInput = { [weak callbacks = session.callbacks] text in
                callbacks?.receiveInput(Data(text.utf8))
            }
            if !session.localShell {
                view.receiveLocalOutput = { [weak output = session.output] data in
                    output?.write(data)
                }
            }
            view.readViewportTextProvider = { [weak backend = session.backend] in
                backend?.readViewportText()
            }
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(configurationDidApply), name: TamioTerminalConfiguration.didApply, object: nil)
        view.delegate = self
        view.controller = TamioTerminalConfiguration.controller
        let fontSize = Float(Self.surfaceFontSize(TamioTerminalConfiguration.appliedFontSize ?? Double(callbacks.fontSize)))
        if session.localShell {
            // Ghostty runs the user's shell itself, in a pty of its own, and
            // asks to close once it exits (no wait, so that is at once).
            view.configuration = TerminalSurfaceOptions(
                backend: .exec, fontSize: fontSize, workingDirectory: NSHomeDirectory(), waitAfterCommand: false
            )
        } else {
            // Never the .exec backend for a server: SSH remains owned by Tamio.
            view.configuration = TerminalSurfaceOptions(backend: .inMemory(session.backend), fontSize: fontSize)
        }
    }

    func applyFontSize(preferConfigured: Bool) {
        if preferConfigured && initialFontPreferenceApplied { return }
        initialFontPreferenceApplied = true
        if preferConfigured, let configured = TamioTerminalConfiguration.appliedFontSize {
            setSurfaceFontSize(configured)
            return
        }
        hasExplicitFontOverride = !preferConfigured
        // Changing configuration.fontSize would recreate the surface and erase
        // scrollback. A binding action updates the existing surface in place.
        setSurfaceFontSize(Double(callbacks.fontSize))
    }

    private func setSurfaceFontSize(_ points: Double) {
        applyingHostFontSize = true
        defer { applyingHostFontSize = false }
        _ = view.performBindingAction("set_font_size:\(Self.surfaceFontSize(points))")
    }

    /// The size to give the surface for a font size in points. Ghostty's UIKit
    /// surface converts points at 96 dpi, as on iOS; on the Mac, Catalyst
    /// included, a point is 1/72 inch, as the AppKit surface takes it.
    static func surfaceFontSize(_ points: Double) -> Double {
        #if targetEnvironment(macCatalyst)
            points * 72 / 96
        #else
            points
        #endif
    }

    @objc private func configurationDidApply() {
        initialFontPreferenceApplied = true
        applyConfiguredFontSize()
    }

    private func applyConfiguredFontSize() {
        let size = TamioTerminalConfiguration.appliedFontSize ?? Double(callbacks.fontSize)
        setSurfaceFontSize(size)
    }

    func terminalDidAttachSurface(_: TerminalSurface) {
        if !didAttach {
            if hasExplicitFontOverride {
                setSurfaceFontSize(Double(callbacks.fontSize))
            } else {
                applyConfiguredFontSize()
            }
            didAttach = true
        }
        output.setAttached(true)
    }

    func terminalDidChangeFontSize(_ fontSize: Float) {
        guard didAttach, !applyingHostFontSize else { return }
        let points: Double = {
            #if targetEnvironment(macCatalyst)
                Double(fontSize) * 96 / 72
            #else
                Double(fontSize)
            #endif
        }()
        let rounded = Int(points.rounded())
        guard rounded > 0 else { return }
        callbacks.setFontSize(rounded)
        callbacks.receiveFontSize(rounded)
    }

    func terminalDidDetachSurface() { output.setAttached(false) }
    func terminalDidChangeTitle(_ title: String) { callbacks.receiveTitle(title) }
    func terminalDidRingBell() { callbacks.receiveBell() }
    func terminalDidClose(processAlive _: Bool) { callbacks.receiveClose() }

    func terminalDidRequestClipboardConfirmation(_ request: TerminalClipboardConfirmationRequest) {
        switch request.kind {
        case .paste:
            break
        case .osc52Write:
            // A program copying (OSC 52) replaces what the user copied, so it
            // waits for the setting or for Allow Once on the notice.
            if RemoteClipboardPreference.allowsWrite {
                request.respond(allow: true)
            } else {
                clipboardNotice.hold(request)
            }
            return
        case .osc52Read:
            // Never: the clipboard may hold a password copied a moment ago.
            request.respond(allow: false)
            return
        }
        #if os(macOS)
            // Paste protection (Settings › Mouse & Clipboard) found line breaks
            // or control characters the shell would act on at once: ask first.
            let alert = NSAlert()
            alert.messageText = "Paste text that could run commands?"
            alert.informativeText = "It has line breaks or control characters, which a shell runs as soon as they are pasted. This warning is Paste protection under Settings › Mouse & Clipboard."
            alert.addButton(withTitle: "Paste")
            alert.addButton(withTitle: "Cancel")
            alert.accessoryView = Self.pastePreview(request.contents)
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                request.respond(allow: response == .alertFirstButtonReturn)
            }
            if let window = view.window {
                alert.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(alert.runModal())
            }
        #else
            request.respond(allow: true)
        #endif
    }

    #if os(macOS)
        /// The text about to be pasted, in a scrolling box, so what would run
        /// can be read before deciding.
        private static func pastePreview(_ contents: String) -> NSView {
            let frame = NSRect(x: 0, y: 0, width: 440, height: 110)
            let text = NSTextView(frame: frame)
            text.string = String(contents.prefix(4000))
            text.isEditable = false
            text.isSelectable = true
            text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            text.textContainerInset = NSSize(width: 4, height: 6)
            text.autoresizingMask = [.width]
            text.isVerticallyResizable = true
            text.textContainer?.widthTracksTextView = true
            let scroll = NSScrollView(frame: frame)
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            return scroll
        }
    #endif
}
