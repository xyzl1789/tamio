//
//  AssistantMarkdownView.swift
//  AssistantUI
//
//  Cross-platform wrapper around `Lakr233/MarkdownView`'s `MarkdownStreamView`
//  (NSView on macOS, UIView on iOS) with FlowDown typography tuning, streaming
//  fade-in, 160-entry LRU parsed-content cache, off-main-thread async parsing
//  for long streaming replies, iOS tiled drawing, and extensible per-language
//  code-block actions via `CodeBlockActionProvider`.
//

import AssistantKit
import MarkdownParser
import MarkdownView
import SwiftUI

#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#if canImport(Translation)
import Translation
#endif
#endif

// MARK: - Extensible Code Block Actions

public struct AssistantCodeBlock: Equatable, Sendable {
    public let language: String?
    public let content: String

    public init(language: String?, content: String) {
        self.language = language
        self.content = content
    }
}

public struct AssistantCodeBlockAction {
    public let title: String
    public let systemImage: String
    public let handler: @MainActor (AssistantCodeBlock) -> Void

    public init(
        title: String,
        systemImage: String,
        handler: @escaping @MainActor (AssistantCodeBlock) -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.handler = handler
    }
}

public struct AssistantMarkdownCodeActions: @unchecked Sendable {
    public var contextID: AnyHashable?
    public var onInsertCommand: (@MainActor (String) -> Void)?
    public var onRunCommand: (@MainActor (String) -> Void)?
    public var onSaveSnippet: (@MainActor (AssistantCodeBlock) -> Void)?
    public var customActions: (@MainActor (_ language: String?) -> [AssistantCodeBlockAction])?

    public init(
        contextID: AnyHashable? = nil,
        onInsertCommand: (@MainActor (String) -> Void)? = nil,
        onRunCommand: (@MainActor (String) -> Void)? = nil,
        onSaveSnippet: (@MainActor (AssistantCodeBlock) -> Void)? = nil,
        customActions: (@MainActor (_ language: String?) -> [AssistantCodeBlockAction])? = nil
    ) {
        self.contextID = contextID
        self.onInsertCommand = onInsertCommand
        self.onRunCommand = onRunCommand
        self.onSaveSnippet = onSaveSnippet
        self.customActions = customActions
    }

    public static let none = AssistantMarkdownCodeActions()

    public var isEmpty: Bool {
        onInsertCommand == nil && onRunCommand == nil && onSaveSnippet == nil && customActions == nil
    }

    public var hasAnyAction: Bool { !isEmpty }

    public static func isShellLanguage(_ language: String?) -> Bool {
        guard let raw = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else {
            return true
        }
        let token = raw.split(whereSeparator: { $0 == " " || $0 == ":" || $0 == "," }).first.map(String.init) ?? raw
        return ["sh", "bash", "zsh", "shell", "console", "fish", "ash", "dash", "ksh", "posix", "terminal"].contains(token)
    }

