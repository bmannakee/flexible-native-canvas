import Foundation

public enum LayoutEngine {
    /// Applies auto-layout to a CanvasDocument in place, respecting module/frame containers.
    public static func apply(to document: inout CanvasDocument, options: LayoutOptions = LayoutOptions()) {
        guard !document.nodes.isEmpty else { return }

        let targetSet: Set<String>?
        if let ids = options.nodeIds, !ids.isEmpty {
            targetSet = Set(ids)
        } else {
            targetSet = nil
        }

        switch options.algorithm {
        case .hierarchical:
            applyCompoundHierarchical(to: &document, options: options, targetSet: targetSet, statePriority: false)
        case .stateMachine:
            var stateOpts = options
            stateOpts.direction = options.direction
            applyCompoundHierarchical(to: &document, options: stateOpts, targetSet: targetSet, statePriority: true)
        case .grid:
            applyGridLayout(to: &document, options: options, targetSet: targetSet)
        case .force:
            applyForceLayout(to: &document, options: options, targetSet: targetSet)
        }
    }

    // MARK: - Compound Hierarchical (Sugiyama-style) Layout

    private static func applyCompoundHierarchical(
        to document: inout CanvasDocument,
        options: LayoutOptions,
        targetSet: Set<String>?,
        statePriority: Bool
    ) {
        var nodeIndex: [String: Int] = [:]
        for (i, n) in document.nodes.enumerated() {
            nodeIndex[n.id] = i
        }

        // Group children by parentId (only for existing parent containers)
        var childrenByParent: [String: [String]] = [:]
        var topLevelIds: [String] = []

        for node in document.nodes {
            if let targetSet, !targetSet.contains(node.id) { continue }
            if let pid = node.parentId,
               let pIdx = nodeIndex[pid],
               document.nodes[pIdx].kind.isContainer,
               targetSet == nil || targetSet!.contains(pid) {
                childrenByParent[pid, default: []].append(node.id)
            } else {
                topLevelIds.append(node.id)
            }
        }

        // Step 1: Layout inside each container first (bottom-up for nested containers)
        let containerIds = document.nodes
            .filter { $0.kind.isContainer && (childrenByParent[$0.id]?.isEmpty == false) }
            .map(\.id)

        // Sort containers deepest-first by ancestor depth
        let sortedContainers = containerIds.sorted { a, b in
            depthOf(a, nodes: document.nodes, index: nodeIndex) > depthOf(b, nodes: document.nodes, index: nodeIndex)
        }

        let headerHeight: Double = 46.0
        for containerId in sortedContainers {
            guard let childIds = childrenByParent[containerId], !childIds.isEmpty,
                  let cIdx = nodeIndex[containerId]
            else { continue }

            let childSet = Set(childIds)
            // Edges internal to this container
            let internalEdges = document.edges.compactMap { e -> (String, String)? in
                guard childSet.contains(e.fromNode), childSet.contains(e.toNode), e.fromNode != e.toNode else { return nil }
                return (e.fromNode, e.toNode)
            }

            var childOpts = options
            childOpts.nodeSpacing = max(28, options.nodeSpacing * 0.8)
            childOpts.rankSpacing = max(64, options.rankSpacing * 0.78)

            let localPositions = sugiyamaPositions(
                nodeIds: childIds,
                edges: internalEdges,
                nodes: document.nodes,
                nodeIndex: nodeIndex,
                options: childOpts,
                statePriority: statePriority
            )

            // Compute tight local bounding box of children
            var minX = Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude
            var maxX = -Double.greatestFiniteMagnitude
            var maxY = -Double.greatestFiniteMagnitude

            for cid in childIds {
                guard let pos = localPositions[cid], let idx = nodeIndex[cid] else { continue }
                let w = document.nodes[idx].width
                let h = document.nodes[idx].height
                minX = min(minX, pos.x)
                minY = min(minY, pos.y)
                maxX = max(maxX, pos.x + w)
                maxY = max(maxY, pos.y + h)
            }

            let pad = options.groupPadding
            let contentW = max(180, maxX - minX)
            let contentH = max(80, maxY - minY)

            // Store child offsets relative to container origin (0,0) temporarily
            let originX = document.nodes[cIdx].x
            let originY = document.nodes[cIdx].y
            document.nodes[cIdx].width = snap(contentW + pad * 2, grid: options.snapToGrid)
            document.nodes[cIdx].height = snap(contentH + headerHeight + pad * 1.5, grid: options.snapToGrid)

            for cid in childIds {
                guard let pos = localPositions[cid], let idx = nodeIndex[cid] else { continue }
                let oldX = document.nodes[idx].x
                let oldY = document.nodes[idx].y
                let newX = originX + pad + (pos.x - minX)
                let newY = originY + headerHeight + (pos.y - minY)
                translateSubtree(
                    rootId: cid,
                    dx: newX - oldX,
                    dy: newY - oldY,
                    nodes: &document.nodes,
                    nodeIndex: nodeIndex,
                    childrenByParent: childrenByParent
                )
            }
        }

        // Step 2: Layout top-level nodes & containers, lifting child edges to their top-level ancestor
        var topAncestor: [String: String] = [:]
        let topSet = Set(topLevelIds)
        for node in document.nodes {
            var curr = node.id
            var visited = Set<String>()
            while let pid = nodeIndex[curr].flatMap({ document.nodes[$0].parentId }),
                  nodeIndex[pid] != nil,
                  !visited.contains(pid) {
                visited.insert(curr)
                curr = pid
                if topSet.contains(curr) { break }
            }
            if topSet.contains(curr) {
                topAncestor[node.id] = curr
            }
        }

        var liftedEdges: [(String, String)] = []
        var seenPairs = Set<String>()
        for e in document.edges {
            guard let a = topAncestor[e.fromNode], let b = topAncestor[e.toNode], a != b else { continue }
            let key = "\(a)->\(b)"
            if seenPairs.insert(key).inserted {
                liftedEdges.append((a, b))
            }
        }

        let topPositions = sugiyamaPositions(
            nodeIds: topLevelIds,
            edges: liftedEdges,
            nodes: document.nodes,
            nodeIndex: nodeIndex,
            options: options,
            statePriority: statePriority
        )

        // Translate each top-level node and all of its descendants to the computed position
        for tid in topLevelIds {
            guard let pos = topPositions[tid], let idx = nodeIndex[tid] else { continue }
            let dx = pos.x - document.nodes[idx].x
            let dy = pos.y - document.nodes[idx].y
            translateSubtree(
                rootId: tid,
                dx: dx,
                dy: dy,
                nodes: &document.nodes,
                nodeIndex: nodeIndex,
                childrenByParent: childrenByParent
            )
        }
    }

