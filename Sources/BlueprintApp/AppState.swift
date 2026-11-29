import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers
import BlueprintCore
import BlueprintRenderer

public struct InlineEditSession: Equatable {
    public enum Target: Equatable {
        case node(String)
        case edge(String)
    }
    public let target: Target
    public var title: String
    public var subtitle: String
    public var body: String
    public var screenPoint: Point2D
}

@MainActor
@Observable
public final class AppState: BlueprintMetalViewDelegate {
    public let engine: GraphEngine
    public let camera: CameraController
    public weak var metalView: BlueprintMetalView?

    // UI State
    public var documentTitle: String
    public var currentFileURL: URL?
    public var theme: ThemeMode
    public var activeTool: CanvasTool = .select
    public var selectedNodeIds: Set<String> = []
    public var selectedEdgeIds: Set<String> = []
    public var showInspector: Bool = true
    public var showOutline: Bool = false
    public var showCommandPalette: Bool = false
    public var inlineEdit: InlineEditSession?

    // Viewport & Telemetry
    public var zoomPercent: Int = 100
    public var cursorWorld: Point2D = .zero
    public var fps: Double = 120
    public var nodeCount: Int = 0
    public var edgeCount: Int = 0
    public var revision: Int = 1
    public var isDirty: Bool = false

    // Agent Live Feed Indicator
    public var ipcConnected: Bool = false
    public var agentActivityText: String?
    public var agentPulseActive: Bool = false
    private var agentPulseTask: Task<Void, Never>?

    private var ipcServer: IPCServer?
    private var fileWatcher: FileWatcher?

    public init(initialFileURL: URL? = nil) {
        let initialDoc: CanvasDocument
        if let url = initialFileURL, let loaded = try? CanvasDocument.load(from: url) {
            initialDoc = loaded
        } else {
            initialDoc = DemoDocuments.engineArchitecture()
        }

        self.engine = GraphEngine(document: initialDoc)
        self.camera = CameraController(viewport: initialDoc.viewport)
        self.documentTitle = initialDoc.title
        self.theme = initialDoc.theme
        self.currentFileURL = initialFileURL
        self.nodeCount = initialDoc.nodes.count
        self.edgeCount = initialDoc.edges.count

        setupFileWatcher()
        if let url = initialFileURL {
            fileWatcher?.watch(url: url)
        }
        startIPCServer()
    }

    public func attach(metalView: BlueprintMetalView) {
        self.metalView = metalView
        metalView.interactionDelegate = self
        metalView.renderer.onTelemetry = { [weak self] t in
            self?.fps = t.fps
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.fitView(animated: false)
        }
    }

    // MARK: - Live IPC Server (Unix Domain Socket)

    private func startIPCServer() {
        let server = IPCServer { [weak self] request in
            guard let self else {
                return IPCResponse(id: request.id, ok: false, error: "App shutting down")
            }
            return await self.handleIPCRequest(request)
        }
        do {
            try server.start()
            self.ipcServer = server
            self.ipcConnected = true
        } catch {
            print("[BlueprintApp] IPCServer failed to start: \(error)")
            self.ipcConnected = false
        }
    }

    private func handleIPCRequest(_ req: IPCRequest) -> IPCResponse {
        switch req.command {
        case .ping:
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())

        case .getStatus:
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())

        case .getDocument:
            return IPCResponse(id: req.id, ok: true, document: engine.document)

