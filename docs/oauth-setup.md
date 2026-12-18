# Provider sign-in (OAuth) setup

Inbox can sign in to Microsoft, Yandex and Zoho with the provider's own page (OAuth 2 with PKCE)
instead of an app password. Each provider needs an app registration. A provider without a
registration simply isn't offered: Inbox asks for an app password as before.

| Provider  | Shipped registration          | Mac / iPhone (Info.plist key)                  | Windows / Linux (environment variable)            |
|-----------|-------------------------------|------------------------------------------------|---------------------------------------------------|
| Microsoft | built in (`f1027c76-…`)       | `InboxMicrosoftClientID` (optional override)   | `INBOX_MICROSOFT_CLIENT_ID` (optional override)   |
| Yandex    | none yet                      | `InboxYandexClientID`                          | `INBOX_YANDEX_CLIENT_ID`                          |
| Zoho      | none yet                      | `InboxZohoClientID` + `InboxZohoClientSecret`  | `INBOX_ZOHO_CLIENT_ID` + `INBOX_ZOHO_CLIENT_SECRET` |

Redirect URIs Inbox uses:

- Mac and iPhone: `io.github.smallfry132.inbox://oauth` (caught by the system's web sign-in sheet).
- Windows and Linux: `http://localhost` on any port for Microsoft; **`http://localhost:47615`** for
  Yandex and Zoho, which match the registered redirect exactly, port included.

## Where the IDs go

**Mac** (`./build.sh`): the build writes the Info.plist from environment variables, so set them
when building:

```sh
INBOX_YANDEX_CLIENT_ID=… INBOX_ZOHO_CLIENT_ID=… INBOX_ZOHO_CLIENT_SECRET=… ./build.sh
```

**iPhone** (`iOS/Info.plist`): the keys read the build settings `$(INBOX_YANDEX_CLIENT_ID)`,
`$(INBOX_ZOHO_CLIENT_ID)` and `$(INBOX_ZOHO_CLIENT_SECRET)`. Set them in `iOS/project.yml` under the
InboxPhone target's `settings`, or pass them to xcodebuild
(`xcodebuild … INBOX_YANDEX_CLIENT_ID=…`). Unset, they're empty, and empty means not offered.

**Windows / Linux**: set the environment variables for the Inbox process (for example in the
launcher or the user's environment). To ship them with a build instead, give the provider a
built-in ID in `desktop/crates/inbox-mail/src/oauth.rs` (`built_in_client_id`), as Microsoft has.

To ship IDs in every build, the same can be done in `Sources/InboxCore/OAuth.swift`
(`builtInClientID`). Client IDs aren't secret.

The Zoho client secret ends up inside the shipped app, readable by anyone who looks. Zoho's token
endpoint requires it even with PKCE, so there's no way around that for a mail app; PKCE is what
actually protects the sign-in. Treat it as public and don't reuse that Zoho client for anything else.

## Microsoft (already set up)

1. [Microsoft Entra admin center](https://entra.microsoft.com) › App registrations › New registration.
2. Supported account types: *Accounts in any organizational directory and personal Microsoft accounts*.
3. Authentication › Add a platform › *Mobile and desktop applications*: add
   `io.github.smallfry132.inbox://oauth` and `http://localhost`. Allow public client flows: Yes.
4. API permissions › Add › *APIs my organization uses* › Office 365 Exchange Online (or via
   Microsoft Graph's list): `IMAP.AccessAsUser.All`, `SMTP.Send`, plus `offline_access`, `openid`, `email`.
5. The Application (client) ID is the built-in one; another goes in `InboxMicrosoftClientID` /
   `INBOX_MICROSOFT_CLIENT_ID`.

## Yandex

Docs: <https://yandex.com/dev/id/doc/en/register-auth>,
<https://yandex.com/dev/id/doc/en/codes/code-url>,
<https://yandex.ru/support/mail-business/web/security/oauth.html>.

1. Sign in at <https://oauth.yandex.com> with an account you'll keep (the app belongs to it).
2. *Create app* › **For user authorization** (not "for API access": those can't have the
   Email address right, and their redirect is fixed). The type can't be changed later.
3. Name, icon, contact email.
4. Platforms › **Web services**, Redirect URIs:
   - `io.github.smallfry132.inbox://oauth` (Mac and iPhone)
   - `http://localhost:47615` (Windows and Linux)
   If the console refuses the custom scheme, add the *iOS app* platform as well (App ID
   `<TeamID>.io.github.smallfry132.inbox`) and tell the developer which redirect it shows: Inbox
   would then need that one instead.
5. Data access: **Email address** (`login:email`, so Inbox learns which address signed in),
   and under Mail: **Reading and deleting mail via IMAP** (`mail:imap_full`) and **Sending mail via
   SMTP** (`mail:smtp`).
6. Copy the **ClientID**. No client secret is needed: Inbox sends a PKCE `code_verifier`, and
   Yandex then doesn't ask for the secret.
7. Ask for verification of the service, or users see a warning before they allow access.

Users need IMAP allowed for mail clients in Yandex Mail settings (*Mail clients* › allow access
with app passwords and OAuth tokens), as with app passwords.

## Zoho

Docs: <https://www.zoho.com/accounts/protocol/oauth/mobile-applications.html>,
<https://www.zoho.com/accounts/protocol/oauth/mobile-and-desktop-apps/get-authorization-code.html>,
<https://www.zoho.com/accounts/protocol/oauth/mobile-and-desktop-apps/get-access-token.html>,
<https://www.zoho.com/accounts/protocol/oauth/multi-dc.html>,
<https://www.zoho.com/mail/help/sasl-xoauth2-smtp-imap-pop-protocol-exchange.html>.

1. Sign in at the [Zoho API Console](https://api-console.zoho.com) (US data center).
2. *Add Client* › **Mobile-based Applications** (public client with PKCE).
3. Authorized Redirect URIs:
   - `io.github.smallfry132.inbox://oauth` (Mac and iPhone)
   - `http://localhost:47615` (Windows and Linux)
   If one client won't take both, make a second Mobile-based client for desktop and put its ID
   and secret in the `INBOX_ZOHO_…` variables only.
4. Settings › **Multi-DC**: turn it on for every data center (EU, IN, AU, JP, CA, SA, UK, AE, SG).
   Inbox starts the sign-in at accounts.zoho.com, reads the `location` Zoho sends back, and trades
   the code at that data center's accounts server; mail servers follow it (`imap.zoho.eu` …).
5. Copy the **Client ID** and **Client Secret**. Zoho's token request for mobile apps lists the
   secret as required, so Inbox sends it; without the secret Inbox doesn't offer Zoho.
6. Scopes Inbox asks for: `openid,email` (the ID token names the address),
   `ZOHOMAIL.PROTOCOL.IMAP` and `ZOHOMAIL.PROTOCOL.SMTP`. Zoho documents the IMAP one (and POP);
   it doesn't document an SMTP one. Check in the console that `ZOHOMAIL.PROTOCOL.SMTP` exists
   (a sign-in with an unknown scope fails with *Invalid OAuth scope*). If it doesn't, change the
   `scopes` of `OAuth.zoho` in `Sources/InboxCore/OAuth.swift` and `OAuth::zoho()` in
   `desktop/crates/inbox-mail/src/oauth.rs` to what Zoho names for SMTP.
7. Zoho's guide for these scopes describes a *Self Client*, which only works for the developer's own
   account. Try a sign-in with a second Zoho account before shipping; if Zoho refuses the protocol
   scopes for a Mobile-based client, ask Zoho to enable them for it.

Users need IMAP access turned on in Zoho Mail (Settings › Mail Accounts › IMAP). Personal addresses
use `imap.zoho.<dc>` / `smtp.zoho.<dc>`; an organization's own domain `imappro.` / `smtppro.`.
