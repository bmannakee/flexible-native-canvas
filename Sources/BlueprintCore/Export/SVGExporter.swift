import Foundation

public enum SVGExporter {
    public static func export(
        _ document: CanvasDocument,
        padding: Double = 68,
        includeGrid: Bool = true,
        palette customPalette: BlueprintPalette? = nil,
        grid customGrid: GridConfig? = nil,
        nodeAnnotations: [String: ElementAnnotation] = [:],
        edgeAnnotations: [String: ElementAnnotation] = [:]
    ) -> String {
        let palette = customPalette ?? BlueprintPalette.palette(for: document.theme)
        let routed = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
        let bbox = expandedBoundingBox(document: document, routed: routed)

        let vx = floor(bbox.minX - padding)
        let vy = floor(bbox.minY - padding)
        let vw = ceil(bbox.width + padding * 2)
        let vh = ceil(bbox.height + padding * 2)

        let containers = document.nodes.filter { $0.kind.isContainer }.sorted { $0.zIndex < $1.zIndex }
        let leaves = document.nodes.filter { !$0.kind.isContainer }.sorted { $0.zIndex < $1.zIndex }

        var clipDefs = ""
        for node in leaves where node.shape != .circle && node.shape != .doubleCircle {
            clipDefs += "\n    <clipPath id=\"clip-\(safeAttrId(node.id))\"><rect x=\"\(fmt(node.x + 2))\" y=\"\(fmt(node.y + 2))\" width=\"\(fmt(max(4, node.width - 4)))\" height=\"\(fmt(max(4, node.height - 4)))\" rx=\"3\"/></clipPath>"
        }

        let gridCfg = customGrid ?? ThemeRegistry.shared.config.grid
        let drawGrid = includeGrid && gridCfg.isVisible
        let gOp = Float(gridCfg.opacity)
        let dotR = 0.85 * gridCfg.weight
        let majorW = 0.75 * gridCfg.weight
        let minorW = 0.55 * gridCfg.weight

        let minorPatternContent: String
        switch gridCfg.style {
        case .lines:
            minorPatternContent = "<path d=\"M 20 0 L 0 0 0 20\" fill=\"none\" stroke=\"\(palette.gridMinor.withAlpha(palette.gridMinor.a * gOp * 0.65).cssRGBA)\" stroke-width=\"\(fmt(minorW))\"/>"
        case .blueprint, .dots, .none:
            minorPatternContent = "<circle cx=\"1\" cy=\"1\" r=\"\(fmt(dotR))\" fill=\"\(palette.gridMinor.withAlpha(palette.gridMinor.a * gOp).cssRGBA)\"/>"
        }

        let majorPatternContent: String
        if gridCfg.style == .dots {
            majorPatternContent = "<circle cx=\"1\" cy=\"1\" r=\"\(fmt(dotR * 1.45))\" fill=\"\(palette.gridMajor.withAlpha(palette.gridMajor.a * gOp).cssRGBA)\"/>"
        } else {
            majorPatternContent = "<path d=\"M 100 0 L 0 0 0 100\" fill=\"none\" stroke=\"\(palette.gridMajor.withAlpha(palette.gridMajor.a * gOp).cssRGBA)\" stroke-width=\"\(fmt(majorW))\"/>"
        }

        var svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(fmt(vx)) \(fmt(vy)) \(fmt(vw)) \(fmt(vh))" width="\(Int(vw))" height="\(Int(vh))">
          <defs>
            <pattern id="bp-minor" width="20" height="20" patternUnits="userSpaceOnUse">
              \(minorPatternContent)
            </pattern>
            <pattern id="bp-major" width="100" height="100" patternUnits="userSpaceOnUse">
              <rect width="100" height="100" fill="url(#bp-minor)"/>
              \(majorPatternContent)
            </pattern>\(clipDefs)
          </defs>
          <rect x="\(fmt(vx))" y="\(fmt(vy))" width="\(fmt(vw))" height="\(fmt(vh))" fill="\(palette.canvasBackground.hexString)"/>
        """

        if drawGrid {
            svg += "\n  <rect x=\"\(fmt(vx))\" y=\"\(fmt(vy))\" width=\"\(fmt(vw))\" height=\"\(fmt(vh))\" fill=\"url(#bp-major)\"/>"
        }

        // Pass 1: Containers
        svg += "\n  <g id=\"containers\">"
        for node in containers {
            svg += renderNodeSVG(node, theme: document.theme, palette: palette, annotation: nodeAnnotations[node.id])
        }
        svg += "\n  </g>"

        // Pass 2: Edge paths & arrowheads
        svg += "\n  <g id=\"edges\">"
        for edge in document.edges {
            guard let r = routed[edge.id] else { continue }
            svg += renderEdgePathSVG(edge, routed: r, theme: document.theme, annotation: edgeAnnotations[edge.id])
        }
        svg += "\n  </g>"

        // Pass 3: Leaf nodes
        svg += "\n  <g id=\"nodes\">"
        for node in leaves {
            svg += renderNodeSVG(node, theme: document.theme, palette: palette, annotation: nodeAnnotations[node.id])
        }
        svg += "\n  </g>"

        // Pass 4: Edge labels & node annotation badges rendered above leaf nodes
        svg += "\n  <g id=\"edge-labels\">"
        for edge in document.edges {
            guard let r = routed[edge.id] else { continue }
            svg += renderEdgeLabelSVG(edge, routed: r, theme: document.theme, palette: palette, annotation: edgeAnnotations[edge.id])
        }
        for node in containers + leaves {
            if let ann = nodeAnnotations[node.id], let text = ann.badgeText, !text.isEmpty {
                svg += renderAnnotationBadgeSVG(node: node, text: text, annotation: ann, palette: palette)
            }
        }
        svg += "\n  </g>"

        svg += "\n</svg>\n"
        return svg
    }

    private static func expandedBoundingBox(document: CanvasDocument, routed: [String: RoutedEdge]) -> Rect2D {
        var box = document.boundingBox() ?? Rect2D(x: 0, y: 0, width: 800, height: 600)
        for n in document.nodes where (n.shape == .circle || n.shape == .doubleCircle) && !n.title.isEmpty {
            let capW = max(60.0, Double(n.title.count) * 7.0 + 16.0)
            let capH = (n.subtitle?.isEmpty == false) ? 36.0 : 22.0
            box = box.union(Rect2D(x: n.center.x - capW * 0.5, y: n.y + n.height + 4, width: capW, height: capH))
        }
        for r in routed.values {
            for pt in r.points {
                box = box.union(Rect2D(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20))
            }
            box = box.union(Rect2D(x: r.labelPosition.x - 40, y: r.labelPosition.y - 14, width: 80, height: 28))
        }
        return box
    }

    private static func renderNodeSVG(_ node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette, annotation: ElementAnnotation? = nil) -> String {
        let baseAccent = node.customHex.flatMap({ $0.isEmpty ? nil : RGBAColor(hex: $0) }) ?? palette.accent(for: node.color, fallbackTheme: theme)
        let accent = annotation?.warningColor ?? annotation?.outlineColor ?? baseAccent
        let fill = node.resolvedFillColor(for: theme)
        let x = node.x, y = node.y, w = node.width, h = node.height
        let opAttr = (annotation != nil && annotation!.opacity < 0.99) ? " opacity=\"\(String(format: "%.2f", annotation!.opacity))\"" : ""
        let extraDash = (annotation?.dashed == true) ? " stroke-dasharray=\"6 4\"" : ""
        let strokeW: Double = annotation?.warningColor != nil ? 2.4 : 1.4
        var out = "\n    <g data-id=\"\(esc(node.id))\"\(opAttr)>"

        switch node.shape {
        case .container:
            out += """
            
                  <rect x="\(fmt(x))" y="\(fmt(y))" width="\(fmt(w))" height="\(fmt(h))" rx="4" fill="\(fill.cssRGBA)" stroke="\(accent.withAlpha(0.55).cssRGBA)" stroke-width="\(fmt(strokeW))" stroke-dasharray="6 4"/>
                  <rect x="\(fmt(x))" y="\(fmt(y))" width="\(fmt(w))" height="32" rx="4" fill="\(accent.withAlpha(0.14).cssRGBA)"/>
                  <line x1="\(fmt(x))" y1="\(fmt(y + 32))" x2="\(fmt(x + w))" y2="\(fmt(y + 32))" stroke="\(accent.withAlpha(0.35).cssRGBA)" stroke-width="1"/>
                  <text x="\(fmt(x + 12))" y="\(fmt(y + 20))" fill="\(accent.hexString)" font-family="SF Mono, Menlo, monospace" font-size="11.5" font-weight="600">\(esc(truncate(node.title.uppercased(), maxWidth: w - 90, charWidth: 7.2)))</text>
            """
            if let sub = node.subtitle, !sub.isEmpty {
                out += "\n      <text x=\"\(fmt(x + w - 12))\" y=\"\(fmt(y + 20))\" text-anchor=\"end\" fill=\"\(palette.textMuted.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10\">\(esc(truncate(sub, maxWidth: w * 0.45, charWidth: 6.2)))</text>"
            }
            out += "\n    </g>"
            return out

        case .blueprint, .rounded, .note:
            let rx: Double = node.shape == .rounded ? 8 : 3
            out += "\n      <rect x=\"\(fmt(x))\" y=\"\(fmt(y))\" width=\"\(fmt(w))\" height=\"\(fmt(h))\" rx=\"\(fmt(rx))\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.withAlpha(annotation?.warningColor != nil ? 1.0 : 0.75).cssRGBA)\" stroke-width=\"\(fmt(strokeW))\"\(extraDash)/>"
            if node.shape == .blueprint {
                out += "\n      <rect x=\"\(fmt(x))\" y=\"\(fmt(y))\" width=\"3.5\" height=\"\(fmt(h))\" rx=\"1.5\" fill=\"\(accent.hexString)\"/>"
            }

        case .pill:
            let r = min(w, h) * 0.5
            out += "\n      <rect x=\"\(fmt(x))\" y=\"\(fmt(y))\" width=\"\(fmt(w))\" height=\"\(fmt(h))\" rx=\"\(fmt(r))\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.hexString)\" stroke-width=\"1.6\"/>"

        case .diamond:
            let cx = x + w * 0.5, cy = y + h * 0.5
            let pts = "\(fmt(cx)),\(fmt(y)) \(fmt(x + w)),\(fmt(cy)) \(fmt(cx)),\(fmt(y + h)) \(fmt(x)),\(fmt(cy))"
            out += "\n      <polygon points=\"\(pts)\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.hexString)\" stroke-width=\"1.6\"/>"

        case .circle:
            let r = min(w, h) * 0.45
            out += "\n      <circle cx=\"\(fmt(x + w * 0.5))\" cy=\"\(fmt(y + h * 0.5))\" r=\"\(fmt(r))\" fill=\"\(accent.hexString)\" stroke=\"\(accent.hexString)\" stroke-width=\"1.5\"/>"
            out += renderStateCircleCaptionSVG(node: node, accent: accent, palette: palette)
            out += "\n    </g>"
            return out

        case .doubleCircle:
            let r = min(w, h) * 0.46
            out += "\n      <circle cx=\"\(fmt(x + w * 0.5))\" cy=\"\(fmt(y + h * 0.5))\" r=\"\(fmt(r))\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.hexString)\" stroke-width=\"1.8\"/>"
            out += "\n      <circle cx=\"\(fmt(x + w * 0.5))\" cy=\"\(fmt(y + h * 0.5))\" r=\"\(fmt(r * 0.6))\" fill=\"\(accent.hexString)\"/>"
            out += renderStateCircleCaptionSVG(node: node, accent: accent, palette: palette)
            out += "\n    </g>"
            return out

        case .cylinder:
            let ry = min(14.0, h * 0.16)
            out += """
            
                  <path d="M \(fmt(x)) \(fmt(y + ry)) L \(fmt(x)) \(fmt(y + h - ry)) A \(fmt(w * 0.5)) \(fmt(ry)) 0 0 0 \(fmt(x + w)) \(fmt(y + h - ry)) L \(fmt(x + w)) \(fmt(y + ry)) Z" fill="\(fill.cssRGBA)" stroke="\(accent.hexString)" stroke-width="1.5"/>
                  <ellipse cx="\(fmt(x + w * 0.5))" cy="\(fmt(y + ry))" rx="\(fmt(w * 0.5))" ry="\(fmt(ry))" fill="\(accent.withAlpha(0.22).cssRGBA)" stroke="\(accent.hexString)" stroke-width="1.5"/>
            """
        }

        // Clipped typography inside non-container nodes
        out += "\n      <g clip-path=\"url(#clip-\(safeAttrId(node.id)))\">"
        if node.shape == .diamond || node.shape == .pill {
            let hasSub = (node.subtitle?.isEmpty == false)
            let cy = y + h * 0.5 + (hasSub ? -2 : 4)
            let clippedTitle = truncate(node.title, maxWidth: w - 24, charWidth: 7.4)
            out += "\n        <text x=\"\(fmt(x + w * 0.5))\" y=\"\(fmt(cy))\" text-anchor=\"middle\" fill=\"\(palette.textPrimary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"12\" font-weight=\"600\">\(esc(clippedTitle))</text>"
            if let sub = node.subtitle, !sub.isEmpty {
                let clippedSub = truncate(sub, maxWidth: w - 28, charWidth: 6.0)
                out += "\n        <text x=\"\(fmt(x + w * 0.5))\" y=\"\(fmt(cy + 14))\" text-anchor=\"middle\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9.5\">\(esc(clippedSub))</text>"
            }
        } else {
            let padLeft = node.shape == .blueprint ? 14.0 : 12.0
            let contentW = max(36.0, w - padLeft - 12.0)
            let textX = x + padLeft
            var cursorY = y + (node.shape == .cylinder ? 34 : 22)
            out += "\n        <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(accent.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9.5\" font-weight=\"700\">\(esc(node.kind.shortBadge))</text>"
            if let ref = node.codeRef {
                let clippedRef = truncate(ref.displayBadge, maxWidth: contentW * 0.6, charWidth: 5.9)
                out += "\n        <text x=\"\(fmt(x + w - 12))\" y=\"\(fmt(cursorY))\" text-anchor=\"end\" fill=\"\(palette.textMuted.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9.5\">\(esc(clippedRef))</text>"
            }
            cursorY += 18
            let clippedTitle = truncate(node.title, maxWidth: contentW, charWidth: 7.7)
            out += "\n        <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textPrimary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"12.5\" font-weight=\"600\">\(esc(clippedTitle))</text>"
            if let sub = node.subtitle, !sub.isEmpty {
                cursorY += 16
                let clippedSub = truncate(sub, maxWidth: contentW, charWidth: 6.4)
                out += "\n        <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10.5\">\(esc(clippedSub))</text>"
            }
            if let body = node.body, !body.isEmpty {
                let maxChars = max(14, Int(floor(contentW / 6.2)))
                for line in wrapText(body, maxCharsPerLine: maxChars).prefix(10) {
                    cursorY += 15
                    if cursorY > y + h - 6 { break }
                    out += "\n        <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10\">\(esc(line))</text>"
                }
            }
        }
        out += "\n      </g>"
        out += "\n    </g>"
        return out
    }

    private static func renderStateCircleCaptionSVG(node: CanvasNode, accent: RGBAColor, palette: BlueprintPalette) -> String {
        let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "" }
        let cx = node.x + node.width * 0.5
        let topY = node.y + node.height + 6.0
        let hasSub = (node.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let titleW = Double(title.count) * 6.5 + 16.0
        let subW = hasSub ? Double(node.subtitle!.count) * 5.8 + 14.0 : 0.0
        let pillW = max(44.0, min(260.0, max(titleW, subW)))
        let pillH = hasSub ? 32.0 : 20.0

        var out = """
        
              <rect x="\(fmt(cx - pillW * 0.5))" y="\(fmt(topY))" width="\(fmt(pillW))" height="\(fmt(pillH))" rx="4" fill="\(palette.surface.hexString)" fill-opacity="0.92" stroke="\(accent.withAlpha(0.45).cssRGBA)" stroke-width="0.9"/>
              <text x="\(fmt(cx))" y="\(fmt(topY + 13.5))" text-anchor="middle" fill="\(palette.textPrimary.hexString)" font-family="SF Mono, Menlo, monospace" font-size="10.5" font-weight="600">\(esc(truncate(title, maxWidth: pillW - 10, charWidth: 6.5)))</text>
        """
        if hasSub, let sub = node.subtitle {
            out += "\n      <text x=\"\(fmt(cx))\" y=\"\(fmt(topY + 26.5))\" text-anchor=\"middle\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9\">\(esc(truncate(sub, maxWidth: pillW - 10, charWidth: 5.8)))</text>"
        }
        return out
    }

    private static func renderEdgePathSVG(_ edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode, annotation: ElementAnnotation? = nil) -> String {
        guard routed.points.count >= 2 else { return "" }
        let color = annotation?.warningColor ?? annotation?.outlineColor ?? edge.resolvedColor(for: theme)
        var d = "M \(fmt(routed.points[0].x)) \(fmt(routed.points[0].y))"
        for pt in routed.points.dropFirst() {
            d += " L \(fmt(pt.x)) \(fmt(pt.y))"
        }
        let dashAttr: String
        if annotation?.dashed == true {
            dashAttr = " stroke-dasharray=\"7 5\""
        } else {
            switch edge.lineStyle {
            case .solid: dashAttr = ""
            case .dashed: dashAttr = " stroke-dasharray=\"7 5\""
            case .dotted: dashAttr = " stroke-dasharray=\"2 4\""
            }
        }
        let width = edge.strokeWidth + (annotation?.warningColor != nil ? 1.0 : 0.0)

        var out = "\n    <g data-edge-id=\"\(esc(edge.id))\">"
        out += "\n      <path d=\"\(d)\" fill=\"none\" stroke=\"\(color.hexString)\" stroke-width=\"\(fmt(width))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dashAttr)/>"

        if edge.toArrow != .none, let tip = routed.points.last {
            out += renderArrowSVG(tip: tip, dir: routed.endTangent, style: edge.toArrow, color: color.hexString)
        }
        if edge.fromArrow != .none, let tip = routed.points.first {
            let rev = Point2D(x: -routed.startTangent.x, y: -routed.startTangent.y)
            out += renderArrowSVG(tip: tip, dir: rev, style: edge.fromArrow, color: color.hexString)
        }
        out += "\n    </g>"
        return out
    }

    private static func renderEdgeLabelSVG(_ edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode, palette: BlueprintPalette, annotation: ElementAnnotation? = nil) -> String {
        guard let label = edge.label, !label.isEmpty else { return "" }
        let color = annotation?.warningColor ?? annotation?.outlineColor ?? edge.resolvedColor(for: theme)
        let lx = routed.labelPosition.x
        let ly = routed.labelPosition.y
        let badgeW = max(38.0, min(260.0, Double(label.count) * 6.5 + 16.0))
        let badgeH = 20.0
        return """
        
            <g data-edge-label="\(esc(edge.id))">
              <rect x="\(fmt(lx - badgeW * 0.5))" y="\(fmt(ly - badgeH * 0.5))" width="\(fmt(badgeW))" height="\(fmt(badgeH))" rx="4" fill="\(palette.surface.hexString)" stroke="\(color.withAlpha(0.65).cssRGBA)" stroke-width="1"/>
              <text x="\(fmt(lx))" y="\(fmt(ly + 3.5))" text-anchor="middle" fill="\(palette.textPrimary.hexString)" font-family="SF Mono, Menlo, monospace" font-size="10">\(esc(label))</text>
            </g>
        """
    }

    private static func renderAnnotationBadgeSVG(node: CanvasNode, text: String, annotation: ElementAnnotation, palette: BlueprintPalette) -> String {
        let color = annotation.badgeColor ?? annotation.warningColor ?? annotation.outlineColor ?? palette.selectionAccent
        let badgeW = max(32.0, min(180.0, Double(text.count) * 5.8 + 14.0))
        let badgeH = 18.0
        let bx = node.x + node.width - badgeW + 6.0
        let by = node.y - badgeH * 0.55
        return """
        
            <g data-annotation-badge="\(esc(node.id))">
              <rect x="\(fmt(bx))" y="\(fmt(by))" width="\(fmt(badgeW))" height="\(fmt(badgeH))" rx="4" fill="\(palette.surface.hexString)" stroke="\(color.hexString)" stroke-width="1.1"/>
              <text x="\(fmt(bx + badgeW * 0.5))" y="\(fmt(by + 12.2))" text-anchor="middle" fill="\(color.hexString)" font-family="SF Mono, Menlo, monospace" font-size="8.8" font-weight="700">\(esc(text))</text>
            </g>
        """
    }

    private static func renderArrowSVG(tip: Point2D, dir: Point2D, style: ArrowHead, color: String) -> String {
        let len = 10.0
        let halfW = 4.8
        let perp = Point2D(x: -dir.y, y: dir.x)
        let base = Point2D(x: tip.x - dir.x * len, y: tip.y - dir.y * len)
        let p1 = Point2D(x: base.x + perp.x * halfW, y: base.y + perp.y * halfW)
        let p2 = Point2D(x: base.x - perp.x * halfW, y: base.y - perp.y * halfW)

        switch style {
        case .none:
            return ""
        case .arrow:
            return "\n      <polygon points=\"\(fmt(tip.x)),\(fmt(tip.y)) \(fmt(p1.x)),\(fmt(p1.y)) \(fmt(p2.x)),\(fmt(p2.y))\" fill=\"\(color)\"/>"
        case .openArrow:
            return "\n      <polyline points=\"\(fmt(p1.x)),\(fmt(p1.y)) \(fmt(tip.x)),\(fmt(tip.y)) \(fmt(p2.x)),\(fmt(p2.y))\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"1.6\" stroke-linecap=\"round\"/>"
        case .diamond:
            let back = Point2D(x: tip.x - dir.x * len * 1.4, y: tip.y - dir.y * len * 1.4)
            let mid = Point2D(x: tip.x - dir.x * len * 0.7, y: tip.y - dir.y * len * 0.7)
            let d1 = Point2D(x: mid.x + perp.x * halfW, y: mid.y + perp.y * halfW)
            let d2 = Point2D(x: mid.x - perp.x * halfW, y: mid.y - perp.y * halfW)
            return "\n      <polygon points=\"\(fmt(tip.x)),\(fmt(tip.y)) \(fmt(d1.x)),\(fmt(d1.y)) \(fmt(back.x)),\(fmt(back.y)) \(fmt(d2.x)),\(fmt(d2.y))\" fill=\"\(color)\"/>"
        case .circle:
            let c = Point2D(x: tip.x - dir.x * 4.5, y: tip.y - dir.y * 4.5)
            return "\n      <circle cx=\"\(fmt(c.x))\" cy=\"\(fmt(c.y))\" r=\"4\" fill=\"\(color)\"/>"
        }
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

    private static func safeAttrId(_ s: String) -> String {
        String(s.map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" })
    }

    private static func fmt(_ v: Double) -> String {
        String(format: "%.1f", v)
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
