#!/bin/bash
# Кладёт MobileVLCKit 3.7.5 (VLCKit для iOS) в Frameworks/ перед сборкой.
# Работает идемпотентно: если фреймворк уже распакован — ничего не качает.
set -euo pipefail
ROOT="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
DEST="$ROOT/Frameworks"
URL="https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz"
SHA="a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be"

if [ -d "$DEST/MobileVLCKit.framework" ]; then
  echo "MobileVLCKit already present"
  exit 0
fi

mkdir -p "$DEST"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading MobileVLCKit…"
curl -L --fail --retry 3 --silent --show-error -o "$TMP/MobileVLCKit.tar.xz" "$URL"
echo "$SHA  $TMP/MobileVLCKit.tar.xz" | shasum -a 256 -c -

tar -xJf "$TMP/MobileVLCKit.tar.xz" -C "$TMP"
SLICE="$TMP/MobileVLCKit.xcframework/ios-arm64/MobileVLCKit.framework"
if [ ! -d "$SLICE" ]; then
  # на всякий случай: берём первый iOS-срез для устройства
  SLICE="$(find "$TMP/MobileVLCKit.xcframework" -maxdepth 2 -type d -name MobileVLCKit.framework | head -1)"
fi
cp -R "$SLICE" "$DEST/MobileVLCKit.framework"
echo "MobileVLCKit ready at $DEST/MobileVLCKit.framework"
