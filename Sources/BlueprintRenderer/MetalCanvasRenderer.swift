import Foundation
import Metal
import MetalKit
import simd
import BlueprintCore

// MARK: - GPU Buffer Structs (1:1 layout match with MetalShaders.swift)

struct FrameUniforms {
    var viewportSize: SIMD2<Float>
    var cameraCenter: SIMD2<Float>
    var zoom: Float
    var time: Float
    var backingScale: Float
    var isLightTheme: Float
    var bgColor: SIMD4<Float>
    var gridMinorColor: SIMD4<Float>
    var gridMajorColor: SIMD4<Float>
    var gridOriginColor: SIMD4<Float>
    var gridParams: SIMD4<Float>
}

struct NodeInstanceGPU {
    var rect: SIMD4<Float>
    var fillColor: SIMD4<Float>
    var accentColor: SIMD4<Float>
    var shapeId: UInt32
    var flags: UInt32
    var pulse: Float
    var cornerRadius: Float
}

struct EdgeSegInstanceGPU {
    var p0: SIMD2<Float>
    var p1: SIMD2<Float>
    var color: SIMD4<Float>
    var width: Float
    var arcStart: Float
    var totalLength: Float
    var styleFlags: UInt32
}

struct FlatVertexGPU {
    var worldPos: SIMD2<Float>
    var color: SIMD4<Float>
}

struct TextQuadUniformGPU {
    var worldRect: SIMD4<Float>
    var opacity: Float
    var _pad0: Float = 0
    var _pad1: Float = 0
    var _pad2: Float = 0
}

public struct CanvasInteractionOverlay: Sendable {
    public var selectedNodeIds: Set<String> = []
    public var selectedEdgeIds: Set<String> = []
    public var hoveredNodeId: String?
    public var hoveredEdgeId: String?
    public var hoveredPort: (nodeId: String, side: PortSide)?
    public var marqueeWorldRect: Rect2D?
    public var alignmentGuides: [AlignmentGuide] = []
    public var draftEdgeStart: Point2D?
    public var draftEdgeEnd: Point2D?
    public var highlightedNodeIds: Set<String> = []
    public var highlightedEdgeIds: Set<String> = []
    public var nodeAnnotations: [String: ElementAnnotation] = [:]
    public var edgeAnnotations: [String: ElementAnnotation] = [:]

    public init() {}
}

public struct RenderTelemetry: Sendable {
    public var fps: Double = 120
    public var visibleNodes: Int = 0
    public var visibleEdges: Int = 0
    public var frameTimeMs: Double = 0
}

/// High-performance 120Hz ProMotion Metal canvas renderer.
@MainActor
public final class MetalCanvasRenderer: NSObject, MTKViewDelegate {
    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let gridPipeline: MTLRenderPipelineState
    private let nodePipeline: MTLRenderPipelineState
    private let edgePipeline: MTLRenderPipelineState
    private let flatPipeline: MTLRenderPipelineState
    private let textPipeline: MTLRenderPipelineState
    private let textCache: TextTextureCache

    public var engine: GraphEngine
    public var camera: CameraController
    /// Optional per-view theme override (applies cleanly without modifying global config).
    public var activeTheme: ThemeMode?
    /// Optional per-view palette override (isolates host app colors from ~/.config/blueprint/config.toml).
    public var customPalette: BlueprintPalette?
    /// Optional per-view grid configuration override.
    public var customGrid: GridConfig?
    /// When false (e.g. `.review` / read-only mode), hides port anchors & resize handles.
    public var showEditHandles: Bool = true
    public var overlay = CanvasInteractionOverlay()
    public var onTelemetry: ((RenderTelemetry) -> Void)?

    /// Swaps the active document engine & camera instantaneously when switching canvas tabs.
    public func switchSession(engine: GraphEngine, camera: CameraController) {
        self.engine = engine
        self.camera = camera
        self.nodePulseStart.removeAll()
        self.animatedRects.removeAll()
        self.isInterpolatingNodes = false
        self.overlay = CanvasInteractionOverlay()
    }

    // Live agent touch pulse timestamps (nodeId -> expiration time)
    private var nodePulseStart: [String: CFTimeInterval] = [:]
    private let pulseDuration: CFTimeInterval = 1.35

    // Smooth visual position interpolation for auto-layout / agent moves
    private var animatedRects: [String: Rect2D] = [:]
    private var isInterpolatingNodes: Bool = false

