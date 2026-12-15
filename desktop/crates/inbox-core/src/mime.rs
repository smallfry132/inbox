//! Reading a raw mail: headers, charsets, text, HTML, attachments. Port of MIME.swift (with
//! EncodedWords and QuotedPrintable), the MailAuth part of Reading.swift and Unsubscribe (Safety.swift).
//!
//! The structure is walked by hand, as the Swift does, not with `mail-parser`: the Swift tests pin
//! its quirks (raw Latin-1 headers, cut-short multiparts, mislabelled charsets). `mail-parser`
//! only supplies the charset tables.

pub mod auth;
pub mod unsubscribe;

use base64::Engine;
use fancy_regex::Regex;
use mail_parser::decoders::charsets::Charset;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::LazyLock;

pub use auth::{AuthResult, Verdict};
pub use unsubscribe::Unsubscribe;

/// What a mail shows: the first text/plain part, or text/html with the tags taken out, decoded from its
/// transfer encoding and charset. Attachments are listed by name. JSON field names match the Swift app's.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Body {
    /// Plain text: the text/plain part, or the HTML with its tags taken out.
    pub text: String,
    /// The text/html part as the sender wrote it, when there is one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub html: Option<String>,
    #[serde(default)]
    pub attachments: Vec<String>,
    /// What the receiving provider found about the sender, when it said.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub auth: Option<AuthResult>,
    /// The first text/calendar part (an invitation), as text.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub calendar: Option<String>,
    /// How to leave the mailing list it came from, when it says.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unsubscribe: Option<Unsubscribe>,
    /// Signed or encrypted with S/MIME. Always None from `body`: S/MIME isn't ported yet.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub smime: Option<Smime>,
}

