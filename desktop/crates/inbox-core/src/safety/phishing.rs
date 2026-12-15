//! Signs that a mail pretends to be someone it isn't; each sign is a sentence for the warning
//! (Phishing in Safety.swift).

use std::collections::HashSet;
use std::sync::LazyLock;

use fancy_regex::{Regex, escape};

use super::leaks::site;
use crate::message::Address;
use crate::mime::re;
use crate::organize::meeting_link::host;

/// Brands phishers wear. Everyday words (meta, steam, hermes) aren't here: they'd flag honest newsletters.
const BRANDS: &[&str] = &[
    "paypal", "apple", "icloud", "amazon", "microsoft", "outlook", "google", "gmail", "netflix", "dhl", "dpd",
    "ups", "fedex", "sparkasse", "volksbank", "commerzbank", "deutsche bank", "postbank", "n26",
    "revolut", "ing", "instagram", "facebook", "whatsapp", "linkedin", "ebay", "docusign", "dropbox",
    "yandex", "telekom", "vodafone", "o2", "finanzamt", "elster", "coinbase", "binance",
    // Shops worn by "you've won" and survey scams.
    "lidl", "aldi", "rewe", "edeka", "kaufland", "ikea", "mediamarkt", "media markt", "saturn",
    "tchibo", "adac", "rossmann", "otto", "zalando", "temu", "shein",
];

/// Where a brand really sends from, besides a domain with its own name in it.
fn home(brand: &str) -> Option<&'static [&'static str]> {
    Some(match brand {
        "dhl" => &["deutschepost", "dhl"],
        "volksbank" => &["vr.de", "vrbank", "volksbank", "vr-"],
        "telekom" => &["telekom", "t-online"],
        "microsoft" => &["microsoft", "office", "live.com", "outlook", "xbox"],
        "outlook" => &["microsoft", "outlook", "live.com"],
        "apple" | "icloud" => &["apple", "icloud"],
        "google" => &["google", "gmail", "youtube"],
        "gmail" => &["google"],
        "instagram" => &["instagram", "facebookmail", "meta"],
        "facebook" => &["facebook", "facebookmail", "meta"],
        "whatsapp" => &["whatsapp", "facebookmail", "meta"],
        "finanzamt" => &["elster", "finanzamt"],
        "elster" => &["elster"],
        "o2" => &["o2online", "o2.", "telefonica"],
        "aldi" => &["aldi"],
        "media markt" => &["mediamarkt"],
        "saturn" => &["saturn.de", "mediamarkt"],
        "ing" => &["ing.de", "ing.com", "ing-diba", "ing."],
        "ups" => &["ups.com", "ups."],
        _ => return None,
    })
}

/// Two or three letters ("ups", "o2", "ing"): a sign only as the name's first word, not inside a sentence-like name.
fn wears(brand: &str, name: &str) -> bool {
    let word = format!(r"\b{}\b", escape(brand));
    let pattern = if brand.chars().count() <= 3 { format!("^{word}") } else { word };
    Regex::new(&pattern).is_ok_and(|r| r.is_match(name).unwrap_or(false))
}

