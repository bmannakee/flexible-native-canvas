import Foundation

public enum BlueprintIPCConstants {
    public static var defaultSocketPath: String {
        if let env = ProcessInfo.processInfo.environment["BLUEPRINT_SOCKET"], !env.isEmpty {
            return env
        }
        return "/tmp/blueprint-canvas.sock"
    }
}

public enum IPCCommand: String, Codable, Sendable {
    case ping
    case getStatus
    case listTabs
    case newTab
    case closeTab
    case switchTab
    case getDocument
    case applyBatch
    case autoLayout
    case focusNodes
    case highlight
    case openFile
    case saveFile
    case scanRepo
    case exportDocument
    case setTheme
}

public struct IPCRequest: Codable, Sendable {
    public var id: String
    public var command: IPCCommand
    /// Optional target canvas tab (tab ID, file path, filename, or document title). Defaults to active tab.
    public var canvas: String?
    public var batch: BatchMutation?
    public var layout: LayoutOptions?
    public var nodeIds: [String]?
    public var edgeIds: [String]?
    public var filePath: String?
    public var title: String?
    public var exportFormat: String?
    public var detailLevel: RepoDetailLevel?
    public var fitView: Bool?
    public var background: Bool?
    public var theme: ThemeMode?
    public var color: SemanticColor?
    public var sourceAgent: String?

    public init(
        id: String = UUID().uuidString,
        command: IPCCommand,
        canvas: String? = nil,
        batch: BatchMutation? = nil,
        layout: LayoutOptions? = nil,
        nodeIds: [String]? = nil,
        edgeIds: [String]? = nil,
        filePath: String? = nil,
        title: String? = nil,
        exportFormat: String? = nil,
        detailLevel: RepoDetailLevel? = nil,
        fitView: Bool? = nil,
        background: Bool? = nil,
        theme: ThemeMode? = nil,
        color: SemanticColor? = nil,
        sourceAgent: String? = nil
    ) {
        self.id = id
        self.command = command
        self.canvas = canvas
        self.batch = batch
        self.layout = layout
        self.nodeIds = nodeIds
        self.edgeIds = edgeIds
        self.filePath = filePath
        self.title = title
        self.exportFormat = exportFormat
        self.detailLevel = detailLevel
        self.fitView = fitView
        self.background = background
        self.theme = theme
        self.color = color
        self.sourceAgent = sourceAgent
    }
}

public struct TabStatusInfo: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var filePath: String?
    public var nodeCount: Int
    public var edgeCount: Int
    public var revision: Int
    public var isDirty: Bool
    public var isActive: Bool

    public init(
        id: String,
        title: String,
        filePath: String?,
        nodeCount: Int,
        edgeCount: Int,
        revision: Int,
        isDirty: Bool,
        isActive: Bool
    ) {
        self.id = id
        self.title = title
        self.filePath = filePath
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.revision = revision
        self.isDirty = isDirty
        self.isActive = isActive
    }
}

public struct IPCStatusInfo: Codable, Sendable {
    public var running: Bool
    public var activeTabId: String?
    public var title: String
    public var filePath: String?
    public var nodeCount: Int
    public var edgeCount: Int
    public var revision: Int
    public var theme: ThemeMode
    public var tabs: [TabStatusInfo]?

    public init(
        running: Bool,
        activeTabId: String? = nil,
        title: String,
        filePath: String?,
        nodeCount: Int,
        edgeCount: Int,
        revision: Int,
        theme: ThemeMode,
        tabs: [TabStatusInfo]? = nil
    ) {
        self.running = running
        self.activeTabId = activeTabId
        self.title = title
        self.filePath = filePath
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.revision = revision
        self.theme = theme
        self.tabs = tabs
    }
}

public struct IPCResponse: Codable, Sendable {
    public var id: String
    public var ok: Bool
    public var error: String?
    public var tabId: String?
    public var status: IPCStatusInfo?
    public var document: CanvasDocument?
    public var mutation: MutationResult?
    public var exportedText: String?
    public var exportedPath: String?

    public init(
        id: String,
        ok: Bool,
        error: String? = nil,
        tabId: String? = nil,
        status: IPCStatusInfo? = nil,
        document: CanvasDocument? = nil,
        mutation: MutationResult? = nil,
        exportedText: String? = nil,
        exportedPath: String? = nil
    ) {
        self.id = id
        self.ok = ok
        self.error = error
        self.tabId = tabId
        self.status = status
        self.document = document
        self.mutation = mutation
        self.exportedText = exportedText
        self.exportedPath = exportedPath
    }
}
