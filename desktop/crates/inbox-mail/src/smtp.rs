//! Sending over SMTP (port of SMTPClient.swift): submission (RFC 6409) with TLS from the start (465)
//! or STARTTLS (587), AUTH with the app password or an OAuth token, one message per connection.
//! It runs over the IMAP client's transport, as on the Mac.

#[cfg(test)]
mod tests;

use std::collections::HashSet;
use std::fmt;

use base64::Engine;
use base64::engine::general_purpose::STANDARD;

use crate::imap::{ConnectionSecurity, ImapError, ImapTransport, StreamTransport, xoauth2};

const TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SmtpError {
    Closed,
    TimedOut,
    /// The server answered with a code it shouldn't have at that step.
    Rejected { code: u16, text: String },
    /// One recipient refused; nothing was sent.
    RecipientRefused { who: String, text: String },
    /// The network or TLS failed under the connection.
    Network(String),
}

impl fmt::Display for SmtpError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            SmtpError::Closed => f.write_str("The outgoing mail server closed the connection."),
            SmtpError::TimedOut => f.write_str("The outgoing mail server didn't answer in time."),
            SmtpError::Rejected { code, text } => {
                if text.contains("SmtpClientAuthentication is disabled") {
                    f.write_str("Sending is turned off for this Microsoft 365 mailbox. Its administrator can turn on SMTP AUTH for it.")
                } else if *code == 535 || *code == 534 {
                    f.write_str("The app password wasn't accepted for sending.")
                } else {
                    write!(f, "The outgoing mail server said: {code} {text}")
                }
            }
            SmtpError::RecipientRefused { who, text } => write!(f, "{who} was refused: {text}"),
            SmtpError::Network(what) => f.write_str(what),
        }
    }
}

impl std::error::Error for SmtpError {}

impl From<ImapError> for SmtpError {
    fn from(e: ImapError) -> Self {
        match e {
            ImapError::Closed => SmtpError::Closed,
            ImapError::TimedOut => SmtpError::TimedOut,
            other => SmtpError::Network(other.to_string()),
        }
    }
}

impl SmtpError {
    /// A 5xx answer won't change by trying again; a 4xx or a dropped line might.
    pub fn is_permanent(&self) -> bool {
        match self {
            SmtpError::Rejected { code, .. } => *code >= 500,
            SmtpError::RecipientRefused { .. } => true,
            _ => false,
        }
    }
}

struct Reply {
    code: u16,
    text: String,
}

/// An SMTP submission client: one connection, one message.
pub struct SmtpClient {
    host: String,
    port: u16,
    security: ConnectionSecurity,
    /// Signs in with an access token (XOAUTH2) instead of a password.
    oauth: bool,
    transport: Option<Box<dyn ImapTransport>>,
    buffer: Vec<u8>,
    extensions: HashSet<String>,
    auth_methods: HashSet<String>,
}

impl SmtpClient {
    pub fn new(host: &str, port: u16, security: ConnectionSecurity, oauth: bool) -> Self {
        SmtpClient {
            host: host.into(),
            port,
            security,
            oauth,
            transport: None,
            buffer: Vec::new(),
            extensions: HashSet::new(),
            auth_methods: HashSet::new(),
        }
    }

    pub async fn connect(&mut self) -> Result<(), SmtpError> {
        let transport = StreamTransport::connect(&self.host, self.port, self.security == ConnectionSecurity::Tls).await?;
        self.start(Box::new(transport)).await
    }

    /// Reads the greeting on a fresh transport, says EHLO and, for STARTTLS, upgrades it.
    pub async fn start(&mut self, transport: Box<dyn ImapTransport>) -> Result<(), SmtpError> {
        if let Some(mut old) = self.transport.replace(transport) {
            old.close();
        }
        self.buffer.clear();
        let greeting = self.read().await?;
        expect(&greeting, 220)?;
        self.hello().await?;
        if self.security == ConnectionSecurity::Starttls {
            // No STARTTLS offered, or refused: stop rather than send the password in the clear.
            if !self.extensions.contains("STARTTLS") {
                return Err(SmtpError::Rejected { code: 0, text: "This server doesn't offer STARTTLS.".into() });
            }
            expect(&self.say("STARTTLS").await?, 220)?;
            // Bytes read before the handshake were sent in the clear; drop them.
            self.buffer.clear();
            self.transport.as_mut().ok_or(SmtpError::Closed)?.start_tls().await?;
            self.hello().await?; // capabilities may differ once encrypted
        }
        Ok(())
    }

    async fn hello(&mut self) -> Result<(), SmtpError> {
        let reply = self.say("EHLO [127.0.0.1]").await?;
        expect(&reply, 250)?;
        let lines: Vec<String> = reply.text.split('\n').map(str::to_uppercase).collect();
        self.extensions = lines.iter().map(|l| l.split(' ').find(|w| !w.is_empty()).unwrap_or("").to_string()).collect();
        self.auth_methods = lines
            .iter()
            .filter(|l| l.starts_with("AUTH"))
            .flat_map(|l| l.split(' ').filter(|w| !w.is_empty()).skip(1).map(String::from))
            .collect();
        Ok(())
    }

