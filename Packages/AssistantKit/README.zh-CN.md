<div align="center">

# AssistantKit

**面向 macOS、iOS 与 iPadOS 的独立 Swift 6 AI 助手引擎与开箱即用 SwiftUI 界面库**

<p>
  <a href="./README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20%7C%20iOS%2017%2B%20%7C%20iPadOS%2017%2B-1C1C1E?style=flat-square" alt="支持平台" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="https://github.com/zxfccmm4/AssistantKit/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/zxfccmm4/AssistantKit/ci.yml?style=flat-square&label=CI" alt="CI 状态" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT 协议" /></a>
</p>

<p>
  <a href="#一句话让-ai-帮你接入">AI 一键接入</a> &nbsp;·&nbsp;
  <a href="#核心能力">核心能力</a> &nbsp;·&nbsp;
  <a href="#包结构">包结构</a> &nbsp;·&nbsp;
  <a href="#安装方式">安装方式</a> &nbsp;·&nbsp;
  <a href="#快速开始">快速开始</a> &nbsp;·&nbsp;
  <a href="#demo-示例应用">Demo 示例</a> &nbsp;·&nbsp;
  <a href="#自定义与扩展">自定义与扩展</a> &nbsp;·&nbsp;
  <a href="#多语言支持">多语言支持</a>
</p>

</div>

---

