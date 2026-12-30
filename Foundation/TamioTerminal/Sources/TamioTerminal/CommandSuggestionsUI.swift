//
//  CommandSuggestionsUI.swift
//  TamioTerminal
//
//  Shared terminal encoding/menu types plus pure AppKit WindTerm-style
//  command history suggestion popup and ghost-text preview for macOS.
//

import Foundation

/// Supported interactive SSH stream text encodings selectable from the
/// terminal context menu (issue #8).
public enum TerminalTextEncoding: String, CaseIterable, Sendable {
    case utf8 = "utf-8"
    case gb18030 = "gb18030"
    case big5 = "big5"
    case shiftJIS = "shift-jis"
    case isoLatin1 = "iso-8859-1"

    public var displayName: String {
        switch self {
        case .utf8: "UTF-8"
        case .gb18030: "GB18030 (GBK)"
        case .big5: "Big5"
        case .shiftJIS: "Shift-JIS"
        case .isoLatin1: "ISO-8859-1"
        }
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8:
            return .utf8
        case .gb18030:
            let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String.Encoding(rawValue: cf)
        case .big5:
            let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
            return String.Encoding(rawValue: cf)
        case .shiftJIS:
            return .shiftJIS
        case .isoLatin1:
            return .isoLatin1
        }
    }

    public static func from(_ encoding: String.Encoding) -> TerminalTextEncoding {
        allCases.first { $0.stringEncoding == encoding } ?? .utf8
    }
}

/// Lightweight command suggestion item passed into `TamioTerminal` without
/// coupling `TamioTerminal` to `TamioModule`.
public struct TerminalCommandSuggestion: Equatable, Sendable {
    public enum Kind: String, Sendable, Equatable {
        case history
        case directory
        case file
    }

    public let command: String
    public let count: Int
    public let isPrefix: Bool
    public let matchedIndices: [Int]
    public let kind: Kind

    public init(
        command: String,
        count: Int,
        isPrefix: Bool,
        matchedIndices: [Int],
        kind: Kind = .history
    ) {
        self.command = command
        self.count = count
        self.isPrefix = isPrefix
        self.matchedIndices = matchedIndices
        self.kind = kind
    }
}

