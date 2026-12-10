# LingoTap

[English](#english) | [中文](#中文)

---

## English

**LingoTap** is a native macOS 15+ Menu Bar translation utility built with **Swift 6** and **SwiftUI**. Double-tap a modifier key (default: **Right Option `R⌥ ×2`**) anywhere on macOS to translate your text in place—or pop open a Spotlight-style Quick Translate Bar when working in a terminal.

### Features

- **Native macOS Menu Bar Experience (`LSUIElement`)**
  - Custom tactile dark keycap app icon generated at build time (`scripts/generate-icon.swift`) and crisp template menu bar status indicator showing the translate icon plus active target language (`EN`, `繁`, `简`, `JA`, `KO`, `FR`, `DE`, `ES`).
  - Non-activating floating status HUD that never steals keyboard focus during in-place translation.
- **Flexible Global Shortcut**
  - Default trigger: double-tap **Right Option (`R⌥ ×2`)**.
  - Configurable to any left/right modifier double-tap (`Option`, `Control`, `Command`, `Shift`) or custom key combination.
- **Safe In-Place Translation**
  - Translates your selected text—or the entire input field if nothing is selected.
  - Pastes via `⌘V` so native macOS **`⌘Z` Undo** always restores your original text.
  - Automatically snapshots and restores your clipboard (preserving all pasteboard types) after translation, error, or cancellation.
  - Press **any key or `Esc`** mid-flight to cancel immediately without pasting.
  - Automatically skips password / secure text fields (`AXSecureTextField`).
- **Dual Translation Modes (`Full` & `Incremental`)**
  - **Full**: Translates all captured text.
  - **Incremental**: Detects and preserves leading text already in the target language, passes a read-only window of that prefix as context for consistent terminology and tone, translates only the newly added text, and skips API calls completely when the input is already in the target language.
- **Terminal Quick Translate Bar**
  - Automatically detects terminal emulators (`Terminal`, `iTerm2`, `Ghostty`, `Warp`, `Kitty`, `Alacritty`, `WezTerm`, `Hyper`, `Tabby`) and avoids destructive `⌘A` shortcuts.
  - Opens a draggable Spotlight-style floating input bar that **remembers its last dragged position across restarts**.
  - **CJK / IME safe** (`hasMarkedText()` guard) so pressing `Enter` to commit Pinyin/Kana/Hangul composition never submits early.
  - Prefills any selected terminal text; press **`↵ Enter`** to translate and paste straight into the terminal (**without** pressing Enter), **`⇧↵ Shift+Enter`** for a newline, or **`Esc`** to cancel.
- **OpenAI-Compatible Multi-Provider Engine**
  - One-click presets for **OpenAI**, **Gemini**, **DeepSeek** (`https://api.deepseek.com`, non-streaming `stream: false`, automatic reasoning-model temperature handling), and **Ollama**, plus any custom OpenAI-compatible endpoint.
  - Live model discovery (`GET /models`) and per-provider remembered model selection.
  - API keys stored securely in **macOS Keychain** (never written to plaintext config files).

---

### Installation & Setup

#### 1. Prerequisites
- **macOS 15 (Sequoia)** or newer
- **Xcode** (or Apple Command Line Tools) with **Swift 6.0+** toolchain

#### 2. Clone the Repository
```bash
git clone https://github.com/TNHNM/LingoTap.git
cd LingoTap
```

#### 3. Create a Local Code-Signing Certificate (Recommended)
Running this one-time script creates and trusts a local `"TranslatorType Local Dev"` signing certificate so macOS Accessibility & Input Monitoring permissions persist whenever you rebuild LingoTap:
```bash
./scripts/setup-signing-cert.sh
```
*(If skipped, `build-app.sh` falls back to ad-hoc signing, which works immediately but requires re-granting permissions after rebuilds.)*

#### 4. Build & Install
Build the release app bundle and install it to `/Applications/LingoTap.app`:
```bash
./scripts/build-app.sh --install
```
- To also generate a distributable disk image at `build/LingoTap.dmg`:
  ```bash
  ./scripts/build-app.sh --install --dmg
  ```
- To build locally at `build/LingoTap.app` without installing:
  ```bash
  ./scripts/build-app.sh
  ```

#### 5. Launch LingoTap
Open **LingoTap** from Spotlight (`⌘ + Space` → `LingoTap`) or double-click `/Applications/LingoTap.app`. Look for the translate + language indicator in your macOS menu bar.

#### 6. Grant macOS Permissions
Click the LingoTap menu bar icon → **Settings → Permissions** and enable both:
1. **Accessibility** — required to detect focused text fields, secure password fields, and perform safe copy/paste replacement.
2. **Input Monitoring** — required to detect the global shortcut (`R⌥ ×2`) and cancel-on-type.

> **Important:** After enabling **Input Monitoring** for the first time, **quit and reopen LingoTap once** so macOS activates the event tap for the running process.

#### 7. Configure Your Translation Engine
Open **Settings → Engine**:
1. Pick a preset (**OpenAI**, **Gemini**, **DeepSeek**, **Ollama**) or enter any OpenAI-compatible **Base URL**.
2. Enter your **API Key** and click **Save** (stored in macOS Keychain).
3. Choose a **Model** or click the refresh button to fetch available models via `GET /models`.
4. Click **Test Connection** to verify everything works.

---

### Usage Guide

#### Standard macOS Apps (In-Place Translation)
1. Type text in any macOS app (Slack, Notes, Mail, browsers, editors, etc.), or highlight a specific portion you want to translate.
2. Double-tap **Right Option (`R⌥ ×2`)** (or your configured shortcut).
3. A subtle non-activating HUD appears while translating, then replaces the text in place.
4. Need to undo? Press **`⌘Z`**. Need to abort mid-translation? Press **`Esc`** or start typing.

#### Terminal Apps (Quick Translate Bar)
1. In any supported terminal, press **`R⌥ ×2`** (any highlighted terminal text is automatically prefilled).
2. Type or edit your message—CJK IME composition works naturally.
3. Shortcuts inside the Quick Translate Bar:
   - **`↵ Enter`**: Translate and paste directly into the terminal (without executing the command).
   - **`⇧↵ Shift+Enter`**: Insert a newline.
   - **`Esc`**: Cancel an in-flight translation (keeping your draft), or press again to close and return focus to the terminal.
   - **Drag header/chrome**: Move the bar anywhere on screen; its position is remembered across restarts.

#### Switching Modes (`Full` vs. `Incremental`)
Switch between **Full** and **Incremental** anytime from the **Menu Bar popover** or **Settings → General**:
- Use **Full** to re-translate the entire field or selection.
- Use **Incremental** when composing bilingual drafts or appending new sentences after already-translated text—existing target-language text stays untouched while serving as read-only context for the new text.

---

### Project Structure

```text
.
├── Package.swift                  # Swift 6 SPM manifest (4 decoupled targets)
├── ARCHITECTURE.md                # Detailed architecture, data flow & concurrency invariants
├── Sources/
│   ├── TranslatorTypeContracts/   # Shared Sendable models, protocols & @Observable store
│   ├── TranslatorTypeCore/        # Event tap, AX/clipboard bridge, OpenAI client, splitter, orchestrator
│   ├── TranslatorTypeUI/          # Menu bar, Settings, floating HUD, Quick Translate Bar
│   └── TranslatorTypeApp/         # Composition root & SwiftUI App entry point
└── scripts/
    ├── setup-signing-cert.sh      # One-time local code-signing cert setup
    ├── build-app.sh               # Release/debug .app bundler, codesign, --install, --dmg
    └── generate-icon.swift        # Procedural macOS AppIcon.icns generator
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for a deep dive into the decoupled module graph, concurrency model, and error/cancellation guarantees.

---

### Privacy & Security

- **Zero Telemetry**: LingoTap collects no analytics, crash reports, or usage metrics. Text is sent **only** to the API endpoint you configure.
- **macOS Keychain Storage**: API keys are stored exclusively in the system Keychain—never in `UserDefaults` or plaintext files.
- **Password Field Protection**: Focused `AXSecureTextField` elements are detected and skipped automatically; passwords are never copied or transmitted.
- **Clipboard Restoration**: Your clipboard snapshot is restored after every translation, error, or cancellation.

---

## 中文

**LingoTap** 是一款使用 **Swift 6** 与 **SwiftUI** 构建的原生 macOS 15+ 菜单栏实时翻译工具。在任意输入框中双击修饰键（默认：**右 Option `R⌥ ×2`**）即可原地替换翻译结果；在终端应用中则会自动弹出可拖动的 Spotlight 风格快捷翻译条。

### 核心功能

- **原生 macOS 菜单栏体验（`LSUIElement`）**
  - 构建时自动生成的深色键帽质感应用图标（`scripts/generate-icon.swift`），菜单栏实时显示翻译图标与当前目标语言标识（`EN`、`繁`、`简`、`JA`、`KO`、`FR`、`DE`、`ES`）。
  - 非抢占焦点（Non-Activating）悬浮状态 HUD，翻译过程中绝不打断当前输入焦点。
- **灵活的全局快捷键**
  - 默认快捷键：双击 **右 Option（`R⌥ ×2`）**。
  - 支持自定义任意左/右修饰键双击（`Option`、`Control`、`Command`、`Shift`）或自定义组合键。
- **安全可靠的原地翻译**
  - 选中文本时仅翻译选区；未选中时自动翻译整个输入框。
  - 通过 `⌘V` 粘贴替换，原生 **`⌘Z` 撤销** 随时恢复原文。
  - 自动快照并在翻译完成、出错或取消后完整还原剪贴板（保留所有粘贴板类型）。
  - 翻译进行中按**任意键或 `Esc`** 立即取消，绝不误粘贴。
  - 自动识别并跳过密码输入框（`AXSecureTextField`）。
- **双翻译模式（`Full 全量` / `Incremental 增量`）**
  - **Full（全量模式）**：翻译捕获到的全部文本。
  - **Incremental（增量模式）**：本地识别并保留开头已经是目标语言的文本，仅截取其尾部作为只读上下文以保持术语和语气一致，只翻译新追加的源语言内容；若全文已是目标语言则直接跳过 API 请求。
- **终端快捷翻译条（Terminal Quick Translate Bar）**
  - 自动识别常见终端（`Terminal`、`iTerm2`、`Ghostty`、`Warp`、`Kitty`、`Alacritty`、`WezTerm`、`Hyper`、`Tabby`），绝不在终端内误触发 `⌘A`。
  - 弹出可自由拖动的 Spotlight 风格悬浮输入框，**自动记住上次拖动的位置（跨重启持久化）**。
  - 完善的 **中文/CJK 输入法保护**（`hasMarkedText()` 检测），使用拼音/五笔/日韩输入法按回车确认候选词时不会误提交翻译。
  - 若终端内有选中文本会自动预填；按 **`↵ Enter`** 翻译并直接粘贴回终端（**不会**自动按回车执行），按 **`⇧↵ Shift+Enter`** 换行，按 **`Esc`** 取消。
- **多服务商 OpenAI 兼容引擎**
  - 内置 **OpenAI**、**Gemini**、**DeepSeek**（`https://api.deepseek.com`，非流式 `stream: false`，推理模型自动处理 temperature 参数）与 **Ollama** 预设，同时支持任意自定义 OpenAI 兼容接口。
  - 支持实时拉取模型列表（`GET /models`），并按服务商分别记住上次选用的模型。
  - API Key 安全存储于 **macOS 钥匙串（Keychain）**。

---

### 安装与配置步骤

#### 1. 环境要求
- **macOS 15 (Sequoia)** 或更高版本
- 已安装 **Xcode**（或 Apple Command Line Tools），包含 **Swift 6.0+** 工具链

#### 2. 克隆仓库
```bash
git clone https://github.com/TNHNM/LingoTap.git
cd LingoTap
```

#### 3. 创建本地代码签名证书（推荐）
只需执行一次，脚本会创建并信任本地 `"TranslatorType Local Dev"` 证书，避免每次重新编译后都要重新勾选系统权限：
```bash
./scripts/setup-signing-cert.sh
```
*（跳过此步也能正常编译，会使用临时 ad-hoc 签名，但后续重新编译后需要重新授权。）*

#### 4. 编译并安装
编译 Release 版本并安装到 `/Applications/LingoTap.app`：
```bash
./scripts/build-app.sh --install
```
- 如需同时打包安装包镜像 `build/LingoTap.dmg`：
  ```bash
  ./scripts/build-app.sh --install --dmg
  ```
- 若仅在本地构建 `build/LingoTap.app` 而不安装到 `/Applications`：
  ```bash
  ./scripts/build-app.sh
  ```

#### 5. 启动 LingoTap
通过聚焦搜索（`⌘ + Space` 输入 `LingoTap`）或双击 `/Applications/LingoTap.app` 启动，右上角菜单栏会出现翻译图标与目标语言标识。

#### 6. 授予 macOS 必要权限
点击菜单栏图标 → **Settings（设置） → Permissions（权限）**，依次开启：
1. **辅助功能（Accessibility）**：用于识别当前输入控件、跳过密码框以及执行安全复制/粘贴替换。
2. **输入监控（Input Monitoring）**：用于监听全局快捷键（`R⌥ ×2`）与打字即时取消。

> **重要提示**：首次在系统设置中勾选 **输入监控（Input Monitoring）** 后，请**退出并重新打开一次 LingoTap**，macOS 才会为当前进程激活事件监听权限。

#### 7. 配置翻译引擎
打开 **Settings → Engine**：
1. 选择预设服务商（**OpenAI**、**Gemini**、**DeepSeek**、**Ollama**）或填写任意 OpenAI 兼容的 **Base URL**。
2. 输入 **API Key** 并点击保存（安全存入 macOS Keychain）。
3. 选择或输入 **Model**，也可点击刷新按钮通过 `GET /models` 实时获取可用模型。
4. 点击 **Test Connection（测试连接）** 确认配置可用。

---

### 使用指南

#### 普通应用（原地翻译）
1. 在任意 macOS 应用（微信、Slack、备忘录、邮件、浏览器、编辑器等）中输入文本，或鼠标选中需要翻译的部分。
2. 双击 **右 Option（`R⌥ ×2`）**（或你自定义的快捷键）。
3. 翻译时会出现轻量的悬浮状态胶囊，完成后自动原地替换文本。
4. 如需恢复原文直接按 **`⌘Z`**；翻译中途按 **`Esc`** 或继续打字即可立即取消。

#### 终端应用（快捷翻译条）
1. 在支持的终端窗口内按下 **`R⌥ ×2`**（若终端中有选中文本会自动填入输入框）。
2. 输入或修改文本（完全兼容中文/日韩文输入法）。
3. 快捷键说明：
   - **`↵ Enter`**：翻译并直接粘贴到终端（不会附带回车执行）。
   - **`⇧↵ Shift+Enter`**：插入换行。
   - **`Esc`**：翻译中按 `Esc` 取消当前请求并保留草稿；编辑中按 `Esc` 关闭翻译条并将焦点切回终端。
   - **拖动顶部/边框区域**：可将翻译条拖动到屏幕任意位置，重启应用后依然记住该位置。

#### 切换翻译模式（`Full` / `Incremental`）
可在**菜单栏弹窗**或 **Settings → General** 中随时切换：
- **Full（全量）**：完整翻译当前选区或整个输入框。
- **Incremental（增量）**：适合中英混排或边写边译场景——保留前文已译好的目标语言内容不变，将其作为只读上下文，仅翻译新补充的部分。

---

### 项目结构

```text
.
├── Package.swift                  # Swift 6 SPM 配置（4 个解耦模块）
├── ARCHITECTURE.md                # 详细架构说明、数据流与并发契约
├── Sources/
│   ├── TranslatorTypeContracts/   # 共享 Sendable 数据模型、协议与 @Observable 状态仓库
│   ├── TranslatorTypeCore/        # 全局事件监听、AX/剪贴板桥接、OpenAI 客户端、增量拆分器、编排器
│   ├── TranslatorTypeUI/          # 菜单栏、设置界面、悬浮 HUD、终端快捷翻译条
│   └── TranslatorTypeApp/         # 应用装配入口与 SwiftUI Scenes
└── scripts/
    ├── setup-signing-cert.sh      # 本地代码签名证书一次性配置脚本
    ├── build-app.sh               # Release/Debug .app 构建、签名、--install 与 --dmg 打包
    └── generate-icon.swift        # macOS AppIcon.icns 程序化生成脚本
```

更多模块解耦设计、并发模型及错误/取消契约详情，请参阅 [ARCHITECTURE.md](ARCHITECTURE.md)。

---

### 隐私与安全

- **零遥测**：不收集任何使用统计或日志，文本仅发送至你自行配置的 API 地址。
- **钥匙串加密存储**：API Key 仅保存于 macOS Keychain，绝不以明文形式写入 `UserDefaults` 或本地配置文件。
- **密码框保护**：自动检测并跳过 `AXSecureTextField`，绝不复制或发送密码内容。
- **剪贴板还原**：每次翻译成功、失败或取消后都会自动恢复原有剪贴板内容。
