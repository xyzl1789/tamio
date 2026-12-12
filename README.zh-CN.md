<div align="center">

<img src="./Application/TamioMobile/TamioMobile/Application/Assets.xcassets/TamioLogo.imageset/TamioLogo.png" width="104" height="104" alt="Tamio 应用图标" />

# Tamio

**面向 macOS、iOS 与 iPadOS 的原生 SSH 客户端、实时集群监控与 AI 运维中枢**

<p>
  <a href="./README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong>
</p>

<p>
  <a href="https://github.com/zxfccmm4/tamio/releases/latest"><img src="https://img.shields.io/github/v/release/zxfccmm4/tamio?style=flat-square&color=007AFF&label=Release" alt="最新版本" /></a>
  <img src="https://img.shields.io/badge/Platform-iOS%2017%2B%20%7C%20iPadOS%2017%2B%20%7C%20macOS%2014%2B-1C1C1E?style=flat-square" alt="支持平台" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="https://github.com/zxfccmm4/tamio/actions/workflows/ios.yml"><img src="https://img.shields.io/github/actions/workflow/status/zxfccmm4/tamio/ios.yml?style=flat-square&label=CI" alt="CI 状态" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT 协议" /></a>
</p>

<p>
  <a href="#核心亮点">核心亮点</a> &nbsp;·&nbsp;
  <a href="#全平台能力对照">能力对照</a> &nbsp;·&nbsp;
  <a href="#安装下载">安装下载</a> &nbsp;·&nbsp;
  <a href="#从源码构建">从源码构建</a> &nbsp;·&nbsp;
  <a href="./CHANGELOG.md">更新日志</a>
</p>

</div>

---

Tamio 是一款基于 **Swift 6 / SwiftUI** 打造的苹果全平台原生 SSH 客户端与 AI 运维工作台，融合了 GPU 加速的 **Ghostty** 终端、无 Agent 实时服务器监控、**NASA 3D 地球**集群仪表盘、双栏 **SFTP**、端到端加密 **iCloud 同步**、跨端 **AES-256-GCM 备份**，以及基于 Tamio **MCP** 引擎的应用内 **AI 集群助手**。