    /// AUTH PLAIN, or AUTH LOGIN for the servers that only know that one; XOAUTH2 with the access
    /// token for an OAuth account.
    pub async fn login(&mut self, user: &str, password: &str) -> Result<(), SmtpError> {
        if self.oauth {
            let mut reply = self.say(&format!("AUTH XOAUTH2 {}", xoauth2(user, password))).await?;
            if reply.code == 334 {
                reply = self.say("").await?; // the reason, as a challenge; answered empty, it ends
            }
            expect(&reply, 235)
        } else if self.auth_methods.contains("PLAIN") || !self.auth_methods.contains("LOGIN") {
            let token = STANDARD.encode(format!("\0{user}\0{password}"));
            expect(&self.say(&format!("AUTH PLAIN {token}")).await?, 235)
        } else {
            expect(&self.say("AUTH LOGIN").await?, 334)?;
            expect(&self.say(&STANDARD.encode(user)).await?, 334)?;
            expect(&self.say(&STANDARD.encode(password)).await?, 235)
        }
    }

    /// Hands one message to the server. Every recipient must be accepted before DATA, so a refused
    /// one means nothing went out.
    pub async fn send(&mut self, from: &str, recipients: &[String], message: &[u8]) -> Result<(), SmtpError> {
        expect(&self.say(&format!("MAIL FROM:<{from}>")).await?, 250)?;
        for r in recipients {
            let reply = self.say(&format!("RCPT TO:<{r}>")).await?;
            if reply.code != 250 && reply.code != 251 {
                let _ = self.say("RSET").await;
                return Err(if reply.code >= 500 {
                    SmtpError::RecipientRefused { who: r.clone(), text: reply.text }
                } else {
                    SmtpError::Rejected { code: reply.code, text: reply.text }
                });
            }
        }
        expect(&self.say("DATA").await?, 354)?;
        let mut data = dot_stuffed(message);
        data.extend_from_slice(b"\r\n.\r\n");
        self.write(&data).await?;
        expect(&self.read().await?, 250)
    }

    pub async fn quit(&mut self) {
        let _ = self.say("QUIT").await;
        if let Some(mut t) = self.transport.take() {
            t.close();
        }
    }

    // Wire

    async fn say(&mut self, line: &str) -> Result<Reply, SmtpError> {
        self.write(format!("{line}\r\n").as_bytes()).await?;
        self.read().await
    }

    async fn write(&mut self, data: &[u8]) -> Result<(), SmtpError> {
        Ok(self.transport.as_mut().ok_or(SmtpError::Closed)?.write(data).await?)
    }

    /// One reply: "250-first", "250-…", "250 last" → 250 and the lines' text.
    async fn read(&mut self) -> Result<Reply, SmtpError> {
        let mut texts = vec![];
        loop {
            let line = self.read_line().await?;
            let code = line.get(..3).filter(|c| c.bytes().all(|b| b.is_ascii_digit())).and_then(|c| c.parse().ok());
            let Some(code) = code else { return Err(SmtpError::Rejected { code: 0, text: line }) };
            texts.push(line.get(4..).unwrap_or("").to_string());
            if line.as_bytes().get(3) != Some(&b'-') {
                return Ok(Reply { code, text: texts.join("\n") });
            }
        }
    }

    async fn read_line(&mut self) -> Result<String, SmtpError> {
        loop {
            if let Some(i) = self.buffer.windows(2).position(|w| w == b"\r\n") {
                let line = String::from_utf8_lossy(&self.buffer[..i]).into_owned();
                self.buffer.drain(..i + 2);
                return Ok(line);
            }
            let transport = self.transport.as_mut().ok_or(SmtpError::Closed)?;
            match transport.read(TIMEOUT).await? {
                Some(data) => self.buffer.extend_from_slice(&data),
                None => return Err(SmtpError::TimedOut),
            }
        }
    }
}

fn expect(reply: &Reply, code: u16) -> Result<(), SmtpError> {
    if reply.code == code { Ok(()) } else { Err(SmtpError::Rejected { code: reply.code, text: reply.text.clone() }) }
}

/// A line starting with "." gets another, so it can't end the DATA early (RFC 5321 §4.5.2).
/// One closing CRLF is taken off; the caller ends the DATA with "\r\n.\r\n".
pub fn dot_stuffed(data: &[u8]) -> Vec<u8> {
    let text = data.strip_suffix(b"\r\n").unwrap_or(data);
    let mut out = Vec::with_capacity(text.len() + 16);
    for (i, line) in split_crlf(text).into_iter().enumerate() {
        if i > 0 {
            out.extend_from_slice(b"\r\n");
        }
        if line.first() == Some(&b'.') {
            out.push(b'.');
        }
        out.extend_from_slice(line);
    }
    out
}

fn split_crlf(data: &[u8]) -> Vec<&[u8]> {
    let (mut parts, mut start, mut i) = (vec![], 0, 0);
    while i + 1 < data.len() {
        if &data[i..i + 2] == b"\r\n" {
            parts.push(&data[start..i]);
            i += 2;
            start = i;
        } else {
            i += 1;
        }
    }
    parts.push(&data[start..]);
    parts
}
