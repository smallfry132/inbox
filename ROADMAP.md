# Roadmap

Every screen is drawn on the design canvas (board numbers in brackets).
Each milestone ends with something that works end to end, with tests for
the parts that aren't UI.

## 1 · Read your mail — done (0.1.0–0.1.4)

- IMAP over TLS with app passwords: sign in, open INBOX, newest 50, open a message [01]
- Provider presets from the address: iCloud, Gmail, Outlook, Yahoo, Yandex, Fastmail
- Own domains and self-hosted servers: IMAP host, port, SSL/TLS or STARTTLS, user name (0.1.1) [04]
- MIME: text/plain first, HTML stripped, base64 / quoted-printable, any charset, encoded-word subjects, attachment names
- Sign-in codes found on the device, a Copy chip in the list and the message, copied as concealed and cleared after 90 s [i2]
- Passwords in the keychain only; the account list (no secrets) in UserDefaults
- Search's tokens: palette, metrics, motion, cards, doors, column [05]
- Accounts that stop working show in the column with the server's answer [20, partly]
- HTML mail in WebKit, scripts off, web images blocked until asked, links to the browser (0.1.3) [08, partly]
- Settings window: appearance, web images, accounts (0.1.3)
- Resizable column and list; the column folds to an icon strip (0.1.4) [01]

## 2 · Real time and sending — done (0.4.0)

- One IMAP connection per account kept open with IDLE; reconnect after sleep and network changes — done (0.2.0)
- Local store (SQLite + FTS5): instant start, offline reading, offline search — done (0.2.1)
- SMTP: compose, reply, forward [02]; Outbox with retries, undo send [18, 20] — done (0.3.0)
- Folders and Gmail labels in the column; archive, delete, flag, move — done (0.4.0)

## 3 · Codes everywhere — done (0.5.0)

- Dynamic Island panel at the notch, a drawn pill on other Macs [07]
- Notifications with Copy and Delete; delete after copy [i3]
- Settings › Codes and Privacy [08]

## 4 · Reading — done (0.7.0)

- HTML in WKWebView with JavaScript off, remote images and tracking pixels blocked [08]
- Verified-sender chip from Authentication-Results (DKIM, SPF, DMARC) [01]
- Conversation view, newest on top, history compact below [16]
- Search, filter chips, saved searches [17], ⌘K [03]
- Sender card, all attachments, Quick Look [21]

## 5 · Calendar — done

- [x] EventKit: your calendars, colours, groups, birthdays, holidays [11, 14]
- [x] Dates found in mail, add with one click, every time zone [10, 12]
- [x] Events: repeat shown, meeting links with Join
- [x] Invitations (.ics in mail): Accept / Maybe / Decline, Join, add to Calendar [15]

## 6 · Settings and look — done

- [x] Search-style Settings window: General, Accounts, Codes, Calendar, Links & apps, Look, Privacy, Your data, Keyboard, About
- [x] App icon after Search's, drawn in code, and nine to choose from [00]
- [x] Sender pictures from Contacts and website icons, both off until turned on [09]
- [x] Default mail app (mailto:), .ics files, links in the browser you choose, cleaned of tracking [13]

## 7 · Everyday tools — done

- [x] Unsubscribe in one click, phishing warnings [19]
- [x] Screener for first-time senders [19]
- [x] Snooze, send later, follow-up reminders [18]
- [x] Rules and VIPs, with their Settings pane [24], snippets, templates, Save as PDF [22]
- [x] Focus: what each Focus shows, with its Settings pane [25]; switched in Inbox or by inbox://focus/… (macOS Focus filters need the App Intents metadata an Xcode build makes: with the release build)
- [x] Keeps running in the menu bar, so notifications come with the window closed

## 7½ · Mac polish — done (December 2026)

