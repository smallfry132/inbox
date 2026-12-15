//! An IMAP4rev1 client: one connection, one command at a time, plus IDLE so the server can say
//! when new mail arrives (port of IMAPClient.swift). Bodies come back as raw bytes.

mod parser;
#[cfg(test)]
mod tests;

pub use parser::{ImapNode, ParseFailure, decode_encoded_words, parse, parse_header_date, parse_internal_date, summary_from_fetch};

use std::collections::{BTreeSet, HashMap, HashSet};
use std::fmt;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, Instant};

use base64::Engine;
use chrono::{DateTime, Utc};
use inbox_core::{Folder, MessageSummary, Role};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio_rustls::TlsConnector;
use tokio_rustls::client::TlsStream;
use tokio_rustls::rustls;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ImapError {
    Closed,
    TimedOut,
    Rejected(String),
    /// A NO to the sign-in itself (wrong password, dead token), not a server's bad moment.
    Refused(String),
    BadInput(String),
    /// The network or TLS failed under the connection (Swift passes URLSession's errors through).
    Network(String),
    /// The server's answer couldn't be read.
    Unreadable(String),
}

impl fmt::Display for ImapError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ImapError::Closed => f.write_str("The server closed the connection."),
            ImapError::TimedOut => f.write_str("The server didn't answer in time."),
            ImapError::Rejected(said) | ImapError::Refused(said) => {
                let lower = said.to_lowercase();
                if lower.contains("authenticationfailed") || lower.contains("invalid credentials") || lower.contains("login failed") {
                    return f.write_str("The app password wasn't accepted. Make a new one and paste it here.");
                }
                if lower.contains("authenticated but not connected") {
                    return f.write_str("Microsoft signed you in, but this account has no mailbox Inbox can reach. Sign in with the account that has the mailbox, or try again in a minute.");
                }
                write!(f, "The server said: {said}")
            }
            ImapError::BadInput(what) => f.write_str(what),
            ImapError::Network(what) => f.write_str(what),
            ImapError::Unreadable(what) => write!(f, "The server's answer couldn't be read ({what})."),
        }
    }
}

impl std::error::Error for ImapError {}

impl From<ParseFailure> for ImapError {
    fn from(e: ParseFailure) -> Self {
        ImapError::Unreadable(e.0)
    }
}

impl ImapError {
    /// Whether an error refuses the account's sign-in for good (a wrong app password, an OAuth
    /// sign-in that ran out), so trying again would only get it locked; anything else may pass.
    /// An OAuth failure only when the refresh token is dead (`invalid_grant`, `interaction_required`):
    /// Exchange's passing token errors are tried again.
    /// shortcut: SMTP's 535 (unless sending is turned off for the mailbox) joins when smtp.rs is ported.
    pub fn refuses_sign_in(error: &(dyn std::error::Error + 'static)) -> bool {
        if let Some(f) = error.downcast_ref::<crate::oauth::Failure>() {
            return f.sign_in_again;
        }
        // SMTP's 535 too, unless the mailbox has sending turned off: signing in again won't change that.
        if let Some(crate::smtp::SmtpError::Rejected { code: 535, text }) = error.downcast_ref::<crate::smtp::SmtpError>() {
            return !text.contains("SmtpClientAuthentication is disabled");
        }
        matches!(error.downcast_ref::<ImapError>(), Some(ImapError::Refused(_)))
    }
}

pub use inbox_core::account::ConnectionSecurity;

pub type IoFuture<'a, T> = Pin<Box<dyn Future<Output = Result<T, ImapError>> + Send + 'a>>;

/// The bytes under the client: a TLS stream to the server, or a scripted server in tests.
pub trait ImapTransport: Send {
    fn write<'a>(&'a mut self, data: &'a [u8]) -> IoFuture<'a, ()>;
    /// Some bytes; None if none came within `timeout`. Fails with `Closed` at the end.
    fn read(&mut self, timeout: Duration) -> IoFuture<'_, Option<Vec<u8>>>;
    fn start_tls(&mut self) -> IoFuture<'_, ()>;
    fn close(&mut self);
}

const TIMEOUT: Duration = Duration::from_secs(30);

/// An IMAP4rev1 client: one connection, one command at a time.
pub struct ImapClient {
    host: String,
    port: u16,
    security: ConnectionSecurity,
    /// Signs in with an access token (XOAUTH2) instead of a password.
    oauth: bool,
    transport: Option<Box<dyn ImapTransport>>,
    buffer: Vec<u8>,
    tag_counter: u32,
    uid_validity: Option<u32>,
    selected: String,
    capability_set: Option<HashSet<String>>,
}

impl ImapClient {
    pub fn new(host: &str, port: u16, security: ConnectionSecurity, oauth: bool) -> Self {
        ImapClient {
            host: host.into(),
            port,
            security,
            oauth,
            transport: None,
            buffer: Vec::new(),
            tag_counter: 0,
            uid_validity: None,
            selected: "INBOX".into(),
            capability_set: None,
        }
    }