    /// Strips leading interactive shell prompts (`$ ` or `# `) when every non-empty
    /// line starts with one, so copied examples execute cleanly in a shell.
    public static func stripPromptPrefixes(_ raw: String) -> String {
        let lines = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return "" }
        let allPrompted = nonEmpty.allSatisfy { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("$ ") || t.hasPrefix("# ")
        }
        if allPrompted {
            return lines.map { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("$ ") || t.hasPrefix("# ") {
                    return String(t.dropFirst(2))
                }
                return line
            }.joined(separator: "\n")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Theme Builder (FlowDown Typography Proportions)

public enum AssistantMarkdownTheme {
    private struct CacheKey: Hashable {
        let compact: Bool
        let isDark: Bool
    }

    @MainActor
    private static var cache: [CacheKey: MarkdownTheme] = [:]

    @MainActor
    public static func make(compact: Bool, colorScheme: ColorScheme) -> MarkdownTheme {
        let isDark = colorScheme == .dark
        let key = CacheKey(compact: compact, isDark: isDark)
        if let hit = cache[key] {
            return hit
        }

        var theme = MarkdownTheme()

        #if os(macOS)
        let bodySize: CGFloat = compact ? 12.5 : 13.5
        theme.align(to: bodySize)
        theme.fonts.largeTitle = NSFont.systemFont(ofSize: bodySize + 3.5, weight: .bold)
        theme.fonts.title = NSFont.systemFont(ofSize: bodySize + 1.5, weight: .semibold)
        theme.fonts.code = NSFont.monospacedSystemFont(ofSize: compact ? 11.5 : 12.0, weight: .regular)
        theme.fonts.codeInline = NSFont.monospacedSystemFont(ofSize: bodySize - 0.5, weight: .regular)

        let accent = isDark
            ? NSColor(srgbRed: 0.52, green: 0.51, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.29, green: 0.29, blue: 0.78, alpha: 1.0)
        theme.colors.body = NSColor.labelColor
        theme.colors.highlight = accent
        theme.colors.emphasis = accent
        theme.colors.selectionBackground = accent.withAlphaComponent(0.22)
        theme.colors.code = NSColor.labelColor
        theme.colors.codeBackground = isDark
            ? NSColor.white.withAlphaComponent(0.09)
            : NSColor.black.withAlphaComponent(0.055)
        theme.colors.codeBlockBackground = isDark
            ? NSColor.white.withAlphaComponent(0.075)
            : NSColor.black.withAlphaComponent(0.04)
        theme.colors.codeBlockBarBackground = isDark
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.035)
        theme.table.headerBackgroundColor = isDark
            ? NSColor.white.withAlphaComponent(0.07)
            : NSColor.black.withAlphaComponent(0.045)
        #elseif canImport(UIKit)
        let preferred = UIFont.preferredFont(forTextStyle: compact ? .subheadline : .body).pointSize
        let bodySize = compact ? min(preferred, 14.5) : preferred
        theme.align(to: bodySize)
        theme.fonts.largeTitle = UIFont.systemFont(ofSize: bodySize + 3.5, weight: .bold)
        theme.fonts.title = UIFont.systemFont(ofSize: bodySize + 1.5, weight: .semibold)
        theme.fonts.code = UIFont.monospacedSystemFont(ofSize: max(11.5, bodySize * 0.85), weight: .regular)
        theme.fonts.codeInline = UIFont.monospacedSystemFont(ofSize: max(12.0, bodySize * 0.92), weight: .regular)

        let accent = isDark
            ? UIColor(red: 0.52, green: 0.51, blue: 1.0, alpha: 1.0)
            : UIColor(red: 0.29, green: 0.29, blue: 0.78, alpha: 1.0)
        theme.colors.body = UIColor.label
        theme.colors.highlight = accent
        theme.colors.emphasis = accent
        theme.colors.selectionBackground = accent.withAlphaComponent(0.22)
        theme.colors.code = UIColor.label
        theme.colors.codeBackground = isDark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.black.withAlphaComponent(0.055)
        theme.colors.codeBlockBackground = isDark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.black.withAlphaComponent(0.04)
        theme.colors.codeBlockBarBackground = isDark
            ? UIColor.white.withAlphaComponent(0.065)
            : UIColor.black.withAlphaComponent(0.035)
        theme.table.headerBackgroundColor = isDark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.secondarySystemBackground
        #endif

        theme.spacings.paragraph = compact ? 10 : 14
        theme.spacings.headingBefore = compact ? 10 : 14
        theme.spacings.list = compact ? 4 : 5
        theme.spacings.general = compact ? 6 : 8
        theme.spacings.final = 0
        theme.table.cornerRadius = 8
        cache[key] = theme
        return theme
    }
}

// MARK: - Completed Content LRU Cache

@MainActor
private final class AssistantMarkdownContentCache {
    static let shared = AssistantMarkdownContentCache()

