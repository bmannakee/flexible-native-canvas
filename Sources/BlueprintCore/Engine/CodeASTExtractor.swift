import Foundation

public enum ASTSymbolKind: String, Codable, Sendable, CaseIterable {
    case `class`
    case `struct`
    case `enum`
    case actor
    case `protocol`
    case trait
    case interface
    case `extension`
    case typeAlias
    case function
    case method
    case component
    case module

    public var shortPrefix: String {
        switch self {
        case .class: return "cls"
        case .struct: return "struct"
        case .enum: return "enum"
        case .actor: return "actor"
        case .protocol: return "proto"
        case .trait: return "trait"
        case .interface: return "iface"
        case .extension: return "ext"
        case .typeAlias: return "type"
        case .function: return "fn"
        case .method: return "fn"
        case .component: return "comp"
        case .module: return "mod"
        }
    }

    public var isTypeContainer: Bool {
        switch self {
        case .class, .struct, .enum, .actor, .protocol, .trait, .interface, .extension, .component:
            return true
        case .typeAlias, .function, .method, .module:
            return false
        }
    }
}

public enum ASTVisibility: String, Codable, Sendable {
    case `public`
    case `internal`
    case `private`
}

public struct ASTMember: Codable, Sendable, Equatable {
    public var name: String
    public var kind: ASTSymbolKind
    public var line: Int
    public var visibility: ASTVisibility
    public var isAsync: Bool
    public var signature: String?

    public init(
        name: String,
        kind: ASTSymbolKind = .method,
        line: Int,
        visibility: ASTVisibility = .internal,
        isAsync: Bool = false,
        signature: String? = nil
    ) {
        self.name = name
        self.kind = kind
        self.line = line
        self.visibility = visibility
        self.isAsync = isAsync
        self.signature = signature
    }
}

public struct ASTSymbol: Codable, Sendable, Equatable {
    public var name: String
    public var kind: ASTSymbolKind
    public var visibility: ASTVisibility
    public var line: Int
    public var endLine: Int
    public var supertypes: [String]
    public var attributes: [String]
    public var members: [ASTMember]
    public var signature: String?
    public var referencedTypes: Set<String>
    public var callTargets: Set<String>

    public init(
        name: String,
        kind: ASTSymbolKind,
        visibility: ASTVisibility = .internal,
        line: Int,
        endLine: Int? = nil,
        supertypes: [String] = [],
        attributes: [String] = [],
        members: [ASTMember] = [],
        signature: String? = nil,
        referencedTypes: Set<String> = [],
        callTargets: Set<String> = []
    ) {
        self.name = name
        self.kind = kind
        self.visibility = visibility
        self.line = line
        self.endLine = endLine ?? line
        self.supertypes = supertypes
        self.attributes = attributes
        self.members = members
        self.signature = signature
        self.referencedTypes = referencedTypes
        self.callTargets = callTargets
    }

    public var summaryLine: String {
        var parts = "\(kind.shortPrefix) \(name)"
        if !supertypes.isEmpty {
            parts += ": \(supertypes.prefix(2).joined(separator: ", "))"
        }
        if !members.isEmpty {
            parts += " (\(members.count) fn)"
        }
        return parts
    }
}

public struct ASTImport: Codable, Sendable, Equatable {
    public var module: String
    public var symbols: [String]
    public var line: Int

    public init(module: String, symbols: [String] = [], line: Int) {
        self.module = module
        self.symbols = symbols
        self.line = line
    }
}

public struct FileAST: Codable, Sendable, Equatable {
    public var language: String
    public var lineCount: Int
    public var imports: [ASTImport]
    public var symbols: [ASTSymbol]
    public var referencedTypes: Set<String>
    public var callTargets: Set<String>

    public init(
        language: String,
        lineCount: Int,
        imports: [ASTImport] = [],
        symbols: [ASTSymbol] = [],
        referencedTypes: Set<String> = [],
        callTargets: Set<String> = []
    ) {
        self.language = language
        self.lineCount = lineCount
        self.imports = imports
        self.symbols = symbols
        self.referencedTypes = referencedTypes
        self.callTargets = callTargets
    }
}

// MARK: - Multi-Language Lexer & Structural AST Extractor

public enum CodeASTExtractor {
    private static let ignoredStdTypes: Set<String> = [
        // Swift stdlib / Apple frameworks
        "String", "Int", "Int32", "Int64", "UInt", "UInt8", "UInt32", "UInt64", "Double", "Float", "Bool",
        "Character", "Data", "Date", "URL", "UUID", "Error", "Void", "Never", "Any", "AnyObject", "Self",
        "Array", "Dictionary", "Set", "Optional", "Result", "Task", "MainActor", "Sendable", "Codable",
        "Encodable", "Decodable", "Equatable", "Hashable", "Identifiable", "CaseIterable", "Comparable",
        "LocalizedError", "CodingKey", "CodingKeys", "View", "Color", "Binding", "State", "App", "Scene",
        "CGFloat", "CGPoint", "CGSize", "CGRect", "CGColor", "CGContext", "NSObject", "NSError", "NSString",
        "NSView", "NSEvent", "NSCursor", "NSApp", "NSApplication", "NSOpenPanel", "NSSavePanel", "NSWorkspace",
        "DispatchQueue", "DispatchSource", "FileManager", "ProcessInfo", "JSONEncoder", "JSONDecoder",
        "JSONSerialization", "CFString", "CFTimeInterval", "SIMD2", "SIMD4", "XCTestCase", "XCTSkip",
        // TypeScript / JS / React builtins
        "Promise", "Record", "Partial", "Required", "Readonly", "Pick", "Omit", "Map", "WeakMap", "RegExp",
        "Object", "Function", "Number", "Boolean", "Symbol", "BigInt", "HTMLElement", "React", "JSX", "FC",
        // Python / Rust / Go builtins
        "None", "True", "False", "Exception", "ValueError", "TypeError", "KeyError", "List", "Dict", "Tuple",
        "Union", "Callable", "Sequence", "Mapping", "Vec", "Option", "Box", "Arc", "Rc", "Cell", "RefCell",
        "Mutex", "HashMap", "HashSet", "BTreeMap", "Path", "PathBuf", "Clone", "Copy", "Debug", "Default",
        "Serialize", "Deserialize", "Display", "From", "Into", "TryFrom", "Iterator", "Future", "Context"
    ]

