//! "When the sender or subject contains …, do …": run on new inbox mail, first match only
//! (MailRule in Screener.swift; applied by MailStore.applyRules, described in SettingsView).

use serde::{Deserialize, Serialize};

use crate::message::MessageSummary;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RuleField {
    From,
    Subject,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RuleAction {
    Archive,
    /// Only when the mail is still unread.
    MarkRead,
    /// To `folder`, looked up by its shown name in the mail's account; no such folder: nothing happens.
    Move,
    /// The sender's Screener verdict becomes Feed.
    Feed,
}

/// JSON as the Mac keeps it (UserDefaults "rules", an array):
/// `{"id":"<UUID>","on":true,"field":"from","contains":"github","action":"move","folder":"Receipts"}`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MailRule {
    #[serde(default = "new_id")]
    pub id: String,
    #[serde(default = "yes")]
    pub on: bool,
    pub field: RuleField,
    pub contains: String,
    pub action: RuleAction,
    /// For `Move`: the folder's name as shown, looked up in each account.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<String>,
}

fn new_id() -> String {
    uuid::Uuid::new_v4().to_string().to_uppercase()
}

fn yes() -> bool {
    true
}

impl MailRule {
    pub fn new(field: RuleField, contains: impl Into<String>, action: RuleAction, folder: Option<String>) -> Self {
        MailRule { id: new_id(), on: true, field, contains: contains.into(), action, folder }
    }

    /// Case- and accent-blind "contains" on the sender (name and address) or the subject.
    pub fn matches(&self, m: &MessageSummary) -> bool {
        // Foundation's `.whitespaces`: spaces and tabs, not line breaks.
        let needle = self.contains.trim_matches(|c: char| c.is_whitespace() && !crate::mime::is_newline(c));
        if !self.on || needle.is_empty() {
            return false;
        }
        let haystack = match self.field {
            RuleField::From => format!("{} {}", m.from.name, m.from.email),
            RuleField::Subject => m.subject.clone(),
        };
        fold(&haystack).contains(&fold(needle))
    }

    /// The line Settings shows: "From “github”: archive".
    pub fn describe(&self) -> String {
        let when = match self.field {
            RuleField::From => format!("From \u{201C}{}\u{201D}", self.contains),
            RuleField::Subject => format!("Subject has \u{201C}{}\u{201D}", self.contains),
        };
        let then = match self.action {
            RuleAction::Archive => "archive".to_string(),
            RuleAction::MarkRead => "mark read".to_string(),
            RuleAction::Move => format!("move to {}", self.folder.as_deref().unwrap_or("")),
            RuleAction::Feed => "to the Feed".to_string(),
        };
        format!("{when}: {then}")
    }
}

/// The rule that decides a new inbox mail: the first one on that matches.
pub fn first_match<'a>(rules: &'a [MailRule], m: &MessageSummary) -> Option<&'a MailRule> {
    rules.iter().find(|r| r.matches(m))
}

/// Lowercased, accents off: "Ré" → "re".
// shortcut: Latin-1 and Latin Extended-A letters only (no Unicode decomposition crate); covers European mail.
fn fold(s: &str) -> String {
    const FROM: &str = "àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňŉòóôõöøōŏőŕŗřśŝşšţťŧùúûüũūŭůűųŵýÿŷźżž";
    const TO: &str = "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnnooooooooorrrsssstttuuuuuuuuuuwyyyzzz";
    s.to_lowercase().chars().map(|c| FROM.chars().position(|f| f == c).and_then(|i| TO.chars().nth(i)).unwrap_or(c)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::message::Address;
    use chrono::{TimeZone, Utc};

    // ScreenerTests.swift: rulesMatchSenderOrSubject
    #[test]
    fn rules_match_sender_or_subject() {
        let m = MessageSummary {
            account_id: "a".into(), mailbox: "INBOX".into(), uid: 1, from: Address::new("GitHub", "notifications@github.com"), to: vec![],
            subject: "Your Rechnung is ready".into(), date: Utc.timestamp_opt(1_800_000_000, 0).unwrap(), seen: false, flagged: false,
            message_id: String::new(), in_reply_to: None, received: None,
        };
        assert!(MailRule::new(RuleField::From, "github.com", RuleAction::Archive, None).matches(&m));
        assert!(MailRule::new(RuleField::Subject, "rechnung", RuleAction::Move, Some("Receipts".into())).matches(&m));
        assert!(!MailRule::new(RuleField::Subject, "github", RuleAction::Archive, None).matches(&m));
        let mut off = MailRule::new(RuleField::From, "github", RuleAction::Archive, None);
        off.on = false;
        assert!(!off.matches(&m));
        assert!(!MailRule::new(RuleField::From, "  ", RuleAction::Archive, None).matches(&m));

        // Beyond the Swift tests: accents, first match, the Mac's JSON.
        assert!(MailRule::new(RuleField::Subject, "RÉCHNUNG", RuleAction::Archive, None).matches(&m));
        assert_eq!(fold("ÀţùŵŽ"), "atuwz");
        let rules = [off, MailRule::new(RuleField::From, "GitHub", RuleAction::Feed, None)];
        assert_eq!(first_match(&rules, &m).map(|r| r.action), Some(RuleAction::Feed));
        let r: MailRule = serde_json::from_str(
            r#"{"id":"4F3C2E1A-0000-4000-8000-000000000000","on":true,"field":"subject","contains":"x","action":"markRead"}"#,
        )
        .unwrap();
        assert_eq!((r.field, r.action, r.folder.as_deref()), (RuleField::Subject, RuleAction::MarkRead, None));
        assert_eq!(r.describe(), "Subject has \u{201C}x\u{201D}: mark read");
        assert!(!serde_json::to_string(&r).unwrap().contains("folder"));
    }
}