    private struct Key: Hashable {
        let text: String
        let compact: Bool
        let isDark: Bool
    }

    private var storage: [Key: MarkdownContent] = [:]
    private var order: [Key] = []
    private let limit = 160

    func cachedContent(for text: String, compact: Bool, colorScheme: ColorScheme) -> MarkdownContent? {
        let key = Key(text: text, compact: compact, isDark: colorScheme == .dark)
        guard let hit = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key), idx != order.count - 1 {
            order.remove(at: idx)
            order.append(key)
        }
        return hit
    }

    func store(_ content: MarkdownContent, for text: String, compact: Bool, colorScheme: ColorScheme, theme: MarkdownTheme? = nil) {
        let key = Key(text: text, compact: compact, isDark: colorScheme == .dark)
        if let theme {
            content.prewarm(theme: theme)
        }
        storage[key] = content
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
        if order.count > limit {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    func content(for text: String, compact: Bool, colorScheme: ColorScheme, theme: MarkdownTheme) -> MarkdownContent {
        if let hit = cachedContent(for: text, compact: compact, colorScheme: colorScheme) {
            return hit
        }
        let built = MarkdownContent(markdown: text, theme: theme, isStreaming: false)
        store(built, for: text, compact: compact, colorScheme: colorScheme, theme: theme)
        return built
    }
}

// MARK: - Enhanced MarkdownStreamView Subclass

private final class WeakStreamViewBox: @unchecked Sendable {
    weak var view: AssistantMarkdownStreamView?
    init(_ view: AssistantMarkdownStreamView) { self.view = view }
}

@MainActor
final class AssistantMarkdownStreamView: MarkdownStreamView {
    private var finishesStreamWhenStill = false
    private var revealObservation: NSKeyValueObservation?
    private var spokenTextNeedsRefresh = false

    override init(viewProvider: ReusableViewProvider = .init()) {
        super.init(viewProvider: viewProvider)
        let box = WeakStreamViewBox(self)
        revealObservation = streamLabel.observe(\.isAnimating) { _, _ in
            Task { @MainActor in
                guard let view = box.view, view.finishesStreamWhenStill, !view.streamLabel.isAnimating else { return }
                view.finishDeferredStream()
            }
        }
    }

    func configureStreamingState(
        desiredStreaming: Bool,
        identityChanged: Bool,
        reduceMotion: Bool
    ) {
        let allowAnimation = !reduceMotion
        if !desiredStreaming, allowAnimation, !identityChanged, isStreaming, streamLabel.isAnimating {
            finishesStreamWhenStill = true
        } else {
            finishesStreamWhenStill = false
            isStreaming = desiredStreaming && allowAnimation
        }
    }

    func checkDeferredStreamCompletion() {
        if finishesStreamWhenStill, !streamLabel.isAnimating {
            finishDeferredStream()
        }
    }

    private func finishDeferredStream() {
        finishesStreamWhenStill = false
        isStreaming = false
        updateSpokenAccessibilityIfReady()
    }

    override func applyDocument(_ document: NSAttributedString, newContextViews: [PlatformView], animated: Bool) {
        super.applyDocument(document, newContextViews: newContextViews, animated: animated)
        spokenTextNeedsRefresh = true
        if !isStreaming {
            updateSpokenAccessibilityIfReady()
        }
    }

    #if os(macOS)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        bindNearestScrollView()
        if !isStreaming {
            updateSpokenAccessibilityIfReady()
        }
    }

    override func layout() {
        super.layout()
        if trackedScrollView == nil {
            bindNearestScrollView()
        }
    }

    private func bindNearestScrollView() {
        var current: NSView? = superview
        while let view = current {
            if let scrollView = view as? NSScrollView {
                trackedScrollView = scrollView
                return
            }
            current = view.superview
        }
    }

    private func updateSpokenAccessibilityIfReady() {
        guard window != nil, spokenTextNeedsRefresh else { return }
        spokenTextNeedsRefresh = false
        let spoken = Self.plainSpokenText(from: textLabelView.attributedText)
        textLabelView.setAccessibilityLabel(spoken.isEmpty ? nil : spoken)
    }
    #elseif canImport(UIKit)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        bindNearestScrollView()
        if !isStreaming {
            updateSpokenAccessibilityIfReady()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if trackedScrollView == nil {
            bindNearestScrollView()
        }
    }

    override func textLabelView(
        _ label: TextLabelView,
        editMenuForSelection selection: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        AssistantSelectionEditMenu.buildMenu(for: label, selection: selection, suggestedActions: suggestedActions)
    }

    private func bindNearestScrollView() {
        var current: UIView? = superview
        while let view = current {
            if let scrollView = view as? UIScrollView {
                trackedScrollView = scrollView
                return
            }
            current = view.superview
        }
    }

    private func updateSpokenAccessibilityIfReady() {
        guard window != nil, spokenTextNeedsRefresh else { return }
        spokenTextNeedsRefresh = false
        let spoken = Self.plainSpokenText(from: textLabelView.attributedText)
        textLabelView.isAccessibilityElement = !spoken.isEmpty
        textLabelView.accessibilityLabel = spoken.isEmpty ? nil : spoken
        textLabelView.accessibilityTraits = .staticText
    }
    #endif

    static func plainSpokenText(from attributed: NSAttributedString) -> String {
        let cleaned = attributed.string
            .replacingOccurrences(of: "\u{FFFC}", with: " ")
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
    }
}

#if canImport(UIKit)
@MainActor
private enum AssistantSelectionEditMenu {
    static func buildMenu(
        for label: TextLabelView,
        selection: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        let fullText = label.attributedText.string as NSString
        guard selection.location != NSNotFound,
              selection.length > 0,
              selection.location <= fullText.length,
              selection.length <= fullText.length - selection.location
        else { return nil }

        let selected = fullText
            .substring(with: selection)
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { return nil }

        var extraActions: [UIAction] = []
        extraActions.append(
            UIAction(
                title: String(localized: "Look Up", bundle: .module),
                image: UIImage(systemName: "text.book.closed")
            ) { [weak label] _ in
                guard let label else { return }
                present(UIReferenceLibraryViewController(term: selected), from: label)
            }
        )

        #if canImport(Translation) && !targetEnvironment(macCatalyst)
        if #available(iOS 17.4, *) {
            extraActions.append(
                UIAction(
                    title: String(localized: "Translate", bundle: .module),
                    image: UIImage(systemName: "character.bubble")
                ) { [weak label] _ in
                    guard let label, let window = label.window else { return }
                    let anchorInWindow = label.convert(selectionAnchorRect(for: label), to: window)
                    let host = UIHostingController(
                        rootView: AssistantSelectionTranslationSheet(text: selected, anchor: anchorInWindow)
                    )
                    host.modalPresentationStyle = .overFullScreen
                    host.view.backgroundColor = .clear
                    present(host, from: label, animated: false)
                }
            )
        }
        #endif