    public static func extract(source: String, language: String) -> FileAST {
        let lineCount = source.isEmpty ? 0 : source.split(separator: "\n", omittingEmptySubsequences: false).count
        let lang = language.lowercased()
        switch lang {
        case "swift":
            return parseSwift(source: source, lineCount: lineCount)
        case "typescript", "javascript", "tsx", "jsx":
            return parseTypeScript(source: source, language: lang, lineCount: lineCount)
        case "python", "py":
            return parsePython(source: source, lineCount: lineCount)
        case "rust", "rs":
            return parseRust(source: source, lineCount: lineCount)
        case "go":
            return parseGo(source: source, lineCount: lineCount)
        default:
            return FileAST(language: lang, lineCount: lineCount)
        }
    }

    // MARK: - Shared Language-Aware Tokenizer

    fileprivate enum TokenKind: Equatable {
        case identifier
        case stringLiteral
        case symbol
        case newline
    }

    fileprivate struct Token {
        let kind: TokenKind
        let text: String
        let line: Int
        let indent: Int
    }

    private static func tokenize(_ source: String, language: String) -> [Token] {
        let bytes = Array(source.utf8)
        let n = bytes.count
        var i = 0
        var line = 1
        var currentIndent = 0
        var atLineStart = true
        var tokens: [Token] = []
        tokens.reserveCapacity(n / 6)

        let isPython = (language == "python" || language == "py")
        let nestedBlockComments = (language == "swift" || language == "rust" || language == "rs")
        let supportsBacktickStrings = (language == "typescript" || language == "javascript" || language == "go")

        while i < n {
            let b = bytes[i]

            // Newlines
            if b == 0x0A { // \n
                tokens.append(Token(kind: .newline, text: "\n", line: line, indent: currentIndent))
                line += 1
                currentIndent = 0
                atLineStart = true
                i += 1
                continue
            }
            if b == 0x0D { // \r
                i += 1
                continue
            }

            // Leading indentation & whitespace
            if b == 0x20 || b == 0x09 {
                if atLineStart {
                    currentIndent += (b == 0x09 ? 4 : 1)
                }
                i += 1
                continue
            }
            atLineStart = false

            // Python comments (#)
            if isPython && b == 0x23 {
                while i < n && bytes[i] != 0x0A { i += 1 }
                continue
            }

            // C-style line comments (//)
            if !isPython && b == 0x2F && i + 1 < n && bytes[i + 1] == 0x2F {
                i += 2
                while i < n && bytes[i] != 0x0A { i += 1 }
                continue
            }

            // C-style block comments (/* ... */ with optional nesting for Swift/Rust)
            if !isPython && b == 0x2F && i + 1 < n && bytes[i + 1] == 0x2A {
                i += 2
                var depth = 1
                while i < n && depth > 0 {
                    if bytes[i] == 0x0A {
                        line += 1
                        i += 1
                    } else if nestedBlockComments && bytes[i] == 0x2F && i + 1 < n && bytes[i + 1] == 0x2A {
                        depth += 1
                        i += 2
                    } else if bytes[i] == 0x2A && i + 1 < n && bytes[i + 1] == 0x2F {
                        depth -= 1
                        i += 2
                    } else {
                        i += 1
                    }
                }
                continue
            }

            // Swift raw multiline strings (#"""..."""#) or triple-quoted strings ("""...""" / '''...''')
            if b == 0x22 || (isPython && b == 0x27) || (!isPython && b == 0x27 && (language == "typescript" || language == "javascript")) || (supportsBacktickStrings && b == 0x60) {
                let quote = b
                let startLine = line
                // Check triple quotes for Swift/Python
                if (quote == 0x22 || quote == 0x27) && i + 2 < n && bytes[i + 1] == quote && bytes[i + 2] == quote {
                    i += 3
                    while i < n {
                        if bytes[i] == 0x0A { line += 1 }
                        if bytes[i] == 0x5C && i + 1 < n {
                            i += 2
                            continue
                        }
                        if bytes[i] == quote && i + 2 < n && bytes[i + 1] == quote && bytes[i + 2] == quote {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    tokens.append(Token(kind: .stringLiteral, text: "", line: startLine, indent: currentIndent))
                    continue
                }

                // Single-line (or backtick) string literal - capture content for imports!
                let contentStart = i + 1
                i += 1
                while i < n {
                    if bytes[i] == 0x0A {
                        line += 1
                        if quote != 0x60 { break }
                    }
                    if bytes[i] == 0x5C && i + 1 < n && quote != 0x60 {
                        i += 2
                        continue
                    }
                    if bytes[i] == quote {
                        let str = String(decoding: bytes[contentStart..<i], as: UTF8.self)
                        tokens.append(Token(kind: .stringLiteral, text: str, line: startLine, indent: currentIndent))
                        i += 1
                        break
                    }
                    i += 1
                }
                continue
            }

            // Swift raw string literals (#"..."# or #"""..."""#)
            if language == "swift" && b == 0x23 && i + 1 < n && bytes[i + 1] == 0x22 {
                let startLine = line
                i += 2
                if i + 1 < n && bytes[i] == 0x22 && bytes[i + 1] == 0x22 {
                    i += 2
                    while i < n {
                        if bytes[i] == 0x0A { line += 1 }
                        if bytes[i] == 0x22 && i + 3 < n && bytes[i + 1] == 0x22 && bytes[i + 2] == 0x22 && bytes[i + 3] == 0x23 {
                            i += 4
                            break
                        }
                        i += 1
                    }
                } else {
                    while i < n {
                        if bytes[i] == 0x0A { line += 1; break }
                        if bytes[i] == 0x22 && i + 1 < n && bytes[i + 1] == 0x23 {
                            i += 2
                            break
                        }
                        i += 1
                    }
                }
                tokens.append(Token(kind: .stringLiteral, text: "", line: startLine, indent: currentIndent))
                continue
            }

            // Identifiers & keywords
            if isIdentStart(b) {
                let start = i
                i += 1
                while i < n && isIdentCont(bytes[i]) { i += 1 }
                let text = String(decoding: bytes[start..<i], as: UTF8.self)
                tokens.append(Token(kind: .identifier, text: text, line: line, indent: currentIndent))
                continue
            }

            // Numbers (skip cleanly so digits don't confuse parsers)
            if b >= 0x30 && b <= 0x39 {
                i += 1
                while i < n && (isIdentCont(bytes[i]) || bytes[i] == 0x2E) { i += 1 }
                continue
            }

            // Multi-char operators: ->, =>, ::
            if i + 1 < n {
                let b2 = bytes[i + 1]
                if b == 0x2D && b2 == 0x3E {
                    tokens.append(Token(kind: .symbol, text: "->", line: line, indent: currentIndent))
                    i += 2; continue
                }
                if b == 0x3D && b2 == 0x3E {
                    tokens.append(Token(kind: .symbol, text: "=>", line: line, indent: currentIndent))
                    i += 2; continue
                }
                if b == 0x3A && b2 == 0x3A {
                    tokens.append(Token(kind: .symbol, text: "::", line: line, indent: currentIndent))
                    i += 2; continue
                }
            }

            // Single-char punctuation
            let ch = String(UnicodeScalar(b))
            tokens.append(Token(kind: .symbol, text: ch, line: line, indent: currentIndent))
            i += 1
        }

        return tokens
    }

    private static func isIdentStart(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x24
    }

    private static func isIdentCont(_ b: UInt8) -> Bool {
        isIdentStart(b) || (b >= 0x30 && b <= 0x39)
    }

    private static func isPascalCaseType(_ s: String) -> Bool {
        guard let first = s.first, first.isUppercase, s.count >= 2 else { return false }
        // Ignore ALL_CAPS constants (e.g. AF_UNIX, SOCK_STREAM)
        if s.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) { return false }
        return !ignoredStdTypes.contains(s)
    }

    private static let ignoredCallKeywords: Set<String> = [
        "if", "for", "while", "switch", "guard", "return", "catch", "defer", "throw", "yield",
        "await", "typeof", "sizeof", "alignof", "assert", "match", "else", "elif", "with", "not", "and", "or"
    ]

    private static func collectTypeRefsAndCalls(
        in tokens: [Token],
        range: Range<Int>,
        excluding selfName: String? = nil
    ) -> (types: Set<String>, calls: Set<String>) {
        var types = Set<String>()
        var calls = Set<String>()
        for idx in range {
            let t = tokens[idx]
            guard t.kind == .identifier else { continue }
            if t.text == selfName { continue }
            if isPascalCaseType(t.text) {
                types.insert(t.text)
            }
            if idx + 1 < range.upperBound && tokens[idx + 1].text == "(" {
                if t.text.first?.isLowercase == true && t.text.count >= 2 && !ignoredCallKeywords.contains(t.text) {
                    calls.insert(t.text)
                }
            }
        }
        return (types, calls)
    }

    private static func findMatchingBrace(in tokens: [Token], openIndex: Int) -> Int {
        var depth = 0
        var i = openIndex
        while i < tokens.count {
            if tokens[i].text == "{" { depth += 1 }
            else if tokens[i].text == "}" {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return max(openIndex, tokens.count - 1)
    }

    private static func skipBalanced(in tokens: [Token], from index: Int, open: String, close: String) -> Int {
        guard index < tokens.count, tokens[index].text == open else { return index }
        var depth = 0
        var i = index
        while i < tokens.count {
            if tokens[i].text == open { depth += 1 }
            else if tokens[i].text == close {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return i
    }

    // MARK: - 1. Swift Structural AST Parser

    private static func parseSwift(source: String, lineCount: Int) -> FileAST {
        let raw = tokenize(source, language: "swift")
        let tokens = raw.filter { $0.kind != .newline }
        var imports: [ASTImport] = []
        var symbols: [ASTSymbol] = []
        var allTypes = Set<String>()
        var allCalls = Set<String>()

        var i = 0
        var braceDepth = 0
        var pendingVisibility: ASTVisibility = .internal
        var pendingAttrs: [String] = []
        var extensionMembers: [String: (supertypes: [String], members: [ASTMember], types: Set<String>)] = [:]

        while i < tokens.count {
            let tok = tokens[i]

            if tok.text == "{" { braceDepth += 1; i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); i += 1; continue }

            // Attributes like @MainActor, @Observable
            if tok.text == "@", i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                pendingAttrs.append("@" + tokens[i + 1].text)
                i += 2
                if i < tokens.count && tokens[i].text == "(" {
                    i = skipBalanced(in: tokens, from: i, open: "(", close: ")")
                }
                continue
            }

            if tok.kind == .identifier {
                switch tok.text {
                case "public", "open":
                    pendingVisibility = .public; i += 1; continue
                case "private", "fileprivate":
                    pendingVisibility = .private; i += 1; continue
                case "internal":
                    pendingVisibility = .internal; i += 1; continue
                case "final", "indirect", "nonisolated", "static", "override", "mutating", "async", "weak", "unowned":
                    i += 1; continue
                case "import":
                    var j = i + 1
                    // Skip optional import kind (`import struct Foo.Bar`)
                    if j < tokens.count && ["struct", "class", "enum", "protocol", "func", "typealias", "var", "let"].contains(tokens[j].text) {
                        j += 1
                    }
                    if j < tokens.count && tokens[j].kind == .identifier {
                        imports.append(ASTImport(module: tokens[j].text, line: tok.line))
                        i = j + 1
                    } else {
                        i += 1
                    }
                    pendingVisibility = .internal; pendingAttrs.removeAll()
                    continue
                case "struct", "class", "enum", "actor", "protocol", "extension":
                    if braceDepth == 0, i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let declKind: ASTSymbolKind
                        switch tok.text {
                        case "struct": declKind = .struct
                        case "class": declKind = .class
                        case "enum": declKind = .enum
                        case "actor": declKind = .actor
                        case "protocol": declKind = .protocol
                        default: declKind = .extension
                        }

                        let name = tokens[i + 1].text
                        let startLine = tok.line
                        var j = i + 2
                        // Skip generic parameters <...>
                        if j < tokens.count && tokens[j].text == "<" {
                            j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                        }

                        // Parse supertypes / protocol conformances `: Base, Proto1, Proto2`
                        var supertypes: [String] = []
                        if j < tokens.count && tokens[j].text == ":" {
                            j += 1
                            while j < tokens.count && tokens[j].text != "{" && tokens[j].text != "where" {
                                if tokens[j].kind == .identifier {
                                    let tName = tokens[j].text
                                    if tName != "any" && tName != "some" && !ignoredStdTypes.contains(tName) {
                                        supertypes.append(tName)
                                    }
                                    j += 1
                                    if j < tokens.count && tokens[j].text == "<" {
                                        j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                                    }
                                } else {
                                    j += 1
                                }
                            }
                        }

                        while j < tokens.count && tokens[j].text != "{" { j += 1 }
                        guard j < tokens.count && tokens[j].text == "{" else {
                            i += 2; continue
                        }
                        let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                        let endLine = tokens[closeIdx].line

                        // Extract member methods & type references inside the body
                        let members = extractSwiftMembers(tokens: tokens, bodyRange: (j + 1)..<closeIdx)
                        var (refs, calls) = collectTypeRefsAndCalls(in: tokens, range: (j + 1)..<closeIdx, excluding: name)
                        for st in supertypes { refs.insert(st) }
                        allTypes.formUnion(refs)
                        allCalls.formUnion(calls)

                        if declKind == .extension {
                            var existing = extensionMembers[name] ?? ([], [], [])
                            existing.supertypes.append(contentsOf: supertypes)
                            existing.members.append(contentsOf: members)
                            existing.types.formUnion(refs)
                            extensionMembers[name] = existing
                        } else {
                            symbols.append(ASTSymbol(
                                name: name,
                                kind: declKind,
                                visibility: pendingVisibility,
                                line: startLine,
                                endLine: endLine,
                                supertypes: supertypes,
                                attributes: pendingAttrs,
                                members: members,
                                referencedTypes: refs,
                                callTargets: calls
                            ))
                        }

                        i = closeIdx + 1
                        pendingVisibility = .internal
                        pendingAttrs.removeAll()
                        continue
                    }

                case "func":
                    if braceDepth == 0, i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        let startLine = tok.line
                        var j = i + 2
                        if j < tokens.count && tokens[j].text == "<" {
                            j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                        }
                        let sigStart = j
                        if j < tokens.count && tokens[j].text == "(" {
                            j = skipBalanced(in: tokens, from: j, open: "(", close: ")")
                        }
                        while j < tokens.count && tokens[j].text != "{" && tokens[j].line == startLine { j += 1 }
                        let headerSlice = tokens[sigStart..<min(j, tokens.count)]
                        let sig = headerSlice.map(\.text).joined(separator: " ").prefix(48)

                        var endLine = startLine
                        var refs = Set<String>()
                        var calls = Set<String>()
                        if j < tokens.count && tokens[j].text == "{" {
                            let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                            endLine = tokens[closeIdx].line
                            let extracted = collectTypeRefsAndCalls(in: tokens, range: sigStart..<closeIdx)
                            refs = extracted.types
                            calls = extracted.calls
                            i = closeIdx + 1
                        } else {
                            i = j + 1
                        }
                        allTypes.formUnion(refs)
                        allCalls.formUnion(calls)
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: .function,
                            visibility: pendingVisibility,
                            line: startLine,
                            endLine: endLine,
                            attributes: pendingAttrs,
                            signature: String(sig),
                            referencedTypes: refs,
                            callTargets: calls
                        ))
                        pendingVisibility = .internal
                        pendingAttrs.removeAll()
                        continue
                    }

                case "typealias":
                    if braceDepth == 0, i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        symbols.append(ASTSymbol(
                            name: tokens[i + 1].text,
                            kind: .typeAlias,
                            visibility: pendingVisibility,
                            line: tok.line
                        ))
                        pendingVisibility = .internal
                        pendingAttrs.removeAll()
                        i += 2
                        continue
                    }

                default:
                    if isPascalCaseType(tok.text) { allTypes.insert(tok.text) }
                }
            }

