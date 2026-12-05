#!/bin/zsh
# Builds the iPhone app and runs it in the simulator.
#   ./iOS/build.sh            your accounts, as on a phone
#   ./iOS/build.sh -demo      made-up mail for screenshots (add -open to start in the first mail)
set -e
cd "$(dirname "$0")"
xcodegen generate --quiet
sim=$(xcrun simctl list devices available | grep -m1 "iPhone 17 Pro (" | grep -oE "[0-9A-F-]{36}")
xcodebuild -project Inbox.xcodeproj -scheme InboxPhone -destination "id=$sim" -derivedDataPath ../build/ios -quiet build
xcrun simctl boot "$sim" 2>/dev/null || true
open -a Simulator
xcrun simctl install "$sim" ../build/ios/Build/Products/Debug-iphonesimulator/Inbox.app
xcrun simctl launch --terminate-running-process "$sim" io.github.smallfry132.inbox "$@"
