import Foundation
import TranslatorTypeContracts

@MainActor
final class TranslationOrchestrator {
    private weak var store: TranslatorAppStore?
    private let permissions: any PermissionChecking
    private let keychain: any KeychainStoring
    private let textBridge: any TextBridging
    private let hudPresenter: any FloatingHUDPresenting
    private let quickTranslatePresenter: (any QuickTranslatePresenting)?
    private let providerFactory: ProviderFactory
    private let errorHUDDuration: Duration
    var activeStateChanged: ((Bool) -> Void)?

    private enum Trigger: Equatable {
        case inPlace(UUID)
        case quickLaunch(UUID)
    }

    private struct ActiveQuickSession {
        let session: QuickTranslateSession
        let target: any FocusedTextTarget
        var inFlightTask: Task<Void, Never>?
        var activeRequestID: UUID?
    }

    private var activeTrigger: Trigger?
    // Retain cancelled work until a subsequent trigger can await its clipboard cleanup.
    private var triggerTask: Task<Void, Never>?
    private var pasteTask: Task<Void, Never>?
    private var activeQuickSession: ActiveQuickSession?
    private var isSelectingLanguageFromBar = false
    private var context: CapturedTextContext?
    private var dismissal: Task<Void, Never>?

    init(store: TranslatorAppStore, permissions: any PermissionChecking, keychain: any KeychainStoring,
         textBridge: any TextBridging, hudPresenter: any FloatingHUDPresenting,
         quickTranslatePresenter: (any QuickTranslatePresenting)? = nil,
         errorHUDDuration: Duration = .seconds(2.5), providerFactory: @escaping ProviderFactory) {
        self.store = store
        self.permissions = permissions
        self.keychain = keychain
        self.textBridge = textBridge
        self.hudPresenter = hudPresenter
        self.quickTranslatePresenter = quickTranslatePresenter
        self.providerFactory = providerFactory
        self.errorHUDDuration = errorHUDDuration
        quickTranslatePresenter?.onSubmit = { [weak self] id, text in self?.submit(id, text: text) }
        quickTranslatePresenter?.onCancel = { [weak self] id, reason in self?.cancelQuickSession(id, reason: reason) }
        quickTranslatePresenter?.onSelectTargetLanguage = { [weak self] language in
            guard let self, activeQuickSession != nil else { return }
            isSelectingLanguageFromBar = true
            self.store?.setTargetLanguage(language)
            isSelectingLanguageFromBar = false
            syncQuickTranslateTargetLanguage(language)
        }
    }

    @discardableResult
    func startTranslation() -> Task<Void, Never>? {
        guard activeTrigger == nil, activeQuickSession == nil,
              let store, store.settings.isEnabled, !store.isRecordingShortcut else { return nil }
        dismissal?.cancel()
        let settings = store.settings
        let id = UUID()
        let terminalPID = quickTranslatePresenter == nil ? nil : textBridge.frontmostTerminalPID
        let trigger: Trigger = terminalPID == nil ? .inPlace(id) : .quickLaunch(id)
        activeTrigger = trigger
        // An immediately retriggered shortcut must wait for the previous capture/paste to
        // finish its clipboard cleanup before taking another snapshot.
        let previous = triggerTask
        let previousPaste = pasteTask
        let work = Task {
            await previous?.value
            await previousPaste?.value
            if let terminalPID {
                await launchQuickSession(settings, id: id, terminalPID: terminalPID)
            } else {
                await translateInPlace(settings, id: id)
            }
            if activeTrigger == trigger {
                activeTrigger = nil
                triggerTask = nil
                if terminalPID == nil { activeStateChanged?(false) }
            }
        }
        triggerTask = work
        if terminalPID == nil { activeStateChanged?(true) }
        return work
    }

