import Foundation
import Metal
import CoreGraphics
import CoreText
import BlueprintCore

/// Rasterizes crisp Retina CoreText node cards (titles, badges, file:line pills, syntax-colored code)
/// and edge label pills into cached `MTLTexture` tiles. Re-rasterizes only when content/size/theme changes.
public final class TextTextureCache: @unchecked Sendable {
    public struct CachedTexture {
        public let texture: MTLTexture
        public let worldWidth: Double
        public let worldHeight: Double
        public let lastUsedFrame: UInt64
    }

    private let device: MTLDevice
    private var nodeCache: [String: (hash: Int, entry: CachedTexture)] = [:]
    private var edgeLabelCache: [String: (hash: Int, entry: CachedTexture)] = [:]
    private var frameCounter: UInt64 = 0
    private let maxEntries = 600

    public init(device: MTLDevice) {
        self.device = device
    }

    public func beginFrame() {
        frameCounter += 1
        if frameCounter % 180 == 0 && (nodeCache.count + edgeLabelCache.count) > maxEntries {
            pruneOldEntries()
        }
    }

    public func invalidateAll() {
        nodeCache.removeAll()
        edgeLabelCache.removeAll()
    }

    public func textureForAnnotationBadge(
        elementId: String,
        text: String,
        accent: RGBAColor,
        theme: ThemeMode,
        palette: BlueprintPalette? = nil,
        backingScale: CGFloat
    ) -> CachedTexture? {
        guard !text.isEmpty else { return nil }
        let scale = max(2.0, min(3.0, backingScale))
        let cacheKey = "annbadge:\(elementId)"
        let pal = palette ?? BlueprintPalette.palette(for: theme)

        var hasher = Hasher()
        hasher.combine(text)
        hasher.combine(accent)
        hasher.combine(theme)
        hasher.combine(pal.surface)
        hasher.combine(ThemeRegistry.shared.revision)
        hasher.combine(Int(round(scale * 10)))
        let keyHash = hasher.finalize()

        if let existing = edgeLabelCache[cacheKey], existing.hash == keyHash {
            let updated = CachedTexture(
                texture: existing.entry.texture,
                worldWidth: existing.entry.worldWidth,
                worldHeight: existing.entry.worldHeight,
                lastUsedFrame: frameCounter
            )
            edgeLabelCache[cacheKey] = (keyHash, updated)
            return updated
        }

        let w = max(32.0, min(180.0, Double(text.count) * 5.8 + 14.0))
        let h = 18.0
        let pxW = max(1, Int(ceil(w * Double(scale))))
        let pxH = max(1, Int(ceil(h * Double(scale))))
        let bytesPerRow = pxW * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * pxH)
        let cs = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let pill = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        let path = CGPath(roundedRect: pill, cornerWidth: 4, cornerHeight: 4, transform: nil)
        let bg = theme == .blueprintDark
            ? RGBAColor(r: pal.surface.r * 0.7 + accent.r * 0.25, g: pal.surface.g * 0.7 + accent.g * 0.25, b: pal.surface.b * 0.7 + accent.b * 0.25, a: 0.96)
            : RGBAColor(r: pal.surface.r * 0.85 + accent.r * 0.15, g: pal.surface.g * 0.85 + accent.g * 0.15, b: pal.surface.b * 0.85 + accent.b * 0.15, a: 0.97)
        ctx.setFillColor(cg(bg))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(accent.withAlpha(0.9)))
        ctx.setLineWidth(1.1)
        ctx.addPath(path)
        ctx.strokePath()

        drawCenteredLine(ctx: ctx, text: text, cx: w * 0.5, cy: h * 0.5, maxWidth: w - 8, fontName: "Menlo-Bold", size: 8.8, color: accent)

        guard let tex = makeTexture(pixels: pixels, width: pxW, height: pxH) else { return nil }
        let entry = CachedTexture(texture: tex, worldWidth: w, worldHeight: h, lastUsedFrame: frameCounter)
        edgeLabelCache[cacheKey] = (keyHash, entry)
        return entry
    }

    public func textureForStateCaption(_ node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette? = nil, backingScale: CGFloat) -> CachedTexture? {
        guard node.shape == .circle || node.shape == .doubleCircle else { return nil }
        let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let scale = max(2.0, min(3.0, backingScale))
        let cacheKey = "statecap:\(node.id)"

        var hasher = Hasher()
        hasher.combine(title)
        hasher.combine(node.subtitle)
        hasher.combine(node.color)
        hasher.combine(node.customHex)
        hasher.combine(theme)
        hasher.combine(ThemeRegistry.shared.revision)
        hasher.combine(Int(round(scale * 10)))
        let keyHash = hasher.finalize()

        if let existing = nodeCache[cacheKey], existing.hash == keyHash {
            let updated = CachedTexture(
                texture: existing.entry.texture,
                worldWidth: existing.entry.worldWidth,
                worldHeight: existing.entry.worldHeight,
                lastUsedFrame: frameCounter
            )
            nodeCache[cacheKey] = (keyHash, updated)
            return updated
        }

        let palette = palette ?? BlueprintPalette.palette(for: theme)
        let accent = node.resolvedAccentColor(for: theme)
        let hasSub = (node.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let w = max(44.0, min(260.0, max(Double(title.count) * 6.5 + 18.0, hasSub ? Double(node.subtitle!.count) * 5.8 + 16.0 : 0)))
        let h = hasSub ? 32.0 : 21.0
        let pxW = max(1, Int(ceil(w * Double(scale))))
        let pxH = max(1, Int(ceil(h * Double(scale))))
        let bytesPerRow = pxW * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * pxH)
        let cs = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let pill = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        let path = CGPath(roundedRect: pill, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(cg(palette.surface.withAlpha(0.92)))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(accent.withAlpha(0.48)))
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        drawCenteredLine(ctx: ctx, text: title, cx: w * 0.5, cy: hasSub ? 10.5 : h * 0.5, maxWidth: w - 10, fontName: "Menlo-Bold", size: 10.5, color: palette.textPrimary)
        if hasSub, let sub = node.subtitle {
            drawCenteredLine(ctx: ctx, text: sub, cx: w * 0.5, cy: 23.0, maxWidth: w - 10, fontName: "Menlo-Regular", size: 9.0, color: palette.textSecondary)
        }

        guard let tex = makeTexture(pixels: pixels, width: pxW, height: pxH) else { return nil }
        let entry = CachedTexture(texture: tex, worldWidth: w, worldHeight: h, lastUsedFrame: frameCounter)
        nodeCache[cacheKey] = (keyHash, entry)
        return entry
    }

    public func textureForNode(_ node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette? = nil, backingScale: CGFloat) -> CachedTexture? {
        if node.shape == .circle || node.shape == .doubleCircle {
            return nil
        }

        let scale = max(2.0, min(3.0, backingScale))
        let resolvedPal = palette ?? BlueprintPalette.palette(for: theme)
        var hasher = Hasher()
        hasher.combine(node.title)
        hasher.combine(node.subtitle)
        hasher.combine(node.body)
        hasher.combine(node.kind)
        hasher.combine(node.shape)
        hasher.combine(node.color)
        hasher.combine(node.customHex)
        hasher.combine(node.codeRef)
        hasher.combine(node.language)
        hasher.combine(Int(round(node.width)))
        hasher.combine(Int(round(node.height)))
        hasher.combine(theme)
        hasher.combine(resolvedPal.textPrimary)
        hasher.combine(resolvedPal.surface)
        hasher.combine(ThemeRegistry.shared.revision)
        hasher.combine(Int(round(scale * 10)))
        let keyHash = hasher.finalize()

        if let existing = nodeCache[node.id], existing.hash == keyHash {
            let updated = CachedTexture(
                texture: existing.entry.texture,
                worldWidth: node.width,
                worldHeight: node.height,
                lastUsedFrame: frameCounter
            )
            nodeCache[node.id] = (keyHash, updated)
            return updated
        }

        guard let tex = rasterizeNode(node, theme: theme, palette: resolvedPal, scale: scale) else { return nil }
        let entry = CachedTexture(
            texture: tex,
            worldWidth: node.width,
            worldHeight: node.height,
            lastUsedFrame: frameCounter
        )
        nodeCache[node.id] = (keyHash, entry)
        return entry
    }

    public func textureForEdgeLabel(
        edgeId: String,
        label: String,
        accent: RGBAColor,
        theme: ThemeMode,
        palette: BlueprintPalette? = nil,
        backingScale: CGFloat
    ) -> CachedTexture? {
        guard !label.isEmpty else { return nil }
        let scale = max(2.0, min(3.0, backingScale))
        let resolvedPal = palette ?? BlueprintPalette.palette(for: theme)
        var hasher = Hasher()
        hasher.combine(label)
        hasher.combine(accent)
        hasher.combine(theme)
        hasher.combine(resolvedPal.surface)
        hasher.combine(resolvedPal.textPrimary)
        hasher.combine(ThemeRegistry.shared.revision)
        hasher.combine(Int(round(scale * 10)))
        let keyHash = hasher.finalize()

        if let existing = edgeLabelCache[edgeId], existing.hash == keyHash {
            let updated = CachedTexture(
                texture: existing.entry.texture,
                worldWidth: existing.entry.worldWidth,
                worldHeight: existing.entry.worldHeight,
                lastUsedFrame: frameCounter
            )
            edgeLabelCache[edgeId] = (keyHash, updated)
            return updated
        }

        guard let (tex, w, h) = rasterizeEdgeLabel(label: label, accent: accent, palette: resolvedPal, scale: scale) else {
            return nil
        }
        let entry = CachedTexture(texture: tex, worldWidth: w, worldHeight: h, lastUsedFrame: frameCounter)
        edgeLabelCache[edgeId] = (keyHash, entry)
        return entry
    }

    private func pruneOldEntries() {
        let cutoff = frameCounter > 240 ? frameCounter - 240 : 0
        nodeCache = nodeCache.filter { $0.value.entry.lastUsedFrame >= cutoff }
        edgeLabelCache = edgeLabelCache.filter { $0.value.entry.lastUsedFrame >= cutoff }
    }

    // MARK: - CoreText Rasterizers

    private func rasterizeNode(_ node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette, scale: CGFloat) -> MTLTexture? {
        let w = max(24.0, min(1400.0, node.width))
        let h = max(24.0, min(1400.0, node.height))
        let pxW = max(1, Int(ceil(w * Double(scale))))
        let pxH = max(1, Int(ceil(h * Double(scale))))

        let bytesPerRow = pxW * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * pxH)
        let cs = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        // Flip to top-left origin in world points
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let accent = node.customHex.flatMap({ $0.isEmpty ? nil : RGBAColor(hex: $0) }) ?? palette.accent(for: node.color, fallbackTheme: theme)

        switch node.shape {
        case .container:
            drawSingleLine(
                ctx: ctx,
                text: node.title.uppercased(),
                x: 13,
                y: 11,
                maxWidth: w - 110,
                fontName: "Menlo-Bold",
                size: 11.0,
                color: accent
            )
            if let sub = node.subtitle, !sub.isEmpty {
                drawRightAlignedLine(
                    ctx: ctx,
                    text: sub,
                    rightX: w - 12,
                    y: 11.5,
                    fontName: "Menlo-Regular",
                    size: 9.5,
                    color: palette.textMuted
                )
            }

        case .pill, .diamond:
            let hasSub = (node.subtitle?.isEmpty == false)
            let centerY = h * 0.5 - (hasSub ? 7 : 0)
            drawCenteredLine(
                ctx: ctx,
                text: node.title,
                cx: w * 0.5,
                cy: centerY,
                maxWidth: w - 28,
                fontName: "Menlo-Bold",
                size: 12.0,
                color: palette.textPrimary
            )
            if let sub = node.subtitle, !sub.isEmpty {
                drawCenteredLine(
                    ctx: ctx,
                    text: sub,
                    cx: w * 0.5,
                    cy: centerY + 15,
                    maxWidth: w - 32,
                    fontName: "Menlo-Regular",
                    size: 9.5,
                    color: palette.textSecondary
                )
            }

        default:
            let padLeft: Double = node.shape == .blueprint ? 14 : 12
            let contentW = max(40.0, w - padLeft - 12)
            var cursorY: Double = node.shape == .cylinder ? 24 : 10

            // Top micro-header row: [KIND BADGE] ..... [file:line badge]
            let badgeText = node.kind.shortBadge
            drawPillBadge(
                ctx: ctx,
                text: badgeText,
                x: padLeft,
                y: cursorY,
                bg: accent.withAlpha(theme == .blueprintDark ? 0.18 : 0.14),
                border: accent.withAlpha(0.45),
                textColor: accent
            )

            if let ref = node.codeRef {
                let refText = ref.displayBadge
                drawRightAlignedLine(
                    ctx: ctx,
                    text: refText,
                    rightX: w - 12,
                    y: cursorY + 2.5,
                    fontName: "Menlo-Regular",
                    size: 9.0,
                    color: accent.withAlpha(0.92)
                )
            }

            cursorY += 21

            // Title (SF Mono / Menlo Bold)
            drawSingleLine(
                ctx: ctx,
                text: node.title,
                x: padLeft,
                y: cursorY,
                maxWidth: contentW,
                fontName: "Menlo-Bold",
                size: 12.5,
                color: palette.textPrimary
            )
            cursorY += 18

            // Subtitle
            if let sub = node.subtitle, !sub.isEmpty, cursorY < h - 14 {
                drawSingleLine(
                    ctx: ctx,
                    text: sub,
                    x: padLeft,
                    y: cursorY,
                    maxWidth: contentW,
                    fontName: "Menlo-Regular",
                    size: 10.0,
                    color: palette.textSecondary
                )
                cursorY += 15
            }

            // Body / Code Snippet
            if let body = node.body, !body.isEmpty, cursorY < h - 14 {
                if node.kind == .codeSnippet {
                    // Draw subtle recessed code tray
                    let trayRect = CGRect(x: padLeft - 2, y: cursorY + 2, width: contentW + 4, height: max(16, h - cursorY - 10))
                    let trayPath = CGPath(roundedRect: trayRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                    ctx.setFillColor(cg(theme == .blueprintDark ? RGBAColor(hex: "#060A12", alpha: 0.78) : RGBAColor(hex: "#EEF2F7", alpha: 0.9)))
                    ctx.addPath(trayPath)
                    ctx.fillPath()
                    cursorY += 7
                    let codeLines = body.split(separator: "\n", omittingEmptySubsequences: false)
                    for (idx, rawLine) in codeLines.enumerated() {
                        if cursorY + 13 > h - 8 { break }
                        let lineNum = String(format: "%2d ", idx + 1)
                        drawSingleLine(ctx: ctx, text: lineNum, x: padLeft + 2, y: cursorY, maxWidth: 24, fontName: "Menlo-Regular", size: 9.5, color: palette.textMuted)
                        drawSyntaxHighlightedLine(
                            ctx: ctx,
                            code: String(rawLine),
                            x: padLeft + 24,
                            y: cursorY,
                            maxWidth: max(20, contentW - 26),
                            theme: theme,
                            palette: palette
                        )
                        cursorY += 14.5
                    }
                } else {
                    let bodyLines = wrapText(body, maxCharsPerLine: max(18, Int(contentW / 6.3)))
                    for line in bodyLines {
                        if cursorY + 13 > h - 8 { break }
                        drawSingleLine(
                            ctx: ctx,
                            text: line,
                            x: padLeft,
                            y: cursorY,
                            maxWidth: contentW,
                            fontName: "Menlo-Regular",
                            size: 10.0,
                            color: palette.textSecondary
                        )
                        cursorY += 14.5
                    }
                }
            }
        }

        return makeTexture(pixels: pixels, width: pxW, height: pxH)
    }

    private func rasterizeEdgeLabel(
        label: String,
        accent: RGBAColor,
        palette: BlueprintPalette,
        scale: CGFloat
    ) -> (MTLTexture, Double, Double)? {
        let w = max(38.0, min(260.0, Double(label.count) * 6.4 + 18.0))
        let h = 22.0
        let pxW = max(1, Int(ceil(w * Double(scale))))
        let pxH = max(1, Int(ceil(h * Double(scale))))

        let bytesPerRow = pxW * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * pxH)
        let cs = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let pill = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        let path = CGPath(roundedRect: pill, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(cg(palette.surface.withAlpha(0.95)))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(accent.withAlpha(0.65)))
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        drawCenteredLine(
            ctx: ctx,
            text: label,
            cx: w * 0.5,
            cy: h * 0.5,
            maxWidth: w - 10,
            fontName: "Menlo-Regular",
            size: 10.0,
            color: palette.textPrimary
        )

        guard let tex = makeTexture(pixels: pixels, width: pxW, height: pxH) else { return nil }
        return (tex, w, h)
    }

    private func makeTexture(pixels: [UInt8], width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        pixels.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: width * 4
                )
            }
        }
        return tex
    }

    // MARK: - CoreText Drawing Primitives

    private func drawPillBadge(
        ctx: CGContext,
        text: String,
        x: Double,
        y: Double,
        bg: RGBAColor,
        border: RGBAColor,
        textColor: RGBAColor
    ) {
        let w = Double(text.count) * 6.0 + 10.0
        let h = 15.0
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
        ctx.setFillColor(cg(bg))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(border))
        ctx.setLineWidth(0.75)
        ctx.addPath(path)
        ctx.strokePath()
        drawCenteredLine(ctx: ctx, text: text, cx: x + w * 0.5, cy: y + h * 0.5, maxWidth: w - 4, fontName: "Menlo-Bold", size: 8.5, color: textColor)
    }

    private func drawSingleLine(
        ctx: CGContext,
        text: String,
        x: Double,
        y: Double,
        maxWidth: Double,
        fontName: String,
        size: CGFloat,
        color: RGBAColor
    ) {
        let clipped = truncate(text, maxWidth: maxWidth, charWidth: Double(size) * 0.62)
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, clipped as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(x), y: CGFloat(y) + size * 0.92)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawRightAlignedLine(
        ctx: CGContext,
        text: String,
        rightX: Double,
        y: Double,
        fontName: String,
        size: CGFloat,
        color: RGBAColor
    ) {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(rightX) - CGFloat(width), y: CGFloat(y) + size * 0.92)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawCenteredLine(
        ctx: CGContext,
        text: String,
        cx: Double,
        cy: Double,
        maxWidth: Double,
        fontName: String,
        size: CGFloat,
        color: RGBAColor
    ) {
        let clipped = truncate(text, maxWidth: maxWidth, charWidth: Double(size) * 0.62)
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, clipped as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(cx) - CGFloat(width) * 0.5, y: CGFloat(cy) + size * 0.36)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawSyntaxHighlightedLine(
        ctx: CGContext,
        code: String,
        x: Double,
        y: Double,
        maxWidth: Double,
        theme: ThemeMode,
        palette: BlueprintPalette
    ) {
        let clipped = truncate(code, maxWidth: maxWidth, charWidth: 5.9)
        let font = CTFontCreateWithName("Menlo-Regular" as CFString, 9.5, nil)
        let attr = NSMutableAttributedString(string: clipped, attributes: [
            .font: font,
            .foregroundColor: cg(palette.textPrimary)
        ])

        let trimmed = clipped.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            attr.addAttribute(.foregroundColor, value: cg(palette.textMuted), range: NSRange(location: 0, length: attr.length))
        } else {
            let kwColor = cg(SemanticColor.violet.accent(for: theme))
            let typeColor = cg(SemanticColor.cyan.accent(for: theme))
            let strColor = cg(SemanticColor.emerald.accent(for: theme))
            let numColor = cg(SemanticColor.amber.accent(for: theme))

            let keywords = ["func", "struct", "class", "enum", "actor", "protocol", "let", "var", "return", "async", "await", "import", "public", "private", "if", "else", "guard", "for", "while", "switch", "case", "def", "const", "export", "fn", "pub", "impl", "type", "interface"]
            let ns = clipped as NSString
            let pattern = #""[^"]*"|\b[A-Z][A-Za-z0-9_]*\b|\b\d+(\.\d+)?\b|\b[a-z_][a-zA-Z0-9_]*\b"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let matches = regex.matches(in: clipped, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let token = ns.substring(with: m.range)
                    if token.hasPrefix("\"") {
                        attr.addAttribute(.foregroundColor, value: strColor, range: m.range)
                    } else if let first = token.first, first.isNumber {
                        attr.addAttribute(.foregroundColor, value: numColor, range: m.range)
                    } else if keywords.contains(token) {
                        attr.addAttribute(.foregroundColor, value: kwColor, range: m.range)
                    } else if let first = token.first, first.isUppercase {
                        attr.addAttribute(.foregroundColor, value: typeColor, range: m.range)
                    }
                }
            }
        }

        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(x), y: CGFloat(y) + 9.0)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func truncate(_ s: String, maxWidth: Double, charWidth: Double) -> String {
        let maxChars = max(4, Int(floor(maxWidth / max(1.0, charWidth))))
        if s.count <= maxChars { return s }
        return String(s.prefix(maxChars - 1)) + "…"
    }

    private func wrapText(_ text: String, maxCharsPerLine: Int) -> [String] {
        var result: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(rawLine)
            if s.count <= maxCharsPerLine {
                result.append(s)
            } else {
                var current = ""
                for word in s.split(separator: " ") {
                    if current.isEmpty {
                        current = String(word)
                    } else if current.count + 1 + word.count <= maxCharsPerLine {
                        current += " " + word
                    } else {
                        result.append(current)
                        current = String(word)
                    }
                }
                if !current.isEmpty { result.append(current) }
            }
        }
        return result
    }

    private func cg(_ c: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
    }
}
