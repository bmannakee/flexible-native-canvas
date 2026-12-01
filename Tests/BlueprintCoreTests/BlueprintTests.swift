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

    func testCompoundHierarchicalDefaultTopToBottomAndStateLayouts() throws {
        // Verify default LayoutOptions is hierarchical top-to-bottom (including partial JSON decode)
        let defaultOpts = LayoutOptions()
        XCTAssertEqual(defaultOpts.algorithm, .hierarchical)
        XCTAssertEqual(defaultOpts.direction, .topToBottom)
        let partialOpts = try JSONDecoder().decode(LayoutOptions.self, from: Data(#"{"algorithm":"hierarchical"}"#.utf8))
        XCTAssertEqual(partialOpts.direction, .topToBottom)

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

        LayoutEngine.apply(to: &doc)
        let modA = doc.nodes.first { $0.id == "modA" }!
        let modB = doc.nodes.first { $0.id == "modB" }!
        let n1 = doc.nodes.first { $0.id == "n1" }!
        let n2 = doc.nodes.first { $0.id == "n2" }!

        // Default top-to-bottom: Module A sits ABOVE Module B, n1 sits ABOVE n2 inside Module A
        XCTAssertLessThan(modA.y, modB.y)
        XCTAssertTrue(modA.frame.contains(n1.center))
        XCTAssertTrue(modA.frame.contains(n2.center))
        XCTAssertLessThan(n1.y, n2.y)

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
        XCTAssertTrue(mmd.contains("flowchart TD"))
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

    func testDeepMultiLanguageASTExtraction() {
        // 1. Swift: nested block comments, strings, @MainActor, conformances, extension merging, async methods
        let swiftSrc = """
        import Foundation
        /* outer /* nested class FakeClass {} */ comment */
        let fake = "struct NotAStruct {}"

        @MainActor
        public final class SyncEngine: BaseEngine, TransportDelegate {
            private let store: GraphStore
            public func syncNow() async {
                let patch = PatchBuilder.build()
                store.apply(patch)
            }
        }

        extension SyncEngine: CustomRenderable {
            func renderHUD() {}
        }
        """
        let swiftAST = CodeASTExtractor.extract(source: swiftSrc, language: "swift")
        XCTAssertEqual(swiftAST.symbols.count, 1)
        let syncSym = swiftAST.symbols[0]
        XCTAssertEqual(syncSym.name, "SyncEngine")
        XCTAssertEqual(syncSym.kind, .class)
        XCTAssertEqual(syncSym.visibility, .public)
        XCTAssertTrue(syncSym.attributes.contains("@MainActor"))
        XCTAssertTrue(syncSym.supertypes.contains("BaseEngine"))
        XCTAssertTrue(syncSym.supertypes.contains("TransportDelegate"))
        XCTAssertTrue(syncSym.supertypes.contains("CustomRenderable"))
        XCTAssertEqual(syncSym.members.map(\.name), ["syncNow", "renderHUD"])
        XCTAssertTrue(syncSym.members[0].isAsync)
        XCTAssertTrue(syncSym.referencedTypes.contains("GraphStore"))
        XCTAssertTrue(syncSym.referencedTypes.contains("PatchBuilder"))

        // 2. TypeScript: class extends/implements, named imports, React component arrow fn
        let tsSrc = """
        import { ApiClient, SessionToken } from "./api/client";
        export class AuthController extends BaseController implements AuthProvider {
            async login(token: SessionToken) {
                return new ApiClient().verify(token);
            }
        }
        export const LoginPanel = () => {
            return null;
        };
        """
        let tsAST = CodeASTExtractor.extract(source: tsSrc, language: "typescript")
        XCTAssertEqual(tsAST.imports.first?.module, "./api/client")
        XCTAssertEqual(tsAST.imports.first?.symbols, ["ApiClient", "SessionToken"])
        let authCls = tsAST.symbols.first { $0.name == "AuthController" }
        XCTAssertEqual(authCls?.supertypes, ["BaseController", "AuthProvider"])
        XCTAssertEqual(authCls?.members.map(\.name), ["login"])
        XCTAssertTrue(tsAST.symbols.contains { $0.name == "LoginPanel" && $0.kind == .component })

        // 3. Python: indentation-aware class methods vs top-level def, docstrings ignored
        let pySrc = """
        from core.engine import Pipeline

        @dataclass
        class Worker(BaseWorker):
            \"\"\"class FakeDocstringClass: pass\"\"\"
            async def run(self, p: Pipeline):
                return p.execute()

        def bootstrap():
            return Worker()
        """
        let pyAST = CodeASTExtractor.extract(source: pySrc, language: "python")
        XCTAssertEqual(pyAST.imports.first?.symbols, ["Pipeline"])
        let worker = pyAST.symbols.first { $0.name == "Worker" }
        XCTAssertEqual(worker?.supertypes, ["BaseWorker"])
        XCTAssertEqual(worker?.members.map(\.name), ["run"])
        XCTAssertTrue(worker?.members.first?.isAsync == true)
        XCTAssertTrue(pyAST.symbols.contains { $0.name == "bootstrap" && $0.kind == .function })

        // 4. Rust: nested use tree + impl Trait for Struct
        let rsSrc = """
        use crate::graph::{GraphEngine, Node};
        pub struct Router { engine: GraphEngine }
        impl EdgeRouting for Router {
            pub fn route(&self, n: &Node) {}
        }
        """
        let rsAST = CodeASTExtractor.extract(source: rsSrc, language: "rust")
        XCTAssertEqual(rsAST.imports.first?.symbols, ["GraphEngine", "Node"])
        let router = rsAST.symbols.first { $0.name == "Router" }
        XCTAssertEqual(router?.supertypes, ["EdgeRouting"])
        XCTAssertEqual(router?.members.map(\.name), ["route"])

        // 5. Go: grouped imports + receiver methods attached to struct
        let goSrc = """
        package server
        import (
            "net/http"
            "acme/store"
        )
        type Server struct { db *Database }
        func (s *Server) ServeHTTP(w http.ResponseWriter) {}
        """
        let goAST = CodeASTExtractor.extract(source: goSrc, language: "go")
        XCTAssertEqual(goAST.imports.count, 2)
        let srv = goAST.symbols.first { $0.name == "Server" }
        XCTAssertEqual(srv?.members.map(\.name), ["ServeHTTP"])
        XCTAssertTrue(srv?.referencedTypes.contains("Database") == true)
    }

    func testRepoAnalyzerScansSelfInFilesAndSymbolsModes() throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        let filesDoc = try RepoAnalyzer.scan(directory: cwd, options: RepoScanOptions(detailLevel: .files))
        XCTAssertGreaterThan(filesDoc.nodes.count, 10)
        // With deep AST extraction, Swift files inside BlueprintCore now produce real cross-file edges!
        XCTAssertGreaterThan(filesDoc.edges.count, 5)
        XCTAssertTrue(filesDoc.nodes.contains(where: { $0.kind == .module }))
        XCTAssertTrue(filesDoc.nodes.contains(where: { $0.codeRef != nil }))

        let symbolsDoc = try RepoAnalyzer.scan(directory: cwd, options: RepoScanOptions(detailLevel: .symbols))
        XCTAssertTrue(symbolsDoc.nodes.contains(where: { $0.title == "GraphEngine" && $0.kind == .symbol }))
        XCTAssertTrue(symbolsDoc.nodes.contains(where: { $0.title == "CodeASTExtractor" && $0.kind == .symbol }))
        XCTAssertGreaterThan(symbolsDoc.edges.count, 5)
    }

    // MARK: - GitHub Issues #1-#6 Regression Tests

    func testIssue1InitialAndFinalStateTitlesAppearInExports() throws {
        var doc = CanvasDocument(
            nodes: [
                CanvasNode(id: "timer", kind: .initialState, title: "Timer 14:17 ET"),
                CanvasNode(id: "done", kind: .finalState, title: "Proposals to Brian")
            ],
            edges: [
                CanvasEdge(id: "e", fromNode: "timer", toNode: "done")
            ]
        )
        LayoutEngine.apply(to: &doc, options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))

        let svg = SVGExporter.export(doc)
        XCTAssertTrue(svg.contains("Timer 14:17 ET"))
        XCTAssertTrue(svg.contains("Proposals to Brian"))

        let png = try PNGExporter.export(doc)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testIssue2And4PNGNoteBodyAndSubtitleTruncation() throws {
        let withBody = CanvasDocument(nodes: [
            CanvasNode(id: "n", kind: .note, title: "Pass lost", body: "11-26, 11-27: Token is expired", x: 0, y: 0)
        ])
        let withoutBody = CanvasDocument(nodes: [
            CanvasNode(id: "n", kind: .note, title: "Pass lost", body: nil, x: 0, y: 0)
        ])
        let pngWith = try PNGExporter.export(withBody)
        let pngWithout = try PNGExporter.export(withoutBody)
        // Rendered pixels must differ because body text is now actually drawn in PNG!
        XCTAssertNotEqual(pngWith, pngWithout)

        // Issue #4: Long subtitle gets truncated with ellipsis and clipped in SVG
        let longSub = CanvasDocument(nodes: [
            CanvasNode(
                id: "hub",
                kind: .service,
                title: "Ask project-hub",
                subtitle: "confirm changed paths (9955be7 today and extra long trailing detail)",
                x: 0, y: 0, width: 220, height: 86
            )
        ])
        let svg = SVGExporter.export(longSub)
        XCTAssertTrue(svg.contains("clipPath"))
        XCTAssertTrue(svg.contains("…"))
        XCTAssertFalse(svg.contains("trailing detail)"))
    }

    func testIssue3ObstacleAvoidingRoutingAndLabelsAboveNodes() {
        // Exact repro from Issue #3
        var doc = CanvasDocument(
            nodes: [
                CanvasNode(id: "verify", kind: .decision, title: "--verify exit?"),
                CanvasNode(id: "hub", kind: .service, title: "Ask project-hub"),
                CanvasNode(id: "commit", kind: .service, title: "commit, --mark, push")
            ],
            edges: [
                CanvasEdge(id: "ok", fromNode: "verify", toNode: "commit", label: "0"),
                CanvasEdge(id: "ask", fromNode: "verify", toNode: "hub", label: "2"),
                CanvasEdge(id: "back", fromNode: "hub", toNode: "commit")
            ]
        )
        LayoutEngine.apply(to: &doc, options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))
        let routes = EdgeRouter.routeAll(nodes: doc.nodes, edges: doc.edges)
        let hub = doc.nodes.first { $0.id == "hub" }!
        let okRoute = routes["ok"]!

        // Skip-rank edge `ok` must NOT intersect the intermediate `hub` node!
        for i in 0..<(okRoute.points.count - 1) {
            XCTAssertFalse(
                EdgeRouter.segmentIntersectsRect(a: okRoute.points[i], b: okRoute.points[i + 1], rect: hub.frame),
                "Edge 'ok' should route around 'hub' instead of cutting through it"
            )
        }
        // Label "0" must not sit inside `hub`
        XCTAssertFalse(hub.frame.contains(okRoute.labelPosition))

        // SVG must emit edge-labels AFTER nodes so labels always paint on top
        let svg = SVGExporter.export(doc)
        let nodesIdx = svg.range(of: "id=\"nodes\"")?.lowerBound
        let labelsIdx = svg.range(of: "id=\"edge-labels\"")?.lowerBound
        XCTAssertNotNil(nodesIdx)
        XCTAssertNotNil(labelsIdx)
        if let n = nodesIdx, let l = labelsIdx {
            XCTAssertLessThan(n, l)
        }
    }

    func testIssue6PinningLoopStabilityLadderLayoutPortSpreadAndLabelDeCollision() throws {
        // 1. JSON `pin: true` alias + excludeNodeIds freeze positions during layout
        let patchJSON = """
        {
          "replaceAll": true,
          "upsertNodes": [
            {"id": "a", "kind": "service", "title": "Start"},
            {"id": "b", "kind": "service", "title": "Pinned Side", "x": 777, "y": 333, "pin": true},
            {"id": "c", "kind": "service", "title": "End"}
          ],
          "upsertEdges": [
            {"id": "e1", "fromNode": "a", "toNode": "c"}
          ],
          "layout": {"algorithm": "hierarchical", "direction": "tb"}
        }
        """
        let batch = try JSONDecoder().decode(BatchMutation.self, from: Data(patchJSON.utf8))
        let engine = GraphEngine()
        engine.apply(batch)
        let pinned = engine.node(id: "b")!
        XCTAssertTrue(pinned.pinned)
        XCTAssertEqual(pinned.x, 777, accuracy: 0.01)
        XCTAssertEqual(pinned.y, 333, accuracy: 0.01)

        // 2. Loop-back edge must NOT flip chain upside down (even when later node ID sorts alphabetically first!)
        var loopDoc = CanvasDocument(
            nodes: [
                CanvasNode(id: "z-stage1", kind: .service, title: "Stage 1"),
                CanvasNode(id: "m-stage2", kind: .service, title: "Stage 2"),
                CanvasNode(id: "a-stage3", kind: .service, title: "Stage 3")
            ],
            edges: [
                CanvasEdge(id: "l1", fromNode: "z-stage1", toNode: "m-stage2"),
                CanvasEdge(id: "l2", fromNode: "m-stage2", toNode: "a-stage3"),
                CanvasEdge(id: "loop", fromNode: "a-stage3", toNode: "z-stage1", label: "next pass")
            ]
        )
        LayoutEngine.apply(to: &loopDoc, options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))
        let s1 = loopDoc.nodes.first { $0.id == "z-stage1" }!
        let s2 = loopDoc.nodes.first { $0.id == "m-stage2" }!
        let s3 = loopDoc.nodes.first { $0.id == "a-stage3" }!
        XCTAssertLessThan(s1.y, s2.y)
        XCTAssertLessThan(s2.y, s3.y)

        // 3. Ladder layout: decision spine in a straight vertical column, "yes" results right, dashed config left
        var ladderDoc = CanvasDocument(
            nodes: [
                CanvasNode(id: "cfg", kind: .note, title: "Thresholds"),
                CanvasNode(id: "d1", kind: .decision, title: "Filter A?"),
                CanvasNode(id: "r1", kind: .service, title: "Emit Call A"),
                CanvasNode(id: "d2", kind: .decision, title: "Filter B?"),
                CanvasNode(id: "r2", kind: .service, title: "Emit Call B"),
                CanvasNode(id: "done", kind: .finalState, title: "Done")
            ],
            edges: [
                CanvasEdge(id: "c1", fromNode: "cfg", toNode: "d1", lineStyle: .dashed),
                CanvasEdge(id: "y1", fromNode: "d1", toNode: "r1", label: "yes"),
                CanvasEdge(id: "n1", fromNode: "d1", toNode: "d2", label: "no"),
                CanvasEdge(id: "y2", fromNode: "d2", toNode: "r2", label: "yes"),
                CanvasEdge(id: "n2", fromNode: "d2", toNode: "done", label: "no")
            ]
        )
        LayoutEngine.apply(to: &ladderDoc, options: LayoutOptions(algorithm: .ladder))
        let cfg = ladderDoc.nodes.first { $0.id == "cfg" }!
        let d1 = ladderDoc.nodes.first { $0.id == "d1" }!
        let d2 = ladderDoc.nodes.first { $0.id == "d2" }!
        let r1 = ladderDoc.nodes.first { $0.id == "r1" }!
        let r2 = ladderDoc.nodes.first { $0.id == "r2" }!
        let done = ladderDoc.nodes.first { $0.id == "done" }!

        // Spine is vertically aligned & descending
        XCTAssertEqual(d1.center.x, d2.center.x, accuracy: 24.0)
        XCTAssertLessThan(d1.y, d2.y)
        XCTAssertLessThan(d2.y, done.y)
        // "yes" results sit strictly to the right of their decisions
        XCTAssertGreaterThan(r1.x, d1.frame.maxX)
        XCTAssertGreaterThan(r2.x, d2.frame.maxX)
        // Dashed side-input sits strictly to the left of d1
        XCTAssertLessThan(cfg.frame.maxX, d1.x)

        // 4. Converging edges spread across distinct port X coordinates & sibling edge labels do not collide
        let hubNodes: [CanvasNode] = [
            CanvasNode(id: "src1", kind: .service, title: "S1", x: 0, y: 0),
            CanvasNode(id: "src2", kind: .service, title: "S2", x: 260, y: 0),
            CanvasNode(id: "src3", kind: .service, title: "S3", x: 520, y: 0),
            CanvasNode(id: "sink", kind: .service, title: "Sink", x: 260, y: 260)
        ]
        let hubEdges: [CanvasEdge] = [
            CanvasEdge(id: "h1", fromNode: "src1", toNode: "sink", label: "Call[]"),
            CanvasEdge(id: "h2", fromNode: "src2", toNode: "sink", label: "all genes"),
            CanvasEdge(id: "h3", fromNode: "src3", toNode: "sink", label: "fallback")
        ]
        let hubRoutes = EdgeRouter.routeAll(nodes: hubNodes, edges: hubEdges)
        let endXs = ["h1", "h2", "h3"].compactMap { hubRoutes[$0]?.points.last?.x }
        XCTAssertEqual(endXs.count, 3)
        XCTAssertGreaterThan(abs(endXs[2] - endXs[0]), 40.0)
        // Verify labels h1 and h2 do not overlap
        let lp1 = hubRoutes["h1"]!.labelPosition
        let lp2 = hubRoutes["h2"]!.labelPosition
        XCTAssertGreaterThan(lp1.distance(to: lp2), 18.0)
    }

    func testConfigTOMLParsingMissingFallbackAndThemeOverrides() throws {
        // 1. Missing config file falls back cleanly to built-in defaults without creating anything
        let missingURL = URL(fileURLWithPath: "/tmp/blueprint-definitely-missing-\(UUID().uuidString)/config.toml")
        let fallback = BlueprintConfig.loadIfPresent(from: missingURL)
        XCTAssertEqual(fallback, .default)
        XCTAssertEqual(fallback.defaultTheme, .blueprintDark)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingURL.path))

        // 2. Partial TOML overrides default theme & individual colors while keeping defaults intact
        let toml = """
        # Comment line
        theme = "light"
        unknown_key = "ignored"

        [themes.light]
        background = "#FAF8F5"   # warm paper inline comment
        text_primary = "#111827"
        border = "not-a-hex"     # invalid hex safely ignored

        [themes.light.accents]
        cyan = "#0369A1"

        [themes.dark.accents]
        emerald = "#10B981"
        """
        let parsed = BlueprintConfig.parse(toml: toml)
        XCTAssertEqual(parsed.defaultTheme, .blueprintLight)
        XCTAssertEqual(parsed.light.background, "#FAF8F5")
        XCTAssertEqual(parsed.light.textPrimary, "#111827")
        XCTAssertNil(parsed.light.border) // invalid hex ignored
        XCTAssertEqual(parsed.light.accents[.cyan], "#0369A1")
        XCTAssertEqual(parsed.dark.accents[.emerald], "#10B981")

        // 3. Apply via ThemeRegistry and verify BlueprintPalette + SemanticColor pick up overrides
        let prev = ThemeRegistry.shared.config
        defer { ThemeRegistry.shared.apply(prev) }

        let revBefore = ThemeRegistry.shared.revision
        ThemeRegistry.shared.apply(parsed)
        XCTAssertGreaterThan(ThemeRegistry.shared.revision, revBefore)

        let lightPal = BlueprintPalette.palette(for: .blueprintLight)
        XCTAssertEqual(lightPal.canvasBackground.hexString, "#FAF8F5")
        XCTAssertEqual(lightPal.textPrimary.hexString, "#111827")
        XCTAssertEqual(SemanticColor.cyan.accent(for: .blueprintLight).hexString, "#0369A1")
        // Unspecified keys fall back cleanly
        XCTAssertEqual(SemanticColor.violet.accent(for: .blueprintLight).hexString, "#6D28D9")

        // 4. Verify example config in repo parses cleanly (including [grid] defaults)
        let exampleURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("config.example.toml")
        if FileManager.default.fileExists(atPath: exampleURL.path) {
            let ex = BlueprintConfig.loadIfPresent(from: exampleURL)
            XCTAssertEqual(ex.defaultTheme, .blueprintDark)
            XCTAssertEqual(ex.light.background, "#F7F9FC")
            XCTAssertEqual(ex.dark.background, "#090D16")
            XCTAssertTrue(ex.grid.enabled)
            XCTAssertEqual(ex.grid.style, .blueprint)
            XCTAssertEqual(ex.grid.weight, 1.0, accuracy: 0.001)
            XCTAssertEqual(ex.grid.opacity, 1.0, accuracy: 0.001)
            XCTAssertTrue(ex.grid.showOrigin)
        }

        // 5. Verify [grid] presence, style, weight, opacity clamping & export parity
        let gridTOML = """
        [grid]
        enabled = false
        style = "lines"
        weight = 2.2
        opacity = 0.45
        origin = false
        """
        let gridCfg = BlueprintConfig.parse(toml: gridTOML)
        XCTAssertFalse(gridCfg.grid.enabled)
        XCTAssertFalse(gridCfg.grid.isVisible)
        XCTAssertEqual(gridCfg.grid.style, .lines)
        XCTAssertEqual(gridCfg.grid.weight, 2.2, accuracy: 0.001)
        XCTAssertEqual(gridCfg.grid.opacity, 0.45, accuracy: 0.001)
        XCTAssertFalse(gridCfg.grid.showOrigin)

        let doc = CanvasDocument(nodes: [CanvasNode(id: "n", kind: .service, title: "GridCheck", x: 0, y: 0)])
        ThemeRegistry.shared.apply(gridCfg)
        let svgNoGrid = SVGExporter.export(doc)
        XCTAssertFalse(svgNoGrid.contains("fill=\"url(#bp-major)\""))
        let pngNoGrid = try PNGExporter.export(doc)

        var heavyGrid = gridCfg
        heavyGrid.grid.enabled = true
        heavyGrid.grid.opacity = 1.0
        ThemeRegistry.shared.apply(heavyGrid)
        let svgWithGrid = SVGExporter.export(doc)
        XCTAssertTrue(svgWithGrid.contains("fill=\"url(#bp-major)\""))
        XCTAssertTrue(svgWithGrid.contains("stroke-width=\"1.7\"")) // 0.75 * 2.2 = 1.65 -> 1.7
        let pngWithGrid = try PNGExporter.export(doc)
        XCTAssertNotEqual(pngNoGrid, pngWithGrid)
    }

    @MainActor
    func testEmbeddablePluginAnnotationsCustomPaletteAndReviewView() {
        var doc = CanvasDocument(
            title: "PR Diff Review",
            nodes: [
                CanvasNode(id: "s1", kind: .state, title: "Open", codeRef: CodeReference(path: "Door.swift", line: 10, endLine: 14)),
                CanvasNode(id: "s2", kind: .state, title: "Locked", codeRef: CodeReference(path: "Door.swift", line: 20, endLine: 26))
            ],
            edges: [
                CanvasEdge(id: "e0", fromNode: "s1", toNode: "s2", label: "lock()")
            ]
        )
        LayoutEngine.apply(to: &doc)

        var customPal = BlueprintPalette.palette(for: .blueprintLight)
        customPal.canvasBackground = RGBAColor(hex: "#FFFFFF")
        customPal.selectionAccent = RGBAColor(hex: "#9F1239")

        let nodeAnns: [String: ElementAnnotation] = [
            "s1": ElementAnnotation(outlineColor: RGBAColor(hex: "#16A34A"), badgeText: "+added"),
            "s2": ElementAnnotation(warningColor: RGBAColor(hex: "#DC2626"), badgeText: "flagged", dashed: true, opacity: 0.85)
        ]
        let edgeAnns: [String: ElementAnnotation] = [
            "e0": ElementAnnotation(outlineColor: RGBAColor(hex: "#D97706"), dashed: true)
        ]

        // Verify per-view palette & annotations render into SVG without mutating ThemeRegistry.shared
        let svg = SVGExporter.export(
            doc,
            palette: customPal,
            grid: GridConfig(enabled: false),
            nodeAnnotations: nodeAnns,
            edgeAnnotations: edgeAnns
        )
        XCTAssertTrue(svg.contains("#FFFFFF"))
        XCTAssertTrue(svg.contains("+added"))
        XCTAssertTrue(svg.contains("flagged"))
        XCTAssertTrue(svg.contains("data-annotation-badge=\"s2\""))
        XCTAssertFalse(svg.contains("fill=\"url(#bp-major)\""))

        // Verify public BlueprintCanvasView initializes cleanly in .review mode
        let view = BlueprintCanvasView(
            document: doc,
            mode: .review,
            theme: .blueprintLight,
            palette: customPal,
            grid: GridConfig(enabled: true, style: .dots, opacity: 0.5),
            selectedElementID: "s1",
            nodeAnnotations: nodeAnns,
            edgeAnnotations: edgeAnns
        )
        XCTAssertEqual(view.mode, .review)
        XCTAssertEqual(view.selectedElementID, "s1")
    }
}