/// SMIME.swift's stored value, kept so the JSON round-trips; nothing here detects or checks S/MIME yet.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Smime {
    pub kind: SmimeKind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub check: Option<SmimeCheck>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub signer: Option<String>,
    #[serde(default)]
    pub opened: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmimeKind {
    Signed,
    Encrypted,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SmimeCheck {
    Valid,
    Untrusted,
    Broken,
    NoKey,
}

/// The patterns are constants: a bad one is a bug, caught by the tests.
pub(crate) fn re(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

/// Foundation's `.newlines`: a line ends at any of these, "\r\n" counting as two.
pub(crate) fn is_newline(c: char) -> bool {
    matches!(c, '\n' | '\u{0B}' | '\u{0C}' | '\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

static UNFOLD: LazyLock<Regex> = LazyLock::new(|| re(r"\r?\n[ \t]+"));

/// Header lines unfolded: "Name: value" per line, the header block read as UTF-8 or raw Latin-1.
pub(crate) fn unfolded_header_lines(head: &[u8]) -> Vec<String> {
    let text = UNFOLD.replace_all(&string(head, ""), " ").into_owned();
    text.split(is_newline).map(str::to_string).collect()
}

/// Where the header block ends: the first "\r\n\r\n", else the first "\n\n".
fn header_split(raw: &[u8]) -> Option<(usize, usize)> {
    find(raw, b"\r\n\r\n").map(|i| (i, i + 4)).or_else(|| find(raw, b"\n\n").map(|i| (i, i + 2)))
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w == needle)
}

/// Reads a raw mail for showing.
pub fn body(raw: &[u8]) -> Body {
    let mut plain = None;
    let mut html = None;
    let mut attachments = Vec::new();
    let mut calendar = None;
    Part::new(raw).walk(&mut |p| {
        let ty = p.content_type().to_lowercase();
        let filename = p.filename();
        let is_ics = ty == "text/calendar"
            || ty == "application/ics"
            || filename.as_ref().is_some_and(|n| n.to_lowercase().ends_with(".ics"));
        if is_ics && calendar.is_none() {
            calendar = Some(p.decoded_text());
        }
        if let Some(name) = filename {
            if !is_signature_file(&name) {
                attachments.push(name);
            }
            return;
        }
        if is_ics {
            return;
        }
        if ty == "text/plain" && plain.is_none() {
            plain = Some(p.decoded_text());
        }
        if ty == "text/html" && html.is_none() {
            html = Some(p.decoded_text());
        }
    });
    let text = plain.or_else(|| html.as_deref().map(strip_html)).unwrap_or_default();
    Body {
        text: text.trim().to_string(),
        html,
        attachments,
        auth: Some(auth::check(raw)),
        calendar,
        unsubscribe: Unsubscribe::parse(raw),
        smime: None, // shortcut: S/MIME (SMIME.swift) isn't ported, port `SMIME.kind(of:)` here when it is.
    }
}

/// SMIME.isSignatureFile: the signature travels as a file nobody needs to see.
fn is_signature_file(name: &str) -> bool {
    let n = name.to_lowercase();
    n.ends_with(".p7s") || n == "smime.p7m"
}

/// The bytes of the attachment called `name`, decoded.
pub fn attachment(name: &str, raw: &[u8]) -> Option<Vec<u8>> {
    let mut found = None;
    Part::new(raw).walk(&mut |p| {
        if found.is_none() && p.filename().as_deref() == Some(name) {
            found = Some(p.decoded());
        }
    });
    found
}

/// A name safe to write in a folder of its own: no path, no hidden file, nothing a file system refuses, never empty.
pub fn safe_file_name(name: &str) -> String {
    let slashed = name.replace('\\', "/");
    let last = slashed.split('/').rfind(|s| !s.is_empty()).unwrap_or("");
    // Beyond the Mac's ":": what Windows refuses in a file name, so an attachment saves there too.
    let clean: String = last.chars().filter(|&c| c as u32 >= 0x20 && !":<>\"|?*".contains(c)).collect();
    // Swift counts 200 graphemes; chars are close enough for a file name.
    let clean: String = clean.trim_start_matches('.').chars().take(200).collect();
    // Windows drops a name's trailing dots and spaces itself, and keeps device names (CON, NUL, COM1…).
    let clean = clean.trim().trim_end_matches(['.', ' ']);
    if clean.is_empty() {
        return "attachment".to_string();
    }
    let stem = clean.split('.').next().unwrap_or("").to_ascii_uppercase();
    let device = ["CON", "PRN", "AUX", "NUL"].contains(&stem.as_str())
        || (stem.len() == 4 && (stem.starts_with("COM") || stem.starts_with("LPT")) && stem.as_bytes()[3].is_ascii_digit());
    if device { format!("_{clean}") } else { clean.to_string() }
}

/// Text in its charset, without the two ways it turns into "Ã¤" soup: UTF-8 labelled Latin-1 (it's read
/// as UTF-8 when it is valid UTF-8 with non-ASCII in it), and UTF-8 cut short by a partial fetch or
/// with a stray bad byte (read as UTF-8 anyway, the bad bytes alone as U+FFFD, not all of it as Latin-1).
pub fn string(data: &[u8], charset: &str) -> String {
    let name = charset.trim_matches(['"', ' ']).to_lowercase();
    let utf8_label = name.is_empty() || name == "utf-8" || name == "utf8";
    let western = ["us-ascii", "ascii", "iso-8859-1", "latin1", "iso-8859-15", "windows-1252", "cp1252"].contains(&name.as_str());
    if (utf8_label || western)
        && let Some(s) = strict_utf8(data)
        && (!western || !s.is_ascii())
    {
        return s;
    }
    // Labels as WHATWG reads them: "iso-8859-1" is Windows-1252 (Foundation keeps 0x80–0x9F as controls).
    if !utf8_label && let Some(cs) = Charset::from_label(name.as_bytes()) {
        return cs.decode(data).into_owned();
    }
    if utf8_label && let Some(s) = mostly_utf8(data) {
        return s;
    }
    strict_utf8(data).unwrap_or_else(|| Charset::Windows1252.decode(data).into_owned())
}

/// Valid UTF-8, allowing one character cut off at the very end.
fn strict_utf8(data: &[u8]) -> Option<String> {
    (0..=3)
        .filter(|&cut| cut == 0 || data.len() > cut)
        .find_map(|cut| std::str::from_utf8(&data[..data.len() - cut]).ok())
        .map(str::to_string)
}

/// UTF-8 with a few bad bytes (at most one in 200 characters): those alone become U+FFFD.
fn mostly_utf8(data: &[u8]) -> Option<String> {
    let s = String::from_utf8_lossy(data).into_owned();
    let bad = s.chars().filter(|&c| c == '\u{FFFD}').count();
    (bad * 200 <= s.chars().count().max(1)).then_some(s)
}

static STRIP_BLOCKS: LazyLock<Regex> = LazyLock::new(|| re(r"(?is)<(script|style|head)[^>]*>.*?</\1>"));
static STRIP_BREAKS: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)<br\s*/?>|</p>|</div>|</tr>|</h\d>"));
static STRIP_TAGS: LazyLock<Regex> = LazyLock::new(|| re(r"<[^>]+>"));
static STRIP_GAPS: LazyLock<Regex> = LazyLock::new(|| re(r"\n[ \t]*\n[\s]*"));

/// HTML as plain text: no head, scripts or styles, a line break per block, a few entities.
pub fn strip_html(html: &str) -> String {
    let mut s = STRIP_BLOCKS.replace_all(html, "").into_owned();
    s = STRIP_BREAKS.replace_all(&s, "\n").into_owned();
    s = STRIP_TAGS.replace_all(&s, "").into_owned();
    for (k, v) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
        s = s.replace(k, v);
    }
    STRIP_GAPS.replace_all(&s, "\n\n").into_owned()
}

/// =?UTF-8?B?...?= and =?koi8-r?Q?...?= in headers (RFC 2047).
pub fn decode_encoded_words(s: &str) -> String {
    static WORD: LazyLock<Regex> = LazyLock::new(|| re(r"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="));
    let mut out = String::new();
    let mut last = 0;
    for caps in WORD.captures_iter(s).flatten() {
        let m = caps.get(0).expect("whole match");
        let gap = &s[last..m.start()];
        // Whitespace between two encoded words is dropped (RFC 2047 §6.2).
        if !(last > 0 && gap.trim().is_empty()) {
            out += gap;
        }
        let charset = &caps[1];
        let text = &caps[3];
        let bytes = if caps[2].eq_ignore_ascii_case("B") { base64_padded(text) } else { Some(quoted_printable(text.as_bytes(), true)) };
        match bytes {
            Some(b) => out += &string(&b, charset),
            None => out += m.as_str(),
        }
        last = m.end();
    }
    out + &s[last..]
}

/// Foundation's `Data(base64Encoded:)` after padding: None on anything that isn't base64.
fn base64_padded(s: &str) -> Option<Vec<u8>> {
    static LENIENT: base64::engine::GeneralPurpose = base64::engine::GeneralPurpose::new(
        &base64::alphabet::STANDARD,
        base64::engine::GeneralPurposeConfig::new()
            .with_decode_allow_trailing_bits(true)
            .with_decode_padding_mode(base64::engine::DecodePaddingMode::Indifferent),
    );
    let padded = format!("{s}{}", "=".repeat((4 - s.chars().count() % 4) % 4));
    LENIENT.decode(padded).ok()
}

/// Quoted-printable on the bytes as they came: a body that carries raw 8-bit bytes (against the rules, but
/// common) keeps them as they are. In headers (`header`), "_" is a space.
pub fn quoted_printable(bytes: &[u8], header: bool) -> Vec<u8> {
    let hex = |b: u8| (b as char).to_digit(16).map(|d| d as u8);
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b'=' {
            if bytes.get(i + 1) == Some(&b'\n') {
                i += 2; // soft break \n
                continue;
            }
            if bytes.get(i + 1..i + 3) == Some(b"\r\n") {
                i += 3;
                continue;
            }
            if let (Some(hi), Some(lo)) = (bytes.get(i + 1).and_then(|&c| hex(c)), bytes.get(i + 2).and_then(|&c| hex(c))) {
                out.push(hi << 4 | lo);
                i += 3;
                continue;
            }
        }
        out.push(if header && b == b'_' { b' ' } else { b });
        i += 1;
    }
    out
}

