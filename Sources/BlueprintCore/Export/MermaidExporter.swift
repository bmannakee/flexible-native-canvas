import Foundation

public enum MermaidExporter {
    public static func export(_ document: CanvasDocument) -> String {
        let stateNodes = document.nodes.filter {
            $0.kind == .state || $0.kind == .initialState || $0.kind == .finalState
        }
        if !document.nodes.isEmpty && Double(stateNodes.count) / Double(document.nodes.count) >= 0.45 {
            return exportStateDiagram(document)
        }
        return exportFlowchart(document)
    }

    private static func exportStateDiagram(_ document: CanvasDocument) -> String {
        var lines: [String] = ["stateDiagram-v2"]
        var idMap: [String: String] = [:]

        for node in document.nodes {
            if node.kind == .initialState || node.kind == .finalState {
                idMap[node.id] = "[*]"
            } else {
                let safe = mermaidId(node.id)
                idMap[node.id] = safe
                lines.append("    \(safe) : \(sanitizeLabel(node.title))")
            }
        }

        for edge in document.edges {
            let src = idMap[edge.fromNode] ?? mermaidId(edge.fromNode)
            let dst = idMap[edge.toNode] ?? mermaidId(edge.toNode)
            if let lbl = edge.label, !lbl.isEmpty {
                lines.append("    \(src) --> \(dst) : \(sanitizeLabel(lbl))")
            } else {
                lines.append("    \(src) --> \(dst)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func exportFlowchart(_ document: CanvasDocument) -> String {
        var lines: [String] = ["flowchart TD"]
        let containers = document.nodes.filter { $0.kind.isContainer }
        let childrenByParent = Dictionary(grouping: document.nodes.filter { $0.parentId != nil }, by: { $0.parentId! })
        let containerIds = Set(containers.map(\.id))

        for container in containers {
            lines.append("    subgraph \(mermaidId(container.id))[\"\(sanitizeLabel(container.title))\"]")
            for child in childrenByParent[container.id] ?? [] {
                lines.append("        \(nodeDecl(child))")
            }
            lines.append("    end")
        }

        for node in document.nodes where !node.kind.isContainer {
            if let pid = node.parentId, containerIds.contains(pid) { continue }
            lines.append("    \(nodeDecl(node))")
        }

        for edge in document.edges {
            let src = mermaidId(edge.fromNode)
            let dst = mermaidId(edge.toNode)
            let arrow = edge.lineStyle == .dashed ? "-.->" : "-->"
            if let lbl = edge.label, !lbl.isEmpty {
                lines.append("    \(src) \(arrow)|\"\(sanitizeLabel(lbl))\"| \(dst)")
            } else {
                lines.append("    \(src) \(arrow) \(dst)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func nodeDecl(_ node: CanvasNode) -> String {
        let id = mermaidId(node.id)
        let title = sanitizeLabel(node.title)
        switch node.shape {
        case .diamond: return "\(id){\"\(title)\"}"
        case .pill: return "\(id)([\"\(title)\"])"
        case .cylinder: return "\(id)[(\"\(title)\")]"
        case .circle, .doubleCircle: return "\(id)((\"\(title)\"))"
        case .rounded: return "\(id)(\"\(title)\")"
        default: return "\(id)[\"\(title)\"]"
        }
    }

    private static func mermaidId(_ raw: String) -> String {
        let cleaned = raw.map { ($0.isLetter || $0.isNumber || $0 == "_") ? $0 : "_" }
        let s = String(cleaned)
        if let first = s.first, first.isNumber { return "n_\(s)" }
        return s.isEmpty ? "node" : s
    }

    private static func sanitizeLabel(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\"", with: "'")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
