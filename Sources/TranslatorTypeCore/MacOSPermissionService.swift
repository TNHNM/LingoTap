import AppKit
import ApplicationServices
import TranslatorTypeContracts

struct MacOSPermissionService: PermissionChecking {
    func currentStatus() -> PermissionStatus {
        PermissionStatus(accessibilityGranted: AXIsProcessTrusted(), inputMonitoringGranted: CGPreflightListenEventAccess())
    }
    func requestAccessibilityPrompt() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
    func requestInputMonitoringPrompt() { _ = CGRequestListenEventAccess() }
    func openAccessibilitySettings() { openPrivacyPane("Privacy_Accessibility") }
    func openInputMonitoringSettings() { openPrivacyPane("Privacy_ListenEvent") }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