/// "deutsche bank" → "Deutsche Bank", as Foundation's `capitalized`.
fn capitalized(s: &str) -> String {
    s.split(' ')
        .map(|w| {
            let mut c = w.chars();
            c.next().map_or(String::new(), |f| f.to_uppercase().chain(c.flat_map(char::to_lowercase)).collect())
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// The warning's sentences, at most a handful; empty when nothing looks off.
pub fn check(from: &Address, html: Option<&str>) -> Vec<String> {
    static SHOWN_ADDRESS: LazyLock<Regex> = LazyLock::new(|| re(r"[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}"));
    static BARE_IP: LazyLock<Regex> = LazyLock::new(|| re(r"^\d{1,3}(\.\d{1,3}){3}$"));
    let mut signs = Vec::new();
    let sender_site = site(&from.email);
    let name = from.name.to_lowercase();

    // "service@paypal.com" <x@elsewhere.example>
    if let Ok(Some(shown)) = SHOWN_ADDRESS.find(&name)
        && site(shown.as_str()) != sender_site
    {
        signs.push(format!("The name shows the address {}, but the mail comes from {}.", shown.as_str(), from.email));
    }
    // "PayPal Security" <x@elsewhere.example>
    let email = from.email.to_lowercase();
    // Hide My Email relays write the real sender before "_at_": no-reply_at_revolut_com_…@icloud.com.
    let relayed = email.split("_at_").nth(1).map(|r| r.replace('_', ".")).unwrap_or_default();
    for brand in BRANDS.iter().filter(|b| wears(b, &name)) {
        let joined = brand.replace(' ', "");
        let own = [joined.as_str()];
        let homes = home(brand).unwrap_or(&own);
        let at_home = homes.iter().any(|h| {
            sender_site.contains(h)
                || email.contains(&format!("@{h}"))
                || email.contains(&format!(".{h}"))
                || relayed.starts_with(h)
                || relayed.contains(&format!(".{h}"))
        });
        if !at_home && !sender_site.contains(&joined) && !relayed.starts_with(&joined) {
            signs.push(format!(
                "It's signed \u{201C}{}\u{201D}, but comes from {sender_site}, not from {}.",
                from.name,
                capitalized(brand)
            ));
            break;
        }
    }
    // Links that say one place and go to another; odd hosts.
    let mut seen = HashSet::new();
    for (href, text) in links(html.unwrap_or("")) {
        let Some(host) = host(&href) else { continue };
        if !seen.insert(format!("{host}{text}")) {
            continue;
        }
        if host.starts_with("xn--") || host.contains(".xn--") {
            signs.push(format!("A link goes to {host}, an address written in look-alike letters."));
        } else if BARE_IP.is_match(&host).unwrap_or(false) {
            signs.push(format!("A link goes to a bare number address ({host}) instead of a name."));
        } else if let Some(shown) = shown_site(&text)
            && shown != site(&format!("x@{host}"))
        {
            signs.push(format!("A link reads \u{201C}{text}\u{201D} but goes to {host}."));
        }
        if signs.len() >= 4 {
            break;
        }
    }
    signs
}

/// <a href="…">text</a> pairs, http(s) only, text without tags.
fn links(html: &str) -> Vec<(String, String)> {
    static LINK: LazyLock<Regex> = LazyLock::new(|| re(r#"(?is)<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#));
    static TAG: LazyLock<Regex> = LazyLock::new(|| re(r"<[^>]+>"));
    // The Mac stops at 400,000 UTF-16 units; bytes here, cut on a character boundary.
    let mut end = html.len().min(400_000);
    while !html.is_char_boundary(end) {
        end -= 1;
    }
    LINK.captures_iter(&html[..end])
        .flatten()
        .filter_map(|c| {
            let href = c[1].replace("&amp;", "&");
            let href = href.trim_matches([' ', '\t']);
            let scheme = href.split_once("://")?.0.to_lowercase();
            // Foundation's URL(string:) refuses spaces and other bare characters.
            if !matches!(scheme.as_str(), "http" | "https") || href.chars().any(|c| c.is_whitespace() || "<>\"{}|\\^`".contains(c)) {
                return None;
            }
            let text = TAG.replace_all(&c[2], "").trim().to_string();
            Some((href.to_string(), text))
        })
        .collect()
}

/// The site a link's text names, when the text is an address ("paypal.com/login", "https://…").
fn shown_site(text: &str) -> Option<String> {
    static ADDRESS: LazyLock<Regex> = LazyLock::new(|| re(r"^(https?://)?(www\.)?([a-z0-9-]+\.)+[a-z]{2,}(/|$)"));
    let t = text.to_lowercase();
    let t = t.trim_matches([' ', '\t']);
    if t.contains(' ') {
        return None;
    }
    let m = ADDRESS.find(t).ok()??;
    let host = m.as_str();
    let host = host.strip_prefix("https://").or_else(|| host.strip_prefix("http://")).unwrap_or(host).trim_matches('/');
    Some(site(&format!("x@{host}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn check_from(name: &str, email: &str) -> Vec<String> {
        check(&Address::new(name, email), None)
    }

    // SafetyTests.swift: PhishingTests
    #[test]
    fn brand_and_address_in_the_name() {
        let fake = check_from("PayPal Service", "noreply@secure-login.example");
        assert!(fake.len() == 1 && fake[0].contains("Paypal"));
        let shown = check_from("support@apple.com", "x@mailer.example");
        assert!(shown.iter().any(|s| s.contains("support@apple.com")));
        assert!(check_from("PayPal", "service@mail.paypal.com").is_empty());
        assert!(check_from("Tracking Team", "a@shop.example").is_empty()); // "ing" is a word only
        // Honest senders that used to be flagged.
        assert!(check_from("Shop: shipping with UPS", "a@shop.example").is_empty());
        assert!(check_from("Deutsche Post DHL", "noreply@deutschepost.de").is_empty());
        assert!(check_from("Volksbank Mittelhessen", "info@vrbank-mh.de").is_empty());
        assert!(check_from("Steam Deals Weekly", "news@games.example").is_empty());
        assert!(check_from("Instagram", "security@mail.instagram.com").is_empty());
        // Through Hide My Email: the real sender is before "_at_".
        assert!(check_from("Revolut", "no-reply_at_revolut_com_b8f0@icloud.com").is_empty());
        assert!(check_from("PayPal", "service_at_mail_paypal_de_x1@privaterelay.appleid.com").is_empty());
        // Still caught.
        assert!(!check_from("UPS Delivery", "x@parcel-help.example").is_empty());
        // A prize scam wearing a shop, sent from a throwaway domain that passes DKIM for itself.
        let lidl = check_from("Lidl ®", "return@gurqzgfq.voidbanana.co.uk");
        assert!(lidl.len() == 1 && lidl[0].contains("voidbanana.co.uk") && lidl[0].contains("Lidl"));
        assert!(check_from("Lidl", "newsletter@mail.lidl.de").is_empty());
        assert!(check_from("ALDI SÜD", "info@aldi-sued.de").is_empty());
        assert!(check_from("Ottos Fahrradladen", "a@rad.example").is_empty()); // "otto" is a word only
    }

    #[test]
    fn links_that_lie() {
        let html = r#"
        <p><a href="https://evil.example/login">https://www.paypal.com/signin</a>
        <a href="https://shop.example/a">Read more</a>
        <a href='https://news.shop.example/x?a=1&amp;b=2'>shop.example/deals</a>
        <a href="https://xn--pple-43d.com/">Apple</a>
        <a href="http://192.168.1.4/">Click</a></p>
        "#;
        let signs = check(&Address::new("Shop", "news@shop.example"), Some(html));
        assert!(signs.iter().any(|s| s.contains("paypal.com/signin") && s.contains("evil.example")));
        assert!(signs.iter().any(|s| s.contains("xn--pple-43d.com")));
        assert!(signs.iter().any(|s| s.contains("192.168.1.4")));
        assert!(!signs.iter().any(|s| s.contains("deals"))); // same site behind a subdomain is fine
        assert!(!signs.iter().any(|s| s.contains("Read more")));
    }
}
