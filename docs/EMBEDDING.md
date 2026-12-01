# Embedding Blueprint in a Host macOS SwiftUI App (e.g., Maser)

Blueprint (`v1.3.0+`) ships **`BlueprintCore`** and **`BlueprintRenderer`** as zero-dependency Swift 6 SwiftPM libraries ready to embed directly into another macOS SwiftUI application as a 120Hz Metal-accelerated interactive canvas.

## 1. Add SwiftPM Dependency

In the host `Package.swift`:

```swift
dependencies: [
    // Local development:
    .package(path: "../flexible-native-canvas"),
    // Or pinned GitHub release:
    // .package(url: "https://github.com/bmannakee/flexible-native-canvas", from: "1.3.0"),
]
```

And add products to your targets:
- Core / model / grounding target: `.product(name: "BlueprintCore", package: "flexible-native-canvas")`
- SwiftUI app target: `.product(name: "BlueprintRenderer", package: "flexible-native-canvas")`

## 2. Public Embedding APIs Shipped in `v1.3.0`

1. **`BlueprintCanvasView` (`BlueprintRenderer`)**: Public `NSViewRepresentable` SwiftUI view wrapping `BlueprintMetalView`:
   ```swift
   BlueprintCanvasView(
       document: canvasDoc,
       mode: .review,                       // read-only pan/zoom + click select + activate
       theme: colorScheme == .dark ? .blueprintDark : .blueprintLight,
       palette: customPalette,              // optional host-specific palette (isolated from ~/.config/blueprint/config.toml)
       grid: GridConfig(enabled: true, style: .dots, opacity: 0.55, showOrigin: false),
       selectedElementID: selectedID,       // syncs bidirectionally with host element list
       highlightedElementIDs: highlightedIDs,
       nodeAnnotations: nodeAnnotations,    // diff marks & grounding flags
       edgeAnnotations: edgeAnnotations,
       autoFitOnDocumentChange: true,
       focusOnSelectionChange: true,
       onSelectElement: { id in ... },      // single-click node or edge
       onActivateElement: { id, codeRef in ... } // double-click or Cmd+Click
   )
   ```
2. **`CanvasInteractionMode.review` (`BlueprintRenderer`)**:
   - Silky 120Hz trackpad pan, click-drag pan on empty space, and cursor-anchored pinch-to-zoom.
   - Single-click selects a node or edge; double-click or `⌘+Click` activates it (`onActivateElement(id, codeRef)`).
   - Suppresses all edit handles (ports, resize handles, marquee drag, inline editing).
   - Forwards all `keyDown` events cleanly up the responder chain so host keyboard routers (e.g., Maser's `KeyRouter`: `j`/`k`/`[`/`]`/`i`/`Return`) remain completely unaffected.
3. **`ElementAnnotation` (`BlueprintCore` + Metal + `SVGExporter`)**:
   - Generic per-element visual overlay without mutating `CanvasDocument`:
     - `outlineColor: RGBAColor?` (e.g., green for `added`, amber for `changed`, red for `removed`)
     - `warningColor: RGBAColor?` (draws a prominent outer warning halo + bold border for grounding-flagged elements)
     - `badgeText: String?` & `badgeColor: RGBAColor?` (renders a crisp monospace corner pill like `+added`, `~changed`, `-removed`, `flagged`)
     - `dashed: Bool` (e.g., dashed border/edge for `removed` elements)
     - `opacity: Float` (e.g., `0.72` for unchanged/removed elements)
4. **Per-View `BlueprintPalette` & `GridConfig` Isolation**:
   - `BlueprintPalette` has a public mutable initializer & `accents` override dictionary, and `MetalCanvasRenderer` / `BlueprintCanvasView` / `SVGExporter` accept optional per-view `palette` and `grid` arguments so the host app never collides with `~/.config/blueprint/config.toml`.

---

## 3. Implementing Option A in Maser (Native `blueprint` Format in `show_diagram`)

1. **Extend `Diagram.Format` (`Sources/MaserCore/Diagram.swift`)**:
   - Add `case blueprint` alongside `.mermaid` (and `.dot`).
   - When `format == .blueprint`, decode `source` as a Blueprint `BatchMutation` (or `CanvasDocument`), apply it to a fresh `GraphEngine` (defaulting to `LayoutOptions(algorithm: .hierarchical, direction: .topToBottom)` if `layout` is omitted and nodes lack explicit `x`/`y`, or honoring `algorithm: "ladder"` for decision chains!), and validate with `sourceProblem` (e.g., non-empty nodes, length limit — no JS/HTML/network surface exists at all since rendering is pure Metal/Swift).
2. **Keep `DiagramGrounding.check` 100% intact**:
   - Compute exact `renderedIDs = Set(doc.nodes.map(\.id) + doc.edges.map(\.id))` directly from the decoded `CanvasDocument` (no SVG ID scraping required!).
   - Map `elements` citations (`path:start-end`) onto `node.codeRef` (or read them from `node.codeRef` when the agent puts them directly on nodes) so `DiagramGrounding.check` validates every citation and change mark against the checkout & PR diff identically.
3. **Update `AgentTools.definitions` (`Sources/MaserCore/AgentTools.swift`)**:
   - Add `"blueprint"` to `show_diagram`'s `format` enum (or make it the preferred format in Maser's system prompt), documenting that `source` is a JSON string matching `BatchMutation` (`upsertNodes`, `upsertEdges`, optional `layout: {algorithm: "hierarchical" | "ladder" | "stateMachine", direction: "tb" | "lr"}`) where node `id`s and edge `id`s match `elements[].id`.
4. **Persist `CanvasDocument` on `AgentDiagram` (`Sources/MaserCore/AgentTranscript.swift`)**:
   - Add optional `public let blueprintDocument: CanvasDocument?` (Codable, Hashable, Sendable!) on `AgentDiagram` so existing saved Mermaid transcripts continue decoding cleanly while new Blueprint diagrams render natively in Metal (and can still generate static `svg` via `SVGExporter.export(doc, nodeAnnotations:, edgeAnnotations:)` for snapshots/UI tests if desired!).
5. **Render with `BlueprintCanvasView` in `CanvasView.swift` & `DiagramWindow`**:
   - When `drawn.blueprintDocument` is non-nil, render `BlueprintCanvasView(document: ..., mode: .review, ...)` instead of `SVGView(svg: drawn.svg)`.
   - Map `drawn.diagram.elements` + `drawn.findings` into `nodeAnnotations` / `edgeAnnotations`:
     - `.added` → `outlineColor: emerald`, `badgeText: "+added"`
     - `.changed` → `outlineColor: amber`, `badgeText: "~changed"`
     - `.removed` → `outlineColor: rose`, `badgeText: "-removed"`, `dashed: true`, `opacity: 0.78`
     - `flagged` → `warningColor: crimson`, `badgeText: "flagged"` (takes visual precedence!)
   - Wire `selectedElementID` <-> `agent.selectedElement` (so clicking in Metal highlights the row in `DiagramElementList`, and `j`/`k` in Maser focuses the node on the Metal canvas!) and `onActivateElement` -> `agent.openCitation(of:)` (so double-clicking or `⌘+Click` on a node jumps directly to its lines in the Files tab or `CitationView`!).
