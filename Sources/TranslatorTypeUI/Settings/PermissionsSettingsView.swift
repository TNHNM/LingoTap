import AppKit
import SwiftUI
import TranslatorTypeContracts

/// Permissions settings tab: Accessibility and Input Monitoring status & actions.
struct PermissionsSettingsView: View {
    let store: TranslatorAppStore

    var body: some View {
        Form {
            Section {
                PermissionRow(
                    title: "Accessibility",
                    systemImage: "accessibility",
                    detail: "Reads the focused text field and pastes the translation in place.",
                    isGranted: store.permissionStatus.accessibilityGranted,
                    request: store.requestAccessibility,
                    openSettings: store.openAccessibilitySettings
                )
                PermissionRow(
                    title: "Input Monitoring",
                    systemImage: "keyboard.badge.eye",
                    detail: "Detects the trigger shortcut and cancels when you keep typing.",
                    isGranted: store.permissionStatus.inputMonitoringGranted,
                    request: store.requestInputMonitoring,
                    openSettings: store.openInputMonitoringSettings
                )
            } header: {
                HStack {
                    Text("Required Permissions")
                    Spacer()
                    if store.permissionStatus.allGranted {
                        StatusBadge(text: "All Set", systemImage: "checkmark.seal.fill", tint: .green)
                    }
                }
            } footer: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("After granting access in System Settings, return here — status refreshes automatically.")
                        Text("macOS caches **Input Monitoring** per launch — after toggling it on, quit and reopen LingoTap for it to take effect.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button {
                        store.refreshPermissions()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                }
            }

            Section {
                Label("Text is only captured when you press the trigger, and password fields are always skipped.", systemImage: "lock.shield")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { store.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            store.refreshPermissions()
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let systemImage: String
    let detail: String
    let isGranted: Bool
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .foregroundStyle(isGranted ? Color.green : Color.orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if isGranted {
                    StatusBadge(text: "Granted", systemImage: "checkmark.circle.fill", tint: .green)
                } else {
                    StatusBadge(text: "Missing", systemImage: "exclamationmark.circle.fill", tint: .orange)
                }
            }

            if !isGranted {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Request Access", action: request)
                        .controlSize(.small)
                    Button("Open System Settings", action: openSettings)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview("Permissions") {
    PermissionsSettingsView(
        store: .preview(permissionStatus: PermissionStatus(accessibilityGranted: true, inputMonitoringGranted: false))
    )
    .frame(width: 500, height: 420)
}
