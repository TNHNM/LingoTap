import AppKit
import ApplicationServices
import TranslatorTypeContracts

enum CoordinateConverter {
    static func cocoa(_ point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func cocoa(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(origin: cocoa(CGPoint(x: rect.minX, y: rect.maxY), primaryScreenHeight: primaryScreenHeight),
               size: rect.size)
    }
}

@MainActor
struct AXTextTarget: FocusedTextTarget {
    private static let terminalBundleIdentifiers: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.googlecode.iterm2.nightly",
        "com.mitchellh.ghostty",
        "dev.warp.warp-stable",
        "dev.warp.warp-preview",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "org.tabby",
    ]

    struct FrontmostApplication: Sendable {
        let pid: pid_t
        let bundleIdentifier: String?
        let localizedName: String?

        init(pid: pid_t, bundleIdentifier: String?, localizedName: String? = nil) {
            self.pid = pid
            self.bundleIdentifier = bundleIdentifier
            self.localizedName = localizedName
        }

        @MainActor static var current: Self? {
            NSWorkspace.shared.frontmostApplication.map {
                Self(pid: $0.processIdentifier, bundleIdentifier: $0.bundleIdentifier, localizedName: $0.localizedName)
            }
        }
    }

    private let element: AXUIElement?
    let pid: pid_t
    let bundleIdentifier: String?
    let appName: String?
    let allowsSelectAll: Bool
    private let frontmostApplicationProvider: @MainActor @Sendable () -> FrontmostApplication?
    private let focusedElementProvider: @MainActor @Sendable (pid_t) throws -> AXUIElement?
    private let activateProvider: @MainActor @Sendable (pid_t) -> Bool

    var isFrontmost: Bool { frontmostApplicationProvider()?.pid == pid }
    func activate() -> Bool { activateProvider(pid) }

    private static func copyFocusedElement(from container: AXUIElement) throws -> AXUIElement? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(container, kAXFocusedUIElementAttribute as CFString, &value)
        if status == .apiDisabled { throw TranslationError.permissionDenied }
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private static func queryFocusedElement(pid: pid_t) throws -> AXUIElement? {
        if let systemFocused = try copyFocusedElement(from: AXUIElementCreateSystemWide()) {
            return systemFocused
        }
        return try copyFocusedElement(from: AXUIElementCreateApplication(pid))
    }

    init(
        frontmostApplicationProvider: @escaping @MainActor @Sendable () -> FrontmostApplication? = {
            FrontmostApplication.current
        },
        focusedElementProvider: @escaping @MainActor @Sendable (pid_t) throws -> AXUIElement? = { pid in
            try AXTextTarget.queryFocusedElement(pid: pid)
        },
        activateProvider: @escaping @MainActor @Sendable (pid_t) -> Bool = { pid in
            guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
            NSApp?.yieldActivation(to: app)
            return app.activate()
        }
    ) throws {
        guard let application = frontmostApplicationProvider(), application.pid > 0 else {
            throw TranslationError.replacementFailed("Could not identify the target application.")
        }
        pid = application.pid
        bundleIdentifier = application.bundleIdentifier
        appName = application.localizedName
        allowsSelectAll = !Self.isTerminalBundleIdentifier(application.bundleIdentifier)
        self.frontmostApplicationProvider = frontmostApplicationProvider
        self.focusedElementProvider = focusedElementProvider
        self.activateProvider = activateProvider
        element = try focusedElementProvider(application.pid)
    }

    private func attribute(_ name: String) -> CFTypeRef? {
        guard let element else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    func verifyFocusAndSecurity() throws {
        guard isFrontmost else {
            throw TranslationError.replacementFailed("Target application changed.")
        }
        guard let currentElement = try focusedElementProvider(pid) ?? element else {
            return
        }

        var roleValue: CFTypeRef?
        let roleStatus = AXUIElementCopyAttributeValue(currentElement, kAXRoleAttribute as CFString, &roleValue)
        if roleStatus == .apiDisabled { throw TranslationError.permissionDenied }

        var subroleValue: CFTypeRef?
        let subroleStatus = AXUIElementCopyAttributeValue(currentElement, kAXSubroleAttribute as CFString, &subroleValue)
        if subroleStatus == .apiDisabled { throw TranslationError.permissionDenied }

        let role = roleStatus == .success ? (roleValue as? String) : nil
        let subrole = subroleStatus == .success ? (subroleValue as? String) : nil
        if Self.isSecure(role: role, subrole: subrole) {
            throw TranslationError.secureFieldBlocked
        }
    }

    static func isSecure(role: String?, subrole: String?) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField" || subrole == "AXSecureTextFieldSubrole"
    }

    static func isTerminalBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return terminalBundleIdentifiers.contains(bundleIdentifier.lowercased())
    }

    var selectedText: String? { attribute(kAXSelectedTextAttribute) as? String }

    var hasExplicitEmptySelection: Bool { selectedText == "" }

    var anchorPoint: CGPoint? {
        guard let bounds = selectionBounds ?? elementBounds,
              let height = NSScreen.screens.first?.frame.height else { return nil }
        let cocoa = CoordinateConverter.cocoa(bounds, primaryScreenHeight: height)
        return CGPoint(x: cocoa.midX, y: cocoa.minY)
    }

    private var selectionBounds: CGRect? {
        guard let element, let range = attribute(kAXSelectedTextRangeAttribute) else { return nil }
        var result: CFTypeRef?
        var bounds = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         range, &result) == .success,
              read(result, type: .cgRect, into: &bounds) else { return nil }
        return bounds
    }

    private var elementBounds: CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard read(attribute(kAXPositionAttribute), type: .cgPoint, into: &origin),
              read(attribute(kAXSizeAttribute), type: .cgSize, into: &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func read<T>(_ value: CFTypeRef?, type: AXValueType, into output: inout T) -> Bool {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &output) { AXValueGetValue(value as! AXValue, type, $0) }
    }

    func post(_ command: TextCommand) throws {
        guard isFrontmost else {
            throw TranslationError.replacementFailed("Target application changed.")
        }
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: command.rawValue, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: command.rawValue, keyDown: false) else {
            throw TranslationError.replacementFailed("Could not create a keyboard event.")
        }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: AccessibilityTextBridge.syntheticEventUserData)
            event.post(tap: .cghidEventTap)
        }
    }
}
