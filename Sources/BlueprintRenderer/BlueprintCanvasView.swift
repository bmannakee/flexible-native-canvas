import SwiftUI
import BlueprintCore

/// Embeddable 120Hz Metal-accelerated SwiftUI canvas view for host macOS applications.
///
/// Designed for drop-in integration in review tools (like Maser), documentation browsers,
/// or custom developer tools—supporting `.review` (read-only pan/zoom + click-to-select +
/// double-click/⌘-click citation activation without stealing host keyboard shortcuts) or `.edit` mode,
/// per-view theme/palette/grid isolation, and per-element visual annotations (diff marks, warnings).
public struct BlueprintCanvasView: NSViewRepresentable {
    public var document: CanvasDocument
    public var mode: CanvasInteractionMode
    public var theme: ThemeMode?
    public var palette: BlueprintPalette?
    public var grid: GridConfig?
    public var selectedElementID: String?
    public var highlightedElementIDs: Set<String>
    public var nodeAnnotations: [String: ElementAnnotation]
    public var edgeAnnotations: [String: ElementAnnotation]
    public var autoFitOnDocumentChange: Bool
    public var focusOnSelectionChange: Bool
    public var onSelectElement: ((String?) -> Void)?
    public var onActivateElement: ((String, CodeReference?) -> Void)?

    public init(
        document: CanvasDocument,
        mode: CanvasInteractionMode = .review,
        theme: ThemeMode? = nil,
        palette: BlueprintPalette? = nil,
        grid: GridConfig? = nil,
        selectedElementID: String? = nil,
        highlightedElementIDs: Set<String> = [],
        nodeAnnotations: [String: ElementAnnotation] = [:],
        edgeAnnotations: [String: ElementAnnotation] = [:],
        autoFitOnDocumentChange: Bool = true,
        focusOnSelectionChange: Bool = false,
        onSelectElement: ((String?) -> Void)? = nil,
        onActivateElement: ((String, CodeReference?) -> Void)? = nil
    ) {
        self.document = document
        self.mode = mode
        self.theme = theme
        self.palette = palette
        self.grid = grid
        self.selectedElementID = selectedElementID
        self.highlightedElementIDs = highlightedElementIDs
        self.nodeAnnotations = nodeAnnotations
        self.edgeAnnotations = edgeAnnotations
        self.autoFitOnDocumentChange = autoFitOnDocumentChange
        self.focusOnSelectionChange = focusOnSelectionChange
        self.onSelectElement = onSelectElement
        self.onActivateElement = onActivateElement
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> BlueprintMetalView {
        let engine = GraphEngine(document: document)
        let camera = CameraController(viewport: document.viewport)
        let view = BlueprintMetalView(
            frame: CGRect(x: 0, y: 0, width: 640, height: 420),
            engine: engine,
            camera: camera
        )
        view.interactionMode = mode
        view.interactionDelegate = context.coordinator
        context.coordinator.lastDocument = document
        context.coordinator.lastSelectedID = selectedElementID
        applyProps(to: view, documentChanged: true, selectionChanged: false)

        if autoFitOnDocumentChange {
            DispatchQueue.main.async {
                view.renderer.camera.fit(boundingBox: view.renderer.engine.document.boundingBox(), animated: false)
                view.requestRedraw()
            }
        }
        return view
    }

    public func updateNSView(_ view: BlueprintMetalView, context: Context) {
        context.coordinator.parent = self
        let docChanged = (context.coordinator.lastDocument != document)
        let selChanged = (context.coordinator.lastSelectedID != selectedElementID)

        if docChanged {
            context.coordinator.lastDocument = document
            view.renderer.engine.replaceDocument(document, recordUndo: false)
        }
        if selChanged {
            context.coordinator.lastSelectedID = selectedElementID
        }

        applyProps(to: view, documentChanged: docChanged, selectionChanged: selChanged)

        if docChanged && autoFitOnDocumentChange {
            view.renderer.camera.fit(boundingBox: view.renderer.engine.document.boundingBox(), animated: true)
        } else if selChanged && focusOnSelectionChange, let id = selectedElementID {
            if let node = view.renderer.engine.node(id: id) {
                view.renderer.camera.fit(boundingBox: node.frame, paddingScreenPts: 140, animated: true)
                view.renderer.pulseNodes([id])
            }
        }

        view.requestRedraw()
    }

    private func applyProps(to view: BlueprintMetalView, documentChanged: Bool, selectionChanged: Bool) {
        if view.interactionMode != mode {
            view.interactionMode = mode
        }
        view.renderer.activeTheme = theme
        view.renderer.customPalette = palette
        view.renderer.customGrid = grid
        view.renderer.overlay.nodeAnnotations = nodeAnnotations
        view.renderer.overlay.edgeAnnotations = edgeAnnotations

        let nodeIdSet = Set(view.renderer.engine.document.nodes.map(\.id))
        let edgeIdSet = Set(view.renderer.engine.document.edges.map(\.id))

        view.renderer.overlay.highlightedNodeIds = highlightedElementIDs.intersection(nodeIdSet)
        view.renderer.overlay.highlightedEdgeIds = highlightedElementIDs.intersection(edgeIdSet)

        if documentChanged || selectionChanged {
            if let sid = selectedElementID {
                if nodeIdSet.contains(sid) {
                    view.renderer.overlay.selectedNodeIds = [sid]
                    view.renderer.overlay.selectedEdgeIds = []
                } else if edgeIdSet.contains(sid) {
                    view.renderer.overlay.selectedNodeIds = []
                    view.renderer.overlay.selectedEdgeIds = [sid]
                } else {
                    view.renderer.overlay.selectedNodeIds = []
                    view.renderer.overlay.selectedEdgeIds = []
                }
            } else {
                view.renderer.overlay.selectedNodeIds = []
                view.renderer.overlay.selectedEdgeIds = []
            }
        }
    }

    @MainActor
    public final class Coordinator: BlueprintMetalViewDelegate {
        var parent: BlueprintCanvasView
        var lastDocument: CanvasDocument?
        var lastSelectedID: String?

        init(parent: BlueprintCanvasView) {
            self.parent = parent
        }

        public func canvasSelectionChanged(nodeIds: Set<String>, edgeIds: Set<String>) {
            let picked = nodeIds.first ?? edgeIds.first
            lastSelectedID = picked
            parent.onSelectElement?(picked)
        }

        public func canvasDocumentDidMutate() {}
        public func canvasViewportChanged(center: Point2D, zoom: Double, cursorWorld: Point2D) {}
        public func canvasDidRequestInlineEdit(nodeId: String) {}
        public func canvasDidRequestEdgeLabelEdit(edgeId: String) {}
        public func canvasDidClickCodeReference(_ codeRef: CodeReference) {}

        public func canvasDidActivateElement(id: String, codeRef: CodeReference?) {
            parent.onActivateElement?(id, codeRef)
        }

        public func canvasToolDidResetToSelect() {}
    }
}