/// One MIME part: its headers (names lowercased, the last of a name winning) and its raw body.
#[derive(Clone, Debug, Default)]
pub struct Part {
    pub headers: HashMap<String, String>,
    pub body: Vec<u8>,
}

impl Part {
    pub fn new(raw: &[u8]) -> Part {
        let (head, body) = match header_split(raw) {
            Some((end, start)) => (&raw[..end], raw[start..].to_vec()),
            None => (raw, Vec::new()),
        };
        let mut headers = HashMap::new();
        // UTF-8, or raw Latin-1 from an old mailer (not every header is encoded as it should be).
        for line in unfolded_header_lines(head) {
            let Some((name, value)) = line.split_once(':') else { continue };
            headers.insert(name.to_lowercase(), value.trim_matches([' ', '\t']).to_string());
        }
        Part { headers, body }
    }

    /// "text/plain" from "text/plain; charset=utf-8"; text/plain when it doesn't say.
    pub fn content_type(&self) -> String {
        let header = self.headers.get("content-type").map_or("text/plain", String::as_str);
        header.split(';').find(|s| !s.is_empty()).map_or("text/plain", |s| s.trim_matches([' ', '\t'])).to_string()
    }

    /// A parameter of a header ("charset" of "content-type"), unquoted; RFC 2231 `name*=UTF-8''…` decoded.
    pub fn parameter(&self, name: &str, header: &str) -> Option<String> {
        let value = self.headers.get(header)?;
        for piece in value.split(';').filter(|s| !s.is_empty()).skip(1) {
            let Some((k, v)) = piece.split_once('=') else { continue };
            let (k, v) = (k.trim_matches([' ', '\t']), v.trim_matches([' ', '\t']));
            if k.is_empty() || v.is_empty() {
                continue;
            }
            let key = k.to_lowercase();
            if key == name || key == format!("{name}*") {
                let value = v.trim_matches('"');
                if k.ends_with('*')
                    && let Some(q) = value.find("''")
                {
                    return Some(percent_decoded(&value[q + 2..]).unwrap_or_else(|| value.to_string()));
                }
                return Some(value.replace("\\\"", "\"").replace("\\\\", "\\"));
            }
        }
        None
    }

