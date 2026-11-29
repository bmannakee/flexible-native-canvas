import Foundation

public struct RoutedEdge: Sendable, Equatable {
    public let edgeId: String
    public let points: [Point2D]
    public let startTangent: Point2D
    public let endTangent: Point2D
    public let labelPosition: Point2D
    public let totalLength: Double
    public let fromSide: PortSide
    public let toSide: PortSide

    public init(
        edgeId: String,
        points: [Point2D],
        startTangent: Point2D,
        endTangent: Point2D,
        labelPosition: Point2D,
        totalLength: Double,
        fromSide: PortSide,
        toSide: PortSide
    ) {
        self.edgeId = edgeId
        self.points = points
        self.startTangent = startTangent
        self.endTangent = endTangent
        self.labelPosition = labelPosition
        self.totalLength = totalLength
        self.fromSide = fromSide
        self.toSide = toSide
    }

    /// Shortest distance from a world point to the polyline (for crisp hit testing).
    public func distance(to point: Point2D) -> Double {
        guard points.count >= 2 else { return .greatestFiniteMagnitude }
        var best = Double.greatestFiniteMagnitude
        for i in 0..<(points.count - 1) {
            let d = EdgeRouter.pointToSegmentDistance(p: point, a: points[i], b: points[i + 1])
            if d < best { best = d }
        }
        return best
    }

    /// Sample a point at normalized parameter t in [0, 1] along the edge polyline.
    public func point(atFraction t: Double) -> Point2D {
        guard points.count >= 2, totalLength > 0.001 else {
            return points.first ?? .zero
        }
        let target = max(0, min(1, t)) * totalLength
        var accum = 0.0
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let segLen = a.distance(to: b)
            if accum + segLen >= target || i == points.count - 2 {
                let localT = segLen > 0.0001 ? (target - accum) / segLen : 0
                return Point2D(
                    x: a.x + (b.x - a.x) * localT,
                    y: a.y + (b.y - a.y) * localT
                )
            }
            accum += segLen
        }
        return points.last ?? .zero
    }
}

public enum EdgeRouter {
    private struct PortKey: Hashable {
        let nodeId: String
        let side: PortSide
    }

    /// Routes all edges in a document, spreading parallel ports cleanly along node sides.
    public static func routeAll(nodes: [CanvasNode], edges: [CanvasEdge]) -> [String: RoutedEdge] {
        var nodeMap: [String: CanvasNode] = [:]
        nodeMap.reserveCapacity(nodes.count)
        for n in nodes { nodeMap[n.id] = n }

        // First pass: resolve concrete sides for each edge and group attachments per (node, side)
        var resolvedSides: [String: (PortSide, PortSide)] = [:]
        var attachments: [PortKey: [(edgeId: String, sortCoord: Double)]] = [:]

        for edge in edges {
            guard let src = nodeMap[edge.fromNode], let dst = nodeMap[edge.toNode] else { continue }
            let (fSide, tSide) = resolveSides(edge: edge, src: src, dst: dst)
            resolvedSides[edge.id] = (fSide, tSide)

            let srcSort = (fSide == .left || fSide == .right) ? dst.center.y : dst.center.x
            let dstSort = (tSide == .left || tSide == .right) ? src.center.y : src.center.x
            attachments[PortKey(nodeId: src.id, side: fSide), default: []].append((edge.id, srcSort))
            attachments[PortKey(nodeId: dst.id, side: tSide), default: []].append((edge.id, dstSort))
        }

        // Compute normalized slot fraction [0.2 .. 0.8] per (edgeId, isFrom)
        var slotFractions: [String: (from: Double, to: Double)] = [:]
        for (key, list) in attachments {
            let sorted = list.sorted {
                if abs($0.sortCoord - $1.sortCoord) > 0.5 { return $0.sortCoord < $1.sortCoord }
                return $0.edgeId < $1.edgeId
            }
            let count = sorted.count
            for (idx, item) in sorted.enumerated() {
                let frac: Double
                if count <= 1 {
                    frac = 0.5
                } else {
                    let span = min(0.68, Double(count - 1) * 0.16)
                    let start = 0.5 - span * 0.5
                    frac = start + span * (Double(idx) / Double(count - 1))
                }
                var pair = slotFractions[item.edgeId] ?? (0.5, 0.5)
                if let sides = resolvedSides[item.edgeId] {
                    if let edge = edges.first(where: { $0.id == item.edgeId }) {
                        if edge.fromNode == key.nodeId && sides.0 == key.side {
                            pair.from = frac
                        }
                        if edge.toNode == key.nodeId && sides.1 == key.side {
                            pair.to = frac
                        }
                    }
                }
                slotFractions[item.edgeId] = pair
            }
        }

        // Second pass: generate actual geometry
        var result: [String: RoutedEdge] = [:]
        result.reserveCapacity(edges.count)

        for edge in edges {
            guard let src = nodeMap[edge.fromNode],
                  let dst = nodeMap[edge.toNode],
                  let (fSide, tSide) = resolvedSides[edge.id]
            else { continue }

            let slots = slotFractions[edge.id] ?? (0.5, 0.5)
            let routed = routeSingle(
                edge: edge,
                src: src,
                dst: dst,
                fromSide: fSide,
                toSide: tSide,
                fromFraction: slots.from,
                toFraction: slots.to
            )
            result[edge.id] = routed
        }

        return result
    }