    // Session

    /// Servers sometimes drop a fresh connection before the greeting (seen with Yandex under
    /// parallel connects); one retry after a moment.
    pub async fn connect(&mut self) -> Result<(), ImapError> {
        match self.open().await {
            Err(ImapError::Closed) => {
                tokio::time::sleep(Duration::from_millis(500)).await;
                self.open().await
            }
            other => other,
        }
    }

    async fn open(&mut self) -> Result<(), ImapError> {
        let transport = StreamTransport::connect(&self.host, self.port, self.security == ConnectionSecurity::Tls).await?;
        self.start(Box::new(transport)).await
    }

    /// Reads the greeting on a fresh transport and, for STARTTLS, upgrades it.
    pub async fn start(&mut self, transport: Box<dyn ImapTransport>) -> Result<(), ImapError> {
        if let Some(mut old) = self.transport.replace(transport) {
            old.close();
        }
        self.buffer.clear();
        self.tag_counter = 0;
        let greeting = String::from_utf8_lossy(&self.read_response(None).await?).into_owned();
        let upper = greeting.to_uppercase();
        if !(upper.starts_with("* OK") || upper.starts_with("* PREAUTH")) {
            return Err(ImapError::Rejected(greeting));
        }
        if self.security == ConnectionSecurity::Starttls {
            // A server that can't upgrade is refused rather than used in the clear.
            self.command("STARTTLS").await?;
            // Bytes read before the handshake were sent in the clear; drop them (RFC 3501 §6.2.1).
            self.buffer.clear();
            self.transport.as_mut().ok_or(ImapError::Closed)?.start_tls().await?;
        }
        Ok(())
    }

    /// The password, or for an OAuth account its access token.
    /// A refusal is `Refused`, unless the server says it's passing (RFC 5530 UNAVAILABLE, or
    /// Exchange's "authenticated but not connected", which it says now and then and not again).
    pub async fn login(&mut self, user: &str, password: &str) -> Result<(), ImapError> {
        let line = if self.oauth {
            format!("AUTHENTICATE XOAUTH2 {}", xoauth2(user, password))
        } else {
            format!("LOGIN {} {}", quote(user)?, quote(password)?)
        };
        match self.command(&line).await {
            Err(ImapError::Rejected(said)) => {
                let lower = said.to_lowercase();
                if lower.contains("[unavailable]") || lower.contains("authenticated but not connected") {
                    Err(ImapError::Rejected(said))
                } else {
                    Err(ImapError::Refused(said))
                }
            }
            other => other.map(|_| ()),
        }
    }

    pub async fn capabilities(&mut self) -> Result<HashSet<String>, ImapError> {
        let mut out = HashSet::new();
        for response in self.command("CAPABILITY").await? {
            let line = String::from_utf8_lossy(&response).into_owned();
            let words: Vec<&str> = line.split_whitespace().collect();
            if words.len() > 1 && words[1].eq_ignore_ascii_case("CAPABILITY") {
                out.extend(words[2..].iter().map(|w| w.to_uppercase()));
            }
        }
        self.capability_set = Some(out.clone());
        Ok(out)
    }

    /// The selected mailbox's UIDVALIDITY: its UIDs only mean something together with it.
    pub fn uid_validity(&self) -> Option<u32> {
        self.uid_validity
    }

    /// The mailbox SELECT opened.
    pub fn selected(&self) -> &str {
        &self.selected
    }

