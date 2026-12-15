//! A mail's text for the list and the reader: trackers, HTML text runs, previews, the shown HTML, links.
//! Port of Trackers, HTMLText, MailPreview, MailHTML and Links.swift.

pub mod html_text;
pub mod links;
pub mod mail_html;
pub mod preview;
pub mod trackers;

use fancy_regex::Regex;

/// The patterns are constants: a bad one is a bug, caught by the tests.
fn re(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

/// Foundation's `.newlines`: a line ends at any of these, "\r\n" counting as two.
fn is_newline(c: char) -> bool {
    matches!(c, '\n' | '\u{0B}' | '\u{0C}' | '\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}
