//! The two lines of a mail's text the list shows under its subject: what's new in it, not the
//! quote of the mail it answers, the signature or the blank lines (port of MailPreview.swift).

use std::sync::LazyLock;

use fancy_regex::Regex;

use super::{html_text, is_newline, re};

/// Characters that print nothing: newsletters pad their preview line with them.
const INVISIBLE: &[char] = &[
    '\u{034F}', '\u{00AD}', '\u{061C}', '\u{180E}', '\u{200B}', '\u{200C}', '\u{200D}', '\u{200E}', '\u{200F}', '\u{2060}', '\u{FEFF}',
];

static INVISIBLE_ENTITY: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)&(zwnj|zwj|shy|lrm|rlm);"));
static BLANK_LINES: LazyLock<Regex> = LazyLock::new(|| re(r"\n{3,}"));
static TEMPLATE: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    [
        r"%\([A-Za-z_][\w]*\)[sd]",
        r"\{\{\s*[A-Za-z_][\w.]*\s*\}\}",
        r"\*\|[A-Z_][A-Z0-9_]*\|\*",
        r"\(Optional\) This text will appear in the inbox preview[^.]*\.(\s*It can be used to supplement[^.]*\.)?",
        r"(?<![\w.])\.(?:[a-z]+[A-Z][A-Za-z0-9]*|[a-z]+[-_][A-Za-z0-9_-]+)(?![\w.])",
    ]
    .into_iter()
    .map(re)
    .collect()
});
static RULE: LazyLock<Regex> = LazyLock::new(|| re(r"\{[^{}:]*:[^{}]*\}"));
static EMPTY_MEDIA: LazyLock<Regex> = LazyLock::new(|| re(r"@media[^{}]*\{[\s]*\}"));
static CUT_RULE: LazyLock<Regex> = LazyLock::new(|| re(r"\{[^{}:\n]*:[^{}]*$"));

/// HTML tags a style sheet names as selectors ("td", "a:hover"); plain words never count.
const CSS_TAGS: &[&str] = &[
    "td", "th", "tr", "table", "tbody", "thead", "body", "html", "div", "span", "p", "a", "img",
    "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "center", "font", "b", "i", "u",
];
const RULE_MARK: char = '\u{1}';

/// A mail's text as people read it: entities some senders leave in their plain text
/// (eBay's "&#847;&zwnj;" padding) decoded, invisible padding gone, runs of spaces folded.
pub fn clean(text: &str) -> String {
    // Invisible ones go before decoding: a zero-width joiner would fuse with the ";" before it.
    let raw = INVISIBLE_ENTITY.replace_all(text, "").replace(INVISIBLE, "");
    let s = html_text::decode(&raw).replace(INVISIBLE, "");
    let s = without_template(&without_css(&s));
    let folded: Vec<String> = s
        .split(is_newline)
        .map(|line| line.split([' ', '\u{A0}', '\t']).filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" "))
        .collect();
    BLANK_LINES.replace_all(&folded.join("\n"), "\n\n").trim().to_string()
}

/// What a mail template leaves in a sender's plain text (Preply's): placeholders it never filled,
/// "%(subject_name)s", "{{ name }}", "*|FNAME|*"; the templates' own hint "(Optional) This text will
/// appear in the inbox preview…"; and a class name standing alone (".tableClass", ".mobile-hide").
pub fn without_template(text: &str) -> String {
    TEMPLATE.iter().fold(text.to_string(), |s, p| p.replace_all(&s, "").into_owned())
}

/// ".tableClass", "#main", "td.cell", "a:hover", ">", "span[data-a=b]": a selector, not a word of the mail.
fn is_selector(t: &str) -> bool {
    let Some(f) = t.chars().next() else { return false };
    if ".#*>+~[".contains(f) {
        return true;
    }
    let end = t.find(|c: char| !(c.is_alphabetic() || c.is_numeric())).unwrap_or(t.len());
    if !CSS_TAGS.contains(&t[..end].to_lowercase().as_str()) {
        return false;
    }
    t[end..].chars().next().is_none_or(|c| ".#:[>".contains(c))
}

/// Style sheets some senders leave in their plain text (Preply's ".tableClass { margin: 0px … }"):
/// each rule's block becomes a mark, then the selectors before each mark go, word by word from the
/// end; an @media block left empty goes too. Linear: no pattern here can try a text two ways.
fn without_css(text: &str) -> String {
    if !text.contains('{') {
        return text.to_string();
    }
    let mark = RULE_MARK.to_string();
    let mut s = text.to_string();
    for _ in 0..4 {
        let next = strip_selectors(&RULE.replace_all(&s, mark.as_str()));
        let next = EMPTY_MEDIA.replace_all(&next, "").into_owned();
        if next == s {
            break;
        }
        s = next;
    }
    // A rule the text was cut off in.
    strip_selectors(&CUT_RULE.replace_all(&s, mark.as_str()))
}

/// Takes out each mark and the selectors right before it.
fn strip_selectors(s: &str) -> String {
    if !s.contains(RULE_MARK) {
        return s.to_string();
    }
    let pieces: Vec<&str> = s.split(RULE_MARK).collect();
    let mut out = String::with_capacity(s.len());
    for (n, &piece) in pieces.iter().enumerate() {
        let mut p = piece;
        let mut tail = "";
        if n < pieces.len() - 1 {
            // Before a mark: drop trailing selectors, one at a time, until a word of the mail.
            while !p.is_empty() {
                let Some(i) = p.rfind(|c: char| !" \t,".contains(c)) else {
                    p = "";
                    break;
                };
                let trimmed = &p[..i + p[i..].chars().next().map_or(0, char::len_utf8)];
                let start = trimmed.rfind([' ', '\t', '\n', ',']).map_or(0, |i| i + 1);
                if !is_selector(&trimmed[start..]) {
                    p = trimmed;
                    tail = " ";
                    break;
                }
                p = &trimmed[..start];
            }
        }
        out.push_str(p);
        out.push_str(tail);
    }
    out
}

