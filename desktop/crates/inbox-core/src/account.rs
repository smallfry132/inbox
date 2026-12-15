//! An account as Inbox keeps it (port of Account.swift): never the password, which lives in the
//! keyring under the same id. Saved as the Mac app's JSON, so the same file reads on both.

use serde::{Deserialize, Serialize};

use crate::Provider;

/// How the connection is encrypted. There is deliberately no plain-text option: an app password
/// must never cross the network readable.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ConnectionSecurity {
    /// TLS from the first byte, usually port 993.
    #[default]
    Tls,
    /// A plain connection upgraded with STARTTLS before LOGIN, usually 143.
    Starttls,
}

impl ConnectionSecurity {
    pub fn default_port(self) -> u16 {
        if self == ConnectionSecurity::Tls { 993 } else { 143 }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", from = "Saved")]
pub struct Account {
    pub email: String,
    #[serde(rename = "providerID")]
    pub provider_id: String,
    pub imap_host: String,
    pub imap_port: u16,
    pub smtp_host: String,
    pub smtp_port: u16,
    /// What the server wants at LOGIN: the address for the big providers, often a bare user name
    /// on a self-hosted server.
    pub username: String,
    pub security: ConnectionSecurity,
    /// Signed in with a provider's own sign-in (OAuth id): the keyring holds a refresh token, not a password.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub oauth: Option<String>,
}

impl Account {
    /// Told apart at a glance: blue, orange, green, purple, pink, teal, red, indigo, by the order added.
    pub const PALETTE: [u32; 8] = [0x3B82F6, 0xF59E0B, 0x10B981, 0xA855F7, 0xEC4899, 0x14B8A6, 0xEF4444, 0x6366F1];

    /// The provider's servers over TLS; `username` empty (or blank) means the address.
    /// Other servers, ports or a sign-in: set the fields.
    pub fn new(email: &str, provider: &Provider, username: &str) -> Self {
        let email = email.to_lowercase();
        let user = username.trim();
        Account {
            username: if user.is_empty() { email.clone() } else { user.into() },
            email,
            provider_id: provider.id.clone(),
            imap_host: provider.imap_host.clone(),
            imap_port: provider.imap_port,
            smtp_host: provider.smtp_host.clone(),
            smtp_port: provider.smtp_port,
            security: ConnectionSecurity::Tls,
            oauth: None,
        }
    }

    pub fn id(&self) -> &str {
        &self.email
    }

    /// 465 is TLS from the first byte; 587 and the rest upgrade with STARTTLS.
    pub fn smtp_security(&self) -> ConnectionSecurity {
        if self.smtp_port == 465 { ConnectionSecurity::Tls } else { ConnectionSecurity::Starttls }
    }

    /// Gmail and Outlook file what's sent through SMTP in Sent themselves; the others don't, so
    /// Inbox appends a copy.
    pub fn server_keeps_sent_copy(&self) -> bool {
        matches!(self.provider_id.as_str(), "gmail" | "outlook")
    }

    /// Its provider; a "custom" one (or an id this build doesn't know) is guessed from the address.
    pub fn provider(&self) -> Option<Provider> {
        [Provider::icloud(), Provider::gmail(), Provider::outlook(), Provider::yahoo(), Provider::yandex(), Provider::fastmail()]
            .into_iter()
            .find(|p| p.id == self.provider_id)
            .or_else(|| Provider::detect(&self.email))
    }
}

/// What's on disk: accounts saved by 0.1.0 have no username or security (they were the address
/// and TLS), and a test build saved `"oauth": true` before it named the provider.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Saved {
    email: String,
    #[serde(rename = "providerID")]
    provider_id: String,
    imap_host: String,
    imap_port: u16,
    smtp_host: String,
    smtp_port: u16,
    username: Option<String>,
    security: Option<ConnectionSecurity>,
    #[serde(default)]
    oauth: Option<LegacyOAuth>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum LegacyOAuth {
    Name(String),
    Flag(bool),
    /// Anything else: never lose the account over it.
    Other(serde::de::IgnoredAny),
}

impl From<Saved> for Account {
    fn from(s: Saved) -> Self {
        Account {
            username: s.username.unwrap_or_else(|| s.email.clone()),
            security: s.security.unwrap_or_default(),
            oauth: match s.oauth {
                Some(LegacyOAuth::Name(name)) => Some(name),
                Some(LegacyOAuth::Flag(true)) => Some("microsoft".into()),
                _ => None,
            },
            email: s.email,
            provider_id: s.provider_id,
            imap_host: s.imap_host,
            imap_port: s.imap_port,
            smtp_host: s.smtp_host,
            smtp_port: s.smtp_port,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn decode(json: &str) -> Account {
        serde_json::from_str(json).unwrap()
    }

    #[test]
    fn accounts_from_0_1_0_are_the_address_over_tls() {
        let a = decode(r#"{"email":"me@icloud.com","providerID":"icloud","imapHost":"imap.mail.me.com","imapPort":993,"smtpHost":"smtp.mail.me.com","smtpPort":587}"#);
        assert_eq!(a.username, "me@icloud.com");
        assert_eq!(a.security, ConnectionSecurity::Tls);
        assert_eq!(a.oauth, None);
        assert_eq!(a.provider(), Some(Provider::icloud()));
    }

    #[test]
    fn self_hosted_settings_round_trip() {
        let mut a = Account::new("Q@Studio.de", &Provider::detect("q@studio.de").unwrap(), " q ");
        a.imap_host = "mail.studio.de".into();
        a.imap_port = 143;
        a.security = ConnectionSecurity::Starttls;
        let json = serde_json::to_string(&a).unwrap();
        assert!(json.contains(r#""providerID":"custom""#) && json.contains(r#""security":"starttls""#) && !json.contains("oauth"));
        let b = decode(&json);
        assert_eq!(b, a);
        assert_eq!((b.email.as_str(), b.username.as_str(), b.imap_host.as_str()), ("q@studio.de", "q", "mail.studio.de"));
        assert_eq!(b.provider().unwrap().id, "custom");
    }

    #[test]
    fn empty_username_means_address() {
        let a = Account::new("q@studio.de", &Provider::detect("q@studio.de").unwrap(), "");
        assert_eq!(a.username, "q@studio.de");
    }

    #[test]
    fn a_test_builds_oauth_true_is_microsoft_and_nonsense_is_dropped() {
        let list: Vec<Account> = serde_json::from_str(concat!(
            r#"[{"email":"me@outlook.com","providerID":"outlook","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":587,"oauth":true},"#,
            r#"{"email":"a@b.de","providerID":"custom","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":465,"oauth":7},"#,
            r#"{"email":"c@b.de","providerID":"custom","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":465,"oauth":"microsoft"}]"#
        ))
        .unwrap();
        assert_eq!(list.iter().map(|a| a.oauth.as_deref()).collect::<Vec<_>>(), [Some("microsoft"), None, Some("microsoft")]);
    }

    #[test]
    fn sending_security_follows_the_port() {
        let gmail = Account::new("me@gmail.com", &Provider::gmail(), "");
        assert_eq!(gmail.smtp_security(), ConnectionSecurity::Tls);
        assert!(gmail.server_keeps_sent_copy());
        let icloud = Account::new("me@icloud.com", &Provider::icloud(), "");
        assert_eq!(icloud.smtp_security(), ConnectionSecurity::Starttls);
        assert!(!icloud.server_keeps_sent_copy());
    }
}
