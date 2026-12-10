#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreText
import Foundation

struct IconSpec {
    let filename: String
    let pixels: Int
    let scaleFactor: Int
}

let iconSpecs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", pixels: 16, scaleFactor: 1),
    IconSpec(filename: "icon_16x16@2x.png", pixels: 32, scaleFactor: 2),
    IconSpec(filename: "icon_32x32.png", pixels: 32, scaleFactor: 1),
    IconSpec(filename: "icon_32x32@2x.png", pixels: 64, scaleFactor: 2),
    IconSpec(filename: "icon_128x128.png", pixels: 128, scaleFactor: 1),
    IconSpec(filename: "icon_128x128@2x.png", pixels: 256, scaleFactor: 2),
    IconSpec(filename: "icon_256x256.png", pixels: 256, scaleFactor: 1),
    IconSpec(filename: "icon_256x256@2x.png", pixels: 512, scaleFactor: 2),
    IconSpec(filename: "icon_512x512.png", pixels: 512, scaleFactor: 1),
    IconSpec(filename: "icon_512x512@2x.png", pixels: 1024, scaleFactor: 2),
]

// MARK: - Geometry & Drawing Helpers

func makeSquirclePath(in rect: CGRect, exponent n: CGFloat = 5.0, segments: Int = 512) -> CGPath {
    let path = CGMutablePath()
    let rx = rect.width * 0.5
    let ry = rect.height * 0.5
    let cx = rect.midX
    let cy = rect.midY
    let power = 2.0 / n

    for i in 0...segments {
        let theta = (CGFloat(i) / CGFloat(segments)) * (.pi * 2.0)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + (cosT >= 0 ? 1 : -1) * pow(abs(cosT), power) * rx
        let y = cy + (sinT >= 0 ? 1 : -1) * pow(abs(sinT), power) * ry
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func rgba(
    _ r: CGFloat,
    _ g: CGFloat,
    _ b: CGFloat,
    _ a: CGFloat = 1.0,
    in colorSpace: CGColorSpace
) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0, in colorSpace: CGColorSpace) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return rgba(r, g, b, alpha, in: colorSpace)
}

func resolveFont(
    candidates: [String],
    size: CGFloat,
    weight: NSFont.Weight = .bold,
    roundedFallback: Bool = false
) -> CTFont {
    for name in candidates {
        if let nsFont = NSFont(name: name, size: size) {
            return nsFont as CTFont
        }
    }
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    if roundedFallback,
       let descriptor = base.fontDescriptor.withDesign(.rounded),
       let rounded = NSFont(descriptor: descriptor, size: size) {
        return rounded as CTFont
    }
    return base as CTFont
}

func drawCenteredGlyph(
    _ text: String,
    center: CGPoint,
    font: CTFont,
    color: CGColor,
    context: CGContext,
    shadowColor: CGColor? = nil,
    shadowOffset: CGSize = .zero,
    shadowBlur: CGFloat = 0
) {
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
        NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color,
    ]
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attributed)
    let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

    let drawX = center.x - glyphBounds.midX
    let drawY = center.y - glyphBounds.midY

    context.saveGState()
    if let shadowColor {
        context.setShadow(offset: shadowOffset, blur: shadowBlur, color: shadowColor)
    }
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: drawX, y: drawY)
    CTLineDraw(line, context)
    context.restoreGState()
}

