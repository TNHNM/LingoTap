# LingoTap Architecture

LingoTap is a native macOS 15+ Menu Bar utility (`LSUIElement = true`) written in Swift 6 (strict concurrency) and SwiftUI. It translates text in place across macOS input fields via a global shortcut (default: double-tap Right Option `R⌥ ×2`) with a non-activating floating HUD, a draggable Spotlight-style Terminal Quick Translate Bar, and instant cancel-on-type.

> **Naming Note:** The user-facing app bundle is `LingoTap.app`, while Swift Package Manager modules retain the `TranslatorType*` prefix and the bundle identifier `com.translatortype.app` so macOS Accessibility / Input Monitoring permissions and Keychain entries remain stable across upgrades.

---

## 1. Module Structure & Dependency Graph

The Swift package is split into four decoupled targets so UI views, core system/network logic, and shared contracts remain cleanly separated:

| Path | Target | Responsibility |
| --- | --- | --- |
| `Sources/TranslatorTypeContracts/` | `TranslatorTypeContracts` | Pure Swift 6 `Sendable` value models, protocols (`TranslationProvider`, `FloatingHUDPresenting`, `QuickTranslatePresenting`, `TranslatorAppControlling`), and `@Observable @MainActor TranslatorAppStore`. |
| `Sources/TranslatorTypeCore/` | `TranslatorTypeCore` | Global shortcut monitor (`CGEventTap`), Accessibility/clipboard text bridge, terminal target detection & cooperative focus handoff, Keychain storage, UserDefaults persistence, permissions service, `OpenAICompatibleProvider`, `IncrementalTextSplitter`, `TranslationOrchestrator`, and `CoreAssembly`. |
| `Sources/TranslatorTypeUI/` | `TranslatorTypeUI` | Menu bar status renderer & popover, Settings window (general, shortcut recorder, OpenAI-compatible engine & model fetcher, API key, permissions), non-activating floating `NSPanel` HUD, and draggable Terminal Quick Translate Bar. |
| `Sources/TranslatorTypeApp/` | `TranslatorTypeApp` | Thin composition root wiring `CoreAssembly`, `FloatingStatusHUDController`, `QuickTranslatePanelController`, and SwiftUI scenes (`MenuBarExtra` + `Settings`). |

### Target Dependencies

```text
               ┌──────────────────────────┐
               │ TranslatorTypeContracts  │
               └────────────▲─────────────┘
                            │
          ┌─────────────────┴─────────────────┐
          │                                   │
┌─────────┴──────────┐             ┌──────────┴─────────┐
│ TranslatorTypeCore │             │  TranslatorTypeUI  │
└─────────▲──────────┘             └──────────▲─────────┘
          │                                   │
          └─────────────────┬─────────────────┘
                            │
               ┌────────────┴─────────────┐
               │    TranslatorTypeApp     │
               │   (Composition Root)     │
               └──────────────────────────┘
```

**Architecture Invariant:** `TranslatorTypeUI` never imports or depends on `TranslatorTypeCore`. UI views and previews depend solely on `TranslatorTypeContracts` (using `TranslatorAppStore.preview(...)`).

### Public Composition Entry Points

`TranslatorTypeApp` composes Core and UI through a minimal set of public entry points:

- **`TranslatorTypeCore`**:
  - `@MainActor public enum CoreAssembly`
  - `public static func makeStore(hudPresenter: any FloatingHUDPresenting, quickTranslatePresenter: (any QuickTranslatePresenting)? = nil) -> TranslatorAppStore`
- **`TranslatorTypeUI`**:
  - `public struct MenuBarLabelView: View { public init(store: TranslatorAppStore) }`
  - `public struct MenuBarContentView: View { public init(store: TranslatorAppStore) }`
  - `public struct SettingsRootView: View { public init(store: TranslatorAppStore) }`
  - `@MainActor public final class FloatingStatusHUDController: FloatingHUDPresenting { public init() }`
  - `@MainActor public final class QuickTranslatePanelController: QuickTranslatePresenting { public init() }`

---

## 2. End-to-End Translation Data Flow

