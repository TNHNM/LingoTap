import TranslatorTypeContracts

@MainActor
public enum CoreAssembly {
    public static func makeStore(
        hudPresenter: any FloatingHUDPresenting,
        quickTranslatePresenter: (any QuickTranslatePresenting)? = nil
    ) -> TranslatorAppStore {
        let store = TranslatorAppStore()
        let permissions = MacOSPermissionService()
        let keychain = KeychainStore()
        let providerFactory: ProviderFactory = { OpenAICompatibleProvider(config: $0, apiKey: $1) }
        let orchestrator = TranslationOrchestrator(store: store, permissions: permissions, keychain: keychain,
                                                  textBridge: AccessibilityTextBridge(), hudPresenter: hudPresenter,
                                                  quickTranslatePresenter: quickTranslatePresenter, providerFactory: providerFactory)
        let controller = TranslatorAppController(store: store, settingsStore: UserDefaultsSettingsStore(),
                                                permissions: permissions, keychain: keychain, monitor: GlobalShortcutMonitor(),
                                                orchestrator: orchestrator, providerFactory: providerFactory)
        store.attachController(controller)
        controller.start()
        return store
    }
}
