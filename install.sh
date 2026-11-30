#!/usr/bin/env bash
set -euo pipefail

# Blueprint — Native 120Hz macOS Architectural Canvas Installer
# Installs prebuilt Blueprint.app + blueprint CLI/MCP directly from GitHub Releases (no Xcode required).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/bmannakee/flexible-native-canvas/main/install.sh | bash
#
# Optional environment overrides:
#   BLUEPRINT_REPO         GitHub repo slug (default: bmannakee/flexible-native-canvas)
#   BLUEPRINT_VERSION      Release tag to install, e.g. v1.0.0 (default: latest)
#   BLUEPRINT_APP_DIR      Where to install Blueprint.app (default: /Applications if writable, else ~/Applications)
#   BLUEPRINT_BIN_DIR      Where to install `blueprint` CLI (default: /opt/homebrew/bin, /usr/local/bin, or ~/.local/bin)
#   BLUEPRINT_FROM_SOURCE  Set to 1 to build from source instead of downloading a prebuilt release

REPO="${BLUEPRINT_REPO:-bmannakee/flexible-native-canvas}"
VERSION="${BLUEPRINT_VERSION:-latest}"
FROM_SOURCE="${BLUEPRINT_FROM_SOURCE:-0}"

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

# 1. Platform preflight
if [[ "$(uname -s)" != "Darwin" ]]; then
    fail "Blueprint is a native macOS Swift + Metal app and requires macOS."
fi

ARCH="$(uname -m)"
MACOS_MAJOR="$(sw_vers -productVersion | awk -F. '{print $1}')"
if [[ "${MACOS_MAJOR:-0}" -lt 15 ]]; then
    warn "Detected macOS $(sw_vers -productVersion). Blueprint targets macOS 15+."
fi

# 2. Choose zero-sudo friendly install destinations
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

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/blueprint-install.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

DEST_APP="${APP_DIR}/Blueprint.app"
DEST_BIN="${BIN_DIR}/blueprint"

if [[ "$FROM_SOURCE" == "1" ]]; then
    command -v git >/dev/null 2>&1 || fail "git is required for source builds."
    command -v swift >/dev/null 2>&1 || fail "Swift 6+ toolchain is required for source builds."
    REF="${BLUEPRINT_REF:-main}"
    info "Cloning ${REPO} (${REF})..."
    git clone --depth 1 --branch "$REF" "https://github.com/${REPO}.git" "$WORK_DIR/src" --quiet
    info "Building Release Blueprint.app and blueprint CLI..."
    cd "$WORK_DIR/src"
    chmod +x scripts/bundle-app.sh
    ./scripts/bundle-app.sh
    STAGE_APP="$WORK_DIR/src/dist/Blueprint.app"
    STAGE_BIN="$WORK_DIR/src/dist/blueprint"
else
    if [[ "$ARCH" != "arm64" ]]; then
        fail "Prebuilt releases currently target Apple Silicon (arm64); detected ${ARCH}. Pass BLUEPRINT_FROM_SOURCE=1 on a Mac with Swift installed."
    fi

    ASSET_NAME="Blueprint-macos-${ARCH}.tar.gz"
    if [[ "$VERSION" == "latest" ]]; then
        DOWNLOAD_URL="https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}"
    else
        DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${VERSION}/${ASSET_NAME}"
    fi

    info "Downloading ${ASSET_NAME} (${VERSION}) from ${REPO}..."
    if ! curl -fL --progress-bar "$DOWNLOAD_URL" -o "$WORK_DIR/${ASSET_NAME}"; then
        fail "Failed to download ${DOWNLOAD_URL}. Check your network connection or release tag."
    fi

    info "Extracting Blueprint.app and blueprint CLI..."
    tar -xzf "$WORK_DIR/${ASSET_NAME}" -C "$WORK_DIR"

    STAGE_APP="$WORK_DIR/Blueprint.app"
    STAGE_BIN="$WORK_DIR/blueprint"
    if [[ ! -d "$STAGE_APP" ]]; then
        fail "Release archive did not contain Blueprint.app."
    fi
    if [[ ! -f "$STAGE_BIN" && -f "$STAGE_APP/Contents/MacOS/blueprint" ]]; then
        STAGE_BIN="$STAGE_APP/Contents/MacOS/blueprint"
    fi
fi

# 3. Install app bundle and CLI
info "Installing Blueprint.app to ${DEST_APP}..."
rm -rf "$DEST_APP"
cp -R "$STAGE_APP" "$DEST_APP"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
touch "$DEST_APP"

info "Installing blueprint CLI & MCP server to ${DEST_BIN}..."
install -m 755 "$STAGE_BIN" "$DEST_BIN"
xattr -d com.apple.quarantine "$DEST_BIN" 2>/dev/null || true

echo ""
ok "Blueprint installed successfully (no Xcode required)!"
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
