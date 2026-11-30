import Foundation

public enum LayoutEngine {
    /// Applies auto-layout to a CanvasDocument in place, respecting:
    /// - module/frame containers,
    /// - per-node `pinned` (`pin: true`) and `options.excludeNodeIds` freezes,
    /// - declaration-order cycle breaking (loop-back edges never flip chains upside down),
    /// - diamond branch direction semantics,
    /// - dedicated `ladder` algorithm for vertical decision chains with right-hand branch results & left-hand side inputs.
    public static func apply(to document: inout CanvasDocument, options: LayoutOptions = LayoutOptions()) {
        guard !document.nodes.isEmpty else { return }

        // Snapshot frozen (pinned or explicitly excluded) nodes so they stay strictly put
        let excludedSet = Set(options.excludeNodeIds ?? [])
        var frozenOrigins: [String: Point2D] = [:]
        for n in document.nodes where n.pinned || excludedSet.contains(n.id) {
            frozenOrigins[n.id] = Point2D(x: n.x, y: n.y)
        }

        let targetSet: Set<String>?
        if let ids = options.nodeIds, !ids.isEmpty {
            targetSet = Set(ids).subtracting(frozenOrigins.keys)
        } else if !frozenOrigins.isEmpty {
            let movable = document.nodes.map(\.id).filter { frozenOrigins[$0] == nil }
            targetSet = Set(movable)
        } else {
            targetSet = nil
        }

        switch options.algorithm {
        case .hierarchical:
            applyCompoundHierarchical(to: &document, options: options, targetSet: targetSet, statePriority: false)
        case .ladder:
            applyLadderLayout(to: &document, options: options, targetSet: targetSet)
        case .stateMachine:
            var stateOpts = options
            stateOpts.direction = options.direction
            applyCompoundHierarchical(to: &document, options: stateOpts, targetSet: targetSet, statePriority: true)
        case .grid:
            applyGridLayout(to: &document, options: options, targetSet: targetSet)
        case .force:
            applyForceLayout(to: &document, options: options, targetSet: targetSet)
        }

        // Restore any frozen nodes in case a parent container translation moved them
        if !frozenOrigins.isEmpty {
            for i in document.nodes.indices {
                if let orig = frozenOrigins[document.nodes[i].id] {
                    document.nodes[i].x = orig.x
                    document.nodes[i].y = orig.y
                }
            }
        }
    }

    // MARK: - Ladder Layout (Decision Chain Column + Right Branches + Left Side-Inputs)

