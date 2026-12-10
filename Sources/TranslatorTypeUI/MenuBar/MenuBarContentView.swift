import AppKit
import SwiftUI
import TranslatorTypeContracts

/// `MenuBarExtra` (window style) popover content.
public struct MenuBarContentView: View {
    public let store: TranslatorAppStore

    /// Fixed popover content width.
    private static let popoverWidth: CGFloat = 296

    /// Last measured intrinsic content height, used to size the hosting popover window.
    @State private var measuredContentHeight: CGFloat = 0

    public init(store: TranslatorAppStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if !store.permissionStatus.allGranted || !store.hasStoredAPIKey || store.lastErrorMessage != nil {
                VStack(spacing: 6) {
                    if !store.permissionStatus.allGranted {
                        PermissionBanner(status: store.permissionStatus)
                    }
                    if !store.hasStoredAPIKey {
                        MissingAPIKeyNotice()
                    }
                    if let message = store.lastErrorMessage {
                        LastErrorRow(message: message)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Divider().padding(.horizontal, 10)

            TargetLanguageGrid(
                selection: store.settings.targetLanguage,
                isEnabled: store.settings.isEnabled,
                onSelect: store.setTargetLanguage
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 10)

            Divider().padding(.horizontal, 10)

            TranslationModeSection(
                selection: store.settings.translationMode,
                isEnabled: store.settings.isEnabled,
                onSelect: store.setTranslationMode
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 10)

            Divider().padding(.horizontal, 10)

            TriggerHintRow(shortcut: store.settings.triggerShortcut)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

            Divider().padding(.horizontal, 10)

            footer
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
        }
        .frame(width: Self.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            guard newHeight.isFinite, newHeight > 0 else { return }
            let rounded = ceil(newHeight)
            guard abs(measuredContentHeight - rounded) > 0.5 else { return }
            measuredContentHeight = rounded
        }
        .background(MenuBarWindowHeightSync(width: Self.popoverWidth, contentHeight: measuredContentHeight))
        .onAppear { store.refreshPermissions() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("LingoTap")
                    .font(.system(size: 13, weight: .semibold))
                StatusPill(status: store.runtimeStatus)
            }
            Spacer(minLength: 8)
            Toggle(
                "Enabled",
                isOn: Binding(
                    get: { store.settings.isEnabled },
                    set: { store.setEnabled($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .help(store.settings.isEnabled ? "Pause LingoTap" : "Resume LingoTap")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 2) {
            OpenSettingsLink {
                Label("Settings…", systemImage: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(HoverRowButtonStyle())
            .keyboardShortcut(",", modifiers: .command)

            Button {
                NSApp.terminate(nil)
            } label: {
                HStack {
                    Spacer(minLength: 0)
                    Label("Quit", systemImage: "power")
                        .font(.system(size: 12))
                }
            }
            .buttonStyle(HoverRowButtonStyle())
            .keyboardShortcut("q", modifiers: .command)
            .frame(width: 84)
        }
    }
}

// MARK: - Hosting Window Height Sync

/// Keeps the hosting `MenuBarExtra` popover window exactly as tall as the content,
/// pinned to its top edge so no blank space appears above or below the content.
private struct MenuBarWindowHeightSync: NSViewRepresentable {
    let width: CGFloat
    let contentHeight: CGFloat

    func makeNSView(context: Context) -> MenuBarWindowHeightSyncView {
        MenuBarWindowHeightSyncView()
    }

    func updateNSView(_ nsView: MenuBarWindowHeightSyncView, context: Context) {
        nsView.targetWidth = width
        nsView.targetHeight = contentHeight
        nsView.scheduleSync()
    }
}

private final class MenuBarWindowHeightSyncView: NSView {
    var targetWidth: CGFloat = 0
    var targetHeight: CGFloat = 0

    private var syncScheduled = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let oldWindow = window {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didBecomeKeyNotification,
                object: oldWindow
            )
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey(_:)),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
            scheduleSync()
        } else {
            NotificationCenter.default.removeObserver(self)
        }
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        scheduleSync()
    }

    func scheduleSync() {
        guard !syncScheduled else { return }
        syncScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.syncScheduled = false
            self.applyWindowHeightIfNeeded()
        }
    }

    private func applyWindowHeightIfNeeded() {
        guard let window,
              window.contentView != nil,
              (!window.styleMask.contains(.titled) || window is NSPanel),
              targetWidth.isFinite, targetWidth > 0,
              targetHeight.isFinite, targetHeight > 0
        else { return }

        let targetContentSize = NSSize(width: targetWidth, height: ceil(targetHeight))
        let newFrameSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: targetContentSize)
        ).size

        guard abs(window.frame.height - newFrameSize.height) > 0.5
            || abs(window.frame.width - newFrameSize.width) > 0.5
        else { return }

        if window.minSize.height > newFrameSize.height || window.minSize.width > newFrameSize.width {
            window.minSize = NSSize(
                width: min(window.minSize.width, newFrameSize.width),
                height: min(window.minSize.height, newFrameSize.height)
            )
        }

        if window.maxSize.height < newFrameSize.height || window.maxSize.width < newFrameSize.width {
            window.maxSize = NSSize(
                width: max(window.maxSize.width, newFrameSize.width),
                height: max(window.maxSize.height, newFrameSize.height)
            )
        }

        var frame = window.frame
        let topY = frame.maxY
        frame.size = newFrameSize
        frame.origin.y = topY - newFrameSize.height
        window.setFrame(frame, display: true)
    }
}

// MARK: - Notices

private struct PermissionBanner: View {
    let status: PermissionStatus

