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

    /// Sample a point and unit tangent at normalized parameter t in [0, 1] along the edge polyline.
    public func sample(atFraction t: Double) -> (point: Point2D, tangent: Point2D) {
        guard points.count >= 2, totalLength > 0.001 else {
            return (points.first ?? .zero, Point2D(x: 1, y: 0))
        }
        let target = max(0, min(1, t)) * totalLength
        var accum = 0.0
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let segLen = a.distance(to: b)
            if accum + segLen >= target || i == points.count - 2 {
                let localT = segLen > 0.0001 ? (target - accum) / segLen : 0
                let pt = Point2D(
                    x: a.x + (b.x - a.x) * localT,
                    y: a.y + (b.y - a.y) * localT
                )
                let tan = segLen > 0.0001
                    ? Point2D(x: (b.x - a.x) / segLen, y: (b.y - a.y) / segLen)
                    : Point2D(x: 1, y: 0)
                return (pt, tan)
            }
            accum += segLen
        }
        return (points.last ?? .zero, endTangent)
    }

    public func point(atFraction t: Double) -> Point2D {
        sample(atFraction: t).point
    }
}

public enum EdgeRouter {
    private struct PortKey: Hashable {
        let nodeId: String
        let side: PortSide
    }

    private struct AttachmentItem {
        let edgeId: String
        let isFrom: Bool
        let sortCoord: Double
    }

    private struct SlotInfo {
        var fromFraction: Double = 0.5
        var toFraction: Double = 0.5
        var fromIndex: Int = 0
        var fromCount: Int = 1
        var toIndex: Int = 0
        var toCount: Int = 1
    }

