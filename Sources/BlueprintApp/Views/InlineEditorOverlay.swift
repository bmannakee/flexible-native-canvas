import SwiftUI

struct InlineEditorOverlay: View {
    @Bindable var appState: AppState
    @FocusState private var titleFocused: Bool

    var body: some View {
        if let session = appState.inlineEdit {
            let c = HUDColors(theme: appState.theme)
            let isNode = {
                if case .node = session.target { return true }
                return false
            }()

            ZStack {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture { appState.commitInlineEdit() }

                VStack(alignment: .leading, spacing: 8) {
                    Text(isNode ? "EDIT NODE" : "EDIT EDGE LABEL")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(c.accent)

                    TextField(isNode ? "Title" : "Label", text: Binding(
                        get: { appState.inlineEdit?.title ?? "" },
                        set: { appState.inlineEdit?.title = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(c.textPrimary)
                    .padding(7)
                    .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))
                    .focused($titleFocused)
                    .onSubmit { appState.commitInlineEdit() }

                    if isNode {
                        TextField("Subtitle (optional)", text: Binding(
                            get: { appState.inlineEdit?.subtitle ?? "" },
                            set: { appState.inlineEdit?.subtitle = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(c.textSecondary)
                        .padding(6)
                        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))

                        TextEditor(text: Binding(
                            get: { appState.inlineEdit?.body ?? "" },
                            set: { appState.inlineEdit?.body = $0 }
                        ))
                        .font(.system(size: 10.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(c.textPrimary)
                        .frame(height: 76)
                        .padding(5)
                        .background(c.fieldBg, in: RoundedRectangle(cornerRadius: 5))
                    }

                    HStack {
                        Button("Cancel") { appState.cancelInlineEdit() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(c.textMuted)
                        Spacer()
                        Button("Done ↵") { appState.commitInlineEdit() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(c.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(c.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                .padding(12)
                .frame(width: isNode ? 320 : 250)
                .technicalPanel(theme: appState.theme, cornerRadius: 10)
            }
            .onAppear { titleFocused = true }
            .onExitCommand { appState.cancelInlineEdit() }
        }
    }
}
