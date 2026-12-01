import Foundation

public struct ThemePaletteOverride: Codable, Sendable, Equatable {
    public var background: String?
    public var gridMinor: String?
    public var gridMajor: String?
    public var gridOrigin: String?
    public var surface: String?
    public var surfaceElevated: String?
    public var border: String?
    public var textPrimary: String?
    public var textSecondary: String?
    public var textMuted: String?
    public var edgeDefault: String?
    public var selectionAccent: String?
    public var agentPulse: String?
    public var guideLine: String?
    public var accents: [SemanticColor: String]

    public init(
        background: String? = nil,
        gridMinor: String? = nil,
        gridMajor: String? = nil,
        gridOrigin: String? = nil,
        surface: String? = nil,
        surfaceElevated: String? = nil,
        border: String? = nil,
        textPrimary: String? = nil,
        textSecondary: String? = nil,
        textMuted: String? = nil,
        edgeDefault: String? = nil,
        selectionAccent: String? = nil,
        agentPulse: String? = nil,
        guideLine: String? = nil,
        accents: [SemanticColor: String] = [:]
    ) {
        self.background = background
        self.gridMinor = gridMinor
        self.gridMajor = gridMajor
        self.gridOrigin = gridOrigin
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.border = border
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.edgeDefault = edgeDefault
        self.selectionAccent = selectionAccent
        self.agentPulse = agentPulse
        self.guideLine = guideLine
        self.accents = accents
    }
}

public enum GridStyle: String, Codable, Sendable, CaseIterable {
    case blueprint
    case dots
    case lines
    case none

    public var shaderStyleID: Float {
        switch self {
        case .blueprint: return 0.0
        case .dots: return 1.0
        case .lines: return 2.0
        case .none: return 3.0
        }
    }
}

public struct GridConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var style: GridStyle
    /// Stroke/dot thickness multiplier (clamped 0.25...4.0, default 1.0).
    public var weight: Double
    /// Overall grid visibility multiplier (clamped 0.0...1.0, default 1.0).
    public var opacity: Double
    /// Whether to draw X/Y datum axes at world origin (0, 0).
    public var showOrigin: Bool

    public init(
        enabled: Bool = true,
        style: GridStyle = .blueprint,
        weight: Double = 1.0,
        opacity: Double = 1.0,
        showOrigin: Bool = true
    ) {
        self.enabled = enabled
        self.style = style
        self.weight = max(0.25, min(4.0, weight))
        self.opacity = max(0.0, min(1.0, opacity))
        self.showOrigin = showOrigin
    }

    public var isVisible: Bool {
        enabled && style != .none && opacity > 0.001
    }
}

public struct BlueprintConfig: Sendable, Equatable {
    public var defaultTheme: ThemeMode
    public var grid: GridConfig
    public var dark: ThemePaletteOverride
    public var light: ThemePaletteOverride

    public init(
        defaultTheme: ThemeMode = .blueprintDark,
        grid: GridConfig = GridConfig(),
        dark: ThemePaletteOverride = ThemePaletteOverride(),
        light: ThemePaletteOverride = ThemePaletteOverride()
    ) {
        self.defaultTheme = defaultTheme
        self.grid = grid
        self.dark = dark
        self.light = light
    }

    public static let `default` = BlueprintConfig()

