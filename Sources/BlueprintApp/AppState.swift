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
public final class CanvasSession: Identifiable {
    public let id: String
    public let engine: GraphEngine
    public let camera: CameraController
    public var fileURL: URL?
    public var fileWatcher: FileWatcher?
    public var selectedNodeIds: Set<String> = []
    public var selectedEdgeIds: Set<String> = []
    public var highlightedNodeIds: Set<String> = []
    public var highlightedEdgeIds: Set<String> = []
    public var isDirty: Bool = false

    public init(id: String, document: CanvasDocument, fileURL: URL? = nil) {
        self.id = id
        self.engine = GraphEngine(document: document)
        self.camera = CameraController(viewport: document.viewport)
        self.fileURL = fileURL
    }

    public var title: String { engine.document.title }

    public var isEmptyUntitled: Bool {
        fileURL == nil && !isDirty && engine.document.nodes.isEmpty && engine.document.edges.isEmpty
    }
}

@MainActor
@Observable
public final class AppState: BlueprintMetalViewDelegate {
    public var tabs: [CanvasSession] = []
    public var activeTabId: String
    public weak var metalView: BlueprintMetalView?

    private var nextTabCounter: Int = 1

    public var activeTab: CanvasSession {
        tabs.first(where: { $0.id == activeTabId }) ?? tabs[0]
    }

    public var engine: GraphEngine { activeTab.engine }
    public var camera: CameraController { activeTab.camera }
    public var currentFileURL: URL? {
        get { activeTab.fileURL }
        set { activeTab.fileURL = newValue }
    }

    // Observable UI Mirrors (kept synced with activeTab)
    public var documentTitle: String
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
    private var configWatcher: FileWatcher?
    public var configRevision: Int = 1

    public init(initialFileURL: URL? = nil) {
        let loadedConfig = ThemeRegistry.shared.reloadFromDisk()
        let initialTheme = loadedConfig.defaultTheme

        var initialDoc: CanvasDocument
        if let url = initialFileURL, let loaded = try? CanvasDocument.load(from: url) {
            initialDoc = loaded
        } else {
            initialDoc = DemoDocuments.engineArchitecture()
        }
        initialDoc.theme = initialTheme

        let firstId = "tab-1"
        self.nextTabCounter = 2
        let firstTab = CanvasSession(id: firstId, document: initialDoc, fileURL: initialFileURL)
        self.tabs = [firstTab]
        self.activeTabId = firstId
        self.documentTitle = initialDoc.title
        self.theme = initialTheme
        self.nodeCount = initialDoc.nodes.count
        self.edgeCount = initialDoc.edges.count
        self.configRevision = ThemeRegistry.shared.revision

        attachFileWatcher(to: firstTab)
        if let url = initialFileURL {
            firstTab.fileWatcher?.watch(url: url)
        }
        setupConfigWatcher()
        startIPCServer()
    }

    public func attach(metalView: BlueprintMetalView) {
        self.metalView = metalView
        metalView.interactionDelegate = self
        metalView.renderer.activeTheme = theme
        metalView.renderer.onTelemetry = { [weak self] t in
            self?.fps = t.fps
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.fitView(animated: false)
        }
    }

    private func setupConfigWatcher() {
        let cfgURL = BlueprintConfig.resolvedConfigURL()
        // Never create config.toml or its directory; only watch if the file or its parent directory already exists.
        let parentExists = FileManager.default.fileExists(atPath: cfgURL.deletingLastPathComponent().path)
        guard parentExists else { return }
        let watcher = FileWatcher { [weak self] url in
            Task { @MainActor [weak self] in
                self?.reloadConfigFromDisk(url: url)
            }
        }
        watcher.watch(url: cfgURL)
        self.configWatcher = watcher
    }

    public func reloadConfigFromDisk(url: URL? = nil) {
        let loaded = ThemeRegistry.shared.reloadFromDisk(url: url)
        configRevision = ThemeRegistry.shared.revision
        setTheme(loaded.defaultTheme, announce: false)
        flashAgentActivity("Config", detail: "reloaded config.toml")
    }

    // MARK: - Multi-Tab Lifecycle