    /// Opens a mailbox and returns how many messages it holds.
    pub async fn select(&mut self, mailbox: &str) -> Result<usize, ImapError> {
        let untagged = self.command(&format!("SELECT {}", quote(mailbox)?)).await?;
        let mut exists = 0;
        self.uid_validity = None;
        self.selected = mailbox.into();
        for response in untagged {
            if let Some(v) = uid_validity(&String::from_utf8_lossy(&response)) {
                self.uid_validity = Some(v);
            }
            let nodes = parse(&response)?;
            if nodes.len() >= 3
                && nodes[2].text().is_some_and(|t| t.eq_ignore_ascii_case("EXISTS"))
                && let Some(n) = nodes[1].text().and_then(|t| t.parse().ok())
            {
                exists = n;
            }
        }
        Ok(exists)
    }

    /// The newest `count` messages of the selected mailbox, newest first.
    pub async fn fetch_recent(&mut self, count: usize, total: usize, account_id: &str) -> Result<Vec<MessageSummary>, ImapError> {
        if total == 0 {
            return Ok(Vec::new());
        }
        let first = (total as i64 - count as i64 + 1).max(1);
        let untagged = self.command(&format!("FETCH {first}:{total} (UID FLAGS INTERNALDATE ENVELOPE)")).await?;
        let mut out = self.summaries_in(&untagged, account_id)?;
        out.sort_by_key(|m| std::cmp::Reverse(m.date));
        Ok(out)
    }

    /// The newest `pages.last()` mails in growing pages, newest first: `each` gets everything so
    /// far after every page, so a list can fill at once.
    pub async fn fetch_recent_pages(
        &mut self,
        pages: &[usize],
        total: usize,
        account_id: &str,
        mut each: impl FnMut(&[MessageSummary]),
    ) -> Result<(), ImapError> {
        let mut list: Vec<MessageSummary> = Vec::new();
        for (i, &size) in pages.iter().enumerate() {
            if !(i == 0 || size.min(total) > list.len()) {
                continue;
            }
            // The next page is the older mail just below what's already fetched.
            let older = self.fetch_recent(size.saturating_sub(list.len()), total - list.len(), account_id).await?;
            list.extend(older);
            each(&list);
        }
        Ok(())
    }

    fn summaries_in(&self, untagged: &[Vec<u8>], account_id: &str) -> Result<Vec<MessageSummary>, ImapError> {
        let mut out = Vec::new();
        for response in untagged {
            let nodes = parse(response)?;
            if is_fetch(&nodes)
                && let Some(m) = summary_from_fetch(account_id, &self.selected, nodes[3].items())
            {
                out.push(m);
            }
        }
        Ok(out)
    }

    // Full sync

    /// UIDs in the selected mailbox received since `since`, or all of them.
    pub async fn uids(&mut self, since: Option<DateTime<Utc>>) -> Result<Vec<u32>, ImapError> {
        let line = since.map_or("UID SEARCH ALL".to_string(), |d| format!("UID SEARCH SINCE {}", search_date(d)));
        Ok(search_uids(&self.command(&line).await?))
    }

    /// Headers of these UIDs, in batches short enough for any server's line limit.
    pub async fn summaries(&mut self, uids: &[u32], account_id: &str) -> Result<Vec<MessageSummary>, ImapError> {
        let mut out = Vec::new();
        for batch in uids.chunks(500) {
            let untagged = self.command(&format!("UID FETCH {} (UID FLAGS INTERNALDATE ENVELOPE)", uid_set(batch))).await?;
            out.extend(self.summaries_in(&untagged, account_id)?);
        }
        Ok(out)
    }

    /// Read and flagged, for every mail from `lowest` up: one short line each. UID → (seen, flagged).
    pub async fn flags(&mut self, lowest: u32) -> Result<HashMap<u32, (bool, bool)>, ImapError> {
        let mut out = HashMap::new();
        for response in self.command(&format!("UID FETCH {}:* (UID FLAGS)", lowest.max(1))).await? {
            let nodes = parse(&response)?;
            if !is_fetch(&nodes) {
                continue;
            }
            let (mut uid, mut flags) = (None, Vec::new());
            for [key, value] in nodes[3].items().as_chunks::<2>().0 {
                match key.text().map(|t| t.to_uppercase()).as_deref() {
                    Some("UID") => uid = value.text().and_then(|t| t.parse::<u32>().ok()),
                    Some("FLAGS") => flags = value.items().iter().filter_map(|f| f.text().map(|t| t.to_lowercase())).collect(),
                    _ => {}
                }
            }
            if let Some(uid) = uid {
                out.insert(uid, (flags.iter().any(|f| f == "\\seen"), flags.iter().any(|f| f == "\\flagged")));
            }
        }
        Ok(out)
    }

