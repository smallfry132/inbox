# Privacy

Inbox is a mail app that runs on your Mac. There is no Inbox server: the people who make Inbox never receive your mail, your passwords or anything about how you use it. Inbox has no analytics and sends no crash reports.

## What Inbox keeps on your Mac

- **Mail:** headers of the mail you keep (Settings › Your data › Keep on this Mac), the text of mail you open, and a search index, in `~/Library/Application Support/Inbox/mail.sqlite`.
- **App passwords:** in your login keychain, one item per account.
- **Settings:** your accounts list (without passwords), signatures, send-from addresses, rules, VIPs, Screener answers, snippets and templates, in Inbox's preferences.
- **Caches:** attachments you open and, if you turn them on, website icons, in `~/Library/Caches/Inbox`.

Settings › Your data shows where these are, exports all mail as .mbox, and erases everything Inbox keeps.

## What leaves your Mac

- **Your mail provider:** Inbox connects to your provider's IMAP and SMTP servers, encrypted, to fetch and send mail.
- **Updates (on by default; Settings › About):** once a day Inbox asks its website whether there's a newer version, using Sparkle. The request carries your IP address and Inbox's version number, nothing about you, your Mac or your mail (Sparkle's system profile is off). A new version is downloaded from GitHub only when you agree, and its signature is checked before it's installed.

Those two are all it does by default.
- **Only when you choose to:**
  - Images from the web in a mail (off by default; per mail or for all in Settings › Privacy).
  - Website icons for senders, fetched from the sender's own site (off by default; Settings › Look).
  - One-click unsubscribe: a request to the address the sender's mail names, when you click Unsubscribe.
  - Links you open go to your browser, with known tracking parameters removed (Settings › Links & apps).
  - Replies to calendar invitations go to the organizer when you answer.
  - Data leak check: when you click Check in Addresses › Data leaks (on the iPhone: Settings › an account › Check for Data Leaks), that one address goes to [XposedOrNot](https://xposedornot.com), a free, open database of known leaks. Nothing else is sent, and the answer isn't saved.
  - AI assistants (off by default; Settings › Privacy): an assistant you connect can read the mail it asks for, and that text goes to whoever runs the assistant.
- **Widgets and Apple Watch (only if you add them):** the widgets show the sender and subject of your newest unread mail, the newest sign-in code and today's events, read from a file on your iPhone or iPad; while it's locked, the Lock Screen shows only the count. The Watch gets the same, plus the text of those mails, straight from your iPhone over Apple's encrypted Watch connection; it has no account or password, and archiving, deleting and replies go back to your iPhone, which does them.
- **On your Mac only, if you turn it on:** subject, sender, recipients and date of mail in the Mac's Spotlight index (off by default; Settings › Privacy). Other apps and Siri on your Mac can read that index.

## Contact

Questions and problems: https://github.com/smallfry132/inbox/issues
