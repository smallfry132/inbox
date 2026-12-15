//! A mail being written and its RFC 5322 form, drafts, recipients, snippets and the outbox
//! (port of OutgoingMessage.swift, Draft.swift, Recipients.swift, Snippets.swift and MailDB's OutboxItem).

mod draft;
pub mod recipients;
pub mod snippets;
#[cfg(test)]
mod tests;

pub use draft::Draft;
pub use snippets::{MailTemplate, Snippet};

use std::fmt;
use std::path::PathBuf;

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use chrono::{DateTime, Local, Utc};
use serde::{Deserialize, Serialize};

use crate::message::{Address, MessageSummary};
use crate::reading::preview;

/// A mail being sent: what the compose window holds, turned into RFC 5322 bytes at the moment it goes out.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OutgoingMessage {
    pub from: Address,
    pub to: Vec<Address>,
    pub cc: Vec<Address>,
    pub bcc: Vec<Address>,
    pub subject: String,
    pub body: String,
    /// The Message-ID of the mail answered, so threads stay together.
    pub in_reply_to: Option<String>,
    pub references: Vec<String>,
    /// Chosen when the mail is queued, so a retry sends the same one.
    pub message_id: String,
    /// An invitation answer (iCalendar REPLY or COUNTER) sent beside the text.
    #[serde(default)]
    pub calendar_reply: Option<String>,
    /// Files sent along, read when the mail goes out. Optional so Outbox items saved before
    /// attachments existed still load.
    #[serde(default)]
    pub attachments: Option<Vec<PathBuf>>,
}

/// Why a mail can't go out.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Problem {
    NoRecipient,
    BadAddress(String),
    MissingAttachment(String),
}

impl fmt::Display for Problem {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Problem::NoRecipient => f.write_str("Add at least one recipient."),
            Problem::BadAddress(a) => write!(f, "\u{201C}{a}\u{201D} isn't an email address."),
            Problem::MissingAttachment(name) => write!(f, "\u{201C}{name}\u{201D} can't be read any more. Attach it again."),
        }
    }
}

impl std::error::Error for Problem {}

impl OutgoingMessage {
    /// A new mail with a fresh Message-ID on the sender's domain; set cc, bcc and the rest after.
    pub fn new(from: Address, to: Vec<Address>, subject: impl Into<String>, body: impl Into<String>) -> Self {
        let domain = from.email.split('@').rfind(|s| !s.is_empty()).unwrap_or("inbox.local").to_string();
        OutgoingMessage {
            from,
            to,
            cc: vec![],
            bcc: vec![],
            subject: subject.into(),
            body: body.into(),
            in_reply_to: None,
            references: vec![],
            message_id: format!("<{}@{domain}>", uuid::Uuid::new_v4()),
            calendar_reply: None,
            attachments: None,
        }
    }

    /// Everyone the server is asked to deliver to; Bcc included, never written in a header.
    pub fn recipients(&self) -> Vec<String> {
        self.to.iter().chain(&self.cc).chain(&self.bcc).map(|a| a.email.clone()).collect()
    }

    /// Refuses what would break the mail or smuggle headers into it.
    pub fn validate(&self) -> Result<(), Problem> {
        if self.recipients().is_empty() {
            return Err(Problem::NoRecipient);
        }
        match std::iter::once(&self.from).chain(&self.to).chain(&self.cc).chain(&self.bcc).find(|a| !is_address(&a.email)) {
            Some(a) => Err(Problem::BadAddress(a.email.clone())),
            None => Ok(()),
        }
    }