    /// Whole messages, as the server keeps them, for export: UID → bytes. Not marked read (BODY.PEEK).
    pub async fn whole_messages(&mut self, uids: &[u32]) -> Result<HashMap<u32, Vec<u8>>, ImapError> {
        let mut out = HashMap::new();
        for response in self.command(&format!("UID FETCH {} (UID BODY.PEEK[])", uid_set(uids))).await? {
            let nodes = parse(&response)?;
            if !is_fetch(&nodes) {
                continue;
            }
            let (mut uid, mut body) = (None, None);
            for [key, value] in nodes[3].items().as_chunks::<2>().0 {
                let key = key.text().unwrap_or_default().to_uppercase();
                if key == "UID" {
                    uid = value.text().and_then(|t| t.parse::<u32>().ok());
                }
                if key.starts_with("BODY[")
                    && let ImapNode::Str(data) = value
                {
                    body = Some(data.clone());
                }
            }
            if let (Some(uid), Some(body)) = (uid, body) {
                out.insert(uid, body);
            }
        }
        Ok(out)
    }

    /// The raw message, up to 1 MB: enough for the text and HTML of nearly every mail; `whole`
    /// for the entire message, to save an attachment.
    /// shortcut: large attachments are cut off; fetch parts by BODYSTRUCTURE when attachments become downloadable.
    pub async fn fetch_raw(&mut self, uid: u32, whole: bool) -> Result<Vec<u8>, ImapError> {
        let range = if whole { "" } else { "<0.1048576>" };
        for response in self.command(&format!("UID FETCH {uid} (BODY.PEEK[]{range})")).await? {
            let nodes = parse(&response)?;
            if nodes.len() < 4 {
                continue;
            }
            for [key, value] in nodes[3].items().as_chunks::<2>().0 {
                if key.text().is_some_and(|t| t.to_uppercase().starts_with("BODY["))
                    && let ImapNode::Str(data) = value
                {
                    return Ok(data.clone());
                }
            }
        }
        Ok(Vec::new())
    }

    /// Every mailbox: (name, attributes, hierarchy delimiter).
    pub async fn list(&mut self) -> Result<Vec<(String, Vec<String>, Option<String>)>, ImapError> {
        let mut out = Vec::new();
        for response in self.command(r#"LIST "" "*""#).await? {
            let nodes = parse(&response)?;
            if nodes.len() >= 5
                && nodes[1].text().is_some_and(|t| t.eq_ignore_ascii_case("LIST"))
                && let Some(name) = nodes[4].text()
            {
                out.push((name, nodes[2].items().iter().filter_map(ImapNode::text).collect(), nodes[3].text()));
            }
        }
        Ok(out)
    }

    /// The account's mailboxes that can hold mail, with their roles.
    pub async fn folders(&mut self, account: &str) -> Result<Vec<Folder>, ImapError> {
        Ok(self
            .list()
            .await?
            .into_iter()
            .filter(|(_, attributes, _)| !attributes.iter().any(|a| a.eq_ignore_ascii_case("\\noselect") || a.eq_ignore_ascii_case("\\nonexistent")))
            .map(|(name, attributes, delimiter)| {
                let attributes: Vec<&str> = attributes.iter().map(String::as_str).collect();
                Folder::new(account, &name, delimiter.as_deref(), &attributes)
            })
            .collect())
    }

    /// The mailbox for sent mail: marked \Sent (RFC 6154), else by its usual names.
    pub async fn sent_mailbox(&mut self) -> Result<Option<String>, ImapError> {
        Ok(self.folders("").await?.into_iter().find(|f| f.role == Some(Role::Sent)).map(|f| f.name))
    }

    // Changing mail

    async fn can(&mut self, capability: &str) -> Result<bool, ImapError> {
        if self.capability_set.is_none() {
            self.capabilities().await?;
        }
        Ok(self.capability_set.as_ref().is_some_and(|c| c.contains(capability)))
    }

