import Foundation

public enum LayoutAlgorithm: String, Codable, Sendable, CaseIterable {
    case hierarchical
    case ladder
    case stateMachine
    case grid
    case force
}

public enum LayoutDirection: String, Codable, Sendable, CaseIterable {
    case leftToRight = "lr"
    case topToBottom = "tb"
}

public struct LayoutOptions: Codable, Sendable, Equatable {
    public var algorithm: LayoutAlgorithm
    public var direction: LayoutDirection
    public var nodeSpacing: Double
    public var rankSpacing: Double
    public var groupPadding: Double
    public var snapToGrid: Double
    public var nodeIds: [String]?
    public var excludeNodeIds: [String]?

    public init(
        algorithm: LayoutAlgorithm = .hierarchical,
        direction: LayoutDirection = .topToBottom,
        nodeSpacing: Double = 40,
        rankSpacing: Double = 88,
        groupPadding: Double = 36,
        snapToGrid: Double = 20,
        nodeIds: [String]? = nil,
        excludeNodeIds: [String]? = nil
    ) {
        self.algorithm = algorithm
        self.direction = direction
        self.nodeSpacing = nodeSpacing
        self.rankSpacing = rankSpacing
        self.groupPadding = groupPadding
        self.snapToGrid = snapToGrid
        self.nodeIds = nodeIds
        self.excludeNodeIds = excludeNodeIds
    }

    enum CodingKeys: String, CodingKey {
        case algorithm, direction, nodeSpacing, rankSpacing, groupPadding, snapToGrid, nodeIds, excludeNodeIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.algorithm = try c.decodeIfPresent(LayoutAlgorithm.self, forKey: .algorithm) ?? .hierarchical
        self.direction = try c.decodeIfPresent(LayoutDirection.self, forKey: .direction) ?? .topToBottom
        self.nodeSpacing = try c.decodeIfPresent(Double.self, forKey: .nodeSpacing) ?? 40
        self.rankSpacing = try c.decodeIfPresent(Double.self, forKey: .rankSpacing) ?? 88
        self.groupPadding = try c.decodeIfPresent(Double.self, forKey: .groupPadding) ?? 36
        self.snapToGrid = try c.decodeIfPresent(Double.self, forKey: .snapToGrid) ?? 20
        self.nodeIds = try c.decodeIfPresent([String].self, forKey: .nodeIds)
        self.excludeNodeIds = try c.decodeIfPresent([String].self, forKey: .excludeNodeIds)
    }
}

/// Partial update specification for an existing or newly created node.
public struct NodePatch: Codable, Sendable, Equatable {
    public var id: String
    public var kind: NodeKind?
    public var shape: NodeShape?
    public var title: String?
    public var subtitle: String?
    public var body: String?
    public var language: String?
    public var x: Double?
    public var y: Double?
    public var width: Double?
    public var height: Double?
    public var color: SemanticColor?
    public var customHex: String?
    public var codeRef: CodeReference?
    public var parentId: String?
    public var clearParent: Bool?
    public var tags: [String]?
    public var collapsed: Bool?
    public var locked: Bool?
    public var pinned: Bool?
    public var zIndex: Int?
    public var metadata: [String: String]?

    public init(
        id: String,
        kind: NodeKind? = nil,
        shape: NodeShape? = nil,
        title: String? = nil,
        subtitle: String? = nil,
        body: String? = nil,
        language: String? = nil,
        x: Double? = nil,
        y: Double? = nil,
        width: Double? = nil,
        height: Double? = nil,
        color: SemanticColor? = nil,
        customHex: String? = nil,
        codeRef: CodeReference? = nil,
        parentId: String? = nil,
        clearParent: Bool? = nil,
        tags: [String]? = nil,
        collapsed: Bool? = nil,
        locked: Bool? = nil,
        pinned: Bool? = nil,
        zIndex: Int? = nil,
        metadata: [String: String]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.shape = shape
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.language = language
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.color = color
        self.customHex = customHex
        self.codeRef = codeRef
        self.parentId = parentId
        self.clearParent = clearParent
        self.tags = tags
        self.collapsed = collapsed
        self.locked = locked
        self.pinned = pinned
        self.zIndex = zIndex
        self.metadata = metadata
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, shape, title, subtitle, body, language
        case x, y, width, height, color, customHex, codeRef, parentId, clearParent
        case tags, collapsed, locked, pinned, pin, zIndex, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decodeIfPresent(NodeKind.self, forKey: .kind)
        self.shape = try c.decodeIfPresent(NodeShape.self, forKey: .shape)
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        self.body = try c.decodeIfPresent(String.self, forKey: .body)
        self.language = try c.decodeIfPresent(String.self, forKey: .language)
        self.x = try c.decodeIfPresent(Double.self, forKey: .x)
        self.y = try c.decodeIfPresent(Double.self, forKey: .y)
        self.width = try c.decodeIfPresent(Double.self, forKey: .width)
        self.height = try c.decodeIfPresent(Double.self, forKey: .height)
        self.color = try c.decodeIfPresent(SemanticColor.self, forKey: .color)
        self.customHex = try c.decodeIfPresent(String.self, forKey: .customHex)
        self.codeRef = try c.decodeIfPresent(CodeReference.self, forKey: .codeRef)
        self.parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        self.clearParent = try c.decodeIfPresent(Bool.self, forKey: .clearParent)
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags)
        self.collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed)
        self.locked = try c.decodeIfPresent(Bool.self, forKey: .locked)
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? (try c.decodeIfPresent(Bool.self, forKey: .pin))
        self.zIndex = try c.decodeIfPresent(Int.self, forKey: .zIndex)
        self.metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(shape, forKey: .shape)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(subtitle, forKey: .subtitle)
        try c.encodeIfPresent(body, forKey: .body)
        try c.encodeIfPresent(language, forKey: .language)
        try c.encodeIfPresent(x, forKey: .x)
        try c.encodeIfPresent(y, forKey: .y)
        try c.encodeIfPresent(width, forKey: .width)
        try c.encodeIfPresent(height, forKey: .height)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(customHex, forKey: .customHex)
        try c.encodeIfPresent(codeRef, forKey: .codeRef)
        try c.encodeIfPresent(parentId, forKey: .parentId)
        try c.encodeIfPresent(clearParent, forKey: .clearParent)
        try c.encodeIfPresent(tags, forKey: .tags)
        try c.encodeIfPresent(collapsed, forKey: .collapsed)
        try c.encodeIfPresent(locked, forKey: .locked)
        try c.encodeIfPresent(pinned, forKey: .pinned)
        try c.encodeIfPresent(zIndex, forKey: .zIndex)
        try c.encodeIfPresent(metadata, forKey: .metadata)
    }
}

