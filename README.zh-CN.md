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
| **集群概览仪表盘、3D 地球与 360° 平面地图** | 4K Metal PBR（RealityKit / SceneKit） | 2K Metal PBR（RealityKit / SceneKit） |
| **4 种首页卡片样式与 VPS 自动 GeoIP 国旗** | 标准 · 遥测 · 紧凑 · 列表 | 标准 · 遥测 · 紧凑 · 列表 |
| **4K 地球 SSH 连接飞行动画** | 点击跳过的 3D 轨道弧线 | 点按跳过 + `CoreHaptics` 同步触觉反馈 |
| **无 Agent 四页签实时监控** | 概览 · 图表 · 进程 · Docker 容器 | 概览 · 图表 · 进程 · Docker 容器 |
| **AI 集群助手与终端 SSH Copilot** | 侧栏停靠 / 拖拽缩放 / 置顶悬浮窗 | 底层终端可交互半屏面板 + 实时执行横幅 |
| **MCP 服务与独立侧边栏（`⌘6`）** | 35 个工具 · 7 款主流 AI 客户端一键安装 | 应用内复用 26 个服务器运维工具 |
| **双栏 SFTP、加密同步与 `.tamiobackup.json`** | 外部编辑器 · iCloud · AES-256-GCM | 远程文件浏览 · iCloud · AES-256-GCM · Face ID |
| **原生系统集成** | GitHub Releases 自动更新 · 快捷指令 | 灵动岛 / 锁屏 / 待机实时活动 · Ghost Remote |
| **5 种语言完整本地化** | 简中 · 繁中 · 英语 · 日语 · 韩语 | 简中 · 繁中 · 英语 · 日语 · 韩语 |

---

## 核心亮点

### 1. 集群概览仪表盘、NASA 3D 地球与高帧率首页卡片
- **可折叠集群概览仪表盘**：首页顶部提供 4 项核心 KPI 指标（在线节点、平均 CPU、内存占用、分布地区）、基于 RealityKit Metal PBR 渲染的 **3D 地球**（macOS 15+ / iOS 18+，旧系统无缝回退 SceneKit），采用 NASA 昼夜贴图、3D 锚定地区徽章与瑞利大气辉光，支持一键切换 **360° 交互式平面地图**与支持悬停/滑动钉选的 **实时聚合网络流量图表**。
- **丝滑滚动与离屏节能**：地球贴图在后台异步解码与调色（macOS 保留 4K，iOS 降采样至 2K 降低显存占用），滑出屏幕时自动暂停 RealityKit 渲染循环；每张首页卡片合并为单一实时状态订阅，指标进度条与迷你折线图均采用单次 `Canvas` 绘制，大幅降低滚动掉帧。
- **4 种卡片视图、自定义排序与自动 GeoIP 识别**：支持 **标准**、**遥测**、**紧凑**、**列表** 四种风格切换，支持拖拽自定义排序（自定义顺序 / 在线优先 / 名称 / CPU / 内存 / 负载）与一键**隐藏离线节点**（附带隐藏计数与快速恢复）；内置带缓存的地区识别引擎（支持 ISO/IATA 机房代码、中英文国家/城市名、主机名与公网 IP 批量回填，自动跳过内网及 Tailscale 地址），并支持编辑页手动选择地区或一键探测。

