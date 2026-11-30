import Foundation
import BlueprintCore

enum CLICommands {
    static func run(args: [String]) -> Int32 {
        guard let cmd = args.first else {
            printUsage()
            return 0
        }
        let rest = Array(args.dropFirst())
        let client = IPCClient()
        let canvasTarget = flagValue("--canvas", in: rest)

        do {
            switch cmd {
            case "help", "-h", "--help":
                printUsage()
                return 0

            case "mcp":
                MCPServer().run()
                return 0

            case "status", "tabs":
                let resp = try client.send(IPCRequest(command: .getStatus, sourceAgent: "CLI"))
                guard resp.ok, let st = resp.status else {
                    fputs("Error: \(resp.error ?? "Not running")\n", stderr)
                    return 1
                }
                if cmd == "tabs", let tabs = st.tabs {
                    let out = try JSONEncoder.pretty.encode(tabs)
                    print(String(data: out, encoding: .utf8) ?? "[]")
                    return 0
                }
                let out = try JSONEncoder.pretty.encode(st)
                print(String(data: out, encoding: .utf8) ?? "{}")
                return 0

            case "new-tab":
                let title = flagValue("--title", in: rest)
                let bg = rest.contains("--background")
                let resp = try client.send(IPCRequest(command: .newTab, title: title, background: bg, sourceAgent: "CLI"))
                if resp.ok {
                    print("Created tab \(resp.tabId ?? "").")
                    return 0
                }
                fputs("Error: \(resp.error ?? "Failed to create tab")\n", stderr)
                return 1

            case "switch-tab":
                guard let target = rest.first(where: { !$0.hasPrefix("-") }) ?? canvasTarget else {
                    fputs("Usage: blueprint switch-tab <tabId|filePath|title>\n", stderr)
                    return 1
                }
                let resp = try client.send(IPCRequest(command: .switchTab, canvas: target, sourceAgent: "CLI"))
                if resp.ok { print("Switched to tab \(resp.tabId ?? target)."); return 0 }
                fputs("Error: \(resp.error ?? "Switch failed")\n", stderr)
                return 1

            case "close-tab":
                let target = rest.first(where: { !$0.hasPrefix("-") }) ?? canvasTarget
                let resp = try client.send(IPCRequest(command: .closeTab, canvas: target, sourceAgent: "CLI"))
                if resp.ok { print("Closed tab \(resp.tabId ?? "")."); return 0 }
                fputs("Error: \(resp.error ?? "Close failed")\n", stderr)
                return 1

            case "get":
                let file = flagValue("--file", in: rest)
                let doc: CanvasDocument
                if let file {
                    doc = try CanvasDocument.load(from: URL(fileURLWithPath: file))
                } else {
                    let resp = try client.send(IPCRequest(command: .getDocument, canvas: canvasTarget, sourceAgent: "CLI"))
                    guard let d = resp.document else { throw IPCClientError.invalidResponse(resp.error ?? "No document") }
                    doc = d
                }
                let data = try doc.encodePretty()
                print(String(data: data, encoding: .utf8) ?? "{}")
                return 0

            case "save":
                let pathArg = rest.first(where: { !$0.hasPrefix("-") }) ?? flagValue("--file", in: rest)
                let absPath = pathArg.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
                let resp = try client.send(IPCRequest(command: .saveFile, canvas: canvasTarget, filePath: absPath, sourceAgent: "CLI"))
                if resp.ok {
                    print("Saved \(absPath ?? resp.status?.filePath ?? "active canvas").")
                    return 0
                }
                fputs("Error: \(resp.error ?? "Save failed")\n", stderr)
                return 1

            case "add-node":
                let id = flagValue("--id", in: rest) ?? "n-\(UUID().uuidString.prefix(6).lowercased())"
                let title = flagValue("--title", in: rest) ?? id
                let kind = flagValue("--kind", in: rest).flatMap(NodeKind.init(rawValue:)) ?? .service
                let subtitle = flagValue("--subtitle", in: rest)
                let body = flagValue("--body", in: rest)
                let color = flagValue("--color", in: rest).flatMap(SemanticColor.init(rawValue:))
                let parentId = flagValue("--parent", in: rest)
                let codePath = flagValue("--code-ref", in: rest)
                let codeLine = flagValue("--line", in: rest).flatMap(Int.init)
                let x = flagValue("--x", in: rest).flatMap(Double.init)
                let y = flagValue("--y", in: rest).flatMap(Double.init)
                let pinned = rest.contains("--pin") || rest.contains("--pinned")
                let file = flagValue("--file", in: rest)

                let patch = NodePatch(
                    id: id,
                    kind: kind,
                    title: title,
                    subtitle: subtitle,
                    body: body,
                    x: x,
                    y: y,
                    color: color,
                    codeRef: codePath.map { CodeReference(path: $0, line: codeLine) },
                    parentId: parentId,
                    pinned: pinned ? true : nil
                )
                return try applyMutation(
                    BatchMutation(upsertNodes: [patch], sourceAgent: "CLI"),
                    canvas: canvasTarget,
                    file: file,
                    client: client
                )

            case "add-edge":
                guard let from = flagValue("--from", in: rest), let to = flagValue("--to", in: rest) else {
                    fputs("Usage: blueprint add-edge --from <nodeId> --to <nodeId> [--label <text>] [--from-side right] [--routing orthogonal|bezier|straight] [--animated]\n", stderr)
                    return 1
                }
                let id = flagValue("--id", in: rest) ?? "e-\(UUID().uuidString.prefix(6).lowercased())"
                let label = flagValue("--label", in: rest)
                let fromSide = flagValue("--from-side", in: rest).flatMap(PortSide.init(rawValue:)) ?? .auto
                let toSide = flagValue("--to-side", in: rest).flatMap(PortSide.init(rawValue:)) ?? .auto
                let routing = flagValue("--routing", in: rest).flatMap(EdgeRouting.init(rawValue:)) ?? .orthogonal
                let style = flagValue("--style", in: rest).flatMap(EdgeLineStyle.init(rawValue:)) ?? .solid
                let color = flagValue("--color", in: rest).flatMap(SemanticColor.init(rawValue:))
                let animated = rest.contains("--animated")
                let file = flagValue("--file", in: rest)

                let patch = EdgePatch(
                    id: id,
                    fromNode: from,
                    toNode: to,
                    fromSide: fromSide,
                    toSide: toSide,
                    label: label,
                    color: color,
                    routing: routing,
                    lineStyle: style,
                    animated: animated
                )
                return try applyMutation(
                    BatchMutation(upsertEdges: [patch], sourceAgent: "CLI"),
                    canvas: canvasTarget,
                    file: file,
                    client: client
                )

            case "batch":
                let jsonData: Data
                if let patchFile = flagValue("--patch", in: rest) {
                    jsonData = try Data(contentsOf: URL(fileURLWithPath: patchFile))
                } else {
                    jsonData = FileHandle.standardInput.readDataToEndOfFile()
                }
                var batch = try JSONDecoder().decode(BatchMutation.self, from: jsonData)
                if batch.sourceAgent == nil { batch.sourceAgent = "CLI Batch" }
                return try applyMutation(batch, canvas: canvasTarget, file: flagValue("--file", in: rest), client: client)

            case "layout":
                let algo = flagValue("--algorithm", in: rest).flatMap(LayoutAlgorithm.init(rawValue:)) ?? .hierarchical
                let dir = flagValue("--direction", in: rest).flatMap(LayoutDirection.init(rawValue:)) ?? .topToBottom
                let exclude = flagValue("--exclude", in: rest)?.split(separator: ",").map(String.init)
                let opts = LayoutOptions(algorithm: algo, direction: dir, excludeNodeIds: exclude)
                if let file = flagValue("--file", in: rest) {
                    let url = URL(fileURLWithPath: file)
                    var doc = try CanvasDocument.load(from: url)
                    LayoutEngine.apply(to: &doc, options: opts)
                    try doc.save(to: url)
                    print("Applied \(algo.rawValue) (\(dir.rawValue)) layout to \(file)")
                    return 0
                }
                let resp = try client.send(IPCRequest(command: .autoLayout, canvas: canvasTarget, layout: opts, sourceAgent: "CLI"))
                if resp.ok { print("Applied \(algo.rawValue) (\(dir.rawValue)) layout live."); return 0 }
                fputs("Error: \(resp.error ?? "Layout failed")\n", stderr)
                return 1

            case "focus":
                let ids = positionalArgs(in: rest)
                let resp = try client.send(IPCRequest(
                    command: .focusNodes,
                    canvas: canvasTarget,
                    nodeIds: ids.isEmpty ? nil : ids,
                    fitView: ids.isEmpty,
                    sourceAgent: "CLI"
                ))
                if resp.ok { print("Focused viewport."); return 0 }
                fputs("Error: \(resp.error ?? "Focus failed")\n", stderr)
                return 1

            case "highlight":
                let ids = positionalArgs(in: rest)
                let resp = try client.send(IPCRequest(command: .highlight, canvas: canvasTarget, nodeIds: ids, sourceAgent: "CLI"))
                if resp.ok { print("Highlighted \(ids.count) node(s)."); return 0 }
                fputs("Error: \(resp.error ?? "Highlight failed")\n", stderr)
                return 1

            case "scan-repo":
                let repoPath = positionalArgs(in: rest).first ?? FileManager.default.currentDirectoryPath
                let absRepo = URL(fileURLWithPath: repoPath).standardizedFileURL
                let outFile = flagValue("--out", in: rest)
                let detail = flagValue("--detail", in: rest).flatMap(RepoDetailLevel.init(rawValue:)) ?? .files
                let scanOpts = RepoScanOptions(detailLevel: detail, direction: .topToBottom)

                let doc = try RepoAnalyzer.scan(directory: absRepo, options: scanOpts)
                if let outFile {
                    let outURL = URL(fileURLWithPath: outFile).standardizedFileURL
                    try doc.save(to: outURL)
                    print("Scanned \(absRepo.lastPathComponent) (\(detail.rawValue)): \(doc.nodes.count) nodes, \(doc.edges.count) edges -> \(outURL.path)")
                    if client.isServerReachable() {
                        _ = try? client.send(IPCRequest(command: .openFile, filePath: outURL.path, sourceAgent: "CLI"))
                    }
                    return 0
                }

                if client.isServerReachable() {
                    let resp = try client.send(IPCRequest(command: .scanRepo, canvas: canvasTarget, filePath: absRepo.path, detailLevel: detail, sourceAgent: "CLI"))
                    if resp.ok, let st = resp.status {
                        print("Streamed \(absRepo.lastPathComponent) (\(detail.rawValue)) live into Blueprint: \(st.nodeCount) nodes, \(st.edgeCount) edges.")
                        return 0
                    }
                }
                let data = try doc.encodePretty()
                print(String(data: data, encoding: .utf8) ?? "{}")
                return 0

            case "inspect-ast":
                guard let filePath = positionalArgs(in: rest).first else {
                    fputs("Usage: blueprint inspect-ast <source-file>\n", stderr)
                    return 1
                }
                let url = URL(fileURLWithPath: filePath).standardizedFileURL
                let source = try String(contentsOf: url, encoding: .utf8)
                let ext = url.pathExtension.lowercased()
                let langMap = ["swift": "swift", "ts": "typescript", "tsx": "typescript", "js": "javascript", "jsx": "javascript", "py": "python", "rs": "rust", "go": "go"]
                let lang = flagValue("--lang", in: rest) ?? langMap[ext] ?? ext
                let ast = CodeASTExtractor.extract(source: source, language: lang)
                let out = try JSONEncoder.pretty.encode(ast)
                print(String(data: out, encoding: .utf8) ?? "{}")
                return 0

            case "export":
                guard let format = positionalArgs(in: rest).first?.lowercased() else {
                    fputs("Usage: blueprint export <svg|png|mermaid|jsoncanvas> [--out <path>] [--canvas <tab>] [--file <in.canvas>]\n", stderr)
                    return 1
                }
                let outPath = flagValue("--out", in: rest)
                let inFile = flagValue("--file", in: rest)
                let doc: CanvasDocument
                if let inFile {
                    doc = try CanvasDocument.load(from: URL(fileURLWithPath: inFile))
                } else {
                    let resp = try client.send(IPCRequest(command: .getDocument, canvas: canvasTarget, sourceAgent: "CLI"))
                    guard let d = resp.document else { throw IPCClientError.invalidResponse(resp.error ?? "No active document") }
                    doc = d
                }

                switch format {
                case "svg":
                    let svg = SVGExporter.export(doc)
                    if let outPath { try svg.write(toFile: outPath, atomically: true, encoding: .utf8); print("Wrote \(outPath)") }
                    else { print(svg) }
                case "mermaid", "mmd":
                    let mmd = MermaidExporter.export(doc)
                    if let outPath { try mmd.write(toFile: outPath, atomically: true, encoding: .utf8); print("Wrote \(outPath)") }
                    else { print(mmd) }
                case "jsoncanvas", "canvas":
                    let data = try JSONCanvasExporter.export(doc)
                    if let outPath { try data.write(to: URL(fileURLWithPath: outPath), options: .atomic); print("Wrote \(outPath)") }
                    else { print(String(data: data, encoding: .utf8) ?? "{}") }
                case "png":
                    guard let outPath else { fputs("PNG export requires --out <path>\n", stderr); return 1 }
                    let data = try PNGExporter.export(doc)
                    try data.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                    print("Wrote 2x Retina PNG to \(outPath)")
                default:
                    fputs("Unsupported export format: \(format)\n", stderr)
                    return 1
                }
                return 0

            case "theme":
                let modeArg = positionalArgs(in: rest).first?.lowercased() ?? "toggle"
                let resolved: ThemeMode?
                if modeArg == "toggle" {
                    resolved = nil
                } else if let parsed = BlueprintConfig.parseThemeName(modeArg) {
                    resolved = parsed
                } else {
                    fputs("Usage: blueprint theme <dark|light|toggle>\n", stderr)
                    return 1
                }
                let resp = try client.send(IPCRequest(command: .setTheme, theme: resolved, sourceAgent: "CLI"))
                if resp.ok {
                    print("Theme set to \(resp.status?.theme.rawValue ?? modeArg).")
                    return 0
                }
                fputs("Error: \(resp.error ?? "Failed to set theme")\n", stderr)
                return 1

            case "open":
                let filePath = positionalArgs(in: rest).first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
                let bg = rest.contains("--background")
                if client.isServerReachable() {
                    if let filePath {
                        let resp = try client.send(IPCRequest(command: .openFile, filePath: filePath, background: bg, sourceAgent: "CLI"))
                        if resp.ok { print("Opened \(filePath) in tab \(resp.tabId ?? "")."); return 0 }
                        fputs("Error: \(resp.error ?? "Open failed")\n", stderr)
                        return 1
                    }
                    print("Blueprint is already running.")
                    return 0
                }

                let candidateApps = [
                    "/Applications/Blueprint.app",
                    "\(FileManager.default.homeDirectoryForCurrentUser.path)/Applications/Blueprint.app",
                    "\(FileManager.default.currentDirectoryPath)/dist/Blueprint.app"
                ]
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                if let appPath = candidateApps.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                    var launchArgs = [appPath]
                    if let filePath { launchArgs.append(contentsOf: ["--args", filePath]) }
                    proc.arguments = launchArgs
                } else {
                    var launchArgs = ["-a", "Blueprint"]
                    if let filePath { launchArgs.append(contentsOf: ["--args", filePath]) }
                    proc.arguments = launchArgs
                }
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    print(filePath.map { "Launched Blueprint with \($0)." } ?? "Launched Blueprint.")
                    return 0
                }
                fputs("Could not find Blueprint.app. Build or install it first.\n", stderr)
                return 1

            default:
                fputs("Unknown command: \(cmd)\n", stderr)
                printUsage()
                return 1
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func applyMutation(_ batch: BatchMutation, canvas: String?, file: String?, client: IPCClient) throws -> Int32 {
        if let file {
            let url = URL(fileURLWithPath: file)
            let doc = (try? CanvasDocument.load(from: url)) ?? CanvasDocument()
            let engine = GraphEngine(document: doc)
            let res = engine.apply(batch, recordUndo: false)
            try engine.document.save(to: url)
            print("Updated \(file): \(res.nodeCount) nodes, \(res.edgeCount) edges.")
            return 0
        }
        let resp = try client.send(IPCRequest(command: .applyBatch, canvas: canvas, batch: batch, sourceAgent: batch.sourceAgent))
        guard resp.ok, let res = resp.mutation else {
            fputs("Error: \(resp.error ?? "Mutation failed")\n", stderr)
            return 1
        }
        let out = try JSONEncoder.pretty.encode(res)
        print(String(data: out, encoding: .utf8) ?? "{}")
        return 0
    }

    private static let valueFlags: Set<String> = [
        "--canvas", "--file", "--id", "--title", "--kind", "--subtitle", "--body", "--color",
        "--parent", "--code-ref", "--line", "--x", "--y", "--from", "--to", "--from-side",
        "--to-side", "--label", "--routing", "--style", "--patch", "--algorithm", "--direction",
        "--exclude", "--out", "--detail", "--lang"
    ]

    private static func flagValue(_ name: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func positionalArgs(in args: [String]) -> [String] {
        var result: [String] = []
        var i = 0
        while i < args.count {
            let a = args[i]
            if valueFlags.contains(a) {
                i += 2
                continue
            }
            if a.hasPrefix("-") {
                i += 1
                continue
            }
            result.append(a)
            i += 1
        }
        return result
    }

    private static func printUsage() {
        print("""
        blueprint — Native macOS 120Hz Architectural Canvas CLI & MCP Server

        USAGE:
          blueprint mcp                          Start MCP JSON-RPC 2.0 stdio server for coding agents
          blueprint status                       Inspect live Blueprint.app connection & all open tabs
          blueprint tabs                         List all open canvas tabs as JSON
          blueprint new-tab [--title <t>] [--background]
          blueprint switch-tab <tabId|path|title>
          blueprint close-tab [tabId|path|title]
          blueprint open [file.canvas] [--background]   Open file in a new tab (or focus existing tab)
          blueprint save [file.canvas] [--canvas <tab>] Save active or named canvas tab to disk
          blueprint get [--canvas <tab>] [--file <path>]
          blueprint add-node --title <t> [--id <id>] [--kind ...] [--pin] [--canvas <tab>]
          blueprint add-edge --from <id> --to <id> [--label <text>] [--from-side right] [--animated] [--canvas <tab>]
          blueprint batch [--patch <file.json>] [--canvas <tab>]
          blueprint layout [--algorithm hierarchical|ladder|stateMachine|grid|force] [--direction tb|lr] [--exclude id1,id2] [--canvas <tab>]
          blueprint focus [nodeId ...] [--canvas <tab>]
          blueprint highlight [nodeId ...] [--canvas <tab>]
          blueprint theme <dark|light|toggle>    Switch global app theme across all open tabs
          blueprint scan-repo [dir] [--detail files|symbols] [--out f]
          blueprint inspect-ast <file>
          blueprint export <svg|png|mermaid|jsoncanvas> [--out <path>] [--canvas <tab>] [--file <in.canvas>]
        """)
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
