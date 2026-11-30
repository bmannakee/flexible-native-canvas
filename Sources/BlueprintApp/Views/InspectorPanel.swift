import SwiftUI
import BlueprintCore

struct InspectorPanel: View {
    @Bindable var appState: AppState

    var body: some View {
        let _ = appState.revision
        let c = HUDColors(theme: appState.theme)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if appState.selectedNodeIds.count == 1,
                   let id = appState.selectedNodeIds.first,
                   let node = appState.engine.node(id: id) {
                    nodeInspector(node: node, c: c)
                } else if appState.selectedNodeIds.count > 1 {
                    multiNodeInspector(count: appState.selectedNodeIds.count, c: c)
                } else if appState.selectedEdgeIds.count == 1,
                          let eid = appState.selectedEdgeIds.first,
                          let edge = appState.engine.edge(id: eid) {
                    edgeInspector(edge: edge, c: c)
                } else {
                    documentInspector(c: c)
                }
            }
            .padding(12)
        }
        .frame(width: 268)
        .technicalPanel(theme: appState.theme, cornerRadius: 10)
    }

    @ViewBuilder
    private func nodeInspector(node: CanvasNode, c: HUDColors) -> some View {
        HStack {
            Text("NODE · \(node.kind.shortBadge)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(node.resolvedAccentColor(for: appState.theme).swiftUIColor)
            Spacer()
            Text("#\(node.id)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(c.textMuted)
        }

        Divider().overlay(c.border)

        // Title
        fieldLabel("TITLE", c: c)
        TextField("Node title", text: Binding(
            get: { node.title },
            set: { val in appState.updateSelectedNode { $0.title = val } }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .foregroundStyle(c.textPrimary)
        .padding(7)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        // Subtitle
        fieldLabel("SUBTITLE", c: c)
        TextField("Optional subtitle", text: Binding(
            get: { node.subtitle ?? "" },
            set: { val in appState.updateSelectedNode { $0.subtitle = val.isEmpty ? nil : val } }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(c.textPrimary)
        .padding(7)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        // Kind & Shape
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("KIND", c: c)
                Picker("", selection: Binding(
                    get: { node.kind },
                    set: { k in appState.updateSelectedNode { $0.kind = k; $0.shape = k.defaultShape } }
                )) {
                    ForEach(NodeKind.allCases, id: \.self) { k in
                        Text(k.displayName).tag(k)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("SHAPE", c: c)
                Picker("", selection: Binding(
                    get: { node.shape },
                    set: { s in appState.updateSelectedNode { $0.shape = s } }
                )) {
                    ForEach(NodeShape.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }

        // Semantic Color Swatches
        fieldLabel("ACCENT", c: c)
        HStack(spacing: 6) {
            ForEach(SemanticColor.allCases, id: \.self) { col in
                let isPicked = node.color == col && node.customHex == nil
                Button {
                    appState.updateSelectedNode { $0.color = col; $0.customHex = nil }
                } label: {
                    Circle()
                        .fill(col.accent(for: appState.theme).swiftUIColor)
                        .frame(width: 17, height: 17)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: isPicked ? 2 : 0)
                        )
                }
                .buttonStyle(.plain)
                .help(col.rawValue)
            }
        }

        // Body / Code Snippet
        fieldLabel(node.kind == .codeSnippet ? "CODE SNIPPET" : "BODY / NOTES", c: c)
        TextEditor(text: Binding(
            get: { node.body ?? "" },
            set: { val in appState.updateSelectedNode { $0.body = val.isEmpty ? nil : val } }
        ))
        .font(.system(size: 10.5, design: .monospaced))
        .scrollContentBackground(.hidden)
        .foregroundStyle(c.textPrimary)
        .frame(height: 82)
        .padding(5)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        // Code Reference
        Divider().overlay(c.border)
        fieldLabel("CODE REFERENCE (⌘+CLICK TO OPEN)", c: c)
        TextField("path/to/File.swift", text: Binding(
            get: { node.codeRef?.path ?? "" },
            set: { path in
                appState.updateSelectedNode {
                    if path.isEmpty {
                        $0.codeRef = nil
                    } else {
                        var ref = node.codeRef ?? CodeReference(path: path)
                        ref.path = path
                        $0.codeRef = ref
                    }
                }
            }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(c.accent)
        .padding(7)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        if let ref = node.codeRef {
            HStack(spacing: 8) {
                Text("Line:")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(c.textMuted)
                TextField("1", text: Binding(
                    get: { ref.line.map(String.init) ?? "" },
                    set: { s in
                        appState.updateSelectedNode {
                            var updated = ref
                            updated.line = Int(s)
                            $0.codeRef = updated
                        }
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(c.textPrimary)
                .frame(width: 48)
                .padding(4)
                .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 4))

                Spacer()

                Button {
                    appState.openCodeReference(ref)
                } label: {
                    Label("Open", systemImage: "arrow.up.forward.app")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(c.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(c.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
        }

        // Geometry Readout & Pin Toggle
        Divider().overlay(c.border)
        Toggle(isOn: Binding(
            get: { node.pinned },
            set: { p in appState.updateSelectedNode { $0.pinned = p } }
        )) {
            Text("Pin Position (Freeze in Auto-Layout)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(c.textPrimary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)

        HStack {
            Text("X:\(Int(node.x)) Y:\(Int(node.y))")
            Spacer()
            Text("\(Int(node.width))×\(Int(node.height))")
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(c.textMuted)
    }

    @ViewBuilder
    private func multiNodeInspector(count: Int, c: HUDColors) -> some View {
        Text("\(count) NODES SELECTED")
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(c.accent)
        Divider().overlay(c.border)

        VStack(spacing: 8) {
            actionButton("Group into Module (⌘G)", icon: "square.dashed", c: c) {
                appState.groupSelection()
            }
            actionButton("Auto-Layout Selection (⌘L)", icon: "wand.and.stars", c: c) {
                appState.runAutoLayout()
            }
            actionButton("Duplicate (⌘D)", icon: "plus.square.on.square", c: c) {
                appState.duplicateSelection()
            }
            actionButton("Delete Selection", icon: "trash", c: c, tint: c.rose) {
                appState.deleteSelection()
            }
        }
    }

    @ViewBuilder
    private func edgeInspector(edge: CanvasEdge, c: HUDColors) -> some View {
        Text("EDGE · \(edge.id)")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(c.accent)
        Divider().overlay(c.border)

        fieldLabel("LABEL", c: c)
        TextField("Edge label", text: Binding(
            get: { edge.label ?? "" },
            set: { val in appState.updateSelectedEdge { $0.label = val.isEmpty ? nil : val } }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 11.5, design: .monospaced))
        .foregroundStyle(c.textPrimary)
        .padding(7)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("ROUTING", c: c)
                Picker("", selection: Binding(
                    get: { edge.routing },
                    set: { r in appState.updateSelectedEdge { $0.routing = r } }
                )) {
                    ForEach(EdgeRouting.allCases, id: \.self) { r in
                        Text(r.rawValue).tag(r)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("LINE STYLE", c: c)
                Picker("", selection: Binding(
                    get: { edge.lineStyle },
                    set: { s in appState.updateSelectedEdge { $0.lineStyle = s } }
                )) {
                    ForEach(EdgeLineStyle.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }

        Toggle(isOn: Binding(
            get: { edge.animated },
            set: { a in appState.updateSelectedEdge { $0.animated = a } }
        )) {
            Text("Animated Signal Flow")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(c.textPrimary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)

        fieldLabel("COLOR", c: c)
        HStack(spacing: 6) {
            ForEach(SemanticColor.allCases, id: \.self) { col in
                Button {
                    appState.updateSelectedEdge { $0.color = col }
                } label: {
                    Circle()
                        .fill(col.accent(for: appState.theme).swiftUIColor)
                        .frame(width: 17, height: 17)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: edge.color == col ? 2 : 0))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func documentInspector(c: HUDColors) -> some View {
        Text("BLUEPRINT CANVAS")
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(c.accent)
        Divider().overlay(c.border)

        fieldLabel("DOCUMENT TITLE", c: c)
        TextField("Title", text: Binding(
            get: { appState.documentTitle },
            set: { t in
                appState.engine.apply(BatchMutation(title: t), recordUndo: false)
                appState.documentTitle = t
                appState.isDirty = true
            }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 11.5, design: .monospaced))
        .foregroundStyle(c.textPrimary)
        .padding(7)
        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

        fieldLabel("TEMPLATES", c: c)
        VStack(spacing: 6) {
            actionButton("Architecture Blueprint", icon: "cpu", c: c) {
                appState.loadTemplate(DemoDocuments.engineArchitecture())
            }
            actionButton("State Machine Diagram", icon: "arrow.triangle.branch", c: c) {
                appState.loadTemplate(DemoDocuments.stateMachineTemplate())
            }
            actionButton("Scan Local Code Repo…", icon: "folder.badge.gearshape", c: c, tint: c.accent) {
                appState.scanRepoPanel()
            }
            actionButton("Blank Blueprint", icon: "doc", c: c) {
                appState.newBlankDocument()
            }
        }

        Divider().overlay(c.border)
        VStack(alignment: .leading, spacing: 5) {
            fieldLabel("AGENT / CLI QUICKSTART", c: c)
            Text("blueprint mcp\nblueprint scan-repo .\nblueprint layout --algorithm hierarchical")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(c.textSecondary)
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private func fieldLabel(_ text: String, c: HUDColors) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(c.textMuted)
    }

    private func actionButton(_ title: String, icon: String, c: HUDColors, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                Spacer()
            }
            .foregroundStyle(tint ?? c.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }
}
