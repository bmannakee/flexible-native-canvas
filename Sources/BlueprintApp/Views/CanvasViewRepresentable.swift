import SwiftUI
import BlueprintRenderer

struct CanvasViewRepresentable: NSViewRepresentable {
    let appState: AppState

    func makeNSView(context: Context) -> BlueprintMetalView {
        let view = BlueprintMetalView(
            frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
            engine: appState.engine,
            camera: appState.camera
        )
        appState.attach(metalView: view)
        return view
    }

    func updateNSView(_ nsView: BlueprintMetalView, context: Context) {
        if nsView.activeTool != appState.activeTool {
            nsView.activeTool = appState.activeTool
        }
        nsView.requestRedraw()
    }
}