```text
User presses TriggerShortcut (default: Right Option ×2)
  │
  ▼
[1. Global Event Tap / ShortcutMonitor (Core)]
  ├─ Ignored if: !settings.isEnabled || store.isRecordingShortcut
  ├─ If in-place translation is already active:
  │    Any printable keyDown or Esc -> cancel active Task immediately
  └─ Emits trigger event -> TranslationOrchestrator
  │
  ▼
[2. Pre-flight Guards & Target Detection (Core)]
  ├─ Check PermissionStatus (Accessibility + Input Monitoring) -> else .permissionDenied
  ├─ Check Keychain API key -> else .missingAPIKey
  ├─ Inspect focused AXUIElement:
  │    If role == AXSecureTextField or subrole == AXSecureTextFieldSubrole
  │      -> abort with .secureFieldBlocked (never copy or transmit passwords)
  ├─ Detect whether frontmost app is a terminal emulator (Terminal, iTerm2, Ghostty,
  │    Warp, Kitty, Alacritty, WezTerm, Hyper, Tabby):
  │    If terminal -> route to Section 2.2 (Terminal Quick Translate Bar)
  └─ Compute optional anchorPoint (converted to Cocoa screen coordinates)
  │
  ▼
[3. Non-Destructive Text Capture (Core)]
  ├─ Snapshot current NSPasteboard items (all types + raw data)
  ├─ Try reading selected text via AXSelectedText (or simulated Cmd+C)
  ├─ Track scope:
  │    - If selection is non-empty -> scope = .selection
  │    - Else -> simulate Cmd+A + Cmd+C -> scope = .entireField
  ├─ Trim/validate text -> if empty, restore clipboard & abort with .emptyInput
  └─ Remember source target app / PID / focus context
  │
  ▼
[4. Mode Dispatch & Async Translation + Floating HUD (Core <-> UI)]
  ├─ If TranslationMode == .incremental:
  │    Split text locally with IncrementalTextSplitter into:
  │      (preservedPrefix, bounded read-only precedingContext, segmentToTranslate)
  │    If segmentToTranslate is empty -> skip API call, restore clipboard, return .idle
  ├─ On @MainActor:
  │    store.applyRuntimeStatus(.translating)
  │    store.applyHUDState(.translating(targetLanguage: target))
  │    hudPresenter.update(state: .translating(targetLanguage: target), anchorPoint: anchor)
  ├─ Spawn cancellable Task calling OpenAICompatibleProvider
  │    (POST {baseURL}/chat/completions with stream: false; omits temperature for
  │    reasoning models such as deepseek-reasoner / o1 / o3 / o4)
  └─ While Task is in flight:
       ShortcutMonitor listens for any keyDown / Esc -> cancels Task immediately
  │
  ▼
[5. Commit or Cancel (Core -> UI)]
  ├─ If cancelled (Task.isCancelled or CancellationError):
  │    - Do NOT paste
  │    - Restore clipboard snapshot
  │    - Set runtimeStatus = .idle, HUD = .hidden
  ├─ If translation succeeds:
  │    - In .incremental mode: strip any accidental prefix echo and stitch
  │      preservedPrefix + translatedSuffix locally
  │    - Verify task not cancelled & focused app still matches
  │    - Write final text to NSPasteboard
  │    - Simulate Cmd+V (replaces current selection or Cmd+A selection; preserves native Cmd+Z undo)
  │    - After short settle delay (~120–200ms), restore original clipboard snapshot
  │    - Set runtimeStatus = .idle, HUD = .hidden
  └─ If translation fails (TranslationError):
       - Restore original clipboard snapshot
       - Set runtimeStatus = .error(error.localizedDescription)
       - Show HUD .error(message: error.shortHUDMessage), auto-dismiss to .hidden after ~2.5s
```

### 2.1 Dual Translation Modes (`TranslationMode`)

`AppSettings.translationMode` supports two modes (defaulting to `.full`, with backward-compatible decoding for existing saved preferences):

- **`.full` ("Full")**: Translates the entire captured text or selection via `TranslationProvider.translate(text:to:)`.
- **`.incremental` ("Incremental" — Plan B+ with read-only context)**: Ideal when iteratively drafting or appending source-language sentences after already-translated text:
  1. `IncrementalTextSplitter` locally inspects sentence/clause scripts and `NaturalLanguage` hints to separate an already target-language `preservedPrefix` from the newly added `segmentToTranslate`.
  2. If the entire input is already in the target language (`isAlreadyInTargetLanguage == true`), LingoTap skips the network request altogether.
  3. Otherwise, only `segmentToTranslate` is sent to `TranslationProvider.translate(text:to:precedingContext:)`, along with a bounded (up to 500-character) read-only tail of `preservedPrefix` so terminology and tone stay consistent.
  4. On response, Core defensively strips any accidental prefix echo returned by the model and stitches `preservedPrefix + translatedSuffix` locally before pasting back.

### 2.2 Terminal Quick Translate Bar Flow

When the shortcut fires while a recognized terminal emulator is frontmost, Core routes through the interactive **Quick Translate Bar** (`QuickTranslatePresenting`) instead of full-field replacement:

