import SwiftUI
import TranslatorTypeContracts

/// Menu bar status item rendering a crisp Retina template icon combining a
/// minimalist translate glyph with the active target language code and runtime status.
public struct MenuBarLabelView: View {
    public let store: TranslatorAppStore

    public init(store: TranslatorAppStore) {
        self.store = store
    }

    public var body: some View {
        let status = store.runtimeStatus
        let targetLanguage = store.settings.targetLanguage
        let accessibilityText = status.accessibilityDescription(targetLanguage: targetLanguage)

        Image(
            nsImage: MenuBarIconRenderer.templateImage(
                status: status,
                targetLanguage: targetLanguage
            )
        )
        .accessibilityLabel(accessibilityText)
        .help(accessibilityText)
    }
}

#Preview("Menu Bar Labels") {
    VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 18) {
            MenuBarLabelView(store: .preview(settings: AppSettings(targetLanguage: .english)))
            MenuBarLabelView(store: .preview(settings: AppSettings(targetLanguage: .traditionalChinese)))
            MenuBarLabelView(store: .preview(settings: AppSettings(targetLanguage: .simplifiedChinese)))
            MenuBarLabelView(store: .preview(settings: AppSettings(targetLanguage: .japanese)))
        }
        HStack(spacing: 18) {
            MenuBarLabelView(store: .preview(runtimeStatus: .translating))
            MenuBarLabelView(store: .preview(runtimeStatus: .disabled))
            MenuBarLabelView(store: .preview(runtimeStatus: .missingPermissions))
            MenuBarLabelView(store: .preview(runtimeStatus: .error("Network error")))
        }
    }
    .padding()
}
