import SwiftUI
import TranslatorTypeContracts

/// Root of the `Settings` scene.
public struct SettingsRootView: View {
    public let store: TranslatorAppStore

    private enum Tab: Hashable { case general, engine, permissions }

    @State private var selection: Tab = .general

    public init(store: TranslatorAppStore) {
        self.store = store
    }

    public var body: some View {
        TabView(selection: $selection) {
            GeneralSettingsView(store: store)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(Tab.general)

            EngineSettingsView(store: store)
                .tabItem { Label("Engine", systemImage: "cpu") }
                .tag(Tab.engine)

            PermissionsSettingsView(store: store)
                .tabItem {
                    Label("Permissions", systemImage: store.permissionStatus.allGranted ? "lock.shield" : "exclamationmark.shield")
                }
                .tag(Tab.permissions)
        }
        .frame(width: 500)
        .frame(minHeight: 460, idealHeight: 540)
        .onAppear {
            store.refreshPermissions()
            // Land on the tab that needs attention first.
            if !store.permissionStatus.allGranted {
                selection = .permissions
            } else if !store.hasStoredAPIKey {
                selection = .engine
            }
        }
        .onDisappear {
            // Belt-and-braces: never leave Core's trigger suppression on.
            store.isRecordingShortcut = false
        }
    }
}

#Preview("Settings") {
    SettingsRootView(store: .preview())
}
