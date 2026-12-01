import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

public enum PNGExporter {
    public enum ExportError: Error, LocalizedError {
        case contextCreationFailed
        case imageCreationFailed
        case encodingFailed

        public var errorDescription: String? {
            switch self {
            case .contextCreationFailed: return "Failed to allocate CoreGraphics bitmap context."
            case .imageCreationFailed: return "Failed to snapshot CGImage."
            case .encodingFailed: return "Failed to encode PNG output."
            }
        }
    }

    /// Renders a crisp 2x Retina PNG of the entire document directly via CoreGraphics (works headless too).
    public static func export(_ document: CanvasDocument, scale: CGFloat = 2.0, padding: Double = 68) throws -> Data {
        let palette = BlueprintPalette.palette(for: document.theme)
        let routed = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
        let bbox = expandedBoundingBox(document: document, routed: routed)

        let worldW = max(320.0, min(6000.0, ceil(bbox.width + padding * 2)))
        let worldH = max(240.0, min(6000.0, ceil(bbox.height + padding * 2)))
        let pxW = Int(ceil(worldW * Double(scale)))
        let pxH = Int(ceil(worldH * Double(scale)))

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ExportError.contextCreationFailed
        }

        // Flip to top-left origin matching world coordinates
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        // Background
        ctx.setFillColor(cg(palette.canvasBackground))
        ctx.fill(CGRect(x: 0, y: 0, width: worldW, height: worldH))

        let originX = bbox.minX - padding
        let originY = bbox.minY - padding
        ctx.translateBy(x: CGFloat(-originX), y: CGFloat(-originY))

        // Blueprint grid honoring config.toml [grid] enabled / style / weight / opacity
        let gridCfg = ThemeRegistry.shared.config.grid
        if gridCfg.isVisible {
            let gOp = Float(gridCfg.opacity)
            let startGX = floor(originX / 100.0) * 100.0
            let startGY = floor(originY / 100.0) * 100.0

            if gridCfg.style == .dots {
                let dotR = CGFloat(1.0 * gridCfg.weight)
                ctx.setFillColor(cg(palette.gridMajor.withAlpha(palette.gridMajor.a * gOp)))
                var gx = floor(originX / 20.0) * 20.0
                while gx <= originX + worldW {
                    var gy = floor(originY / 20.0) * 20.0
                    while gy <= originY + worldH {
                        ctx.fillEllipse(in: CGRect(x: CGFloat(gx) - dotR, y: CGFloat(gy) - dotR, width: dotR * 2, height: dotR * 2))
                        gy += 20.0
                    }
                    gx += 20.0
                }
            } else {
                if gridCfg.style == .lines {
                    ctx.setStrokeColor(cg(palette.gridMinor.withAlpha(palette.gridMinor.a * gOp * 0.55)))
                    ctx.setLineWidth(CGFloat(0.5 * gridCfg.weight))
                    var mx = floor(originX / 20.0) * 20.0
                    while mx <= originX + worldW {
                        ctx.move(to: CGPoint(x: mx, y: originY))
                        ctx.addLine(to: CGPoint(x: mx, y: originY + worldH))
                        mx += 20.0
                    }
                    var my = floor(originY / 20.0) * 20.0
                    while my <= originY + worldH {
                        ctx.move(to: CGPoint(x: originX, y: my))
                        ctx.addLine(to: CGPoint(x: originX + worldW, y: my))
                        my += 20.0
                    }
                    ctx.strokePath()
                }

                ctx.setStrokeColor(cg(palette.gridMajor.withAlpha(palette.gridMajor.a * gOp)))
                ctx.setLineWidth(CGFloat(0.75 * gridCfg.weight))
                var gx = startGX
                while gx <= originX + worldW {
                    ctx.move(to: CGPoint(x: gx, y: originY))
                    ctx.addLine(to: CGPoint(x: gx, y: originY + worldH))
                    gx += 100.0
                }
                var gy = startGY
                while gy <= originY + worldH {
                    ctx.move(to: CGPoint(x: originX, y: gy))
                    ctx.addLine(to: CGPoint(x: originX + worldW, y: gy))
                    gy += 100.0
                }
                ctx.strokePath()
            }
        }

        let containers = document.nodes.filter { $0.kind.isContainer }
        let leaves = document.nodes.filter { !$0.kind.isContainer }

