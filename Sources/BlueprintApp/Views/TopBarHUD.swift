import SwiftUI
import BlueprintCore

struct TopBarHUD: View {
    @Bindable var appState: AppState

    var body: some View {
        let c = HUDColors(theme: appState.theme)
        HStack(spacing: 10) {
            // Left: Brand + Document Title + File status
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { appState.showOutline.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(appState.showOutline ? c.accent : c.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Toggle Outline (⌘⇧L)")

                Divider().frame(height: 16).overlay(c.border)

                HStack(spacing: 6) {
                    Image(systemName: "square.grid.3x3.topleft.filled")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(c.accent)
                    Text(appState.documentTitle)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(c.textPrimary)
                        .lineLimit(1)
                    if appState.isDirty {
                        Circle()
                            .fill(c.amber)
                            .frame(width: 6, height: 6)
                            .help("Unsaved changes")
                    }
                }

                if let file = appState.currentFileURL {
                    Text(file.lastPathComponent)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(c.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .technicalPanel(theme: appState.theme)

            // Agent Live Socket Status Pill
            HStack(spacing: 6) {
                Circle()
                    .fill(appState.agentPulseActive ? c.accent : (appState.ipcConnected ? c.emerald : c.rose))
                    .frame(width: 7, height: 7)
                    .shadow(color: (appState.agentPulseActive ? c.accent : c.emerald).opacity(0.8), radius: appState.agentPulseActive ? 5 : 2)
                Text(appState.agentPulseActive ? (appState.agentActivityText ?? "AGENT LIVE") : (appState.ipcConnected ? "AGENT IPC READY" : "IPC OFFLINE"))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(appState.agentPulseActive ? c.accent : c.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .technicalPanel(theme: appState.theme)
            .help("Unix socket /tmp/blueprint-canvas.sock active for CLI & MCP agents")

            Spacer()

            // Right: Quick Blueprint Actions
            HStack(spacing: 4) {
                Button {
                    appState.showCommandPalette = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                        Text("⌘K")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(c.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Command Palette (⌘K)")

                Menu {
                    Button("Hierarchical (Top → Bottom) ⌘L") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))
                    }
                    Button("Decision Ladder (Column + Branches)") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .ladder, direction: .topToBottom))
                    }
                    Button("Hierarchical (Left → Right)") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .leftToRight))
                    }
                    Button("State Machine Flow") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .stateMachine, direction: .leftToRight))
                    }
                    Button("Force Directed") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .force))
                    }
                    Button("Clean Grid") {
                        appState.runAutoLayout(options: LayoutOptions(algorithm: .grid))
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 11))
                        Text("Layout")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(c.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Menu {
                    Button("Scan Repo — Files + AST Outline…") {
                        appState.scanRepoPanel(detailLevel: .files)
                    }
                    Button("Scan Repo — Deep AST Symbol Graph…") {
                        appState.scanRepoPanel(detailLevel: .symbols)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.system(size: 11))
                        Text("Scan Repo")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(c.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Scan a local Git/code repository with AST symbol extraction")

                Menu {
                    Button("Export SVG…") { appState.exportPanel(format: "svg") }
                    Button("Export PNG (2x Retina)…") { appState.exportPanel(format: "png") }
                    Button("Export Mermaid (.mmd)…") { appState.exportPanel(format: "mermaid") }
                    Button("Export JSON Canvas 1.0…") { appState.exportPanel(format: "jsoncanvas") }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11))
                        Text("Export")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(c.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Divider().frame(height: 16).overlay(c.border)

                // Global Light / Dark Theme Switcher
                HStack(spacing: 2) {
                    Button {
                        appState.setTheme(.blueprintDark)
                    } label: {
                        Image(systemName: "moon.stars.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(appState.theme == .blueprintDark ? c.accent : c.textMuted)
                            .frame(width: 22, height: 20)
                            .background(
                                appState.theme == .blueprintDark ? c.accent.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Dark Blueprint Theme (⌘⇧T)")

                    Button {
                        appState.setTheme(.blueprintLight)
                    } label: {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(appState.theme == .blueprintLight ? c.accent : c.textMuted)
                            .frame(width: 22, height: 20)
                            .background(
                                appState.theme == .blueprintLight ? c.accent.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Light Blueprint Theme (⌘⇧T)")
                }
                .padding(2)
                .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { appState.showInspector.toggle() }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(appState.showInspector ? c.accent : c.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Toggle Inspector (⌘I)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .technicalPanel(theme: appState.theme)
        }
    }
}
