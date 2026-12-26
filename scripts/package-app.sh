#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-0.0.0}"
VERSION="${VERSION#v}"
DIST="$ROOT/dist"
APP="$DIST/jsland.app"
ZIP="$DIST/jsland-${VERSION}-macOS.zip"
DMG="$DIST/jsland-${VERSION}-macOS.dmg"

BUILD_VERSION="$(printf '%s' "$VERSION" | sed -E 's/[^0-9.].*$//; s/^\.+//; s/\.+$//')"
if [[ -z "$BUILD_VERSION" ]]; then
  BUILD_VERSION="1"
fi

cd "$ROOT"
swift build -c release --product jsland
BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/jsland"
if [[ ! -x "$EXECUTABLE" ]]; then
  echo "Built executable not found at $EXECUTABLE" >&2
  exit 1
fi

rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$EXECUTABLE" "$APP/Contents/MacOS/jsland"
chmod +x "$APP/Contents/MacOS/jsland"

ICON="$ROOT/Sources/jsland/Resources/AppIcon.icns"
if [[ ! -f "$ICON" ]]; then
  echo "App icon not found at $ICON" >&2
  exit 1
fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>jsland</string>
  <key>CFBundleExecutable</key>
  <string>jsland</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.jsland.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>jsland</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${BUILD_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_VERSION}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

if command -v codesign >/dev/null 2>&1; then
  codesign --force --sign - "$APP"
  codesign --verify --strict "$APP"
else
  echo "warning: codesign not found; app bundle is unsigned" >&2
fi

ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

if command -v hdiutil >/dev/null 2>&1; then
  STAGING="$(mktemp -d "${TMPDIR:-/tmp}/jsland-dmg.XXXXXX")"
  trap 'rm -rf "$STAGING"' EXIT
  cp -R "$APP" "$STAGING/jsland.app"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "jsland" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
else
  echo "warning: hdiutil not found; skipping DMG" >&2
fi

(
  cd "$DIST"
  if [[ -f "$(basename "$DMG")" ]]; then
    shasum -a 256 "$(basename "$ZIP")" "$(basename "$DMG")" > SHA256SUMS.txt
  else
    shasum -a 256 "$(basename "$ZIP")" > SHA256SUMS.txt
  fi
)

echo "Packaged jsland $VERSION:"
ls -lh "$DIST"
