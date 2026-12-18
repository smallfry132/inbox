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

    // shortcut: minimal Zoho preset so its sign-in has a provider; the full one (help text, size) lands with the Zoho preset branch.
    public static let zoho = Provider(id: "zoho", name: "Zoho", mark: "Z",
        imapHost: "imap.zoho.com", imapPort: 993, smtpHost: "smtp.zoho.com", smtpPort: 465,
        appPasswordHelp: "Zoho Mail › Settings › Security › App passwords. Turn on IMAP access first", appPasswordURL: URL(string: "https://accounts.zoho.com/home#security/app_password"))

    public static let known: [Provider] = [icloud, gmail, outlook, yahoo, yandex, fastmail, zoho]

    private static let domains: [String: Provider] = [
        "icloud.com": icloud, "me.com": icloud, "mac.com": icloud,
        "gmail.com": gmail, "googlemail.com": gmail,
        "outlook.com": outlook, "hotmail.com": outlook, "live.com": outlook, "msn.com": outlook,
        "yahoo.com": yahoo, "ymail.com": yahoo, "rocketmail.com": yahoo,
        "yandex.ru": yandex, "yandex.com": yandex, "ya.ru": yandex, "yandex.by": yandex, "yandex.kz": yandex,
        "fastmail.com": fastmail, "fastmail.fm": fastmail,
        "zoho.com": zoho, "zohomail.com": zoho,
    ]

    /// The provider for an address, or a guess at imap./smtp. on its domain.
    /// shortcut: no DNS (MX/SRV) or Mozilla ISPDB lookup yet, so Google
    /// Workspace and custom domains fall to the guess; add autoconfig later.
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
}

extension Provider {
    /// The biggest mail its outgoing server takes, as sent; nil when it isn't known (an own server).
    /// iCloud 20 MB, Gmail and Yahoo 25 MB, Outlook.com 20 MB, Yandex 30 MB, Fastmail 70 MB.
    public var maxMailBytes: Int? {
        ["icloud": 20, "gmail": 25, "outlook": 20, "yahoo": 25, "yandex": 30, "fastmail": 70][id].map { $0 * 1_000_000 }
    }

    /// A mail's size as sent: attachments grow by a third (base64, in lines of 76), plus the text and headers.
    public static func sentSize(attachments: Int, text: Int = 0) -> Int {
        let encoded = (attachments + 2) / 3 * 4
        return encoded + encoded / 76 * 2 + text + 4_000
    }
}