        case .applyBatch:
            guard let batch = req.batch else {
                return IPCResponse(id: req.id, ok: false, error: "Missing batch payload")
            }
            metalView?.renderer.captureCurrentRectsForTransition()
            let res = engine.apply(batch)
            if !res.touchedNodeIds.isEmpty {
                metalView?.renderer.pulseNodes(res.touchedNodeIds)
            }
            if let hlNodes = batch.highlightNodeIds {
                metalView?.renderer.overlay.highlightedNodeIds = Set(hlNodes)
                metalView?.renderer.pulseNodes(hlNodes)
            }
            if let hlEdges = batch.highlightEdgeIds {
                metalView?.renderer.overlay.highlightedEdgeIds = Set(hlEdges)
            }
            syncUIFromEngine(markDirty: true)
            if batch.fitView == true {
                fitView(animated: true)
            } else if let focusIds = batch.focusNodeIds, !focusIds.isEmpty {
                focusNodes(focusIds, animated: true)
            }
            autoSaveIfBound()
            flashAgentActivity(batch.sourceAgent ?? req.sourceAgent ?? "Agent", detail: "+\(res.touchedNodeIds.count)n ~\(res.touchedEdgeIds.count)e")
            metalView?.requestRedraw()
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo(), mutation: res)

        case .autoLayout:
            let opts = req.layout ?? LayoutOptions()
            runAutoLayout(options: opts, sourceLabel: req.sourceAgent ?? "Agent")
            autoSaveIfBound()
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())

        case .focusNodes:
            if req.fitView == true || (req.nodeIds?.isEmpty ?? true) {
                fitView(animated: true)
            } else if let ids = req.nodeIds {
                focusNodes(ids, animated: true)
                metalView?.renderer.pulseNodes(ids)
            }
            flashAgentActivity(req.sourceAgent ?? "Agent", detail: "focus")
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())

        case .highlight:
            let nIds = Set(req.nodeIds ?? [])
            let eIds = Set(req.edgeIds ?? [])
            metalView?.renderer.overlay.highlightedNodeIds = nIds
            metalView?.renderer.overlay.highlightedEdgeIds = eIds
            if !nIds.isEmpty {
                metalView?.renderer.pulseNodes(Array(nIds))
            }
            metalView?.requestRedraw()
            flashAgentActivity(req.sourceAgent ?? "Agent", detail: "highlight")
            return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())

        case .openFile:
            guard let path = req.filePath else {
                return IPCResponse(id: req.id, ok: false, error: "Missing filePath")
            }
            let url = URL(fileURLWithPath: path)
            do {
                try openDocument(at: url)
                NSApp.activate(ignoringOtherApps: true)
                flashAgentActivity(req.sourceAgent ?? "CLI", detail: "opened \(url.lastPathComponent)")
                return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .saveFile:
            let targetURL = req.filePath.map { URL(fileURLWithPath: $0) } ?? currentFileURL
            guard let url = targetURL else {
                return IPCResponse(id: req.id, ok: false, error: "No file path specified or bound.")
            }
            do {
                try saveDocument(to: url)
                return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .scanRepo:
            guard let path = req.filePath else {
                return IPCResponse(id: req.id, ok: false, error: "Missing repo directory path")
            }
            do {
                let opts = RepoScanOptions(detailLevel: req.detailLevel ?? .files, direction: .topToBottom)
                let doc = try RepoAnalyzer.scan(directory: URL(fileURLWithPath: path), options: opts)
                metalView?.renderer.captureCurrentRectsForTransition()
                engine.replaceDocument(doc)
                syncUIFromEngine(markDirty: true)
                metalView?.renderer.pulseNodes(doc.nodes.map(\.id))
                fitView(animated: true)
                flashAgentActivity(req.sourceAgent ?? "Agent", detail: "scanned \(URL(fileURLWithPath: path).lastPathComponent)")
                return IPCResponse(id: req.id, ok: true, status: currentStatusInfo())
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .exportDocument:
            let format = (req.exportFormat ?? "svg").lowercased()
            do {
                let (textOut, savedPath) = try performExport(format: format, outPath: req.filePath)
                return IPCResponse(id: req.id, ok: true, exportedText: textOut, exportedPath: savedPath)
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }
        }
    }

    private func currentStatusInfo() -> IPCStatusInfo {
        IPCStatusInfo(
            running: true,
            title: engine.document.title,
            filePath: currentFileURL?.path,
            nodeCount: engine.document.nodes.count,
            edgeCount: engine.document.edges.count,
            revision: engine.revision,
            theme: engine.document.theme
        )
    }

    // MARK: - Live File Watching

    private func setupFileWatcher() {
        fileWatcher = FileWatcher { [weak self] url in
            Task { @MainActor [weak self] in
                self?.reloadFromDisk(url: url)
            }
        }
    }

    private func reloadFromDisk(url: URL) {
        guard let loaded = try? CanvasDocument.load(from: url) else { return }
        let oldIds = Dictionary(uniqueKeysWithValues: engine.document.nodes.map { ($0.id, $0) })
        let changedIds = loaded.nodes.filter { oldIds[$0.id] != $0 }.map(\.id)

        metalView?.renderer.captureCurrentRectsForTransition()
        engine.replaceDocument(loaded, recordUndo: false)
        syncUIFromEngine(markDirty: false)
        if !changedIds.isEmpty {
            metalView?.renderer.pulseNodes(changedIds)
        }
        flashAgentActivity("File Sync", detail: "reloaded \(url.lastPathComponent)")
        metalView?.requestRedraw()
    }

    // MARK: - User Actions & Document Commands

    public func setTool(_ tool: CanvasTool) {
        activeTool = tool
        metalView?.activeTool = tool
    }

    public func toggleTheme() {
        let next: ThemeMode = (theme == .blueprintDark) ? .blueprintLight : .blueprintDark
        engine.apply(BatchMutation(theme: next))
        syncUIFromEngine(markDirty: true)
        metalView?.requestRedraw()
    }

    public func runAutoLayout(options: LayoutOptions = LayoutOptions(), sourceLabel: String? = nil) {
        metalView?.renderer.captureCurrentRectsForTransition()
        var opts = options
        if opts.nodeIds == nil && selectedNodeIds.count > 1 {
            opts.nodeIds = Array(selectedNodeIds)
        }
        engine.apply(BatchMutation(layout: opts))
        syncUIFromEngine(markDirty: true)
        fitView(animated: true)
        if let label = sourceLabel {
            flashAgentActivity(label, detail: "layout:\(opts.algorithm.rawValue)")
        }
        metalView?.requestRedraw()
    }

    public func fitView(animated: Bool = true) {
        camera.fit(boundingBox: engine.document.boundingBox(), animated: animated)
        zoomPercent = Int(round(camera.zoom * 100))
        metalView?.requestRedraw()
    }

    public func zoomToSelection() {
        guard !selectedNodeIds.isEmpty else {
            fitView(animated: true)
            return
        }
        focusNodes(Array(selectedNodeIds), animated: true)
    }

    public func focusNodes(_ ids: [String], animated: Bool = true) {
        let box = engine.document.boundingBox(for: Set(ids))
        camera.fit(boundingBox: box, paddingScreenPts: 120, animated: animated)
        zoomPercent = Int(round(camera.zoom * 100))
        metalView?.requestRedraw()
    }

    public func zoomIn() {
        let centerPt = Point2D(x: camera.viewportSize.x * 0.5, y: camera.viewportSize.y * 0.5)
        camera.zoom(by: 1.25, anchoredAt: centerPt)
        zoomPercent = Int(round(camera.zoom * 100))
        metalView?.requestRedraw()
    }

    public func zoomOut() {
        let centerPt = Point2D(x: camera.viewportSize.x * 0.5, y: camera.viewportSize.y * 0.5)
        camera.zoom(by: 0.8, anchoredAt: centerPt)
        zoomPercent = Int(round(camera.zoom * 100))
        metalView?.requestRedraw()
    }

    public func undo() {
        if engine.undo() {
            syncUIFromEngine(markDirty: true)
            metalView?.requestRedraw()
        }
    }

    public func redo() {
        if engine.redo() {
            syncUIFromEngine(markDirty: true)
            metalView?.requestRedraw()
        }
    }

    public func duplicateSelection() {
        guard !selectedNodeIds.isEmpty else { return }
        var patches: [NodePatch] = []
        var newIds: [String] = []
        for id in selectedNodeIds {
            guard let n = engine.node(id: id) else { continue }
            let newId = "\(n.kind.rawValue.prefix(4))-\(UUID().uuidString.prefix(5).lowercased())"
            newIds.append(newId)
            patches.append(NodePatch(
                id: newId,
                kind: n.kind,
                shape: n.shape,
                title: n.title,
                subtitle: n.subtitle,
                body: n.body,
                language: n.language,
                x: n.x + 36,
                y: n.y + 36,
                width: n.width,
                height: n.height,
                color: n.color,
                customHex: n.customHex,
                codeRef: n.codeRef,
                parentId: n.parentId,
                tags: n.tags
            ))
        }
        engine.apply(BatchMutation(upsertNodes: patches))
        selectNodes(Set(newIds))
        syncUIFromEngine(markDirty: true)
        metalView?.renderer.pulseNodes(newIds)
        metalView?.requestRedraw()
    }

    public func groupSelection() {
        guard !selectedNodeIds.isEmpty else { return }
        if let mod = engine.groupNodes(selectedNodeIds, title: "Module") {
            selectNodes([mod.id])
            syncUIFromEngine(markDirty: true)
            metalView?.renderer.pulseNodes([mod.id])
            metalView?.requestRedraw()
        }
    }

    public func deleteSelection() {
        metalView?.deleteSelection()
    }

    public func selectNodes(_ ids: Set<String>) {
        selectedNodeIds = ids
        selectedEdgeIds = []
        metalView?.renderer.overlay.selectedNodeIds = ids
        metalView?.renderer.overlay.selectedEdgeIds = []
        metalView?.requestRedraw()
    }

    public func updateSelectedNode(_ patchBuilder: (inout NodePatch) -> Void) {
        guard selectedNodeIds.count == 1, let id = selectedNodeIds.first else { return }
        var patch = NodePatch(id: id)
        patchBuilder(&patch)
        engine.apply(BatchMutation(upsertNodes: [patch]))
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound()
        metalView?.requestRedraw()
    }

    public func updateSelectedEdge(_ patchBuilder: (inout EdgePatch) -> Void) {
        guard selectedEdgeIds.count == 1, let id = selectedEdgeIds.first else { return }
        var patch = EdgePatch(id: id)
        patchBuilder(&patch)
        engine.apply(BatchMutation(upsertEdges: [patch]))
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound()
        metalView?.requestRedraw()
    }

    public func loadTemplate(_ doc: CanvasDocument) {
        currentFileURL = nil
        fileWatcher?.stop()
        engine.replaceDocument(doc)
        selectedNodeIds = []
        selectedEdgeIds = []
        metalView?.renderer.overlay.selectedNodeIds = []
        metalView?.renderer.overlay.selectedEdgeIds = []
        metalView?.renderer.overlay.highlightedNodeIds = []
        syncUIFromEngine(markDirty: false)
        fitView(animated: true)
    }

    // MARK: - File Open / Save / Export / Scan Repo

    public func newBlankDocument() {
        loadTemplate(CanvasDocument(title: "Untitled Blueprint", theme: theme))
    }

    public func openFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Blueprint or JSON Canvas"
        panel.allowedContentTypes = [UTType.json, UTType(filenameExtension: "canvas") ?? .json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            try? openDocument(at: url)
        }
    }

    public func openDocument(at url: URL) throws {
        let loaded = try CanvasDocument.load(from: url)
        currentFileURL = url
        engine.replaceDocument(loaded, recordUndo: false)
        fileWatcher?.watch(url: url)
        selectedNodeIds = []
        selectedEdgeIds = []
        metalView?.renderer.overlay.selectedNodeIds = []
        metalView?.renderer.overlay.selectedEdgeIds = []
        syncUIFromEngine(markDirty: false)
        fitView(animated: false)
    }

    public func saveDocument() {
        if let url = currentFileURL {
            try? saveDocument(to: url)
        } else {
            saveDocumentAsPanel()
        }
    }

    public func saveDocumentAsPanel() {
        let panel = NSSavePanel()
        panel.title = "Save Blueprint Canvas"
        panel.nameFieldStringValue = "\(documentTitle.lowercased().replacingOccurrences(of: " ", with: "-")).canvas"
        if panel.runModal() == .OK, let url = panel.url {
            try? saveDocument(to: url)
        }
    }

    public func saveDocument(to url: URL) throws {
        fileWatcher?.suppressBriefly(seconds: 0.5)
        try engine.document.save(to: url)
        currentFileURL = url
        fileWatcher?.watch(url: url)
        isDirty = false
    }

    public func scanRepoPanel(detailLevel: RepoDetailLevel = .files) {
        let panel = NSOpenPanel()
        panel.title = detailLevel == .symbols
            ? "Scan Code Repository into AST Symbol Map"
            : "Scan Code Repository into Blueprint"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let opts = RepoScanOptions(detailLevel: detailLevel, direction: .topToBottom)
            if let doc = try? RepoAnalyzer.scan(directory: url, options: opts) {
                loadTemplate(doc)
                flashAgentActivity("Repo AST", detail: "\(doc.nodes.count)n · \(doc.edges.count)e")
            }
        }
    }

    public func exportPanel(format: String) {
        let panel = NSSavePanel()
        let ext: String
        switch format {
        case "png": ext = "png"
        case "mermaid": ext = "mmd"
        case "jsoncanvas": ext = "canvas"
        default: ext = "svg"
        }
        panel.title = "Export as \(format.uppercased())"
        panel.nameFieldStringValue = "\(documentTitle.lowercased().replacingOccurrences(of: " ", with: "-")).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            _ = try? performExport(format: format, outPath: url.path)
            flashAgentActivity("Export", detail: url.lastPathComponent)
        }
    }

    public func performExport(format: String, outPath: String?) throws -> (String?, String?) {
        switch format {
        case "svg":
            let svg = SVGExporter.export(engine.document)
            if let p = outPath {
                try svg.write(toFile: p, atomically: true, encoding: .utf8)
                return (nil, p)
            }
            return (svg, nil)
        case "mermaid", "mmd":
            let mmd = MermaidExporter.export(engine.document)
            if let p = outPath {
                try mmd.write(toFile: p, atomically: true, encoding: .utf8)
                return (nil, p)
            }
            return (mmd, nil)
        case "jsoncanvas", "canvas":
            let data = try JSONCanvasExporter.export(engine.document)
            if let p = outPath {
                try data.write(to: URL(fileURLWithPath: p), options: .atomic)
                return (nil, p)
            }
            return (String(data: data, encoding: .utf8), nil)
        case "png":
            let data = try PNGExporter.export(engine.document)
            if let p = outPath {
                try data.write(to: URL(fileURLWithPath: p), options: .atomic)
                return (nil, p)
            }
            return (data.base64EncodedString(), nil)
        default:
            throw NSError(domain: "BlueprintExport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported format: \(format)"])
        }
    }

    /// Opens a node's `CodeReference` in Cursor / VS Code / Zed / Xcode / default macOS app.
    public func openCodeReference(_ ref: CodeReference) {
        let resolvedPath: String
        if ref.path.hasPrefix("/") {
            resolvedPath = ref.path
        } else if let root = engine.document.repoRoot {
            resolvedPath = (root as NSString).appendingPathComponent(ref.path)
        } else {
            resolvedPath = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(ref.path)
        }

        let targetArg = ref.line.map { "\(resolvedPath):\($0)" } ?? resolvedPath

        // Try developer editors cleanly (Cursor, VS Code, Zed) before falling back to NSWorkspace
        let cliEditors = [
            "/usr/local/bin/cursor", "/opt/homebrew/bin/cursor",
            "/usr/local/bin/code", "/opt/homebrew/bin/code",
            "/usr/local/bin/zed", "/opt/homebrew/bin/zed"
        ]
        for bin in cliEditors where FileManager.default.isExecutableFile(atPath: bin) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = bin.hasSuffix("zed") ? [targetArg] : ["-g", targetArg]
            if (try? proc.run()) != nil {
                flashAgentActivity("Editor", detail: ref.displayBadge)
                return
            }
        }

        let url = URL(fileURLWithPath: resolvedPath)
        NSWorkspace.shared.open(url)
        flashAgentActivity("Opened", detail: ref.displayBadge)
    }

    // MARK: - Inline Editing

    public func commitInlineEdit() {
        guard let session = inlineEdit else { return }
        switch session.target {
        case .node(let id):
            engine.apply(BatchMutation(upsertNodes: [
                NodePatch(
                    id: id,
                    title: session.title,
                    subtitle: session.subtitle.isEmpty ? nil : session.subtitle,
                    body: session.body.isEmpty ? nil : session.body
                )
            ]))
        case .edge(let id):
            engine.apply(BatchMutation(upsertEdges: [
                EdgePatch(id: id, label: session.title)
            ]))
        }
        inlineEdit = nil
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound()
        metalView?.requestRedraw()
    }

    public func cancelInlineEdit() {
        inlineEdit = nil
    }

    // MARK: - BlueprintMetalViewDelegate

    public func canvasSelectionChanged(nodeIds: Set<String>, edgeIds: Set<String>) {
        selectedNodeIds = nodeIds
        selectedEdgeIds = edgeIds
    }

    public func canvasDocumentDidMutate() {
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound()
    }

    public func canvasViewportChanged(center: Point2D, zoom: Double, cursorWorld: Point2D) {
        self.zoomPercent = Int(round(zoom * 100))
        self.cursorWorld = cursorWorld
    }

    public func canvasDidRequestInlineEdit(nodeId: String) {
        guard let node = engine.node(id: nodeId) else { return }
        let sp = camera.worldToScreen(node.center)
        inlineEdit = InlineEditSession(
            target: .node(nodeId),
            title: node.title,
            subtitle: node.subtitle ?? "",
            body: node.body ?? "",
            screenPoint: sp
        )
    }

    public func canvasDidRequestEdgeLabelEdit(edgeId: String) {
        guard let edge = engine.edge(id: edgeId),
              let routed = engine.routedEdges[edgeId]
        else { return }
        let sp = camera.worldToScreen(routed.labelPosition)
        inlineEdit = InlineEditSession(
            target: .edge(edgeId),
            title: edge.label ?? "",
            subtitle: "",
            body: "",
            screenPoint: sp
        )
    }

    public func canvasDidClickCodeReference(_ codeRef: CodeReference) {
        openCodeReference(codeRef)
    }

    public func canvasToolDidResetToSelect() {
        activeTool = .select
    }

    // MARK: - Helpers

    private func syncUIFromEngine(markDirty: Bool) {
        documentTitle = engine.document.title
        theme = engine.document.theme
        nodeCount = engine.document.nodes.count
        edgeCount = engine.document.edges.count
        revision = engine.revision
        if markDirty { isDirty = true }
    }

    private func autoSaveIfBound() {
        guard let url = currentFileURL else { return }
        try? saveDocument(to: url)
    }

    private func flashAgentActivity(_ source: String, detail: String) {
        agentActivityText = "\(source) · \(detail)"
        agentPulseActive = true
        agentPulseTask?.cancel()
        agentPulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            self?.agentPulseActive = false
        }
    }
}
