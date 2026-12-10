import AppKit
import SwiftUI
import TranslatorTypeContracts

// MARK: - Metrics

/// Line metrics for the auto-growing input (1 line → 5 lines, then scrolls).
@MainActor
enum IMEInputMetrics {
    static var font: NSFont { .systemFont(ofSize: QuickTranslateLayout.inputFontSize) }

    static var lineHeight: CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: font))
    }

    static var minHeight: CGFloat {
        lineHeight * QuickTranslateLayout.minVisibleLines + QuickTranslateLayout.inputVerticalInset * 2
    }

    static var maxHeight: CGFloat {
        lineHeight * QuickTranslateLayout.maxVisibleLines + QuickTranslateLayout.inputVerticalInset * 2
    }

    /// Visible height for the current content, clamped to `minHeight...maxHeight`.
    static func height(for textView: NSTextView) -> CGFloat {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
            return minHeight
        }
        layoutManager.ensureLayout(for: container)
        let used = max(layoutManager.usedRect(for: container).height, lineHeight)
        let content = ceil(used + textView.textContainerInset.height * 2)
        return min(max(content, minHeight), maxHeight)
    }
}

// MARK: - IME-safe NSTextView

/// Multiline `NSTextView` with terminal-friendly key handling that never fights the input method.
///
/// - While the IME has marked text (CJK composition / candidate selection), **every** key goes
///   straight to `super` so `Return` confirms a candidate and `Esc` cancels the composition.
/// - Otherwise: `Return` / keypad `Enter` submits, `Shift+Return` inserts a newline, `Esc` cancels.
final class IMETextView: NSTextView {
    var onSubmit: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?
    /// Called after any content change, including IME marked-text updates and programmatic replacement.
    var onContentChange: (@MainActor () -> Void)?
    /// Called when the text view's width changes (re-wrap → height may change).
    var onWidthChange: (@MainActor () -> Void)?

    var placeholder: String = "" {
        didSet {
            if placeholder != oldValue { needsDisplay = true }
        }
    }

    private enum KeyCode {
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let escape: UInt16 = 53
    }

    // MARK: Mouse

    /// Clicking / dragging inside the input ALWAYS edits or selects text: never drags the panel.
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        // IME is composing: let it handle Enter/Esc/arrows/everything.
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case KeyCode.returnKey, KeyCode.keypadEnter:
            if modifiers.contains(.shift), modifiers.isDisjoint(with: [.command, .control]) {
                if isEditable {
                    insertNewlineIgnoringFieldEditor(nil)
                }
                return
            }
            if modifiers.isDisjoint(with: [.command, .option, .control, .shift]) {
                onSubmit?()
                return
            }
        case KeyCode.escape:
            if modifiers.isDisjoint(with: [.command, .option, .control, .shift]) {
                onCancel?()
                return
            }
        default:
            break
        }

        // Read-only while translating: swallow typing silently instead of beeping.
        if !isEditable, !modifiers.contains(.command) {
            return
        }
        super.keyDown(with: event)
    }

    /// Standard editing shortcuts work even though an `LSUIElement` app has no visible Edit menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self, !hasMarkedText() else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.command), modifiers.isDisjoint(with: [.control, .option]) else {
            return super.performKeyEquivalent(with: event)
        }
        let isShifted = modifiers.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a" where !isShifted:
            selectAll(nil)
        case "c" where !isShifted:
            copy(nil)
        case "x" where !isShifted:
            guard isEditable else { return true }
            cut(nil)
        case "v" where !isShifted:
            guard isEditable else { return true }
            pasteAsPlainText(nil)
        case "z":
            guard isEditable else { return true }
            if isShifted {
                undoManager?.redo()
            } else {
                undoManager?.undo()
            }
        default:
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        // `Cmd+.` (and any IME-routed cancel). While composing, cancel the composition locally and
        // never forward up the responder chain (the panel would close the whole bar).
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            if hasMarkedText() {
                unmarkText()
            }
            return
        }
        onCancel?()
    }

    // MARK: Content change tracking

    override func didChangeText() {
        super.didChangeText()
        notifyContentChanged()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        notifyContentChanged()
    }

    override func unmarkText() {
        super.unmarkText()
        notifyContentChanged()
    }

    func notifyContentChanged() {
        needsDisplay = true
        onContentChange?()
    }

    // MARK: Text styling

    /// Re-asserts every attribute that controls how typed / composing / selected text is drawn.
    ///
    /// `textColor` alone only recolors existing characters; on an empty view the *next* typed
    /// characters use `typingAttributes`, so both must always be set together. Colors are dynamic
    /// system colors resolved against the current appearance (Light / Dark).
    func applyTextStyle(editable: Bool? = nil) {
        let isEditableNow = editable ?? isEditable
        let font = IMEInputMetrics.font
        let color: NSColor = isEditableNow ? .labelColor : .secondaryLabelColor

        if !hasMarkedText() {
            self.font = font
            textColor = color
            if let storage = textStorage, storage.length > 0 {
                storage.addAttributes(
                    [.font: font, .foregroundColor: color],
                    range: NSRange(location: 0, length: storage.length)
                )
            }
        }
        typingAttributes = [.font: font, .foregroundColor: color]

        drawsBackground = true
        backgroundColor = .textBackgroundColor
        insertionPointColor = .controlAccentColor
        selectedTextAttributes = [
            .backgroundColor: NSColor.selectedTextBackgroundColor,
            .foregroundColor: NSColor.selectedTextColor,
        ]
        markedTextAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.14),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: NSColor.controlAccentColor,
        ]
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTextStyle()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        if abs(oldWidth - newSize.width) > 0.5 {
            onWidthChange?()
        }
    }

    // MARK: Placeholder

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !placeholder.isEmpty else { return }
        let padding = textContainer?.lineFragmentPadding ?? 0
        let origin = textContainerOrigin
        let rect = NSRect(
            x: origin.x + padding,
            y: origin.y,
            width: max(0, bounds.width - origin.x * 2 - padding * 2),
            height: IMEInputMetrics.lineHeight
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font ?? IMEInputMetrics.font,
                .foregroundColor: NSColor.placeholderTextColor,
                .paragraphStyle: paragraph,
            ]
        )
        .draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

