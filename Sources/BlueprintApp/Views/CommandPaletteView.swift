import SwiftUI
import BlueprintCore

struct CommandPaletteItem: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let icon: String
    let shortcut: String?
    let action: () -> Void
}

struct CommandPaletteView: View {
    @Bindable var appState: AppState
    @State private var query: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let c = HUDColors(theme: appState.theme)
        let items = filteredItems()

        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture { appState.showCommandPalette = false }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(c.accent)
                    TextField("Jump to node, run layout, scan repo, export…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(c.textPrimary)
                        .focused($isFocused)
                        .onSubmit {
                            if let first = items.first {
                                appState.showCommandPalette = false
                                first.action()
                            }
                        }
                    Text("ESC")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(c.textMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 3))
                }
                .padding(12)

                Divider().overlay(c.border)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(items.prefix(16)) { item in
                            Button {
                                appState.showCommandPalette = false
                                item.action()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 12))
                                        .foregroundStyle(c.accent)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                                            .foregroundStyle(c.textPrimary)
                                        Text(item.subtitle)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(c.textMuted)
                                    }
                                    Spacer()
                                    if let sc = item.shortcut {
                                        Text(sc)
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(c.textMuted)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 340)
            }
            .frame(width: 520)
            .technicalPanel(theme: appState.theme, cornerRadius: 12)
            .padding(.top, 72)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear { isFocused = true }
        .onExitCommand { appState.showCommandPalette = false }
    }

    private func allItems() -> [CommandPaletteItem] {
        var list: [CommandPaletteItem] = [
            CommandPaletteItem(title: "Auto-Layout: Hierarchical (Top → Bottom)", subtitle: "Default Sugiyama compound layout", icon: "wand.and.stars", shortcut: "⌘L") {
                appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))
            },
            CommandPaletteItem(title: "Auto-Layout: Decision Ladder", subtitle: "Straight vertical spine + right branches & left inputs", icon: "list.bullet.indent", shortcut: nil) {
                appState.runAutoLayout(options: LayoutOptions(algorithm: .ladder, direction: .topToBottom))
            },
            CommandPaletteItem(title: "Auto-Layout: Hierarchical (Left → Right)", subtitle: "Horizontal layered DAG", icon: "arrow.right.to.line", shortcut: nil) {
                appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .leftToRight))
            },
            CommandPaletteItem(title: "New Canvas Tab", subtitle: "Open an additional canvas tab", icon: "plus.square", shortcut: "⌘T") {
                appState.newBlankDocument()
            },
            CommandPaletteItem(title: "Auto-Layout: State Machine Flow", subtitle: "Init → States → Final", icon: "arrow.triangle.branch", shortcut: nil) {
                appState.runAutoLayout(options: LayoutOptions(algorithm: .stateMachine, direction: .leftToRight))
            },
            CommandPaletteItem(title: "Auto-Layout: Force Directed", subtitle: "Organic spring layout", icon: "circle.hexagongrid", shortcut: nil) {
                appState.runAutoLayout(options: LayoutOptions(algorithm: .force))
            },
            CommandPaletteItem(title: "Scan Local Repo (Files + AST Outline)…", subtitle: "Modules, files with AST symbols & dependencies", icon: "folder.badge.gearshape", shortcut: nil) {
                appState.scanRepoPanel(detailLevel: .files)
            },
            CommandPaletteItem(title: "Scan Local Repo (Deep AST Symbol Graph)…", subtitle: "First-class struct/class/protocol/method cards", icon: "cpu", shortcut: nil) {
                appState.scanRepoPanel(detailLevel: .symbols)
            },
            CommandPaletteItem(title: "Fit Canvas to View", subtitle: "Center and zoom to fit all nodes", icon: "arrow.up.left.and.arrow.down.right", shortcut: "⌘0") {
                appState.fitView(animated: true)
            },
            CommandPaletteItem(title: "Export SVG…", subtitle: "Standalone vector blueprint SVG", icon: "square.and.arrow.up", shortcut: nil) {
                appState.exportPanel(format: "svg")
            },
            CommandPaletteItem(title: "Export PNG (2x Retina)…", subtitle: "High-resolution raster image", icon: "photo", shortcut: nil) {
                appState.exportPanel(format: "png")
            },
            CommandPaletteItem(title: "Export Mermaid (.mmd)…", subtitle: "Flowchart or stateDiagram-v2", icon: "chevron.left.forwardslash.chevron.right", shortcut: nil) {
                appState.exportPanel(format: "mermaid")
            },
            CommandPaletteItem(title: "Export JSON Canvas 1.0…", subtitle: "Standard .canvas format", icon: "doc.text", shortcut: nil) {
                appState.exportPanel(format: "jsoncanvas")
            },
            CommandPaletteItem(title: "Toggle Blueprint Dark / Light Theme", subtitle: "Applies globally across all open tabs", icon: "circle.lefthalf.filled", shortcut: "⌘⇧T") {
                appState.toggleTheme()
            },
            CommandPaletteItem(title: "Switch Theme: Dark", subtitle: "Use dark color scheme (from config.toml or default)", icon: "moon.stars", shortcut: nil) {
                appState.setTheme(.blueprintDark)
            },
            CommandPaletteItem(title: "Switch Theme: Light", subtitle: "Use light color scheme (from config.toml or default)", icon: "sun.max", shortcut: nil) {
                appState.setTheme(.blueprintLight)
            },
            CommandPaletteItem(title: "Toggle Grid Visibility", subtitle: "Show or hide canvas background grid", icon: "grid", shortcut: "⌘'") {
                appState.toggleGrid()
            },
            CommandPaletteItem(title: "Grid Style: Blueprint (Dots + Major Lines)", subtitle: "Default drafting blueprint grid", icon: "square.grid.3x3", shortcut: nil) {
                appState.setGridStyle(.blueprint)
            },
            CommandPaletteItem(title: "Grid Style: Dots Only", subtitle: "Minimal dot matrix grid", icon: "circle.grid.3x3", shortcut: nil) {
                appState.setGridStyle(.dots)
            },
            CommandPaletteItem(title: "Grid Style: Lines (Graph Paper)", subtitle: "Full architectural ruled minor + major lines", icon: "grid", shortcut: nil) {
                appState.setGridStyle(.lines)
            },
            CommandPaletteItem(title: "Grid Style: None (Clean Canvas)", subtitle: "Hide grid completely", icon: "square", shortcut: nil) {
                appState.setGridStyle(.none)
            },
            CommandPaletteItem(title: "Reload config.toml", subtitle: BlueprintConfig.resolvedConfigURL().path, icon: "arrow.clockwise", shortcut: nil) {
                appState.reloadConfigFromDisk()
            },
            CommandPaletteItem(title: "Load Template: Architecture Blueprint", subtitle: "Demo codebase architecture", icon: "cpu", shortcut: nil) {
                appState.loadTemplate(DemoDocuments.engineArchitecture())
            },
            CommandPaletteItem(title: "Load Template: State Machine", subtitle: "Demo state diagram", icon: "point.topleft.down.to.point.bottomright.curvepath", shortcut: nil) {
                appState.loadTemplate(DemoDocuments.stateMachineTemplate())
            }
        ]

        // Include every node in the active canvas for instant fuzzy jump!
        for node in appState.engine.document.nodes {
            list.append(CommandPaletteItem(
                title: "Jump to: \(node.title)",
                subtitle: "\(node.kind.displayName) · \(node.codeRef?.displayBadge ?? node.id)",
                icon: "scope",
                shortcut: nil
            ) {
                appState.selectNodes([node.id])
                appState.focusNodes([node.id], animated: true)
                appState.metalView?.renderer.pulseNodes([node.id])
            })
        }

        return list
    }

    private func filteredItems() -> [CommandPaletteItem] {
        let all = allItems()
        guard !query.isEmpty else { return all }
        let q = query.lowercased()
        return all.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
    }
}
