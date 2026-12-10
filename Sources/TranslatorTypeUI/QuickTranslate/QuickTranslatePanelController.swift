import AppKit
import SwiftUI
import TranslatorTypeContracts

/// Presents the terminal Quick Translate Bar: a Spotlight-style floating input that accepts
/// keyboard focus (incl. CJK IME), reports submit / cancel / language changes to Core, and
/// mirrors Core-driven phases (`editing` → `translating` → dismissed / `error`).
@MainActor
public final class QuickTranslatePanelController: QuickTranslatePresenting {
    public var onSubmit: (@MainActor (UUID, String) -> Void)?
    public var onCancel: (@MainActor (UUID, QuickTranslateDismissReason) -> Void)?
    public var onSelectTargetLanguage: (@MainActor (TargetLanguage) -> Void)?

    private let model = QuickTranslateViewModel()
    private let windowDelegate = QuickTranslatePanelDelegate()
    private var panel: QuickTranslatePanel?
    private var hostingView: NSHostingView<QuickTranslateBarView>?

    private var session: QuickTranslateSession?
    /// Incremented on every present/dismiss so any in-flight asynchronous work can detect that
    /// the bar it was scheduled for has since been replaced or dismissed.
    private var generation: UInt = 0
    private var isShown = false
    /// Set while `dismiss(sessionID:)` (or an internal close) is hiding the panel, so the
    /// resulting key-window loss is never reported as `.resignedFocus`.
    private var isProgrammaticallyDismissing = false
    /// Set while the controller itself repositions the panel (`present` / `applyContentHeight`), so
    /// the resulting `windowDidMove` is never mistaken for a user drag and never overwrites the
    /// saved position.
    private var isProgrammaticallyPositioning = false
    /// Latest ideal card height reported by SwiftUI.
    private var contentHeight: CGFloat?
    private var resizeScheduled = false

    public init() {
        model.submitHandler = { [weak self] in self?.handleSubmitRequest() }
        model.cancelHandler = { [weak self] in self?.handleCancelRequest() }
        model.languageHandler = { [weak self] language in self?.onSelectTargetLanguage?(language) }
        model.contentHeightHandler = { [weak self] height in self?.contentHeightDidChange(height) }
        windowDelegate.onResignKey = { [weak self] in self?.handleFocusLoss() }
        windowDelegate.onDidMove = { [weak self] origin in self?.handleWindowDidMove(origin) }
    }

    // MARK: QuickTranslatePresenting

    public func present(session: QuickTranslateSession, targetLanguage: TargetLanguage) {
        generation &+= 1
        isProgrammaticallyDismissing = false
        self.session = session

        let (panel, hostingView) = ensurePanel()
        panel.ignoresMouseEvents = false

        model.targetAppName = session.targetAppName
        model.targetLanguage = targetLanguage
        model.phase = .editing
        model.input.setEditable(true)
        model.input.replaceText(session.initialText, selectAll: !session.initialText.isEmpty)

        let size = CGSize(
            width: QuickTranslateLayout.panelWidth,
            height: resolvedPanelHeight(for: hostingView)
        )
        setPanelFrame(initialFrame(size: size, anchorPoint: session.anchorPoint), on: panel)

        let wasVisible = isShown && panel.isVisible
        if !wasVisible {
            panel.alphaValue = 0
        }
        isShown = true

        // `LSUIElement` app: activate so the key panel reliably receives keystrokes and IME input.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        model.input.focus()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = wasVisible ? 0.08 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        invalidateShadowSoon()
    }

    public func updatePhase(_ phase: QuickTranslatePhase, for sessionID: UUID) {
        guard sessionID == session?.id else { return }
        let wasTranslating = model.isTranslating
        model.phase = phase
        let isTranslating = model.isTranslating
        model.input.setEditable(!isTranslating)
        if wasTranslating, !isTranslating {
            // Back to editing / error with the draft preserved: keep typing right away.
            model.input.focus()
        }
    }

    public func updateTargetLanguage(_ targetLanguage: TargetLanguage) {
        model.targetLanguage = targetLanguage
    }

    public func dismiss(sessionID: UUID?) {
        if let sessionID, sessionID != session?.id { return }
        session = nil
        hide()
    }

    // MARK: User actions

    private func handleSubmitRequest() {
        guard let session, !model.isTranslating else { return }
        model.input.commitMarkedText()
        let text = model.input.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Optimistically lock the field to prevent double-submits; Core confirms via `updatePhase`.
        model.phase = .translating(targetLanguage: model.targetLanguage)
        model.input.setEditable(false)
        onSubmit?(session.id, text)
    }

