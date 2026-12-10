import AppKit
import SwiftUI
import TranslatorTypeContracts

/// Borderless, non-activating floating panel that never becomes key or main,
/// so keyboard focus always stays in the user's active text field.
final class HUDPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Compact frosted-glass capsule rendered inside the HUD panel.
struct HUDCapsuleView: View {
    let state: HUDDisplayState

    var body: some View {
        content
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(height: 30)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .overlay(
                Capsule()
                    .inset(by: 0.5)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                    .blendMode(.plusLighter)
            )
            .clipShape(Capsule())
            .padding(HUDCapsuleView.shadowInset)
            .fixedSize()
    }

    /// Transparent margin so the capsule edge isn't clipped by the panel bounds.
    static let shadowInset: CGFloat = 2

    @ViewBuilder
    private var content: some View {
        switch state {
        case .translating(let targetLanguage):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.mini)
                    .progressViewStyle(.circular)
                Text("Translating")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                HStack(spacing: 3) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    BadgeLabel(text: targetLanguage.shortBadge, isProminent: true)
                }
                Divider().frame(height: 12)
                HStack(spacing: 3) {
                    KeycapView(label: "esc", compact: true)
                    Text("cancel")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Translating to \(targetLanguage.englishName). Press Escape to cancel.")
        case .error(let message):
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .symbolRenderingMode(.multicolor)
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityElement(children: .combine)
        case .hidden:
            EmptyView()
        }
    }
}

#Preview("HUD States") {
    VStack(spacing: 12) {
        HUDCapsuleView(state: .translating(targetLanguage: .english))
        HUDCapsuleView(state: .translating(targetLanguage: .traditionalChinese))
        HUDCapsuleView(state: .error(message: "Password field skipped"))
    }
    .padding(30)
    .background(LinearGradient(colors: [.blue.opacity(0.4), .purple.opacity(0.4)], startPoint: .top, endPoint: .bottom))
}
