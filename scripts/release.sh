#!/bin/bash
# Publishes a Mac release:  scripts/release.sh 0.12.0 "What's new, in a line or two"
#
#  1. VERSION and the app (build.sh), committed and pushed;
#  2. the DMG (Inbox.dmg, with an Applications shortcut), notarised and stapled when
#     NOTARY_PROFILE names a notarytool keychain profile (needs a Developer ID);
#  3. the GitHub release v<version> with the DMG;
#  4. only then the appcast entry (site/appcast.xml), signed with the Sparkle key in this
#     Mac's keychain, pushed: Vercel publishes it and every Inbox finds the update.
#
# The Sparkle key is in the login keychain ("Private key for signing Sparkle updates").
# Without it no update can be signed: back it up (generate_keys -x) and keep it safe.
set -euo pipefail
cd "$(dirname "$0")/.."

V="${1:?Usage: scripts/release.sh <version> [notes]}"
NOTES="${2:-}"
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version like 0.12.0, please." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "Commit or set aside the changes first." >&2; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "Release from main." >&2; exit 1; }
git fetch -q origin && [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "main isn't the same as origin/main." >&2; exit 1; }
if gh release view "v$V" >/dev/null 2>&1; then echo "v$V exists already." >&2; exit 1; fi

SPARKLE=.build/artifacts/sparkle/Sparkle/bin
[ -x "$SPARKLE/sign_update" ] || swift package resolve

# 1 · the version and the app
echo "$V" > VERSION
./build.sh
git add VERSION && git commit -q -m "Inbox $V" && git push -q origin HEAD:main

# 2 · the DMG
DMG=build/Inbox.dmg
STAGE=$(mktemp -d)
cp -R build/Inbox.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Inbox $V" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
IDENTITY="${INBOX_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ { print $2; exit }')}"
[ -n "$IDENTITY" ] && codesign --force --sign "$IDENTITY" "$DMG" >/dev/null
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
else
  echo "Not notarised (no NOTARY_PROFILE): macOS will ask people to open it from Privacy & Security."
fi

# 3 · the GitHub release
gh release create "v$V" "$DMG" --title "Inbox $V" --notes "${NOTES:-Inbox $V}" --target main

# 4 · the appcast entry, signed
SIGNED=$("$SPARKLE/sign_update" "$DMG")   # sparkle:edSignature="…" length="…"
python3 - "$V" "$SIGNED" "$NOTES" <<'PY'
import sys, html, email.utils, re
version, signed, notes = sys.argv[1], sys.argv[2], sys.argv[3]
assert re.fullmatch(r'sparkle:edSignature="[^"]+" length="\d+"', signed.strip()), signed
url = f"https://github.com/smallfry132/inbox/releases/download/v{version}/Inbox.dmg"
item = f"""    <item>
      <title>Inbox {version}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>{html.escape(notes or f"Inbox {version}")}</p>]]></description>
      <enclosure url="{url}" type="application/octet-stream" {signed.strip()}/>
    </item>
"""
path = "site/appcast.xml"
s = open(path).read()
marker = "    <!-- newest first -->\n"
assert marker in s
open(path, "w").write(s.replace(marker, marker + item, 1))
PY
git add site/appcast.xml && git commit -q -m "Appcast: Inbox $V" && git push -q origin HEAD:main
echo "Released Inbox $V: https://github.com/smallfry132/inbox/releases/tag/v$V"