    private func handleCancelRequest() {
        guard let session else { return }
        if model.isTranslating {
            // Cancel the in-flight request only; Core flips back to `.editing`, keeping the draft.
            onCancel?(session.id, .cancelledByUser)
            return
        }
        // Close immediately (Core's follow-up `dismiss` becomes a no-op) and let Core refocus the terminal.
        self.session = nil
        hide()
        onCancel?(session.id, .cancelledByUser)
    }

    private func handleFocusLoss() {
        guard let session, isShown, !isProgrammaticallyDismissing else { return }
        self.session = nil
        hide()
        onCancel?(session.id, .resignedFocus)
    }

    // MARK: Show / Hide

    /// Removes the panel from screen synchronously.
    ///
    /// Core dismisses the bar right before pasting into the target terminal, so the panel must
    /// stop being the key window *immediately*: any asynchronous fade-out would leave the
    /// non-editable `IMETextView` (whose `Cmd+V` `performKeyEquivalent` returns `true`)
    /// swallowing the synthetic paste for the duration of the animation.
    private func hide() {
        guard let panel, isShown else { return }
        isShown = false
        isProgrammaticallyDismissing = true
        generation &+= 1

        model.input.setEditable(false)
        panel.ignoresMouseEvents = true
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        // `orderOut(nil)` synchronously triggers `windowDidResignKey` while the flag above is
        // still set, so that key-window loss is never reported as `.resignedFocus`.
        isProgrammaticallyDismissing = false
        panel.alphaValue = 0
    }

    private func ensurePanel() -> (QuickTranslatePanel, NSHostingView<QuickTranslateBarView>) {
        if let panel, let hostingView {
            return (panel, hostingView)
        }
        let panel = QuickTranslatePanel()
        panel.delegate = windowDelegate
        panel.onCancelOperation = { [weak self] in self?.handleCancelRequest() }

        let hostingView = NSHostingView(rootView: QuickTranslateBarView(model: model))
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]

        // Native AppKit vibrancy + rounded clipping at the root layer so SwiftUI never needs
        // `.clipShape` / `.blendMode` over `IMESafeTextView` (which breaks AppKit text compositing).
        let container = QuickTranslateContainerView(frame: panel.contentRect(forFrameRect: panel.frame))
        hostingView.frame = container.bounds
        container.addSubview(hostingView)
        panel.contentView = container