    public static func resolveSides(edge: CanvasEdge, src: CanvasNode, dst: CanvasNode) -> (PortSide, PortSide) {
        if src.id == dst.id {
            let f = edge.fromSide == .auto ? .top : edge.fromSide
            let t = edge.toSide == .auto ? .right : edge.toSide
            return (f, t)
        }
        let dx = dst.center.x - src.center.x
        let dy = dst.center.y - src.center.y

        let autoFrom: PortSide
        let autoTo: PortSide
        if abs(dx) >= abs(dy) * 0.85 {
            autoFrom = dx >= 0 ? .right : .left
            autoTo = dx >= 0 ? .left : .right
        } else {
            autoFrom = dy >= 0 ? .bottom : .top
            autoTo = dy >= 0 ? .top : .bottom
        }

        let fromSide = edge.fromSide == .auto ? autoFrom : edge.fromSide
        let toSide = edge.toSide == .auto ? autoTo : edge.toSide
        return (fromSide, toSide)
    }

    public static func routeSingle(
        edge: CanvasEdge,
        src: CanvasNode,
        dst: CanvasNode,
        fromSide: PortSide,
        toSide: PortSide,
        fromFraction: Double = 0.5,
        toFraction: Double = 0.5
    ) -> RoutedEdge {
        // Self-loop handling (crucial for state diagrams!)
        if src.id == dst.id {
            let p0 = src.portPoint(for: .top, offsetFraction: 0.65)
            let p1 = Point2D(x: p0.x, y: src.y - 34)
            let p2 = Point2D(x: src.x + src.width + 36, y: src.y - 34)
            let p3 = Point2D(x: src.x + src.width + 36, y: src.y + src.height * 0.35)
            let p4 = src.portPoint(for: .right, offsetFraction: 0.35)
            let pts = roundCorners([p0, p1, p2, p3, p4], radius: 8)
            return buildRoutedEdge(id: edge.id, points: pts, fromSide: .top, toSide: .right)
        }

        let start = src.portPoint(for: fromSide, offsetFraction: fromFraction)
        let end = dst.portPoint(for: toSide, offsetFraction: toFraction)

        let points: [Point2D]
        switch edge.routing {
        case .straight:
            points = [start, end]
        case .bezier:
            points = sampleCubicBezier(start: start, end: end, fromSide: fromSide, toSide: toSide, segments: 28)
        case .orthogonal:
            let raw = orthogonalPolyline(
                start: start,
                end: end,
                fromSide: fromSide,
                toSide: toSide,
                srcFrame: src.frame,
                dstFrame: dst.frame
            )
            points = roundCorners(simplifyCollinear(raw), radius: 9)
        }

        return buildRoutedEdge(id: edge.id, points: points, fromSide: fromSide, toSide: toSide)
    }

