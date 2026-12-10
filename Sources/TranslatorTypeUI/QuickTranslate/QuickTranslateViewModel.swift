import AppKit
import Observation
import TranslatorTypeContracts

/// Observable view state for the Quick Translate Bar, owned by `QuickTranslatePanelController`.
///
/// The draft text itself lives in the AppKit `NSTextView` (the IME's source of truth); the model
/// only mirrors the derived bits SwiftUI needs (`hasText`, `inputHeight`).
@MainActor
@Observable
final class QuickTranslateViewModel {
    var targetAppName: String?
    var targetLanguage: TargetLanguage
    var phase: QuickTranslatePhase
    var hasText: Bool
    var inputHeight: CGFloat

    /// Imperative bridge to the AppKit text view (focus, text replacement, editability).
    let input = QuickTranslateInputController()

    @ObservationIgnored var submitHandler: (@MainActor () -> Void)?
    @ObservationIgnored var cancelHandler: (@MainActor () -> Void)?
    @ObservationIgnored var languageHandler: (@MainActor (TargetLanguage) -> Void)?
    /// Reports the card's ideal height whenever its layout changes (text growth, error line, …).
    @ObservationIgnored var contentHeightHandler: (@MainActor (CGFloat) -> Void)?

    init(
        targetAppName: String? = nil,
        targetLanguage: TargetLanguage = .english,
        phase: QuickTranslatePhase = .editing,
        hasText: Bool = false
    ) {
        self.targetAppName = targetAppName
        self.targetLanguage = targetLanguage
        self.phase = phase
        self.hasText = hasText
        self.inputHeight = IMEInputMetrics.minHeight
    }

    var isTranslating: Bool {
        if case .translating = phase { return true }
        return false
    }

    var canSubmit: Bool { hasText && !isTranslating }

    var placeholder: String {
        "Type text to translate into \(targetLanguage.englishName)…"
    }

    func submit() { submitHandler?() }
    func cancel() { cancelHandler?() }

    func selectLanguage(_ language: TargetLanguage) {
        guard language != targetLanguage else {
            input.focus()
            return
        }
        targetLanguage = language
        languageHandler?(language)
        input.focus()
    }
}

/// Imperative handle onto the IME-safe text view. Operations issued before the view exists
/// (SwiftUI creates it lazily) are queued and applied as soon as it attaches.
@MainActor
final class QuickTranslateInputController {
    private(set) weak var textView: IMETextView?
    private var pendingText: String?
    private var pendingSelectAll = false
    private var pendingFocus = false
    private var isEditable = true

    var text: String { textView?.string ?? pendingText ?? "" }

    func attach(_ textView: IMETextView) {
        self.textView = textView
        textView.isEditable = isEditable
        textView.applyTextStyle(editable: isEditable)
        if let pendingText {
            self.pendingText = nil
            apply(text: pendingText, selectAll: pendingSelectAll, to: textView)
        }
        if pendingFocus {
            pendingFocus = false
            focus()
        }
    }

    /// Replaces the draft (e.g. with a terminal selection) and resets undo history.
    func replaceText(_ text: String, selectAll: Bool) {
        guard let textView else {
            pendingText = text
            pendingSelectAll = selectAll
            return
        }
        apply(text: text, selectAll: selectAll, to: textView)
    }

    func focus() {
        guard let textView, let window = textView.window else {
            pendingFocus = true
            return
        }
        if window.firstResponder !== textView {
            window.makeFirstResponder(textView)
        }
    }

    func setEditable(_ editable: Bool) {
        isEditable = editable
        textView?.isEditable = editable
        textView?.applyTextStyle(editable: editable)
    }

    /// Commits any in-progress IME composition (used when submitting via the mouse).
    func commitMarkedText() {
        guard let textView, textView.hasMarkedText() else { return }
        textView.unmarkText()
    }

    private func apply(text: String, selectAll: Bool, to textView: IMETextView) {
        if textView.hasMarkedText() {
            textView.unmarkText()
        }
        textView.string = text
        // Assigning `string` can reset typing attributes; re-assert font / color / IME styling.
        textView.applyTextStyle()
        textView.undoManager?.removeAllActions(withTarget: textView)
        if selectAll, !text.isEmpty {
            textView.selectAll(nil)
        } else {
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        textView.scrollToBeginningOfDocument(nil)
        textView.notifyContentChanged()
    }
}
