//! IMAP responses into values, and a FETCH into a `MessageSummary` (port of IMAPParser.swift,
//! `MessageSummary.init?(accountID:mailbox:fetch:)` and `IMAPDate` from Message.swift).

use base64::Engine;
use chrono::{DateTime, NaiveDate, Utc};
use inbox_core::{Address, MessageSummary};

/// One value in an IMAP response: an atom (UID, 123, \Seen, BODY[]), a string (quoted or a {n}
/// literal, kept as bytes), NIL, or a parenthesised list.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ImapNode {
    Atom(String),
    Str(Vec<u8>),
    Nil,
    List(Vec<ImapNode>),
}

impl ImapNode {
    pub fn text(&self) -> Option<String> {
        match self {
            ImapNode::Atom(s) => Some(s.clone()),
            ImapNode::Str(d) => Some(String::from_utf8(d.clone()).unwrap_or_else(|_| latin1(d))),
            _ => None,
        }
    }

    pub fn items(&self) -> &[ImapNode] {
        match self {
            ImapNode::List(l) => l,
            _ => &[],
        }
    }
}

fn latin1(d: &[u8]) -> String {
    d.iter().map(|&b| b as char).collect()
}

/// Why a response couldn't be read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ParseFailure(pub String);

/// Reads one untagged or tagged response, literals already inlined, into nodes.
/// `* 3 FETCH (UID 9 BODY[] {5}\r\nhello)` → [*, 3, FETCH, (UID 9 BODY[] "hello")]
pub fn parse(data: &[u8]) -> Result<Vec<ImapNode>, ParseFailure> {
    Parser { bytes: data, i: 0 }.sequence(None)
}

struct Parser<'a> {
    bytes: &'a [u8],
    i: usize,
}

impl Parser<'_> {
    fn sequence(&mut self, close: Option<u8>) -> Result<Vec<ImapNode>, ParseFailure> {
        let mut out = Vec::new();
        while self.i < self.bytes.len() {
            let b = self.bytes[self.i];
            if b == b' ' || b == b'\r' || b == b'\n' {
                self.i += 1;
                continue;
            }
            if Some(b) == close {
                self.i += 1;
                return Ok(out);
            }
            if b == b')' {
                return Err(ParseFailure(format!("unexpected ) at {}", self.i)));
            }
            out.push(self.value()?);
        }
        if close.is_some() {
            return Err(ParseFailure("unclosed list".into()));
        }
        Ok(out)
    }

    fn value(&mut self) -> Result<ImapNode, ParseFailure> {
        let bytes = self.bytes;
        match bytes[self.i] {
            b'(' => {
                self.i += 1;
                Ok(ImapNode::List(self.sequence(Some(b')'))?))
            }
            b'"' => {
                self.i += 1;
                let mut out = Vec::new();
                while self.i < bytes.len() && bytes[self.i] != b'"' {
                    if bytes[self.i] == b'\\' && self.i + 1 < bytes.len() {
                        self.i += 1; // backslash escape
                    }
                    out.push(bytes[self.i]);
                    self.i += 1;
                }
                if self.i >= bytes.len() {
                    return Err(ParseFailure("unclosed quoted string".into()));
                }
                self.i += 1;
                Ok(ImapNode::Str(out))
            }
            b'{' => {
                // {n}\r\n then n bytes
                let bad = || ParseFailure(format!("bad literal at {}", self.i));
                let end = self.i + bytes[self.i..].iter().position(|&c| c == b'}').ok_or_else(bad)?;
                let n: usize = String::from_utf8_lossy(&bytes[self.i + 1..end]).replace('+', "").parse().map_err(|_| bad())?;
                let mut start = end + 1;
                if bytes.get(start) == Some(&b'\r') {
                    start += 1;
                }
                if bytes.get(start) == Some(&b'\n') {
                    start += 1;
                }
                if start + n > bytes.len() {
                    return Err(ParseFailure("short literal".into()));
                }
                self.i = start + n;
                Ok(ImapNode::Str(bytes[start..start + n].to_vec()))
            }
            _ => {
                // An atom runs to a space or a bracket that closes a list; brackets inside it
                // (BODY[HEADER.FIELDS (FROM)]) are kept whole.
                let start = self.i;
                let mut depth = 0i32;
                while self.i < bytes.len() {
                    let c = bytes[self.i];
                    if c == b'[' {
                        depth += 1;
                    }
                    if c == b']' {
                        depth -= 1;
                    }
                    if depth <= 0 && matches!(c, b' ' | b')' | b'(' | b'\r' | b'\n') {
                        break;
                    }
                    self.i += 1;
                }
                let s = String::from_utf8_lossy(&bytes[start..self.i]).into_owned();
                Ok(if s.eq_ignore_ascii_case("NIL") { ImapNode::Nil } else { ImapNode::Atom(s) })
            }
        }
    }
}