    private static func translateSubtree(
        rootId: String,
        dx: Double,
        dy: Double,
        nodes: inout [CanvasNode],
        nodeIndex: [String: Int],
        childrenByParent: [String: [String]]
    ) {
        guard let idx = nodeIndex[rootId] else { return }
        nodes[idx].x += dx
        nodes[idx].y += dy
        if let kids = childrenByParent[rootId] {
            for kid in kids {
                translateSubtree(
                    rootId: kid,
                    dx: dx,
                    dy: dy,
                    nodes: &nodes,
                    nodeIndex: nodeIndex,
                    childrenByParent: childrenByParent
                )
            }
        }
    }

    private static func depthOf(_ id: String, nodes: [CanvasNode], index: [String: Int]) -> Int {
        var depth = 0
        var curr = id
        var seen = Set<String>()
        while let i = index[curr], let pid = nodes[i].parentId, !seen.contains(pid) {
            seen.insert(curr)
            curr = pid
            depth += 1
        }
        return depth
    }

    /// Core Sugiyama-style DAG layout: cycle breaking -> layer assignment -> barycenter ordering -> coordinates.
    private static func sugiyamaPositions(
        nodeIds: [String],
        edges: [(String, String)],
        nodes: [CanvasNode],
        nodeIndex: [String: Int],
        options: LayoutOptions,
        statePriority: Bool
    ) -> [String: Point2D] {
        guard !nodeIds.isEmpty else { return [:] }
        if nodeIds.count == 1, let only = nodeIds.first {
            return [only: Point2D(x: 0, y: 0)]
        }

        let orderedIds = nodeIds.sorted { a, b in
            let na = nodeIndex[a].map { nodes[$0] }
            let nb = nodeIndex[b].map { nodes[$0] }
            if statePriority {
                let pa = stateOrderPriority(na?.kind)
                let pb = stateOrderPriority(nb?.kind)
                if pa != pb { return pa < pb }
            }
            return (na?.title ?? a) < (nb?.title ?? b)
        }

        // 1. Cycle breaking via DFS
        var rawAdj: [String: [String]] = [:]
        for (u, v) in edges {
            rawAdj[u, default: []].append(v)
        }

        var dagAdj: [String: [String]] = [:]
        var dagParents: [String: [String]] = [:]
        var state: [String: Int] = [:] // 0=unvisited, 1=visiting, 2=done

        func dfs(_ u: String) {
            state[u] = 1
            for v in rawAdj[u] ?? [] {
                let st = state[v] ?? 0
                if st == 1 {
                    // Back-edge: skip in DAG layering so cycles break cleanly
                    continue
                }
                dagAdj[u, default: []].append(v)
                dagParents[v, default: []].append(u)
                if st == 0 {
                    dfs(v)
                }
            }
            state[u] = 2
        }

        // Start DFS from sources (in-degree 0 or initialState) first
        var inDeg: [String: Int] = [:]
        for (_, v) in edges { inDeg[v, default: 0] += 1 }
        let startOrder = orderedIds.sorted { a, b in
            let ia = inDeg[a] ?? 0
            let ib = inDeg[b] ?? 0
            if statePriority {
                let pa = stateOrderPriority(nodeIndex[a].map { nodes[$0].kind })
                let pb = stateOrderPriority(nodeIndex[b].map { nodes[$0].kind })
                if pa != pb { return pa < pb }
            }
            if (ia == 0) != (ib == 0) { return ia == 0 }
            return a < b
        }
        for id in startOrder where (state[id] ?? 0) == 0 {
            dfs(id)
        }

        // 2. Longest-path layer assignment (Kahn topological traversal)
        var remIn: [String: Int] = [:]
        for id in orderedIds { remIn[id] = dagParents[id]?.count ?? 0 }
        var queue = orderedIds.filter { (remIn[$0] ?? 0) == 0 }
        var rank: [String: Int] = [:]
        for id in orderedIds { rank[id] = 0 }

        var qIdx = 0
        while qIdx < queue.count {
            let u = queue[qIdx]
            qIdx += 1
            let r = rank[u] ?? 0
            for v in dagAdj[u] ?? [] {
                rank[v] = max(rank[v] ?? 0, r + 1)
                remIn[v] = (remIn[v] ?? 1) - 1
                if remIn[v] == 0 {
                    queue.append(v)
                }
            }
        }

        // For state diagrams, push finalState nodes to the last layer
        if statePriority {
            let maxR = rank.values.max() ?? 0
            for id in orderedIds {
                if let idx = nodeIndex[id], nodes[idx].kind == .finalState {
                    rank[id] = max(rank[id] ?? 0, maxR)
                }
            }
        }

        // Group nodes into layers
        let maxRank = rank.values.max() ?? 0
        var layers: [[String]] = Array(repeating: [], count: maxRank + 1)
        for id in orderedIds {
            let r = min(maxRank, max(0, rank[id] ?? 0))
            layers[r].append(id)
        }

        // 3. Barycenter crossing minimization (4 sweeps)
        for _ in 0..<4 {
            // Forward sweep
            if layers.count > 1 {
                for r in 1..<layers.count {
                    var prevPos: [String: Double] = [:]
                    for (idx, nid) in layers[r - 1].enumerated() { prevPos[nid] = Double(idx) }
                    layers[r].sort { a, b in
                        barycenter(of: a, neighbors: dagParents[a] ?? [], positions: prevPos)
                            < barycenter(of: b, neighbors: dagParents[b] ?? [], positions: prevPos)
                    }
                }
                // Backward sweep
                for r in stride(from: layers.count - 2, through: 0, by: -1) {
                    var nextPos: [String: Double] = [:]
                    for (idx, nid) in layers[r + 1].enumerated() { nextPos[nid] = Double(idx) }
                    layers[r].sort { a, b in
                        barycenter(of: a, neighbors: dagAdj[a] ?? [], positions: nextPos)
                            < barycenter(of: b, neighbors: dagAdj[b] ?? [], positions: nextPos)
                    }
                }
            }
        }

        // 4. Coordinate assignment (centered along cross-axis, crisp grid snapping)
        var result: [String: Point2D] = [:]
        let isLR = (options.direction == .leftToRight)

        // Precompute layer thicknesses & spans
        var layerPrimarySize: [Double] = []
        var layerCrossSpan: [Double] = []

        for layer in layers {
            var maxPrimary = 0.0
            var totalCross = 0.0
            for (i, id) in layer.enumerated() {
                let w = nodeIndex[id].map { nodes[$0].width } ?? 200
                let h = nodeIndex[id].map { nodes[$0].height } ?? 80
                if isLR {
                    maxPrimary = max(maxPrimary, w)
                    totalCross += h
                } else {
                    maxPrimary = max(maxPrimary, h)
                    totalCross += w
                }
                if i > 0 { totalCross += options.nodeSpacing }
            }
            layerPrimarySize.append(maxPrimary)
            layerCrossSpan.append(totalCross)
        }

        let maxCrossSpan = layerCrossSpan.max() ?? 0
        var primaryCursor = 0.0

        for (r, layer) in layers.enumerated() {
            let pSize = layerPrimarySize[r]
            var crossCursor = (maxCrossSpan - layerCrossSpan[r]) * 0.5

            for id in layer {
                let w = nodeIndex[id].map { nodes[$0].width } ?? 200
                let h = nodeIndex[id].map { nodes[$0].height } ?? 80
                let px: Double
                let py: Double
                if isLR {
                    px = primaryCursor + (pSize - w) * 0.5
                    py = crossCursor
                    crossCursor += h + options.nodeSpacing
                } else {
                    px = crossCursor
                    py = primaryCursor + (pSize - h) * 0.5
                    crossCursor += w + options.nodeSpacing
                }
                result[id] = Point2D(
                    x: snap(px, grid: options.snapToGrid),
                    y: snap(py, grid: options.snapToGrid)
                )
            }
            primaryCursor += pSize + options.rankSpacing
        }

        return result
    }