1. **No `Cmd+A` in terminals**: Core never synthesizes `Cmd+A` in terminal apps (avoiding shell/TUI shortcut hazards). If text is currently selected in the terminal, Core captures it via `Cmd+C` to prefill `QuickTranslateSession.initialText`; otherwise the bar opens empty.
2. **Draggable floating panel with persistent position**: The borderless `QuickTranslatePanel` uses `WindowDragHandle` (an `NSViewRepresentable` calling `window.performDrag(with:)`) on non-interactive chrome so dragging bypasses SwiftUI gesture interception inside `NSHostingView`. User-dragged coordinates are saved and restored across app restarts (clamped to the visible screen bounds).
3. **IME-safe interactive editing**: `IMESafeTextView` wraps an `NSTextView` and guards `Enter` with `hasMarkedText()` so confirming CJK/IME composition never triggers premature translation. `Shift+Enter` inserts a newline, and the user can switch target language inline via `onSelectTargetLanguage`.
4. **Synchronous `orderOut` & cooperative `yieldActivation` paste-back**:
   - Pressing `Enter` with no marked text submits the text (`onSubmit(sessionID, text)`). Core transitions the bar to `.translating(targetLanguage:)` and translates via `TranslationProvider`.
   - When translation finishes, `QuickTranslatePanelController.dismiss(sessionID:)` tears down the panel **synchronously** (`makeFirstResponder(nil)` + `panel.orderOut(nil)`) rather than running an async fade-out, ensuring the panel cannot swallow the synthetic `Cmd+V`.
   - Core then calls `NSApp.yieldActivation(to: targetApp)` followed by `targetApp.activate()` (cooperative activation for macOS 14+/15+), waits for the terminal to become frontmost, and pastes the translated text via `Cmd+V` **without** sending `Enter` to the terminal, restoring the previous clipboard snapshot afterward.
5. **Cancellation & focus behavior**:
   - Pressing `Esc` while `.translating` cancels the in-flight translation and returns the bar to `.editing`, preserving the user's draft.
   - Pressing `Esc` while `.editing` invokes `onCancel(sessionID, .cancelledByUser)`, closing the bar synchronously and cooperatively reactivating the original terminal app.
   - Clicking outside / losing focus invokes `onCancel(sessionID, .resignedFocus)`, dismissing the bar and cancelling any in-flight work **without** yanking focus back to the terminal.

---

## 3. Shared Conventions Between Core and UI

### 3.1 Screen Coordinates for `FloatingHUDPresenting`
- `FloatingHUDPresenting.update(state:anchorPoint:)` expects `anchorPoint` in **Cocoa global screen coordinates** (origin `(0, 0)` at the **bottom-left** of the primary display, Y increasing upward — matching `NSScreen.frame` and `NSEvent.mouseLocation`).
- Accessibility (`AXUIElement`) and CoreGraphics (`CGEvent`) use Quartz coordinates (origin at the **top-left** of the primary display, Y increasing downward). Core converts Quartz `y` to Cocoa `y` (`primaryScreenHeight - quartzY`) via `CoordinateConverter` before passing `anchorPoint` to UI presenters.
- If `anchorPoint` is `nil`, `FloatingStatusHUDController` positions the pill near `NSEvent.mouseLocation` (clamped within the visible frame of the containing `NSScreen`).
- The floating HUD uses a non-activating `NSPanel` (`.nonactivatingPanel`, `canBecomeKey = false`, `canBecomeMain = false`, `ignoresMouseEvents = true`, floating/status window level, `.canJoinAllSpaces`, `.fullScreenAuxiliary`) so it **never** steals keyboard focus from the active text field.

### 3.2 Shortcut Bit Masks & Key Codes
- `KeyCombo.modifiersRawValue` uses the device-independent modifier bits shared by `CGEventFlags` and `NSEvent.ModifierFlags`:
  - `KeyCombo.shiftMask` (`1 << 17`)
  - `KeyCombo.controlMask` (`1 << 18`)
  - `KeyCombo.optionMask` (`1 << 19`)
  - `KeyCombo.commandMask` (`1 << 20`)
  - `KeyCombo.supportedModifiersMask` (`0x001E_0000`)
- `KeyCombo.init` masks `modifiersRawValue` to `supportedModifiersMask` so UI-recorded combos and Core `CGEvent` flags compare identically.
- `ModifierKeyChoice.virtualKeyCode` provides the exact `kVK_*` key code for left vs. right Option/Control/Command/Shift distinction in `CGEvent.getIntegerValueField(.keyboardEventKeycode)`.
- While recording a custom shortcut in Settings, UI sets `store.isRecordingShortcut = true` (and resets to `false` on capture, cancel, or view disappear). Core suppresses global trigger firing while `isRecordingShortcut == true`.

### 3.3 Keychain Account Key
- `OpenAIConfig.keychainAccount` (`"openai-api-key"`) is the canonical account identifier for storing the OpenAI-compatible API key in macOS Keychain.
- The raw API key is never stored in `UserDefaults`, `AppSettings`, or `TranslatorAppStore`; UI observes `store.hasStoredAPIKey` and submits new keys via `store.saveAPIKey(_:)` / clears via `store.clearAPIKey()`.