        extraActions.append(
            UIAction(
                title: String(localized: "Share…", bundle: .module),
                image: UIImage(systemName: "square.and.arrow.up")
            ) { [weak label] _ in
                guard let label else { return }
                let sheet = UIActivityViewController(activityItems: [selected], applicationActivities: nil)
                sheet.popoverPresentationController?.sourceView = label
                sheet.popoverPresentationController?.sourceRect = selectionAnchorRect(for: label)
                present(sheet, from: label)
            }
        )

        return UIMenu(children: suggestedActions + [UIMenu(options: .displayInline, children: extraActions)])
    }

    private static func selectionAnchorRect(for label: TextLabelView) -> CGRect {
        let visible = label.window.map { label.convert($0.bounds, from: $0).intersection(label.bounds) } ?? label.bounds
        return visible.isNull || visible.isEmpty ? label.bounds : visible
    }

    private static func present(_ controller: UIViewController, from view: UIView, animated: Bool = true) {
        guard let host = nearestViewController(for: view), host.presentedViewController == nil else { return }
        host.present(controller, animated: animated)
    }

    private static func nearestViewController(for view: UIView) -> UIViewController? {
        var responder: UIResponder? = view.next
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }
}

#if canImport(Translation) && !targetEnvironment(macCatalyst)
@available(iOS 17.4, *)
private struct AssistantSelectionTranslationSheet: View {
    let text: String
    let anchor: CGRect
    @State private var isPresented = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear
            .frame(width: max(anchor.width, 1), height: max(anchor.height, 1))
            .translationPresentation(isPresented: $isPresented, text: text)
            .position(x: anchor.midX, y: anchor.midY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
            .onChange(of: isPresented) { _, visible in
                if !visible { dismiss() }
            }
    }
}
#endif
#endif

