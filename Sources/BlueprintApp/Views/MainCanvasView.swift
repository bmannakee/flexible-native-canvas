import SwiftUI
import BlueprintCore

struct MainCanvasView: View {
    @Bindable var appState: AppState

    var body: some View {
        ZStack {
            // Full-bleed 120Hz Metal GPU Infinite Canvas
            CanvasViewRepresentable(appState: appState)
                .ignoresSafeArea()

            // Floating Blueprint HUD Chrome
            VStack(spacing: 0) {
                TopBarHUD(appState: appState)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)

                if appState.tabs.count > 1 {
                    TabBarHUD(appState: appState)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }

                HStack(alignment: .top, spacing: 10) {
                    if appState.showOutline {
                        OutlinePanel(appState: appState)
                            .padding(.leading, 12)
                            .padding(.vertical, 10)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    Spacer()

                    if appState.showInspector {
                        InspectorPanel(appState: appState)
                            .padding(.trailing, 12)
                            .padding(.vertical, 10)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxHeight: .infinity)

                // Bottom Row: Tool Dock centered, Minimap + Telemetry on bottom-right
                ZStack(alignment: .bottom) {
                    ToolDockHUD(appState: appState)
                        .padding(.bottom, 12)

                    HStack {
                        Spacer()
                        MinimapHUD(appState: appState)
                            .padding(.trailing, 12)
                            .padding(.bottom, 12)
                    }
                }
            }

            if appState.inlineEdit != nil {
                InlineEditorOverlay(appState: appState)
            }

            if appState.showCommandPalette {
                CommandPaletteView(appState: appState)
            }
        }
        .preferredColorScheme(appState.theme == .blueprintDark ? .dark : .light)
    }
}
