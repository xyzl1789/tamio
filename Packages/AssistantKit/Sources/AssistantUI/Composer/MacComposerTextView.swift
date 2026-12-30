//
//  MacComposerTextView.swift
//  AssistantUI
//
//  Native AppKit multiline composer editor for macOS:
//  - Respects IME composition (`hasMarkedText()` + `interpretKeyEvents`) so
//    pressing Return during CJK / dead-key composition commits the IME instead
//    of prematurely submitting partial text.
//  - Commits any active marked text before mouse-triggered Send so the full
//    composed sentence is sent and never truncated.
//  - Explicitly clears text, marked text, and IME input context on send so
//    submitted text never lingers in the editor.
//  - Inserts a newline at the insertion point on Command+Return, Shift+Return,
//    Option+Return, and Control+Return (both Return and Keypad Enter).
//  - Auto-sizes smoothly from 1 line up to `maxLines`, then scrolls vertically.
//

#if os(macOS)
    import AppKit
    import AssistantKit
    import SwiftUI

    // MARK: - Key Policy (Testable Pure Logic)

    enum MacComposerReturnAction: Equatable {
        case letIMEHandle
        case insertNewline
        case submit
    }

    enum MacComposerKeyPolicy {
        static let returnKeyCode: UInt16 = 36 // kVK_Return
        static let keypadEnterKeyCode: UInt16 = 76 // kVK_ANSI_KeypadEnter

        static func isReturnKey(_ keyCode: UInt16) -> Bool {
            keyCode == returnKeyCode || keyCode == keypadEnterKeyCode
        }

        static func relevantModifiers(from flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
            flags.intersection([.command, .shift, .option, .control])
        }

        static func actionForReturnKey(
            modifiers: NSEvent.ModifierFlags,
            hasMarkedText: Bool,
            sendBehavior: AssistantComposerSendBehavior = .returnToSend
        ) -> MacComposerReturnAction {
            let mods = relevantModifiers(from: modifiers)
            switch sendBehavior {
            case .returnToSend:
                if mods.contains(.command) {
                    return .insertNewline
                }
                if hasMarkedText {
                    return .letIMEHandle
                }
                if !mods.isEmpty {
                    return .insertNewline
                }
                return .submit
            case .commandReturnToSend:
                if mods.contains(.command) {
                    return .submit
                }
                if hasMarkedText {
                    return .letIMEHandle
                }
                return .insertNewline
            }
        }
    }

    enum MacComposerSyncPolicy {
        static func shouldSyncText(
            conversationChanged: Bool,
            incomingText: String,
            lastSyncedText: String,
            currentEditorText: String,
            hasMarkedText: Bool
        ) -> Bool {
            if conversationChanged {
                return hasMarkedText || currentEditorText != incomingText
            }
            if incomingText == lastSyncedText {
                return false
            }
            if incomingText != currentEditorText {
                // Never clobber an active IME composition during unrelated SwiftUI updates;
                // only force-clear when the draft was explicitly emptied on send.
                return !hasMarkedText || incomingText.isEmpty
            }
            return false
        }
    }

    // MARK: - Imperative Editor Bridge

    @MainActor
    final class MacComposerEditorController {
        private weak var scrollView: MacComposerScrollView?
        private weak var textView: MacComposerNSTextView?
        private weak var coordinator: MacComposerTextView.Coordinator?

        func attach(
            scrollView: MacComposerScrollView,
            textView: MacComposerNSTextView,
            coordinator: MacComposerTextView.Coordinator
        ) {
            self.scrollView = scrollView
            self.textView = textView
            self.coordinator = coordinator
        }

        /// Commits any in-progress IME marked text (preserving visible characters)
        /// and returns the complete current editor text.
        func commitAndReadText() -> String? {
            guard let textView else { return nil }
            if textView.hasMarkedText() {
                coordinator?.performProgrammaticUpdate {
                    textView.commitMarkedTextPreservingString()
                }
            }
            let current = textView.string
            coordinator?.lastSyncedText = current
            return current
        }

        /// Immediately clears editor content, discards any IME session, resets
        /// selection and scroll offset, and shrinks the editor back to one line.
        func clearText() {
            guard let textView, let coordinator else { return }
            coordinator.performProgrammaticUpdate {
                textView.clearAllTextAndIME()
            }
            coordinator.lastSyncedText = ""
            scrollView?.invalidateComposerHeight()
        }

        var hasLiveNonWhitespaceText: Bool {
            guard let textView else { return false }
            return !textView.string.allSatisfy(\.isWhitespace)
        }

        func focus() {
            guard let textView, let window = textView.window else { return }
            if window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
        }
    }

    // MARK: - Native Scroll View Container

    final class MacComposerScrollView: NSScrollView {
        var maxLines: Int = 7 {
            didSet {
                if maxLines != oldValue {
                    invalidateComposerHeight()
                }
            }
        }

        private var lastLayoutWidth: CGFloat = 0
        private var cachedPreferredHeight: CGFloat = 20

        // Scratch TextKit 1 stack used when SwiftUI probes `sizeThatFits` at a width
        // different from the live scroll view, preventing live `textContainer` mutation
        // that otherwise wraps typed text onto hidden lines below a 1-line clip rect.
        private let measureStorage = NSTextStorage()
        private let measureLayoutManager = NSLayoutManager()
        private let measureContainer = NSTextContainer(
            size: NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude)
        )
        private var measureStackConfigured = false

        var composerTextView: MacComposerNSTextView? {
            documentView as? MacComposerNSTextView
        }

        private func ensureMeasureStack() {
            guard !measureStackConfigured else { return }
            measureStackConfigured = true
            measureStorage.addLayoutManager(measureLayoutManager)
            measureLayoutManager.addTextContainer(measureContainer)
        }

        override var acceptsFirstResponder: Bool {
            true
        }

        override func becomeFirstResponder() -> Bool {
            guard let textView = composerTextView, let window else {
                return false
            }
            return window.makeFirstResponder(textView)
        }

        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: cachedPreferredHeight)
        }

        override func layout() {
            super.layout()
            let availableSize = contentSize
            guard availableSize.width > 1, let textView = composerTextView else { return }
            if abs(textView.minSize.height - availableSize.height) > 0.5 {
                textView.minSize = NSSize(width: 0, height: availableSize.height)
            }
            if let textContainer = textView.textContainer,
               abs(textContainer.containerSize.width - availableSize.width) > 0.5
            {
                textContainer.containerSize = NSSize(
                    width: availableSize.width,
                    height: .greatestFiniteMagnitude
                )
            }
            let targetHeight = max(availableSize.height, contentDocumentHeight(forWidth: availableSize.width))
            if abs(textView.frame.width - availableSize.width) > 0.5
                || abs(textView.frame.height - targetHeight) > 0.5
            {
                textView.frame = NSRect(
                    origin: textView.frame.origin,
                    size: NSSize(width: availableSize.width, height: targetHeight)
                )
            }
            if abs(lastLayoutWidth - availableSize.width) > 0.5 {
                lastLayoutWidth = availableSize.width
                invalidateComposerHeight()
            }
        }

        private func contentDocumentHeight(forWidth width: CGFloat) -> CGFloat {
            guard let textView = composerTextView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer
            else {
                return cachedPreferredHeight
            }
            let font = textView.composerFont
            let lineHeight = layoutManager.defaultLineHeight(for: font)
            let verticalInset = textView.textContainerInset.height * 2
            let minHeight = ceil(lineHeight + verticalInset)
            let measureWidth = width > 1 ? width : max(contentSize.width, 120)

            let usedHeight: CGFloat
            if abs(textContainer.containerSize.width - measureWidth) <= 0.5 {
                layoutManager.ensureLayout(for: textContainer)
                usedHeight = layoutManager.usedRect(for: textContainer).height
            } else if let liveStorage = textView.textStorage, liveStorage.length > 0 {
                ensureMeasureStack()
                measureStorage.setAttributedString(liveStorage)
                measureContainer.lineFragmentPadding = textContainer.lineFragmentPadding
                measureContainer.containerSize = NSSize(width: measureWidth, height: .greatestFiniteMagnitude)
                measureLayoutManager.ensureLayout(for: measureContainer)
                usedHeight = measureLayoutManager.usedRect(for: measureContainer).height
            } else {
                return minHeight
            }
            return max(minHeight, ceil(usedHeight + verticalInset))
        }

        func preferredHeight(forWidth width: CGFloat) -> CGFloat {
            guard let textView = composerTextView,
                  let layoutManager = textView.layoutManager
            else {
                return cachedPreferredHeight
            }

            let font = textView.composerFont
            let lineHeight = layoutManager.defaultLineHeight(for: font)
            let verticalInset = textView.textContainerInset.height * 2
            let maxHeight = ceil(lineHeight * CGFloat(max(1, maxLines)) + verticalInset)
            let docHeight = contentDocumentHeight(forWidth: width)
            let clamped = min(maxHeight, docHeight)
            if contentSize.width <= 1 || abs(width - contentSize.width) <= 0.5 {
                cachedPreferredHeight = clamped
            }
            return clamped
        }

        func invalidateComposerHeight(force: Bool = false) {
            let previousHeight = cachedPreferredHeight
            let width = contentSize.width > 1 ? contentSize.width : bounds.width
            let nextHeight = preferredHeight(forWidth: width)
            cachedPreferredHeight = nextHeight
            if force || abs(nextHeight - previousHeight) > 0.5 {
                needsLayout = true
                invalidateIntrinsicContentSize()
            }
        }
    }

    // MARK: - Native NSTextView Subclass

    final class MacComposerNSTextView: NSTextView {
        var placeholder: String = "" {
            didSet {
                if placeholder != oldValue {
                    setAccessibilityPlaceholderValue(placeholder)
                    needsDisplay = true
                }
            }
        }

        var composerFont: NSFont = .preferredFont(forTextStyle: .body) {
            didSet {
                if composerFont != oldValue {
                    font = composerFont
                    applyComposerTypingAttributes()
                    needsDisplay = true
                }
            }
        }

        var sendBehavior: AssistantComposerSendBehavior = .returnToSend
        var pasteLargeTextAsAttachment: Bool = true
        var largeTextPasteThreshold: Int = 1000

        var onFocusChanged: ((Bool) -> Void)?
        var onMarkedTextChanged: (() -> Void)?
        var onSubmit: (() -> Void)?
        var onPasteImageData: ((Data) -> Void)?
        var onPasteFileURLs: (([URL]) -> Void)?
        var onPasteLargeText: ((String) -> Void)?

        /// Guards against quirky third-party IMEs that clear marked text and still
        /// invoke `insertNewline:` within the same `keyDown` event.
        private(set) var suppressSubmitDuringKeyDown = false
        private(set) var activeKeyDownModifiers: NSEvent.ModifierFlags?

        static func makeEditor() -> MacComposerNSTextView {
            // Explicit TextKit 1 storage/layoutManager gives deterministic `usedRect`
            // sizing (including trailing newlines and marked text) without TextKit 2
            // fallback warnings on macOS 14+.
            let textStorage = NSTextStorage()
            let layoutManager = NSLayoutManager()
            textStorage.addLayoutManager(layoutManager)
            let textContainer = NSTextContainer(
                size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            )
            textContainer.widthTracksTextView = true
            textContainer.lineFragmentPadding = 2
            layoutManager.addTextContainer(textContainer)

            let view = MacComposerNSTextView(frame: .zero, textContainer: textContainer)
            view.configureDefaults()
            return view
        }

        private func configureDefaults() {
            isEditable = true
            isSelectable = true
            isRichText = false
            importsGraphics = false
            allowsUndo = true
            usesFindBar = false
            drawsBackground = false
            focusRingType = .none
            isVerticallyResizable = true
            isHorizontallyResizable = false
            autoresizingMask = [.width]
            minSize = NSSize(width: 0, height: 0)
            maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textContainerInset = NSSize(width: 0, height: 1)

            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
            isAutomaticTextReplacementEnabled = true

            font = composerFont
            textColor = .labelColor
            applyComposerTypingAttributes()

            // Let file and image drag-and-drop pass through to UnifiedComposerView's `.onDrop`.
            unregisterDraggedTypes()
        }

        func applyComposerTypingAttributes() {
            typingAttributes = [
                .font: composerFont,
                .foregroundColor: NSColor.labelColor,
            ]
        }

        /// Commits active IME marked text into normal text storage while preserving
        /// the displayed characters, then ends the IME session cleanly.
        func commitMarkedTextPreservingString() {
            guard hasMarkedText() else { return }
            let snapshot = string
            let marked = markedRange()
            let caretAfterMarked = marked.location != NSNotFound
                ? marked.location + marked.length
                : (snapshot as NSString).length
            unmarkText()
            inputContext?.discardMarkedText()
            if string != snapshot {
                string = snapshot
                let clamped = min(caretAfterMarked, (snapshot as NSString).length)
                setSelectedRange(NSRange(location: clamped, length: 0))
            }
            applyComposerTypingAttributes()
            needsDisplay = true
        }

        /// Clears text, marked range, and IME state without leaving ghost characters.
        func clearAllTextAndIME() {
            if hasMarkedText() {
                unmarkText()
            }
            inputContext?.discardMarkedText()
            string = ""
            setSelectedRange(NSRange(location: 0, length: 0))
            applyComposerTypingAttributes()
            scrollRangeToVisible(NSRange(location: 0, length: 0))
            needsDisplay = true
        }

        func insertNewlineAtSelection() {
            if hasMarkedText() {
                commitMarkedTextPreservingString()
            }
            insertNewlineIgnoringFieldEditor(nil)
            scrollRangeToVisible(selectedRange())
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // Only intercept Command+Return when this editor is actively focused.
            if event.type == .keyDown,
               window?.firstResponder === self,
               MacComposerKeyPolicy.isReturnKey(event.keyCode)
            {
                let mods = MacComposerKeyPolicy.relevantModifiers(from: event.modifierFlags)
                if mods.contains(.command) {
                    switch sendBehavior {
                    case .returnToSend:
                        insertNewlineAtSelection()
                    case .commandReturnToSend:
                        if hasMarkedText() {
                            commitMarkedTextPreservingString()
                        }
                        onSubmit?()
                    }
                    return true
                }
            }
            return super.performKeyEquivalent(with: event)
        }

        override func keyDown(with event: NSEvent) {
            activeKeyDownModifiers = event.modifierFlags
            defer { activeKeyDownModifiers = nil }

            if MacComposerKeyPolicy.isReturnKey(event.keyCode) {
                let hadMarked = hasMarkedText()
                let action = MacComposerKeyPolicy.actionForReturnKey(
                    modifiers: event.modifierFlags,
                    hasMarkedText: hadMarked,
                    sendBehavior: sendBehavior
                )
                switch action {
                case .insertNewline:
                    insertNewlineAtSelection()
                    return
                case .letIMEHandle:
                    suppressSubmitDuringKeyDown = true
                    defer { suppressSubmitDuringKeyDown = false }
                    super.keyDown(with: event)
                    return
                case .submit:
                    if MacComposerKeyPolicy.relevantModifiers(from: event.modifierFlags).contains(.command) {
                        if hasMarkedText() {
                            commitMarkedTextPreservingString()
                        }
                        onSubmit?()
                        return
                    }
                    // Route through `super.keyDown` -> `interpretKeyEvents` first so
                    // any active IME (including popup-only third-party IMEs) gets the
                    // Return key. Only if no IME consumes it will `doCommandBy:` fire
                    // `insertNewline:` and trigger `onSubmit`.
                    suppressSubmitDuringKeyDown = false
                    super.keyDown(with: event)
                    return
                }
            }
            super.keyDown(with: event)
        }

        override func paste(_ sender: Any?) {
            if handleAttachmentPaste(from: .general, forceAsAttachment: false) {
                return
            }
            super.paste(sender)
        }

        /// Inspects `pasteboard` for file URLs, image data, or large text. Returns true when handled.
        @discardableResult
        func handleAttachmentPaste(from pasteboard: NSPasteboard, forceAsAttachment: Bool) -> Bool {
            if let onPasteFileURLs,
               let urls = pasteboard.readObjects(
                   forClasses: [NSURL.self],
                   options: [.urlReadingFileURLsOnly: true]
               ) as? [URL],
               !urls.isEmpty
            {
                onPasteFileURLs(urls)
                return true
            }

            if let onPasteImageData {
                if let png = pasteboard.data(forType: .png), !png.isEmpty {
                    onPasteImageData(png)
                    return true
                }
                if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty {
                    onPasteImageData(tiff)
                    return true
                }
                if let image = NSImage(pasteboard: pasteboard),
                   let tiff = image.tiffRepresentation,
                   !tiff.isEmpty
                {
                    onPasteImageData(tiff)
                    return true
                }
            }

            if let onPasteLargeText,
               let string = pasteboard.string(forType: .string),
               !string.isEmpty
            {
                let exceedsThreshold = pasteLargeTextAsAttachment && string.count >= max(128, largeTextPasteThreshold)
                if forceAsAttachment || exceedsThreshold {
                    onPasteLargeText(string)
                    return true
                }
            }
            return false
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = super.menu(for: event) ?? NSMenu()
            let pb = NSPasteboard.general
            let hasText = pb.availableType(from: [.string]) != nil
            let hasFileOrImage = pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                || pb.availableType(from: [.png, .tiff]) != nil

            menu.addItem(.separator())

            let pasteAttachmentItem = NSMenuItem(
                title: String(localized: "Paste as Attachment", bundle: .module),
                action: #selector(pasteAsAttachmentAction(_:)),
                keyEquivalent: ""
            )
            pasteAttachmentItem.target = self
            pasteAttachmentItem.isEnabled = hasText || hasFileOrImage
            menu.addItem(pasteAttachmentItem)

            if hasText {
                let pastePlainItem = NSMenuItem(
                    title: String(localized: "Paste as Plain Text", bundle: .module),
                    action: #selector(pasteAsPlainTextDirectlyAction(_:)),
                    keyEquivalent: ""
                )
                pastePlainItem.target = self
                menu.addItem(pastePlainItem)
            }

            return menu
        }

        @objc private func pasteAsAttachmentAction(_: Any?) {
            _ = handleAttachmentPaste(from: .general, forceAsAttachment: true)
        }

        @objc private func pasteAsPlainTextDirectlyAction(_: Any?) {
            guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
            insertText(text, replacementRange: selectedRange())
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            needsDisplay = true
            onMarkedTextChanged?()
        }

        override func unmarkText() {
            super.unmarkText()
            needsDisplay = true
            onMarkedTextChanged?()
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted {
                onFocusChanged?(true)
            }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned {
                onFocusChanged?(false)
            }
            return resigned
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if string.isEmpty, !hasMarkedText(), !placeholder.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: composerFont,
                    .foregroundColor: NSColor.placeholderTextColor,
                ]
                let padding = textContainer?.lineFragmentPadding ?? 0
                let origin = textContainerOrigin
                let rect = NSRect(
                    x: origin.x + padding,
                    y: origin.y,
                    width: max(0, bounds.width - origin.x - padding * 2),
                    height: max(0, bounds.height - origin.y)
                )
                (placeholder as NSString).draw(in: rect, withAttributes: attrs)
            }
        }
    }

    // MARK: - SwiftUI Representable

    struct MacComposerTextView: NSViewRepresentable {
        @Binding var text: String
        let placeholder: String
        let compact: Bool
        let maxLines: Int
        let accentColor: Color
        let conversationID: UUID
        let requestedFocus: Bool
        let sendBehavior: AssistantComposerSendBehavior
        let pasteLargeTextAsAttachment: Bool
        let largeTextPasteThreshold: Int
        let controller: MacComposerEditorController
        let onFocusChanged: (Bool) -> Void
        let onHasLiveTextChanged: (Bool) -> Void
        let onPasteImageData: (Data) -> Void
        let onPasteFileURLs: ([URL]) -> Void
        let onPasteLargeText: (String) -> Void
        let onSubmit: () -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator(parent: self)
        }

        func makeNSView(context: Context) -> MacComposerScrollView {
            let scrollView = MacComposerScrollView()
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.focusRingType = .none
            scrollView.hasHorizontalScroller = false
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.scrollerStyle = .overlay
            scrollView.maxLines = maxLines

            let textView = MacComposerNSTextView.makeEditor()
            textView.delegate = context.coordinator
            textView.placeholder = placeholder
            textView.composerFont = editorFont
            textView.insertionPointColor = NSColor(accentColor)
            textView.sendBehavior = sendBehavior
            textView.pasteLargeTextAsAttachment = pasteLargeTextAsAttachment
            textView.largeTextPasteThreshold = largeTextPasteThreshold

            context.coordinator.scrollView = scrollView
            context.coordinator.textView = textView
            context.coordinator.lastSyncedText = text
            context.coordinator.lastWasEmpty = text.isEmpty
            context.coordinator.lastConversationID = conversationID
            context.coordinator.lastRequestedFocus = requestedFocus
            context.coordinator.lastCompact = compact
            context.coordinator.lastAccentColor = accentColor

            textView.onFocusChanged = { [weak coordinator = context.coordinator] focused in
                coordinator?.handleFocusChanged(focused)
            }
            textView.onMarkedTextChanged = { [weak coordinator = context.coordinator] in
                coordinator?.handleMarkedTextChanged()
            }
            textView.onSubmit = { [weak coordinator = context.coordinator] in
                coordinator?.handleSubmit()
            }
            textView.onPasteImageData = { [weak coordinator = context.coordinator] data in
                coordinator?.parent.onPasteImageData(data)
            }
            textView.onPasteFileURLs = { [weak coordinator = context.coordinator] urls in
                coordinator?.parent.onPasteFileURLs(urls)
            }
            textView.onPasteLargeText = { [weak coordinator = context.coordinator] pasted in
                coordinator?.parent.onPasteLargeText(pasted)
            }

            if !text.isEmpty {
                context.coordinator.performProgrammaticUpdate {
                    textView.string = text
                    textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                    textView.applyComposerTypingAttributes()
                }
            }

            scrollView.documentView = textView
            controller.attach(scrollView: scrollView, textView: textView, coordinator: context.coordinator)
            scrollView.invalidateComposerHeight(force: true)

            if requestedFocus {
                DispatchQueue.main.async { [weak scrollView, weak textView] in
                    guard let scrollView, let textView, let window = scrollView.window else { return }
                    if window.firstResponder !== textView {
                        window.makeFirstResponder(textView)
                    }
                }
            }

            return scrollView
        }

        func updateNSView(_ scrollView: MacComposerScrollView, context: Context) {
            let coordinator = context.coordinator
            coordinator.parent = self
            coordinator.isUpdatingNSView = true
            defer { coordinator.isUpdatingNSView = false }

            scrollView.maxLines = maxLines
            guard let textView = scrollView.composerTextView else { return }
            controller.attach(scrollView: scrollView, textView: textView, coordinator: coordinator)

            textView.placeholder = placeholder
            if coordinator.lastCompact != compact {
                coordinator.lastCompact = compact
                let nextFont = editorFont
                if textView.composerFont != nextFont {
                    textView.composerFont = nextFont
                    scrollView.invalidateComposerHeight(force: true)
                }
            }
            if coordinator.lastAccentColor != accentColor {
                coordinator.lastAccentColor = accentColor
                textView.insertionPointColor = NSColor(accentColor)
            }
            textView.sendBehavior = sendBehavior
            textView.pasteLargeTextAsAttachment = pasteLargeTextAsAttachment
            textView.largeTextPasteThreshold = largeTextPasteThreshold

            let conversationChanged = coordinator.lastConversationID != conversationID
            if conversationChanged {
                coordinator.lastConversationID = conversationID
            }

            let needsTextSync = MacComposerSyncPolicy.shouldSyncText(
                conversationChanged: conversationChanged,
                incomingText: text,
                lastSyncedText: coordinator.lastSyncedText,
                currentEditorText: textView.string,
                hasMarkedText: textView.hasMarkedText()
            )

            if needsTextSync {
                coordinator.performProgrammaticUpdate {
                    if text.isEmpty {
                        textView.clearAllTextAndIME()
                    } else {
                        if textView.hasMarkedText() {
                            textView.unmarkText()
                            textView.inputContext?.discardMarkedText()
                        }
                        textView.string = text
                        let end = (text as NSString).length
                        textView.setSelectedRange(NSRange(location: end, length: 0))
                        textView.applyComposerTypingAttributes()
                        textView.scrollRangeToVisible(NSRange(location: end, length: 0))
                        textView.needsDisplay = true
                    }
                }
                coordinator.lastWasEmpty = text.isEmpty
                scrollView.invalidateComposerHeight(force: true)
            }
            if needsTextSync || !textView.hasMarkedText() {
                coordinator.lastSyncedText = text
            }

            if requestedFocus != coordinator.lastRequestedFocus {
                coordinator.lastRequestedFocus = requestedFocus
                if requestedFocus {
                    DispatchQueue.main.async { [weak scrollView, weak textView] in
                        guard let scrollView, let textView, let window = scrollView.window else { return }
                        if window.firstResponder !== textView {
                            window.makeFirstResponder(textView)
                        }
                    }
                }
            }
        }

        func sizeThatFits(
            _ proposal: ProposedViewSize,
            nsView: MacComposerScrollView,
            context _: Context
        ) -> CGSize? {
            let liveWidth = nsView.contentSize.width > 1 ? nsView.contentSize.width : nsView.bounds.width
            let fallbackWidth = liveWidth > 1 ? liveWidth : 240
            let measureWidth: CGFloat = if let w = proposal.width, w.isFinite, w > 1 {
                w
            } else {
                fallbackWidth
            }
            let height = nsView.preferredHeight(forWidth: measureWidth)
            let finalWidth: CGFloat = if let w = proposal.width {
                w.isFinite ? w : fallbackWidth
            } else {
                fallbackWidth
            }
            return CGSize(width: finalWidth, height: height)
        }

        private var editorFont: NSFont {
            NSFont.preferredFont(forTextStyle: compact ? .subheadline : .body)
        }

        // MARK: - Coordinator

        @MainActor
        final class Coordinator: NSObject, NSTextViewDelegate {
            var parent: MacComposerTextView
            weak var scrollView: MacComposerScrollView?
            weak var textView: MacComposerNSTextView?

            var lastSyncedText: String = ""
            var lastWasEmpty: Bool = true
            var lastConversationID: UUID?
            var lastRequestedFocus: Bool = false
            var lastCompact: Bool?
            var lastAccentColor: Color?
            var isUpdatingNSView = false
            private var isProgrammaticUpdate = false

            init(parent: MacComposerTextView) {
                self.parent = parent
            }

            func performProgrammaticUpdate(_ work: () -> Void) {
                let previous = isProgrammaticUpdate
                isProgrammaticUpdate = true
                defer { isProgrammaticUpdate = previous }
                work()
            }

            func textDidChange(_ notification: Notification) {
                guard !isProgrammaticUpdate, !isUpdatingNSView,
                      let textView = notification.object as? MacComposerNSTextView
                else { return }

                let current = textView.string
                lastSyncedText = current
                if parent.text != current {
                    parent.text = current
                }
                let hasLive = !current.allSatisfy(\.isWhitespace)
                parent.onHasLiveTextChanged(hasLive)
                let isEmptyNow = current.isEmpty
                if isEmptyNow != lastWasEmpty {
                    lastWasEmpty = isEmptyNow
                    textView.needsDisplay = true
                }
                scrollView?.invalidateComposerHeight()
                textView.scrollRangeToVisible(textView.selectedRange())
            }

            func handleMarkedTextChanged() {
                guard !isProgrammaticUpdate, !isUpdatingNSView, let textView else { return }
                let current = textView.string
                let hasLive = !current.allSatisfy(\.isWhitespace)
                parent.onHasLiveTextChanged(hasLive)
                scrollView?.invalidateComposerHeight()
                textView.scrollRangeToVisible(textView.selectedRange())
            }

            func handleFocusChanged(_ focused: Bool) {
                // Defer state propagation to avoid mutating SwiftUI state during view updates.
                DispatchQueue.main.async { [weak self] in
                    guard let self, let textView else { return }
                    let actuallyFocused = (textView.window?.firstResponder === textView)
                    guard actuallyFocused == focused else { return }
                    lastRequestedFocus = focused
                    parent.onFocusChanged(focused)
                }
            }

            func handleSubmit() {
                parent.onSubmit()
            }

            func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                guard let composerView = textView as? MacComposerNSTextView else {
                    return false
                }

                if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                    if composerView.suppressSubmitDuringKeyDown || composerView.hasMarkedText() {
                        return true
                    }
                    let flags = composerView.activeKeyDownModifiers ?? NSApp?.currentEvent?.modifierFlags ?? []
                    let action = MacComposerKeyPolicy.actionForReturnKey(
                        modifiers: flags,
                        hasMarkedText: false,
                        sendBehavior: composerView.sendBehavior
                    )
                    switch action {
                    case .submit:
                        parent.onSubmit()
                        return true
                    case .insertNewline:
                        composerView.insertNewlineAtSelection()
                        return true
                    case .letIMEHandle:
                        return true
                    }
                }

                if commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                    return false
                }

                return false
            }
        }
    }
#endif
