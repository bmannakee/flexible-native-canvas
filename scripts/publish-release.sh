#!/usr/bin/env bash
set -euo pipefail

# Builds Release Blueprint.app + blueprint CLI locally and publishes a GitHub Release asset.
# Usage: ./scripts/publish-release.sh [tag]   (default: v1.0.0)

TAG="${1:-v1.0.0}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ARCH="$(uname -m)"
ARCHIVE_NAME="Blueprint-macos-${ARCH}.tar.gz"
ARCHIVE_PATH="$DIST_DIR/${ARCHIVE_NAME}"
SHA_PATH="$DIST_DIR/${ARCHIVE_NAME}.sha256"

cd "$ROOT_DIR"

echo "==> Building Release bundle..."
./scripts/bundle-app.sh

echo "==> Packaging ${ARCHIVE_NAME}..."
rm -f "$ARCHIVE_PATH" "$SHA_PATH"
COPYFILE_DISABLE=1 tar -czf "$ARCHIVE_PATH" -C "$DIST_DIR" Blueprint.app blueprint
shasum -a 256 "$ARCHIVE_PATH" > "$SHA_PATH"

echo "    Archive: $ARCHIVE_PATH ($(du -h "$ARCHIVE_PATH" | awk '{print $1}'))"

echo "==> Publishing GitHub Release ${TAG}..."
if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$ARCHIVE_PATH" "$SHA_PATH" --clobber
    echo "✅ Updated existing release ${TAG} with fresh ${ARCHIVE_NAME}"
else
    gh release create "$TAG" "$ARCHIVE_PATH" "$SHA_PATH" \
        --title "Blueprint ${TAG}" \
        --notes "Prebuilt native macOS (${ARCH}, macOS 15+) release of **Blueprint.app** + **blueprint** CLI & MCP server (no Xcode required).

### One-Line Install
\`\`\`bash
curl -fsSL https://raw.githubusercontent.com/bmannakee/flexible-native-canvas/main/install.sh | bash
\`\`\`"
    echo "✅ Published release ${TAG}"
fi