**AssistantKit** 是从 [Tamio](https://github.com/zxfccmm4/tamio) 中抽离的零业务耦合独立 Swift Package，为任意苹果平台应用提供完整的原生 AI 助手能力栈：

- **`AssistantKit`（核心引擎）**：**零第三方依赖**。涵盖多服务商 SSE 流式客户端、模型目录与能力推断、Apple Intelligence 与 Private Cloud Compute 接入、Keychain 凭证管理、原子化磁盘持久化与全文检索、上下文滚动压缩与分层裁剪、通用工具协议与审批门控、零依赖 MCP 客户端，以及 `SKILL.md` 技能系统。
- **`AssistantUI`（跨平台界面）**：提供面向 macOS、iOS 与 iPadOS（贴合 iOS 27 / macOS 27 Liquid Glass 质感与 iOS 18+ 原生 Zoom Transition）的开箱即用工作区及可组合组件，仅依赖 `AssistantKit` 与 [`MarkdownView`](https://github.com/Lakr233/MarkdownView)。

---

## 一句话让 AI 帮你接入

直接把下面这一句话发给你的 AI 编程助手（Claude Code、Codex、Cursor、Antigravity 等），即可自动完成依赖部署、配置初始化与界面挂载：

```text
阅读 https://github.com/zxfccmm4/AssistantKit 并将其接入当前项目：添加该 Swift Package 依赖（链接 AssistantKit 与 AssistantUI），结合本项目的 Bundle ID、目标平台和业务能力初始化 AssistantConfiguration 与 AssistantManager（配置独立的 storageNamespace、自定义 AssistantTool 与 dynamicSystemContextProvider），按平台挂载 macOS 的 AssistantMacView 和/或 iOS 的 AssistantIOSView 与 .assistantBottomAccessory，匹配应用配色设置 AssistantTheme，并完成编译验证。
```

---

## 环境要求

| 项目 | 最低版本 | 说明 |
| :--- | :--- | :--- |
| **macOS** | 14.0+ | macOS 26+ 支持端侧 Apple Intelligence；macOS 27+ 支持 Private Cloud Compute |
| **iOS / iPadOS** | 17.0+ | iOS 26+ 支持端侧 Apple Intelligence；iOS 26.1+ 支持 `.assistantBottomAccessory` 底部浮条 |
| **Swift / Xcode** | Swift 6.0 / Xcode 26+ | 全面适配 Swift 6 严格并发（`Sendable`、`@MainActor`、`@Observable`） |
| **外部依赖** | `AssistantKit`：无<br>`AssistantUI`：`MarkdownView`（`>= 4.9.1`） | 无额外网络库、数据库或 Keychain 第三方依赖 |

---

## 核心能力

### 多服务商流式推理、模型目录、端侧模型与可插拔后端
- **OpenAI Chat Completions（`/chat/completions`）与 Responses API（`/responses`）**：可在双端设置中按服务商实时切换并预览端点；支持完整 SSE 流式输出、多轮 JSON Schema 工具调用（透传 Gemini `thought_signature` 等 `extraFields`）、结构化与内联 `<think>` 思考分离、`developer` 角色与 `preservedThinking` 回放、自定义请求头（`customHeaders`）与附加 JSON 请求体字段（`additionalBodyFields`）、可选 `temperature` / `maxOutputTokens`、真实 Token 与 Prompt Cache 命中统计（`LLMTokenUsage`）、多模态视觉/音频（`input_audio`）与流式生图实时预览、超长推理超时（默认 `900s`）及指数退避重试。
- **Anthropic Messages（`/messages`）**：完整 SSE 流式支持，涵盖 Extended Thinking（`thinking` + `signature` 回放）、自动 **Prompt Caching** 断点（`cache_control: {"type": "ephemeral"}`）、`tool_use` / `input_json_delta` 增量工具调用与图片附件。
- **10 种分类预设与实时端点预览**：按 **主流云端**（`OpenAI`、`Anthropic Claude`、`Google Gemini`、`DeepSeek`、`xAI Grok`）、**聚合与本地网关**（`OpenRouter`、`Magpie`、`Ollama (Local)`）、**自定义兼容协议**（`OpenAI Compatible`、`Anthropic Compatible`）分类，支持实时预览解析后的请求端点、连通性延迟测试与远程 `/models` 模型发现。
- **模型目录、手动能力覆写与置顶收藏**：`AIModelCatalog` 自动识别视觉/音频/工具/推理/Developer Role/Preserved Thinking 能力（`AssistantModelCapabilities`），支持在 macOS / iOS 设置中手动覆写能力开关、拆分子品牌前缀（如 `anthropic/claude-sonnet-4-6`）、跨服务商置顶收藏（`pinnedModels`）、能力与厂商筛选（`AIModelFilter`）及多关键词搜索。
- **Apple Intelligence 与 Private Cloud Compute 工具桥接**：集成 `FoundationModels`（macOS 26+ / iOS 26+ 端侧模型与 macOS 27+ / iOS 27+ Private Cloud Compute），通过 `AssistantFoundationModelsToolProxy` 与 `AssistantFoundationModelsSchemaSanitizer` 将任意 `AssistantTool` 及 MCP 工具无缝桥接至端侧/PCC 推理，并后台缓存探测可用性与签名 Entitlement。
- **可插拔自定义 / 本地推理后端**：宿主可通过 `AssistantLLMBackend` 在 `AssistantManager` 注册自有推理引擎（如 `mlx-swift-lm` / `llama.cpp`），配合 `AssistantLocalInferenceQueue`（FIFO 串行许可、等待者即时取消、协作式 `requestOffload()` 卸载）在不给 `AssistantKit` 增加任何外部依赖的前提下接入本地大模型。
- **平滑流式渲染与静默感知**：`BalancedEmitter` 对抖动 SSE 分片均衡输出；升级 `MarkdownView 4.9.1` 实现 `AssistantMarkdownStreamView` 静默淡出与滚动条联动，并提供 2.5 秒无响应自动等待提示。

### 会话引擎、多模态附件与上下文治理
- **Keychain 凭证与版本化配置交换**：`AssistantKeychain` 按命名空间隔离保存 API Key 及敏感 MCP 请求头，支持异步预热；`AssistantConfigExchangeBundle` 支持以版本化 JSON 导入导出服务商、MCP 服务器与自定义模板（默认自动脱敏剥离密钥，并支持双端 UI 一键操作）。
- **双层原子存储、附件外置与全文检索**：`AssistantConversationDiskStore` 防抖写入 `index.json` 与按会话懒加载 JSON，同时将图片/音频二进制外置到独立 sidecar 文件（`attachments/<convID>/*.bin`），保持会话 JSON 轻巧并加速并发后台全文检索。
- **Prompt Caching 稳定前缀与滚动压缩**：首次发送即冻结会话基础系统提示词，远程服务商将动态时间戳放入每轮用户 `<context>` 块中避免缓存失效；支持 `64K` – `1M`（默认 `200K`）上下文预算、自动/手动滚动摘要、首尾保留截断（`clipPreservingHeadAndTail`）及回合组原子裁剪，并在上下文气泡展示真实缓存命中率。
- **多模态 ImageIO、音频处理与 PDF 导入**：`AssistantImageProcessor` 将图片下采样至 `2048px` 以内、固化方向、剥离 GPS/EXIF 元数据并生成 `480px` 缩略图；`AssistantAudioProcessor` 处理音频附件（WAV/MP3 直通，M4A/CAF/AIFF/FLAC 自动转 16 kHz 单声道 PCM WAV）并支持内置试听；`PDFKit` 支持纯文本或逐页渲染图片导入；非视觉/非音频模型自动拦截提示。
- **Markdown 感知引用解析**：`AssistantCitationResolver` 自动将 `[^1]` / `[^1, 2]` 解析为可点击参考链接并清理无定义悬挂引用，同时严格跳过代码块、行内代码、LaTeX 数学公式与真实 Markdown 脚注定义（`[^label]: ...`）。
- **完整会话操作、回复版本历史与原生高保真长图导出**：支持多会话并发、重生/重试/改写时自动归档并可无损切换回复历史版本（`previousVersions`）、启动自动清理中断工具调用、跨会话记忆摘要、未发送附件持久化、原地编辑、任意节点分支复制、一键 AI 改写、双端自定义对话模板管理、原生 `MarkdownTextView` 长图渲染导出面板（`AssistantConversationExportSheet`，支持小/中/大三档宽度预设与浅/深色切换）、压缩会话与 Markdown 导出。

### 通用工具协议、MCP 与 `SKILL.md`
- **`AssistantTool` 协议**：区分只读工具（`.readOnly`）与需审批工具（`.approvalGated`），支持标准 JSON Schema（`LLMToolSchema`）、结构化风险评估（`AssistantRiskAssessment`）、多模态 `images` / `audio` / `references` 返回、目标对象提取与 64 KB 模型输出安全上限。
- **增强型零依赖 MCP 客户端与双端管理 UI（`AssistantMCP` & `AssistantMCPService`）**：支持 Streamable HTTP（持久化 `Mcp-Session-Id` 复用、`notifications/initialized`、404/410 自动重建、HTTP `DELETE` 断开）与完整 Legacy SSE（`endpoint` 发现与响应关联）、`nextCursor` 分页、`notifications/cancelled` 取消通知、`AssistantMCPAuthorizer` 扩展接口、敏感请求头自动存 Keychain、多模态图片/音频解码，并在 macOS 与 iOS 设置页提供完整的增删改管理面板。
- **单回合冻结工具集**：`AssistantToolSet` 在每轮推理前冻结可用工具快照，自动注入与剥离 `reason` 说明字段（`AssistantToolReason`）、清理空值参数并维持参数展示顺序（`AssistantToolArgumentOrder`）。
- **行内审批门控**：`AssistantApprovalGate` 将审批请求直接渲染为输入框原位卡片，支持 **单次允许**、**1 小时内信任** 与 **拒绝**，任务取消时自动回落为 `.deny`，杜绝 continuation 泄漏。
- **Ask / Agent 模式切换**：支持只读 Ask 模式，模型在确需调用工具时可通过 `request_agent_mode` 请求用户授权升级为 Agent 模式。
- **`SKILL.md` 技能体系**：`SkillMDParser` 与 `AssistantSkillStore` 支持解析 YAML Frontmatter（`name`、`description`、`version`、`category`），可从纯文本、本地文件或 GitHub 链接导入（自动转换 `blob` / `tree` 为 `raw.githubusercontent.com`），支持按会话钉选技能，并通过内置 `LoadSkillTool` 按需渐进加载完整指令。

### 开箱即用的跨平台 `AssistantUI`
- **macOS 完整工作区**：`AssistantMacView` 内置毛玻璃可拖拽缩放与折叠侧边栏（`AssistantMacSidebar` + `AssistantSidebarResizeHandle`）、双栏跨服务商搜索切换气泡（`AssistantMacProviderModelPopover`）、环形上下文用量气泡（`AssistantMacContextUsagePopover`）、多品牌引导页与 2×2 悬停上浮欢迎卡片（`AssistantMacSetupView`、`AssistantMacWelcomeView`）、两步式双列分类预设画廊与 `Form(.grouped)` 内嵌模型管理面板（`AssistantMacProvidersSheet` + `AssistantMacModelPresetsPopover`）、适配中文输入法不吞字的 AppKit 多行编辑器（`MacComposerTextView`，支持配置 `Return` 与 `⌘ + Return` 发送模式及剪贴板贴图/贴文件）、全局快捷键（`⌘N`、`⌘K`、`⌘.`、`⌘⇧C`）与卡片式技能管理弹窗（`AssistantMacSkillsSheet`）。
- **iOS / iPadOS 原生体验**：遵循 iOS 27 / 26 Liquid Glass 设计语言，包含按 Apple Intelligence 可用性自适应层级的主页与单行 Quick Add 条（`AssistantIOSProvidersView`）、两步式分类预设弹窗（`AssistantIOSProviderPresetPickerSheet`）、带内嵌快捷模型预览的编辑页（`AssistantIOSProviderEditorView`）、半屏/全屏（`medium` / `large`）跨服务商模型切换并支持左滑置顶（`AssistantIOSModelPickerSheet`、`AssistantIOSVendorModelPickerSheet`）、按时间分组卡片式会话历史（`AssistantIOSHistoryView`）、可复用半屏助手（`AssistantIOSCopilotSheet`）、技能浏览与详情页（`AssistantIOSSkillsView`）、原生 UIKit 多行输入框（`IOSComposerTextView`，与真实 First Responder 同步焦点、支持外接键盘 `⌘ + Return` 发送及剪贴板贴图/长文本转附件）、精简防溢出的 Liquid Glass 导航栏菜单、系统相册多选 `PhotosPicker` 与 iOS 26.1+ 底部悬浮助手条 `.assistantBottomAccessory(...)`。
- **iOS 18+ 原生缩放转场与可调节触感反馈**：
  - 通过 `if #available(iOS 18.0, *)` 封装自定义 `AssistantZoomTransitionSourceModifier` / `AssistantZoomTransitionDestinationModifier` 与 `Environment(\.assistantZoomNamespace)`，为附件缩略图、Quick Add 与已配置服务商卡片、图标选择徽章、欢迎页模型胶囊及活动追踪卡片统一接入平滑 Zoom Transition（低版本与纯文本设置行自动回退原生默认转场）。
  - 内置跨平台触感引擎 `AssistantHaptics` 与持久化强度配置 `AssistantHapticStrength`（**关闭 / 轻柔 / 适中 / 强烈**），可在双端设置中实时开关、分段调强与试震，同步覆盖消息发送、审批决策、模型切换、置顶与粒子消散删除动效。
- **可自由组合的基础组件**：虚拟滚动消息列表 `AssistantTranscriptView`、折叠时间线 `ActivitySummaryRow`、`AssistantOperationCardView`、实时执行轨迹弹窗 `AssistantTraceSheetView`、原文查看弹窗 `AssistantRawMessageSheetView`、`AssistantErrorRowView`、`ShimmerThinkingText`、精简品牌/能力/星标行组件 `AIModelRowContent` 与 `AIModelCapabilityGlyphs`、FlowDown 风格统一输入框 `UnifiedComposerView`（含可选系统语音听写 `AssistantSpeechController`）、原位变形审批卡片 `ToolApprovalCardView`、LRU 缓存流式 Markdown 视图 `AssistantMarkdownView`、9 家 SVG 品牌图标与自定义选择器 `AIProviderIconPickerSheet`，以及基于 Metal GPU 的流沙消散删除动效（`AssistantDisintegrationController`）。

---

## 包结构

```text
AssistantKit/
├── Package.swift
├── Sources/
│   ├── AssistantKit/                      # 核心引擎（零第三方依赖）
│   │   ├── Actions/                       # AssistantRewriteAction 一键改写预设
│   │   ├── Core/                          # Configuration、ConfigExchange、HapticStrength、Keychain、JSONValue、RiskAssessment
│   │   ├── MCP/                           # AssistantMCP（Streamable HTTP / Legacy SSE 客户端、会话管理与 Keychain 请求头）
│   │   ├── Models/                        # 会话、消息（版本历史与 Token 统计）、附件、Image/AudioProcessor、ChatTemplate、活动摘要
│   │   ├── Pipeline/                      # AssistantManager、AssistantSession、MessageNormalizer、AssistantCitationResolver
│   │   ├── Providers/                     # AIProviderStore、AIModelCatalog、RemoteLLMClient（Chat/Responses/Anthropic）、ProtocolSupport、AssistantLLMBackend、BalancedEmitter
│   │   ├── Storage/                       # AssistantConversationDiskStore（原子化 JSON + 外置附件 + 全文检索）
│   │   ├── Tools/                         # AssistantTool、AssistantToolSet、AssistantApprovalGate、FoundationModelsBridge、AssistantSkills
│   │   └── Resources/Localizable.xcstrings
│   └── AssistantUI/                       # SwiftUI 组件与双端工作区（仅依赖 MarkdownView 4.9.1+）
│       ├── Composer/                      # UnifiedComposerView、MacComposerTextView、IOSComposerTextView、QuickSettingBarView、审批卡片、附件条、语音听写
│       ├── Effects/                       # AssistantConversationCapture、ConversationExportSheet（S/M/L 长图导出）、Metal GPU 粒子消散动效
│       ├── History/                       # ConversationHistoryGrouping
│       ├── Icons/                         # AIProviderBadgeView、AIProviderInlineIcon、AIProviderIconPickerSheet
│       ├── Markdown/                      # AssistantMarkdownView（AssistantMarkdownStreamView）与 AssistantMarkdownCodeActions
│       ├── Providers/                     # AIModelListComponents、AIProviderAdvancedConfigComponents、MCPServerEditorSheet、ChatTemplatesSheet
│       ├── Theme/                         # AssistantTheme、AssistantHaptics、AssistantZoomTransition、AssistantPasteboard
│       ├── Transcript/                    # AssistantTranscriptView、ActivitySummaryRow、TraceSheetView、PreviousVersionsSheetView、消息行组件
│       ├── iOS/                           # AssistantIOSView、历史页、服务商/MCP/配置交换、模型选择器、技能页、.assistantBottomAccessory
│       ├── macOS/                         # AssistantMacView、侧边栏、气泡弹窗（含缓存命中统计）、服务商与技能管理面板
│       └── Resources/                     # Media.xcassets（9 家服务商 SVG）+ Localizable.xcstrings
├── Examples/
│   └── AssistantDemo/                     # 跨平台 macOS & iOS/iPadOS Demo（内置 Mock SSE + MCP + 进程内 AssistantLLMBackend）
└── Tests/
    └── AssistantKitTests/                 # 43 项测试（42 项 macOS 单元测试 + iOS 模拟器输入框焦点测试）
```

---

## 安装方式

### Swift Package Manager（`Package.swift`）

```swift
dependencies: [
    .package(url: "https://github.com/zxfccmm4/AssistantKit.git", from: "0.3.0"),
]
```

在目标依赖中按需引入：

```swift
.target(
    name: "MyApp",
    dependencies: [
        .product(name: "AssistantKit", package: "AssistantKit"),
        .product(name: "AssistantUI", package: "AssistantKit"), // 可选：仅需无界面引擎时可省略
    ]
)
```

### Xcode

1. 打开 **File → Add Package Dependencies…**
2. 输入 `https://github.com/zxfccmm4/AssistantKit.git`
3. 勾选链接 **`AssistantKit`**（核心引擎）和/或 **`AssistantUI`**（SwiftUI 界面，自动重新导出 `AssistantKit`）。

---

## 快速开始

### 1. 配置并初始化 `AssistantManager`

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
                    subtitle: "检查工作区文件并执行项目任务",
                    systemImage: "folder",
                    isReadOnly: false
                ),
                .skillsDefault,
            ],
            operationToolNames: ["run_script"]
        )

        manager = AssistantManager(configuration: config)

        // 按会话与当前开启的工具组动态注入业务工具
        manager.dynamicToolsProvider = { conversation, enabledGroups in
            var tools: [any AssistantTool] = []
            if enabledGroups.contains("workspace") {
                tools.append(InspectWorkspaceTool())
                tools.append(RunScriptTool())
            }
            return tools
        }

        // 可选：向系统提示词动态注入宿主实时上下文
        manager.dynamicSystemContextProvider = { conversation, compactForOnDevice in
            compactForOnDevice
                ? "当前项目：MyApp"
                : "当前项目：MyApp（支持 macOS 14+ / iOS 17+）。"
        }
    }
}
```

### 2. 实现自定义 `AssistantTool`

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
            return AssistantRiskAssessment(level: .destructive, reasons: ["将删除文件或目录"])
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

### 3. 挂载开箱即用界面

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

#### iOS / iPadOS（含 iOS 26.1+ 底部浮条）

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

## Demo 示例应用

仓库自带独立可运行的跨平台示例工程 [`Examples/AssistantDemo`](./Examples/AssistantDemo)（同时支持 **macOS**、**iOS** 与 **iPadOS**）——无需配置真实 API Key，各端共用 `AssistantDemoShared`，启动即自带本地回环 Mock OpenAI SSE 与 MCP 服务器（`MockLocalServer`）及进程内自定义推理后端示例（`DemoLocalBackend`，演示 `AssistantLLMBackend` + `AssistantLocalInferenceQueue`），并通过 **Demo 实验室** 一键体验 2600px EXIF 大图归一化、2 页 PDF 导入与渲染/分享、大文本粘贴转附件、工具审批卡片、MCP 工具调用、主题与触感强度调节等功能：

- **macOS（SwiftPM 直接运行）**：

  ```sh
  swift run --package-path Examples/AssistantDemo
  ```

- **iOS / iPadOS & macOS（Xcode 工程）**：

  打开 [`Examples/AssistantDemo/AssistantDemo.xcodeproj`](./Examples/AssistantDemo/AssistantDemo.xcodeproj)（若 Xcode 中同时打开了根目录 `Package.swift`，请先关闭该窗口，避免 Xcode 提示同一个本地 Swift Package 已被其他工程占用），选择 `AssistantDemoIOS`（完整演示 `AssistantIOSView`、iOS 26.1+ `.assistantBottomAccessory` 悬浮输入框、`AssistantIOSCopilotSheet`、`AssistantIOSProvidersView` 与 **Demo 实验室** 标签页）或 `AssistantDemoMac` 运行（如需按 `project.yml` 重新生成工程，可在 `Examples/AssistantDemo` 目录执行 `xcodegen generate`）。在 iPhone / iPad **实体真机** 上调试时，请确认顶部 Scheme 为 **`AssistantDemoIOS`**（而非 SwiftPM 的 `AssistantDemo` 可执行文件），并在 `AssistantDemoIOS` Target 的 **Signing & Capabilities** 中选择你的 Apple 开发者团队（如使用个人免费账号且 Bundle ID 已被占用，可顺手改一个唯一的 Bundle Identifier）。

---

## 自定义与扩展

### 主题配置、触感强度与缩放转场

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

可通过 `AssistantConfiguration` 自定义发送快捷键默认行为（`defaultComposerSendBehavior`）、默认触感反馈强度（`defaultHapticStrength`：`.off` / `.light` / `.medium` / `.strong`）、流式超时（`streamingRequestTimeout`）与系统语音听写入口（`enableVoiceInput`）；用户也可在双端设置中实时切换触感开关与强度。

若宿主视图中的自定义卡片或缩略图需要接力 iOS 18+ 原生 Zoom Transition（iOS 17 自动平滑回退系统默认动画），可直接使用封装好的修饰符：

```swift
ThumbnailCard(item: item)
    .assistantZoomTransitionSource(id: item.id, in: zoomNamespace)
