//! What Inbox shows and lets through during a Focus: Work, Personal, Sleep. Switched in Inbox or by
//! an inbox://focus/<id> link, which an automation can open when the system's Focus turns on.

use std::collections::HashSet;

use serde::{Deserialize, Serialize};

/// JSON as the Mac keeps it (UserDefaults "focusProfiles"): camelCase keys, "onlyVIPs" as written.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FocusProfile {
    pub id: String,
    pub name: String,
    /// Account ids shown; empty shows them all.
    #[serde(default)]
    pub accounts: HashSet<String>,
    /// Codes notify from every account, shown or not.
    #[serde(default = "yes")]
    pub codes_always: bool,
    /// Of other mail, only VIPs notify.
    #[serde(default, rename = "onlyVIPs")]
    pub only_vips: bool,
    /// No unread count in the badge.
    #[serde(default)]
    pub hide_badge: bool,
    /// Codes don't pop up on their own; notifications still carry them.
    #[serde(default)]
    pub dark_island: bool,
}

fn yes() -> bool {
    true
}

impl FocusProfile {
    pub fn new(id: impl Into<String>, name: impl Into<String>) -> Self {
        FocusProfile {
            id: id.into(), name: name.into(), accounts: HashSet::new(), codes_always: true, only_vips: false, hide_badge: false,
            dark_island: false,
        }
    }

    pub fn shows(&self, account: &str) -> bool {
        self.accounts.is_empty() || self.accounts.contains(account)
    }

    /// Whether a new mail may notify.
    pub fn notifies(&self, account: &str, is_vip: bool, is_code: bool) -> bool {
        if is_code {
            return self.codes_always || self.shows(account);
        }
        self.shows(account) && (!self.only_vips || is_vip)
    }

    pub fn defaults() -> Vec<FocusProfile> {
        let work = FocusProfile::new("work", "Work");
        let personal = FocusProfile { hide_badge: true, ..FocusProfile::new("personal", "Personal") };
        let sleep = FocusProfile { only_vips: true, dark_island: true, ..FocusProfile::new("sleep", "Sleep") };
        vec![work, personal, sleep]
    }

    /// inbox://focus/work → "work"; inbox://focus/off → "" (no Focus). None: not a Focus link.
    pub fn id_from_url(url: &str) -> Option<String> {
        let (scheme, rest) = url.split_once(':')?;
        let rest = rest.strip_prefix("//")?;
        if !scheme.eq_ignore_ascii_case("inbox") {
            return None;
        }
        let rest = &rest[..rest.find(['?', '#']).unwrap_or(rest.len())];
        let (host, path) = rest.split_once('/').unwrap_or((rest, ""));
        if !host.eq_ignore_ascii_case("focus") {
            return None;
        }
        let id = path.split('/').find(|p| !p.is_empty()).unwrap_or("off").to_lowercase();
        Some(if id == "off" { String::new() } else { id })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // FocusTests.swift
    #[test]
    fn work_shows_its_accounts_but_codes_come_through() {
        let mut work = FocusProfile::new("work", "Work");
        work.accounts = HashSet::from(["outlook".to_string()]);
        assert!(work.shows("outlook") && !work.shows("icloud"));
        assert!(!work.notifies("icloud", true, false));
        assert!(work.notifies("icloud", false, true));
        work.codes_always = false;
        assert!(!work.notifies("icloud", false, true));
    }

    #[test]
    fn sleep_lets_only_vips_and_codes_through() {
        let sleep = FocusProfile::defaults().into_iter().find(|p| p.id == "sleep").unwrap();
        assert!(sleep.shows("any"));
        assert!(!sleep.notifies("any", false, false));
        assert!(sleep.notifies("any", true, false));
        assert!(sleep.notifies("any", false, true));
        assert!(sleep.dark_island);
    }

    #[test]
    fn reads_focus_links() {
        assert_eq!(FocusProfile::id_from_url("inbox://focus/Work").as_deref(), Some("work"));
        assert_eq!(FocusProfile::id_from_url("inbox://focus/off").as_deref(), Some(""));
        assert_eq!(FocusProfile::id_from_url("inbox://focus").as_deref(), Some(""));
        assert_eq!(FocusProfile::id_from_url("mailto:a@b.de"), None);
    }

    #[test]
    fn json_keys_match_the_mac() {
        let json = serde_json::to_string(&FocusProfile::defaults()[2]).unwrap();
        assert!(json.contains(r#""onlyVIPs":true"#) && json.contains(r#""darkIsland":true"#) && json.contains(r#""codesAlways":true"#));
    }
}
