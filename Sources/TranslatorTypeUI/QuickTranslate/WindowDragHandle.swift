import AppKit
import SwiftUI

/// Transparent AppKit view that initiates a native window-server drag on mouse-down,
/// bypassing `NSHostingView`'s SwiftUI gesture interception on borderless `NSPanel`s.
final class WindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            super.mouseDown(with: event)
            return
        }
        window.performDrag(with: event)
    }
}

/// SwiftUI bridge for `WindowDragNSView`. Apply via `.overlay(WindowDragHandle())` ONLY on
/// non-interactive chrome (never over text inputs, menus, or buttons).
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragNSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: WindowDragNSView, context: Context) {}
}
