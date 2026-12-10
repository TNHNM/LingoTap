import CoreGraphics
import Foundation

@MainActor
protocol GlobalShortcutMonitoring: AnyObject {
    var matcher: ShortcutMatcher { get set }
    var onAction: ((ShortcutMatchAction) -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
final class GlobalShortcutMonitor: GlobalShortcutMonitoring {
    var matcher = ShortcutMatcher()
    var onAction: ((ShortcutMatchAction) -> Void)?
    private let registration = TapRegistration()

    func start() {
        registration.install(owner: self)
    }

    func stop() {
        registration.invalidate()
        matcher.reset()
    }

    deinit {
        // Keep the callback context alive until the main run loop has removed the source.
        Task { @MainActor [registration] in registration.invalidate() }
    }
}

@MainActor
private final class TapRegistration {
    private weak var owner: GlobalShortcutMonitor?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    func install(owner: GlobalShortcutMonitor) {
        guard tap == nil else { return }
        self.owner = owner
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: { _, type, event, pointer in
                // This source is installed exclusively on the main run loop.
                MainActor.assumeIsolated {
                    if let pointer {
                        Unmanaged<TapRegistration>.fromOpaque(pointer).takeUnretainedValue()
                            .receive(type, event)
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            owner?.matcher.reset()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard let owner, event.getIntegerValueField(.eventSourceUserData) != AccessibilityTextBridge.syntheticEventUserData
        else { return }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let time = TimeInterval(event.timestamp) / 1_000_000_000
        let flags = event.flags.rawValue
        let input: ShortcutKeyEvent
        switch type {
        case .flagsChanged:
            input = .flagsChanged(keyCode: code, modifiersRawValue: flags, timestamp: time)
        case .keyDown:
            input = .keyDown(keyCode: code, modifiersRawValue: flags,
                             isAutoRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, timestamp: time)
        default: return
        }
        let action = owner.matcher.handle(input)
        if action != .none { owner.onAction?(action) }
    }

    func invalidate() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }
}