    private static func buildRoutedEdge(
        id: String,
        points: [Point2D],
        fromSide: PortSide,
        toSide: PortSide
    ) -> RoutedEdge {
        var total = 0.0
        for i in 0..<max(0, points.count - 1) {
            total += points[i].distance(to: points[i + 1])
        }

        let startTangent: Point2D
        let endTangent: Point2D
        if points.count >= 2 {
            startTangent = normalize(points[1] - points[0])
            endTangent = normalize(points[points.count - 1] - points[points.count - 2])
        } else {
            startTangent = Point2D(x: 1, y: 0)
            endTangent = Point2D(x: 1, y: 0)
        }

        // Compute midpoint along arc length for crisp label placement
        var mid = points.first ?? .zero
        if total > 0.001 {
            let half = total * 0.5
            var acc = 0.0
            for i in 0..<(points.count - 1) {
                let d = points[i].distance(to: points[i + 1])
                if acc + d >= half {
                    let t = d > 0.0001 ? (half - acc) / d : 0
                    mid = Point2D(
                        x: points[i].x + (points[i + 1].x - points[i].x) * t,
                        y: points[i].y + (points[i + 1].y - points[i].y) * t
                    )
                    break
                }
                acc += d
            }
        }

        return RoutedEdge(
            edgeId: id,
            points: points,
            startTangent: startTangent,
            endTangent: endTangent,
            labelPosition: mid,
            totalLength: total,
            fromSide: fromSide,
            toSide: toSide
        )
    }

    private static func sampleCubicBezier(
        start: Point2D,
        end: Point2D,
        fromSide: PortSide,
        toSide: PortSide,
        segments: Int
    ) -> [Point2D] {
        let dist = start.distance(to: end)
        let handle = max(36.0, min(180.0, dist * 0.42))
        let c1 = start + fromSide.normal * handle
        let c2 = end + toSide.normal * handle

        var pts: [Point2D] = []
        pts.reserveCapacity(segments + 1)
        for i in 0...segments {
            let t = Double(i) / Double(segments)
            let mt = 1.0 - t
            let x = mt * mt * mt * start.x
                + 3 * mt * mt * t * c1.x
                + 3 * mt * t * t * c2.x
                + t * t * t * end.x
            let y = mt * mt * mt * start.y
                + 3 * mt * mt * t * c1.y
                + 3 * mt * t * t * c2.y
                + t * t * t * end.y
            pts.append(Point2D(x: x, y: y))
        }
        return pts
    }

    private static func orthogonalPolyline(
        start: Point2D,
        end: Point2D,
        fromSide: PortSide,
        toSide: PortSide,
        srcFrame: Rect2D,
        dstFrame: Rect2D
    ) -> [Point2D] {
        let stub: Double = 24.0
        let p1 = start + fromSide.normal * stub
        let p2 = end + toSide.normal * stub

        let fromHoriz = (fromSide == .left || fromSide == .right)
        let toHoriz = (toSide == .left || toSide == .right)

        var pts: [Point2D] = [start, p1]

        if fromHoriz && toHoriz {
            // Check if endpoints face each other cleanly
            let facingEachOther = (fromSide == .right && toSide == .left && p1.x <= p2.x)
                || (fromSide == .left && toSide == .right && p1.x >= p2.x)
            if facingEachOther {
                let midX = (p1.x + p2.x) * 0.5
                pts.append(Point2D(x: midX, y: p1.y))
                pts.append(Point2D(x: midX, y: p2.y))
            } else {
                // Route cleanly around the outer vertical clearance
                let detourY: Double
                if abs(srcFrame.center.y - dstFrame.center.y) > (srcFrame.height + dstFrame.height) * 0.5 + 16 {
                    detourY = (srcFrame.center.y + dstFrame.center.y) * 0.5
                } else {
                    detourY = min(srcFrame.minY, dstFrame.minY) - 28.0
                }
                pts.append(Point2D(x: p1.x, y: detourY))
                pts.append(Point2D(x: p2.x, y: detourY))
            }
        } else if !fromHoriz && !toHoriz {
            let facingEachOther = (fromSide == .bottom && toSide == .top && p1.y <= p2.y)
                || (fromSide == .top && toSide == .bottom && p1.y >= p2.y)
            if facingEachOther {
                let midY = (p1.y + p2.y) * 0.5
                pts.append(Point2D(x: p1.x, y: midY))
                pts.append(Point2D(x: p2.x, y: midY))
            } else {
                let detourX: Double
                if abs(srcFrame.center.x - dstFrame.center.x) > (srcFrame.width + dstFrame.width) * 0.5 + 16 {
                    detourX = (srcFrame.center.x + dstFrame.center.x) * 0.5
                } else {
                    detourX = max(srcFrame.maxX, dstFrame.maxX) + 28.0
                }
                pts.append(Point2D(x: detourX, y: p1.y))
                pts.append(Point2D(x: detourX, y: p2.y))
            }
        } else if fromHoriz && !toHoriz {
            // Horizontal exit -> vertical entry
            pts.append(Point2D(x: p2.x, y: p1.y))
        } else {
            // Vertical exit -> horizontal entry
            pts.append(Point2D(x: p1.x, y: p2.y))
        }

        pts.append(p2)
        pts.append(end)
        return pts
    }

