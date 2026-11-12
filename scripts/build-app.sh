#!/usr/bin/env bash
# Builds "Slop Usage.app" (a menu-bar-only app) into ./build.
#   scripts/build-app.sh            build only
#   scripts/build-app.sh --install  build, copy to /Applications, launch
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Slop Usage"
BUNDLE_ID="app.slopusage.menubar"
VERSION="${VERSION:-0.1.0}"
APP="build/$APP_NAME.app"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "This builds a macOS app; run it on a Mac (Xcode or Command Line Tools required)." >&2
  exit 1
fi

echo "→ Compiling (release)…"
swift build -c release --product SlopUsage
swift build -c release --product slop-usage
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SlopUsage" "$APP/Contents/MacOS/SlopUsage"
cp "$BIN_DIR/slop-usage" "$APP/Contents/Resources/slop-usage"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>SlopUsage</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# App icon from assets/icon.svg (best effort — the app works without it).
if command -v qlmanage >/dev/null && command -v iconutil >/dev/null; then
  TMP="$(mktemp -d)"
  if qlmanage -t -s 1024 -o "$TMP" assets/icon.svg >/dev/null 2>&1 && [[ -f "$TMP/icon.svg.png" ]]; then
    SET="$TMP/AppIcon.iconset"; mkdir -p "$SET"
    for s in 16 32 128 256 512; do
      sips -z $s $s "$TMP/icon.svg.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
      sips -z $((s*2)) $((s*2)) "$TMP/icon.svg.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns" || true
  fi
  rm -rf "$TMP"
fi

echo "→ Signing (ad-hoc)"
codesign --force --sign - "$APP/Contents/Resources/slop-usage"
codesign --force --sign - "$APP"

echo "✓ Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x SlopUsage 2>/dev/null || true
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" /Applications/
  open "/Applications/$APP_NAME.app"
  echo "✓ Installed to /Applications and launched — look for the bars in your menu bar."
fi
