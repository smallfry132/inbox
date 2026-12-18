//! Mail providers Inbox knows the servers of (port of Provider.swift).

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Provider {
    pub id: String,
    pub name: String,
    /// The letter mark shown in the sidebar and on list rows.
    pub mark: String,
    pub imap_host: String,
    pub imap_port: u16,
    pub smtp_host: String,
    pub smtp_port: u16,
    /// Where the person makes an app password, in a sentence.
    pub app_password_help: String,
    /// The page where it's made. None for own servers.
    pub app_password_url: Option<String>,
}

fn known(id: &str, name: &str, mark: &str, imap: &str, smtp: &str, smtp_port: u16, help: &str, url: Option<&str>) -> Provider {
    Provider {
        id: id.into(), name: name.into(), mark: mark.into(),
        imap_host: imap.into(), imap_port: 993, smtp_host: smtp.into(), smtp_port,
        app_password_help: help.into(), app_password_url: url.map(Into::into),
    }
}

impl Provider {
    pub fn icloud() -> Self {
        known("icloud", "iCloud", "i", "imap.mail.me.com", "smtp.mail.me.com", 587,
              "account.apple.com › Sign-In and Security › App-Specific Passwords", Some("https://account.apple.com/account/manage/section/security"))
    }
    pub fn gmail() -> Self {
        known("gmail", "Gmail", "G", "imap.gmail.com", "smtp.gmail.com", 465,
              "myaccount.google.com › Security › App passwords (needs 2-Step Verification)", Some("https://myaccount.google.com/apppasswords"))
    }
    /// Signs in with Microsoft (OAuth), not a password.
    pub fn outlook() -> Self {
        known("outlook", "Outlook", "O", "outlook.office365.com", "smtp-mail.outlook.com", 587,
              "Sign in with Microsoft: Outlook.com, Hotmail and Live take no passwords from mail apps.", None)
    }
    pub fn yahoo() -> Self {
        known("yahoo", "Yahoo", "Y!", "imap.mail.yahoo.com", "smtp.mail.yahoo.com", 465,
              "Yahoo account › Security › External connections › Create app password. Turn on two-step verification first.", Some("https://login.yahoo.com/account/security"))
    }
    pub fn yandex() -> Self {
        known("yandex", "Yandex", "Я", "imap.yandex.com", "smtp.yandex.com", 465,
              "id.yandex.ru › Security › App passwords. Turn on IMAP in Yandex Mail settings first", Some("https://id.yandex.ru/security/app-passwords"))
    }
    pub fn fastmail() -> Self {
        known("fastmail", "Fastmail", "F", "imap.fastmail.com", "smtp.fastmail.com", 465,
              "Settings › Privacy & Security › App passwords", Some("https://www.fastmail.help/hc/en-us/articles/360058752854"))
    }

    // Servers below from the Mozilla ISPDB (autoconfig.thunderbird.net) and each provider's help pages.
    pub fn gmx() -> Self {
        known("gmx", "GMX", "GMX", "imap.gmx.net", "mail.gmx.net", 465,
              "Turn on IMAP first: GMX › E-Mail settings › POP3/IMAP › Allow POP3 and IMAP access. With two-factor authentication on, use an application-specific password.", Some("https://hilfe.gmx.net/pop-imap/einschalten.html"))
    }
    /// GMX outside Germany, Austria and Switzerland has its own servers.
    fn gmx_com() -> Self {
        known("gmx", "GMX", "GMX", "imap.gmx.com", "mail.gmx.com", 465,
              "Turn on IMAP first: GMX › Email › Settings › POP3 & IMAP › Enable access via POP3 and IMAP. With two-factor authentication on, use an application-specific password.", Some("https://support.gmx.com/pop-imap/toggle.html"))
    }
    pub fn webde() -> Self {
        known("webde", "WEB.DE", "W", "imap.web.de", "smtp.web.de", 465,
              "Turn on IMAP first: WEB.DE › E-Mail settings › POP3/IMAP › Allow POP3 and IMAP access. With two-factor authentication on, use an application-specific password.", Some("https://hilfe.web.de/pop-imap/einschalten.html"))
    }
    pub fn tonline() -> Self {
        known("tonline", "T-Online", "T", "secureimap.t-online.de", "securesmtp.t-online.de", 465,
              "Use your E-Mail-Passwort, set in the Telekom customer centre: the password for the website and webmail doesn't work in mail apps.", Some("https://www.telekom.de/hilfe/apps-dienste/e-mail/programme/passwort-verwalten"))
    }
    /// Own domains hosted at IONOS, found by their MX; the servers follow the country (imap.ionos.de, .com, .co.uk, …).
    pub fn ionos() -> Self {
        known("ionos", "IONOS", "I", "imap.ionos.de", "smtp.ionos.de", 465,
              "Your mailbox password, as set in the IONOS control panel.", Some("https://www.ionos.de/hilfe/e-mail/allgemeine-themen/serverinformationen-fuer-imap-pop3-und-smtp/"))
    }
    pub fn posteo() -> Self {
        known("posteo", "Posteo", "P", "posteo.de", "posteo.de", 465,
              "Your Posteo password: Posteo has no app passwords.", Some("https://posteo.de/en/help"))
    }
    pub fn mailbox_org() -> Self {
        known("mailboxorg", "mailbox.org", "m", "imap.mailbox.org", "smtp.mailbox.org", 465,
              "Your mailbox.org password; with two-factor authentication on, an app password: All settings › Security › Email app-passwords.", Some("https://kb.mailbox.org/en/private/security-and-privacy/application-passwords-for-external-programs/"))
    }
    pub fn aol() -> Self {
        known("aol", "AOL", "A", "imap.aol.com", "smtp.aol.com", 465,
              "AOL account › Account Security › Generate app password.", Some("https://login.aol.com/account/security"))
    }
    /// zoho.com personal mail; zoho.eu and own domains (paid plans: imappro.) are the same on other servers.
    pub fn zoho() -> Self {
        known("zoho", "Zoho", "Z", "imap.zoho.com", "smtp.zoho.com", 465,
              "Turn on IMAP first: Zoho Mail › Settings › Mail Accounts › IMAP Access. With two-factor authentication on, use an app-specific password.", Some("https://www.zoho.com/mail/help/imap-access.html"))
    }