    /// The mail as sent: headers, then the text as UTF-8 in base64, which survives every server unchanged.
    /// `draft`: for the Drafts folder, so it may have no recipient yet, and keeps its Bcc.
    pub fn rfc822(&self, date: DateTime<Utc>, draft: bool) -> Result<Vec<u8>, Problem> {
        if !draft {
            self.validate()?;
        }
        let list = |l: &[Address]| l.iter().map(header).collect::<Vec<_>>().join(", ");
        let mut h = vec![format!("From: {}", header(&self.from))];
        if !self.to.is_empty() {
            h.push(format!("To: {}", list(&self.to)));
        }
        if !self.cc.is_empty() {
            h.push(format!("Cc: {}", list(&self.cc)));
        }
        // Only in the draft kept in your own Drafts folder, so another device finds it; never in what's sent.
        if draft && !self.bcc.is_empty() {
            h.push(format!("Bcc: {}", list(&self.bcc)));
        }
        h.push(format!("Subject: {}", encoded_subject(&self.subject)));
        h.push(format!("Date: {}", date.with_timezone(&Local).format("%a, %-d %b %Y %H:%M:%S %z")));
        h.push(format!("Message-ID: {}", clean(&self.message_id)));
        if let Some(id) = &self.in_reply_to {
            h.push(format!("In-Reply-To: {}", clean(id)));
        }
        if !self.references.is_empty() {
            h.push(format!("References: {}", self.references.iter().map(|r| clean(r)).collect::<Vec<_>>().join(" ")));
        }
        h.push("MIME-Version: 1.0".into());
        let text = format!("Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n{}\r\n", base64_text(&self.body));
        let mut content = text.clone();
        if let Some(ics) = &self.calendar_reply {
            // Calendar apps read the text/calendar part; everyone else, the text.
            let calendar = format!(
                "Content-Type: text/calendar; charset=utf-8; method={}\r\nContent-Transfer-Encoding: base64\r\n\r\n{}\r\n",
                method(ics),
                base64_text(ics)
            );
            content = multipart("alternative", &[text, calendar]);
        }
        let files = self.attachments.iter().flatten().map(|p| attachment_part(p)).collect::<Result<Vec<_>, _>>()?;
        if !files.is_empty() {
            content = multipart("mixed", &[vec![content], files].concat());
        }
        Ok(format!("{}\r\n{content}", h.join("\r\n")).into_bytes())
    }

    /// The draft for answering `original`: to its sender, or with `all`, to everyone on it but you.
    pub fn reply(original: &MessageSummary, original_text: &str, me: &Address, all: bool) -> Self {
        let mine = me.email.to_lowercase();
        let sender = original.from.email.to_lowercase();
        let others = || original.to.iter().filter(|a| a.email.to_lowercase() != mine);
        let cc = if all { others().filter(|a| a.email.to_lowercase() != sender).cloned().collect() } else { vec![] };
        let mut to: Vec<Address> = [original.from.clone()].into_iter().filter(|a| a.email.to_lowercase() != mine).collect();
        if to.is_empty() {
            to = others().cloned().collect();
        }
        let subject =
            if original.subject.to_lowercase().starts_with("re:") { original.subject.clone() } else { format!("Re: {}", original.subject) };
        let ids: Vec<String> = if original.message_id.is_empty() { vec![] } else { vec![original.message_id.clone()] };
        let mut m = OutgoingMessage::new(me.clone(), to, subject, format!("\n\n{}", quote(original, original_text)));
        m.cc = cc;
        m.in_reply_to = ids.first().cloned();
        m.references = ids;
        m
    }

    pub fn forward(original: &MessageSummary, original_text: &str, me: &Address) -> Self {
        let subject =
            if original.subject.to_lowercase().starts_with("fwd:") { original.subject.clone() } else { format!("Fwd: {}", original.subject) };
        let header = format!(
            "---------- Forwarded message ----------\nFrom: {} <{}>\nDate: {}\nSubject: {}",
            original.from.display(),
            original.from.email,
            abbreviated(original.date),
            original.subject
        );
        OutgoingMessage::new(me.clone(), vec![], subject, format!("\n\n{header}\n\n{}", preview::clean(original_text)))
    }

    /// "-- " on its own line: mail apps know what follows is a signature.
    pub const SIGNATURE_MARK: &str = "\n\n-- \n";

