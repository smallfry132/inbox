//! What the receiving provider found when it checked the sender: DKIM, SPF and DMARC, from the
//! Authentication-Results header (RFC 8601). Port of MailAuth (Reading.swift).

use super::{header_split, re, unfolded_header_lines};
use fancy_regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Verdict {
    /// DMARC passed, or DKIM and SPF both did.
    Verified,
    /// DMARC failed, or nothing vouches for the sender.
    Suspicious,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AuthResult {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub verdict: Option<Verdict>,
    /// For the amber badge: what didn't pass, in words.
    #[serde(default)]
    pub reasons: Vec<String>,
    /// iCloud's Hide My Email (or Sign in with Apple) relayed it: the real sender behind the relay
    /// address in From, when the provider vouched for it. Replies still go to the relay address.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub relayed_from: Option<String>,
}

/// The receiving provider's own results count, nothing below them: it adds its headers on top,
/// anything further down could have been written by the sender. Some write one header per
/// check (iCloud: bimi, arc, dmarc, dkim, spf), so the run of headers at the top from the same
/// provider is read together, the first result of each kind winning.
pub fn check(raw: &[u8]) -> AuthResult {
    let all = headers(raw, "authentication-results");
    let Some(top) = all.first() else { return AuthResult::default() };
    let provider = site(&authserv(top));
    let mut found: HashMap<String, String> = HashMap::new();
    let mut dmarc_from: Option<String> = None;
    for header in all.iter().take_while(|h| site(&authserv(h)) == provider) {
        for clause in header.split(';').filter(|s| !s.is_empty()).skip(1) {
            let words: Vec<&str> = clause.split([' ', '\t']).filter(|s| !s.is_empty()).collect();
            let Some((method, result)) = words.first().and_then(|w| w.split_once('=')) else { continue };
            let method = method.to_lowercase();
            if !["dkim", "spf", "dmarc"].contains(&method.as_str()) || found.contains_key(&method) {
                continue;
            }
            if method == "dmarc" {
                dmarc_from = words.iter().find(|w| w.to_lowercase().starts_with("header.from=")).map(|w| w.chars().skip(12).collect::<String>().to_lowercase());
            }
            found.insert(method, result.to_lowercase());
        }
    }
    let (dkim, spf, dmarc) = (found.get("dkim").map(String::as_str), found.get("spf").map(String::as_str), found.get("dmarc").map(String::as_str));
    // Hide My Email: iCloud checked the real sender before putting its relay address in From.
    if provider == "icloud.com"
        && let Some(real) = hide_my_email_sender(raw)
        && dmarc == Some("pass")
        && dmarc_from.as_deref() == real.rsplit('@').next()
    {
        return AuthResult { verdict: Some(Verdict::Verified), reasons: vec![], relayed_from: Some(real) };
    }
    // Sign in with Apple's Hide My Email: really from Apple's relay (DMARC for its domain), which
    // only passes on mail from senders the app registered with Apple; the sender is in the address.
    if dmarc == Some("pass")
        && dmarc_from.as_deref() == Some(APPLE_RELAY)
        && let Some(real) = apple_relay_sender(raw)
    {
        return AuthResult { verdict: Some(Verdict::Verified), reasons: vec![], relayed_from: Some(real) };
    }
    let mut reasons = Vec::new();
    if let Some(d) = dmarc.filter(|&d| d != "pass") {
        reasons.push(format!("The sender's domain policy (DMARC) says {d}."));
    }
    if let Some(d) = dkim.filter(|&d| d != "pass") {
        reasons.push(format!("The signature (DKIM) is {d}."));
    }
    if let Some(s) = spf.filter(|&s| s != "pass") {
        reasons.push(format!("The sending server isn't listed for the domain (SPF {s})."));
    }
    if dmarc == Some("pass") || (dkim == Some("pass") && spf == Some("pass")) {
        return AuthResult { verdict: Some(Verdict::Verified), reasons: vec![], relayed_from: None };
    }
    let fails = |r: Option<&str>| r.is_some_and(|r| r != "pass");
    if dmarc == Some("fail") || (fails(dkim) && fails(spf)) {
        return AuthResult { verdict: Some(Verdict::Suspicious), reasons, relayed_from: None };
    }
    AuthResult { verdict: None, reasons, relayed_from: None }
}

static ANGLED: LazyLock<Regex> = LazyLock::new(|| re(r"<([^>]+)>"));

/// The address in "Name <a@b.c>", or the whole header; lowercased.
fn address(header: &str) -> String {
    let inner = ANGLED.captures(header).ok().flatten().and_then(|c| c.get(1)).map_or(header, |m| m.as_str());
    inner.trim_matches([' ', '\t']).to_lowercase()
}

/// The real sender of a mail iCloud relayed for Hide My Email, when it all fits: the relay
/// address in From (noreply_at_name_com_…@icloud.com) spells the address in iCloud's
/// X-Icloud-Hme header (s=noreply@name.com). Either alone could be written by anyone.
fn hide_my_email_sender(raw: &[u8]) -> Option<String> {
    static EMAIL: LazyLock<Regex> = LazyLock::new(|| re(r"^[^@\s]+@[^@\s]+\.[^@\s]+$"));
    let hme = headers(raw, "x-icloud-hme").into_iter().next()?;
    let s = hme.split(';').map(|p| p.trim_matches([' ', '\t'])).find(|p| p.starts_with("s="))?.to_string();
    let from = headers(raw, "from").into_iter().next()?;
    let real = s[2..].to_lowercase();
    if !real.contains('@') || !EMAIL.is_match(&real).unwrap_or(false) {
        return None;
    }
    let address = address(&from);
    let spelled = real.replace('@', "_at_").replace('.', "_");
    (address.ends_with("@icloud.com") && address.starts_with(&format!("{spelled}_"))).then_some(real)
}

const APPLE_RELAY: &str = "privaterelay.appleid.com";

/// The sender a Sign in with Apple relay address spells:
/// info_at_jobagent_stepstone_de_<your relay id>_<tag>@privaterelay.appleid.com → info@jobagent.stepstone.de.
/// Only when the id in it is the one in To (your relay address), so the cut is never a guess.
fn apple_relay_sender(raw: &[u8]) -> Option<String> {
    static TAG: LazyLock<Regex> = LazyLock::new(|| re(r"^[a-z0-9]{4,}$"));
    static DOMAIN: LazyLock<Regex> = LazyLock::new(|| re(r"^[a-z0-9-]+(\.[a-z0-9-]+)+$"));
    let suffix = format!("@{APPLE_RELAY}");
    let from = address(&headers(raw, "from").into_iter().next()?);
    let to = address(&headers(raw, "to").into_iter().next()?);
    let local = from.strip_suffix(&suffix)?;
    let id = to.strip_suffix(&suffix)?;
    if id.is_empty() {
        return None;
    }
    let cut = local.rfind(&format!("_{id}_"))?;
    if !TAG.is_match(&local[cut + id.len() + 2..]).unwrap_or(false) {
        return None;
    }
    let spelled = &local[..cut];
    let at = spelled.rfind("_at_")?;
    let (user, domain) = (&spelled[..at], spelled[at + 4..].replace('_', "."));
    (!user.is_empty() && DOMAIN.is_match(&domain).unwrap_or(false)).then(|| format!("{user}@{domain}"))
}

/// "dkim-verifier.icloud.com; dkim=…" → "dkim-verifier.icloud.com".
fn authserv(header: &str) -> String {
    header.split(';').find(|s| !s.is_empty()).map(|s| s.trim_matches([' ', '\t']).to_lowercase()).unwrap_or_default()
}

/// The last two labels: "dkim-verifier.icloud.com" → "icloud.com", "mx.google.com" → "google.com".
fn site(host: &str) -> String {
    let Some(first) = host.split(' ').find(|s| !s.is_empty()) else { return String::new() };
    let labels: Vec<&str> = first.split('.').filter(|s| !s.is_empty()).collect();
    labels[labels.len().saturating_sub(2)..].join(".")
}

/// Every header of that name (lowercase), top to bottom, unfolded.
pub fn headers(raw: &[u8], name: &str) -> Vec<String> {
    let end = header_split(raw).map_or(raw.len(), |(end, _)| end);
    unfolded_header_lines(&raw[..end])
        .into_iter()
        .filter_map(|line| {
            let (n, value) = line.split_once(':')?;
            (n.to_lowercase() == name).then(|| value.trim_matches([' ', '\t']).to_string())
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    // ReadingTests.swift: MailAuthTests

    fn raw(headers: &str) -> Vec<u8> {
        format!("{headers}\r\n\r\nbody").into_bytes()
    }

    #[test]
    fn dmarc_pass_is_verified() {
        let r = check(&raw("Authentication-Results: mx.icloud.com; dkim=pass header.d=github.com;\r\n spf=pass smtp.mailfrom=github.com; dmarc=pass header.from=github.com\r\nFrom: x"));
        assert_eq!(r.verdict, Some(Verdict::Verified));
    }

    #[test]
    fn dmarc_fail_is_suspicious_with_reasons() {
        let r = check(&raw("Authentication-Results: mx.google.com; dkim=fail header.d=n0rthbank-secure.com; spf=softfail; dmarc=fail (p=REJECT)"));
        assert_eq!(r.verdict, Some(Verdict::Suspicious));
        assert_eq!(r.reasons.len(), 3);
    }

    #[test]
    fn only_the_topmost_header_counts() {
        // A forged "pass" further down, written by the sender, is ignored.
        let r = check(&raw("Authentication-Results: mx.icloud.com; dkim=none; spf=fail; dmarc=fail\r\nAuthentication-Results: evil.example; dkim=pass; spf=pass; dmarc=pass"));
        assert_eq!(r.verdict, Some(Verdict::Suspicious));
    }

    #[test]
    fn nothing_to_say_without_header() {
        assert_eq!(check(&raw("From: a@b.c")).verdict, None);
        assert_eq!(check(&raw("Authentication-Results: mx; dkim=pass; spf=neutral")).verdict, None);
    }

    // HideMyEmailTests.swift

    const ICLOUD: &str = "Authentication-Results: bimi.icloud.com; bimi=skipped reason=\"insufficient dkim\"\n\
                          Authentication-Results: arc.icloud.com; arc=none\n\
                          Authentication-Results: dmarc.icloud.com; dmarc=pass header.from=name.com\n\
                          Authentication-Results: dkim-verifier.icloud.com; dkim=fail reason=\"body hash did not verify\" header.d=name.com\n\
                          Authentication-Results: spf.icloud.com; spf=pass smtp.mailfrom=noreply@name.com";

    const RELAY: &str = "Authentication-Results: bimi.icloud.com; bimi=none\n\
                         Authentication-Results: arc.icloud.com; arc=none\n\
                         Authentication-Results: dmarc.icloud.com; dmarc=pass header.from=privaterelay.appleid.com\n\
                         Authentication-Results: dkim-verifier.icloud.com; dkim=pass header.d=privaterelay.appleid.com\n\
                         Authentication-Results: spf.icloud.com; spf=pass smtp.mailfrom=privaterelay.bounce.c8pfdnb7d5@privaterelay.appleid.com\n\
                         To: c8pfdnb7d5@privaterelay.appleid.com";

    fn mail(headers: &str, from: &str, hme: Option<&str>) -> Vec<u8> {
        let hme = hme.map(|h| format!("X-Icloud-Hme: {h}\n")).unwrap_or_default();
        format!("{headers}\n{hme}From: {from}\nSubject: Hi\n\nBody\n").into_bytes()
    }

    #[test]
    fn icloud_results_are_read_together() {
        let r = check(&mail(ICLOUD, "\"name.com Support\" <noreply@name.com>", None));
        assert_eq!(r.verdict, Some(Verdict::Verified));
        assert_eq!(r.relayed_from, None);
    }

    #[test]
    fn hide_my_email_shows_the_real_sender() {
        let r = check(&mail(
            ICLOUD,
            "\"name.com Support\" <noreply_at_name_com_ysvm4693kd6558_8ftr9850@icloud.com>",
            Some("p=alias@icloud.com; d=www.name.com; f=me@icloud.com; r=to; s=noreply@name.com"),
        ));
        assert_eq!(r.verdict, Some(Verdict::Verified));
        assert_eq!(r.relayed_from.as_deref(), Some("noreply@name.com"));
    }

    #[test]
    fn a_header_that_doesnt_match_the_relay_address_is_ignored() {
        // Someone writes the header themselves and claims a bank.
        let r = check(&mail(ICLOUD, "\"Bank\" <noreply_at_name_com_ab12cd_ef34@icloud.com>", Some("p=alias@icloud.com; s=service@bank.example")));
        assert_eq!(r.relayed_from, None);
    }

    #[test]
    fn dmarc_for_another_domain_isnt_enough() {
        let other = ICLOUD.replace("header.from=name.com", "header.from=spam.example");
        let r = check(&mail(&other, "<noreply_at_name_com_x1y2z3_a1b2@icloud.com>", Some("s=noreply@name.com")));
        assert_eq!(r.relayed_from, None);
    }

    #[test]
    fn only_iclouds_own_results_count() {
        let google = "Authentication-Results: mx.google.com; dmarc=pass header.from=name.com; spf=pass";
        let r = check(&mail(google, "<noreply_at_name_com_x1y2z3_a1b2@icloud.com>", Some("s=noreply@name.com")));
        assert_eq!(r.relayed_from, None);
    }

    #[test]
    fn results_below_the_providers_are_ignored() {
        // The provider's own header on top says fail; a pass written further down by the sender doesn't count.
        let forged = "Authentication-Results: mx.google.com; dkim=fail; spf=fail; dmarc=fail header.from=bank.example\n\
                      Authentication-Results: mx.google.com; dmarc=pass header.from=bank.example";
        assert_eq!(check(&mail(forged, "<service@bank.example>", None)).verdict, Some(Verdict::Suspicious));
    }

    #[test]
    fn one_header_providers_are_as_before() {
        let gmail = "Authentication-Results: mx.google.com; dkim=pass header.i=@github.com; spf=pass; dmarc=pass header.from=github.com";
        assert_eq!(check(&mail(gmail, "<noreply@github.com>", None)).verdict, Some(Verdict::Verified));
    }

    #[test]
    fn sign_in_with_apple_shows_the_real_sender() {
        let r = check(&mail(RELAY, "\"Lisa Stein von Stepstone\" <info_at_jobagent_stepstone_de_c8pfdnb7d5_c6f02cc8@privaterelay.appleid.com>", None));
        assert_eq!(r.verdict, Some(Verdict::Verified));
        assert_eq!(r.relayed_from.as_deref(), Some("info@jobagent.stepstone.de"));
    }

    #[test]
    fn sign_in_with_apple_needs_your_relay_id() {
        // The id in the sender's address isn't yours: no guessing where the sender ends.
        let r = check(&mail(RELAY, "<info_at_stepstone_de_zz99yy_c6f02cc8@privaterelay.appleid.com>", None));
        assert_eq!(r.relayed_from, None);
    }

    #[test]
    fn sign_in_with_apple_needs_apples_check() {
        let forged = RELAY.replace(
            "dmarc=pass header.from=privaterelay.appleid.com",
            "dmarc=fail header.from=privaterelay.appleid.com",
        );
        let r = check(&mail(&forged, "<service_at_bank_example_c8pfdnb7d5_c6f02cc8@privaterelay.appleid.com>", None));
        // Without Apple's DMARC pass, nothing is read out of the address.
        assert_eq!(r.relayed_from, None);
    }
}