    /// Routes all edges in a document with:
    /// - Wide sorted port fan-out spreading (no converging pile-ups),
    /// - Obstacle-avoiding orthogonal detour channels (edges route around intermediate nodes),
    /// - Non-overlapping edge label placement (clear of nodes and sibling labels).
    public static func routeAll(nodes: [CanvasNode], edges: [CanvasEdge]) -> [String: RoutedEdge] {
        var nodeMap: [String: CanvasNode] = [:]
        nodeMap.reserveCapacity(nodes.count)
        for n in nodes { nodeMap[n.id] = n }

        let obstacleNodes = nodes.filter { !$0.kind.isContainer }

        // First pass: resolve concrete sides and collect attachments per (nodeId, side)
        var resolvedSides: [String: (PortSide, PortSide)] = [:]
        var attachments: [PortKey: [AttachmentItem]] = [:]

        for edge in edges {
            guard let src = nodeMap[edge.fromNode], let dst = nodeMap[edge.toNode] else { continue }
            let otherObs = obstacleNodes.compactMap { $0.id != src.id && $0.id != dst.id ? $0.frame : nil }
            let (fSide, tSide) = resolveSides(edge: edge, src: src, dst: dst, obstacles: otherObs)
            resolvedSides[edge.id] = (fSide, tSide)

            let srcSort = (fSide == .left || fSide == .right) ? dst.center.y : dst.center.x
            let dstSort = (tSide == .left || tSide == .right) ? src.center.y : src.center.x
            attachments[PortKey(nodeId: src.id, side: fSide), default: []]
                .append(AttachmentItem(edgeId: edge.id, isFrom: true, sortCoord: srcSort))
            attachments[PortKey(nodeId: dst.id, side: tSide), default: []]
                .append(AttachmentItem(edgeId: edge.id, isFrom: false, sortCoord: dstSort))
        }

        // Compute normalized slot fractions across [0.10 .. 0.90] so converging edges fan cleanly
        var slotsByEdge: [String: SlotInfo] = [:]
        for (_, list) in attachments {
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
                    let span = min(0.80, Double(count - 1) * 0.16)
                    let start = 0.5 - span * 0.5
                    frac = start + span * (Double(idx) / Double(count - 1))
                }
                var info = slotsByEdge[item.edgeId] ?? SlotInfo()
                if item.isFrom {
                    info.fromFraction = frac
                    info.fromIndex = idx
                    info.fromCount = count
                } else {
                    info.toFraction = frac
                    info.toIndex = idx
                    info.toCount = count
                }
                slotsByEdge[item.edgeId] = info
            }
        }

        // Second pass: generate obstacle-aware geometry with staggered detour tracks
        var result: [String: RoutedEdge] = [:]
        result.reserveCapacity(edges.count)
        var leftTrackCounter = 0
        var rightTrackCounter = 0
        var topTrackCounter = 0
        var bottomTrackCounter = 0

        for edge in edges {
            guard let src = nodeMap[edge.fromNode],
                  let dst = nodeMap[edge.toNode],
                  let (fSide, tSide) = resolvedSides[edge.id]
            else { continue }

            let slot = slotsByEdge[edge.id] ?? SlotInfo()
            let obstacles = obstacleNodes.compactMap { n -> Rect2D? in
                guard n.id != src.id && n.id != dst.id else { return nil }
                return n.frame
            }

            let routed = routeSingle(
                edge: edge,
                src: src,
                dst: dst,
                fromSide: fSide,
                toSide: tSide,
                fromFraction: slot.fromFraction,
                toFraction: slot.toFraction,
                slotBias: computeSlotBias(slot: slot),
                obstacles: obstacles,
                leftTrack: &leftTrackCounter,
                rightTrack: &rightTrackCounter,
                topTrack: &topTrackCounter,
                bottomTrack: &bottomTrackCounter
            )
            result[edge.id] = routed
        }

        // Third pass: de-collide edge label positions against all leaf nodes and sibling edge labels
        var occupiedBoxes: [Rect2D] = obstacleNodes.map { $0.frame.insetBy(dx: -4, dy: -4) }
        for edge in edges {
            guard let label = edge.label, !label.isEmpty, let routed = result[edge.id] else { continue }
            let badgeW = max(38.0, min(260.0, Double(label.count) * 6.5 + 18.0))
            let badgeH = 22.0
            let placed = chooseLabelPosition(
                routed: routed,
                badgeW: badgeW,
                badgeH: badgeH,
                occupied: occupiedBoxes
            )
            occupiedBoxes.append(Rect2D(
                x: placed.x - badgeW * 0.5 - 3,
                y: placed.y - badgeH * 0.5 - 3,
                width: badgeW + 6,
                height: badgeH + 6
            ))
            if placed != routed.labelPosition {
                result[edge.id] = RoutedEdge(
                    edgeId: routed.edgeId,
                    points: routed.points,
                    startTangent: routed.startTangent,
                    endTangent: routed.endTangent,
                    labelPosition: placed,
                    totalLength: routed.totalLength,
                    fromSide: routed.fromSide,
                    toSide: routed.toSide
                )
            }
        }

        return result
    }

    private static func computeSlotBias(slot: SlotInfo) -> Double {
        let count = max(slot.fromCount, slot.toCount)
        guard count > 1 else { return 0 }
        let idx = slot.toCount >= slot.fromCount ? slot.toIndex : slot.fromIndex
        let centered = Double(idx) - Double(count - 1) * 0.5
        return centered * 9.0
    }

    public static func resolveSides(
        edge: CanvasEdge,
        src: CanvasNode,
        dst: CanvasNode,
        obstacles: [Rect2D] = []
    ) -> (PortSide, PortSide) {
        if src.id == dst.id {
            let f = edge.fromSide == .auto ? .top : edge.fromSide
            let t = edge.toSide == .auto ? .right : edge.toSide
            return (f, t)
        }
        let dx = dst.center.x - src.center.x
        let dy = dst.center.y - src.center.y

        // When target sits clearly below/above source (separate vertical ranks), prefer vertical ports
        // unless the horizontal corridor is strictly shorter AND unblocked.
        let clearlyVertical = (dst.frame.minY >= src.frame.maxY + 8) || (src.frame.minY >= dst.frame.maxY + 8)
        let clearlyHorizontal = (dst.frame.minX >= src.frame.maxX + 8) || (src.frame.minX >= dst.frame.maxX + 8)

        let autoFrom: PortSide
        let autoTo: PortSide
        if clearlyVertical && !clearlyHorizontal {
            autoFrom = dy >= 0 ? .bottom : .top
            autoTo = dy >= 0 ? .top : .bottom
        } else if clearlyHorizontal && !clearlyVertical {
            autoFrom = dx >= 0 ? .right : .left
            autoTo = dx >= 0 ? .left : .right
        } else if clearlyVertical && clearlyHorizontal {
            // Diagonal across ranks (e.g. top-left node -> next-rank center node): check if horizontal exit hits a sibling obstacle!
            let hFrom: PortSide = dx >= 0 ? .right : .left
            let hTo: PortSide = dx >= 0 ? .left : .right
            let vFrom: PortSide = dy >= 0 ? .bottom : .top
            let vTo: PortSide = dy >= 0 ? .top : .bottom

            let hStart = src.portPoint(for: hFrom)
            let hCorner = Point2D(x: dst.center.x, y: hStart.y)
            let hBlocked = obstacles.contains { obs in
                let pad = obs.insetBy(dx: -8, dy: -8)
                return segmentIntersectsRect(a: hStart, b: hCorner, rect: pad)
            }
            if hBlocked || abs(dy) >= abs(dx) * 0.65 {
                autoFrom = vFrom
                autoTo = vTo
            } else {
                autoFrom = hFrom
                autoTo = hTo
            }
        } else if abs(dx) >= abs(dy) * 0.85 {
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
        toFraction: Double = 0.5,
        slotBias: Double = 0,
        obstacles: [Rect2D] = []
    ) -> RoutedEdge {
        var lt = 0, rt = 0, tt = 0, bt = 0
        return routeSingle(
            edge: edge,
            src: src,
            dst: dst,
            fromSide: fromSide,
            toSide: toSide,
            fromFraction: fromFraction,
            toFraction: toFraction,
            slotBias: slotBias,
            obstacles: obstacles,
            leftTrack: &lt,
            rightTrack: &rt,
            topTrack: &tt,
            bottomTrack: &bt
        )
    }

    private static func routeSingle(
        edge: CanvasEdge,
        src: CanvasNode,
        dst: CanvasNode,
        fromSide: PortSide,
        toSide: PortSide,
        fromFraction: Double,
        toFraction: Double,
        slotBias: Double,
        obstacles: [Rect2D],
        leftTrack: inout Int,
        rightTrack: inout Int,
        topTrack: inout Int,
        bottomTrack: inout Int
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
                dstFrame: dst.frame,
                slotBias: slotBias,
                obstacles: obstacles,
                leftTrack: &leftTrack,
                rightTrack: &rightTrack,
                topTrack: &topTrack,
                bottomTrack: &bottomTrack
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

    // MARK: - Obstacle-Avoiding Orthogonal Manhattan Router

    private static func orthogonalPolyline(
        start: Point2D,
        end: Point2D,
        fromSide: PortSide,
        toSide: PortSide,
        srcFrame: Rect2D,
        dstFrame: Rect2D,
        slotBias: Double,
        obstacles: [Rect2D],
        leftTrack: inout Int,
        rightTrack: inout Int,
        topTrack: inout Int,
        bottomTrack: inout Int
    ) -> [Point2D] {
        let stub: Double = 22.0
        let p1 = start + fromSide.normal * stub
        let p2 = end + toSide.normal * stub

        let fromHoriz = (fromSide == .left || fromSide == .right)
        let toHoriz = (toSide == .left || toSide == .right)

        // 1. Build clean default orthogonal candidate (with subtle bus staggering)
        var candidate: [Point2D] = [start, p1]

        if fromHoriz && toHoriz {
            let facingEachOther = (fromSide == .right && toSide == .left && p1.x <= p2.x)
                || (fromSide == .left && toSide == .right && p1.x >= p2.x)
            if facingEachOther {
                let rawMidX = (p1.x + p2.x) * 0.5 + slotBias
                let lo = min(p1.x, p2.x)
                let hi = max(p1.x, p2.x)
                let midX = max(lo, min(hi, rawMidX))
                candidate.append(Point2D(x: midX, y: p1.y))
                candidate.append(Point2D(x: midX, y: p2.y))
            } else {
                let detourY: Double
                if abs(srcFrame.center.y - dstFrame.center.y) > (srcFrame.height + dstFrame.height) * 0.5 + 16 {
                    detourY = (srcFrame.center.y + dstFrame.center.y) * 0.5
                } else {
                    detourY = min(srcFrame.minY, dstFrame.minY) - 28.0
                }
                candidate.append(Point2D(x: p1.x, y: detourY))
                candidate.append(Point2D(x: p2.x, y: detourY))
            }
        } else if !fromHoriz && !toHoriz {
            let facingEachOther = (fromSide == .bottom && toSide == .top && p1.y <= p2.y)
                || (fromSide == .top && toSide == .bottom && p1.y >= p2.y)
            if facingEachOther {
                let rawMidY = (p1.y + p2.y) * 0.5 + slotBias
                let lo = min(p1.y, p2.y)
                let hi = max(p1.y, p2.y)
                let midY = max(lo, min(hi, rawMidY))
                candidate.append(Point2D(x: p1.x, y: midY))
                candidate.append(Point2D(x: p2.x, y: midY))
            } else {
                let detourX: Double
                if abs(srcFrame.center.x - dstFrame.center.x) > (srcFrame.width + dstFrame.width) * 0.5 + 16 {
                    detourX = (srcFrame.center.x + dstFrame.center.x) * 0.5
                } else {
                    detourX = max(srcFrame.maxX, dstFrame.maxX) + 32.0
                }
                candidate.append(Point2D(x: detourX, y: p1.y))
                candidate.append(Point2D(x: detourX, y: p2.y))
            }
        } else if fromHoriz && !toHoriz {
            candidate.append(Point2D(x: p2.x, y: p1.y))
        } else {
            candidate.append(Point2D(x: p1.x, y: p2.y))
        }

        candidate.append(p2)
        candidate.append(end)

        guard !obstacles.isEmpty else { return candidate }
        let margin = 12.0
        let padded = obstacles.map { $0.insetBy(dx: -margin, dy: -margin) }

        if !polylineIntersectsObstacles(candidate, obstacles: padded) {
            return candidate
        }

        // 2. Obstacle detected! Compute clean detour around all blocking nodes in the corridor.
        let minY = min(p1.y, p2.y) - 10
        let maxY = max(p1.y, p2.y) + 10
        let minX = min(p1.x, p2.x) - 10
        let maxX = max(p1.x, p2.x) + 10

        let verticalFlow = !fromHoriz || !toHoriz || abs(end.y - start.y) >= abs(end.x - start.x)

        if verticalFlow {
            // Find all obstacles lying in the vertical span between start and end
            let spanObstacles = padded.filter { $0.maxY >= minY && $0.minY <= maxY }
            let blocking = spanObstacles.filter { obs in
                obs.maxX >= minX - 24 && obs.minX <= maxX + 24
            }
            let refSet = blocking.isEmpty ? spanObstacles : blocking
            guard !refSet.isEmpty else { return candidate }

            let clusterMinX = refSet.map(\.minX).min() ?? minX
            let clusterMaxX = refSet.map(\.maxX).max() ?? maxX

            // Compute clear left and right vertical channel X coordinates
            let rightBase = clearChannelX(startingAt: clusterMaxX + 22.0 + Double(rightTrack % 6) * 18.0, step: 22.0, minY: minY, maxY: maxY, obstacles: spanObstacles)
            let leftBase = clearChannelX(startingAt: clusterMinX - 22.0 - Double(leftTrack % 6) * 18.0, step: -22.0, minY: minY, maxY: maxY, obstacles: spanObstacles)

            let rightRoute = [start, p1, Point2D(x: rightBase, y: p1.y), Point2D(x: rightBase, y: p2.y), p2, end]
            let leftRoute = [start, p1, Point2D(x: leftBase, y: p1.y), Point2D(x: leftBase, y: p2.y), p2, end]

            let rightHits = obstacleHitCount(rightRoute, obstacles: padded)
            let leftHits = obstacleHitCount(leftRoute, obstacles: padded)
            let rightLen = polylineLength(rightRoute)
            let leftLen = polylineLength(leftRoute)

            let preferLeft: Bool
            if fromSide == .left {
                preferLeft = leftHits <= rightHits
            } else if fromSide == .right {
                preferLeft = leftHits < rightHits
            } else if leftHits != rightHits {
                preferLeft = leftHits < rightHits
            } else {
                preferLeft = leftLen < rightLen - 8.0
            }

            if preferLeft {
                leftTrack += 1
                return leftRoute
            } else {
                rightTrack += 1
                return rightRoute
            }
        } else {
            // Horizontal flow: detour cleanly above or below blocking obstacles
            let spanObstacles = padded.filter { $0.maxX >= minX && $0.minX <= maxX }
            let blocking = spanObstacles.filter { obs in
                obs.maxY >= minY - 24 && obs.minY <= maxY + 24
            }
            let refSet = blocking.isEmpty ? spanObstacles : blocking
            guard !refSet.isEmpty else { return candidate }

            let clusterMinY = refSet.map(\.minY).min() ?? minY
            let clusterMaxY = refSet.map(\.maxY).max() ?? maxY

            let topBase = clearChannelY(startingAt: clusterMinY - 22.0 - Double(topTrack % 6) * 18.0, step: -22.0, minX: minX, maxX: maxX, obstacles: spanObstacles)
            let bottomBase = clearChannelY(startingAt: clusterMaxY + 22.0 + Double(bottomTrack % 6) * 18.0, step: 22.0, minX: minX, maxX: maxX, obstacles: spanObstacles)

            let topRoute = [start, p1, Point2D(x: p1.x, y: topBase), Point2D(x: p2.x, y: topBase), p2, end]
            let bottomRoute = [start, p1, Point2D(x: p1.x, y: bottomBase), Point2D(x: p2.x, y: bottomBase), p2, end]

            let topHits = obstacleHitCount(topRoute, obstacles: padded)
            let bottomHits = obstacleHitCount(bottomRoute, obstacles: padded)

            if topHits < bottomHits || (topHits == bottomHits && polylineLength(topRoute) <= polylineLength(bottomRoute)) {
                topTrack += 1
                return topRoute
            } else {
                bottomTrack += 1
                return bottomRoute
            }
        }
    }

    private static func clearChannelX(startingAt x0: Double, step: Double, minY: Double, maxY: Double, obstacles: [Rect2D]) -> Double {
        var x = x0
        for _ in 0..<12 {
            let a = Point2D(x: x, y: minY)
            let b = Point2D(x: x, y: maxY)
            if let hit = obstacles.first(where: { segmentIntersectsRect(a: a, b: b, rect: $0) }) {
                x = step > 0 ? (hit.maxX + 18.0) : (hit.minX - 18.0)
            } else {
                break
            }
        }
        return x
    }

    private static func clearChannelY(startingAt y0: Double, step: Double, minX: Double, maxX: Double, obstacles: [Rect2D]) -> Double {
        var y = y0
        for _ in 0..<12 {
            let a = Point2D(x: minX, y: y)
            let b = Point2D(x: maxX, y: y)
            if let hit = obstacles.first(where: { segmentIntersectsRect(a: a, b: b, rect: $0) }) {
                y = step > 0 ? (hit.maxY + 18.0) : (hit.minY - 18.0)
            } else {
                break
            }
        }
        return y
    }

    private static func polylineIntersectsObstacles(_ pts: [Point2D], obstacles: [Rect2D]) -> Bool {
        obstacleHitCount(pts, obstacles: obstacles) > 0
    }

    private static func obstacleHitCount(_ pts: [Point2D], obstacles: [Rect2D]) -> Int {
        guard pts.count >= 2 else { return 0 }
        var hits = 0
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            for rect in obstacles {
                if segmentIntersectsRect(a: a, b: b, rect: rect) {
                    hits += 1
                }
            }
        }
        return hits
    }

    private static func polylineLength(_ pts: [Point2D]) -> Double {
        guard pts.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(pts.count - 1) { total += pts[i].distance(to: pts[i + 1]) }
        return total
    }

    /// Exact axis-aligned / general segment-vs-AABB intersection check.
    public static func segmentIntersectsRect(a: Point2D, b: Point2D, rect: Rect2D) -> Bool {
        let segMinX = min(a.x, b.x), segMaxX = max(a.x, b.x)
        let segMinY = min(a.y, b.y), segMaxY = max(a.y, b.y)
        if segMaxX < rect.minX || segMinX > rect.maxX || segMaxY < rect.minY || segMinY > rect.maxY {
            return false
        }
        if rect.contains(a) || rect.contains(b) { return true }
        // Liang-Barsky parametric clipping
        let dx = b.x - a.x
        let dy = b.y - a.y
        var t0 = 0.0
        var t1 = 1.0
        let checks: [(Double, Double)] = [
            (-dx, a.x - rect.minX),
            ( dx, rect.maxX - a.x),
            (-dy, a.y - rect.minY),
            ( dy, rect.maxY - a.y)
        ]
        for (p, q) in checks {
            if abs(p) < 1e-9 {
                if q < 0 { return false }
            } else {
                let r = q / p
                if p < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }

    // MARK: - Label De-Collision

    private static func chooseLabelPosition(
        routed: RoutedEdge,
        badgeW: Double,
        badgeH: Double,
        occupied: [Rect2D]
    ) -> Point2D {
        let fractions = [0.50, 0.36, 0.64, 0.26, 0.74, 0.43, 0.57, 0.20, 0.80]
        let perpOffsets = [0.0, -16.0, 16.0, -28.0, 28.0]

        var bestPt = routed.labelPosition
        var bestScore = Double.greatestFiniteMagnitude

        for perp in perpOffsets {
            for f in fractions {
                let (pt, tan) = routed.sample(atFraction: f)
                let normal = Point2D(x: -tan.y, y: tan.x)
                let cand = Point2D(x: pt.x + normal.x * perp, y: pt.y + normal.y * perp)
                let box = Rect2D(x: cand.x - badgeW * 0.5, y: cand.y - badgeH * 0.5, width: badgeW, height: badgeH)

                var overlapArea = 0.0
                for occ in occupied where box.intersects(occ) {
                    let ox = max(0, min(box.maxX, occ.maxX) - max(box.minX, occ.minX))
                    let oy = max(0, min(box.maxY, occ.maxY) - max(box.minY, occ.minY))
                    overlapArea += ox * oy
                }
                if overlapArea == 0 {
                    return cand
                }
                let score = overlapArea + abs(f - 0.5) * 40.0 + abs(perp) * 4.0
                if score < bestScore {
                    bestScore = score
                    bestPt = cand
                }
            }
        }
        return bestPt
    }

    // MARK: - Polyline Cleanup & Fillet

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