    private let startTime: CFTimeInterval = CACurrentMediaTime()
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var smoothedFPS: Double = 120.0
    private var telemetryCounter: Int = 0

    public init?(device: MTLDevice, engine: GraphEngine, camera: CameraController) {
        self.device = device
        guard let queue = device.makeCommandQueue() else { return nil }
        self.commandQueue = queue
        self.engine = engine
        self.camera = camera
        self.textCache = TextTextureCache(device: device)

        do {
            let library = try device.makeLibrary(source: MetalShaders.source, options: nil)
            self.gridPipeline = try Self.makePipeline(device: device, library: library, vertex: "gridVertex", fragment: "gridFragment", blend: false)
            self.nodePipeline = try Self.makePipeline(device: device, library: library, vertex: "nodeVertex", fragment: "nodeFragment", blend: true)
            self.edgePipeline = try Self.makePipeline(device: device, library: library, vertex: "edgeSegVertex", fragment: "edgeSegFragment", blend: true)
            self.flatPipeline = try Self.makePipeline(device: device, library: library, vertex: "flatVertex", fragment: "flatFragment", blend: true)
            self.textPipeline = try Self.makePipeline(device: device, library: library, vertex: "textQuadVertex", fragment: "textQuadFragment", blend: true)
        } catch {
            print("[BlueprintRenderer] Metal shader compilation failed: \(error)")
            return nil
        }

        super.init()
    }

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String,
        blend: Bool
    ) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: vertex)
        desc.fragmentFunction = library.makeFunction(name: fragment)
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        if blend {
            desc.colorAttachments[0].isBlendingEnabled = true
            desc.colorAttachments[0].rgbBlendOperation = .add
            desc.colorAttachments[0].alphaBlendOperation = .add
            desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: desc)
    }

    /// Triggers crisp cyan agent-touch pulse rings on the given nodes.
    public func pulseNodes(_ nodeIds: [String]) {
        let now = CACurrentMediaTime()
        for id in nodeIds {
            nodePulseStart[id] = now
        }
    }

    /// Snapshots current visual rects right before an auto-layout or agent move so nodes glide smoothly.
    public func captureCurrentRectsForTransition() {
        for n in engine.document.nodes {
            if animatedRects[n.id] == nil {
                animatedRects[n.id] = n.frame
            }
        }
        isInterpolatingNodes = true
    }

    public func snapNodeAnimations() {
        animatedRects.removeAll()
        isInterpolatingNodes = false
    }

    public var needsContinuousRedraw: Bool {
        if camera.isAnimating || isInterpolatingNodes { return true }
        if !nodePulseStart.isEmpty { return true }
        if engine.document.edges.contains(where: { $0.animated }) { return true }
        return false
    }

    // MARK: - MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let scale = max(1.0, view.window?.backingScaleFactor ?? 2.0)
        camera.viewportSize = Point2D(x: Double(size.width / scale), y: Double(size.height / scale))
    }

    public func draw(in view: MTKView) {
        let frameStart = CACurrentMediaTime()
        let dt = max(1.0 / 240.0, min(0.05, frameStart - lastFrameTime))
        lastFrameTime = frameStart

        let scale = max(1.0, view.window?.backingScaleFactor ?? 2.0)
        if view.bounds.width > 0 && view.bounds.height > 0 {
            camera.viewportSize = Point2D(x: Double(view.bounds.width), y: Double(view.bounds.height))
        }

        camera.step(dt: dt)
        stepNodeAnimations(dt: dt)
        prunePulses(now: frameStart)

        guard let passDesc = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc)
        else { return }

        textCache.beginFrame()

        let doc = engine.document
        let effectiveTheme = activeTheme ?? doc.theme
        let palette = customPalette ?? BlueprintPalette.palette(for: effectiveTheme)
        let now = Float(frameStart - startTime)

        let gridCfg = customGrid ?? ThemeRegistry.shared.config.grid
        let effectiveGridStyle: Float = gridCfg.enabled ? gridCfg.style.shaderStyleID : GridStyle.none.shaderStyleID

        var uniforms = FrameUniforms(
            viewportSize: SIMD2(Float(camera.viewportSize.x), Float(camera.viewportSize.y)),
            cameraCenter: SIMD2(Float(camera.center.x), Float(camera.center.y)),
            zoom: Float(camera.zoom),
            time: now,
            backingScale: Float(scale),
            isLightTheme: effectiveTheme == .blueprintLight ? 1.0 : 0.0,
            bgColor: simd4(palette.canvasBackground),
            gridMinorColor: simd4(palette.gridMinor),
            gridMajorColor: simd4(palette.gridMajor),
            gridOriginColor: simd4(palette.gridOrigin),
            gridParams: SIMD4(
                effectiveGridStyle,
                Float(gridCfg.weight),
                Float(gridCfg.opacity),
                gridCfg.showOrigin ? 1.0 : 0.0
            )
        )

        // Pass 1: Infinite Architectural Blueprint Grid
        enc.setRenderPipelineState(gridPipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        let visibleWorld = camera.visibleWorldRect().insetBy(dx: -160 / max(camera.zoom, 0.1), dy: -160 / max(camera.zoom, 0.1))
        let orderedNodes = engine.renderOrderedNodes()

        var containerNodes: [CanvasNode] = []
        var leafNodes: [CanvasNode] = []
        containerNodes.reserveCapacity(orderedNodes.count / 4)
        leafNodes.reserveCapacity(orderedNodes.count)

        for n in orderedNodes {
            let r = visualRect(for: n)
            guard r.intersects(visibleWorld) else { continue }
            if n.kind.isContainer {
                containerNodes.append(n)
            } else {
                leafNodes.append(n)
            }
        }

        // Pass 2a: Container Nodes (behind edges)
        drawNodesBatch(enc: enc, nodes: containerNodes, uniforms: &uniforms, theme: effectiveTheme, palette: palette, now: frameStart)
        drawNodeTextQuads(enc: enc, nodes: containerNodes, uniforms: &uniforms, theme: effectiveTheme, palette: palette, backingScale: scale)

        // Pass 3: Edge lines & arrowheads (labels deferred to Pass 4 above leaf nodes!)
        let (visibleEdgeCount, deferredEdgeLabels) = drawEdgesPass(enc: enc, doc: doc, theme: effectiveTheme, uniforms: &uniforms, visibleWorld: visibleWorld, palette: palette)

        // Pass 2b: Foreground Leaf Nodes + Crisp CoreText Cards (including state circle captions!)
        drawNodesBatch(enc: enc, nodes: leafNodes, uniforms: &uniforms, theme: effectiveTheme, palette: palette, now: frameStart)
        drawNodeTextQuads(enc: enc, nodes: leafNodes, uniforms: &uniforms, theme: effectiveTheme, palette: palette, backingScale: scale)

        // Pass 4: Edge Label Pills & Element Annotation Badges on top of leaf nodes
        drawEdgeLabelsPass(enc: enc, labels: deferredEdgeLabels, uniforms: &uniforms, theme: effectiveTheme, palette: palette, backingScale: scale)
        drawNodeAnnotationBadgesPass(enc: enc, nodes: containerNodes + leafNodes, uniforms: &uniforms, theme: effectiveTheme, palette: palette, backingScale: scale)

        // Pass 5: Interactive Overlays (Alignment Guides, Ports, Resize Handles, Draft Edge, Marquee)
        drawOverlaysPass(enc: enc, doc: doc, uniforms: &uniforms, palette: palette)

        enc.endEncoding()
        cmdBuf.present(drawable)
        cmdBuf.commit()

        // Telemetry
        let frameMs = (CACurrentMediaTime() - frameStart) * 1000.0
        let instFPS = min(240.0, 1.0 / max(dt, 0.001))
        smoothedFPS = smoothedFPS * 0.9 + instFPS * 0.1
        telemetryCounter += 1
        if telemetryCounter % 15 == 0 {
            onTelemetry?(RenderTelemetry(
                fps: smoothedFPS,
                visibleNodes: containerNodes.count + leafNodes.count,
                visibleEdges: visibleEdgeCount,
                frameTimeMs: frameMs
            ))
        }
    }

    // MARK: - Sub-passes

    private func drawNodesBatch(
        enc: MTLRenderCommandEncoder,
        nodes: [CanvasNode],
        uniforms: inout FrameUniforms,
        theme: ThemeMode,
        palette: BlueprintPalette,
        now: CFTimeInterval
    ) {
        guard !nodes.isEmpty else { return }
        var instances: [NodeInstanceGPU] = []
        instances.reserveCapacity(nodes.count)

        for n in nodes {
            let r = visualRect(for: n)
            let ann = overlay.nodeAnnotations[n.id]
            var flags: UInt32 = 0
            if overlay.selectedNodeIds.contains(n.id) { flags |= 1 }
            if overlay.hoveredNodeId == n.id { flags |= 2 }
            if overlay.highlightedNodeIds.contains(n.id) { flags |= 4 }
            if n.codeRef != nil { flags |= 8 }
            if ann?.dashed == true { flags |= 16 }
            if ann?.warningColor != nil { flags |= 32 }

            var pulse: Float = 0
            if let t0 = nodePulseStart[n.id] {
                let elapsed = now - t0
                if elapsed < pulseDuration {
                    pulse = Float(max(0.0, 1.0 - elapsed / pulseDuration))
                }
            }

            let radius: Float
            switch n.shape {
            case .rounded: radius = 8.0
            case .blueprint, .note: radius = 3.5
            case .container: radius = 5.0
            default: radius = 4.0
            }

            let baseAccent = n.customHex.flatMap({ $0.isEmpty ? nil : RGBAColor(hex: $0) }) ?? palette.accent(for: n.color, fallbackTheme: theme)
            let effectiveAccent = ann?.warningColor ?? ann?.outlineColor ?? baseAccent
            var effectiveFill = n.resolvedFillColor(for: theme)
            if let op = ann?.opacity {
                effectiveFill = effectiveFill.withAlpha(effectiveFill.a * op)
            }

            instances.append(NodeInstanceGPU(
                rect: SIMD4(Float(r.x), Float(r.y), Float(r.width), Float(r.height)),
                fillColor: simd4(effectiveFill),
                accentColor: simd4(effectiveAccent),
                shapeId: n.shape.shaderShapeID,
                flags: flags,
                pulse: pulse,
                cornerRadius: radius
            ))
        }

        enc.setRenderPipelineState(nodePipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        let byteCount = instances.count * MemoryLayout<NodeInstanceGPU>.stride
        if let buf = device.makeBuffer(bytes: instances, length: byteCount, options: .storageModeShared) {
            enc.setVertexBuffer(buf, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: instances.count)
        }
    }

    private func drawNodeTextQuads(
        enc: MTLRenderCommandEncoder,
        nodes: [CanvasNode],
        uniforms: inout FrameUniforms,
        theme: ThemeMode,
        palette: BlueprintPalette,
        backingScale: CGFloat
    ) {
        // Fade text gracefully only at extreme micro-zoom (< 14%)
        guard camera.zoom > 0.11, !nodes.isEmpty else { return }
        let textAlpha = Float(min(1.0, max(0.0, (camera.zoom - 0.11) / 0.12)))

        enc.setRenderPipelineState(textPipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)

        for n in nodes {
            let r = visualRect(for: n)
            let nodeOp = overlay.nodeAnnotations[n.id]?.opacity ?? 1.0
            if let cached = textCache.textureForNode(n, theme: theme, palette: palette, backingScale: backingScale) {
                var q = TextQuadUniformGPU(
                    worldRect: SIMD4(Float(r.x), Float(r.y), Float(r.width), Float(r.height)),
                    opacity: textAlpha * nodeOp
                )
                enc.setVertexBytes(&q, length: MemoryLayout<TextQuadUniformGPU>.stride, index: 1)
                enc.setFragmentTexture(cached.texture, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            } else if let cap = textCache.textureForStateCaption(n, theme: theme, palette: palette, backingScale: backingScale) {
                let capX = r.midX - cap.worldWidth * 0.5
                let capY = r.maxY + 6.0
                var q = TextQuadUniformGPU(
                    worldRect: SIMD4(Float(capX), Float(capY), Float(cap.worldWidth), Float(cap.worldHeight)),
                    opacity: textAlpha * nodeOp
                )
                enc.setVertexBytes(&q, length: MemoryLayout<TextQuadUniformGPU>.stride, index: 1)
                enc.setFragmentTexture(cap.texture, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
        }
    }

    private func drawNodeAnnotationBadgesPass(
        enc: MTLRenderCommandEncoder,
        nodes: [CanvasNode],
        uniforms: inout FrameUniforms,
        theme: ThemeMode,
        palette: BlueprintPalette,
        backingScale: CGFloat
    ) {
        guard camera.zoom > 0.20, !overlay.nodeAnnotations.isEmpty else { return }
        enc.setRenderPipelineState(textPipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)

        for n in nodes {
            guard let ann = overlay.nodeAnnotations[n.id],
                  let text = ann.badgeText, !text.isEmpty
            else { continue }
            let badgeCol = ann.badgeColor ?? ann.warningColor ?? ann.outlineColor ?? palette.selectionAccent
            guard let cached = textCache.textureForAnnotationBadge(
                elementId: n.id,
                text: text,
                accent: badgeCol,
                theme: theme,
                palette: palette,
                backingScale: backingScale
            ) else { continue }
            let r = visualRect(for: n)
            let bx = r.maxX - cached.worldWidth + 6.0
            let by = r.minY - cached.worldHeight * 0.55
            var q = TextQuadUniformGPU(
                worldRect: SIMD4(Float(bx), Float(by), Float(cached.worldWidth), Float(cached.worldHeight)),
                opacity: 1.0
            )
            enc.setVertexBytes(&q, length: MemoryLayout<TextQuadUniformGPU>.stride, index: 1)
            enc.setFragmentTexture(cached.texture, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }

    private struct DeferredEdgeLabel {
        let edge: CanvasEdge
        let pos: Point2D
        let color: RGBAColor
    }

    private func drawEdgesPass(
        enc: MTLRenderCommandEncoder,
        doc: CanvasDocument,
        theme: ThemeMode,
        uniforms: inout FrameUniforms,
        visibleWorld: Rect2D,
        palette: BlueprintPalette
    ) -> (Int, [DeferredEdgeLabel]) {
        var segs: [EdgeSegInstanceGPU] = []
        var arrowVerts: [FlatVertexGPU] = []
        var labelsToDraw: [DeferredEdgeLabel] = []
        var visibleCount = 0

        for edge in doc.edges {
            guard let routed = engine.routedEdges[edge.id], routed.points.count >= 2 else { continue }

            // Quick coarse visibility check
            var minX = Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude
            var maxX = -Double.greatestFiniteMagnitude
            var maxY = -Double.greatestFiniteMagnitude
            for pt in routed.points {
                minX = min(minX, pt.x); minY = min(minY, pt.y)
                maxX = max(maxX, pt.x); maxY = max(maxY, pt.y)
            }
            let eBox = Rect2D(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
            guard eBox.intersects(visibleWorld) else { continue }
            visibleCount += 1

            let isSelected = overlay.selectedEdgeIds.contains(edge.id)
            let isHovered = overlay.hoveredEdgeId == edge.id
            let isHighlighted = overlay.highlightedEdgeIds.contains(edge.id)
            let edgeAnn = overlay.edgeAnnotations[edge.id]
            let defaultEdgeCol = edge.customHex.flatMap({ $0.isEmpty ? nil : RGBAColor(hex: $0) })
                ?? edge.color.map({ palette.accent(for: $0, fallbackTheme: theme) })
                ?? palette.edgeDefault
            var baseColor = isSelected ? palette.selectionAccent : (edgeAnn?.warningColor ?? edgeAnn?.outlineColor ?? defaultEdgeCol)
            if let op = edgeAnn?.opacity { baseColor = baseColor.withAlpha(baseColor.a * op) }
            let color4 = simd4(baseColor)

            var styleFlags: UInt32 = 0
            if edgeAnn?.dashed == true {
                styleFlags |= 1
            } else {
                switch edge.lineStyle {
                case .solid: styleFlags |= 0
                case .dashed: styleFlags |= 1
                case .dotted: styleFlags |= 2
                }
            }
            if edge.animated { styleFlags |= 4 }
            if isSelected || isHovered || isHighlighted || edgeAnn?.warningColor != nil { styleFlags |= 8 }

            let width = Float(edge.strokeWidth + (edgeAnn?.warningColor != nil ? 1.2 : (isSelected ? 1.1 : (isHovered ? 0.6 : 0.0))))
            var arcAccum: Float = 0

            for i in 0..<(routed.points.count - 1) {
                let a = routed.points[i]
                let b = routed.points[i + 1]
                let len = Float(a.distance(to: b))
                if len < 0.05 { continue }
                segs.append(EdgeSegInstanceGPU(
                    p0: SIMD2(Float(a.x), Float(a.y)),
                    p1: SIMD2(Float(b.x), Float(b.y)),
                    color: color4,
                    width: width,
                    arcStart: arcAccum,
                    totalLength: Float(routed.totalLength),
                    styleFlags: styleFlags
                ))
                arcAccum += len
            }

            // Arrowheads
            if edge.toArrow != .none, let tip = routed.points.last {
                appendArrowhead(to: &arrowVerts, tip: tip, dir: routed.endTangent, style: edge.toArrow, color: color4)
            }
            if edge.fromArrow != .none, let tip = routed.points.first {
                let rev = Point2D(x: -routed.startTangent.x, y: -routed.startTangent.y)
                appendArrowhead(to: &arrowVerts, tip: tip, dir: rev, style: edge.fromArrow, color: color4)
            }

            if let lbl = edge.label, !lbl.isEmpty {
                labelsToDraw.append(DeferredEdgeLabel(edge: edge, pos: routed.labelPosition, color: baseColor))
            }
        }

        // Draft edge being interactively drawn from a port
        if let start = overlay.draftEdgeStart, let end = overlay.draftEdgeEnd {
            let c = simd4(palette.selectionAccent)
            segs.append(EdgeSegInstanceGPU(
                p0: SIMD2(Float(start.x), Float(start.y)),
                p1: SIMD2(Float(end.x), Float(end.y)),
                color: c,
                width: 2.2,
                arcStart: 0,
                totalLength: Float(start.distance(to: end)),
                styleFlags: 1 | 4 | 8 // dashed + animated
            ))
            let dir = normalize2D(end - start)
            appendArrowhead(to: &arrowVerts, tip: end, dir: dir, style: .arrow, color: c)
        }

        if !segs.isEmpty {
            enc.setRenderPipelineState(edgePipeline)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            let bytes = segs.count * MemoryLayout<EdgeSegInstanceGPU>.stride
            if let buf = device.makeBuffer(bytes: segs, length: bytes, options: .storageModeShared) {
                enc.setVertexBuffer(buf, offset: 0, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: segs.count)
            }
        }

        if !arrowVerts.isEmpty {
            enc.setRenderPipelineState(flatPipeline)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            let bytes = arrowVerts.count * MemoryLayout<FlatVertexGPU>.stride
            if let buf = device.makeBuffer(bytes: arrowVerts, length: bytes, options: .storageModeShared) {
                enc.setVertexBuffer(buf, offset: 0, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: arrowVerts.count)
            }
        }

        return (visibleCount, labelsToDraw)
    }

    private func drawEdgeLabelsPass(
        enc: MTLRenderCommandEncoder,
        labels: [DeferredEdgeLabel],
        uniforms: inout FrameUniforms,
        theme: ThemeMode,
        palette: BlueprintPalette,
        backingScale: CGFloat
    ) {
        guard camera.zoom > 0.22 && !labels.isEmpty else { return }
        enc.setRenderPipelineState(textPipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for item in labels {
            guard let lbl = item.edge.label,
                  let cached = textCache.textureForEdgeLabel(
                    edgeId: item.edge.id,
                    label: lbl,
                    accent: item.color,
                    theme: theme,
                    palette: palette,
                    backingScale: backingScale
                  )
            else { continue }
            var q = TextQuadUniformGPU(
                worldRect: SIMD4(
                    Float(item.pos.x - cached.worldWidth * 0.5),
                    Float(item.pos.y - cached.worldHeight * 0.5),
                    Float(cached.worldWidth),
                    Float(cached.worldHeight)
                ),
                opacity: 1.0
            )
            enc.setVertexBytes(&q, length: MemoryLayout<TextQuadUniformGPU>.stride, index: 1)
            enc.setFragmentTexture(cached.texture, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }

    private func drawOverlaysPass(
        enc: MTLRenderCommandEncoder,
        doc: CanvasDocument,
        uniforms: inout FrameUniforms,
        palette: BlueprintPalette
    ) {
        var verts: [FlatVertexGPU] = []
        let invZoom = 1.0 / max(camera.zoom, 0.2)

        // 1. Smart alignment guides (crisp rose/magenta laser lines while dragging)
        let guideColor = simd4(palette.guideLine)
        let guideThickness = 1.1 * invZoom
        for g in overlay.alignmentGuides {
            switch g.axis {
            case .vertical:
                appendRect(&verts, rect: Rect2D(x: g.position - guideThickness * 0.5, y: g.start, width: guideThickness, height: g.end - g.start), color: guideColor)
            case .horizontal:
                appendRect(&verts, rect: Rect2D(x: g.start, y: g.position - guideThickness * 0.5, width: g.end - g.start, height: guideThickness), color: guideColor)
            }
        }

        // 2. Port handles on hovered or single-selected node (edit mode only)
        if showEditHandles {
            let portCandidates = Set([overlay.hoveredNodeId].compactMap { $0 }).union(overlay.selectedNodeIds.count == 1 ? overlay.selectedNodeIds : [])
            for nid in portCandidates {
                guard let node = engine.node(id: nid) else { continue }
                let portR = 4.6 * invZoom
                for side in [PortSide.top, .right, .bottom, .left] {
                    let pt = node.portPoint(for: side)
                    let isHot = overlay.hoveredPort?.nodeId == nid && overlay.hoveredPort?.side == side
                    let r = isHot ? portR * 1.4 : portR
                    let outerCol = simd4(palette.selectionAccent)
                    let innerCol = simd4(palette.canvasBackground)
                    appendDiamond(&verts, center: pt, radius: r, color: outerCol)
                    if !isHot {
                        appendDiamond(&verts, center: pt, radius: r * 0.52, color: innerCol)
                    }
                }
            }

            // 3. Resize handles on single-selected node (edit mode only)
            if overlay.selectedNodeIds.count == 1, let sid = overlay.selectedNodeIds.first, let node = engine.node(id: sid), !node.locked {
                let hs = 4.2 * invZoom
                let corners = [
                    Point2D(x: node.x, y: node.y),
                    Point2D(x: node.x + node.width, y: node.y),
                    Point2D(x: node.x, y: node.y + node.height),
                    Point2D(x: node.x + node.width, y: node.y + node.height)
                ]
                let handleFill = simd4(palette.surface)
                let handleBorder = simd4(palette.selectionAccent)
                for c in corners {
                    appendRect(&verts, rect: Rect2D(x: c.x - hs, y: c.y - hs, width: hs * 2, height: hs * 2), color: handleBorder)
                    appendRect(&verts, rect: Rect2D(x: c.x - hs * 0.62, y: c.y - hs * 0.62, width: hs * 1.24, height: hs * 1.24), color: handleFill)
                }
            }
        }

        // 4. Selection marquee box
        if let m = overlay.marqueeWorldRect {
            let fillCol = simd4(palette.selectionAccent.withAlpha(0.12))
            let borderCol = simd4(palette.selectionAccent.withAlpha(0.85))
            let bw = 1.2 * invZoom
            appendRect(&verts, rect: m, color: fillCol)
            appendRect(&verts, rect: Rect2D(x: m.minX, y: m.minY, width: m.width, height: bw), color: borderCol)
            appendRect(&verts, rect: Rect2D(x: m.minX, y: m.maxY - bw, width: m.width, height: bw), color: borderCol)
            appendRect(&verts, rect: Rect2D(x: m.minX, y: m.minY, width: bw, height: m.height), color: borderCol)
            appendRect(&verts, rect: Rect2D(x: m.maxX - bw, y: m.minY, width: bw, height: m.height), color: borderCol)
        }

        guard !verts.isEmpty else { return }
        enc.setRenderPipelineState(flatPipeline)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        let bytes = verts.count * MemoryLayout<FlatVertexGPU>.stride
        if let buf = device.makeBuffer(bytes: verts, length: bytes, options: .storageModeShared) {
            enc.setVertexBuffer(buf, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: verts.count)
        }
    }

    // MARK: - Animation & Geometry Helpers

    private func visualRect(for node: CanvasNode) -> Rect2D {
        if isInterpolatingNodes, let anim = animatedRects[node.id] {
            return anim
        }
        return node.frame
    }

    private func stepNodeAnimations(dt: Double) {
        guard isInterpolatingNodes else { return }
        let alpha = 1.0 - exp(-18.0 * dt)
        var anyMoving = false
        var nextMap: [String: Rect2D] = [:]

        for n in engine.document.nodes {
            let target = n.frame
            if let cur = animatedRects[n.id] {
                let nx = cur.x + (target.x - cur.x) * alpha
                let ny = cur.y + (target.y - cur.y) * alpha
                let nw = cur.width + (target.width - cur.width) * alpha
                let nh = cur.height + (target.height - cur.height) * alpha
                let diff = abs(nx - target.x) + abs(ny - target.y) + abs(nw - target.width) + abs(nh - target.height)
                if diff > 0.35 {
                    anyMoving = true
                    nextMap[n.id] = Rect2D(x: nx, y: ny, width: nw, height: nh)
                } else {
                    nextMap[n.id] = target
                }
            } else {
                nextMap[n.id] = target
            }
        }

        if anyMoving {
            animatedRects = nextMap
        } else {
            animatedRects.removeAll()
            isInterpolatingNodes = false
        }
    }

    private func prunePulses(now: CFTimeInterval) {
        if !nodePulseStart.isEmpty {
            nodePulseStart = nodePulseStart.filter { now - $0.value < pulseDuration }
        }
    }

    private func appendArrowhead(to verts: inout [FlatVertexGPU], tip: Point2D, dir: Point2D, style: ArrowHead, color: SIMD4<Float>) {
        let len = 10.5
        let hw = 4.6
        let perp = Point2D(x: -dir.y, y: dir.x)
        let base = Point2D(x: tip.x - dir.x * len, y: tip.y - dir.y * len)
        let p1 = Point2D(x: base.x + perp.x * hw, y: base.y + perp.y * hw)
        let p2 = Point2D(x: base.x - perp.x * hw, y: base.y - perp.y * hw)

        switch style {
        case .none:
            break
        case .arrow, .openArrow:
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(tip.x), Float(tip.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(p1.x), Float(p1.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(p2.x), Float(p2.y)), color: color))
        case .diamond:
            let mid = Point2D(x: tip.x - dir.x * len * 0.65, y: tip.y - dir.y * len * 0.65)
            let back = Point2D(x: tip.x - dir.x * len * 1.3, y: tip.y - dir.y * len * 1.3)
            let d1 = Point2D(x: mid.x + perp.x * hw, y: mid.y + perp.y * hw)
            let d2 = Point2D(x: mid.x - perp.x * hw, y: mid.y - perp.y * hw)
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(tip.x), Float(tip.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(d1.x), Float(d1.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(d2.x), Float(d2.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(back.x), Float(back.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(d2.x), Float(d2.y)), color: color))
            verts.append(FlatVertexGPU(worldPos: SIMD2(Float(d1.x), Float(d1.y)), color: color))
        case .circle:
            let center = Point2D(x: tip.x - dir.x * 4.5, y: tip.y - dir.y * 4.5)
            appendDiamond(&verts, center: center, radius: 4.5, color: color)
        }
    }

    private func appendRect(_ verts: inout [FlatVertexGPU], rect: Rect2D, color: SIMD4<Float>) {
        let x0 = Float(rect.minX), y0 = Float(rect.minY)
        let x1 = Float(rect.maxX), y1 = Float(rect.maxY)
        verts.append(FlatVertexGPU(worldPos: SIMD2(x0, y0), color: color))
        verts.append(FlatVertexGPU(worldPos: SIMD2(x1, y0), color: color))
        verts.append(FlatVertexGPU(worldPos: SIMD2(x0, y1), color: color))
        verts.append(FlatVertexGPU(worldPos: SIMD2(x1, y0), color: color))
        verts.append(FlatVertexGPU(worldPos: SIMD2(x1, y1), color: color))
        verts.append(FlatVertexGPU(worldPos: SIMD2(x0, y1), color: color))
    }

    private func appendDiamond(_ verts: inout [FlatVertexGPU], center: Point2D, radius: Double, color: SIMD4<Float>) {
        let cx = Float(center.x), cy = Float(center.y), r = Float(radius)
        let top = SIMD2(cx, cy - r)
        let right = SIMD2(cx + r, cy)
        let bottom = SIMD2(cx, cy + r)
        let left = SIMD2(cx - r, cy)
        verts.append(FlatVertexGPU(worldPos: top, color: color))
        verts.append(FlatVertexGPU(worldPos: right, color: color))
        verts.append(FlatVertexGPU(worldPos: bottom, color: color))
        verts.append(FlatVertexGPU(worldPos: top, color: color))
        verts.append(FlatVertexGPU(worldPos: bottom, color: color))
        verts.append(FlatVertexGPU(worldPos: left, color: color))
    }

    private func simd4(_ c: RGBAColor) -> SIMD4<Float> {
        SIMD4(c.r, c.g, c.b, c.a)
    }

    private func normalize2D(_ v: Point2D) -> Point2D {
        let l = hypot(v.x, v.y)
        return l > 0.001 ? Point2D(x: v.x / l, y: v.y / l) : Point2D(x: 1, y: 0)
    }
}