    private static func stateOrderPriority(_ kind: NodeKind?) -> Int {
        switch kind {
        case .initialState: return 0
        case .finalState: return 2
        default: return 1
        }
    }

    private static func barycenter(of id: String, neighbors: [String], positions: [String: Double]) -> Double {
        let valid = neighbors.compactMap { positions[$0] }
        guard !valid.isEmpty else { return Double.greatestFiniteMagnitude * 0.5 }
        return valid.reduce(0, +) / Double(valid.count)
    }

    // MARK: - Grid Layout

    private static func applyGridLayout(
        to document: inout CanvasDocument,
        options: LayoutOptions,
        targetSet: Set<String>?
    ) {
        let indices = document.nodes.indices.filter { idx in
            let n = document.nodes[idx]
            let inTarget = targetSet == nil || targetSet!.contains(n.id)
            return inTarget && !n.kind.isContainer
        }
        guard !indices.isEmpty else { return }

        let cols = max(1, Int(ceil(sqrt(Double(indices.count)))))
        let cellW = (indices.map { document.nodes[$0].width }.max() ?? 220) + options.nodeSpacing
        let cellH = (indices.map { document.nodes[$0].height }.max() ?? 90) + options.nodeSpacing

        for (order, idx) in indices.enumerated() {
            let col = order % cols
            let row = order / cols
            document.nodes[idx].x = snap(Double(col) * cellW, grid: options.snapToGrid)
            document.nodes[idx].y = snap(Double(row) * cellH, grid: options.snapToGrid)
        }
    }

