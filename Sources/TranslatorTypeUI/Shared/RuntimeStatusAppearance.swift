import SwiftUI
import TranslatorTypeContracts

/// Single source of truth for how a `TranslatorRuntimeStatus` and `TargetLanguage`
/// are presented across the menu bar and status pills in the UI module.
extension TranslatorRuntimeStatus {
    /// SF Symbol used for the menu bar status item.
    var menuBarSymbolName: String {
        switch self {
        case .idle: "translate"
        case .translating: "translate"
        case .disabled: "translate"
        case .missingPermissions: "exclamationmark.triangle"
        case .error: "exclamationmark.circle.fill"
        }
    }

    /// Fallback SF Symbol if `menuBarSymbolName` is unavailable on the host OS.
    var menuBarFallbackSymbolName: String {
        switch self {
        case .idle: "character.bubble"
        case .translating: "ellipsis.bubble.fill"
        case .disabled: "character.bubble"
        case .missingPermissions: "exclamationmark.triangle"
        case .error: "exclamationmark.circle.fill"
        }
    }

    /// Accent tint used by status pills and indicator dots.
    var tint: Color {
        switch self {
        case .idle: .green
        case .translating: .blue
        case .disabled: .secondary
        case .missingPermissions: .orange
        case .error: .red
        }
    }

    /// Human readable accessibility description for VoiceOver.
    var accessibilityDescription: String {
        switch self {
        case .error(let message): "LingoTap error: \(message)"
        default: "LingoTap, \(statusLabel)"
        }
    }

    /// Human readable accessibility description including the active target language.
    func accessibilityDescription(targetLanguage: TargetLanguage) -> String {
        switch self {
        case .idle:
            "LingoTap, \(statusLabel), target language \(targetLanguage.englishName)"
        case .translating:
            "LingoTap, translating to \(targetLanguage.englishName)"
        case .disabled:
            "LingoTap, \(statusLabel), target language \(targetLanguage.englishName)"
        case .missingPermissions:
            "LingoTap, \(statusLabel), target language \(targetLanguage.englishName)"
        case .error(let message):
            "LingoTap error: \(message) (\(targetLanguage.englishName))"
        }
    }
}

extension TargetLanguage {
    /// Compact 1–2 glyph code rendered beside the menu bar icon (`EN`, `繁`, `简`, `JA`, `KO`, `FR`, `DE`, `ES`).
    var menuBarCode: String {
        switch self {
        case .traditionalChinese: "繁"
        case .simplifiedChinese: "简"
        default: shortBadge
        }
    }

    /// Whether `menuBarCode` is a CJK glyph (used for optical font sizing in the menu bar renderer).
    var usesCJKMenuBarCode: Bool {
        switch self {
        case .traditionalChinese, .simplifiedChinese: true
        default: false
        }
    }
}