    private static func applyLadderLayout(
        to document: inout CanvasDocument,
        options: LayoutOptions,
        targetSet: Set<String>?
    ) {
        var nodeIndex: [String: Int] = [:]
        var declOrder: [String: Int] = [:]
        for (i, n) in document.nodes.enumerated() {
            nodeIndex[n.id] = i
            declOrder[n.id] = i
        }

        let movableIds = document.nodes
            .filter { !$0.kind.isContainer && (targetSet == nil || targetSet!.contains($0.id)) }
            .map(\.id)
        guard !movableIds.isEmpty else { return }
        let movableSet = Set(movableIds)

        var outEdges: [String: [CanvasEdge]] = [:]
        var inEdges: [String: [CanvasEdge]] = [:]
        for e in document.edges where movableSet.contains(e.fromNode) && movableSet.contains(e.toNode) && e.fromNode != e.toNode {
            outEdges[e.fromNode, default: []].append(e)
            inEdges[e.toNode, default: []].append(e)
        }

        // 1. Identify side-input nodes (e.g., dashed config/context nodes with 0 in-degree feeding a mid-chain node)
        var sideInputsByTarget: [String: [String]] = [:]
        var sideInputSet = Set<String>()
        for id in movableIds {
            let ins = inEdges[id] ?? []
            let outs = outEdges[id] ?? []
            if ins.isEmpty && !outs.isEmpty {
                let allDashed = outs.allSatisfy { $0.lineStyle == .dashed || $0.fromSide == .right }
                if allDashed, let firstTarget = outs.first?.toNode {
                    sideInputsByTarget[firstTarget, default: []].append(id)
                    sideInputSet.insert(id)
                }
            }
        }

        // 2. Pick primary entry node (initialState first, else first-declared source not in sideInputSet)
        let candidateStarts = movableIds.filter { !sideInputSet.contains($0) }
        let entryId = candidateStarts.first { nodeIndex[$0].map { document.nodes[$0].kind == .initialState } == true }
            ?? candidateStarts.first { id in
                let forwardIns = (inEdges[id] ?? []).filter { e in
                    !sideInputSet.contains(e.fromNode) && (declOrder[e.fromNode] ?? 0) < (declOrder[id] ?? 0)
                }
                return forwardIns.isEmpty
            }
            ?? candidateStarts.first
            ?? movableIds[0]

        // 3. Walk the primary vertical spine (keeping decisions in a straight vertical column)
        var spine: [String] = []
        var visited = Set<String>(sideInputSet)
        var rightBranchesBySpine: [String: [String]] = [:]

        var curr: String? = entryId
        while let u = curr, !visited.contains(u) {
            spine.append(u)
            visited.insert(u)

            let outs = (outEdges[u] ?? []).filter { !visited.contains($0.toNode) }
            if outs.isEmpty { break }

            let isDecision = nodeIndex[u].map { document.nodes[$0].kind == .decision } == true
            var spineEdge: CanvasEdge? = nil
            var branchEdges: [CanvasEdge] = []

            if outs.count == 1 {
                let only = outs[0]
                if only.fromSide == .right {
                    branchEdges.append(only)
                } else {
                    spineEdge = only
                }
            } else {
                // Separate explicit side/yes branches from the downward continuation
                let sortedOuts = outs.sorted { a, b in
                    let sa = isSideBranchEdge(a, fromDecision: isDecision) ? 1 : 0
                    let sb = isSideBranchEdge(b, fromDecision: isDecision) ? 1 : 0
                    if sa != sb { return sa < sb }
                    return (declOrder[a.toNode] ?? 0) < (declOrder[b.toNode] ?? 0)
                }
                spineEdge = sortedOuts.first
                branchEdges = Array(sortedOuts.dropFirst())
            }

            for bEdge in branchEdges {
                if !visited.contains(bEdge.toNode) {
                    rightBranchesBySpine[u, default: []].append(bEdge.toNode)
                }
            }
            curr = spineEdge?.toNode
        }

        let spineSet = Set(spine)
        let spineCenterX = 0.0
        let maxSpineWidth = spine.compactMap { nodeIndex[$0].map { document.nodes[$0].width } }.max() ?? 240.0
        let colGap = max(84.0, options.nodeSpacing * 2.0)
        let rowGap = max(68.0, options.rankSpacing * 0.82)

        // 4. Position main spine vertically centered on X = 0
        var cursorY = 0.0
        var spineMidY: [String: Double] = [:]

        for id in spine {
            guard let idx = nodeIndex[id] else { continue }
            let w = document.nodes[idx].width
            let h = document.nodes[idx].height
            document.nodes[idx].x = snap(spineCenterX - w * 0.5, grid: options.snapToGrid)
            document.nodes[idx].y = snap(cursorY, grid: options.snapToGrid)
            spineMidY[id] = document.nodes[idx].y + h * 0.5

            // Place any left-hand side-input nodes cleanly beside this spine node
            if let sideIns = sideInputsByTarget[id] {
                var leftCursorX = spineCenterX - maxSpineWidth * 0.5 - colGap
                for sId in sideIns {
                    guard let sIdx = nodeIndex[sId] else { continue }
                    let sw = document.nodes[sIdx].width
                    let sh = document.nodes[sIdx].height
                    document.nodes[sIdx].x = snap(leftCursorX - sw, grid: options.snapToGrid)
                    document.nodes[sIdx].y = snap((spineMidY[id] ?? cursorY) - sh * 0.5, grid: options.snapToGrid)
                    leftCursorX -= (sw + options.nodeSpacing)
                }
            }

            // Place right-hand branch results aligned with this spine node (and chain non-spine follow-ups rightward)
            var rowExtraBottom = document.nodes[idx].y + h
            if let branches = rightBranchesBySpine[id] {
                var branchY = document.nodes[idx].y
                for bId in branches where !visited.contains(bId) {
                    var rightCursorX = spineCenterX + maxSpineWidth * 0.5 + colGap
                    var chainNode: String? = bId
                    while let cId = chainNode, !visited.contains(cId), !spineSet.contains(cId) {
                        visited.insert(cId)
                        guard let cIdx = nodeIndex[cId] else { break }
                        let cw = document.nodes[cIdx].width
                        let ch = document.nodes[cIdx].height
                        document.nodes[cIdx].x = snap(rightCursorX, grid: options.snapToGrid)
                        document.nodes[cIdx].y = snap(branchY + (h - ch) * 0.5, grid: options.snapToGrid)
                        rowExtraBottom = max(rowExtraBottom, document.nodes[cIdx].y + ch)
                        rightCursorX += cw + colGap * 0.85
                        // Continue rightward only along non-spine descendants
                        chainNode = (outEdges[cId] ?? [])
                            .map(\.toNode)
                            .first(where: { !visited.contains($0) && !spineSet.contains($0) })
                    }
                    branchY = rowExtraBottom + options.nodeSpacing * 0.75
                }
            }

            cursorY = max(cursorY + h, rowExtraBottom) + rowGap
        }

        // 5. Place any remaining disconnected/unvisited nodes cleanly in a bottom strip
        let remaining = movableIds.filter { !visited.contains($0) }
        if !remaining.isEmpty {
            var remX = spineCenterX - maxSpineWidth * 0.5
            for id in remaining {
                guard let idx = nodeIndex[id] else { continue }
                document.nodes[idx].x = snap(remX, grid: options.snapToGrid)
                document.nodes[idx].y = snap(cursorY, grid: options.snapToGrid)
                remX += document.nodes[idx].width + options.nodeSpacing
            }
        }
    }

