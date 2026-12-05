# Inbox

A quiet, private mail app for the Mac, and later the iPhone, iPad and Apple Watch.
Native SwiftUI, designed after [Search](https://github.com/driceroland/Search).

- **Every provider by app password.** iCloud, Gmail, Outlook, Yahoo, Yandex, Fastmail or any IMAP server. Your real password never touches Inbox.
- **No server of ours.** Mail goes straight between your device and your provider. Passwords live in your keychain.
- **Sign-in codes, found on the device.** A Copy button next to the code, and the clipboard forgets it after 90 seconds.

Early days: version 0.1.0 reads your mail. See [ROADMAP.md](ROADMAP.md) for what comes next.

## Build

Needs macOS 14 or later and Xcode 16 or later (Swift 6).

```sh
swift run Inbox          # run from source
./build.sh               # build/Inbox.app, ad-hoc signed
swift test               # unit tests
INBOX_NETWORK_TESTS=1 swift test   # plus one test against a real IMAP server
```

## Layout

| | |
|---|---|
| `Sources/InboxCore` | No UI: IMAP client and parser, MIME, providers, code detection, keychain. Shared with the iPhone app later. |
| `Sources/Inbox` | The Mac app: design tokens from Search, the window, Add account. |
| `Tests/InboxCoreTests` | Swift Testing. |

## App passwords

| Provider | Where |
|---|---|
| iCloud | account.apple.com › Sign-In and Security › App-Specific Passwords |
| Gmail | myaccount.google.com › Security › App passwords (2-Step Verification on) |
| Outlook | account.microsoft.com › Security, where Microsoft still offers them |
| Yahoo | Account security › Generate app password |
| Yandex | id.yandex.ru › Security › App passwords, and turn on IMAP in Yandex Mail |
| Your own domain | Open Server settings: IMAP server, SSL/TLS (993) or STARTTLS (143), and the user name if it isn’t the address |

## Licence

MIT, see [LICENSE](LICENSE). Design tokens are taken from Search, also MIT; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Privacy

Inbox has no server and collects nothing; what it keeps on your Mac and what can leave it is in [PRIVACY.md](PRIVACY.md).

## Trademarks

Gmail, iCloud, Outlook, Yahoo, Yandex, Fastmail and Apple's product names are trademarks of their owners. Inbox names them only to say which account or feature it works with and is not affiliated with any of them. "Search" and its icon belong to Office Commun.
