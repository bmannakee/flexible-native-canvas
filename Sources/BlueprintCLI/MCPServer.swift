import Foundation
import BlueprintCore

/// Full Model Context Protocol (MCP) stdio JSON-RPC 2.0 server (`blueprint mcp`).
/// Lets coding agents inspect, build, mutate, auto-layout, focus, highlight, scan repos,
/// and export live diagrams in the running Blueprint macOS app instantaneously.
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

            // Notifications (no id) require no response
            if id == nil {
                continue
            }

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
                        "version": "1.0.0"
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
        do {
            switch name {
            case "canvas_get_state":
                let doc = try loadDocument(args: args)
                let summaryOnly = args["summaryOnly"] as? Bool ?? false
                if summaryOnly {
                    let lines = doc.nodes.map { n in
                        let ref = n.codeRef.map { " [\($0.displayBadge)]" } ?? ""
                        let parent = n.parentId.map { " (in \($0))" } ?? ""
                        return "- \(n.id) [\(n.kind.rawValue)] \"\(n.title)\"\(ref)\(parent)"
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
                return try applyBatch(batch, filePath: args["filePath"] as? String)

            case "canvas_upsert_nodes":
                guard let rawNodes = args["nodes"] else {
                    return ("Missing 'nodes' array", true)
                }
                let nodeData = try JSONSerialization.data(withJSONObject: rawNodes)
                let patches = try JSONDecoder().decode([NodePatch].self, from: nodeData)
                let autoLayout = args["autoLayout"] as? Bool ?? false
                let batch = BatchMutation(
                    upsertNodes: patches,
                    layout: autoLayout ? LayoutOptions() : nil,
                    fitView: args["fitView"] as? Bool,
                    sourceAgent: "MCP Agent"
                )
                return try applyBatch(batch, filePath: args["filePath"] as? String)

            case "canvas_delete_nodes":
                let ids = args["nodeIds"] as? [String] ?? []
                let batch = BatchMutation(deleteNodeIds: ids, sourceAgent: "MCP Agent")
                return try applyBatch(batch, filePath: args["filePath"] as? String)

            case "canvas_upsert_edges":
                guard let rawEdges = args["edges"] else {
                    return ("Missing 'edges' array", true)
                }
                let edgeData = try JSONSerialization.data(withJSONObject: rawEdges)
                let patches = try JSONDecoder().decode([EdgePatch].self, from: edgeData)
                let batch = BatchMutation(upsertEdges: patches, sourceAgent: "MCP Agent")
                return try applyBatch(batch, filePath: args["filePath"] as? String)

            case "canvas_delete_edges":
                let ids = args["edgeIds"] as? [String] ?? []
                let batch = BatchMutation(deleteEdgeIds: ids, sourceAgent: "MCP Agent")
                return try applyBatch(batch, filePath: args["filePath"] as? String)

            case "canvas_auto_layout":
                let algoStr = args["algorithm"] as? String ?? "hierarchical"
                let dirStr = args["direction"] as? String ?? "tb"
                let opts = LayoutOptions(
                    algorithm: LayoutAlgorithm(rawValue: algoStr) ?? .hierarchical,
                    direction: LayoutDirection(rawValue: dirStr) ?? .topToBottom,
                    nodeIds: args["nodeIds"] as? [String]
                )
                if let filePath = args["filePath"] as? String, !client.isServerReachable() {
                    let url = URL(fileURLWithPath: filePath)
                    var doc = try CanvasDocument.load(from: url)
                    LayoutEngine.apply(to: &doc, options: opts)
                    try doc.save(to: url)
                    return ("Applied \(opts.algorithm.rawValue) layout to \(filePath)", false)
                }
                let resp = try client.send(IPCRequest(command: .autoLayout, layout: opts, sourceAgent: "MCP Agent"))
                return (resp.ok ? "Applied \(opts.algorithm.rawValue) (\(opts.direction.rawValue)) layout live." : (resp.error ?? "Layout failed"), !resp.ok)

            case "canvas_focus_viewport":
                let ids = args["nodeIds"] as? [String]
                let fitAll = args["fitAll"] as? Bool ?? (ids == nil || ids?.isEmpty == true)
                let resp = try client.send(IPCRequest(
                    command: .focusNodes,
                    nodeIds: ids,
                    fitView: fitAll,
                    sourceAgent: "MCP Agent"
                ))
                if let hl = ids, !hl.isEmpty, (args["highlight"] as? Bool ?? true) {
                    _ = try? client.send(IPCRequest(command: .highlight, nodeIds: hl, sourceAgent: "MCP Agent"))
                }
                return (resp.ok ? "Viewport focused." : (resp.error ?? "Focus failed"), !resp.ok)

            case "canvas_highlight":
                let nIds = args["nodeIds"] as? [String] ?? []
                let eIds = args["edgeIds"] as? [String] ?? []
                let resp = try client.send(IPCRequest(
                    command: .highlight,
                    nodeIds: nIds,
                    edgeIds: eIds,
                    sourceAgent: "MCP Agent"
                ))
                return (resp.ok ? "Highlighted \(nIds.count) nodes, \(eIds.count) edges." : (resp.error ?? "Failed"), !resp.ok)

            case "canvas_scan_repo":
                guard let path = args["path"] as? String else {
                    return ("Missing 'path' parameter", true)
                }
                let detail = (args["detailLevel"] as? String).flatMap(RepoDetailLevel.init(rawValue:)) ?? .files
                let scanOpts = RepoScanOptions(detailLevel: detail, direction: .topToBottom)
                if let outPath = args["outFile"] as? String {
                    let doc = try RepoAnalyzer.scan(directory: URL(fileURLWithPath: path), options: scanOpts)
                    try doc.save(to: URL(fileURLWithPath: outPath))
                    if client.isServerReachable() {
                        _ = try? client.send(IPCRequest(command: .openFile, filePath: outPath, sourceAgent: "MCP Agent"))
                    }
                    return ("Scanned repo \(path) (\(detail.rawValue)): \(doc.nodes.count) nodes, \(doc.edges.count) edges -> saved to \(outPath)", false)
                }
                let resp = try client.send(IPCRequest(command: .scanRepo, filePath: path, detailLevel: detail, sourceAgent: "MCP Agent"))
                if resp.ok, let st = resp.status {
                    return ("Scanned repo live into canvas (\(detail.rawValue)): \(st.nodeCount) nodes, \(st.edgeCount) edges.", false)
                }
                return (resp.error ?? "Scan failed", true)

            case "canvas_inspect_ast":
                guard let path = args["path"] as? String else {
                    return ("Missing 'path' parameter", true)
                }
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
                let doc = try loadDocument(args: args)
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
                let resp = try client.send(IPCRequest(command: .openFile, filePath: path, sourceAgent: "MCP Agent"))
                return (resp.ok ? "Opened \(path) in Blueprint app." : (resp.error ?? "Open failed"), !resp.ok)

            default:
                return ("Unknown tool: \(name)", true)
            }
        } catch {
            return ("Error: \(error.localizedDescription)", true)
        }
    }

    private func loadDocument(args: [String: Any]) throws -> CanvasDocument {
        if let filePath = args["filePath"] as? String, !client.isServerReachable() {
            return try CanvasDocument.load(from: URL(fileURLWithPath: filePath))
        }
        let resp = try client.send(IPCRequest(command: .getDocument, sourceAgent: "MCP Agent"))
        if let doc = resp.document { return doc }
        if let filePath = args["filePath"] as? String {
            return try CanvasDocument.load(from: URL(fileURLWithPath: filePath))
        }
        throw IPCClientError.notConnected(client.socketPath)
    }

    private func applyBatch(_ batch: BatchMutation, filePath: String?) throws -> (String, Bool) {
        if client.isServerReachable() {
            let resp = try client.send(IPCRequest(command: .applyBatch, batch: batch, sourceAgent: batch.sourceAgent))
            if resp.ok, let m = resp.mutation {
                return ("Live canvas updated (rev \(m.revision)): \(m.nodeCount) nodes, \(m.edgeCount) edges (touched \(m.touchedNodeIds.count)n / \(m.touchedEdgeIds.count)e).", false)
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
        let nodeProps: [String: Any] = [
            "id": ["type": "string", "description": "Unique stable identifier for this node"],
            "kind": ["type": "string", "enum": NodeKind.allCases.map(\.rawValue), "description": "Semantic node type"],
            "shape": ["type": "string", "enum": NodeShape.allCases.map(\.rawValue)],
            "title": ["type": "string", "description": "Primary monospace heading"],
            "subtitle": ["type": "string", "description": "Secondary metadata line"],
            "body": ["type": "string", "description": "Description, markdown, or code snippet"],
            "language": ["type": "string", "description": "Language for syntax highlighting (swift, typescript, python, rust, go)"],
            "x": ["type": "number", "description": "Optional X coordinate (omit when using auto-layout)"],
            "y": ["type": "number", "description": "Optional Y coordinate (omit when using auto-layout)"],
            "width": ["type": "number"],
            "height": ["type": "number"],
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
            "label": ["type": "string"],
            "color": ["type": "string", "enum": SemanticColor.allCases.map(\.rawValue)],
            "routing": ["type": "string", "enum": EdgeRouting.allCases.map(\.rawValue)],
            "lineStyle": ["type": "string", "enum": EdgeLineStyle.allCases.map(\.rawValue)],
            "animated": ["type": "boolean", "description": "Enable subtle glowing data-flow pulse along edge"]
        ]

        return [
            [
                "name": "canvas_get_state",
                "description": "Read the current Blueprint canvas state (nodes, edges, modules, code references). Set summaryOnly=true for a compact overview.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "summaryOnly": ["type": "boolean"],
                        "filePath": ["type": "string", "description": "Optional fallback .canvas file if app is not running"]
                    ]
                ]
            ],
            [
                "name": "canvas_replace_diagram",
                "description": "Replace the live canvas with a complete declarative diagram (modules, services, code cards, state machines, edges) and automatically lay it out and fit the viewport in a single instant frame. Coordinates are completely optional!",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string"],
                        "repoRoot": ["type": "string"],
                        "upsertNodes": ["type": "array", "items": ["type": "object", "properties": nodeProps, "required": ["id"]]],
                        "upsertEdges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id", "fromNode", "toNode"]]],
                        "layout": [
                            "type": "object",
                            "properties": [
                                "algorithm": ["type": "string", "enum": LayoutAlgorithm.allCases.map(\.rawValue)],
                                "direction": ["type": "string", "enum": ["lr", "tb"]]
                            ]
                        ],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["upsertNodes"]
                ]
            ],
            [
                "name": "canvas_apply_batch",
                "description": "Apply an atomic batch of node/edge upserts, deletions, optional auto-layout, highlights, and viewport focus to the live canvas instantaneously.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string"],
                        "replaceAll": ["type": "boolean"],
                        "upsertNodes": ["type": "array", "items": ["type": "object", "properties": nodeProps, "required": ["id"]]],
                        "deleteNodeIds": ["type": "array", "items": ["type": "string"]],
                        "upsertEdges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id"]]],
                        "deleteEdgeIds": ["type": "array", "items": ["type": "string"]],
                        "layout": [
                            "type": "object",
                            "properties": [
                                "algorithm": ["type": "string", "enum": LayoutAlgorithm.allCases.map(\.rawValue)],
                                "direction": ["type": "string", "enum": ["lr", "tb"]]
                            ]
                        ],
                        "focusNodeIds": ["type": "array", "items": ["type": "string"]],
                        "highlightNodeIds": ["type": "array", "items": ["type": "string"]],
                        "fitView": ["type": "boolean"],
                        "filePath": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "canvas_upsert_nodes",
                "description": "Add or update one or more nodes on the live canvas.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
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
                "description": "Delete nodes (and their incident edges) from the live canvas.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["nodeIds"]
                ]
            ],
            [
                "name": "canvas_upsert_edges",
                "description": "Add or update edges between nodes on the live canvas.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "edges": ["type": "array", "items": ["type": "object", "properties": edgeProps, "required": ["id"]]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["edges"]
                ]
            ],
            [
                "name": "canvas_delete_edges",
                "description": "Remove edges from the live canvas.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "edgeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["edgeIds"]
                ]
            ],
            [
                "name": "canvas_auto_layout",
                "description": "Run built-in auto-layout (hierarchical, stateMachine, grid, force) live with smooth spring animation.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "algorithm": ["type": "string", "enum": LayoutAlgorithm.allCases.map(\.rawValue)],
                        "direction": ["type": "string", "enum": ["lr", "tb"]],
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "filePath": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "canvas_focus_viewport",
                "description": "Smoothly pan and zoom the user's canvas to spotlight specific nodes (or fitAll=true).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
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
                        "nodeIds": ["type": "array", "items": ["type": "string"]],
                        "edgeIds": ["type": "array", "items": ["type": "string"]]
                    ]
                ]
            ],
            [
                "name": "canvas_scan_repo",
                "description": "Scan a local code repository using deep AST extraction and populate the live Blueprint canvas (top-to-bottom hierarchical layout) with module containers, file or symbol nodes, clickable file:line codeRefs, and conformance/usage/import edges.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute path to the repository directory"],
                        "detailLevel": ["type": "string", "enum": ["files", "symbols"], "description": "'files' (default) shows files with AST outlines; 'symbols' promotes classes/structs/protocols/interfaces to first-class nodes"],
                        "outFile": ["type": "string", "description": "Optional .canvas path to save the generated diagram"]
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
                        "path": ["type": "string", "description": "Path to the source file"],
                        "language": ["type": "string", "description": "Optional language override (swift, typescript, javascript, python, rust, go)"]
                    ],
                    "required": ["path"]
                ]
            ],
            [
                "name": "canvas_export",
                "description": "Export the active canvas to SVG, PNG (2x Retina), Mermaid, or strict JSON Canvas 1.0.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "format": ["type": "string", "enum": ["svg", "png", "mermaid", "jsoncanvas"]],
                        "outPath": ["type": "string", "description": "Destination file path (required for png)"],
                        "filePath": ["type": "string"]
                    ],
                    "required": ["format"]
                ]
            ],
            [
                "name": "canvas_open_file",
                "description": "Open a .canvas or .blueprint.json file in the running Blueprint app.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "filePath": ["type": "string"]
                    ],
                    "required": ["filePath"]
                ]
            ]
        ]
    }
}
