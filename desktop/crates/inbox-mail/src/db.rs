//! Mail kept on this computer: the list, opened bodies and a full-text index (port of MailDB.swift).
//! The same schema as the Mac's, SQLite with FTS5. Used from one thread; `:memory:` for tests.

use anyhow::Result;
use chrono::{DateTime, TimeZone, Utc};
use crate::mcp::Activity;
use inbox_core::outgoing::{OutboxItem, OutgoingMessage};
use inbox_core::{Address, Folder, MessageSummary};
use rusqlite::{Connection, OptionalExtension, Row, params, params_from_iter};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::Path;

/// A mail's opened body as kept: its text, its HTML if any, its attachments' names.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Body {
    pub text: String,
    pub html: Option<String>,
    pub attachments: Vec<String>,
    /// An invitation's text/calendar part (iCalendar), to answer from the reader.
    #[serde(default)]
    pub calendar: Option<String>,
    /// What the receiving server said about the sender (DKIM, SPF, DMARC): the Verified badge.
    #[serde(default)]
    pub auth: Option<inbox_core::mime::AuthResult>,
    /// How to leave a mailing list, from its headers.
    #[serde(default)]
    pub unsubscribe: Option<inbox_core::mime::Unsubscribe>,
}

pub struct MailDb {
    conn: Connection,
}

fn seconds(d: DateTime<Utc>) -> f64 {
    d.timestamp_millis() as f64 / 1000.
}

fn date(s: f64) -> DateTime<Utc> {
    Utc.timestamp_millis_opt((s * 1000.) as i64).single().unwrap_or_default()
}

const SUMMARY: &str = "account, mailbox, uid, from_name, from_email, recipients, subject, date, seen, flagged, message_id, in_reply_to, received";

fn summary(row: &Row) -> rusqlite::Result<MessageSummary> {
    let text = |i| row.get::<_, Option<String>>(i).map(Option::unwrap_or_default);
    Ok(MessageSummary {
        account_id: text(0)?,
        mailbox: text(1)?,
        uid: row.get::<_, i64>(2)? as u32,
        from: Address::new(text(3)?, text(4)?),
        to: serde_json::from_str(&text(5)?).unwrap_or_default(),
        subject: text(6)?,
        date: date(row.get::<_, Option<f64>>(7)?.unwrap_or_default()),
        seen: row.get::<_, Option<i64>>(8)?.unwrap_or_default() != 0,
        flagged: row.get::<_, Option<i64>>(9)?.unwrap_or_default() != 0,
        message_id: text(10)?,
        in_reply_to: row.get(11)?,
        received: row.get::<_, Option<f64>>(12)?.map(date),
    })
}

impl MailDb {
    pub fn open(path: &str) -> Result<Self> {
        if path != ":memory:"
            && let Some(dir) = Path::new(path).parent()
        {
            std::fs::create_dir_all(dir)?;
        }
        let conn = Connection::open(path)?;
        conn.execute_batch(
            "PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS message (
              account TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
              from_name TEXT, from_email TEXT, recipients TEXT, subject TEXT,
              date REAL, seen INTEGER, flagged INTEGER, message_id TEXT, in_reply_to TEXT, received REAL,
              PRIMARY KEY (account, mailbox, uid));
            CREATE INDEX IF NOT EXISTS message_date ON message (date DESC);
            CREATE INDEX IF NOT EXISTS message_sender ON message (lower(from_email));
            CREATE TABLE IF NOT EXISTS body (
              account TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
              text TEXT, html TEXT, attachments TEXT, auth TEXT, calendar TEXT, unsubscribe TEXT, smime TEXT,
              PRIMARY KEY (account, mailbox, uid));
            CREATE TABLE IF NOT EXISTS mailbox (
              account TEXT NOT NULL, name TEXT NOT NULL, uidvalidity INTEGER,
              PRIMARY KEY (account, name));
            CREATE TABLE IF NOT EXISTS folder (account TEXT NOT NULL, list TEXT NOT NULL, PRIMARY KEY (account));
            CREATE TABLE IF NOT EXISTS outbox (
              id TEXT PRIMARY KEY, account TEXT NOT NULL, message TEXT NOT NULL,
              send_after REAL NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT, failed INTEGER NOT NULL DEFAULT 0);
            -- Drafts an assistant left (`Inbox --mcp`, its own process) for the app to put in Drafts; and what it did.
            CREATE TABLE IF NOT EXISTS assistant_draft (id TEXT PRIMARY KEY, account TEXT NOT NULL, message TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS assistant_log (date REAL NOT NULL, tool TEXT NOT NULL, about TEXT NOT NULL);
            -- A search row's rowid is its message's rowid, so it's found directly.
            CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(
              account UNINDEXED, mailbox UNINDEXED, uid UNINDEXED, sender, subject, body,
              tokenize = 'unicode61 remove_diacritics 2');
            PRAGMA user_version = 1;",
        )?;
        Ok(Self { conn })
    }

