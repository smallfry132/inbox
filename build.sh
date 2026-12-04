#!/bin/bash
# Wraps the SwiftPM binary in a double-clickable Inbox.app, ad-hoc signed.
#   ./build.sh          release build into build/Inbox.app
#   ./build.sh debug    debug build, same place
# Same shape as Search's build.sh: a macOS app is a folder with a plist and
# the binary in the right place.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Inbox"

APP="build/Inbox.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Inbox"

VERSION="$(cat VERSION)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Inbox</string>
  <key>CFBundleDisplayName</key><string>Inbox</string>
  <key>CFBundleIdentifier</key><string>io.github.smallfry132.inbox</string>
  <key>CFBundleExecutable</key><string>Inbox</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP ($VERSION)"
