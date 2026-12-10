import CoreGraphics
import Foundation

// MARK: - Target Language

public enum TargetLanguage: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case english
    case traditionalChinese
    case simplifiedChinese
    case japanese
    case korean
    case french
    case german
    case spanish

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: "English"
        case .traditionalChinese: "繁體中文"
        case .simplifiedChinese: "简体中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .french: "Français"
        case .german: "Deutsch"
        case .spanish: "Español"
        }
    }

    public var englishName: String {
        switch self {
        case .english: "English"
        case .traditionalChinese: "Traditional Chinese"
        case .simplifiedChinese: "Simplified Chinese"
        case .japanese: "Japanese"
        case .korean: "Korean"
        case .french: "French"
        case .german: "German"
        case .spanish: "Spanish"
        }
    }

    public var shortBadge: String {
        switch self {
        case .english: "EN"
        case .traditionalChinese: "繁中"
        case .simplifiedChinese: "简中"
        case .japanese: "JA"
        case .korean: "KO"
        case .french: "FR"
        case .german: "DE"
        case .spanish: "ES"
        }
    }
}

// MARK: - Translation Mode

public enum TranslationMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case full
    case incremental

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .full: "Full"
        case .incremental: "Incremental"
        }
    }

    public var shortDescription: String {
        switch self {
        case .full: "Translate all text"
        case .incremental: "Keep existing target-language prefix; translate only new text"
        }
    }
}

// MARK: - Trigger Shortcut

public enum ModifierKeyChoice: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case rightOption
    case leftOption
    case rightControl
    case leftControl
    case rightCommand
    case leftCommand
    case rightShift
    case leftShift

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option"
        case .leftOption: "Left Option"
        case .rightControl: "Right Control"
        case .leftControl: "Left Control"
        case .rightCommand: "Right Command"
        case .leftCommand: "Left Command"
        case .rightShift: "Right Shift"
        case .leftShift: "Left Shift"
        }
    }

    public var shortSymbol: String {
        switch self {
        case .rightOption: "R⌥"
        case .leftOption: "L⌥"
        case .rightControl: "R⌃"
        case .leftControl: "L⌃"
        case .rightCommand: "R⌘"
        case .leftCommand: "L⌘"
        case .rightShift: "R⇧"
        case .leftShift: "L⇧"
        }
    }

    /// Standard macOS virtual key code (`kVK_*`) for this specific modifier key.
    public var virtualKeyCode: UInt16 {
        switch self {
        case .rightOption: 0x3D   // 61 (kVK_RightOption)
        case .leftOption: 0x3A    // 58 (kVK_Option)
        case .rightControl: 0x3E  // 62 (kVK_RightControl)
        case .leftControl: 0x3B   // 59 (kVK_Control)
        case .rightCommand: 0x36  // 54 (kVK_RightCommand)
        case .leftCommand: 0x37   // 55 (kVK_Command)
        case .rightShift: 0x3C    // 60 (kVK_RightShift)
        case .leftShift: 0x38     // 56 (kVK_Shift)
        }
    }

    /// Device-independent modifier bit mask matching `CGEventFlags` / `NSEvent.ModifierFlags`.
    public var modifierFlagMask: UInt64 {
        switch self {
        case .rightOption, .leftOption: KeyCombo.optionMask
        case .rightControl, .leftControl: KeyCombo.controlMask
        case .rightCommand, .leftCommand: KeyCombo.commandMask
        case .rightShift, .leftShift: KeyCombo.shiftMask
        }
    }
}

public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    /// Device-independent modifier masks shared by both `CGEventFlags` and `NSEvent.ModifierFlags`.
    public static let shiftMask: UInt64 = 1 << 17    // 0x0002_0000
    public static let controlMask: UInt64 = 1 << 18  // 0x0004_0000
    public static let optionMask: UInt64 = 1 << 19   // 0x0008_0000
    public static let commandMask: UInt64 = 1 << 20  // 0x0010_0000
    public static let supportedModifiersMask: UInt64 = shiftMask | controlMask | optionMask | commandMask

    public var keyCode: UInt16
    public var modifiersRawValue: UInt64
    public var displayString: String

    public init(keyCode: UInt16, modifiersRawValue: UInt64, displayString: String) {
        self.keyCode = keyCode
        self.modifiersRawValue = modifiersRawValue & Self.supportedModifiersMask
        self.displayString = displayString
    }
}

public enum TriggerShortcut: Codable, Equatable, Hashable, Sendable {
    case doubleTapModifier(ModifierKeyChoice)
    case keyCombo(KeyCombo)

    public static let `default`: TriggerShortcut = .doubleTapModifier(.rightOption)

    public var displayString: String {
        switch self {
        case .doubleTapModifier(let choice):
            "Double-tap \(choice.displayName)"
        case .keyCombo(let combo):
            combo.displayString
        }
    }

    public var shortDisplayString: String {
        switch self {
        case .doubleTapModifier(let choice):
            "\(choice.shortSymbol) ×2"
        case .keyCombo(let combo):
            combo.displayString
        }
    }
}

// MARK: - Provider & App Settings

public struct OpenAIConfig: Codable, Equatable, Hashable, Sendable {
    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"
    public static let defaultTimeoutSeconds: Double = 15.0
    public static let keychainAccount = "openai-api-key"

    public var baseURL: String
    public var model: String
    public var timeoutSeconds: Double

