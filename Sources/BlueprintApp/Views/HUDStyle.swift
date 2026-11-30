import SwiftUI
import BlueprintCore

extension RGBAColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }
}

struct HUDColors {
    let theme: ThemeMode
    var palette: BlueprintPalette { BlueprintPalette.palette(for: theme) }

    var panelBg: Color {
        palette.surface.withAlpha(theme == .blueprintDark ? 0.90 : 0.94).swiftUIColor
    }

    var fieldBg: Color {
        palette.surfaceElevated.withAlpha(0.92).swiftUIColor
    }

    var border: Color { palette.borderSubtle.swiftUIColor }
    var textPrimary: Color { palette.textPrimary.swiftUIColor }
    var textSecondary: Color { palette.textSecondary.swiftUIColor }
    var textMuted: Color { palette.textMuted.swiftUIColor }
    var accent: Color { palette.selectionAccent.swiftUIColor }
    var emerald: Color { SemanticColor.emerald.accent(for: theme).swiftUIColor }
    var amber: Color { SemanticColor.amber.accent(for: theme).swiftUIColor }
    var rose: Color { SemanticColor.rose.accent(for: theme).swiftUIColor }
}

struct TechnicalPanelModifier: ViewModifier {
    let theme: ThemeMode
    var cornerRadius: CGFloat = 8

    func body(content: Content) -> some View {
        let c = HUDColors(theme: theme)
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(c.panelBg)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(c.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(theme == .blueprintDark ? 0.45 : 0.12), radius: 14, x: 0, y: 6)
    }
}

extension View {
    func technicalPanel(theme: ThemeMode, cornerRadius: CGFloat = 8) -> some View {
        modifier(TechnicalPanelModifier(theme: theme, cornerRadius: cornerRadius))
    }
}