> [!NOTE]
> **二次开发说明**：本仓库（`zxfccmm4/tamio`）基于 **[missuo/tamio](https://github.com/missuo/tamio)**（MIT）进行持续二次开发，完整保留原有 macOS 架构、共享 `Foundation/` 模块及上游提交历史，并将 **`TamioMobile`（iOS 17+ / iPadOS）** 与 **原生 `Tamio`（macOS 14+）** 推进至全功能对齐。

---

## 全平台能力对照

| 能力模块 | macOS（`Tamio`） | iOS & iPadOS（`TamioMobile`） |
| :--- | :---: | :---: |
| **Ghostty GPU 终端、查找栏、跳板机与 SOCKS5** | 支持 | 支持 |
| **集群概览仪表盘、3D 地球与 360° 平面地图** | 4K Metal PBR（RealityKit / SceneKit） | 2K 按需 Metal SceneKit（静止 0 FPS） |
| **4 种首页卡片样式与 VPS 自动 GeoIP 国旗** | 标准 · 遥测 · 紧凑 · 列表 | 标准 · 遥测 · 紧凑 · 列表 |
| **4K 地球 SSH 连接飞行动画** | 点击跳过的 3D 轨道弧线 | 点按跳过 + `CoreHaptics` 同步触觉反馈 |
| **无 Agent 四页签实时监控** | 概览 · 图表 · 进程 · Docker 容器 | 概览 · 图表 · 进程 · Docker 容器 |
| **AI 集群助手与终端 SSH Copilot** | 侧栏停靠 / 拖拽缩放 / 置顶悬浮窗 | 底层终端可交互半屏面板 + 实时执行横幅 |
| **MCP 服务与独立侧边栏（`⌘6`）** | 35 个工具 · 7 款主流 AI 客户端一键安装 | 应用内复用 26 个服务器运维工具 |
| **双栏 SFTP、加密同步与 `.tamiobackup.json`** | 多流断点续传 · 外部编辑器 · iCloud · AES-256-GCM | 多流断点续传 · 远程文件浏览 · iCloud · AES-256-GCM · Face ID |
| **统一诊断日志（`OSLog` + 控制台）** | 设置 › 诊断（`⇧⌘L`）分栏检查器 | 高密度三行列表 · 可组合筛选胶囊 |
| **原生系统集成** | GitHub Releases 自动更新 · 快捷指令 | 软件更新与 IPA 导出 · 灵动岛 / 锁屏实时活动 · Ghost Remote |
| **5 种语言完整本地化** | 简中 · 繁中 · 英语 · 日语 · 韩语 | 简中 · 繁中 · 英语 · 日语 · 韩语 |

---

## 核心亮点

### 1. 集群概览仪表盘、NASA 3D 地球与高帧率首页卡片
- **可折叠集群概览仪表盘**：首页顶部提供 4 项核心 KPI 指标（在线节点、平均 CPU、内存占用、分布地区）、采用 NASA 昼夜贴图的 **3D 地球**（macOS 15+ 采用 RealityKit Metal PBR，旧系统与大集群自动切按需 SceneKit；iOS/iPadOS 统一采用按需 Metal SceneKit 渲染，配备 Fresnel 大气辉光与缓存区域徽章），支持一键切换 **360° 交互式平面地图**与支持悬停/滑动钉选的 **实时聚合网络流量图表**。
- **丝滑滚动、大规模集群低开销与长时间运行防发热**：地球贴图在后台异步解码与调色（macOS 保留 4K，iOS 降采样至 2K 并在内存警告或切换明暗主题时自动释放旧缓存）。iOS 端 3D 地球严格按需渲染（**静止 0 FPS**），概览看板仅在可见且位于活跃首页标签页时按 5 秒采样（图表上限 61 帧），移除持续性定时器与无限闪烁动画，首页卡片采用值类型快照、按需拖拽修饰器与屏幕可见卡片优先刷新。双端共享至多 6 路并发后台 SSH 会话池，后台摘要采集复用近期计数器基线跳过重复 `/bin/sleep 1` 与静态探测，iOS 在 `.background` 仅暂停轮询而不拆断会话或清空缓存指标（短暂 `.inactive` 中断期间同样保留已有会话），事件循环即时释放已完成 SSH 命令通道并在 `libssh2_session_free` 前关闭静默断链 Socket 防止长运行内存泄漏，SSH 事件循环线程断开时干净退出，超过 20 台节点自动默认平面地图。
- **4 种卡片视图、自定义排序与自动 GeoIP 识别**：支持 **标准**、**遥测**、**紧凑**、**列表** 四种风格切换（iOS 端首页卡片标题独立整行展示，紧凑模式概览控制栏拆分为两行），支持拖拽自定义排序（自定义顺序 / 在线优先 / 名称 / CPU / 内存 / 负载）与一键**隐藏离线节点**（附带隐藏计数与快速恢复）；内置带缓存的地区识别引擎（支持 ISO/IATA 机房代码、中英文国家/城市名、主机名与公网 IP 批量回填，自动跳过内网及 Tailscale 地址），并支持编辑页手动选择地区或一键探测。

### 2. AI 集群助手、终端 SSH Copilot 与独立 MCP 中枢
- **独立 MCP 侧边栏（`⌘6`，macOS）与 35 个共享工具**：采用等高卡片与官方矢量图标，支持 **Claude Code、Codex CLI、Cursor、Claude Desktop、Windsurf、VS Code、Gemini CLI** 一键安装/更新/卸载配置、实时 JSON-RPC 握手验证、Tamio Skill 安装与按主机粒度授权，Socket 写入与配置扫描全离主线程。内置 26 个服务器运维工具及 9 个带审批的应用管理控制工具（`get_app_status`、`open_terminal`、`open_files`、`open_monitor`、`navigate_app` 等）。
- **终端内嵌 SSH AI Copilot**：macOS 支持拖拽分割线、阅读宽度扩展及弹出为由 AppKit 锁定尺寸的独立**始终置顶**悬浮窗；iOS/iPadOS 半屏面板开启时底层终端依然可直接操作，顶部实时脉冲横幅追踪 AI 执行状态。长多行脚本在实时条带与审批卡片中自动限高滚动展示，不撑爆窗口也不截断操作按钮；已执行命令以行内 **SSH 操作卡片** 呈现输出、耗时与复制/插入/运行操作。
- **200K–1M 长上下文与零卡顿交互架构**：默认 200K Token 上下文预算（最高可调至 `1M`），提供可点击用量指示条、长上下文自动压缩与按需原地滚动摘要、保留首尾关键信息的工具输出分级压缩、默认开启跨会话记忆；将 Keychain 校验、`FoundationModels` 探测、上下文估算、终端快照脱敏、对话加载与长文本 Markdown 解析全面移出主线程，海量模型菜单升级为可搜索虚拟化弹窗。
- **独立 `Packages/AssistantKit`（v0.3.0）引擎与 Metal 流体消散动效**：通用多服务商流式对话引擎（支持 OpenAI Chat Completions 与 Responses API `/responses`、Anthropic 自动 Prompt Caching 断点、`developer` 角色、`preservedThinking`、`extraFields` 透传、自定义 HTTP Headers 与额外 JSON Body 字段、精选 `AIModelCatalog` 与手动能力覆写、真实 API Token 与缓存命中统计、15 分钟长思考超时、服务商级 `temperature`/`maxOutputTokens`、首轮系统提示词冻结、回复非破坏性版本历史、中断工具调用自动修复与 JSON 配置导入/导出）、Keychain 存储、滚动上下文压缩、审批门控与双端全对齐的 SwiftUI 对话组件均沉淀在独立可复用包 `Packages/AssistantKit`（`AssistantKit` + `AssistantUI`，基于 `MarkdownView 4.9.1`）中。双端全面配备原生多行编辑器（macOS `MacComposerTextView` 支持中日韩输入法防误提交、`Return` / `⌘+Return` 发送模式、剪贴板粘贴图片/文件、长文本自动转附件与工作区快捷键 `⌘N` / `⌘K` / `⌘.` / `⌘⇧C`；iOS 原生 UIKit `IOSComposerTextView` 支持剪贴板粘贴、Liquid Glass 底栏同步变形、iOS 26/27 工具栏防溢出与 iOS 18+ Zoom 转场），支持 ImageIO 图片缩放与 EXIF/GPS 隐私脱敏、二进制附件外置落盘、PDF 文本/图片双模式导入、原生音频输入与生成图流式展示、iOS `PhotosPicker`、分会话附件草稿、视觉/音频/工具/思考能力护栏、Markdown 感知引用解析、**管理模板…**（`AssistantChatTemplatesSheet` 及内置 SSH/运维模板）、macOS 与 iOS 统一的 **Streamable HTTP / SSE 外部 MCP 客户端**（敏感 Header 存入 Keychain 并内置编辑器）、**导出长图…**（`AssistantConversationExportSheet`，支持 `380pt`/`680pt`/`1200pt` 宽度预设、明暗预览与原生 `MarkdownTextView` 离屏渲染）以及 **复制为图片 / 复制为 Markdown / 压缩上下文**、可配置触觉反馈强度，以及删除 AI 会话或消息时的 Telegram 风格 2D Stable Fluids **Metal GPU 流体流沙消散动效**（遵循减弱动态效果设置）。
- **多模型生态、安全护栏与运维技能**：支持 **10+ 远程模型服务商**（OpenAI、Anthropic Claude、Google Gemini、DeepSeek、OpenRouter、xAI、Magpie、Ollama——Magpie 与本地服务商支持免填 API Key——及 OpenAI/Anthropic 兼容中转，支持连接延迟测试与拉取模型列表）和 **Apple Intelligence**（端侧与 Private Cloud Compute，现通过 `AssistantFoundationModelsToolProxy` 自动桥接全部活跃的 Tamio SSH 工具、Ops Skills 与外部 MCP 服务，完整接入 Ask/Agent 模式、行内审批卡片与活动轨迹）；发往模型前自动本地脱敏私钥与令牌，对命令执行本地风险分级（只读 / 修改 / 高危，智能忽略 `/dev/null` 重定向）与行内审批，内置 **14 套运维技能**并支持本地或 GitHub URL 导入自定义 `SKILL.md`。

### 3. Ghostty 终端、4K SSH 飞行动画与系统自动化
- **专业级终端体验**：GPU 加速 Ghostty 渲染（`libghostty-spm 2.2.2026120701`，默认关闭 `font-thicken` 以呈现更锐利的中英文笔画），内置 **终端查找栏（`⌘F` / `⌘G` / `⇧⌘G` / `Esc`）**、原生 **跳板机（`ProxyJump`）**、**SOCKS5（`-D`）** 动态端口转发，以及原生 **Apple 快捷指令（`AppIntents`）**（打开服务器终端、执行 SSH 命令、读取终端输出、发送终端输入）。
- **电影级 4K 地球 SSH 飞行航线**：连接远程主机时播放非阻塞、随时可跳过的 3D 地球飞行航线动画（全地球展示 → 俯冲至出发地 → 发光等离子轨道与尾迹追踪、目标锁定准星、迷你航路进度条 HUD → 目标节点绿色落地脉冲，可在设置中开关），iOS 端同步匹配多阶段 `CoreHaptics` 细腻触觉反馈并遵循减弱动态效果设置。
- **移动端顺手交互（灵感源自 `iGhostVT`）**：零闪烁常驻 `ZStack` 标签页、Safari 风格手势切换胶囊与 iPad 顶部标签栏、可自定义触控键盘栏、输入/软键盘锁定、`Keep Awake`、`NWPathMonitor` 断网自动重连、**灵动岛 / 锁屏 / 待机实时活动**，以及 **Ghost Remote** 局域网发现与配对。

### 4. 无 Agent 四页签实时监控
- **概览（Overview）**：单次 `Canvas` 平滑贝塞尔曲线与 macOS 悬停读数、动态 CPU/内存环形仪表、负载健康徽章、网络接口与 TCP 状态及各挂载点磁盘 I/O。
- **图表（Charts）**：6 组动画 Swift Charts（`CPU`、`内存 / Swap`、`磁盘`、`进程`、`上传 / 下载`、`TCP / UDP`），支持滑动查看、暂停/恢复，iOS 端配备有界 LRU 与内存警告自动清理。
- **进程与容器**：支持按 `CPU` / `Memory` / `PID` 排序与搜索，提供 `kill` / `kill -9` 安全确认，以及 Docker 容器实时状态与一键启动、重启、停止。

### 5. SFTP、端到端加密同步、跨端备份与原生体验
- **跨平台 `.tamiobackup.json` 加密备份**：支持按 4 大类目（服务器与凭据、代码片段与端口转发、AI 服务商与密钥、运维技能与偏好设置）选择性导出与导入，采用 **AES-256-GCM**（PBKDF2-HMAC-SHA256）或明文 JSON，在 iPhone、iPad、Mac 之间完全互通并支持合并/覆盖预览。
- **多流断点续传 SFTP 与弱网韧性**：≥ 4 MiB 的大文件下载自动暂存 `.tamio-part` 与分片续传清单，并拆分为至多 4 路并行工作窃取 SFTP 流（跳板机或 `ProxyCommand` 下自动降为 2 路），支持分片自动重试与失败后从已完成分片续传。底层启用 `TCP_NODELAY`、内核 `SO_KEEPALIVE` 保活、`poll()` 驱动 `NSRemoteShell` 阻塞 I/O、512 KiB 滑动窗口流水线传输、30 秒以上独立传输停滞超时、致命传输错误即时断连防卡死、文件浏览单次自动重连与 MCP 握手重试；搭配并发 `FileBrowser` + `TransferQueue`、语法高亮远程编辑、外部编辑器（`VS Code` / `Cursor` / `Zed`）探测缓存、端到端加密 iCloud 同步（读取前主动刷新 KVS 并兼容 App Store `SC_Info` 签名判定），以及 iOS 面容 ID / 密码应用锁。
- **原生软件更新、双端统一诊断日志与 5 语完整支持**：重构后的 macOS **GitHub Releases 原生自动更新器**（`Sparkle 2.10.1`）支持原生排版发布说明、版本过渡头部、3 步下载/校验/重启进度底座（支持后台继续）、SHA-256 校验与可靠重启；iOS / iPadOS 内置 **软件更新**，支持检测并下载 `.ipa`、实时进度与 SHA-256 校验，一键导出至「文件」或系统分享以配合 **AltStore、SideStore、Feather、LiveContainer、TrollStore** 自签安装；双端全新统一 **诊断日志**，由共享 tee 管道采集引擎（`DiagnosticLogCapture`）、结构化解析、上次崩溃日志保留与进程内 `OSLog` 查询驱动（iOS 端提供可组合 `+ 添加过滤器` 胶囊与高密度三行列表及详情页，macOS 端在设置 › 诊断 / `⇧⌘L` 中提供分栏检查器与导出）；每次升级自动展示苹果风格 **What's New** 欢迎页，完整覆盖 **简体中文、繁体中文、英语、日语、韩语**（macOS 2,600+ / iOS 3,000+ 词条，另含 `AssistantKit` 690+ 词条）。

---

## 安装下载

每次推送 `v*` 正式版本标签（或手动触发工作流）都会自动构建并发布双端安装包到 **[GitHub Releases](https://github.com/zxfccmm4/tamio/releases/latest)**：

| 平台 | 安装包 | 安装说明 |
| :--- | :--- | :--- |
| **macOS 14+** | `Tamio-<tag>-macOS.dmg` | 拖入 `/Applications` 即可，支持 Apple Silicon 与 Intel（Universal 通用架构）。 |
| **iOS / iPadOS 17+** | `TamioMobile-<tag>.ipa` | 未签名 `.ipa`，可通过 **AltStore**、**SideStore**、**Sideloadly**、**Feather**、**LiveContainer** 或 **TrollStore** 自签安装，或直接用 Xcode 真机编译。 |

> [!TIP]
> 本 Fork 发布的 macOS DMG 为 ad-hoc 签名。首次打开如遇到系统安全提示，请右键 `Tamio.app` → **打开**，或在终端执行：
> ```sh
> xattr -dr com.apple.quarantine /Applications/Tamio.app
> ```

---

## 从源码构建

环境要求：**Xcode 26+**（Swift 6）。

> [!NOTE]
> `App.xcworkspace`（macOS）与 `TamioMobile.xcworkspace`（iOS）共享本地 `Foundation/*` Swift 包。在 Xcode 中打开其中一个工作区前，请先关闭另一个。

### macOS（`Tamio`）

```sh
git clone https://github.com/zxfccmm4/tamio.git
cd tamio

# Debug 本地构建（ad-hoc 签名）
bash Workflow/Scripts/build-macos.sh

# 本地打包 ad-hoc 签名 macOS DMG
CODE_SIGN_IDENTITY="-" bash Workflow/Scripts/release.sh mac
```

### iOS / iPadOS（`TamioMobile`）

```sh
# 构建 iOS 模拟器版本
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO build

# 本地打包未签名 IPA
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/dd-ios-release CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload && cp -R /tmp/dd-ios-release/Build/Products/Release-iphoneos/Tamio.app Payload/
zip -r -q TamioMobile-ios.ipa Payload
```

### 单元测试与工程生成

```sh
swift test --package-path Packages/AssistantKit
swift test --package-path Foundation/TamioModule
swift test --package-path Foundation/TamioAssistant
swift test --package-path Foundation/TamioTerminal
swift test --package-path Foundation/MachineStatus
swift test --package-path Foundation/MachineStatusView
```

修改 `project.yml` 后，执行 `cd Application/Tamio && xcodegen generate` 或 `cd Application/TamioMobile && xcodegen generate` 重新生成 Xcode 工程。

<details>
<summary><strong>目录结构与 GitHub Actions 自动发布</strong></summary>

| 路径 | 说明 |
| :--- | :--- |
| `Application/Tamio` | 原生 macOS 应用（SwiftUI + AppKit、Ghostty、MCP 面板、诊断检查器、自动更新） |
| `Application/TamioMobile` | 原生 iOS / iPadOS 应用及 `TamioMobileWidgets` 实时活动扩展 |
| `Packages/AssistantKit` | 独立多服务商 AI 对话引擎（`AssistantKit`）与 SwiftUI / Metal 动效组件（`AssistantUI`） |
| `Foundation/TamioModule` | 核心数据存储、iCloud 同步、SFTP 引擎、GeoIP、诊断采集（`Diagnostics/`）与 MCP 服务（`Agent/`） |
| `Foundation/TamioAssistant` | 基于 `Packages/AssistantKit` 的轻量 Tamio SSH/MCP 适配层 |
| `Foundation/TamioDesign` | 共享设计规范、Canvas 图表组件与双端 What's New 欢迎页 |
| `Foundation/TamioTerminal` | Ghostty 终端封装与配置目录 |
| `Foundation/MachineStatus*` | 无 Agent SSH 服务器状态采集器与共享状态视图 |
| `.github/workflows/ios.yml` | 在 `main` 与 PR 上运行模拟器构建检查，推送 `v*` 版本标签后自动构建并发布 `TamioMobile-<tag>.ipa` 与 `Tamio-<tag>-macOS.dmg` |

</details>

---

## 致谢与上游渊源

- **[missuo/tamio](https://github.com/missuo/tamio)** — Tamio 上游项目（macOS 客户端、`TamioModule`、`TamioTerminal`、`MachineStatus`、`CloudSync` 与 MCP 服务）
- **[owngoal-dev/iGhostVT](https://github.com/owngoal-dev/iGhostVT)** — 移动端 Ghostty 交互、查找栏、快捷指令与 Ghost Remote 灵感来源（MIT）
- **[mizorewww/catussh](https://github.com/mizorewww/catussh)** & **[Lakr233/Rayon](https://github.com/Lakr233/Rayon)** — 早期 SSH 架构基础
- **[Lakr233/FlowDown](https://github.com/Lakr233/FlowDown)** — 多会话 AI 对话与流式输入体验参考
- **[Ghostty](https://ghostty.org)** & **[libssh2](https://libssh2.org)**

## 开源协议

基于 **[MIT License](./LICENSE)** 开源发布，第三方组件许可说明见 [Resources/LICENSE](./Resources/LICENSE)。
