//! A mailbox on the server, and what it's for (port of Folder.swift).

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    Inbox,
    Sent,
    Archive,
    Junk,
    Trash,
    Drafts,
}

impl Role {
    pub fn title(self) -> &'static str {
        match self {
            Role::Inbox => "Inbox",
            Role::Sent => "Sent",
            Role::Archive => "Archive",
            Role::Junk => "Junk",
            Role::Trash => "Trash",
            Role::Drafts => "Drafts",
        }
    }

    /// The Lucide icon, as the Mac's SF Symbol.
    pub fn icon(self) -> &'static str {
        match self {
            Role::Inbox => "inbox",
            Role::Sent => "send",
            Role::Archive => "archive",
            Role::Junk => "archive-x",
            Role::Trash => "trash",
            Role::Drafts => "file-text",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Folder {
    pub account: String,
    /// As the server names it (modified UTF-7); what commands use.
    pub name: String,
    /// The last part, decoded, for showing: "[Gmail]/Sent Mail" → "Sent Mail".
    pub display: String,
    pub role: Option<Role>,
}

impl Folder {
    pub fn new(account: &str, name: &str, delimiter: Option<&str>, attributes: &[&str]) -> Self {
        // INBOX is case-blind (RFC 3501); Exchange lists it as "Inbox", but its mail is kept as "INBOX".
        let name = if name.eq_ignore_ascii_case("INBOX") { "INBOX".to_string() } else { name.to_string() };
        let last = delimiter.and_then(|d| name.rsplit(d).next()).unwrap_or(&name);
        let lower: Vec<String> = attributes.iter().map(|a| a.to_lowercase()).collect();
        Folder {
            account: account.into(),
            display: modified_utf7_decode(last),
            role: role(&name, &lower),
            name,
        }
    }

    pub fn id(&self) -> String {
        format!("{}/{}", self.account, self.name)
    }
}

/// RFC 6154 attributes first; then the names providers actually use.
fn role(name: &str, attributes: &[String]) -> Option<Role> {
    if name.eq_ignore_ascii_case("INBOX") {
        return Some(Role::Inbox);
    }
    let marks = [("\\sent", Role::Sent), ("\\archive", Role::Archive), ("\\all", Role::Archive), ("\\junk", Role::Junk),
                 ("\\trash", Role::Trash), ("\\drafts", Role::Drafts)];
    if let Some((_, r)) = marks.iter().find(|(m, _)| attributes.iter().any(|a| a == m)) {
        return Some(*r);
    }
    let lower = modified_utf7_decode(name).to_lowercase();
    let names: [(Role, &[&str]); 5] = [
        (Role::Sent, &["sent messages", "sent", "sent items", "sent mail", "inbox.sent", "отправленные", "gesendet", "gesendete objekte"]),
        (Role::Archive, &["archive", "archives", "inbox.archive", "архив", "archiv"]),
        (Role::Junk, &["junk", "spam", "junk e-mail", "bulk mail", "inbox.junk", "спам", "spam-verdacht"]),
        (Role::Trash, &["trash", "deleted messages", "deleted items", "bin", "inbox.trash", "удаленные", "удалённые", "papierkorb"]),
        (Role::Drafts, &["drafts", "draft", "inbox.drafts", "черновики", "entwürfe"]),
    ];
    names.iter().find(|(_, c)| c.contains(&lower.as_str())).map(|(r, _)| *r)
}

/// IMAP's mailbox-name encoding (RFC 3501 §5.1.3): ASCII as is, anything else as "&" + base64 of
/// UTF-16 (with "," for "/") + "-", and "&-" for "&". What can't be decoded is kept as written.
pub fn modified_utf7_decode(s: &str) -> String {
    let mut out = String::new();
    let mut rest = s;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        let Some(dash) = after.find('-') else {
            out.push_str(&rest[amp..]);
            return out;
        };
        let chunk = &after[..dash];
        if chunk.is_empty() {
            out.push('&');
        } else if let Some(text) = decode_utf16_base64(chunk) {
            out.push_str(&text);
        } else {
            out.push_str(&rest[amp..amp + 1 + dash + 1]);
        }
        rest = &after[dash + 1..];
    }
    out + rest
}

fn decode_utf16_base64(chunk: &str) -> Option<String> {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+,";
    let mut bits: u32 = 0;
    let mut count = 0;
    let mut bytes = Vec::new();
    for c in chunk.bytes() {
        let v = ALPHABET.iter().position(|&a| a == c)? as u32;
        bits = (bits << 6) | v;
        count += 6;
        if count >= 8 {
            count -= 8;
            bytes.push((bits >> count) as u8);
            bits &= (1 << count) - 1;
        }
    }
    if bytes.len() % 2 != 0 {
        return None;
    }
    let units: Vec<u16> = bytes.chunks(2).map(|p| u16::from_be_bytes([p[0], p[1]])).collect();
    String::from_utf16(&units).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roles_from_attributes_then_names() {
        assert_eq!(Folder::new("a", "INBOX", Some("/"), &[]).role, Some(Role::Inbox));
        assert_eq!(Folder::new("a", "[Gmail]/Sent Mail", Some("/"), &["\\HasNoChildren", "\\Sent"]).role, Some(Role::Sent));
        assert_eq!(Folder::new("a", "[Gmail]/All Mail", Some("/"), &["\\All"]).role, Some(Role::Archive));
        assert_eq!(Folder::new("a", "Deleted Messages", Some("/"), &[]).role, Some(Role::Trash));
        assert_eq!(Folder::new("a", "Spam", Some("."), &[]).role, Some(Role::Junk));
        assert_eq!(Folder::new("a", "Receipts", Some("/"), &[]).role, None);
    }

    #[test]
    fn display_names_are_decoded() {
        let sent = Folder::new("a", "&BB4EQgQ,BEAEMAQyBDsENQQ9BD0ESwQ1-", Some("/"), &[]);
        assert_eq!(sent.display, "Отправленные");
        assert_eq!(sent.role, Some(Role::Sent));
        assert_eq!(Folder::new("a", "[Gmail]/Sent Mail", Some("/"), &[]).display, "Sent Mail");
        assert_eq!(modified_utf7_decode("Entw&APw-rfe"), "Entwürfe");
        assert_eq!(modified_utf7_decode("Tom &- Jerry"), "Tom & Jerry");
        assert_eq!(modified_utf7_decode("broken &abc"), "broken &abc");
    }

    #[test]
    fn inbox_is_one_name_whatever_the_case() {
        let f = Folder::new("a", "Inbox", Some("/"), &[]);
        assert!(f.role == Some(Role::Inbox) && f.name == "INBOX");
        assert_eq!(Folder::new("a", "Inbox/Receipts", Some("/"), &[]).name, "Inbox/Receipts");
    }
}
