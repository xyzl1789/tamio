//
//  WhatsNew.swift
//  TamioDesign
//
//  Apple-native "What's New" welcome sheet shared between iOS/iPadOS and macOS,
//  presenting per-release highlights once after EULA agreement on fresh installs
//  and automatically on every subsequent version update.
//

import SwiftUI

public enum WhatsNewPlatform: Sendable {
    case all
    case macOS
    case iOS

    public var matchesCurrentPlatform: Bool {
        switch self {
        case .all:
            true
        case .macOS:
            #if os(macOS)
                true
            #else
                false
            #endif
        case .iOS:
            #if os(macOS)
                false
            #else
                true
            #endif
        }
    }
}

public struct WhatsNewFeature: Identifiable, Sendable {
    public let id: String
    public let symbol: String
    public let tint: Color
    public let title: String
    public let description: String
    public let platform: WhatsNewPlatform

    public init(
        id: String,
        symbol: String,
        tint: Color,
        title: String,
        description: String,
        platform: WhatsNewPlatform = .all
    ) {
        self.id = id
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.description = description
        self.platform = platform
    }
}

public struct WhatsNewRelease: Identifiable, Sendable {
    public let version: String
    public let releaseNotesURL: URL
    public let features: [WhatsNewFeature]

    public var id: String { version }

    public var platformFeatures: [WhatsNewFeature] {
        features.filter(\.platform.matchesCurrentPlatform)
    }

    public init(version: String, releaseNotesURL: URL, features: [WhatsNewFeature]) {
        self.version = version
        self.releaseNotesURL = releaseNotesURL
        self.features = features
    }
}

