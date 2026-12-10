import AppKit
import SwiftUI
import TranslatorTypeContracts

/// Spotlight-style floating input card for translating text and pasting it into a terminal.
struct QuickTranslateBarView: View {
    @Bindable var model: QuickTranslateViewModel

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuickTranslateLayout.cornerRadius, style: .continuous)
    }

    private var inputWellShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuickTranslateLayout.inputWellCornerRadius, style: .continuous)
    }

    var body: some View {
        card
            .frame(width: QuickTranslateLayout.panelWidth)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                model.contentHeightHandler?(height)
            }
            // Pin to the bottom so growth/shrink never shifts content before the panel catches up.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var card: some View {
        VStack(spacing: 0) {
            // Header and status bar carry their own padding so their drag zones can cover the
            // full strip, including the margins (no dead, non-draggable borders around them).
            topDragStrip

            header

            inputRow
                .padding(.horizontal, QuickTranslateLayout.horizontalPadding)
                .padding(.top, 2)
                .padding(.bottom, 10)

            Divider()
                .opacity(0.75)

            statusBar
        }
        // Solid-tinted elevation layered over the AppKit `NSVisualEffectView` backdrop (which owns
        // rounded clipping). Never wrap `IMESafeTextView` in SwiftUI `.clipShape` or `.blendMode`.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.96))
        .overlay(
            cardShape
                .strokeBorder(
                    Color.accentColor.opacity(0.65),
                    lineWidth: QuickTranslateLayout.cardBorderWidth
                )
                .allowsHitTesting(false)
        )
        .overlay(
            cardShape
                .inset(by: QuickTranslateLayout.cardBorderWidth)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                .allowsHitTesting(false)
        )
    }

    // MARK: Header

    /// Full-width grabber strip at the very top of the card; the whole strip drags the panel.
    private var topDragStrip: some View {
        Capsule()
            .fill(Color.primary.opacity(0.18))
            .frame(width: 32, height: 3.5)
            .frame(maxWidth: .infinity)
            .padding(.top, 5)
            .padding(.bottom, 2)
            .overlay(WindowDragHandle().accessibilityHidden(true))
    }

    private var header: some View {
        HStack(spacing: 0) {
            // Left/middle non-interactive drag zone: icon, title, target-app badge and all empty
            // header space move the window.
            HStack(spacing: 7) {
                Image(systemName: "character.bubble.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("LingoTap · Quick Translate")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if let appName = model.targetAppName, !appName.isEmpty {
                    targetAppBadge(appName)
                }
                Spacer(minLength: 8)
            }
            .padding(.leading, QuickTranslateLayout.horizontalPadding)
            .padding(.top, 3)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .overlay(WindowDragHandle().accessibilityHidden(true))

            // Interactive sibling, deliberately outside the drag overlay so it stays clickable.
            languageMenu
                .padding(.trailing, QuickTranslateLayout.horizontalPadding)
                .padding(.top, 3)
                .padding(.bottom, 6)
        }
    }

    private func targetAppBadge(_ appName: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.right")
                .font(.system(size: 8.5, weight: .bold))
            Image(systemName: "terminal")
                .font(.system(size: 9.5, weight: .semibold))
            Text(appName)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(.primary.opacity(0.8))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.primary.opacity(0.10)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .frame(maxWidth: 165, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .help("Translation will be pasted into \(appName)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pastes into \(appName)")
    }

    private var languageMenu: some View {
        Menu {
            Picker(
                "Target Language",
                selection: Binding(
                    get: { model.targetLanguage },
                    set: { model.selectLanguage($0) }
                )
            ) {
                ForEach(TargetLanguage.allCases) { language in
                    Text(language.displayName == language.englishName
                        ? language.displayName
                        : "\(language.displayName) — \(language.englishName)")
                        .tag(language)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                Text(model.targetLanguage.shortBadge)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isTranslating)
        .help("Target language: \(model.targetLanguage.englishName)")
        .accessibilityLabel("Target language, \(model.targetLanguage.englishName)")
    }

    // MARK: Input

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: QuickTranslateLayout.inputSpacing) {
            IMESafeTextView(model: model)
                .frame(height: model.inputHeight)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, QuickTranslateLayout.inputWellHorizontalPadding)
                .padding(.vertical, QuickTranslateLayout.inputWellVerticalPadding)
                .background(
                    inputWellShape
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    inputWellShape
                        .strokeBorder(
                            model.isTranslating
                                ? Color.secondary.opacity(0.35)
                                : Color.accentColor.opacity(0.75),
                            lineWidth: QuickTranslateLayout.inputWellBorderWidth
                        )
                        .allowsHitTesting(false)
                )

            submitButton
                .padding(
                    .bottom,
                    max(
                        0,
                        (IMEInputMetrics.minHeight + QuickTranslateLayout.inputWellVerticalPadding * 2
                            - QuickTranslateLayout.submitButtonSize) / 2
                    )
                )
        }
    }

    private var submitButton: some View {
        Button {
            model.submit()
        } label: {
            ZStack {
                if model.isTranslating {
                    ProgressView()
                        .controlSize(.small)
                        .progressViewStyle(.circular)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24, weight: .regular))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(
                            Color.white,
                            model.canSubmit ? Color.accentColor : Color.secondary.opacity(0.4)
                        )
                }
            }
            .frame(width: QuickTranslateLayout.submitButtonSize, height: QuickTranslateLayout.submitButtonSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canSubmit)
        .animation(.easeOut(duration: 0.12), value: model.canSubmit)
        .help("Translate & Paste (↵)")
        .accessibilityLabel(model.isTranslating ? "Translating" : "Translate and paste")
    }

    // MARK: Status bar

    @ViewBuilder
    private var statusBar: some View {
        switch model.phase {
        case .editing:
            HStack(spacing: 12) {
                hint(keys: "↵", label: "Translate & Paste")
                hint(keys: "⇧↵", label: "Newline")
                hint(keys: "esc", label: "Close")
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, QuickTranslateLayout.horizontalPadding)
            .padding(.vertical, 7)
            .frame(minHeight: 30)
            .overlay(WindowDragHandle().accessibilityHidden(true))

        case .translating(let target):
            HStack(spacing: 0) {
                // Non-interactive drag zone (progress + label + empty space).
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                        .progressViewStyle(.circular)
                    Text("Translating to \(target.englishName)…")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                }
                .padding(.leading, QuickTranslateLayout.horizontalPadding)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .overlay(WindowDragHandle().accessibilityHidden(true))

                // Interactive sibling, deliberately outside the drag overlay so it stays clickable.
                Button {
                    model.cancel()
                } label: {
                    hint(keys: "esc", label: "Cancel")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Cancel translation (Esc)")
                .padding(.trailing, QuickTranslateLayout.horizontalPadding)
                .padding(.vertical, 7)
            }

        case .error(let message):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                hint(keys: "↵", label: "Retry")
                    .layoutPriority(1)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, QuickTranslateLayout.horizontalPadding)
            .padding(.vertical, 7)
            .frame(minHeight: 30)
            .overlay(WindowDragHandle().accessibilityHidden(true))
        }
    }

    private func hint(keys: String, label: String) -> some View {
        HStack(spacing: 4) {
            KeycapView(label: keys, compact: true)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

// MARK: - Previews

#Preview("Quick Translate Bar") {
    VStack(spacing: 18) {
        QuickTranslateBarView(model: QuickTranslateViewModel(targetAppName: "Ghostty", hasText: true))
        QuickTranslateBarView(model: QuickTranslateViewModel(
            targetAppName: "Terminal",
            targetLanguage: .japanese,
            phase: .translating(targetLanguage: .japanese),
            hasText: true
        ))
        QuickTranslateBarView(model: QuickTranslateViewModel(
            targetAppName: "iTerm2",
            phase: .error("API request failed (HTTP 401): Incorrect API key provided."),
            hasText: true
        ))
    }
    .fixedSize()
    .padding(30)
    .background(LinearGradient(colors: [.indigo.opacity(0.5), .teal.opacity(0.4)], startPoint: .top, endPoint: .bottom))
}