    // Messages

    pub fn upsert(&mut self, messages: &[MessageSummary]) -> Result<()> {
        let tx = self.conn.transaction()?;
        for m in messages {
            tx.execute(
                "INSERT INTO message (account, mailbox, uid, from_name, from_email, recipients, subject, date, seen, flagged,
                  message_id, in_reply_to, received) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT (account, mailbox, uid) DO UPDATE SET seen = excluded.seen, flagged = excluded.flagged,
                  subject = excluded.subject, from_name = excluded.from_name, from_email = excluded.from_email,
                  in_reply_to = excluded.in_reply_to, received = COALESCE(excluded.received, received)",
                params![m.account_id, m.mailbox, m.uid as i64, m.from.name, m.from.email, serde_json::to_string(&m.to)?, m.subject,
                        seconds(m.date), m.seen as i64, m.flagged as i64, m.message_id, m.in_reply_to, m.received.map(seconds)],
            )?;
            index(&tx, m, None)?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Newest first, every mailbox.
    pub fn messages(&self, limit: usize) -> Result<Vec<MessageSummary>> {
        let mut st = self.conn.prepare(&format!("SELECT {SUMMARY} FROM message ORDER BY date DESC LIMIT ?"))?;
        Ok(st.query_map([limit as i64], summary)?.collect::<rusqlite::Result<_>>()?)
    }

    /// One message by its id, "account/mailbox/uid" (a mailbox can have a / in its name).
    pub fn message(&self, id: &str) -> Result<Option<MessageSummary>> {
        let Some((account, rest)) = id.split_once('/') else { return Ok(None) };
        let Some((mailbox, uid)) = rest.rsplit_once('/') else { return Ok(None) };
        let Ok(uid) = uid.parse::<u32>() else { return Ok(None) };
        let mut st = self.conn.prepare(&format!("SELECT {SUMMARY} FROM message WHERE account = ? AND mailbox = ? AND uid = ?"))?;
        Ok(st.query_row(params![account, mailbox, uid as i64], summary).optional()?)
    }

    /// The UIDs kept for a mailbox: what a fetch already had, so what's new can be told apart.
    pub fn uids(&self, account: &str, mailbox: &str) -> Result<HashSet<u32>> {
        let mut st = self.conn.prepare("SELECT uid FROM message WHERE account = ? AND mailbox = ?")?;
        Ok(st.query_map(params![account, mailbox], |r| r.get::<_, i64>(0))?.filter_map(|u| u.ok()).map(|u| u as u32).collect())
    }

    /// Lowercased sender → their oldest mail kept, for the Screener. The server's receive time where
    /// known: a spammer writing "Date: 2000" isn't an old friend.
    pub fn sender_first_seen(&self) -> Result<HashMap<String, DateTime<Utc>>> {
        let mut st = self.conn.prepare("SELECT lower(from_email), min(COALESCE(received, date)) FROM message GROUP BY lower(from_email)")?;
        let rows = st.query_map([], |r| Ok((r.get::<_, Option<String>>(0)?.unwrap_or_default(), r.get::<_, Option<f64>>(1)?.unwrap_or_default())))?;
        Ok(rows.filter_map(|r| r.ok()).map(|(e, d)| (e, date(d))).collect())
    }

    pub fn count(&self, account: &str, mailbox: &str) -> Result<usize> {
        Ok(self.conn.query_row("SELECT count(*) FROM message WHERE account = ? AND mailbox = ?", params![account, mailbox], |r| r.get::<_, i64>(0))? as usize)
    }

    /// Messages the server no longer has: among UIDs from `lowest` up to the highest fetched, any not
    /// in `present` were deleted or moved. Above the highest stays: mail that came after this fetch began.
    pub fn delete_missing(&mut self, account: &str, mailbox: &str, lowest: u32, present: &HashSet<u32>) -> Result<usize> {
        let highest = present.iter().max().map(|&u| u as i64).unwrap_or(i64::MAX);
        let gone: Vec<i64> = {
            let mut st = self.conn.prepare("SELECT uid FROM message WHERE account = ? AND mailbox = ? AND uid >= ? AND uid <= ?")?;
            st.query_map(params![account, mailbox, lowest as i64, highest], |r| r.get::<_, i64>(0))?
                .filter_map(|u| u.ok())
                .filter(|u| !present.contains(&(*u as u32)))
                .collect()
        };
        let tx = self.conn.transaction()?;
        for uid in &gone {
            delete(&tx, account, mailbox, *uid)?;
        }
        tx.commit()?;
        Ok(gone.len())
    }

    pub fn set_seen(&self, m: &MessageSummary, seen: bool) -> Result<()> {
        self.conn.execute("UPDATE message SET seen = ? WHERE account = ? AND mailbox = ? AND uid = ?",
                          params![seen as i64, m.account_id, m.mailbox, m.uid as i64])?;
        Ok(())
    }

    pub fn set_flagged(&self, m: &MessageSummary, on: bool) -> Result<()> {
        self.conn.execute("UPDATE message SET flagged = ? WHERE account = ? AND mailbox = ? AND uid = ?",
                          params![on as i64, m.account_id, m.mailbox, m.uid as i64])?;
        Ok(())
    }

    /// Gone from this mailbox (moved, deleted); its body and index entry too.
    pub fn remove(&mut self, m: &MessageSummary) -> Result<()> {
        let tx = self.conn.transaction()?;
        delete(&tx, &m.account_id, &m.mailbox, m.uid as i64)?;
        tx.commit()?;
        Ok(())
    }

    /// UIDs only mean something within one UIDVALIDITY: when the server starts a new one for a
    /// mailbox, everything kept for it is dropped. Returns whether it was.
    pub fn reset_if_changed(&mut self, account: &str, mailbox: &str, uid_validity: u32) -> Result<bool> {
        let stored: Option<i64> = self.conn
            .query_row("SELECT uidvalidity FROM mailbox WHERE account = ? AND name = ?", params![account, mailbox], |r| r.get(0))
            .optional()?;
        self.conn.execute("INSERT INTO mailbox VALUES (?, ?, ?) ON CONFLICT (account, name) DO UPDATE SET uidvalidity = excluded.uidvalidity",
                          params![account, mailbox, uid_validity as i64])?;
        match stored {
            Some(s) if s != uid_validity as i64 => {
                let tx = self.conn.transaction()?;
                for table in ["message", "body", "search"] {
                    tx.execute(&format!("DELETE FROM {table} WHERE account = ? AND mailbox = ?"), params![account, mailbox])?;
                }
                tx.commit()?;
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    /// Everything kept for an account: mail, folders, UIDVALIDITYs, unsent mail.
    pub fn remove_account(&mut self, account: &str) -> Result<()> {
        let tx = self.conn.transaction()?;
        for table in ["message", "body", "search", "mailbox", "folder", "outbox", "assistant_draft"] {
            tx.execute(&format!("DELETE FROM {table} WHERE account = ?"), [account])?;
        }
        tx.commit()?;
        Ok(())
    }

    // Folders

    pub fn save_folders(&self, folders: &[Folder], account: &str) -> Result<()> {
        self.conn.execute("INSERT OR REPLACE INTO folder VALUES (?, ?)", params![account, serde_json::to_string(folders)?])?;
        Ok(())
    }

    pub fn folders(&self) -> Result<Vec<Folder>> {
        let mut st = self.conn.prepare("SELECT list FROM folder")?;
        let lists = st.query_map([], |r| r.get::<_, String>(0))?;
        Ok(lists.filter_map(|l| l.ok()).flat_map(|l| serde_json::from_str::<Vec<Folder>>(&l).unwrap_or_default()).collect())
    }

    // Bodies

    pub fn save_body(&mut self, body: &Body, m: &MessageSummary) -> Result<()> {
        let tx = self.conn.transaction()?;
        tx.execute("INSERT OR REPLACE INTO body (account, mailbox, uid, text, html, attachments, calendar, auth, unsubscribe) VALUES (?,?,?,?,?,?,?,?,?)",
                   params![m.account_id, m.mailbox, m.uid as i64, body.text, body.html, serde_json::to_string(&body.attachments)?, body.calendar,
                           body.auth.as_ref().map(serde_json::to_string).transpose()?, body.unsubscribe.as_ref().map(serde_json::to_string).transpose()?])?;
        index(&tx, m, Some(&body.text))?;
        tx.commit()?;
        Ok(())
    }

    pub fn body(&self, m: &MessageSummary) -> Result<Option<Body>> {
        Ok(self.conn
            .query_row("SELECT text, html, attachments, calendar, auth, unsubscribe FROM body WHERE account = ? AND mailbox = ? AND uid = ?",
                       params![m.account_id, m.mailbox, m.uid as i64], |r| {
                Ok(Body {
                    text: r.get::<_, Option<String>>(0)?.unwrap_or_default(),
                    html: r.get(1)?,
                    attachments: serde_json::from_str(&r.get::<_, Option<String>>(2)?.unwrap_or_default()).unwrap_or_default(),
                    calendar: r.get(3)?,
                    auth: r.get::<_, Option<String>>(4)?.and_then(|j| serde_json::from_str(&j).ok()),
                    unsubscribe: r.get::<_, Option<String>>(5)?.and_then(|j| serde_json::from_str(&j).ok()),
                })
            })
            .optional()?)
    }

    // Outbox: mail waiting to go, queued with a short delay for Undo, kept across quits, retried after failures.

    pub fn enqueue(&self, item: &OutboxItem) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO outbox VALUES (?,?,?,?,?,?,?)",
            params![item.id, item.account, serde_json::to_string(&item.message)?, seconds(item.send_after),
                    item.attempts as i64, item.last_error, item.failed as i64],
        )?;
        Ok(())
    }

    pub fn outbox(&self) -> Result<Vec<OutboxItem>> {
        let mut st = self.conn.prepare("SELECT id, account, message, send_after, attempts, last_error, failed FROM outbox ORDER BY send_after")?;
        let rows = st.query_map([], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, f64>(3)?,
                r.get::<_, i64>(4)?, r.get::<_, Option<String>>(5)?, r.get::<_, i64>(6)?))
        })?;
        // A row that no longer reads as a message is skipped, not fatal (as on the Mac).
        Ok(rows
            .filter_map(|r| r.ok())
            .filter_map(|(id, account, message, after, attempts, last_error, failed)| {
                Some(OutboxItem {
                    id, account, message: serde_json::from_str(&message).ok()?, send_after: date(after),
                    attempts: attempts as u32, last_error, failed: failed != 0,
                })
            })
            .collect())
    }

    pub fn remove_from_outbox(&self, id: &str) -> Result<()> {
        self.conn.execute("DELETE FROM outbox WHERE id = ?", [id])?;
        Ok(())
    }

    /// A failed try: when to try again, or, if `permanent`, not until asked.
    pub fn record_failure(&self, id: &str, error: &str, retry_at: DateTime<Utc>, permanent: bool) -> Result<()> {
        self.conn.execute(
            "UPDATE outbox SET attempts = attempts + 1, last_error = ?, send_after = ?, failed = ? WHERE id = ?",
            params![error, seconds(retry_at), permanent as i64, id],
        )?;
        Ok(())
    }

    // AI assistants: drafts waiting for the app, and the log the person sees in Settings.

    pub fn queue_assistant_draft(&self, account: &str, message: &OutgoingMessage) -> Result<()> {
        self.conn.execute("INSERT OR REPLACE INTO assistant_draft VALUES (?,?,?)",
                          params![message.message_id, account, serde_json::to_string(message)?])?;
        Ok(())
    }

    /// (id, account, draft), oldest first.
    pub fn assistant_drafts(&self) -> Result<Vec<(String, String, OutgoingMessage)>> {
        let mut st = self.conn.prepare("SELECT id, account, message FROM assistant_draft ORDER BY rowid")?;
        let rows = st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?)))?;
        Ok(rows.filter_map(|r| r.ok()).filter_map(|(id, a, m)| Some((id, a, serde_json::from_str(&m).ok()?))).collect())
    }

    pub fn remove_assistant_draft(&self, id: &str) -> Result<()> {
        self.conn.execute("DELETE FROM assistant_draft WHERE id = ?", [id])?;
        Ok(())
    }

    /// Kept to the newest 300, as on the Mac.
    pub fn record_assistant(&self, tool: &str, about: &str) -> Result<()> {
        self.conn.execute("INSERT INTO assistant_log VALUES (?,?,?)", params![seconds(Utc::now()), tool, about])?;
        self.conn.execute("DELETE FROM assistant_log WHERE rowid NOT IN (SELECT rowid FROM assistant_log ORDER BY rowid DESC LIMIT 300)", [])?;
        Ok(())
    }

    /// "What it did": newest first.
    pub fn assistant_log(&self, limit: usize) -> Result<Vec<Activity>> {
        let mut st = self.conn.prepare("SELECT date, tool, about FROM assistant_log ORDER BY rowid DESC LIMIT ?")?;
        let rows = st.query_map([limit as i64], |r| Ok(Activity { date: date(r.get(0)?), tool: r.get(1)?, about: r.get(2)? }))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn clear_assistant_log(&self) -> Result<()> {
        self.conn.execute("DELETE FROM assistant_log", [])?;
        Ok(())
    }

    // Search

    /// Ids ("account/mailbox/uid") of messages whose sender, subject or opened body match every
    /// word typed, as a prefix, newest first.
    pub fn search(&self, typed: &str, limit: usize) -> Result<Vec<String>> {
        let Some(query) = fts_query(typed) else { return Ok(vec![]) };
        let mut st = self.conn.prepare(
            "SELECT s.account, s.mailbox, s.uid FROM search s
             JOIN message m ON m.account = s.account AND m.mailbox = s.mailbox AND m.uid = s.uid
             WHERE search MATCH ? ORDER BY m.date DESC LIMIT ?",
        )?;
        let ids = st.query_map(params_from_iter([query, limit.to_string()]), |r| {
            Ok(format!("{}/{}/{}", r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?))
        })?;
        Ok(ids.collect::<rusqlite::Result<_>>()?)
    }
}