/// From one FETCH response's attribute list: UID, FLAGS, INTERNALDATE, ENVELOPE.
pub fn summary_from_fetch(account_id: &str, mailbox: &str, attributes: &[ImapNode]) -> Option<MessageSummary> {
    let mut uid = None;
    let mut flags: Vec<String> = Vec::new();
    let mut internal_date = None;
    let mut envelope: &[ImapNode] = &[];
    for [key, value] in attributes.as_chunks::<2>().0 {
        match key.text().unwrap_or_default().to_uppercase().as_str() {
            "UID" => uid = value.text().and_then(|t| t.parse::<u32>().ok()),
            "FLAGS" => flags = value.items().iter().filter_map(ImapNode::text).collect(),
            "INTERNALDATE" => internal_date = value.text().and_then(|t| parse_internal_date(&t)),
            "ENVELOPE" => envelope = value.items(),
            _ => {}
        }
    }
    let uid = uid?;
    if envelope.len() < 10 {
        return None;
    }
    let addresses = |node: &ImapNode| -> Vec<Address> {
        node.items()
            .iter()
            .filter_map(|a| {
                let f = a.items();
                if f.len() < 4 {
                    return None;
                }
                let (mailbox, host) = (f[2].text().unwrap_or_default(), f[3].text().unwrap_or_default());
                let email = if host.is_empty() { mailbox } else { format!("{mailbox}@{host}") };
                Some(Address::new(decode_encoded_words(&f[0].text().unwrap_or_default()), email))
            })
            .collect()
    };
    let has = |flag: &str| flags.iter().any(|f| f.eq_ignore_ascii_case(flag));
    Some(MessageSummary {
        account_id: account_id.into(),
        mailbox: mailbox.into(),
        uid,
        from: addresses(&envelope[2]).into_iter().next().unwrap_or_else(|| Address::new("", "")),
        to: addresses(&envelope[5]),
        subject: decode_encoded_words(&envelope[1].text().unwrap_or_default()),
        // Swift's .distantPast: year 1.
        date: envelope[0]
            .text()
            .and_then(|t| parse_header_date(&t))
            .or(internal_date)
            .unwrap_or_else(|| NaiveDate::from_ymd_opt(1, 1, 1).unwrap().and_hms_opt(0, 0, 0).unwrap().and_utc()),
        seen: has("\\Seen"),
        flagged: has("\\Flagged"),
        message_id: envelope[9].text().unwrap_or_default(),
        in_reply_to: envelope[8].text().filter(|t| !t.is_empty()),
        received: internal_date,
    })
}

/// 04-Dec-2026 09:41:00 +0100
pub fn parse_internal_date(s: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_str(s.trim(), "%d-%b-%Y %H:%M:%S %z").ok().map(|d| d.with_timezone(&Utc))
}

