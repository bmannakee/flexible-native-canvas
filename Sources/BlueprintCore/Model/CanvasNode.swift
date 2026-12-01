import Foundation

public struct Point2D: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2D(x: 0, y: 0)

    public func distance(to other: Point2D) -> Double {
        hypot(x - other.x, y - other.y)
    }

    public static func + (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    public static func * (lhs: Point2D, rhs: Double) -> Point2D {
        Point2D(x: lhs.x * rhs, y: lhs.y * rhs)
    }
}

public struct Rect2D: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var center: Point2D { Point2D(x: midX, y: midY) }

    public func contains(_ p: Point2D) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func intersects(_ other: Rect2D) -> Bool {
        !(maxX < other.minX || minX > other.maxX || maxY < other.minY || minY > other.maxY)
    }

    public func insetBy(dx: Double, dy: Double) -> Rect2D {
        Rect2D(x: x + dx, y: y + dy, width: max(0, width - dx * 2), height: max(0, height - dy * 2))
    }

    public func union(_ other: Rect2D) -> Rect2D {
        let nx = min(minX, other.minX)
        let ny = min(minY, other.minY)
        let mx = max(maxX, other.maxX)
        let my = max(maxY, other.maxY)
        return Rect2D(x: nx, y: ny, width: mx - nx, height: my - ny)
    }
}

public enum NodeKind: String, Codable, Sendable, CaseIterable {
    // Code & Architecture
    case module
    case service
    case file
    case symbol
    case codeSnippet
    case database
    case api

    // State Diagrams
    case state
    case initialState
    case finalState
    case decision

    // General Design
    case rect
    case note
    case frame
    case markdown

    public var isContainer: Bool {
        self == .module || self == .frame
    }

    public var displayName: String {
        switch self {
        case .module: return "Module"
        case .service: return "Service"
        case .file: return "File"
        case .symbol: return "Symbol"
        case .codeSnippet: return "Code Snippet"
        case .database: return "Database"
        case .api: return "API / Endpoint"
        case .state: return "State"
        case .initialState: return "Initial State"
        case .finalState: return "Final State"
        case .decision: return "Decision"
        case .rect: return "Component"
        case .note: return "Note"
        case .frame: return "Frame"
        case .markdown: return "Markdown"
        }
    }

    public var shortBadge: String {
        switch self {
        case .module: return "MOD"
        case .service: return "SVC"
        case .file: return "FILE"
        case .symbol: return "SYM"
        case .codeSnippet: return "CODE"
        case .database: return "DB"
        case .api: return "API"
        case .state: return "STATE"
        case .initialState: return "INIT"
        case .finalState: return "END"
        case .decision: return "IF"
        case .rect: return "NODE"
        case .note: return "NOTE"
        case .frame: return "FRAME"
        case .markdown: return "MD"
        }
    }

    public var defaultShape: NodeShape {
        switch self {
        case .module, .frame: return .container
        case .service, .rect, .api: return .blueprint
        case .file, .symbol, .codeSnippet, .markdown: return .rounded
        case .database: return .cylinder
        case .state: return .pill
        case .initialState: return .circle
        case .finalState: return .doubleCircle
        case .decision: return .diamond
        case .note: return .note
        }
    }

    public var defaultColor: SemanticColor {
        switch self {
        case .module: return .blue
        case .service: return .cyan
        case .file: return .slate
        case .symbol: return .teal
        case .codeSnippet: return .cyan
        case .database: return .amber
        case .api: return .emerald
        case .state: return .violet
        case .initialState: return .emerald
        case .finalState: return .rose
        case .decision: return .amber
        case .rect: return .cyan
        case .note: return .amber
        case .frame: return .slate
        case .markdown: return .slate
        }
    }

    public var defaultSize: (width: Double, height: Double) {
        switch self {
        case .module, .frame: return (420, 280)
        case .service, .api, .rect: return (230, 86)
        case .file: return (240, 76)
        case .symbol: return (240, 84)
        case .codeSnippet: return (320, 160)
        case .database: return (190, 96)
        case .state: return (180, 68)
        case .initialState, .finalState: return (44, 44)
        case .decision: return (136, 92)
        case .note: return (220, 120)
        case .markdown: return (280, 150)
        }
    }
}

public enum NodeShape: String, Codable, Sendable, CaseIterable {
    case blueprint     // Crisp technical box with subtle corner accents
    case rounded       // Clean rounded rectangle
    case pill          // Stadium / state pill
    case diamond       // Decision rhombus
    case circle        // Initial state / dot
    case doubleCircle  // Final state bullseye
    case cylinder      // Database / storage
    case container     // Dashed/solid module container with header bar
    case note          // Folded-corner technical annotation card

