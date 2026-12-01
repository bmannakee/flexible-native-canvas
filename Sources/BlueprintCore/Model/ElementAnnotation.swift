import Foundation

/// Host-provided visual overlay annotation for a node or edge (e.g., PR diff status,
/// grounding warnings, linter highlights) that renders without mutating the underlying document.
public struct ElementAnnotation: Codable, Sendable, Equatable, Hashable {
    /// Overrides the element's border/stroke color when set.
    public var outlineColor: RGBAColor?
    /// Draws a prominent outer warning halo ring (distinct from selection) when set.
    public var warningColor: RGBAColor?
    /// Optional compact monospace pill rendered at the element's top-right corner (e.g., "+added", "flagged").
    public var badgeText: String?
    /// Tint color for `badgeText` pill (defaults to `warningColor ?? outlineColor`).
    public var badgeColor: RGBAColor?
    /// Renders the element's border or stroke dashed (useful for removed elements).
    public var dashed: Bool
    /// Opacity multiplier (0.0...1.0, default 1.0).
    public var opacity: Float

    public init(
        outlineColor: RGBAColor? = nil,
        warningColor: RGBAColor? = nil,
        badgeText: String? = nil,
        badgeColor: RGBAColor? = nil,
        dashed: Bool = false,
        opacity: Float = 1.0
    ) {
        self.outlineColor = outlineColor
        self.warningColor = warningColor
        self.badgeText = badgeText
        self.badgeColor = badgeColor
        self.dashed = dashed
        self.opacity = max(0.05, min(1.0, opacity))
    }
}
