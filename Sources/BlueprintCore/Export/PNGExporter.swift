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
    public static func export(_ document: CanvasDocument, scale: CGFloat = 2.0, padding: Double = 60) throws -> Data {
        let palette = BlueprintPalette.palette(for: document.theme)
        let routed = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
        let bbox = document.boundingBox() ?? Rect2D(x: 0, y: 0, width: 800, height: 600)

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

        // Subtle blueprint major grid
        ctx.setStrokeColor(cg(palette.gridMajor))
        ctx.setLineWidth(0.75)
        let startGX = floor(originX / 100.0) * 100.0
        let startGY = floor(originY / 100.0) * 100.0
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

        let containers = document.nodes.filter { $0.kind.isContainer }
        let leaves = document.nodes.filter { !$0.kind.isContainer }

        for node in containers { drawNode(ctx: ctx, node: node, theme: document.theme, palette: palette) }
        for edge in document.edges {
            if let r = routed[edge.id] {
                drawEdge(ctx: ctx, edge: edge, routed: r, theme: document.theme, palette: palette)
            }
        }
        for node in leaves { drawNode(ctx: ctx, node: node, theme: document.theme, palette: palette) }

        guard let image = ctx.makeImage() else { throw ExportError.imageCreationFailed }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError.encodingFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.encodingFailed }
        return mutableData as Data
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
            drawText(ctx: ctx, text: node.title.uppercased(), x: node.x + 12, y: node.y + 10, size: 11, bold: true, color: accent)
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
            drawCenteredText(ctx: ctx, text: node.title, cx: rect.midX, cy: rect.midY, size: 12, bold: true, color: palette.textPrimary)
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
            drawCenteredText(ctx: ctx, text: node.title, cx: rect.midX, cy: rect.midY, size: 11.5, bold: true, color: palette.textPrimary)
        case .circle:
            let r = min(rect.width, rect.height) * 0.45
            let cRect = CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2)
            ctx.setFillColor(cg(accent))
            ctx.fillEllipse(in: cRect)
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
            ctx.setFillColor(cg(accent))
            ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: 3.5, height: rect.height))
            drawText(ctx: ctx, text: node.kind.shortBadge, x: node.x + 12, y: node.y + 10, size: 9, bold: true, color: accent)
            drawText(ctx: ctx, text: node.title, x: node.x + 12, y: node.y + 26, size: 12.5, bold: true, color: palette.textPrimary)
            if let sub = node.subtitle, !sub.isEmpty {
                drawText(ctx: ctx, text: sub, x: node.x + 12, y: node.y + 44, size: 10, bold: false, color: palette.textSecondary)
            }
        }
        ctx.restoreGState()
    }

    private static func drawEdge(ctx: CGContext, edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode, palette: BlueprintPalette) {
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

        if let label = edge.label, !label.isEmpty {
            let w = max(36.0, Double(label.count) * 6.8 + 14.0)
            let r = CGRect(x: routed.labelPosition.x - w * 0.5, y: routed.labelPosition.y - 10, width: w, height: 20)
            let path = CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.setFillColor(cg(palette.surface))
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(cg(color.withAlpha(0.55)))
            ctx.setLineWidth(1)
            ctx.addPath(path)
            ctx.strokePath()
            drawCenteredText(ctx: ctx, text: label, cx: r.midX, cy: r.midY, size: 10, bold: false, color: palette.textPrimary)
        }
        ctx.restoreGState()
    }

    private static func drawText(ctx: CGContext, text: String, x: Double, y: Double, size: CGFloat, bold: Bool, color: RGBAColor) {
        let font = CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo-Regular") as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        // Flip back locally for upright CoreText drawing
        ctx.translateBy(x: CGFloat(x), y: CGFloat(y) + size)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawCenteredText(ctx: CGContext, text: String, cx: CGFloat, cy: CGFloat, size: CGFloat, bold: Bool, color: RGBAColor) {
        let font = CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo-Regular") as CFString, size, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: cg(color)
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.saveGState()
        ctx.translateBy(x: cx - bounds.width * 0.5, y: cy + bounds.height * 0.35)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func cg(_ c: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
    }
}
