import SwiftUI
import AppKit
import BlueprintCore

@main
struct BlueprintDesktopApp: App {
    @State private var appState: AppState

    init() {
        // Support launching from CLI with an initial file path: `BlueprintApp path/to/file.canvas`
        let args = CommandLine.arguments.dropFirst()
        var initialURL: URL? = nil
        for arg in args where !arg.hasPrefix("-") {
            let url = URL(fileURLWithPath: arg).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path) {
                initialURL = url
                break
            }
        }
        _appState = State(initialValue: AppState(initialFileURL: initialURL))
        NSApplication.shared.setActivationPolicy(.regular)
        if let bundleIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) })
            ?? NSImage(contentsOfFile: "\(FileManager.default.currentDirectoryPath)/Assets/AppIcon-1024.png") {
            NSApplication.shared.applicationIconImage = bundleIcon
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Blueprint") {
            MainCanvasView(appState: appState)
                .frame(minWidth: 960, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Canvas Tab") { appState.newBlankDocument() }
                    .keyboardShortcut("t", modifiers: [.command])
                Button("New Blank Blueprint") { appState.newBlankDocument() }
                    .keyboardShortcut("n", modifiers: [.command])
                Button("Open Canvas…") { appState.openFilePanel() }
                    .keyboardShortcut("o", modifiers: [.command])
                Button("Scan Code Repository…") { appState.scanRepoPanel() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Close Tab") { appState.closeTab(id: appState.activeTabId) }
                    .keyboardShortcut("w", modifiers: [.command])
                Button("Next Tab") { appState.selectNextTab() }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Tab") { appState.selectPreviousTab() }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                Divider()
                Button("Save") { appState.saveDocument() }
                    .keyboardShortcut("s", modifiers: [.command])
                Button("Save As…") { appState.saveDocumentAsPanel() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Menu("Export") {
                    Button("SVG Vector…") { appState.exportPanel(format: "svg") }
                    Button("PNG (2x Retina)…") { appState.exportPanel(format: "png") }
                    Button("Mermaid (.mmd)…") { appState.exportPanel(format: "mermaid") }
                    Button("JSON Canvas 1.0…") { appState.exportPanel(format: "jsoncanvas") }
                }
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { appState.undo() }
                    .keyboardShortcut("z", modifiers: [.command])
                Button("Redo") { appState.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                Divider()
                Button("Duplicate") { appState.duplicateSelection() }
                    .keyboardShortcut("d", modifiers: [.command])
                Button("Group into Module") { appState.groupSelection() }
                    .keyboardShortcut("g", modifiers: [.command])
                Button("Delete Selection") { appState.deleteSelection() }
                    .keyboardShortcut(.delete, modifiers: [])
            }

            CommandMenu("Canvas") {
                Button("Command Palette") { appState.showCommandPalette.toggle() }
                    .keyboardShortcut("k", modifiers: [.command])
                Divider()
                Button("Auto-Layout (Hierarchical Top → Bottom)") {
                    appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .topToBottom))
                }
                .keyboardShortcut("l", modifiers: [.command])
                Button("Auto-Layout (Decision Ladder)") {
                    appState.runAutoLayout(options: LayoutOptions(algorithm: .ladder, direction: .topToBottom))
                }
                Button("Auto-Layout (Hierarchical Left → Right)") {
                    appState.runAutoLayout(options: LayoutOptions(algorithm: .hierarchical, direction: .leftToRight))
                }
                Button("Auto-Layout (State Machine)") {
                    appState.runAutoLayout(options: LayoutOptions(algorithm: .stateMachine, direction: .leftToRight))
                }
                Button("Auto-Layout (Force Directed)") {
                    appState.runAutoLayout(options: LayoutOptions(algorithm: .force))
                }
                Divider()
                Button("Fit All") { appState.fitView(animated: true) }
                    .keyboardShortcut("0", modifiers: [.command])
                Button("Zoom to Selection") { appState.zoomToSelection() }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Zoom In") { appState.zoomIn() }
                    .keyboardShortcut("+", modifiers: [.command])
                Button("Zoom Out") { appState.zoomOut() }
                    .keyboardShortcut("-", modifiers: [.command])
                Divider()
                Button("Toggle Inspector") { appState.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command])
                Button("Toggle Outline") { appState.showOutline.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Toggle Dark / Light Blueprint") { appState.toggleTheme() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Toggle Grid") { appState.toggleGrid() }
                    .keyboardShortcut("'", modifiers: [.command])
            }
        }
    }
}
