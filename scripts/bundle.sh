#!/bin/bash
# Builds DroidMirror.app in ./build. Bundles adb + scrcpy-server (both Apache-2.0).
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}
swift build -c "$CONFIG"
BIN=$(swift build -c "$CONFIG" --show-bin-path)/DroidMirror
APP=build/DroidMirror.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DroidMirror"

SERVER=${SCRCPY_SERVER:-$(ls /usr/local/share/scrcpy/scrcpy-server /opt/homebrew/share/scrcpy/scrcpy-server 2>/dev/null | head -1 || true)}
[ -n "$SERVER" ] || { echo "scrcpy-server 4.1 not found (brew install scrcpy)"; exit 1; }
cp "$SERVER" "$APP/Contents/Resources/scrcpy-server"
ADB_BIN=${ADB:-$(command -v adb || true)}
[ -n "$ADB_BIN" ] && cp "$ADB_BIN" "$APP/Contents/Resources/adb"
cp NOTICE "$APP/Contents/Resources/NOTICE"

if [ ! -f build/AppIcon.icns ]; then
  ICONSET=build/AppIcon.iconset; mkdir -p "$ICONSET"
  swift scripts/make-icon.swift build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>DroidMirror</string>
  <key>CFBundleDisplayName</key><string>DroidMirror</string>
  <key>CFBundleIdentifier</key><string>app.droidmirror.mac</string>
  <key>CFBundleExecutable</key><string>DroidMirror</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>DroidMirror finds and connects to your Android phone on your Wi-Fi network.</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