/// Partial update specification for an edge.
public struct EdgePatch: Codable, Sendable, Equatable {
    public var id: String
    public var fromNode: String?
    public var toNode: String?
    public var fromSide: PortSide?
    public var toSide: PortSide?
    public var label: String?
    public var color: SemanticColor?
    public var customHex: String?
    public var routing: EdgeRouting?
    public var lineStyle: EdgeLineStyle?
    public var fromArrow: ArrowHead?
    public var toArrow: ArrowHead?
    public var animated: Bool?
    public var strokeWidth: Double?
    public var metadata: [String: String]?

    public init(
        id: String,
        fromNode: String? = nil,
        toNode: String? = nil,
        fromSide: PortSide? = nil,
        toSide: PortSide? = nil,
        label: String? = nil,
        color: SemanticColor? = nil,
        customHex: String? = nil,
        routing: EdgeRouting? = nil,
        lineStyle: EdgeLineStyle? = nil,
        fromArrow: ArrowHead? = nil,
        toArrow: ArrowHead? = nil,
        animated: Bool? = nil,
        strokeWidth: Double? = nil,
        metadata: [String: String]? = nil
    ) {
        self.id = id
        self.fromNode = fromNode
        self.toNode = toNode
        self.fromSide = fromSide
        self.toSide = toSide
        self.label = label
        self.color = color
        self.customHex = customHex
        self.routing = routing
        self.lineStyle = lineStyle
        self.fromArrow = fromArrow
        self.toArrow = toArrow
        self.animated = animated
        self.strokeWidth = strokeWidth
        self.metadata = metadata
    }
}

/// Atomic batch mutation applied in a single undoable transaction (ideal for agents).
public struct BatchMutation: Codable, Sendable, Equatable {
    public var title: String?
    public var theme: ThemeMode?
    public var repoRoot: String?
    public var replaceAll: Bool?
    public var upsertNodes: [NodePatch]?
    public var deleteNodeIds: [String]?
    public var upsertEdges: [EdgePatch]?
    public var deleteEdgeIds: [String]?
    public var layout: LayoutOptions?
    public var focusNodeIds: [String]?
    public var fitView: Bool?
    public var highlightNodeIds: [String]?
    public var highlightEdgeIds: [String]?
    public var sourceAgent: String?

    public init(
        title: String? = nil,
        theme: ThemeMode? = nil,
        repoRoot: String? = nil,
        replaceAll: Bool? = nil,
        upsertNodes: [NodePatch]? = nil,
        deleteNodeIds: [String]? = nil,
        upsertEdges: [EdgePatch]? = nil,
        deleteEdgeIds: [String]? = nil,
        layout: LayoutOptions? = nil,
        focusNodeIds: [String]? = nil,
        fitView: Bool? = nil,
        highlightNodeIds: [String]? = nil,
        highlightEdgeIds: [String]? = nil,
        sourceAgent: String? = nil
    ) {
        self.title = title
        self.theme = theme
        self.repoRoot = repoRoot
        self.replaceAll = replaceAll
        self.upsertNodes = upsertNodes
        self.deleteNodeIds = deleteNodeIds
        self.upsertEdges = upsertEdges
        self.deleteEdgeIds = deleteEdgeIds
        self.layout = layout
        self.focusNodeIds = focusNodeIds
        self.fitView = fitView
        self.highlightNodeIds = highlightNodeIds
        self.highlightEdgeIds = highlightEdgeIds
        self.sourceAgent = sourceAgent
    }
}

public struct MutationResult: Codable, Sendable, Equatable {
    public var touchedNodeIds: [String]
    public var touchedEdgeIds: [String]
    public var deletedNodeIds: [String]
    public var deletedEdgeIds: [String]
    public var nodeCount: Int
    public var edgeCount: Int
    public var revision: Int

    public init(
        touchedNodeIds: [String] = [],
        touchedEdgeIds: [String] = [],
        deletedNodeIds: [String] = [],
        deletedEdgeIds: [String] = [],
        nodeCount: Int = 0,
        edgeCount: Int = 0,
        revision: Int = 0
    ) {
        self.touchedNodeIds = touchedNodeIds
        self.touchedEdgeIds = touchedEdgeIds
        self.deletedNodeIds = deletedNodeIds
        self.deletedEdgeIds = deletedEdgeIds
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.revision = revision
    }
}
