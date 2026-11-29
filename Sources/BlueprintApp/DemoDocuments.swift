import Foundation
import BlueprintCore

public enum DemoDocuments {
    public static func engineArchitecture(repoRoot: String? = nil) -> CanvasDocument {
        let root = repoRoot ?? FileManager.default.currentDirectoryPath
        let nodes: [CanvasNode] = [
            // Modules (containers)
            CanvasNode(
                id: "mod-agent",
                kind: .module,
                title: "Agent & CLI Plane",
                subtitle: "Sources/BlueprintCLI",
                color: .emerald,
                zIndex: -10
            ),
            CanvasNode(
                id: "mod-core",
                kind: .module,
                title: "BlueprintCore Engine",
                subtitle: "Sources/BlueprintCore",
                color: .cyan,
                zIndex: -10
            ),
            CanvasNode(
                id: "mod-gpu",
                kind: .module,
                title: "Metal 120Hz Renderer",
                subtitle: "Sources/BlueprintRenderer",
                color: .violet,
                zIndex: -10
            ),

            // Agent Plane nodes
            CanvasNode(
                id: "mcp-server",
                kind: .api,
                title: "MCP Stdio Server",
                subtitle: "JSON-RPC 2.0 · 12 tools",
                body: "canvas_apply_batch · canvas_auto_layout",
                color: .emerald,
                codeRef: CodeReference(path: "Sources/BlueprintCLI/MCPServer.swift", line: 1, language: "swift"),
                parentId: "mod-agent"
            ),
            CanvasNode(
                id: "cli-bin",
                kind: .service,
                title: "blueprint CLI",
                subtitle: "sub-ms Unix socket IPC",
                color: .teal,
                codeRef: CodeReference(path: "Sources/BlueprintCLI/CLICommands.swift", line: 1, language: "swift"),
                parentId: "mod-agent"
            ),
            CanvasNode(
                id: "canvas-file",
                kind: .database,
                title: "*.canvas JSON",
                subtitle: "JSON Canvas 1.0 superset",
                color: .amber,
                codeRef: CodeReference(path: "Sources/BlueprintCore/Model/CanvasDocument.swift", line: 1, language: "swift"),
                parentId: "mod-agent"
            ),

            // Core Engine nodes
            CanvasNode(
                id: "ipc-server",
                kind: .service,
                title: "IPCServer + Watcher",
                subtitle: "AF_UNIX + FSEvents",
                color: .cyan,
                codeRef: CodeReference(path: "Sources/BlueprintCore/IPC/IPCServer.swift", line: 1, language: "swift"),
                parentId: "mod-core"
            ),
            CanvasNode(
                id: "graph-engine",
                kind: .symbol,
                title: "GraphEngine",
                subtitle: "Atomic batches · Undo/Redo",
                body: "apply(_:) · hitTest · snapGuides",
                color: .blue,
                codeRef: CodeReference(path: "Sources/BlueprintCore/Engine/GraphEngine.swift", line: 1, language: "swift"),
                parentId: "mod-core"
            ),
            CanvasNode(
                id: "layout-engine",
                kind: .symbol,
                title: "LayoutEngine",
                subtitle: "Sugiyama · Compound · Force",
                color: .cyan,
                codeRef: CodeReference(path: "Sources/BlueprintCore/Engine/LayoutEngine.swift", line: 1, language: "swift"),
                parentId: "mod-core"
            ),
            CanvasNode(
                id: "edge-router",
                kind: .symbol,
                title: "EdgeRouter",
                subtitle: "Manhattan · Bezier · Port Fan",
                color: .teal,
                codeRef: CodeReference(path: "Sources/BlueprintCore/Engine/EdgeRouter.swift", line: 1, language: "swift"),
                parentId: "mod-core"
            ),

            // Metal Renderer nodes
            CanvasNode(
                id: "metal-renderer",
                kind: .service,
                title: "MetalCanvasRenderer",
                subtitle: "Instanced SDF · 120Hz ProMotion",
                color: .violet,
                codeRef: CodeReference(path: "Sources/BlueprintRenderer/MetalCanvasRenderer.swift", line: 1, language: "swift"),
                parentId: "mod-gpu"
            ),
            CanvasNode(
                id: "shader-code",
                kind: .codeSnippet,
                title: "MetalShaders.swift",
                subtitle: "Analytical AA SDF Shaders",
                body: "float sdRoundedBox(float2 p, float2 b, float r) {\n  float2 q = abs(p) - b + r;\n  return length(max(q, 0.0)) - r;\n}",
                language: "swift",
                width: 310,
                height: 152,
                color: .violet,
                codeRef: CodeReference(path: "Sources/BlueprintRenderer/MetalShaders.swift", line: 1, language: "swift"),
                parentId: "mod-gpu"
            ),
            CanvasNode(
                id: "text-atlas",
                kind: .service,
                title: "TextTextureCache",
                subtitle: "Retina CoreText + Syntax HL",
                color: .blue,
                codeRef: CodeReference(path: "Sources/BlueprintRenderer/TextTextureAtlas.swift", line: 1, language: "swift"),
                parentId: "mod-gpu"
            )
        ]

        let edges: [CanvasEdge] = [
            CanvasEdge(id: "e1", fromNode: "mcp-server", toNode: "ipc-server", label: "JSON-RPC", color: .emerald, routing: .orthogonal, animated: true),
            CanvasEdge(id: "e2", fromNode: "cli-bin", toNode: "ipc-server", label: "AF_UNIX", color: .teal, routing: .orthogonal, animated: true),
            CanvasEdge(id: "e3", fromNode: "canvas-file", toNode: "ipc-server", label: "hot-reload", color: .amber, routing: .orthogonal, lineStyle: .dashed),
            CanvasEdge(id: "e4", fromNode: "ipc-server", toNode: "graph-engine", label: "BatchMutation", color: .cyan, routing: .orthogonal, animated: true),
            CanvasEdge(id: "e5", fromNode: "graph-engine", toNode: "layout-engine", label: "autoLayout", color: .blue, routing: .orthogonal),
            CanvasEdge(id: "e6", fromNode: "graph-engine", toNode: "edge-router", label: "routeAll", color: .teal, routing: .orthogonal),
            CanvasEdge(id: "e7", fromNode: "graph-engine", toNode: "metal-renderer", label: "instances", color: .violet, routing: .orthogonal, animated: true),
            CanvasEdge(id: "e8", fromNode: "edge-router", toNode: "metal-renderer", label: "polylines", color: .violet, routing: .orthogonal),
            CanvasEdge(id: "e9", fromNode: "shader-code", toNode: "metal-renderer", label: "MSL", color: .violet, routing: .orthogonal, lineStyle: .dashed),
            CanvasEdge(id: "e10", fromNode: "text-atlas", toNode: "metal-renderer", label: "MTLTexture", color: .blue, routing: .orthogonal)
        ]

        var doc = CanvasDocument(
            title: "Blueprint — Architecture",
            theme: .blueprintDark,
            repoRoot: root,
            nodes: nodes,
            edges: edges
        )
        LayoutEngine.apply(
            to: &doc,
            options: LayoutOptions(
                algorithm: .hierarchical,
                direction: .leftToRight,
                nodeSpacing: 34,
                rankSpacing: 110,
                groupPadding: 34,
                snapToGrid: 20
            )
        )
        return doc
    }