    /// Moves a message of the selected mailbox. MOVE (RFC 6851) where the server has it; otherwise
    /// copy, mark deleted and expunge, only that message where UIDPLUS allows.
    pub async fn move_to(&mut self, uid: u32, mailbox: &str) -> Result<(), ImapError> {
        let target = quote(mailbox)?;
        if self.can("MOVE").await? {
            self.command(&format!("UID MOVE {uid} {target}")).await?;
        } else {
            self.command(&format!("UID COPY {uid} {target}")).await?;
            self.delete_permanently(uid).await?;
        }
        Ok(())
    }

    /// Gone for good: marked \Deleted and expunged.
    pub async fn delete_permanently(&mut self, uid: u32) -> Result<(), ImapError> {
        self.command(&format!("UID STORE {uid} +FLAGS.SILENT (\\Deleted)")).await?;
        let expunge = if self.can("UIDPLUS").await? { format!("UID EXPUNGE {uid}") } else { "EXPUNGE".into() };
        self.command(&expunge).await?;
        Ok(())
    }

    /// Everything in the selected mailbox gone for good: Empty Trash.
    pub async fn delete_all(&mut self) -> Result<(), ImapError> {
        self.command("UID STORE 1:* +FLAGS.SILENT (\\Deleted)").await?;
        self.command("EXPUNGE").await?;
        Ok(())
    }

    pub async fn set_flagged(&mut self, uid: u32, on: bool) -> Result<(), ImapError> {
        self.command(&format!("UID STORE {uid} {}FLAGS.SILENT (\\Flagged)", if on { "+" } else { "-" })).await?;
        Ok(())
    }

    pub async fn mark_seen(&mut self, uid: u32, seen: bool) -> Result<(), ImapError> {
        self.command(&format!("UID STORE {uid} {}FLAGS.SILENT (\\Seen)", if seen { "+" } else { "-" })).await?;
        Ok(())
    }

    /// Files a message in a mailbox with `flags` (the Mac's default is `\Seen`): the server asks
    /// for the bytes with "+" before they're sent (a synchronising literal).
    pub async fn append(&mut self, message: &[u8], mailbox: &str, flags: &str) -> Result<(), ImapError> {
        let tag = self.next_tag();
        let line = format!("{tag} APPEND {} ({flags}) {{{}}}\r\n", quote(mailbox)?, message.len());
        self.write(line.as_bytes()).await?;
        loop {
            let line = self.read_line(None).await?;
            if line.starts_with('+') {
                break;
            }
            if let Some(status) = line.strip_prefix(&format!("{tag} ")) {
                return Err(ImapError::Rejected(status.trim().into()));
            }
        }
        self.write(&[message, b"\r\n"].concat()).await?;
        loop {
            let line = self.read_line(None).await?;
            if let Some(status) = line.strip_prefix(&format!("{tag} ")) {
                return if status.to_uppercase().starts_with("OK") { Ok(()) } else { Err(ImapError::Rejected(status.trim().into())) };
            }
        }
    }

    /// A draft kept in the selected Drafts mailbox: earlier copies (same Message-ID) deleted, this
    /// one added, marked \Draft so every mail app shows it as one.
    pub async fn save_draft(&mut self, message: &[u8], message_id: &str, mailbox: &str) -> Result<(), ImapError> {
        self.delete_drafts(message_id).await?;
        self.append(message, mailbox, "\\Seen \\Draft").await
    }

    /// Removes a draft's copies from the selected mailbox, once sent or thrown away.
    pub async fn delete_drafts(&mut self, message_id: &str) -> Result<(), ImapError> {
        let id: String = message_id.chars().filter(|c| !"\"\\\r\n".contains(*c)).collect();
        let uids = search_uids(&self.command(&format!("UID SEARCH HEADER Message-ID \"{id}\"")).await?);
        for uid in uids {
            self.delete_permanently(uid).await?;
        }
        Ok(())
    }