### 2. AI 集群助手、终端 SSH Copilot 与独立 MCP 中枢
- **独立 MCP 侧边栏（`⌘6`，macOS）与 35 个共享工具**：采用等高卡片与官方矢量图标，支持 **Claude Code、Codex CLI、Cursor、Claude Desktop、Windsurf、VS Code、Gemini CLI** 一键安装/更新/卸载配置、实时 JSON-RPC 握手验证、Tamio Skill 安装与按主机粒度授权，Socket 写入与配置扫描全离主线程。内置 26 个服务器运维工具及 9 个带审批的应用管理控制工具（`get_app_status`、`open_terminal`、`open_files`、`open_monitor`、`navigate_app` 等）。
- **终端内嵌 SSH AI Copilot**：macOS 支持拖拽分割线、阅读宽度扩展及弹出为独立**始终置顶**悬浮窗；iOS/iPadOS 半屏面板开启时底层终端依然可直接操作，顶部实时脉冲横幅追踪 AI 执行状态。AI 执行的远程命令会以行内 **SSH 操作卡片** 实时呈现输出、耗时与复制/插入/运行操作。
- **200K–1M 长上下文与零卡顿交互架构**：默认 200K Token 上下文预算（最高可调至 `1M`），提供可点击用量指示条、长上下文自动压缩与按需原地滚动摘要、保留首尾关键信息的工具输出分级压缩、默认开启跨会话记忆；将 Keychain 校验、`FoundationModels` 探测、上下文估算、终端快照脱敏、对话加载与长文本 Markdown 解析全面移出主线程，海量模型菜单升级为可搜索虚拟化弹窗。
- **独立 `Packages/AssistantKit` 引擎与 Metal 流体消散动效**：通用多服务商流式对话引擎、Keychain 存储、滚动上下文压缩、审批门控与 SwiftUI 对话组件已解耦为独立可复用包 `Packages/AssistantKit`（`AssistantKit` + `AssistantUI`），并在双端删除 AI 会话或消息时引入 Telegram 风格的 2D Stable Fluids **Metal GPU 流体流沙消散动效**（遵循减弱动态效果设置）。
- **多模型生态、安全护栏与运维技能**：支持 **10+ 远程模型服务商**（OpenAI、Anthropic Claude、Google Gemini、DeepSeek、OpenRouter、xAI、Ollama 及 OpenAI/Anthropic 兼容中转，支持连接延迟测试与拉取模型列表）和 **Apple Intelligence**（端侧与 Private Cloud Compute）；发往模型前自动本地脱敏私钥与令牌，对命令执行本地风险分级（只读 / 修改 / 高危）与行内审批，内置 **14 套运维技能**并支持本地或 GitHub URL 导入自定义 `SKILL.md`。

### 3. Ghostty 终端、4K SSH 飞行动画与系统自动化
- **专业级终端体验**：GPU 加速 Ghostty 渲染，内置 **终端查找栏（`⌘F` / `⌘G` / `⇧⌘G` / `Esc`）**、原生 **跳板机（`ProxyJump`）**、**SOCKS5（`-D`）** 动态端口转发，以及原生 **Apple 快捷指令（`AppIntents`）**（打开服务器终端、执行 SSH 命令、读取终端输出、发送终端输入）。
- **电影级 4K 地球 SSH 飞行航线**：连接远程主机时播放非阻塞、随时可跳过的 3D 地球飞行航线动画（全地球展示 → 俯冲至出发地 → 沿发光等离子轨道追踪航迹 → 目标节点绿色落地脉冲，可在设置中开关），iOS 端同步匹配多阶段 `CoreHaptics` 细腻触觉反馈并遵循减弱动态效果设置。
- **移动端顺手交互（灵感源自 `iGhostVT`）**：零闪烁常驻 `ZStack` 标签页、Safari 风格手势切换胶囊与 iPad 顶部标签栏、可自定义触控键盘栏、输入/软键盘锁定、`Keep Awake`、`NWPathMonitor` 断网自动重连、**灵动岛 / 锁屏 / 待机实时活动**，以及 **Ghost Remote** 局域网发现与配对。

### 4. 无 Agent 四页签实时监控
- **概览（Overview）**：单次 `Canvas` 平滑贝塞尔曲线与 macOS 悬停读数、动态 CPU/内存环形仪表、负载健康徽章、网络接口与 TCP 状态及各挂载点磁盘 I/O。
- **图表（Charts）**：6 组动画 Swift Charts（`CPU`、`内存 / Swap`、`磁盘`、`进程`、`上传 / 下载`、`TCP / UDP`），支持滑动查看、暂停/恢复，iOS 端配备有界 LRU 与内存警告自动清理。
- **进程与容器**：支持按 `CPU` / `Memory` / `PID` 排序与搜索，提供 `kill` / `kill -9` 安全确认，以及 Docker 容器实时状态与一键启动、重启、停止。