        self.panel = panel
        self.hostingView = hostingView
        // Build the SwiftUI tree now so the text view exists before the first `present` configures it.
        hostingView.layoutSubtreeIfNeeded()
        return (panel, hostingView)
    }

    // MARK: Sizing & positioning

    /// Resolves the panel's target height without wiping the last measured SwiftUI geometry.
    ///
    /// With `hostingView.sizingOptions = []`, `fittingSize` is `.zero`, and `onGeometryChange`
    /// only fires when the card height actually changes — so clearing `contentHeight` before
    /// `layoutSubtreeIfNeeded()` would collapse the panel to 0–1pt on first and repeated presents.
    private func resolvedPanelHeight(for hostingView: NSHostingView<QuickTranslateBarView>) -> CGFloat {
        hostingView.layoutSubtreeIfNeeded()
        let measured = max(contentHeight ?? 0, hostingView.fittingSize.height)
        return max(ceil(measured), QuickTranslateLayout.minPanelHeight)
    }

    private func contentHeightDidChange(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        contentHeight = height
        guard !resizeScheduled else { return }
        resizeScheduled = true
        // Resize outside SwiftUI's layout pass.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.resizeScheduled = false
            self.applyContentHeight()
        }
    }

    /// Grows / shrinks the panel to the card's height, keeping the bottom edge fixed
    /// (unless that would push the top off-screen).
    private func applyContentHeight() {
        guard let panel, let contentHeight else { return }
        let height = max(ceil(contentHeight), QuickTranslateLayout.minPanelHeight)
        guard abs(panel.frame.height - height) > 0.5 else { return }

        var frame = panel.frame
        frame.size.height = height
        if let screen = panel.screen ?? NSScreen.main {
            let bounds = screen.visibleFrame.insetBy(dx: QuickTranslateLayout.screenMargin, dy: QuickTranslateLayout.screenMargin)
            if frame.maxY > bounds.maxY {
                frame.origin.y = max(bounds.minY, bounds.maxY - height)
            }
        }
        setPanelFrame(frame, on: panel)
        invalidateShadowSoon()
    }

    /// Applies a controller-driven frame change without letting the synchronous `windowDidMove`
    /// notification count as a user drag.
    private func setPanelFrame(_ frame: NSRect, on panel: QuickTranslatePanel) {
        isProgrammaticallyPositioning = true
        defer { isProgrammaticallyPositioning = false }
        panel.setFrame(frame, display: true)
    }

    /// Persists the position of a real user drag (ignored while the bar is hidden or while the
    /// controller itself is positioning the panel).
    private func handleWindowDidMove(_ origin: CGPoint) {
        guard isShown, !isProgrammaticallyPositioning else { return }
        QuickTranslatePositionStore.saveOrigin(origin)
        invalidateShadowSoon()
    }

    /// The last user-dragged position, clamped to a currently attached screen; otherwise the default
    /// placement: horizontally centered on the active screen, centered ~35% up its visible frame.
    private func initialFrame(size: CGSize, anchorPoint: CGPoint?) -> NSRect {
        let roundedSize = CGSize(width: ceil(size.width), height: ceil(size.height))
        guard let savedOrigin = QuickTranslatePositionStore.loadOrigin() else {
            return defaultFrame(size: roundedSize, anchorPoint: anchorPoint)
        }

        let savedRect = NSRect(origin: savedOrigin, size: size)
        let center = CGPoint(x: savedRect.midX, y: savedRect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens
                .filter { intersectionArea(of: $0, with: savedRect) > 0 }
                .max(by: { intersectionArea(of: $0, with: savedRect) < intersectionArea(of: $1, with: savedRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            return NSRect(origin: savedOrigin, size: roundedSize)
        }

        let bounds = visible.insetBy(dx: QuickTranslateLayout.screenMargin, dy: QuickTranslateLayout.screenMargin)
        // Clamp against the ceiling'd size (never smaller than `size`), so rounding can never push
        // any edge outside the margin-inset visible frame.
        var origin = savedOrigin
        origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - roundedSize.width))
        origin.y = min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - roundedSize.height))
        return NSRect(
            origin: CGPoint(x: round(origin.x), y: round(origin.y)),
            size: roundedSize
        )
    }

    /// First-ever open (nothing dragged yet): centered on the screen containing `anchorPoint` (or the
    /// mouse), centered ~35% up its visible frame.
    private func defaultFrame(size: CGSize, anchorPoint: CGPoint?) -> NSRect {
        let point = anchorPoint ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            return NSRect(origin: .zero, size: size)
        }
        let bounds = visible.insetBy(dx: QuickTranslateLayout.screenMargin, dy: QuickTranslateLayout.screenMargin)
        var origin = CGPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + visible.height * QuickTranslateLayout.verticalAnchorFraction - size.height / 2
        )
        origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        origin.y = min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - size.height))
        return NSRect(
            origin: CGPoint(x: round(origin.x), y: round(origin.y)),
            size: size
        )
    }

    private func intersectionArea(of screen: NSScreen, with rect: NSRect) -> CGFloat {
        let intersection = screen.frame.intersection(rect)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { return 0 }
        return intersection.width * intersection.height
    }

    private func invalidateShadowSoon() {
        Task { @MainActor [weak self] in
            self?.panel?.invalidateShadow()
        }
    }
}

/// Root `NSVisualEffectView` container that provides native macOS popover vibrancy and AppKit-level
/// rounded corner clipping without wrapping the embedded `NSTextView` in a SwiftUI clip mask.
@MainActor
private final class QuickTranslateContainerView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        applyCornerMask()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        applyCornerMask()
    }

    private func applyCornerMask() {
        layer?.cornerRadius = QuickTranslateLayout.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
}

/// Persists the Quick Translate Bar's last user-dragged position in `UserDefaults`.
///
/// The stored point is the panel's bottom-left Cocoa screen origin (`window.frame.origin`), which
/// matches the bottom-edge anchoring used by `applyContentHeight()`.
@MainActor
enum QuickTranslatePositionStore {
    private static let originKey = "com.translatortype.quickTranslatePanelOrigin"

    /// The saved origin, or `nil` when nothing valid has been stored yet (first-ever open).
    static func loadOrigin() -> CGPoint? {
        guard let stored = UserDefaults.standard.dictionary(forKey: originKey),
              let x = (stored["x"] as? NSNumber)?.doubleValue,
              let y = (stored["y"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite
        else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func saveOrigin(_ origin: CGPoint) {
        guard origin.x.isFinite, origin.y.isFinite else { return }
        UserDefaults.standard.set(["x": Double(origin.x), "y": Double(origin.y)], forKey: originKey)
    }
}

/// Forwards key-window loss and user drags from the panel without making the public controller an
/// `NSObject`.
@MainActor
final class QuickTranslatePanelDelegate: NSObject, NSWindowDelegate {
    var onResignKey: (@MainActor () -> Void)?
    var onDidMove: (@MainActor (CGPoint) -> Void)?

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        onDidMove?(window.frame.origin)
    }
}
