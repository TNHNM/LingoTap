import SwiftUI
import TranslatorTypeContracts
import TranslatorTypeCore
import TranslatorTypeUI

@main
struct TranslatorTypeApp: App {
    @State private var store: TranslatorAppStore
    private let hudController: FloatingStatusHUDController
    private let quickTranslateController: QuickTranslatePanelController

    init() {
        let hud = FloatingStatusHUDController()
        let quickTranslate = QuickTranslatePanelController()
        self.hudController = hud
        self.quickTranslateController = quickTranslate
        self._store = State(
            initialValue: CoreAssembly.makeStore(
                hudPresenter: hud,
                quickTranslatePresenter: quickTranslate
            )
        )
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(store: store)
        } label: {
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsRootView(store: store)
        }
    }
}