#if os(macOS)
    import AppKit
    import TamioDesign

    /// Session callbacks powering the enhanced macOS terminal right-click menu.
    @MainActor
    public final class TerminalContextMenuActions {
        public var isConnected: () -> Bool = { true }
        public var canReconnect: () -> Bool = { false }
        public var allowsEncodingSwitch: () -> Bool = { false }
        public var currentEncoding: () -> TerminalTextEncoding = { .utf8 }
        public var onSelectEncoding: (TerminalTextEncoding) -> Void = { _ in }
        public var onReconnect: () -> Void = {}
        public var onSearch: () -> Void = {}
        public var allowsSessionLogging: () -> Bool = { false }
        public var isLoggingSession: () -> Bool = { false }
        public var currentLogPath: () -> String? = { nil }
        public var onToggleSessionLog: () -> Void = {}
        public var onRevealLogFolder: () -> Void = {}
        public var onCopyLogPath: () -> Void = {}
        public var allowsSyntaxHighlight: () -> Bool = { false }
        public var isSyntaxHighlighting: () -> Bool = { false }
        public var onToggleSyntaxHighlight: () -> Void = {}

        public init() {}
    }

    @MainActor
    final class CommandSuggestionController {
        var onAccept: ((TerminalCommandSuggestion, String) -> Void)?
        /// Fired with `itemsChanged == true` when query/items change, or `false`
        /// when only the highlighted row changes (Up/Down arrow navigation).
        var onStateChange: ((_ itemsChanged: Bool) -> Void)?

        private(set) var query: String = ""
        private(set) var items: [TerminalCommandSuggestion] = []
        private(set) var selectedIndex: Int = 0
        private(set) var previousSelectedIndex: Int = 0
        private(set) var userMovedSelection: Bool = false
        private var dismissedQuery: String?

        var isVisible: Bool {
            !query.isEmpty && !items.isEmpty && dismissedQuery != query
        }

        var selectedItem: TerminalCommandSuggestion? {
            guard isVisible, items.indices.contains(selectedIndex) else { return nil }
            return items[selectedIndex]
        }

        func update(query: String, items: [TerminalCommandSuggestion]) {
            let wasVisible = isVisible
            let prevQuery = self.query
            let prevItems = self.items
            let prevSel = selectedIndex

            if query != dismissedQuery, !query.isEmpty {
                dismissedQuery = nil
            }
            if query != self.query {
                selectedIndex = 0
                userMovedSelection = false
            }
            self.query = query
            self.items = items
            if selectedIndex >= items.count {
                selectedIndex = max(0, items.count - 1)
            }
            previousSelectedIndex = prevSel

            // Skip redundant redraws when nothing visible actually changed.
            let nowVisible = isVisible
            if !wasVisible && !nowVisible { return }
            if wasVisible == nowVisible && prevQuery == query && prevItems == items && prevSel == selectedIndex { return }
            onStateChange?(prevItems != items || wasVisible != nowVisible)
        }

        func moveSelection(delta: Int) {
            guard isVisible, items.count > 1 else { return }
            previousSelectedIndex = selectedIndex
            let count = items.count
            selectedIndex = (selectedIndex + delta + count) % count
            userMovedSelection = true
            onStateChange?(false)
        }

        func dismiss() {
            let wasVisible = isVisible
            dismissedQuery = query
            userMovedSelection = false
            if wasVisible {
                onStateChange?(true)
            }
        }

        @discardableResult
        func acceptSelected() -> Bool {
            guard let item = selectedItem else { return false }
            let q = query
            items = []
            query = ""
            selectedIndex = 0
            previousSelectedIndex = 0
            userMovedSelection = false
            dismissedQuery = nil
            onStateChange?(true)
            onAccept?(item, q)
            return true
        }

        func accept(at index: Int) {
            guard items.indices.contains(index) else { return }
            selectedIndex = index
            acceptSelected()
        }
    }

    /// Lightweight layered AppKit popover using pooled frame-laid-out rows to
    /// eliminate Auto Layout thrash and live `NSVisualEffectView` backdrop blur
    /// stalls when typing over a Metal-backed Ghostty terminal.
    @MainActor
    final class CommandSuggestionPopupNSView: NSView {
        private static let maxPoolSize = 8
        private static let rowHeight: CGFloat = 25
        private static let rowSpacing: CGFloat = 1
        private static let outerPad: CGFloat = 4
        private static let minWidth: CGFloat = 260
        private static let maxWidth: CGFloat = 520

        var onReload: ((_ itemsChanged: Bool) -> Void)?
        private(set) var preferredSize: CGSize = .init(width: minWidth, height: 0)

        private let controller: CommandSuggestionController
        private var rowPool: [SuggestionRowNSView] = []
        private var visibleCount = 0
        private var isDarkSurface = true

        init(controller: CommandSuggestionController) {
            self.controller = controller
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 10
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 0.85
            layer?.masksToBounds = false
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOffset = CGSize(width: 0, height: -4)
            layer?.shadowRadius = 12
            isHidden = true

            // Pre-allocate pooled rows once; never destroy/recreate while typing.
            rowPool.reserveCapacity(Self.maxPoolSize)
            for idx in 0 ..< Self.maxPoolSize {
                let row = SuggestionRowNSView { [weak self] in
                    self?.controller.accept(at: idx)
                }
                row.isHidden = true
                addSubview(row)
                rowPool.append(row)
            }

            controller.onStateChange = { [weak self] itemsChanged in
                self?.reload(itemsChanged: itemsChanged)
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleTerminalAppearanceChange),
                name: TamioTerminalAppearance.didChangeNotification,
                object: nil
            )
            updateColors()
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
            if controller.isVisible {
                reload(itemsChanged: true)
            }
        }

        @objc private func handleTerminalAppearanceChange() {
            updateColors()
            if controller.isVisible {
                reload(itemsChanged: true)
            }
        }

        private func updateColors() {
            let systemDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let darkSurface = TamioTerminalAppearance.isDark(dark: systemDark)
            isDarkSurface = darkSurface
            let palette = CommandSuggestionPalette.resolve(dark: darkSurface)
            layer?.backgroundColor = palette.popupBackground.cgColor
            layer?.borderColor = palette.popupBorder.cgColor
            layer?.shadowOpacity = palette.shadowOpacity
            for row in rowPool {
                row.applyPalette(palette)
            }
        }

        func reload(itemsChanged: Bool) {
            guard controller.isVisible, controller.selectedItem != nil else {
                visibleCount = 0
                isHidden = true
                onReload?(true)
                return
            }
            let palette = CommandSuggestionPalette.resolve(dark: isDarkSurface)
            isHidden = false

            if !itemsChanged && visibleCount == min(controller.items.count, Self.maxPoolSize) {
                let oldIdx = controller.previousSelectedIndex
                let newIdx = controller.selectedIndex
                if oldIdx != newIdx {
                    if rowPool.indices.contains(oldIdx), controller.items.indices.contains(oldIdx) {
                        rowPool[oldIdx].setSelected(false, item: controller.items[oldIdx], palette: palette)
                    }
                    if rowPool.indices.contains(newIdx), controller.items.indices.contains(newIdx) {
                        rowPool[newIdx].setSelected(true, item: controller.items[newIdx], palette: palette)
                    }
                }
                onReload?(false)
                return
            }

            let count = min(controller.items.count, Self.maxPoolSize)
            visibleCount = count
            var widest: CGFloat = Self.minWidth
            for idx in 0 ..< Self.maxPoolSize {
                let row = rowPool[idx]
                if idx < count {
                    let item = controller.items[idx]
                    let isSel = idx == controller.selectedIndex
                    let w = row.configure(item: item, selected: isSel, palette: palette)
                    if w > widest { widest = w }
                    row.isHidden = false
                } else {
                    row.setHovered(false, palette: palette)
                    row.isHidden = true
                }
            }

            let popW = min(Self.maxWidth, max(Self.minWidth, ceil(widest)))
            let popH = Self.outerPad * 2 + CGFloat(count) * Self.rowHeight + CGFloat(max(0, count - 1)) * Self.rowSpacing
            preferredSize = CGSize(width: popW, height: popH)
            layoutRows(width: popW, height: popH)
            onReload?(true)
        }

        private func layoutRows(width: CGFloat, height: CGFloat) {
            let rowW = max(0, width - Self.outerPad * 2)
            for idx in 0 ..< visibleCount {
                let y = height - Self.outerPad - CGFloat(idx + 1) * Self.rowHeight - CGFloat(idx) * Self.rowSpacing
                rowPool[idx].frame = NSRect(x: Self.outerPad, y: y, width: rowW, height: Self.rowHeight)
            }
        }
    }

    /// Explicit sRGB palette keyed on the active terminal canvas luminance so
    /// dark terminal themes keep crisp contrast even under macOS Light Mode.
    struct CommandSuggestionPalette {
        let popupBackground: NSColor
        let popupBorder: NSColor
        let shadowOpacity: Float
        let rowText: NSColor
        let rowTextSelected: NSColor
        let matchHighlight: NSColor
        let marker: NSColor
        let markerSelected: NSColor
        let count: NSColor
        let countSelected: NSColor
        let selectedFill: NSColor
        let selectedBorder: NSColor
        let hoverFill: NSColor
        let inlineGhostText: NSColor

        static func resolve(dark: Bool) -> CommandSuggestionPalette {
            if dark {
                return CommandSuggestionPalette(
                    popupBackground: NSColor(srgbRed: 0.175, green: 0.185, blue: 0.215, alpha: 0.98),
                    popupBorder: NSColor.white.withAlphaComponent(0.20),
                    shadowOpacity: 0.50,
                    rowText: NSColor(srgbRed: 0.93, green: 0.94, blue: 0.97, alpha: 1.0),
                    rowTextSelected: NSColor.white,
                    matchHighlight: NSColor(srgbRed: 0.65, green: 0.64, blue: 1.0, alpha: 1.0),
                    marker: NSColor.white.withAlphaComponent(0.45),
                    markerSelected: NSColor(srgbRed: 0.72, green: 0.71, blue: 1.0, alpha: 1.0),
                    count: NSColor.white.withAlphaComponent(0.58),
                    countSelected: NSColor(srgbRed: 0.80, green: 0.79, blue: 1.0, alpha: 0.95),
                    selectedFill: NSColor(srgbRed: 0.45, green: 0.44, blue: 0.98, alpha: 0.34),
                    selectedBorder: NSColor(srgbRed: 0.65, green: 0.64, blue: 1.0, alpha: 0.45),
                    hoverFill: NSColor.white.withAlphaComponent(0.08),
                    inlineGhostText: NSColor(srgbRed: 0.74, green: 0.78, blue: 0.88, alpha: 0.62)
                )
            }
            return CommandSuggestionPalette(
                popupBackground: NSColor(srgbRed: 0.985, green: 0.987, blue: 0.995, alpha: 0.98),
                popupBorder: NSColor.black.withAlphaComponent(0.14),
                shadowOpacity: 0.16,
                rowText: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.17, alpha: 1.0),
                rowTextSelected: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.12, alpha: 1.0),
                matchHighlight: NSColor(srgbRed: 0.25, green: 0.24, blue: 0.78, alpha: 1.0),
                marker: NSColor.black.withAlphaComponent(0.35),
                markerSelected: NSColor(srgbRed: 0.25, green: 0.24, blue: 0.78, alpha: 1.0),
                count: NSColor.black.withAlphaComponent(0.50),
                countSelected: NSColor(srgbRed: 0.25, green: 0.24, blue: 0.78, alpha: 0.88),
                selectedFill: NSColor(srgbRed: 0.29, green: 0.29, blue: 0.78, alpha: 0.15),
                selectedBorder: NSColor(srgbRed: 0.29, green: 0.29, blue: 0.78, alpha: 0.30),
                hoverFill: NSColor.black.withAlphaComponent(0.05),
                inlineGhostText: NSColor(srgbRed: 0.30, green: 0.33, blue: 0.42, alpha: 0.58)
            )
        }
    }

    @MainActor
    private final class SuggestionRowNSView: NSView {
        private static let rowFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        private static let rowFontSelected = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        private static let rowFontBold = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)

        private let onClick: () -> Void
        private let marker = SuggestionRowNSView.makeStaticLabel()
        private let cmdLabel = SuggestionRowNSView.makeStaticLabel()
        private let countLabel = SuggestionRowNSView.makeStaticLabel()
        private var currentItem: TerminalCommandSuggestion?
        private var currentSelected = false
        private var isHovered = false
        private var currentPalette = CommandSuggestionPalette.resolve(dark: true)
        private var hoverTrackingArea: NSTrackingArea?
        private var cachedCountWidth: CGFloat = 0

        private static func makeStaticLabel() -> NSTextField {
            let tf = NSTextField(frame: .zero)
            tf.translatesAutoresizingMaskIntoConstraints = true
            tf.isBezeled = false
            tf.isBordered = false
            tf.drawsBackground = false
            tf.isEditable = false
            tf.isSelectable = false
            tf.maximumNumberOfLines = 1
            tf.usesSingleLineMode = true
            tf.preferredMaxLayoutWidth = 0
            return tf
        }

        init(onClick: @escaping () -> Void) {
            self.onClick = onClick
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = true
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.cornerCurve = .continuous

            marker.font = Self.rowFontBold
            cmdLabel.lineBreakMode = .byTruncatingMiddle
            countLabel.font = Self.countFont

            addSubview(marker)
            addSubview(cmdLabel)
            addSubview(countLabel)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = hoverTrackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverTrackingArea = area
        }

        override func mouseEntered(with _: NSEvent) {
            setHovered(true, palette: currentPalette)
        }

        override func mouseExited(with _: NSEvent) {
            setHovered(false, palette: currentPalette)
        }

        override func layout() {
            super.layout()
            let h = bounds.height
            let markerW: CGFloat = 11
            let countW: CGFloat = countLabel.isHidden ? 0 : cachedCountWidth + 6
            let labelX: CGFloat = 8 + markerW + 5
            let labelW = max(20, bounds.width - labelX - 8 - countW)
            marker.frame = NSRect(x: 8, y: (h - 16) * 0.5, width: markerW, height: 16)
            cmdLabel.frame = NSRect(x: labelX, y: (h - 16) * 0.5, width: labelW, height: 16)
            if !countLabel.isHidden {
                countLabel.frame = NSRect(x: bounds.width - 8 - cachedCountWidth, y: (h - 14) * 0.5, width: cachedCountWidth, height: 14)
            }
        }

        func applyPalette(_ palette: CommandSuggestionPalette) {
            currentPalette = palette
            if let item = currentItem {
                setSelected(currentSelected, item: item, palette: palette)
            } else {
                updateBackground()
            }
        }

        func setHovered(_ hovered: Bool, palette: CommandSuggestionPalette) {
            currentPalette = palette
            guard isHovered != hovered else { return }
            isHovered = hovered
            updateBackground()
        }

        @discardableResult
        func configure(item: TerminalCommandSuggestion, selected: Bool, palette: CommandSuggestionPalette) -> CGFloat {
            currentItem = item
            currentPalette = palette
            currentSelected = selected
            marker.stringValue = selected ? "›" : (item.kind == .directory ? "/" : " ")
            marker.textColor = item.kind == .directory ? NSColor.systemCyan : (selected ? palette.markerSelected : palette.marker)
            let attr = Self.highlighted(item, selected: selected, palette: palette)
            cmdLabel.attributedStringValue = attr
            let badgeText: String? = switch item.kind {
            case .directory: "DIR"
            case .file: "FILE"
            case .history: item.count > 1 ? "×\(item.count)" : nil
            }
            if let text = badgeText {
                countLabel.stringValue = text
                countLabel.textColor = switch item.kind {
                case .directory: NSColor.systemCyan.withAlphaComponent(selected ? 1.0 : 0.85)
                case .file: selected ? palette.countSelected : palette.count
                case .history: selected ? palette.countSelected : palette.count
                }
                countLabel.isHidden = false
                cachedCountWidth = ceil((text as NSString).size(withAttributes: [.font: Self.countFont]).width) + 2
            } else {
                countLabel.isHidden = true
                cachedCountWidth = 0
            }
            updateBackground()
            let textW = ceil(attr.size().width)
            let countW: CGFloat = countLabel.isHidden ? 0 : cachedCountWidth + 10
            needsLayout = true
            return 8 + 8 + 11 + 5 + textW + countW + 8
        }

        func setSelected(_ selected: Bool, item: TerminalCommandSuggestion, palette: CommandSuggestionPalette) {
            currentItem = item
            currentPalette = palette
            currentSelected = selected
            marker.stringValue = selected ? "›" : (item.kind == .directory ? "/" : " ")
            marker.textColor = item.kind == .directory ? NSColor.systemCyan : (selected ? palette.markerSelected : palette.marker)
            cmdLabel.attributedStringValue = Self.highlighted(item, selected: selected, palette: palette)
            if !countLabel.isHidden {
                countLabel.textColor = item.kind == .directory
                    ? NSColor.systemCyan.withAlphaComponent(selected ? 1.0 : 0.85)
                    : (selected ? palette.countSelected : palette.count)
            }
            updateBackground()
        }

        override func mouseDown(with _: NSEvent) {
            onClick()
        }

        private func updateBackground() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if currentSelected {
                layer?.backgroundColor = currentPalette.selectedFill.cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = currentPalette.selectedBorder.cgColor
            } else if isHovered {
                layer?.backgroundColor = currentPalette.hoverFill.cgColor
                layer?.borderWidth = 0
                layer?.borderColor = nil
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
            CATransaction.commit()
        }

        private static func highlighted(_ item: TerminalCommandSuggestion, selected: Bool, palette: CommandSuggestionPalette) -> NSAttributedString {
            let attr = NSMutableAttributedString(string: item.command, attributes: [
                .font: selected ? rowFontSelected : rowFont,
                .foregroundColor: selected ? palette.rowTextSelected : palette.rowText,
            ])
            guard !item.matchedIndices.isEmpty else { return attr }
            let highlightAttrs: [NSAttributedString.Key: Any] = [
                .font: rowFontBold,
                .foregroundColor: palette.matchHighlight,
            ]
            // Fast path: coalesce contiguous matched ranges (always 1 call for prefix & substring).
            let utf16Len = attr.length
            var runStart = item.matchedIndices[0]
            var runEnd = runStart
            for idx in item.matchedIndices.dropFirst() {
                if idx == runEnd + 1 {
                    runEnd = idx
                } else {
                    if runStart >= 0 && runEnd < utf16Len {
                        attr.addAttributes(highlightAttrs, range: NSRange(location: runStart, length: runEnd - runStart + 1))
                    }
                    runStart = idx
                    runEnd = idx
                }
            }
            if runStart >= 0 && runEnd < utf16Len {
                attr.addAttributes(highlightAttrs, range: NSRange(location: runStart, length: runEnd - runStart + 1))
            }
            return attr
        }
    }
#endif
