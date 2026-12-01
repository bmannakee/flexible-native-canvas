# Blueprint — Native 120Hz macOS Architectural Canvas

A blazing-fast, native **Swift + Metal + AppKit/SwiftUI** macOS canvas designed for **codebase architecture diagramming, state machines, and technical design**, engineered from day one for **instantaneous live manipulation by AI coding agents**.

## Highlights

- **120Hz ProMotion Metal GPU Engine**
  - Analytical infinite multi-scale blueprint grid shader (minor dot matrix, major grid lines, crosshairs, datum axes — crisp from 6% to 600% zoom).
  - Single-draw-call instanced SDF shaders for technical blueprint boxes, module containers, state pills, decision diamonds, initial/final state nodes, database cylinders, and notes.
  - Anti-aliased GPU orthogonal (Manhattan with rounded corners), Bezier, and straight edges with automatic port fan-out spreading and animated data-flow pulses.
  - Cached Retina CoreText typography with built-in IDE syntax highlighting for `codeSnippet` cards.
  - Native macOS trackpad two-finger pan with inertia, cursor-anchored pinch-to-zoom, smart alignment snapping guides, and spring-interpolated layout transitions.
- **Instantaneous Agent Integration (Hybrid File + Live IPC + MCP)**
  - **Human-readable JSON Canvas 1.0 superset** (`.canvas`) with live `DispatchSource` + parent-directory file watching (handles atomic save-and-rename edits instantaneously).
  - **Sub-millisecond Unix Domain Socket IPC** (`/tmp/blueprint-canvas.sock`) — agents mutate the live canvas at 120Hz with smooth layout glides and cyan touch-pulse feedback.
  - **Built-in MCP Server (`blueprint mcp`)** exposing 13 structured tools (`canvas_replace_diagram`, `canvas_apply_batch`, `canvas_auto_layout`, `canvas_scan_repo`, `canvas_focus_viewport`, `canvas_highlight`, `canvas_export`, etc.).
- **Built-in Auto-Layout & Repo Scanner**
  - Compound/group-aware **Hierarchical Sugiyama** (`lr` / `tb`), **State Machine**, **Force-Directed**, and **Grid** layouts so agents never have to compute pixel coordinates.
  - Native **Code Repository Scanner** (`blueprint scan-repo` or `⌘⇧O`) parsing Swift, TypeScript/JS, Python, Rust, and Go into module groups, file/symbol nodes with clickable `file:line` references (`⌘+Click` opens directly in Cursor / VS Code / Zed / Xcode), and import dependency edges.
- **Multi-Format Export**
  - **SVG** (standalone vector blueprint), **PNG (2x Retina)**, **Mermaid** (`flowchart LR` & `stateDiagram-v2`), and strict **JSON Canvas 1.0**.

---

## Quick Install (macOS 15+ Apple Silicon — No Xcode Required)

```bash
curl -fsSL https://raw.githubusercontent.com/bmannakee/flexible-native-canvas/main/install.sh | bash
```

Downloads the prebuilt Release `Blueprint.app` (installed to `/Applications` or `~/Applications`) and the `blueprint` CLI + MCP server onto your `PATH`. Pass `BLUEPRINT_FROM_SOURCE=1` if you prefer to compile from source.

## Build from Source

```bash
# Run tests (Core, AST Extractor, Layout, Exporters, Live Unix Socket IPC, Metal GPU Shaders)
swift test

# Build Release macOS App Bundle (dist/Blueprint.app) + CLI/MCP binary (dist/blueprint)
chmod +x scripts/bundle-app.sh
./scripts/bundle-app.sh

# Launch the native macOS app
open dist/Blueprint.app
```

Or run directly in development:
```bash
swift run BlueprintApp
```

---

## Agent & CLI Usage

### 1. Connect any MCP-compatible Coding Agent
Add `blueprint mcp` to your MCP client configuration (Antigravity, Claude Code, Cursor, etc.):

```json
{
  "mcpServers": {
    "blueprint-canvas": {
      "command": "blueprint",
      "args": ["mcp"]
    }
  }
}
```