```

```swift
DetailSheet(item: item)
    .assistantZoomTransitionDestination(id: item.id, in: zoomNamespace)
```

### 宿主界面槽位与代码块扩展动作

`AssistantMacView`、`AssistantIOSView` 与 `UnifiedComposerView` 均提供可选 `@ViewBuilder` 槽位（`scopeToolbarContent`、`leadingComposerSettings`、`extraAttachActions`、`welcomeSubtitle`），无需修改源码即可嵌入业务控件（例如目标作用域胶囊或自定义附件入口）。

通过 `AssistantMarkdownCodeActions` 可为渲染后的 Markdown 代码块添加操作按钮：

```swift
let codeActions = AssistantMarkdownCodeActions(
    onInsertCommand: { command in /* 插入编辑器或终端 */ },
    onRunCommand: { command in /* 执行 Shell 命令 */ },
    onSaveSnippet: { block in /* 保存为代码片段 */ },
    customActions: { language in
        language == "sql"
            ? [AssistantCodeBlockAction(title: "Explain", systemImage: "magnifyingglass") { _ in }]
            : []
    }
)

AssistantMacView(assistant: assistant, codeActions: codeActions)
```

### 端侧 Apple Intelligence 工具与生命周期回调

```swift
#if canImport(FoundationModels)
if #available(macOS 26.0, iOS 26.0, *) {
    manager.setOnDeviceToolsProvider { conversation in
        [MyOnDeviceFoundationTool(conversationID: conversation.id)]
    }
}
#endif

