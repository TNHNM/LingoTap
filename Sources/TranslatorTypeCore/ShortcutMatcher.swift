import Foundation
import TranslatorTypeContracts

enum ShortcutKeyEvent: Sendable {
    case keyDown(keyCode: UInt16, modifiersRawValue: UInt64, isAutoRepeat: Bool, timestamp: TimeInterval)
    case flagsChanged(keyCode: UInt16, modifiersRawValue: UInt64, timestamp: TimeInterval)
}

enum ShortcutMatchAction: Equatable, Sendable {
    case none, trigger, cancel
}

struct ShortcutMatcher: Sendable {
    var triggerShortcut: TriggerShortcut = .default {
        didSet { if triggerShortcut != oldValue { reset() } }
    }
    var isEnabled = true {
        didSet { if isEnabled != oldValue { reset() } }
    }
    var isRecordingShortcut = false {
        didSet { if isRecordingShortcut != oldValue { reset() } }
    }
    var isTranslationActive = false {
        didSet { if isTranslationActive != oldValue { reset() } }
    }
    var doubleTapWindow: TimeInterval = 0.38
    var maxTapHoldDuration: TimeInterval = 0.28

    private var previousFlags: UInt64 = 0
    private var pressTime: TimeInterval?
    private var firstRelease: TimeInterval?

    mutating func reset() {
        pressTime = nil
        firstRelease = nil
    }

    mutating func handle(_ event: ShortcutKeyEvent) -> ShortcutMatchAction {
        switch event {
        case let .keyDown(code, flags, repeating, _):
            reset()
            previousFlags = flags & KeyCombo.supportedModifiersMask
            if isTranslationActive { return .cancel }
            guard isEnabled, !isRecordingShortcut, !repeating,
                  case let .keyCombo(combo) = triggerShortcut,
                  combo.keyCode == code, combo.modifiersRawValue == previousFlags else { return .none }
            return .trigger

        case let .flagsChanged(code, rawFlags, time):
            let flags = rawFlags & KeyCombo.supportedModifiersMask
            let oldFlags = previousFlags
            previousFlags = flags
            guard isEnabled, !isRecordingShortcut, !isTranslationActive,
                  case let .doubleTapModifier(choice) = triggerShortcut,
                  code == choice.virtualKeyCode else {
                reset()
                return .none
            }

            let mask = choice.modifierFlagMask
            if flags == mask, oldFlags & mask == 0 {
                if let firstRelease, time < firstRelease || time > firstRelease + doubleTapWindow { reset() }
                pressTime = time
            } else if flags == 0, oldFlags & mask != 0, let pressTime,
                      time >= pressTime, time <= pressTime + maxTapHoldDuration {
                self.pressTime = nil
                if firstRelease != nil {
                    reset()
                    return .trigger
                }
                firstRelease = time
            } else {
                reset()
            }
            return .none
        }
    }
}
