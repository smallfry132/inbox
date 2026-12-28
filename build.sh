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
# Sparkle (updates) sits next to the binary in SwiftPM's build folder; the app finds it in Frameworks.
mkdir -p "$APP/Contents/Frameworks"
cp -R "$(dirname "$BIN")/Sparkle.framework" "$APP/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Inbox" 2>/dev/null || true

# Languages: Resources/<lang>.lproj/Localizable.strings; English is the source.
# An en.lproj tells macOS English is real too, so its own menus follow suit.
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# Licences and the privacy manifest go in the app, so every copy carries them.
cp LICENSE THIRD_PARTY_NOTICES.md Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
# Cities by airport, for the calendar's clocks (the iPhone ships the same list).
cp iOS/Airports.tsv "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/en.lproj"

# The icon: an Icon Composer file (Icon/Inbox.icon), so macOS draws its
# light, dark and tinted looks itself instead of darkening a flat picture.
# actool also writes Inbox.icns for macOS before 26.
# Absolute paths: actool hands the work to a shared service that resolves a relative path in the
# folder it was first started from (another checkout), fails there, and the app got no icon.
xcrun actool "$PWD/Icon/Inbox.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon Inbox \
  --output-partial-info-plist "$(mktemp -d)/icon.plist" >/dev/null
[ -f "$APP/Contents/Resources/Inbox.icns" ] || { echo "error: the app icon wasn't built (actool)" >&2; exit 1; }

VERSION="$(cat VERSION)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Inbox</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string><string>ru</string><string>vi</string><string>zh-Hans</string></array>
  <key>CFBundleDisplayName</key><string>Inbox</string>
  <key>CFBundleIdentifier</key><string>io.github.smallfry132.inbox</string>
  <key>CFBundleExecutable</key><string>Inbox</string>
  <key>CFBundleIconFile</key><string>Inbox</string>
  <key>CFBundleIconName</key><string>Inbox</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Inbox contributors. MIT licensed.</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>InboxMicrosoftClientID</key><string>${INBOX_MICROSOFT_CLIENT_ID:-}</string>
  <key>InboxYandexClientID</key><string>${INBOX_YANDEX_CLIENT_ID:-}</string>
  <key>InboxZohoClientID</key><string>${INBOX_ZOHO_CLIENT_ID:-}</string>
  <key>InboxZohoClientSecret</key><string>${INBOX_ZOHO_CLIENT_SECRET:-}</string>
  <key>SUFeedURL</key><string>https://inbox-rosy-nine.vercel.app/appcast.xml</string>
  <key>SUPublicEDKey</key><string>+6HxFlkqiZGF3WNnqk82tlo+mLMf2A7YVgAvyNw9NG0=</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUEnableSystemProfiling</key><false/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>Email address</string>
    <key>CFBundleURLSchemes</key><array><string>mailto</string><string>inbox</string></array>
  </dict></array>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Calendar invitation</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>com.apple.ical.ics</string></array>
  </dict></array>
  <key>NSCalendarsWriteOnlyAccessUsageDescription</key><string>Inbox adds a date from a mail to your calendar when you ask. It never reads your calendar.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Inbox shows your calendars next to your mail, on this Mac only.</string>
  <key>NSContactsUsageDescription</key><string>Inbox shows the photos you already have in Contacts next to their mail, on this Mac only.</string>
  <key>NSCalendarsUsageDescription</key><string>Inbox adds a date from a mail to your calendar when you ask.</string>
  <key>NSAppleEventsUsageDescription</key><string>Inbox sends a sign-in code to your iPhone as an iMessage to yourself, when you turn that on in Settings.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Inbox adds a reminder for a mail when you ask, with a link back to it.</string>
</dict>
</plist>
PLIST

# A stable identity keeps the keychain's "Always Allow" across builds; an
# ad-hoc signature is a new app to macOS every time, and asks again.
IDENTITY="${INBOX_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }')}"
# Sparkle's helpers first (its XPC services and Autoupdate), then the app around them.
codesign --force --deep --sign "${IDENTITY:--}" "$APP/Contents/Frameworks/Sparkle.framework" >/dev/null
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then HOW="with a stable identity"; else HOW="ad hoc"; fi
echo "Built $APP ($VERSION), signed $HOW"
