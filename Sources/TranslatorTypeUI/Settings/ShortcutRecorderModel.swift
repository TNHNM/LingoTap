import AppKit
import Observation
import TranslatorTypeContracts

/// Captures a custom key combo via a local `.keyDown` monitor.
///
/// Lifecycle guarantees:
/// - `store.isRecordingShortcut` is `true` only while the monitor is installed, so Core
///   suppresses global triggers during capture.
/// - Every exit path (capture, `Esc`, explicit cancel, mode switch, view disappear)
///   funnels through `stop()`, which removes the monitor and resets the flag.
@Observable
@MainActor
final class ShortcutRecorderModel {
    private(set) var isRecording = false
    /// Inline validation hint shown while recording (e.g. "Add a modifier").
    private(set) var hint: String?

    /// `nonisolated(unsafe)` only so `deinit` can tear the tokens down; all other access is main-actor.
    @ObservationIgnored nonisolated(unsafe) private var monitor: Any?
    @ObservationIgnored nonisolated(unsafe) private var resignObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private weak var store: TranslatorAppStore?
    @ObservationIgnored private var onCapture: ((KeyCombo) -> Void)?
    @ObservationIgnored private var onCancel: (() -> Void)?

    private static let escapeKeyCode: UInt16 = 53
    /// At least one of these must be held so a trigger never collides with plain typing
    /// (Shift alone would swallow capital letters).
    private static let requiredModifierMask = KeyCombo.controlMask | KeyCombo.optionMask | KeyCombo.commandMask

    func start(
        store: TranslatorAppStore,
        onCapture: @escaping (KeyCombo) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        stop()
        self.store = store
        self.onCapture = onCapture
        self.onCancel = onCancel
        hint = nil
        isRecording = true
        store.isRecordingShortcut = true

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = UInt64(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
            let characters = event.charactersIgnoringModifiers
            let consumed = MainActor.assumeIsolated {
                self?.handleKeyDown(keyCode: keyCode, modifiers: modifiers, characters: characters) ?? false
            }
            return consumed ? nil : event
        }

        // Switching to another app while recording must never leave Core's triggers suppressed.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancel()
            }
        }
    }

    deinit {
        let tokens = MonitorTokens(monitor: monitor, observer: resignObserver, store: store)
        if Thread.isMainThread {
            tokens.tearDown()
        } else {
            DispatchQueue.main.async { tokens.tearDown() }
        }
    }

    /// Cancels recording (user pressed Esc or the cancel button).
    func cancel() {
        guard isRecording else { return }
        let handler = onCancel
        stop()
        handler?()
    }

    /// Removes the monitor and resets all recording state. Safe to call repeatedly.
    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        resignObserver = nil
        if isRecording { isRecording = false }
        hint = nil
        onCapture = nil
        onCancel = nil
        store?.isRecordingShortcut = false
        store = nil
    }

    /// Returns `true` when the event was consumed by the recorder.
    private func handleKeyDown(keyCode: UInt16, modifiers: UInt64, characters: String?) -> Bool {
        guard isRecording else { return false }
        let supported = modifiers & KeyCombo.supportedModifiersMask

        if keyCode == Self.escapeKeyCode, supported == 0 {
            cancel()
            return true
        }

        guard supported & Self.requiredModifierMask != 0 else {
            hint = "Include ⌃, ⌥ or ⌘ in the shortcut"
            NSSound.beep()
            return true
        }

        let combo = KeyCombo(
            keyCode: keyCode,
            modifiersRawValue: supported,
            displayString: KeyComboFormatter.displayString(
                keyCode: keyCode,
                modifiersRawValue: supported,
                fallbackCharacters: characters
            )
        )
        let handler = onCapture
        stop()
        handler?(combo)
        return true
    }
}

/// Carries monitor tokens out of `deinit` for main-thread teardown.
private final class MonitorTokens: @unchecked Sendable {
    private let monitor: Any?
    private let observer: (any NSObjectProtocol)?
    private weak var store: TranslatorAppStore?

    init(monitor: Any?, observer: (any NSObjectProtocol)?, store: TranslatorAppStore?) {
        self.monitor = monitor
        self.observer = observer
        self.store = store
    }

    /// Must run on the main thread.
    func tearDown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        guard monitor != nil else { return }
        MainActor.assumeIsolated {
            store?.isRecordingShortcut = false
        }
    }
}