func drawCurvedSwapCue(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    lineWidth: CGFloat,
    headLength: CGFloat,
    color: CGColor
) {
    func strokeArc(startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let arc = CGMutablePath()
        arc.addArc(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: clockwise
        )
        ctx.addPath(arc)
        ctx.strokePath()

        let tip = CGPoint(
            x: center.x + cos(endAngle) * radius,
            y: center.y + sin(endAngle) * radius
        )
        let tangentAngle = clockwise ? (endAngle - .pi * 0.5) : (endAngle + .pi * 0.5)
        let backAngle = tangentAngle + .pi
        let spread: CGFloat = 0.58

        let wing1 = CGPoint(
            x: tip.x + cos(backAngle + spread) * headLength,
            y: tip.y + sin(backAngle + spread) * headLength
        )
        let wing2 = CGPoint(
            x: tip.x + cos(backAngle - spread) * headLength,
            y: tip.y + sin(backAngle - spread) * headLength
        )

        let head = CGMutablePath()
        head.move(to: wing1)
        head.addLine(to: tip)
        head.addLine(to: wing2)
        ctx.addPath(head)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Two subtle opposite curved arrows tucked in the lower-left quadrant
    strokeArc(startAngle: .pi * 0.88, endAngle: .pi * 0.18, clockwise: true)
    strokeArc(startAngle: -.pi * 0.12, endAngle: -.pi * 0.82, clockwise: true)
}

func drawLinearGradient(
    in ctx: CGContext,
    colorSpace: CGColorSpace,
    colors: [CGColor],
    locations: [CGFloat],
    start: CGPoint,
    end: CGPoint
) {
    guard let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: colors as CFArray,
        locations: locations
    ) else { return }
    ctx.drawLinearGradient(
        gradient,
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

func drawRadialGradient(
    in ctx: CGContext,
    colorSpace: CGColorSpace,
    colors: [CGColor],
    locations: [CGFloat],
    center: CGPoint,
    radius: CGFloat,
    endCenter: CGPoint? = nil
) {
    guard let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: colors as CFArray,
        locations: locations
    ) else { return }
    ctx.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: endCenter ?? center,
        endRadius: radius,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

// MARK: - Tactile 3D Dark Keycap Renderer

func renderIcon(spec: IconSpec) -> Data? {
    let pixels = spec.pixels
    let isCompact = pixels <= 32
    let isMediumSmall = pixels <= 64

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }
    rep.size = NSSize(width: pixels, height: pixels)

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    defer { NSGraphicsContext.restoreGraphicsState() }

    let ctx = graphicsContext.cgContext
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)

    // Work in a normalized 1024x1024 coordinate space (CoreGraphics bottom-left origin)
    let scale = CGFloat(pixels) / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // Standard macOS HIG icon body (~9.8% margin around 1024 canvas -> 824x824 squircle)
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squirclePath = makeSquirclePath(in: bodyRect, exponent: 5.0)

    // -------------------------------------------------------------------------
    // 1. Baseplate Outer Drop Shadow (Apple Dock elevation)
    // -------------------------------------------------------------------------
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * scale),
        blur: 24 * scale,
        color: rgba(0.0, 0.0, 0.0, 0.44, in: colorSpace)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(hexColor(0x0E1117, in: colorSpace))
    ctx.fillPath()
    ctx.restoreGState()

    // -------------------------------------------------------------------------
    // 2. Obsidian Baseplate (Clipped to Main Squircle)
    // -------------------------------------------------------------------------
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Deep obsidian / space-gray vertical gradient (#222733 -> #0E1117)
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x232936, in: colorSpace),
            hexColor(0x161B24, in: colorSpace),
            hexColor(0x0E1117, in: colorSpace),
        ],
        locations: [0.0, 0.50, 1.0],
        start: CGPoint(x: 512, y: bodyRect.maxY),
        end: CGPoint(x: 512, y: bodyRect.minY)
    )

    // Subtle overhead studio light sheen across the anodized obsidian top bezel
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.68, 0.80, 1.0, 0.10, in: colorSpace),
            rgba(0.68, 0.80, 1.0, 0.03, in: colorSpace),
            rgba(0.68, 0.80, 1.0, 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.55, 1.0],
        center: CGPoint(x: 512, y: 920),
        radius: 520,
        endCenter: CGPoint(x: 512, y: 840)
    )

    // Subtle bottom inner depth shadow
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.0, 0.0, 0.0, 0.0, in: colorSpace),
            rgba(0.0, 0.0, 0.0, 0.34, in: colorSpace),
        ],
        locations: [0.0, 1.0],
        start: CGPoint(x: 512, y: 240),
        end: CGPoint(x: 512, y: bodyRect.minY)
    )

    // -------------------------------------------------------------------------
    // 3. Recessed Keycap Pocket & Refined Electric-Sky Cyan Underglow
    // -------------------------------------------------------------------------
    let skirtRect = isCompact
        ? CGRect(x: 162, y: 166, width: 700, height: 688)
        : CGRect(x: 176, y: 178, width: 672, height: 662)
    let skirtPath = makeSquirclePath(in: skirtRect, exponent: 4.6, segments: 384)

    // Soft electric-sky backlight aura radiating gently from beneath the keycap skirt
    let glowBoost: CGFloat = isCompact ? 1.22 : 1.0
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x38BDF8, alpha: min(0.42 * glowBoost, 0.54), in: colorSpace),
            hexColor(0x5AC8FA, alpha: min(0.24 * glowBoost, 0.32), in: colorSpace),
            hexColor(0x38BDF8, alpha: 0.06, in: colorSpace),
            hexColor(0x38BDF8, alpha: 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.58, 0.82, 1.0],
        center: CGPoint(x: 512, y: 462),
        radius: 468,
        endCenter: CGPoint(x: 512, y: 472)
    )

    // Focused elliptical under-skirt LED spill hugging the underside of the keycap front wall
    ctx.saveGState()
    let spillCenter = CGPoint(x: 512, y: skirtRect.minY + 2)
    ctx.translateBy(x: spillCenter.x, y: spillCenter.y)
    ctx.scaleBy(x: 1.65, y: 0.44)
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x67D5FF, alpha: min(0.68 * glowBoost, 0.80), in: colorSpace),
            hexColor(0x38BDF8, alpha: min(0.30 * glowBoost, 0.38), in: colorSpace),
            hexColor(0x38BDF8, alpha: 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.48, 1.0],
        center: .zero,
        radius: 175
    )
    ctx.restoreGState()

    // Soft dark recessed socket shadow right behind the keycap perimeter (no harsh stroked ring)
    let recessRect = skirtRect.insetBy(dx: -12, dy: -12)
    let recessPath = makeSquirclePath(in: recessRect, exponent: 4.6, segments: 384)
    ctx.saveGState()
    ctx.addPath(recessPath)
    ctx.setFillColor(rgba(0.02, 0.03, 0.06, 0.52, in: colorSpace))
    ctx.fillPath()
    ctx.restoreGState()

    // -------------------------------------------------------------------------
    // 4. Sculpted 3D Keycap Skirt / Tapered Chamfered Base
    // -------------------------------------------------------------------------
    // Wide ambient keycap elevation shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -22 * scale),
        blur: 36 * scale,
        color: rgba(0.0, 0.0, 0.0, 0.78, in: colorSpace)
    )
    ctx.addPath(skirtPath)
    ctx.setFillColor(hexColor(0x0B0E14, in: colorSpace))
    ctx.fillPath()
    ctx.restoreGState()

    // Tight grounded contact shadow directly under skirt lip
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -8 * scale),
        blur: 10 * scale,
        color: rgba(0.0, 0.0, 0.0, 0.88, in: colorSpace)
    )
    ctx.addPath(skirtPath)
    ctx.setFillColor(hexColor(0x0C0F15, in: colorSpace))
    ctx.fillPath()
    ctx.restoreGState()

    // Tapered darker chamfered keycap skirt body
    ctx.saveGState()
    ctx.addPath(skirtPath)
    ctx.clip()

    // Vertical sculpted skirt shading (#212735 upper bevel -> #141821 mid -> #0B0E14 front wall)
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x252C3B, in: colorSpace),
            hexColor(0x171C26, in: colorSpace),
            hexColor(0x0F131B, in: colorSpace),
            hexColor(0x0B0E14, in: colorSpace),
        ],
        locations: [0.0, 0.28, 0.76, 1.0],
        start: CGPoint(x: 512, y: skirtRect.maxY),
        end: CGPoint(x: 512, y: skirtRect.minY)
    )

    // Left & right tapered flank highlights (gives physical 3D side slope depth)
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.68, 0.78, 0.96, 0.11, in: colorSpace),
            rgba(0.0, 0.0, 0.0, 0.0, in: colorSpace),
            rgba(0.0, 0.0, 0.0, 0.0, in: colorSpace),
            rgba(0.68, 0.78, 0.96, 0.11, in: colorSpace),
        ],
        locations: [0.0, 0.14, 0.86, 1.0],
        start: CGPoint(x: skirtRect.minX, y: 512),
        end: CGPoint(x: skirtRect.maxX, y: 512)
    )

    // Refined cyan bounce-light sheen kissing the bottom front wall of the skirt
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x38BDF8, alpha: 0.0, in: colorSpace),
            hexColor(0x5AC8FA, alpha: 0.15, in: colorSpace),
            hexColor(0x67D5FF, alpha: 0.36, in: colorSpace),
        ],
        locations: [0.0, 0.70, 1.0],
        start: CGPoint(x: 512, y: skirtRect.minY + 96),
        end: CGPoint(x: 512, y: skirtRect.minY)
    )

    // Subtle specular chamfer around skirt edge
    let skirtRimRect = skirtRect.insetBy(dx: 2.5, dy: 2.5)
    let skirtRimPath = makeSquirclePath(in: skirtRimRect, exponent: 4.6, segments: 384)
    ctx.saveGState()
    ctx.addPath(skirtRimPath)
    ctx.setLineWidth(max(4.5, 1.0 / scale))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.88, 0.93, 1.0, 0.24, in: colorSpace),
            rgba(0.70, 0.80, 0.95, 0.05, in: colorSpace),
            hexColor(0x67D5FF, alpha: 0.34, in: colorSpace),
        ],
        locations: [0.0, 0.56, 1.0],
        start: CGPoint(x: 512, y: skirtRect.maxY),
        end: CGPoint(x: 512, y: skirtRect.minY)
    )
    ctx.restoreGState()

    ctx.restoreGState() // End skirt clip

    // -------------------------------------------------------------------------
    // 5. Concave Matte Graphite Keycap Top Surface (Elevated 3D Plateau)
    // -------------------------------------------------------------------------
    // Top face sits higher inside the skirt so the bottom front skirt wall (~82pt) is visibly
    // thicker than the top bevel (~38pt), reading instantly as a sculpted 3D mechanical keycap.
    let topRect = isCompact
        ? CGRect(x: 214, y: 244, width: 596, height: 568)
        : CGRect(x: 236, y: 266, width: 552, height: 534)
    let topPath = makeSquirclePath(in: topRect, exponent: 4.2, segments: 384)

    // Soft bevel transition shadow separating the top cap dish from the darker angled skirt
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12 * scale),
        blur: 16 * scale,
        color: rgba(0.0, 0.0, 0.0, 0.58, in: colorSpace)
    )
    ctx.addPath(topPath)
    ctx.setFillColor(hexColor(0x232936, in: colorSpace))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(topPath)
    ctx.clip()

    // Base matte graphite top surface gradient (#333A4A -> #272D3B -> #202530)
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x363E50, in: colorSpace),
            hexColor(0x2A3140, in: colorSpace),
            hexColor(0x202530, in: colorSpace),
        ],
        locations: [0.0, 0.50, 1.0],
        start: CGPoint(x: 512, y: topRect.maxY),
        end: CGPoint(x: 512, y: topRect.minY)
    )

    // Smooth concave finger-dish depression (centered slightly low in the keycap face)
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.04, 0.06, 0.11, 0.30, in: colorSpace),
            rgba(0.04, 0.06, 0.11, 0.14, in: colorSpace),
            rgba(0.04, 0.06, 0.11, 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.52, 1.0],
        center: CGPoint(x: topRect.midX, y: topRect.midY - 14),
        radius: topRect.width * 0.56
    )

    // Soft overhead studio specular sheen along the upper bevel ridge of the keycap
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.88, 0.94, 1.0, 0.18, in: colorSpace),
            rgba(0.88, 0.94, 1.0, 0.06, in: colorSpace),
            rgba(0.88, 0.94, 1.0, 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.45, 1.0],
        center: CGPoint(x: topRect.midX, y: topRect.maxY + 24),
        radius: 340,
        endCenter: CGPoint(x: topRect.midX, y: topRect.maxY - 24)
    )

    // Subtle lower-right inner dish catchlight reflecting the electric-sky glow
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x67D5FF, alpha: 0.12, in: colorSpace),
            hexColor(0x67D5FF, alpha: 0.0, in: colorSpace),
        ],
        locations: [0.0, 1.0],
        center: CGPoint(x: topRect.midX + 70, y: topRect.minY - 8),
        radius: 260,
        endCenter: CGPoint(x: topRect.midX + 50, y: topRect.minY + 34)
    )

    // Crisp top-bevel catchlight rim around the matte keycap plateau
    let topRimRect = topRect.insetBy(dx: 3.0, dy: 3.0)
    let topRimPath = makeSquirclePath(in: topRimRect, exponent: 4.2, segments: 384)
    ctx.saveGState()
    ctx.addPath(topRimPath)
    ctx.setLineWidth(max(5.5, 1.1 / scale))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(0.94, 0.97, 1.0, 0.36, in: colorSpace),
            rgba(0.75, 0.84, 0.98, 0.09, in: colorSpace),
            rgba(0.45, 0.78, 0.98, 0.14, in: colorSpace),
        ],
        locations: [0.0, 0.50, 1.0],
        start: CGPoint(x: topRect.midX, y: topRect.maxY),
        end: CGPoint(x: topRect.midX, y: topRect.minY)
    )
    ctx.restoreGState()

    // -------------------------------------------------------------------------
    // 6. Engraved Keycap Legends ("文", "A", subtle swap cue)
    // -------------------------------------------------------------------------
    let cjkFontSize: CGFloat = isCompact ? 268 : 220
    let latinFontSize: CGFloat = isCompact ? 276 : 228

    let cjkFont = resolveFont(
        candidates: ["PingFangTC-Semibold", "PingFangSC-Semibold", "HiraginoSans-W6"],
        size: cjkFontSize,
        weight: .semibold
    )
    let latinFont = resolveFont(
        candidates: ["SFProRounded-Bold", "SFCompactRounded-Bold"],
        size: latinFontSize,
        weight: .bold,
        roundedFallback: true
    )

    let wenCenter = isCompact
        ? CGPoint(x: topRect.minX + topRect.width * 0.31, y: topRect.minY + topRect.height * 0.67)
        : CGPoint(x: topRect.minX + topRect.width * 0.30, y: topRect.minY + topRect.height * 0.69)

    let aCenter = isCompact
        ? CGPoint(x: topRect.minX + topRect.width * 0.69, y: topRect.minY + topRect.height * 0.31)
        : CGPoint(x: topRect.minX + topRect.width * 0.70, y: topRect.minY + topRect.height * 0.30)

    // Engraved "文" in luminous off-white (#F5F8FF) with crisp subtle recessed drop shadow
    drawCenteredGlyph(
        "文",
        center: wenCenter,
        font: cjkFont,
        color: hexColor(0xF5F8FF, in: colorSpace),
        context: ctx,
        shadowColor: rgba(0.02, 0.04, 0.08, 0.60, in: colorSpace),
        shadowOffset: CGSize(width: 0, height: -4 * scale),
        shadowBlur: 8 * scale
    )

    // Soft backlit cyan aura behind engraved "A"
    drawRadialGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            hexColor(0x38BDF8, alpha: isCompact ? 0.30 : 0.24, in: colorSpace),
            hexColor(0x38BDF8, alpha: 0.08, in: colorSpace),
            hexColor(0x38BDF8, alpha: 0.0, in: colorSpace),
        ],
        locations: [0.0, 0.50, 1.0],
        center: aCenter,
        radius: isCompact ? 172 : 156
    )

    // Engraved "A" in bright electric sky-cyan (#67D5FF) with refined backlit legend glow
    drawCenteredGlyph(
        "A",
        center: aCenter,
        font: latinFont,
        color: hexColor(0x67D5FF, in: colorSpace),
        context: ctx,
        shadowColor: hexColor(0x38BDF8, alpha: 0.56, in: colorSpace),
        shadowOffset: .zero,
        shadowBlur: 18 * scale
    )

    // Full-detail micro swap cue omitted at <= 32px for optical clarity
    if !isCompact {
        // Delicate micro curved swap cue tucked in bottom-left quadrant
        let swapCenter = CGPoint(
            x: topRect.minX + topRect.width * 0.25,
            y: topRect.minY + topRect.height * 0.25
        )
        drawCurvedSwapCue(
            in: ctx,
            center: swapCenter,
            radius: isMediumSmall ? 34 : 32,
            lineWidth: isMediumSmall ? 9.5 : 7.5,
            headLength: isMediumSmall ? 17 : 15,
            color: hexColor(0x93A1B8, alpha: isMediumSmall ? 0.72 : 0.62, in: colorSpace)
        )
    }

    ctx.restoreGState() // End top keycap face clip

    // -------------------------------------------------------------------------
    // 7. Outer Squircle Hairline Glass Rim Highlight & Crisp Contour
    // -------------------------------------------------------------------------
    let innerBorderRect = bodyRect.insetBy(dx: 3.5, dy: 3.5)
    let innerBorderPath = makeSquirclePath(in: innerBorderRect, exponent: 5.0)
    ctx.saveGState()
    ctx.addPath(innerBorderPath)
    ctx.setLineWidth(max(6.5, 1.15 / scale))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colorSpace: colorSpace,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.30, in: colorSpace),
            rgba(1.0, 1.0, 1.0, 0.06, in: colorSpace),
            rgba(0.60, 0.84, 1.0, 0.14, in: colorSpace),
        ],
        locations: [0.0, 0.48, 1.0],
        start: CGPoint(x: 512, y: bodyRect.maxY),
        end: CGPoint(x: 512, y: bodyRect.minY)
    )
    ctx.restoreGState()

    ctx.restoreGState() // End main squircle clip

    // Subtle outer hairline contour for crisp separation on dark and light wallpapers
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(rgba(0.0, 0.0, 0.0, 0.48, in: colorSpace))
    ctx.setLineWidth(max(2.5, 0.9 / scale))
    ctx.strokePath()
    ctx.restoreGState()

    // Encode exact point size (144 DPI for @2x, 72 DPI for @1x)
    let pointSize = CGFloat(pixels) / CGFloat(spec.scaleFactor)
    rep.size = NSSize(width: pointSize, height: pointSize)

    return rep.representation(using: .png, properties: [:])
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count == 2 else {
    fputs("Usage: \(args.first ?? "generate-icon.swift") <output.iconset>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)
let fm = FileManager.default

do {
    try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
    for spec in iconSpecs {
        guard let pngData = renderIcon(spec: spec) else {
            fputs("Error: Failed to render \(spec.filename)\n", stderr)
            exit(1)
        }
        let destination = outputDir.appendingPathComponent(spec.filename)
        try pngData.write(to: destination, options: .atomic)
    }
} catch {
    fputs("Error generating iconset: \(error)\n", stderr)
    exit(1)
}
