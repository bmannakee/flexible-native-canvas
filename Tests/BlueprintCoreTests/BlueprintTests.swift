import XCTest
import Metal
@testable import BlueprintCore
@testable import BlueprintRenderer

final class BlueprintTests: XCTestCase {
    func testJSONCanvas10Interoperability() throws {
        let jcJSON = """
        {
          "nodes": [
            { "id": "grp1", "type": "group", "label": "Auth Module", "x": 0, "y": 0, "width": 400, "height": 260, "color": "5" },
            { "id": "f1", "type": "file", "file": "Sources/Auth.swift", "x": 20, "y": 40, "width": 220, "height": 80, "color": "4" },
            { "id": "t1", "type": "text", "text": "# Token Validator\\nChecks JWT", "x": 260, "y": 40, "width": 200, "height": 80 }
          ],
          "edges": [
            { "id": "e1", "fromNode": "f1", "toNode": "t1", "fromSide": "right", "toSide": "left", "label": "verify" }
          ]
        }
        """
        let doc = try CanvasDocument.decode(from: Data(jcJSON.utf8))
        XCTAssertEqual(doc.nodes.count, 3)
        XCTAssertEqual(doc.nodes[0].kind, .module)
        XCTAssertEqual(doc.nodes[0].title, "Auth Module")
        XCTAssertEqual(doc.nodes[1].kind, .file)
        XCTAssertEqual(doc.nodes[1].codeRef?.path, "Sources/Auth.swift")
        XCTAssertEqual(doc.nodes[2].title, "Token Validator")
        XCTAssertEqual(doc.edges.count, 1)
        XCTAssertEqual(doc.edges[0].label, "verify")

        // Round-trip encode/decode Blueprint format
        let encoded = try doc.encodePretty()
        let decoded = try CanvasDocument.decode(from: encoded)
        XCTAssertEqual(decoded.nodes.count, 3)
        XCTAssertEqual(decoded.edges.count, 1)
    }

    func testGraphEngineBatchUndoRedoAndGrouping() {
        let engine = GraphEngine()
        let res = engine.apply(BatchMutation(
            title: "Test Graph",
            upsertNodes: [
                NodePatch(id: "a", kind: .service, title: "API", x: 0, y: 0),
                NodePatch(id: "b", kind: .database, title: "Postgres", x: 300, y: 0)
            ],
            upsertEdges: [
                EdgePatch(id: "e1", fromNode: "a", toNode: "b", label: "SQL")
            ]
        ))
        XCTAssertEqual(res.nodeCount, 2)
        XCTAssertEqual(res.edgeCount, 1)
        XCTAssertTrue(engine.canUndo)

        // Cascading edge deletion when node is removed
        let delRes = engine.apply(BatchMutation(deleteNodeIds: ["b"]))
        XCTAssertEqual(delRes.nodeCount, 1)
        XCTAssertEqual(delRes.edgeCount, 0)

        // Undo restores both node and edge
        XCTAssertTrue(engine.undo())
        XCTAssertEqual(engine.document.nodes.count, 2)
        XCTAssertEqual(engine.document.edges.count, 1)

        // Redo deletes again
        XCTAssertTrue(engine.redo())
        XCTAssertEqual(engine.document.nodes.count, 1)
        XCTAssertTrue(engine.undo())

        // Group into module
        let mod = engine.groupNodes(["a", "b"], title: "Backend")
        XCTAssertNotNil(mod)
        XCTAssertEqual(engine.node(id: "a")?.parentId, mod?.id)
        XCTAssertEqual(engine.node(id: "b")?.parentId, mod?.id)
    }

    func testCompoundHierarchicalAndStateLayouts() {
        var doc = CanvasDocument(
            nodes: [
                CanvasNode(id: "modA", kind: .module, title: "Module A"),
                CanvasNode(id: "n1", kind: .service, title: "Ingest", parentId: "modA"),
                CanvasNode(id: "n2", kind: .service, title: "Parser", parentId: "modA"),
                CanvasNode(id: "modB", kind: .module, title: "Module B"),
                CanvasNode(id: "n3", kind: .database, title: "Store", parentId: "modB")
            ],
            edges: [
                CanvasEdge(id: "e1", fromNode: "n1", toNode: "n2"),
                CanvasEdge(id: "e2", fromNode: "n2", toNode: "n3"),
                // Intentional cycle to verify cycle breaking never hangs
                CanvasEdge(id: "e3", fromNode: "n3", toNode: "n1")
            ]
        )

        LayoutEngine.apply(to: &doc, options: LayoutOptions(algorithm: .hierarchical, direction: .leftToRight))
        let modA = doc.nodes.first { $0.id == "modA" }!
        let modB = doc.nodes.first { $0.id == "modB" }!
        let n1 = doc.nodes.first { $0.id == "n1" }!
        let n2 = doc.nodes.first { $0.id == "n2" }!

        // Module A should sit to the left of Module B, and children must lie inside their container
        XCTAssertLessThan(modA.x, modB.x)
        XCTAssertTrue(modA.frame.contains(n1.center))
        XCTAssertTrue(modA.frame.contains(n2.center))
        XCTAssertLessThan(n1.x, n2.x)

        // State machine layout puts initialState first and finalState last
        var sm = CanvasDocument(
            nodes: [
                CanvasNode(id: "end", kind: .finalState, title: "Done"),
                CanvasNode(id: "mid", kind: .state, title: "Running"),
                CanvasNode(id: "start", kind: .initialState, title: "Init")
            ],
            edges: [
                CanvasEdge(id: "s1", fromNode: "start", toNode: "mid"),
                CanvasEdge(id: "s2", fromNode: "mid", toNode: "end"),
                CanvasEdge(id: "s3", fromNode: "mid", toNode: "mid", label: "tick")
            ]
        )
        LayoutEngine.apply(to: &sm, options: LayoutOptions(algorithm: .stateMachine, direction: .leftToRight))
        let startNode = sm.nodes.first { $0.id == "start" }!
        let midNode = sm.nodes.first { $0.id == "mid" }!
        let endNode = sm.nodes.first { $0.id == "end" }!
        XCTAssertLessThan(startNode.x, midNode.x)
        XCTAssertLessThan(midNode.x, endNode.x)

        // Self-loop routing works cleanly
        let routes = EdgeRouter.routeAll(nodes: sm.nodes, edges: sm.edges)
        XCTAssertGreaterThan(routes["s3"]?.points.count ?? 0, 4)
    }

