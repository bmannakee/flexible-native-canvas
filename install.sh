#!/usr/bin/env bash
set -euo pipefail

# Blueprint — Native 120Hz macOS Architectural Canvas Installer
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/bmannakee/flexible-native-canvas/main/install.sh | bash
#
# Optional environment overrides:
#   BLUEPRINT_REPO      GitHub repo slug (default: bmannakee/flexible-native-canvas)
#   BLUEPRINT_REF       Branch or tag to install (default: main)
#   BLUEPRINT_APP_DIR   Where to install Blueprint.app (default: /Applications if writable, else ~/Applications)
#   BLUEPRINT_BIN_DIR   Where to install `blueprint` CLI (default: /opt/homebrew/bin, /usr/local/bin, or ~/.local/bin)

REPO="${BLUEPRINT_REPO:-bmannakee/flexible-native-canvas}"
REF="${BLUEPRINT_REF:-main}"
REPO_URL="https://github.com/${REPO}.git"

BOLD=$'\033[1m'
CYAN=$'\033[36m'
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RED=$'\033[31m'
RESET=$'\033[0m'

info()  { printf "%s==>%s %s%s%s\n" "$CYAN" "$RESET" "$BOLD" "$1" "$RESET"; }
ok()    { printf "%s✓%s %s\n" "$GREEN" "$RESET" "$1"; }
warn()  { printf "%s!%s %s\n" "$YELLOW" "$RESET" "$1"; }
fail()  { printf "%s✗%s %s\n" "$RED" "$RESET" "$1" >&2; exit 1; }

# 1. Platform & Toolchain Preflight
if [[ "$(uname -s)" != "Darwin" ]]; then
    fail "Blueprint is a native macOS Swift + Metal app and requires macOS."
fi

if ! command -v git >/dev/null 2>&1; then
    fail "git is required. Install Xcode Command Line Tools with: xcode-select --install"
fi

if ! command -v swift >/dev/null 2>&1; then
    fail "Swift 6+ toolchain is required. Install Xcode or Command Line Tools with: xcode-select --install"
fi

MACOS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1}')"
if [[ "${MACOS_MAJOR:-0}" -lt 15 ]]; then
    warn "Detected macOS $(sw_vers -productVersion). Blueprint targets macOS 15+."
fi

# 2. Choose App & CLI install destinations (zero-sudo friendly for corporate/work Macs)
if [[ -n "${BLUEPRINT_APP_DIR:-}" ]]; then
    APP_DIR="$BLUEPRINT_APP_DIR"
elif [[ -w "/Applications" ]]; then
    APP_DIR="/Applications"
else
    APP_DIR="$HOME/Applications"
fi

if [[ -n "${BLUEPRINT_BIN_DIR:-}" ]]; then
    BIN_DIR="$BLUEPRINT_BIN_DIR"
elif [[ -d "/opt/homebrew/bin" && -w "/opt/homebrew/bin" ]]; then
    BIN_DIR="/opt/homebrew/bin"
elif [[ -d "/usr/local/bin" && -w "/usr/local/bin" ]]; then
    BIN_DIR="/usr/local/bin"
else
    BIN_DIR="$HOME/.local/bin"
fi

mkdir -p "$APP_DIR" "$BIN_DIR"

# 3. Clone into a clean temporary directory and build Release binaries
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/blueprint-install.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

info "Cloning ${REPO} (${REF})..."
git clone --depth 1 --branch "$REF" "$REPO_URL" "$WORK_DIR/src" --quiet

info "Building Release Blueprint.app and blueprint CLI/MCP (Swift 6 + Metal)..."
cd "$WORK_DIR/src"
chmod +x scripts/bundle-app.sh
./scripts/bundle-app.sh

# 4. Install Blueprint.app & blueprint CLI
DEST_APP="${APP_DIR}/Blueprint.app"
DEST_BIN="${BIN_DIR}/blueprint"

info "Installing Blueprint.app to ${DEST_APP}..."
rm -rf "$DEST_APP"
cp -R "$WORK_DIR/src/dist/Blueprint.app" "$DEST_APP"
touch "$DEST_APP"

info "Installing blueprint CLI & MCP server to ${DEST_BIN}..."
install -m 755 "$WORK_DIR/src/dist/blueprint" "$DEST_BIN"

echo ""
ok "Blueprint installed successfully!"
echo ""
printf "  %sApp Bundle%s : %s\n" "$BOLD" "$RESET" "$DEST_APP"
printf "  %sCLI & MCP %s : %s\n" "$BOLD" "$RESET" "$DEST_BIN"
echo ""

if [[ ":$PATH:" != *":${BIN_DIR}:"* ]]; then
    warn "${BIN_DIR} is not currently in your PATH. Add it to ~/.zshrc:"
    echo "    export PATH=\"${BIN_DIR}:\$PATH\""
    echo ""
fi

printf "%sQuick Start:%s\n" "$BOLD" "$RESET"
echo "  open \"${DEST_APP}\""
echo "  blueprint scan-repo . --detail symbols"
echo ""
printf "%sMCP Server Configuration (Antigravity / Claude / Cursor):%s\n" "$BOLD" "$RESET"
cat <<EOF
  {
    "mcpServers": {
      "blueprint-canvas": {
        "command": "${DEST_BIN}",
        "args": ["mcp"]
      }
    }
  }
EOF
echo ""