    public var shaderShapeID: UInt32 {
        switch self {
        case .blueprint: return 0
        case .rounded: return 1
        case .pill: return 2
        case .diamond: return 3
        case .circle: return 4
        case .doubleCircle: return 5
        case .cylinder: return 6
        case .container: return 7
        case .note: return 8
        }
    }
}

public struct CodeReference: Codable, Sendable, Equatable, Hashable {
    public var path: String
    public var line: Int?
    public var endLine: Int?
    public var symbol: String?
    public var language: String?

    public init(
        path: String,
        line: Int? = nil,
        endLine: Int? = nil,
        symbol: String? = nil,
        language: String? = nil
    ) {
        self.path = path
        self.line = line
        self.endLine = endLine
        self.symbol = symbol
        self.language = language
    }

    public var displayBadge: String {
        let filename = (path as NSString).lastPathComponent
        if let line {
            return "\(filename):\(line)"
        }
        return filename
    }
}

public struct CanvasNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var kind: NodeKind
    public var shape: NodeShape
    public var title: String
    public var subtitle: String?
    public var body: String?
    public var language: String?
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var color: SemanticColor
    public var customHex: String?
    public var codeRef: CodeReference?
    public var parentId: String?
    public var tags: [String]
    public var collapsed: Bool
    public var locked: Bool
    public var pinned: Bool
    public var zIndex: Int
    public var metadata: [String: String]?

    public init(
        id: String = UUID().uuidString.prefix(8).lowercased().description,
        kind: NodeKind = .service,
        shape: NodeShape? = nil,
        title: String,
        subtitle: String? = nil,
        body: String? = nil,
        language: String? = nil,
        x: Double = 0,
        y: Double = 0,
        width: Double? = nil,
        height: Double? = nil,
        color: SemanticColor? = nil,
        customHex: String? = nil,
        codeRef: CodeReference? = nil,
        parentId: String? = nil,
        tags: [String] = [],
        collapsed: Bool = false,
        locked: Bool = false,
        pinned: Bool = false,
        zIndex: Int = 0,
        metadata: [String: String]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.shape = shape ?? kind.defaultShape
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.language = language
        self.x = x
        self.y = y
        let defaults = kind.defaultSize
        self.width = width ?? defaults.width
        self.height = height ?? defaults.height
        self.color = color ?? kind.defaultColor
        self.customHex = customHex
        self.codeRef = codeRef
        self.parentId = parentId
        self.tags = tags
        self.collapsed = collapsed
        self.locked = locked
        self.pinned = pinned
        self.zIndex = zIndex
        self.metadata = metadata
    }

    public var frame: Rect2D {
        Rect2D(x: x, y: y, width: width, height: height)
    }

    public var center: Point2D {
        Point2D(x: x + width * 0.5, y: y + height * 0.5)
    }

    public func resolvedAccentColor(for theme: ThemeMode) -> RGBAColor {
        if let customHex, !customHex.isEmpty {
            return RGBAColor(hex: customHex)
        }
        return color.accent(for: theme)
    }

    public func resolvedFillColor(for theme: ThemeMode) -> RGBAColor {
        if let customHex, !customHex.isEmpty {
            let accent = RGBAColor(hex: customHex)
            return theme == .blueprintDark
                ? RGBAColor(r: 0.068 + accent.r * 0.06, g: 0.092 + accent.g * 0.06, b: 0.14 + accent.b * 0.06, a: kind.isContainer ? 0.62 : 0.96)
                : RGBAColor(r: 0.96 + accent.r * 0.03, g: 0.97 + accent.g * 0.02, b: 0.99, a: kind.isContainer ? 0.68 : 0.98)
        }
        return color.fill(for: theme, isContainer: kind.isContainer)
    }

    public func portPoint(for side: PortSide, offsetFraction: Double = 0.5) -> Point2D {
        let f = max(0.12, min(0.88, offsetFraction))
        switch side {
        case .top:
            return Point2D(x: x + width * f, y: y)
        case .right:
            return Point2D(x: x + width, y: y + height * f)
        case .bottom:
            return Point2D(x: x + width * f, y: y + height)
        case .left:
            return Point2D(x: x, y: y + height * f)
        case .auto:
            return center
        }
    }

    // Custom Codable so both rich Blueprint JSON and standard JSON Canvas 1.0 nodes decode cleanly!
    enum CodingKeys: String, CodingKey {
        case id, type, kind, shape, title, subtitle, body, text, label, file, language
        case x, y, width, height, color, customHex, codeRef, parentId, tags, collapsed, locked, pinned, pin, zIndex, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.prefix(8).lowercased().description

        let jcType = try c.decodeIfPresent(String.self, forKey: .type)
        let decodedKind: NodeKind
        if let explicit = try c.decodeIfPresent(NodeKind.self, forKey: .kind) {
            decodedKind = explicit
        } else if jcType == "group" {
            decodedKind = .module
        } else if jcType == "file" {
            decodedKind = .file
        } else if jcType == "text" {
            decodedKind = .markdown
        } else {
            decodedKind = .service
        }
        self.kind = decodedKind
        self.shape = try c.decodeIfPresent(NodeShape.self, forKey: .shape) ?? decodedKind.defaultShape

        let jcFile = try c.decodeIfPresent(String.self, forKey: .file)
        let jcText = try c.decodeIfPresent(String.self, forKey: .text)
        let jcLabel = try c.decodeIfPresent(String.self, forKey: .label)

        let explicitTitle = try c.decodeIfPresent(String.self, forKey: .title)
        if let t = explicitTitle {
            self.title = t
        } else if let l = jcLabel {
            self.title = l
        } else if let f = jcFile {
            self.title = (f as NSString).lastPathComponent
        } else if let txt = jcText {
            let firstLine = txt.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "Node"
            self.title = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        } else {
            self.title = self.id
        }

        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        // Only fall back to JSON Canvas `text` as body when decoding a pure JSON Canvas node (no Blueprint `title`)
        self.body = try c.decodeIfPresent(String.self, forKey: .body) ?? (explicitTitle == nil && jcType == "text" ? jcText : nil)
        self.language = try c.decodeIfPresent(String.self, forKey: .language)

        self.x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        self.y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        let defaults = decodedKind.defaultSize
        self.width = try c.decodeIfPresent(Double.self, forKey: .width) ?? defaults.width
        self.height = try c.decodeIfPresent(Double.self, forKey: .height) ?? defaults.height

        if let rawColor = try c.decodeIfPresent(String.self, forKey: .color) {
            if rawColor.hasPrefix("#") {
                self.color = decodedKind.defaultColor
                self.customHex = rawColor
            } else {
                self.color = SemanticColor.from(jsonCanvasColor: rawColor) ?? decodedKind.defaultColor
                self.customHex = try c.decodeIfPresent(String.self, forKey: .customHex)
            }
        } else {
            self.color = decodedKind.defaultColor
            self.customHex = try c.decodeIfPresent(String.self, forKey: .customHex)
        }

        if let explicitRef = try c.decodeIfPresent(CodeReference.self, forKey: .codeRef) {
            self.codeRef = explicitRef
        } else if let jcFile {
            self.codeRef = CodeReference(path: jcFile)
        } else {
            self.codeRef = nil
        }

        self.parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        self.locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        let decodedPin = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? (try c.decodeIfPresent(Bool.self, forKey: .pin)) ?? false
        self.pinned = decodedPin
        self.zIndex = try c.decodeIfPresent(Int.self, forKey: .zIndex) ?? (decodedKind.isContainer ? -10 : 0)
        self.metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        // Emit standard JSON Canvas `type` for ecosystem interoperability!
        let jcType: String
        if kind.isContainer {
            jcType = "group"
        } else if codeRef != nil && kind == .file {
            jcType = "file"
        } else {
            jcType = "text"
        }
        try c.encode(jcType, forKey: .type)
        try c.encode(kind, forKey: .kind)
        try c.encode(shape, forKey: .shape)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(subtitle, forKey: .subtitle)
        try c.encodeIfPresent(body, forKey: .body)
        if jcType == "group" {
            try c.encode(title, forKey: .label)
        } else if jcType == "file", let path = codeRef?.path {
            try c.encode(path, forKey: .file)
        } else {
            let combined = [title, body].compactMap { $0 }.joined(separator: "\n")
            try c.encode(combined, forKey: .text)
        }
        try c.encodeIfPresent(language, forKey: .language)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(color.rawValue, forKey: .color)
        try c.encodeIfPresent(customHex, forKey: .customHex)
        try c.encodeIfPresent(codeRef, forKey: .codeRef)
        try c.encodeIfPresent(parentId, forKey: .parentId)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        if collapsed { try c.encode(collapsed, forKey: .collapsed) }
        if locked { try c.encode(locked, forKey: .locked) }
        if pinned { try c.encode(pinned, forKey: .pinned) }
        if zIndex != 0 { try c.encode(zIndex, forKey: .zIndex) }
        if let metadata, !metadata.isEmpty { try c.encode(metadata, forKey: .metadata) }
    }
}