    public static func stateMachineTemplate() -> CanvasDocument {
        let nodes: [CanvasNode] = [
            CanvasNode(id: "init", kind: .initialState, title: "Start", color: .emerald),
            CanvasNode(id: "idle", kind: .state, title: "Disconnected", subtitle: "backoff = 0", color: .slate),
            CanvasNode(id: "connecting", kind: .state, title: "Handshaking", subtitle: "TLS + Auth", color: .cyan),
            CanvasNode(id: "auth-check", kind: .decision, title: "Valid Token?", color: .amber),
            CanvasNode(id: "active", kind: .state, title: "Streaming", subtitle: "120Hz live sync", color: .emerald),
            CanvasNode(id: "reconnecting", kind: .state, title: "Reconnecting", subtitle: "exp backoff", color: .orange),
            CanvasNode(id: "closed", kind: .finalState, title: "Closed", color: .rose)
        ]
        let edges: [CanvasEdge] = [
            CanvasEdge(id: "s1", fromNode: "init", toNode: "idle", color: .emerald, routing: .orthogonal),
            CanvasEdge(id: "s2", fromNode: "idle", toNode: "connecting", label: "connect()", color: .cyan, routing: .orthogonal, animated: true),
            CanvasEdge(id: "s3", fromNode: "connecting", toNode: "auth-check", label: "verify", color: .amber, routing: .orthogonal),
            CanvasEdge(id: "s4", fromNode: "auth-check", toNode: "active", label: "ok", color: .emerald, routing: .orthogonal, animated: true),
            CanvasEdge(id: "s5", fromNode: "auth-check", toNode: "closed", label: "401 denied", color: .rose, routing: .orthogonal, lineStyle: .dashed),
            CanvasEdge(id: "s6", fromNode: "active", toNode: "active", label: "heartbeat", color: .teal, routing: .orthogonal),
            CanvasEdge(id: "s7", fromNode: "active", toNode: "reconnecting", label: "socket drop", color: .orange, routing: .orthogonal, lineStyle: .dashed),
            CanvasEdge(id: "s8", fromNode: "reconnecting", toNode: "connecting", label: "retry", color: .amber, routing: .bezier),
            CanvasEdge(id: "s9", fromNode: "active", toNode: "closed", label: "shutdown()", color: .rose, routing: .orthogonal)
        ]

        var doc = CanvasDocument(
            title: "State Diagram — Sync Session",
            theme: .blueprintDark,
            nodes: nodes,
            edges: edges
        )
        LayoutEngine.apply(
            to: &doc,
            options: LayoutOptions(
                algorithm: .stateMachine,
                direction: .leftToRight,
                nodeSpacing: 52,
                rankSpacing: 110,
                snapToGrid: 20
            )
        )
        return doc
    }
}