- [x] Account colours: the name in its colour in All inboxes; tinted account squares; ⌘1–⌘9 switch accounts, numbers while ⌘ is held
- [x] Settings search (⌘F), as in Search
- [x] Attachments: PDFs in Inbox's own viewer (find, print, zoom, Open in Preview), everything else in Quick Look; ⌘Y previews the open mail's attachments; kept from the mail's fetch so they open at once
- [x] Sign and Reply: draw your signature once (mouse, or the trackpad without pressing, as in Preview), place it, reply with the signed PDF; burnt in as lines, sharp in print
- [x] Drafts: saved as you type, on the Mac and in the account's Drafts folder; quitting loses nothing
- [x] Quit asks only when something would be lost (a PDF being signed), never silently refuses
- [x] HTML mail prints with its layout, nothing fetched from the web
- [x] Accessibility pass: VoiceOver actions on mail rows, selected states, announcements, Text size for every label, contrast
- [x] Sign in with Microsoft (OAuth) for Outlook.com and Microsoft 365, Mac and iPhone (PR #2)
- Sign in with Google and Yahoo (OAuth): needs each provider's app registration; Google's full mail scope also needs its verification and a yearly security assessment
- [x] Drafts made on another device: Continue Writing with To, Cc, Bcc, attachments and what it answers; saving replaces the server copy

## 8 · iPhone, iPad, Watch, widgets

- [x] Shared InboxCore, built for iOS; the app from `iOS/project.yml` (xcodegen), `./iOS/build.sh` runs it
- [x] Step 1: add an account, the inbox with account chips and search [i1], codes copied from the list, read a mail with its code card and Verified badge [i2], swipe to archive, trash, read [i12], first run [i13]
- [x] Step 2: write, reply, reply all, forward (the reply's cursor above the quote), Outbox with 5 s undo and retries, a copy in Sent where the provider keeps none; conversations, newest in full and the rest as a timeline that opens in place [i11]
- [x] Step 3: notifications for new mail; codes Time Sensitive with Copy Code (clipboard, 90 s) and Delete [i3]; background checks when iPhone allows (Background App Refresh) and every minute while open [i4, third option]
- [x] Step 4: Settings (your name, accounts, codes, opening mail, about) [i6]; web images off with Load images per mail, mail sized to its content
- [x] Send Later: quick choices or a date and time, a list of scheduled mail, background send with a reminder if iOS doesn't wake Inbox
- [x] App icon on the Home Screen (the Mac's Icon Composer file) and a picker: Default, Ink, Green [i5]
- [x] Step 5: Mail, Calendar and Codes tabs; the week with your other time zones [i7], dates from mail into the calendar [i8], events with Join and Apple's editor [i9], calendars shown and their colours [i10]
- [x] iPad: the Mac's layout, a sidebar with all inboxes, each account, Calendar and Codes; list and open mail side by side [p1]
- [x] Swipe actions to choose for each side (long swipe at once, short shows the buttons), Delete always red; Archive and Delete undone from a toast for a few seconds [i12]
- [x] Snooze on the iPhone: quick choices or a time, back on top with a notification at the time even with Inbox closed, a Snoozed list, undo; a long swipe right by default [i12]
- [x] iPhone: scam warnings, attachments (Quick Look), folders, your own mail server
- [x] Widgets: unread mail (small, medium, large with today's events, and the Lock Screen), the newest sign-in code for ten minutes, New Mail in Control Center; sender, subject and code hidden while locked [w1]
- [x] Apple Watch: the newest code, today's events and unread mail; read, archive, delete (red), reply by dictation; the iPhone does the mail, the Watch keeps no password; complications for unread and the code [w1]
- Next: new mail through the Mac (CloudKit push) [i4]
- Shared InboxCore; SwiftUI with Liquid Glass [i1–i14, p1]
- iCloud sync of settings (CloudKit, end to end encrypted)
- New mail to the iPhone through the Mac (CloudKit push), Background App Refresh otherwise [i4]

## 9 · Release

- App Store listing: "Inbox - Clean, Fast and Open Source" is 35 characters and the App Store allows 30 for a name, so: name "Inbox – Clean & Fast", subtitle "Open source mail" (30 max). The app itself stays "Inbox" in the Dock and menu bar.
- Developer ID signing, notarisation, updates; for the Mac App Store also the sandbox entitlements, no "Check for Updates", and a privacy policy URL (PRIVACY.md)
- [x] German, Russian, Vietnamese, Simplified Chinese
- [x] VoiceOver and Text size pass on the Mac; the iPhone one with the iPhone app [i14]
- [x] Codes at the notch are opt-in (off by default): it draws over the menu bar, an App Review risk
- Apple's mail-client entitlement for the default mail app on iPhone
