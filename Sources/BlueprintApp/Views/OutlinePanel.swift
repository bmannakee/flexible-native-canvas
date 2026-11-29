import SwiftUI
import BlueprintCore

struct OutlinePanel: View {
    @Bindable var appState: AppState
    @State private var query: String = ""

    var body: some View {
        let _ = appState.revision
        let c = HUDColors(theme: appState.theme)
        let filteredNodes = appState.engine.document.nodes.filter { n in
            guard !query.isEmpty else { return true }
            let q = query.lowercased()
            return n.title.lowercased().contains(q)
                || n.id.lowercased().contains(q)
                || n.kind.displayName.lowercased().contains(q)
                || (n.codeRef?.path.lowercased().contains(q) ?? false)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("OUTLINE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(c.accent)
                Spacer()
                Text("\(filteredNodes.count) nodes")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(c.textMuted)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(c.textMuted)
                TextField("Filter nodes or files…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(c.textPrimary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(filteredNodes) { node in
                        let isSelected = appState.selectedNodeIds.contains(node.id)
                        Button {
                            appState.selectNodes([node.id])
                            appState.focusNodes([node.id], animated: true)
                            appState.metalView?.renderer.pulseNodes([node.id])
                        } label: {
                            HStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(node.resolvedAccentColor(for: appState.theme).swiftUIColor)
                                    .frame(width: 3, height: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(node.title)
                                        .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(isSelected ? c.accent : c.textPrimary)
                                        .lineLimit(1)
                                    if let ref = node.codeRef {
                                        Text(ref.displayBadge)
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(c.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(node.kind.shortBadge)
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(c.textMuted)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(isSelected ? c.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 236)
        .technicalPanel(theme: appState.theme, cornerRadius: 10)
    }
}