    private static func simplifyCollinear(_ pts: [Point2D]) -> [Point2D] {
        guard pts.count > 2 else { return pts }
        var out: [Point2D] = [pts[0]]
        for i in 1..<(pts.count - 1) {
            let prev = out.last!
            let curr = pts[i]
            let next = pts[i + 1]
            if prev.distance(to: curr) < 0.5 { continue }
            let dx1 = curr.x - prev.x
            let dy1 = curr.y - prev.y
            let dx2 = next.x - curr.x
            let dy2 = next.y - curr.y
            let cross = abs(dx1 * dy2 - dy1 * dx2)
            if cross > 0.5 {
                out.append(curr)
            }
        }
        if let last = pts.last, out.last?.distance(to: last) ?? 1 > 0.1 {
            out.append(last)
        }
        return out
    }

    /// Rounds sharp 90-degree corners in an orthogonal polyline for a refined architectural look.
    private static func roundCorners(_ pts: [Point2D], radius: Double) -> [Point2D] {
        guard pts.count >= 3 else { return pts }
        var out: [Point2D] = [pts[0]]
        let arcSteps = 4

        for i in 1..<(pts.count - 1) {
            let pPrev = pts[i - 1]
            let pCurr = pts[i]
            let pNext = pts[i + 1]

            let len1 = pPrev.distance(to: pCurr)
            let len2 = pCurr.distance(to: pNext)
            let r = min(radius, len1 * 0.42, len2 * 0.42)
            if r < 1.0 {
                out.append(pCurr)
                continue
            }

            let d1 = normalize(pPrev - pCurr)
            let d2 = normalize(pNext - pCurr)
            let a = pCurr + d1 * r
            let b = pCurr + d2 * r

            // Quadratic Bezier corner fillet between a -> pCurr -> b
            for s in 0...arcSteps {
                let t = Double(s) / Double(arcSteps)
                let mt = 1.0 - t
                let x = mt * mt * a.x + 2 * mt * t * pCurr.x + t * t * b.x
                let y = mt * mt * a.y + 2 * mt * t * pCurr.y + t * t * b.y
                out.append(Point2D(x: x, y: y))
            }
        }

        out.append(pts.last!)
        return out
    }

    private static func normalize(_ v: Point2D) -> Point2D {
        let len = hypot(v.x, v.y)
        guard len > 0.0001 else { return Point2D(x: 1, y: 0) }
        return Point2D(x: v.x / len, y: v.y / len)
    }

    public static func pointToSegmentDistance(p: Point2D, a: Point2D, b: Point2D) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.00001 { return p.distance(to: a) }
        let t = max(0.0, min(1.0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = Point2D(x: a.x + t * dx, y: a.y + t * dy)
        return p.distance(to: proj)
    }
}
