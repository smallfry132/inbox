# Inbox

A minimal, fast mail app for the Mac, iPhone, iPad and Apple Watch, with widgets for the Home Screen and Lock Screen, and for Windows and Linux.
Native SwiftUI on Apple's devices, Rust ([GPUI](https://www.gpui.rs)) on Windows and Linux, designed after [Search](https://github.com/driceroland/Search). Product page: [inbox-rosy-nine.vercel.app](https://inbox-rosy-nine.vercel.app)

![All inboxes, a sign-in code found in the mail, copied with one click](docs/screenshots/mac-code.png)

- **Your providers.** Outlook.com and Microsoft 365 with Microsoft's own sign-in; iCloud, Gmail, Yahoo, Yandex, Fastmail or any IMAP server by app password. Your real password never touches Inbox.
- **No server of ours.** Mail goes straight between your device and your provider. Passwords live in your keychain.
- **Sign-in codes, found on the device.** A Copy button next to the code, and the clipboard forgets it after 90 seconds.
- **Mail can't watch you read.** Scripts off, web images and tracking pixels blocked until you say so, links cleaned of tracking.
- **Scams called out.** "Verified" names the domain that was checked; a sender posing as a bank or a shop gets a warning instead.
- **Everything else you'd expect, kept minimal.** Drafts, undo send, snooze, rules, a screener for new senders, a calendar, PDFs you can sign and send back, ⌘K for everything, in English, German, Russian, Vietnamese and Chinese.

| | |
|---|---|
| ![A mail with a date found in it and a PDF to sign](docs/screenshots/mac-mail.png) | ![A newsletter shown as it was designed, with its sender verified](docs/screenshots/mac-newsletter.png) |
| ![The calendar beside the mail: calendars by account and the month](docs/screenshots/mac-calendar.png) | |

## Windows and Linux

The same Inbox, written in Rust in [`desktop/`](desktop): all inboxes, sign-in codes, scam warnings, the Screener and Feed, rules, snooze, Send Later, snippets and templates, invitations, and your calendar over CalDAV (iCloud, Fastmail, Yahoo, Posteo, mailbox.org or your own server).

| | |
|---|---|
| ![All inboxes on the desktop, a date found in a mail, ready for the calendar](docs/screenshots/desktop-mail.png) | ![The calendar on the desktop: calendars by account, the month, an event's details](docs/screenshots/desktop-calendar.png) |

Downloads come with each release: `Inbox-Setup.exe` (Windows 10 and 11, installs for you alone, no administrator needed), `Inbox-x86_64.AppImage` and `inbox-linux-x86_64.tar.gz` (64-bit Linux). The Windows installer isn't signed yet, so SmartScreen asks once ("More info › Run anyway").

The screenshots show made-up mail (`INBOX_DEMO=1`, below). See [ROADMAP.md](ROADMAP.md) for what's done and what comes next.

## Build

Needs macOS 14 or later and Xcode 16 or later (Swift 6). The iPhone app needs Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
swift run Inbox          # run from source
./build.sh               # build/Inbox.app, ad-hoc signed
scripts/dmg.sh           # build/Inbox.dmg from build/Inbox.app: Inbox, an arrow, Applications
swift test               # unit tests
INBOX_NETWORK_TESTS=1 swift test   # plus one test against a real IMAP server
INBOX_DEMO=1 build/Inbox.app/Contents/MacOS/Inbox   # made-up mail, never online
./iOS/build.sh           # the iPhone app in the simulator; add -demo for made-up mail
scripts/release.sh 0.12.0 "What's new"   # DMG, GitHub release, signed update for Sparkle
```

Windows and Linux need [Rust](https://rustup.rs) (stable); on Linux also the packages `ci.yml` installs (X11, Wayland, xkbcommon, fontconfig):

```sh
cd desktop
cargo run --release      # the app
cargo test --workspace   # tests
INBOX_DEMO=1 cargo run   # made-up mail and calendar, never online
```

Publishing a release also builds the Windows installer and the Linux AppImage in GitHub Actions and attaches them to it.

Releases: `scripts/release.sh` builds the DMG, publishes it as a GitHub release and then adds it to the appcast on the website, signed with the Sparkle key in the maker's keychain (`generate_keys`; back it up with `generate_keys -x`). With a Developer ID and `NOTARY_PROFILE` set to a `notarytool` keychain profile, the DMG is notarised too; without, macOS asks people to open it from Privacy & Security.

## Layout

| | |
|---|---|
| `Sources/InboxCore` | No UI: IMAP and SMTP, MIME, providers, code detection, phishing checks, the SQLite cache, keychain. Shared by the Mac and iPhone apps. |
| `Sources/Inbox` | The Mac app. |
| `iOS` | The iPhone and iPad app (`project.yml` for XcodeGen). |
| `Tests/InboxCoreTests` | Swift Testing. |
| `desktop` | The Windows and Linux app in Rust: `inbox-core` (no UI), `inbox-mail` (IMAP, SMTP, CalDAV, the SQLite store), `inbox-app` (the window). |

## App passwords

| Provider | Where |
|---|---|
| iCloud | account.apple.com › Sign-In and Security › App-Specific Passwords |
| Gmail | myaccount.google.com › Security › App passwords (2-Step Verification on) |
| Outlook.com, Microsoft 365 | No app password: choose Microsoft and sign in with Microsoft. Work or school accounts may need their administrator to allow Inbox. |
| Yahoo | Account › Security › External connections › Create app password (turn on two-step verification first) |
| Yandex | id.yandex.ru › Security › App passwords, and turn on IMAP in Yandex Mail |
| Your own domain | Open Server settings: IMAP server, SSL/TLS (993) or STARTTLS (143), and the user name if it isn’t the address |

## Licence

MIT, see [LICENSE](LICENSE). Design tokens are taken from Search, also MIT; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Privacy

Inbox has no server and collects nothing; what it keeps on your computer and what can leave it is in [PRIVACY.md](PRIVACY.md).

## Trademarks

Gmail, iCloud, Outlook, Yahoo, Yandex, Fastmail and Apple's product names are trademarks of their owners. Inbox names them only to say which account or feature it works with and is not affiliated with any of them. "Search" and its icon belong to Office Commun.
