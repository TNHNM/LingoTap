import AppKit
import CoreGraphics
import CoreText
import TranslatorTypeContracts

/// Renders crisp, resolution-independent template `NSImage` assets for the macOS
/// menu bar status item (`18pt` tall, `isTemplate = true`).
///
/// Rendering as a template `NSImage` prevents SwiftUI `MenuBarExtra` from truncating
/// or stripping text labels, while letting macOS automatically adapt contrast for
/// light and dark menu bars.
@MainActor
enum MenuBarIconRenderer {
    private struct CacheKey: Hashable, Sendable {
        enum StatusKind: Hashable, Sendable {
            case idle
            case translating
            case disabled
            case missingPermissions
            case error
        }

        let statusKind: StatusKind
        let targetLanguage: TargetLanguage

        init(status: TranslatorRuntimeStatus, targetLanguage: TargetLanguage) {
            switch status {
            case .idle: self.statusKind = .idle
            case .translating: self.statusKind = .translating
            case .disabled: self.statusKind = .disabled
            case .missingPermissions: self.statusKind = .missingPermissions
            case .error: self.statusKind = .error
            }
            self.targetLanguage = targetLanguage
        }
    }

    private enum Metrics {
        static let canvasHeight: CGFloat = 18.0
        static let horizontalPadding: CGFloat = 1.5
        static let maxSymbolHeight: CGFloat = 14.0
        static let symbolTextGap: CGFloat = 3.5
        static let symbolDotsGap: CGFloat = 3.5
        static let symbolBangGap: CGFloat = 2.5
        static let dotDiameter: CGFloat = 2.4
        static let dotStep: CGFloat = 4.0
        static let disabledAlpha: CGFloat = 0.42
    }

    private static var cache: [CacheKey: NSImage] = [:]

    static func templateImage(
        status: TranslatorRuntimeStatus,
        targetLanguage: TargetLanguage
    ) -> NSImage {
        let key = CacheKey(status: status, targetLanguage: targetLanguage)
        if let cached = cache[key] {
            return cached
        }

        let image = renderImage(status: status, targetLanguage: targetLanguage)
        cache[key] = image
        return image
    }

    // MARK: - Rendering

    private static func renderImage(
        status: TranslatorRuntimeStatus,
        targetLanguage: TargetLanguage
    ) -> NSImage {
        let symbolSize = resolvedSymbolDrawSize(for: status)
        let trailingSpec = trailingContentSpec(status: status, targetLanguage: targetLanguage)

        let totalWidth = ceil(
            Metrics.horizontalPadding
                + symbolSize.width
                + trailingSpec.gap
                + trailingSpec.width
                + Metrics.horizontalPadding
        )
        let imageSize = NSSize(width: max(totalWidth, 24), height: Metrics.canvasHeight)

        let image = NSImage(size: imageSize, flipped: false) { bounds in
            guard let cgContext = NSGraphicsContext.current?.cgContext else {
                return false
            }

            let overallAlpha: CGFloat = (status == .disabled) ? Metrics.disabledAlpha : 1.0
            let symbolOriginX = Metrics.horizontalPadding
            let symbolOriginY = (bounds.height - symbolSize.height) * 0.5
            let symbolRect = CGRect(
                x: symbolOriginX,
                y: symbolOriginY,
                width: symbolSize.width,
                height: symbolSize.height
            )

            // 1. Left minimalist symbol glyph
            if let symbolImage = resolveSymbolImage(for: status) {
                symbolImage.draw(
                    in: symbolRect,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: overallAlpha
                )
            }

            // 2. Right status indicator or target language code
            let trailingStartX = symbolRect.maxX + trailingSpec.gap
            let midY = bounds.height * 0.5

            switch trailingSpec.kind {
            case .text(let string, let isCJK, let fontSize, let weight, let alphaMultiplier):
                let font = resolveBadgeFont(isCJK: isCJK, size: fontSize, weight: weight)
                drawOpticallyCenteredText(
                    string,
                    atLeadingX: trailingStartX,
                    midY: midY,
                    font: font,
                    alpha: overallAlpha * alphaMultiplier,
                    in: cgContext
                )

            case .progressDots:
                drawProgressDots(
                    atLeadingX: trailingStartX,
                    midY: midY,
                    baseAlpha: overallAlpha,
                    in: cgContext
                )
            }

            return true
        }

        image.isTemplate = true
        return image
    }

    // MARK: - Trailing Content Layout

    private struct TrailingSpec {
        enum Kind {
            case text(String, isCJK: Bool, fontSize: CGFloat, weight: NSFont.Weight, alphaMultiplier: CGFloat)
            case progressDots
        }

        let kind: Kind
        let gap: CGFloat
        let width: CGFloat
    }

