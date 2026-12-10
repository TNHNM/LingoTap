import SwiftUI
import TranslatorTypeContracts

/// General & Trigger settings tab.
struct GeneralSettingsView: View {
    let store: TranslatorAppStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { store.settings.isEnabled },
                    set: { store.setEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable LingoTap")
                        Text("When paused, the trigger shortcut is ignored everywhere.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("Translate to", selection: Binding(
                    get: { store.settings.targetLanguage },
                    set: { store.setTargetLanguage($0) }
                )) {
                    ForEach(TargetLanguage.allCases) { language in
                        Text("\(language.displayName)  ·  \(language.englishName)")
                            .tag(language)
                    }
                }
            }

            Section {
                Picker("Mode", selection: Binding(
                    get: { store.settings.translationMode },
                    set: { store.setTranslationMode($0) }
                )) {
                    ForEach(TranslationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Translation Mode")
                .help(store.settings.translationMode.shortDescription)

                ZStack(alignment: .topLeading) {
                    ForEach(TranslationMode.allCases) { mode in
                        Text(Self.description(for: mode))
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .accessibilityHidden(true)
                    }

                    Text(Self.description(for: store.settings.translationMode))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transaction { $0.animation = nil }
            } header: {
                Text("Translation Mode")
            }

            TriggerShortcutSection(store: store)
        }
        .formStyle(.grouped)
    }

    // MARK: - Translation Mode Description

    /// Description for the currently selected mode only, so it stays concise and reactive.
    private static func description(for mode: TranslationMode) -> String {
        switch mode {
        case .full:
            "Translates all captured text in the input field or selection."
        case .incremental:
            "Preserves leading text already in the target language as read-only context and translates only newly added text."
        }
    }
}

// MARK: - Trigger Shortcut

private enum TriggerMode: String, CaseIterable, Identifiable {
    case doubleTap
    case keyCombo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .doubleTap: "Double-Tap Modifier"
        case .keyCombo: "Key Combo"
        }
    }

    init(_ shortcut: TriggerShortcut) {
        switch shortcut {
        case .doubleTapModifier: self = .doubleTap
        case .keyCombo: self = .keyCombo
        }
    }
}

private struct TriggerShortcutSection: View {
    let store: TranslatorAppStore

    @State private var recorder = ShortcutRecorderModel()
    /// Locally selected mode; may differ from the store while a first combo is being recorded.
    @State private var mode: TriggerMode = .doubleTap
    /// Remembered so toggling modes restores the user's previous choice in each mode.
    @State private var lastModifier: ModifierKeyChoice = .rightOption
    @State private var lastCombo: KeyCombo?

    var body: some View {
        Section {
            Picker("Trigger style", selection: Binding(
                get: { mode },
                set: { switchMode(to: $0) }
            )) {
                ForEach(TriggerMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .doubleTap:
                doubleTapRows
            case .keyCombo:
                keyComboRows
            }
        } header: {
            Text("Trigger Shortcut")
        } footer: {
            Text("Press the trigger in any text field to translate the selection, or the whole field when nothing is selected. Typing any key or pressing Esc cancels an in-flight translation.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: syncFromStore)
        .onChange(of: store.settings.triggerShortcut) { _, _ in
            if !recorder.isRecording { syncFromStore() }
        }
        .onDisappear {
            recorder.stop()
            syncFromStore()
        }
    }

    // MARK: Double-Tap

    @ViewBuilder
    private var doubleTapRows: some View {
        Picker("Modifier key", selection: Binding(
            get: { lastModifier },
            set: { choice in
                lastModifier = choice
                store.updateTriggerShortcut(.doubleTapModifier(choice))
            }
        )) {
            ForEach(ModifierKeyChoice.allCases) { choice in
                Text("\(choice.displayName)  (\(choice.shortSymbol))").tag(choice)
            }
        }

        LabeledContent("Current trigger") {
            TriggerShortcutKeycaps(shortcut: .doubleTapModifier(lastModifier))
        }

        Text("Quickly tap \(lastModifier.displayName) twice. Holding it, or using it with other keys, won’t trigger a translation.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Key Combo

    @ViewBuilder
    private var keyComboRows: some View {
        LabeledContent("Shortcut") {
            HStack(spacing: 8) {
                ShortcutRecorderButton(
                    combo: lastCombo,
                    isRecording: recorder.isRecording,
                    action: toggleRecording
                )
                if recorder.isRecording {
                    Button("Cancel") { recorder.cancel() }
                        .controlSize(.small)
                }
            }
        }

        if let hint = recorder.hint {
            Label(hint, systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if recorder.isRecording {
            Text("Press the new shortcut now, e.g. ⌃⌥T. Press Esc to cancel.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("Use at least one of ⌃ Control, ⌥ Option or ⌘ Command plus a key.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func syncFromStore() {
        let shortcut = store.settings.triggerShortcut
        mode = TriggerMode(shortcut)
        switch shortcut {
        case .doubleTapModifier(let choice):
            lastModifier = choice
        case .keyCombo(let combo):
            lastCombo = combo
        }
    }

    private func switchMode(to newMode: TriggerMode) {
        guard newMode != mode else { return }
        recorder.stop()
        mode = newMode
        switch newMode {
        case .doubleTap:
            store.updateTriggerShortcut(.doubleTapModifier(lastModifier))
        case .keyCombo:
            if let lastCombo {
                store.updateTriggerShortcut(.keyCombo(lastCombo))
            } else {
                // No combo yet: start recording immediately; revert the mode if cancelled.
                beginRecording()
            }
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            recorder.cancel()
        } else {
            beginRecording()
        }
    }

    private func beginRecording() {
        recorder.start(
            store: store,
            onCapture: { combo in
                lastCombo = combo
                mode = .keyCombo
                store.updateTriggerShortcut(.keyCombo(combo))
            },
            onCancel: {
                syncFromStore()
            }
        )
    }
}

/// Recorder "well" showing the current combo as keycaps, or a recording prompt.
private struct ShortcutRecorderButton: View {
    let combo: KeyCombo?
    let isRecording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isRecording {
                    Image(systemName: "record.circle")
                        .foregroundStyle(.red)
                        .symbolEffect(.pulse, options: .repeating)
                    Text("Type shortcut…")
                        .foregroundStyle(.secondary)
                } else if let combo {
                    TriggerShortcutKeycaps(shortcut: .keyCombo(combo), compact: true)
                } else {
                    Text("Click to Record")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
            .frame(minWidth: 130, minHeight: 22)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isRecording ? 1.5 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isRecording ? "Press a key combination, or Esc to cancel" : "Click to record a new shortcut")
    }
}

#Preview("General") {
    GeneralSettingsView(store: .preview())
        .frame(width: 500, height: 520)
}

#Preview("General · Incremental") {
    GeneralSettingsView(
        store: .preview(
            settings: AppSettings(translationMode: .incremental)
        )
    )
    .frame(width: 500, height: 520)
}
