import Foundation

/// Strict JSON Canvas 1.0 exporter (https://jsoncanvas.org/spec/1.0/)
public enum JSONCanvasExporter {
    private struct JCDocument: Encodable {
        let nodes: [JCNode]
        let edges: [JCEdge]
    }

    private struct JCNode: Encodable {
        let id: String
        let type: String
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        let color: String?
        let text: String?
        let file: String?
        let label: String?
    }

    private struct JCEdge: Encodable {
        let id: String
        let fromNode: String
        let fromSide: String?
        let fromEnd: String?
        let toNode: String
        let toSide: String?
        let toEnd: String?
        let color: String?
        let label: String?
    }

    public static func export(_ document: CanvasDocument) throws -> Data {
        let jcNodes: [JCNode] = document.nodes.map { n in
            let type: String
            var text: String? = nil
            var file: String? = nil
            var label: String? = nil

            if n.kind.isContainer {
                type = "group"
                label = n.title
            } else if n.kind == .file, let path = n.codeRef?.path {
                type = "file"
                file = path
            } else {
                type = "text"
                var parts = ["**\(n.title)**"]
                if let sub = n.subtitle, !sub.isEmpty { parts.append("*\(sub)*") }
                if let body = n.body, !body.isEmpty { parts.append(body) }
                text = parts.joined(separator: "\n\n")
            }

            return JCNode(
                id: n.id,
                type: type,
                x: Int(round(n.x)),
                y: Int(round(n.y)),
                width: Int(round(n.width)),
                height: Int(round(n.height)),
                color: n.customHex ?? n.color.jsonCanvasCode,
                text: text,
                file: file,
                label: label
            )
        }

        let jcEdges: [JCEdge] = document.edges.map { e in
            JCEdge(
                id: e.id,
                fromNode: e.fromNode,
                fromSide: e.fromSide == .auto ? nil : e.fromSide.rawValue,
                fromEnd: e.fromArrow == .none ? "none" : "arrow",
                toNode: e.toNode,
                toSide: e.toSide == .auto ? nil : e.toSide.rawValue,
                toEnd: e.toArrow == .none ? "none" : "arrow",
                color: e.customHex ?? e.color?.jsonCanvasCode,
                label: e.label
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JCDocument(nodes: jcNodes, edges: jcEdges))
    }
}