    /// Waits in IDLE (RFC 2177) until the selected mailbox changes (new mail, a deletion, a flag)
    /// or `duration` passes, then ends IDLE. Returns whether anything changed. Callers re-enter it
    /// on the same connection every 9 minutes (RFC 2177 asks for under 29), so a connection
    /// dropped without a word is found out then. DONE goes out at its time or on a change, and
    /// the wait goes on for its answer. `poll` caps each read, only for tests. A watcher that
    /// stops drops the future and closes the connection.
    pub async fn idle(&mut self, duration: Duration, poll: Option<Duration>) -> Result<bool, ImapError> {
        let tag = self.next_tag();
        self.write(format!("{tag} IDLE\r\n").as_bytes()).await?;
        let mut changed = false;

        // The server says "+ idling" before it starts reporting.
        loop {
            let line = self.read_line(None).await?;
            if line.starts_with('+') {
                break;
            }
            if let Some(status) = line.strip_prefix(&format!("{tag} ")) {
                return Err(ImapError::Rejected(status.trim().into()));
            }
            if is_change(&line) {
                changed = true;
            }
        }

        let deadline = Instant::now() + duration;
        // The IDLE waits for its DONE: it goes out once.
        let mut idling = true;
        if changed {
            self.done(&mut idling).await?;
        }
        loop {
            let now = Instant::now();
            if idling && now >= deadline {
                self.done(&mut idling).await?;
            }
            let left = deadline.saturating_duration_since(now);
            // Long enough for DONE's answer; while idling, only until DONE is due.
            let mut wait = if idling { left } else { left + TIMEOUT };
            if let Some(poll) = poll {
                wait = wait.min(poll);
            }
            let response = match self.read_response(Some(wait)).await {
                Err(ImapError::TimedOut) if Instant::now().saturating_duration_since(deadline) < TIMEOUT => continue,
                other => other?,
            };
            let line = String::from_utf8_lossy(&response[..response.len().min(200)]).into_owned();
            if let Some(status) = line.strip_prefix(&format!("{tag} ")) {
                return if status.to_uppercase().starts_with("OK") { Ok(changed) } else { Err(ImapError::Rejected(status.trim().into())) };
            }
            if is_change(&line) {
                changed = true;
                self.done(&mut idling).await?;
            }
        }
    }

    async fn done(&mut self, idling: &mut bool) -> Result<(), ImapError> {
        if !*idling {
            return Ok(());
        }
        *idling = false;
        self.write(b"DONE\r\n").await
    }

    pub async fn logout(&mut self) {
        let _ = self.command("LOGOUT").await;
        self.close();
    }

    /// Drops the connection at once, without telling the server.
    pub fn close(&mut self) {
        if let Some(mut t) = self.transport.take() {
            t.close();
        }
    }

    // Wire

    fn next_tag(&mut self) -> String {
        self.tag_counter += 1;
        format!("A{}", self.tag_counter)
    }

    async fn write(&mut self, data: &[u8]) -> Result<(), ImapError> {
        self.transport.as_mut().ok_or(ImapError::Closed)?.write(data).await
    }

    /// The first 200 bytes of the next response, as text.
    async fn read_line(&mut self, timeout: Option<Duration>) -> Result<String, ImapError> {
        let response = self.read_response(timeout).await?;
        Ok(String::from_utf8_lossy(&response[..response.len().min(200)]).into_owned())
    }

    /// Sends one command and returns its untagged responses; fails on NO or BAD.
    pub async fn command(&mut self, text: &str) -> Result<Vec<Vec<u8>>, ImapError> {
        let tag = self.next_tag();
        self.write(format!("{tag} {text}\r\n").as_bytes()).await?;
        let mut untagged = Vec::new();
        loop {
            let response = self.read_response(None).await?;
            let line = String::from_utf8_lossy(&response[..response.len().min(200)]).into_owned();
            if let Some(status) = line.strip_prefix(&format!("{tag} ")) {
                if status.to_uppercase().starts_with("OK") {
                    return Ok(untagged);
                }
                return Err(ImapError::Rejected(status.trim().into()));
            }
            if line.starts_with('+') {
                // Inbox sends no literals here; a "+" is a refused XOAUTH2 explaining itself, and
                // an empty answer lets the server end it with NO.
                self.write(b"\r\n").await?;
            }
            if line.starts_with('*') {
                untagged.push(response);
            }
        }
    }

