//! Who to suggest while typing To, Cc or Bcc, and addresses nobody reads (port of Recipients.swift).

use std::collections::{HashMap, HashSet};

use chrono::{DateTime, Utc};

use crate::message::{Address, MessageSummary};

/// Everyone in your mail, best first: people you've written to count most, then people who wrote
/// to you; recent mail counts more. Your own addresses (lowercased) and no-reply senders are left out.
pub fn ranked(sent: &[MessageSummary], received: &[MessageSummary], own: &HashSet<String>, now: DateTime<Utc>) -> Vec<Address> {
    let mut best: HashMap<String, (Address, f64)> = HashMap::new();
    let mut add = |a: &Address, weight: f64, date: DateTime<Utc>| {
        let key = a.email.to_lowercase();
        if key.is_empty() || own.contains(&key) || is_no_reply(&key) {
            return;
        }
        // Halves every 90 days: someone from last week beats someone from three years ago.
        let age = ((now - date).num_milliseconds() as f64 / 1000.0).max(0.0);
        let recency = 0.5_f64.powf(age / (90.0 * 86_400.0));
        let entry = best.entry(key).or_insert_with(|| (Address::new(a.name.clone(), a.email.clone()), 0.0));
        if entry.0.name.is_empty() {
            entry.0.name = a.name.clone();
        }
        entry.0.email = a.email.clone();
        entry.1 += weight * (0.2 + recency);
    };
    for m in sent {
        for a in &m.to {
            add(a, 5.0, m.date);
        }
    }
    for m in received {
        add(&m.from, 1.0, m.date);
    }
    let mut all: Vec<(Address, f64)> = best.into_values().collect();
    all.sort_by(|a, b| b.1.total_cmp(&a.1));
    all.into_iter().map(|(a, _)| a).collect()
}

/// People whose name (any word) or address starts with what's typed, not already in the field
/// (`excluding`: lowercased addresses). The Mac's limit is 6.
pub fn matches(typed: &str, people: &[Address], excluding: &HashSet<String>, limit: usize) -> Vec<Address> {
    let t = typed.trim_matches([' ', '\t']).to_lowercase();
    if t.is_empty() {
        return vec![];
    }
    people
        .iter()
        .filter(|p| {
            let email = p.email.to_lowercase();
            if excluding.contains(&email) {
                return false;
            }
            let name = p.name.to_lowercase();
            email.starts_with(&t) || name.starts_with(&t) || name.split(' ').any(|w| !w.is_empty() && w.starts_with(&t))
        })
        .take(limit)
        .cloned()
        .collect()
}

/// The part of a To field being typed: after the last , or ; (outside quotes), and the byte offset it starts at.
pub fn typing(field: &str) -> (String, usize) {
    let (mut quoted, mut start) = (false, 0);
    for (i, c) in field.char_indices() {
        if c == '"' {
            quoted = !quoted;
        }
        if !quoted && (c == ',' || c == ';') {
            start = i + 1;
        }
    }
    (field[start..].trim_matches([' ', '\t']).to_string(), start)
}

/// The field with what's being typed replaced by the chosen person, ready for the next.
pub fn complete(field: &str, person: &str) -> String {
    let prefix = field[..typing(field).1].trim_matches([' ', '\t']);
    format!("{}{person}, ", if prefix.is_empty() { String::new() } else { format!("{prefix} ") })
}

/// An address that doesn't read what it gets: no-reply, do-not-reply, bounces.
/// Hide My Email relays keep the original in front of "_at_".
pub fn is_no_reply(email: &str) -> bool {
    let lower = email.to_lowercase();
    let local = lower.split('@').find(|s| !s.is_empty()).unwrap_or("");
    let original = local.split("_at_").next().unwrap_or(local);
    let squashed: String = original.chars().filter(|c| !matches!(c, '-' | '_' | '.')).collect();
    ["noreply", "donotreply", "donotrespond", "noresponse", "mailerdaemon", "postmaster"].iter().any(|w| squashed.contains(w))
        || original.starts_with("bounce")
}