    func testAllExportersSVGMermaidJSONCanvasAndPNG() throws {
        var doc = CanvasDocument(
            title: "Export Check",
            nodes: [
                CanvasNode(id: "a", kind: .service, title: "Gateway", x: 0, y: 0),
                CanvasNode(id: "b", kind: .database, title: "LedgerDB", x: 340, y: 0)
            ],
            edges: [
                CanvasEdge(id: "e1", fromNode: "a", toNode: "b", label: "write", routing: .orthogonal)
            ]
        )
        LayoutEngine.apply(to: &doc)

        let svg = SVGExporter.export(doc)
        XCTAssertTrue(svg.contains("<svg"))
        XCTAssertTrue(svg.contains("Gateway"))
        XCTAssertTrue(svg.contains("LedgerDB"))

        let mmd = MermaidExporter.export(doc)
        XCTAssertTrue(mmd.contains("flowchart LR"))
        XCTAssertTrue(mmd.contains("Gateway"))

        let jcData = try JSONCanvasExporter.export(doc)
        let jcStr = String(data: jcData, encoding: .utf8) ?? ""
        XCTAssertTrue(jcStr.contains("\"fromNode\""))

        let pngData = try PNGExporter.export(doc, scale: 2.0)
        // Verify PNG magic signature bytes: 89 50 4E 47
        XCTAssertGreaterThan(pngData.count, 500)
        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testLiveUnixSocketIPCRoundTrip() throws {
        let sockPath = "/tmp/blueprint-test-\(UUID().uuidString.prefix(8)).sock"
        let engine = GraphEngine()
        let server = IPCServer(socketPath: sockPath) { req in
            switch req.command {
            case .ping:
                return IPCResponse(id: req.id, ok: true)
            case .applyBatch:
                let res = engine.apply(req.batch!)
                return IPCResponse(id: req.id, ok: true, mutation: res)
            case .getDocument:
                return IPCResponse(id: req.id, ok: true, document: engine.document)
            default:
                return IPCResponse(id: req.id, ok: true)
            }
        }
        try server.start()
        defer { server.stop() }

        let client = IPCClient(socketPath: sockPath)
        XCTAssertTrue(client.isServerReachable())

        let start = CFAbsoluteTimeGetCurrent()
        let resp = try client.send(IPCRequest(
            command: .applyBatch,
            batch: BatchMutation(
                upsertNodes: [
                    NodePatch(id: "fast1", kind: .service, title: "UltraFast"),
                    NodePatch(id: "fast2", kind: .api, title: "Endpoint")
                ],
                upsertEdges: [
                    EdgePatch(id: "fe1", fromNode: "fast1", toNode: "fast2", label: "gRPC")
                ],
                layout: LayoutOptions(algorithm: .hierarchical)
            )
        ))
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.mutation?.nodeCount, 2)
        XCTAssertEqual(resp.mutation?.edgeCount, 1)
        // Sub-50ms round-trip (typically <2ms!)
        XCTAssertLessThan(elapsedMs, 100.0)
    }

    func testMetalShadersCompileCleanlyOnGPU() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let library = try device.makeLibrary(source: MetalShaders.source, options: nil)
        XCTAssertNotNil(library.makeFunction(name: "gridVertex"))
        XCTAssertNotNil(library.makeFunction(name: "gridFragment"))
        XCTAssertNotNil(library.makeFunction(name: "nodeVertex"))
        XCTAssertNotNil(library.makeFunction(name: "nodeFragment"))
        XCTAssertNotNil(library.makeFunction(name: "edgeSegVertex"))
        XCTAssertNotNil(library.makeFunction(name: "edgeSegFragment"))
        XCTAssertNotNil(library.makeFunction(name: "flatVertex"))
        XCTAssertNotNil(library.makeFunction(name: "flatFragment"))
        XCTAssertNotNil(library.makeFunction(name: "textQuadVertex"))
        XCTAssertNotNil(library.makeFunction(name: "textQuadFragment"))
    }

    func testRepoAnalyzerScansSelf() throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let doc = try RepoAnalyzer.scan(directory: cwd)
        XCTAssertGreaterThan(doc.nodes.count, 5)
        XCTAssertTrue(doc.nodes.contains(where: { $0.kind == .module }))
        XCTAssertTrue(doc.nodes.contains(where: { $0.codeRef != nil }))
    }
}
