<div align="center">

<img src="./Application/TamioMobile/TamioMobile/Application/Assets.xcassets/TamioLogo.imageset/TamioLogo.png" width="104" height="104" alt="Tamio App Icon" />

# Tamio

**Native SSH Client, Live Fleet Telemetry & AI Ops Hub for macOS, iOS & iPadOS**

<p>
  <strong>English</strong> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a>
</p>

<p>
  <a href="https://github.com/zxfccmm4/tamio/releases/latest"><img src="https://img.shields.io/github/v/release/zxfccmm4/tamio?style=flat-square&color=007AFF&label=Release" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2017%2B%20%7C%20iPadOS%2017%2B%20%7C%20macOS%2014%2B-1C1C1E?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="https://github.com/zxfccmm4/tamio/actions/workflows/ios.yml"><img src="https://img.shields.io/github/actions/workflow/status/zxfccmm4/tamio/ios.yml?style=flat-square&label=CI" alt="CI Status" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#highlights">Highlights</a> &nbsp;·&nbsp;
  <a href="#platform-parity">Platform Parity</a> &nbsp;·&nbsp;
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="#build-from-source">Build</a> &nbsp;·&nbsp;
  <a href="./CHANGELOG.md">Changelog</a>
</p>

</div>

---

Tamio is a native **Swift 6 / SwiftUI** SSH client and AI-powered fleet operations workspace built for Apple platforms — combining a GPU-accelerated **Ghostty** terminal, agentless live server monitoring, a **NASA 3D Globe** fleet dashboard, dual-pane **SFTP**, end-to-end encrypted **iCloud sync**, cross-platform **AES-256-GCM backups**, and an in-app **AI Fleet Assistant** powered by Tamio's **MCP** engine.