    private static func isSideBranchEdge(_ edge: CanvasEdge, fromDecision: Bool) -> Bool {
        if edge.fromSide == .right || edge.fromSide == .left { return true }
        guard fromDecision, let raw = edge.label?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        let sideKeywords = ["yes", "true", "match", "hit", "skip", "exit", "abort", "return", "emit", "reject", "drop", "early", "pass", "ok", "0"]
        if sideKeywords.contains(where: { raw == $0 || raw.hasPrefix($0 + " ") }) {
            return true
        }
        return false
    }

    // MARK: - Compound Hierarchical (Sugiyama-style) Layout

    private static func applyCompoundHierarchical(
        to document: inout CanvasDocument,
        options: LayoutOptions,
        targetSet: Set<String>?,
        statePriority: Bool
    ) {
        var nodeIndex: [String: Int] = [:]
        var declOrder: [String: Int] = [:]
        for (i, n) in document.nodes.enumerated() {
            nodeIndex[n.id] = i
            declOrder[n.id] = i
        }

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

        let sortedContainers = containerIds.sorted { a, b in
            depthOf(a, nodes: document.nodes, index: nodeIndex) > depthOf(b, nodes: document.nodes, index: nodeIndex)
        }

        let headerHeight: Double = 46.0
        for containerId in sortedContainers {
            guard let childIds = childrenByParent[containerId], !childIds.isEmpty,
                  let cIdx = nodeIndex[containerId]
            else { continue }

            let childSet = Set(childIds)
            let internalEdges = document.edges.filter { e in
                childSet.contains(e.fromNode) && childSet.contains(e.toNode) && e.fromNode != e.toNode
            }

            var childOpts = options
            childOpts.nodeSpacing = max(28, options.nodeSpacing * 0.8)
            childOpts.rankSpacing = max(64, options.rankSpacing * 0.78)

            let localPositions = sugiyamaPositions(
                nodeIds: childIds,
                edges: internalEdges,
                nodes: document.nodes,
                nodeIndex: nodeIndex,
                declOrder: declOrder,
                options: childOpts,
                statePriority: statePriority
            )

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

        var liftedEdges: [CanvasEdge] = []
        var seenPairs = Set<String>()
        for e in document.edges {
            guard let a = topAncestor[e.fromNode], let b = topAncestor[e.toNode], a != b else { continue }
            let key = "\(a)->\(b)"
            if seenPairs.insert(key).inserted {
                var lifted = e
                lifted.fromNode = a
                lifted.toNode = b
                liftedEdges.append(lifted)
            }
        }

        let topPositions = sugiyamaPositions(
            nodeIds: topLevelIds,
            edges: liftedEdges,
            nodes: document.nodes,
            nodeIndex: nodeIndex,
            declOrder: declOrder,
            options: options,
            statePriority: statePriority
        )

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
            seen.insert(pid)
            curr = pid
            depth += 1
        }
        return depth
    }

