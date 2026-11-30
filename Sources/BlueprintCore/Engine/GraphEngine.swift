import Foundation

public struct AlignmentGuide: Sendable, Equatable {
    public enum Axis: Sendable, Equatable {
        case vertical
        case horizontal
    }
    public let axis: Axis
    public let position: Double
    public let start: Double
    public let end: Double

    public init(axis: Axis, position: Double, start: Double, end: Double) {
        self.axis = axis
        self.position = position
        self.start = start
        self.end = end
    }
}

public enum ResizeHandle: String, Sendable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

public final class GraphEngine: @unchecked Sendable {
    public private(set) var document: CanvasDocument
    public private(set) var revision: Int = 1
    public private(set) var routedEdges: [String: RoutedEdge] = [:]

    private var nodeIndexById: [String: Int] = [:]
    private var undoStack: [CanvasDocument] = []
    private var redoStack: [CanvasDocument] = []
    private let maxUndoHistory = 100

    public init(document: CanvasDocument = CanvasDocument()) {
        self.document = document
        rebuildIndicesAndRoutes()
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func node(id: String) -> CanvasNode? {
        guard let idx = nodeIndexById[id], idx < document.nodes.count else { return nil }
        return document.nodes[idx]
    }

    public func edge(id: String) -> CanvasEdge? {
        document.edges.first(where: { $0.id == id })
    }

    public func replaceDocument(_ newDoc: CanvasDocument, recordUndo: Bool = true) {
        if recordUndo { pushUndoSnapshot() }
        self.document = newDoc
        self.revision += 1
        rebuildIndicesAndRoutes()
    }

    public func pushUndoSnapshot() {
        undoStack.append(document)
        if undoStack.count > maxUndoHistory {
            undoStack.removeFirst(undoStack.count - maxUndoHistory)
        }
        redoStack.removeAll()
    }

    @discardableResult
    public func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(document)
        document = prev
        revision += 1
        rebuildIndicesAndRoutes()
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(document)
        document = next
        revision += 1
        rebuildIndicesAndRoutes()
        return true
    }

