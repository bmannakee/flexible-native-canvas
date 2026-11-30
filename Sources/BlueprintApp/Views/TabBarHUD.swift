import SwiftUI
import BlueprintCore

struct TabBarHUD: View {
    @Bindable var appState: AppState

    var body: some View {
        let _ = appState.revision
        let c = HUDColors(theme: appState.theme)

        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(appState.tabs) { tab in
                        let isActive = (tab.id == appState.activeTabId)
                        HStack(spacing: 6) {
                            Button {
                                appState.switchToTab(id: tab.id)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(tab.title)
                                        .font(.system(size: 10.5, weight: isActive ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(isActive ? c.textPrimary : c.textSecondary)
                                        .lineLimit(1)
                                    if tab.isDirty {
                                        Circle()
                                            .fill(c.amber)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                                .padding(.leading, 9)
                                .padding(.trailing, appState.tabs.count > 1 ? 2 : 9)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(.plain)

                            if appState.tabs.count > 1 {
                                Button {
                                    appState.closeTab(id: tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(c.textMuted)
                                        .frame(width: 16, height: 16)
                                }
                                .buttonStyle(.plain)
                                .padding(.trailing, 5)
                                .help("Close Tab (⌘W)")
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isActive ? c.accent.opacity(0.14) : c.fieldBg.opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isActive ? c.accent.opacity(0.6) : c.border.opacity(0.65), lineWidth: 1)
                        )
                        .help(tab.fileURL?.path ?? "\(tab.title) (\(tab.id))")
                    }
                }
            }

            Button {
                appState.newBlankDocument()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(c.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(c.fieldBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help("New Canvas Tab (⌘T)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .technicalPanel(theme: appState.theme, cornerRadius: 8)
    }
}
