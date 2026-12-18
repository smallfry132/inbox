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
    // shortcut: minimal Zoho preset so its sign-in has a provider; the full one lands with the Zoho preset branch.
    pub fn zoho() -> Self {
        known("zoho", "Zoho", "Z", "imap.zoho.com", "smtp.zoho.com", 465,
              "Zoho Mail › Settings › Security › App passwords. Turn on IMAP access first", Some("https://accounts.zoho.com/home#security/app_password"))
    }
    pub fn fastmail() -> Self {
        known("fastmail", "Fastmail", "F", "imap.fastmail.com", "smtp.fastmail.com", 465,
              "Settings › Privacy & Security › App passwords", Some("https://www.fastmail.help/hc/en-us/articles/360058752854"))
    }

    /// The provider for an address, or a guess at imap./smtp. on its domain.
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
            "zoho.com" | "zohomail.com" => Self::zoho(),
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
