//! Links from mail, made quiet before they open: the tracking parameters marketing tools add,
//! taken off (as Search does); and mailto: links for compose (port of Links.swift).

use crate::message::Address;

use super::is_newline;

const EXACT: &[&str] = &[
    "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "igshid", "twclid", "ttclid",
    "mc_eid", "mc_cid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
    "mkt_tok", "oly_anon_id", "oly_enc_id", "vero_id", "vero_conv", "_openstat", "s_cid", "ref_src", "spm",
];
const PREFIXES: &[&str] = &["utm_", "pk_", "mtm_", "ga_"];
/// A signature covers the whole query: taking anything off breaks the link (S3, Google Cloud, CloudFront…).
const SIGNED: &[&str] = &["signature", "sig", "x-amz-signature", "x-goog-signature", "hmac", "expires", "key-pair-id", "policy"];

/// The URL without its tracking parameters; anything else (other schemes, signed links) as given.
pub fn clean_link(url: &str) -> String {
    let scheme = url.split_once(':').map(|(s, _)| s.to_lowercase());
    if !matches!(scheme.as_deref(), Some("http" | "https")) {
        return url.to_string();
    }
    let (before_fragment, fragment) = url.split_at(url.find('#').unwrap_or(url.len()));
    let Some((base, query)) = before_fragment.split_once('?') else { return url.to_string() };
    if query.is_empty() {
        return url.to_string();
    }
    let name = |item: &str| item.split_once('=').map_or(item, |(n, _)| n).to_string();
    let items: Vec<&str> = query.split('&').collect();
    if items.iter().any(|i| SIGNED.contains(&name(i).to_lowercase().as_str())) {
        return url.to_string();
    }
    // Percent-encoded as written: what stays is byte for byte what the sender sent.
    let kept: Vec<&str> = items
        .iter()
        .copied()
        .filter(|i| {
            let raw = name(i);
            let n = percent_decoded(&raw).unwrap_or(raw).to_lowercase();
            !EXACT.contains(&n.as_str()) && !PREFIXES.iter().any(|p| n.starts_with(p))
        })
        .collect();
    if kept.len() == items.len() {
        return url.to_string();
    }
    if kept.is_empty() { format!("{base}{fragment}") } else { format!("{base}?{}{fragment}", kept.join("&")) }
}

/// A mailto: link (RFC 6068), for compose.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Mailto {
    pub to: Vec<Address>,
    pub cc: Vec<Address>,
    pub bcc: Vec<Address>,
    pub subject: String,
    pub body: String,
}

impl Mailto {
    /// None unless `url` is a mailto: link.
    pub fn parse(url: &str) -> Option<Mailto> {
        let (scheme, s) = url.split_once(':')?;
        if !scheme.eq_ignore_ascii_case("mailto") {
            return None;
        }
        let mut m = Mailto::default();
        let (path, query) = match s.split_once('?') {
            Some((p, q)) => (p, Some(q)),
            None => (s, None),
        };
        m.to = parse_address_list(&percent_decoded(path).unwrap_or_else(|| path.to_string()));
        for pair in query.unwrap_or("").split('&').filter(|p| !p.is_empty()) {
            let Some((key, value)) = pair.split_once('=') else { continue };
            // "+" is a plus here, not a space (RFC 6068 §5).
            let value = percent_decoded(value).unwrap_or_else(|| value.to_string());
            match key.to_lowercase().as_str() {
                "to" => m.to.extend(parse_address_list(&value)),
                "cc" => m.cc.extend(parse_address_list(&value)),
                "bcc" => m.bcc.extend(parse_address_list(&value)),
                "subject" => m.subject = value.split(is_newline).filter(|l| !l.is_empty()).collect::<Vec<_>>().join(" "),
                "body" => m.body = value,
                _ => {} // other headers a link could set (In-Reply-To, From…) are ignored on purpose
            }
        }
        Some(m)
    }
}

/// Foundation's `removingPercentEncoding`: None for a stray "%" or bytes that aren't UTF-8.
fn percent_decoded(s: &str) -> Option<String> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' {
            let hex = std::str::from_utf8(b.get(i + 1..i + 3)?).ok()?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// "Mara <mara@x.se>, jo@y.de; Kenji" → addresses; what isn't one is kept as typed.
/// Port of AddressList.parse (OutgoingMessage.swift), which compose will share.
pub(crate) fn parse_address_list(typed: &str) -> Vec<Address> {
    split_addresses(typed)
        .iter()
        .filter_map(|piece| {
            let p = piece.trim();
            if p.is_empty() {
                return None;
            }
            if let (Some(open), Some(close)) = (p.rfind('<'), p.rfind('>'))
                && open < close
            {
                let name = p[..open].trim_matches([' ', '"']);
                return Some(Address::new(name, p[open + 1..close].trim()));
            }
            Some(Address::new("", p))
        })
        .collect()
}

/// Splits at , ; and line breaks, but not inside "…" or <…>, nor in a
/// name before its address ("Doe, John <j@x.com>" stays one).
fn split_addresses(s: &str) -> Vec<String> {
    let (mut out, mut current, mut quoted, mut angle) = (Vec::new(), String::new(), false, false);
    for ch in s.chars() {
        if ch == '"' {
            quoted = !quoted;
        }
        if !quoted {
            if ch == '<' {
                angle = true;
            } else if ch == '>' {
                angle = false;
            }
        }
        if matches!(ch, ',' | ';' | '\n') && !quoted && !angle {
            let name_only = !current.contains('@') && ch == ',';
            if !name_only {
                out.push(std::mem::take(&mut current));
                continue;
            }
        }
        current.push(ch);
    }
    out.push(current);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_tracking_keeps_the_rest() {
        let url = "https://shop.example/item?id=7&utm_source=news&utm_medium=mail&fbclid=abc&color=red#top";
        assert_eq!(clean_link(url), "https://shop.example/item?id=7&color=red#top");
        assert_eq!(clean_link("https://x.example/?utm_campaign=a"), "https://x.example/");
        let plain = "https://x.example/a?q=1";
        assert_eq!(clean_link(plain), plain);
        let mail = "mailto:a@b.example?utm_source=x";
        assert_eq!(clean_link(mail), mail);
    }

    #[test]
    fn mailto_fields() {
        let m = Mailto::parse("mailto:mara@example.com,kenji@example.com?cc=ops@example.com&subject=Hello%20there%0D%0ABcc:%20x@evil.example&body=Line%201%0ALine%202+plus").unwrap();
        assert_eq!(m.to.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["mara@example.com", "kenji@example.com"]);
        assert_eq!(m.cc.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["ops@example.com"]);
        assert_eq!(m.subject, "Hello there Bcc: x@evil.example"); // no new header from a line break
        assert!(m.bcc.is_empty());
        assert_eq!(m.body, "Line 1\nLine 2+plus");
        assert_eq!(Mailto::parse("https://example.com"), None);
        assert!(Mailto::parse("mailto:?subject=Hi").unwrap().to.is_empty());
    }

    /// Signed links stay whole; what's kept keeps its encoding.
    #[test]
    fn signed_links_and_encoding_survive() {
        let signed = "https://bucket.s3.amazonaws.com/f.pdf?X-Amz-Signature=ab12&utm_source=x";
        assert_eq!(clean_link(signed), signed);
        let encoded = "https://x.example/p?q=a%2Bb%20c&next=%2Fhome&utm_medium=mail";
        assert_eq!(clean_link(encoded), "https://x.example/p?q=a%2Bb%20c&next=%2Fhome");
    }
}
