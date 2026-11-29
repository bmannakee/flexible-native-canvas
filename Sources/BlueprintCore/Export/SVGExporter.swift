import Foundation

public enum SVGExporter {
    public static func export(_ document: CanvasDocument, padding: Double = 60, includeGrid: Bool = true) -> String {
        let palette = BlueprintPalette.palette(for: document.theme)
        let routed = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
        let bbox = document.boundingBox() ?? Rect2D(x: 0, y: 0, width: 800, height: 600)

        let vx = floor(bbox.minX - padding)
        let vy = floor(bbox.minY - padding)
        let vw = ceil(bbox.width + padding * 2)
        let vh = ceil(bbox.height + padding * 2)

        var svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(fmt(vx)) \(fmt(vy)) \(fmt(vw)) \(fmt(vh))" width="\(Int(vw))" height="\(Int(vh))">
          <defs>
            <pattern id="bp-minor" width="20" height="20" patternUnits="userSpaceOnUse">
              <circle cx="1" cy="1" r="0.85" fill="\(palette.gridMinor.cssRGBA)"/>
            </pattern>
            <pattern id="bp-major" width="100" height="100" patternUnits="userSpaceOnUse">
              <rect width="100" height="100" fill="url(#bp-minor)"/>
              <path d="M 100 0 L 0 0 0 100" fill="none" stroke="\(palette.gridMajor.cssRGBA)" stroke-width="0.75"/>
            </pattern>
          </defs>
          <rect x="\(fmt(vx))" y="\(fmt(vy))" width="\(fmt(vw))" height="\(fmt(vh))" fill="\(palette.canvasBackground.hexString)"/>
        """

        if includeGrid {
            svg += "\n  <rect x=\"\(fmt(vx))\" y=\"\(fmt(vy))\" width=\"\(fmt(vw))\" height=\"\(fmt(vh))\" fill=\"url(#bp-major)\"/>"
        }

        // Order: containers first, then edges, then leaf nodes
        let containers = document.nodes.filter { $0.kind.isContainer }.sorted { $0.zIndex < $1.zIndex }
        let leaves = document.nodes.filter { !$0.kind.isContainer }.sorted { $0.zIndex < $1.zIndex }

        svg += "\n  <g id=\"containers\">"
        for node in containers {
            svg += renderNodeSVG(node, theme: document.theme, palette: palette)
        }
        svg += "\n  </g>"

        svg += "\n  <g id=\"edges\">"
        for edge in document.edges {
            guard let r = routed[edge.id] else { continue }
            svg += renderEdgeSVG(edge, routed: r, theme: document.theme, palette: palette)
        }
        svg += "\n  </g>"

        svg += "\n  <g id=\"nodes\">"
        for node in leaves {
            svg += renderNodeSVG(node, theme: document.theme, palette: palette)
        }
        svg += "\n  </g>"

        svg += "\n</svg>\n"
        return svg
    }

    private static func renderNodeSVG(_ node: CanvasNode, theme: ThemeMode, palette: BlueprintPalette) -> String {
        let accent = node.resolvedAccentColor(for: theme)
        let fill = node.resolvedFillColor(for: theme)
        let x = node.x, y = node.y, w = node.width, h = node.height
        var out = "\n    <g data-id=\"\(esc(node.id))\">"

        switch node.shape {
        case .container:
            out += """
            
                  <rect x="\(fmt(x))" y="\(fmt(y))" width="\(fmt(w))" height="\(fmt(h))" rx="4" fill="\(fill.cssRGBA)" stroke="\(accent.withAlpha(0.55).cssRGBA)" stroke-width="1.25" stroke-dasharray="6 4"/>
                  <rect x="\(fmt(x))" y="\(fmt(y))" width="\(fmt(w))" height="32" rx="4" fill="\(accent.withAlpha(0.14).cssRGBA)"/>
                  <line x1="\(fmt(x))" y1="\(fmt(y + 32))" x2="\(fmt(x + w))" y2="\(fmt(y + 32))" stroke="\(accent.withAlpha(0.35).cssRGBA)" stroke-width="1"/>
                  <text x="\(fmt(x + 12))" y="\(fmt(y + 20))" fill="\(accent.hexString)" font-family="SF Mono, Menlo, monospace" font-size="11.5" font-weight="600">\(esc(node.title.uppercased()))</text>
            """
            if let sub = node.subtitle, !sub.isEmpty {
                out += "\n      <text x=\"\(fmt(x + w - 12))\" y=\"\(fmt(y + 20))\" text-anchor=\"end\" fill=\"\(palette.textMuted.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10\">\(esc(sub))</text>"
            }
            out += "\n    </g>"
            return out

        case .blueprint, .rounded, .note:
            let rx: Double = node.shape == .rounded ? 8 : 3
            out += "\n      <rect x=\"\(fmt(x))\" y=\"\(fmt(y))\" width=\"\(fmt(w))\" height=\"\(fmt(h))\" rx=\"\(fmt(rx))\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.withAlpha(0.75).cssRGBA)\" stroke-width=\"1.4\"/>"
            if node.shape == .blueprint {
                // Crisp left accent bar + corner ticks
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
            out += "\n    </g>"
            return out
        case .doubleCircle:
            let r = min(w, h) * 0.46
            out += "\n      <circle cx=\"\(fmt(x + w * 0.5))\" cy=\"\(fmt(y + h * 0.5))\" r=\"\(fmt(r))\" fill=\"\(fill.cssRGBA)\" stroke=\"\(accent.hexString)\" stroke-width=\"1.8\"/>"
            out += "\n      <circle cx=\"\(fmt(x + w * 0.5))\" cy=\"\(fmt(y + h * 0.5))\" r=\"\(fmt(r * 0.6))\" fill=\"\(accent.hexString)\"/>"
            out += "\n    </g>"
            return out
        case .cylinder:
            let ry = min(14.0, h * 0.16)
            out += """
            
                  <path d="M \(fmt(x)) \(fmt(y + ry)) L \(fmt(x)) \(fmt(y + h - ry)) A \(fmt(w * 0.5)) \(fmt(ry)) 0 0 0 \(fmt(x + w)) \(fmt(y + h - ry)) L \(fmt(x + w)) \(fmt(y + ry)) Z" fill="\(fill.cssRGBA)" stroke="\(accent.hexString)" stroke-width="1.5"/>
                  <ellipse cx="\(fmt(x + w * 0.5))" cy="\(fmt(y + ry))" rx="\(fmt(w * 0.5))" ry="\(fmt(ry))" fill="\(accent.withAlpha(0.22).cssRGBA)" stroke="\(accent.hexString)" stroke-width="1.5"/>
            """
        }

        // Typography inside non-container nodes
        if node.shape == .diamond || node.shape == .pill {
            let cy = y + h * 0.5 + 4
            out += "\n      <text x=\"\(fmt(x + w * 0.5))\" y=\"\(fmt(cy))\" text-anchor=\"middle\" fill=\"\(palette.textPrimary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"12\" font-weight=\"600\">\(esc(node.title))</text>"
        } else {
            let textX = x + 14
            var cursorY = y + (node.shape == .cylinder ? 34 : 22)
            out += "\n      <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(accent.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9.5\" font-weight=\"700\">\(esc(node.kind.shortBadge))</text>"
            if let ref = node.codeRef {
                out += "\n      <text x=\"\(fmt(x + w - 12))\" y=\"\(fmt(cursorY))\" text-anchor=\"end\" fill=\"\(palette.textMuted.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"9.5\">\(esc(ref.displayBadge))</text>"
            }
            cursorY += 18
            out += "\n      <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textPrimary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"12.5\" font-weight=\"600\">\(esc(node.title))</text>"
            if let sub = node.subtitle, !sub.isEmpty {
                cursorY += 16
                out += "\n      <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10.5\">\(esc(sub))</text>"
            }
            if let body = node.body, !body.isEmpty {
                for line in body.split(separator: "\n").prefix(6) {
                    cursorY += 15
                    if cursorY > y + h - 8 { break }
                    out += "\n      <text x=\"\(fmt(textX))\" y=\"\(fmt(cursorY))\" fill=\"\(palette.textSecondary.hexString)\" font-family=\"SF Mono, Menlo, monospace\" font-size=\"10\">\(esc(String(line.prefix(48))))</text>"
                }
            }
        }

        out += "\n    </g>"
        return out
    }

    private static func renderEdgeSVG(_ edge: CanvasEdge, routed: RoutedEdge, theme: ThemeMode, palette: BlueprintPalette) -> String {
        guard routed.points.count >= 2 else { return "" }
        let color = edge.resolvedColor(for: theme)
        var d = "M \(fmt(routed.points[0].x)) \(fmt(routed.points[0].y))"
        for pt in routed.points.dropFirst() {
            d += " L \(fmt(pt.x)) \(fmt(pt.y))"
        }
        let dashAttr: String
        switch edge.lineStyle {
        case .solid: dashAttr = ""
        case .dashed: dashAttr = " stroke-dasharray=\"7 5\""
        case .dotted: dashAttr = " stroke-dasharray=\"2 4\""
        }

        var out = "\n    <g data-edge-id=\"\(esc(edge.id))\">"
        out += "\n      <path d=\"\(d)\" fill=\"none\" stroke=\"\(color.hexString)\" stroke-width=\"\(fmt(edge.strokeWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dashAttr)/>"

        if edge.toArrow != .none, let tip = routed.points.last {
            out += renderArrowSVG(tip: tip, dir: routed.endTangent, style: edge.toArrow, color: color.hexString)
        }
        if edge.fromArrow != .none, let tip = routed.points.first {
            let rev = Point2D(x: -routed.startTangent.x, y: -routed.startTangent.y)
            out += renderArrowSVG(tip: tip, dir: rev, style: edge.fromArrow, color: color.hexString)
        }

        if let label = edge.label, !label.isEmpty {
            let lx = routed.labelPosition.x
            let ly = routed.labelPosition.y
            let badgeW = max(36.0, Double(label.count) * 6.8 + 14.0)
            let badgeH = 20.0
            out += """
            
                  <rect x="\(fmt(lx - badgeW * 0.5))" y="\(fmt(ly - badgeH * 0.5))" width="\(fmt(badgeW))" height="\(fmt(badgeH))" rx="4" fill="\(palette.surface.hexString)" stroke="\(color.withAlpha(0.55).cssRGBA)" stroke-width="1"/>
                  <text x="\(fmt(lx))" y="\(fmt(ly + 3.5))" text-anchor="middle" fill="\(palette.textPrimary.hexString)" font-family="SF Mono, Menlo, monospace" font-size="10">\(esc(label))</text>
            """
        }

        out += "\n    </g>"
        return out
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
