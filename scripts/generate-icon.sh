#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/Sources/jsland/Resources/AppIcon.svg"
OUTPUT="$ROOT/Sources/jsland/Resources/AppIcon.icns"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/jsland-icon.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

qlmanage -t -s 1024 -o "$TMP" "$SOURCE" >/dev/null 2>&1
MASTER="$TMP/AppIcon.svg.png"
if [[ ! -f "$MASTER" ]]; then
  echo "Could not render $SOURCE with qlmanage" >&2
  exit 1
fi

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  double=$((size * 2))
  sips -z "$size" "$size" "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$double" "$double" "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUTPUT"
echo "Generated $OUTPUT"