    /// One response: a line, plus any {n} literals and the lines after them. Nothing is taken
    /// from the buffer until the whole response is there, so a timeout halfway loses nothing.
    async fn read_response(&mut self, timeout: Option<Duration>) -> Result<Vec<u8>, ImapError> {
        loop {
            if let Some(end) = response_end(&self.buffer) {
                return Ok(self.buffer.drain(..end).collect());
            }
            let transport = self.transport.as_mut().ok_or(ImapError::Closed)?;
            let data = transport.read(timeout.unwrap_or(TIMEOUT)).await?.ok_or(ImapError::TimedOut)?;
            self.buffer.extend_from_slice(&data);
        }
    }
}

fn is_fetch(nodes: &[ImapNode]) -> bool {
    nodes.len() >= 4 && nodes[2].text().is_some_and(|t| t.eq_ignore_ascii_case("FETCH"))
}

/// SASL XOAUTH2, as Google and Microsoft take it over IMAP and SMTP.
pub fn xoauth2(user: &str, token: &str) -> String {
    base64::engine::general_purpose::STANDARD.encode(format!("user={user}\u{1}auth=Bearer {token}\u{1}\u{1}"))
}

/// A quoted string; CR, LF and NUL can't be sent that way, so they're refused.
pub fn quote(s: &str) -> Result<String, ImapError> {
    if s.contains(['\r', '\n', '\0']) {
        return Err(ImapError::BadInput("Line breaks aren't allowed here.".into()));
    }
    Ok(format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"")))
}

/// `* OK [UIDVALIDITY 3857529045] UIDs valid` → 3857529045.
pub fn uid_validity(line: &str) -> Option<u32> {
    let at = line.to_ascii_uppercase().find("[UIDVALIDITY ")? + "[UIDVALIDITY ".len();
    let digits: String = line[at..].chars().take_while(char::is_ascii_digit).collect();
    digits.parse().ok()
}

/// `* SEARCH 4 9 12` lines → [4, 9, 12].
pub fn search_uids(untagged: &[Vec<u8>]) -> Vec<u32> {
    untagged
        .iter()
        .flat_map(|line| {
            let line = String::from_utf8_lossy(line);
            let words: Vec<&str> = line.split_whitespace().collect();
            if words.len() >= 2 && words[0] == "*" && words[1].eq_ignore_ascii_case("SEARCH") {
                words[2..].iter().filter_map(|w| w.parse().ok()).collect()
            } else {
                Vec::new()
            }
        })
        .collect()
}

/// [1, 2, 3, 7, 9, 10] → "1:3,7,9:10".
pub fn uid_set(uids: &[u32]) -> String {
    let mut parts = Vec::new();
    let mut run: Option<(u32, u32)> = None;
    let part = |(first, last): (u32, u32)| if first == last { first.to_string() } else { format!("{first}:{last}") };
    for uid in uids.iter().copied().collect::<BTreeSet<_>>() {
        match run {
            Some((first, last)) if uid == last + 1 => run = Some((first, uid)),
            _ => {
                if let Some(r) = run {
                    parts.push(part(r));
                }
                run = Some((uid, uid));
            }
        }
    }
    parts.extend(run.map(part));
    parts.join(",")
}

/// RFC 3501 date: 5-Dec-2026.
pub fn search_date(date: DateTime<Utc>) -> String {
    date.format("%-d-%b-%Y").to_string()
}

/// `* 12 EXISTS`, `* 3 EXPUNGE`, `* 4 FETCH (FLAGS …)`: the mailbox moved.
pub fn is_change(line: &str) -> bool {
    let words: Vec<&str> = line.split(' ').filter(|w| !w.is_empty()).take(3).collect();
    words.len() >= 3
        && words[0] == "*"
        && words[1].parse::<i64>().is_ok()
        && ["EXISTS", "EXPUNGE", "FETCH"].contains(&words[2].trim().to_uppercase().as_str())
}

/// Where the first complete response in `data` ends, or None if more is needed.
pub fn response_end(data: &[u8]) -> Option<usize> {
    let mut mark = 0;
    while let Some(p) = data[mark..].windows(2).position(|w| w == b"\r\n") {
        let line = &data[mark..mark + p + 2];
        mark += p + 2;
        let Some(n) = literal_length(line) else { return Some(mark) };
        if data.len() - mark < n {
            return None;
        }
        mark += n;
    }
    None
}

/// The `{n}` a line ends with, if any.
pub fn literal_length(line: &[u8]) -> Option<usize> {
    let s = String::from_utf8_lossy(&line[line.len().saturating_sub(24)..]);
    let s = s.trim_matches(|c| c == '\r' || c == '\n');
    let open = s.rfind('{')?;
    // A negative size from a broken or hostile server would read backwards: usize refuses it.
    s.strip_suffix('}')?[open + 1..].replace('+', "").parse().ok()
}