### 2. Drive the Live Canvas from the Terminal
With `Blueprint.app` open, changes appear instantaneously:

```bash
# Check live connection
./dist/blueprint status

# Scan any codebase straight onto the live canvas (files + AST outline, or deep symbol graph)
./dist/blueprint scan-repo /path/to/your/repo
./dist/blueprint scan-repo /path/to/your/repo --detail symbols

# Inspect AST symbols, methods, conformances & type references for any source file
./dist/blueprint inspect-ast Sources/BlueprintCore/Engine/GraphEngine.swift

# Add nodes & animated edges live
./dist/blueprint add-node --id cache --kind database --title "Redis Cache" --color rose
./dist/blueprint add-edge --from graph-engine --to cache --label "read-through" --animated

# Re-run compound auto-layout smoothly on screen (defaults to hierarchical top-to-bottom)
./dist/blueprint layout --algorithm hierarchical --direction tb

# Spotlight specific nodes while explaining architecture
./dist/blueprint focus cache graph-engine

# Export live canvas to SVG, 2x PNG, Mermaid, or JSON Canvas 1.0
./dist/blueprint export svg --out architecture.svg
./dist/blueprint export png --out architecture.png
./dist/blueprint export mermaid --out architecture.mmd
```

---

## Configuration (`config.toml`)

Blueprint works out of the box with **zero configuration** and never auto-creates config files. If you want to set your default startup theme (`"dark"` or `"light"`) or customize either color scheme, deploy the optional [config.example.toml](config.example.toml) yourself.

### Config Search Order
1. `$BLUEPRINT_CONFIG` (if set)
2. `$XDG_CONFIG_HOME/blueprint/config.toml` (if `XDG_CONFIG_HOME` is set)
3. `~/.config/blueprint/config.toml` (default)

### Deploying `config.toml` (Optional)
`install.sh` intentionally does **not** install a config file so you (or your setup agent) can choose how to manage dotfiles (e.g. symlink from your dotfiles repo, copy, or omit):

```bash
mkdir -p ~/.config/blueprint
curl -fsSL https://raw.githubusercontent.com/bmannakee/flexible-native-canvas/main/config.example.toml \
  -o ~/.config/blueprint/config.toml
```

Or from a local clone:
```bash
mkdir -p ~/.config/blueprint
cp config.example.toml ~/.config/blueprint/config.toml
```

Every key is optional—for example, a minimal config to default to Light mode with a subtle dot grid is simply:
```toml
theme = "light"

[grid]
enabled = true          # true / false
style   = "dots"        # "blueprint", "dots", "lines", or "none"
weight  = 1.0           # stroke/dot thickness multiplier (0.25 - 4.0)
opacity = 0.75          # overall grid visibility (0.0 - 1.0)
origin  = false         # show X/Y datum axes
```

### Switching Themes & Grid Live
- **In-app**: Click the **Moon / Sun** toggle in the top bar, press `⌘⇧T` (theme) or `⌘'` (grid toggle), or open the Command Palette (`⌘K` → *Switch Theme* / *Grid Style*). Settings apply globally across all open tabs and PNG/SVG exports.
- **Hot-reload**: Editing an existing `~/.config/blueprint/config.toml` reloads color schemes automatically while Blueprint is running.
- **CLI / MCP**: Run `blueprint theme light` / `blueprint theme dark` / `blueprint theme toggle`, or call the `canvas_set_theme` MCP tool.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `V` / `H` / `Space+Drag` | Select / Pan |
| `N` / `G` / `S` / `D` / `C` / `T` / `E` | Service / Module / State / Decision / Code / Note / Connect |
| `⌘K` | Command Palette (fuzzy search actions & jump to any node) |
| `⌘L` | Auto-Layout (Hierarchical) |
| `⌘G` / `⌘D` | Group into Module / Duplicate |
| `F` / `⌘0` / `⌘2` | Fit All / Zoom to Selection |
| `⌘I` / `⌘⇧L` / `⌘⇧T` | Toggle Inspector / Outline / Dark-Light Blueprint |
| `Double-Click` | Inline edit node text or edge label |
| `⌘+Click` on a code node | Open `file:line` directly in your IDE |