    /// Applies an atomic batch mutation (used by UI commands, CLI, and MCP agents).
    @discardableResult
    public func apply(_ mutation: BatchMutation, recordUndo: Bool = true) -> MutationResult {
        if recordUndo { pushUndoSnapshot() }

        if mutation.replaceAll == true {
            document.nodes.removeAll()
            document.edges.removeAll()
            rebuildNodeIndex()
        }

        if let title = mutation.title { document.title = title }
        if let theme = mutation.theme { document.theme = theme }
        if let repoRoot = mutation.repoRoot { document.repoRoot = repoRoot }

        var touchedNodes: [String] = []
        var touchedEdges: [String] = []
        var deletedNodes: [String] = []
        var deletedEdges: [String] = []

        // 1. Delete nodes (and cascading incident edges)
        if let toDelete = mutation.deleteNodeIds, !toDelete.isEmpty {
            let delSet = Set(toDelete)
            let beforeNodeCount = document.nodes.count
            document.nodes.removeAll { delSet.contains($0.id) }
            if document.nodes.count != beforeNodeCount {
                deletedNodes.append(contentsOf: toDelete)
            }
            // Clear dangling parentId references
            for i in document.nodes.indices {
                if let pid = document.nodes[i].parentId, delSet.contains(pid) {
                    document.nodes[i].parentId = nil
                }
            }
            let removedEdges = document.edges.filter { delSet.contains($0.fromNode) || delSet.contains($0.toNode) }.map(\.id)
            document.edges.removeAll { delSet.contains($0.fromNode) || delSet.contains($0.toNode) }
            deletedEdges.append(contentsOf: removedEdges)
            rebuildNodeIndex()
        }

        // 2. Delete edges
        if let edgeDels = mutation.deleteEdgeIds, !edgeDels.isEmpty {
            let delSet = Set(edgeDels)
            document.edges.removeAll { delSet.contains($0.id) }
            deletedEdges.append(contentsOf: edgeDels)
        }

        // 3. Upsert nodes
        if let patches = mutation.upsertNodes {
            for patch in patches {
                if let idx = nodeIndexById[patch.id] {
                    applyNodePatch(patch, to: &document.nodes[idx])
                    touchedNodes.append(patch.id)
                } else {
                    let kind = patch.kind ?? .service
                    let autoPos = nextAutoPosition(for: kind, parentId: patch.parentId)
                    let defaultSize = autoSizeForNewNode(kind: kind, title: patch.title ?? patch.id, body: patch.body)
                    let node = CanvasNode(
                        id: patch.id,
                        kind: kind,
                        shape: patch.shape,
                        title: patch.title ?? patch.id,
                        subtitle: patch.subtitle,
                        body: patch.body,
                        language: patch.language,
                        x: patch.x ?? autoPos.x,
                        y: patch.y ?? autoPos.y,
                        width: patch.width ?? defaultSize.width,
                        height: patch.height ?? defaultSize.height,
                        color: patch.color,
                        customHex: patch.customHex,
                        codeRef: patch.codeRef,
                        parentId: patch.parentId,
                        tags: patch.tags ?? [],
                        collapsed: patch.collapsed ?? false,
                        locked: patch.locked ?? false,
                        pinned: patch.pinned ?? false,
                        zIndex: patch.zIndex ?? (kind.isContainer ? -10 : 0),
                        metadata: patch.metadata
                    )
                    nodeIndexById[node.id] = document.nodes.count
                    document.nodes.append(node)
                    touchedNodes.append(node.id)
                }
            }
        }

        // 4. Upsert edges
        if let edgePatches = mutation.upsertEdges {
            for patch in edgePatches {
                if let idx = document.edges.firstIndex(where: { $0.id == patch.id }) {
                    applyEdgePatch(patch, to: &document.edges[idx])
                    touchedEdges.append(patch.id)
                } else if let from = patch.fromNode, let to = patch.toNode {
                    let edge = CanvasEdge(
                        id: patch.id,
                        fromNode: from,
                        toNode: to,
                        fromSide: patch.fromSide ?? .auto,
                        toSide: patch.toSide ?? .auto,
                        label: patch.label,
                        color: patch.color,
                        customHex: patch.customHex,
                        routing: patch.routing ?? .orthogonal,
                        lineStyle: patch.lineStyle ?? .solid,
                        fromArrow: patch.fromArrow ?? .none,
                        toArrow: patch.toArrow ?? .arrow,
                        animated: patch.animated ?? false,
                        strokeWidth: patch.strokeWidth ?? 1.75,
                        metadata: patch.metadata
                    )
                    document.edges.append(edge)
                    touchedEdges.append(edge.id)
                }
            }
        }

        // 5. Optional auto-layout
        if let layoutOpts = mutation.layout {
            LayoutEngine.apply(to: &document, options: layoutOpts)
        }

        revision += 1
        rebuildIndicesAndRoutes()

        return MutationResult(
            touchedNodeIds: touchedNodes,
            touchedEdgeIds: touchedEdges,
            deletedNodeIds: deletedNodes,
            deletedEdgeIds: deletedEdges,
            nodeCount: document.nodes.count,
            edgeCount: document.edges.count,
            revision: revision
        )
    }

    /// Direct fast mutation during interactive dragging (does not push undo per frame).
    public func moveNodes(_ ids: Set<String>, dx: Double, dy: Double, includeChildren: Bool = true) {
        var expanded = ids
        if includeChildren {
            var added = true
            while added {
                added = false
                for n in document.nodes {
                    if let pid = n.parentId, expanded.contains(pid), !expanded.contains(n.id) {
                        expanded.insert(n.id)
                        added = true
                    }
                }
            }
        }

        for i in document.nodes.indices where expanded.contains(document.nodes[i].id) {
            if document.nodes[i].locked { continue }
            document.nodes[i].x += dx
            document.nodes[i].y += dy
        }
        revision += 1
        routedEdges = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
    }

    public func setNodeFrame(id: String, frame: Rect2D) {
        guard let idx = nodeIndexById[id] else { return }
        document.nodes[idx].x = frame.x
        document.nodes[idx].y = frame.y
        document.nodes[idx].width = max(36, frame.width)
        document.nodes[idx].height = max(36, frame.height)
        revision += 1
        routedEdges = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
    }

    public func updateViewport(_ viewport: ViewportState) {
        document.viewport = viewport
    }

    /// Wraps selected nodes into a new Module container.
    @discardableResult
    public func groupNodes(_ ids: Set<String>, title: String = "Module") -> CanvasNode? {
        let targets = document.nodes.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return nil }
        pushUndoSnapshot()

        var box = targets[0].frame
        for n in targets.dropFirst() { box = box.union(n.frame) }
        let pad: Double = 32
        let header: Double = 44

