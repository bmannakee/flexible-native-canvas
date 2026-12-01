import AppKit
import MetalKit
import BlueprintCore

public enum CanvasTool: String, Sendable, CaseIterable {
    case select
    case pan
    case addService
    case addModule
    case addState
    case addDecision
    case addCode
    case addNote
    case connect

    public var shortcut: String {
        switch self {
        case .select: return "V"
        case .pan: return "H"
        case .addService: return "N"
        case .addModule: return "G"
        case .addState: return "S"
        case .addDecision: return "D"
        case .addCode: return "C"
        case .addNote: return "T"
        case .connect: return "E"
        }
    }

    public var label: String {
        switch self {
        case .select: return "Select"
        case .pan: return "Pan"
        case .addService: return "Service"
        case .addModule: return "Module"
        case .addState: return "State"
        case .addDecision: return "Decision"
        case .addCode: return "Code"
        case .addNote: return "Note"
        case .connect: return "Connect"
        }
    }
}

public enum CanvasInteractionMode: String, Sendable, Equatable {
    /// Full interactive canvas editor (drag/resize nodes, port edge creation, single-key shortcuts).
    case edit
    /// Read-only interactive review mode (120Hz pan/zoom, click-to-select, double-click/Cmd-click to open citation,
    /// no edit handles, and keyboard events pass cleanly up the responder chain to the host app).
    case review
}

@MainActor
public protocol BlueprintMetalViewDelegate: AnyObject {
    func canvasSelectionChanged(nodeIds: Set<String>, edgeIds: Set<String>)
    func canvasDocumentDidMutate()
    func canvasViewportChanged(center: Point2D, zoom: Double, cursorWorld: Point2D)
    func canvasDidRequestInlineEdit(nodeId: String)
    func canvasDidRequestEdgeLabelEdit(edgeId: String)
    func canvasDidClickCodeReference(_ codeRef: CodeReference)
    func canvasDidActivateElement(id: String, codeRef: CodeReference?)
    func canvasToolDidResetToSelect()
}

public extension BlueprintMetalViewDelegate {
    func canvasDidActivateElement(id: String, codeRef: CodeReference?) {}
}

/// Native macOS AppKit MTKView with 120Hz ProMotion Metal rendering, trackpad gestures,
/// smart alignment snapping, port-to-port edge drawing, marquee select, and code-ref clicking.
@MainActor
public final class BlueprintMetalView: MTKView {
    public let renderer: MetalCanvasRenderer
    public weak var interactionDelegate: BlueprintMetalViewDelegate?

    public var interactionMode: CanvasInteractionMode = .edit {
        didSet {
            renderer.showEditHandles = (interactionMode == .edit)
            if interactionMode == .review {
                activeTool = .select
                renderer.overlay.hoveredPort = nil
                renderer.overlay.alignmentGuides = []
                renderer.overlay.marqueeWorldRect = nil
                renderer.overlay.draftEdgeStart = nil
                renderer.overlay.draftEdgeEnd = nil
            }
            updateCursor()
            requestRedraw()
        }
    }

    public var activeTool: CanvasTool = .select {
        didSet { updateCursor() }
    }

    private enum DragMode {
        case none
        case pan(lastScreen: Point2D)
        case moveNodes(startWorld: Point2D, initialFrames: [String: Rect2D], didPushUndo: Bool)
        case resizeNode(nodeId: String, handle: ResizeHandle, startWorld: Point2D, initialFrame: Rect2D)
        case marquee(startWorld: Point2D)
        case drawEdge(fromNodeId: String, fromSide: PortSide, startWorld: Point2D)
    }

    private var dragMode: DragMode = .none
    private var isSpaceHeld: Bool = false
    private var lastCursorWorld: Point2D = .zero
    private var trackingAreaRef: NSTrackingArea?