/// Each word quoted (so FTS operators and quotes in what was typed are just text) and matched as a
/// prefix: `floor pl` → `"floor"* "pl"*`.
pub fn fts_query(typed: &str) -> Option<String> {
    let words: Vec<String> = typed.split_whitespace().map(|w| format!("\"{}\"*", w.replace('"', "\"\""))).collect();
    (!words.is_empty()).then(|| words.join(" "))
}

fn index(conn: &Connection, m: &MessageSummary, body: Option<&str>) -> Result<()> {
    let Some(id) = conn
        .query_row("SELECT rowid FROM message WHERE account = ? AND mailbox = ? AND uid = ?", params![m.account_id, m.mailbox, m.uid as i64], |r| r.get::<_, i64>(0))
        .optional()?
    else {
        return Ok(());
    };
    // Keep an indexed body when only the headers are written again.
    let kept: Option<String> = if body.is_none() {
        conn.query_row("SELECT body FROM search WHERE rowid = ?", [id], |r| r.get(0)).optional()?.flatten()
    } else {
        None
    };
    conn.execute("DELETE FROM search WHERE rowid = ?", [id])?;
    conn.execute(
        "INSERT INTO search (rowid, account, mailbox, uid, sender, subject, body) VALUES (?,?,?,?,?,?,?)",
        params![id, m.account_id, m.mailbox, m.uid as i64, format!("{} {}", m.from.name, m.from.email), m.subject,
                body.map(str::to_string).or(kept).unwrap_or_default()],
    )?;
    Ok(())
}