    /// Every provider by name, as an account's providerID finds it again.
    pub fn all() -> Vec<Self> {
        vec![Self::icloud(), Self::gmail(), Self::outlook(), Self::yahoo(), Self::yandex(), Self::fastmail(), Self::gmx(), Self::webde(),
             Self::tonline(), Self::ionos(), Self::posteo(), Self::mailbox_org(), Self::aol(), Self::zoho()]
    }

    /// The same provider on other servers (a region).
    fn on(mut self, imap: &str, smtp: &str) -> Self {
        self.imap_host = imap.into();
        self.smtp_host = smtp.into();
        self
    }

    /// The provider an own domain's mail servers (MX) give away, None when none is known.
    /// Microsoft 365 isn't here: `OAuth::for_mx` signs it in, and goes first.
    pub fn for_mx(hosts: &[String]) -> Option<Self> {
        for host in hosts {
            let host = host.to_lowercase();
            let host = host.trim_matches('.');
            let on = |d: &str| host == d || host.ends_with(&format!(".{d}"));
            // "mx.zoho.eu" → "eu" for "zoho", if it's one of `regions`.
            let region = |brand: &str, regions: &[&'static str]| regions.iter().copied().find(|r| on(&format!("{brand}.{r}")));
            if on("google.com") || on("googlemail.com") {
                return Some(Provider { name: "Google Workspace".into(), ..Self::gmail() });
            }
            if on("mail.icloud.com") {
                return Some(Provider { app_password_help: "Sign in with your iCloud Mail address (…@icloud.com) as the user name, not this one. App-specific passwords: account.apple.com › Sign-In and Security.".into(), ..Self::icloud() });
            }
            if on("messagingengine.com") { return Some(Self::fastmail()); }
            if on("yandex.net") || on("yandex.ru") { return Some(Self::yandex()); }
            if on("mailbox.org") { return Some(Self::mailbox_org()); }
            if on("posteo.de") { return Some(Self::posteo()); }
            if on("kundenserver.de") { return Some(Self::ionos()); }
            if let Some(r) = region("ionos", &["de", "com", "co.uk", "fr", "es", "it", "mx"]) {
                return Some(Self::ionos().on(&format!("imap.ionos.{r}"), &format!("smtp.ionos.{r}")));
            }
            // IMAP on an own domain takes a paid plan, whose servers are imappro./smtppro.
            if let Some(r) = region("zoho", &["com.au", "com", "eu", "in", "jp"]) {
                return Some(Self::zoho().on(&format!("imappro.zoho.{r}"), &format!("smtppro.zoho.{r}")));
            }
        }
        None
    }

    /// The provider for an address, or a guess at imap./smtp. on its domain
    /// (which `for_mx` may then swap for the provider hosting that domain).
    pub fn detect(address: &str) -> Option<Self> {
        let lower = address.trim().to_lowercase();
        let (user, domain) = lower.split_once('@')?;
        if user.is_empty() || domain.contains('@') || !domain.contains('.') {
            return None;
        }
        Some(match domain {
            "icloud.com" | "me.com" | "mac.com" => Self::icloud(),
            "gmail.com" | "googlemail.com" => Self::gmail(),
            "outlook.com" | "hotmail.com" | "live.com" | "msn.com" => Self::outlook(),
            "yahoo.com" | "ymail.com" | "rocketmail.com" => Self::yahoo(),
            "yandex.ru" | "yandex.com" | "ya.ru" | "yandex.by" | "yandex.kz" => Self::yandex(),
            "fastmail.com" | "fastmail.fm" => Self::fastmail(),
            "gmx.de" | "gmx.net" | "gmx.at" | "gmx.ch" => Self::gmx(),
            "gmx.com" => Self::gmx_com(),
            "web.de" => Self::webde(),
            "t-online.de" | "magenta.de" => Self::tonline(),
            "posteo.de" | "posteo.net" => Self::posteo(),
            "mailbox.org" => Self::mailbox_org(),
            "aol.com" | "aol.de" => Self::aol(),
            "zoho.com" | "zohomail.com" => Self::zoho(),
            "zoho.eu" => Self::zoho().on("imap.zoho.eu", "smtp.zoho.eu"),
            d if d.starts_with("yahoo.") => Self::yahoo(),
            d => Provider {
                id: "custom".into(), name: d.into(), mark: d.chars().take(1).collect::<String>().to_uppercase(),
                imap_host: format!("imap.{d}"), imap_port: 993, smtp_host: format!("smtp.{d}"), smtp_port: 465,
                app_password_help: "Your provider's security settings".into(), app_password_url: None,
            },
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_known_providers() {
        assert_eq!(Provider::detect("me@icloud.com"), Some(Provider::icloud()));
        assert_eq!(Provider::detect("Someone@GMAIL.com"), Some(Provider::gmail()));
        assert_eq!(Provider::detect("x@hotmail.com"), Some(Provider::outlook()));
        assert_eq!(Provider::detect("x@yahoo.co.uk"), Some(Provider::yahoo()));
        assert_eq!(Provider::detect("x@ya.ru"), Some(Provider::yandex()));
        assert_eq!(Provider::detect("x@gmx.at"), Some(Provider::gmx()));
        assert_eq!(Provider::detect("x@gmx.com").unwrap().imap_host, "imap.gmx.com");
        assert_eq!(Provider::detect("x@web.de"), Some(Provider::webde()));
        assert_eq!(Provider::detect("x@magenta.de"), Some(Provider::tonline()));
        assert_eq!(Provider::detect("x@posteo.net"), Some(Provider::posteo()));
        assert_eq!(Provider::detect("x@mailbox.org"), Some(Provider::mailbox_org()));
        assert_eq!(Provider::detect("x@aol.de"), Some(Provider::aol()));
        assert_eq!(Provider::detect("x@zohomail.com"), Some(Provider::zoho()));
        let eu = Provider::detect("x@zoho.eu").unwrap();
        assert_eq!((eu.id.as_str(), eu.smtp_host.as_str()), ("zoho", "smtp.zoho.eu"));
        for p in Provider::all().into_iter().filter(|p| p.id != "outlook") {
            assert!(p.app_password_url.is_some_and(|u| u.starts_with("https://")), "{}", p.name);
        }
    }

    /// Made-up hosts in the shapes each provider's MX takes.
    #[test]
    fn finds_the_provider_behind_an_own_domain() {
        let mx = |h: &str| Provider::for_mx(&[h.to_string()]);
        assert_eq!(mx("alt1.aspmx.l.google.com").unwrap().name, "Google Workspace");
        assert_eq!(mx("smtp.google.com.").unwrap().id, "gmail");
        assert_eq!(mx("mx02.mail.icloud.com").unwrap().id, "icloud");
        assert_eq!(mx("in9-smtp.messagingengine.com"), Some(Provider::fastmail()));
        assert_eq!(mx("mx.yandex.net"), Some(Provider::yandex()));
        assert_eq!(mx("mxext7.mailbox.org"), Some(Provider::mailbox_org()));
        assert_eq!(mx("mx9.posteo.de"), Some(Provider::posteo()));
        assert_eq!(mx("mx01.kundenserver.de"), Some(Provider::ionos()));
        assert_eq!(mx("mx00.ionos.co.uk").unwrap().imap_host, "imap.ionos.co.uk");
        assert_eq!(mx("MX.ZOHO.EU").unwrap().imap_host, "imappro.zoho.eu");
        assert_eq!(mx("mx2.zoho.com.au").unwrap().smtp_host, "smtppro.zoho.com.au");
        assert_eq!(mx("mx.zoho.com").unwrap().id, "zoho");
        // Look-alikes and everything else stay with the guess; Microsoft 365 is OAuth's.
        assert_eq!(Provider::for_mx(&["mx.notgoogle.com".into(), "zoho.example.org".into(), "contoso.mail.protection.outlook.com".into()]), None);
        assert_eq!(Provider::for_mx(&[]), None);
    }

    #[test]
    fn guesses_own_domains_and_refuses_nonsense() {
        let p = Provider::detect("q@studio.de").unwrap();
        assert_eq!((p.id.as_str(), p.imap_host.as_str(), p.smtp_host.as_str(), p.mark.as_str()), ("custom", "imap.studio.de", "smtp.studio.de", "S"));
        assert_eq!(p.app_password_url, None);
        assert_eq!(Provider::detect("nope"), None);
        assert_eq!(Provider::detect("a@localhost"), None);
    }
}
