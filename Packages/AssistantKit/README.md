<div align="center">

# AssistantKit

**Standalone Swift 6 AI Assistant Engine & Drop-In SwiftUI Workspace for macOS, iOS & iPadOS**

<p>
  <strong>English</strong> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20%7C%20iOS%2017%2B%20%7C%20iPadOS%2017%2B-1C1C1E?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="https://github.com/zxfccmm4/AssistantKit/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/zxfccmm4/AssistantKit/ci.yml?style=flat-square&label=CI" alt="CI Status" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#one-line-ai-setup">AI Setup</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#package-structure">Structure</a> &nbsp;·&nbsp;
  <a href="#installation">Installation</a> &nbsp;·&nbsp;
  <a href="#quick-start">Quick Start</a> &nbsp;·&nbsp;
  <a href="#demo-app">Demo App</a> &nbsp;·&nbsp;
  <a href="#customization">Customization</a> &nbsp;·&nbsp;
  <a href="#localization">Localization</a>
</p>

</div>

---

**AssistantKit** is a zero-business-coupling Swift Package extracted from [Tamio](https://github.com/zxfccmm4/tamio) that gives any Apple-platform app a complete, production-ready AI assistant stack:

- **`AssistantKit`** — Zero third-party dependencies. Multi-provider SSE streaming, model catalog & capability inference, Apple Intelligence & Private Cloud Compute support, Keychain credential storage, atomic disk persistence with full-text search, rolling context compaction, protocol-driven tool calling with inline approval gating, zero-dependency MCP client, and `SKILL.md` runbooks.
- **`AssistantUI`** — Native cross-platform SwiftUI components and turnkey workspaces for macOS, iOS, and iPadOS (aligned with iOS 27 / macOS 27 Liquid Glass aesthetics and iOS 18+ Zoom Transitions), powered only by `AssistantKit` and [`MarkdownView`](https://github.com/Lakr233/MarkdownView).

---

## One-Line AI Setup

Paste this single sentence into your AI coding agent (Claude Code, Codex, Cursor, Antigravity, etc.) to install, configure, and wire `AssistantKit` into your app automatically:

```text
Read https://github.com/zxfccmm4/AssistantKit and integrate it into this project: add the Swift Package dependency (linking AssistantKit and AssistantUI), inspect my app's bundle ID, platforms, and features to configure AssistantConfiguration and AssistantManager with an isolated storageNamespace, custom AssistantTool implementations, and dynamicSystemContextProvider, then mount AssistantMacView on macOS and/or AssistantIOSView with .assistantBottomAccessory on iOS using matching AssistantTheme styling and verify the build passes.
```

---

## Requirements

| Requirement | Minimum | Notes |
| :--- | :--- | :--- |
| **macOS** | 14.0+ | On-device Apple Intelligence on macOS 26+; Private Cloud Compute on macOS 27+ |
| **iOS / iPadOS** | 17.0+ | On-device Apple Intelligence on iOS 26+; `.assistantBottomAccessory` on iOS 26.1+ |
| **Swift / Xcode** | Swift 6.0 / Xcode 26+ | Uses strict concurrency (`Sendable`, `@MainActor`, `@Observable`) |
| **Dependencies** | `AssistantKit`: None<br>`AssistantUI`: `MarkdownView` (`>= 4.9.1`) | No networking, keychain, or persistence third-party dependencies |

---

## Features

### Multi-Provider Streaming, Catalog, On-Device & Pluggable Backends
- **OpenAI Chat Completions (`/chat/completions`) & Responses API (`/responses`)**: Switchable per provider in Settings with live endpoint preview, full SSE streaming, multi-round JSON Schema tool calls (preserving provider `extraFields` such as Gemini `thought_signature`), structured & inline `<think>` reasoning separation, `developer` role & `preservedThinking` support, custom HTTP headers (`customHeaders`), extra JSON body fields (`additionalBodyFields`), configurable `temperature` / `maxOutputTokens`, real token & Prompt Cache usage reporting (`LLMTokenUsage`), multimodal vision/audio (`input_audio`) & live generated image streaming, long-reasoning timeouts (`900s` default), and resilient exponential retry.
- **Anthropic Messages (`/messages`)**: Full SSE streaming with Extended Thinking (`thinking` + `signature` replay), automatic **Prompt Caching** breakpoints (`cache_control: {"type": "ephemeral"}`), `tool_use` / `input_json_delta` tool calls, and multimodal image attachments.
- **10 Built-In Provider Presets & Endpoint Preview**: Categorized across **Cloud Providers** (`OpenAI`, `Anthropic Claude`, `Google Gemini`, `DeepSeek`, `xAI Grok`), **Routers & Local Gateways** (`OpenRouter`, `Magpie`, `Ollama (Local)`), and **Custom Compatible APIs** (`OpenAI Compatible`, `Anthropic Compatible`) — with live resolved chat endpoint preview, latency diagnostics, and remote `/models` discovery.
- **Model Catalog, Capability Overrides & Pinning**: `AIModelCatalog` infers model capabilities (`.visual`, `.auditory`, `.tools`, `.reasoning`, `.developerRole`, `.preservedThinking` via `AssistantModelCapabilities`), supports manual capability overrides in macOS & iOS Settings, splits multi-vendor model IDs (e.g., `anthropic/claude-sonnet-4-6`), supports cross-provider pinned favorites (`pinnedModels`), capability/vendor filtering (`AIModelFilter`), and multi-token search without polluting providers that report explicit `availableModels`.
- **Apple Intelligence & Private Cloud Compute Tool Bridge**: Integrates Apple's `FoundationModels` (`SystemLanguageModel` on macOS 26+ / iOS 26+ and `PrivateCloudComputeLanguageModel` on macOS 27+ / iOS 27+) with `AssistantFoundationModelsToolProxy` & `AssistantFoundationModelsSchemaSanitizer` bridging all registered `AssistantTool`s and MCP tools cleanly to on-device/PCC inference, plus off-main-thread cached availability & entitlement probes.
- **Pluggable Custom / Local Inference Backends**: Register custom `AssistantLLMBackend` engines (e.g., `mlx-swift-lm` or `llama.cpp`) on `AssistantManager` without adding dependencies to `AssistantKit`, paired with `AssistantLocalInferenceQueue` (FIFO serial permits, task cancellation, and cooperative `requestOffload()`).
- **Smooth Streaming Output**: `BalancedEmitter` smooths bursty SSE token chunks, `AssistantMarkdownStreamView` fades out smoothly on idle via `MarkdownView 4.9.1`, and a 2.5s silence timer surfaces a subtle waiting indicator during stalls.

### Conversation Engine, Multimodal Attachments & Context Management
- **Keychain-Backed Credentials & Config Exchange**: `AssistantKeychain` (`Security.framework`) stores provider API keys and sensitive MCP HTTP headers under your configured `keychainService`, with non-blocking preloading. `AssistantConfigExchangeBundle` exports/imports providers, MCP servers, and templates as versioned JSON (stripping secrets by default unless explicitly opted in).
- **Two-Tier Disk Persistence with Externalized Blobs & Search**: `AssistantConversationDiskStore` saves debounced `index.json` metadata plus lazy per-conversation JSON files while externalizing binary image/audio payloads to sidecar files (`attachments/<convID>/*.bin`), keeping full-text search fast across titles, summaries, messages, tool reasons, and targets.
- **Prompt Caching Stabilization & Rolling Compaction**: Freezes per-conversation base system prompts on first send, injects volatile timestamps into per-turn `<context>` user blocks for remote providers, supports configurable token budgets (`64K` – `1M`, default `200K`), rolling summaries, head/tail-preserving clipping (`clipPreservingHeadAndTail`), and atomic turn-group pruning so tool-call / tool-result pairs are never orphaned.
- **Multimodal ImageIO, Audio Processing & PDF Import**: `AssistantImageProcessor` downscales images to a bounded `2048px` bitmap, bakes EXIF orientation, strips GPS/EXIF metadata, preserves PNG only for real alpha channels, and builds `480px` thumbnails; `AssistantAudioProcessor` normalizes audio clips (WAV/MP3 pass-through, M4A/CAF/AIFF/FLAC -> 16 kHz mono PCM WAV) with inline playback preview; `PDFKit` imports PDFs as text or rendered page images; non-vision / non-audio models guard against accidental unsupported sends inline.
- **Markdown-Aware Citation Resolution**: `AssistantCitationResolver` links `[^1]` / `[^1, 2]` citations against session/tool reference URLs and cleans dangling citations while skipping fenced code blocks, inline code, LaTeX math (`$...$`, `$$...$$`, `\(...\)`, `\[...\]`), and genuine Markdown footnotes (`[^label]: ...`).
- **Rich Session Operations, Reply Versions & Native Long-Image Export**: Multi-session concurrent execution, non-destructive `previousVersions` reply history across regenerate/retry/rewrite, automatic cleanup of interrupted tool runs, cross-session memory summaries, per-conversation `draftAttachments` persistence, in-place message editing, fork/duplicate from any turn, one-tap AI rewrite presets (`AssistantRewriteAction`), customizable chat templates (`AssistantChatTemplate` + management sheet), native `MarkdownTextView` long-image export (`AssistantConversationCapture` & `AssistantConversationExportSheet` with `Small` / `Medium` / `Large` width presets and Light/Dark toggle), compress, and Markdown export.

### Protocol-Driven Tools, MCP & `SKILL.md`
- **`AssistantTool` Protocol**: Define read-only (`.readOnly`) or approval-gated (`.approvalGated`) tools with structured JSON Schema definitions (`LLMToolSchema`), `AssistantRiskAssessment` (`.readOnly`, `.modify`, `.destructive`), multimodal `images` / `audio` / `references` outputs, target extraction, and a 64 KB safety cap on model-visible output.
- **Hardened Zero-Dependency MCP Client & Cross-Platform UI (`AssistantMCP` & `AssistantMCPService`)**: Connect external Model Context Protocol servers over Streamable HTTP (with persistent `Mcp-Session-Id` reuse, `notifications/initialized`, 404/410 recovery, and HTTP `DELETE` disconnect) or full Legacy SSE (`endpoint` discovery + correlation), supporting `nextCursor` pagination, `notifications/cancelled`, `AssistantMCPAuthorizer`, Keychain-backed sensitive headers, multimodal base64 image/audio tool outputs, and full macOS & iOS add/edit management sheets.
- **Frozen Per-Turn Tool Sets**: `AssistantToolSet` snapshots offered tools for a turn, automatically injects/strips the required `reason` parameter (`AssistantToolReason`), strips `null` values, and preserves parameter display order (`AssistantToolArgumentOrder`).
- **Inline Approval Gate**: `AssistantApprovalGate` suspends tool execution until the user chooses **Allow Once**, **Allow for 1 Hour**, or **Deny** directly inside the composer card, automatically resolving `.deny` on task cancellation.
- **Ask / Agent Modes**: Optional read-only Ask mode that lets the model call `request_agent_mode` to request switching to Agent mode with tools.
- **`SKILL.md` Runbooks**: `SkillMDParser` and `AssistantSkillStore` parse YAML frontmatter (`name`, `description`, `version`, `category`), import from raw Markdown, local files, or GitHub URLs (auto-resolving `github.com/blob` or `tree` links to `raw.githubusercontent.com`), support pinning skills per conversation, and enable progressive disclosure via `LoadSkillTool`.

### Drop-In Cross-Platform `AssistantUI`
- **Turnkey macOS Workspace**: `AssistantMacView` includes a frosted-glass resizable collapsible sidebar (`AssistantMacSidebar` + `AssistantSidebarResizeHandle`), cross-provider dual-pane model switcher popover (`AssistantMacProviderModelPopover`), circular context usage meter (`AssistantMacContextUsagePopover`), onboarding hero & 2×2 hover-lift welcome cards (`AssistantMacSetupView`, `AssistantMacWelcomeView`), two-step categorized 2-column preset gallery & grouped-Form provider manager (`AssistantMacProvidersSheet` + `AssistantMacModelPresetsPopover`), IME-safe AppKit multiline editor (`MacComposerTextView` with `Return` vs `⌘ + Return` send modes and clipboard image/file pasting), desktop shortcuts (`⌘N`, `⌘K`, `⌘.`, `⌘⇧C`), and card-based skills manager (`AssistantMacSkillsSheet`).
- **Turnkey iOS & iPadOS Views**: Native iOS 27 Liquid Glass UI featuring priority-adaptive `AssistantIOSProvidersView` with 1-row Quick Add strip, two-step categorized preset picker (`AssistantIOSProviderPresetPickerSheet`), compact editor with inline model preview (`AssistantIOSProviderEditorView`), half-to-full-screen (`medium` / `large` detents) cross-provider model switcher with swipe-to-pin (`AssistantIOSModelPickerSheet`, `AssistantIOSVendorModelPickerSheet`), grouped history cards (`AssistantIOSHistoryView`), half-sheet copilot (`AssistantIOSCopilotSheet`), skills browser (`AssistantIOSSkillsView`), native UIKit multiline editor (`IOSComposerTextView` with real first-responder focus sync, `⌘ + Return` submit, and clipboard image/large-text pasting), compact non-overflowing Liquid Glass toolbar menus, native `PhotosPicker`, and `.assistantBottomAccessory(...)` floating tab bar accessory (iOS 26.1+).
- **Native Zoom Transitions & Configurable Haptics**:
  - Availability-guarded iOS 18+ native **Zoom Transitions** (`AssistantZoomTransitionSourceModifier` / `AssistantZoomTransitionDestinationModifier` + `Environment(\.assistantZoomNamespace)`) across attachment thumbnails, Quick Add & configured provider cards, custom icon picker, welcome model pill, and activity trace cards, cleanly falling back to default transitions on iOS 17 and plain text lists.
  - User-configurable **Haptic Feedback** (`AssistantHaptics` + `AssistantHapticStrength`: `.off`, `.light`, `.medium`, `.strong`) persisted in `AssistantManager` and adjustable in both iOS and macOS Settings with live preview feedback.
- **Composable Building Blocks**: `AssistantTranscriptView`, `ActivitySummaryRow`, `AssistantOperationCardView`, live `AssistantTraceSheetView`, `AssistantRawMessageSheetView`, `AssistantErrorRowView`, `ShimmerThinkingText`, `AIModelRowContent`, `AIModelCapabilityGlyphs`, FlowDown `UnifiedComposerView` with opt-in `Speech` dictation (`AssistantSpeechController`), in-place `ToolApprovalCardView`, `AssistantMarkdownView` (LRU-cached streaming Markdown + extensible code-block actions), `AIProviderBadgeView` & `AIProviderIconPickerSheet` (9 bundled SVG brand logos + 12 SF Symbols + 10 tints), and Metal GPU particle-dust disintegration (`AssistantDisintegrationController`).

---

## Package Structure

```text
AssistantKit/
├── Package.swift
├── Sources/
│   ├── AssistantKit/                      # Core engine (zero third-party dependencies)
│   │   ├── Actions/                       # AssistantRewriteAction presets
│   │   ├── Core/                          # Configuration, ConfigExchange, HapticStrength, Keychain, JSONValue, RiskAssessment
│   │   ├── MCP/                           # AssistantMCP (Streamable HTTP / Legacy SSE JSON-RPC 2.0 client, sessions, Keychain headers)
│   │   ├── Models/                        # Conversation, Message (reply versions, usage), Attachment, Image/AudioProcessor, ChatTemplate, ActivitySummary
│   │   ├── Pipeline/                      # AssistantManager, AssistantSession, MessageNormalizer, AssistantCitationResolver
│   │   ├── Providers/                     # AIProviderStore, AIModelCatalog, RemoteLLMClient (Chat/Responses/Anthropic), ProtocolSupport, AssistantLLMBackend, BalancedEmitter
│   │   ├── Storage/                       # AssistantConversationDiskStore (atomic JSON + sidecar blobs + full-text search)
│   │   ├── Tools/                         # AssistantTool, AssistantToolSet, AssistantApprovalGate, FoundationModelsBridge, AssistantSkills
│   │   └── Resources/Localizable.xcstrings
│   └── AssistantUI/                       # SwiftUI components & workspaces (depends on MarkdownView 4.9.1+)
│       ├── Composer/                      # UnifiedComposerView, MacComposerTextView, IOSComposerTextView, QuickSettingBarView, ToolApprovalCardView, AttachmentsBarView, Speech
│       ├── Effects/                       # AssistantConversationCapture, ConversationExportSheet (S/M/L PNG), Metal GPU disintegration FX
│       ├── History/                       # ConversationHistoryGrouping
│       ├── Icons/                         # AIProviderBadgeView, AIProviderInlineIcon, AIProviderIconPickerSheet
│       ├── Markdown/                      # AssistantMarkdownView (AssistantMarkdownStreamView) & AssistantMarkdownCodeActions
│       ├── Providers/                     # AIModelListComponents, AIProviderAdvancedConfigComponents, MCPServerEditorSheet, ChatTemplatesSheet
│       ├── Theme/                         # AssistantTheme, AssistantHaptics, AssistantZoomTransition, AssistantPasteboard
│       ├── Transcript/                    # AssistantTranscriptView, ActivitySummaryRow, TraceSheetView, PreviousVersionsSheetView, MessageRows
│       ├── iOS/                           # AssistantIOSView, History, Providers (+ MCP/Config Exchange), Model Pickers, Skills, .assistantBottomAccessory
│       ├── macOS/                         # AssistantMacView, Sidebar, Popovers (+ Cache Usage), ProvidersSheet, SkillsSheet
│       └── Resources/                     # Media.xcassets (9 provider SVGs) + Localizable.xcstrings
├── Examples/
│   └── AssistantDemo/                     # Cross-platform macOS & iOS/iPadOS Demo (Mock SSE + MCP + in-process AssistantLLMBackend)
└── Tests/
    └── AssistantKitTests/                 # 43 tests (42 macOS unit tests + iOS Simulator composer focus test)
```

---

## Installation

### Swift Package Manager (`Package.swift`)

```swift
dependencies: [
    .package(url: "https://github.com/zxfccmm4/AssistantKit.git", from: "0.3.0"),
]
```

Then add the products you need to your target:

```swift
.target(
    name: "MyApp",
    dependencies: [
        .product(name: "AssistantKit", package: "AssistantKit"),
        .product(name: "AssistantUI", package: "AssistantKit"), // Optional: omit for headless engine use
    ]
)
```

### Xcode

1. Open **File → Add Package Dependencies…**
2. Enter `https://github.com/zxfccmm4/AssistantKit.git`
3. Link **`AssistantKit`** (engine) and/or **`AssistantUI`** (SwiftUI views; re-exports `AssistantKit`).

---

## Quick Start

### 1. Configure and Initialize `AssistantManager`

```swift
import AssistantKit

@MainActor
final class AppAssistantController {
    let manager: AssistantManager

    init() {
        let config = AssistantConfiguration(
            appName: "MyApp",
            assistantName: "MyApp Assistant",
            storageNamespace: "com.example.myapp.assistant",
            diskDirectoryName: "MyAppAssistant",
            defaultClientName: "MyApp Assistant",
            toolGroups: [
                AssistantToolGroupDescriptor(
                    id: "workspace",
                    displayName: "Workspace",
                    subtitle: "Inspect files and run project tasks",
                    systemImage: "folder",
                    isReadOnly: false
                ),
                .skillsDefault,
            ],
            operationToolNames: ["run_script"]
        )

        manager = AssistantManager(configuration: config)

        // Inject tools dynamically per conversation and enabled tool groups
        manager.dynamicToolsProvider = { conversation, enabledGroups in
            var tools: [any AssistantTool] = []
            if enabledGroups.contains("workspace") {
                tools.append(InspectWorkspaceTool())
                tools.append(RunScriptTool())
            }
            return tools
        }

        // Optional: inject live domain context into the system prompt
        manager.dynamicSystemContextProvider = { conversation, compactForOnDevice in
            compactForOnDevice
                ? "Active project: MyApp"
                : "Active project: MyApp (macOS 14+ / iOS 17+)."
        }
    }
}
```

### 2. Implement a Custom `AssistantTool`

```swift
import AssistantKit

final class RunScriptTool: AssistantTool, @unchecked Sendable {
    let functionName = "run_script"
    let displayName = "Run Script"
    let activeStatusText = "Running script…"
    let systemImage = "terminal"
    let groupID = "workspace"
    let access: AssistantToolAccess = .approvalGated
    let argumentOrder = ["reason", "command"]

    let schema = LLMToolSchema(
        name: "run_script",
        description: "Execute a workspace shell script.",
        inputSchema: [
            "type": "object",
            "properties": [
                "command": ["type": "string", "description": "Shell command to execute"],
            ],
            "required": ["command"],
        ]
    )

    func riskAssessment(for arguments: AssistantToolArguments) -> AssistantRiskAssessment {
        let cmd = arguments.decodedJSONValue()["command"]?.string ?? ""
        if cmd.contains("rm ") {
            return AssistantRiskAssessment(level: .destructive, reasons: ["Deletes files"])
        }
        return AssistantRiskAssessment(level: .modify)
    }

    func execute(
        _ arguments: AssistantToolArguments,
        context: AssistantToolContext
    ) async throws -> AssistantToolOutput {
        let command = arguments.decodedJSONValue()["command"]?.string ?? ""
        if let gate = context.approvalGate {
            let decision = await gate.request(
                AssistantApprovalRequest(
                    conversationID: context.conversationID,
                    client: context.clientName,
                    toolName: functionName,
                    title: displayName,
                    icon: systemImage,
                    reason: context.reason,
                    detail: command,
                    argumentsJSON: context.rawArgumentsJSON,
                    argumentOrder: context.argumentOrder,
                    risk: riskAssessment(for: arguments)
                )
            )
            if decision == .deny {
                throw AssistantToolError.denied
            }
        }
        return AssistantToolOutput(text: "Executed: \(command)")
    }
}
```

### 3. Mount the Drop-In UI

#### macOS

```swift
import AssistantUI
import SwiftUI

struct MainView: View {
    let assistant: AssistantManager

    var body: some View {
        AssistantMacView(assistant: assistant)
    }
}
```

#### iOS / iPadOS (with iOS 26.1+ Floating Tab Bar Accessory)

```swift
import AssistantUI
import SwiftUI

struct RootTabView: View {
    let assistant: AssistantManager
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            AssistantIOSView(assistant: assistant)
                .tabItem { Label("Assistant", systemImage: "sparkles") }
                .tag(0)
        }
        .assistantBottomAccessory(assistant: assistant) {
            selectedTab = 0
        }
    }
}
```

---

## Demo App

Run the standalone cross-platform demo (`Examples/AssistantDemo`) on **macOS**, **iOS**, or **iPadOS** to test every feature locally without external API keys. Both platforms share `AssistantDemoShared`, booting an in-process loopback OpenAI SSE + MCP server (`MockLocalServer`) alongside an in-process custom local backend (`DemoLocalBackend` demonstrating `AssistantLLMBackend` + `AssistantLocalInferenceQueue`), and providing one-click **Demo Lab** fixtures for sample EXIF photos, 2-page PDFs, large clipboard logs, tool approval cards, MCP calls, theme presets, and haptic intensity tests.

- **macOS (Swift Package Manager)**:

  ```sh
  swift run --package-path Examples/AssistantDemo
  ```

- **iOS, iPadOS & macOS (Xcode Project)**:

  Open [`Examples/AssistantDemo/AssistantDemo.xcodeproj`](./Examples/AssistantDemo/AssistantDemo.xcodeproj) (close the root `Package.swift` window in Xcode first if it is already open, since Xcode will not load the same local Swift package in two projects at once) and select either `AssistantDemoIOS` (showcasing `AssistantIOSView`, iOS 26.1+ `.assistantBottomAccessory`, `AssistantIOSCopilotSheet`, `AssistantIOSProvidersView`, and the **Demo Lab** tab) or `AssistantDemoMac` (if regenerating the project file, run `xcodegen generate` in `Examples/AssistantDemo`). When running on a physical iPhone or iPad, make sure the `AssistantDemoIOS` scheme (not the SwiftPM `AssistantDemo` executable) is selected and choose your Apple Development Team (and a unique Bundle Identifier if using a Personal Team) under **Signing & Capabilities**.

---

## Customization

### Environment Theming, Haptics & Zoom Transitions

```swift
AssistantMacView(assistant: assistant)
    .assistantTheme(
        AssistantTheme(
            accentColor: .indigo,
            composerCornerRadius: 18,
            composerSurfaceStyle: .frosted
        )
    )
```

Configure defaults for composer shortcuts (`defaultComposerSendBehavior`), haptic intensity (`defaultHapticStrength`: `.off`, `.light`, `.medium`, `.strong`), long-reasoning request timeout (`streamingRequestTimeout`), or native speech dictation (`enableVoiceInput`) in `AssistantConfiguration`. Users can toggle or adjust haptic strength live in Settings (`Haptic Feedback` / `Haptic Strength`).

For custom cards or media thumbnails in host views, wrap the trigger and sheet destination with the availability-guarded iOS 18+ Zoom Transition modifiers (automatically falling back to standard system transitions on iOS 17):

```swift
ThumbnailCard(item: item)
    .assistantZoomTransitionSource(id: item.id, in: zoomNamespace)
```

```swift
DetailSheet(item: item)
    .assistantZoomTransitionDestination(id: item.id, in: zoomNamespace)
```

### Host View Slots & Code-Block Actions

`AssistantMacView`, `AssistantIOSView`, and `UnifiedComposerView` expose optional `@ViewBuilder` slots (`scopeToolbarContent`, `leadingComposerSettings`, `extraAttachActions`, `welcomeSubtitle`) so you can embed domain-specific controls (such as a target selector pill or custom attachment picker) without forking the views.

Pass `AssistantMarkdownCodeActions` to add buttons directly on rendered Markdown code blocks:

```swift
let codeActions = AssistantMarkdownCodeActions(
    onInsertCommand: { command in /* insert into editor/terminal */ },
    onRunCommand: { command in /* execute shell snippet */ },
    onSaveSnippet: { block in /* save code block */ },
    customActions: { language in
        language == "sql"
            ? [AssistantCodeBlockAction(title: "Explain", systemImage: "magnifyingglass") { _ in }]
            : []
    }
)

AssistantMacView(assistant: assistant, codeActions: codeActions)
```

### On-Device Apple Intelligence Tools & Lifecycle Hooks

```swift
#if canImport(FoundationModels)
if #available(macOS 26.0, iOS 26.0, *) {
    manager.setOnDeviceToolsProvider { conversation in
        [MyOnDeviceFoundationTool(conversationID: conversation.id)]
    }
}
#endif

manager.onExecutingSessionsChanged = { activeIDs in
    // Update Live Activities, badges, or background execution grace periods
}

manager.onApprovalResolved = { request, decision in
    // Record audit logs or cache 1-hour trust decisions
}
```

### Authoring `SKILL.md` Files

Skills use Markdown with optional YAML frontmatter and can be imported from disk, pasted text, or a GitHub URL:

```markdown
---
name: Release Checklist
description: Verify changelog, version numbers, and build checks before tagging a release
version: 1.0.0
category: general
---

1. Check git status and confirm no uncommitted changes remain.
2. Verify unit tests pass across supported platforms.
3. Summarize release notes grouped by Added, Changed, and Fixed.
```

---

## Localization

`AssistantKit` (166 keys), `AssistantUI` (528 keys), and `AssistantDemoShared` (94 keys) all ship with `Localizable.xcstrings` catalogs loaded via `bundle: .module`, with complete translations for:

- English (`en`)
- Simplified Chinese (`zh-Hans`)
- Traditional Chinese (`zh-Hant`)
- Japanese (`ja`)
- Korean (`ko`)

---

## Testing

```sh
swift test
```

All 42 macOS unit tests verify OpenAI Chat Completions / Responses / Anthropic protocol payloads & streaming aggregation, Prompt Caching stabilization & reply versions, MCP session/pagination/Keychain/multimodal handling, Apple FoundationModels tool bridging, audio/ImageIO/PDF processing & externalized sidecars, Markdown-aware citation resolution, config exchange redaction, custom `AssistantLLMBackend` & `AssistantLocalInferenceQueue`, provider catalog & capability codecs, haptic persistence, macOS IME composer behavior, tool schemas, approval gates, context compaction, `SKILL.md` lifecycle, image capture, and Metal shaders. An additional iOS Simulator test (`IOSComposerFocusTests`) verifies live UIKit `UITextView` first-responder activation and hit-testing inside `TabView` + `.assistantBottomAccessory`.

To verify iOS compilation and UI focus tests via `xcodebuild`:

```sh
xcodebuild -scheme AssistantUI \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

To build the standalone demo targets:

```sh
# macOS SwiftPM package & executable
swift build --package-path Examples/AssistantDemo

# iOS Simulator & macOS Xcode app targets
xcodebuild -project Examples/AssistantDemo/AssistantDemo.xcodeproj \
  -scheme AssistantDemoIOS \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project Examples/AssistantDemo/AssistantDemo.xcodeproj \
  -scheme AssistantDemoMac \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

---

## Acknowledgements

- Extracted from [Tamio](https://github.com/zxfccmm4/tamio).
- Rich streaming Markdown rendering powered by [MarkdownView](https://github.com/Lakr233/MarkdownView).
- `AssistantKeychain` is a trimmed-down derivative of [KeychainAccess](https://github.com/kishikawakatsumi/KeychainAccess) (MIT).

## License

Released under the [MIT License](./LICENSE).
