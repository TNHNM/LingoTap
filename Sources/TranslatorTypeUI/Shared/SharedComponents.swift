import AppKit
import SwiftUI
import TranslatorTypeContracts

// MARK: - Keycaps

/// A single crisp keyboard keycap (e.g. `⌥`, `T`, `Space`).
struct KeycapView: View {
    let label: String
    var compact: Bool = false

    var body: some View {
        Text(label)
            .font(.system(size: compact ? 10 : 11, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 4 : 6)
            .frame(minWidth: compact ? 16 : 20, minHeight: compact ? 16 : 20)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 0, y: 0.5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
            )
    }
}

/// Renders a `TriggerShortcut` as a sequence of keycaps (`R⌥ ×2`, `⌃ ⌥ T`).
struct TriggerShortcutKeycaps: View {
    let shortcut: TriggerShortcut
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            switch shortcut {
            case .doubleTapModifier(let choice):
                KeycapView(label: choice.shortSymbol, compact: compact)
                Text("×2")
                    .font(.system(size: compact ? 10 : 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            case .keyCombo(let combo):
                ForEach(Array(KeyComboFormatter.keycapSegments(of: combo.displayString).enumerated()), id: \.offset) { _, segment in
                    KeycapView(label: segment, compact: compact)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.displayString)
    }
}

// MARK: - Status

/// Compact capsule showing a colored dot and a short status label.
struct StatusPill: View {
    let label: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }
}

extension StatusPill {
    init(status: TranslatorRuntimeStatus) {
        self.init(label: status.statusLabel, tint: status.tint)
    }
}

/// Small rounded tag (e.g. language short badge `EN`, `繁中`).
struct BadgeLabel: View {
    let text: String
    var isProminent: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .foregroundStyle(isProminent ? Color.white : Color.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isProminent ? Color.accentColor : Color.primary.opacity(0.08))
            )
    }
}

/// Inline status badge used in Settings (e.g. `Saved in Keychain`, `Granted`).
struct StatusBadge: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.12)))
    }
}

// MARK: - Settings Opening

/// Brings the Settings window to the front from an `LSUIElement` menu bar app.
///
/// A `Button` driving the `openSettings` environment action (the programmatic twin of
/// `SettingsLink`) so activation also runs for keyboard shortcuts and VoiceOver.
struct OpenSettingsLink<Label: View>: View {
    @ViewBuilder let label: () -> Label
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            NSApp.activate()
            openSettings()
            AppActivation.activateForSettings()
        } label: {
            label()
        }
    }
}

@MainActor
enum AppActivation {
    /// Activates the app now and once more after the Settings window has been created,
    /// then orders that window front. Required because accessory (`LSUIElement`) apps are
    /// not automatically activated when SwiftUI opens a window.
    static func activateForSettings() {
        NSApp.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            MainActor.assumeIsolated {
                NSApp.activate()
                NSApp.windows
                    .first { $0.isVisible && $0.canBecomeKey && !($0 is NSPanel) && $0.level == .normal }?
                    .makeKeyAndOrderFront(nil)
            }
        }
    }
}

// MARK: - Hoverable Row Button Style

/// Menu-like button style with a subtle rounded hover highlight.
struct HoverRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRowBody(configuration: configuration)
    }

    private struct HoverRowBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.08 : 0)))
                )
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
        }
    }
}