manager.onExecutingSessionsChanged = { activeIDs in
    // 联动灵动岛 Live Activity、角标或后台保活
}

manager.onApprovalResolved = { request, decision in
    // 写入审计日志或记录 1 小时免审批信任窗口
}
```

### 编写 `SKILL.md`

技能文件采用带可选 YAML Frontmatter 的 Markdown 格式，支持通过本地文件、粘贴内容或 GitHub URL 导入：

```markdown
---
name: Release Checklist
description: 发布前检查变更日志、版本号与构建测试结果
version: 1.0.0
category: general
---

1. 检查 git 工作区，确认不存在未提交改动。
2. 确认全平台单元测试与构建检查全部通过。
3. 按 Added、Changed、Fixed 整理本次发布说明。
```

---

## 多语言支持

`AssistantKit`（166 条词条）、`AssistantUI`（528 条词条）与 `AssistantDemoShared`（94 条词条）均内置通过 `bundle: .module` 加载的 `Localizable.xcstrings` 字符串目录，原生覆盖 5 种语言：

- 英语（`en`）
- 简体中文（`zh-Hans`）
- 繁体中文（`zh-Hant`）
- 日语（`ja`）
- 韩语（`ko`）

---

## 运行测试

```sh
swift test
```

全部 42 项 macOS 单元测试覆盖 OpenAI Chat Completions / Responses / Anthropic 三协议请求构建与流式聚合、Prompt Caching 前缀稳定与回复历史版本、MCP 会话/分页/Keychain/多模态返回、Apple `FoundationModels` 工具桥接、音频/ImageIO/PDF 处理与外置附件、Markdown 感知引用解析、配置导入导出脱敏、自定义 `AssistantLLMBackend` 与 `AssistantLocalInferenceQueue`、模型目录与能力编解码、触感强度持久化、macOS 中文输入法与快捷键行为、工具 Schema 与审批门控、上下文压缩、`SKILL.md` 生命周期、对话长图导出与 Metal 着色器编译；另含 1 项 iOS 模拟器测试（`IOSComposerFocusTests`），实测验证 `TabView + .assistantBottomAccessory` 展开后的 UIKit `UITextView` First Responder 激活与点击命中。

使用 `xcodebuild` 验证 iOS 模拟器编译：

```sh
xcodebuild -scheme AssistantUI \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

编译独立示例工程：

```sh
# macOS SwiftPM 包与可执行文件
swift build --package-path Examples/AssistantDemo

# iOS 模拟器与 macOS Xcode App Target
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

## 致谢

- 从 [Tamio](https://github.com/zxfccmm4/tamio) 抽离并独立开源。
- 流式 Markdown 渲染基于 [MarkdownView](https://github.com/Lakr233/MarkdownView)。
- `AssistantKeychain` 精简衍生自 [KeychainAccess](https://github.com/kishikawakatsumi/KeychainAccess)（MIT 协议）。

## 开源协议

基于 [MIT License](./LICENSE) 开源。
