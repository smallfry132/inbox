//! Text inserted by typing ;; and its key, and whole mails to start from (port of Snippets.swift).

use chrono::{DateTime, Local, Utc};
use serde::{Deserialize, Serialize};

fn new_id() -> String {
    uuid::Uuid::new_v4().to_string().to_uppercase()
}

/// Text you insert by typing ;; and its key: ";;st" → the studio address.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Snippet {
    pub id: String,
    pub name: String,
    /// Without the ";;".
    pub key: String,
    pub text: String,
}

impl Snippet {
    pub fn new(name: impl Into<String>, key: impl Into<String>, text: impl Into<String>) -> Self {
        Snippet { id: new_id(), name: name.into(), key: key.into(), text: text.into() }
    }
}

/// A whole mail to start from: {name} and {date} are filled in, other {fields} stay for you to fill.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MailTemplate {
    pub id: String,
    pub name: String,
    pub subject: String,
    pub body: String,
}

impl MailTemplate {
    pub fn new(name: impl Into<String>, subject: impl Into<String>, body: impl Into<String>) -> Self {
        MailTemplate { id: new_id(), name: name.into(), subject: subject.into(), body: body.into() }
    }

    /// `first_name` of the first recipient, or empty (then "Hi {name}," becomes "Hi,").
    /// shortcut: the date as en_US's long style ("December 15, 2026"); follow the system locale when the app gets one.
    pub fn fill(text: &str, first_name: &str, date: DateTime<Utc>) -> String {
        let out = if first_name.is_empty() { text.replace(" {name}", "") } else { text.to_string() };
        out.replace("{name}", first_name).replace("{date}", &date.with_timezone(&Local).format("%B %-d, %Y").to_string())
    }
}

/// The word after ";;" being typed, and where ";;word" sits (character offsets).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SnippetToken {
    pub word: String,
    pub start: usize,
    pub length: usize,
}

/// After an edit from `old` to `new`: the word after ";;" right where the edit ended, and where
/// ";;word" sits in `new`. None when the edit wasn't typing one.
pub fn token(old: &str, new: &str) -> Option<SnippetToken> {
    let (a, b): (Vec<char>, Vec<char>) = (old.chars().collect(), new.chars().collect());
    if b.len() < a.len() {
        return None; // typing, not deleting
    }
    let mut prefix = 0;
    while prefix < a.len() && a[prefix] == b[prefix] {
        prefix += 1;
    }
    let mut suffix = 0;
    while suffix < a.len() - prefix && a[a.len() - 1 - suffix] == b[b.len() - 1 - suffix] {
        suffix += 1;
    }
    let end = b.len() - suffix;
    let mut i = end;
    while i > 0 && !b[i - 1].is_whitespace() && end - i <= 24 {
        if i >= 2 && b[i - 1] == ';' && b[i - 2] == ';' {
            let word: String = b[i..end].iter().collect();
            return if word.contains(';') { None } else { Some(SnippetToken { word, start: i - 2, length: end - i + 2 }) };
        }
        i -= 1;
    }
    None
}

/// Snippets whose key or name starts with what's typed; an exact key first.
pub fn matches(word: &str, snippets: &[Snippet]) -> Vec<Snippet> {
    let w = word.to_lowercase();
    let mut found: Vec<Snippet> =
        snippets.iter().filter(|s| s.key.to_lowercase().starts_with(&w) || s.name.to_lowercase().starts_with(&w)).cloned().collect();
    found.sort_by(|x, y| (x.key.to_lowercase() != w, &x.key).cmp(&(y.key.to_lowercase() != w, &y.key)));
    found
}