    /// Core Sugiyama-style DAG layout with declaration-order cycle breaking and branch-side ordering.
    private static func sugiyamaPositions(
        nodeIds: [String],
        edges: [CanvasEdge],
        nodes: [CanvasNode],
        nodeIndex: [String: Int],
        declOrder: [String: Int],
        options: LayoutOptions,
        statePriority: Bool
    ) -> [String: Point2D] {
        guard !nodeIds.isEmpty else { return [:] }
        if nodeIds.count == 1, let only = nodeIds.first {
            return [only: Point2D(x: 0, y: 0)]
        }

        // Preserve author declaration order (with initialState first, finalState last)
        let orderedIds = nodeIds.sorted { a, b in
            let na = nodeIndex[a].map { nodes[$0] }
            let nb = nodeIndex[b].map { nodes[$0] }
            let pa = stateOrderPriority(na?.kind)
            let pb = stateOrderPriority(nb?.kind)
            if pa != pb { return pa < pb }
            return (declOrder[a] ?? 0) < (declOrder[b] ?? 0)
        }

        // 1. Cycle breaking via DFS starting from true forward roots (in declaration order so loops never invert chains!)
        var rawAdj: [String: [CanvasEdge]] = [:]
        var forwardInDeg: [String: Int] = [:]
        var totalInDeg: [String: Int] = [:]
        for e in edges {
            rawAdj[e.fromNode, default: []].append(e)
            totalInDeg[e.toNode, default: 0] += 1
            // Don't let dashed side/back edges or later->earlier loop edges disqualify a root
            if e.lineStyle != .dashed && (declOrder[e.fromNode] ?? 0) < (declOrder[e.toNode] ?? 0) {
                forwardInDeg[e.toNode, default: 0] += 1
            }
        }

        var dagAdj: [String: [String]] = [:]
        var dagParents: [String: [String]] = [:]
        var state: [String: Int] = [:] // 0=unvisited, 1=visiting, 2=done

        // Track explicit side-exit preference for barycenter tie-breaking (e.g. fromSide == .right -> push right!)
        var sidePreference: [String: Double] = [:]
        for e in edges {
            if e.fromSide == .right { sidePreference[e.toNode] = 1.0 }
            else if e.fromSide == .left { sidePreference[e.toNode] = -1.0 }
            else if let idx = nodeIndex[e.fromNode], nodes[idx].kind == .decision, isSideBranchEdge(e, fromDecision: true) {
                sidePreference[e.toNode] = 0.6
            }
        }

        func dfs(_ u: String) {
            state[u] = 1
            let sortedOuts = (rawAdj[u] ?? []).sorted { a, b in
                // Visit forward edges before backward loop edges
                let aBack = (declOrder[a.toNode] ?? 0) < (declOrder[u] ?? 0) ? 1 : 0
                let bBack = (declOrder[b.toNode] ?? 0) < (declOrder[u] ?? 0) ? 1 : 0
                if aBack != bBack { return aBack < bBack }
                return (declOrder[a.toNode] ?? 0) < (declOrder[b.toNode] ?? 0)
            }
            for edge in sortedOuts {
                let v = edge.toNode
                let st = state[v] ?? 0
                if st == 1 {
                    // Back-edge: skip in DAG layering so loop-backs never flip the graph!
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

        let startOrder = orderedIds.sorted { a, b in
            let pa = stateOrderPriority(nodeIndex[a].map { nodes[$0].kind })
            let pb = stateOrderPriority(nodeIndex[b].map { nodes[$0].kind })
            if pa != pb { return pa < pb }
            let fia = forwardInDeg[a] ?? 0
            let fib = forwardInDeg[b] ?? 0
            if (fia == 0) != (fib == 0) { return fia == 0 }
            let tia = totalInDeg[a] ?? 0
            let tib = totalInDeg[b] ?? 0
            if (tia == 0) != (tib == 0) { return tia == 0 }
            return (declOrder[a] ?? 0) < (declOrder[b] ?? 0)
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

        // Always keep finalState at the terminal layer
        if statePriority || orderedIds.contains(where: { nodeIndex[$0].map { nodes[$0].kind == .finalState } == true }) {
            let maxR = rank.values.max() ?? 0
            for id in orderedIds {
                if let idx = nodeIndex[id], nodes[idx].kind == .finalState {
                    rank[id] = max(rank[id] ?? 0, maxR)
                }
            }
        }

        let maxRank = rank.values.max() ?? 0
        var layers: [[String]] = Array(repeating: [], count: maxRank + 1)
        for id in orderedIds {
            let r = min(maxRank, max(0, rank[id] ?? 0))
            layers[r].append(id)
        }

        // 3. Barycenter crossing minimization (4 sweeps) honoring side-exit bias
        for _ in 0..<4 {
            if layers.count > 1 {
                for r in 1..<layers.count {
                    var prevPos: [String: Double] = [:]
                    for (idx, nid) in layers[r - 1].enumerated() { prevPos[nid] = Double(idx) }
                    layers[r].sort { a, b in
                        let ba = barycenter(of: a, neighbors: dagParents[a] ?? [], positions: prevPos) + (sidePreference[a] ?? 0) * 0.45
                        let bb = barycenter(of: b, neighbors: dagParents[b] ?? [], positions: prevPos) + (sidePreference[b] ?? 0) * 0.45
                        if abs(ba - bb) > 0.01 { return ba < bb }
                        return (declOrder[a] ?? 0) < (declOrder[b] ?? 0)
                    }
                }
                for r in stride(from: layers.count - 2, through: 0, by: -1) {
                    var nextPos: [String: Double] = [:]
                    for (idx, nid) in layers[r + 1].enumerated() { nextPos[nid] = Double(idx) }
                    layers[r].sort { a, b in
                        let ba = barycenter(of: a, neighbors: dagAdj[a] ?? [], positions: nextPos) + (sidePreference[a] ?? 0) * 0.45
                        let bb = barycenter(of: b, neighbors: dagAdj[b] ?? [], positions: nextPos) + (sidePreference[b] ?? 0) * 0.45
                        if abs(ba - bb) > 0.01 { return ba < bb }
                        return (declOrder[a] ?? 0) < (declOrder[b] ?? 0)
                    }
                }
            }
        }

        // 4. Coordinate assignment (centered along cross-axis, crisp grid snapping)
        var result: [String: Point2D] = [:]
        let isLR = (options.direction == .leftToRight)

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
