import Foundation

/// A mail provider Inbox knows the servers of. Everyone signs in with an
/// app password over IMAP and SMTP; only the hosts and the help text differ.
public struct Provider: Sendable, Equatable {
    public let id: String
    public let name: String
    /// The letter mark shown in the sidebar and on list rows.
    public let mark: String
    public let imapHost: String
    public let imapPort: Int
    public let smtpHost: String
    public let smtpPort: Int
    /// Where the person makes an app password, in a sentence.
    public let appPasswordHelp: String
    /// The page where it's made, opened in the browser. Nil for own servers.
    public var appPasswordURL: URL?

    public static let icloud = Provider(id: "icloud", name: "iCloud", mark: "i",
        imapHost: "imap.mail.me.com", imapPort: 993, smtpHost: "smtp.mail.me.com", smtpPort: 587,
        appPasswordHelp: "account.apple.com › Sign-In and Security › App-Specific Passwords", appPasswordURL: URL(string: "https://account.apple.com/account/manage/section/security"))
    public static let gmail = Provider(id: "gmail", name: "Gmail", mark: "G",
        imapHost: "imap.gmail.com", imapPort: 993, smtpHost: "smtp.gmail.com", smtpPort: 465,
        appPasswordHelp: "myaccount.google.com › Security › App passwords (needs 2-Step Verification)", appPasswordURL: URL(string: "https://myaccount.google.com/apppasswords"))
    public static let outlook = Provider(id: "outlook", name: "Outlook", mark: "O",
        imapHost: "outlook.office365.com", imapPort: 993, smtpHost: "smtp-mail.outlook.com", smtpPort: 587,
        // Since September 2024 Microsoft lets no mail app sign in to Outlook.com with a password;
        // only its own sign-in (OAuth), which Inbox doesn't have yet. Work accounts may differ.
        appPasswordHelp: "Microsoft no longer lets mail apps sign in to Outlook.com, Hotmail or Live with a password, app passwords included. Inbox can add these once it supports Microsoft's own sign-in. A work or school account may still work if its administrator allows it.", appPasswordURL: nil)
    public static let yahoo = Provider(id: "yahoo", name: "Yahoo", mark: "Y!",
        imapHost: "imap.mail.yahoo.com", imapPort: 993, smtpHost: "smtp.mail.yahoo.com", smtpPort: 465,
        appPasswordHelp: "Yahoo account › Security › External connections › Create app password. Turn on two-step verification first; Yahoo doesn't offer app passwords on every account, newer ones especially.", appPasswordURL: URL(string: "https://login.yahoo.com/account/security"))
    public static let yandex = Provider(id: "yandex", name: "Yandex", mark: "Я",
        imapHost: "imap.yandex.com", imapPort: 993, smtpHost: "smtp.yandex.com", smtpPort: 465,
        appPasswordHelp: "id.yandex.ru › Security › App passwords. Turn on IMAP in Yandex Mail settings first", appPasswordURL: URL(string: "https://id.yandex.ru/security/app-passwords"))
    public static let fastmail = Provider(id: "fastmail", name: "Fastmail", mark: "F",
        imapHost: "imap.fastmail.com", imapPort: 993, smtpHost: "smtp.fastmail.com", smtpPort: 465,
        appPasswordHelp: "Settings › Privacy & Security › App passwords", appPasswordURL: URL(string: "https://www.fastmail.help/hc/en-us/articles/360058752854"))

