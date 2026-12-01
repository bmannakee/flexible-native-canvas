import Foundation

public enum ThemeMode: String, Codable, Sendable, CaseIterable {
    case blueprintDark = "blueprint-dark"
    case blueprintLight = "blueprint-light"
}

public struct RGBAColor: Codable, Sendable, Equatable, Hashable {
    public var r: Float
    public var g: Float
    public var b: Float
    public var a: Float

    public init(r: Float, g: Float, b: Float, a: Float = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(hex: String, alpha: Float = 1.0) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            self.r = Float((value >> 16) & 0xFF) / 255.0
            self.g = Float((value >> 8) & 0xFF) / 255.0
            self.b = Float(value & 0xFF) / 255.0
            self.a = alpha
        } else if cleaned.count == 8 {
            self.r = Float((value >> 24) & 0xFF) / 255.0
            self.g = Float((value >> 16) & 0xFF) / 255.0
            self.b = Float((value >> 8) & 0xFF) / 255.0
            self.a = Float(value & 0xFF) / 255.0
        } else {
            self.r = 0.22
            self.g = 0.74
            self.b = 0.97
            self.a = alpha
        }
    }

    public func withAlpha(_ alpha: Float) -> RGBAColor {
        RGBAColor(r: r, g: g, b: b, a: alpha)
    }

    public var hexString: String {
        let ri = Int(max(0, min(255, round(r * 255))))
        let gi = Int(max(0, min(255, round(g * 255))))
        let bi = Int(max(0, min(255, round(b * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    public var cssRGBA: String {
        let ri = Int(max(0, min(255, round(r * 255))))
        let gi = Int(max(0, min(255, round(g * 255))))
        let bi = Int(max(0, min(255, round(b * 255))))
        return String(format: "rgba(%d, %d, %d, %.3f)", ri, gi, bi, a)
    }
}

/// Semantic accent color names with optional custom hex fallback.
public enum SemanticColor: String, Codable, Sendable, CaseIterable {
    case cyan
    case blue
    case emerald
    case amber
    case violet
    case rose
    case orange
    case teal
    case slate

    public static func from(jsonCanvasColor: String?) -> SemanticColor? {
        guard let raw = jsonCanvasColor?.lowercased() else { return nil }
        if let exact = SemanticColor(rawValue: raw) { return exact }
        switch raw {
        case "1": return .rose
        case "2": return .orange
        case "3": return .amber
        case "4": return .emerald
        case "5": return .cyan
        case "6": return .violet
        default: return nil
        }
    }

    public var jsonCanvasCode: String {
        switch self {
        case .rose: return "1"
        case .orange: return "2"
        case .amber: return "3"
        case .emerald: return "4"
        case .cyan, .teal, .blue: return "5"
        case .violet: return "6"
        case .slate: return "5"
        }
    }

    public func accent(for theme: ThemeMode) -> RGBAColor {
        let cfg = ThemeRegistry.shared.config
        let overrides = (theme == .blueprintDark) ? cfg.dark.accents : cfg.light.accents
        if let customHex = overrides[self] {
            return RGBAColor(hex: customHex)
        }
        switch theme {
        case .blueprintDark:
            switch self {
            case .cyan: return RGBAColor(hex: "#38BDF8")
            case .blue: return RGBAColor(hex: "#60A5FA")
            case .emerald: return RGBAColor(hex: "#34D399")
            case .amber: return RGBAColor(hex: "#FBBF24")
            case .violet: return RGBAColor(hex: "#A78BFA")
            case .rose: return RGBAColor(hex: "#FB7185")
            case .orange: return RGBAColor(hex: "#FB923C")
            case .teal: return RGBAColor(hex: "#2DD4BF")
            case .slate: return RGBAColor(hex: "#94A3B8")
            }
        case .blueprintLight:
            switch self {
            case .cyan: return RGBAColor(hex: "#0284C7")
            case .blue: return RGBAColor(hex: "#2563EB")
            case .emerald: return RGBAColor(hex: "#047857")
            case .amber: return RGBAColor(hex: "#B45309")
            case .violet: return RGBAColor(hex: "#6D28D9")
            case .rose: return RGBAColor(hex: "#BE123C")
            case .orange: return RGBAColor(hex: "#C2410C")
            case .teal: return RGBAColor(hex: "#0F766E")
            case .slate: return RGBAColor(hex: "#475569")
            }
        }
    }

    public func fill(for theme: ThemeMode, isContainer: Bool = false) -> RGBAColor {
        let base = accent(for: theme)
        switch theme {
        case .blueprintDark:
            if isContainer {
                return RGBAColor(
                    r: 0.055 + base.r * 0.055,
                    g: 0.075 + base.g * 0.055,
                    b: 0.115 + base.b * 0.065,
                    a: 0.62
                )
            }
            return RGBAColor(
                r: 0.068 + base.r * 0.06,
                g: 0.092 + base.g * 0.06,
                b: 0.140 + base.b * 0.06,
                a: 0.96
            )
        case .blueprintLight:
            if isContainer {
                return RGBAColor(
                    r: 0.92 + base.r * 0.04,
                    g: 0.94 + base.g * 0.04,
                    b: 0.97 + base.b * 0.03,
                    a: 0.68
                )
            }
            return RGBAColor(
                r: 0.965 + base.r * 0.025,
                g: 0.975 + base.g * 0.02,
                b: 0.990 + base.b * 0.01,
                a: 0.98
            )
        }
    }
}

public struct BlueprintPalette: Sendable, Equatable {
    public var canvasBackground: RGBAColor
    public var gridMinor: RGBAColor
    public var gridMajor: RGBAColor
    public var gridOrigin: RGBAColor
    public var surface: RGBAColor
    public var surfaceElevated: RGBAColor
    public var borderSubtle: RGBAColor
    public var textPrimary: RGBAColor
    public var textSecondary: RGBAColor
    public var textMuted: RGBAColor
    public var edgeDefault: RGBAColor
    public var selectionAccent: RGBAColor
    public var agentPulse: RGBAColor
    public var guideLine: RGBAColor
    public var accents: [SemanticColor: RGBAColor]

    public init(
        canvasBackground: RGBAColor,
        gridMinor: RGBAColor,
        gridMajor: RGBAColor,
        gridOrigin: RGBAColor,
        surface: RGBAColor,
        surfaceElevated: RGBAColor,
        borderSubtle: RGBAColor,
        textPrimary: RGBAColor,
        textSecondary: RGBAColor,
        textMuted: RGBAColor,
        edgeDefault: RGBAColor,
        selectionAccent: RGBAColor,
        agentPulse: RGBAColor,
        guideLine: RGBAColor,
        accents: [SemanticColor: RGBAColor] = [:]
    ) {
        self.canvasBackground = canvasBackground
        self.gridMinor = gridMinor
        self.gridMajor = gridMajor
        self.gridOrigin = gridOrigin
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.borderSubtle = borderSubtle
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.edgeDefault = edgeDefault
        self.selectionAccent = selectionAccent
        self.agentPulse = agentPulse
        self.guideLine = guideLine
        self.accents = accents
    }

    public func accent(for color: SemanticColor, fallbackTheme: ThemeMode) -> RGBAColor {
        accents[color] ?? color.accent(for: fallbackTheme)
    }

    public static func palette(for theme: ThemeMode) -> BlueprintPalette {
        let cfg = ThemeRegistry.shared.config
        let ov = (theme == .blueprintDark) ? cfg.dark : cfg.light

        func pick(_ overrideHex: String?, default defaultColor: RGBAColor) -> RGBAColor {
            guard let hex = overrideHex else { return defaultColor }
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            return RGBAColor(hex: hex, alpha: cleaned.count == 8 ? 1.0 : defaultColor.a)
        }

        switch theme {
        case .blueprintDark:
            return BlueprintPalette(
                canvasBackground: pick(ov.background, default: RGBAColor(hex: "#090D16")),
                gridMinor: pick(ov.gridMinor, default: RGBAColor(hex: "#182338", alpha: 0.68)),
                gridMajor: pick(ov.gridMajor, default: RGBAColor(hex: "#233554", alpha: 0.72)),
                gridOrigin: pick(ov.gridOrigin, default: RGBAColor(hex: "#38BDF8", alpha: 0.28)),
                surface: pick(ov.surface, default: RGBAColor(hex: "#0F172A", alpha: 0.94)),
                surfaceElevated: pick(ov.surfaceElevated, default: RGBAColor(hex: "#162036", alpha: 0.96)),
                borderSubtle: pick(ov.border, default: RGBAColor(hex: "#26354E", alpha: 0.9)),
                textPrimary: pick(ov.textPrimary, default: RGBAColor(hex: "#E6EDF7")),
                textSecondary: pick(ov.textSecondary, default: RGBAColor(hex: "#94A3B8")),
                textMuted: pick(ov.textMuted, default: RGBAColor(hex: "#64748B")),
                edgeDefault: pick(ov.edgeDefault, default: RGBAColor(hex: "#64748B")),
                selectionAccent: pick(ov.selectionAccent, default: RGBAColor(hex: "#38BDF8")),
                agentPulse: pick(ov.agentPulse, default: RGBAColor(hex: "#22D3EE")),
                guideLine: pick(ov.guideLine, default: RGBAColor(hex: "#F43F5E", alpha: 0.85))
            )
        case .blueprintLight:
            return BlueprintPalette(
                canvasBackground: pick(ov.background, default: RGBAColor(hex: "#F7F9FC")),
                gridMinor: pick(ov.gridMinor, default: RGBAColor(hex: "#DCE5F0", alpha: 0.85)),
                gridMajor: pick(ov.gridMajor, default: RGBAColor(hex: "#C4D4E8", alpha: 0.85)),
                gridOrigin: pick(ov.gridOrigin, default: RGBAColor(hex: "#0284C7", alpha: 0.28)),
                surface: pick(ov.surface, default: RGBAColor(hex: "#FFFFFF", alpha: 0.96)),
                surfaceElevated: pick(ov.surfaceElevated, default: RGBAColor(hex: "#F1F5F9", alpha: 0.98)),
                borderSubtle: pick(ov.border, default: RGBAColor(hex: "#CBD5E1", alpha: 0.95)),
                textPrimary: pick(ov.textPrimary, default: RGBAColor(hex: "#0F172A")),
                textSecondary: pick(ov.textSecondary, default: RGBAColor(hex: "#334155")),
                textMuted: pick(ov.textMuted, default: RGBAColor(hex: "#64748B")),
                edgeDefault: pick(ov.edgeDefault, default: RGBAColor(hex: "#64748B")),
                selectionAccent: pick(ov.selectionAccent, default: RGBAColor(hex: "#0284C7")),
                agentPulse: pick(ov.agentPulse, default: RGBAColor(hex: "#0891B2")),
                guideLine: pick(ov.guideLine, default: RGBAColor(hex: "#E11D48", alpha: 0.85))
            )
        }
    }
}