    /// The signature under what you'll write: above a quote or a forward, after text a mailto: link filled in.
    pub fn signed(body: &str, signature: &str) -> String {
        if signature.is_empty() {
            return body.to_string();
        }
        let block = format!("{}{signature}", Self::SIGNATURE_MARK);
        if body.is_empty() || body.starts_with("\n\n") { block + body } else { format!("{body}{block}") }
    }
}

/// Foundation's `.abbreviated` date, `.shortened` time, as en_US shows it: "Dec 15, 2026 at 3:04 PM".
/// shortcut: always en_US and the computer's time zone; follow the system locale when the app gets one.
fn abbreviated(date: DateTime<Utc>) -> String {
    date.with_timezone(&Local).format("%b %-d, %Y at %-I:%M %p").to_string()
}

fn quote(m: &MessageSummary, text: &str) -> String {
    let intro = format!("On {}, {} wrote:", abbreviated(m.date), m.from.display());
    // As people read it: newsletters' "&#847;&zwnj;" padding and runs of blank lines gone.
    let cleaned = preview::clean(text);
    let lines: Vec<String> = cleaned
        .split(['\n', '\r', '\u{0B}', '\u{0C}', '\u{85}', '\u{2028}', '\u{2029}'])
        .map(|l| if l.is_empty() { ">".to_string() } else { format!("> {l}") })
        .collect();
    format!("{intro}\n{}", lines.join("\n"))
}

pub(crate) fn is_address(s: &str) -> bool {
    let parts: Vec<&str> = s.split('@').collect();
    let [local, domain] = parts.as_slice() else { return false };
    if local.is_empty() || !domain.contains('.') || domain.starts_with('.') || domain.ends_with('.') {
        return false;
    }
    !s.chars().any(|c| (c as u32) < 0x21 || matches!(c, '<' | '>' | ',' | '"' | '(' | ')' | ';'))
}

/// Parts (each its own headers, a blank line, the body) under one boundary.
fn multipart(kind: &str, parts: &[String]) -> String {
    let boundary = format!("inbox-{}", uuid::Uuid::new_v4().to_string().to_uppercase());
    let body: String = parts.iter().map(|p| format!("--{boundary}\r\n{p}")).collect();
    format!("Content-Type: multipart/{kind}; boundary=\"{boundary}\"\r\n\r\n{body}--{boundary}--\r\n")
}

/// A file as a base64 part. The name in RFC 2231 form, and the older quoted form for mail apps that only read that.
/// shortcut: the name isn't NFC-composed as on the Mac (no normalization crate); add one if decomposed names show up.
fn attachment_part(path: &std::path::Path) -> Result<String, Problem> {
    let name = clean(&path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default());
    let data = std::fs::read(path).map_err(|_| Problem::MissingAttachment(name.clone()))?;
    let ext = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let quoted = if name.is_ascii() { escaped(&name) } else { encoded_words(&name).replace("\r\n ", " ") };
    let encoded: String = name
        .bytes()
        .map(|b| if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") })
        .collect();
    Ok(format!(
        "Content-Type: {}; name=\"{quoted}\"\r\nContent-Disposition: attachment; filename=\"{quoted}\"; filename*=UTF-8''{encoded}\r\nContent-Transfer-Encoding: base64\r\n\r\n{}\r\n",
        mime_type(&ext),
        wrapped_base64(&data)
    ))
}

/// The MIME type for a file extension (the Mac asks UTType).
/// shortcut: the common types only; anything else goes as application/octet-stream.
fn mime_type(ext: &str) -> &'static str {
    match ext {
        "pdf" => "application/pdf",
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "heic" => "image/heic",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        "txt" => "text/plain",
        "html" | "htm" => "text/html",
        "csv" => "text/csv",
        "ics" => "text/calendar",
        "json" => "application/json",
        "zip" => "application/zip",
        "doc" => "application/msword",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls" => "application/vnd.ms-excel",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt" => "application/vnd.ms-powerpoint",
        "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "mp3" => "audio/mpeg",
        "mp4" => "video/mp4",
        "mov" => "video/quicktime",
        _ => "application/octet-stream",
    }
}