### 3.4 `QuickTranslatePresenting` Contract
- `@MainActor public protocol QuickTranslatePresenting: AnyObject, Sendable` bridges Core orchestration and the UI Quick Translate Bar without coupling `TranslatorTypeUI` to `TranslatorTypeCore`.
- Core presents a `QuickTranslateSession(id:initialText:targetAppName:anchorPoint:)` (with `anchorPoint` in Cocoa screen coordinates) via `present(session:targetLanguage:)`, drives UI state via `updatePhase(_:for:)` (`QuickTranslatePhase`: `.editing`, `.translating(targetLanguage:)`, `.error(String)`) and `updateTargetLanguage(_:)`, and closes via `dismiss(sessionID:)`.
- UI reports user actions back to Core via `@MainActor` callbacks: `onSubmit(UUID, String)`, `onCancel(UUID, QuickTranslateDismissReason)` (`.cancelledByUser` vs. `.resignedFocus`), and `onSelectTargetLanguage(TargetLanguage)`.

---

## 4. Concurrency Model (Swift 6 Strict Concurrency)

- All types in `TranslatorTypeContracts` are either immutable `Sendable` value types, `Sendable` protocols, or explicitly `@MainActor`-isolated (`TranslatorAppStore`, `TranslatorAppControlling`, `FloatingHUDPresenting`, `QuickTranslatePresenting`).
- **UI & Observable State (`@MainActor`)**: All reads and writes to `TranslatorAppStore` and AppKit/SwiftUI views/panels occur strictly on `@MainActor`.
- **Network & System Bridges**:
  - `OpenAICompatibleProvider` executes `URLSession` requests off the main actor and honors cooperative `Task` cancellation (`try Task.checkCancellation()`).
  - `CGEventTap` callbacks perform minimal synchronous work and dispatch trigger/cancel events asynchronously to `@MainActor` without blocking the system event stream.
  - `TranslatorAppStore` holds a strong reference to its `TranslatorAppControlling` instance; the controller holds a `weak var store: TranslatorAppStore?` to prevent retain cycles.

---

## 5. Error & Cancellation Contract

| Condition | `TranslationError` | Runtime / HUD Behavior | Clipboard |
| --- | --- | --- | --- |
| User types any key or presses `Esc` mid-flight | `.cancelled` | Cancel `Task` immediately; do NOT paste; hide HUD immediately; return runtime status to `.idle`. | Restored immediately |
| Focused element is a password field | `.secureFieldBlocked` | Do NOT copy or call API; show brief HUD error (`"Password field skipped"`), auto-hide. | Untouched |
| Empty selection & empty input field | `.emptyInput` | Do NOT call API; show brief HUD error (`"No text to translate"`), auto-hide. | Restored |
| Missing Accessibility / Input Monitoring | `.permissionDenied` | Update `permissionStatus`, set `runtimeStatus = .missingPermissions`, show brief HUD error. | Untouched |
| Missing API key | `.missingAPIKey` | Show brief HUD error (`"Missing API key"`), set `runtimeStatus = .error(...)`. | Restored |
| Invalid URL / network timeout / HTTP 4xx-5xx / bad JSON | `.invalidBaseURL` / `.networkError` / `.httpError` / `.invalidResponse` | Show brief HUD error (`error.shortHUDMessage`), set `runtimeStatus = .error(error.localizedDescription)`. | Restored |
| Paste failure | `.replacementFailed` | Show brief HUD error (`"Paste failed"`), set `runtimeStatus = .error(...)`. | Restored |

**Invariants:**
1. Every translation attempt that modifies `NSPasteboard` restores the previous clipboard snapshot across all exit paths (success, error, and cancellation), while checking `changeCount` to avoid clobbering newer external clipboard changes.
2. Text replacement goes through paste (`Cmd+V`) after selecting the target range so macOS native `Cmd+Z` restores the original text cleanly.
3. Only one translation task may be active at a time; starting a trigger while idle starts a new task, while any keypress during an active in-place translation cancels it.

---

## 6. Building & Packaging

```bash
# Compile all targets in release mode with warnings treated as errors
swift build -c release -Xswiftc -warnings-as-errors

# One-time setup: create & trust a local "TranslatorType Local Dev" code-signing
# certificate so macOS TCC permissions persist across .app rebuilds
./scripts/setup-signing-cert.sh

# Build release .app bundle at build/LingoTap.app
# (renders AppIcon.icns via scripts/generate-icon.swift and auto-signs with
# "TranslatorType Local Dev" if installed, or $CODESIGN_IDENTITY, else ad-hoc)
./scripts/build-app.sh

# Build debug .app bundle
./scripts/build-app.sh --debug

# Build, install signed bundle to /Applications/LingoTap.app, and package build/LingoTap.dmg
# (--install and --dmg are optional and combinable with --debug / --release)
./scripts/build-app.sh --install --dmg
```