> [!NOTE]
> **Upstream Lineage**: `zxfccmm4/tamio` is an active secondary development fork of **[missuo/tamio](https://github.com/missuo/tamio)** (MIT). All original macOS architecture, shared `Foundation/` packages, and upstream history are preserved while bringing **`TamioMobile` (iOS 17+ / iPadOS)** and **native `Tamio` (macOS 14+)** to full feature parity.

---

## Platform Parity

| Capability | macOS (`Tamio`) | iOS & iPadOS (`TamioMobile`) |
| :--- | :---: | :---: |
| **Ghostty GPU Terminal, Find Bar, Jump Hosts & SOCKS5** | Yes | Yes |
| **Fleet Overview Dashboard, 3D Globe & 360° Flat Map** | 4K Metal PBR (RealityKit / SceneKit) | 2K On-Demand Metal SceneKit (0 FPS idle) |
| **4 Home Card Styles & Automatic VPS GeoIP Flags** | Standard · Telemetry · Compact · List | Standard · Telemetry · Compact · List |
| **4K Earth SSH Flight Route Animation** | Click-to-skip 3D orbital arc | Tap-to-skip + `CoreHaptics` |
| **Agentless 4-Tab Live Monitor** | Overview · Charts · Processes · Docker | Overview · Charts · Processes · Docker |
| **AI Fleet Assistant & Live SSH Copilot** | Docked / resizable / Always-on-Top window | Interactive half-sheet + live terminal banner |
| **MCP Server & Dedicated Sidebar Tab (`⌘6`)** | 35 tools · 7 AI clients one-click install | Reuses shared 26 server ops tools in-app |
| **Dual-Pane SFTP, Sync & `.tamiobackup.json`** | Multi-stream resume · External editors · iCloud · AES-256-GCM | Multi-stream resume · File browser · iCloud · AES-256-GCM · Face ID |
| **Unified Diagnostic Logs (`OSLog` + Console)** | Settings › Diagnostics (`⇧⌘L`) Split Inspector | High-density 3-line list · Composable filters |
| **System Integration** | GitHub Releases Auto-Updater · Shortcuts | Software Update & IPA Export · Live Activities · Dynamic Island · Ghost Remote |
| **5-Language Localization** | `en` · `zh-Hans` · `zh-Hant` · `ja` · `ko` | `en` · `zh-Hans` · `zh-Hant` · `ja` · `ko` |

---

## Highlights

### 1. Fleet Overview, NASA 3D Globe & High-FPS Home Cards
- **Adaptive Fleet Overview Dashboard**: Toggleable summary header with 4 KPI tiles (`Online Nodes`, `Average CPU`, `Memory Usage`, `Regions`), a NASA Blue Marble & Black Marble **3D Globe** (RealityKit Metal PBR on macOS 15+ with on-demand SceneKit for macOS 14 and large fleets; strictly on-demand Metal SceneKit on iOS/iPadOS with Fresnel atmospheric glow and cached region pills), a switchable **360° Interactive Flat World Map**, and aggregated **Live Network** Swift Charts with scrub and pin support.
- **Smooth Scrolling, Large-Fleet Efficiency & Zero-Idle Thermal Budget**: Earth textures decode and grade asynchronously off the main thread (4K on macOS, 2K downsampled on iOS with memory-warning and theme-switch cache eviction). On iOS, the 3D Globe renders strictly on demand (**0 FPS at rest**), Overview sampling runs only while visible on the active Home tab at 5-second intervals (capped at 61 snapshots), continuous timers and infinite pulse/shimmer animations are eliminated, and Home cards use value-typed snapshots, conditional drag modifiers, and visible-card refresh prioritization. Across both platforms, background monitoring shares at most 6 concurrent SSH sessions, reuses recent counter baselines to skip redundant `/bin/sleep 1` and static probes, pauses iOS polling in `.background` (and preserves active sessions across brief `.inactive` interruptions) without tearing down sessions or clearing cached readings, immediately releases finished SSH command channels and shuts down quiet-link sockets before `libssh2_session_free` to prevent long-running memory leaks, cleanly exits SSH event-loop threads on disconnect, and defaults fleets above 20 servers to the flat map.
- **4 Selectable Card Styles, Custom Sorting & Auto GeoIP**: Switch seamlessly between **Standard**, **Telemetry**, **Compact**, and **List** views (with dedicated full-width server title rows and a two-row compact Nodes Overview bar on iOS) with drag-and-drop custom ordering (`Custom Order`, `Online First`, `Name`, `CPU`, `Memory`, `Load`), a one-click **Hide Offline** toggle with live hidden-count badge, cached region detection (ISO/IATA codes, English/CJK city names, hostnames), batched non-blocking public-IP GeoIP backfills (strictly skipping private/LAN/Tailscale IPs), and a manual Region picker.

### 2. AI Fleet Assistant, SSH Copilot & Dedicated MCP Hub
- **Dedicated MCP Sidebar Tab (`⌘6`, macOS) & 35 Shared Tools**: Equal-height Surge-style cards with official vector brand icons for **Claude Code, Codex CLI, Cursor, Claude Desktop, Windsurf, VS Code, and Gemini CLI** — featuring one-click install/update/uninstall, live JSON-RPC handshake checks, Tamio Skill installation, per-host access controls, and off-main-thread socket writes and config scans. Includes 26 server ops tools plus 9 approval-gated app management tools (`get_app_status`, `list_groups`, `list_sessions`, `open_terminal`, `open_files`, `open_monitor`, `close_session`, `navigate_app`, `update_app_settings`).
- **Live SSH AI Copilot**: On macOS, resize the split panel, expand reading width, or detach into a floating Always-on-Top `NSPanel` with AppKit-locked window sizing. On iOS/iPadOS, keep interacting with your terminal behind the half-sheet Copilot (`presentationBackgroundInteraction`) and monitor AI commands from a pulsing terminal banner. Live SSH strips and approval cards scroll multi-line scripts cleanly inside bounded heights (no truncation or clipped chrome), and executed commands render inline **SSH Operation Cards** with collapsible output and Copy / Insert / Run controls.
- **200K–1M Context Window & Hang-Free Architecture**: Default 200K token context budget (presets up to `1M`), clickable context meter, **Auto-Compact Long Context** and on-demand **Compact In-Place** rolling summaries, head/tail-preserving tool output compaction, default-on cross-session memory, searchable virtualized model popovers, cached off-main-thread Keychain and `FoundationModels` probes, debounced draft/index saves, async conversation hydration, background terminal snapshot secret redaction, and off-main-thread Markdown parsing.
- **Standalone `Packages/AssistantKit` (v0.3.0) & Metal Disintegration FX**: Core multi-provider streaming engine (OpenAI Chat Completions & Responses API `/responses`, Anthropic automatic Prompt Caching breakpoints, `developer` role, `preservedThinking`, `extraFields` passthrough, custom HTTP headers & JSON body fields, curated `AIModelCatalog` with manual capability overrides, real API token & cache-hit reporting, 15-minute long-reasoning timeouts, per-provider `temperature`/`maxOutputTokens`, base system prompt freezing, reply version history, interrupted tool run sanitization, and JSON config import/export), Keychain store, context compaction, approval gate, and full-parity macOS/iOS SwiftUI chat components live in the reusable `Packages/AssistantKit` package (`AssistantKit` + `AssistantUI`, backed by `MarkdownView 4.9.1`). Features native multiline editors on both platforms (`MacComposerTextView` on macOS with CJK IME-safe Return handling, `Return` vs `⌘+Return` send modes, clipboard image/file paste, auto-attached large text, and workspace shortcuts `⌘N` / `⌘K` / `⌘.` / `⌘⇧C`; native UIKit `IOSComposerTextView` on iOS with clipboard paste, synchronized Liquid Glass tab-bar accessory morphing, overflow-free iOS 26/27 toolbars, and iOS 18+ Zoom Transitions), ImageIO attachment normalization with EXIF/GPS privacy scrubbing, externalized binary attachments, PDF import (extracted text or rendered page images), native audio inputs & streaming generated images, iOS `PhotosPicker`, per-conversation draft attachments, vision/audio/tool/reasoning capability guards, Markdown-aware citations, **Manage Templates…** (`AssistantChatTemplatesSheet` + built-in SSH/Ops templates), a hardened **Streamable HTTP / SSE MCP client** with Keychain-stored headers and an in-app editor on both macOS and iOS, **Export Image…** (`AssistantConversationExportSheet` with `380pt`/`680pt`/`1200pt` presets, Light/Dark preview, and native `MarkdownTextView` capture) plus **Copy as Image** / **Copy as Markdown** / **Compact Context**, configurable haptic feedback, and a Telegram-inspired 2D Stable Fluids **Metal GPU fluid & dust disintegration animation** when deleting AI conversations or messages (respecting Reduce Motion).
- **Providers, Safety & Skills**: Supports **10+ remote providers** (OpenAI, Anthropic Claude, Google Gemini, DeepSeek, OpenRouter, xAI, Magpie, Ollama — with optional API keys for Magpie and local providers — plus OpenAI/Anthropic-compatible relays with Test Connection & Fetch Models) and **Apple Intelligence** (On-Device & Private Cloud Compute, automatically bridging every active Tamio SSH tool, Ops Skill, and external MCP server via `AssistantFoundationModelsToolProxy` through Ask/Agent mode rules, in-place approval cards, and activity traces), local secret redaction, command risk grading (Read-only / Modify / High Risk, ignoring benign `/dev/null` sinks), inline approval cards, and **14 built-in Ops Skills** plus custom `SKILL.md` import.

### 3. Ghostty Terminal, 4K SSH Flight Animation & Automation
- **Full-Featured Terminal**: GPU-accelerated Ghostty rendering (`libghostty-spm 2.2.2026120701`, crisp default Latin/CJK rendering with `font-thicken` off by default) with **Terminal Find Bar (`⌘F` / `⌘G` / `⇧⌘G` / `Esc`)**, native **Jump Hosts** (`ProxyJump`), **SOCKS5 (`-D`)** dynamic port forwarding, and native **Apple Shortcuts (`AppIntents`)** (`Open Server Terminal`, `Run SSH Command`, `Read Terminal Output`, `Send Input to Terminal`).
- **Cinematic 4K Earth SSH Flight Route**: Optional non-blocking 3D Earth flight animation on connect — whole-Earth reveal, departure dive-in, glowing orbital arc tracking, target lock-on reticle, jet contrail, mini route track HUD, and emerald VPS touchdown — paired on iOS with synchronized multi-phase `CoreHaptics` feedback respecting intensity preferences and Reduce Motion.
- **Mobile Ergonomics (`iGhostVT`-inspired)**: Zero-flicker persistent `ZStack` tabs, Safari-style swipeable tab capsule & iPad top tab strip, customizable touch keyboard bar, interaction & software-keyboard locks, `Keep Awake`, `NWPathMonitor` auto-reconnect, **Dynamic Island / Lock Screen / StandBy Live Activities**, and **Ghost Remote** (`_ighostvt._tcp` LAN discovery, 6-digit TLS-PSK pairing, `.vtrpsc` relay import).

### 4. Agentless 4-Tab Live Monitor
- **Overview**: Single-pass `Canvas` smooth Bezier sparklines with macOS hover scrubbing, animated CPU/Memory ring gauges, load health badges, network interfaces & TCP stats, and per-mount Disk I/O.
- **Charts**: 6 animated Swift Charts (`CPU`, `Memory / Swap`, `Disk`, `Processes`, `Upload / Download`, `TCP / UDP`) with draw-in animations, scrub inspection, pause/resume, and bounded LRU + memory-warning cache eviction on iOS.
- **Processes & Containers**: Sortable process table (`CPU` / `Memory` / `PID`) with `kill` / `kill -9` actions, plus live Docker container list with one-click `Start`, `Restart`, and `Stop`.

### 5. SFTP, Encrypted Sync, Backups & Native Apple HIG
- **Cross-Platform `.tamiobackup.json`**: Selective 4-category export/import (`Servers & SSH Credentials`, `Snippets & Port Forwards`, `AI Providers & API Keys`, `Ops Skills & AI Preferences`) using **AES-256-GCM** (PBKDF2-HMAC-SHA256) or plaintext JSON with Merge/Replace preview across iPhone, iPad, and Mac.
- **Resumable Multi-Stream SFTP & Link Resilience**: Large downloads (≥ 4 MiB) stage into `.tamio-part` files with per-chunk resume manifests and automatically split across up to 4 parallel work-stealing SFTP streams (2 over jump hosts or `ProxyCommand`) with automatic chunk retries and resume-from-checkpoint on retry. Backed by `TCP_NODELAY`, kernel TCP keepalives (`SO_KEEPALIVE`), `poll()`-driven `NSRemoteShell` I/O, 512 KiB sliding-window pipelined transfers, decoupled 30 s+ mid-transfer stall timeouts, immediate fatal-error session teardown with one-shot browser auto-reconnect and MCP connect retry, concurrent `FileBrowser` + `TransferQueue` with memoized sorting, syntax-highlighted remote editing, cached external editor detection (`VS Code` / `Cursor` / `Zed`), end-to-end encrypted iCloud sync (with pre-read KVS refresh and App Store `SC_Info` entitlement recognition), and Face ID / Passcode App Lock on iOS.
- **Native Software Updates, Unified Diagnostics & 5 Languages**: Redesigned macOS **GitHub Releases Auto-Updater** (`Sparkle 2.10.1`) with styled Markdown release notes, a 3-step Download → Verify & Extract → Restart progress dock (with background mode), SHA-256 verification, and reliable relaunch; native iOS & iPadOS **Software Update** with `.ipa` downloads, SHA-256 checks, and direct export to Files or Share Sheet for self-signing; unified **Diagnostic Logs** on both iOS and macOS powered by a shared tee-pipe capture engine (`DiagnosticLogCapture`), structured parser, previous-run crash log retention, and in-process `OSLog` inspection (with composable `+ Add Filter` chips and high-density 3-line rows on iOS, plus a split-pane inspector under Settings › Diagnostics / `⇧⌘L` on macOS); Apple-native **What's New** sheets on every release; and complete localization across **English, Simplified Chinese, Traditional Chinese, Japanese, and Korean** (2,600+ macOS / 3,000+ iOS strings plus 690+ `AssistantKit` strings).

---

## Install

Every `v*` release tag (or manual workflow run) automatically builds and publishes both packages to **[GitHub Releases](https://github.com/zxfccmm4/tamio/releases/latest)**:

| Platform | Package | Installation |
| :--- | :--- | :--- |
| **macOS 14+** | `Tamio-<tag>-macOS.dmg` | Drag `Tamio.app` into `/Applications`. Supports Apple Silicon & Intel (Universal). |
| **iOS / iPadOS 17+** | `TamioMobile-<tag>.ipa` | Sideload unsigned `.ipa` via **AltStore**, **SideStore**, **Sideloadly**, **Feather**, **LiveContainer**, or **TrollStore**, or build directly in Xcode. |

> [!TIP]
> Fork macOS releases are signed ad hoc. On first launch, right-click `Tamio.app` → **Open**, or run:
> ```sh
> xattr -dr com.apple.quarantine /Applications/Tamio.app
> ```

---

## Build from Source

Requires **Xcode 26+** and **Swift 6**.

> [!NOTE]
> `App.xcworkspace` (macOS) and `TamioMobile.xcworkspace` (iOS) share local `Foundation/*` Swift packages. Close one workspace in Xcode before opening the other.

### macOS (`Tamio`)

```sh
git clone https://github.com/zxfccmm4/tamio.git
cd tamio

# Debug build (ad-hoc signed)
bash Workflow/Scripts/build-macos.sh

# Package an ad-hoc signed macOS DMG locally
CODE_SIGN_IDENTITY="-" bash Workflow/Scripts/release.sh mac
```

### iOS / iPadOS (`TamioMobile`)

```sh
# Build for iOS Simulator
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO build

# Package an unsigned IPA locally
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/dd-ios-release CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload && cp -R /tmp/dd-ios-release/Build/Products/Release-iphoneos/Tamio.app Payload/
zip -r -q TamioMobile-ios.ipa Payload
```

### Unit Tests & Project Generation

```sh
swift test --package-path Packages/AssistantKit
swift test --package-path Foundation/TamioModule
swift test --package-path Foundation/TamioAssistant
swift test --package-path Foundation/TamioTerminal
swift test --package-path Foundation/MachineStatus
swift test --package-path Foundation/MachineStatusView
```

After editing `project.yml`, regenerate the project with `cd Application/Tamio && xcodegen generate` or `cd Application/TamioMobile && xcodegen generate`.

<details>
<summary><strong>Repository Layout & Automated CI Releases</strong></summary>

| Path | Description |
| :--- | :--- |
| `Application/Tamio` | Native macOS app (SwiftUI + AppKit, Ghostty, MCP tab, Diagnostics inspector, auto-updater) |
| `Application/TamioMobile` | Native iOS & iPadOS app + `TamioMobileWidgets` Live Activities |
| `Packages/AssistantKit` | Standalone multi-provider AI engine (`AssistantKit`) and SwiftUI chat/Metal FX components (`AssistantUI`) |
| `Foundation/TamioModule` | Core store, iCloud sync, SFTP engine, GeoIP, Diagnostics (`Diagnostics/`), and MCP server (`Agent/`) |
| `Foundation/TamioAssistant` | Lightweight Tamio SSH/MCP adapter wrapping `Packages/AssistantKit` |
| `Foundation/TamioDesign` | Shared design tokens, Canvas charts, and cross-platform What's New sheet |
| `Foundation/TamioTerminal` | Ghostty terminal wrapper and configuration catalog |
| `Foundation/MachineStatus*` | Agentless SSH server telemetry collectors and shared status components |
| `.github/workflows/ios.yml` | Runs simulator CI on `main`/PRs and automatically builds & publishes `TamioMobile-<tag>.ipa` and `Tamio-<tag>-macOS.dmg` on every `v*` release tag |

</details>

---

## Credits & Upstream Lineage

- **[missuo/tamio](https://github.com/missuo/tamio)** — Upstream Tamio project (macOS app, `TamioModule`, `TamioTerminal`, `MachineStatus`, `CloudSync`, and MCP server)
- **[owngoal-dev/iGhostVT](https://github.com/owngoal-dev/iGhostVT)** — Ghostty mobile terminal ergonomics, Find Bar, Shortcuts & Ghost Remote inspiration (MIT)
- **[mizorewww/catussh](https://github.com/mizorewww/catussh)** & **[Lakr233/Rayon](https://github.com/Lakr233/Rayon)** — Original SSH foundation
- **[Lakr233/FlowDown](https://github.com/Lakr233/FlowDown)** — Multi-session AI conversation & streaming composer UX inspiration
- **[Ghostty](https://ghostty.org)** & **[libssh2](https://libssh2.org)**

## License

Released under the **[MIT License](./LICENSE)**. Third-party notices are listed in [Resources/LICENSE](./Resources/LICENSE).