    @discardableResult
    public func createTab(
        document: CanvasDocument,
        fileURL: URL? = nil,
        focus: Bool = true
    ) -> CanvasSession {
        var themedDoc = document
        themedDoc.theme = theme
        let id = "tab-\(nextTabCounter)"
        nextTabCounter += 1
        let tab = CanvasSession(id: id, document: themedDoc, fileURL: fileURL)
        attachFileWatcher(to: tab)
        if let url = fileURL {
            tab.fileWatcher?.watch(url: url)
        }
        tabs.append(tab)
        if focus {
            switchToTab(id: tab.id)
            fitView(animated: false)
        } else {
            revision += 1 // trigger tab bar refresh
        }
        return tab
    }

    public func switchToTab(id: String) {
        guard id != activeTabId, let target = tabs.first(where: { $0.id == id }) else { return }
        // Persist outgoing overlay state
        let outgoing = activeTab
        outgoing.selectedNodeIds = selectedNodeIds
        outgoing.selectedEdgeIds = selectedEdgeIds
        if let overlay = metalView?.renderer.overlay {
            outgoing.highlightedNodeIds = overlay.highlightedNodeIds
            outgoing.highlightedEdgeIds = overlay.highlightedEdgeIds
        }

        activeTabId = target.id
        inlineEdit = nil

        if let mv = metalView {
            mv.renderer.switchSession(engine: target.engine, camera: target.camera)
            mv.renderer.overlay.selectedNodeIds = target.selectedNodeIds
            mv.renderer.overlay.selectedEdgeIds = target.selectedEdgeIds
            mv.renderer.overlay.highlightedNodeIds = target.highlightedNodeIds
            mv.renderer.overlay.highlightedEdgeIds = target.highlightedEdgeIds
            if mv.bounds.width > 0 && mv.bounds.height > 0 {
                target.camera.viewportSize = Point2D(x: Double(mv.bounds.width), y: Double(mv.bounds.height))
            }
            mv.requestRedraw()
        }

        selectedNodeIds = target.selectedNodeIds
        selectedEdgeIds = target.selectedEdgeIds
        isDirty = target.isDirty
        zoomPercent = Int(round(target.camera.zoom * 100))
        syncUIFromEngine(markDirty: false)
    }

    public func closeTab(id: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs.count == 1 {
            // Reset single remaining tab to blank canvas
            newBlankDocumentInCurrentTab()
            return
        }
        let closing = tabs[idx]
        closing.fileWatcher?.stop()
        let wasActive = (closing.id == activeTabId)
        tabs.remove(at: idx)
        if wasActive {
            let nextIdx = min(idx, tabs.count - 1)
            let nextTab = tabs[nextIdx]
            activeTabId = nextTab.id
            if let mv = metalView {
                mv.renderer.switchSession(engine: nextTab.engine, camera: nextTab.camera)
                mv.renderer.overlay.selectedNodeIds = nextTab.selectedNodeIds
                mv.renderer.overlay.selectedEdgeIds = nextTab.selectedEdgeIds
                mv.renderer.overlay.highlightedNodeIds = nextTab.highlightedNodeIds
                mv.renderer.overlay.highlightedEdgeIds = nextTab.highlightedEdgeIds
                mv.requestRedraw()
            }
            selectedNodeIds = nextTab.selectedNodeIds
            selectedEdgeIds = nextTab.selectedEdgeIds
            isDirty = nextTab.isDirty
            zoomPercent = Int(round(nextTab.camera.zoom * 100))
            syncUIFromEngine(markDirty: false)
        } else {
            revision += 1
        }
    }

