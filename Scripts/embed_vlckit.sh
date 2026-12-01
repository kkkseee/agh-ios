#!/bin/bash
# Копирует загруженный MobileVLCKit.framework внутрь .app/Frameworks.
set -euo pipefail
ROOT="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
SRC="$ROOT/Frameworks/MobileVLCKit.framework"
DEST="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"

if [ ! -d "$SRC" ]; then
  echo "warning: MobileVLCKit.framework not found, skipping embed"
  exit 0
fi
mkdir -p "$DEST"
rm -rf "$DEST/MobileVLCKit.framework"
cp -R "$SRC" "$DEST/MobileVLCKit.framework"
echo "Embedded MobileVLCKit into $DEST"
ls -la "$DEST" | head
