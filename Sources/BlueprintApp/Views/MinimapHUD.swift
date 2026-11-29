import SwiftUI
import BlueprintCore

struct MinimapHUD: View {
    @Bindable var appState: AppState
    private let mapW: CGFloat = 176
    private let mapH: CGFloat = 104

    var body: some View {
        let c = HUDColors(theme: appState.theme)
        VStack(alignment: .trailing, spacing: 6) {
            // Interactive Vector Minimap
            GeometryReader { _ in
                Canvas { ctx, size in
                    let _ = appState.revision // react to document changes
                    let nodes = appState.engine.document.nodes
                    guard let rawBox = appState.engine.document.boundingBox() else { return }
                    let box = rawBox.insetBy(dx: -80, dy: -80)
                    let scaleX = Double(size.width) / max(box.width, 1)
                    let scaleY = Double(size.height) / max(box.height, 1)
                    let scale = min(scaleX, scaleY)
                    let offsetX = (Double(size.width) - box.width * scale) * 0.5 - box.minX * scale
                    let offsetY = (Double(size.height) - box.height * scale) * 0.5 - box.minY * scale

                    for node in nodes {
                        let r = CGRect(
                            x: node.x * scale + offsetX,
                            y: node.y * scale + offsetY,
                            width: max(2.5, node.width * scale),
                            height: max(2.0, node.height * scale)
                        )
                        let accent = node.resolvedAccentColor(for: appState.theme).swiftUIColor
                        if node.kind.isContainer {
                            ctx.stroke(Path(r), with: .color(accent.opacity(0.45)), lineWidth: 0.75)
                        } else {
                            ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(accent.opacity(0.85)))
                        }
                    }

                    // Active viewport rectangle
                    let vis = appState.camera.visibleWorldRect()
                    let vr = CGRect(
                        x: vis.minX * scale + offsetX,
                        y: vis.minY * scale + offsetY,
                        width: max(8, vis.width * scale),
                        height: max(6, vis.height * scale)
                    )
                    ctx.fill(Path(vr), with: .color(c.accent.opacity(0.10)))
                    ctx.stroke(Path(vr), with: .color(c.accent.opacity(0.85)), lineWidth: 1)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            panCameraToMinimapPoint(value.location)
                        }
                )
            }
            .frame(width: mapW, height: mapH)
            .padding(5)
            .technicalPanel(theme: appState.theme, cornerRadius: 8)

            // IDE Telemetry Strip
            HStack(spacing: 8) {
                Text("\(Int(round(appState.fps))) FPS")
                    .foregroundStyle(c.emerald)
                Text("·").foregroundStyle(c.textMuted)
                Text("\(appState.nodeCount)N \(appState.edgeCount)E")
                    .foregroundStyle(c.textSecondary)
                Text("·").foregroundStyle(c.textMuted)
                Text("X:\(Int(round(appState.cursorWorld.x))) Y:\(Int(round(appState.cursorWorld.y)))")
                    .foregroundStyle(c.textMuted)
                    .frame(minWidth: 88, alignment: .trailing)
                Text("·").foregroundStyle(c.textMuted)
                Button {
                    appState.fitView(animated: true)
                } label: {
                    Text("\(appState.zoomPercent)%")
                        .foregroundStyle(c.accent)
                }
                .buttonStyle(.plain)
                .help("Reset / Fit Zoom (⌘0)")
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .technicalPanel(theme: appState.theme, cornerRadius: 7)
        }
    }

    private func panCameraToMinimapPoint(_ pt: CGPoint) {
        guard let rawBox = appState.engine.document.boundingBox() else { return }
        let box = rawBox.insetBy(dx: -80, dy: -80)
        let scale = min(Double(mapW) / max(box.width, 1), Double(mapH) / max(box.height, 1))
        let offsetX = (Double(mapW) - box.width * scale) * 0.5 - box.minX * scale
        let offsetY = (Double(mapH) - box.height * scale) * 0.5 - box.minY * scale
        let worldX = (Double(pt.x) - offsetX) / scale
        let worldY = (Double(pt.y) - offsetY) / scale
        appState.camera.setImmediate(center: Point2D(x: worldX, y: worldY), zoom: appState.camera.zoom)
        appState.metalView?.requestRedraw()
    }
}