/// Thu, 4 Dec 2026 09:41:00 +0100 (CET)
pub fn parse_header_date(s: &str) -> Option<DateTime<Utc>> {
    let mut t = s.trim();
    if let Some(paren) = t.find(" (") {
        t = &t[..paren];
    }
    ["%a, %d %b %Y %H:%M:%S %z", "%d %b %Y %H:%M:%S %z", "%a, %d %b %Y %H:%M %z"]
        .iter()
        .find_map(|f| DateTime::parse_from_str(t, f).ok())
        // Zones by name (GMT, EST), which DateFormatter's Z also reads.
        .or_else(|| DateTime::parse_from_rfc2822(t).ok())
        .map(|d| d.with_timezone(&Utc))
}

/// =?UTF-8?B?...?= and =?ISO-8859-1?Q?...?= in headers (RFC 2047), as MIME.swift's EncodedWords.
/// shortcut: only UTF-8 and the Western charsets are decoded, others stay as sent; move to the
/// mail-parser crate's header decoding when bodies are parsed with it.
pub fn decode_encoded_words(s: &str) -> String {
    let mut out = String::new();
    let mut rest = s;
    let mut after_word = false;
    while let Some(start) = rest.find("=?") {
        let Some((charset, mode, text, len)) = encoded_word(&rest[start..]) else {
            out.push_str(&rest[..start + 2]);
            rest = &rest[start + 2..];
            after_word = false;
            continue;
        };
        let gap = &rest[..start];
        // Whitespace between two encoded words is dropped (RFC 2047 §6.2).
        if !(after_word && gap.trim().is_empty()) {
            out.push_str(gap);
        }
        let bytes = if mode == 'B' {
            let padded = format!("{text}{}", "=".repeat((4 - text.len() % 4) % 4));
            base64::engine::general_purpose::STANDARD.decode(padded).ok()
        } else {
            Some(quoted_printable_header(text.as_bytes()))
        };
        let word = &rest[start..start + len];
        out.push_str(&bytes.and_then(|b| charset_string(&b, charset)).unwrap_or_else(|| word.to_string()));
        rest = &rest[start + len..];
        after_word = true;
    }
    out.push_str(rest);
    out
}

/// `=?charset?B|Q?text?=` at the start of `s`: its parts and length.
fn encoded_word(s: &str) -> Option<(&str, char, &str, usize)> {
    let body = &s[2..];
    let q1 = body.find('?')?;
    let charset = &body[..q1];
    let mode = body[q1 + 1..].chars().next()?.to_ascii_uppercase();
    if charset.is_empty() || !matches!(mode, 'B' | 'Q') || body.as_bytes().get(q1 + 2) != Some(&b'?') {
        return None;
    }
    let text_start = q1 + 3;
    let text_len = body[text_start..].find('?')?;
    if !body[text_start + text_len..].starts_with("?=") {
        return None;
    }
    Some((charset, mode, &body[text_start..text_start + text_len], 2 + text_start + text_len + 2))
}

fn quoted_printable_header(bytes: &[u8]) -> Vec<u8> {
    let hex = |b: u8| (b as char).to_digit(16).map(|d| d as u8);
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b'='
            && i + 2 < bytes.len()
            && let (Some(hi), Some(lo)) = (hex(bytes[i + 1]), hex(bytes[i + 2]))
        {
            out.push(hi << 4 | lo);
            i += 3;
            continue;
        }
        out.push(if b == b'_' { b' ' } else { b }); // _ is a space in headers
        i += 1;
    }
    out
}

fn charset_string(data: &[u8], charset: &str) -> Option<String> {
    let name = charset.trim_matches(|c| c == '"' || c == ' ').to_lowercase();
    let utf8_label = name.is_empty() || name == "utf-8" || name == "utf8";
    let western = ["us-ascii", "ascii", "iso-8859-1", "latin1", "iso-8859-15", "windows-1252", "cp1252"].contains(&name.as_str());
    if utf8_label {
        return Some(String::from_utf8_lossy(data).into_owned());
    }
    if western {
        // Mislabelled UTF-8 is common; otherwise read the bytes as Latin-1.
        return Some(String::from_utf8(data.to_vec()).unwrap_or_else(|_| latin1(data)));
    }
    None
}
