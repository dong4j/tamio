# Tamio (iOS / iPadOS & macOS)

A native Swift 6 / SwiftUI SSH client and AI-powered fleet operations hub for **iOS, iPadOS, and macOS** — featuring a GPU-accelerated Ghostty terminal, agentless live server monitoring with animated charts, dual-pane SFTP, end-to-end encrypted iCloud sync, cross-platform AES-256-GCM backups, and an in-app AI Fleet Assistant built on Tamio's MCP engine.

> **Upstream Notice / 二次开发说明**
>
> This repository (**`zxfccmm4/tamio`**) is an active secondary development (fork) based on **[missuo/tamio](https://github.com/missuo/tamio)** (MIT). All original macOS architecture, shared `Foundation/` packages, and upstream commit history are preserved, while bringing **`TamioMobile` (iOS 17+ / iPadOS)** and **native `Tamio` (macOS 14+)** to full feature parity with AI Fleet Ops, animated telemetry charts, compact live cards, encrypted cross-device backup, and native system Shortcuts.

![Platform](https://img.shields.io/badge/platform-iOS%2017%2B%20%7C%20iPadOS%2017%2B%20%7C%20macOS%2014%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6.0-orange)
[![License](https://img.shields.io/badge/license-MIT-green)](./LICENSE)

---

## What's New in This Fork (macOS & iOS / iPadOS)

### 1. Fleet Overview Dashboard, 4K NASA 3D Globe & Selectable Home Cards
- **Toggleable Fleet Overview Dashboard (macOS & iOS / iPadOS)**: Optional adaptive summary board above the Home server cards with 4 KPI tiles (`Online Nodes`, `Average CPU`, `Memory Usage`, `Regions`), an interactive **3D Globe** powered by RealityKit Metal PBR (macOS 15+ / iOS 18+ with seamless macOS 14 / iOS 17 SceneKit fallback) using bundled NASA Blue Marble (day) & Black Marble (night city lights) textures loaded asynchronously off the main thread (4K on macOS, 2K downsampled on iOS), automatic offscreen rendering pause when scrolled out of view, 3D anchored `BillboardComponent` region badges, Rayleigh atmospheric glow, and full pinch/button zoom, a switchable **360° Interactive Flat World Map** with strictly in-place zoom and automatic VPS fleet framing, plus an aggregated **Live Network** Swift Charts view with scrub/hover inspection and tap/click-to-pin.
- **Selectable Home Card Styles & Smooth Scrolling (macOS & iOS / iPadOS)**: High-density live cards with 4 switchable layouts on both Mac and iPhone/iPad — **Standard** (default 3-column capsule bars for `CPU`, `Memory`/`Swap`, `Disk`), **Telemetry** (live ring gauges + smooth CPU sparkline), **Compact** (high-density multi-column grid), and **List** (aligned full-width rows) — optimized with consolidated per-card telemetry subscriptions, single-pass `Canvas` metric bars and sparklines, cached static date formatting, equal-height online/offline tiles, lightweight skeletons, and group filtering.
- **Automatic VPS Geolocation & Country Flags (macOS & iOS / iPadOS)**: Automatically infers country flags and map coordinates with bounded region-detection caching from 2/3-letter ISO & IATA datacenter codes (`JP`, `HKG`, `SGP`, `NRT`, `LAX`, `FRA`), English/CJK country & city names (`Malaysia1`, `Tokyo`, `香港`, `新加坡`), hostnames, groups, tags, and batched non-blocking public-IP GeoIP backfill (strictly skipping private/LAN/Tailscale IPs), with an optional manual **Region** picker and one-click IP detection in Add/Edit Server.

### 2. Native Apple HIG, Liquid Glass UI, Auto-Updates & 5-Language Localization
- **iOS / iPadOS**: Adaptive `TabView` (floating Liquid Glass tab bar on iPhone with detached AI Assistant button; collapsible sidebar on iPad), iOS 18+ Zoom Navigation Transitions, redesigned **Add / Edit Server** form with live SSH endpoint preview, and `CoreHaptics` chart reveal sweep.
- **macOS**: Native AppKit + SwiftUI frosted-glass window chrome, rebuilt compact server cards, non-blocking sheet file pickers, native **GitHub Releases Auto-Updater** (automatic daily checks, sidebar notices, streaming DMG downloads, SHA-256 digest verification, quarantine cleanup, and one-click install & relaunch), and an Apple-native **What's New** sheet on every update.
- **Full 5-Language Localization**: English (`en`), Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), Japanese (`ja`), and Korean (`ko`) across 2,300+ macOS and 2,750+ iOS strings.

### 3. Ghostty Terminal, 4K SSH Flight Animation & System Automation
- **macOS & iOS**: GPU-accelerated Ghostty terminal with **Terminal Find Bar (`⌘F` / `⌘G` / `⇧⌘G` / `Esc`)** featuring live match counts and recent search history, native **Jump Hosts** (`ProxyJump`), **SOCKS5 (`-D`)** dynamic port forwarding, and native **Apple Shortcuts (`AppIntents`)** (`Open Server Terminal`, `Run SSH Command`, `Read Terminal Output`, `Send Input to Terminal`).
- **Cinematic 4K Earth SSH Flight Route & Tactile Haptics (macOS & iOS / iPadOS)**: Connecting to a remote server plays a non-blocking, tap/click-to-skip 4K NASA 3D Earth flight animation (whole-Earth reveal in a twinkling starfield → dive-in to your departure location → Earth rotating underneath to follow the airplane along a GPU-shaded 3D glowing plasma orbital arc → emerald touchdown pulse at the target VPS; toggleable in Settings), paired on iOS with synchronized multi-phase `CoreHaptics` tactile feedback respecting intensity settings and Reduce Motion.
- **iOS / iPadOS Mobile Ergonomics (`iGhostVT`-inspired)**: Zero-flicker persistent `ZStack` tabs, Safari-style swipeable tab capsule & iPad top tab strip, customizable touch keyboard bar, interaction & software-keyboard locks, `Keep Awake`, `NWPathMonitor` auto-reconnect, **Dynamic Island / Lock Screen / StandBy Live Activities** (`TamioMobileWidgets`), and **Ghost Remote** (`_ighostvt._tcp` LAN discovery, 6-digit TLS-PSK pairing, `.vtrpsc` relay import).

### 4. Agentless Live Monitor (4-Tab Inspector on Both macOS & iOS)
- **Overview**: Single-pass `Canvas` smooth Bezier sparklines with macOS hover scrubbing, animated CPU/Memory ring gauges, load health badges, fluid Summary/Cores and RAM/Swap transitions, network interfaces & TCP stats, and per-mount Disk I/O.
- **Charts**: 6 animated Swift Charts (`CPU`, `Memory / Swap`, `Disk`, `Processes`, `Upload / Download`, `TCP / UDP`) with smooth draw-in animations, live beacons, scrub inspection, pause/resume, and bounded LRU + memory-warning cache eviction on iOS.
- **Processes**: Sortable process table (`CPU` / `Memory` / `PID`) with inline usage bars, search, `kill` / `kill -9`, and signal confirmation toasts.
- **Containers**: Live Docker container list with live pulse indicators, per-container busy feedback, and one-click `Start`, `Restart`, and `Stop` controls.

### 5. In-App AI Fleet Assistant, SSH AI Copilot & Dedicated MCP Hub (macOS & iOS)
- **Dedicated MCP Sidebar Tab (`⌘6`, macOS) & 35 Shared MCP Tools**: Equal-height Surge-style cards with official vector brand icons for Claude Code, Codex CLI, Cursor, Claude Desktop, Windsurf, VS Code, and Gemini CLI, one-click config install/update/uninstall, live JSON-RPC handshake verification, Tamio Skill installer, categorized tool catalog, per-host access controls, and off-main-thread socket writes and client config scans. Includes 26 server ops tools (`run_command`, `start_command`, `poll_command`, `stop_command`, SFTP, port forwards, metrics) plus 9 approval-gated app management tools (`get_app_status`, `list_groups`, `list_sessions`, `open_terminal`, `open_files`, `open_monitor`, `close_session`, `navigate_app`, `update_app_settings`).
- **SSH AI Copilot & Live SSH Operation Cards (macOS & iOS / iPadOS)**: On macOS, drag the side-panel divider (double-click to reset), toggle expanded reading width, or pop out into a standalone resizable floating `NSPanel` with **Always-on-Top** pinning and one-click dock-back. On iOS/iPadOS, interact with your live terminal behind the half-sheet Copilot (`presentationBackgroundInteraction`), toggle inline SSH ops directly in the sheet header, and watch live AI commands execute via a pulsing terminal activity banner. Remote shell commands executed by AI render live inline **SSH Operation Cards** (`$ command`, target hosts, status pulse, duration, collapsible output, and Copy / Insert / Run actions) on every platform.
- **200K–1M Context Window, Rolling Compaction & Non-Blocking AI UX**: Default 200K token context budget (presets up to `1M`) with a live clickable context meter, **Auto-Compact Long Context**, on-demand **Compact In-Place** rolling summaries, progressive head/tail-preserving tool output compaction, default-on cross-session memory, length-adaptive streaming (`BalancedEmitter`), off-main-thread Keychain and `FoundationModels` availability caches, searchable virtualized model popovers, debounced draft/index saves, async conversation hydration, background terminal snapshot secret redaction, and off-main-thread Markdown parsing for long replies.
- **Target Scope, Pinned Skills, Secret Redaction & Risk Grading**: Scope any chat to `All Servers`, a server `Group`, or multi-selected `Hosts`; pin reusable Ops Skills; scrub private keys and tokens automatically before AI calls; classify commands locally as Read-only / Modify / High Risk with Ask/Agent modes and per-host MCP access control.
- **10+ Remote Providers + Apple Intelligence**: OpenAI, Anthropic Claude, Google Gemini, DeepSeek, OpenRouter, xAI, Ollama, OpenAI/Anthropic-compatible relays (with **Test Connection** latency check & **Fetch Models**), plus Apple Intelligence On-Device and entitlement-checked Private Cloud Compute (`FoundationModels`).
- **14 Built-in Server Ops Skills + Custom `SKILL.md` Import**: Health checks, Docker/Nginx/systemd diagnostics, disk/security/network audits, plus local file or GitHub/Raw URL `SKILL.md` import.

### 6. SFTP, Sync, Encrypted Cross-Platform Backup & Performance
- **Cross-Platform `.tamiobackup.json` Export & Import**: Selective 4-category export (`Servers & SSH Credentials`, `Snippets & Port Forwards`, `AI Providers & API Keys`, `Ops Skills & AI Preferences`) using **AES-256-GCM** (PBKDF2-HMAC-SHA256) or plaintext JSON — 100% compatible between iPhone, iPad, and Mac with Merge/Replace preview.
- Concurrent `FileBrowser` + `TransferQueue` SFTP with memoized directory sorting, cached external editor detection (`VS Code` / `Cursor` / `Zed`), syntax-highlighted remote file editor, paused hidden Settings preview timers, end-to-end encrypted iCloud sync, and Face ID / Passcode App Lock on iOS.

---

## Install (iOS `.ipa` & macOS `.dmg`)

Download the latest release from **[Releases](https://github.com/zxfccmm4/tamio/releases/latest)**:

- **iOS / iPadOS (`TamioMobile-<tag>.ipa`)**: Unsigned sideloadable `.ipa` for **AltStore**, **SideStore**, **Sideloadly**, **Feather**, or **TrollStore** (or build directly in Xcode with your Apple Developer account).
- **macOS (`Tamio-<tag>-macOS.dmg`)**: Native Apple Silicon / Universal macOS disk image (ad-hoc signed on fork releases; if Gatekeeper warns on first launch, right-click → **Open** or run `xattr -dr com.apple.quarantine /Applications/Tamio.app`).

---

## Build from Source

Requires **Xcode 26+** (Swift 6).

> **Note**: `App.xcworkspace` (macOS) and `TamioMobile.xcworkspace` (iOS) share local `Foundation/*` Swift packages. Close one workspace in Xcode before opening the other.

### iOS / iPadOS (`TamioMobile`)

```sh
git clone https://github.com/zxfccmm4/tamio.git
cd tamio

# Build for iOS Simulator
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO build

# Package an unsigned IPA locally
xcodebuild -workspace TamioMobile.xcworkspace -scheme TamioMobile \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/dd-ios-release CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload
cp -R /tmp/dd-ios-release/Build/Products/Release-iphoneos/Tamio.app Payload/
zip -r -q TamioMobile-ios.ipa Payload
```

### macOS (`Tamio`)

```sh
# Debug build (ad-hoc signed)
bash Workflow/Scripts/build-macos.sh

# Package an ad-hoc signed macOS DMG locally
CODE_SIGN_IDENTITY="-" bash Workflow/Scripts/release.sh mac
```

After editing `project.yml`, regenerate with `cd Application/Tamio && xcodegen generate` or `cd Application/TamioMobile && xcodegen generate`.

### Tests

```sh
swift test --package-path Foundation/TamioModule
swift test --package-path Foundation/TamioAssistant
swift test --package-path Foundation/TamioTerminal
swift test --package-path Foundation/MachineStatus
```

---

## Automated IPA & DMG Releases (GitHub Actions)

`.github/workflows/ios.yml` automatically builds **both** `TamioMobile-<tag>.ipa` (iOS/iPadOS) and `Tamio-<tag>-macOS.dmg` (macOS) in Release configuration and publishes them together to **GitHub Releases** whenever a `v*` tag is pushed (or when triggered manually via `workflow_dispatch`).

---

## Credits & Upstream Lineage

- **[missuo/tamio](https://github.com/missuo/tamio)** — Upstream Tamio project (macOS app, `TamioModule`, `TamioTerminal`, `MachineStatus`, `CloudSync`, and MCP server)
- **[owngoal-dev/iGhostVT](https://github.com/owngoal-dev/iGhostVT)** — Ghostty terminal UX, Find Bar, Shortcuts & Ghost Remote inspiration (MIT)
- **[mizorewww/catussh](https://github.com/mizorewww/catussh)** & **[Lakr233/Rayon](https://github.com/Lakr233/Rayon)** — Original SSH foundation
- **[Lakr233/FlowDown](https://github.com/Lakr233/FlowDown)** — Multi-session AI conversation & composer UX inspiration
- **[Ghostty](https://ghostty.org)** & **[libssh2](https://libssh2.org)**

## License

[MIT](./LICENSE). Third-party licenses are listed in [Resources/LICENSE](./Resources/LICENSE).