    // Servers below from the Mozilla ISPDB (autoconfig.thunderbird.net) and each provider's help pages.
    public static let gmx = Provider(id: "gmx", name: "GMX", mark: "GMX",
        imapHost: "imap.gmx.net", imapPort: 993, smtpHost: "mail.gmx.net", smtpPort: 465,
        appPasswordHelp: "Turn on IMAP first: GMX › E-Mail settings › POP3/IMAP › Allow POP3 and IMAP access. With two-factor authentication on, use an application-specific password.", appPasswordURL: URL(string: "https://hilfe.gmx.net/pop-imap/einschalten.html"))
    /// GMX outside Germany, Austria and Switzerland has its own servers.
    static let gmxCom = Provider(id: "gmx", name: "GMX", mark: "GMX",
        imapHost: "imap.gmx.com", imapPort: 993, smtpHost: "mail.gmx.com", smtpPort: 465,
        appPasswordHelp: "Turn on IMAP first: GMX › Email › Settings › POP3 & IMAP › Enable access via POP3 and IMAP. With two-factor authentication on, use an application-specific password.", appPasswordURL: URL(string: "https://support.gmx.com/pop-imap/toggle.html"))
    public static let webde = Provider(id: "webde", name: "WEB.DE", mark: "W",
        imapHost: "imap.web.de", imapPort: 993, smtpHost: "smtp.web.de", smtpPort: 465,
        appPasswordHelp: "Turn on IMAP first: WEB.DE › E-Mail settings › POP3/IMAP › Allow POP3 and IMAP access. With two-factor authentication on, use an application-specific password.", appPasswordURL: URL(string: "https://hilfe.web.de/pop-imap/einschalten.html"))
    public static let tonline = Provider(id: "tonline", name: "T-Online", mark: "T",
        imapHost: "secureimap.t-online.de", imapPort: 993, smtpHost: "securesmtp.t-online.de", smtpPort: 465,
        appPasswordHelp: "Use your E-Mail-Passwort, set in the Telekom customer centre: the password for the website and webmail doesn't work in mail apps.", appPasswordURL: URL(string: "https://www.telekom.de/hilfe/apps-dienste/e-mail/programme/passwort-verwalten"))
    /// Own domains hosted at IONOS, found by their MX; the servers follow the country (imap.ionos.de, .com, .co.uk, …).
    public static let ionos = Provider(id: "ionos", name: "IONOS", mark: "I",
        imapHost: "imap.ionos.de", imapPort: 993, smtpHost: "smtp.ionos.de", smtpPort: 465,
        appPasswordHelp: "Your mailbox password, as set in the IONOS control panel.", appPasswordURL: URL(string: "https://www.ionos.de/hilfe/e-mail/allgemeine-themen/serverinformationen-fuer-imap-pop3-und-smtp/"))
    public static let posteo = Provider(id: "posteo", name: "Posteo", mark: "P",
        imapHost: "posteo.de", imapPort: 993, smtpHost: "posteo.de", smtpPort: 465,
        appPasswordHelp: "Your Posteo password: Posteo has no app passwords.", appPasswordURL: URL(string: "https://posteo.de/en/help"))
    public static let mailboxOrg = Provider(id: "mailboxorg", name: "mailbox.org", mark: "m",
        imapHost: "imap.mailbox.org", imapPort: 993, smtpHost: "smtp.mailbox.org", smtpPort: 465,
        appPasswordHelp: "Your mailbox.org password; with two-factor authentication on, an app password: All settings › Security › Email app-passwords.", appPasswordURL: URL(string: "https://kb.mailbox.org/en/private/security-and-privacy/application-passwords-for-external-programs/"))
    public static let aol = Provider(id: "aol", name: "AOL", mark: "A",
        imapHost: "imap.aol.com", imapPort: 993, smtpHost: "smtp.aol.com", smtpPort: 465,
        appPasswordHelp: "AOL account › Account Security › Generate app password.", appPasswordURL: URL(string: "https://login.aol.com/account/security"))
    /// zoho.com personal mail; zoho.eu and own domains (paid plans: imappro.) are the same on other servers.
    public static let zoho = Provider(id: "zoho", name: "Zoho", mark: "Z",
        imapHost: "imap.zoho.com", imapPort: 993, smtpHost: "smtp.zoho.com", smtpPort: 465,
        appPasswordHelp: "Turn on IMAP first: Zoho Mail › Settings › Mail Accounts › IMAP Access. With two-factor authentication on, use an app-specific password.", appPasswordURL: URL(string: "https://www.zoho.com/mail/help/imap-access.html"))

    public static let known: [Provider] = [icloud, gmail, outlook, yahoo, yandex, fastmail, gmx, webde, tonline, ionos, posteo, mailboxOrg, aol, zoho]