    public init(frame: CGRect, engine: GraphEngine, camera: CameraController) {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let r = MetalCanvasRenderer(device: dev, engine: engine, camera: camera)
        else {
            fatalError("Metal GPU device is required for Blueprint.")
        }
        self.renderer = r
        super.init(frame: frame, device: dev)

        self.colorPixelFormat = .bgra8Unorm
        self.framebufferOnly = true
        self.preferredFramesPerSecond = 120
        self.enableSetNeedsDisplay = false
        self.isPaused = false
        self.delegate = renderer
        self.wantsLayer = true
        self.layer?.isOpaque = true
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isFlipped: Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public func requestRedraw() {
        isPaused = false
        setNeedsDisplay(bounds)
    }

    // MARK: - Trackpad & Scroll Gestures

    public override func scrollWheel(with event: NSEvent) {
        let screenPt = screenPoint(from: event)
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
            // Smooth Cmd+Scroll zoom anchored at cursor
            let factor = exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.008 : 0.08))
            renderer.camera.zoom(by: factor, anchoredAt: screenPt)
        } else {
            // Two-finger trackpad pan (native macOS momentum included!)
            let mult = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            renderer.camera.panByScreenDelta(
                dx: Double(event.scrollingDeltaX) * mult,
                dy: Double(event.scrollingDeltaY) * mult
            )
        }
        notifyViewport(screenPoint: screenPt)
        requestRedraw()
    }

    public override func magnify(with event: NSEvent) {
        let screenPt = screenPoint(from: event)
        let factor = 1.0 + Double(event.magnification)
        renderer.camera.zoom(by: factor, anchoredAt: screenPt)
        notifyViewport(screenPoint: screenPt)
        requestRedraw()
    }

    // MARK: - Mouse Interaction

    public override func mouseMoved(with event: NSEvent) {
        let sPt = screenPoint(from: event)
        let wPt = renderer.camera.screenToWorld(sPt)
        lastCursorWorld = wPt

        let invZoom = 1.0 / max(renderer.camera.zoom, 0.2)
        let prevHoveredNode = renderer.overlay.hoveredNodeId
        let prevHoveredEdge = renderer.overlay.hoveredEdgeId

        // Check port hover on hovered or selected node first (edit mode only)
        var foundPort: (String, PortSide)? = nil
        if interactionMode == .edit {
            let portNodes = Set([prevHoveredNode].compactMap { $0 }).union(renderer.overlay.selectedNodeIds.count == 1 ? renderer.overlay.selectedNodeIds : [])
            for nid in portNodes {
                if let node = renderer.engine.node(id: nid),
                   let side = renderer.engine.hitTestPort(on: node, at: wPt, tolerance: 11.0 * invZoom) {
                    foundPort = (nid, side)
                    break
                }
            }
        }
        renderer.overlay.hoveredPort = foundPort

        if foundPort == nil {
            if let hitNode = renderer.engine.hitTestNode(at: wPt) {
                renderer.overlay.hoveredNodeId = hitNode.id
                renderer.overlay.hoveredEdgeId = nil
            } else if let hitEdge = renderer.engine.hitTestEdge(at: wPt, tolerance: 9.0 * invZoom) {
                renderer.overlay.hoveredNodeId = nil
                renderer.overlay.hoveredEdgeId = hitEdge.id
            } else {
                renderer.overlay.hoveredNodeId = nil
                renderer.overlay.hoveredEdgeId = nil
            }
        }

        if prevHoveredNode != renderer.overlay.hoveredNodeId || prevHoveredEdge != renderer.overlay.hoveredEdgeId || foundPort != nil {
            requestRedraw()
        }
        notifyViewport(screenPoint: sPt)
        updateCursor()
    }

    public override func mouseDown(with event: NSEvent) {
        let sPt = screenPoint(from: event)
        let wPt = renderer.camera.screenToWorld(sPt)
        let invZoom = 1.0 / max(renderer.camera.zoom, 0.2)

        // Review / read-only mode: select on click, activate/open citation on double-click or Cmd+Click, pan on empty drag!
        if interactionMode == .review {
            if let hitNode = renderer.engine.hitTestNode(at: wPt) {
                renderer.overlay.selectedNodeIds = [hitNode.id]
                renderer.overlay.selectedEdgeIds = []
                interactionDelegate?.canvasSelectionChanged(nodeIds: [hitNode.id], edgeIds: [])
                if event.clickCount == 2 || event.modifierFlags.contains(.command) {
                    interactionDelegate?.canvasDidActivateElement(id: hitNode.id, codeRef: hitNode.codeRef)
                    if let ref = hitNode.codeRef {
                        interactionDelegate?.canvasDidClickCodeReference(ref)
                    }
                }
                requestRedraw()
                return
            }
            if let hitEdge = renderer.engine.hitTestEdge(at: wPt, tolerance: 10.0 * invZoom) {
                renderer.overlay.selectedNodeIds = []
                renderer.overlay.selectedEdgeIds = [hitEdge.id]
                interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [hitEdge.id])
                if event.clickCount == 2 || event.modifierFlags.contains(.command) {
                    interactionDelegate?.canvasDidActivateElement(id: hitEdge.id, codeRef: nil)
                }
                requestRedraw()
                return
            }
            // Empty canvas click/drag in review mode pans smoothly
            renderer.overlay.selectedNodeIds.removeAll()
            renderer.overlay.selectedEdgeIds.removeAll()
            interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [])
            dragMode = .pan(lastScreen: sPt)
            NSCursor.closedHand.set()
            requestRedraw()
            return
        }

        window?.makeFirstResponder(self)

        // Pan tool or Spacebar-pan
        if activeTool == .pan || isSpaceHeld {
            dragMode = .pan(lastScreen: sPt)
            NSCursor.closedHand.set()
            return
        }

        // Creation tools: click anywhere to drop a crisp new blueprint node
        if let creationKind = creationNodeKind(for: activeTool) {
            createNode(kind: creationKind, at: wPt)
            return
        }

        // Cmd+Click on a node with codeRef -> immediately open in external editor!
        if event.modifierFlags.contains(.command),
           let hitNode = renderer.engine.hitTestNode(at: wPt),
           let ref = hitNode.codeRef {
            interactionDelegate?.canvasDidClickCodeReference(ref)
            return
        }

        // Double click -> inline text/label editor
        if event.clickCount == 2 {
            if let hitNode = renderer.engine.hitTestNode(at: wPt) {
                interactionDelegate?.canvasDidRequestInlineEdit(nodeId: hitNode.id)
                return
            }
            if let hitEdge = renderer.engine.hitTestEdge(at: wPt, tolerance: 10.0 * invZoom) {
                interactionDelegate?.canvasDidRequestEdgeLabelEdit(edgeId: hitEdge.id)
                return
            }
        }

        // Connect tool or clicking directly on a port handle -> draw new edge!
        if activeTool == .connect, let hitNode = renderer.engine.hitTestNode(at: wPt) {
            let side = nearestSide(on: hitNode, to: wPt)
            let start = hitNode.portPoint(for: side)
            renderer.overlay.draftEdgeStart = start
            renderer.overlay.draftEdgeEnd = wPt
            dragMode = .drawEdge(fromNodeId: hitNode.id, fromSide: side, startWorld: start)
            requestRedraw()
            return
        }

        if let hp = renderer.overlay.hoveredPort, let node = renderer.engine.node(id: hp.nodeId) {
            let start = node.portPoint(for: hp.side)
            renderer.overlay.draftEdgeStart = start
            renderer.overlay.draftEdgeEnd = wPt
            dragMode = .drawEdge(fromNodeId: hp.nodeId, fromSide: hp.side, startWorld: start)
            requestRedraw()
            return
        }

        // Resize handle on single selected node
        if renderer.overlay.selectedNodeIds.count == 1,
           let sid = renderer.overlay.selectedNodeIds.first,
           let node = renderer.engine.node(id: sid),
           !node.locked,
           let handle = renderer.engine.hitTestResizeHandle(on: node, at: wPt, tolerance: 10.0 * invZoom) {
            renderer.engine.pushUndoSnapshot()
            dragMode = .resizeNode(nodeId: sid, handle: handle, startWorld: wPt, initialFrame: node.frame)
            return
        }

        // Hit test node
        if let hitNode = renderer.engine.hitTestNode(at: wPt) {
            let shift = event.modifierFlags.contains(.shift)
            if shift {
                if renderer.overlay.selectedNodeIds.contains(hitNode.id) {
                    renderer.overlay.selectedNodeIds.remove(hitNode.id)
                } else {
                    renderer.overlay.selectedNodeIds.insert(hitNode.id)
                }
            } else if !renderer.overlay.selectedNodeIds.contains(hitNode.id) {
                renderer.overlay.selectedNodeIds = [hitNode.id]
            }
            renderer.overlay.selectedEdgeIds.removeAll()
            interactionDelegate?.canvasSelectionChanged(
                nodeIds: renderer.overlay.selectedNodeIds,
                edgeIds: renderer.overlay.selectedEdgeIds
            )

            // Snapshot initial frames for clean snapping drag
            var frames: [String: Rect2D] = [:]
            var expanded = renderer.overlay.selectedNodeIds
            for n in renderer.engine.document.nodes {
                if let pid = n.parentId, expanded.contains(pid) { expanded.insert(n.id) }
            }
            for id in expanded {
                if let n = renderer.engine.node(id: id) { frames[id] = n.frame }
            }
            dragMode = .moveNodes(startWorld: wPt, initialFrames: frames, didPushUndo: false)
            requestRedraw()
            return
        }

        // Hit test edge
        if let hitEdge = renderer.engine.hitTestEdge(at: wPt, tolerance: 10.0 * invZoom) {
            renderer.overlay.selectedNodeIds.removeAll()
            renderer.overlay.selectedEdgeIds = [hitEdge.id]
            interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [hitEdge.id])
            requestRedraw()
            return
        }

        // Empty canvas -> start marquee selection
        if !event.modifierFlags.contains(.shift) {
            renderer.overlay.selectedNodeIds.removeAll()
            renderer.overlay.selectedEdgeIds.removeAll()
            interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [])
        }
        dragMode = .marquee(startWorld: wPt)
        requestRedraw()
    }

    public override func mouseDragged(with event: NSEvent) {
        let sPt = screenPoint(from: event)
        let wPt = renderer.camera.screenToWorld(sPt)
        lastCursorWorld = wPt

        switch dragMode {
        case .none:
            break

        case .pan(let lastS):
            renderer.camera.panByScreenDelta(dx: sPt.x - lastS.x, dy: sPt.y - lastS.y)
            dragMode = .pan(lastScreen: sPt)
            notifyViewport(screenPoint: sPt)

        case .moveNodes(let startWorld, let initialFrames, var didPushUndo):
            if !didPushUndo {
                renderer.engine.pushUndoSnapshot()
                didPushUndo = true
                dragMode = .moveNodes(startWorld: startWorld, initialFrames: initialFrames, didPushUndo: true)
            }
            let rawDelta = wPt - startWorld
            // Temporarily reset to initial frames to compute exact snap without drift
            for (id, rect) in initialFrames {
                renderer.engine.setNodeFrame(id: id, frame: rect)
            }
            let snapEnabled = !event.modifierFlags.contains(.option)
            let finalDelta: Point2D
            if snapEnabled {
                let (snapped, guides) = renderer.engine.computeSnapOffset(
                    for: Set(initialFrames.keys),
                    proposedDelta: rawDelta,
                    threshold: 7.5 / max(renderer.camera.zoom, 0.35)
                )
                finalDelta = snapped
                renderer.overlay.alignmentGuides = guides
            } else {
                finalDelta = rawDelta
                renderer.overlay.alignmentGuides = []
            }

            for (id, rect) in initialFrames {
                if renderer.engine.node(id: id)?.locked == true { continue }
                renderer.engine.setNodeFrame(
                    id: id,
                    frame: Rect2D(
                        x: rect.x + finalDelta.x,
                        y: rect.y + finalDelta.y,
                        width: rect.width,
                        height: rect.height
                    )
                )
            }
            renderer.snapNodeAnimations()

        case .resizeNode(let nodeId, let handle, let startWorld, let initF):
            let d = wPt - startWorld
            var nx = initF.x, ny = initF.y, nw = initF.width, nh = initF.height
            switch handle {
            case .bottomRight:
                nw = max(44, initF.width + d.x)
                nh = max(40, initF.height + d.y)
            case .bottomLeft:
                nw = max(44, initF.width - d.x)
                nx = initF.maxX - nw
                nh = max(40, initF.height + d.y)
            case .topRight:
                nw = max(44, initF.width + d.x)
                nh = max(40, initF.height - d.y)
                ny = initF.maxY - nh
            case .topLeft:
                nw = max(44, initF.width - d.x)
                nx = initF.maxX - nw
                nh = max(40, initF.height - d.y)
                ny = initF.maxY - nh
            }
            renderer.engine.setNodeFrame(id: nodeId, frame: Rect2D(x: nx, y: ny, width: nw, height: nh))
            renderer.snapNodeAnimations()

        case .marquee(let startWorld):
            let minX = min(startWorld.x, wPt.x)
            let minY = min(startWorld.y, wPt.y)
            let rect = Rect2D(x: minX, y: minY, width: abs(wPt.x - startWorld.x), height: abs(wPt.y - startWorld.y))
            renderer.overlay.marqueeWorldRect = rect
            renderer.overlay.selectedNodeIds = renderer.engine.nodesIntersecting(rect)

        case .drawEdge(_, _, _):
            renderer.overlay.draftEdgeEnd = wPt
            if let hit = renderer.engine.hitTestNode(at: wPt) {
                renderer.overlay.hoveredNodeId = hit.id
            } else {
                renderer.overlay.hoveredNodeId = nil
            }
        }

        requestRedraw()
    }

    public override func mouseUp(with event: NSEvent) {
        let sPt = screenPoint(from: event)
        let wPt = renderer.camera.screenToWorld(sPt)

        switch dragMode {
        case .moveNodes(_, _, let didPush):
            renderer.overlay.alignmentGuides = []
            if didPush {
                interactionDelegate?.canvasDocumentDidMutate()
            }
        case .resizeNode:
            interactionDelegate?.canvasDocumentDidMutate()
        case .marquee:
            renderer.overlay.marqueeWorldRect = nil
            interactionDelegate?.canvasSelectionChanged(
                nodeIds: renderer.overlay.selectedNodeIds,
                edgeIds: renderer.overlay.selectedEdgeIds
            )
        case .drawEdge(let fromNodeId, let fromSide, _):
            renderer.overlay.draftEdgeStart = nil
            renderer.overlay.draftEdgeEnd = nil
            if let targetNode = renderer.engine.hitTestNode(at: wPt) {
                let toSide = nearestSide(on: targetNode, to: wPt)
                let newEdgeId = "e-\(UUID().uuidString.prefix(6).lowercased())"
                renderer.engine.apply(BatchMutation(upsertEdges: [
                    EdgePatch(
                        id: newEdgeId,
                        fromNode: fromNodeId,
                        toNode: targetNode.id,
                        fromSide: fromSide,
                        toSide: toSide,
                        routing: .orthogonal,
                        toArrow: .arrow
                    )
                ]))
                renderer.overlay.selectedNodeIds = []
                renderer.overlay.selectedEdgeIds = [newEdgeId]
                interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [newEdgeId])
                interactionDelegate?.canvasDocumentDidMutate()
                if activeTool == .connect {
                    activeTool = .select
                    interactionDelegate?.canvasToolDidResetToSelect()
                }
            }
        case .pan, .none:
            break
        }

        dragMode = .none
        updateCursor()
        requestRedraw()
    }

    public override func otherMouseDown(with event: NSEvent) {
        dragMode = .pan(lastScreen: screenPoint(from: event))
        NSCursor.closedHand.set()
    }

    public override func otherMouseDragged(with event: NSEvent) {
        mouseDragged(with: event)
    }

    public override func otherMouseUp(with event: NSEvent) {
        dragMode = .none
        updateCursor()
    }

    // MARK: - Keyboard Shortcuts

    public override func keyDown(with event: NSEvent) {
        // In review/read-only mode, forward all keyboard shortcuts cleanly to the host app's KeyRouter!
        if interactionMode == .review {
            nextResponder?.keyDown(with: event)
            return
        }

        if event.keyCode == 49 { // Spacebar -> momentary hand pan
            if !isSpaceHeld {
                isSpaceHeld = true
                updateCursor()
            }
            return
        }

        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if mods.isEmpty {
            switch chars {
            case "v": activeTool = .select; interactionDelegate?.canvasToolDidResetToSelect(); return
            case "h": activeTool = .pan; return
            case "n": activeTool = .addService; return
            case "g": activeTool = .addModule; return
            case "s": activeTool = .addState; return
            case "d": activeTool = .addDecision; return
            case "c": activeTool = .addCode; return
            case "t": activeTool = .addNote; return
            case "e": activeTool = .connect; return
            case "f":
                renderer.camera.fit(boundingBox: renderer.engine.document.boundingBox(), animated: true)
                requestRedraw()
                return
            default: break
            }
            if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Delete
                deleteSelection()
                return
            }
            if event.keyCode == 53 { // Escape
                activeTool = .select
                renderer.overlay.selectedNodeIds.removeAll()
                renderer.overlay.selectedEdgeIds.removeAll()
                interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [])
                interactionDelegate?.canvasToolDidResetToSelect()
                requestRedraw()
                return
            }
        }

        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpaceHeld = false
            updateCursor()
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Helpers

    public func deleteSelection() {
        guard !renderer.overlay.selectedNodeIds.isEmpty || !renderer.overlay.selectedEdgeIds.isEmpty else { return }
        renderer.engine.apply(BatchMutation(
            deleteNodeIds: Array(renderer.overlay.selectedNodeIds),
            deleteEdgeIds: Array(renderer.overlay.selectedEdgeIds)
        ))
        renderer.overlay.selectedNodeIds.removeAll()
        renderer.overlay.selectedEdgeIds.removeAll()
        interactionDelegate?.canvasSelectionChanged(nodeIds: [], edgeIds: [])
        interactionDelegate?.canvasDocumentDidMutate()
        requestRedraw()
    }

    private func createNode(kind: NodeKind, at worldPt: Point2D) {
        let size = kind.defaultSize
        let snappedX = round((worldPt.x - size.width * 0.5) / 20.0) * 20.0
        let snappedY = round((worldPt.y - size.height * 0.5) / 20.0) * 20.0
        let id = "\(kind.rawValue.prefix(4))-\(UUID().uuidString.prefix(5).lowercased())"

        let body: String? = kind == .codeSnippet
            ? "func handle(req: Request) async {\n    return await router.dispatch(req)\n}"
            : nil

        renderer.engine.apply(BatchMutation(upsertNodes: [
            NodePatch(
                id: id,
                kind: kind,
                title: kind.displayName,
                subtitle: kind == .service ? "component" : nil,
                body: body,
                language: kind == .codeSnippet ? "swift" : nil,
                x: snappedX,
                y: snappedY,
                width: size.width,
                height: size.height
            )
        ]))
        renderer.pulseNodes([id])
        renderer.overlay.selectedNodeIds = [id]
        renderer.overlay.selectedEdgeIds = []
        activeTool = .select
        interactionDelegate?.canvasSelectionChanged(nodeIds: [id], edgeIds: [])
        interactionDelegate?.canvasDocumentDidMutate()
        interactionDelegate?.canvasToolDidResetToSelect()
        requestRedraw()
    }

    private func creationNodeKind(for tool: CanvasTool) -> NodeKind? {
        switch tool {
        case .addService: return .service
        case .addModule: return .module
        case .addState: return .state
        case .addDecision: return .decision
        case .addCode: return .codeSnippet
        case .addNote: return .note
        case .select, .pan, .connect: return nil
        }
    }

    private func nearestSide(on node: CanvasNode, to point: Point2D) -> PortSide {
        let sides: [PortSide] = [.top, .right, .bottom, .left]
        return sides.min(by: { node.portPoint(for: $0).distance(to: point) < node.portPoint(for: $1).distance(to: point) }) ?? .right
    }

    private func screenPoint(from event: NSEvent) -> Point2D {
        let loc = convert(event.locationInWindow, from: nil)
        return Point2D(x: Double(loc.x), y: Double(loc.y))
    }

    private func notifyViewport(screenPoint: Point2D) {
        let w = renderer.camera.screenToWorld(screenPoint)
        renderer.engine.updateViewport(renderer.camera.viewportState)
        interactionDelegate?.canvasViewportChanged(
            center: renderer.camera.center,
            zoom: renderer.camera.zoom,
            cursorWorld: w
        )
    }

    private func updateCursor() {
        if interactionMode == .review {
            if renderer.overlay.hoveredNodeId != nil || renderer.overlay.hoveredEdgeId != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.openHand.set()
            }
            return
        }
        if isSpaceHeld || activeTool == .pan {
            NSCursor.openHand.set()
        } else if activeTool != .select || renderer.overlay.hoveredPort != nil {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}
