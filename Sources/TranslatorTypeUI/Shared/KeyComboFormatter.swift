import AppKit
import TranslatorTypeContracts

/// Builds human-readable, Apple-ordered (`⌃⌥⇧⌘`) display strings for recorded key combos.
enum KeyComboFormatter {
    /// Modifiers in the canonical macOS menu ordering.
    private static let orderedModifiers: [(mask: UInt64, symbol: String)] = [
        (KeyCombo.controlMask, "⌃"),
        (KeyCombo.optionMask, "⌥"),
        (KeyCombo.shiftMask, "⇧"),
        (KeyCombo.commandMask, "⌘"),
    ]

    /// All modifier glyphs that can prefix a combo display string.
    static let modifierSymbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]

    static func modifierSymbols(for rawValue: UInt64) -> String {
        orderedModifiers
            .filter { rawValue & $0.mask != 0 }
            .map(\.symbol)
            .joined()
    }

    static func displayString(keyCode: UInt16, modifiersRawValue: UInt64, fallbackCharacters: String?) -> String {
        modifierSymbols(for: modifiersRawValue) + keyName(for: keyCode, fallbackCharacters: fallbackCharacters)
    }

    /// Layout-stable names keyed by `kVK_*` virtual key codes.
    static func keyName(for keyCode: UInt16, fallbackCharacters: String?) -> String {
        if let name = specialKeyNames[keyCode] ?? ansiKeyNames[keyCode] {
            return name
        }
        let trimmed = (fallbackCharacters ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Key \(keyCode)" : trimmed.uppercased()
    }

    /// Splits a display string such as `⌃⌥T` into keycap segments: `["⌃", "⌥", "T"]`.
    static func keycapSegments(of displayString: String) -> [String] {
        var segments: [String] = []
        var remainder = Substring(displayString)
        while let first = remainder.first, modifierSymbols.contains(first) {
            segments.append(String(first))
            remainder = remainder.dropFirst()
        }
        if !remainder.isEmpty {
            segments.append(String(remainder))
        }
        return segments
    }

    private static let specialKeyNames: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤",
        117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑", 114: "Help",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18",
        80: "F19", 90: "F20",
    ]

    private static let ansiKeyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
    ]
}