    private static let domains: [String: Provider] = [
        "icloud.com": icloud, "me.com": icloud, "mac.com": icloud,
        "gmail.com": gmail, "googlemail.com": gmail,
        "outlook.com": outlook, "hotmail.com": outlook, "live.com": outlook, "msn.com": outlook,
        "yahoo.com": yahoo, "ymail.com": yahoo, "rocketmail.com": yahoo,
        "yandex.ru": yandex, "yandex.com": yandex, "ya.ru": yandex, "yandex.by": yandex, "yandex.kz": yandex,
        "fastmail.com": fastmail, "fastmail.fm": fastmail,
        "gmx.de": gmx, "gmx.net": gmx, "gmx.at": gmx, "gmx.ch": gmx, "gmx.com": gmxCom,
        "web.de": webde, "t-online.de": tonline, "magenta.de": tonline,
        "posteo.de": posteo, "posteo.net": posteo, "mailbox.org": mailboxOrg, "aol.com": aol, "aol.de": aol,
        "zoho.com": zoho, "zohomail.com": zoho, "zoho.eu": zoho.on("imap.zoho.eu", "smtp.zoho.eu"),
    ]

    /// The provider for an address, or a guess at imap./smtp. on its domain
    /// (which `forMX` may then swap for the provider hosting that domain).
    public static func detect(_ address: String) -> Provider? {
        let parts = address.lowercased().trimmingCharacters(in: .whitespaces).split(separator: "@")
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains(".") else { return nil }
        let domain = String(parts[1])
        if let known = domains[domain] { return known }
        if domain.hasPrefix("yahoo.") { return yahoo }
        return Provider(id: "custom", name: domain, mark: String(domain.prefix(1)).uppercased(),
                        imapHost: "imap.\(domain)", imapPort: 993, smtpHost: "smtp.\(domain)", smtpPort: 465,
                        appPasswordHelp: "Your provider's security settings")
    }

    /// The provider an own domain's mail servers (MX) give away, nil when none is known.
    /// Microsoft 365 isn't here: `OAuth.forMX` signs it in, and goes first.
    public static func forMX(_ hosts: [String]) -> Provider? {
        for host in hosts.map({ $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }) {
            func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
            // "mx.zoho.eu" → "eu" for "zoho", if it's one of `regions`.
            func region(_ brand: String, _ regions: [String]) -> String? { regions.first { on("\(brand).\($0)") } }
            if on("google.com") || on("googlemail.com") {
                return gmail.on(gmail.imapHost, gmail.smtpHost, name: "Google Workspace")
            }
            if on("mail.icloud.com") {
                return icloud.on(icloud.imapHost, icloud.smtpHost, help: "Under Server settings, the user name is your iCloud Mail address (…@icloud.com), not this one. App-specific passwords: account.apple.com › Sign-In and Security.")
            }
            if on("messagingengine.com") { return fastmail }
            if on("yandex.net") || on("yandex.ru") { return yandex }
            if on("mailbox.org") { return mailboxOrg }
            if on("posteo.de") { return posteo }
            if on("kundenserver.de") { return ionos }
            if let r = region("ionos", ["de", "com", "co.uk", "fr", "es", "it", "mx"]) { return ionos.on("imap.ionos.\(r)", "smtp.ionos.\(r)") }
            // IMAP on an own domain takes a paid plan, whose servers are imappro./smtppro.
            if let r = region("zoho", ["com.au", "com", "eu", "in", "jp"]) { return zoho.on("imappro.zoho.\(r)", "smtppro.zoho.\(r)") }
        }
        return nil
    }

    /// The same provider on other servers (a region), or under another name or help.
    func on(_ imap: String, _ smtp: String, name: String? = nil, help: String? = nil) -> Provider {
        Provider(id: id, name: name ?? self.name, mark: mark, imapHost: imap, imapPort: imapPort, smtpHost: smtp, smtpPort: smtpPort,
                 appPasswordHelp: help ?? appPasswordHelp, appPasswordURL: appPasswordURL)
    }
}

extension Provider {
    /// The biggest mail its outgoing server takes, as sent; nil when it isn't known (an own server).
    /// iCloud 20 MB, Gmail, Yahoo and AOL 25 MB, Outlook.com 20 MB, Yandex 30 MB, Fastmail 70 MB.
    public var maxMailBytes: Int? {
        ["icloud": 20, "gmail": 25, "outlook": 20, "yahoo": 25, "aol": 25, "yandex": 30, "fastmail": 70][id].map { $0 * 1_000_000 }
    }

    /// A mail's size as sent: attachments grow by a third (base64, in lines of 76), plus the text and headers.
    public static func sentSize(attachments: Int, text: Int = 0) -> Int {
        let encoded = (attachments + 2) / 3 * 4
        return encoded + encoded / 76 * 2 + text + 4_000
    }
}
