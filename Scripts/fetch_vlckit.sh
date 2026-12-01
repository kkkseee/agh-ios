#!/bin/bash
# Кладёт MobileVLCKit 3.7.5 (VLCKit для iOS) в Frameworks/ перед сборкой.
# Идемпотентно: если фреймворк уже распакован — ничего не качает.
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
XC="$(find "$TMP" -maxdepth 3 -type d -name "MobileVLCKit.xcframework" | head -1)"
echo "xcframework: $XC"
if [ -z "$XC" ]; then
  echo "error: MobileVLCKit.xcframework not found in archive"
  find "$TMP" -maxdepth 2 -print
  exit 1
fi

# Срез для устройства: ios-arm64_armv7_armv7s (или любой не-симулятор)
SLICE=""
for candidate in "$XC"/ios-arm64*; do
  case "$candidate" in
    *simulator*) continue ;;
  esac
  if [ -d "$candidate/MobileVLCKit.framework" ]; then SLICE="$candidate/MobileVLCKit.framework"; fi
done
if [ -z "$SLICE" ]; then
  echo "error: device slice not found"; ls "$XC"; exit 1
fi
cp -R "$SLICE" "$DEST/MobileVLCKit.framework"
echo "MobileVLCKit ready: $(du -sh "$DEST/MobileVLCKit.framework" | cut -f1) at $DEST"
