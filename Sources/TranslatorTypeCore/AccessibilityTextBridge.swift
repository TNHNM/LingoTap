import AppKit
import ApplicationServices
import TranslatorTypeContracts

enum CaptureScope: Sendable { case selection, entireField }

struct CapturedTextContext: Sendable {
    let text: String
    let scope: CaptureScope
    let anchorPoint: CGPoint?
    let target: any FocusedTextTarget
    var sourcePID: pid_t { target.pid }
    let clipboardSnapshot: ClipboardSnapshot
    let lastKnownPasteboardChangeCount: Int
}

@MainActor
protocol TextBridging {
    var frontmostTerminalPID: pid_t? { get }
    func inspectFocusedTarget() throws -> any FocusedTextTarget
    func captureTerminalSelectionPrefill(from target: any FocusedTextTarget) async throws -> String
    func pasteIntoTarget(_ translatedText: String, target: any FocusedTextTarget) async throws
    func captureFocusedText() async throws -> CapturedTextContext
    func replaceText(_ translatedText: String, context: CapturedTextContext) async throws
    func restoreClipboard(for context: CapturedTextContext)
}

@MainActor
protocol FocusedTextTarget: Sendable {
    nonisolated var pid: pid_t { get }
    var appName: String? { get }
    var isFrontmost: Bool { get }
    func activate() -> Bool
    var allowsSelectAll: Bool { get }
    func verifyFocusAndSecurity() throws
    var anchorPoint: CGPoint? { get }
    /// Selection reported by Accessibility:
    /// - non-empty string: selected text is available directly without posting Cmd+C
    /// - `""`: AX confirmed no text is selected (skip initial Cmd+C probe)
    /// - `nil`: AX element or attribute unavailable (probe with Cmd+C)
    var selectedText: String? { get }
    var hasExplicitEmptySelection: Bool { get }
    func post(_ command: TextCommand) throws
}

extension FocusedTextTarget {
    var allowsSelectAll: Bool { true }
    var hasExplicitEmptySelection: Bool { selectedText == "" }
}

enum TextCommand: UInt16 { case selectAll = 0, copy = 8, paste = 9 }

@MainActor
struct AccessibilityTextBridge: TextBridging {
    static let syntheticEventUserData: Int64 = 0x5454_5950
    var clipboard: any ClipboardManaging = ClipboardService()
    var focusedTarget: () throws -> any FocusedTextTarget = { try AXTextTarget() }
    var settleDelay: Duration = .milliseconds(200)
    var copyTimeout: Duration = .milliseconds(250)
    var selectAllDelay: Duration = .milliseconds(40)
    var focusPollInterval: Duration = .milliseconds(15)
    var focusReactivationTimeout: Duration = .milliseconds(500)
    var focusSettleDelay: Duration = .milliseconds(100)
    var isSelfActive: @MainActor @Sendable () -> Bool = {
        guard let app = NSApp else { return false }
        return app.isActive || app.keyWindow != nil
    }

    // Route synchronously without accessing AX before the launch permission check.
    var frontmostTerminalPID: pid_t? {
        guard let app = AXTextTarget.FrontmostApplication.current,
              AXTextTarget.isTerminalBundleIdentifier(app.bundleIdentifier) else { return nil }
        return app.pid
    }

    func inspectFocusedTarget() throws -> any FocusedTextTarget {
        let target = try focusedTarget()
        try target.verifyFocusAndSecurity()
        return target
    }

    func captureTerminalSelectionPrefill(from target: any FocusedTextTarget) async throws -> String {
        try Task.checkCancellation()
        try target.verifyFocusAndSecurity()
        if let text = target.selectedText { return text }
        if target.hasExplicitEmptySelection { return "" }

        let snapshot = clipboard.snapshot()
        var expectedCount: Int?
        defer { clipboard.restore(snapshot, expectedChangeCount: expectedCount) }
        let (text, count) = try await copy(from: target)
        expectedCount = count
        try Task.checkCancellation()
        try target.verifyFocusAndSecurity()
        return text
    }