    private var missingList: String {
        var missing: [String] = []
        if !status.accessibilityGranted { missing.append("Accessibility") }
        if !status.inputMonitoringGranted { missing.append("Input Monitoring") }
        return missing.joined(separator: " & ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Permissions needed")
                    .font(.system(size: 12, weight: .semibold))
                Text("Grant \(missingList) so LingoTap can read and replace text.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                OpenSettingsLink {
                    Text("Open Settings")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.5)
        )
    }
}

private struct MissingAPIKeyNotice: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("No API key set")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            OpenSettingsLink {
                Text("Add Key…")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.link)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

private struct LastErrorRow: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(message)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.red.opacity(0.08))
        )
    }
}

// MARK: - Target Language Grid

private struct TargetLanguageGrid: View {
    let selection: TargetLanguage
    let isEnabled: Bool
    let onSelect: (TargetLanguage) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Translate to")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(TargetLanguage.allCases) { language in
                    LanguageCell(
                        language: language,
                        isSelected: language == selection,
                        action: { onSelect(language) }
                    )
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.6)
    }
}

private struct LanguageCell: View {
    let language: TargetLanguage
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(language.displayName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                BadgeLabel(text: language.shortBadge, isProminent: isSelected)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(language.englishName)
        .accessibilityLabel(language.englishName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return Color.accentColor.opacity(0.14) }
        return Color.primary.opacity(isHovering ? 0.08 : 0.035)
    }
}

// MARK: - Translation Mode

private struct TranslationModeSection: View {
    let selection: TranslationMode
    let isEnabled: Bool
    let onSelect: (TranslationMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Translation Mode")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            HStack(spacing: 2) {
                ForEach(TranslationMode.allCases) { mode in
                    TranslationModeSegment(
                        mode: mode,
                        isSelected: mode == selection,
                        action: { onSelect(mode) }
                    )
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .animation(.easeOut(duration: 0.14), value: selection)

            ZStack(alignment: .topLeading) {
                ForEach(TranslationMode.allCases) { mode in
                    Text(mode.shortDescription)
                        .font(.system(size: 11))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .accessibilityHidden(true)
                }

                Text(selection.shortDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .transaction { $0.animation = nil }
        }
        .opacity(isEnabled ? 1 : 0.6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Translation Mode")
        .accessibilityHint(selection.shortDescription)
        .help(selection.shortDescription)
    }
}

private struct TranslationModeSegment: View {
    let mode: TranslationMode
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(mode.displayName)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(mode.shortDescription)
        .accessibilityLabel(mode.displayName)
        .accessibilityHint(mode.shortDescription)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return Color.accentColor.opacity(0.14) }
        return isHovering ? Color.primary.opacity(0.06) : Color.clear
    }
}

// MARK: - Trigger Hint

private struct TriggerHintRow: View {
    let shortcut: TriggerShortcut

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("Trigger")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            TriggerShortcutKeycaps(shortcut: shortcut)
        }
        .help(shortcut.displayString)
    }
}

// MARK: - Previews

#Preview("Ready") {
    MenuBarContentView(store: .preview())
}

#Preview("Incremental Mode") {
    MenuBarContentView(
        store: .preview(
            settings: AppSettings(targetLanguage: .japanese, translationMode: .incremental)
        )
    )
}

#Preview("Needs Setup") {
    MenuBarContentView(
        store: .preview(
            settings: AppSettings(targetLanguage: .japanese),
            permissionStatus: PermissionStatus(accessibilityGranted: true, inputMonitoringGranted: false),
            runtimeStatus: .missingPermissions,
            hasStoredAPIKey: false
        )
    )
}

#Preview("Error · Custom Combo") {
    MenuBarContentView(
        store: .preview(
            settings: AppSettings(
                triggerShortcut: .keyCombo(KeyCombo(keyCode: 17, modifiersRawValue: KeyCombo.controlMask | KeyCombo.optionMask, displayString: "⌃⌥T"))
            ),
            runtimeStatus: .error("API request failed (HTTP 401): Invalid API key")
        )
    )
}