    /// Resolves the preferred config.toml path without creating any directories or files.
    /// Search order:
    /// 1. `$BLUEPRINT_CONFIG`
    /// 2. `$XDG_CONFIG_HOME/blueprint/config.toml`
    /// 3. `~/.config/blueprint/config.toml`
    public static func resolvedConfigURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let explicit = environment["BLUEPRINT_CONFIG"], !explicit.isEmpty {
            return URL(fileURLWithPath: (explicit as NSString).expandingTildeInPath).standardizedFileURL
        }
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: (xdg as NSString).expandingTildeInPath)
                .appendingPathComponent("blueprint")
                .appendingPathComponent("config.toml")
                .standardizedFileURL
        }
        return homeDirectory
            .appendingPathComponent(".config")
            .appendingPathComponent("blueprint")
            .appendingPathComponent("config.toml")
            .standardizedFileURL
    }

    /// Loads `config.toml` if it exists; returns `.default` cleanly if missing or unreadable.
    public static func loadIfPresent(from url: URL? = nil) -> BlueprintConfig {
        let target = url ?? resolvedConfigURL()
        guard FileManager.default.fileExists(atPath: target.path),
              let content = try? String(contentsOf: target, encoding: .utf8)
        else {
            return .default
        }
        return parse(toml: content)
    }

    /// Parses a clean TOML configuration string with full tolerance for comments, whitespace,
    /// partial overrides, and unknown keys.
    public static func parse(toml: String) -> BlueprintConfig {
        var config = BlueprintConfig.default
        var currentSection = ""

        for rawLine in toml.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = stripTOMLComment(String(rawLine)).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            // Section header: [themes.dark] or [themes.light.accents]
            if line.hasPrefix("[") && line.hasSuffix("]") {
                let inner = line.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
                currentSection = inner.lowercased()
                continue
            }

            // Key = Value
            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let key = line[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let rawVal = line[line.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = unquoteTOMLString(rawVal)
            guard !key.isEmpty, !value.isEmpty else { continue }

            switch currentSection {
            case "", "general", "appearance":
                if key == "theme" || key == "default_theme" || key == "color_scheme" {
                    if let parsedTheme = parseThemeName(value) {
                        config.defaultTheme = parsedTheme
                    }
                } else if key == "grid" {
                    if let b = parseBool(value) { config.grid.enabled = b }
                }

            case "grid":
                switch key {
                case "enabled", "show", "visible":
                    if let b = parseBool(value) { config.grid.enabled = b }
                case "style":
                    if let st = GridStyle(rawValue: value.lowercased()) { config.grid.style = st }
                case "weight", "thickness", "width":
                    if let w = Double(value) { config.grid.weight = max(0.25, min(4.0, w)) }
                case "opacity", "alpha":
                    if let o = Double(value) { config.grid.opacity = max(0.0, min(1.0, o)) }
                case "origin", "show_origin", "axes":
                    if let b = parseBool(value) { config.grid.showOrigin = b }
                default:
                    break
                }

            case "themes.dark", "theme.dark", "dark":
                applyPaletteKey(key, value: value, to: &config.dark)

            case "themes.light", "theme.light", "light":
                applyPaletteKey(key, value: value, to: &config.light)

            case "themes.dark.accents", "theme.dark.accents", "dark.accents":
                if let col = SemanticColor(rawValue: key), isValidHex(value) {
                    config.dark.accents[col] = value
                }

            case "themes.light.accents", "theme.light.accents", "light.accents":
                if let col = SemanticColor(rawValue: key), isValidHex(value) {
                    config.light.accents[col] = value
                }

            default:
                break
            }
        }

        return config
    }

    public static func parseThemeName(_ raw: String) -> ThemeMode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "dark", "blueprint-dark", "blueprintdark":
            return .blueprintDark
        case "light", "blueprint-light", "blueprintlight":
            return .blueprintLight
        default:
            return nil
        }
    }

    private static func parseBool(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1", "on": return true
        case "false", "no", "0", "off": return false
        default: return nil
        }
    }

    private static func applyPaletteKey(_ key: String, value: String, to target: inout ThemePaletteOverride) {
        guard isValidHex(value) else { return }
        switch key {
        case "background", "canvas_background": target.background = value
        case "grid_minor": target.gridMinor = value
        case "grid_major": target.gridMajor = value
        case "grid_origin": target.gridOrigin = value
        case "surface": target.surface = value
        case "surface_elevated": target.surfaceElevated = value
        case "border", "border_subtle": target.border = value
        case "text_primary": target.textPrimary = value
        case "text_secondary": target.textSecondary = value
        case "text_muted": target.textMuted = value
        case "edge_default": target.edgeDefault = value
        case "selection_accent", "accent": target.selectionAccent = value
        case "agent_pulse": target.agentPulse = value
        case "guide_line": target.guideLine = value
        default:
            if let col = SemanticColor(rawValue: key) {
                target.accents[col] = value
            }
        }
    }

    private static func stripTOMLComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var out = ""
        for ch in line {
            if escaped {
                out.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                out.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                out.append(ch)
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                out.append(ch)
                continue
            }
            if ch == "#" && !inDouble && !inSingle {
                break
            }
            out.append(ch)
        }
        return out
    }

    private static func unquoteTOMLString(_ raw: String) -> String {
        if (raw.hasPrefix("\"") && raw.hasSuffix("\"")) || (raw.hasPrefix("'") && raw.hasSuffix("'")) {
            if raw.count >= 2 {
                return String(raw.dropFirst().dropLast())
            }
        }
        return raw
    }

    private static func isValidHex(_ s: String) -> Bool {
        let cleaned = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard cleaned.count == 6 || cleaned.count == 8 else { return false }
        return cleaned.allSatisfy { $0.isHexDigit }
    }
}

/// Thread-safe global theme configuration store consulted by `BlueprintPalette`, `SemanticColor`,
/// `TextTextureCache`, `SVGExporter`, and `PNGExporter`.
public final class ThemeRegistry: @unchecked Sendable {
    public static let shared = ThemeRegistry()

    private let lock = NSLock()
    private var _config: BlueprintConfig
    private var _revision: Int = 1

    private init() {
        self._config = BlueprintConfig.loadIfPresent()
    }

    public var config: BlueprintConfig {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }

    public var revision: Int {
        lock.lock()
        defer { lock.unlock() }
        return _revision
    }

    @discardableResult
    public func apply(_ config: BlueprintConfig) -> Int {
        lock.lock()
        defer { lock.unlock() }
        if _config != config {
            _config = config
            _revision += 1
        }
        return _revision
    }

    @discardableResult
    public func reloadFromDisk(url: URL? = nil) -> BlueprintConfig {
        let loaded = BlueprintConfig.loadIfPresent(from: url)
        apply(loaded)
        return loaded
    }
}
