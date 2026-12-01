import Foundation

public struct ViewportState: Codable, Sendable, Equatable, Hashable {
    /// World coordinate currently centered in the viewport.
    public var centerX: Double
    public var centerY: Double
    /// Scale multiplier (1.0 = 100%, 0.05..8.0).
    public var zoom: Double

    public init(centerX: Double = 0, centerY: Double = 0, zoom: Double = 1.0) {
        self.centerX = centerX
        self.centerY = centerY
        self.zoom = zoom
    }

    public static let `default` = ViewportState(centerX: 0, centerY: 0, zoom: 1.0)
}

public struct CanvasDocument: Codable, Sendable, Equatable, Hashable {
    public var version: Int
    public var title: String
    public var theme: ThemeMode
    public var viewport: ViewportState
    public var repoRoot: String?
    public var nodes: [CanvasNode]
    public var edges: [CanvasEdge]
    public var metadata: [String: String]?

    public init(
        version: Int = 1,
        title: String = "Untitled Blueprint",
        theme: ThemeMode = .blueprintDark,
        viewport: ViewportState = .default,
        repoRoot: String? = nil,
        nodes: [CanvasNode] = [],
        edges: [CanvasEdge] = [],
        metadata: [String: String]? = nil
    ) {
        self.version = version
        self.title = title
        self.theme = theme
        self.viewport = viewport
        self.repoRoot = repoRoot
        self.nodes = nodes
        self.edges = edges
        self.metadata = metadata
    }

    enum CodingKeys: String, CodingKey {
        case version, title, theme, viewport, repoRoot, nodes, edges, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Blueprint"
        self.theme = try c.decodeIfPresent(ThemeMode.self, forKey: .theme) ?? .blueprintDark
        self.viewport = try c.decodeIfPresent(ViewportState.self, forKey: .viewport) ?? .default
        self.repoRoot = try c.decodeIfPresent(String.self, forKey: .repoRoot)
        self.nodes = try c.decodeIfPresent([CanvasNode].self, forKey: .nodes) ?? []
        self.edges = try c.decodeIfPresent([CanvasEdge].self, forKey: .edges) ?? []
        self.metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata)
    }

    public static func decode(from data: Data) throws -> CanvasDocument {
        let decoder = JSONDecoder()
        return try decoder.decode(CanvasDocument.self, from: data)
    }

    public func encodePretty() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func save(to url: URL) throws {
        let data = try encodePretty()
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> CanvasDocument {
        let data = try Data(contentsOf: url)
        var doc = try decode(from: data)
        if doc.title == "Untitled Blueprint" {
            let stem = url.deletingPathExtension().lastPathComponent
            if !stem.isEmpty { doc.title = stem }
        }
        return doc
    }

    public func boundingBox(for nodeIds: Set<String>? = nil) -> Rect2D? {
        let targets: [CanvasNode]
        if let nodeIds, !nodeIds.isEmpty {
            targets = nodes.filter { nodeIds.contains($0.id) }
        } else {
            targets = nodes
        }
        guard var box = targets.first?.frame else { return nil }
        for node in targets.dropFirst() {
            box = box.union(node.frame)
        }
        return box
    }
}
