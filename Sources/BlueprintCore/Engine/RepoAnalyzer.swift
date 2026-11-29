import Foundation

public enum RepoDetailLevel: String, Codable, Sendable, CaseIterable {
    /// One card per source file inside module containers, annotated with AST symbols & AST-derived edges.
    case files
    /// Promotes major classes, structs, actors, protocols, interfaces, traits & components to first-class symbol nodes.
    case symbols
}

public struct RepoScanOptions: Sendable {
    public var maxFiles: Int
    public var maxModules: Int
    public var maxSymbolsPerModule: Int
    public var detailLevel: RepoDetailLevel
    public var direction: LayoutDirection

    public init(
        maxFiles: Int = 60,
        maxModules: Int = 14,
        maxSymbolsPerModule: Int = 16,
        detailLevel: RepoDetailLevel = .files,
        direction: LayoutDirection = .topToBottom
    ) {
        self.maxFiles = maxFiles
        self.maxModules = maxModules
        self.maxSymbolsPerModule = maxSymbolsPerModule
        self.detailLevel = detailLevel
        self.direction = direction
    }
}

/// Scans a local code repository using `CodeASTExtractor` and builds a laid-out architectural Blueprint
/// with module groups, AST-extracted file/symbol cards with exact `file:line` references, and real
/// inheritance/conformance, type-usage, and import dependency edges.
public enum RepoAnalyzer {
    private static let ignoredDirs: Set<String> = [
        ".git", ".build", "node_modules", "dist", "build", "target", ".next",
        ".venv", "venv", "__pycache__", "DerivedData", "Pods", ".swiftpm", "vendor", ".idea"
    ]

    private static let supportedExts: [String: String] = [
        "swift": "swift",
        "ts": "typescript",
        "tsx": "typescript",
        "js": "javascript",
        "jsx": "javascript",
        "py": "python",
        "rs": "rust",
        "go": "go"
    ]

    private static let moduleColors: [SemanticColor] = [
        .cyan, .blue, .emerald, .violet, .amber, .teal, .orange, .rose
    ]

    private struct ScannedFile {
        let relPath: String
        let absPath: String
        let moduleName: String
        let fileName: String
        let stem: String
        let language: String
        let ast: FileAST
    }

    public static func scan(directory url: URL, options: RepoScanOptions = RepoScanOptions()) throws -> CanvasDocument {
        let fm = FileManager.default
        let rootURL = url.standardizedFileURL
        let rootPath = rootURL.path

        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CanvasDocument(title: rootURL.lastPathComponent, repoRoot: rootPath)
        }