    // MARK: - Force-Directed Layout (Fruchterman-Reingold + Overlap Removal)

    private static func applyForceLayout(
        to document: inout CanvasDocument,
        options: LayoutOptions,
        targetSet: Set<String>?
    ) {
        let indices = document.nodes.indices.filter { idx in
            let n = document.nodes[idx]
            let inTarget = targetSet == nil || targetSet!.contains(n.id)
            return inTarget && !n.kind.isContainer
        }
        guard indices.count > 1 else { return }

        var idToLocal: [String: Int] = [:]
        for (local, idx) in indices.enumerated() {
            idToLocal[document.nodes[idx].id] = local
        }

        let n = indices.count
        var pos: [Point2D] = []
        pos.reserveCapacity(n)
        // Deterministic circular initial placement so layout is reproducible
        let radius = max(240.0, Double(n) * 42.0)
        for i in 0..<n {
            let angle = (2.0 * Double.pi * Double(i)) / Double(n)
            pos.append(Point2D(x: cos(angle) * radius, y: sin(angle) * radius))
        }

        let links: [(Int, Int)] = document.edges.compactMap { e in
            guard let a = idToLocal[e.fromNode], let b = idToLocal[e.toNode], a != b else { return nil }
            return (a, b)
        }

        let idealDist = max(240.0, options.rankSpacing * 2.4)
        var temp = radius * 0.65
        let iterations = 110

        for _ in 0..<iterations {
            var disp = Array(repeating: Point2D.zero, count: n)

            // Repulsive forces
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let dx = pos[i].x - pos[j].x
                    let dy = pos[i].y - pos[j].y
                    let dist = max(12.0, hypot(dx, dy))
                    let force = (idealDist * idealDist) / dist
                    let fx = (dx / dist) * force
                    let fy = (dy / dist) * force
                    disp[i].x += fx
                    disp[i].y += fy
                    disp[j].x -= fx
                    disp[j].y -= fy
                }
            }

