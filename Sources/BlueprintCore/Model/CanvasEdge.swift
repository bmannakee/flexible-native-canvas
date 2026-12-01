import Foundation

public enum PortSide: String, Codable, Sendable, CaseIterable {
    case auto
    case top
    case right
    case bottom
    case left

    public var normal: Point2D {
        switch self {
        case .top: return Point2D(x: 0, y: -1)
        case .right: return Point2D(x: 1, y: 0)
        case .bottom: return Point2D(x: 0, y: 1)
        case .left: return Point2D(x: -1, y: 0)
        case .auto: return .zero
        }
    }
}

public enum EdgeRouting: String, Codable, Sendable, CaseIterable {
    case orthogonal
    case bezier
    case straight
}

public enum EdgeLineStyle: String, Codable, Sendable, CaseIterable {
    case solid
    case dashed
    case dotted
}

public enum ArrowHead: String, Codable, Sendable, CaseIterable {
    case none
    case arrow
    case openArrow
    case diamond
    case circle
}

public struct CanvasEdge: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var fromNode: String
    public var toNode: String
    public var fromSide: PortSide
    public var toSide: PortSide
    public var label: String?
    public var color: SemanticColor?
    public var customHex: String?
    public var routing: EdgeRouting
    public var lineStyle: EdgeLineStyle
    public var fromArrow: ArrowHead
    public var toArrow: ArrowHead
    public var animated: Bool
    public var strokeWidth: Double
    public var metadata: [String: String]?

    public init(
        id: String = "e-\(UUID().uuidString.prefix(8).lowercased())",
        fromNode: String,
        toNode: String,
        fromSide: PortSide = .auto,
        toSide: PortSide = .auto,
        label: String? = nil,
        color: SemanticColor? = nil,
        customHex: String? = nil,
        routing: EdgeRouting = .orthogonal,
        lineStyle: EdgeLineStyle = .solid,
        fromArrow: ArrowHead = .none,
        toArrow: ArrowHead = .arrow,
        animated: Bool = false,
        strokeWidth: Double = 1.75,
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

    public func resolvedColor(for theme: ThemeMode) -> RGBAColor {
        if let customHex, !customHex.isEmpty {
            return RGBAColor(hex: customHex)
        }
        if let color {
            return color.accent(for: theme)
        }
        return BlueprintPalette.palette(for: theme).edgeDefault
    }

    enum CodingKeys: String, CodingKey {
        case id, fromNode, toNode, fromSide, toSide, fromEnd, toEnd
        case label, color, customHex, routing, lineStyle, fromArrow, toArrow
        case animated, strokeWidth, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? "e-\(UUID().uuidString.prefix(8).lowercased())"
        self.fromNode = try c.decode(String.self, forKey: .fromNode)
        self.toNode = try c.decode(String.self, forKey: .toNode)
        self.fromSide = try c.decodeIfPresent(PortSide.self, forKey: .fromSide) ?? .auto
        self.toSide = try c.decodeIfPresent(PortSide.self, forKey: .toSide) ?? .auto
        self.label = try c.decodeIfPresent(String.self, forKey: .label)

        if let rawColor = try c.decodeIfPresent(String.self, forKey: .color) {
            if rawColor.hasPrefix("#") {
                self.color = nil
                self.customHex = rawColor
            } else {
                self.color = SemanticColor.from(jsonCanvasColor: rawColor)
                self.customHex = try c.decodeIfPresent(String.self, forKey: .customHex)
            }
        } else {
            self.color = nil
            self.customHex = try c.decodeIfPresent(String.self, forKey: .customHex)
        }

        self.routing = try c.decodeIfPresent(EdgeRouting.self, forKey: .routing) ?? .orthogonal
        self.lineStyle = try c.decodeIfPresent(EdgeLineStyle.self, forKey: .lineStyle) ?? .solid

        if let fa = try c.decodeIfPresent(ArrowHead.self, forKey: .fromArrow) {
            self.fromArrow = fa
        } else if let jcFromEnd = try c.decodeIfPresent(String.self, forKey: .fromEnd) {
            self.fromArrow = jcFromEnd == "arrow" ? .arrow : .none
        } else {
            self.fromArrow = .none
        }

        if let ta = try c.decodeIfPresent(ArrowHead.self, forKey: .toArrow) {
            self.toArrow = ta
        } else if let jcToEnd = try c.decodeIfPresent(String.self, forKey: .toEnd) {
            self.toArrow = jcToEnd == "none" ? .none : .arrow
        } else {
            self.toArrow = .arrow
        }

        self.animated = try c.decodeIfPresent(Bool.self, forKey: .animated) ?? false
        self.strokeWidth = try c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 1.75
        self.metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(fromNode, forKey: .fromNode)
        try c.encode(toNode, forKey: .toNode)
        if fromSide != .auto { try c.encode(fromSide, forKey: .fromSide) }
        if toSide != .auto { try c.encode(toSide, forKey: .toSide) }
        try c.encodeIfPresent(label, forKey: .label)
        if let color { try c.encode(color.rawValue, forKey: .color) }
        try c.encodeIfPresent(customHex, forKey: .customHex)
        try c.encode(routing, forKey: .routing)
        if lineStyle != .solid { try c.encode(lineStyle, forKey: .lineStyle) }
        if fromArrow != .none {
            try c.encode(fromArrow, forKey: .fromArrow)
            try c.encode(fromArrow == .none ? "none" : "arrow", forKey: .fromEnd)
        }
        try c.encode(toArrow, forKey: .toArrow)
        try c.encode(toArrow == .none ? "none" : "arrow", forKey: .toEnd)
        if animated { try c.encode(animated, forKey: .animated) }
        if abs(strokeWidth - 1.75) > 0.01 { try c.encode(strokeWidth, forKey: .strokeWidth) }
        if let metadata, !metadata.isEmpty { try c.encode(metadata, forKey: .metadata) }
    }
}
