import Foundation
import BlueprintCore

/// Full Model Context Protocol (MCP) stdio JSON-RPC 2.0 server (`blueprint mcp`).
/// Supports multi-tab addressing via optional `canvas` (tab ID, file path, filename, or title)
/// so agents can update background canvases without interrupting the canvas the user is reading.
final class MCPServer {
    private let client: IPCClient

    init(socketPath: String = BlueprintIPCConstants.defaultSocketPath) {
        self.client = IPCClient(socketPath: socketPath)
    }

    func run() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                writeJSON([
                    "jsonrpc": "2.0",
                    "id": NSNull(),
                    "error": ["code": -32700, "message": "Parse error"]
                ])
                continue
            }

            let method = obj["method"] as? String ?? ""
            let id = obj["id"]
            let params = obj["params"] as? [String: Any] ?? [:]

            if id == nil { continue }

            let response = handleMethod(method, id: id!, params: params)
            writeJSON(response)
        }
    }

    private func handleMethod(_ method: String, id: Any, params: [String: Any]) -> [String: Any] {
        switch method {
        case "initialize":
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [
                        "tools": ["listChanged": false],
                        "resources": ["listChanged": false]
                    ],
                    "serverInfo": [
                        "name": "blueprint-canvas",
                        "version": "1.1.0"
                    ]
                ]
            ]

        case "ping":
            return ["jsonrpc": "2.0", "id": id, "result": [:]]

        case "tools/list":
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": ["tools": toolDefinitions()]
            ]

        case "resources/list":
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "resources": [
                        [
                            "uri": "blueprint://canvas/active",
                            "name": "Active Blueprint Canvas",
                            "description": "Live JSON state of the currently open Blueprint canvas",
                            "mimeType": "application/json"
                        ]
                    ]
                ]
            ]

        case "resources/read":
            let resp = (try? client.send(IPCRequest(command: .getDocument, sourceAgent: "MCP")))
            let jsonText: String
            if let doc = resp?.document, let data = try? doc.encodePretty(), let s = String(data: data, encoding: .utf8) {
                jsonText = s
            } else {
                jsonText = "{\"error\": \"Blueprint app not running\"}"
            }
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "contents": [
                        [
                            "uri": params["uri"] as? String ?? "blueprint://canvas/active",
                            "mimeType": "application/json",
                            "text": jsonText
                        ]
                    ]
                ]
            ]

        case "tools/call":
            let toolName = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let (text, isError) = executeTool(name: toolName, args: args)
            return [
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "content": [["type": "text", "text": text]],
                    "isError": isError
                ]
            ]

        default:
            return [
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ]
        }
    }

    // MARK: - Tool Execution

    private func executeTool(name: String, args: [String: Any]) -> (String, Bool) {
        let canvas = args["canvas"] as? String
        do {
            switch name {
            case "canvas_list_tabs":
                let resp = try client.send(IPCRequest(command: .listTabs, sourceAgent: "MCP Agent"))
                guard resp.ok, let st = resp.status else {
                    return (resp.error ?? "Blueprint app not reachable", true)
                }
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try enc.encode(st.tabs ?? [])
                return (String(data: data, encoding: .utf8) ?? "[]", false)

            case "canvas_new_tab":
                let title = args["title"] as? String
                let bg = args["background"] as? Bool ?? false
                let resp = try client.send(IPCRequest(
                    command: .newTab,
                    filePath: args["filePath"] as? String,
                    title: title,
                    background: bg,
                    sourceAgent: "MCP Agent"
                ))
                if resp.ok {
                    return ("Created tab \(resp.tabId ?? "") (\(title ?? "Untitled Blueprint")).", false)
                }
                return (resp.error ?? "Failed to create tab", true)

            case "canvas_get_state":
                let doc = try loadDocument(args: args, canvas: canvas)
                let summaryOnly = args["summaryOnly"] as? Bool ?? false
                if summaryOnly {
                    let lines = doc.nodes.map { n in
                        let ref = n.codeRef.map { " [\($0.displayBadge)]" } ?? ""
                        let parent = n.parentId.map { " (in \($0))" } ?? ""
                        let pin = n.pinned ? " [pinned]" : ""
                        return "- \(n.id) [\(n.kind.rawValue)] \"\(n.title)\"\(ref)\(parent)\(pin)"
                    }
                    let edgeLines = doc.edges.map { e in
                        let lbl = e.label.map { " : \($0)" } ?? ""
                        return "- \(e.id): \(e.fromNode) -> \(e.toNode)\(lbl)"
                    }
                    let out = "Title: \(doc.title)\nNodes (\(doc.nodes.count)):\n\(lines.joined(separator: "\n"))\nEdges (\(doc.edges.count)):\n\(edgeLines.joined(separator: "\n"))"
                    return (out, false)
                }
                let data = try doc.encodePretty()
                return (String(data: data, encoding: .utf8) ?? "{}", false)

            case "canvas_apply_batch", "canvas_replace_diagram":
                var batch = try decodeBatch(from: args)
                if name == "canvas_replace_diagram" {
                    batch.replaceAll = true
                    if batch.layout == nil {
                        batch.layout = LayoutOptions(algorithm: .hierarchical, direction: .topToBottom)
                    }
                    if batch.fitView == nil { batch.fitView = true }
                }
                batch.sourceAgent = args["sourceAgent"] as? String ?? "MCP Agent"
                return try applyBatch(batch, canvas: canvas, filePath: args["filePath"] as? String)

            case "canvas_upsert_nodes":
                guard let rawNodes = args["nodes"] else { return ("Missing 'nodes' array", true) }
                let nodeData = try JSONSerialization.data(withJSONObject: rawNodes)
                let patches = try JSONDecoder().decode([NodePatch].self, from: nodeData)
                let autoLayout = args["autoLayout"] as? Bool ?? false
                let batch = BatchMutation(
                    upsertNodes: patches,
                    layout: autoLayout ? LayoutOptions() : nil,
                    fitView: args["fitView"] as? Bool,
                    sourceAgent: "MCP Agent"
                )
                return try applyBatch(batch, canvas: canvas, filePath: args["filePath"] as? String)

            case "canvas_delete_nodes":
                let ids = args["nodeIds"] as? [String] ?? []
                let batch = BatchMutation(deleteNodeIds: ids, sourceAgent: "MCP Agent")
                return try applyBatch(batch, canvas: canvas, filePath: args["filePath"] as? String)

            case "canvas_upsert_edges":
                guard let rawEdges = args["edges"] else { return ("Missing 'edges' array", true) }
                let edgeData = try JSONSerialization.data(withJSONObject: rawEdges)
                let patches = try JSONDecoder().decode([EdgePatch].self, from: edgeData)
                let batch = BatchMutation(upsertEdges: patches, sourceAgent: "MCP Agent")
                return try applyBatch(batch, canvas: canvas, filePath: args["filePath"] as? String)

            case "canvas_delete_edges":
                let ids = args["edgeIds"] as? [String] ?? []
                let batch = BatchMutation(deleteEdgeIds: ids, sourceAgent: "MCP Agent")
                return try applyBatch(batch, canvas: canvas, filePath: args["filePath"] as? String)

            case "canvas_auto_layout":
                let algoStr = args["algorithm"] as? String ?? "hierarchical"
                let dirStr = args["direction"] as? String ?? "tb"
                let opts = LayoutOptions(
                    algorithm: LayoutAlgorithm(rawValue: algoStr) ?? .hierarchical,
                    direction: LayoutDirection(rawValue: dirStr) ?? .topToBottom,
                    nodeIds: args["nodeIds"] as? [String],
                    excludeNodeIds: args["excludeNodeIds"] as? [String]
                )
                if let filePath = args["filePath"] as? String, !client.isServerReachable() {
                    let url = URL(fileURLWithPath: filePath)
                    var doc = try CanvasDocument.load(from: url)
                    LayoutEngine.apply(to: &doc, options: opts)
                    try doc.save(to: url)
                    return ("Applied \(opts.algorithm.rawValue) layout to \(filePath)", false)
                }
                let resp = try client.send(IPCRequest(command: .autoLayout, canvas: canvas, layout: opts, sourceAgent: "MCP Agent"))
                return (resp.ok ? "Applied \(opts.algorithm.rawValue) (\(opts.direction.rawValue)) layout live (tab \(resp.tabId ?? ""))." : (resp.error ?? "Layout failed"), !resp.ok)

            case "canvas_focus_viewport":
                let ids = args["nodeIds"] as? [String]
                let fitAll = args["fitAll"] as? Bool ?? (ids == nil || ids?.isEmpty == true)
                let resp = try client.send(IPCRequest(
                    command: .focusNodes,
                    canvas: canvas,
                    nodeIds: ids,
                    fitView: fitAll,
                    sourceAgent: "MCP Agent"
                ))
                if let hl = ids, !hl.isEmpty, (args["highlight"] as? Bool ?? true) {
                    _ = try? client.send(IPCRequest(command: .highlight, canvas: canvas, nodeIds: hl, sourceAgent: "MCP Agent"))
                }
                return (resp.ok ? "Viewport focused." : (resp.error ?? "Focus failed"), !resp.ok)

            case "canvas_highlight":
                let nIds = args["nodeIds"] as? [String] ?? []
                let eIds = args["edgeIds"] as? [String] ?? []
                let resp = try client.send(IPCRequest(
                    command: .highlight,
                    canvas: canvas,
                    nodeIds: nIds,
                    edgeIds: eIds,
                    sourceAgent: "MCP Agent"
                ))
                return (resp.ok ? "Highlighted \(nIds.count) nodes, \(eIds.count) edges." : (resp.error ?? "Failed"), !resp.ok)

            case "canvas_scan_repo":
                guard let path = args["path"] as? String else { return ("Missing 'path' parameter", true) }
                let detail = (args["detailLevel"] as? String).flatMap(RepoDetailLevel.init(rawValue:)) ?? .files
                let scanOpts = RepoScanOptions(detailLevel: detail, direction: .topToBottom)
                if let outPath = args["outFile"] as? String {
                    let doc = try RepoAnalyzer.scan(directory: URL(fileURLWithPath: path), options: scanOpts)
                    try doc.save(to: URL(fileURLWithPath: outPath))
                    if client.isServerReachable() {
                        _ = try? client.send(IPCRequest(command: .openFile, filePath: outPath, background: args["background"] as? Bool, sourceAgent: "MCP Agent"))
                    }
                    return ("Scanned repo \(path) (\(detail.rawValue)): \(doc.nodes.count) nodes, \(doc.edges.count) edges -> saved to \(outPath)", false)
                }
                let resp = try client.send(IPCRequest(
                    command: .scanRepo,
                    canvas: canvas,
                    filePath: path,
                    detailLevel: detail,
                    background: args["background"] as? Bool,
                    sourceAgent: "MCP Agent"
                ))
                if resp.ok, let st = resp.status {
                    return ("Scanned repo live into tab \(resp.tabId ?? "") (\(detail.rawValue)): \(st.nodeCount) nodes, \(st.edgeCount) edges.", false)
                }
                return (resp.error ?? "Scan failed", true)

            case "canvas_inspect_ast":
                guard let path = args["path"] as? String else { return ("Missing 'path' parameter", true) }
                let url = URL(fileURLWithPath: path)
                let source = try String(contentsOf: url, encoding: .utf8)
                let ext = url.pathExtension.lowercased()
                let langMap = ["swift": "swift", "ts": "typescript", "tsx": "typescript", "js": "javascript", "jsx": "javascript", "py": "python", "rs": "rust", "go": "go"]
                let lang = (args["language"] as? String) ?? langMap[ext] ?? ext
                let ast = CodeASTExtractor.extract(source: source, language: lang)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try enc.encode(ast)
                return (String(data: data, encoding: .utf8) ?? "{}", false)

            case "canvas_export":
                let format = (args["format"] as? String ?? "svg").lowercased()
                let outPath = args["outPath"] as? String
                let doc = try loadDocument(args: args, canvas: canvas)
                switch format {
                case "svg":
                    let svg = SVGExporter.export(doc)
                    if let outPath { try svg.write(toFile: outPath, atomically: true, encoding: .utf8); return ("Exported SVG to \(outPath)", false) }
                    return (svg, false)
                case "mermaid", "mmd":
                    let mmd = MermaidExporter.export(doc)
                    if let outPath { try mmd.write(toFile: outPath, atomically: true, encoding: .utf8); return ("Exported Mermaid to \(outPath)", false) }
                    return (mmd, false)
                case "jsoncanvas", "canvas":
                    let data = try JSONCanvasExporter.export(doc)
                    if let outPath { try data.write(to: URL(fileURLWithPath: outPath), options: .atomic); return ("Exported JSON Canvas to \(outPath)", false) }
                    return (String(data: data, encoding: .utf8) ?? "{}", false)
                case "png":
                    guard let outPath else { return ("PNG export requires 'outPath'", true) }
                    let data = try PNGExporter.export(doc)
                    try data.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                    return ("Exported 2x Retina PNG to \(outPath)", false)
                default:
                    return ("Unsupported format: \(format)", true)
                }

            case "canvas_open_file":
                guard let path = args["filePath"] as? String else { return ("Missing filePath", true) }
                let bg = args["background"] as? Bool ?? false
                let resp = try client.send(IPCRequest(command: .openFile, filePath: path, background: bg, sourceAgent: "MCP Agent"))
                return (resp.ok ? "Opened \(path) in tab \(resp.tabId ?? "")." : (resp.error ?? "Open failed"), !resp.ok)

            case "canvas_save_file":
                let resp = try client.send(IPCRequest(
                    command: .saveFile,
                    canvas: canvas,
                    filePath: args["filePath"] as? String,
                    sourceAgent: "MCP Agent"
                ))
                return (resp.ok ? "Saved canvas tab \(resp.tabId ?? "") to \(args["filePath"] as? String ?? resp.status?.filePath ?? "disk")." : (resp.error ?? "Save failed"), !resp.ok)

            case "canvas_set_theme":
                let raw = (args["theme"] as? String ?? "toggle").lowercased()
                let parsed = raw == "toggle" ? nil : BlueprintConfig.parseThemeName(raw)
                let resp = try client.send(IPCRequest(command: .setTheme, theme: parsed, sourceAgent: "MCP Agent"))
                return (resp.ok ? "Global theme switched to \(resp.status?.theme.rawValue ?? raw)." : (resp.error ?? "Theme switch failed"), !resp.ok)

            default:
                return ("Unknown tool: \(name)", true)
            }
        } catch {
            return ("Error: \(error.localizedDescription)", true)
        }
    }

    private func loadDocument(args: [String: Any], canvas: String?) throws -> CanvasDocument {
        if let filePath = args["filePath"] as? String, !client.isServerReachable() {
            return try CanvasDocument.load(from: URL(fileURLWithPath: filePath))
        }
        let resp = try client.send(IPCRequest(command: .getDocument, canvas: canvas, sourceAgent: "MCP Agent"))
        if let doc = resp.document { return doc }
        if let filePath = args["filePath"] as? String {
            return try CanvasDocument.load(from: URL(fileURLWithPath: filePath))
        }
        throw IPCClientError.notConnected(resp.error ?? client.socketPath)
    }

    private func applyBatch(_ batch: BatchMutation, canvas: String?, filePath: String?) throws -> (String, Bool) {
        if client.isServerReachable() {
            let resp = try client.send(IPCRequest(command: .applyBatch, canvas: canvas, batch: batch, sourceAgent: batch.sourceAgent))
            if resp.ok, let m = resp.mutation {
                return ("Live canvas updated (tab \(resp.tabId ?? ""), rev \(m.revision)): \(m.nodeCount) nodes, \(m.edgeCount) edges (touched \(m.touchedNodeIds.count)n / \(m.touchedEdgeIds.count)e).", false)
            }
            return (resp.error ?? "Failed to apply batch", true)
        }
        if let filePath {
            let url = URL(fileURLWithPath: filePath)
            let doc = (try? CanvasDocument.load(from: url)) ?? CanvasDocument()
            let engine = GraphEngine(document: doc)
            let m = engine.apply(batch, recordUndo: false)
            try engine.document.save(to: url)
            return ("Updated \(filePath) on disk: \(m.nodeCount) nodes, \(m.edgeCount) edges.", false)
        }
        throw IPCClientError.notConnected(client.socketPath)
    }

    private func decodeBatch(from args: [String: Any]) throws -> BatchMutation {
        let data = try JSONSerialization.data(withJSONObject: args)
        return try JSONDecoder().decode(BatchMutation.self, from: data)
    }

    private func writeJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              var str = String(data: data, encoding: .utf8)
        else { return }
        str.append("\n")
        FileHandle.standardOutput.write(Data(str.utf8))
    }

    // MARK: - MCP Tool Schema Definitions

    private func toolDefinitions() -> [[String: Any]] {
        let canvasParam: [String: Any] = [
            "type": "string",
            "description": "Optional target tab (tab ID, file path, filename, or canvas title). Defaults to the active tab; specifying a background tab updates it without interrupting the user."
        ]

        let nodeProps: [String: Any] = [
            "id": ["type": "string", "description": "Unique stable identifier for this node"],
            "kind": ["type": "string", "enum": NodeKind.allCases.map(\.rawValue), "description": "Semantic node type"],
            "shape": ["type": "string", "enum": NodeShape.allCases.map(\.rawValue)],
            "title": ["type": "string", "description": "Primary monospace heading (also shown below initialState/finalState circles)"],
            "subtitle": ["type": "string", "description": "Secondary metadata line"],
            "body": ["type": "string", "description": "Description, note text, markdown, or code snippet"],
            "language": ["type": "string", "description": "Language for syntax highlighting (swift, typescript, python, rust, go)"],
            "x": ["type": "number", "description": "Optional X coordinate"],
            "y": ["type": "number", "description": "Optional Y coordinate"],
            "width": ["type": "number"],
            "height": ["type": "number"],
            "pin": ["type": "boolean", "description": "Freeze this node's x/y position during auto-layout"],
            "pinned": ["type": "boolean", "description": "Alias for pin"],
            "color": ["type": "string", "enum": SemanticColor.allCases.map(\.rawValue)],
            "parentId": ["type": "string", "description": "Optional ID of a parent module/frame container"],
            "codeRef": [
                "type": "object",
                "properties": [
                    "path": ["type": "string"],
                    "line": ["type": "integer"],
                    "symbol": ["type": "string"]
                ],
                "required": ["path"]
            ]
        ]

        let edgeProps: [String: Any] = [
            "id": ["type": "string"],
            "fromNode": ["type": "string"],
            "toNode": ["type": "string"],
            "fromSide": ["type": "string", "enum": PortSide.allCases.map(\.rawValue), "description": "Optional exit side (e.g. 'right' for diamond yes-branches)"],
            "toSide": ["type": "string", "enum": PortSide.allCases.map(\.rawValue)],
            "label": ["type": "string"],
            "color": ["type": "string", "enum": SemanticColor.allCases.map(\.rawValue)],
            "routing": ["type": "string", "enum": EdgeRouting.allCases.map(\.rawValue)],
            "lineStyle": ["type": "string", "enum": EdgeLineStyle.allCases.map(\.rawValue)],
            "animated": ["type": "boolean", "description": "Enable subtle glowing data-flow pulse along edge"]
        ]

        let layoutSchema: [String: Any] = [
            "type": "object",
            "properties": [
                "algorithm": ["type": "string", "enum": LayoutAlgorithm.allCases.map(\.rawValue), "description": "hierarchical (default), ladder (straight decision column + right branches + left side-inputs), stateMachine, grid, force"],
                "direction": ["type": "string", "enum": ["tb", "lr"]],
                "excludeNodeIds": ["type": "array", "items": ["type": "string"], "description": "Node IDs to leave frozen at their current coordinates"]
            ]
        ]

        return [
            [
                "name": "canvas_list_tabs",
                "description": "List all open canvas tabs in Blueprint (tab ID, title, filePath, node/edge count, isActive, isDirty).",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "canvas_new_tab",
                "description": "Create a new blank canvas tab in Blueprint (optionally in the background without stealing focus).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string"],
                        "filePath": ["type": "string"],
                        "background": ["type": "boolean"]
                    ]
                ]
            ],
            [
                "name": "canvas_get_state",
                "description": "Read a Blueprint canvas state (nodes, edges, modules, code references). Set summaryOnly=true for a compact overview.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "summaryOnly": ["type": "boolean"],
                        "filePath": ["type": "string", "description": "Optional fallback .canvas file if app is not running"]
                    ]
                ]
            ],
            [
                "name": "canvas_replace_diagram",
                "description": "Replace a canvas with a complete declarative diagram (supports per-node pin:true, ladder/hierarchical layout, obstacle-avoiding orthogonal edges) in one atomic frame.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "title": ["type": "string"],
                        "repoRoot": ["type": "string"],
                        "upsertNodes": ["type": "array", "items": ["type": "object", "properties": nodeProps, "required": ["id"]]],
                        "upsertEdges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id", "fromNode", "toNode"]]],
                        "layout": layoutSchema,
                        "filePath": ["type": "string"]
                    ],
                    "required": ["upsertNodes"]
                ]
            ],
            [
                "name": "canvas_apply_batch",
                "description": "Apply an atomic batch of node/edge upserts, deletions, optional auto-layout, highlights, and viewport focus instantaneously.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "title": ["type": "string"],
                        "replaceAll": ["type": "boolean"],
                        "upsertNodes": ["type": "array", "items": ["type": "object", "properties": nodeProps, "required": ["id"]]],
                        "deleteNodeIds": ["type": "array", "items": ["type": "string"]],
                        "upsertEdges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id"]]],
                        "deleteEdgeIds": ["type": "array", "items": ["type": "string"]],
                        "layout": layoutSchema,
                        "focusNodeIds": ["type": "array", "items": ["type": "string"]],
                        "highlightNodeIds": ["type": "array", "items": ["type": "string"]],
                        "fitView": ["type": "boolean"],
                        "filePath": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "canvas_upsert_nodes",
                "description": "Add or update one or more nodes on the active or named canvas tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "nodes": ["type": "array", "items": ["type": "object", "properties": nodeProps, "required": ["id"]]],
                        "autoLayout": ["type": "boolean"],
                        "fitView": ["type": "boolean"],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["nodes"]
                ]
            ],
            [
                "name": "canvas_delete_nodes",
                "description": "Delete nodes (and their incident edges) from the active or named canvas tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["nodeIds"]
                ]
            ],
            [
                "name": "canvas_upsert_edges",
                "description": "Add or update edges between nodes on the active or named canvas tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "edges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id"]]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["edges"]
                ]
            ],
            [
                "name": "canvas_delete_edges",
                "description": "Remove edges from the active or named canvas tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "edgeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["edgeIds"]
                ]
            ],
            [
                "name": "canvas_auto_layout",
                "description": "Run built-in auto-layout (hierarchical, ladder, stateMachine, grid, force) respecting pinned nodes and excludeNodeIds.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "algorithm": ["type": "string", "enum": LayoutAlgorithm.allCases.map(\.rawValue)],
                        "direction": ["type": "string", "enum": ["tb", "lr"]],
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "excludeNodeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "canvas_focus_viewport",
                "description": "Smoothly pan and zoom the canvas to spotlight specific nodes (or fitAll=true).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "fitAll": ["type": "boolean"],
                        "highlight": ["type": "boolean"]
                    ]
                ]
            ],
            [
                "name": "canvas_highlight",
                "description": "Highlight specific nodes and edges with a glowing blueprint pulse (pass empty arrays to clear).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "edgeIds": ["type": "array", "items": ["type": "string"]]
                    ]
                ]
            ],
            [
                "name": "canvas_scan_repo",
                "description": "Scan a local code repository using deep AST extraction and open the generated blueprint (top-to-bottom layout) in a tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "path": ["type": "string", "description": "Absolute path to the repository directory"],
                        "detailLevel": ["type": "string", "enum": ["files", "symbols"]],
                        "outFile": ["type": "string"],
                        "background": ["type": "boolean"]
                    ],
                    "required": ["path"]
                ]
            ],
            [
                "name": "canvas_inspect_ast",
                "description": "Extract structured AST symbols (classes, structs, enums, actors, protocols, interfaces, traits, functions, nested methods, line ranges, supertypes, imports, type references) from any Swift, TypeScript/JS, Python, Rust, or Go source file.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string"],
                        "language": ["type": "string"]
                    ],
                    "required": ["path"]
                ]
            ],
            [
                "name": "canvas_export",
                "description": "Export the active or named canvas tab to SVG, PNG (2x Retina), Mermaid, or strict JSON Canvas 1.0.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "format": ["type": "string", "enum": ["svg", "png", "mermaid", "jsoncanvas"]],
                        "outPath": ["type": "string"],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["format"]
                ]
            ],
            [
                "name": "canvas_open_file",
                "description": "Open a .canvas file in a new Blueprint tab (or focus it if already open). Set background=true to open without changing the user's active tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "filePath": ["type": "string"],
                        "background": ["type": "boolean"]
                    ],
                    "required": ["filePath"]
                ]
            ],
            [
                "name": "canvas_save_file",
                "description": "Save the active or named canvas tab directly to disk.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "canvas": canvasParam,
                        "filePath": ["type": "string", "description": "Optional destination path (defaults to the tab's bound file)"]
                    ]
                ]
            ],
            [
                "name": "canvas_set_theme",
                "description": "Switch Blueprint's global color scheme ('dark', 'light', or 'toggle') across the entire app window and all open tabs.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "theme": ["type": "string", "enum": ["dark", "light", "toggle"]]
                    ]
                ]
            ]
        ]
    }
}
