import Foundation
import Observation

/// Observable state bridge between `TranslatorTypeCore` and `TranslatorTypeUI`.
///
/// - `TranslatorTypeUI` binds directly to `TranslatorAppStore` and can construct
///   standalone previews via `TranslatorAppStore.preview(...)` without importing Core.
/// - `TranslatorTypeCore` attaches a `TranslatorAppControlling` implementation and pushes
///   asynchronous runtime updates back through the `apply*` methods on `@MainActor`.
@Observable
@MainActor
public final class TranslatorAppStore {
    public private(set) var settings: AppSettings
    public private(set) var permissionStatus: PermissionStatus
    public private(set) var runtimeStatus: TranslatorRuntimeStatus
    public private(set) var hudState: HUDDisplayState
    public private(set) var hasStoredAPIKey: Bool

    /// Set to `true` by the shortcut recorder UI so Core pauses global hotkey triggering
    /// while the user presses keys to capture a new custom shortcut.
    public var isRecordingShortcut: Bool = false {
        didSet {
            guard isRecordingShortcut != oldValue else { return }
            controller?.setShortcutRecording(isRecordingShortcut)
        }
    }

    private var controller: (any TranslatorAppControlling)?

    public init(
        settings: AppSettings = .default,
        permissionStatus: PermissionStatus = PermissionStatus(),
        runtimeStatus: TranslatorRuntimeStatus = .idle,
        hudState: HUDDisplayState = .hidden,
        hasStoredAPIKey: Bool = false,
        controller: (any TranslatorAppControlling)? = nil
    ) {
        self.settings = settings
        self.permissionStatus = permissionStatus
        self.runtimeStatus = runtimeStatus
        self.hudState = hudState
        self.hasStoredAPIKey = hasStoredAPIKey
        self.controller = controller
    }

    // MARK: - Computed Helpers

    public var isTranslating: Bool {
        runtimeStatus == .translating
    }

    public var lastErrorMessage: String? {
        if case .error(let message) = runtimeStatus {
            return message
        }
        return nil
    }

    // MARK: - Controller Wiring & Core-to-Store Updates

    public func attachController(_ controller: any TranslatorAppControlling) {
        self.controller = controller
    }

    public func start() {
        controller?.start()
    }

    public func stop() {
        controller?.stop()
    }

    public func applySettings(_ settings: AppSettings) {
        self.settings = settings
    }

    public func applyPermissionStatus(_ status: PermissionStatus) {
        self.permissionStatus = status
    }

    public func applyRuntimeStatus(_ status: TranslatorRuntimeStatus) {
        self.runtimeStatus = status
    }

    public func applyHUDState(_ state: HUDDisplayState) {
        self.hudState = state
    }

    public func applyHasStoredAPIKey(_ hasKey: Bool) {
        self.hasStoredAPIKey = hasKey
    }

    // MARK: - UI Actions

    public func toggleEnabled() {
        setEnabled(!settings.isEnabled)
    }

    public func setEnabled(_ isEnabled: Bool) {
        settings.isEnabled = isEnabled
        if let controller {
            controller.setEnabled(isEnabled)
        } else {
            runtimeStatus = isEnabled
                ? (permissionStatus.allGranted ? .idle : .missingPermissions)
                : .disabled
        }
    }

    public func setTargetLanguage(_ language: TargetLanguage) {
        settings.targetLanguage = language
        controller?.setTargetLanguage(language)
    }

    public func setTranslationMode(_ mode: TranslationMode) {
        settings.translationMode = mode
        controller?.setTranslationMode(mode)
    }

    public func updateTriggerShortcut(_ shortcut: TriggerShortcut) {
        settings.triggerShortcut = shortcut
        controller?.updateTriggerShortcut(shortcut)
    }

    public func updateOpenAIConfig(_ config: OpenAIConfig) {
        settings.openAIConfig = config
        controller?.updateOpenAIConfig(config)
    }

    public func saveAPIKey(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let controller {
            try controller.saveAPIKey(trimmed)
        }
        hasStoredAPIKey = !trimmed.isEmpty
    }

    public func clearAPIKey() throws {
        if let controller {
            try controller.clearAPIKey()
        }
        hasStoredAPIKey = false
    }

    public func refreshPermissions() {
        controller?.refreshPermissions()
    }

    public func requestAccessibility() {
        controller?.requestAccessibility()
    }

    public func requestInputMonitoring() {
        controller?.requestInputMonitoring()
    }

    public func openAccessibilitySettings() {
        controller?.openAccessibilitySettings()
    }

    public func openInputMonitoringSettings() {
        controller?.openInputMonitoringSettings()
    }

    public func cancelActiveTranslation() {
        controller?.cancelActiveTranslation()
    }

    public func testConnection() async -> Result<String, TranslationError> {
        if let controller {
            return await controller.testConnection()
        }
        return hasStoredAPIKey ? .success("Hello (preview)") : .failure(.missingAPIKey)
    }

    public func fetchAvailableModels() async -> Result<[String], TranslationError> {
        guard let controller else {
            return .failure(.replacementFailed("App controller is unavailable."))
        }
        return await controller.fetchAvailableModels()
    }

    // MARK: - SwiftUI Previews

    public static func preview(
        settings: AppSettings = .default,
        permissionStatus: PermissionStatus = PermissionStatus(
            accessibilityGranted: true,
            inputMonitoringGranted: true
        ),
        runtimeStatus: TranslatorRuntimeStatus = .idle,
        hudState: HUDDisplayState = .hidden,
        hasStoredAPIKey: Bool = true,
        availableModels: [String] = ["deepseek-chat", "deepseek-reasoner"]
    ) -> TranslatorAppStore {
        let controller = PreviewController(availableModels: availableModels)
        let store = TranslatorAppStore(
            settings: settings,
            permissionStatus: permissionStatus,
            runtimeStatus: runtimeStatus,
            hudState: hudState,
            hasStoredAPIKey: hasStoredAPIKey,
            controller: controller
        )
        controller.store = store
        return store
    }
}

@MainActor
private final class PreviewController: TranslatorAppControlling {
    weak var store: TranslatorAppStore?
    let availableModels: [String]

    init(availableModels: [String]) {
        self.availableModels = availableModels
    }

    func start() {}
    func stop() {}

    func setEnabled(_ isEnabled: Bool) {
        guard let store else { return }
        store.applyRuntimeStatus(
            isEnabled
                ? (store.permissionStatus.allGranted ? .idle : .missingPermissions)
                : .disabled
        )
    }

    func setTargetLanguage(_ language: TargetLanguage) {}

    func setTranslationMode(_ mode: TranslationMode) {
        guard let store else { return }
        var updated = store.settings
        updated.translationMode = mode
        store.applySettings(updated)
    }
    func updateTriggerShortcut(_ shortcut: TriggerShortcut) {}
    func updateOpenAIConfig(_ config: OpenAIConfig) {}
    func saveAPIKey(_ apiKey: String) throws {}
    func clearAPIKey() throws {}
    func refreshPermissions() {}
    func requestAccessibility() {}
    func requestInputMonitoring() {}
    func openAccessibilitySettings() {}
    func openInputMonitoringSettings() {}
    func setShortcutRecording(_ isRecording: Bool) {}
    func cancelActiveTranslation() {}

    func testConnection() async -> Result<String, TranslationError> {
        store?.hasStoredAPIKey == true ? .success("Hello (preview)") : .failure(.missingAPIKey)
    }

    func fetchAvailableModels() async -> Result<[String], TranslationError> {
        .success(availableModels)
    }
}
