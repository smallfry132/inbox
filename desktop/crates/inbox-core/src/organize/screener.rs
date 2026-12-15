//! Who gets into the inbox. A sender's first mail waits until you say Yes, Feed or No, once;
//! people you know never wait. Inbox's own: other mail apps still show these mails in the inbox.

use std::collections::{HashMap, HashSet};

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Verdict {
    Yes,
    Feed,
    No,
}

/// JSON as the Mac keeps it: `{"verdicts":{"a@b.de":"feed"},"vips":["…"],"since":<seconds since 2001>}`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Screener {
    /// Lowercased address → your answer.
    #[serde(default)]
    pub verdicts: HashMap<String, Verdict>,
    /// Always get through, and may notify when an account is set to VIPs.
    #[serde(default)]
    pub vips: HashSet<String>,
    /// Senders whose first mail came before this are known already, so
    /// switching the Screener on doesn't put the whole inbox in it.
    #[serde(with = "super::swift_date")]
    pub since: DateTime<Utc>,
}

impl Screener {
    pub fn new(since: DateTime<Utc>) -> Self {
        Screener { verdicts: HashMap::new(), vips: HashSet::new(), since }
    }

    /// None: waiting in the Screener. `known`: lowercased addresses you've written to and your own.
    /// `first_seen`: the sender's oldest mail kept.
    pub fn verdict(&self, email: &str, first_seen: Option<DateTime<Utc>>, known: &HashSet<String>) -> Option<Verdict> {
        let e = email.to_lowercase();
        if self.vips.contains(&e) {
            return Some(Verdict::Yes);
        }
        if let Some(v) = self.verdicts.get(&e) {
            return Some(*v);
        }
        if known.contains(&e) || e.is_empty() {
            return Some(Verdict::Yes);
        }
        if first_seen.is_some_and(|f| f < self.since) {
            return Some(Verdict::Yes);
        }
        None
    }

    pub fn is_vip(&self, email: &str) -> bool {
        self.vips.contains(&email.to_lowercase())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{Duration, TimeZone};

    // ScreenerTests.swift
    #[test]
    fn only_new_strangers_wait() {
        let start = Utc.timestamp_opt(1_800_000_000, 0).unwrap();
        let mut s = Screener::new(start);
        let (later, earlier) = (Some(start + Duration::seconds(60)), Some(start - Duration::seconds(60)));
        let none = HashSet::new();
        assert_eq!(s.verdict("new@x.com", later, &none), None); // waits
        assert_eq!(s.verdict("old@x.com", earlier, &none), Some(Verdict::Yes)); // wrote before
        assert_eq!(s.verdict("Friend@x.com", later, &HashSet::from(["friend@x.com".to_string()])), Some(Verdict::Yes));
        s.verdicts.insert("new@x.com".into(), Verdict::Feed);
        assert_eq!(s.verdict("NEW@x.com", later, &none), Some(Verdict::Feed));
        s.verdicts.insert("vip@x.com".into(), Verdict::No);
        s.vips.insert("vip@x.com".into());
        assert_eq!(s.verdict("vip@x.com", later, &none), Some(Verdict::Yes)); // VIP beats No
        assert!(s.is_vip("VIP@x.com"));
    }

    #[test]
    fn reads_the_macs_json() {
        let s: Screener = serde_json::from_str(r#"{"verdicts":{"a@b.de":"feed"},"vips":["v@b.de"],"since":821692800}"#).unwrap();
        assert_eq!(s.since, Utc.timestamp_opt(1_800_000_000, 0).unwrap());
        assert_eq!(s.verdicts["a@b.de"], Verdict::Feed);
        let back: Screener = serde_json::from_str(&serde_json::to_string(&s).unwrap()).unwrap();
        assert_eq!(back, s);
    }
}
