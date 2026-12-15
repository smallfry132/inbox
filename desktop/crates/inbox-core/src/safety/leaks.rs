//! Which of your addresses a mail came to, and who writes to each one: with Hide My Email, one
//! alias per site, so a stranger writing to the alias you gave one shop means that shop's list got out.
//! Also `SenderSite`: whose website icon may stand for a sender.

use chrono::{DateTime, Utc};

use crate::message::MessageSummary;

/// Hide My Email and Sign in with Apple hand out addresses at these.
pub(crate) const RELAY_DOMAINS: &[&str] = &["icloud.com", "me.com", "mac.com", "privaterelay.appleid.com"];

/// The part after the last "@" (Swift's `split(separator: "@").last`: empty pieces dropped).
fn domain_of(email: &str) -> &str {
    email.split('@').rfind(|s| !s.is_empty()).unwrap_or("")
}

pub fn is_relay(email: &str) -> bool {
    RELAY_DOMAINS.contains(&domain_of(email).to_lowercase().as_str())
}

/// The address it was sent to that's yours: an Apple relay address, else your own, else one at
/// your domain, else the only one in To.
pub fn received_at(m: &MessageSummary, me: &str) -> Option<String> {
    let to: Vec<String> = m.to.iter().map(|a| a.email.to_lowercase()).filter(|e| !e.is_empty()).collect();
    let me = me.to_lowercase();
    let my_domain = format!("@{}", domain_of(&me));
    if let Some(relay) = to.iter().find(|t| **t != me && is_relay(t)) {
        return Some(relay.clone());
    }
    if to.contains(&me) {
        return Some(me);
    }
    if let Some(mine) = to.iter().find(|t| t.ends_with(&my_domain)) {
        return Some(mine.clone());
    }
    (to.len() == 1).then(|| to[0].clone())
}