fn delete(conn: &Connection, account: &str, mailbox: &str, uid: i64) -> Result<()> {
    if let Some(id) = conn
        .query_row("SELECT rowid FROM message WHERE account = ? AND mailbox = ? AND uid = ?", params![account, mailbox, uid], |r| r.get::<_, i64>(0))
        .optional()?
    {
        conn.execute("DELETE FROM search WHERE rowid = ?", [id])?;
    }
    for table in ["message", "body"] {
        conn.execute(&format!("DELETE FROM {table} WHERE account = ? AND mailbox = ? AND uid = ?"), params![account, mailbox, uid])?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message(uid: u32, subject: &str, from: &str, account: &str, offset: i64, seen: bool, mailbox: &str) -> MessageSummary {
        MessageSummary {
            account_id: account.into(), mailbox: mailbox.into(), uid, from: Address::new(from, "m@studio.se"),
            to: vec![Address::new("", "me@x.com")], subject: subject.into(),
            date: Utc.timestamp_opt(1_800_000_000 + offset, 0).unwrap(), seen, flagged: false,
            message_id: format!("<{uid}@x>"), in_reply_to: None, received: None,
        }
    }
    fn m(uid: u32, subject: &str) -> MessageSummary {
        message(uid, subject, "Mara Lindqvist", "a", 0, false, "INBOX")
    }
    fn db() -> MailDb {
        MailDb::open(":memory:").unwrap()
    }

    #[test]
    fn stores_and_reads_back_newest_first() {
        let mut db = db();
        db.upsert(&[message(1, "Old", "Mara", "a", 0, false, "INBOX"), message(2, "New", "Mara", "a", 100, false, "INBOX")]).unwrap();
        let all = db.messages(10_000).unwrap();
        assert_eq!(all.iter().map(|m| m.subject.as_str()).collect::<Vec<_>>(), ["New", "Old"]);
        assert_eq!(all[0].to[0].email, "me@x.com");
        assert_eq!(db.count("a", "INBOX").unwrap(), 2);
    }

    #[test]
    fn upsert_updates_flags_without_duplicates() {
        let mut db = db();
        db.upsert(&[m(1, "Hi")]).unwrap();
        db.upsert(&[message(1, "Hi", "Mara", "a", 0, true, "INBOX")]).unwrap();
        let all = db.messages(10_000).unwrap();
        assert_eq!(all.len(), 1);
        assert!(all[0].seen);
    }

    #[test]
    fn searches_sender_subject_and_opened_body() {
        let mut db = db();
        let a = m(1, "Studio visit on Thursday");
        let b = message(2, "Grüße aus Berlin", "Kenji Watanabe", "a", 0, false, "INBOX");
        db.upsert(&[a.clone(), b]).unwrap();
        db.save_body(&Body { text: "I've attached the floor plan".into(), ..Default::default() }, &a).unwrap();
        assert_eq!(db.search("floor pl", 500).unwrap(), ["a/INBOX/1"]);
        assert_eq!(db.search("kenji", 500).unwrap(), ["a/INBOX/2"]);
        assert_eq!(db.search("gruße", 500).unwrap(), ["a/INBOX/2"]); // ü folds to u (ß is a letter, not an accent)
        assert!(db.search("GRÜSSE", 500).unwrap().is_empty());
        assert_eq!(db.search("visit thursday", 500).unwrap(), ["a/INBOX/1"]);
        // Headers written again keep the indexed body.
        db.upsert(&[a]).unwrap();
        assert_eq!(db.search("floor", 500).unwrap(), ["a/INBOX/1"]);
    }

    #[test]
    fn typed_operators_are_just_text() {
        let mut db = db();
        db.upsert(&[m(1, "a \"quoted\" OR NOT thing")]).unwrap();
        assert_eq!(db.search("\"quoted\" OR", 500).unwrap(), ["a/INBOX/1"]);
        assert!(db.search("NEAR( *", 500).unwrap().is_empty());
        assert_eq!(fts_query("   "), None);
    }

    #[test]
    fn bodies_round_trip() {
        let mut db = db();
        let one = m(7, "x");
        db.upsert(std::slice::from_ref(&one)).unwrap();
        let body = Body { text: "plain".into(), html: Some("<p>html</p>".into()), attachments: vec!["a.pdf".into()], calendar: Some("BEGIN:VCALENDAR".into()),
                          auth: Some(inbox_core::mime::AuthResult { verdict: Some(inbox_core::mime::Verdict::Verified), ..Default::default() }),
                          unsubscribe: Some(inbox_core::mime::Unsubscribe { web: Some("https://x.example/u".into()), ..Default::default() }) };
        db.save_body(&body, &one).unwrap();
        assert_eq!(db.body(&one).unwrap(), Some(body));
        assert_eq!(db.body(&m(8, "y")).unwrap(), None);
    }

    #[test]
    fn deletes_what_the_server_no_longer_has() {
        let mut db = db();
        let all: Vec<_> = [1, 2, 3, 4, 9].iter().map(|&u| message(u, &format!("m{u}"), "Mara", "a", u as i64, false, "INBOX")).collect();
        db.upsert(&all).unwrap();
        db.delete_missing("a", "INBOX", 2, &HashSet::from([2, 4])).unwrap();
        // 1 is below the window; 9 came after this fetch began: both kept.
        let left: HashSet<u32> = db.messages(10_000).unwrap().iter().map(|m| m.uid).collect();
        assert_eq!(left, HashSet::from([1, 2, 4, 9]));
    }

    #[test]
    fn new_uid_validity_starts_over() {
        let mut db = db();
        assert!(!db.reset_if_changed("a", "INBOX", 10).unwrap());
        db.upsert(&[m(1, "x")]).unwrap();
        assert!(!db.reset_if_changed("a", "INBOX", 10).unwrap());
        assert_eq!(db.count("a", "INBOX").unwrap(), 1);
        assert!(db.reset_if_changed("a", "INBOX", 11).unwrap());
        assert_eq!(db.count("a", "INBOX").unwrap(), 0);
        assert!(db.search("x", 500).unwrap().is_empty());
    }

    #[test]
    fn removing_an_account_leaves_others() {
        let mut db = db();
        db.upsert(&[m(1, "mine"), message(1, "theirs", "Mara", "b", 0, false, "INBOX")]).unwrap();
        db.remove_account("a").unwrap();
        assert_eq!(db.messages(10_000).unwrap().iter().map(|m| m.account_id.as_str()).collect::<Vec<_>>(), ["b"]);
    }

    #[test]
    fn mailboxes_are_separate() {
        let mut db = db();
        db.upsert(&[m(1, "in inbox"), message(1, "in sent", "Mara", "a", 0, false, "Sent Messages")]).unwrap();
        assert_eq!(db.messages(10_000).unwrap().len(), 2);
        assert_eq!(db.count("a", "Sent Messages").unwrap(), 1);
        db.delete_missing("a", "Sent Messages", 0, &HashSet::new()).unwrap();
        let left = db.messages(10_000).unwrap();
        assert_eq!(left.iter().map(|m| m.subject.as_str()).collect::<Vec<_>>(), ["in inbox"]);
        db.set_flagged(&left[0], true).unwrap();
        assert!(db.messages(10_000).unwrap()[0].flagged);
        db.remove(&left[0]).unwrap();
        assert!(db.messages(10_000).unwrap().is_empty());
    }

    #[test]
    fn queue_fail_and_remove() {
        let mut db = db();
        let msg = OutgoingMessage::new(Address::new("", "me@x.com"), vec![Address::new("", "a@b.de")], "s", "b");
        db.enqueue(&OutboxItem::new("me@x.com", msg.clone(), Utc.timestamp_opt(100, 0).unwrap())).unwrap();
        assert_eq!(db.outbox().unwrap()[0].message, msg);
        db.record_failure(&msg.message_id, "busy", Utc.timestamp_opt(200, 0).unwrap(), false).unwrap();
        let item = &db.outbox().unwrap()[0];
        assert!(item.attempts == 1 && item.last_error.as_deref() == Some("busy") && !item.failed && item.send_after.timestamp() == 200);
        db.remove_account("me@x.com").unwrap();
        assert!(db.outbox().unwrap().is_empty());
    }

    #[test]
    fn sender_first_seen_is_the_oldest_mail() {
        let mut db = db();
        db.upsert(&[message(1, "a", "Mara", "a", 50, false, "INBOX"), message(2, "b", "Mara", "a", 10, false, "INBOX")]).unwrap();
        let seen = db.sender_first_seen().unwrap();
        assert_eq!(seen["m@studio.se"].timestamp(), 1_800_000_010);
    }

    #[test]
    fn folders_round_trip() {
        let mut db = db();
        let f = Folder::new("a", "Sent Messages", Some("/"), &["\\Sent"]);
        db.save_folders(std::slice::from_ref(&f), "a").unwrap();
        assert_eq!(db.folders().unwrap(), vec![f]);
        db.remove_account("a").unwrap();
        assert!(db.folders().unwrap().is_empty());
    }
}