            pendingVisibility = .internal
            pendingAttrs.removeAll()
            i += 1
        }

        // Merge same-file extension conformances & methods into their parent symbols
        for idx in symbols.indices {
            if let ext = extensionMembers[symbols[idx].name] {
                for st in ext.supertypes where !symbols[idx].supertypes.contains(st) {
                    symbols[idx].supertypes.append(st)
                }
                symbols[idx].members.append(contentsOf: ext.members)
                symbols[idx].referencedTypes.formUnion(ext.types)
            }
        }

        return FileAST(
            language: "swift",
            lineCount: lineCount,
            imports: imports,
            symbols: symbols,
            referencedTypes: allTypes,
            callTargets: allCalls
        )
    }

    private static func extractSwiftMembers(tokens: [Token], bodyRange: Range<Int>) -> [ASTMember] {
        var members: [ASTMember] = []
        var depth = 0
        var vis: ASTVisibility = .internal
        var i = bodyRange.lowerBound

        while i < bodyRange.upperBound {
            let t = tokens[i]
            if t.text == "{" { depth += 1; i += 1; continue }
            if t.text == "}" { depth = max(0, depth - 1); i += 1; continue }

            if depth == 0 && t.kind == .identifier {
                if t.text == "public" || t.text == "open" { vis = .public; i += 1; continue }
                if t.text == "private" || t.text == "fileprivate" { vis = .private; i += 1; continue }
                if t.text == "func", i + 1 < bodyRange.upperBound, tokens[i + 1].kind == .identifier {
                    let name = tokens[i + 1].text
                    var isAsync = false
                    var j = i + 2
                    while j < bodyRange.upperBound && tokens[j].text != "{" && tokens[j].line <= t.line + 2 {
                        if tokens[j].text == "async" { isAsync = true }
                        j += 1
                    }
                    members.append(ASTMember(name: name, kind: .method, line: t.line, visibility: vis, isAsync: isAsync))
                    vis = .internal
                    i += 2
                    continue
                }
            }
            i += 1
        }
        return members
    }

    // MARK: - 2. TypeScript / JavaScript Structural AST Parser

    private static func parseTypeScript(source: String, language: String, lineCount: Int) -> FileAST {
        let tokens = tokenize(source, language: language).filter { $0.kind != .newline }
        var imports: [ASTImport] = []
        var symbols: [ASTSymbol] = []
        var allTypes = Set<String>()
        var allCalls = Set<String>()

        var i = 0
        var braceDepth = 0
        var isExported = false

        while i < tokens.count {
            let tok = tokens[i]
            if tok.text == "{" { braceDepth += 1; i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); i += 1; continue }

            if braceDepth == 0 && tok.kind == .identifier {
                switch tok.text {
                case "export":
                    isExported = true; i += 1; continue
                case "default", "abstract", "declare", "async":
                    i += 1; continue

                case "import":
                    var j = i + 1
                    var importedNames: [String] = []
                    while j < tokens.count && tokens[j].text != ";" && tokens[j].line <= tok.line + 8 {
                        if tokens[j].text == "from", j + 1 < tokens.count, tokens[j + 1].kind == .stringLiteral {
                            imports.append(ASTImport(module: tokens[j + 1].text, symbols: importedNames, line: tok.line))
                            j += 2
                            break
                        }
                        if tokens[j].kind == .stringLiteral && j == i + 1 {
                            imports.append(ASTImport(module: tokens[j].text, line: tok.line))
                            j += 1
                            break
                        }
                        if tokens[j].kind == .identifier && tokens[j].text != "type" && tokens[j].text != "as" {
                            importedNames.append(tokens[j].text)
                        }
                        j += 1
                    }
                    i = j
                    isExported = false
                    continue

                case "class", "interface", "enum":
                    if i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let kind: ASTSymbolKind = tok.text == "class" ? .class : (tok.text == "interface" ? .interface : .enum)
                        let name = tokens[i + 1].text
                        var j = i + 2
                        if j < tokens.count && tokens[j].text == "<" {
                            j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                        }
                        var supertypes: [String] = []
                        while j < tokens.count && tokens[j].text != "{" {
                            if tokens[j].text == "extends" || tokens[j].text == "implements" {
                                j += 1
                                while j < tokens.count && tokens[j].text != "{" && tokens[j].text != "implements" && tokens[j].text != "extends" {
                                    if tokens[j].kind == .identifier && !ignoredStdTypes.contains(tokens[j].text) {
                                        supertypes.append(tokens[j].text)
                                    }
                                    j += 1
                                    if j < tokens.count && tokens[j].text == "<" {
                                        j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                                    }
                                }
                            } else {
                                j += 1
                            }
                        }
                        guard j < tokens.count && tokens[j].text == "{" else { i += 2; continue }
                        let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                        let members = extractTSMembers(tokens: tokens, bodyRange: (j + 1)..<closeIdx)
                        var (refs, calls) = collectTypeRefsAndCalls(in: tokens, range: (j + 1)..<closeIdx, excluding: name)
                        for st in supertypes { refs.insert(st) }
                        allTypes.formUnion(refs)
                        allCalls.formUnion(calls)
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: kind,
                            visibility: isExported ? .public : .internal,
                            line: tok.line,
                            endLine: tokens[closeIdx].line,
                            supertypes: supertypes,
                            members: members,
                            referencedTypes: refs,
                            callTargets: calls
                        ))
                        i = closeIdx + 1
                        isExported = false
                        continue
                    }

                case "type":
                    if i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        var j = i + 2
                        let startIdx = j
                        while j < tokens.count && tokens[j].text != ";" && tokens[j].line <= tok.line + 4 {
                            if tokens[j].text == "{" {
                                j = findMatchingBrace(in: tokens, openIndex: j) + 1
                                break
                            }
                            j += 1
                        }
                        let (refs, _) = collectTypeRefsAndCalls(in: tokens, range: startIdx..<min(j, tokens.count), excluding: name)
                        allTypes.formUnion(refs)
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: .typeAlias,
                            visibility: isExported ? .public : .internal,
                            line: tok.line,
                            referencedTypes: refs
                        ))
                        i = j
                        isExported = false
                        continue
                    }

                case "function":
                    if i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        var j = i + 2
                        while j < tokens.count && tokens[j].text != "{" && tokens[j].line <= tok.line + 4 { j += 1 }
                        var endLine = tok.line
                        var refs = Set<String>()
                        var calls = Set<String>()
                        if j < tokens.count && tokens[j].text == "{" {
                            let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                            endLine = tokens[closeIdx].line
                            let extracted = collectTypeRefsAndCalls(in: tokens, range: (i + 2)..<closeIdx, excluding: name)
                            refs = extracted.types; calls = extracted.calls
                            i = closeIdx + 1
                        } else {
                            i = j + 1
                        }
                        allTypes.formUnion(refs); allCalls.formUnion(calls)
                        let kind: ASTSymbolKind = (name.first?.isUppercase == true) ? .component : .function
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: kind,
                            visibility: isExported ? .public : .internal,
                            line: tok.line,
                            endLine: endLine,
                            referencedTypes: refs,
                            callTargets: calls
                        ))
                        isExported = false
                        continue
                    }

                case "const":
                    // Detect exported arrow functions / React components: `export const Foo = (...) => { ... }`
                    if isExported, i + 2 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        var j = i + 2
                        var sawArrow = false
                        while j < tokens.count && tokens[j].text != ";" && tokens[j].line <= tok.line + 4 {
                            if tokens[j].text == "=>" { sawArrow = true }
                            if tokens[j].text == "{" && sawArrow {
                                let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                                let (refs, calls) = collectTypeRefsAndCalls(in: tokens, range: (i + 2)..<closeIdx, excluding: name)
                                allTypes.formUnion(refs); allCalls.formUnion(calls)
                                symbols.append(ASTSymbol(
                                    name: name,
                                    kind: name.first?.isUppercase == true ? .component : .function,
                                    visibility: .public,
                                    line: tok.line,
                                    endLine: tokens[closeIdx].line,
                                    referencedTypes: refs,
                                    callTargets: calls
                                ))
                                i = closeIdx + 1
                                isExported = false
                                break
                            }
                            j += 1
                        }
                        if !isExported { continue }
                    }

                default:
                    if isPascalCaseType(tok.text) { allTypes.insert(tok.text) }
                }
            }

            if tok.text != "export" { isExported = false }
            i += 1
        }

        return FileAST(
            language: language,
            lineCount: lineCount,
            imports: imports,
            symbols: symbols,
            referencedTypes: allTypes,
            callTargets: allCalls
        )
    }

    private static func extractTSMembers(tokens: [Token], bodyRange: Range<Int>) -> [ASTMember] {
        var members: [ASTMember] = []
        var depth = 0
        var i = bodyRange.lowerBound
        let skipKeywords: Set<String> = ["if", "for", "while", "switch", "catch", "return", "super", "new", "typeof", "await"]

        while i < bodyRange.upperBound {
            let t = tokens[i]
            if t.text == "{" { depth += 1; i += 1; continue }
            if t.text == "}" { depth = max(0, depth - 1); i += 1; continue }

            if depth == 0 && t.kind == .identifier && !skipKeywords.contains(t.text) {
                if i + 1 < bodyRange.upperBound && (tokens[i + 1].text == "(" || tokens[i + 1].text == "<") {
                    let isAsync = (i > bodyRange.lowerBound && tokens[i - 1].text == "async")
                    let vis: ASTVisibility = (i > bodyRange.lowerBound && tokens[i - 1].text == "private") ? .private : .public
                    members.append(ASTMember(name: t.text, kind: .method, line: t.line, visibility: vis, isAsync: isAsync))
                }
            }
            i += 1
        }
        return members
    }

    // MARK: - 3. Python Indentation-Aware Structural AST Parser

    private static func parsePython(source: String, lineCount: Int) -> FileAST {
        let allTokens = tokenize(source, language: "python")
        // Group tokens by logical line
        var lines: [[Token]] = []
        var cur: [Token] = []
        for tok in allTokens {
            if tok.kind == .newline {
                if !cur.isEmpty { lines.append(cur); cur.removeAll(keepingCapacity: true) }
            } else {
                cur.append(tok)
            }
        }
        if !cur.isEmpty { lines.append(cur) }

        var imports: [ASTImport] = []
        var symbols: [ASTSymbol] = []
        var allTypes = Set<String>()
        var allCalls = Set<String>()
        var activeClassIdx: Int? = nil
        var activeClassIndent: Int = 0
        var pendingDecorators: [String] = []

        for lineTokens in lines {
            guard let first = lineTokens.first else { continue }
            let indent = first.indent

            // Close active class block if dedented back to or below class indent
            if let clsIdx = activeClassIdx, indent <= activeClassIndent {
                symbols[clsIdx].endLine = max(symbols[clsIdx].line, first.line - 1)
                activeClassIdx = nil
            }

            // Collect type refs & calls on every line
            let (lineTypes, lineCalls) = collectTypeRefsAndCalls(in: lineTokens, range: 0..<lineTokens.count)
            allTypes.formUnion(lineTypes)
            allCalls.formUnion(lineCalls)
            if let clsIdx = activeClassIdx {
                symbols[clsIdx].referencedTypes.formUnion(lineTypes)
                symbols[clsIdx].callTargets.formUnion(lineCalls)
                symbols[clsIdx].endLine = first.line
            }

            // Decorator
            if first.text == "@", lineTokens.count >= 2 {
                pendingDecorators.append("@" + lineTokens[1].text)
                continue
            }

            // Imports
            if first.text == "import", lineTokens.count >= 2 {
                let mod = lineTokens.dropFirst().prefix(while: { $0.text != "as" && $0.text != "," }).map(\.text).joined()
                if !mod.isEmpty { imports.append(ASTImport(module: mod, line: first.line)) }
                pendingDecorators.removeAll()
                continue
            }
            if first.text == "from", let impIdx = lineTokens.firstIndex(where: { $0.text == "import" }) {
                let mod = lineTokens[1..<impIdx].map(\.text).joined()
                let syms = lineTokens[(impIdx + 1)...].filter { $0.kind == .identifier && $0.text != "as" }.map(\.text)
                imports.append(ASTImport(module: mod, symbols: syms, line: first.line))
                pendingDecorators.removeAll()
                continue
            }

            // Class declaration
            if first.text == "class", lineTokens.count >= 2, lineTokens[1].kind == .identifier {
                let name = lineTokens[1].text
                var bases: [String] = []
                if lineTokens.count >= 3 && lineTokens[2].text == "(" {
                    for t in lineTokens.dropFirst(3) {
                        if t.text == ")" { break }
                        if t.kind == .identifier && !ignoredStdTypes.contains(t.text) {
                            bases.append(t.text)
                        }
                    }
                }
                let sym = ASTSymbol(
                    name: name,
                    kind: .class,
                    visibility: name.hasPrefix("_") ? .private : .public,
                    line: first.line,
                    endLine: first.line,
                    supertypes: bases,
                    attributes: pendingDecorators,
                    referencedTypes: Set(bases)
                )
                symbols.append(sym)
                activeClassIdx = symbols.count - 1
                activeClassIndent = indent
                pendingDecorators.removeAll()
                continue
            }

            // Function / Method declaration (`def` or `async def`)
            var defOffset: Int? = nil
            var isAsync = false
            if first.text == "def" {
                defOffset = 0
            } else if first.text == "async", lineTokens.count >= 2, lineTokens[1].text == "def" {
                defOffset = 1
                isAsync = true
            }

            if let off = defOffset, off + 1 < lineTokens.count, lineTokens[off + 1].kind == .identifier {
                let name = lineTokens[off + 1].text
                let vis: ASTVisibility = name.hasPrefix("_") ? .private : .public
                if let clsIdx = activeClassIdx, indent > activeClassIndent {
                    symbols[clsIdx].members.append(ASTMember(name: name, kind: .method, line: first.line, visibility: vis, isAsync: isAsync))
                } else if indent == 0 {
                    symbols.append(ASTSymbol(
                        name: name,
                        kind: .function,
                        visibility: vis,
                        line: first.line,
                        attributes: pendingDecorators,
                        referencedTypes: lineTypes
                    ))
                }
                pendingDecorators.removeAll()
                continue
            }

            pendingDecorators.removeAll()
        }

        return FileAST(
            language: "python",
            lineCount: lineCount,
            imports: imports,
            symbols: symbols,
            referencedTypes: allTypes,
            callTargets: allCalls
        )
    }

    // MARK: - 4. Rust Structural AST Parser

    private static func parseRust(source: String, lineCount: Int) -> FileAST {
        let tokens = tokenize(source, language: "rust").filter { $0.kind != .newline }
        var imports: [ASTImport] = []
        var symbols: [ASTSymbol] = []
        var allTypes = Set<String>()
        var allCalls = Set<String>()
        var implExtras: [String: (traits: [String], members: [ASTMember], types: Set<String>)] = [:]

        var i = 0
        var braceDepth = 0
        var isPub = false

        while i < tokens.count {
            let tok = tokens[i]
            if tok.text == "{" { braceDepth += 1; i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); i += 1; continue }

            if braceDepth == 0 && tok.kind == .identifier {
                switch tok.text {
                case "pub":
                    isPub = true
                    i += 1
                    if i < tokens.count && tokens[i].text == "(" {
                        i = skipBalanced(in: tokens, from: i, open: "(", close: ")")
                    }
                    continue
                case "async", "unsafe", "const", "extern":
                    i += 1; continue

                case "use":
                    var j = i + 1
                    var pathParts: [String] = []
                    var syms: [String] = []
                    while j < tokens.count && tokens[j].text != ";" {
                        if tokens[j].text == "{" {
                            let end = findMatchingBrace(in: tokens, openIndex: j)
                            for k in (j + 1)..<end where tokens[k].kind == .identifier {
                                syms.append(tokens[k].text)
                            }
                            j = end + 1
                            continue
                        }
                        if tokens[j].kind == .identifier { pathParts.append(tokens[j].text) }
                        j += 1
                    }
                    if !pathParts.isEmpty {
                        imports.append(ASTImport(module: pathParts.joined(separator: "::"), symbols: syms, line: tok.line))
                    }
                    i = j + 1
                    isPub = false
                    continue

                case "struct", "enum", "trait":
                    if i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let kind: ASTSymbolKind = tok.text == "struct" ? .struct : (tok.text == "enum" ? .enum : .trait)
                        let name = tokens[i + 1].text
                        var j = i + 2
                        if j < tokens.count && tokens[j].text == "<" {
                            j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                        }
                        var supertypes: [String] = []
                        if kind == .trait && j < tokens.count && tokens[j].text == ":" {
                            j += 1
                            while j < tokens.count && tokens[j].text != "{" && tokens[j].text != "where" {
                                if tokens[j].kind == .identifier && isPascalCaseType(tokens[j].text) {
                                    supertypes.append(tokens[j].text)
                                }
                                j += 1
                            }
                        }
                        while j < tokens.count && tokens[j].text != "{" && tokens[j].text != ";" { j += 1 }
                        var endLine = tok.line
                        var members: [ASTMember] = []
                        var refs = Set(supertypes)
                        if j < tokens.count && tokens[j].text == "{" {
                            let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                            endLine = tokens[closeIdx].line
                            if kind == .trait {
                                members = extractRustMethods(tokens: tokens, bodyRange: (j + 1)..<closeIdx)
                            }
                            let extracted = collectTypeRefsAndCalls(in: tokens, range: (j + 1)..<closeIdx, excluding: name)
                            refs.formUnion(extracted.types)
                            allTypes.formUnion(refs)
                            i = closeIdx + 1
                        } else {
                            i = j + 1
                        }
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: kind,
                            visibility: isPub ? .public : .internal,
                            line: tok.line,
                            endLine: endLine,
                            supertypes: supertypes,
                            members: members,
                            referencedTypes: refs
                        ))
                        isPub = false
                        continue
                    }

                case "impl":
                    var j = i + 1
                    if j < tokens.count && tokens[j].text == "<" {
                        j = skipBalanced(in: tokens, from: j, open: "<", close: ">")
                    }
                    var headerTypes: [String] = []
                    var sawFor = false
                    var traitName: String? = nil
                    var targetName: String? = nil
                    while j < tokens.count && tokens[j].text != "{" {
                        if tokens[j].text == "for" {
                            sawFor = true
                            traitName = headerTypes.last
                            headerTypes.removeAll()
                            j += 1
                            continue
                        }
                        if tokens[j].text == "where" { break }
                        if tokens[j].kind == .identifier { headerTypes.append(tokens[j].text) }
                        if j + 1 < tokens.count && tokens[j + 1].text == "<" {
                            j = skipBalanced(in: tokens, from: j + 1, open: "<", close: ">")
                            continue
                        }
                        j += 1
                    }
                    targetName = headerTypes.last
                    while j < tokens.count && tokens[j].text != "{" { j += 1 }
                    if j < tokens.count && tokens[j].text == "{" {
                        let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                        let methods = extractRustMethods(tokens: tokens, bodyRange: (j + 1)..<closeIdx)
                        let (refs, calls) = collectTypeRefsAndCalls(in: tokens, range: (j + 1)..<closeIdx, excluding: targetName)
                        allTypes.formUnion(refs); allCalls.formUnion(calls)
                        if let target = targetName {
                            var entry = implExtras[target] ?? ([], [], [])
                            if sawFor, let tr = traitName, !ignoredStdTypes.contains(tr) {
                                entry.traits.append(tr)
                                entry.types.insert(tr)
                            }
                            entry.members.append(contentsOf: methods)
                            entry.types.formUnion(refs)
                            implExtras[target] = entry
                        }
                        i = closeIdx + 1
                        isPub = false
                        continue
                    }

                case "fn":
                    if i + 1 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        var j = i + 2
                        while j < tokens.count && tokens[j].text != "{" && tokens[j].text != ";" { j += 1 }
                        var endLine = tok.line
                        var refs = Set<String>()
                        var calls = Set<String>()
                        if j < tokens.count && tokens[j].text == "{" {
                            let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                            endLine = tokens[closeIdx].line
                            let extracted = collectTypeRefsAndCalls(in: tokens, range: (i + 2)..<closeIdx)
                            refs = extracted.types; calls = extracted.calls
                            i = closeIdx + 1
                        } else {
                            i = j + 1
                        }
                        allTypes.formUnion(refs); allCalls.formUnion(calls)
                        symbols.append(ASTSymbol(
                            name: name,
                            kind: .function,
                            visibility: isPub ? .public : .internal,
                            line: tok.line,
                            endLine: endLine,
                            referencedTypes: refs,
                            callTargets: calls
                        ))
                        isPub = false
                        continue
                    }

                default:
                    if isPascalCaseType(tok.text) { allTypes.insert(tok.text) }
                }
            }

            if tok.text != "pub" { isPub = false }
            i += 1
        }

        // Attach impl blocks back onto their target structs/enums
        for idx in symbols.indices {
            if let extra = implExtras[symbols[idx].name] {
                for tr in extra.traits where !symbols[idx].supertypes.contains(tr) {
                    symbols[idx].supertypes.append(tr)
                }
                symbols[idx].members.append(contentsOf: extra.members)
                symbols[idx].referencedTypes.formUnion(extra.types)
            }
        }

        return FileAST(
            language: "rust",
            lineCount: lineCount,
            imports: imports,
            symbols: symbols,
            referencedTypes: allTypes,
            callTargets: allCalls
        )
    }

    private static func extractRustMethods(tokens: [Token], bodyRange: Range<Int>) -> [ASTMember] {
        var methods: [ASTMember] = []
        var depth = 0
        var i = bodyRange.lowerBound
        while i < bodyRange.upperBound {
            let t = tokens[i]
            if t.text == "{" { depth += 1; i += 1; continue }
            if t.text == "}" { depth = max(0, depth - 1); i += 1; continue }
            if depth == 0 && t.text == "fn", i + 1 < bodyRange.upperBound, tokens[i + 1].kind == .identifier {
                let isPub = i > bodyRange.lowerBound && (tokens[i - 1].text == "pub" || (i >= 2 && tokens[i - 2].text == "pub"))
                let isAsync = i > bodyRange.lowerBound && tokens[i - 1].text == "async"
                methods.append(ASTMember(name: tokens[i + 1].text, kind: .method, line: t.line, visibility: isPub ? .public : .internal, isAsync: isAsync))
                i += 2
                continue
            }
            i += 1
        }
        return methods
    }

    // MARK: - 5. Go Structural AST Parser

    private static func parseGo(source: String, lineCount: Int) -> FileAST {
        let tokens = tokenize(source, language: "go").filter { $0.kind != .newline }
        var imports: [ASTImport] = []
        var symbols: [ASTSymbol] = []
        var allTypes = Set<String>()
        var allCalls = Set<String>()
        var receiverMethods: [String: (members: [ASTMember], types: Set<String>)] = [:]

        var i = 0
        var braceDepth = 0

        while i < tokens.count {
            let tok = tokens[i]
            if tok.text == "{" { braceDepth += 1; i += 1; continue }
            if tok.text == "}" { braceDepth = max(0, braceDepth - 1); i += 1; continue }

            if braceDepth == 0 && tok.kind == .identifier {
                switch tok.text {
                case "import":
                    if i + 1 < tokens.count && tokens[i + 1].text == "(" {
                        let end = skipBalanced(in: tokens, from: i + 1, open: "(", close: ")")
                        for k in (i + 2)..<min(end, tokens.count) where tokens[k].kind == .stringLiteral {
                            imports.append(ASTImport(module: tokens[k].text, line: tokens[k].line))
                        }
                        i = end
                        continue
                    } else if i + 1 < tokens.count && tokens[i + 1].kind == .stringLiteral {
                        imports.append(ASTImport(module: tokens[i + 1].text, line: tok.line))
                        i += 2
                        continue
                    }

                case "type":
                    if i + 2 < tokens.count, tokens[i + 1].kind == .identifier {
                        let name = tokens[i + 1].text
                        let vis: ASTVisibility = name.first?.isUppercase == true ? .public : .internal
                        let nextText = tokens[i + 2].text
                        if nextText == "struct" || nextText == "interface" {
                            let kind: ASTSymbolKind = nextText == "struct" ? .struct : .interface
                            var j = i + 3
                            while j < tokens.count && tokens[j].text != "{" { j += 1 }
                            if j < tokens.count && tokens[j].text == "{" {
                                let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                                let (refs, _) = collectTypeRefsAndCalls(in: tokens, range: (j + 1)..<closeIdx, excluding: name)
                                allTypes.formUnion(refs)
                                symbols.append(ASTSymbol(
                                    name: name,
                                    kind: kind,
                                    visibility: vis,
                                    line: tok.line,
                                    endLine: tokens[closeIdx].line,
                                    referencedTypes: refs
                                ))
                                i = closeIdx + 1
                                continue
                            }
                        } else {
                            symbols.append(ASTSymbol(name: name, kind: .typeAlias, visibility: vis, line: tok.line))
                            i += 3
                            continue
                        }
                    }

                case "func":
                    var j = i + 1
                    var receiverType: String? = nil
                    if j < tokens.count && tokens[j].text == "(" {
                        let recvEnd = skipBalanced(in: tokens, from: j, open: "(", close: ")")
                        for k in (j + 1)..<min(recvEnd, tokens.count) where tokens[k].kind == .identifier {
                            receiverType = tokens[k].text // last identifier in `(r *Server)` is `Server`
                        }
                        j = recvEnd
                    }
                    if j < tokens.count && tokens[j].kind == .identifier {
                        let fnName = tokens[j].text
                        let vis: ASTVisibility = fnName.first?.isUppercase == true ? .public : .internal
                        let sigStart = j + 1
                        while j < tokens.count && tokens[j].text != "{" { j += 1 }
                        var endLine = tok.line
                        var refs = Set<String>()
                        var calls = Set<String>()
                        if j < tokens.count && tokens[j].text == "{" {
                            let closeIdx = findMatchingBrace(in: tokens, openIndex: j)
                            endLine = tokens[closeIdx].line
                            let extracted = collectTypeRefsAndCalls(in: tokens, range: sigStart..<closeIdx, excluding: receiverType)
                            refs = extracted.types; calls = extracted.calls
                            i = closeIdx + 1
                        } else {
                            i = j + 1
                        }
                        allTypes.formUnion(refs); allCalls.formUnion(calls)
                        if let recv = receiverType {
                            var entry = receiverMethods[recv] ?? ([], [])
                            entry.members.append(ASTMember(name: fnName, kind: .method, line: tok.line, visibility: vis))
                            entry.types.formUnion(refs)
                            receiverMethods[recv] = entry
                        } else {
                            symbols.append(ASTSymbol(
                                name: fnName,
                                kind: .function,
                                visibility: vis,
                                line: tok.line,
                                endLine: endLine,
                                referencedTypes: refs,
                                callTargets: calls
                            ))
                        }
                        continue
                    }

                default:
                    if isPascalCaseType(tok.text) { allTypes.insert(tok.text) }
                }
            }
            i += 1
        }

        for idx in symbols.indices {
            if let rm = receiverMethods[symbols[idx].name] {
                symbols[idx].members.append(contentsOf: rm.members)
                symbols[idx].referencedTypes.formUnion(rm.types)
            }
        }

        return FileAST(
            language: "go",
            lineCount: lineCount,
            imports: imports,
            symbols: symbols,
            referencedTypes: allTypes,
            callTargets: allCalls
        )
    }
}