public enum WhatsNewCatalog {
    public static var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.2"
    }

    public static func releaseNotesURL(for version: String = currentAppVersion) -> URL {
        URL(string: "https://github.com/zxfccmm4/tamio/releases/tag/v\(version)")!
    }

    public static func currentRelease(for version: String = currentAppVersion) -> WhatsNewRelease {
        if let matched = releases.first(where: { $0.version == version }) {
            return matched
        }
        let template = releases[0]
        return WhatsNewRelease(
            version: version,
            releaseNotesURL: releaseNotesURL(for: version),
            features: template.features
        )
    }

    public static var releases: [WhatsNewRelease] {
        [
            WhatsNewRelease(
                version: "1.1.2",
                releaseNotesURL: releaseNotesURL(for: "1.1.2"),
                features: [
                    WhatsNewFeature(
                        id: "inline-agent-install-rings",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "In-Place Agent Updates & Live Logs"),
                        description: String(localized: "Install, update, and uninstall agents directly over SSH without leaving the Agents page. Buttons morph into App Store–style progress rings right in each row—tap the ring to cancel, tap the row to watch live logs, and compare installed vs. latest versions side by side."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "native-ios26-pickers-and-dark-activity",
                        symbol: "slider.horizontal.below.rectangle",
                        tint: .indigo,
                        title: String(localized: "Native iOS 26 Pickers & Dark Live Activity Fix"),
                        description: String(localized: "Upgraded server detail tabs and agent filters to native iOS 26 UISegmentedControl with sliding Liquid Glass refraction, moved installable agents into a dedicated sheet, and fixed Lock Screen Live Activity colors in Dark Mode and Sleep Focus."),
                        platform: .iOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.1.1",
                releaseNotesURL: releaseNotesURL(for: "1.1.1"),
                features: [
                    WhatsNewFeature(
                        id: "full-magpie-agents-and-icons",
                        symbol: "sparkles.rectangle.stack.fill",
                        tint: .indigo,
                        title: String(localized: "115 Agents & 252 Brand Icons"),
                        description: String(localized: "Ported all 109 built-in agents and normalized brand icons from Magpie alongside Aider and 5 Ops Agents across AI, Ops, and Desktop & IDE categories, with automatic Dark/Light template icon adaptation."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios26-native-agents-alignment",
                        symbol: "rectangle.grid.1x2.fill",
                        tint: .blue,
                        title: String(localized: "Native iOS 26 Agents & Aligned Glass Buttons"),
                        description: String(localized: "Redesigned the iOS Agents page with neutral Liquid Glass capsules, borderless 26pt grouped cards, single-line titles with separate Off PATH status, and pixel-aligned Update, Install, Site, and menu buttons on every row."),
                        platform: .iOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.1.0",
                releaseNotesURL: releaseNotesURL(for: "1.1.0"),
                features: [
                    WhatsNewFeature(
                        id: "agents-tab-magpie-version-manager",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "Agents Tab & Version Management"),
                        description: String(localized: "Inspect installed AI and Ops agents with 1-to-1 brand icons, install methods, Off PATH flags, and latest-version checks. Install, update, update all, or uninstall straight from a confirmed SSH terminal."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios26-agents-bento-redesign",
                        symbol: "square.grid.2x2.fill",
                        tint: .blue,
                        title: String(localized: "iOS 26 Liquid Glass Redesign"),
                        description: String(localized: "Full-width Liquid Glass section tabs keep server names untruncated on iPhone, paired with a gradient Agents Hero card, elevated Installed cards with copyable paths, and a 2-column Bento catalog."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "complete-liquid-glass-contrast",
                        symbol: "circle.lefthalf.filled",
                        tint: .teal,
                        title: String(localized: "Complete Liquid Glass & Light Mode Contrast"),
                        description: String(localized: "Upgraded the remaining macOS buttons and iOS density switcher to Liquid Glass and fixed macOS Light Mode contrast so active buttons and Picker pills stay crisp in every window state."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.9",
                releaseNotesURL: releaseNotesURL(for: "1.0.9"),
                features: [
                    WhatsNewFeature(
                        id: "macos-liquid-glass-buttons-and-pickers",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "macOS 26 Liquid Glass Buttons & Pickers"),
                        description: String(localized: "Upgraded RXNativeButton, RXMailCategoryPickerView, and SwiftUI RXButtonStyle on macOS 26+ to native NSGlassEffectView and NSGlassEffectContainerView capsules with crisp optical centering and automatic fallbacks on macOS 14–15."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "macos-whatsnew-dismiss-fix",
                        symbol: "checkmark.circle.fill",
                        tint: .green,
                        title: String(localized: "Fixed macOS What’s New Sheet Dismiss"),
                        description: String(localized: "Wired explicit endSheet dismissal for AppKit-presented What’s New sheets in Settings › About so clicking Continue always closes the card immediately."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.8",
                releaseNotesURL: releaseNotesURL(for: "1.0.8"),
                features: [
                    WhatsNewFeature(
                        id: "macos-sidebar-dark-mode-icons",
                        symbol: "sidebar.leading",
                        tint: .indigo,
                        title: String(localized: "Crisper Dark Mode Sidebar Icons"),
                        description: String(localized: "Fixed macOS sidebar icons, badges, and section headers flattening into low-contrast dark colors when switching to Dark Mode by adopting dynamic SidebarPalette tokens refreshed on appearance changes."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.7",
                releaseNotesURL: releaseNotesURL(for: "1.0.7"),
                features: [
                    WhatsNewFeature(
                        id: "files-editable-path-bars",
                        symbol: "folder.badge.gearshape",
                        tint: .blue,
                        title: String(localized: "Editable Path Bars in Files"),
                        description: String(localized: "Each local and remote pane on macOS now has its own FileZilla-style directory address bar supporting direct typing, paste, Return jump, Tab completion, recent path history, and clear invalid-path errors."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "remote-path-completion-and-history-fix",
                        symbol: "text.magnifyingglass",
                        tint: .indigo,
                        title: String(localized: "Remote Path Completion & History Recovery"),
                        description: String(localized: "Commands finished with Tab or Up/Down arrows are now saved accurately from the prompt line, and macOS terminal suggestions now merge live remote SFTP directory and file completions with DIR/FILE badges."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "terminal-ansi-syntax-highlighting",
                        symbol: "paintpalette.fill",
                        tint: .purple,
                        title: String(localized: "Theme-Aware Terminal Syntax Highlighting"),
                        description: String(localized: "Added an opt-in ANSI output highlighter (Dracula, Tokyo Night, Catppuccin Mocha, Nord, and custom keywords) that highlights logs, exceptions, IPs, and paths while skipping full-screen TUI apps and existing ANSI colors."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "zmodem-rz-sz-transfer",
                        symbol: "arrow.up.arrow.down.circle.fill",
                        tint: .teal,
                        title: String(localized: "Zmodem (rz / sz) File Transfers"),
                        description: String(localized: "Added a pure-Swift Zmodem engine over lossless raw SSH bytes with CRC-16/CRC-32 support, macOS Open/Save pickers, a live progress banner, and clean cancellation."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.6",
                releaseNotesURL: releaseNotesURL(for: "1.0.6"),
                features: [
                    WhatsNewFeature(
                        id: "mac-crash-and-copilot-click-fixes",
                        symbol: "checkmark.shield.fill",
                        tint: .green,
                        title: String(localized: "Stability & Click Responsiveness Fixes"),
                        description: String(localized: "Fixed macOS crashes when resizing AI Assistant or opening Mouse & Clipboard settings (along with four sibling AppKit bridges), and made SSH AI Copilot quick-action cards respond on the first click."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "terminal-clear-actions-and-dark-suggestions",
                        symbol: "terminal.fill",
                        tint: .indigo,
                        title: String(localized: "Terminal Clear Actions & Dark Contrast"),
                        description: String(localized: "Fixed Clear Screen and Reset on SSH sessions by handling escape sequences locally in Ghostty, added a Clear All action to the macOS right-click menu, and boosted command suggestion and ghost-text contrast for dark terminal themes even in Light Mode."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios-home-overview-clean-cards",
                        symbol: "rectangle.grid.2x2.fill",
                        tint: .blue,
                        title: String(localized: "Cleaner iOS Home Overview Cards"),
                        description: String(localized: "Removed the top inner shadow and refraction band from iOS Home overview cards by switching to clean native secondarySystemGroupedBackground surfaces with a crisp hairline border in Light and Dark mode."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.5",
                releaseNotesURL: releaseNotesURL(for: "1.0.5"),
                features: [
                    WhatsNewFeature(
                        id: "ai-model-brand-icons",
                        symbol: "cpu.fill",
                        tint: .indigo,
                        title: String(localized: "Model-Matched Icons in AI Assistant"),
                        description: String(localized: "AI Assistant now matches routed model names like auto/deepseek-v4.1-flash and github-copilot/gemini-4-hydrogen to their real model family and displays brand icons in reply footers, toolbar and welcome pills, and gateway model pickers on macOS and iOS."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios-live-network-card-and-mac-composer",
                        symbol: "waveform.path.ecg.rectangle",
                        tint: .blue,
                        title: String(localized: "iOS Live Network Card & macOS Composer Fixes"),
                        description: String(localized: "Fixed the iOS Home Live Network card title and Upload/Download captions being clipped, prevented the region hint from truncating, and kept the macOS AI composer container width stable so long lines and CJK IME input never disappear."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "message-attachments-alignment",
                        symbol: "paperclip",
                        tint: .teal,
                        title: String(localized: "Compact Sent Attachment Alignment"),
                        description: String(localized: "Sent attachment chips in AI Assistant now hug tightly above right-aligned user message bubbles on macOS and iOS instead of stretching a horizontal scroll view across the full row, scrolling only when chips overflow."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.4",
                releaseNotesURL: releaseNotesURL(for: "1.0.4"),
                features: [
                    WhatsNewFeature(
                        id: "ios26-liquid-glass-buttons-and-ai",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "iOS 26 Liquid Glass Buttons & AI Controls"),
                        description: String(localized: "On iOS and iPadOS, upgraded action, filter, card, lock-screen, and What’s New buttons plus AI Assistant skills capsules, composer toolbar controls, send/stop button, and floating tab bar accessory buttons to interactive iOS 26 Liquid Glass, with graceful fallbacks on iOS 17–25."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "copilot-header-layout-and-surface",
                        symbol: "rectangle.topthird.inset.filled",
                        tint: .blue,
                        title: String(localized: "Refined SSH AI Copilot Header & Layout"),
                        description: String(localized: "Fixed the SSH AI Copilot header bar stretching vertically on short or empty conversations, unified the navigation bar, host capsule, and body into one seamless surface, added a live status dot for connected hosts, and used soft tinted glass toggles that complement the Done button."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.3",
                releaseNotesURL: releaseNotesURL(for: "1.0.3"),
                features: [
                    WhatsNewFeature(
                        id: "quick-launch-widgets",
                        symbol: "square.grid.2x2.fill",
                        tint: .blue,
                        title: String(localized: "Quick Launch Home & Lock Screen Widgets"),
                        description: String(localized: "On iOS and iPadOS, added Small, Medium (2×2 Bento grid for Overview, Servers, AI Assistant, and Sessions), circular, and rectangular Lock Screen widgets with native systemGroupedBackground styling, adaptive white/dark cards, vector Tamio mark, and zero extra entitlements."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "dynamic-island-live-activity",
                        symbol: "bell.badge.fill",
                        tint: .indigo,
                        title: String(localized: "Redesigned Dynamic Island & Live Activities"),
                        description: String(localized: "On iOS and iPadOS, matched Dynamic Island status rings to pure black, replaced crowded badges with a crisp 21pt circular CPU ring, added glass telemetry cards and an amber Review approval cue, fixed badge and timer clipping, and adopted adaptive Light and Dark translucent surfaces with AOD dimming."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.2",
                releaseNotesURL: releaseNotesURL(for: "1.0.2"),
                features: [
                    WhatsNewFeature(
                        id: "isolated-terminal-ai-sessions",
                        symbol: "bubble.left.and.text.bubble.right.fill",
                        tint: .indigo,
                        title: String(localized: "Isolated AI Copilot Session per Terminal"),
                        description: String(localized: "Each SSH terminal now maintains its own isolated AI Copilot conversation scoped to that host across reopening, server switching, and macOS pop-out/dock-back. Fixed iOS Copilot reusing stale views after starting a new or templated conversation, and cleared drafts when switching sessions."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.1",
                releaseNotesURL: releaseNotesURL(for: "1.0.1"),
                features: [
                    WhatsNewFeature(
                        id: "quick-close-sessions",
                        symbol: "xmark.circle.fill",
                        tint: .red,
                        title: String(localized: "Quick-Close Buttons & Close All Sessions"),
                        description: String(localized: "Hover over any session or terminal row in the macOS sidebar to reveal a quick close (×) button, click the Close All Sessions action on the Sessions header or in context menus across macOS and iOS, and tap close (×) reliably on the iPad top terminal tab strip."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "1.0.0",
                releaseNotesURL: releaseNotesURL(for: "1.0.0"),
                features: [
                    WhatsNewFeature(
                        id: "terminal-command-suggestions",
                        symbol: "clock.arrow.circlepath",
                        tint: .indigo,
                        title: String(localized: "Smart Command Suggestions & Autocomplete"),
                        description: String(localized: "Per-server persistent command history with real-time prefix and fuzzy matching as you type, frequency and recency ranking, inline preview with Tab completion on macOS, a compact touch suggestion bar above the keyboard on iOS, and a toggle in Session Settings."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "terminal-session-logging",
                        symbol: "record.circle.fill",
                        tint: .red,
                        title: String(localized: "Per-Session Terminal Logging"),
                        description: String(localized: "SecureCRT-style session logging with independent start/stop controls per terminal, live REC indicators, streaming ANSI cleanup, customizable folders and filename templates ({name}, {host}, {date}, {time}), auto-record on SSH connect, Finder reveal on macOS, and Files browsing and sharing on iOS."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "terminal-context-menu-encoding",
                        symbol: "contextualmenu.and.cursorarrow",
                        tint: .blue,
                        title: String(localized: "Expanded Terminal Context Menu & Encoding"),
                        description: String(localized: "Localized right-click menu on macOS with Copy Command, Copy Current Line, Paste Selected Text, 7-color highlighting, Find, Search Online, prompt navigation, Ctrl+C/Ctrl+D signals, Clear Scrollback/Screen, live SSH encoding switching (UTF-8, GB18030, Big5, Shift-JIS, ISO-8859-1), Reconnect, Reset, and Session Log controls."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "ssh-auth-theme-consistency",
                        symbol: "lock.shield.fill",
                        tint: .green,
                        title: String(localized: "Reliable Enterprise SSH Auth & Accurate Terminal Themes"),
                        description: String(localized: "Separate 15-second auth deadlines for slow PAM/EulerOS servers with Chinese password/passphrase keyboard-interactive detection, plus frosted glass defaulted off on macOS (0.82 opacity when enabled) so live terminal themes match the Settings preview accurately."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "refreshed-interface-motion-icon",
                        symbol: "sparkles.rectangle.stack.fill",
                        tint: .cyan,
                        title: String(localized: "Refreshed Interface, Motion & Adaptive App Icon"),
                        description: String(localized: "New minimalist vector app icon with automatic Light, Dark, and Tinted appearances. Updated Home cards across all four styles with brand-tinted OS badges, redesigned MCP hub, Bento server cards, unified category pickers, soft progressive blur bars, animated numeric counters, Zoom Transitions on iOS, and balanced Monitor and Menu Bar popover layouts."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.11.0",
                releaseNotesURL: releaseNotesURL(for: "0.11.0"),
                features: [
                    WhatsNewFeature(
                        id: "assistantkit-v040-branches-security",
                        symbol: "arrow.triangle.branch",
                        tint: .purple,
                        title: String(localized: "AssistantKit v0.4.0: Branch Trees, Origin Security & Search"),
                        description: String(localized: "Upgraded AssistantKit to v0.4.0 (MarkdownView 4.9.4 / Litext 3.8.3) with length-limit truncation hints, memoized 70% Prompt Caching trim anchors and reset notices, endpoint-origin Keychain binding with Trust Endpoint confirmation, streaming crash-recovery checkpoints, sandboxed HTML file cards, non-destructive branch switchers, reasoning search toggles, new macOS shortcuts, universal composer drag-and-drop, and iOS keep-awake while streaming."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.10.0",
                releaseNotesURL: releaseNotesURL(for: "0.10.0"),
                features: [
                    WhatsNewFeature(
                        id: "ssh-sftp-forward-performance",
                        symbol: "bolt.horizontal.circle.fill",
                        tint: .blue,
                        title: String(localized: "Faster SSH Shells, Chunked SFTP & Port Forwarding"),
                        description: String(localized: "Replaced remaining busy-polling in NSRemoteShell with poll()-driven I/O, switched port forwards and SOCKS5 proxies to non-blocking write queues, moved terminal output to an O(1) ring buffer, added persistent-handle chunked SFTP downloads while skipping duplicate lstat round trips, and hardened transport teardown on fatal errors."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "pooled-mcp-telemetry-startup",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .teal,
                        title: String(localized: "Pooled MCP Commands, Lighter Telemetry & Faster Startup"),
                        description: String(localized: "Added a bounded LRU SSH connection pool for repeated MCP agent commands, switched NVIDIA GPU probes to compact CSV with skip caching, deferred startup background work past the first frame, moved store persistence to binary plists with O(1) lookups and debounced iCloud sync, and serialized MCP socket writes."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v033-perf-metal",
                        symbol: "sparkles",
                        tint: .purple,
                        title: String(localized: "AssistantKit v0.3.3: Faster Streaming, Metal FX & Export"),
                        description: String(localized: "Upgraded AssistantKit to v0.3.3 with O(1) streaming cursor slicing, 4-worker full-text search, inline Markdown decoration caching, isolated transcript redraws, async off-main-thread Metal dust pipeline warm-up with batched disintegration, async PNG/Markdown export, and progressive context-shrinking and MCP handshake fixes."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "unified-globe-ui-core-engines",
                        symbol: "globe.asia.australia.fill",
                        tint: .indigo,
                        title: String(localized: "Lower 3D Globe Memory, Smoother UI & Unified Core"),
                        description: String(localized: "Unified macOS and iOS Earth texture loading with single-appearance 2048 px caching and lazy flat-map/roughness decoding, reduced redundant UI redraws, paused menu-bar timers during display sleep, unified updater, sync, and CommonCrypto backup engines, and migrated iOS snippets to TamioEditor."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.9.0",
                releaseNotesURL: releaseNotesURL(for: "0.9.0"),
                features: [
                    WhatsNewFeature(
                        id: "resumable-multistream-sftp",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Resumable Multi-Stream SFTP & Link Resilience"),
                        description: String(localized: "Downloads of 4 MiB or larger now split automatically across up to 4 parallel SFTP streams with .tamio-part chunk resume manifests and auto-retry, while TCP keepalives, poll()-driven I/O, 512 KiB pipelined uploads, and immediate dead-session teardown keep transfers fast and prevent wedged sessions on lossy links."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v03-protocols-mcp",
                        symbol: "puzzlepiece.extension",
                        tint: .purple,
                        title: String(localized: "AssistantKit v0.3: Responses API, Hardened MCP & Config Sync"),
                        description: String(localized: "Upgraded AssistantKit to v0.3.0 with OpenAI Responses API (/responses), Anthropic automatic Prompt Caching, custom HTTP headers & JSON body fields, curated model catalog overrides, real API token & cache-hit reporting, Streamable HTTP/SSE MCP with Keychain headers and an in-app editor, reply version history, audio inputs, and JSON config import/export."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v03-export-templates",
                        symbol: "photo.badge.arrow.down",
                        tint: .teal,
                        title: String(localized: "Native Long-Image Export & Custom Chat Templates"),
                        description: String(localized: "Preview and export full conversations with Export Image… (380pt / 680pt / 1200pt presets and Light/Dark themes) powered by native MarkdownTextView capture, manage custom templates across macOS, iOS, and SSH Copilot with Manage Templates…, and use Compact Context and Copy as Markdown directly from conversation menus."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "apple-intelligence-full-tool-bridge",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "Universal Apple Intelligence Tool Bridging"),
                        description: String(localized: "On-device Apple Intelligence and Private Cloud Compute now automatically bridge every active Tamio SSH tool, Ops Skill, and external MCP server through Ask/Agent mode rules, in-place approval cards, and activity traces."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios-native-composer-zoom-glass",
                        symbol: "keyboard",
                        tint: .orange,
                        title: String(localized: "Native UIKit AI Composer, Zoom Transitions & Haptics"),
                        description: String(localized: "Replaced the iOS AI input with a native UIKit multiline composer featuring clipboard image and large-text paste, synchronized Liquid Glass tab-bar accessory morphing, overflow-free iOS 26/27 toolbars, iOS 18+ zoom transitions, and configurable haptic feedback strength."),
                        platform: .iOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.8.1",
                releaseNotesURL: releaseNotesURL(for: "0.8.1"),
                features: [
                    WhatsNewFeature(
                        id: "ssh-memory-leaks-fix",
                        symbol: "memorychip",
                        tint: .green,
                        title: String(localized: "Long-Running SSH Memory Leak Fixes"),
                        description: String(localized: "Fixed two libssh2 memory leaks in NSRemoteShell by releasing finished command channels immediately and shutting down quiet-link sockets before freeing sessions, plus fixed a debug AES CFString retain leak."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios-background-pause-sync",
                        symbol: "icloud.and.arrow.down",
                        tint: .blue,
                        title: String(localized: "Seamless iOS Resume & App Store iCloud Sync"),
                        description: String(localized: "Returning from the background pauses live-status polling without tearing down sessions or clearing cached metrics, iCloud KVS refreshes before reading and recognizes App Store builds, and username-less SSH keys display clear auth descriptions."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "macos15-symbol-crash-fix",
                        symbol: "sparkles.rectangle.stack",
                        tint: .orange,
                        title: String(localized: "macOS 15 Toolbar Stability & Core Updates"),
                        description: String(localized: "Pinned custom Lucide toolbar symbol icons to Medium scale to prevent macOS 15 crashes when opening Servers, updated Sparkle to 2.10.1, and refreshed iCloud KVS before each sync round."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "ghostty-engine-update-081",
                        symbol: "terminal.fill",
                        tint: .indigo,
                        title: String(localized: "Updated Ghostty Terminal Engine"),
                        description: String(localized: "Upgraded libghostty-spm to 2.2.2026120701 with font-thicken defaulting to off for crisper Latin and CJK strokes, alongside improved SSH identity labels across macOS and iOS."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.8.0",
                releaseNotesURL: releaseNotesURL(for: "0.8.0"),
                features: [
                    WhatsNewFeature(
                        id: "assistantkit-v02-native-composer",
                        symbol: "character.cursor.ibeam",
                        tint: .blue,
                        title: String(localized: "Native macOS Editor, Shortcuts & IME Safety"),
                        description: String(localized: "Replaced the macOS AI composer with a native NSTextView supporting CJK IME-safe Return handling, Return vs ⌘+Return send modes, clipboard image/file pasting, auto-attached large pasted text, and workspace shortcuts (⌘N, ⌘K, ⌘., ⌘⇧C)."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v02-media-pdf-vision",
                        symbol: "doc.richtext",
                        tint: .indigo,
                        title: String(localized: "PDF Import, PhotosPicker & Vision Guard"),
                        description: String(localized: "Attach PDFs as extracted text or rendered page images, pick photos natively on iOS, normalize images via ImageIO with EXIF/GPS privacy scrubbing, keep draft attachments across chat switches, and block accidental image sends to non-vision models."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v02-templates-export",
                        symbol: "photo.on.rectangle.angled",
                        tint: .teal,
                        title: String(localized: "Chat Templates & Image Snapshot Export"),
                        description: String(localized: "Start conversations from built-in Code Reviewer, Technical Writer, and Translator templates right from the New Conversation menu, and export single replies or full chats via Copy as Image and macOS Save Image…."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-v02-mcp-prompt-caching",
                        symbol: "puzzlepiece.extension",
                        tint: .purple,
                        title: String(localized: "External MCP Client & Prompt Caching Controls"),
                        description: String(localized: "Connect external HTTP/SSE MCP servers directly from macOS AI preferences to extend Agent tools with approval gating, tune 15-minute long-reasoning timeouts, custom system prompts, and Prompt Caching toggles, and eliminate lingering draft text after send."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.7.2",
                releaseNotesURL: releaseNotesURL(for: "0.7.2"),
                features: [
                    WhatsNewFeature(
                        id: "diagnostic-logs-refactor",
                        symbol: "doc.text.magnifyingglass",
                        tint: .indigo,
                        title: String(localized: "Unified Diagnostic Logs on iOS & macOS"),
                        description: String(localized: "Rebuilt Diagnostic Logs with a shared tee-pipe capture engine, structured parser, previous-run crash retention, and in-process OSLog inspection — featuring composable filters and three-line rows on iOS, plus a split-pane inspector under Settings › Diagnostics (⇧⌘L) on macOS."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "ios-home-long-run-performance",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .teal,
                        title: String(localized: "Cooler, Smoother Long-Running Home on iOS"),
                        description: String(localized: "Switched the iOS 3D Globe to on-demand Metal rendering (0 FPS at rest) with automatic texture cache eviction, gated Overview sampling to visible active tabs at 5-second intervals, removed continuous timers and shimmer animations, and prioritized visible server cards."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ssh-polling-and-lifecycle-stability",
                        symbol: "arrow.triangle.2.circlepath",
                        tint: .blue,
                        title: String(localized: "Faster Background Polling & Clean Thread Teardown"),
                        description: String(localized: "Background status checks now reuse recent counter baselines to skip redundant sleeps and static probes, iOS preserves active sessions across brief Control Center or Face ID interruptions, and SSH event-loop threads exit cleanly on disconnect."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "macos-pcc-entitlement-fix",
                        symbol: "lock.shield.fill",
                        tint: .purple,
                        title: String(localized: "Accurate Private Cloud Compute Detection"),
                        description: String(localized: "Fixed signed macOS builds reporting missing Private Cloud Compute entitlements by checking the running process’s code signature directly and reading Contents/embedded.provisionprofile."),
                        platform: .macOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.7.1",
                releaseNotesURL: releaseNotesURL(for: "0.7.1"),
                features: [
                    WhatsNewFeature(
                        id: "ios-more-home-log-polish",
                        symbol: "doc.text.magnifyingglass",
                        tint: .indigo,
                        title: String(localized: "Polished More Hub, Home Cards & Log Viewer"),
                        description: String(localized: "Redesigned More with a fleet & sync summary card and Ops Skills shortcut, rebuilt the diagnostic log viewer with session switching and level filters, gave Home server names a full-width row, and upgraded the 3D SSH flight HUD."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ios-software-update-ipa",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Native Software Update & IPA Export"),
                        description: String(localized: "Check GitHub Releases directly on iPhone and iPad with live download progress, SHA-256 verification, native Markdown release notes, and direct export to Files or Share Sheet for AltStore, SideStore, Feather, LiveContainer, and TrollStore."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "macos-software-update-redesign",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Redesigned Software Update & Reliable Restart"),
                        description: String(localized: "Native styled release notes, a hero version-transition header, and a 3-step Download, Verify & Restart progress dock with background support — plus fixes for hanging on \"Preparing restart…\"."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "macos-large-fleet-efficiency",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .teal,
                        title: String(localized: "Lower CPU & Smarter Polling for Large Fleets"),
                        description: String(localized: "Capped concurrent background SSH sessions, adaptive polling intervals by fleet size and focus, shared Home/Monitor sessions, instant first-reading Home cards, and lightweight idle rendering."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "bounded-ai-copilot-and-risk-fixes",
                        symbol: "macwindow.on.rectangle",
                        tint: .purple,
                        title: String(localized: "Bounded AI Copilot Panels & Accurate Risk Grading"),
                        description: String(localized: "Long multi-line SSH scripts now scroll cleanly inside live banners and approval cards without stretching floating windows or clipping buttons, and /dev/null redirections no longer trigger high-risk warnings."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-parity-and-optional-keys",
                        symbol: "sparkles",
                        tint: .orange,
                        title: String(localized: "AssistantKit Full Parity & Optional Local Keys"),
                        description: String(localized: "Unified macOS and iOS AI Assistant components under AssistantKit with Metal disintegration effects, custom Home sorting and Hide Offline, and optional API keys for Magpie and Ollama."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.7.0",
                releaseNotesURL: releaseNotesURL(for: "0.7.0"),
                features: [
                    WhatsNewFeature(
                        id: "ios-software-update-ipa",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Native Software Update & IPA Export"),
                        description: String(localized: "Check GitHub Releases directly on iPhone and iPad with live download progress, SHA-256 verification, native Markdown release notes, and direct export to Files or Share Sheet for AltStore, SideStore, Feather, LiveContainer, and TrollStore."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "macos-software-update-redesign",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Redesigned Software Update & Reliable Restart"),
                        description: String(localized: "Native styled release notes, a hero version-transition header, and a 3-step Download, Verify & Restart progress dock with background support — plus fixes for hanging on \"Preparing restart…\"."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "macos-large-fleet-efficiency",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .teal,
                        title: String(localized: "Lower CPU & Smarter Polling for Large Fleets"),
                        description: String(localized: "Capped concurrent background SSH sessions, adaptive polling intervals by fleet size and focus, shared Home/Monitor sessions, instant first-reading Home cards, and lightweight idle rendering."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "bounded-ai-copilot-and-risk-fixes",
                        symbol: "macwindow.on.rectangle",
                        tint: .purple,
                        title: String(localized: "Bounded AI Copilot Panels & Accurate Risk Grading"),
                        description: String(localized: "Long multi-line SSH scripts now scroll cleanly inside live banners and approval cards without stretching floating windows or clipping buttons, and /dev/null redirections no longer trigger high-risk warnings."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "assistantkit-parity-and-optional-keys",
                        symbol: "sparkles",
                        tint: .orange,
                        title: String(localized: "AssistantKit Full Parity & Optional Local Keys"),
                        description: String(localized: "Unified macOS and iOS AI Assistant components under AssistantKit with Metal disintegration effects, custom Home sorting and Hide Offline, and optional API keys for Magpie and Ollama."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.6.0",
                releaseNotesURL: releaseNotesURL(for: "0.6.0"),
                features: [
                    WhatsNewFeature(
                        id: "custom-sorting-hide-offline",
                        symbol: "line.3.horizontal.decrease.circle.fill",
                        tint: .blue,
                        title: String(localized: "Custom Server Sorting & Hide Offline"),
                        description: String(localized: "Reorder Home server cards by drag-and-drop, sort by Online First, Name, CPU, Memory, or Load, and hide offline hosts with a live hidden-count badge and one-tap restore."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "metal-disintegration-fx",
                        symbol: "sparkles",
                        tint: .purple,
                        title: String(localized: "Metal GPU Fluid Disintegration Animation"),
                        description: String(localized: "Deleting AI conversations or messages now plays a 2D Stable Fluids Metal particle disintegration effect with gentle haptics, respecting Reduce Motion."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "smoother-home-and-assistantkit",
                        symbol: "gauge.with.needle.fill",
                        tint: .teal,
                        title: String(localized: "Standalone AssistantKit & Faster Home Dashboard"),
                        description: String(localized: "Extracted the AI Assistant engine into Packages/AssistantKit, reduced Home card live subscriptions to one per card, and fixed overlapping AI History swipe cards on iOS."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.5.0",
                releaseNotesURL: releaseNotesURL(for: "0.5.0"),
                features: [
                    WhatsNewFeature(
                        id: "redesigned-macos-ai-assistant",
                        symbol: "sparkles",
                        tint: .purple,
                        title: String(localized: "Redesigned macOS AI Assistant"),
                        description: String(localized: "Integrated AI controls into the native macOS Liquid Glass toolbar, added a frosted-glass conversation rail with previews and pinned filters, brought official vector AI provider badges, and upgraded AI Providers into a two-column Master-Detail manager."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "ios-ai-dynamic-island",
                        symbol: "platter.filled.top.iphone",
                        tint: .indigo,
                        title: String(localized: "AI Assistant Dynamic Island & Live Activity"),
                        description: String(localized: "Stay updated while AI Assistant runs with a persistent Dynamic Island and Lock Screen activity showing live phase, elapsed timer, active SSH commands, target hosts, approval alerts, and one-tap deep linking."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "refined-about-and-geo-fixes",
                        symbol: "globe.asia.australia.fill",
                        tint: .blue,
                        title: String(localized: "Refined About Pages & Accurate Geo Flight"),
                        description: String(localized: "Polished macOS and iOS About pages, added local/LAN region flags, expanded GeoCatalog to 120+ countries for accurate SSH flight routes, and fixed an iOS swipe-to-delete crash."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.4.4",
                releaseNotesURL: releaseNotesURL(for: "0.4.4"),
                features: [
                    WhatsNewFeature(
                        id: "hang-free-ssh-ai-streaming",
                        symbol: "bolt.shield.fill",
                        tint: .purple,
                        title: String(localized: "Hang-Free SSH AI Streaming"),
                        description: String(localized: "Added async streaming backpressure and isolated historical messages from live replies so long SSH AI Copilot conversations stay smooth and never freeze mid-answer."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "faster-activity-cards-lower-cpu",
                        symbol: "gauge.with.needle.fill",
                        tint: .cyan,
                        title: String(localized: "Faster Activity Cards & Lower Idle CPU"),
                        description: String(localized: "Precomputed activity titles, SSH operations, and output line counts, removed per-frame JSON parsing and line splitting, and replaced heavy shimmer overlays with scene-aware breathing indicators."),
                        platform: .all
                    ),
                    WhatsNewFeature(
                        id: "offloaded-terminal-agent-io",
                        symbol: "cpu.fill",
                        tint: .green,
                        title: String(localized: "Offloaded Terminal Snapshots & Agent I/O"),
                        description: String(localized: "Moved terminal transcript capture, agent activity persistence, and background command redaction off the main thread, and fixed a secret-redaction regex slowdown."),
                        platform: .all
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.4.3",
                releaseNotesURL: releaseNotesURL(for: "0.4.3"),
                features: [
                    WhatsNewFeature(
                        id: "responsive-ai-assistant-mac",
                        symbol: "bolt.horizontal.circle.fill",
                        tint: .purple,
                        title: String(localized: "Hang-Free AI Settings & SSH Copilot"),
                        description: String(localized: "Moved Keychain checks, FoundationModels probes, context estimation, terminal snapshot redaction, and conversation loading off the main thread, and replaced huge model menus with searchable popovers."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "responsive-ai-assistant-ios",
                        symbol: "bolt.horizontal.circle.fill",
                        tint: .purple,
                        title: String(localized: "Faster, Non-Blocking AI Assistant"),
                        description: String(localized: "Cached Apple Intelligence readiness and Keychain lookups off the main thread, debounced draft saves, and moved conversation loading and Markdown parsing to the background."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "silky-ios-home",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .blue,
                        title: String(localized: "Silky-Smooth Home Feed & 2K 3D Globe"),
                        description: String(localized: "Consolidated per-card live status subscriptions, switched metric bars and sparklines to single-pass Canvas, loaded 2K Earth textures off the main thread, and paused offscreen 3D globe rendering."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "faster-macos-home-settings",
                        symbol: "gauge.with.dots.needle.67percent",
                        tint: .blue,
                        title: String(localized: "Lighter Home Dashboard, Settings & SFTP"),
                        description: String(localized: "Removed duplicate 3D globe and chart evaluation, paused offscreen globe and hidden Settings preview timers, cached external editor lookups and SFTP sorting, and moved MCP scans off the main thread."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "smarter-caches-memory",
                        symbol: "memorychip.fill",
                        tint: .teal,
                        title: String(localized: "Lower CPU & Memory Footprint Across Sessions"),
                        description: String(localized: "Cached VPS region detection and static date formatting, batched GeoIP backfills, guarded redundant status broadcasts, and added bounded LRU eviction to mobile server detail caches.")
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.4.2",
                releaseNotesURL: releaseNotesURL(for: "0.4.2"),
                features: [
                    WhatsNewFeature(
                        id: "dedicated-mcp-tab",
                        symbol: "link.circle.fill",
                        tint: .indigo,
                        title: String(localized: "Dedicated MCP Sidebar Tab & One-Click Install"),
                        description: String(localized: "Open MCP directly from the sidebar (⌘6) with redesigned equal-height cards and official brand icons for Claude Code, Codex CLI, Cursor, Claude Desktop, Windsurf, VS Code, and Gemini CLI — install in one click, verify live handshakes, and control Tamio via MCP."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "expanded-ai-context",
                        symbol: "memorychip.fill",
                        tint: .purple,
                        title: String(localized: "Expanded AI Context Window & Rolling Memory"),
                        description: String(localized: "Default 200K token budget (up to 1M), automatic in-place rolling compaction, head-and-tail tool output preservation, live context usage meter, 24K terminal scrollback capture, and default-on cross-session memory.")
                    ),
                    WhatsNewFeature(
                        id: "ios-ssh-flight-haptics",
                        symbol: "waveform.path.ecg",
                        tint: .cyan,
                        title: String(localized: "SSH Flight Animation Tactile Haptics"),
                        description: String(localized: "Synchronized CoreHaptics feedback across whole-earth dive, takeoff, orbital cruise, and touchdown during SSH connection flights — matching chart haptics, intensity preferences, and instant stop on skip."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "macos-auto-update",
                        symbol: "arrow.down.circle.fill",
                        tint: .blue,
                        title: String(localized: "Native macOS Auto-Updates via GitHub Releases"),
                        description: String(localized: "Automatic daily update checks against GitHub Releases with sidebar notices, streaming DMG downloads, SHA-256 verification, and one-click install and relaunch."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "mcp-app-management",
                        symbol: "macwindow.badge.plus",
                        tint: .teal,
                        title: String(localized: "Manage Tamio Sessions & Preferences Over MCP"),
                        description: String(localized: "Nine new approval-gated MCP tools let AI agents inspect app status and groups, open or close Terminal, Files, and Monitor tabs, navigate pages, and update safe preferences."),
                        platform: .macOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.4.1",
                releaseNotesURL: releaseNotesURL(for: "0.4.1"),
                features: [
                    WhatsNewFeature(
                        id: "ios-fleet-overview-4k-globe",
                        symbol: "globe.asia.australia.fill",
                        tint: .blue,
                        title: String(localized: "iOS & iPadOS Fleet Overview & 4K 3D Globe"),
                        description: String(localized: "Adaptive Home Fleet Dashboard with 4 KPI tiles, native RealityKit 4K NASA day/night 3D Globe with anchored region badges, 360° Flat Map, and Live Network charts."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ios-ssh-flight-live-ai",
                        symbol: "airplane.departure",
                        tint: .cyan,
                        title: String(localized: "4K Earth SSH Flight Animation & Live AI Banner"),
                        description: String(localized: "Cinematic 3D Earth flight route on SSH connect, pulsing live AI banner above the terminal, inline SSH ops cards, and interactive half-sheet Copilot passthrough."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "equal-height-offline-cards",
                        symbol: "rectangle.grid.2x2.fill",
                        tint: .indigo,
                        title: String(localized: "Equal-Height Cards Across Online & Offline"),
                        description: String(localized: "Server cards in every Home grid row now match height pixel-for-pixel across online, connecting, offline, and unmonitored states with a unified divider and Edit footer.")
                    ),
                    WhatsNewFeature(
                        id: "refined-telemetry-compact-list",
                        symbol: "list.bullet.below.rectangle",
                        tint: .teal,
                        title: String(localized: "Refined Telemetry, Compact & Table List Styles"),
                        description: String(localized: "Capacity sublabels on Telemetry ring gauges, richer CPU Trend sparklines with peak & traffic chips, health rails on Compact tiles, and a unified aligned table container for List view.")
                    ),
                    WhatsNewFeature(
                        id: "ios-geoip-region-picker",
                        symbol: "flag.fill",
                        tint: .orange,
                        title: String(localized: "Automatic VPS Region & IP GeoIP Picker"),
                        description: String(localized: "Background public-IP region backfill on Home plus a manual Region picker and one-click Detect from IP in Add/Edit Server."),
                        platform: .iOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.4.0",
                releaseNotesURL: releaseNotesURL(for: "0.4.0"),
                features: [
                    WhatsNewFeature(
                        id: "fleet-overview-globe",
                        symbol: "globe.asia.australia.fill",
                        tint: .blue,
                        title: String(localized: "Fleet Overview Dashboard & 4K 3D Globe"),
                        description: String(localized: "Toggle a live Home dashboard with 4 KPI tiles, a Metal PBR 4K NASA day/night 3D Globe with anchored region badges, a 360° interactive Flat Map, and aggregated Live Network charts.")
                    ),
                    WhatsNewFeature(
                        id: "detachable-ssh-copilot",
                        symbol: "macwindow.on.rectangle",
                        tint: .indigo,
                        title: String(localized: "Floating SSH AI Copilot & Live Ops Cards"),
                        description: String(localized: "Resize, expand, or pop out the terminal AI Copilot into a floating Always-on-Top window with live inline SSH command cards, collapsible output, and a terminal activity banner."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "mobile-ssh-copilot-live",
                        symbol: "sparkles.rectangle.stack.fill",
                        tint: .indigo,
                        title: String(localized: "Live SSH AI Copilot & Terminal Activity Banner"),
                        description: String(localized: "Keep interacting with your live SSH terminal behind the half-sheet Copilot, track live AI commands from a pulsing terminal banner, and expand inline SSH operation cards."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ssh-flight-route",
                        symbol: "airplane.departure",
                        tint: .cyan,
                        title: String(localized: "Cinematic 4K Earth SSH Flight Animation"),
                        description: String(localized: "Connecting to a remote server opens with the full 4K Earth, dives into your location, and tracks the airplane along a glowing 3D orbital arc to your VPS.")
                    ),
                    WhatsNewFeature(
                        id: "card-styles-monitor",
                        symbol: "square.grid.2x2.fill",
                        tint: .teal,
                        title: String(localized: "Selectable Card Styles & Refined Monitor"),
                        description: String(localized: "Switch Home cards between Standard, Telemetry, Compact, and List styles, and enjoy smooth sparkline curves, hover scrubbing, ring gauges, and live process/container indicators.")
                    ),
                    WhatsNewFeature(
                        id: "flowdown-ai-perf",
                        symbol: "sparkles",
                        tint: .purple,
                        title: String(localized: "Faster AI Streaming & Smoother Assistant"),
                        description: String(localized: "Length-adaptive streaming cadence, background Markdown parsing, cached transcripts, live thinking tails, and polished composer micro-interactions across macOS and iOS.")
                    ),
                    WhatsNewFeature(
                        id: "auto-vps-geoip",
                        symbol: "flag.fill",
                        tint: .orange,
                        title: String(localized: "Automatic VPS Region & Country Flags"),
                        description: String(localized: "Recognizes 3-letter/IATA codes, English and CJK country or city names, hostnames, and public IPs (skipping private/LAN addresses), with a manual Region picker in Server settings.")
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.3.1",
                releaseNotesURL: releaseNotesURL(for: "0.3.1"),
                features: [
                    WhatsNewFeature(
                        id: "whats-new-sheet",
                        symbol: "sparkles.rectangle.stack.fill",
                        tint: .blue,
                        title: String(localized: "What’s New on Every Update"),
                        description: String(localized: "A native welcome sheet highlights what changed after each update and on first setup, and can be reopened anytime from About or the app menu.")
                    ),
                    WhatsNewFeature(
                        id: "ios-live-activities-fix",
                        symbol: "platter.filled.top.iphone",
                        tint: .green,
                        title: String(localized: "Dynamic Island, Lock Screen & StandBy"),
                        description: String(localized: "Live Activities now stay in sync across Dynamic Island, Lock Screen, and StandBy with live CPU and memory updates and dimmed night-mode contrast."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ios-find-bar-fix",
                        symbol: "magnifyingglass.circle.fill",
                        tint: .teal,
                        title: String(localized: "Reliable Terminal Find Bar"),
                        description: String(localized: "Find in SSH terminals now toggles cleanly and includes a dedicated glass close button that dismisses search and the keyboard immediately."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "ai-assistant",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "Redesigned AI Assistant & Copilot"),
                        description: String(localized: "FlowDown-style streaming Markdown, folded Activity Summary with live Trace inspection, inline tool approvals, and quick command injection.")
                    ),
                    WhatsNewFeature(
                        id: "security-risk",
                        symbol: "lock.shield.fill",
                        tint: .green,
                        title: String(localized: "Secret Redaction & Command Risk Grading"),
                        description: String(localized: "Automatically scrubs private keys and tokens before AI calls, grades shell command risk locally, and supports Ask/Agent modes and per-host access rules."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "jump-socks",
                        symbol: "point.3.connected.trianglepath.dotted",
                        tint: .blue,
                        title: String(localized: "Native Jump Hosts & SOCKS5 Proxies"),
                        description: String(localized: "Chain connections through multi-hop Jump Hosts with per-hop host-key checks, and launch local SOCKS5 (-D) dynamic port forwards.")
                    ),
                    WhatsNewFeature(
                        id: "l10n-mac",
                        symbol: "globe",
                        tint: .orange,
                        title: String(localized: "Complete 5-Language Localization"),
                        description: String(localized: "Full English, Simplified Chinese, Traditional Chinese, Japanese, and Korean support across the app, terminal configuration, and shared modules."),
                        platform: .macOS
                    ),
                ]
            ),
            WhatsNewRelease(
                version: "0.3.0",
                releaseNotesURL: releaseNotesURL(for: "0.3.0"),
                features: [
                    WhatsNewFeature(
                        id: "ai-assistant",
                        symbol: "sparkles",
                        tint: .indigo,
                        title: String(localized: "Redesigned AI Assistant & Copilot"),
                        description: String(localized: "FlowDown-style streaming Markdown, folded Activity Summary with live Trace inspection, inline tool approvals, and quick command injection.")
                    ),
                    WhatsNewFeature(
                        id: "security-risk",
                        symbol: "lock.shield.fill",
                        tint: .green,
                        title: String(localized: "Secret Redaction & Command Risk Grading"),
                        description: String(localized: "Automatically scrubs private keys and tokens before AI calls, grades shell command risk locally, and supports Ask/Agent modes and per-host access rules.")
                    ),
                    WhatsNewFeature(
                        id: "jump-socks",
                        symbol: "point.3.connected.trianglepath.dotted",
                        tint: .blue,
                        title: String(localized: "Native Jump Hosts & SOCKS5 Proxies"),
                        description: String(localized: "Chain connections through multi-hop Jump Hosts with per-hop host-key checks, and launch local SOCKS5 (-D) dynamic port forwards.")
                    ),
                    WhatsNewFeature(
                        id: "sftp-mac",
                        symbol: "folder.badge.gearshape",
                        tint: .teal,
                        title: String(localized: "Safer SFTP, Session sudo & External Editors"),
                        description: String(localized: "Atomic writes with edit conflict detection, on-demand sudo SFTP, open remote folders in VS Code/Cursor/Zed, plus PuTTY .ppk and multi-client host import."),
                        platform: .macOS
                    ),
                    WhatsNewFeature(
                        id: "sftp-ios",
                        symbol: "folder.badge.gearshape",
                        tint: .teal,
                        title: String(localized: "Safer SFTP, Session sudo & .ppk Import"),
                        description: String(localized: "Atomic writes with edit conflict detection, session-only sudo for remote files, automatic PuTTY .ppk key conversion, and terminal folder sync."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "l10n-ios",
                        symbol: "globe",
                        tint: .orange,
                        title: String(localized: "5 Languages & Upgraded Live Activities"),
                        description: String(localized: "Full English, Simplified/Traditional Chinese, Japanese, and Korean localization, plus Dynamic Island, Lock Screen, and StandBy session status."),
                        platform: .iOS
                    ),
                    WhatsNewFeature(
                        id: "l10n-mac",
                        symbol: "globe",
                        tint: .orange,
                        title: String(localized: "Complete 5-Language Localization"),
                        description: String(localized: "Full English, Simplified Chinese, Traditional Chinese, Japanese, and Korean support across the app, terminal configuration, and shared modules."),
                        platform: .macOS
                    ),
                ]
            ),
        ]
    }
}

/// Tracks which version's What's New sheet has been shown on this device.
/// Stored in local `UserDefaults` (never synced via iCloud) so each Mac,
/// iPhone, and iPad introduces updates independently.
public enum WhatsNewStore {
    public static let lastSeenVersionKey = "sb.moe.tamio.lastSeenWhatsNewVersion"

    public static var lastSeenVersion: String? {
        UserDefaults.standard.string(forKey: lastSeenVersionKey)
    }

    public static func shouldPresent(for version: String = WhatsNewCatalog.currentAppVersion) -> Bool {
        #if DEBUG
            if ProcessInfo.processInfo.environment["TAMIO_PREVIEW_WHATS_NEW"] != nil {
                return true
            }
        #endif
        guard !version.isEmpty else { return false }
        return lastSeenVersion != version
    }

    public static func markSeen(version: String = WhatsNewCatalog.currentAppVersion) {
        guard !version.isEmpty else { return }
        UserDefaults.standard.set(version, forKey: lastSeenVersionKey)
    }
}

// MARK: - Apple-Native What's New Sheet (AppKit / UIKit)

#if os(iOS)
    import UIKit

    public struct WhatsNewSheet<Icon: View>: View {
        public let release: WhatsNewRelease
        public let showsCloseButton: Bool
        public let onContinue: () -> Void
        private let icon: () -> Icon

        public init(
            release: WhatsNewRelease = WhatsNewCatalog.currentRelease(),
            showsCloseButton: Bool = false,
            onContinue: @escaping () -> Void,
            @ViewBuilder icon: @escaping () -> Icon
        ) {
            self.release = release
            self.showsCloseButton = showsCloseButton
            self.onContinue = onContinue
            self.icon = icon
        }

        public var body: some View {
            WhatsNewIOSBridge(release: release, showsCloseButton: showsCloseButton, onContinue: onContinue, icon: AnyView(icon()))
                .ignoresSafeArea()
        }
    }

    private struct WhatsNewIOSBridge: UIViewControllerRepresentable {
        let release: WhatsNewRelease
        let showsCloseButton: Bool
        let onContinue: () -> Void
        let icon: AnyView

        func makeUIViewController(context _: Context) -> UINavigationController {
            let vc = WhatsNewIOSViewController(release: release, showsCloseButton: showsCloseButton, onContinue: onContinue, icon: icon)
            return UINavigationController(rootViewController: vc)
        }

        func updateUIViewController(_: UINavigationController, context _: Context) {}
    }

    @MainActor
    private final class WhatsNewIOSViewController: UIViewController {
        private let release: WhatsNewRelease
        private let showsCloseButton: Bool
        private let onContinue: () -> Void
        private let icon: AnyView

        private let scrollView = UIScrollView()
        private let headerStack = UIStackView()
        private var featureViews: [UIView] = []
        private var animated = false

        init(release: WhatsNewRelease, showsCloseButton: Bool, onContinue: @escaping () -> Void, icon: AnyView) {
            self.release = release
            self.showsCloseButton = showsCloseButton
            self.onContinue = onContinue
            self.icon = icon
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            scrollView.applySoftTopEdgeEffect()
            view.backgroundColor = .systemBackground
            navigationController?.setNavigationBarHidden(!showsCloseButton, animated: false)
            if showsCloseButton {
                let close = UIBarButtonItem(image: UIImage(systemName: "xmark"), style: .plain, target: self, action: #selector(continueTapped))
                close.accessibilityLabel = String(localized: "Done")
                navigationItem.rightBarButtonItem = close
            }

            let dock = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            dock.translatesAutoresizingMaskIntoConstraints = false
            let hairline = UIView()
            hairline.backgroundColor = .separator.withAlphaComponent(0.45)
            hairline.translatesAutoresizingMaskIntoConstraints = false
            dock.contentView.addSubview(hairline)

            var linkCfg = UIButton.Configuration.plain()
            linkCfg.title = String(localized: "View Full Release Notes")
            linkCfg.image = UIImage(systemName: "arrow.up.right")
            linkCfg.imagePlacement = .trailing
            linkCfg.imagePadding = 4
            linkCfg.preferredSymbolConfigurationForImage = .init(pointSize: 10, weight: .semibold)
            linkCfg.baseForegroundColor = RXNativeColor.accent
            let linkBtn = UIButton(configuration: linkCfg)
            linkBtn.addAction(UIAction { [release] _ in UIApplication.shared.open(release.releaseNotesURL) }, for: .touchUpInside)

            var ctaCfg = UIButton.Configuration.rxProminentGlass()
            ctaCfg.title = String(localized: "Continue")
            ctaCfg.baseBackgroundColor = RXNativeColor.accentSolid
            ctaCfg.baseForegroundColor = RXNativeColor.onAccent
            ctaCfg.cornerStyle = .capsule
            ctaCfg.buttonSize = .large
            let cta = UIButton(configuration: ctaCfg)
            cta.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)
            cta.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true

            let dockStack = UIStackView(arrangedSubviews: [linkBtn, cta])
            dockStack.axis = .vertical
            dockStack.spacing = 12
            dockStack.translatesAutoresizingMaskIntoConstraints = false
            dock.contentView.addSubview(dockStack)

            scrollView.alwaysBounceVertical = true
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scrollView)
            view.addSubview(dock)

            // Header
            let iconBox = UIView()
            iconBox.layer.cornerRadius = 64 * 0.2237
            iconBox.layer.cornerCurve = .continuous
            iconBox.clipsToBounds = true
            iconBox.layer.borderWidth = 0.5
            iconBox.layer.borderColor = UIColor.label.withAlphaComponent(0.12).cgColor
            iconBox.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([iconBox.widthAnchor.constraint(equalToConstant: 64), iconBox.heightAnchor.constraint(equalToConstant: 64)])
            let iconHost = UIHostingController(rootView: icon)
            addChild(iconHost)
            iconHost.view.backgroundColor = .clear
            iconHost.view.translatesAutoresizingMaskIntoConstraints = false
            iconBox.addSubview(iconHost.view)
            NSLayoutConstraint.activate([
                iconHost.view.leadingAnchor.constraint(equalTo: iconBox.leadingAnchor),
                iconHost.view.trailingAnchor.constraint(equalTo: iconBox.trailingAnchor),
                iconHost.view.topAnchor.constraint(equalTo: iconBox.topAnchor),
                iconHost.view.bottomAnchor.constraint(equalTo: iconBox.bottomAnchor),
            ])
            iconHost.didMove(toParent: self)

            let titleLbl = UILabel()
            titleLbl.text = String(localized: "What’s New in Tamio")
            titleLbl.font = .systemFont(ofSize: 30, weight: .bold)
            titleLbl.textColor = .label
            titleLbl.textAlignment = .center
            titleLbl.numberOfLines = 0

            let verPill = UILabel()
            verPill.text = "  \(String(localized: "Version \(release.version)"))  "
            verPill.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            verPill.textColor = RXNativeColor.accent
            verPill.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12)
            verPill.layer.cornerRadius = 11
            verPill.layer.masksToBounds = true
            verPill.heightAnchor.constraint(equalToConstant: 24).isActive = true

            headerStack.axis = .vertical
            headerStack.alignment = .center
            headerStack.spacing = 12
            headerStack.addArrangedSubview(iconBox)
            headerStack.addArrangedSubview(titleLbl)
            headerStack.addArrangedSubview(verPill)
            // Keep content at full contrast from frame 0; animating alpha from 0
            // leaves dark-mode copy dim or near-invisible when SwiftUI delays appearance.
            headerStack.alpha = 1
            headerStack.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 10)

            let featuresStack = UIStackView()
            featuresStack.axis = .vertical
            featuresStack.spacing = 22
            for feature in release.platformFeatures {
                let row = makeFeatureRow(feature)
                row.alpha = 1
                row.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 14)
                featuresStack.addArrangedSubview(row)
                featureViews.append(row)
            }

            let outer = UIStackView(arrangedSubviews: [headerStack, featuresStack])
            outer.axis = .vertical
            outer.spacing = 28
            outer.translatesAutoresizingMaskIntoConstraints = false
            scrollView.addSubview(outer)

            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: view.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: dock.topAnchor),

                outer.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: showsCloseButton ? 8 : 34),
                outer.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
                outer.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
                outer.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
                outer.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 28),
                outer.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -28),

                dock.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                dock.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                dock.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                hairline.leadingAnchor.constraint(equalTo: dock.leadingAnchor),
                hairline.trailingAnchor.constraint(equalTo: dock.trailingAnchor),
                hairline.topAnchor.constraint(equalTo: dock.topAnchor),
                hairline.heightAnchor.constraint(equalToConstant: 0.5),
                dockStack.topAnchor.constraint(equalTo: dock.topAnchor, constant: 12),
                dockStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
                dockStack.centerXAnchor.constraint(equalTo: dock.centerXAnchor),
                dockStack.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
                dockStack.leadingAnchor.constraint(greaterThanOrEqualTo: dock.leadingAnchor, constant: 24),
                dockStack.trailingAnchor.constraint(lessThanOrEqualTo: dock.trailingAnchor, constant: -24),
            ])
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            playEntranceIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            playEntranceIfNeeded()
        }

        private func playEntranceIfNeeded() {
            guard !animated else { return }
            animated = true
            if UIAccessibility.isReduceMotionEnabled {
                headerStack.transform = .identity
                featureViews.forEach { $0.transform = .identity }
                return
            }
            UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                self.headerStack.transform = .identity
            }
            for (idx, v) in featureViews.enumerated() {
                UIView.animate(withDuration: 0.42, delay: 0.04 * Double(idx + 1), usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                    v.transform = .identity
                }
            }
        }

        private func makeFeatureRow(_ feature: WhatsNewFeature) -> UIView {
            let iv = UIImageView(image: UIImage(systemName: feature.symbol))
            iv.preferredSymbolConfiguration = UIImage.SymbolConfiguration(hierarchicalColor: UIColor(feature.tint)).applying(UIImage.SymbolConfiguration(pointSize: 28, weight: .regular))
            iv.tintColor = UIColor(feature.tint)
            iv.contentMode = .scaleAspectFit
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([iv.widthAnchor.constraint(equalToConstant: 40), iv.heightAnchor.constraint(equalToConstant: 40)])

            let t = UILabel(); t.text = feature.title; t.font = .preferredFont(forTextStyle: .headline); t.textColor = .label; t.numberOfLines = 0
            let d = UILabel(); d.text = feature.description; d.font = .preferredFont(forTextStyle: .subheadline); d.textColor = .secondaryLabel; d.numberOfLines = 0
            let textStack = UIStackView(arrangedSubviews: [t, d]); textStack.axis = .vertical; textStack.spacing = 3

            let row = UIStackView(arrangedSubviews: [iv, textStack])
            row.axis = .horizontal; row.alignment = .top; row.spacing = 16
            return row
        }

        @objc private func continueTapped() { onContinue() }
    }
#else
    import AppKit

    public struct WhatsNewSheet<Icon: View>: View {
        public let release: WhatsNewRelease
        public let showsCloseButton: Bool
        public let onContinue: () -> Void
        private let icon: () -> Icon

        public init(
            release: WhatsNewRelease = WhatsNewCatalog.currentRelease(),
            showsCloseButton: Bool = false,
            onContinue: @escaping () -> Void,
            @ViewBuilder icon: @escaping () -> Icon
        ) {
            self.release = release
            self.showsCloseButton = showsCloseButton
            self.onContinue = onContinue
            self.icon = icon
        }

        public var body: some View {
            WhatsNewMacBridge(release: release, onContinue: onContinue, icon: AnyView(icon()))
                .frame(width: 480, height: 580)
        }
    }

    private struct WhatsNewMacBridge: NSViewControllerRepresentable {
        let release: WhatsNewRelease
        let onContinue: () -> Void
        let icon: AnyView

        func makeNSViewController(context _: Context) -> WhatsNewMacViewController {
            WhatsNewMacViewController(release: release, onContinue: onContinue, icon: icon)
        }

        func updateNSViewController(_: WhatsNewMacViewController, context _: Context) {}
    }

    @MainActor
    private final class WhatsNewMacViewController: NSViewController {
        private let release: WhatsNewRelease
        private let onContinue: () -> Void
        private let icon: AnyView

        init(release: WhatsNewRelease, onContinue: @escaping () -> Void, icon: AnyView) {
            self.release = release
            self.onContinue = onContinue
            self.icon = icon
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        override func loadView() {
            let root = WhatsNewMacRootView(frame: NSRect(x: 0, y: 0, width: 480, height: 580))
            root.wantsLayer = true
            view = root

            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false

            let doc = WhatsNewFlippedView()
            doc.translatesAutoresizingMaskIntoConstraints = false

            let iconHost = NSHostingView(rootView: icon)
            iconHost.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconHost.widthAnchor.constraint(equalToConstant: 56),
                iconHost.heightAnchor.constraint(equalToConstant: 56),
            ])

            let titleLbl = NSTextField(wrappingLabelWithString: String(localized: "What’s New in Tamio"))
            titleLbl.font = .systemFont(ofSize: 26, weight: .bold)
            titleLbl.textColor = RXNativeColor.ink
            titleLbl.alignment = .center

            let pill = NSTextField(labelWithString: "  \(String(localized: "Version \(release.version)"))  ")
            pill.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            pill.textColor = RXNativeColor.accent
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 9
            (view as? WhatsNewMacRootView)?.versionPill = pill

            let header = NSStackView(views: [iconHost, titleLbl, pill])
            header.orientation = .vertical
            header.alignment = .centerX
            header.spacing = 10

            let list = NSStackView()
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 18
            for feature in release.platformFeatures {
                let row = makeFeatureRow(feature)
                list.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }

            let outer = NSStackView(views: [header, list])
            outer.orientation = .vertical
            outer.alignment = .centerX
            outer.spacing = 24
            outer.translatesAutoresizingMaskIntoConstraints = false
            list.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true

            doc.addSubview(outer)
            scroll.documentView = doc

            let hairline = RXNativeHairlineView()
            hairline.translatesAutoresizingMaskIntoConstraints = false

            let linkBtn = NSButton(title: String(localized: "View Full Release Notes ↗"), target: self, action: #selector(openNotes))
            linkBtn.isBordered = false
            linkBtn.contentTintColor = RXNativeColor.accent
            linkBtn.font = RXNativeFont.body

            let contBtn = RXNativeButton(title: String(localized: "Continue"), style: .primary, target: self, action: #selector(continueTapped))
            contBtn.keyEquivalent = "\r"

            let footer = NSStackView(views: [linkBtn, NSView(), contBtn])
            footer.orientation = .horizontal
            footer.alignment = .centerY
            footer.translatesAutoresizingMaskIntoConstraints = false

            view.addSubview(scroll)
            view.addSubview(hairline)
            view.addSubview(footer)

            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: hairline.topAnchor),

                doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
                doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

                outer.topAnchor.constraint(equalTo: doc.topAnchor, constant: 28),
                outer.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
                outer.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 36),
                outer.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -36),

                hairline.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                hairline.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                hairline.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14),

                footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
                footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            ])
        }

        private func makeFeatureRow(_ feature: WhatsNewFeature) -> NSView {
            let iv = NSImageView()
            let base = NSImage(systemSymbolName: feature.symbol, accessibilityDescription: nil)
            iv.image = base
            iv.symbolConfiguration = NSImage.SymbolConfiguration.preferringHierarchical().applying(.init(pointSize: 22, weight: .regular))
            iv.contentTintColor = NSColor(feature.tint)
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([iv.widthAnchor.constraint(equalToConstant: 36), iv.heightAnchor.constraint(equalToConstant: 36)])

            let t = NSTextField(wrappingLabelWithString: feature.title)
            t.font = .systemFont(ofSize: 14, weight: .semibold)
            t.textColor = RXNativeColor.ink

            let d = NSTextField(wrappingLabelWithString: feature.description)
            d.font = .systemFont(ofSize: 12.5, weight: .regular)
            d.textColor = RXNativeColor.inkSecondary

            let text = NSStackView(views: [t, d])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 3

            let row = NSStackView(views: [iv, text])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 16
            return row
        }

        @objc private func openNotes() {
            NSWorkspace.shared.open(release.releaseNotesURL)
        }

        @objc private func continueTapped() {
            onContinue()
        }

        override func cancelOperation(_: Any?) {
            onContinue()
        }
    }

    private final class WhatsNewMacRootView: NSView {
        weak var versionPill: NSTextField? {
            didSet { updateColors() }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColors()
        }

        private func updateColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = RXNativeColor.surface.cgColor
                versionPill?.layer?.backgroundColor = RXNativeColor.accent.withAlphaComponent(0.12).cgColor
            }
        }
    }

    private final class WhatsNewFlippedView: NSView {
        override var isFlipped: Bool { true }
    }
#endif