### 5. SFTP、端到端加密同步、跨端备份与原生体验
- **跨平台 `.tamiobackup.json` 加密备份**：支持按 4 大类目（服务器与凭据、代码片段与端口转发、AI 服务商与密钥、运维技能与偏好设置）选择性导出与导入，采用 **AES-256-GCM**（PBKDF2-HMAC-SHA256）或明文 JSON，在 iPhone、iPad、Mac 之间完全互通并支持合并/覆盖预览。
- **高效 SFTP 与低开销后台**：并发 `FileBrowser` + `TransferQueue` 配备目录排序缓存、语法高亮远程编辑、外部编辑器（`VS Code` / `Cursor` / `Zed`）探测缓存、隐藏设置页预览自动休眠、端到端加密 iCloud 同步，以及 iOS 面容 ID / 密码应用锁。
- **原生更新与 5 语完整支持**：macOS 内置 **GitHub Releases 原生自动更新器**（每日检查、SHA-256 校验、隔离属性清理与一键安装重启），每次升级自动展示苹果风格 **What's New** 欢迎页，完整覆盖 **简体中文、繁体中文、英语、日语、韩语**（macOS 2,300+ / iOS 2,750+ 词条）。

---

## 安装下载

每次推送到 `main`（或推送 `v*` 标签）都会自动构建并发布双端安装包到 **[GitHub Releases](https://github.com/zxfccmm4/tamio/releases/latest)**：

| 平台 | 安装包 | 安装说明 |
| :--- | :--- | :--- |
| **macOS 14+** | `Tamio-<tag>-macOS.dmg` | 拖入 `/Applications` 即可，支持 Apple Silicon 与 Intel（Universal 通用架构）。 |
| **iOS / iPadOS 17+** | `TamioMobile-<tag>.ipa` | 未签名 `.ipa`，可通过 **AltStore**、**SideStore**、**Sideloadly**、**Feather** 或 **TrollStore** 自签安装，或直接用 Xcode 真机编译。 |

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
```

修改 `project.yml` 后，执行 `cd Application/Tamio && xcodegen generate` 或 `cd Application/TamioMobile && xcodegen generate` 重新生成 Xcode 工程。

<details>
<summary><strong>目录结构与 GitHub Actions 自动发布</strong></summary>

| 路径 | 说明 |
| :--- | :--- |
| `Application/Tamio` | 原生 macOS 应用（SwiftUI + AppKit、Ghostty、MCP 面板、自动更新） |
| `Application/TamioMobile` | 原生 iOS / iPadOS 应用及 `TamioMobileWidgets` 实时活动扩展 |
| `Packages/AssistantKit` | 独立多服务商 AI 对话引擎（`AssistantKit`）与 SwiftUI / Metal 动效组件（`AssistantUI`） |
| `Foundation/TamioModule` | 核心数据存储、iCloud 同步、SFTP 引擎、GeoIP 与 MCP 服务（`Agent/`） |
| `Foundation/TamioAssistant` | 基于 `Packages/AssistantKit` 的轻量 Tamio SSH/MCP 适配层 |
| `Foundation/TamioDesign` | 共享设计规范、Canvas 图表组件与双端 What's New 欢迎页 |
| `Foundation/TamioTerminal` | Ghostty 终端封装与配置目录 |
| `Foundation/MachineStatus*` | 无 Agent SSH 服务器状态采集器与共享状态视图 |
| `.github/workflows/ios.yml` | 每次推送到 `main` 或推送 `v*` 标签后自动构建并发布 `TamioMobile-<tag>.ipa` 与 `Tamio-<tag>-macOS.dmg` |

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
