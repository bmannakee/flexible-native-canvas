import SwiftUI
import BlueprintRenderer

struct ToolDockHUD: View {
    @Bindable var appState: AppState

    private let items: [(tool: CanvasTool, icon: String)] = [
        (.select, "cursorarrow"),
        (.pan, "hand.raised"),
        (.addService, "rectangle.inset.filled"),
        (.addModule, "square.dashed"),
        (.addState, "capsule"),
        (.addDecision, "diamond"),
        (.addCode, "chevron.left.forwardslash.chevron.right"),
        (.addNote, "note.text"),
        (.connect, "arrow.up.right")
    ]

    var body: some View {
        let c = HUDColors(theme: appState.theme)
        HStack(spacing: 3) {
            ForEach(items, id: \.tool) { item in
                let isActive = appState.activeTool == item.tool
                Button {
                    appState.setTool(item.tool)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: isActive ? .bold : .medium))
                        Text(item.tool.shortcut)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .opacity(0.75)
                    }
                    .foregroundStyle(isActive ? c.accent : c.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isActive ? c.accent.opacity(0.16) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isActive ? c.accent.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("\(item.tool.label) (\(item.tool.shortcut))")
            }

            Divider().frame(height: 22).overlay(c.border).padding(.horizontal, 4)

            Button {
                appState.runAutoLayout()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .medium))
                    Text("⌘L")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .opacity(0.75)
                }
                .foregroundStyle(c.textPrimary)
                .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .help("Auto-Layout (⌘L)")

            Button {
                appState.fitView(animated: true)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                    Text("F")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .opacity(0.75)
                }
                .foregroundStyle(c.textPrimary)
                .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .help("Fit All (F / ⌘0)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .technicalPanel(theme: appState.theme, cornerRadius: 10)
    }
}
