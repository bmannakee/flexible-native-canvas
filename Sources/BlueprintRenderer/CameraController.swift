import Foundation
import BlueprintCore

/// Smooth 120Hz camera controller with cursor-anchored zoom, trackpad momentum, and spring transitions.
public final class CameraController: @unchecked Sendable {
    public var center: Point2D
    public var zoom: Double
    public var viewportSize: Point2D = Point2D(x: 1280, y: 800)

    public let minZoom: Double = 0.06
    public let maxZoom: Double = 6.0

    // Spring animation targets
    private var targetCenter: Point2D?
    private var targetZoom: Double?
    private var velocityCenter: Point2D = .zero
    private var velocityZoom: Double = 0.0

    public var isAnimating: Bool {
        targetCenter != nil || targetZoom != nil
    }

    public init(viewport: ViewportState = .default) {
        self.center = Point2D(x: viewport.centerX, y: viewport.centerY)
        self.zoom = max(0.06, min(6.0, viewport.zoom))
    }

    public var viewportState: ViewportState {
        ViewportState(centerX: center.x, centerY: center.y, zoom: zoom)
    }

    public func setImmediate(center: Point2D, zoom: Double) {
        self.center = center
        self.zoom = max(minZoom, min(maxZoom, zoom))
        self.targetCenter = nil
        self.targetZoom = nil
        self.velocityCenter = .zero
        self.velocityZoom = 0
    }

    public func panByScreenDelta(dx: Double, dy: Double) {
        cancelAnimation()
        center.x -= dx / zoom
        center.y -= dy / zoom
    }

    /// Zooms smoothly while keeping the world point under `screenPoint` stationary!
    public func zoom(by factor: Double, anchoredAt screenPoint: Point2D) {
        cancelAnimation()
        let worldBefore = screenToWorld(screenPoint)
        let newZoom = max(minZoom, min(maxZoom, zoom * factor))
        zoom = newZoom
        // Solve for center so worldBefore still maps to screenPoint
        center.x = worldBefore.x - (screenPoint.x - viewportSize.x * 0.5) / zoom
        center.y = worldBefore.y - (screenPoint.y - viewportSize.y * 0.5) / zoom
    }

    public func animateTo(center newCenter: Point2D, zoom newZoom: Double) {
        targetCenter = newCenter
        targetZoom = max(minZoom, min(maxZoom, newZoom))
    }

    public func fit(boundingBox: Rect2D?, paddingScreenPts: Double = 90, animated: Bool = true) {
        guard let box = boundingBox else {
            if animated { animateTo(center: .zero, zoom: 1.0) }
            else { setImmediate(center: .zero, zoom: 1.0) }
            return
        }
        let availW = max(120.0, viewportSize.x - paddingScreenPts * 2.0)
        let availH = max(120.0, viewportSize.y - paddingScreenPts * 2.0)
        let zoomX = availW / max(box.width, 60.0)
        let zoomY = availH / max(box.height, 60.0)
        let fitZoom = max(minZoom, min(1.35, min(zoomX, zoomY)))

        if animated {
            animateTo(center: box.center, zoom: fitZoom)
        } else {
            setImmediate(center: box.center, zoom: fitZoom)
        }
    }

    /// Advances critically damped spring physics; returns true if still animating.
    @discardableResult
    public func step(dt: Double) -> Bool {
        let clampedDt = min(max(dt, 1.0 / 240.0), 1.0 / 20.0)
        guard let tc = targetCenter, let tz = targetZoom else { return false }

        // Critically damped exponential smoothing (ultra-snappy macOS feel)
        let stiffness = 16.0
        let alpha = 1.0 - exp(-stiffness * clampedDt)

        center.x += (tc.x - center.x) * alpha
        center.y += (tc.y - center.y) * alpha
        zoom += (tz - zoom) * alpha

        let dist = center.distance(to: tc) * zoom
        let zoomDiff = abs(zoom - tz)
        if dist < 0.35 && zoomDiff < 0.0015 {
            center = tc
            zoom = tz
            targetCenter = nil
            targetZoom = nil
            return false
        }
        return true
    }

    public func cancelAnimation() {
        targetCenter = nil
        targetZoom = nil
    }

    // MARK: - Coordinate Conversion (Top-left origin in points)

    public func worldToScreen(_ world: Point2D) -> Point2D {
        Point2D(
            x: (world.x - center.x) * zoom + viewportSize.x * 0.5,
            y: (world.y - center.y) * zoom + viewportSize.y * 0.5
        )
    }

    public func screenToWorld(_ screen: Point2D) -> Point2D {
        Point2D(
            x: (screen.x - viewportSize.x * 0.5) / zoom + center.x,
            y: (screen.y - viewportSize.y * 0.5) / zoom + center.y
        )
    }

    public func visibleWorldRect() -> Rect2D {
        let topLeft = screenToWorld(.zero)
        let bottomRight = screenToWorld(viewportSize)
        return Rect2D(
            x: topLeft.x,
            y: topLeft.y,
            width: bottomRight.x - topLeft.x,
            height: bottomRight.y - topLeft.y
        )
    }
}
