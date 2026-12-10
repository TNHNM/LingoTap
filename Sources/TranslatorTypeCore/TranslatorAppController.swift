import Foundation
import TranslatorTypeContracts

@MainActor
final class TranslatorAppController: TranslatorAppControlling {
    private weak var store: TranslatorAppStore?
    private let settingsStore: any SettingsPersisting
    private let permissions: any PermissionChecking
    private let keychain: any KeychainStoring
    private let monitor: any GlobalShortcutMonitoring
    private let orchestrator: TranslationOrchestrator
    private let providerFactory: ProviderFactory
    private let modelListFetcher: ModelListFetcher
    private var started = false

    init(store: TranslatorAppStore, settingsStore: any SettingsPersisting,
         permissions: any PermissionChecking, keychain: any KeychainStoring,
         monitor: any GlobalShortcutMonitoring, orchestrator: TranslationOrchestrator,
         providerFactory: @escaping ProviderFactory,
         modelListFetcher: @escaping ModelListFetcher = { config, apiKey in
             try await OpenAICompatibleProvider(config: config, apiKey: apiKey).fetchAvailableModels()
         }) {
        self.store = store
        self.settingsStore = settingsStore
        self.permissions = permissions
        self.keychain = keychain
        self.monitor = monitor
        self.orchestrator = orchestrator
        self.providerFactory = providerFactory
        self.modelListFetcher = modelListFetcher
        orchestrator.activeStateChanged = { [weak monitor] active in monitor?.matcher.isTranslationActive = active }
        monitor.onAction = { [weak orchestrator] action in
            switch action {
            case .trigger: orchestrator?.startTranslation()
            case .cancel: orchestrator?.cancelActiveTranslation()
            case .none: break
            }
        }
    }

    func start() {
        guard !started, let store else { return }
        started = true
        let settings = settingsStore.load()
        store.applySettings(settings)
        monitor.matcher.triggerShortcut = settings.triggerShortcut
        monitor.matcher.isEnabled = settings.isEnabled
        monitor.matcher.isRecordingShortcut = store.isRecordingShortcut
        store.applyHasStoredAPIKey((try? keychain.requiredAPIKey()) != nil)
        refreshPermissions()
    }

    func stop() {
        started = false
        monitor.stop()
        orchestrator.stop()
    }

    private func persist(_ update: (inout AppSettings) -> Void) {
        guard let store else { return }
        var settings = store.settings
        update(&settings)
        store.applySettings(settings)
        settingsStore.save(settings)
    }

    func setEnabled(_ isEnabled: Bool) {
        persist { $0.isEnabled = isEnabled }
        monitor.matcher.isEnabled = isEnabled
        if !isEnabled { orchestrator.stop() }
        refreshPermissions()
    }

    func setTargetLanguage(_ language: TargetLanguage) {
        persist { $0.targetLanguage = language }
        orchestrator.syncQuickTranslateTargetLanguage(language)
    }
    func setTranslationMode(_ mode: TranslationMode) {
        persist { $0.translationMode = mode }
    }
    func updateTriggerShortcut(_ shortcut: TriggerShortcut) {
        persist { $0.triggerShortcut = shortcut }
        monitor.matcher.triggerShortcut = shortcut
    }
    func updateOpenAIConfig(_ config: OpenAIConfig) { persist { $0.openAIConfig = config } }

    func saveAPIKey(_ apiKey: String) throws {
        try keychain.saveAPIKey(apiKey, for: OpenAIConfig.keychainAccount)
        store?.applyHasStoredAPIKey(!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    func clearAPIKey() throws {
        try keychain.deleteAPIKey(for: OpenAIConfig.keychainAccount)
        store?.applyHasStoredAPIKey(false)
    }

    func refreshPermissions() {
        guard let store else { return }
        let status = permissions.currentStatus()
        let previous = store.permissionStatus
        store.applyPermissionStatus(status)
        if started && status.inputMonitoringGranted { monitor.start() }
        else { monitor.stop() }
        if !store.settings.isEnabled {
            store.applyRuntimeStatus(.disabled)
        } else if !status.allGranted {
            if previous.allGranted { orchestrator.cancelActiveTranslation() }
            store.applyRuntimeStatus(.missingPermissions)
        } else if store.runtimeStatus == .missingPermissions || store.runtimeStatus == .disabled {
            store.applyRuntimeStatus(.idle)
        }
    }

    func requestAccessibility() {
        permissions.requestAccessibilityPrompt()
        refreshPermissions()
    }
    func requestInputMonitoring() {
        permissions.requestInputMonitoringPrompt()
        refreshPermissions()
    }
    func openAccessibilitySettings() { permissions.openAccessibilitySettings() }
    func openInputMonitoringSettings() { permissions.openInputMonitoringSettings() }
    func setShortcutRecording(_ isRecording: Bool) { monitor.matcher.isRecordingShortcut = isRecording }
    func cancelActiveTranslation() { orchestrator.cancelActiveTranslation() }

    func testConnection() async -> Result<String, TranslationError> {
        guard let settings = store?.settings else { return .failure(.cancelled) }
        do {
            let provider = providerFactory(settings.openAIConfig, try keychain.resolvedAPIKey(for: settings.openAIConfig))
            return .success(try await provider.translate(text: "Hello", to: settings.targetLanguage))
        } catch let error as TranslationError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.networkError(error.localizedDescription))
        }
    }

    func fetchAvailableModels() async -> Result<[String], TranslationError> {
        guard let settings = store?.settings else { return .failure(.cancelled) }
        do {
            let apiKey = try keychain.resolvedAPIKey(for: settings.openAIConfig)
            return .success(try await modelListFetcher(settings.openAIConfig, apiKey))
        } catch let error as TranslationError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.networkError(error.localizedDescription))
        }
    }

}