    public init(
        baseURL: String = OpenAIConfig.defaultBaseURL,
        model: String = OpenAIConfig.defaultModel,
        timeoutSeconds: Double = OpenAIConfig.defaultTimeoutSeconds
    ) {
        self.baseURL = baseURL
        self.model = model
        self.timeoutSeconds = timeoutSeconds
    }
}

public struct AppSettings: Codable, Equatable, Hashable, Sendable {
    public static let `default` = AppSettings()

    public var isEnabled: Bool
    public var targetLanguage: TargetLanguage
    public var triggerShortcut: TriggerShortcut
    public var openAIConfig: OpenAIConfig
    public var translationMode: TranslationMode

    public init(
        isEnabled: Bool = true,
        targetLanguage: TargetLanguage = .english,
        triggerShortcut: TriggerShortcut = .default,
        openAIConfig: OpenAIConfig = OpenAIConfig(),
        translationMode: TranslationMode = .full
    ) {
        self.isEnabled = isEnabled
        self.targetLanguage = targetLanguage
        self.triggerShortcut = triggerShortcut
        self.openAIConfig = openAIConfig
        self.translationMode = translationMode
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case targetLanguage
        case triggerShortcut
        case openAIConfig
        case translationMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        self.targetLanguage = try container.decode(TargetLanguage.self, forKey: .targetLanguage)
        self.triggerShortcut = try container.decode(TriggerShortcut.self, forKey: .triggerShortcut)
        self.openAIConfig = try container.decode(OpenAIConfig.self, forKey: .openAIConfig)
        self.translationMode = try container.decodeIfPresent(TranslationMode.self, forKey: .translationMode) ?? .full
    }
}

// MARK: - Permissions, HUD, Runtime Status & Errors

public struct PermissionStatus: Equatable, Hashable, Sendable {
    public var accessibilityGranted: Bool
    public var inputMonitoringGranted: Bool

    public var allGranted: Bool {
        accessibilityGranted && inputMonitoringGranted
    }

    public init(accessibilityGranted: Bool = false, inputMonitoringGranted: Bool = false) {
        self.accessibilityGranted = accessibilityGranted
        self.inputMonitoringGranted = inputMonitoringGranted
    }
}

public enum HUDDisplayState: Equatable, Hashable, Sendable {
    case hidden
    case translating(targetLanguage: TargetLanguage)
    case error(message: String)
}

// MARK: - Terminal Quick Translate Bar

public enum QuickTranslatePhase: Equatable, Sendable {
    case editing
    case translating(targetLanguage: TargetLanguage)
    case error(String)
}

public struct QuickTranslateSession: Equatable, Sendable {
    public let id: UUID
    public let initialText: String
    public let targetAppName: String?
    public let anchorPoint: CGPoint?

    public init(
        id: UUID = UUID(),
        initialText: String = "",
        targetAppName: String? = nil,
        anchorPoint: CGPoint? = nil
    ) {
        self.id = id
        self.initialText = initialText
        self.targetAppName = targetAppName
        self.anchorPoint = anchorPoint
    }
}

public enum QuickTranslateDismissReason: Equatable, Sendable {
    /// Dismissed explicitly by the user (e.g. pressing Esc while editing); Core should reactivate the original terminal app.
    case cancelledByUser
    /// Dismissed because another window took focus; Core cancels without yanking focus back.
    case resignedFocus
}

public enum TranslationError: Error, LocalizedError, Equatable, Hashable, Sendable {
    case missingAPIKey
    case invalidBaseURL
    case networkError(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse
    case emptyInput
    case secureFieldBlocked
    case cancelled
    case permissionDenied
    case replacementFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "API key is missing. Add your API key in Settings."
        case .invalidBaseURL:
            "The API base URL is invalid."
        case .networkError(let detail):
            "Network error: \(detail)"
        case .httpError(let statusCode, let message):
            if message.isEmpty {
                "API request failed (HTTP \(statusCode))."
            } else {
                "API request failed (HTTP \(statusCode)): \(message)"
            }
        case .invalidResponse:
            "The translation service returned an unexpected response."
        case .emptyInput:
            "No text found to translate."
        case .secureFieldBlocked:
            "Translation is disabled in password fields."
        case .cancelled:
            "Translation cancelled."
        case .permissionDenied:
            "Accessibility and Input Monitoring permissions are required."
        case .replacementFailed(let detail):
            "Could not replace text: \(detail)"
        }
    }

    public var shortHUDMessage: String {
        switch self {
        case .missingAPIKey:
            "Missing API key"
        case .invalidBaseURL:
            "Invalid API URL"
        case .networkError:
            "Network error"
        case .httpError(let statusCode, _):
            "API error (\(statusCode))"
        case .invalidResponse:
            "Invalid response"
        case .emptyInput:
            "No text to translate"
        case .secureFieldBlocked:
            "Password field skipped"
        case .cancelled:
            "Cancelled"
        case .permissionDenied:
            "Permissions required"
        case .replacementFailed:
            "Paste failed"
        }
    }
}

public enum TranslatorRuntimeStatus: Equatable, Hashable, Sendable {
    case idle
    case translating
    case disabled
    case missingPermissions
    case error(String)

    public var statusLabel: String {
        switch self {
        case .idle: "Ready"
        case .translating: "Translating…"
        case .disabled: "Paused"
        case .missingPermissions: "Permissions Needed"
        case .error: "Error"
        }
    }
}
