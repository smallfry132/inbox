//! A mail as the list shows it (port of Message.swift).

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Address {
    pub name: String,
    pub email: String,
}

impl Address {
    pub fn new(name: impl Into<String>, email: impl Into<String>) -> Self {
        Self { name: name.into(), email: email.into() }
    }

    /// What the list shows: the name, else the address.
    pub fn display(&self) -> &str {
        if self.name.trim().is_empty() { &self.email } else { &self.name }
    }

    /// Up to two letters for the avatar: "Mara Lindqvist" → "ML", "github.com" → "G".
    pub fn initials(&self) -> String {
        let source = self.display();
        let words: Vec<&str> = source.split(|c: char| c.is_whitespace() || c == '.' || c == '@').filter(|w| !w.is_empty()).collect();
        let letters: String = match words.as_slice() {
            [] => String::new(),
            [one] => one.chars().take(1).collect(),
            [first, .., last] if !self.name.trim().is_empty() => {
                first.chars().take(1).chain(last.chars().take(1)).collect()
            }
            [first, ..] => first.chars().take(1).collect(),
        };
        letters.to_uppercase()
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MessageSummary {
    pub account_id: String,
    /// The server's name for the mailbox it's in.
    pub mailbox: String,
    pub uid: u32,
    pub from: Address,
    pub to: Vec<Address>,
    pub subject: String,
    pub date: DateTime<Utc>,
    pub seen: bool,
    pub flagged: bool,
    pub message_id: String,
    /// The Message-ID this answers, for conversations.
    pub in_reply_to: Option<String>,
    /// When the server got it (INTERNALDATE). `date` is what the sender wrote, which they can fake;
    /// the Screener and pruning go by this.
    #[serde(default)]
    pub received: Option<DateTime<Utc>>,
}

impl MessageSummary {
    /// Unique across accounts and mailboxes, as on the Mac: "account/mailbox/uid".
    pub fn id(&self) -> String {
        format!("{}/{}/{}", self.account_id, self.mailbox, self.uid)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn initials_from_name_or_address() {
        assert_eq!(Address::new("Mara Lindqvist", "mara@example.com").initials(), "ML");
        assert_eq!(Address::new("Jo", "jo@example.com").initials(), "J");
        assert_eq!(Address::new("", "github.com").initials(), "G");
        assert_eq!(Address::new("", "").initials(), "");
    }

    #[test]
    fn id_is_account_mailbox_uid() {
        let m = MessageSummary {
            account_id: "a1".into(), mailbox: "INBOX".into(), uid: 7, from: Address::new("", "x@y.z"), to: vec![],
            subject: String::new(), date: Utc::now(), seen: false, flagged: false, message_id: String::new(), in_reply_to: None, received: None,
        };
        assert_eq!(m.id(), "a1/INBOX/7");
    }
}