    private func translateInPlace(_ settings: AppSettings, id: UUID) async {
        do {
            try Task.checkCancellation()
            try checkPermissions()
            let fullModeKey = settings.translationMode == .full ? try keychain.requiredAPIKey() : nil
            let captured = try await textBridge.captureFocusedText()
            context = captured
            try Task.checkCancellation()
            let split = incrementalSplit(for: captured.text, settings: settings)
            if split?.isAlreadyInTargetLanguage == true {
                restoreCapture()
                if activeTrigger == .inPlace(id) { finishIdle() }
                return
            }
            let key = try fullModeKey ?? keychain.requiredAPIKey()
            store?.applyRuntimeStatus(.translating)
            show(.translating(targetLanguage: settings.targetLanguage), at: captured.anchorPoint)
            let provider = providerFactory(settings.openAIConfig, key)
            let text = try await translate(captured.text, split: split, to: settings.targetLanguage, using: provider)
            try Task.checkCancellation()
            try await textBridge.replaceText(text, context: captured)
            context = nil
            if activeTrigger == .inPlace(id) { finishIdle() }
        } catch {
            let anchor = context?.anchorPoint
            restoreCapture()
            if isCancellation(error) {
                if activeTrigger == .inPlace(id) { finishIdle() }
                return
            }
            reportError(error, at: anchor)
        }
    }

    private func incrementalSplit(for text: String, settings: AppSettings) -> IncrementalSplitResult? {
        guard settings.translationMode == .incremental else { return nil }
        return IncrementalTextSplitter.split(text, targetLanguage: settings.targetLanguage)
    }

    private func translate(_ text: String, split: IncrementalSplitResult?, to language: TargetLanguage,
                           using provider: any TranslationProvider) async throws -> String {
        guard let split else { return try await provider.translate(text: text, to: language) }
        let translated = try await provider.translate(text: split.segmentToTranslate, to: language,
                                                      precedingContext: split.precedingContext)
        return IncrementalTextSplitter.stitch(preservedPrefix: split.preservedPrefix, precedingContext: split.precedingContext,
                                              translatedSegment: translated, targetLanguage: language)
    }

    private func checkPermissions() throws {
        let status = permissions.currentStatus()
        store?.applyPermissionStatus(status)
        guard status.allGranted else { throw TranslationError.permissionDenied }
    }

    private func launchQuickSession(_ settings: AppSettings, id: UUID, terminalPID: pid_t) async {
        do {
            try Task.checkCancellation()
            try checkPermissions()
            if settings.translationMode == .full { _ = try keychain.resolvedAPIKey(for: settings.openAIConfig) }
            let target = try textBridge.inspectFocusedTarget()
            guard target.pid == terminalPID, !target.allowsSelectAll else {
                throw TranslationError.replacementFailed("Target application changed.")
            }
            let prefill = try await textBridge.captureTerminalSelectionPrefill(from: target)
            try Task.checkCancellation()
            try target.verifyFocusAndSecurity()
            guard let store else { return }
            if store.hudState != .hidden { show(.hidden) }
            let session = QuickTranslateSession(id: id, initialText: prefill, targetAppName: target.appName,
                                                anchorPoint: target.anchorPoint)
            let language = store.settings.targetLanguage
            activeQuickSession = ActiveQuickSession(session: session, target: target)
            activeTrigger = nil
            triggerTask = nil
            quickTranslatePresenter?.present(session: session, targetLanguage: language)
        } catch {
            if !isCancellation(error) { reportError(error, at: nil) }
        }
    }

    func syncQuickTranslateTargetLanguage(_ language: TargetLanguage) {
        guard activeQuickSession != nil, !isSelectingLanguageFromBar else { return }
        quickTranslatePresenter?.updateTargetLanguage(language)
    }

