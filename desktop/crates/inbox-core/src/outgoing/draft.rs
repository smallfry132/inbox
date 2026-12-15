//! A mail being written, kept as it's typed (port of Draft.swift).

use chrono::{DateTime, Utc};
use mail_parser::MessageParser;
use serde::{Deserialize, Serialize};

use super::OutgoingMessage;
use crate::message::Address;

/// A mail being written, kept on this computer as it's typed and copied to the account's Drafts
/// folder, so closing the window, quitting or a crash loses nothing. Its id is the mail's
/// Message-ID, which also finds its copy on the server.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Draft {
    pub account: String,
    pub message: OutgoingMessage,
    pub saved: DateTime<Utc>,
}

impl Draft {
    pub fn new(account: impl Into<String>, message: OutgoingMessage, saved: DateTime<Utc>) -> Self {
        Draft { account: account.into(), message, saved }
    }

    pub fn id(&self) -> &str {
        &self.message.message_id
    }

    /// What the list shows: the subject, else the start of the text, else who it's to.
    pub fn title(&self) -> String {
        let subject = self.message.subject.trim();
        if !subject.is_empty() {
            return subject.to_string();
        }
        let is_newline = |c: char| matches!(c, '\n' | '\r' | '\u{0B}' | '\u{0C}' | '\u{85}' | '\u{2028}' | '\u{2029}');
        let line = self.message.body.split(is_newline).find(|l| !l.is_empty()).map(|l| l.trim_matches([' ', '\t'])).unwrap_or("");
        if !line.is_empty() {
            return line.chars().take(80).collect();
        }
        self.message.to.first().map_or("No subject".into(), |a| if a.name.is_empty() { a.email.clone() } else { a.name.clone() })
    }

    /// Whether what's typed differs from how the window opened: a reply opened and closed untouched is no draft.
    pub fn changed(now: &OutgoingMessage, start: &OutgoingMessage) -> bool {
        now.to != start.to
            || now.cc != start.cc
            || now.bcc != start.bcc
            || now.subject != start.subject
            || now.body != start.body
            || now.attachments.as_deref().unwrap_or_default() != start.attachments.as_deref().unwrap_or_default()
    }

    /// A draft written on another device (its raw mail from the Drafts folder), to go on writing here:
    /// To, Cc, Bcc, subject, text, what it answers, and its own Message-ID, so saving replaces it on
    /// the server instead of adding a second copy. Its attachments are named; the caller keeps their files.
    /// shortcut: reads the mail with mail-parser directly; switch to crate::mime once it has the Mac's MIME.body.
    pub fn from_server(raw: &[u8], sender: &Address) -> (OutgoingMessage, Vec<String>) {
        let Some(mail) = MessageParser::new().parse(raw) else {
            return (OutgoingMessage::new(sender.clone(), vec![], "", ""), vec![]);
        };
        let list = |l: Option<mail_parser::AddressList>| -> Vec<Address> {
            l.map(|l| l.mailboxes().map(|m| Address::new(m.name().unwrap_or("").trim(), m.address().unwrap_or("").trim())).collect())
                .unwrap_or_default()
        };
        let bracketed = |id: &str| format!("<{id}>");
        let mut from = list(mail.from()).into_iter().next().unwrap_or_else(|| sender.clone());
        if from.name.is_empty() {
            from.name = sender.name.clone();
        }
        // Text and attachments read as every mail is (crate::mime: charset fallbacks, no S/MIME files);
        // the base64 carries CRLF, the editor wants \n.
        let read = crate::mime::body(raw);
        let body = read.text.replace("\r\n", "\n").trim().to_string();
        let mut message = OutgoingMessage::new(from, list(mail.to()), mail.subject().unwrap_or(""), body);
        message.cc = list(mail.cc());
        message.bcc = list(mail.bcc());
        message.in_reply_to = mail.in_reply_to().and_then(|l| l.first().map(bracketed));
        message.references = mail.references().map(|l| l.iter().map(bracketed).collect()).unwrap_or_default();
        if let Some(id) = mail.message_id().filter(|id| !id.trim().is_empty()) {
            message.message_id = bracketed(id.trim());
        }
        (message, read.attachments)
    }
}