/// TLS (or STARTTLS-upgradable) TCP, through rustls with Mozilla's roots.
pub struct StreamTransport {
    host: String,
    stream: Stream,
}

enum Stream {
    Plain(TcpStream),
    Tls(Box<TlsStream<TcpStream>>),
    Gone,
}

trait Io: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> Io for T {}

fn io_error(e: std::io::Error) -> ImapError {
    match e.kind() {
        std::io::ErrorKind::UnexpectedEof | std::io::ErrorKind::ConnectionReset | std::io::ErrorKind::BrokenPipe => ImapError::Closed,
        _ => ImapError::Network(e.to_string()),
    }
}

impl StreamTransport {
    /// `tls`: TLS from the first byte; otherwise plain until `start_tls`.
    pub async fn connect(host: &str, port: u16, tls: bool) -> Result<Self, ImapError> {
        let tcp = tokio::time::timeout(TIMEOUT, TcpStream::connect((host, port)))
            .await
            .map_err(|_| ImapError::TimedOut)?
            .map_err(io_error)?;
        let mut transport = StreamTransport { host: host.into(), stream: Stream::Plain(tcp) };
        if tls {
            transport.upgrade().await?;
        }
        Ok(transport)
    }

    async fn upgrade(&mut self) -> Result<(), ImapError> {
        let Stream::Plain(tcp) = std::mem::replace(&mut self.stream, Stream::Gone) else { return Err(ImapError::Closed) };
        // ring keeps the build free of cmake and NASM; its post-quantum gap is why it's deprecated.
        #[allow(deprecated)]
        let provider = rustls::crypto::ring::default_provider();
        let roots = rustls::RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
        let config = rustls::ClientConfig::builder_with_provider(Arc::new(provider))
            .with_safe_default_protocol_versions()
            .map_err(|e| ImapError::Network(e.to_string()))?
            .with_root_certificates(roots)
            .with_no_client_auth();
        let name = rustls::pki_types::ServerName::try_from(self.host.clone())
            .map_err(|_| ImapError::BadInput(format!("“{}” isn't a server name.", self.host)))?;
        let tls = tokio::time::timeout(TIMEOUT, TlsConnector::from(Arc::new(config)).connect(name, tcp))
            .await
            .map_err(|_| ImapError::TimedOut)?
            .map_err(io_error)?;
        self.stream = Stream::Tls(Box::new(tls));
        Ok(())
    }

    fn io(&mut self) -> Result<&mut dyn Io, ImapError> {
        match &mut self.stream {
            Stream::Plain(s) => Ok(s),
            Stream::Tls(s) => Ok(s.as_mut()),
            Stream::Gone => Err(ImapError::Closed),
        }
    }
}

impl ImapTransport for StreamTransport {
    fn write<'a>(&'a mut self, data: &'a [u8]) -> IoFuture<'a, ()> {
        Box::pin(async move {
            let io = self.io()?;
            let sent = async {
                io.write_all(data).await?;
                io.flush().await
            };
            tokio::time::timeout(TIMEOUT, sent).await.map_err(|_| ImapError::TimedOut)?.map_err(io_error)
        })
    }

    fn read(&mut self, timeout: Duration) -> IoFuture<'_, Option<Vec<u8>>> {
        Box::pin(async move {
            let io = self.io()?;
            let mut buf = vec![0; 65536];
            // Reads on tokio's TCP and rustls streams are cancel-safe: a timed-out read loses
            // nothing and the stream lives on (unlike the Mac's URLSession stream).
            match tokio::time::timeout(timeout, io.read(&mut buf)).await {
                Err(_) => Ok(None),
                Ok(Ok(0)) => Err(ImapError::Closed),
                Ok(Ok(n)) => {
                    buf.truncate(n);
                    Ok(Some(buf))
                }
                Ok(Err(e)) => Err(io_error(e)),
            }
        })
    }

    fn start_tls(&mut self) -> IoFuture<'_, ()> {
        Box::pin(self.upgrade())
    }

    fn close(&mut self) {
        self.stream = Stream::Gone;
    }
}
