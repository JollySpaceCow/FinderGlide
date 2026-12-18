#!/bin/bash
# Generates Resources/AppIcon.icns from Resources/AppIcon.png using macOS sips and iconutil.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$HERE/Resources/AppIcon.png}"
OUT="${2:-$HERE/Resources/AppIcon.icns}"

[ -f "$SRC" ] || { echo "Missing source icon: $SRC" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"

resize() {
  local size="$1"
  local filename="$2"
  sips -z "$size" "$size" "$SRC" --out "$ICONSET/$filename" >/dev/null
}

resize 16   icon_16x16.png
resize 32   icon_16x16@2x.png
resize 32   icon_32x32.png
resize 64   icon_32x32@2x.png
resize 128  icon_128x128.png
resize 256  icon_128x128@2x.png
resize 256  icon_256x256.png
resize 512  icon_256x256@2x.png
resize 512  icon_512x512.png
resize 1024 icon_512x512@2x.png

iconutil -c icns "$ICONSET" -o "$OUT"
echo "Generated $OUT"