    private static func trailingContentSpec(
        status: TranslatorRuntimeStatus,
        targetLanguage: TargetLanguage
    ) -> TrailingSpec {
        switch status {
        case .idle, .disabled:
            let code = targetLanguage.menuBarCode
            let isCJK = targetLanguage.usesCJKMenuBarCode
            let fontSize: CGFloat = isCJK ? 11.2 : 10.5
            let font = resolveBadgeFont(isCJK: isCJK, size: fontSize, weight: .semibold)
            let width = measureGlyphWidth(code, font: font)
            return TrailingSpec(
                kind: .text(code, isCJK: isCJK, fontSize: fontSize, weight: .semibold, alphaMultiplier: 1.0),
                gap: Metrics.symbolTextGap,
                width: width
            )

        case .translating:
            let dotsWidth = Metrics.dotDiameter + (Metrics.dotStep * 2.0)
            return TrailingSpec(
                kind: .progressDots,
                gap: Metrics.symbolDotsGap,
                width: dotsWidth
            )

        case .missingPermissions:
            let code = targetLanguage.menuBarCode
            let isCJK = targetLanguage.usesCJKMenuBarCode
            let fontSize: CGFloat = isCJK ? 11.2 : 10.5
            let font = resolveBadgeFont(isCJK: isCJK, size: fontSize, weight: .semibold)
            let width = measureGlyphWidth(code, font: font)
            return TrailingSpec(
                kind: .text(code, isCJK: isCJK, fontSize: fontSize, weight: .semibold, alphaMultiplier: 0.88),
                gap: Metrics.symbolTextGap,
                width: width
            )

        case .error:
            let bang = "!"
            let font = resolveBadgeFont(isCJK: false, size: 12.0, weight: .bold)
            let width = measureGlyphWidth(bang, font: font)
            return TrailingSpec(
                kind: .text(bang, isCJK: false, fontSize: 12.0, weight: .bold, alphaMultiplier: 1.0),
                gap: Metrics.symbolBangGap,
                width: width
            )
        }
    }

    // MARK: - Symbol & Font Resolution

    private static func resolveSymbolImage(for status: TranslatorRuntimeStatus) -> NSImage? {
        let pointSize: CGFloat = switch status {
        case .idle, .translating, .disabled: 13.0
        case .missingPermissions: 13.0
        case .error: 13.0
        }
        let weight: NSFont.Weight = switch status {
        case .idle, .translating, .disabled: .medium
        case .missingPermissions: .semibold
        case .error: .medium
        }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)

        if let primary = NSImage(systemSymbolName: status.menuBarSymbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            primary.isTemplate = true
            return primary
        }
        if let fallback = NSImage(systemSymbolName: status.menuBarFallbackSymbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            fallback.isTemplate = true
            return fallback
        }
        return nil
    }

    private static func resolvedSymbolDrawSize(for status: TranslatorRuntimeStatus) -> CGSize {
        guard let image = resolveSymbolImage(for: status),
              image.size.width > 0,
              image.size.height > 0 else {
            return CGSize(width: 14.0, height: 14.0)
        }

        let natural = image.size
        if natural.height <= Metrics.maxSymbolHeight {
            return natural
        }
        let ratio = Metrics.maxSymbolHeight / natural.height
        return CGSize(width: natural.width * ratio, height: Metrics.maxSymbolHeight)
    }

    private static func resolveBadgeFont(
        isCJK: Bool,
        size: CGFloat,
        weight: NSFont.Weight
    ) -> CTFont {
        if isCJK {
            let candidates = ["PingFangTC-Semibold", "PingFangSC-Semibold", "HiraginoSans-W6"]
            for name in candidates {
                if let font = NSFont(name: name, size: size) {
                    return font as CTFont
                }
            }
            return NSFont.systemFont(ofSize: size, weight: weight) as CTFont
        }

        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let roundedDescriptor = base.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: roundedDescriptor, size: size) {
            return rounded as CTFont
        }
        return base as CTFont
    }

    // MARK: - CoreGraphics Drawing Primitives

    private static func makeLine(text: String, font: CTFont, alpha: CGFloat = 1.0) -> CTLine {
        let color = NSColor.black.withAlphaComponent(alpha).cgColor
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: 0.25),
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        return CTLineCreateWithAttributedString(attributed)
    }

    private static func measureGlyphWidth(_ text: String, font: CTFont) -> CGFloat {
        let line = makeLine(text: text, font: font)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return ceil(max(bounds.width, 4.0))
    }

    private static func drawOpticallyCenteredText(
        _ text: String,
        atLeadingX leadingX: CGFloat,
        midY: CGFloat,
        font: CTFont,
        alpha: CGFloat,
        in ctx: CGContext
    ) {
        let line = makeLine(text: text, font: font, alpha: alpha)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        let drawX = leadingX - glyphBounds.minX
        let drawY = midY - glyphBounds.midY

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawProgressDots(
        atLeadingX leadingX: CGFloat,
        midY: CGFloat,
        baseAlpha: CGFloat,
        in ctx: CGContext
    ) {
        let opacities: [CGFloat] = [1.0, 0.74, 0.48]
        let radius = Metrics.dotDiameter * 0.5

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        for (index, dotOpacity) in opacities.enumerated() {
            let centerX = leadingX + radius + (CGFloat(index) * Metrics.dotStep)
            let rect = CGRect(
                x: centerX - radius,
                y: midY - radius,
                width: Metrics.dotDiameter,
                height: Metrics.dotDiameter
            )
            ctx.setFillColor(NSColor.black.withAlphaComponent(baseAlpha * dotOpacity).cgColor)
            ctx.fillEllipse(in: rect)
        }

        ctx.restoreGState()
    }
}