// MARK: - SwiftUI Wrapper

public struct AssistantMarkdownView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let text: String
    var streamIdentity: AnyHashable
    var isStreaming: Bool
    var compact: Bool
    var customTheme: MarkdownTheme?
    var codeActions: AssistantMarkdownCodeActions

    public init(
        _ text: String,
        streamIdentity: AnyHashable = "markdown",
        isStreaming: Bool = false,
        compact: Bool = false,
        theme: MarkdownTheme? = nil,
        codeActions: AssistantMarkdownCodeActions = AssistantMarkdownCodeActions()
    ) {
        self.text = text
        self.streamIdentity = streamIdentity
        self.isStreaming = isStreaming
        self.compact = compact
        self.customTheme = theme
        self.codeActions = codeActions
    }

    public var body: some View {
        let resolvedTheme = customTheme ?? AssistantMarkdownTheme.make(compact: compact, colorScheme: colorScheme)
        AssistantMarkdownRepresentable(
            text: text,
            streamIdentity: streamIdentity,
            isStreaming: isStreaming,
            reduceMotion: reduceMotion,
            compact: compact,
            colorScheme: colorScheme,
            theme: resolvedTheme,
            usesDefaultThemeCache: customTheme == nil,
            codeActions: codeActions,
            onOpenURL: { url in openURL(url) }
        )
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - Platform Representable + Coordinator

#if os(macOS)
private struct AssistantMarkdownRepresentable: NSViewRepresentable {
    let text: String
    let streamIdentity: AnyHashable
    let isStreaming: Bool
    let reduceMotion: Bool
    let compact: Bool
    let colorScheme: ColorScheme
    let theme: MarkdownTheme
    let usesDefaultThemeCache: Bool
    let codeActions: AssistantMarkdownCodeActions
    let onOpenURL: @MainActor (URL) -> Void

    func makeNSView(context: Context) -> AssistantMarkdownStreamView {
        context.coordinator.makeStreamView(theme: theme, codeActions: codeActions, onOpenURL: onOpenURL)
    }

    func updateNSView(_ nsView: AssistantMarkdownStreamView, context: Context) {
        context.coordinator.update(
            nsView,
            text: text,
            identity: streamIdentity,
            isStreaming: isStreaming,
            reduceMotion: reduceMotion,
            compact: compact,
            colorScheme: colorScheme,
            theme: theme,
            usesDefaultThemeCache: usesDefaultThemeCache,
            codeActions: codeActions,
            onOpenURL: onOpenURL
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AssistantMarkdownStreamView, context: Context) -> CGSize? {
        context.coordinator.sizeThatFits(proposal, for: nsView)
    }

    func makeCoordinator() -> AssistantMarkdownCoordinator {
        AssistantMarkdownCoordinator()
    }
}
#elseif canImport(UIKit)
private struct AssistantMarkdownRepresentable: UIViewRepresentable {
    let text: String
    let streamIdentity: AnyHashable
    let isStreaming: Bool
    let reduceMotion: Bool
    let compact: Bool
    let colorScheme: ColorScheme
    let theme: MarkdownTheme
    let usesDefaultThemeCache: Bool
    let codeActions: AssistantMarkdownCodeActions
    let onOpenURL: @MainActor (URL) -> Void

    func makeUIView(context: Context) -> AssistantMarkdownStreamView {
        context.coordinator.makeStreamView(theme: theme, codeActions: codeActions, onOpenURL: onOpenURL)
    }

    func updateUIView(_ uiView: AssistantMarkdownStreamView, context: Context) {
        context.coordinator.update(
            uiView,
            text: text,
            identity: streamIdentity,
            isStreaming: isStreaming,
            reduceMotion: reduceMotion,
            compact: compact,
            colorScheme: colorScheme,
            theme: theme,
            usesDefaultThemeCache: usesDefaultThemeCache,
            codeActions: codeActions,
            onOpenURL: onOpenURL
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: AssistantMarkdownStreamView, context: Context) -> CGSize? {
        context.coordinator.sizeThatFits(proposal, for: uiView)
    }

    func makeCoordinator() -> AssistantMarkdownCoordinator {
        AssistantMarkdownCoordinator()
    }
}
#endif

@MainActor
private final class AssistantMarkdownCoordinator: CodeBlockActionProvider {
    private static let asyncParseThreshold = 1_200

    var lastIdentity: AnyHashable?
    var lastText: String = ""
    var lastIsStreaming = false
    var lastReduceMotion = false
    var lastTheme: MarkdownTheme?
    var lastParsedText: String = ""
    var lastParseResult: MarkdownParser.ParseResult?
    var cachedWidth: CGFloat = 0

    var codeActions = AssistantMarkdownCodeActions()
    var onOpenURL: (@MainActor (URL) -> Void)?

    private var asyncParseTask: Task<Void, Never>?
    private var parseGeneration: UInt64 = 0

    deinit {
        asyncParseTask?.cancel()
    }

    func makeStreamView(
        theme: MarkdownTheme,
        codeActions: AssistantMarkdownCodeActions,
        onOpenURL: @escaping @MainActor (URL) -> Void
    ) -> AssistantMarkdownStreamView {
        let view = AssistantMarkdownStreamView()
        view.theme = theme
        view.contextViewFadeDuration = 0.35
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        #if canImport(UIKit)
        view.textLabelView.tiledDrawing = .init()
        #endif

        self.codeActions = codeActions
        self.onOpenURL = onOpenURL
        view.codeBlockActionProvider = codeActions.hasAnyAction ? self : nil
        view.linkHandler = { [weak self] payload, _, _ in
            guard let self else { return }
            let url: URL?
            switch payload {
            case let .url(u): url = u
            case let .string(s): url = URL(string: s)
            }
            guard let url,
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto"].contains(scheme)
            else { return }
            self.onOpenURL?(url)
        }
        return view
    }

    func update(
        _ view: AssistantMarkdownStreamView,
        text: String,
        identity: AnyHashable,
        isStreaming: Bool,
        reduceMotion: Bool,
        compact: Bool,
        colorScheme: ColorScheme,
        theme: MarkdownTheme,
        usesDefaultThemeCache: Bool,
        codeActions: AssistantMarkdownCodeActions,
        onOpenURL: @escaping @MainActor (URL) -> Void
    ) {
        self.codeActions = codeActions
        self.onOpenURL = onOpenURL
        let desiredProvider: CodeBlockActionProvider? = codeActions.hasAnyAction ? self : nil
        if view.codeBlockActionProvider !== desiredProvider {
            view.codeBlockActionProvider = desiredProvider
        }

        let identityChanged = lastIdentity != identity
        if identityChanged {
            view.streamIdentity = identity
        }

        let themeChanged = lastTheme != theme
        let textChanged = lastText != text
        let streamingChanged = lastIsStreaming != isStreaming
        let reduceMotionChanged = lastReduceMotion != reduceMotion
        let transitioningOutOfStream = lastIsStreaming && !isStreaming && !identityChanged && !reduceMotion

        view.configureStreamingState(
            desiredStreaming: isStreaming,
            identityChanged: identityChanged,
            reduceMotion: reduceMotion
        )

        guard identityChanged || themeChanged || textChanged || streamingChanged || reduceMotionChanged else {
            view.checkDeferredStreamCompletion()
            return
        }

        lastIdentity = identity
        lastText = text
        lastIsStreaming = isStreaming
        lastReduceMotion = reduceMotion

        if !isStreaming {
            asyncParseTask?.cancel()
            asyncParseTask = nil
            parseGeneration &+= 1

            let applySettled: (MarkdownContent) -> Void = { content in
                if transitioningOutOfStream, !themeChanged {
                    view.setContent(content)
                    view.checkDeferredStreamCompletion()
                } else {
                    view.setContentImmediately(content, theme: theme)
                }
            }

            if usesDefaultThemeCache,
               let hit = AssistantMarkdownContentCache.shared.cachedContent(
                   for: text,
                   compact: compact,
                   colorScheme: colorScheme
               )
            {
                lastParsedText = text
                lastParseResult = nil
                lastTheme = theme
                applySettled(hit)
                return
            }

            if !identityChanged, lastParsedText == text, let reused = lastParseResult {
                let content = MarkdownContent(parserResult: reused, theme: theme)
                if usesDefaultThemeCache {
                    AssistantMarkdownContentCache.shared.store(
                        content,
                        for: text,
                        compact: compact,
                        colorScheme: colorScheme,
                        theme: theme
                    )
                }
                lastTheme = theme
                applySettled(content)
                return
            }

            if text.count >= Self.asyncParseThreshold, !identityChanged, lastTheme != nil {
                let generation = parseGeneration
                let themeCopy = theme
                let textToParse = text
                asyncParseTask = Task { [weak self, weak view] in
                    let result = await Task.detached(priority: .userInitiated) {
                        MarkdownParser().parse(textToParse)
                    }.value
                    guard !Task.isCancelled,
                          let self,
                          let view,
                          self.parseGeneration == generation,
                          !self.lastIsStreaming
                    else { return }
                    let content = MarkdownContent(parserResult: result, theme: themeCopy)
                    if usesDefaultThemeCache {
                        AssistantMarkdownContentCache.shared.store(
                            content,
                            for: textToParse,
                            compact: compact,
                            colorScheme: colorScheme,
                            theme: themeCopy
                        )
                    }
                    self.lastParsedText = textToParse
                    self.lastParseResult = result
                    self.lastTheme = themeCopy
                    if transitioningOutOfStream, !themeChanged {
                        view.setContent(content)
                        view.checkDeferredStreamCompletion()
                    } else {
                        view.setContentImmediately(content, theme: themeCopy)
                    }
                    view.invalidateIntrinsicContentSize()
                }
                return
            }

            let content: MarkdownContent = if usesDefaultThemeCache {
                AssistantMarkdownContentCache.shared.content(
                    for: text,
                    compact: compact,
                    colorScheme: colorScheme,
                    theme: theme
                )
            } else {
                MarkdownContent(markdown: text, theme: theme, isStreaming: false)
            }
            lastParsedText = text
            lastParseResult = nil
            lastTheme = theme
            applySettled(content)
            return
        }

        let parsedText = MarkdownParser.StreamingTail(closing: text).applied(to: text)
        let reuseParse = !identityChanged && lastParsedText == parsedText ? lastParseResult : nil
        if reuseParse != nil, !themeChanged, !streamingChanged, !reduceMotionChanged {
            return
        }

        if let reuseParse {
            let content = MarkdownContent(parserResult: reuseParse, theme: theme)
            if !identityChanged, !themeChanged, lastTheme != nil, !reduceMotion {
                view.setContent(content)
            } else {
                view.setContentImmediately(content, theme: theme)
            }
            lastTheme = theme
            return
        }

        if parsedText.count < Self.asyncParseThreshold || lastTheme == nil || identityChanged {
            asyncParseTask?.cancel()
            asyncParseTask = nil
            parseGeneration &+= 1
            let result = MarkdownParser().parse(parsedText)
            let content = MarkdownContent(parserResult: result, theme: theme)
            lastParsedText = parsedText
            lastParseResult = result
            if !identityChanged, !themeChanged, lastTheme != nil, !reduceMotion {
                view.setContent(content)
            } else {
                view.setContentImmediately(content, theme: theme)
            }
            lastTheme = theme
        } else {
            asyncParseTask?.cancel()
            parseGeneration &+= 1
            let generation = parseGeneration
            let themeCopy = theme
            let textToParse = parsedText
            asyncParseTask = Task { [weak self, weak view] in
                let result = await Task.detached(priority: .userInitiated) {
                    MarkdownParser().parse(textToParse)
                }.value
                guard !Task.isCancelled,
                      let self,
                      let view,
                      self.parseGeneration == generation,
                      self.lastIsStreaming
                else { return }
                let content = MarkdownContent(parserResult: result, theme: themeCopy)
                self.lastParsedText = textToParse
                self.lastParseResult = result
                self.lastTheme = themeCopy
                if reduceMotion {
                    view.setContentImmediately(content, theme: themeCopy)
                } else {
                    view.setContent(content)
                }
                view.invalidateIntrinsicContentSize()
            }
        }
    }

    func codeBlockActions(forLanguage language: String?) -> [CodeBlockAction] {
        var result: [CodeBlockAction] = []

        if AssistantMarkdownCodeActions.isShellLanguage(language) {
            if let onInsert = codeActions.onInsertCommand {
                result.append(
                    CodeBlockAction(
                        title: String(localized: "Insert", bundle: .module),
                        systemImage: "text.insert"
                    ) { block in
                        let cleaned = AssistantMarkdownCodeActions.stripPromptPrefixes(block.content)
                        guard !cleaned.isEmpty else { return }
                        onInsert(cleaned)
                    }
                )
            }
            if let onRun = codeActions.onRunCommand {
                result.append(
                    CodeBlockAction(
                        title: String(localized: "Run", bundle: .module),
                        systemImage: "play.fill"
                    ) { block in
                        let cleaned = AssistantMarkdownCodeActions.stripPromptPrefixes(block.content)
                        guard !cleaned.isEmpty else { return }
                        onRun(cleaned)
                    }
                )
            }
        }

        if let onSave = codeActions.onSaveSnippet {
            result.append(
                CodeBlockAction(
                    title: String(localized: "Save Snippet", bundle: .module),
                    systemImage: "plus.square.on.square"
                ) { block in
                    let trimmed = block.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    onSave(AssistantCodeBlock(language: block.language, content: trimmed))
                }
            )
        }

        if let custom = codeActions.customActions?(language) {
            for item in custom {
                result.append(
                    CodeBlockAction(title: item.title, systemImage: item.systemImage) { block in
                        item.handler(AssistantCodeBlock(language: block.language, content: block.content))
                    }
                )
            }
        }

        return result
    }

    func sizeThatFits(_ proposal: ProposedViewSize, for view: MarkdownTextView) -> CGSize? {
        if proposal.width == 0 {
            return .zero
        }
        let fittingWidth: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            fittingWidth = proposed
            cachedWidth = proposed
        } else if cachedWidth > 0 {
            fittingWidth = cachedWidth
        } else if view.bounds.width > 0 {
            fittingWidth = view.bounds.width
        } else {
            return nil
        }
        let height = ceil(view.boundingSize(for: fittingWidth).height)
        return CGSize(width: fittingWidth, height: height)
    }
}