        let groupNode = CanvasNode(
            id: "mod-\(UUID().uuidString.prefix(6).lowercased())",
            kind: .module,
            title: title,
            x: box.x - pad,
            y: box.y - header,
            width: box.width + pad * 2,
            height: box.height + header + pad,
            color: .blue,
            zIndex: -10
        )
        document.nodes.insert(groupNode, at: 0)
        for i in document.nodes.indices where ids.contains(document.nodes[i].id) {
            document.nodes[i].parentId = groupNode.id
        }
        revision += 1
        rebuildIndicesAndRoutes()
        return groupNode
    }

    // MARK: - Spatial Queries & Hit Testing

    /// Returns nodes ordered back-to-front (containers first, then by zIndex).
    public func renderOrderedNodes() -> [CanvasNode] {
        document.nodes.sorted { a, b in
            if a.kind.isContainer != b.kind.isContainer {
                return a.kind.isContainer && !b.kind.isContainer
            }
            if a.zIndex != b.zIndex { return a.zIndex < b.zIndex }
            return a.id < b.id
        }
    }

    public func hitTestNode(at worldPoint: Point2D) -> CanvasNode? {
        // Check front-to-back so leaf nodes inside containers win over containers
        let ordered = renderOrderedNodes().reversed()
        for node in ordered {
            if node.frame.contains(worldPoint) {
                return node
            }
        }
        return nil
    }

    public func hitTestEdge(at worldPoint: Point2D, tolerance: Double = 8.0) -> CanvasEdge? {
        var bestEdge: CanvasEdge?
        var bestDist = tolerance
        for edge in document.edges {
            guard let routed = routedEdges[edge.id] else { continue }
            let d = routed.distance(to: worldPoint)
            if d < bestDist {
                bestDist = d
                bestEdge = edge
            }
        }
        return bestEdge
    }

    public func hitTestPort(on node: CanvasNode, at worldPoint: Point2D, tolerance: Double) -> PortSide? {
        let sides: [PortSide] = [.top, .right, .bottom, .left]
        for side in sides {
            let pt = node.portPoint(for: side)
            if pt.distance(to: worldPoint) <= tolerance {
                return side
            }
        }
        return nil
    }

    public func hitTestResizeHandle(on node: CanvasNode, at worldPoint: Point2D, tolerance: Double) -> ResizeHandle? {
        let handles: [(ResizeHandle, Point2D)] = [
            (.topLeft, Point2D(x: node.x, y: node.y)),
            (.topRight, Point2D(x: node.x + node.width, y: node.y)),
            (.bottomLeft, Point2D(x: node.x, y: node.y + node.height)),
            (.bottomRight, Point2D(x: node.x + node.width, y: node.y + node.height))
        ]
        for (handle, pt) in handles {
            if pt.distance(to: worldPoint) <= tolerance {
                return handle
            }
        }
        return nil
    }

    public func nodesIntersecting(_ rect: Rect2D) -> Set<String> {
        var ids = Set<String>()
        for n in document.nodes where n.frame.intersects(rect) {
            ids.insert(n.id)
        }
        return ids
    }

    /// Computes crisp smart alignment snapping & visual guide lines while dragging.
    public func computeSnapOffset(
        for draggingIds: Set<String>,
        proposedDelta: Point2D,
        threshold: Double = 7.0
    ) -> (snappedDelta: Point2D, guides: [AlignmentGuide]) {
        guard let firstId = draggingIds.first, let firstNode = node(id: firstId) else {
            return (proposedDelta, [])
        }
        var dragBox = firstNode.frame
        for id in draggingIds.dropFirst() {
            if let n = node(id: id) { dragBox = dragBox.union(n.frame) }
        }
        let moved = Rect2D(
            x: dragBox.x + proposedDelta.x,
            y: dragBox.y + proposedDelta.y,
            width: dragBox.width,
            height: dragBox.height
        )

        var bestDX: Double?
        var bestDY: Double?
        var bestAbsX = threshold
        var bestAbsY = threshold
        var vGuide: AlignmentGuide?
        var hGuide: AlignmentGuide?

        let dragXs = [moved.minX, moved.midX, moved.maxX]
        let dragYs = [moved.minY, moved.midY, moved.maxY]

        for other in document.nodes where !draggingIds.contains(other.id) {
            let otherXs = [other.frame.minX, other.frame.midX, other.frame.maxX]
            let otherYs = [other.frame.minY, other.frame.midY, other.frame.maxY]

            for dxVal in dragXs {
                for ox in otherXs {
                    let diff = ox - dxVal
                    if abs(diff) < bestAbsX {
                        bestAbsX = abs(diff)
                        bestDX = diff
                        vGuide = AlignmentGuide(
                            axis: .vertical,
                            position: ox,
                            start: min(moved.minY, other.frame.minY) - 24,
                            end: max(moved.maxY, other.frame.maxY) + 24
                        )
                    }
                }
            }

            for dyVal in dragYs {
                for oy in otherYs {
                    let diff = oy - dyVal
                    if abs(diff) < bestAbsY {
                        bestAbsY = abs(diff)
                        bestDY = diff
                        hGuide = AlignmentGuide(
                            axis: .horizontal,
                            position: oy,
                            start: min(moved.minX, other.frame.minX) - 24,
                            end: max(moved.maxX, other.frame.maxX) + 24
                        )
                    }
                }
            }
        }

        var guides: [AlignmentGuide] = []
        if let vGuide { guides.append(vGuide) }
        if let hGuide { guides.append(hGuide) }

        return (
            Point2D(x: proposedDelta.x + (bestDX ?? 0), y: proposedDelta.y + (bestDY ?? 0)),
            guides
        )
    }

    // MARK: - Helpers

    private func rebuildNodeIndex() {
        nodeIndexById.removeAll(keepingCapacity: true)
        for (i, n) in document.nodes.enumerated() {
            nodeIndexById[n.id] = i
        }
    }

    public func rebuildIndicesAndRoutes() {
        rebuildNodeIndex()
        routedEdges = EdgeRouter.routeAll(nodes: document.nodes, edges: document.edges)
    }

    private func applyNodePatch(_ p: NodePatch, to node: inout CanvasNode) {
        if let v = p.kind { node.kind = v }
        if let v = p.shape { node.shape = v }
        if let v = p.title { node.title = v }
        if let v = p.subtitle { node.subtitle = v }
        if let v = p.body { node.body = v }
        if let v = p.language { node.language = v }
        if let v = p.x { node.x = v }
        if let v = p.y { node.y = v }
        if let v = p.width { node.width = max(36, v) }
        if let v = p.height { node.height = max(36, v) }
        if let v = p.color { node.color = v }
        if let v = p.customHex { node.customHex = v }
        if let v = p.codeRef { node.codeRef = v }
        if p.clearParent == true {
            node.parentId = nil
        } else if let v = p.parentId {
            node.parentId = v
        }
        if let v = p.tags { node.tags = v }
        if let v = p.collapsed { node.collapsed = v }
        if let v = p.locked { node.locked = v }
        if let v = p.pinned { node.pinned = v }
        if let v = p.zIndex { node.zIndex = v }
        if let v = p.metadata { node.metadata = v }
    }

    private func applyEdgePatch(_ p: EdgePatch, to edge: inout CanvasEdge) {
        if let v = p.fromNode { edge.fromNode = v }
        if let v = p.toNode { edge.toNode = v }
        if let v = p.fromSide { edge.fromSide = v }
        if let v = p.toSide { edge.toSide = v }
        if let v = p.label { edge.label = v }
        if let v = p.color { edge.color = v }
        if let v = p.customHex { edge.customHex = v }
        if let v = p.routing { edge.routing = v }
        if let v = p.lineStyle { edge.lineStyle = v }
        if let v = p.fromArrow { edge.fromArrow = v }
        if let v = p.toArrow { edge.toArrow = v }
        if let v = p.animated { edge.animated = v }
        if let v = p.strokeWidth { edge.strokeWidth = v }
        if let v = p.metadata { edge.metadata = v }
    }

    private func nextAutoPosition(for kind: NodeKind, parentId: String?) -> Point2D {
        if let pid = parentId, let parent = node(id: pid) {
            let siblings = document.nodes.filter { $0.parentId == pid }
            let col = siblings.count % 2
            let row = siblings.count / 2
            return Point2D(
                x: parent.x + 28 + Double(col) * 260,
                y: parent.y + 52 + Double(row) * 116
            )
        }
        let nonContainers = document.nodes.filter { !$0.kind.isContainer }
        let idx = nonContainers.count
        let col = idx % 4
        let row = idx / 4
        return Point2D(x: Double(col) * 280, y: Double(row) * 140)
    }

    private func autoSizeForNewNode(kind: NodeKind, title: String, body: String?) -> (width: Double, height: Double) {
        let base = kind.defaultSize
        guard let body, !body.isEmpty else {
            let titleWidth = max(base.width, Double(title.count) * 9.5 + 56)
            return (min(420, titleWidth), base.height)
        }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        let maxLineLen = lines.map(\.count).max() ?? 20
        let w = max(base.width, min(520, Double(max(title.count, maxLineLen)) * 7.8 + 44))
        let h = max(base.height, min(420, Double(lines.count) * 17.5 + 68))
        return (w, h)
    }
}
