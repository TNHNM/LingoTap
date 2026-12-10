import CoreGraphics
import Foundation

// MARK: - Translation Provider

public protocol TranslationProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func translate(text: String, to targetLanguage: TargetLanguage) async throws -> String
    func translate(text: String, to targetLanguage: TargetLanguage, precedingContext: String?) async throws -> String
}

public extension TranslationProvider {
    func translate(text: String, to targetLanguage: TargetLanguage, precedingContext: String?) async throws -> String {
        try await translate(text: text, to: targetLanguage)
    }
}

// MARK: - Keychain Storage

public protocol KeychainStoring: Sendable {
    func loadAPIKey(for account: String) throws -> String?
    func saveAPIKey(_ key: String, for account: String) throws
    func deleteAPIKey(for account: String) throws
}

// MARK: - macOS Permissions

public protocol PermissionChecking: Sendable {
    func currentStatus() -> PermissionStatus
    func requestAccessibilityPrompt()
    func requestInputMonitoringPrompt()
    func openAccessibilitySettings()
    func openInputMonitoringSettings()
}

// MARK: - Floating HUD Presentation

@MainActor
public protocol FloatingHUDPresenting: AnyObject, Sendable {
    /// Updates the floating non-activating HUD pill state and optional screen-space anchor point.
    /// `anchorPoint` uses Cocoa screen coordinates (origin at bottom-left of primary screen) when available;
    /// if `nil`, the presenter positions the HUD near the current mouse cursor or active screen center.
    func update(state: HUDDisplayState, anchorPoint: CGPoint?)
}

// MARK: - Terminal Quick Translate Presentation

@MainActor
public protocol QuickTranslatePresenting: AnyObject, Sendable {
    var onSubmit: (@MainActor (UUID, String) -> Void)? { get set }
    var onCancel: (@MainActor (UUID, QuickTranslateDismissReason) -> Void)? { get set }
    var onSelectTargetLanguage: (@MainActor (TargetLanguage) -> Void)? { get set }

    func present(session: QuickTranslateSession, targetLanguage: TargetLanguage)
    func updatePhase(_ phase: QuickTranslatePhase, for sessionID: UUID)
    func updateTargetLanguage(_ targetLanguage: TargetLanguage)
    func dismiss(sessionID: UUID?)
}

// MARK: - Settings Persistence

public protocol SettingsPersisting: Sendable {
    func load() -> AppSettings
    func save(_ settings: AppSettings)
}

// MARK: - App Controller Delegate

@MainActor
public protocol TranslatorAppControlling: AnyObject {
    func start()
    func stop()
    func setEnabled(_ isEnabled: Bool)
    func setTargetLanguage(_ language: TargetLanguage)
    func setTranslationMode(_ mode: TranslationMode)
    func updateTriggerShortcut(_ shortcut: TriggerShortcut)
    func updateOpenAIConfig(_ config: OpenAIConfig)
    func saveAPIKey(_ apiKey: String) throws
    func clearAPIKey() throws
    func refreshPermissions()
    func requestAccessibility()
    func requestInputMonitoring()
    func openAccessibilitySettings()
    func openInputMonitoringSettings()
    func setShortcutRecording(_ isRecording: Bool)
    func cancelActiveTranslation()
    func testConnection() async -> Result<String, TranslationError>
    func fetchAvailableModels() async -> Result<[String], TranslationError>
}