/// "news.shop.example.com" → "example.com": senders count by the site, not the server.
pub fn site(email: &str) -> String {
    let host = domain_of(email).to_lowercase();
    let labels: Vec<&str> = host.split('.').filter(|s| !s.is_empty()).collect();
    let n = labels.len();
    // shortcut: two labels, or three for "co.uk"-style endings; a public-suffix list would be exact.
    let short = n >= 2 && labels[n - 2].chars().count() <= 3 && labels[n - 1].chars().count() == 2;
    labels[n.saturating_sub(if short { 3 } else { 2 })..].join(".")
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SiteCount {
    pub site: String,
    pub count: usize,
    pub since: DateTime<Utc>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub address: String,
    pub count: usize,
    pub first_seen: DateTime<Utc>,
    /// The site that wrote first: who you probably gave the address to.
    pub first_site: String,
    /// Every site that wrote, with how many mails and since when, first first.
    pub sites: Vec<SiteCount>,
    pub relay: bool,
}

impl Report {
    pub fn id(&self) -> &str {
        &self.address
    }

    /// Sites other than the first: worth a look for a one-site alias.
    pub fn others(&self) -> usize {
        self.sites.len().saturating_sub(1)
    }
}

/// One report per address mail came to, aliases with strangers first. `me`: an account id → its address.
pub fn report(messages: &[MessageSummary], me: impl Fn(&str) -> Option<String>) -> Vec<Report> {
    let mut by: Vec<(String, Vec<&MessageSummary>)> = Vec::new();
    for m in messages {
        let Some(mine) = me(&m.account_id) else { continue };
        let Some(at) = received_at(m, &mine) else { continue };
        if m.from.email.to_lowercase() == mine.to_lowercase() {
            continue;
        }
        match by.iter_mut().find(|(a, _)| *a == at) {
            Some((_, list)) => list.push(m),
            None => by.push((at, vec![m])),
        }
    }
    let mut reports: Vec<Report> = by
        .into_iter()
        .map(|(address, mut mails)| {
            mails.sort_by_key(|m| m.date);
            // In date order, so first appearance is also the "since" order.
            let mut sites: Vec<SiteCount> = Vec::new();
            for m in &mails {
                let s = site(&m.from.email);
                match sites.iter_mut().find(|c| c.site == s) {
                    Some(c) => c.count += 1,
                    None => sites.push(SiteCount { site: s, count: 1, since: m.date }),
                }
            }
            Report {
                relay: is_relay(&address),
                count: mails.len(),
                first_seen: mails[0].date,
                first_site: sites[0].site.clone(),
                sites,
                address,
            }
        })
        .collect();
    reports.sort_by_key(|r| (if r.relay && r.others() > 0 { 0 } else { 1 }, std::cmp::Reverse(r.others()), std::cmp::Reverse(r.count)));
    reports
}

/// The sender a relay address spells, for its icon only (never for trust: anyone can write such
/// an address): noreply_at_ebay_de_x7k2p9@icloud.com is noreply@ebay.de. The random tail is cut
/// back to the last all-letter part, the domain's ending.
pub fn spelled_sender(email: &str) -> Option<String> {
    let lower = email.to_lowercase();
    let parts: Vec<&str> = lower.split('@').filter(|s| !s.is_empty()).collect();
    let [local, domain] = parts[..] else { return None };
    if !RELAY_DOMAINS.contains(&domain) {
        return None;
    }
    let (user, rest) = local.split_once("_at_")?;
    let mut labels: Vec<&str> = rest.split('_').filter(|s| !s.is_empty()).collect();
    while labels.last().is_some_and(|l| !(2..=6).contains(&l.chars().count()) || !l.chars().all(char::is_alphabetic)) {
        labels.pop();
    }
    (!user.is_empty() && labels.len() >= 2).then(|| format!("{user}@{}", labels.join(".")))
}

const PROVIDERS: &[&str] = &[
    "gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com", "appleid.com", "outlook.com", "hotmail.com",
    "live.com", "msn.com", "yahoo.com", "ymail.com", "aol.com", "yandex.ru", "yandex.com", "ya.ru", "mail.ru", "gmx.de", "gmx.net",
    "gmx.com", "web.de", "t-online.de", "proton.me", "protonmail.com", "pm.me", "fastmail.com", "zoho.com", "hey.com", "tutanota.com",
];

/// Whose website icon may stand for a sender: a company's own domain, never a mail provider's
/// (a Gmail address is a person, not Google).
pub fn sender_site(email: &str) -> Option<String> {
    let site = site(&spelled_sender(email).unwrap_or_else(|| email.to_string()));
    let provider = PROVIDERS.contains(&site.as_str()) || ["hotmail.", "yahoo.", "outlook."].iter().any(|p| site.starts_with(p));
    (site.contains('.') && !provider).then_some(site)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::message::Address;
    use chrono::TimeZone;

    fn mail(from: &str, to: &[&str], day: i64) -> MessageSummary {
        MessageSummary {
            account_id: "a".into(), mailbox: "INBOX".into(), uid: day as u32, from: Address::new("", from),
            to: to.iter().map(|t| Address::new("", *t)).collect(), subject: String::new(),
            date: Utc.timestamp_opt(day * 86_400, 0).unwrap(), seen: true, flagged: false, message_id: String::new(), in_reply_to: None,
            received: None,
        }
    }

    // LeaksTests.swift
    #[test]
    fn received_at_prefers_the_alias() {
        assert_eq!(received_at(&mail("x@shop.com", &["quick-fox-12@icloud.com"], 1), "me@example.org").as_deref(), Some("quick-fox-12@icloud.com"));
        assert_eq!(received_at(&mail("x@y.com", &["friend@gmail.com", "me@example.org"], 1), "ME@example.org").as_deref(), Some("me@example.org"));
        assert_eq!(received_at(&mail("x@y.com", &["friend@gmail.com", "other@gmail.com"], 1), "me@example.org"), None);
        assert_eq!(received_at(&mail("x@y.com", &["shop@example.org"], 1), "me@example.org").as_deref(), Some("shop@example.org"));
    }

    #[test]
    fn sites_group_servers() {
        assert_eq!(site("news@mail.shop.example.com"), "example.com");
        assert_eq!(site("a@mailer.shop.co.uk"), "shop.co.uk");
    }

    #[test]
    fn alias_written_to_by_a_stranger_comes_first() {
        let alias = "quick-fox-12@icloud.com";
        let all = [
            mail("orders@shop.com", &[alias], 1),
            mail("news@mail.shop.com", &[alias], 2),
            mail("win@prizes.biz", &[alias], 30),
            mail("hi@friend.org", &["me@icloud.com"], 3),
            mail("ho@friend.org", &["me@icloud.com"], 4),
            mail("me@icloud.com", &[alias], 5), // your own mail isn't a sender
        ];
        let r = report(&all, |_| Some("me@icloud.com".into()));
        let first = &r[0];
        assert_eq!(first.address, alias);
        assert_eq!(first.first_site, "shop.com");
        assert_eq!(first.others(), 1);
        assert_eq!(first.sites.iter().map(|s| s.site.as_str()).collect::<Vec<_>>(), ["shop.com", "prizes.biz"]);
        assert_eq!(first.sites.iter().map(|s| s.count).collect::<Vec<_>>(), [2, 1]);
        assert_eq!(first.count, 3);
    }

    // LeaksTests.swift: SenderSiteTests
    #[test]
    fn companies_yes_mail_providers_no() {
        assert_eq!(sender_site("noreply@github.com").as_deref(), Some("github.com"));
        assert_eq!(sender_site("news@mail.shop.co.uk").as_deref(), Some("shop.co.uk"));
        assert_eq!(sender_site("friend@gmail.com"), None);
        assert_eq!(sender_site("friend@hotmail.de"), None);
        assert_eq!(sender_site("alias@privaterelay.appleid.com"), None);
        assert_eq!(sender_site("broken"), None);
    }

    #[test]
    fn relay_addresses_spell_their_sender() {
        assert_eq!(spelled_sender("noreply_at_ebay_de_x7k2p9q4@icloud.com").as_deref(), Some("noreply@ebay.de"));
        assert_eq!(
            spelled_sender("info_at_jobagent_stepstone_de_5ldtvpd8ng_0@privaterelay.appleid.com").as_deref(),
            Some("info@jobagent.stepstone.de")
        );
        assert_eq!(sender_site("no-reply_at_revolut_com_ab12cd34@icloud.com").as_deref(), Some("revolut.com"));
        assert_eq!(sender_site("info_at_jobagent_stepstone_de_5ldtvpd8ng_0@privaterelay.appleid.com").as_deref(), Some("stepstone.de"));
        assert_eq!(spelled_sender("noreply@ebay.de"), None);
        assert_eq!(spelled_sender("friend@icloud.com"), None);
    }
}
