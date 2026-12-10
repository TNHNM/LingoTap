import AppKit
import SwiftUI
import TranslatorTypeContracts

/// Presents the floating translation status HUD near the caret (or mouse cursor)
/// without ever activating the app or taking keyboard focus.
@MainActor
public final class FloatingStatusHUDController: FloatingHUDPresenting {
    private var panel: HUDPanel?
    private var hostingView: NSHostingView<HUDCapsuleView>?
    /// Incremented on every update so stale fade-out completions never hide a newer HUD.
    private var generation: UInt = 0
    private var isShown = false

    /// Gap between the anchor (caret) and the capsule.
    private let anchorGap: CGFloat = 10
    /// Keep the HUD this far from the visible frame edges.
    private let screenMargin: CGFloat = 12

    public init() {}

    public func update(state: HUDDisplayState, anchorPoint: CGPoint?) {
        generation &+= 1
        switch state {
        case .hidden:
            hide()
        case .translating, .error:
            show(state: state, anchorPoint: anchorPoint)
        }
    }

    // MARK: Show / Hide

    private func show(state: HUDDisplayState, anchorPoint: CGPoint?) {
        let (panel, hostingView) = ensurePanel()

        hostingView.rootView = HUDCapsuleView(state: state)
        hostingView.layoutSubtreeIfNeeded()
        let size = hostingView.fittingSize

        // Keep position stable when only the state changes (e.g. translating -> error)
        // and no new anchor was supplied.
        let anchor: CGPoint
        if let anchorPoint {
            anchor = anchorPoint
        } else if isShown, panel.isVisible {
            anchor = CGPoint(x: panel.frame.minX + screenMargin, y: panel.frame.minY - anchorGap)
        } else {
            anchor = NSEvent.mouseLocation
        }
        let frame = frameForHUD(size: size, anchor: anchor, isCaretAnchor: anchorPoint != nil || isShown)
        panel.setFrame(frame, display: true)
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        panel.invalidateShadow()

        if !isShown || !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            // Cancel any in-flight fade-out and make sure we're fully opaque.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                panel.animator().alphaValue = 1
            }
            panel.orderFrontRegardless()
        }
        isShown = true
    }

    private func hide() {
        guard let panel, isShown else { return }
        isShown = false
        let token = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, !self.isShown else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanel() -> (HUDPanel, NSHostingView<HUDCapsuleView>) {
        if let panel, let hostingView {
            return (panel, hostingView)
        }
        let panel = HUDPanel()
        let hostingView = NSHostingView(rootView: HUDCapsuleView(state: .hidden))
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        let container = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.frame = container.bounds
        container.addSubview(hostingView)
        panel.contentView = container
        self.panel = panel
        self.hostingView = hostingView
        return (panel, hostingView)
    }

    // MARK: Positioning

    /// Places the HUD just above-right of the anchor, flipping below when there's no room,
    /// then clamps it strictly inside the containing screen's visible frame.
    private func frameForHUD(size: CGSize, anchor: CGPoint, isCaretAnchor: Bool) -> NSRect {
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let bounds = (screen?.visibleFrame ?? NSRect(origin: .zero, size: size))
            .insetBy(dx: screenMargin, dy: screenMargin)

        // Caret anchors: sit above the caret, aligned to its left edge.
        // Mouse fallback: sit below-right of the pointer like a tooltip.
        var origin: CGPoint
        if isCaretAnchor {
            origin = CGPoint(x: anchor.x - screenMargin, y: anchor.y + anchorGap)
            if origin.y + size.height > bounds.maxY {
                origin.y = anchor.y - anchorGap - size.height - 18
            }
        } else {
            origin = CGPoint(x: anchor.x + 14, y: anchor.y - 20 - size.height)
            if origin.y < bounds.minY {
                origin.y = anchor.y + anchorGap
            }
        }

        origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
        origin.y = min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - size.height))
        return NSRect(origin: origin, size: size).integral
    }
}