        var files: [ScannedFile] = []

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                if ignoredDirs.contains(name) {
                    enumerator.skipDescendants()
                }
                continue
            }

            let ext = itemURL.pathExtension.lowercased()
            guard let language = supportedExts[ext] else { continue }

            let relPath = itemURL.path.hasPrefix(rootPath + "/")
                ? String(itemURL.path.dropFirst(rootPath.count + 1))
                : name

            let components = relPath.split(separator: "/").map(String.init)
            let moduleName: String
            if components.count >= 3 && (components[0] == "Sources" || components[0] == "src" || components[0] == "packages" || components[0] == "apps") {
                moduleName = components[1]
            } else if components.count >= 2 {
                moduleName = components[0]
            } else {
                moduleName = "Root"
            }

            let content = (try? String(contentsOf: itemURL, encoding: .utf8)) ?? ""
            let ast = CodeASTExtractor.extract(source: content, language: language)

            files.append(ScannedFile(
                relPath: relPath,
                absPath: itemURL.path,
                moduleName: moduleName,
                fileName: name,
                stem: itemURL.deletingPathExtension().lastPathComponent,
                language: language,
                ast: ast
            ))

            if files.count >= options.maxFiles { break }
        }

        let grouped = Dictionary(grouping: files, by: \.moduleName)
        let sortedModules = grouped.keys.sorted().prefix(options.maxModules)

        var nodes: [CanvasNode] = []
        var edges: [CanvasEdge] = []
        var moduleIdByName: [String: String] = [:]

        switch options.detailLevel {
        case .files:
            buildFilesGraph(
                sortedModules: Array(sortedModules),
                grouped: grouped,
                nodes: &nodes,
                edges: &edges,
                moduleIdByName: &moduleIdByName
            )
        case .symbols:
            buildSymbolsGraph(
                sortedModules: Array(sortedModules),
                grouped: grouped,
                maxSymbolsPerModule: options.maxSymbolsPerModule,
                nodes: &nodes,
                edges: &edges,
                moduleIdByName: &moduleIdByName
            )
        }

        var doc = CanvasDocument(
            title: "\(rootURL.lastPathComponent) — \(options.detailLevel == .symbols ? "AST Symbol Map" : "Architecture")",
            theme: .blueprintDark,
            repoRoot: rootPath,
            nodes: nodes,
            edges: edges,
            metadata: [
                "generatedBy": "BlueprintRepoAnalyzer",
                "detailLevel": options.detailLevel.rawValue
            ]
        )

        LayoutEngine.apply(
            to: &doc,
            options: LayoutOptions(
                algorithm: .hierarchical,
                direction: options.direction,
                nodeSpacing: 36,
                rankSpacing: 88,
                groupPadding: 34,
                snapToGrid: 20
            )
        )

        return doc
    }

    // MARK: - File-Level Graph with Deep AST Annotations & Dependencies

    private static func buildFilesGraph(
        sortedModules: [String],
        grouped: [String: [ScannedFile]],
        nodes: inout [CanvasNode],
        edges: inout [CanvasEdge],
        moduleIdByName: inout [String: String]
    ) {
        var fileIdByStem: [String: String] = [:]
        var fileIdByRelPath: [String: String] = [:]
        var definingFileBySymbol: [String: String] = [:]
        var allScanned: [ScannedFile] = []

        for (mIdx, modName) in sortedModules.enumerated() {
            let modId = "mod-\(sanitizeId(modName))"
            moduleIdByName[modName] = modId
            let color = moduleColors[mIdx % moduleColors.count]
            let modFiles = (grouped[modName] ?? []).sorted { $0.relPath < $1.relPath }
            allScanned.append(contentsOf: modFiles)

            let totalSymbols = modFiles.reduce(0) { $0 + $1.ast.symbols.count }
            nodes.append(CanvasNode(
                id: modId,
                kind: .module,
                title: modName,
                subtitle: "\(modFiles.count) files · \(totalSymbols) symbols",
                color: color,
                zIndex: -10
            ))

            for file in modFiles {
                let fid = "file-\(sanitizeId(file.relPath))"
                fileIdByStem[file.stem] = fid
                fileIdByRelPath[file.relPath] = fid

                // Map primary AST type declarations -> defining file ID for accurate cross-file resolution
                for sym in file.ast.symbols where sym.kind.isTypeContainer || sym.visibility == .public {
                    if definingFileBySymbol[sym.name] == nil {
                        definingFileBySymbol[sym.name] = fid
                    }
                }

                let topSymbols = prioritizedSymbols(file.ast.symbols)
                let primary = topSymbols.first
                let summaryLines = topSymbols.prefix(4).map(\.summaryLine)
                let bodyText = summaryLines.isEmpty ? nil : summaryLines.joined(separator: "\n")
                let totalFns = file.ast.symbols.reduce(0) { $0 + $1.members.count + ($1.kind == .function ? 1 : 0) }
                let subtitle = "\(file.language) · \(file.ast.lineCount) loc" + (totalFns > 0 ? " · \(totalFns) fn" : "")

                let maxLineChars = max(file.fileName.count, summaryLines.map(\.count).max() ?? 16)
                let w = max(230.0, min(330.0, Double(maxLineChars) * 6.8 + 44.0))
                let h = max(78.0, min(148.0, 66.0 + Double(summaryLines.count) * 15.5))

                nodes.append(CanvasNode(
                    id: fid,
                    kind: topSymbols.isEmpty ? .file : .symbol,
                    shape: .blueprint,
                    title: file.fileName,
                    subtitle: subtitle,
                    body: bodyText,
                    language: file.language,
                    width: w,
                    height: h,
                    color: color,
                    codeRef: CodeReference(
                        path: file.relPath,
                        line: primary?.line ?? 1,
                        endLine: primary?.endLine,
                        symbol: primary?.name,
                        language: file.language
                    ),
                    parentId: modId,
                    tags: [file.language, modName] + topSymbols.prefix(3).map(\.kind.rawValue)
                ))
            }
        }

        // Resolve AST edges: (1) Conformance/Inheritance, (2) Cross-file AST Type Usage, (3) Imports
        var seenEdges = Set<String>()
        var edgeCounter = 0

        for file in allScanned {
            guard let srcId = fileIdByRelPath[file.relPath] else { continue }

            // 1. Inheritance / Protocol Conformance edges (highest semantic priority)
            for sym in file.ast.symbols {
                for superType in sym.supertypes {
                    if let dstId = definingFileBySymbol[superType], dstId != srcId {
                        let key = "\(srcId)->\(dstId)"
                        if seenEdges.insert(key).inserted {
                            edgeCounter += 1
                            edges.append(CanvasEdge(
                                id: "e-conf-\(edgeCounter)",
                                fromNode: srcId,
                                toNode: dstId,
                                label: "conforms \(superType)",
                                color: .violet,
                                routing: .orthogonal,
                                lineStyle: .solid
                            ))
                        }
                    }
                }
            }

            // 2. Explicit Imports (file-level or module-level)
            for imp in file.ast.imports {
                // Check named imported symbols first
                var matchedSymbol = false
                for impSym in imp.symbols {
                    if let dstId = definingFileBySymbol[impSym], dstId != srcId {
                        let key = "\(srcId)->\(dstId)"
                        if seenEdges.insert(key).inserted {
                            edgeCounter += 1
                            edges.append(CanvasEdge(
                                id: "e-imp-\(edgeCounter)",
                                fromNode: srcId,
                                toNode: dstId,
                                label: impSym,
                                color: .teal,
                                routing: .orthogonal,
                                lineStyle: .solid
                            ))
                        }
                        matchedSymbol = true
                    }
                }
                if matchedSymbol { continue }

                let lastSeg = (imp.module as NSString).lastPathComponent
                let stem = (lastSeg as NSString).deletingPathExtension
                if let dstId = fileIdByStem[stem], dstId != srcId {
                    let key = "\(srcId)->\(dstId)"
                    if seenEdges.insert(key).inserted {
                        edgeCounter += 1
                        edges.append(CanvasEdge(
                            id: "e-imp-\(edgeCounter)",
                            fromNode: srcId,
                            toNode: dstId,
                            color: .teal,
                            routing: .orthogonal,
                            lineStyle: .solid
                        ))
                    }
                } else if let dstModId = moduleIdByName[imp.module],
                          let srcModId = moduleIdByName[file.moduleName],
                          dstModId != srcModId {
                    let key = "\(srcModId)->\(dstModId)"
                    if seenEdges.insert(key).inserted {
                        edgeCounter += 1
                        edges.append(CanvasEdge(
                            id: "e-mod-\(edgeCounter)",
                            fromNode: srcModId,
                            toNode: dstModId,
                            label: "imports",
                            color: .cyan,
                            routing: .orthogonal,
                            lineStyle: .dashed,
                            animated: true
                        ))
                    }
                }
            }

            // 3. Cross-file AST type reference edges (e.g., GraphEngine -> LayoutEngine, EdgeRouter)
            // Cap outgoing type-ref edges per file to keep architecture diagrams clean & scannable.
            var usageCount = 0
            let sortedRefs = file.ast.referencedTypes.sorted()
            for refType in sortedRefs {
                if usageCount >= 5 { break }
                guard let dstId = definingFileBySymbol[refType], dstId != srcId else { continue }
                let key = "\(srcId)->\(dstId)"
                if seenEdges.insert(key).inserted {
                    usageCount += 1
                    edgeCounter += 1
                    edges.append(CanvasEdge(
                        id: "e-use-\(edgeCounter)",
                        fromNode: srcId,
                        toNode: dstId,
                        color: .slate,
                        routing: .orthogonal,
                        lineStyle: .solid
                    ))
                }
            }
        }
    }

    // MARK: - Symbol-Level AST Graph (First-Class Struct/Class/Protocol/Interface Cards)

    private static func buildSymbolsGraph(
        sortedModules: [String],
        grouped: [String: [ScannedFile]],
        maxSymbolsPerModule: Int,
        nodes: inout [CanvasNode],
        edges: inout [CanvasEdge],
        moduleIdByName: inout [String: String]
    ) {
        struct SymbolRecord {
            let nodeId: String
            let file: ScannedFile
            let symbol: ASTSymbol
        }

        var records: [SymbolRecord] = []
        var nodeIdBySymbolName: [String: String] = [:]

        for (mIdx, modName) in sortedModules.enumerated() {
            let modId = "mod-\(sanitizeId(modName))"
            moduleIdByName[modName] = modId
            let modColor = moduleColors[mIdx % moduleColors.count]
            let modFiles = (grouped[modName] ?? []).sorted { $0.relPath < $1.relPath }

            var moduleCandidates: [(file: ScannedFile, symbol: ASTSymbol)] = []
            for f in modFiles {
                for s in prioritizedSymbols(f.ast.symbols) {
                    moduleCandidates.append((f, s))
                }
            }
            let picked = Array(moduleCandidates.prefix(maxSymbolsPerModule))

            nodes.append(CanvasNode(
                id: modId,
                kind: .module,
                title: modName,
                subtitle: "\(picked.count) symbols · \(modFiles.count) files",
                color: modColor,
                zIndex: -10
            ))

            for item in picked {
                let s = item.symbol
                let nid = "sym-\(sanitizeId(modName))-\(sanitizeId(s.name))"
                if nodeIdBySymbolName[s.name] == nil {
                    nodeIdBySymbolName[s.name] = nid
                }

                let subtitle: String
                if !s.supertypes.isEmpty {
                    subtitle = "\(s.kind.rawValue) : \(s.supertypes.prefix(2).joined(separator: ", "))"
                } else if !s.attributes.isEmpty {
                    subtitle = "\(s.attributes.prefix(2).joined(separator: " ")) \(s.kind.rawValue)"
                } else {
                    subtitle = "\(s.visibility.rawValue) \(s.kind.rawValue)"
                }

                let memberNames = s.members
                    .filter { $0.visibility != .private }
                    .prefix(4)
                    .map { ($0.isAsync ? "async " : "") + $0.name + "()" }
                let fallbackMembers = memberNames.isEmpty
                    ? s.members.prefix(4).map { $0.name + "()" }
                    : memberNames
                let bodyText = fallbackMembers.isEmpty ? s.signature : fallbackMembers.joined(separator: "\n")

                let color: SemanticColor
                switch s.kind {
                case .protocol, .interface, .trait: color = .violet
                case .actor, .class: color = .cyan
                case .struct, .component: color = modColor
                case .enum: color = .amber
                default: color = .teal
                }

                let maxChars = max(s.name.count, subtitle.count, fallbackMembers.map(\.count).max() ?? 14)
                let w = max(215.0, min(320.0, Double(maxChars) * 6.8 + 44.0))
                let h = max(76.0, min(146.0, 64.0 + Double(fallbackMembers.count) * 15.0))

                nodes.append(CanvasNode(
                    id: nid,
                    kind: .symbol,
                    shape: (s.kind == .protocol || s.kind == .interface || s.kind == .trait) ? .rounded : .blueprint,
                    title: s.name,
                    subtitle: subtitle,
                    body: bodyText,
                    language: item.file.language,
                    width: w,
                    height: h,
                    color: color,
                    codeRef: CodeReference(
                        path: item.file.relPath,
                        line: s.line,
                        endLine: s.endLine,
                        symbol: s.name,
                        language: item.file.language
                    ),
                    parentId: modId,
                    tags: [item.file.language, s.kind.rawValue, modName]
                ))
                records.append(SymbolRecord(nodeId: nid, file: item.file, symbol: s))
            }
        }

        // Symbol-to-symbol conformance & type-usage edges
        var seenEdges = Set<String>()
        var edgeCounter = 0

        for rec in records {
            for st in rec.symbol.supertypes {
                guard let dstId = nodeIdBySymbolName[st], dstId != rec.nodeId else { continue }
                let key = "\(rec.nodeId)->\(dstId)"
                if seenEdges.insert(key).inserted {
                    edgeCounter += 1
                    edges.append(CanvasEdge(
                        id: "e-sym-conf-\(edgeCounter)",
                        fromNode: rec.nodeId,
                        toNode: dstId,
                        label: "conforms",
                        color: .violet,
                        routing: .orthogonal,
                        lineStyle: .solid
                    ))
                }
            }

            var refCount = 0
            for ref in rec.symbol.referencedTypes.sorted() {
                if refCount >= 4 { break }
                guard let dstId = nodeIdBySymbolName[ref], dstId != rec.nodeId else { continue }
                let key = "\(rec.nodeId)->\(dstId)"
                if seenEdges.insert(key).inserted {
                    refCount += 1
                    edgeCounter += 1
                    edges.append(CanvasEdge(
                        id: "e-sym-use-\(edgeCounter)",
                        fromNode: rec.nodeId,
                        toNode: dstId,
                        color: .cyan,
                        routing: .orthogonal,
                        lineStyle: .solid
                    ))
                }
            }
        }
    }

    private static func prioritizedSymbols(_ symbols: [ASTSymbol]) -> [ASTSymbol] {
        symbols.sorted { a, b in
            let scoreA = symbolPriority(a)
            let scoreB = symbolPriority(b)
            if scoreA != scoreB { return scoreA > scoreB }
            return a.line < b.line
        }
    }

    private static func symbolPriority(_ s: ASTSymbol) -> Int {
        var score = 0
        if s.visibility == .public { score += 10 }
        if s.kind.isTypeContainer { score += 8 }
        score += min(6, s.members.count)
        return score
    }

    private static func sanitizeId(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }.reduce("") { $0 + String($1) }
    }
}