        // Pass 1: Container groups
        for node in containers { drawNode(ctx: ctx, node: node, theme: document.theme, palette: palette) }

        // Pass 2: Edge lines & arrowheads (labels drawn in Pass 4 above leaf nodes!)
        for edge in document.edges {
            if let r = routed[edge.id] {
                drawEdgePath(ctx: ctx, edge: edge, routed: r, theme: document.theme)
            }
        }

        // Pass 3: Leaf nodes
        for node in leaves { drawNode(ctx: ctx, node: node, theme: document.theme, palette: palette) }

        // Pass 4: Edge label pills on top of everything so labels are never occluded
        for edge in document.edges {
            if let r = routed[edge.id] {
                drawEdgeLabel(ctx: ctx, edge: edge, routed: r, theme: document.theme, palette: palette)
            }
        }

        guard let image = ctx.makeImage() else { throw ExportError.imageCreationFailed }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError.encodingFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.encodingFailed }
        return mutableData as Data
    }

    private static func expandedBoundingBox(document: CanvasDocument, routed: [String: RoutedEdge]) -> Rect2D {
        var box = document.boundingBox() ?? Rect2D(x: 0, y: 0, width: 800, height: 600)
        // Include external captions under initialState/finalState circles
        for n in document.nodes where (n.shape == .circle || n.shape == .doubleCircle) && !n.title.isEmpty {
            let capW = max(60.0, Double(n.title.count) * 7.0 + 16.0)
            let capH = (n.subtitle?.isEmpty == false) ? 36.0 : 22.0
            let capRect = Rect2D(x: n.center.x - capW * 0.5, y: n.y + n.height + 4, width: capW, height: capH)
            box = box.union(capRect)
        }
        // Include routed edge detour channels & label positions
        for r in routed.values {
            for pt in r.points {
                box = box.union(Rect2D(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20))
            }
            box = box.union(Rect2D(x: r.labelPosition.x - 40, y: r.labelPosition.y - 14, width: 80, height: 28))
        }
        return box
    }

    private static func drawNode(ctx: CGContext, node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette) {
        let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
        let accent = node.resolvedAccentColor(for: theme)
        let fill = node.resolvedFillColor(for: theme)

        ctx.saveGState()
        switch node.shape {
        case .container:
            let path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.setFillColor(cg(fill))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(cg(accent.withAlpha(0.55)))
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.addPath(path)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.clip(to: rect)
            drawText(ctx: ctx, text: node.title.uppercased(), x: node.x + 12, y: node.y + 10, maxWidth: node.width - 24, size: 11, bold: true, color: accent)

        case .pill:
            let r = min(rect.width, rect.height) * 0.5
            let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.setFillColor(cg(fill))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(cg(accent))
            ctx.setLineWidth(1.6)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.clip()
            let hasSub = (node.subtitle?.isEmpty == false)
            drawCenteredText(ctx: ctx, text: node.title, cx: rect.midX, cy: rect.midY - (hasSub ? 7 : 0), maxWidth: node.width - 24, size: 12, bold: true, color: palette.textPrimary)
            if let sub = node.subtitle, !sub.isEmpty {
                drawCenteredText(ctx: ctx, text: sub, cx: rect.midX, cy: rect.midY + 9, maxWidth: node.width - 28, size: 9.5, bold: false, color: palette.textSecondary)
            }

        case .diamond:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
            ctx.setFillColor(cg(fill))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(cg(accent))
            ctx.setLineWidth(1.6)
            ctx.addPath(path)
            ctx.strokePath()
            drawCenteredText(ctx: ctx, text: node.title, cx: rect.midX, cy: rect.midY, maxWidth: node.width - 22, size: 11.5, bold: true, color: palette.textPrimary)

        case .circle:
            let r = min(rect.width, rect.height) * 0.45
            let cRect = CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2)
            ctx.setFillColor(cg(accent))
            ctx.fillEllipse(in: cRect)
            drawStateCircleCaption(ctx: ctx, node: node, accent: accent, palette: palette)

        case .doubleCircle:
            let r = min(rect.width, rect.height) * 0.46
            let outer = CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2)
            ctx.setFillColor(cg(fill))
            ctx.fillEllipse(in: outer)
            ctx.setStrokeColor(cg(accent))
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: outer)
            let ir = r * 0.58
            ctx.setFillColor(cg(accent))
            ctx.fillEllipse(in: CGRect(x: rect.midX - ir, y: rect.midY - ir, width: ir * 2, height: ir * 2))
            drawStateCircleCaption(ctx: ctx, node: node, accent: accent, palette: palette)

        default:
            let r: CGFloat = node.shape == .rounded ? 8 : 3
            let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.setFillColor(cg(fill))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(cg(accent.withAlpha(0.78)))
            ctx.setLineWidth(1.4)
            ctx.addPath(path)
            ctx.strokePath()

            // Clip interior content cleanly so no text ever overflows card boundaries
            ctx.addPath(path)
            ctx.clip()

            if node.shape == .blueprint {
                ctx.setFillColor(cg(accent))
                ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: 3.5, height: rect.height))
            }

            let padLeft = node.shape == .blueprint ? 14.0 : 12.0
            let contentW = max(36.0, node.width - padLeft - 12.0)
            var cursorY = node.y + (node.shape == .cylinder ? 24.0 : 10.0)

            drawText(ctx: ctx, text: node.kind.shortBadge, x: node.x + padLeft, y: cursorY, maxWidth: contentW * 0.45, size: 9.0, bold: true, color: accent)
            if let ref = node.codeRef {
                drawRightAlignedText(ctx: ctx, text: ref.displayBadge, rightX: node.x + node.width - 12, y: cursorY, maxWidth: contentW * 0.6, size: 9.0, color: accent.withAlpha(0.9))
            }
            cursorY += 17.0

            drawText(ctx: ctx, text: node.title, x: node.x + padLeft, y: cursorY, maxWidth: contentW, size: 12.5, bold: true, color: palette.textPrimary)
            cursorY += 18.0

            if let sub = node.subtitle, !sub.isEmpty, cursorY < node.y + node.height - 10 {
                drawText(ctx: ctx, text: sub, x: node.x + padLeft, y: cursorY, maxWidth: contentW, size: 10.0, bold: false, color: palette.textSecondary)
                cursorY += 15.0
            }

            if let body = node.body, !body.isEmpty, cursorY < node.y + node.height - 10 {
                if node.kind == .codeSnippet {
                    let trayRect = CGRect(x: node.x + padLeft - 2, y: cursorY + 1, width: contentW + 4, height: max(16, node.y + node.height - cursorY - 9))
                    let trayPath = CGPath(roundedRect: trayRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                    ctx.setFillColor(cg(theme == .blueprintDark ? RGBAColor(hex: "#060A12", alpha: 0.78) : RGBAColor(hex: "#EEF2F7", alpha: 0.9)))
                    ctx.addPath(trayPath)
                    ctx.fillPath()
                    cursorY += 6.0
                }
                let maxChars = max(14, Int(floor(contentW / 6.2)))
                let wrapped = wrapText(body, maxCharsPerLine: maxChars)
                for line in wrapped.prefix(10) {
                    if cursorY + 12 > node.y + node.height - 6 { break }
                    drawText(ctx: ctx, text: line, x: node.x + padLeft, y: cursorY, maxWidth: contentW, size: 9.8, bold: false, color: palette.textSecondary)
                    cursorY += 14.0
                }
            }
        }
        ctx.restoreGState()
    }

    private static func drawStateCircleCaption(ctx: CGContext, node: CanvasNode, accent: RGBAColor, palette: BlueprintPalette) {
        let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let cx = CGFloat(node.x + node.width * 0.5)
        let topY = CGFloat(node.y + node.height + 6.0)
        let hasSub = (node.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)

        let titleW = Double(title.count) * 6.5 + 16.0
        let subW = hasSub ? Double(node.subtitle!.count) * 5.8 + 14.0 : 0.0
        let pillW = CGFloat(max(44.0, min(260.0, max(titleW, subW))))
        let pillH: CGFloat = hasSub ? 32.0 : 20.0
        let pillRect = CGRect(x: cx - pillW * 0.5, y: topY, width: pillW, height: pillH)
        let path = CGPath(roundedRect: pillRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(cg(palette.surface.withAlpha(0.92)))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(accent.withAlpha(0.45)))
        ctx.setLineWidth(0.9)
        ctx.addPath(path)
        ctx.strokePath()

        drawCenteredText(ctx: ctx, text: title, cx: cx, cy: topY + (hasSub ? 10.0 : 10.0), maxWidth: Double(pillW) - 10, size: 10.5, bold: true, color: palette.textPrimary)
        if hasSub, let sub = node.subtitle {
            drawCenteredText(ctx: ctx, text: sub, cx: cx, cy: topY + 23.0, maxWidth: Double(pillW) - 10, size: 9.0, bold: false, color: palette.textSecondary)
        }
    }

    private static func drawEdgePath(ctx: CGContext, edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode) {
        guard routed.points.count >= 2 else { return }
        let color = edge.resolvedColor(for: theme)
        ctx.saveGState()
        ctx.setStrokeColor(cg(color))
        ctx.setLineWidth(CGFloat(edge.strokeWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if edge.lineStyle == .dashed {
            ctx.setLineDash(phase: 0, lengths: [7, 5])
        } else if edge.lineStyle == .dotted {
            ctx.setLineDash(phase: 0, lengths: [2, 4])
        }
        ctx.move(to: CGPoint(x: routed.points[0].x, y: routed.points[0].y))
        for pt in routed.points.dropFirst() {
            ctx.addLine(to: CGPoint(x: pt.x, y: pt.y))
        }
        ctx.strokePath()

        if edge.toArrow != .none, let tip = routed.points.last {
            ctx.setLineDash(phase: 0, lengths: [])
            let dir = routed.endTangent
            let perp = Point2D(x: -dir.y, y: dir.x)
            let base = Point2D(x: tip.x - dir.x * 10, y: tip.y - dir.y * 10)
            let p1 = Point2D(x: base.x + perp.x * 4.5, y: base.y + perp.y * 4.5)
            let p2 = Point2D(x: base.x - perp.x * 4.5, y: base.y - perp.y * 4.5)
            ctx.setFillColor(cg(color))
            ctx.move(to: CGPoint(x: tip.x, y: tip.y))
            ctx.addLine(to: CGPoint(x: p1.x, y: p1.y))
            ctx.addLine(to: CGPoint(x: p2.x, y: p2.y))
            ctx.closePath()
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private static func drawEdgeLabel(ctx: CGContext, edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode, palette: BlueprintPalette) {
        guard let label = edge.label, !label.isEmpty else { return }
        let color = edge.resolvedColor(for: theme)
        ctx.saveGState()
        let w = max(38.0, min(260.0, Double(label.count) * 6.5 + 16.0))
        let r = CGRect(x: routed.labelPosition.x - w * 0.5, y: routed.labelPosition.y - 10, width: w, height: 20)
        let path = CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(cg(palette.surface.withAlpha(0.96)))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(cg(color.withAlpha(0.65)))
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.strokePath()
        drawCenteredText(ctx: ctx, text: label, cx: r.midX, cy: r.midY, maxWidth: w - 8, size: 10, bold: false, color: palette.textPrimary)
        ctx.restoreGState()
    }

    private static func drawText(ctx: CGContext, text: String, x: Double, y: Double, maxWidth: Double, size: CGFloat, bold: Bool, color: RGBAColor) {
        let clipped = truncate(text, maxWidth: maxWidth, charWidth: Double(size) * 0.62)
        let font = CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo-Regular") as CFString, size, nil)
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

    private static func drawRightAlignedText(ctx: CGContext, text: String, rightX: Double, y: Double, maxWidth: Double, size: CGFloat, color: RGBAColor) {
        let clipped = truncate(text, maxWidth: maxWidth, charWidth: Double(size) * 0.62)
        let font = CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, clipped as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(rightX) - CGFloat(width), y: CGFloat(y) + size * 0.92)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawCenteredText(ctx: CGContext, text: String, cx: CGFloat, cy: CGFloat, maxWidth: Double, size: CGFloat, bold: Bool, color: RGBAColor) {
        let clipped = truncate(text, maxWidth: maxWidth, charWidth: Double(size) * 0.62)
        let font = CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo-Regular") as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, clipped as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.translateBy(x: cx - CGFloat(width) * 0.5, y: cy + size * 0.36)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func truncate(_ s: String, maxWidth: Double, charWidth: Double) -> String {
        let maxChars = max(3, Int(floor(maxWidth / max(1.0, charWidth))))
        if s.count <= maxChars { return s }
        return String(s.prefix(maxChars - 1)) + "…"
    }

    private static func wrapText(_ text: String, maxCharsPerLine: Int) -> [String] {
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

    private static func cg(_ c: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
    }
}