    func pasteIntoTarget(_ translatedText: String, target: any FocusedTextTarget) async throws {
        try Task.checkCancellation()
        _ = target.activate()
        let deadline = ContinuousClock.now + focusReactivationTimeout
        var nextReactivation = ContinuousClock.now + .milliseconds(60)
        while (!target.isFrontmost || isSelfActive()) && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            try await Task.sleep(until: min(ContinuousClock.now + focusPollInterval, deadline), clock: .continuous)
            try Task.checkCancellation()
            let now = ContinuousClock.now
            if now >= nextReactivation, now < deadline, isSelfActive() {
                _ = target.activate()
                nextReactivation = ContinuousClock.now + .milliseconds(60)
            }
        }
        try Task.checkCancellation()
        guard target.isFrontmost, !isSelfActive() else {
            throw TranslationError.replacementFailed("Could not return focus to terminal.")
        }
        try await Task.sleep(for: focusSettleDelay)
        try Task.checkCancellation()
        guard target.isFrontmost, !isSelfActive() else {
            throw TranslationError.replacementFailed("Could not return focus to terminal.")
        }
        try target.verifyFocusAndSecurity()
        let snapshot = clipboard.snapshot()
        var count = snapshot.changeCount
        defer { clipboard.restore(snapshot, expectedChangeCount: count) }
        try postPaste(translatedText, into: target, changeCount: &count)
        await settle(for: settleDelay)
    }

    func captureFocusedText() async throws -> CapturedTextContext {
        try Task.checkCancellation()
        let target = try inspectFocusedTarget()
        let anchor = target.anchorPoint
        var snapshot = clipboard.snapshot()
        var expected = snapshot.changeCount
        do {
            var text = ""
            var scope = CaptureScope.selection
            if let axSelected = target.selectedText, !axSelected.isEmpty {
                text = axSelected
            } else if !target.hasExplicitEmptySelection {
                refreshSnapshotIfExternalChange(&snapshot, expected: &expected)
                (text, expected) = try await copy(from: target)
            }
            try Task.checkCancellation()
            if text.isEmpty {
                guard target.allowsSelectAll else {
                    throw TranslationError.replacementFailed("Terminal doesn't support Select All; select text first.")
                }
                try target.verifyFocusAndSecurity()
                refreshSnapshotIfExternalChange(&snapshot, expected: &expected)
                let beforeSelectAll = clipboard.changeCount
                try target.post(.selectAll)
                try await Task.sleep(for: selectAllDelay)
                if clipboard.changeCount != beforeSelectAll,
                   let copiedOnSelect = clipboard.readString(),
                   !copiedOnSelect.isEmpty {
                    text = copiedOnSelect
                    expected = clipboard.changeCount
                } else {
                    (text, expected) = try await copy(from: target)
                }
                scope = .entireField
            }
            try Task.checkCancellation()
            try target.verifyFocusAndSecurity()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TranslationError.emptyInput }
            return CapturedTextContext(text: text, scope: scope, anchorPoint: anchor, target: target,
                                       clipboardSnapshot: snapshot, lastKnownPasteboardChangeCount: expected)
        } catch {
            clipboard.restore(snapshot, expectedChangeCount: expected)
            throw error
        }
    }

    private func refreshSnapshotIfExternalChange(_ snapshot: inout ClipboardSnapshot, expected: inout Int) {
        if clipboard.changeCount != expected {
            snapshot = clipboard.snapshot()
            expected = snapshot.changeCount
        }
    }

    private func copy(from target: any FocusedTextTarget) async throws -> (String, Int) {
        try Task.checkCancellation()
        try target.verifyFocusAndSecurity()
        let beforeCount = clipboard.changeCount
        try target.post(.copy)
        // Once Copy is posted, account for its asynchronous write even if capture is cancelled.
        let deadline = ContinuousClock.now + copyTimeout
        while clipboard.changeCount == beforeCount && ContinuousClock.now < deadline {
            await settle(for: .milliseconds(10))
        }
        let afterCount = clipboard.changeCount
        return (afterCount == beforeCount ? "" : clipboard.readString() ?? "", afterCount)
    }

    func replaceText(_ translatedText: String, context: CapturedTextContext) async throws {
        var snapshotToRestore = context.clipboardSnapshot
        var count = context.lastKnownPasteboardChangeCount
        defer { clipboard.restore(snapshotToRestore, expectedChangeCount: count) }

        try Task.checkCancellation()
        try context.target.verifyFocusAndSecurity()
        if clipboard.changeCount != context.lastKnownPasteboardChangeCount {
            snapshotToRestore = clipboard.snapshot()
            count = snapshotToRestore.changeCount
        }
        try postPaste(translatedText, into: context.target, changeCount: &count)
        await settle(for: settleDelay)
    }

    private func postPaste(_ translatedText: String, into target: any FocusedTextTarget, changeCount count: inout Int) throws {
        count = clipboard.writeString(translatedText)
        guard clipboard.readString() == translatedText, clipboard.changeCount == count else {
            throw TranslationError.replacementFailed("Could not write the translated text to the clipboard.")
        }
        try Task.checkCancellation()
        try target.verifyFocusAndSecurity()
        try target.post(.paste)
    }

    private func settle(for duration: Duration) async {
        // A posted keyboard event cannot be withdrawn. Give the target time to consume it
        // even if the parent task is cancelled while the event is in transit.
        await Task { try? await Task.sleep(for: duration) }.value
    }

    func restoreClipboard(for context: CapturedTextContext) {
        clipboard.restore(context.clipboardSnapshot, expectedChangeCount: context.lastKnownPasteboardChangeCount)
    }
}
