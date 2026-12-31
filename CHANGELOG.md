# Changelog

All notable changes to Tamio are documented in this file. The format is based
on [Keep a Changelog](https://keepachangelog.com); versions follow semver.
Each release's notes come from its section here: on the GitHub release, and in
the update window that offers it. A tag with no section here is not built.

Write new entries under **Unreleased**, as **Added**, **Changed**, **Fixed** or
**Removed**, each item opening with a bold phrase that says what changed for
the user. To release, rename that heading to the version and date
(`## [0.2.0] - 2026-11-02`), set `MARKETING_VERSION` to match, and tag
`v0.2.0`.

## [Unreleased]

## [1.1.3] - 2026-12-31

### Added
- **Ported the remaining Magpie client catalog and multi-method Ops agent installs.** Expanded the **Agents** catalog from 115 to **128** entries by porting all 13 remaining agents/clients from `yetone/magpie` (`amp`, `hindsight`, `proval`, `magpie`, `bob`, `catpaw`, `delta`, `dimcode`, `flowdown`, `kettu`, `kimi-code-desktop`, `lobehub`, `raft`, skipping system `curl` and internal `memory`) using existing bundled icons, and populated binaries for `fx` (with `0.x` filtering to avoid JSON viewer collisions), `morph`, `nanobot`, and `prime-agent`. Added `ServerAgentInstallOption` install method menus (native iOS action sheet / macOS `NSMenu`) across all 6 Ops agents—offering Docker, Podman, APT, Homebrew, official/legacy scripts, and Docker Swarm—plus Docker/Podman detection for `proval` and 5-language localizations.
- **macOS `.app` bundle, Linux desktop, and IDE extension detection.** Added `ServerAgentMacApp` scanning (`/Applications`, `~/Applications`, and one-level subdirectories via `PlistBuddy` with `CFBundleIdentifier` verification), `ServerAgentLinuxApp` directory checks (with marker rules separating `dsh` and DataElement `dsh-desktop`), and IDE extension globs (`zoo-code`, `copilot-jetbrains`, `air-ide`). Added `ServerAgentInstallMethod.appBundle` with `BIN > DOCKER > APP` precedence and disabled `updateCommand` / `uninstallCommand` for app bundles and extensions so desktop apps are never overwritten or deleted by CLI commands.
- **Dynamic file-mode right-click context menus in SFTP (#23).** Added dynamic context-menu actions matching file mode and selection in the SFTP file browser.

### Changed
- **Clearer “Up to date” and checking states on macOS and iOS Agents pages.** Added `ServerAgentStatus.isUpToDate` (requiring comparable semantic versions on both sides so non-semver Docker tags like `portainer/agent:lts` are not mislabeled). Installed rows now highlight updates in accent blue (`Latest vX.Y.Z` + active **Update** button), display green **Up to date** with a muted disabled capsule when current, and show **Checking updates…** in the summary header while fetching latest versions (widening iOS action/ring slots to `76pt` to prevent wrapping or truncation).

### Fixed
- **Fixed Ops agent detection and `zsh` glob aborts during SSH probing.** Added `[ -n "${ZSH_VERSION:-}" ] && setopt nonomatch 2>/dev/null || true` so unmatched globs never abort the probe on macOS/Linux `zsh` login shells. Expanded Ops agent detection with `/usr/sbin:/sbin` in `PATH`, common `/opt/...`, Debian `prometheus-node-exporter`, Homebrew, and `$HOME` paths, read-only `systemd` `ExecStart=` inspection (skipping wrapper binaries like `docker`/`sh`/`env`), independent `docker ps -a` and `podman ps -a` scans, underscore/hyphen/repo Docker pattern variants, and actual matched binary names for `--version`.
- **Fixed Dark Mode dynamic `CALayer` colors (#20), SFTP/no-metrics connection status (#21), and terminal syntax highlighting (#22).** Resolved dynamic layer colors under `effectiveAppearance`, distinguished connected SFTP/no-metrics hosts from connecting, and fixed SGR/CSI state tracking, chunk buffering, and Settings localization in terminal syntax highlighting.

## [1.1.2] - 2026-12-31

### Added
- **In-place agent installs, updates, and uninstalls with inline App Store progress rings.** Non-interactive agent actions on macOS and iOS now run directly over a dedicated streaming SSH connection (`ServerAgentCommandRunner`, 300s timeout, ANSI/CRLF stripping, cancelable, auto-rescan on success) with an **Open in Terminal** fallback for failures or interactive installers (`komari-agent`, `nezha-agent`). Clicking **Install** or **Update** (or **Update All**, run sequentially) turns that row’s button into an App Store–style circular progress ring with a centered stop square—tap the ring to cancel, tap the row or **View Log** to attach a live log sheet, and failed tasks open the log sheet automatically.
- **Dedicated Install Agents picker and live latest-version comparison.** Main **Agents** pages now show installed agents only alongside a `+` button and browse card opening an **Install Agents** sheet listing installable agents (AI and Ops filters). Installed rows show current and latest versions side by side (adding `remoteLatestCommand` for `agy` plus 19 additional verified npm/PyPI/GitHub/API latest-version sources, 51 total).

### Changed
- **Removed primary Site buttons and upgraded iOS detail pickers to native `UISegmentedControl`.** Dropped **Site** primary buttons from agent rows (keeping documentation links inside each row’s `⋯` menu) and replaced the custom frosted tab/filter capsules on the iOS server detail page (`Overview | Charts | Processes | Containers | Agents`), Agents filter bar, and Install Agents sheet with native iOS 26 `UISegmentedControl` controls carrying the real sliding Liquid Glass selection lens.

### Fixed
- **Fixed Lock Screen Live Activity rendering dark text on dark backgrounds.** Replaced static `@Environment(\.colorScheme)` color lookups inside `LockScreenLiveActivityView` and Quick Launch widget borders with dynamic `UIColor` trait providers matching `activityBackgroundTint`, keeping text, pills, icons, and progress bars legible in Dark Mode and Sleep Focus.
- **Fixed iOS execution sheet action buttons and delayed Done transition.** Switched **Copy Log** in the execution sheet to a `36pt` circular glass icon button so **Open in Terminal** never wraps onto two lines, and swapped the primary button to **Done** immediately on completion instead of waiting for background agent rescanning.

## [1.1.1] - 2026-12-30

### Added
- **Ported the full Magpie agent catalog and 252 brand icons.** Expanded the **Agents** tab on macOS and iOS from 11 entries to **115** (60 AI CLI Agents, 5 Ops Agents, and 50 Desktop & IDE Agents, covering all 109 built-in agents from `yetone/magpie` plus Aider and 5 telemetry/Docker ops agents). Imported 241 additional normalized icons into `AgentIcons.xcassets` (252 total), with `.plainText` / `.jsonVersion` latest-version checks for `grok`, `ante`, `pi`, and `penguin`, a compact `tamio_check` POSIX probe, and concise **Site** links for catalog-only entries without verified headless installers.

### Changed
- **Redesigned the iOS Agents page with native iOS 26 styling and aligned Liquid Glass buttons.** Replaced the gradient Hero card, colored borders, and Bento grid with neutral frosted `UIGlassEffect` 5-tab and 4-segment filter capsules (`All | AI | Ops | Apps`), borderless `26pt` continuous grouped cards with `72pt` inset separators, single-line agent titles with separate version/method and `Off PATH` lines, and pixel-aligned `66×30pt` Liquid Glass action capsules paired with `28×28pt` circular ellipsis menus on every row. Updated refresh and Update All controls to Liquid Glass, and synced the `Desktop & IDE` filter and `Site` button to macOS with 5-language localizations.

### Fixed
- **Fixed dark monochrome agent icons becoming invisible in Dark Mode.** Normalized `width="1em"` SVGs to explicit pixel dimensions and converted 101 pure monochrome vector icons (including dark-only SVGs such as `Air`) to template rendering for Light and Dark adaptation, while preserving full-color rendering on embedded-image SVGs.

## [1.1.0] - 2026-12-30

### Added
- **Magpie-inspired Agents tab with 1-to-1 brand icons and version management.** Added a 5th **Agents** tab on both macOS (`MonitorPage`) and iOS (`ServerDetailView`) covering 6 AI Agents (Claude Code, Codex CLI, OpenCode, Gemini CLI, Aider, OpenClaw) and 5 Ops Agents (Node Exporter, Beszel Agent, Komari Agent, Nezha Agent, Portainer Agent) with official bundled brand icons (`AgentIcons.xcassets`). Uses read-only SSH probing for installed binaries, versions, install methods (Official / npm / Homebrew / Docker), and `Off PATH` flags—deliberately omitting `ps` runtime scanning to avoid macOS GUI app false positives—pairs with client-side latest-version checks (npm / PyPI / GitHub Releases), and offers confirmed terminal **Install**, **Update**, **Update All**, **Uninstall**, copyable path chips, and 5-language localizations.

### Changed
- **iOS 26 Liquid Glass Bento redesign for the server detail Agents page.** Moved the 5-tab switcher into a dedicated interactive `UIGlassEffect` capsule bar beneath the navigation bar so server titles are never truncated, replaced the list with a gradient Hero overview card (overlapping brand-icon stack, scan/update controls), count-badged Liquid Glass filter capsules, elevated Installed cards with copyable path chips and inline actions, and a 2-column Bento catalog grid.
- **Completed Liquid Glass rollout across remaining macOS and iOS controls.** Migrated the remaining legacy solid buttons (`TerminalPage` Zmodem/password/inspect buttons, `HomeOverviewDashboard` region pills, `MacDiagnosticLogView`, `UpdateCenter`, `MacAssistantPopovers`, `MacTerminalAIPanel`, `SnippetEditorSheet`, `MacTerminalFindBar`) and the iOS `ServersView` `UISegmentedControl` density switcher to Liquid Glass.

### Fixed
- **Fixed macOS Light Mode button and Picker label contrast.** Added translucent capsule fills and borders inside `NSGlassEffectView.contentView` for `RXNativeButton` and `RXMailPickerPillNSView` (using solid brand accent for default selected pills) so white text stays crisp in Light Mode, inactive windows, and offscreen captures while preserving native glass refraction.
- **Fixed Agents scan stuck on error when opening before SSH connects.** Both platforms now observe `session.$phase` and automatically run the scan once connected.
- **Removed Codex CLI white background and fixed `1em` SVG sizing.** Replaced `width="1em"`/`height="1em"` with explicit `24×24` dimensions so macOS `actool` compiles crisp vectors, and switched Codex CLI to a transparent mark on a soft indigo squircle for seamless Light and Dark Mode display.

## [1.0.9] - 2026-12-30

### Changed
- **Upgraded macOS buttons and Picker bars to native macOS 26 Liquid Glass.** Migrated `RXNativeButton` (`.primary`, `.secondary`, `.tonal`, `.destructive`, keeping `.ghost` lightweight), `RXMailCategoryPickerView` / `RXMailPickerPillNSView` (wrapped in `NSGlassEffectContainerView` for single-pass GPU fusion), and SwiftUI `RXButtonStyle` (`.bordered`, `.primary`, `.danger`) to native `NSGlassEffectView` / `.glassEffect()` with no extra white rim layers, click pass-through directly to `NSButton`, and automatic fallbacks on macOS 14–15 or Reduce Transparency.

### Fixed
- **Fixed macOS “What’s New” sheet not closing when clicking Continue from Settings › About.** Added an explicit `onClose` callback to `MacWhatsNewSheet` and wired both AppKit `beginSheet` call sites (`AboutSettingsVC.openWhatsNew` and `MacAboutWindowVC.openWhatsNew`) to call `endSheet(sheet)`, since SwiftUI’s `@Environment(\.dismiss)` is disconnected from a host `NSWindow`.

## [1.0.8] - 2026-12-30

### Fixed
- **Fixed macOS sidebar icons and badges turning dark or faint in Dark Mode (#19).** Replaced eager `.labelColor.withAlphaComponent(...)` calls in `SidebarView.swift` (which AppKit flattened into a static Light-mode color `sRGB 0 0 0 0.8` whenever created before switching to Dark Mode) with dynamic `SidebarPalette` tokens, raised Dark Mode icon, tool-icon, badge, close-button, and section-header contrast, and refreshed icon/badge/selection tints inside `viewDidChangeEffectiveAppearance()`.

## [1.0.7] - 2026-12-30

### Added
- **Editable local and remote directory path bars in Files mode (#16).** Added an independent FileZilla-style address bar to each pane on macOS with direct typing/paste, Return to jump, `~` expansion on local panes, Tab directory autocomplete, per-pane MRU directory history persisted across launches, and clear error banners/border highlights for missing or unreadable paths.
- **Dynamic remote directory path completion and DIR/FILE badges (#11).** Added `RemotePathCompleter` using a short-lived cached on-demand SFTP listing so typing `cd /opt/wz`, `ls ./logs/`, or `cat /etc/ng` merges real remote subdirectories (with trailing `/`) and files into the macOS suggestion popup alongside history matches.
- **Theme-aware terminal ANSI syntax highlighting (#13).** Added `TerminalSyntaxHighlighter` (off by default, toggleable globally in Settings › Session or per session from the right-click menu) with Dracula, Tokyo Night, Catppuccin Mocha, Nord, and default light/dark palettes plus custom `keyword:#RRGGBB` rules. Highlights log levels, exceptions, timestamps, IPs/URLs, paths, and PIDs while skipping alt-screen TUI apps (`vim`, `htop`, `less`, `tmux`), preserving native ANSI colors, and leaving incomplete prompts untouched.
- **Zmodem (`rz` / `sz`) file transfer support on macOS (#15).** Added lossless raw-byte channel hooks in `NSRemoteShell` and a pure-Swift `ZmodemEngine` (CRC-16/CRC-32, `ZDLE` escaping, `ZHEX`/`ZBIN`/`ZBIN32` framing) that detects `**\x18B00` (`sz` download) and `**\x18B01` (`rz` upload), opens `NSOpenPanel`/`NSSavePanel`, shows a live transfer progress banner with cancel support, and cleanly restores the shell prompt.

### Fixed
- **Fixed Tab- and arrow-completed SSH commands not being saved to command history (#11).** `CommandInputTracker` now recovers the executed command line from the active visible terminal prompt on Return when shell Tab completion or arrow history recall invalidated naive local line tracking (while continuing to suppress password prompts).

## [1.0.6] - 2026-12-30

### Added
- **Added Clear All to the macOS terminal right-click menu.** Clears scrollback, visible viewport, active search highlights, and jumps to the bottom in one action, localized in English, Simplified Chinese, Traditional Chinese, Japanese, and Korean (#14).

### Fixed
- **Fixed macOS crashing when opening Mouse & Clipboard settings (#17).** Replaced temporary width constraint activation and `fittingSize` inside `RemoteClipboardSettingsMacBridge.sizeThatFits` with pure `NSString.boundingRect` measurement, and guarded four sibling AppKit bridges (`ConfigErrorBarMacBridge`, `ConfigKeybindingListMacBridge`, `MonitorDashboard`, `MonitorCards`) against mutating active constraints while mounted in a window.
- **Fixed Clear Screen doing nothing on SSH sessions and Reset sending escape bytes as remote input (#14).** Wired local Ghostty output for SSH sessions so Clear Scrollback sends `ED 3` locally without touching the remote shell, Clear Screen clears the visible viewport immediately before sending `^L` to redraw the prompt, and Reset sends `RIS` locally instead of writing `ESC c` to remote stdin.
- **Fixed low-contrast command suggestions and inline ghost text under dark terminal themes (#12).** Keyed `CommandSuggestionPopupNSView` and inline ghost text off actual terminal canvas luminance (`TamioTerminalAppearance.isDark`) rather than macOS system appearance alone, introduced an explicit high-contrast sRGB palette with distinct selected and hover states, and refreshed colors live on theme changes.
- **Fixed macOS AI Assistant crashing while dragging or resizing the window.** Removed live Auto Layout constraint activation and `fittingSize` / frame mutation inside `sizeThatFits` across `MacLiveSSHOperationStripNSView`, `MacAssistantLiveSSHStripNSView`, and `TerminalLiveAIBannerNSView`, measuring wrapped command text purely with `NSString.boundingRect` instead.
- **Fixed macOS SSH AI Copilot quick-action cards requiring multiple clicks.** Set `mouseDownCanMoveWindow = false`, `acceptsFirstMouse = true`, and full-bounds `hitTest` on `AIPanelQuickCardNSView`, added a pointing-hand cursor and press flash, and guarded against rapid double triggers while terminal context captures.
- **Removed the top inner shadow/refraction band from iOS Home overview cards.** Switched `MobileDashboardCard` from `RXGlassSurfaceView` (iOS 26 `UIGlassEffect` + top rim/ambient layers) to clean native `secondarySystemGroupedBackground` cards with a `0.5pt` hairline border in Light and Dark mode.

## [1.0.5] - 2026-12-30

### Added
- **Added model-matched brand icons across the AI Assistant on macOS and iOS.** Updated `AIModelVendor.detect(for:)` to inspect the leaf model segment before falling back to path prefixes so routed IDs such as `auto/deepseek-v4.1-flash`, `github-copilot/gemini-4-hydrogen`, and `openrouter/anthropic/claude-sonnet-4-6` resolve to their real model family (and mapped `gemini`, `claude`, `openrouter`, `ollama`, and `magpie` keys). Displayed matching `AIProviderInlineIcon` / `AIProviderInlineIconNSView` glyphs in AI reply footers, macOS and iOS toolbar/welcome model pills, and gateway/router model pickers.

### Fixed
- **Fixed sent attachment chips leaving a wide gap above right-aligned user bubbles on macOS.** Changed `MessageAttachmentsView` from an always-expanding horizontal `ScrollView` to `ViewThatFits(in: .horizontal)` so chips hug tightly next to the user message bubble when they fit and fall back to horizontal scrolling only when they overflow.
- **Fixed the iOS Home Live Network card title and captions being clipped and empty-state hint truncating.** Replaced the hardcoded `intrinsicContentSize` height in `MobileHomeOverviewDashboardUIView` with dynamic `rootStack` `systemLayoutSizeFitting` measurement via `sizeThatFits(_:uiView:context:)`, added `.required` vertical compression resistance to card headers, captions, stats, and footer, pinned the footer minimum height to `12pt` so the first sample never steals space from Upload/Download captions, and set `preferredMaxLayoutWidth` on `distHintLabel` so it wraps cleanly without ellipsis.
- **Fixed macOS AI Assistant composer hiding characters typed past ~240–260pt and interrupting CJK IME composition.** Moved off-width height probing in `MacComposerScrollView` onto a scratch TextKit 1 measurer so SwiftUI `sizeThatFits` probes never shrink the live `textContainer` (which wrapped subsequent text onto hidden lines below a 1-line clip rect), kept `cachedPreferredHeight` bound to the live width, stopped `updateNSView` from clobbering active `hasMarkedText()` IME composition or dropping first responder on unsolicited `requestedFocus` flips, and called `scrollRangeToVisible` after typing.

## [1.0.4] - 2026-12-29

### Changed
- **Improved AI composer legibility and upgraded Copilot suggestion cards and Home card terminal buttons to iOS 26 Liquid Glass.** Brightened placeholder and toolbar icon/label contrast in `IOSComposerTextView` and `QuickSettingBarView` so controls stay clear over translucent Liquid Glass sheets, wrapped SSH AI Copilot empty-state suggestions inside `RXGlassContainerView` with interactive `RXGlassSurfaceView` cards, and switched all four Home server card `>_` terminal buttons (`makeTerminalButton`) to tinted `.rxProminentGlass()` squircles.
- **Upgraded iOS buttons, AI Assistant skills capsules, composer controls, and headers to iOS 26 Liquid Glass.** Added shared `.rxProminentGlass()` / `.rxGlass()` UIKit helpers and `.appleGlassButton()` / `.appleGlassCapsule(tint:)` SwiftUI helpers (falling back cleanly to `.filled()` / `.tinted()` / `.bordered()` on iOS 17–25) and migrated all action, filter, card, empty-state, backup, lock-screen, and What's New buttons. Refined the SSH AI Copilot header with a live status dot for connected hosts and soft tinted glass toggles complementing Done, upgraded the standalone AI Assistant toolbar, top pinned skills strip, browse/history capsules, and tab bar accessory buttons with `ellipsis`, `GlassEffectContainer`, and Liquid Glass, and upgraded `QuickSettingBarView` / `AssistantSendStopButton` (`+`, `Tools`, skills, context, voice, dismiss keyboard, send/stop) inside `AssistantUI` to interactive Liquid Glass on iOS 26+.

### Fixed
- **Fixed iOS SSH AI Copilot header bar still stretching vertically in v1.0.2/v1.0.3 and unified its background with the sheet.** Raised the compact hugging constraints on `headerBar` and `liveStrip` from priority `200` to `900`, set `emptyScroll` and `transcriptHost` (`sizingOptions = []`) to vertical priority `50`, removed the competing `composerHug` constraint so the header always stays `44pt` tall, and made `headerBar` transparent with a hairline divider so the navigation bar, context header, and body share one seamless surface in Light and Dark mode.

## [1.0.3] - 2026-12-29

### Added
- **Added Quick Launch Home Screen and Lock Screen widgets (`TamioQuickLaunchWidget`).** Includes `systemSmall` (with enlarged quick-action pills), `systemMedium` (2×2 Bento grid for Overview, Servers, AI Assistant, and Sessions), `accessoryCircular`, and `accessoryRectangular` widgets styled with native `systemGroupedBackground` canvas and `secondarySystemGroupedBackground` cards, subtle hairline borders, an adaptive vector Tamio mark, `tamio://` deep links, 5-language strings, and zero extra entitlements.

### Changed
- **Refined Dynamic Island and Lock Screen / Notification Banner Live Activity UI.** Matched Dynamic Island status dot rings to pure black, replaced crowded compact badges with clean icons and a precisely sized `21pt` circular CPU progress ring, upgraded expanded SSH and AI sections with glass telemetry mini-cards and an amber **Review** approval cue, prevented vertical clipping on phase badges and timer pills, and switched Lock Screen / Notification banners to adaptive Light & Dark translucent surfaces with AOD dimming.

## [1.0.2] - 2026-12-29

### Fixed
- **Fixed iOS SSH AI Copilot header bar stretching vertically on short or empty conversations.** Replaced the outer vertical `UIStackView` in `TerminalAICopilotViewController` with direct Auto Layout constraints and low-priority hugging constraints on the header bar, live SSH strip, and composer so the header always stays compact at the top and the transcript/empty state fills all remaining space.
- **Isolated SSH AI Copilot conversations per terminal on macOS and iOS.** Opening AI Copilot no longer rewrites the global active conversation's server scope to the current host; each terminal keeps its own `copilotConversationID` across reopening, server switching, and macOS pop-out/dock-back. Fixed iOS `TerminalAICopilotSheet` failing to remount its hosted transcript and composer after creating a new or templated conversation, cleared drafts on session switches, and scoped `setTargetScope`'s on-device context reset to the target conversation.

## [1.0.1] - 2026-12-29

### Added
- **Quick-close buttons and Close All Sessions on macOS and iOS.** Adds hover `×` close buttons on macOS sidebar session rows and sub-terminal rows (fading out trailing tool icons with no overlap), a Close All Sessions button and context menu on the `Sessions` header, and a `Close All Sessions` menu action across macOS sidebar menus, iPad top tab strip context menus, and the iOS tab switcher.

### Fixed
- **Fixed untappable close (`×`) buttons on the iPad top terminal tab strip.** Moved each tab's close button out of its non-interactive label stack so taps register reliably.

## [1.0.0] - 2026-12-29

### Added
- **Smart command history suggestions and autocomplete on macOS and iOS.** Tracks executed SSH commands per server in `CommandHistoryStore` with real-time prefix and fuzzy matching ranked by recency and frequency, an inline ghost preview and pooled suggestion popup with `Tab`/`Enter` completion on macOS, a compact touch suggestion strip above the keyboard bar on iOS, and a toggle in Session Settings.
- **SecureCRT-style per-session terminal logging on macOS and iOS.** Adds `TerminalSessionLogger` backed by a serial background queue with streaming UTF-8-safe ANSI cleanup, customizable save directory (macOS default `~/Documents/Tamio Logs`, iOS `Documents/SessionLogs`), customizable filename templates (`{name}`, `{host}`, `{date}`, `{time}` with collision avoidance), optional auto-record on SSH connect, live pulsing red `REC` badges, macOS toolbar (`⌥⌘L`) / context menu / Finder reveal, and an iOS saved logs browser with Files access and Share Sheet export.
- **Expanded localized macOS terminal right-click menu and live SSH encoding switching.** Adds Copy Command, Copy Current Line, Paste Selected Text (preserving the clipboard), a 7-color highlight dot bar, Highlight Text…, Clear Highlight, Find…, Search Online (Google / GitHub / Stack Overflow / DuckDuckGo), Clear Scrollback, Clear Screen, Select All, Previous/Next Command navigation, Send Ctrl+C / Ctrl+D, live `NSRemoteShell` channel encoding switching (`UTF-8`, `GB18030 / GBK`, `Big5`, `Shift-JIS`, `ISO-8859-1` with safe UTF-8/Latin-1 fallback), Session Log actions, Reconnect, and Reset.
- **Minimalist layered vector app icon (`Resources/Tamio.icon`) with Light, Dark, and Tinted appearances.** Uses pure porcelain white (`#FFFFFF`) in Light mode and obsidian (`#11121A`) in Dark mode with closed-fill vector artwork compiled natively for macOS and iOS 26.
- **Brand-tinted OS distribution thumbnail badges across Home, Servers, Inspector, and Monitor.** Adds `OSLogo.platformTintColor(for:)` across 12 Linux/BSD distributions on both macOS and iOS.

### Changed
- **Refreshed macOS and iOS UI with native AppKit/UIKit controls, motion, and soft progressive blur.** Upgrades Home cards across all four styles, Bento server cards, unified Mail-style category pickers, macOS 26-styled MCP hub with full-bleed scrolling, iOS 26 soft progressive blur navigation bars across 42 scrollable views (`applySoftTopEdgeEffect()`), iOS 18+ Zoom Transitions, and smooth animated numeric counters.
- **Synced `TamioLogo.png` with the new minimalist vector icon** as a full-bleed `512×512` asset (`393 KB → 56 KB`) used in READMEs and iOS welcome/about/settings/update views.
- **Optimized command suggestion typing latency.** Uses a pooled 8-row popup with arithmetic frame layout, cached fonts and caret geometry, pure `[UInt8]` ASCII matching fast paths, and UTF-8-boundary-safe trailing output slicing.

### Fixed
- **Improved SSH auth reliability on slow PAM / EulerOS servers and fixed terminal theme vs preview mismatches.** `NSRemoteShell` now checks advertised auth methods first, uses separate 15-second deadlines for `password` and `keyboard-interactive` instead of sharing one 8-second timer, and recognizes Chinese `密码`/`口令` and `passphrase` prompts. macOS frosted glass (`RXGlass`) now defaults to off and raises `terminalOpacity` from `0.3` to `0.82` when enabled, while `TamioTerminalAppearance` resolves active theme luminance so live sessions match the Settings preview.
- **Fixed macOS Monitor Load card vertical stretching and Menu Bar popover clipping.** Decoupled the two-column dashboard layout with direct Auto Layout constraints, enforced required vertical hugging on monitor cards, collapsed overflowing Docker network interfaces behind a **Show all N interfaces** toggle (6 on Monitor, 4 in Menu Bar), stopped rebuilding `MonitorFactsNSView` on every 3-second tick, widened the Menu Bar popover to `408pt` with `sizingOptions = []`, and stacked compact throughput peak labels above their sparklines with no overlap or clipping.
- **Fixed a macOS `NSTextField.updateConstraints` layout-cycle crash** in the terminal suggestion popup and inline ghost preview by constructing manually framed labels with `translatesAutoresizingMaskIntoConstraints = true`, `preferredMaxLayoutWidth = 0`, and cached width measurements.
- **Fixed iOS modal sheet dismissal and reported UI issues** across Add Server sheets, dark-mode What's New text contrast, Home dashboard shadow stripes, and trend chart rendering.

## [0.11.0] - 2026-12-27

### Changed
- **Updated `Packages/AssistantKit` to v0.4.0 (`MarkdownView` 4.9.4 / `Litext` 3.8.3) with stop-reason hints, branch trees, origin-bound API keys, crash-recovery checkpoints, and reasoning search.** Adds inline length-limit truncation banners (`LLMStopReason`), memoized 70% Prompt Caching trim anchors and cache-reset notices (backed by deterministic `AssistantEndpointSecurity.stableHash` for Tamio's host-scope fingerprint), endpoint-origin Keychain binding with **Trust Endpoint** confirmation UI and recursive credential redaction, throttled streaming crash-recovery checkpoints, tool-generated file cards with sandboxed HTML previews, non-destructive downstream branch trees with `< n/m >` switchers and `.assistantconv` archives, optional reasoning full-text search toggles on macOS (`MacAssistantSidebar`) and iOS (`AssistantIOSHistoryView`), universal drag-and-drop in the composer, non-conflicting macOS shortcuts (`⌘D`, `⌘E`, `⇧⌘R`, `⇧⌘S`, `⌘R`, `⌘L`, keeping `⌘T` for new SSH terminal tabs), and iOS keep-awake (`assistantKeepAwake`) while AI replies stream in `AssistantView` and `TerminalAICopilotSheet`, while preserving Tamio's bounded multi-line command scroll containers (`AssistantBoundedScrollView`).

### Fixed
- **Password logins now fall back to `keyboard-interactive` and report real failure details.** `NSRemoteShell` now falls back to `libssh2_userauth_keyboard_interactive_ex` when a server rejects direct `password` authentication on a healthy connection and advertises `keyboard-interactive` (for example OpenSSH with PAM / `ChallengeResponseAuthentication`), preserves the real `libssh2` error and accepted auth methods when sign-in still fails, and surfaces `shell.getLastError()` in the macOS/iOS server editors, terminal, and SFTP failure messages instead of showing a generic wrong-password error.
- **Fixed a crash when the last reference to a terminal session was released on an SSH worker thread.** The session now hands its main-actor presentation back to the main actor before releasing it, so Ghostty's surface teardown never runs off the main thread.

## [0.10.0] - 2026-12-12

### Changed
- **Faster interactive SSH shells, SFTP browsing/downloads, and port forwarding.** Replaced remaining `usleep` busy-polling in `NSRemoteShell` with `poll()` on `libssh2` block directions, switched local/remote/dynamic port forwards to non-blocking write queues and asynchronous SOCKS5 handshakes, eliminated duplicate SFTP `lstat` and path-resolution round trips, added persistent-handle chunked SFTP downloads with 10 Hz throttled progress updates, moved terminal output writes off the main thread with an O(1) ring transcript buffer, and reduced SFTP directory sorting overhead.
- **Lower server telemetry overhead and faster repeated MCP agent commands.** Switched NVIDIA GPU probes from verbose XML (`nvidia-smi -q -x`) to a compact 10-column CSV query with automatic skip caching on non-GPU/Darwin hosts and static CPU-core caching, optimized `/proc` parsing, added a bounded LRU SSH connection pool (`SSHConnectionPool`) with credential- and jump-chain-scoped keys for MCP/agent commands, and precompiled `CommandRiskClassifier` patterns and shared `ISO8601DateFormatter` instances.
- **Faster app startup, smoother store persistence, and quieter iCloud sync.** Deferred background sync, live monitoring, MCP bridge, and update startup work until after the first frame, switched encrypted store persistence to binary plists with FIFO-ordered background writes and O(1) ID lookups, cached the hardware AES key and known-hosts index in memory, and debounced iCloud sync while ignoring local-only connection timestamp changes.
- **Lower 3D globe memory usage, fewer SwiftUI redraws, and lower idle energy use.** Unified macOS and iOS Earth texture generation with single-appearance 2048 px thumbnail caching, lazy flat-map and roughness material decoding, and iOS memory-warning eviction; reduced redundant Home card filtering, Monitor/Files view invalidations, and main-thread font enumeration; paused menu-bar animation timers while displays sleep; throttled AI live-activity updates; and replaced full-text `NSCache` keys in `AssistantMarkdownView` with SHA-256 digests.
- **Faster local builds, parallel CI releases, and smoother website preview updates.** Defaulted local macOS Debug builds (`build-macos.sh`) to the host architecture (keeping Release universal, opt-in `UNIVERSAL=1`), parallelized iOS/macOS release jobs with SwiftPM/Sparkle caching and automated Swift package tests in GitHub Actions, enabled cache headers on hash-stamped website CSS/JS assets, and switched the `tamio.sh` live fleet preview to in-place SVG updates.
- **Unified shared updater, synced-settings, backup, and fleet-overview engines across macOS and iOS.** Extracted `GitHubReleaseUpdater`, `SyncedSettingsCore`, `TamioBackupEngine` (accelerated with CommonCrypto PBKDF2-HMAC-SHA256), and shared `EarthTextureGenerator` / `FleetOverviewShared` models into `TamioModule`, `TamioAssistant`, and `MachineStatusView`.
- **Updated `Packages/AssistantKit` to v0.3.3 for faster streaming, Markdown rendering, Metal disintegration, and long-image export.** Incorporates upstream v0.3.1–v0.3.3 performance and modularization upgrades across `AssistantKit` and `AssistantUI`: debounced per-conversation disk writes with 4-worker full-text search, O(1) `BalancedEmitter` cursor slicing, incremental `ConversationContextBuilder` pruning, 12-session `AssistantManager` LRU lookup, persistent streaming `URLSession` and `Base64EncodingCache`, `MarkdownView` inline decoration caching and bounded 160-entry / 24 MB Markdown + 48 MB decoded image caches, isolated `@Observable` invalidation boundaries, lazy `ShareLink` Markdown transferables and async Markdown/PNG capture (`exportMarkdownAsync`, `renderPNGDataAsync`) across macOS and iOS, and async off-main-thread Metal dust pipeline warm-up with single-pass batched disintegration while preserving Tamio's bounded multi-line command scroll containers (`AssistantBoundedScrollView`).

### Fixed
- **Fixed SSH session transport teardown, socket-writer races, and hardware-key handle leaks.** Ensured `NSRemoteShell` disconnects immediately on fatal transport failures with balanced `NSProcessInfo` activity assertions, serialized MCP Unix-socket writes and closes per client with UTF-8 boundary-safe output tailing, fixed a missing `IOObjectRelease` leak in `AES.swift`, and ensured `KnownHosts.forget` broadcasts updates and evicts stale pooled connections.
- **Resolved `AssistantKit` v0.3.3 safety, concurrency, and progressive context-shrinking issues.** Includes upstream fixes for `AssistantImageProcessor` pointer lifetime, zero-copy WAV parsing in `AssistantAudioProcessor`, CRLF preservation in `AssistantCitationResolver`, finite/range-checked `AssistantJSONValue` conversions, `AssistantLocalInferenceQueue` offload exclusion, `AssistantMCP` handshake coalescing and 401 retry guards, `CADisplayLink` retain cycle cleanup, a 32 MP / 16,384 px ceiling on long-image export, Xcode 26 / Swift 6.3 iOS type-checker compatibility in provider views, and a fix in `ConversationContextBuilder` so progressive tool-output shrinking continues into tighter tiers instead of breaking early on Tier 1.

### Removed
- **Removed unused vendored dependencies (`XMLCoder`, `CodeMirrorUI`, `StripedTextTable`).** Migrated the iOS snippet editor to the native `TamioEditor` component and cleaned unused workspace and project references.

## [0.9.0] - 2026-12-12

### Added
- **Resumable, multi-stream SFTP downloads for large files.** Downloads stage into `.tamio-part` files with per-chunk resume manifests, automatically split files of 4 MiB or larger across up to 4 parallel work-stealing SFTP streams (2 over jump hosts or `ProxyCommand`), auto-retry dropped chunks, and resume completed chunks on retry instead of restarting from zero.

### Changed
- **Updated `Packages/AssistantKit` to v0.3.0 (`MarkdownView` 4.9.1) and integrated its new protocol, MCP, capture, template, and iOS composer capabilities across macOS and iOS.** Adds OpenAI Responses API (`/responses`), Anthropic automatic Prompt Caching breakpoints, `developer` role, `preservedThinking`, `extraFields` passthrough, custom HTTP headers & additional JSON body fields, curated `AIModelCatalog` with manual capability overrides, real API token & cache-hit reporting, hardened Streamable HTTP/SSE MCP transport with Keychain-stored sensitive headers and a dedicated MCP server editor sheet on macOS and iOS, non-destructive reply version history, externalized binary attachment storage, multimodal audio input and live streaming generated-image rendering, Markdown-aware citations, and JSON configuration import/export in AI preferences. Wires **Export Image…** (`AssistantConversationExportSheet` with `380pt`/`680pt`/`1200pt` presets, Light/Dark preview, and native `MarkdownTextView` capture), **Manage Templates…** (`AssistantChatTemplatesSheet` plus SSH/Ops built-in templates), **Compact Context** and **Copy as Markdown** actions, universal Apple `FoundationModels` tool bridging (so Apple Intelligence and PCC invoke every active Tamio tool, skill, and MCP server through the in-place approval gate and activity trace), reactive configurable haptic feedback, iOS 18+ zoom transitions, native UIKit `IOSComposerTextView` focus integration, and iOS 26/27 Liquid Glass toolbar overflow fixes while preserving Tamio's bounded multi-line command scroll containers (`AssistantBoundedScrollView`).
- **Faster, more resilient SFTP transfers and SSH connections on lossy links.** Enabled `TCP_NODELAY` and kernel TCP keepalives (`SO_KEEPALIVE`), replaced `usleep` busy-polling in `NSRemoteShell` with `poll()` on libssh2 block directions, increased the SFTP transfer buffer to 512 KiB with sliding-window pipelined uploads, decoupled the mid-transfer stall timeout (at least 30 s) from the short connect timeout, and added one automatic retry with a wider handshake window for transient MCP connect timeouts.

### Fixed
- **SFTP sessions no longer stay wedged after a link drop or block teardown.** Fatal SFTP transport and timeout errors now disconnect immediately instead of reusing a desynchronized `libssh2` SFTP state machine, `RemoteBrowser` runs on a per-server serial queue and auto-reconnects once on dropped reads, `NSRemoteShell` releases its request queue lock before running blocking transfers and interrupts stalled sockets during disconnect/cancel, opening Files no longer holds an extra unused duplicate SSH connection, `TransferQueue.retry` preserves sudo credentials, and handshake/socket failures now report the actual reason instead of clobbering `lastError` with a generic "Could not reach".

## [0.8.1] - 2026-12-10

### Changed
- **Updated Ghostty, Sparkle, and website Wrangler dependencies.** Upgraded `libghostty-spm` to `2.2.2026120701` (with `font-thicken` defaulting to off for cleaner Latin and CJK strokes), `Sparkle` to `2.10.1`, and `wrangler` to `4.172.1`.

### Fixed
- **Server status no longer holds on to every reading it took.** Finished SSH command channels in `NSRemoteShell` are now released immediately in the event loop instead of accumulating until the connection closes.
- **Tamio no longer leaks session memory over days on quiet links.** `NSRemoteShell` now shuts down the underlying socket before `libssh2_session_free` after sending disconnect, preventing `EAGAIN` timeouts from stranding closed sessions and channels in memory.
- **Opening Servers on macOS 15 no longer crashes** when AppKit lays out custom Lucide toolbar menu icons, by pinning `RXIcon.appKitImage` to `.medium` symbol scale.
- **Fixed a debug-only `CFString` retain leak in `AES.swift`** by taking a retained value from `IORegistryEntryCreateCFProperty`.
- **iOS iCloud KVS sync now refreshes before reading and recognizes App Store builds.** Added `SyncTransport.refresh()` before `CloudSync.sync()` reads and handled `SC_Info` bundles without `embedded.mobileprovision`.
- **Username-less SSH identities no longer show "Unknown Error" in `RDIdentity.shortDescription()`** and instead format their auth description and comment.
- **Returning to Tamio on iOS no longer reconnects every server from scratch.** Entering the background pauses `LiveStatusCenter` and `MonitorCenter` polling without tearing down active `MonitorSession` connections or discarding cached readings.

## [0.8.0] - 2026-12-08

### Changed
- **Updated `Packages/AssistantKit` to v0.2.0 and brought its composer, attachment, template, export, and MCP upgrades to macOS and iOS.** Replaces the macOS SwiftUI composer field with a native AppKit `NSTextView` editor supporting CJK IME-safe Return handling, configurable `Return` vs `⌘ + Return` send shortcuts, `⌘/⇧/⌥/⌃ + Return` newline insertion, clipboard image/file paste, and auto-attaching large pasted text; adds ImageIO attachment normalization and EXIF/GPS scrubbing, PDF import (text extraction or rendered page images), iOS `PhotosPicker`, per-conversation `draftAttachments` preserved across switches, model vision/tool/reasoning capability detection with a non-vision image warning guard, 15-minute streaming timeouts with optional per-provider `temperature` and `maxOutputTokens`, Prompt Caching and custom system prompt preferences, built-in Chat Templates (`Code Reviewer`, `Technical Writer`, `Translator`), a zero-dependency HTTP/SSE MCP client card in macOS preferences, **Copy as Image** and macOS **Save Image…** conversation/reply snapshot export, macOS workspace shortcuts (`⌘N`, `⌘K`, `⌘.`, `⌘⇧C`), and updated 5-language localizations while preserving Tamio's bounded multi-line command scroll containers (`AssistantBoundedScrollView`).

### Fixed
- **Fixed composer draft text lingering after sending and premature partial submits during CJK IME composition.** Observed draft buffers in `AssistantManager`, flushed drafts on send and conversation switches across macOS and iOS (including the iOS tab-bar accessory composer), and explicitly cleared `NSTextView` content and active IME marked text before sending.

## [0.7.2] - 2026-12-03

### Changed
- **Refactored Diagnostic Logs on iOS and macOS with a unified capture engine and high-density inspection UI.** Added a shared `DiagnosticLogCapture` tee-pipe and structured parser in `TamioModule` (preserving live Xcode/Terminal output, adding timestamps, retaining previous-run crash logs, fixing post-clear log attachment, and supporting in-process `OSLog` inspection); redesigned iOS `LogView` with a large title, composable `+ Add Filter` capsule menu and removable filter chips, edge-to-edge three-line rows (framed subsystem icon, colored status dot with inline metadata, unwrapped headline, bottom tag and `#line HH:mm:ss`), and a structured Detail view; added macOS Diagnostic Logs under Settings › Diagnostics (plus About shortcut and `⇧⌘L`) with a split-pane Detail Inspector, export panel, Reveal in Finder, and full 5-language localization.

### Fixed
- **Eliminated long-running Home lag and thermal throttling on iOS & iPadOS.** Switched the iOS 3D Globe to strictly on-demand Metal SceneKit rendering (0 FPS while idle, animating only during gestures/focus transitions, with cached region badges, Fresnel atmosphere, and automatic memory-warning/theme-switch texture cache eviction), replaced per-session Combine dashboard subscriptions with a visibility- and tab-gated 5-second sampler capped at 61 chart snapshots (defaulting fleets above 20 servers to the flat map), removed continuous 1-second heartbeat timers and infinite pulse/shimmer animations from Home cards and KPI tiles, introduced value-typed card snapshots, conditional drag modifiers, and visible-card refresh prioritization on iOS, preserved recent background polling baselines across short-lived shells to skip redundant `/bin/sleep 1` and static probes, kept active iOS sessions alive at a slower pace across transient `.inactive` transitions, and fixed `TSEventLoop` cross-thread timer and run-loop teardown so disconnected SSH worker threads always exit cleanly.
- **Fixed macOS Private Cloud Compute entitlement detection always reporting missing entitlement.** `Packages/AssistantKit` now checks the running macOS process's actual code-signature entitlements via `SecTaskCopyValueForEntitlement` (falling back to `Contents/embedded.provisionprofile` instead of `Contents/Resources/`), and explicitly treats simulator builds as unsupported.

## [0.7.1] - 2026-12-02

### Changed
- **Polished iOS More hub, Home cards, diagnostic log viewer, and 3D SSH flight overlay.** Redesigned `MoreView` with a fleet and sync summary card plus an Ops Skills shortcut, rebuilt `LogView` into a native SwiftUI diagnostic log viewer with current/previous session switching, live error/warning counts, level filter pills, search, tap-to-copy, and export, gave Home server card names a dedicated full-width row while splitting compact Nodes Overview controls into two rows, refined the 3D SSH flight overlay HUD and effects, and updated the Telegram link handle to `@st7eve` on macOS and iOS.

## [0.7.0] - 2026-12-02

### Added
- **Added native Software Update with IPA download and self-signing export on iOS & iPadOS.** Periodically checks `zxfccmm4/tamio` GitHub Releases for new `.ipa` builds with subtle More/Settings badges, a More hub notice card, a dedicated Settings › Software Update section, and an About entry; downloads `.ipa` packages with live progress, speed, and SHA-256 verification, renders Markdown release notes natively, and exports the downloaded `.ipa` directly to Files (`UIDocumentPickerViewController`) or the system Share Sheet for AltStore, SideStore, Feather, LiveContainer, and TrollStore self-signing.

### Changed
- **Redesigned the macOS Software Update sheet.** Replaced raw Markdown text with native styled release notes (headings, dividers, bullet alignment, conventional-commit tags, and monospaced inline code), added a hero version-transition header with status badges, file size, publish time, and SHA-256 indicator, introduced a 3-step Download → Verify & Extract → Restart progress dock with live transfer speed and Continue in Background support, refined Up to Date / Checking / Failed states, and added full 5-language localization.
- **Brought `Packages/AssistantKit` (`AssistantUI`) to full native macOS and iOS UI parity and optional API key support for Magpie and Ollama.** Replicated calibrated theme tokens, frosted card chrome, 160-entry LRU Markdown caching, timeline activity rows, inspectable error popovers, FlowDown composer and in-place approval cards, macOS master-detail providers and skills sheets, iOS Quick Add provider gallery, vendor-grouped searchable model pickers, reusable half-sheet copilot, and 322 five-language strings, keeping API key fields always visible and optional for Magpie and local providers.

### Fixed
- **Fixed Software Update hanging on "Preparing restart…" instead of restarting on macOS.** Ending attached AppKit sheets and closing open terminals before calling `NSApp.terminate(nil)` (with a clean exit fallback), detaching the swap-and-relaunch script via `nohup`, validating staged bundles and HTTP download status, refreshing LaunchServices metadata, supporting App Translocation and privileged `/Applications` swaps with rollback, and fixing raw `(value: ..., unit: ...)` tuple interpolation in update size and download progress labels.
- **Home cards on macOS now show fresh readings as they arrive.** Connected servers leave the animated loading state on their first reading, and subsequent samples update metrics across Standard, Telemetry, Compact, and List styles.
- **Reduced CPU usage and background SSH churn with large server fleets on macOS.** Background live status shares at most six concurrent SSH sessions, releases idle sockets between rounds, shares sessions between Home cards and open monitors, and spaces routine polls adaptively by fleet size and app focus (at least 15 seconds per host, 30 seconds active / 120 seconds inactive at 2-second login spacing for 60 servers) while prioritizing visible stale cards and explicit metrics requests.
- **Kept Home and hidden monitor pages lightweight at rest.** Home server cards use static status indicators, lists above 20 visible servers skip card hover effects, hidden Mac monitor pages stop rendering, the fleet overview samples at most every five seconds while visible and active (updating immediately on group or search changes), and fleets above 20 servers default to the flat map with on-demand 3D globe rendering.
- **Prevented long multi-line SSH commands from stretching the AI Copilot floating window and clipping headers or approval buttons.** Bounded live SSH execution strips and banners across macOS and iOS with an auto-sizing vertical scroll container (`AssistantBoundedScrollView`), hid redundant live SSH strips while an in-place tool approval card is waiting for a decision, locked `MacTerminalAIFloatingController`'s hosting view to AppKit window sizing (`sizingOptions = []`) with top-aligned layout priorities so traffic lights never overlap panel controls, tightened `ToolApprovalCardView` heights for both short and long commands, and excluded benign `/dev/null`, `/dev/stdout`, and `/dev/stderr` redirections from triggering the high-risk device-write warning in `CommandRiskClassifier`.

## [0.6.0] - 2026-12-01

### Added
- **Custom server card sorting and Hide Offline toggle on Home (macOS & iOS).** Reorder server cards via drag-and-drop (plus Move to Top/Bottom in the macOS context menu and a native Reorder Servers sheet on iOS), switch between Custom Order, Online First, Name, CPU Usage, Memory Usage, and System Load, and hide offline hosts with a live hidden-count badge and one-click restore.
- **Telegram-inspired Metal GPU fluid & glittering dust disintegration animation when deleting AI conversations or messages on iOS and macOS.** Deleting a history conversation, clearing history, deleting the active chat, or removing individual/subsequent transcript messages now runs a 2D Stable Fluids GPU solver (curl + stream-function projection with RK2 advection) driving per-point instanced Metal particles with pre-break loosening shiver, a wandering Perlin-noise sweep front, coherent patch lifetimes, square-to-disc-to-1px grain dwindling, warm-white firework-crackle glint with Gaussian bloom, soft iOS haptics, and a floating confirmation toast, falling back cleanly when Reduce Motion is enabled.

### Changed
- **Improved Home dashboard rendering performance on macOS and iOS.** Consolidated macOS server cards and list rows from 3 separate `MonitorSession` observers per card down to 1 while passing store display flags by value, isolated Live Network chart hover/scrubbing and Node Distribution globe interactions into dedicated child views so KPI cards never re-render on pointer movement, prevented fleet telemetry subscriptions from rebuilding when server order changes, and removed a duplicate session subscription in the iOS fleet summary line.
- **Extracted the cross-platform AI Assistant engine and SwiftUI components into a standalone `Packages/AssistantKit` Swift Package.** Separated the generic multi-provider streaming engine, Keychain store, rolling context compaction, tool approval gate, `SKILL.md` skills store, and macOS/iOS SwiftUI views (`AssistantKit` + `AssistantUI` with bundled brand assets and multi-language localizations) from Tamio's SSH/MCP logic, leaving `Foundation/TamioAssistant` as a lightweight Tamio adapter with full data backward compatibility.

### Fixed
- **Fixed overlapping conversation cards and swipe styling in iOS AI Assistant History.** Isolated each conversation into its own spaced `insetGrouped` section card so swiping a row on iOS 26+ no longer detaches and collides with adjacent cards, restored explicit red styling on the Delete swipe action, replaced stretched `Label` scope pills with compact `HStack` badges, prevented title ellipsis truncation, and switched per-second relative timers to concise static relative timestamps.

## [0.5.0] - 2026-11-30

### Added
- **Live Dynamic Island and Lock Screen activity for running AI Assistant tasks on iOS.** Keeps a live presence in the Dynamic Island and Lock Screen while AI Assistant runs — showing the active phase (`Thinking`, `Running`, `Approval`, `Replying`), live elapsed timer, running SSH command or tool status, target servers, tool step count, multi-run badge, and background SSH session indicator. Alerts when a background tool needs approval, deep-links straight to the active conversation on tap (`tamio://assistant/<id>`), respects server redaction settings, transitions back to active SSH terminals on completion, or displays a brief completion/failure summary before dismissing.

### Changed
- **Redesigned the macOS AI Assistant workspace, providers manager, and SSH AI Copilot.** Moved Assistant controls into the native macOS Liquid Glass window toolbar (eliminating stacked top bars), upgraded the conversation history rail to an inset frosted-glass drawer with 2-line previews, relative timestamps, and pinned filters, brought official vector AI provider brand badges to macOS (toolbar, popovers, welcome hero, Terminal Copilot, and settings), redesigned the welcome view with live fleet status and one-click Ops Skills chips, refactored AI Providers & Preferences into a two-column Master-Detail sheet with a provider quick-pick grid, upgraded Ops Skills with category filter pills and a collapsible importer, aligned the composer and docked Terminal Copilot with Tamio's frosted-glass surfaces, and added a live running/approval indicator to the sidebar `Assistant` row.
- **Refined the About pages and macOS About panel across macOS and iOS.** Upgraded macOS Settings › About with an interactive app-icon hero header, one-click version and system-diagnostics copy, a 6-card core capabilities grid, community and feedback links, a native Privacy Policy sheet, live update status indicators, clickable acknowledgement links, and a custom vibrant floating About panel (`Tamio › About Tamio`); unified iOS About rows with 30pt squircle badges, eliminated duplicate version-build labels, added Release Notes, Copy System Info, Website/Issues links, NASA imagery credits, and the End User License Agreement reader with full 5-language localization.

### Fixed
- **Fixed an iOS crash when swipe-deleting servers (and identities, port forwards, or AI providers).** Removed `role: .destructive` from `.swipeActions` delete buttons that open an asynchronous confirmation dialog (keeping `.tint(.red)` styling) so UIKit's `UISwipeActionController` does not issue a duplicate `UICollectionView` row removal and raise `NSInternalInconsistencyException`, and batched server/identity/recent-connection store updates on delete.
- **Displayed local region flags for LAN/private IP servers and fixed inaccurate SSH flight animation destinations across macOS and iOS.** Local and private-network servers (`localhost`, `127.0.0.0/8`, RFC 1918, CGNAT, link-local, `.local`, and private IPv6) now resolve their flag from the device's region without external GeoIP queries; expanded the shared `GeoCatalog` from 34 countries to 120+ countries/territories and major cloud/metro cities (removing the silent Tokyo fallback), persisted exact GeoIP coordinates and city names instead of discarding them, prevented false-positive two-letter acronym matches (such as `AI`, `LA`, `SH`, `BJ`, `SZ`, `CF`), removed artificial 500–1,900 km destination offsets for local and nearby hosts, dynamically refined in-flight destinations when GeoIP resolves before takeoff, and keyed the flight overlay by flight ID.

## [0.4.4] - 2026-11-29

### Fixed
- **Eliminated mid-conversation freezes and background CPU spikes in SSH AI Copilot and AI Assistant.** Added async backpressure to `BalancedEmitter` so slow UI frames coalesce streaming chunks instead of piling up on `@MainActor`, split `AssistantTranscriptView` into cold historical rows (`.equatable()`) and an isolated live streaming tail with deferred sticky-scroll tracking to eliminate re-entrant `GraphHost` layout loops, precomputed `AssistantActivitySummary` titles, SSH operations, and output line counts so `ActivitySummaryRow` never runs `JSONSerialization`, ICU number formatting, or megabyte line splitting per frame, replaced `GeometryReader` shimmer with scene-aware breathing opacity, isolated terminal AI live banners and offloaded terminal transcript capture, fixed a ReDoS regex in `SecretRedactor`, and moved `AgentActivityLog` disk writes and `AgentJobStore` output redaction off `@MainActor`.

## [0.4.3] - 2026-11-29

### Fixed
- **Eliminated main-thread freezes when configuring AI providers, switching models, or chatting in macOS AI Assistant and SSH AI Copilot.** Cached Keychain API key presence and `FoundationModels` availability asynchronously off the main thread, replaced massive multi-hundred-model `Menu` dropdowns with searchable virtualized popovers, debounced composer draft persistence, moved context token estimation, terminal snapshot secret redaction, and conversation disk loading off `@MainActor`, switched file pickers to non-blocking sheet modals, and moved MCP socket writes and client config scans off the main thread.
- **Smoothed iOS & macOS Home scrolling and reduced GPU/CPU overhead across the app.** Loaded and graded NASA Earth textures asynchronously off the main thread (downsampled to 2K on iOS), paused RealityKit 3D globe frame updates when scrolled offscreen, fixed Fleet Overview `regions` over-publishing on every server tick, removed duplicate macOS `ViewThatFits` 3D globe/chart evaluation, consolidated per-card `MonitorSession` subscriptions and replaced `GeometryReader` metric bars and sparklines with single-pass `Canvas`, cached region detection and static renewal date formatting, batched GeoIP backfills, paused hidden Settings preview timers, cached external editor lookups and SFTP directory sorting, and added bounded LRU eviction to mobile server detail caches.

## [0.4.2] - 2026-11-29

### Added
- **Dedicated MCP tab in the macOS sidebar with official client brand icons, one-click installer, and software management tools.** Added an **MCP** tab (`⌘6`) with equal-height Surge-style cards and official brand vector icons for Claude Code, Codex CLI, Cursor, Claude Desktop, Windsurf, VS Code, and Gemini CLI, one-click config install/update/uninstall, live JSON-RPC handshake verification, Tamio Skill installation, a categorized tool catalog, access controls, and cross-Mac activity logs. Expanded the MCP server with `get_app_status`, `list_groups`, `list_sessions`, `open_terminal`, `open_files`, `open_monitor`, `close_session`, `navigate_app`, and `update_app_settings` so AI clients can manage Tamio itself with user approval.
- **Native GitHub Releases auto-updater on macOS.** Replaced the unconfigured upstream Sparkle feed with an end-to-end native updater checking `zxfccmm4/tamio` releases on GitHub, verifying SHA-256 digests when present, streaming DMG downloads with progress, stripping quarantine attributes for ad-hoc signed releases, and atomically swapping and relaunching `Tamio.app` across both Debug and Release builds.
- **Live AI context window meter and in-place rolling compaction.** Added a clickable token-usage pill (`used / budget`) in the macOS Assistant header with quick presets up to `1M`, an **Auto-Compact Long Context** toggle, and on-demand **Compact In-Place** rolling summaries without losing the active conversation.
- **Synchronized `CoreHaptics` tactile feedback for iOS SSH connection flight animation.** Added multi-phase tactile feedback across whole-earth dive, takeoff, orbital cruise sweep, and emerald touchdown — matching chart reveal haptics, user intensity settings (`Soft` / `Medium` / `Heavy`), and Reduce Motion gating, with a cancellable `UIImpactFeedbackGenerator` fallback and instant stop on tap-to-skip or dismiss.

### Changed
- **Significantly expanded AI Agent context capacity and operational memory.** Raised default context token budget from `64K` to `200K` (presets up to `1M`), enabled cross-session memory by default with scope-prioritized history up to 12 conversations, increased remote tool rounds to 64 and Anthropic output limit to `16K`, injected scoped server inventory and recent server activity into system context, added progressive 4-tier head/tail-preserving tool output compaction, and raised terminal snapshot and text attachment caps (`24K` chars / `512 KB`).
- **Complete 5-language localization for new v0.4.2 features.** Added `en`, `zh-Hans`, `zh-Hant`, `ja`, and `ko` translations for the new MCP tab, native auto-updater, expanded AI context UI, iOS flight haptics, and What's New highlights.

## [0.4.1] - 2026-11-29

### Added
- **Full iOS & iPadOS parity for the v0.4.0 Fleet Overview Dashboard, 4K 3D Globe, Card Styles, SSH Flight Animation, VPS GeoIP, and Live SSH AI Copilot.**
  - **Adaptive Home Fleet Overview Dashboard on iOS & iPadOS:** 4 KPI tiles (2×2 on iPhone, 4-up on wide iPad), switchable **3D Globe** (native RealityKit Metal PBR 4K NASA Earth with 3D-anchored `BillboardComponent` region badges on iOS 18+, seamless SceneKit fallback on iOS 17) and **360° Interactive 4K Flat World Map** (touch drag, pinch-to-zoom, strictly in-place zoom down to the complete world, great-circle arcs, clickable region pills), plus aggregated **Live Network** Swift Charts with touch scrub & tap-to-pin.
  - **4 selectable Home card styles on iOS & iPadOS:** Switch smoothly between **Standard**, **Telemetry** (live ring gauges + smooth CPU sparkline), **Compact** (2-column dense grid on iPhone / multi-column on iPad), and **List** (compact horizontal rows), persisted across launches.
  - **Cinematic 4K NASA 3D Earth SSH connect flight-route animation on iOS & iPadOS:** Non-blocking, tap-to-skip 3D orbital flight animation with responsive iPhone/iPad telemetry HUD and toggle in Settings › SSH & Monitor.
  - **Automatic VPS GeoIP & Region picker on iOS & iPadOS:** Background public-IP region backfill on Home plus a manual **Region** picker and one-click **Detect from IP** button in Add/Edit Server.
  - **Live SSH AI terminal banner & enhanced mobile Copilot:** Pulsing live banner above the iOS terminal while AI runs SSH commands on that host, live running-command strip and `SSH Ops` inline toggle inside the Copilot sheet, and interactive half-sheet passthrough so you can keep working with the terminal behind the Copilot.

### Changed
- **Refined Telemetry, Compact, and List Home card styles across macOS and iOS.** Upgraded **Telemetry** cards with capacity sublabels under ring gauges (cores, RAM used/total, disk used/total), a live pulsing `CPU Trend` sparkline well with peak and colored upload/download readouts, and a load-health pill footer; refined **Compact** cards with a leading health status rail, always-accessible quick actions, color-coded mini bars, and a traffic/load micro-footer; unified **List** view into a single aligned grouped table container with column headers, leading health rails, and consistent row heights.

### Fixed
- **Equalized Home server card heights across online, connecting, offline, and unmonitored states.** Removed top-only grid item alignment so every card in a row stretches to identical height, and gave offline and unmonitored states a matching body, hairline divider, and status/Edit footer rhythm on both macOS and iOS.

## [0.4.0] - 2026-11-28

### Added
- **Resizable, expandable, and detachable floating SSH AI Copilot with inline SSH operation cards on macOS.** Drag the side-panel divider (double-click to reset), toggle the expanded reading width, or pop the copilot out into a standalone resizable floating window with Always-on-Top pinning and one-click dock-back. Remote shell commands executed by AI now render live inline cards showing the `$ command`, target hosts, status pulse, duration, collapsible output, and Insert/Run actions, alongside a non-intrusive live banner over the terminal while AI runs commands on that host.
- **Selectable Home server card styles on macOS.** Keeps the current 3-column bar card as **Standard** (default) and adds **Telemetry** (live ring gauges and smooth CPU sparkline), **Compact** (high-density grid), and **List** (aligned full-width rows) with an animated style switcher persisted across launches.
- **Toggleable Home Fleet Overview Dashboard on macOS.** Optional native macOS summary board above the Home server cards featuring 4 compact KPI tiles (Online Nodes, Average CPU, Memory Usage, and Regions), a switchable **3D Globe** (native RealityKit Metal PBR Earth on macOS 15+ with macOS 14 fallback, bundled 4K public-domain NASA Blue Marble day / Black Marble night city lights, topographic relief, Rayleigh atmospheric corona, 3D geodesic arcs, inertia drag-rotation, pinch-to-zoom, and `+/-`/World controls) and **Map** (interactive 4K NASA flat world map with automatic VPS fleet framing, seamless 360° wrapping, in-place zoom down to the complete world, great-circle arcs, and clickable region badges), plus an aggregated Live Network Swift Charts view with hover inspection and click-to-pin. Toggle anytime from the Home bar or Settings › Live Status.
- **Cinematic 4K NASA 3D Earth airplane flight-route animation on SSH connect (macOS).** Connecting to a remote SSH server opens with the full 4K NASA Earth in a twinkling starfield, dives into your local departure point, and launches an airplane along a true 3D spherical great-circle orbital arc with a GPU-shaded glowing plasma trail, ground track, afterburner sparks, and live GPS coordinates while the 3D Earth rotates continuously underneath to follow the jet until an emerald touchdown pulse at the target VPS (click-to-skip anytime, toggle in Settings › Live Status).

### Fixed
- **Anchored 3D Globe region badges directly in 3D space and upgraded automatic VPS country flag detection.** Region labels on the macOS RealityKit 3D Globe now mount as native `BillboardComponent` 3D entities welded directly to their geographic coordinates with hardware depth occlusion instead of drifting 2D overlays. Expanded `RDMachine` country flag & region inference to cover 3-letter ISO/IATA codes (`HKG`, `SGP`, `NRT`, `LAX`, `FRA`), full English/CJK country & city names (`Malaysia1`, `Tokyo`, `香港`, `新加坡`), hostnames, groups, and tags, plus non-blocking public-IP geolocation (skipping private/LAN/Tailscale IPs) and a manual **Region** picker with one-click IP detection in New/Edit Server.

### Changed
- **FlowDown-inspired AI Assistant UI polish and streaming performance optimizations.** Added length-adaptive streaming cadence for both prose and reasoning streams, cached settled transcript entries and Markdown themes, offloaded long streaming Markdown parsing off the main thread, throttled sticky-bottom auto-scrolling, made the macOS conversation history sidebar resizable with smooth transitions and hover quick actions, enabled in-place disclosure with live thinking tails, and added focus/drop micro-animations in the composer.
- **Refined Server Monitor visuals and telemetry animations.** Upgraded sparklines to smooth curves with gradient fills, live pulsing endpoints, sampling baselines, and macOS hover scrubbing; added live status badges, load health pills, animated CPU/Memory ring gauges, smooth Summary/Cores and RAM/Swap transitions, inline CPU/Memory bars in Processes, and live pulse indicators with per-container busy feedback in Docker Containers.

## [0.3.1] - 2026-11-28

### Added
- **Apple-native What’s New sheet across iOS, iPadOS, and macOS.** Shows release highlights once after accepting the license on a fresh install and automatically on every subsequent version update, with full 5-language localization (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`). You can reopen it anytime from **Settings › About › What’s New** on iOS or **Tamio › What’s New…** / **Settings › About** on macOS.

### Fixed
- **Fixed iOS SSH terminal Find bar not closing.** Separated the close control into a dedicated circular glass button with proper hit testing and keyboard dismissal, and made all Find triggers (floating toolbar, iPad toolbar, and More menu) toggle the bar cleanly.
- **Enabled and fixed iOS Live Activities for Dynamic Island, Lock Screen, and StandBy.** Added the missing `NSSupportsLiveActivities` and `NSSupportsLiveActivitiesFrequentUpdates` keys to `Info.plist`, kept active session state synced across tab switches, connection closures, foreground transitions, and throttled CPU/memory updates, and added luminance-reduced dimming for Always-On Display and StandBy night mode.

## [0.3.0] - 2026-11-28

### Added
- **Redesigned FlowDown-inspired AI Assistant & SSH Terminal Copilot across macOS and iOS.** Extracted a shared `Foundation/TamioAssistant` package (`TamioAssistant` core + `TamioAssistantUI` components) powered by `Lakr233/MarkdownView` with streaming fade-in, full GFM tables, syntax highlighting, and native **Insert** / **Run in SSH** / **Save as Snippet** actions inside shell code block headers. Consecutive thoughts and tool calls fold into a single **Activity Summary** row that opens a live-updating **Trace** sheet (with an optional **Inline Activity Steps** mode), every tool call asks the model for a human-readable `reason`, tool approvals morph in place inside the composer card with risk grading and scrollable full commands, and messages now support **Rewrite** presets, **View Raw**, **Redo (Edit)** in composer, **Delete w/ After**, and file/image/terminal-snapshot attachments.
- **Automatic AI secret redaction.** Private keys, embedded URL passwords, HTTP authorization headers, well-known API/JWT tokens, and secret environment assignments are now scrubbed locally by default before terminal context or command output is sent to AI models or recorded in agent activity logs.
- **MCP background jobs and per-host access control.** External agents and in-app AI can now run long commands asynchronously with `start_command`, `poll_command` (offset-based incremental output), and `stop_command`. Servers can be set to **Full Access**, **Read-Only** (`observe`), or **Disabled** for AI & MCP in Edit Server and Settings › MCP.
- **Command risk grading and Ask / Agent modes for SSH AI Copilot.** Shell commands are classified locally as Read-only, Modify, or High Risk with explanations shown on approval dialogs and inline cards; high-risk commands always require explicit confirmation even during a 1-hour allowance. Terminal Copilot panels now support switching between read-only **Ask** mode (with one-click escalation to Agent mode) and full **Agent** mode.
- **Atomic SFTP writes and remote edit conflict detection.** Remote text edits and replacing SFTP uploads now stage to a sibling temporary file, preserve POSIX file permissions, and rename atomically into place; saving in the remote editor checks SHA-256 and metadata first to prevent silent overwrites when a file changed on the server.
- **Session-only `sudo` elevation for remote SFTP files.** Remote file panes on macOS and iOS now include a default-off `sudo` toggle that starts a privileged `sftp-server` channel for browsing, transfers, and editing root-owned files without elevating SSH terminals or saving sudo passwords.
- **Open remote folders in VS Code / Cursor / Zed and opt-in reverse folder sync.** On macOS, select an installed external editor in Settings › Files to open the current remote SFTP directory via its SSH URL scheme. Both macOS and iOS also support an optional, default-off **Terminal follows Files** switch that uses OSC 133 prompt readiness markers to `cd` an idle SSH terminal safely.
- **SOCKS5 dynamic port forwarding (`-D`) and native cross-platform Jump Hosts.** Port Forward now supports loopback-only SOCKS5 dynamic proxies alongside local (`-L`) and remote (`-R`) rules. Saved servers can now chain through native Jump Hosts on both macOS and iOS using in-process libssh2 tunnels with independent host-key verification on every hop.
- **PuTTY `.ppk` key import and multi-client host importers.** Importing or pasting PuTTY `.ppk` v2/v3 keys (including passphrase-encrypted RSA, ECDSA, and Ed25519 keys) converts them automatically to OpenSSH format; macOS Servers › Import now also reads Xshell (`.xsh`), WindTerm (`.sessions`), FinalShell (JSON), Termius (JSON), and CSV exports.

### Changed
- **Complete 5-language localization across all apps, widgets, and packages.** Refactored remaining hardcoded Swift UI and error strings to modern Xcode localization and brought all five `Localizable.xcstrings` catalogs (macOS, iOS, Live Activity widgets, Ghostty terminal settings, and SymbolPicker) to 100% `en`, `zh-Hans`, `zh-Hant`, `ja`, and `ko` coverage.
- **Refined SSH terminal top toolbars on iOS and macOS.** On iOS, modal terminals place the dismiss control on the leading edge, display a live connection-status title bar (with tab count tap-to-switch), separate AI Copilot from utility actions on iOS 26 Liquid Glass, fold redundant text-size controls into the More menu, and match the terminal backdrop to the active Ghostty theme. On macOS, Find, AI Copilot, and Snippets now share consistent active-state toggles and tooltips.

### Fixed
- **Fixed saving Terminal Engine & Themes settings on iOS.** Selecting "Default" on enum pickers or removing a theme now clears the override instead of writing invalid empty values that blocked Ghostty validation; pending edits flush immediately when leaving Settings, validation errors surface on iOS with a Retry button, an explicit Save button and Saved indicator clarify save state, and saved overrides show as "custom" instead of a misleading "changed" badge.
- **Eliminated blank bubbles after tool calls in SSH AI Copilot.** Intermediate reasoning-only turns from thinking models now render as a compact collapsible **Thinking Process** disclosure (matching the main AI Assistant) instead of empty cards on both iOS and macOS, empty assistant entries are skipped, and the streaming status no longer shows a duplicate **Thinking…** spinner while a tool is running.

## [0.2.22] - 2026-11-27

### Added
- **VPS renewal reminders with selectable currency & visible server notes.** Servers can now store a renewal date, billing cycle, currency unit (`USD`, `CNY`, `EUR`, `HKD`, `JPY`, `GBP`, `TWD`, `KRW`, or custom), price, and reminder window; countdown badges and notes appear directly on Home cards and inside Server Detail / Inspector (with one-tap **Renewed**), with independent toggles in Settings.
- **In-terminal SSH AI Copilot with screen context & command injection.** Both iOS and macOS SSH terminal toolbars now include a redesigned action layout and an **AI Copilot** drawer/side-panel scoped to the current host, with optional terminal screen capture and one-tap **Insert** / **Run in SSH** buttons for generated commands.
- **Redesigned Lock Screen Live Activity & Dynamic Island.** Active iOS SSH / Ghost Remote sessions now display a gradient terminal badge, country flag, `user@host` endpoint, live timer, and real-time CPU / Memory progress bars.
- **Full iOS feature parity on native macOS (`Application/Tamio`).** macOS now includes the FlowDown-inspired AI Fleet Assistant (with 40-round continuous tool loop, wrap-up summary, and one-tap **Continue**), a 4-tab server Monitor (`Overview`, animated 6-chart `Charts`, sortable `Processes`, and Docker `Containers`), selective 4-category AES-256-GCM `.tamiobackup.json` Export/Import, a terminal Find bar (`⌘F`), and native macOS Apple Shortcuts (`AppIntents`).
- **Redesigned compact Home server cards on macOS and iOS.** High-density 3-column capsule bar layout (`CPU`, `Memory`/`Swap`, `Disk`), single-line telemetry footer, and matching-height animated connecting skeleton.
- **Complete 5-language localization** across iOS and macOS (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`).

### Fixed
- **Persisted terminal font size across new SSH sessions.** Adjusting text size now reliably carries over to every newly opened SSH terminal on both iOS and macOS.
- **Fixed ad-hoc macOS DMG launch crash (`Sparkle.framework` Team ID mismatch).** Ad-hoc builds omit Hardened Runtime library validation so `Sparkle.framework` loads cleanly.
- **Prevented crash when deleting a duplicated server** and fixed cross-device `.tamiobackup.json` import on iOS.

## [0.2.21] - 2026-11-07

### Added
- **Files asks before it copies over something.** When an item you copy,
  drag or upload has the name of one already in the folder it goes to, Files
  asks whether to replace it, keep both (the copy is named like
  “notes 2.txt”), skip it, or cancel; before, a file there was overwritten
  without a word. A folder copied onto a folder is still merged into it.
  ([#18](https://github.com/missuo/tamio/issues/18))

## [0.2.20] - 2026-11-06

### Changed
- **Snippets' groups are tabs.** They were a menu at the toolbar's leading
  edge, over the sidebar, which without a capsule showed only its arrows;
  they are now tabs like Home's, lined up with the page.
- **Tabs look like tabs.** Home's groups and a server's Terminal, Files and
  Monitor sit in a light track with the selected one raised, as a Mac
  segmented control is, instead of reading as plain words.

### Fixed
- **Terminal, Files and Monitor are centred over the page.** With the
  sidebar open they were centred on the window, to the left of the page's
  middle; they now stay over its middle as the sidebar shows or hides.
- **White text on purple buttons in Dark mode.** “+ New”, Connect and the
  other filled buttons had near-black text on a light purple; in Dark mode
  they are now a deeper indigo with white text, as in Light mode.
- **No black lines on glass in Dark mode.** Dividers, such as the one under
  the Servers list's header, were a solid grey made for the solid window and
  read as black stripes over the glass; on glass they are now a faint light
  line.
- **Going to Home no longer jolts its group tabs.** They showed at the
  toolbar's edge for a frame and then moved across to the cards; they now
  appear in their place.
- **The snippets panel's button matches the sidebar's.** It had become
  Tamio's own icon in 0.2.19 while the sidebar button kept the Mac's; both
  are now the Mac's sidebar symbols, one the mirror of the other.

## [0.2.19] - 2026-11-06

### Added
- **Tamio tells you when it blocks a program's copy to the clipboard.** A
  program in the terminal, such as tmux or Neovim on a server, can ask to copy
  text with OSC 52. Tamio blocks this, and used to do it silently, so the
  program said "Copied" while the clipboard kept what it had. A notice at the
  top of the terminal now says the copy was blocked, without showing the
  text, and **Allow Once** lets the latest copy through. Closing the notice
  keeps it away for 30 seconds. **Let programs copy to the clipboard**, under
  Settings › Mouse & Clipboard, allows every copy; it is off unless you turn
  it on. Programs still can never read the clipboard.
- **Frosted glass, on by default.** The whole window is see-through: your
  desktop's colour comes through the blur, under a light neutral tint that
  keeps text readable over a white or a dark wallpaper alike, and grey text
  on glass is a step lighter (darker in Light mode) than on solid colour.
  Cards and the sidebar are a light tint over it instead of a solid fill, and
  the terminal's background is mostly see-through (opacity 0.3), the same
  glass as the window with a wash of its theme's colour. In Light mode,
  unless you picked a theme or colours of your own, the terminal takes a
  light theme (Apple System Colors Light), so it is a white wash over the
  glass with dark text rather than a dark one. Turn it off under
  Settings › Appearance › Frosted glass; macOS's Reduce transparency makes
  it solid too. A background opacity you set under Terminal stays as it is.

### Changed
- **One set of icons across the app.** Every icon (the sidebar, the
  toolbars, menus, Settings, cards and empty pages) is now Lucide's, drawn to
  one grid and stroke, as symbols that size with the text beside them as SF
  Symbols do, instead of SF Symbols of different weights. The sidebar's are a
  step softer than its titles and full ink on the selected row. The sidebar
  button keeps the Mac's own symbol, and a snippet's icon, which you pick,
  stays as it was.
- **The sidebar stays put, and the content slides over it.** The sidebar is
  a panel inset from the window's edge, with the window's buttons and the
  sidebar button on it. Hiding the sidebar slides the content's edge across
  to fill the window; showing it slides the edge back. The sidebar button is
  always in the same place, beside the window's buttons, and Home's group
  switcher sits in the toolbar, lined up with the cards. The sidebar has a
  fixed width.
- **No capsules around buttons.** The toolbar's buttons are plain symbols
  over the window, with no Liquid Glass capsule around each: the sidebar
  button, the search field (a flat field) and the rest. The one exception is
  each page's primary action, a small accent capsule that says “+ New”
  (its whole name, such as New Server, is its tooltip). Home's group switcher has no capsule track either.
- **A simpler Settings toolbar.** Only search is in it. Back and Forward are
  gone (the categories are always beside the page); Undo, Redo and Reset
  Terminal Settings (in the ⋯ menu) are beside a terminal category's title,
  where they apply. The live terminal preview no longer has a toggle: it is
  on the Text, Colors, Cursor and Window pages, beside the settings when
  there is room and above them when not.
- **The server editor's credentials line up.** The Password, SSH key and
  None switch is a row of its own, Sign in with, starting where the fields
  above it do, and the notes under a field start where the field does.
- **About Tamio reads in lines.** Tamio's copyright stands on its own, and
  below it, apart, what Tamio is based on: Rayon, with one copyright to a
  line.
- **Pages no longer scroll into the toolbar.** With the toolbar's capsules
  gone, a page scrolled up ran under its buttons and search field; it now
  fades out as it reaches the toolbar.
- **Acknowledgements list the contributors.** Settings › About ›
  Acknowledgements names everyone who has contributed to Tamio on GitHub, in
  place of the maintainer's name.
- **No address under the terminal.** The `user@host` line under every
  terminal is gone; the sidebar and the title already name the server. Live
  CPU and memory still show there while a monitor is open.

### Fixed
- **The Servers list scrolls smoothly.** With 60 servers, a third of the
  frames of a scroll came late. Each row and each of its three buttons
  tracked the pointer, so every frame tested hundreds of regions and drew the
  row under the pointer again; the list now tracks it once and moves a single
  highlight. Rows are drawn only when what they show changes, and only the
  ones in view are laid out.
- **The sidebar opens and closes smoothly.** The window's split view laid
  out its toolbar again at every frame of the slide, which took a sixth of
  each frame, and Home's group switcher slid its selection with an effect
  that followed its place in the window, so it was drawn and measured again
  at every frame too: Home ran at about 30 frames a second while the sidebar
  moved. The toolbar now stays still, the switcher's selection slides within
  it, and while the sidebar slides nothing on the page is tested for the
  pointer, which took a fifth of each frame with many servers.
- **Showing or hiding the sidebar keeps the columns.** The Servers list
  dropped a column, and Home a column of cards, when the sidebar opened. The
  columns are now chosen for the width with the sidebar open, so hiding it
  gives the names and the cards more room instead. The list's columns are
  also chosen as its rows are laid out, so the header and the rows agree at
  every width, and only the rows in view are laid out.

## [0.2.18] - 2026-11-05

### Changed
- **Copy Address copies only the host.** It used to add the port
  (`host:22`), which had to be trimmed off before pasting the address into
  anything else. Copy Command still includes the port when it isn't 22.

### Fixed
- **Programs on the server use all 256 colours.** Tamio told the server its
  terminal was a plain `xterm`, which has 8 colours, so shells such as zsh
  left out the rest: zsh-autosuggestions' grey suggestion looked just like
  the typed text. It now asks for `xterm-256color`.
- **Country flags keep their full width beside long server names.** On a
  card, in the server list and in the inspector, a long name squeezed the
  flag down to a thin sliver; the flag now stays whole.

## [0.2.17] - 2026-10-23

### Fixed
- **Servers saved before 0.2.16 connect again.** The SSH library 0.2.16
  brought in asks a server for its Ed25519 host key first, where the one
  before asked for ECDSA, so every server whose key Tamio had saved looked as
  if its key had changed and was refused as offline. Tamio now asks each
  server for the kind of key it has saved, as OpenSSH does, so saved keys
  keep working and none has to be forgotten.

## [0.2.16] - 2026-10-23

### Fixed
- **RSA keys sign in to current OpenSSH servers.** OpenSSH 8.8 and later
  refuse RSA signatures made with SHA-1, the only kind Tamio made. RSA keys
  now sign with SHA-256 or SHA-512 when the server takes them, whether the
  identity stores the key or an SSH agent such as 1Password holds it. The
  SSH library behind this is updated, with fixes for flaws a malicious
  server could use against the connection.

## [0.2.15] - 2026-10-23

### Fixed
- **A server can sign in with an SSH agent's key from its editor.** The Key
  picker lists identities that use an SSH agent next to stored keys, each
  named with its agent, such as 1Password. Editing a server that signs in
  through an agent keeps that identity instead of turning it into an empty
  password, and a sign-in the agent could not make says why, in the app's
  language.

## [0.2.14] - 2026-10-23

### Changed
- **Live status costs the server less.** A refresh used to hold the server
  for a second to sample its counters twice; now only the first refresh of a
  connection does, and the rates of every later one come from the previous
  refresh's sample, so a round is a single read with no wait. Linux reads
  only the cpu rows of /proc/stat (the interrupt row ran to tens of
  kilobytes on large servers), and the quiet sessions behind the server
  cards, the Servers table and the menu bar read the summary alone: no
  per-core rows, disk I/O, TCP counters, addresses or GPU probe. Those are
  read for the monitor page, and for the inspector while it is open.

### Fixed
- **Settings › MCP shows the whole prompt.** A settings row whose control
  is a block of wrapped text (the Prompt, and the two commands under Set Up
  an Agent) was laid out as tall as the text unwrapped, so the prompt ran
  past its card into Agent Activity and the Copy buttons sat on the
  dividers.
- **The sidebar stays put when the window is shrunk.** After Settings, or
  a terminal, Files or Monitor page, had been open in a larger window, the
  page kept out of sight held the window's content at that size, so
  shrinking the window from its left or bottom edge pushed the sidebar off
  the left edge and the Settings row off the bottom.

## [0.2.13] - 2026-10-21

### Added
- **A terminal reconnects by itself.** A server's terminal whose connection
  drops, or that could not connect, tries again three times, ten seconds
  apart, saying so in the terminal; after that it stays closed with
  Reconnect. A shell you exited, a session you closed, and a sign-in the
  server refused are left alone.

### Changed
- **Home's group switcher no longer offers No Group.** Servers in no group
  are under All; a choice of their own read as a group.

## [0.2.12] - 2026-10-21

### Fixed
- **Load from File… did nothing in New SSH Key.** The file picker is now
  attached to the sheet that is open instead of the window behind it, so it
  appears. (#12)

## [0.2.11] - 2026-10-20

### Fixed
- **0.2.10 could crash on launch or on Home.** The new card grid trapped
  when SwiftUI asked it for its ideal size with an unbounded width, which
  some windows do; the grid now treats any width no row of cards could have
  as one column.

## [0.2.10] - 2026-10-20

### Added
- **A terminal on this Mac.** File › New Local Terminal (⌘T), or New Local
  Terminal in a menu bar server's menu, opens your login shell in a Tamio
  terminal, with your Ghostty settings, listed under Sessions as This Mac.
  When the shell exits, New Shell starts another in its place.

### Fixed
- **The sidebar slides open smoothly, and the toolbar holds still.** Three
  things went wrong at once on macOS 26. The search field was the system
  one, which folded to an icon while the toolbar was briefly short of room
  mid-slide; it is now Tamio's own, which never folds. The sidebar button
  was AppKit's, which it moves into the sidebar's part of the toolbar
  partway through the slide and dropped into the » menu until the slide
  ended; it is now Tamio's own, in the content's part. And Home's cards were
  laid out again at every frame, with the OS line measured three ways and
  the buttons each time, so with live status on a frame took up to 100 ms
  and the sidebar jumped halfway; the cards now measure those once, and the
  grid moves cards instead of rebuilding rows. Cards also fill the row, with
  no space left over at the right. The 0.2.9 change that moved the page by
  an offset is gone: it made the cards jump instead.

## [0.2.9] - 2026-10-20

### Added
- **Sign in with keys an SSH agent holds.** An identity can now use an SSH
  agent instead of a stored key: the system agent, 1Password's, or any other
  socket such as Secretive's or gpg-agent's. The agent signs; the private key
  never comes into Tamio, and only the socket and, if you choose one, the key
  to offer are kept and synced. Edit an identity, choose SSH agent, and pick
  one of the agent's keys or let each be tried in turn. Importing from
  ~/.ssh/config offers the agent a host names with IdentityAgent, and reuses
  an agent identity already made for it.

### Fixed
- **The sidebar slides open with less stutter.** On macOS 26 the sidebar
  floats over the page, and every step of its slide moved the page's margin,
  so the whole page was laid out again at each frame. The page now moves
  with the sidebar without being laid out, and is laid out once, after an
  opening slide stops or as a closing one starts.

## [0.2.8] - 2026-10-19

### Fixed
- **The sidebar slides open smoothly.** Showing the sidebar stuttered, worst
  on Home and with terminals open: every step of the slide redrew Home's
  server cards, laid out again every terminal, Files, Monitor and Settings
  page kept behind the one in view, and told each terminal's server its new
  size. Pages out of sight now keep their size until they are shown, Home
  redraws only when its inspector would change width, and a terminal's server
  hears its size once it has settled.

## [0.2.7] - 2026-10-19

### Changed
- **Closing the window keeps Tamio running in the background.** Clicking the
  close button or pressing ⌘W closes the window without quitting the app, so
  the MCP server, port forwards and open terminals stay connected and the
  window opens again at once from the Dock, the menu bar or ⌘0. While the
  window is closed, background status polling pauses (waking on demand when an
  agent asks for metrics, if Live server status is on), Files and Monitor
  pages close, and App Nap is allowed whenever no SSH session is active. Quit
  (⌘Q) still quits the app.

## [0.2.6] - 2026-10-19

### Added
- **A server can sign in with no password or key.** Credentials in New or
  Edit Server has a third choice, None, for a server that trusts the
  connection itself, as Tailscale SSH does: Tamio asks to sign in with
  nothing, and the server lets the user in. Terminals, Files, live status,
  snippets, port forwards, the menu bar and agents all sign in that way; a
  server that wants credentials after all says which. Agents set it with
  `"auth": "none"` in add_host or update_host; list_hosts shows `none` for
  such a server and `missing` for one Tamio has nothing to sign in with.
- **Import servers from OpenSSH configuration.** Servers › Import previews
  concrete Host aliases with their effective address, user, port, credentials,
  source location and compatibility warnings. Includes and defaults are
  resolved by the Mac's OpenSSH using a frozen, inspected configuration,
  with the Mac's own /etc/ssh/ssh_config applied after yours, as ssh does;
  Match exec requires explicit trust, and resolution has cancellation, time
  and output limits. Private keys are copied only with permission, shared
  keys are reused, and existing servers are skipped unless explicitly updated.
  ProxyCommand and supported single- or multi-hop ProxyJump connections are
  preserved, with a warning about local configuration and key dependencies.
  The source files and OpenSSH known_hosts are never modified or imported;
  unsupported authentication, forwarding and trust policies are disclosed
  before confirmation. Dynamic Includes that cannot be inspected safely are
  rejected. Available in English and Simplified Chinese.
- **Tamio speaks Simplified Chinese.** On a Mac set to Simplified Chinese,
  its pages, sheets, settings and the terminal's configuration catalog are in
  Chinese; server names, addresses, paths and commands stay as they are. What
  agents are told through MCP stays in English, so they read it the same on
  every Mac.

## [0.2.5] - 2026-10-19

### Added
- **Settings sync between your Macs.** Light or dark, the terminal's whole
  configuration (fonts, colours, cursor, keys) and font size, the session
  switches, hidden files, the connection timeout, and live status with its
  refresh now go through iCloud sync like your servers do, under the new
  Settings switch in iCloud Sync. Each setting keeps its latest change, so
  changing the font on one Mac and the theme on another keeps both. Whether
  the MCP server runs, the agents allowed to act without asking, and update
  checks stay with each Mac.
- **Paste files to upload them.** Copy files or folders in Finder, then press
  ⌘V in a server's pane in Files: they upload to the folder it shows, like a
  drop. In the Mac's pane, ⌘V copies them there. The server's pane takes the
  keyboard when Files opens; a click among the files gives it to a pane.
- **Files follows the terminal's folder.** Turn on Shell integration in Edit
  Server › Advanced, and each new terminal on that server reports its folder
  at every prompt; switching to Files then opens the folder the terminal was
  last in, and the pane's Actions menu has Go to Terminal's Folder. It works
  with bash, zsh and fish, lasts only for the session and changes nothing on
  the server. A server whose shell reports its folder by itself needs no
  switch. Browsing elsewhere in Files stays put until the terminal moves.

### Fixed
- **Terminals open on JumpServer bastions.** A JumpServer (Koko) bastion
  closed the session right after signing in, because Tamio sent the window
  size before asking for a shell and the bastion never answered. The size now
  follows the shell, so its asset menu appears. When a server refuses the
  terminal or the shell, the terminal now says so instead of only Connection
  Closed.

## [0.2.4] - 2026-10-18

### Added
- **A proxy command for a server.** In Edit Server › Advanced, a Proxy command
  field carries the connection through a command instead of directly to the
  address, the way ssh_config's ProxyCommand does: a Cloudflare Access tunnel
  is `cloudflared access ssh --hostname %h`, where `%h` is the address and
  `%p` the port. Terminals, SFTP, live status, port forwards, snippets and
  agent commands all go through it, and a command that fails to start says
  why. It is kept with the server and synced. Left empty, the server connects
  directly, as before.

### Fixed
- **The group switcher no longer flashes on a click.** Choosing a group, or
  clicking the one already chosen, showed a large glass lens and snapped the
  selection back for a moment; the selection now slides to the new group, and
  the server cards stay put instead of animating as the list changes.

## [0.2.3] - 2026-10-18

### Added
- **Home shows one group at a time.** A switcher at the top left of the
  toolbar, beside search and New Server, lists All, every group a server is
  in, and No Group for the servers in none; a click shows only that group's
  cards, and the choice is kept for the next launch. It appears once a
  server has a group.

## [0.2.2] - 2026-10-18

### Changed
- **New Server starts on the first SSH key.** With a key in Identities, the
  dialog opens with SSH key chosen and the first key picked; a password is a
  click away. With no key yet it starts on Password, as before.

### Fixed
- **A right-click anywhere on a session row opens its menu.** The menu
  answered only a click on the row's text or symbols; the space between
  them, and above and below, did nothing.

## [0.2.1] - 2026-10-18

### Added
- **A notice when the keychain keeps the key back.** If macOS does not hand
  Tamio its master key (the "wants to use your confidential information"
  prompt denied, or a differently signed copy of Tamio), the sidebar says so
  and what to do, instead of the app looking empty; nothing is written until
  the key is back.

### Changed
- **Session rows in the sidebar start with the server's name.** The server
  symbol before it is gone, so a long name has the room; the whole name is in
  the row's tooltip.

### Fixed
- **Home's first card spans the page.** With no server saved yet, the card
  stopped at 640 points and left the rest of the page empty.

## [0.2.0] - 2026-10-18

### Added
- **A snippets panel beside every terminal.** The toolbar's Snippets button
  (⌥⌘S) opens a panel of the saved snippets: a click types one at the prompt
  and runs it, and its menu inserts it without running, copies it or edits
  it. New snippets can be made there too.
- **Paste protection asks first.** With Paste protection on (Settings ›
  Mouse & Clipboard), pasting text with line breaks or control characters
  into a terminal shows the text and asks before pasting it; before, it was
  pasted at once.
- **VoiceOver reads the sidebar and the server cards.** Every sidebar row and
  every card on Home has a name and can be pressed.

### Changed
- **Tamio is a native Mac app.** It is built on AppKit instead of Mac
  Catalyst: the toolbar, sheets, alerts, open panels, menus and the menu bar
  item are the Mac's own, the update window is Sparkle's, and the app is one
  bundle without a plugin. Servers, identities, snippets, settings and the
  master key carry over.
- **The changelog is organised by kind of change.** Added, Changed, Fixed and
  Removed, as in Keep a Changelog, instead of by area of the app; the update
  window shows the same.
- **Terminal pages end level with the sidebar's Settings row,** with the
  connection line in a slim strip under the terminal; Home's inspector ends
  on the same line.
- **Terminal text keeps its distance from the edges.** Every terminal, the
  batch run sheet's included, starts with 12 points of padding at the sides
  and 10 above and below, instead of Ghostty's 2; Settings › Window › Padding
  still sets it.

### Fixed
- **The batch run sheet shows a server as done the moment it finishes.** It
  stopped redrawing once the last server finished, so the count and the
  states stayed stale until something else redrew it.
- **The batch run sheet's output no longer sits in a dark frame** in light
  mode; the terminal draws its own background.

### Removed
- **The Recent settings** (remember recent servers, number to keep, Quick
  Connect commands): nothing on the Mac showed recent servers, so the
  switches changed nothing.
- **Hide the mouse while typing**, from Terminal › Mouse & Clipboard: the
  embedded terminal never hid it.

## [0.1.4] - 2026-10-18

### Changed
- **The group badge follows the server name** in the server list, so every
  name starts at the same edge.
- **The window cannot be made smaller than 960 by 640 points.** One restored
  smaller grows to that, so the sidebar's Settings row is never cut off.

### Fixed
- **The sidebar's collapse button no longer drops to a second row, and the
  server cards no longer flicker.** Catalyst dropped the window's toolbar
  whenever the window sat exactly at the content's minimum size, and the app
  then rebuilt its pages twenty times trying to get it back, which faded every
  card in again each time. Neither happens now.
- **A server whose connection died while the Mac slept keeps its readings.**
  Its card no longer blanks; it is reconnected within a second.
- **The update window shows release notes as text,** not as HTML markup.

## [0.1.3] - 2026-10-18

### Added
- **Tamio installs with Homebrew:** `brew install --cask owo-network/brew/tamio`.

### Fixed
- **Agent activity never cuts a command off.** A short command shows whole; a
  longer one, or a task's steps, shows behind a click.

## [0.1.2] - 2026-10-18

### Added
- **A server with several terminals lists each one in the sidebar,** under the
  server. Right-click a session to duplicate a terminal, reconnect or close it.
- **Hidden files can be shown or hidden,** in Settings › General › Files or a
  pane's Actions menu. They are hidden unless you turn them on.

### Changed
- **A server's Files pane opens in the home folder** of the user Tamio signs
  in as, not at the root of the disk.
- **Containers and processes show their last reading at once** and refresh
  behind it; containers list before their figures arrive.
- **Disks leave out system mounts:** container layers, snaps, memory
  filesystems, Time Machine snapshots and the system's own volumes, and each
  disk shows once.
- **The panel names its server on a row of its own.**

### Fixed
- **Files can be left again.** The Terminal · Files · Monitor switcher is on
  the Files page too; it had gone missing there.
- **A click on a server card shows its server at once,** and the cards no
  longer stutter as the panel opens.

### Removed
- **The tab bar above the terminal.** The sidebar lists the terminals instead.
- **The built-in editor.**

## [0.1.1] - 2026-10-18

The first release of Tamio, an SSH client for the Mac.

### Added
- **Servers.** New Server is a dialog: address, label, group, tags, username
  and port, then a password or an SSH key. An empty username signs in as
  `root`. The server list shows each server's group as a badge, with live CPU,
  memory, disk and network.
- **Identities.** Paste a key, load it from a file, or generate an Ed25519 key.
  A private key is never shown again once saved.
- **Home.** A card for every server with live CPU, MEM and DISK, the operating
  system's logo, and a country flag for labels such as `JP Tokyo`. Select a
  card for its details: overview, processes, containers and agent activity.
  Search and New Server sit in the toolbar.
- **Files.** Two panes, this Mac and the server, each switchable to any
  server. Drag files between the panes or from Finder to copy them; folders go
  whole. Drag a file from a server to Finder to download it. Transfers run in a
  queue with progress, speed, time left, cancel and retry, and a notification
  tells you when one ends while Tamio is in the background.
- **Agents (MCP).** Claude Code, Codex and other MCP clients can list your
  servers and their live status, and, once you approve, run commands and
  manage servers, keys, snippets and port forwards. Agents never see passwords
  or private keys. What agents do is recorded per server, under the server's
  Activity: an agent names the task each step serves ("Install nginx"), and
  all the steps of a task are one entry, with each step and its result under
  it. Settings › MCP turns the server on or off, sets up Claude Code, Codex and
  the Tamio skill, and filters the activity by server.
- **Approvals once, for an hour, or always,** for agents that work alone while
  you are away. Always-allowed agents are listed in Settings › MCP, where they
  can be revoked.
- **iCloud sync, on unless you turn it off,** so what agents did on your
  servers is not lost with a Mac. Servers, identities, snippets, port forwards
  and known host keys stay the same on all your Macs, end-to-end encrypted
  under a passphrase only your devices know. Tamio makes it and keeps it in
  iCloud Keychain; Settings shows it for a device without iCloud Keychain.
  Agent activity from every Mac is kept together.
- **Updates itself.** A new version shows at the bottom of the sidebar, with
  its release notes in the update window.
- **A new icon:** a glass terminal window, its prompt followed by an agent's
  typing dots, in front of the servers it works on.

### Changed
- **Switching between light and dark is smooth.**
- **Settings never squeeze a title into a narrow column:** a wide control moves
  under its title instead.
