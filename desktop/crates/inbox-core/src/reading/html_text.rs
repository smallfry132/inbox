//! The readable text of an HTML mail, run by run, so it can be translated and put back where it was:
//! tags, links, images and layout untouched (port of HTMLText.swift).

use std::ops::Range;
use std::sync::LazyLock;

use fancy_regex::Regex;

use super::re;

static TAG: LazyLock<Regex> = LazyLock::new(|| re(r"(?s)<!--.*?-->|<[^>]*>"));

/// Text between tags worth translating, as byte ranges of `html`: with a letter in it,
/// outside <head>, <style>, <script>, <title>, <noscript> and comments.
pub fn runs(html: &str) -> Vec<Range<usize>> {
    let mut out = Vec::new();
    let mut skipping: Option<String> = None; // the tag whose content isn't text (style, script…)
    let mut last = 0;
    let keep = |out: &mut Vec<Range<usize>>, skipping: &Option<String>, last: usize, end: usize| {
        if skipping.is_none() && last < end && html[last..end].chars().any(char::is_alphabetic) {
            out.push(last..end);
        }
    };
    for m in TAG.find_iter(html).flatten() {
        keep(&mut out, &skipping, last, m.start());
        last = m.end();
        let t = m.as_str().to_lowercase();
        let closing = t.starts_with("</");
        let name: String = t.chars().skip(if closing { 2 } else { 1 }).take_while(|c| c.is_alphabetic()).collect();
        if let Some(open) = &skipping {
            if closing && name == *open {
                skipping = None;
            }
        } else if !closing && !t.ends_with("/>") && ["head", "style", "script", "title", "noscript"].contains(&name.as_str()) {
            skipping = Some(name);
        }
    }
    keep(&mut out, &skipping, last, html.len());
    out
}

/// &amp; &lt; &gt; &quot; &#39; &nbsp; &#8211; &#x2014; as characters.
pub fn decode(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut i = 0;
    while let Some(c) = s[i..].chars().next() {
        if c == '&' {
            // The ";" has to be within 12 characters, counting the "&".
            let semi = s[i..].char_indices().take(12).find(|&(_, c)| c == ';').map(|(n, _)| i + n);
            if let Some(semi) = semi {
                let entity = s[i + 1..semi].to_lowercase();
                let named = match entity.as_str() {
                    "amp" => Some('&'),
                    "lt" => Some('<'),
                    "gt" => Some('>'),
                    "quot" => Some('"'),
                    "apos" => Some('\''),
                    "nbsp" => Some('\u{A0}'),
                    _ => None,
                };
                let char = named
                    .or_else(|| entity.strip_prefix("#x").and_then(|h| u32::from_str_radix(h, 16).ok()).and_then(char::from_u32))
                    .or_else(|| entity.strip_prefix('#').and_then(|d| d.parse::<u32>().ok()).and_then(char::from_u32));
                if let Some(char) = char {
                    out.push(char);
                    i = semi + 1;
                    continue;
                }
            }
        }
        out.push(c);
        i += c.len_utf8();
    }
    out
}

/// Back into HTML: only what would be read as markup is escaped.
pub fn encode(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

/// The HTML with each run replaced by its new text (already plain; encoded here),
/// keeping the run's own leading and trailing spaces.
pub fn replacing(html: &str, runs: &[Range<usize>], texts: &[String]) -> String {
    let mut out = String::with_capacity(html.len());
    let mut last = 0;
    for (r, text) in runs.iter().zip(texts) {
        out.push_str(&html[last..r.start]);
        let original = &html[r.clone()];
        let lead = &original[..original.len() - original.trim_start().len()];
        let trail = &original[original.trim_end().len()..];
        out.push_str(lead);
        out.push_str(&encode(text.trim()));
        out.push_str(trail);
        last = r.end;
    }
    out.push_str(&html[last..]);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const HTML: &str = r#"<html><head><title>Bestellung</title><style>p { color: red }</style></head>
<body><h1>Deine Bestellung</h1><p>Sie kommt <b>morgen</b> &amp; ist versandt.</p>
<!-- Tracking Kommentar --><script>var x = "Text";</script><a href="https://x.example/de">Zum Shop</a> 42 €</body></html>"#;

    #[test]
    fn finds_only_readable_text() {
        let texts: Vec<String> = runs(HTML).into_iter().map(|r| decode(&HTML[r]).trim().to_string()).collect();
        assert_eq!(texts, ["Deine Bestellung", "Sie kommt", "morgen", "& ist versandt.", "Zum Shop"]);
    }

    #[test]
    fn puts_translations_back_in_place() {
        let texts = ["Your order", "It arrives", "tomorrow", "& has shipped <today>.", "To the shop"].map(String::from);
        let out = replacing(HTML, &runs(HTML), &texts);
        assert!(out.contains("<h1>Your order</h1>"));
        assert!(out.contains("<p>It arrives <b>tomorrow</b> &amp; has shipped &lt;today&gt;.</p>"));
        assert!(out.contains("<a href=\"https://x.example/de\">To the shop</a> 42 €"));
        assert!(out.contains("<style>p { color: red }</style>")); // untouched
        assert!(out.contains("<title>Bestellung</title>"));
        assert!(out.contains("var x = \"Text\";"));
    }

    #[test]
    fn decodes_entities() {
        assert_eq!(decode("A&nbsp;&#8211;&#x2014;&lt;b&gt; &unknown; &"), "A\u{A0}–—<b> &unknown; &");
    }
}
