import AppKit

/// Borderless floating panel for the terminal Quick Translate Bar.
///
/// Unlike the status HUD, this panel **can become key** so the user can type (including
/// CJK IME composition) immediately. It never becomes main, so it does not disturb the
/// app's window ordering, and it floats above full-screen terminal spaces.
final class QuickTranslatePanel: NSPanel {
    /// Invoked when `Esc` / `Cmd+.` reaches the panel without being handled by the text view
    /// (e.g. when focus sits on the language menu button).
    var onCancelOperation: (@MainActor () -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: QuickTranslateLayout.panelWidth, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        // Above regular and floating terminal windows (incl. "always on top" terminals).
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        worksWhenModal = true
        // The floating bar is draggable by its card background; the text input explicitly opts out
        // via `mouseDownCanMoveWindow` (see `IMETextView` / `IMEInputScrollView`).
        // On macOS 15+ `NSHostingView` swallows mouse-downs before AppKit's background drag can
        // see them, so the non-interactive chrome overlays `WindowDragHandle`, which calls
        // `window.performDrag(with:)` directly. `isMovable` must stay `true` for that to work.
        isMovable = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        // `.canJoinAllSpaces` and `.moveToActiveSpace` are mutually exclusive in AppKit;
        // joining all spaces already guarantees the bar appears on the active (incl. full-screen) space.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        // Defense in depth: never close the bar while an IME composition is active.
        if (firstResponder as? NSTextView)?.hasMarkedText() == true { return }
        onCancelOperation?()
    }
}

/// Shared geometry for the Quick Translate Bar.
enum QuickTranslateLayout {
    static let panelWidth: CGFloat = 520
    /// Safe lower bound so the panel can never collapse if SwiftUI has not yet reported geometry.
    static let minPanelHeight: CGFloat = 110
    static let cornerRadius: CGFloat = 16
    static let horizontalPadding: CGFloat = 14
    static let submitButtonSize: CGFloat = 30
    static let inputSpacing: CGFloat = 10

    /// Framed, opaque input well that hosts the text view.
    static let inputWellCornerRadius: CGFloat = 10
    static let inputWellHorizontalPadding: CGFloat = 10
    static let inputWellVerticalPadding: CGFloat = 4
    static let inputWellBorderWidth: CGFloat = 1.5

    /// Outer rim of the floating card.
    static let cardBorderWidth: CGFloat = 1.5

    /// Width available to the text view inside the input well.
    static let inputWidth: CGFloat = panelWidth - horizontalPadding * 2 - submitButtonSize - inputSpacing
        - inputWellHorizontalPadding * 2

    static let inputFontSize: CGFloat = 16
    static let inputVerticalInset: CGFloat = 4
    static let minVisibleLines: CGFloat = 1
    static let maxVisibleLines: CGFloat = 5

    /// Distance kept between the bar and the screen's visible frame edges.
    static let screenMargin: CGFloat = 16
    /// Vertical position of the bar's initial center, as a fraction of the visible frame height from the bottom.
    static let verticalAnchorFraction: CGFloat = 0.35
}