            // Attractive forces along edges
            for (u, v) in links {
                let dx = pos[u].x - pos[v].x
                let dy = pos[u].y - pos[v].y
                let dist = max(12.0, hypot(dx, dy))
                let force = (dist * dist) / idealDist
                let fx = (dx / dist) * force * 0.6
                let fy = (dy / dist) * force * 0.6
                disp[u].x -= fx
                disp[u].y -= fy
                disp[v].x += fx
                disp[v].y += fy
            }

            // Gentle gravity toward origin
            for i in 0..<n {
                disp[i].x -= pos[i].x * 0.04
                disp[i].y -= pos[i].y * 0.04
                let dLen = max(0.001, hypot(disp[i].x, disp[i].y))
                let step = min(dLen, temp)
                pos[i].x += (disp[i].x / dLen) * step
                pos[i].y += (disp[i].y / dLen) * step
            }
            temp *= 0.94
        }

        // Overlap resolution pass
        for _ in 0..<18 {
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let ni = document.nodes[indices[i]]
                    let nj = document.nodes[indices[j]]
                    let minSepX = (ni.width + nj.width) * 0.5 + options.nodeSpacing * 0.6
                    let minSepY = (ni.height + nj.height) * 0.5 + options.nodeSpacing * 0.6
                    let dx = pos[j].x - pos[i].x
                    let dy = pos[j].y - pos[i].y
                    let overlapX = minSepX - abs(dx)
                    let overlapY = minSepY - abs(dy)
                    if overlapX > 0 && overlapY > 0 {
                        if overlapX < overlapY {
                            let push = (overlapX * 0.52) * (dx >= 0 ? 1 : -1)
                            pos[i].x -= push
                            pos[j].x += push
                        } else {
                            let push = (overlapY * 0.52) * (dy >= 0 ? 1 : -1)
                            pos[i].y -= push
                            pos[j].y += push
                        }
                    }
                }
            }
        }

        for (local, idx) in indices.enumerated() {
            let w = document.nodes[idx].width
            let h = document.nodes[idx].height
            document.nodes[idx].x = snap(pos[local].x - w * 0.5, grid: options.snapToGrid)
            document.nodes[idx].y = snap(pos[local].y - h * 0.5, grid: options.snapToGrid)
        }
    }

    private static func snap(_ value: Double, grid: Double) -> Double {
        guard grid > 0.5 else { return round(value) }
        return round(value / grid) * grid
    }
}
