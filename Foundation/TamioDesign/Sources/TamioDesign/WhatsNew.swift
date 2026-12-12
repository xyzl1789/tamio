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
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.9.0"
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

// MARK: - Apple-Native What's New Sheet

public struct WhatsNewSheet<Icon: View>: View {
    public let release: WhatsNewRelease
    public let showsCloseButton: Bool
    public let onContinue: () -> Void
    private let icon: () -> Icon

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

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
        #if os(iOS)
            iosBody
        #else
            macOSBody
        #endif
    }

    #if os(iOS)
        private var iosBody: some View {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 28) {
                        VStack(spacing: 14) {
                            icon()
                                .frame(width: 64, height: 64)
                                .clipShape(.rect(cornerRadius: 64 * 0.2237, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 64 * 0.2237, style: .continuous)
                                        .strokeBorder(
                                            Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10),
                                            lineWidth: 0.5
                                        )
                                }
                                .shadow(
                                    color: Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14),
                                    radius: 12,
                                    x: 0,
                                    y: 5
                                )

                            Text(String(localized: "What’s New in Tamio"))
                                .font(.largeTitle.bold())
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(String(localized: "Version \(release.version)"))
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.rxAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(Color.rxAccentFill, in: Capsule())
                        }
                        .padding(.top, showsCloseButton ? 8 : 34)
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 8)

                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(Array(release.platformFeatures.enumerated()), id: \.element.id) { index, feature in
                                featureRow(feature, iconFontSize: 28, iconBox: 40)
                                    .opacity(appeared ? 1 : 0)
                                    .offset(y: appeared ? 0 : 12)
                                    .animation(
                                        reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86).delay(0.05 * Double(index + 1)),
                                        value: appeared
                                    )
                            }
                        }
                        .frame(maxWidth: 440, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                }
                .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                .toolbar(showsCloseButton ? .visible : .hidden, for: .navigationBar)
                .toolbar {
                    if showsCloseButton {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                onContinue()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.body.weight(.semibold))
                            }
                            .accessibilityLabel(String(localized: "Done"))
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    iosBottomDock
                }
                .onAppear { triggerAppearance() }
            }
        }

        private var iosBottomDock: some View {
            VStack(spacing: 12) {
                Link(destination: release.releaseNotesURL) {
                    HStack(spacing: 4) {
                        Text(String(localized: "View Full Release Notes"))
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.rxAccent)
                }

                iosContinueButton
            }
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                Divider().opacity(0.45)
            }
        }

        @ViewBuilder
        private var iosContinueButton: some View {
            let label = Text(String(localized: "Continue"))
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 34)

            if #available(iOS 26.0, *) {
                Button(action: onContinue) {
                    label
                }
                .buttonStyle(.glassProminent)
                .tint(Color.rxAccentSolid)
            } else {
                Button(action: onContinue) {
                    label
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.rxAccentSolid)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    #else
        private var macOSBody: some View {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 10) {
                            icon()
                                .frame(width: 56, height: 56)

                            Text(String(localized: "What’s New in Tamio"))
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.rxInk)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(String(localized: "Version \(release.version)"))
                                .font(.rxCaption.monospacedDigit())
                                .foregroundStyle(.rxAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Color.rxAccentFill, in: Capsule())
                        }
                        .padding(.top, 28)
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 6)

                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(release.platformFeatures.enumerated()), id: \.element.id) { index, feature in
                                featureRow(feature, iconFontSize: 24, iconBox: 36)
                                    .opacity(appeared ? 1 : 0)
                                    .offset(y: appeared ? 0 : 10)
                                    .animation(
                                        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86).delay(0.05 * Double(index + 1)),
                                        value: appeared
                                    )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 36)
                    }
                    .padding(.bottom, 24)
                }

                Hairline()

                HStack(spacing: RX.Space.s3) {
                    Link(destination: release.releaseNotesURL) {
                        HStack(spacing: 4) {
                            Text(String(localized: "View Full Release Notes"))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.rxBody)
                        .foregroundStyle(.rxAccent)
                    }

                    Spacer()

                    Button(String(localized: "Continue"), action: onContinue)
                        .buttonStyle(.rxPrimary)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .frame(width: 480, height: 580)
            .onExitCommand {
                onContinue()
            }
            .onAppear { triggerAppearance() }
        }
    #endif

    private func featureRow(_ feature: WhatsNewFeature, iconFontSize: CGFloat, iconBox: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: feature.symbol)
                .font(.system(size: iconFontSize, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(feature.tint)
                .frame(width: iconBox, height: iconBox, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title)
                    #if os(iOS)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    #else
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.rxInk)
                    #endif
                    .fixedSize(horizontal: false, vertical: true)

                Text(feature.description)
                    #if os(iOS)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    #else
                        .font(.system(size: 12.5))
                        .foregroundStyle(.rxInkSecondary)
                    #endif
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func triggerAppearance() {
        guard !appeared else { return }
        if reduceMotion {
            appeared = true
        } else {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                appeared = true
            }
        }
    }
}