// MARK: - SwiftUI wrapper

/// Opaque scroll view that keeps its `NSTextView` document sized to the visible width at all
/// times, so the text view can never collapse to a zero-width / zero-height (invisible) frame.
final class IMEInputScrollView: NSScrollView {
    /// Clicking / dragging inside the scroll view (or its padding) NEVER drags the panel either,
    /// so text selection and scroll gestures always win over window dragging.
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        syncDocumentSize()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        backgroundColor = .textBackgroundColor
        contentView.backgroundColor = .textBackgroundColor
    }

    func syncDocumentSize() {
        guard let textView = documentView as? NSTextView else { return }
        let rawWidth = contentSize.width > 1 ? contentSize.width : bounds.width
        let width = rawWidth > 1 ? rawWidth : QuickTranslateLayout.inputWidth
        let minHeight = IMEInputMetrics.minHeight
        if abs(textView.frame.width - width) > 0.5 || textView.frame.height < minHeight {
            textView.setFrameSize(NSSize(width: width, height: max(textView.frame.height, minHeight)))
        }
        textView.minSize = NSSize(width: width, height: minHeight)
        let containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        if textView.textContainer?.containerSize != containerSize {
            textView.textContainer?.containerSize = containerSize
        }
    }
}

/// SwiftUI bridge for `IMETextView`, embedded in an opaque overlay-scroller `NSScrollView`.
struct IMESafeTextView: NSViewRepresentable {
    let model: QuickTranslateViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> IMEInputScrollView {
        let textView = Self.makeTextView()
        let coordinator = context.coordinator
        coordinator.textView = textView

        textView.onSubmit = { [weak coordinator] in coordinator?.model.submit() }
        textView.onCancel = { [weak coordinator] in coordinator?.model.cancel() }
        textView.placeholder = model.placeholder

        let scrollView = IMEInputScrollView(
            frame: NSRect(x: 0, y: 0, width: QuickTranslateLayout.inputWidth, height: IMEInputMetrics.minHeight)
        )
        // Opaque input surface: typed text contrast never depends on what is behind the panel.
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.contentView.drawsBackground = true
        scrollView.contentView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.documentView = textView
        scrollView.syncDocumentSize()

        // Attach first (may apply queued text), then wire change callbacks. The initial model sync is
        // deferred so observable state is never mutated during the SwiftUI update pass.
        model.input.attach(textView)
        textView.onContentChange = { [weak coordinator] in coordinator?.refresh() }
        textView.onWidthChange = { [weak coordinator] in coordinator?.scheduleRefresh() }
        coordinator.scheduleRefresh()
        return scrollView
    }

    func updateNSView(_ scrollView: IMEInputScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        textView.placeholder = model.placeholder
        let editable = !model.isTranslating
        if textView.isEditable != editable {
            model.input.setEditable(editable)
        }
        scrollView.syncDocumentSize()
    }

    private static func makeTextView() -> IMETextView {
        // Explicit TextKit 1 stack: deterministic `usedRect` measurement for auto-growing height.
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(
            containerSize: NSSize(width: QuickTranslateLayout.inputWidth, height: .greatestFiniteMagnitude)
        )
        container.widthTracksTextView = true
        container.lineFragmentPadding = 2
        layoutManager.addTextContainer(container)

        let textView = IMETextView(
            frame: NSRect(x: 0, y: 0, width: QuickTranslateLayout.inputWidth, height: IMEInputMetrics.minHeight),
            textContainer: container
        )
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.applyTextStyle(editable: true)
        textView.textContainerInset = NSSize(width: 0, height: QuickTranslateLayout.inputVerticalInset)

        // Never corrupt CLI arguments / code: no smart quotes, dashes, replacements or autocorrect.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false

        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: QuickTranslateLayout.inputWidth, height: IMEInputMetrics.minHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        textView.setAccessibilityLabel("Text to translate")
        return textView
    }

    @MainActor
    final class Coordinator {
        let model: QuickTranslateViewModel
        weak var textView: IMETextView?
        private var refreshScheduled = false

        init(model: QuickTranslateViewModel) {
            self.model = model
        }

        /// Mirrors derived state (non-empty, visible height) into the observable model.
        func refresh() {
            guard let textView else { return }
            let hasText = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if model.hasText != hasText {
                model.hasText = hasText
            }
            let height = IMEInputMetrics.height(for: textView)
            if abs(model.inputHeight - height) > 0.5 {
                model.inputHeight = height
            }
        }

        /// Refresh outside of the current layout / SwiftUI update pass.
        func scheduleRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.refresh()
            }
        }
    }
}