    public func selectNextTab() {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == activeTabId }) else { return }
        switchToTab(id: tabs[(idx + 1) % tabs.count].id)
    }

    public func selectPreviousTab() {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == activeTabId }) else { return }
        switchToTab(id: tabs[(idx - 1 + tabs.count) % tabs.count].id)
    }

    public func selectTabAtIndex(_ zeroBased: Int) {
        guard zeroBased >= 0 && zeroBased < tabs.count else { return }
        switchToTab(id: tabs[zeroBased].id)
    }

    private func resolveTab(canvas selector: String?) -> CanvasSession? {
        guard let sel = selector?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty else {
            return activeTab
        }
        if let byId = tabs.first(where: { $0.id == sel }) { return byId }
        let stdPath = URL(fileURLWithPath: sel).standardizedFileURL.path
        if let byPath = tabs.first(where: { $0.fileURL?.standardizedFileURL.path == stdPath }) { return byPath }
        if let byFilename = tabs.first(where: { $0.fileURL?.lastPathComponent == sel }) { return byFilename }
        let lower = sel.lowercased()
        if let byTitle = tabs.first(where: { $0.title.lowercased() == lower }) { return byTitle }
        return nil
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
        case .ping, .getStatus, .listTabs:
            return IPCResponse(id: req.id, ok: true, tabId: activeTabId, status: currentStatusInfo())

        case .newTab:
            let doc = CanvasDocument(title: req.title ?? "Untitled Blueprint", theme: theme)
            let focus = !(req.background ?? false)
            let tab = createTab(document: doc, fileURL: req.filePath.map { URL(fileURLWithPath: $0) }, focus: focus)
            flashAgentActivity(req.sourceAgent ?? "Agent", detail: "new tab \(tab.id)")
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())

        case .closeTab:
            guard let target = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let closedId = target.id
            closeTab(id: closedId)
            return IPCResponse(id: req.id, ok: true, tabId: closedId, status: currentStatusInfo())

        case .switchTab:
            guard let target = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            switchToTab(id: target.id)
            return IPCResponse(id: req.id, ok: true, tabId: target.id, status: currentStatusInfo())

        case .getDocument:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, document: tab.engine.document)

        case .applyBatch:
            guard let batch = req.batch else {
                return IPCResponse(id: req.id, ok: false, error: "Missing batch payload")
            }
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let isFront = (tab.id == activeTabId)
            if isFront { metalView?.renderer.captureCurrentRectsForTransition() }
            let res = tab.engine.apply(batch)
            tab.isDirty = true

            if isFront {
                if !res.touchedNodeIds.isEmpty { metalView?.renderer.pulseNodes(res.touchedNodeIds) }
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
                metalView?.requestRedraw()
            } else {
                if let hlNodes = batch.highlightNodeIds { tab.highlightedNodeIds = Set(hlNodes) }
                if let hlEdges = batch.highlightEdgeIds { tab.highlightedEdgeIds = Set(hlEdges) }
                if batch.fitView == true {
                    tab.camera.fit(boundingBox: tab.engine.document.boundingBox(), animated: false)
                }
                revision += 1
            }

            autoSaveIfBound(tab: tab)
            let targetSuffix = isFront ? "" : " [\(tab.title)]"
            flashAgentActivity(batch.sourceAgent ?? req.sourceAgent ?? "Agent", detail: "+\(res.touchedNodeIds.count)n ~\(res.touchedEdgeIds.count)e\(targetSuffix)")
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo(), mutation: res)

        case .autoLayout:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let opts = req.layout ?? LayoutOptions()
            if tab.id == activeTabId {
                runAutoLayout(options: opts, sourceLabel: req.sourceAgent ?? "Agent")
            } else {
                tab.engine.apply(BatchMutation(layout: opts))
                tab.isDirty = true
                revision += 1
                flashAgentActivity(req.sourceAgent ?? "Agent", detail: "layout [\(tab.title)]")
            }
            autoSaveIfBound(tab: tab)
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())

        case .focusNodes:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            if tab.id == activeTabId {
                if req.fitView == true || (req.nodeIds?.isEmpty ?? true) {
                    fitView(animated: true)
                } else if let ids = req.nodeIds {
                    focusNodes(ids, animated: true)
                    metalView?.renderer.pulseNodes(ids)
                }
            } else {
                let box = (req.nodeIds?.isEmpty ?? true)
                    ? tab.engine.document.boundingBox()
                    : tab.engine.document.boundingBox(for: Set(req.nodeIds ?? []))
                tab.camera.fit(boundingBox: box, animated: false)
            }
            flashAgentActivity(req.sourceAgent ?? "Agent", detail: "focus")
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())

        case .highlight:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let nIds = Set(req.nodeIds ?? [])
            let eIds = Set(req.edgeIds ?? [])
            tab.highlightedNodeIds = nIds
            tab.highlightedEdgeIds = eIds
            if tab.id == activeTabId {
                metalView?.renderer.overlay.highlightedNodeIds = nIds
                metalView?.renderer.overlay.highlightedEdgeIds = eIds
                if !nIds.isEmpty { metalView?.renderer.pulseNodes(Array(nIds)) }
                metalView?.requestRedraw()
            }
            flashAgentActivity(req.sourceAgent ?? "Agent", detail: "highlight")
            return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())

        case .openFile:
            guard let path = req.filePath else {
                return IPCResponse(id: req.id, ok: false, error: "Missing filePath")
            }
            let url = URL(fileURLWithPath: path)
            let focus = !(req.background ?? false)
            do {
                let tab = try openDocument(at: url, inNewTab: true, focus: focus)
                if focus { NSApp.activate(ignoringOtherApps: true) }
                flashAgentActivity(req.sourceAgent ?? "CLI", detail: "opened \(url.lastPathComponent)")
                return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .saveFile:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let targetURL = req.filePath.map { URL(fileURLWithPath: $0) } ?? tab.fileURL
            guard let url = targetURL else {
                return IPCResponse(id: req.id, ok: false, error: "No file path specified or bound.")
            }
            do {
                try saveDocument(tab: tab, to: url)
                return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())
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
                let focus = !(req.background ?? false)
                let tab: CanvasSession
                if let explicit = req.canvas, let existing = resolveTab(canvas: explicit) {
                    existing.engine.replaceDocument(doc)
                    existing.isDirty = true
                    tab = existing
                    if existing.id == activeTabId {
                        syncUIFromEngine(markDirty: true)
                        metalView?.renderer.pulseNodes(doc.nodes.map(\.id))
                        fitView(animated: true)
                    }
                } else if activeTab.isEmptyUntitled {
                    activeTab.engine.replaceDocument(doc)
                    activeTab.isDirty = true
                    tab = activeTab
                    syncUIFromEngine(markDirty: true)
                    metalView?.renderer.pulseNodes(doc.nodes.map(\.id))
                    fitView(animated: true)
                } else {
                    tab = createTab(document: doc, focus: focus)
                    if focus { metalView?.renderer.pulseNodes(doc.nodes.map(\.id)) }
                }
                flashAgentActivity(req.sourceAgent ?? "Agent", detail: "scanned \(URL(fileURLWithPath: path).lastPathComponent)")
                return IPCResponse(id: req.id, ok: true, tabId: tab.id, status: currentStatusInfo())
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .exportDocument:
            guard let tab = resolveTab(canvas: req.canvas) else {
                return IPCResponse(id: req.id, ok: false, error: "Canvas tab not found: \(req.canvas ?? "")")
            }
            let format = (req.exportFormat ?? "svg").lowercased()
            do {
                var exportDoc = tab.engine.document
                exportDoc.theme = theme
                let (textOut, savedPath) = try performExport(document: exportDoc, format: format, outPath: req.filePath)
                return IPCResponse(id: req.id, ok: true, tabId: tab.id, exportedText: textOut, exportedPath: savedPath)
            } catch {
                return IPCResponse(id: req.id, ok: false, error: error.localizedDescription)
            }

        case .setTheme:
            let nextTheme = req.theme ?? (theme == .blueprintDark ? .blueprintLight : .blueprintDark)
            setTheme(nextTheme, announce: false)
            flashAgentActivity(req.sourceAgent ?? "CLI", detail: nextTheme == .blueprintDark ? "theme:dark" : "theme:light")
            return IPCResponse(id: req.id, ok: true, tabId: activeTabId, status: currentStatusInfo())
        }
    }

    private func currentStatusInfo() -> IPCStatusInfo {
        let tabInfos = tabs.map { t in
            TabStatusInfo(
                id: t.id,
                title: t.engine.document.title,
                filePath: t.fileURL?.path,
                nodeCount: t.engine.document.nodes.count,
                edgeCount: t.engine.document.edges.count,
                revision: t.engine.revision,
                isDirty: t.isDirty,
                isActive: t.id == activeTabId
            )
        }
        return IPCStatusInfo(
            running: true,
            activeTabId: activeTabId,
            title: engine.document.title,
            filePath: currentFileURL?.path,
            nodeCount: engine.document.nodes.count,
            edgeCount: engine.document.edges.count,
            revision: engine.revision,
            theme: engine.document.theme,
            tabs: tabInfos
        )
    }

    // MARK: - Per-Tab Live File Watching

    private func attachFileWatcher(to tab: CanvasSession) {
        let tabId = tab.id
        tab.fileWatcher = FileWatcher { [weak self] url in
            Task { @MainActor [weak self] in
                self?.reloadTabFromDisk(tabId: tabId, url: url)
            }
        }
    }

    private func reloadTabFromDisk(tabId: String, url: URL) {
        guard let tab = tabs.first(where: { $0.id == tabId }),
              let loaded = try? CanvasDocument.load(from: url) else { return }
        let oldIds = Dictionary(uniqueKeysWithValues: tab.engine.document.nodes.map { ($0.id, $0) })
        let changedIds = loaded.nodes.filter { oldIds[$0.id] != $0 }.map(\.id)

        let isFront = (tab.id == activeTabId)
        if isFront { metalView?.renderer.captureCurrentRectsForTransition() }
        tab.engine.replaceDocument(loaded, recordUndo: false)
        tab.isDirty = false

        if isFront {
            syncUIFromEngine(markDirty: false)
            isDirty = false
            if !changedIds.isEmpty { metalView?.renderer.pulseNodes(changedIds) }
            metalView?.requestRedraw()
        } else {
            revision += 1
        }
        flashAgentActivity("File Sync", detail: "reloaded \(url.lastPathComponent)")
    }

    // MARK: - User Actions & Document Commands

    public func setTool(_ tool: CanvasTool) {
        activeTool = tool
        metalView?.activeTool = tool
    }

    public func toggleTheme() {
        let next: ThemeMode = (theme == .blueprintDark) ? .blueprintLight : .blueprintDark
        setTheme(next, announce: false)
    }

    /// Applies the chosen theme globally across the entire app window and all open tabs.
    public func setTheme(_ mode: ThemeMode, announce: Bool = false) {
        theme = mode
        metalView?.renderer.activeTheme = mode
        for tab in tabs {
            tab.engine.apply(BatchMutation(theme: mode), recordUndo: false)
        }
        revision += 1
        metalView?.requestRedraw()
        if announce {
            flashAgentActivity("Theme", detail: mode == .blueprintDark ? "Dark" : "Light")
        }
    }

    public func toggleGrid() {
        var cfg = ThemeRegistry.shared.config
        cfg.grid.enabled.toggle()
        ThemeRegistry.shared.apply(cfg)
        configRevision = ThemeRegistry.shared.revision
        revision += 1
        metalView?.requestRedraw()
    }

    public func setGridStyle(_ style: GridStyle) {
        var cfg = ThemeRegistry.shared.config
        cfg.grid.style = style
        cfg.grid.enabled = (style != .none)
        ThemeRegistry.shared.apply(cfg)
        configRevision = ThemeRegistry.shared.revision
        revision += 1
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
        activeTab.selectedNodeIds = ids
        activeTab.selectedEdgeIds = []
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
        autoSaveIfBound(tab: activeTab)
        metalView?.requestRedraw()
    }

    public func updateSelectedEdge(_ patchBuilder: (inout EdgePatch) -> Void) {
        guard selectedEdgeIds.count == 1, let id = selectedEdgeIds.first else { return }
        var patch = EdgePatch(id: id)
        patchBuilder(&patch)
        engine.apply(BatchMutation(upsertEdges: [patch]))
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound(tab: activeTab)
        metalView?.requestRedraw()
    }

    public func loadTemplate(_ doc: CanvasDocument, inNewTab: Bool = false) {
        if inNewTab && !activeTab.isEmptyUntitled {
            createTab(document: doc, focus: true)
            return
        }
        activeTab.fileURL = nil
        activeTab.fileWatcher?.stop()
        activeTab.isDirty = false
        engine.replaceDocument(doc)
        selectedNodeIds = []
        selectedEdgeIds = []
        metalView?.renderer.overlay.selectedNodeIds = []
        metalView?.renderer.overlay.selectedEdgeIds = []
        metalView?.renderer.overlay.highlightedNodeIds = []
        syncUIFromEngine(markDirty: false)
        isDirty = false
        fitView(animated: true)
    }

    // MARK: - File Open / Save / Export / Scan Repo

    public func newBlankDocument() {
        createTab(document: CanvasDocument(title: "Untitled Blueprint", theme: theme), focus: true)
    }

    private func newBlankDocumentInCurrentTab() {
        loadTemplate(CanvasDocument(title: "Untitled Blueprint", theme: theme), inNewTab: false)
    }

    public func openFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Blueprint or JSON Canvas"
        panel.allowedContentTypes = [UTType.json, UTType(filenameExtension: "canvas") ?? .json]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                _ = try? openDocument(at: url, inNewTab: true, focus: true)
            }
        }
    }

    @discardableResult
    public func openDocument(at url: URL, inNewTab: Bool = true, focus: Bool = true) throws -> CanvasSession {
        let stdURL = url.standardizedFileURL
        // If already open in a tab, reuse & focus it instead of opening duplicates
        if let existing = tabs.first(where: { $0.fileURL?.standardizedFileURL == stdURL }) {
            if focus { switchToTab(id: existing.id) }
            return existing
        }

        let loaded = try CanvasDocument.load(from: stdURL)
        if inNewTab && !activeTab.isEmptyUntitled {
            return createTab(document: loaded, fileURL: stdURL, focus: focus)
        }

        // Reuse current blank tab
        let tab = activeTab
        tab.fileURL = stdURL
        tab.engine.replaceDocument(loaded, recordUndo: false)
        tab.fileWatcher?.watch(url: stdURL)
        tab.selectedNodeIds = []
        tab.selectedEdgeIds = []
        tab.isDirty = false
        if tab.id == activeTabId {
            selectedNodeIds = []
            selectedEdgeIds = []
            metalView?.renderer.overlay.selectedNodeIds = []
            metalView?.renderer.overlay.selectedEdgeIds = []
            syncUIFromEngine(markDirty: false)
            isDirty = false
            fitView(animated: false)
        }
        return tab
    }

    public func saveDocument() {
        if let url = currentFileURL {
            try? saveDocument(tab: activeTab, to: url)
        } else {
            saveDocumentAsPanel()
        }
    }

    public func saveDocumentAsPanel() {
        let panel = NSSavePanel()
        panel.title = "Save Blueprint Canvas"
        panel.nameFieldStringValue = "\(documentTitle.lowercased().replacingOccurrences(of: " ", with: "-")).canvas"
        if panel.runModal() == .OK, let url = panel.url {
            try? saveDocument(tab: activeTab, to: url)
        }
    }

    public func saveDocument(tab: CanvasSession, to url: URL) throws {
        tab.fileWatcher?.suppressBriefly(seconds: 0.5)
        try tab.engine.document.save(to: url)
        tab.fileURL = url
        tab.fileWatcher?.watch(url: url)
        tab.isDirty = false
        if tab.id == activeTabId {
            isDirty = false
            revision += 1
        }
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
                loadTemplate(doc, inNewTab: true)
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
            var exportDoc = engine.document
            exportDoc.theme = theme
            _ = try? performExport(document: exportDoc, format: format, outPath: url.path)
            flashAgentActivity("Export", detail: url.lastPathComponent)
        }
    }

    public func performExport(document: CanvasDocument, format: String, outPath: String?) throws -> (String?, String?) {
        switch format {
        case "svg":
            let svg = SVGExporter.export(document)
            if let p = outPath {
                try svg.write(toFile: p, atomically: true, encoding: .utf8)
                return (nil, p)
            }
            return (svg, nil)
        case "mermaid", "mmd":
            let mmd = MermaidExporter.export(document)
            if let p = outPath {
                try mmd.write(toFile: p, atomically: true, encoding: .utf8)
                return (nil, p)
            }
            return (mmd, nil)
        case "jsoncanvas", "canvas":
            let data = try JSONCanvasExporter.export(document)
            if let p = outPath {
                try data.write(to: URL(fileURLWithPath: p), options: .atomic)
                return (nil, p)
            }
            return (String(data: data, encoding: .utf8), nil)
        case "png":
            let data = try PNGExporter.export(document)
            if let p = outPath {
                try data.write(to: URL(fileURLWithPath: p), options: .atomic)
                return (nil, p)
            }
            return (data.base64EncodedString(), nil)
        default:
            throw NSError(domain: "BlueprintExport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported format: \(format)"])
        }
    }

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

        NSWorkspace.shared.open(URL(fileURLWithPath: resolvedPath))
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
        autoSaveIfBound(tab: activeTab)
        metalView?.requestRedraw()
    }

    public func cancelInlineEdit() {
        inlineEdit = nil
    }

    // MARK: - BlueprintMetalViewDelegate

    public func canvasSelectionChanged(nodeIds: Set<String>, edgeIds: Set<String>) {
        selectedNodeIds = nodeIds
        selectedEdgeIds = edgeIds
        activeTab.selectedNodeIds = nodeIds
        activeTab.selectedEdgeIds = edgeIds
    }

    public func canvasDocumentDidMutate() {
        syncUIFromEngine(markDirty: true)
        autoSaveIfBound(tab: activeTab)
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
        nodeCount = engine.document.nodes.count
        edgeCount = engine.document.edges.count
        revision = engine.revision + tabs.count + configRevision
        if markDirty {
            activeTab.isDirty = true
            isDirty = true
        }
    }

    private func autoSaveIfBound(tab: CanvasSession) {
        guard let url = tab.fileURL else { return }
        try? saveDocument(tab: tab, to: url)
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
