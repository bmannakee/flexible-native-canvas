import Foundation

public struct RepoScanOptions: Sendable {
    public var maxFiles: Int
    public var maxModules: Int
    public var includeCodeSnippets: Bool

    public init(maxFiles: Int = 60, maxModules: Int = 14, includeCodeSnippets: Bool = false) {
        self.maxFiles = maxFiles
        self.maxModules = maxModules
        self.includeCodeSnippets = includeCodeSnippets
    }
}

/// Scans a local code repository and builds a clean, laid-out architectural Blueprint diagram
/// with module groups, file/symbol nodes with clickable `CodeReference`s, and import dependency edges.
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
        let lineCount: Int
        let symbols: [String]
        let imports: [String]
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
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            let symbols = extractSymbols(from: content, language: language)
            let imports = extractImports(from: content, language: language)

            files.append(ScannedFile(
                relPath: relPath,
                absPath: itemURL.path,
                moduleName: moduleName,
                fileName: name,
                stem: itemURL.deletingPathExtension().lastPathComponent,
                language: language,
                lineCount: lines.count,
                symbols: symbols,
                imports: imports
            ))

            if files.count >= options.maxFiles { break }
        }

        // Group files by module
        let grouped = Dictionary(grouping: files, by: \.moduleName)
        let sortedModules = grouped.keys.sorted().prefix(options.maxModules)

        var nodes: [CanvasNode] = []
        var edges: [CanvasEdge] = []
        var moduleIdByName: [String: String] = [:]
        var fileIdByStem: [String: String] = [:]
        var fileIdByRelPath: [String: String] = [:]

        for (mIdx, modName) in sortedModules.enumerated() {
            let modId = "mod-\(sanitizeId(modName))"
            moduleIdByName[modName] = modId
            let color = moduleColors[mIdx % moduleColors.count]
            let modFiles = (grouped[modName] ?? []).sorted { $0.relPath < $1.relPath }

            nodes.append(CanvasNode(
                id: modId,
                kind: .module,
                title: modName,
                subtitle: "\(modFiles.count) source file\(modFiles.count == 1 ? "" : "s")",
                color: color,
                zIndex: -10
            ))

            for file in modFiles {
                let fid = "file-\(sanitizeId(file.relPath))"
                fileIdByStem[file.stem] = fid
                fileIdByRelPath[file.relPath] = fid

                let symbolSummary = file.symbols.prefix(4).joined(separator: " · ")
                let subtitle = "\(file.language) · \(file.lineCount) loc"
                let bodyText = symbolSummary.isEmpty ? nil : symbolSummary

                let nodeKind: NodeKind = file.symbols.isEmpty ? .file : .symbol
                let h: Double = bodyText == nil ? 74 : 96
                let w: Double = max(220, min(290, Double(max(file.fileName.count, min(32, symbolSummary.count))) * 7.8 + 48))

                nodes.append(CanvasNode(
                    id: fid,
                    kind: nodeKind,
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
                        line: 1,
                        symbol: file.symbols.first,
                        language: file.language
                    ),
                    parentId: modId,
                    tags: [file.language, modName]
                ))
            }
        }

        // Build dependency edges (module-level & file-level import resolution)
        var seenEdges = Set<String>()
        for file in files {
            guard let srcFileId = fileIdByRelPath[file.relPath] else { continue }
            for imp in file.imports {
                let cleaned = imp.trimmingCharacters(in: CharacterSet(charactersIn: "\"'<> "))
                let lastSegment = (cleaned as NSString).lastPathComponent
                let stem = (lastSegment as NSString).deletingPathExtension

                if let dstFileId = fileIdByStem[stem], dstFileId != srcFileId {
                    let key = "\(srcFileId)->\(dstFileId)"
                    if seenEdges.insert(key).inserted {
                        edges.append(CanvasEdge(
                            id: "e-\(seenEdges.count)",
                            fromNode: srcFileId,
                            toNode: dstFileId,
                            label: nil,
                            routing: .orthogonal,
                            lineStyle: .solid
                        ))
                    }
                } else if let dstModId = moduleIdByName[cleaned],
                          let srcModId = moduleIdByName[file.moduleName],
                          dstModId != srcModId {
                    let key = "\(srcModId)->\(dstModId)"
                    if seenEdges.insert(key).inserted {
                        edges.append(CanvasEdge(
                            id: "e-mod-\(seenEdges.count)",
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
        }

        var doc = CanvasDocument(
            title: "\(rootURL.lastPathComponent) — Architecture",
            theme: .blueprintDark,
            repoRoot: rootPath,
            nodes: nodes,
            edges: edges,
            metadata: ["generatedBy": "BlueprintRepoAnalyzer"]
        )

        LayoutEngine.apply(
            to: &doc,
            options: LayoutOptions(
                algorithm: .hierarchical,
                direction: .leftToRight,
                nodeSpacing: 34,
                rankSpacing: 96,
                groupPadding: 34,
                snapToGrid: 20
            )
        )

        return doc
    }

    private static func extractSymbols(from content: String, language: String) -> [String] {
        var found: [String] = []
        let lines = content.split(separator: "\n")
        for lineSub in lines.prefix(350) {
            let line = lineSub.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("//"), !line.hasPrefix("#"), !line.hasPrefix("*") else { continue }

            let keywords: [String]
            switch language {
            case "swift":
                keywords = ["public struct ", "public final class ", "public class ", "public enum ", "public actor ", "public protocol ", "struct ", "class ", "enum ", "actor ", "protocol "]
            case "typescript", "javascript":
                keywords = ["export class ", "export interface ", "export type ", "export function ", "export const ", "class ", "interface ", "function "]
            case "python":
                keywords = ["class ", "def ", "async def "]
            case "rust":
                keywords = ["pub struct ", "pub enum ", "pub trait ", "pub fn ", "struct ", "enum ", "trait "]
            case "go":
                keywords = ["type ", "func "]
            default:
                keywords = []
            }

            for kw in keywords where line.hasPrefix(kw) {
                let rest = line.dropFirst(kw.count)
                let ident = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                if !ident.isEmpty {
                    let s = String(ident)
                    if !found.contains(s) {
                        found.append(s)
                    }
                }
                break
            }
            if found.count >= 6 { break }
        }
        return found
    }

    private static func extractImports(from content: String, language: String) -> [String] {
        var imports: [String] = []
        let lines = content.split(separator: "\n")
        for lineSub in lines.prefix(80) {
            let line = lineSub.trimmingCharacters(in: .whitespaces)
            switch language {
            case "swift":
                if line.hasPrefix("import ") {
                    let mod = line.dropFirst("import ".count).split(separator: " ").first.map(String.init) ?? ""
                    if !mod.isEmpty { imports.append(mod) }
                }
            case "typescript", "javascript":
                if let range = line.range(of: "from ") {
                    let target = String(line[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ;'\""))
                    if !target.isEmpty { imports.append(target) }
                }
            case "python":
                if line.hasPrefix("from ") {
                    let parts = line.split(separator: " ")
                    if parts.count >= 2 { imports.append(String(parts[1])) }
                } else if line.hasPrefix("import ") {
                    let parts = line.split(separator: " ")
                    if parts.count >= 2 { imports.append(String(parts[1])) }
                }
            case "rust":
                if line.hasPrefix("use ") {
                    let target = line.dropFirst(4).split(separator: ":").first.map(String.init) ?? ""
                    if !target.isEmpty { imports.append(target) }
                }
            case "go":
                if line.hasPrefix("\"") && line.hasSuffix("\"") {
                    imports.append(line.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
                }
            default:
                break
            }
        }
        return imports
    }

    private static func sanitizeId(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }.reduce("") { $0 + String($1) }
    }
}
