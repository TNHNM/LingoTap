import Foundation
import TranslatorTypeContracts

// UserDefaults supports concurrent calls. The suite and key are immutable and each operation
// uses a private encoder/decoder and reads or replaces a single Data value.
final class UserDefaultsSettingsStore: SettingsPersisting, @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "TranslatorType.settings") {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    func load() -> AppSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return .default }
        return settings
    }

    func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