    private func submit(_ id: UUID, text: String) {
        guard let store, let active = activeQuickSession,
              active.session.id == id, active.inFlightTask == nil else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            quickTranslatePresenter?.updatePhase(.error("Enter text to translate"), for: id)
            return
        }
        let settings = store.settings
        let split = incrementalSplit(for: text, settings: settings)
        if split?.isAlreadyInTargetLanguage == true {
            activeQuickSession = nil
            pasteTask = Task { await pasteQuickTranslation(text, into: active) }
            quickTranslatePresenter?.dismiss(sessionID: id)
            return
        }
        let requestID = UUID()
        activeQuickSession?.activeRequestID = requestID
        activeQuickSession?.inFlightTask = Task {
            do {
                try Task.checkCancellation()
                let key = try keychain.resolvedAPIKey(for: settings.openAIConfig)
                let provider = providerFactory(settings.openAIConfig, key)
                let translated = try await translate(text, split: split, to: settings.targetLanguage, using: provider)
                try Task.checkCancellation()
                guard activeQuickSession?.session.id == id, activeQuickSession?.activeRequestID == requestID else { return }
                pasteTask = activeQuickSession?.inFlightTask
                activeQuickSession = nil
                quickTranslatePresenter?.dismiss(sessionID: id)
                await pasteQuickTranslation(translated, into: active)
            } catch {
                guard activeQuickSession?.session.id == id, activeQuickSession?.activeRequestID == requestID else { return }
                activeQuickSession?.inFlightTask = nil
                activeQuickSession?.activeRequestID = nil
                if isCancellation(error) {
                    resetRuntimeStatus()
                    quickTranslatePresenter?.updatePhase(.editing, for: id)
                } else {
                    self.store?.applyRuntimeStatus(.error(error.localizedDescription))
                    quickTranslatePresenter?.updatePhase(.error(error.localizedDescription), for: id)
                }
            }
        }
        store.applyRuntimeStatus(.translating)
        quickTranslatePresenter?.updatePhase(.translating(targetLanguage: settings.targetLanguage), for: id)
    }

    private func pasteQuickTranslation(_ text: String, into active: ActiveQuickSession) async {
        defer { pasteTask = nil }
        do {
            try await textBridge.pasteIntoTarget(text, target: active.target)
            if !Task.isCancelled { resetRuntimeStatus() }
        } catch {
            guard !Task.isCancelled else { return }
            if isCancellation(error) { resetRuntimeStatus() }
            else { reportError(error, at: active.session.anchorPoint, duringPaste: true) }
        }
    }

    private func cancelQuickSession(_ id: UUID, reason: QuickTranslateDismissReason) {
        guard let active = activeQuickSession, active.session.id == id else { return }
        active.inFlightTask?.cancel()
        resetRuntimeStatus()
        if reason == .cancelledByUser, active.inFlightTask != nil {
            activeQuickSession?.inFlightTask = nil
            activeQuickSession?.activeRequestID = nil
            quickTranslatePresenter?.updatePhase(.editing, for: id)
        } else {
            activeQuickSession = nil
            quickTranslatePresenter?.dismiss(sessionID: id)
            if reason == .cancelledByUser { _ = active.target.activate() }
        }
    }

    private func isCancellation(_ error: any Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? TranslationError) == .cancelled
    }

    private func reportError(_ error: any Error, at anchor: CGPoint?, duringPaste: Bool = false) {
        let failure = error as? TranslationError
        let missingPermissions = !duringPaste && failure == .permissionDenied
        store?.applyRuntimeStatus(missingPermissions ? .missingPermissions : .error(error.localizedDescription))
        show(.error(message: failure?.shortHUDMessage ?? error.localizedDescription), at: anchor)
        dismissal = Task { [weak self, errorHUDDuration] in
            do { try await Task.sleep(for: errorHUDDuration) } catch { return }
            self?.show(.hidden)
        }
    }

    func cancelActiveTranslation() {
        guard activeTrigger != nil || activeQuickSession != nil || pasteTask != nil else { return }
        triggerTask?.cancel()
        pasteTask?.cancel()
        if case .inPlace = activeTrigger { activeStateChanged?(false) }
        activeTrigger = nil
        if let id = activeQuickSession?.session.id { cancelQuickSession(id, reason: .resignedFocus) }
        restoreCapture()
        finishIdle()
    }

    func stop() {
        dismissal?.cancel()
        cancelActiveTranslation()
        if store?.hudState != .hidden { show(.hidden) }
    }

    private func restoreCapture() {
        if let context {
            self.context = nil
            textBridge.restoreClipboard(for: context)
        }
    }

    private func resetRuntimeStatus() {
        store?.applyRuntimeStatus(store?.settings.isEnabled == true ? .idle : .disabled)
    }

    private func finishIdle() {
        resetRuntimeStatus()
        show(.hidden)
    }

    private func show(_ state: HUDDisplayState, at anchor: CGPoint? = nil) {
        dismissal?.cancel()
        store?.applyHUDState(state)
        hudPresenter.update(state: state, anchorPoint: anchor)
    }
}
