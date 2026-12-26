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

# Quick Look composites SVG thumbnails onto white. Clip the thumbnail to the
# rounded background defined in AppIcon.svg before generating the icon set.
swift - "$MASTER" <<'SWIFT'
import AppKit

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = NSImage(contentsOf: url),
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
      ),
      let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("Could not prepare icon bitmap")
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896),
             xRadius: 208, yRadius: 208).addClip()
image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not encode icon PNG")
}
try png.write(to: url)
SWIFT

ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  double=$((size * 2))
  sips -z "$size" "$size" "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$double" "$double" "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUTPUT"
echo "Generated $OUTPUT"