/// The preview line: what's new in `body`, folded, cut at `limit` characters (Swift's default was 200).
pub fn text(body: &str, limit: usize) -> String {
    let mut words: Vec<String> = Vec::new();
    let mut length = 0;
    for raw in clean(body).split(is_newline) {
        let line = raw.trim();
        // A signature or the quoted mail below ends what's new.
        if line == "--" {
            break;
        }
        if line.starts_with("On ") && line.ends_with("wrote:") {
            break;
        }
        if line.starts_with("Am ") && line.contains(" schrieb") && line.ends_with(':') {
            break;
        }
        if line.is_empty() || line.starts_with('>') {
            continue;
        }
        let folded = line.split_whitespace().collect::<Vec<_>>().join(" ");
        length += folded.chars().count() + 1;
        words.push(folded);
        if length > limit {
            break;
        }
    }
    let joined = words.join(" ");
    if joined.chars().count() > limit {
        joined.chars().take(limit.saturating_sub(1)).chain(['…']).collect()
    } else {
        joined
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    #[test]
    fn new_text_only_folded() {
        let body = "Hi!\n\nThursday at 10   works for us.\nSee you there.\n--\nMara";
        assert_eq!(text(body, 200), "Hi! Thursday at 10 works for us. See you there.");
    }

    #[test]
    fn padding_and_entities_are_gone() {
        let ebay = "Weitere Informationen liegen bei.\n\n&#847;&zwnj; &#847;&zwnj; &#847;&zwnj;\u{200B}\nIhre Bestellung &amp; Versand";
        assert_eq!(text(ebay, 200), "Weitere Informationen liegen bei. Ihre Bestellung & Versand");
        assert_eq!(clean("a\n\n\n\n&nbsp;b"), "a\n\nb");
        assert_eq!(clean("&#847;\u{200C} &#847;\u{200C} Hallo"), "Hallo");
    }

    /// A newsletter's whole style sheet in its text (Preply's): cleaned in a blink, not minutes.
    #[test]
    fn long_style_sheets_are_quick() {
        let rule = ".tableClass td.cell a:hover, .col-2 > .x span[data-a=\"b\"] { margin: 0px 0px; padding: 0 } ";
        let unclosed = "self .tableClass td.cell .x .y .z .w .v .u .t .s { margin: 0px 0px; padding: 0 ";
        let text = format!("Show up for your future {}{} Your lesson is at 10.", rule.repeat(400), unclosed.repeat(40));
        let start = Instant::now();
        let _ = clean(&text);
        assert!(start.elapsed().as_secs_f64() < 1.0, "took {:?}", start.elapsed());
    }

    #[test]
    fn style_sheets_in_the_text_are_gone() {
        assert_eq!(
            text("Show up for your future self .tableClass { margin: 0px 0px; padding: 0 } Your lesson is at 10.", 200),
            "Show up for your future self Your lesson is at 10."
        );
        assert_eq!(
            clean("Hi\n@media screen and (max-width:600px) { .col { width: 100% !important; } td { display: block; } }\nBye"),
            "Hi\n\nBye"
        );
        assert_eq!(clean("Lesson soon .tableClass { margin: 0px 0px"), "Lesson soon");
        assert_eq!(clean("Use {name} in templates."), "Use {name} in templates.");
        // Rules back to back, or first in the text: nothing before them to look at.
        assert_eq!(clean("{ margin: 0 }{ padding: 0 } Hi"), "Hi");
        assert_eq!(clean(".a { margin: 0 } .b { padding: 0 }"), "");
    }

    #[test]
    fn stops_at_the_quote() {
        let body = "Perfect, thanks.\n\nOn Dec 6, 2026 at 10:09 PM, Mara wrote:\n> Thursday at 10?";
        assert_eq!(text(body, 200), "Perfect, thanks.");
        assert_eq!(text("Passt.\nAm 6. Dez. 2026 um 22:09 schrieb Mara:\n> Donnerstag?", 200), "Passt.");
    }

    #[test]
    fn long_text_ends_with_an_ellipsis() {
        let t = text(&"word ".repeat(100), 50);
        assert_eq!(t.chars().count(), 50);
        assert!(t.ends_with('…'));
    }

    #[test]
    fn empty_stays_empty() {
        assert_eq!(text("\n\n> only a quote\n", 200), "");
    }

    /// Preply's plain text, as its template left it: the preview reads as the mail does.
    #[test]
    fn template_leftovers_leave_the_preview() {
        let t = "Book your next %(subject_name)s lesson .tableClass (Optional) This text will appear in the inbox preview, but not the email body. It can be used to supplement the email subject line or even summarize the email's main message. Pick a time that works.";
        assert_eq!(clean(t), "Book your next lesson Pick a time that works.");
        assert_eq!(clean("Hi {{ first_name }}, *|FNAME|* welcome"), "Hi , welcome");
        // Ordinary words with a dot stay: a domain, a file, a version.
        assert_eq!(
            clean("See example.com, report.pdf and .NET 8 on node.js"),
            "See example.com, report.pdf and .NET 8 on node.js"
        );
    }
}
