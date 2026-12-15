//! The mbox format (mboxrd) Apple Mail, Thunderbird and most mail apps import: each message after a
//! "From " line; lines that start with ">*From " get one more ">" so they can't be taken for the next message.

use chrono::{DateTime, Utc};

/// One message as an mbox entry. Lines stay bytes: a mail may not be UTF-8.
pub fn entry(raw: &[u8], sender: &str, date: DateTime<Utc>) -> Vec<u8> {
    let who = if sender.is_empty() || sender.chars().any(char::is_whitespace) { "MAILER-DAEMON" } else { sender };
    // asctime-like, in UTC: "Sat Dec 5 10:02:00 2026".
    let mut out = format!("From {who} {}\n", date.format("%a %b %-d %H:%M:%S %Y")).into_bytes();
    let mut lines: Vec<&[u8]> = raw.split(|&b| b == b'\n').collect();
    if lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    for line in lines {
        let line = line.strip_suffix(b"\r").unwrap_or(line);
        if is_from_line(line) {
            out.push(b'>');
        }
        out.extend_from_slice(line);
        out.push(b'\n');
    }
    out.push(b'\n');
    out
}

/// ">>From " or "From ": any number of ">" then "From ".
fn is_from_line(line: &[u8]) -> bool {
    let start = line.iter().position(|&b| b != b'>').unwrap_or(line.len());
    line[start..].starts_with(b"From ")
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    // MboxTests.swift
    #[test]
    fn separator_line_and_escaped_from_lines() {
        let raw = b"Subject: Hi\r\nFrom: a@b.de\r\n\r\nFrom here on, all good.\r\n>From the archive\r\nbye\r\n";
        let out = String::from_utf8(entry(raw, "a@b.de", Utc.timestamp_opt(1_796_464_920, 0).unwrap())).unwrap();
        assert!(out.starts_with("From a@b.de Sat Dec 5 10:02:00 2026\n"));
        assert!(out.contains("\nFrom: a@b.de\n")); // a header, no space after From: left alone
        assert!(out.contains("\n>From here on, all good.\n"));
        assert!(out.contains("\n>>From the archive\n"));
        assert!(out.ends_with("bye\n\n"));
        assert!(!out.contains('\r'));
    }

    #[test]
    fn odd_senders_and_bytes() {
        let raw = [0x53, 0x3A, 0x20, 0xE4, 0x0A]; // "S: ä" in Latin-1, not UTF-8
        let out = entry(&raw, "", Utc.timestamp_opt(0, 0).unwrap());
        assert_eq!(&out[..19], b"From MAILER-DAEMON ");
        assert!(out.contains(&0xE4));
    }
}