    /// The attachment's name, when this part is one.
    pub fn filename(&self) -> Option<String> {
        let disposition = self.headers.get("content-disposition").map(|d| d.to_lowercase()).unwrap_or_default();
        let name = self.parameter("filename", "content-disposition").or_else(|| self.parameter("name", "content-type"));
        if disposition.starts_with("attachment") || (name.is_some() && !self.content_type().to_lowercase().starts_with("text/")) {
            return Some(decode_encoded_words(name.as_deref().unwrap_or("attachment")));
        }
        None
    }

    /// The body without its transfer encoding.
    pub fn decoded(&self) -> Vec<u8> {
        match self.headers.get("content-transfer-encoding").map(|e| e.to_lowercase()).as_deref() {
            Some("base64") => {
                let clean: String = String::from_utf8_lossy(&self.body).split(char::is_whitespace).collect();
                base64_padded(&clean).unwrap_or_default()
            }
            Some("quoted-printable") => quoted_printable(&self.body, false),
            _ => self.body.clone(),
        }
    }

    pub fn decoded_text(&self) -> String {
        string(&self.decoded(), self.parameter("charset", "content-type").as_deref().unwrap_or("utf-8"))
    }

    /// Visits every leaf part, depth first.
    pub fn walk(&self, visit: &mut dyn FnMut(&Part)) {
        let boundary = if self.content_type().to_lowercase().starts_with("multipart/") { self.parameter("boundary", "content-type") } else { None };
        let Some(boundary) = boundary else {
            visit(self);
            return;
        };
        let delimiter = format!("--{boundary}").into_bytes();
        let mut pieces = Vec::new();
        let mut rest = &self.body[..];
        while let Some(i) = find(rest, &delimiter) {
            pieces.push(&rest[..i]);
            rest = &rest[i + delimiter.len()..];
        }
        let without_breaks = |p: &[u8]| -> Vec<u8> { p.iter().copied().skip_while(|&b| b == b'\r' || b == b'\n').collect() };
        // pieces[0] is the preamble; the last after "--" is the epilogue.
        for piece in pieces.iter().skip(1) {
            let p = without_breaks(piece);
            if p.starts_with(b"--") {
                break;
            }
            Part::new(&p).walk(visit);
        }
        // A body cut short by a partial fetch has no closing delimiter.
        if !pieces.is_empty() && !rest.is_empty() && !rest.starts_with(b"--") {
            Part::new(&without_breaks(rest)).walk(visit);
        }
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

#[cfg(test)]
mod tests {
    use super::*;

    const UMLAUTS: &str = "Grüße aus Köln: Straße, Bäcker, Öl.";

    fn latin1(s: &str) -> Vec<u8> {
        s.chars().map(|c| u8::try_from(c as u32).expect("Latin-1")).collect()
    }

    // CharsetTests.swift

    #[test]
    fn utf8_cut_short_stays_utf8() {
        let mut data = UMLAUTS.as_bytes().to_vec();
        data.push(0xC3); // the first byte of an "ä", the rest cut off by a partial fetch
        assert_eq!(string(&data, "utf-8"), UMLAUTS);
    }

    #[test]
    fn utf8_labelled_latin1_is_read_as_utf8() {
        assert_eq!(string(UMLAUTS.as_bytes(), "iso-8859-1"), UMLAUTS);
        assert_eq!(string(UMLAUTS.as_bytes(), "windows-1252"), UMLAUTS);
    }

    #[test]
    fn real_latin1_stays_latin1() {
        let latin = latin1(UMLAUTS);
        assert_eq!(string(&latin, "iso-8859-1"), UMLAUTS);
        // Unlabelled Latin-1 (not valid UTF-8): Windows-1252, which also has € and curly quotes.
        assert_eq!(string(&latin, ""), UMLAUTS);
        assert_eq!(string(&[0x80, 0x20, 0x93, 0x61, 0x94], ""), "€ “a”");
    }

    #[test]
    fn a_stray_bad_byte_doesnt_turn_everything_to_soup() {
        let mut data = format!("{UMLAUTS} {}", "Ä".repeat(200)).into_bytes();
        data.insert(10, 0xFF);
        let s = string(&data, "utf-8");
        assert!(s.contains("Köln") && s.contains("Bäcker") && !s.contains('Ã'));
    }

    #[test]
    fn raw_latin1_header_is_read_right() {
        let mut raw = b"From: J".to_vec();
        raw.push(0xFC);
        raw.extend_from_slice(b"rgen <j@x.example>\r\nSubject: Gr");
        raw.extend_from_slice(&[0xFC, 0xDF]);
        raw.extend_from_slice(b"e\r\n\r\nHallo");
        let part = Part::new(&raw);
        assert_eq!(part.headers["subject"], "Grüße");
        assert_eq!(part.headers["from"], "Jürgen <j@x.example>");
    }

    #[test]
    fn quoted_printable_keeps_raw_8bit_bytes() {
        // "Grüße" with the ü and ß as raw Latin-1 bytes, as some senders put them.
        let raw = [b'G', b'r', 0xFC, 0xDF, b'e'];
        assert_eq!(quoted_printable(&raw, false), raw);
        assert_eq!(quoted_printable(b"a=3Db=C3=A4", false), "a=bä".as_bytes());
    }

    // CoreTests.swift: MIMETests

    #[test]
    fn encoded_words_q_and_join() {
        assert_eq!(decode_encoded_words("=?ISO-8859-1?Q?Gr=FC=DFe?= =?UTF-8?Q?_aus_Berlin?="), "Grüße aus Berlin");
        assert_eq!(decode_encoded_words("Plain subject"), "Plain subject");
    }

    #[test]
    fn prefers_plain_text_part() {
        let raw = "Content-Type: multipart/alternative; boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/plain; charset=utf-8\r\n\
                   Content-Transfer-Encoding: quoted-printable\r\n\r\nHello =E2=80=94 code 482913\r\n--b1\r\n\
                   Content-Type: text/html\r\n\r\n<p>Hello</p>\r\n--b1--";
        let b = body(raw.as_bytes());
        assert_eq!(b.text, "Hello — code 482913");
        assert!(b.html.as_deref().is_some_and(|h| h.contains("<p>Hello</p>")));
    }

    #[test]
    fn lists_attachments_and_strips_html() {
        let raw = "Content-Type: multipart/mixed; boundary=XX\r\n\r\n--XX\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\
                   <html><head><style>p{}</style></head><body><p>Hi&nbsp;there</p><p>Second</p></body></html>\r\n--XX\r\n\
                   Content-Type: application/pdf; name=\"floor-plan.pdf\"\r\nContent-Disposition: attachment; filename=\"floor-plan.pdf\"\r\n\
                   Content-Transfer-Encoding: base64\r\n\r\nJVBERi0=\r\n--XX--";
        let b = body(raw.as_bytes());
        assert!(b.text.starts_with("Hi there"));
        assert!(b.text.contains("Second"));
        assert_eq!(b.attachments, ["floor-plan.pdf"]);
    }

    #[test]
    fn survives_truncated_multipart() {
        let raw = "Content-Type: multipart/mixed; boundary=Z\r\n\r\n--Z\r\nContent-Type: text/plain\r\n\r\nStill readable";
        assert_eq!(body(raw.as_bytes()).text, "Still readable");
    }

    #[test]
    fn base64_koi8() {
        // "Привет" in KOI8-R, base64.
        let raw = "Content-Type: text/plain; charset=koi8-r\r\nContent-Transfer-Encoding: base64\r\n\r\n8NLJ18XU\r\n";
        assert_eq!(body(raw.as_bytes()).text, "Привет");
    }

    // ReadingTests.swift: AttachmentTests

    const ATTACHED: &str = "Content-Type: multipart/mixed; boundary=XX\r\n\r\n--XX\r\nContent-Type: text/plain\r\n\r\nSee attached.\r\n--XX\r\n\
                            Content-Type: application/pdf; name=\"floor-plan.pdf\"\r\nContent-Disposition: attachment; filename=\"floor-plan.pdf\"\r\n\
                            Content-Transfer-Encoding: base64\r\n\r\nJVBERi0xLjQK\r\n--XX--";

    #[test]
    fn extracts_by_name() {
        assert_eq!(attachment("floor-plan.pdf", ATTACHED.as_bytes()).as_deref(), Some(&b"%PDF-1.4\n"[..]));
        assert_eq!(attachment("other.pdf", ATTACHED.as_bytes()), None);
    }

    #[test]
    fn names_cant_escape_their_folder() {
        assert_eq!(safe_file_name("../../Library/LaunchAgents/evil.plist"), "evil.plist");
        assert_eq!(safe_file_name("..\\..\\x.exe"), "x.exe");
        assert_eq!(safe_file_name(".hidden"), "hidden");
        assert_eq!(safe_file_name("a:b\u{0}c.txt"), "abc.txt");
        assert_eq!(safe_file_name(".."), "attachment");
        assert_eq!(safe_file_name("Grundriss Büro.pdf"), "Grundriss Büro.pdf");
        // Names Windows refuses.
        assert_eq!(safe_file_name("Plan \"v2\" <final>?.pdf"), "Plan v2 final.pdf");
        assert_eq!(safe_file_name("notes. . "), "notes");
        assert_eq!(safe_file_name("CON.txt"), "_CON.txt");
        assert_eq!(safe_file_name("com1"), "_com1");
        assert_eq!(safe_file_name("Console.txt"), "Console.txt");
    }

    // InvitationTests.swift: mimeFindsTheCalendarPart (Invitation itself isn't ported: the calendar text is checked).

    #[test]
    fn mime_finds_the_calendar_part() {
        let ics = "BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nSUMMARY;LANGUAGE=en-US:Roadmap review\\, Q1\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let raw = format!(
            "Content-Type: multipart/alternative; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/plain\r\n\r\nYou're invited.\r\n--b\r\n\
             Content-Type: text/calendar; method=REQUEST; charset=utf-8\r\n\r\n{ics}\r\n--b--\r\n"
        );
        let b = body(raw.as_bytes());
        assert_eq!(b.text, "You're invited.");
        assert!(b.attachments.is_empty());
        assert!(b.calendar.as_deref().is_some_and(|c| c.contains("SUMMARY;LANGUAGE=en-US:Roadmap review\\, Q1")));
    }

    // SMIMETests.swift: bodyReadsTextAndHidesTheSignatureFile (the smime verdict isn't ported).

    #[test]
    fn body_reads_text_and_hides_the_signature_file() {
        let signed = include_bytes!("../../../../Tests/InboxCoreTests/Fixtures/smime/signed.eml");
        let encrypted = include_bytes!("../../../../Tests/InboxCoreTests/Fixtures/smime/encrypted.eml");
        let b = body(signed);
        assert!(b.text.contains("Thursday at 10"));
        assert!(b.attachments.is_empty());
        assert!(body(encrypted).attachments.is_empty());
    }

    // An RFC 2231 name and an escaped quote (what SendingTests.attachmentsRoundTrip writes).

    #[test]
    fn rfc2231_and_escaped_names() {
        let raw = "Content-Type: multipart/mixed; boundary=B\r\n\r\n--B\r\nContent-Type: text/plain\r\n\r\nBoth attached.\r\n--B\r\n\
                   Content-Type: application/pdf; name=\"Plan \\\"v2\\\".pdf\"\r\nContent-Transfer-Encoding: base64\r\n\r\nAAEC\r\n--B\r\n\
                   Content-Type: image/jpeg\r\nContent-Disposition: attachment; filename*=UTF-8''Gr%C3%BC%C3%9Fe.jpg\r\n\r\njpeg\r\n--B--\r\n";
        let b = body(raw.as_bytes());
        assert_eq!(b.text, "Both attached.");
        assert_eq!(b.attachments, ["Plan \"v2\".pdf", "Grüße.jpg"]);
        assert_eq!(attachment("Plan \"v2\".pdf", raw.as_bytes()), Some(vec![0, 1, 2]));
    }

    // MailDBTests / ReadingStorageTests / SMIMETests.keptWithTheBody: what the DB stores survives JSON.

    #[test]
    fn body_round_trips_as_json() {
        let b = Body {
            text: "plain".into(),
            html: Some("<p>html</p>".into()),
            attachments: vec!["a.pdf".into()],
            auth: Some(AuthResult { verdict: Some(Verdict::Suspicious), reasons: vec!["x".into()], relayed_from: None }),
            smime: Some(Smime { kind: SmimeKind::Signed, check: Some(SmimeCheck::Untrusted), signer: Some("mara@studio.example".into()), opened: false }),
            ..Body::default()
        };
        let back: Body = serde_json::from_str(&serde_json::to_string(&b).unwrap()).unwrap();
        assert_eq!(back, b);
        // The Swift app's JSON for these fields reads the same.
        let auth: AuthResult = serde_json::from_str(r#"{"verdict":"suspicious","reasons":["x"]}"#).unwrap();
        assert_eq!(auth.verdict, Some(Verdict::Suspicious));
        let smime: Smime = serde_json::from_str(r#"{"kind":"signed","check":"noKey","opened":true}"#).unwrap();
        assert_eq!(smime.check, Some(SmimeCheck::NoKey));
    }
}