/// The METHOD line of an iCalendar text, for the part's Content-Type.
fn method(ics: &str) -> String {
    let value = ics
        .split(['\n', '\r'])
        .find(|l| l.to_uppercase().starts_with("METHOD:"))
        .map(|l| l.chars().skip(7).collect::<String>().trim().to_uppercase())
        .unwrap_or_else(|| "REPLY".into());
    if !value.is_empty() && value.chars().all(|c| c.is_alphabetic() || c == '-') { value } else { "REPLY".into() }
}

/// Base64 in lines of 76, CRLF between them, as Foundation's `.lineLength76Characters`.
fn wrapped_base64(data: &[u8]) -> String {
    let all = STANDARD.encode(data);
    all.as_bytes().chunks(76).map(|c| std::str::from_utf8(c).unwrap_or_default()).collect::<Vec<_>>().join("\r\n")
}

fn base64_text(s: &str) -> String {
    wrapped_base64(s.replace("\r\n", "\n").replace('\n', "\r\n").as_bytes())
}

/// Header text can never carry a line break of its own.
fn clean(s: &str) -> String {
    s.chars().filter(|c| !matches!(c, '\r' | '\n' | '\0')).collect()
}

fn escaped(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn header(a: &Address) -> String {
    let name = clean(&a.name);
    let name = name.trim_matches(|c: char| c.is_whitespace() && c != '\n' && c != '\r');
    if name.is_empty() {
        format!("<{}>", a.email)
    } else if name.is_ascii() {
        format!("\"{}\" <{}>", escaped(name), a.email)
    } else {
        format!("{} <{}>", encoded_words(name), a.email)
    }
}

fn encoded_subject(s: &str) -> String {
    let subject = clean(s);
    if subject.is_ascii() && subject.chars().count() <= 900 { subject } else { encoded_words(&subject) }
}

/// =?UTF-8?B?…?= words of at most 45 bytes each (75 characters encoded), split between characters,
/// folded onto new lines.
fn encoded_words(s: &str) -> String {
    let mut words: Vec<String> = vec![];
    let mut chunk = String::new();
    for ch in s.chars() {
        if !chunk.is_empty() && chunk.len() + ch.len_utf8() > 45 {
            words.push(std::mem::take(&mut chunk));
        }
        chunk.push(ch);
    }
    if !chunk.is_empty() {
        words.push(chunk);
    }
    words.iter().map(|w| format!("=?UTF-8?B?{}?=", STANDARD.encode(w))).collect::<Vec<_>>().join("\r\n ")
}

/// "Mara <mara@x.se>, jo@y.de; Kenji" → addresses; what isn't one is kept as typed, for validate() to name.
/// (Swift's `AddressList.parse`.)
pub fn parse_address_list(typed: &str) -> Vec<Address> {
    split_addresses(typed)
        .iter()
        .filter_map(|piece| {
            let p = piece.trim_matches(|c: char| c.is_whitespace() && c != '\n' && c != '\r');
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

/// Splits at , ; and line breaks, but not inside "…" or <…>, nor in a name before its address
/// ("Doe, John <j@x.com>" stays one).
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

/// A mail waiting to go out, and how its tries went (MailDB.swift's OutboxItem).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OutboxItem {
    pub id: String,
    pub account: String,
    pub message: OutgoingMessage,
    pub send_after: DateTime<Utc>,
    pub attempts: u32,
    pub last_error: Option<String>,
    /// Stopped after a refusal that retrying won't fix; waits for the person.
    pub failed: bool,
}

impl OutboxItem {
    pub fn new(account: impl Into<String>, message: OutgoingMessage, send_after: DateTime<Utc>) -> Self {
        OutboxItem { id: message.message_id.clone(), account: account.into(), message, send_after, attempts: 0, last_error: None, failed: false }
    }
}
