//! The Mac's IMAP tests (IdleTests, SyncTests, FolderTests, DraftTests, OAuthTests, MailDBTests,
//! CoreTests' IMAPParserTests and MIMETests.encodedWordsQAndJoin), against the same scripted server.

use super::*;
use inbox_core::Address;
use std::collections::VecDeque;
use std::sync::Mutex;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::net::TcpListener;

type Script = Box<dyn Fn(&str) -> Vec<String> + Send>;

struct State {
    queue: VecDeque<Vec<u8>>,
    written: Vec<String>,
    tls_started: bool,
    script: Script,
}

/// A scripted server: answers each line the client writes with the lines `script` gives for it;
/// a read with nothing queued times out. A clone stays with the test to read `written`.
#[derive(Clone)]
struct FakeServer(Arc<Mutex<State>>);

impl FakeServer {
    fn new(script: impl Fn(&str) -> Vec<String> + Send + 'static) -> Self {
        Self::with_greeting("* OK ready", script)
    }

    fn with_greeting(greeting: &str, script: impl Fn(&str) -> Vec<String> + Send + 'static) -> Self {
        FakeServer(Arc::new(Mutex::new(State {
            queue: VecDeque::from([format!("{greeting}\r\n").into_bytes()]),
            written: Vec::new(),
            tls_started: false,
            script: Box::new(script),
        })))
    }

    fn written(&self) -> Vec<String> {
        self.0.lock().unwrap().written.clone()
    }

    fn tls_started(&self) -> bool {
        self.0.lock().unwrap().tls_started
    }

    fn boxed(&self) -> Box<dyn ImapTransport> {
        Box::new(self.clone())
    }
}

impl ImapTransport for FakeServer {
    fn write<'a>(&'a mut self, data: &'a [u8]) -> IoFuture<'a, ()> {
        let line = String::from_utf8_lossy(data).trim_matches(|c| c == '\r' || c == '\n').to_string();
        let mut s = self.0.lock().unwrap();
        let replies = (s.script)(&line);
        s.queue.extend(replies.into_iter().map(|r| format!("{r}\r\n").into_bytes()));
        s.written.push(line);
        Box::pin(async { Ok(()) })
    }

    fn read(&mut self, _timeout: Duration) -> IoFuture<'_, Option<Vec<u8>>> {
        let next = self.0.lock().unwrap().queue.pop_front();
        Box::pin(async move {
            if next.is_none() {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
            Ok(next)
        })
    }

    fn start_tls(&mut self) -> IoFuture<'_, ()> {
        self.0.lock().unwrap().tls_started = true;
        Box::pin(async { Ok(()) })
    }

    fn close(&mut self) {}
}

fn lines(l: &[&str]) -> Vec<String> {
    l.iter().map(|s| s.to_string()).collect()
}

fn client() -> ImapClient {
    ImapClient::new("test", 0, ConnectionSecurity::Tls, false)
}

async fn started(server: &FakeServer) -> ImapClient {
    let mut c = client();
    c.start(server.boxed()).await.unwrap();
    c
}

fn secs(s: f64) -> Duration {
    Duration::from_secs_f64(s)
}

// IdleTests

#[tokio::test]
async fn reports_new_mail_and_ends_idle() {
    let server = FakeServer::new(|line| match line {
        "A1 IDLE" => lines(&["+ idling", "* 5 EXISTS"]),
        "DONE" => lines(&["A1 OK IDLE terminated"]),
        _ => vec![],
    });
    let mut c = started(&server).await;
    assert!(c.idle(secs(5.0), None).await.unwrap());
    assert_eq!(server.written(), ["A1 IDLE", "DONE"]);
}

#[tokio::test]
async fn quiet_idle_ends_at_its_time() {
    let server = FakeServer::new(|line| match line {
        "A1 IDLE" => lines(&["+ idling"]),
        "DONE" => lines(&["A1 OK IDLE terminated"]),
        _ => vec![],
    });
    let mut c = started(&server).await;
    assert!(!c.idle(secs(0.1), Some(secs(0.02))).await.unwrap());
    assert_eq!(server.written().last().unwrap(), "DONE");
}

#[tokio::test]
async fn idle_refused_is_an_error() {
    let server = FakeServer::new(|line| if line == "A1 IDLE" { lines(&["A1 BAD IDLE not supported"]) } else { vec![] });
    let mut c = started(&server).await;
    assert!(matches!(c.idle(secs(1.0), None).await, Err(ImapError::Rejected(_))));
}

#[tokio::test]
async fn reads_capabilities() {
    let server = FakeServer::new(|line| if line == "A1 CAPABILITY" { lines(&["* CAPABILITY IMAP4rev1 IDLE UIDPLUS", "A1 OK"]) } else { vec![] });
    let mut c = started(&server).await;
    assert!(c.capabilities().await.unwrap().contains("IDLE"));
}

#[test]
fn change_lines() {
    assert!(is_change("* 12 EXISTS\r\n"));
    assert!(is_change("* 3 EXPUNGE"));
    assert!(is_change("* 4 FETCH (FLAGS (\\Seen))"));
    assert!(!is_change("* OK Still here"));
    assert!(!is_change("* 0 RECENT"));
}

#[test]
fn response_end_waits_for_whole_literal() {
    assert_eq!(response_end(b"* 1 FETCH (BODY[] {10}\r\nhello"), None);
    let whole = b"* 1 FETCH (BODY[] {10}\r\nhelloworld)\r\nA1 OK\r\n";
    let end = response_end(whole).unwrap();
    assert_eq!(&whole[..end], b"* 1 FETCH (BODY[] {10}\r\nhelloworld)\r\n");
    assert_eq!(response_end(b"* OK no line end"), None);
}

// StartTLSTests

#[tokio::test]
async fn upgrades_after_server_agrees() {
    let server = FakeServer::new(|line| if line == "A1 STARTTLS" { lines(&["A1 OK Begin TLS"]) } else { vec![] });
    let mut c = ImapClient::new("test", 0, ConnectionSecurity::Starttls, false);
    c.start(server.boxed()).await.unwrap();
    assert!(server.tls_started());
}

#[tokio::test]
async fn refused_upgrade_never_sends_password() {
    let server = FakeServer::new(|line| if line == "A1 STARTTLS" { lines(&["A1 NO TLS not available"]) } else { vec![] });
    let mut c = ImapClient::new("test", 0, ConnectionSecurity::Starttls, false);
    assert!(c.start(server.boxed()).await.is_err());
    assert!(!server.tls_started());
    assert!(!server.written().iter().any(|l| l.contains("LOGIN")));
}

// StreamTransportTests: the real transport against a local socket.

/// A server on localhost that answers IDLE with "+ idling" and, after `delay`, new mail;
/// then answers DONE.
async fn new_mail_server(delay: Duration) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        loop {
            let (socket, _) = listener.accept().await.unwrap();
            tokio::spawn(async move {
                let (read, mut write) = socket.into_split();
                let mut read = BufReader::new(read);
                write.write_all(b"* OK ready\r\n").await.unwrap();
                let mut line = String::new();
                read.read_line(&mut line).await.unwrap();
                if !line.starts_with("A1 IDLE") {
                    return;
                }
                write.write_all(b"+ idling\r\n").await.unwrap();
                tokio::time::sleep(delay).await;
                write.write_all(b"* 4 EXISTS\r\n").await.unwrap();
                line.clear();
                read.read_line(&mut line).await.unwrap();
                write.write_all(b"A1 OK IDLE terminated\r\n").await.unwrap();
            });
        }
    });
    port
}

/// The Mac test shows a timed-out URLSession read kills the stream, so IDLE waits in one read.
/// tokio's reads survive a timeout, so here both the polled and the single read hear the mail.
#[tokio::test]
async fn idle_hears_new_mail_with_or_without_polling() {
    let port = new_mail_server(secs(1.5)).await;
    for poll in [Some(secs(0.5)), None] {
        let mut c = ImapClient::new("127.0.0.1", port, ConnectionSecurity::Tls, false);
        c.start(Box::new(StreamTransport::connect("127.0.0.1", port, false).await.unwrap())).await.unwrap();
        assert!(c.idle(secs(5.0), poll).await.unwrap());
    }
}

/// A server that answers every IDLE and every DONE, and is quiet otherwise.
async fn quiet_server() -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        let (socket, _) = listener.accept().await.unwrap();
        let (read, mut write) = socket.into_split();
        let mut read = BufReader::new(read);
        write.write_all(b"* OK ready\r\n").await.unwrap();
        let mut tag = String::new();
        let mut line = String::new();
        while read.read_line(&mut line).await.unwrap_or(0) > 0 {
            let l = line.trim_end();
            let reply = if l.ends_with(" IDLE") {
                tag = l.split(' ').next().unwrap().to_string();
                "+ idling".to_string()
            } else {
                format!("{tag} OK IDLE terminated")
            };
            write.write_all(format!("{reply}\r\n").as_bytes()).await.unwrap();
            line.clear();
        }
    });
    port
}

/// IDLE ends at its time with DONE while the read waits, so the connection lives on for the next.
#[tokio::test]
async fn idle_is_renewed_on_the_same_connection() {
    let port = quiet_server().await;
    let mut c = ImapClient::new("127.0.0.1", port, ConnectionSecurity::Tls, false);
    c.start(Box::new(StreamTransport::connect("127.0.0.1", port, false).await.unwrap())).await.unwrap();
    assert!(!c.idle(secs(1.0), None).await.unwrap());
    assert!(!c.idle(secs(1.0), None).await.unwrap());
}

// PagedFetchTests

async fn fetches(total: usize) -> (Vec<String>, Vec<usize>) {
    let server = FakeServer::new(|line| {
        let parts: Vec<&str> = line.split(' ').collect();
        if parts.len() <= 2 || parts[1] != "FETCH" {
            return vec![];
        }
        let range: Vec<u32> = parts[2].split(':').filter_map(|p| p.parse().ok()).collect();
        let mut out: Vec<String> = (range[0]..=range[1])
            .map(|n| format!(r#"* {n} FETCH (UID {n} FLAGS () INTERNALDATE "01-Jan-2026 10:00:00 +0000" ENVELOPE (NIL "s" NIL NIL NIL NIL NIL NIL NIL NIL))"#))
            .collect();
        out.push(format!("{} OK", parts[0]));
        out
    });
    let mut c = started(&server).await;
    let mut sizes = Vec::new();
    c.fetch_recent_pages(&[50, 200, 500], total, "a", |list| sizes.push(list.len())).await.unwrap();
    (server.written(), sizes)
}

#[tokio::test]
async fn newest_page_first_then_older() {
    let (commands, sizes) = fetches(1000).await;
    let without_tags: Vec<String> = commands.iter().map(|c| c.split(' ').skip(1).collect::<Vec<_>>().join(" ")).collect();
    assert_eq!(
        without_tags,
        [
            "FETCH 951:1000 (UID FLAGS INTERNALDATE ENVELOPE)",
            "FETCH 801:950 (UID FLAGS INTERNALDATE ENVELOPE)",
            "FETCH 501:800 (UID FLAGS INTERNALDATE ENVELOPE)"
        ]
    );
    assert_eq!(sizes, [50, 200, 500]);
}

#[tokio::test]
async fn small_mailbox_is_one_page() {
    let (commands, sizes) = fetches(30).await;
    assert!(commands.len() == 1 && sizes == [30]);
    let (_, mid) = fetches(120).await;
    assert_eq!(mid, [50, 120]);
}

// SignInRefusalTests

async fn login(answer: &'static str, oauth: bool) -> Option<ImapError> {
    let server = FakeServer::new(move |line| if line.starts_with("A1 ") { vec![format!("A1 {answer}")] } else { vec![] });
    let mut c = ImapClient::new("t", 0, ConnectionSecurity::Tls, oauth);
    c.start(server.boxed()).await.unwrap();
    c.login("me@contoso.com", "pw").await.err()
}

#[tokio::test]
async fn a_wrong_password_is_for_good() {
    let error = login("NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)", false).await.unwrap();
    assert_eq!(error, ImapError::Refused("NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)".into()));
    assert!(ImapError::refuses_sign_in(&error));
    assert!(error.to_string().contains("app password"));
}

#[tokio::test]
async fn passing_refusals_are_tried_again() {
    for said in ["NO User is authenticated but not connected.", "NO [UNAVAILABLE] Try again later"] {
        let error = login(said, true).await.unwrap();
        assert_eq!(error, ImapError::Rejected(said.into()));
        assert!(!ImapError::refuses_sign_in(&error));
    }
}

#[tokio::test]
async fn a_refused_command_is_not_a_refused_sign_in() {
    let server = FakeServer::new(|line| match line {
        "A1 SELECT \"INBOX\"" => lines(&["A1 NO Mailbox is busy"]),
        "A2 IDLE" => lines(&["A2 NO Server busy"]),
        _ => vec![],
    });
    let mut c = started(&server).await;
    assert!(!ImapError::refuses_sign_in(&c.select("INBOX").await.unwrap_err()));
    assert!(!ImapError::refuses_sign_in(&c.idle(secs(1.0), None).await.unwrap_err()));
    assert!(!ImapError::refuses_sign_in(&ImapError::TimedOut));
    assert!(!ImapError::refuses_sign_in(&std::io::Error::from(std::io::ErrorKind::TimedOut)));
}

// SyncTests

#[test]
fn uid_sets_and_dates() {
    assert_eq!(uid_set(&[9, 1, 2, 3, 7, 10, 2]), "1:3,7,9:10");
    assert_eq!(uid_set(&[5]), "5");
    assert_eq!(search_date(DateTime::from_timestamp(1_796_428_800, 0).unwrap()), "5-Dec-2026");
}

#[tokio::test]
async fn searches_and_reads_flags() {
    let server = FakeServer::new(|line| match line {
        "A1 UID SEARCH ALL" => lines(&["* SEARCH 3 4 9", "A1 OK done"]),
        "A2 UID SEARCH SINCE 5-Dec-2026" => lines(&["* SEARCH", "A2 OK done"]),
        "A3 UID FETCH 3:* (UID FLAGS)" => lines(&["* 1 FETCH (UID 3 FLAGS (\\Seen \\Flagged))", "* 2 FETCH (FLAGS () UID 4)", "A3 OK done"]),
        _ => vec![],
    });
    let mut c = started(&server).await;
    assert_eq!(c.uids(None).await.unwrap(), [3, 4, 9]);
    assert!(c.uids(DateTime::from_timestamp(1_796_428_800, 0)).await.unwrap().is_empty());
    let flags = c.flags(3).await.unwrap();
    assert_eq!(flags[&3], (true, true));
    assert_eq!(flags[&4], (false, false));
}

#[tokio::test]
async fn fetches_whole_messages_by_uid() {
    let server = FakeServer::new(|line| {
        if line != "A1 UID FETCH 4,9 (UID BODY.PEEK[])" {
            return vec![];
        }
        lines(&["* 1 FETCH (UID 4 BODY[] {4}", "Hi", ")", "* 2 FETCH (BODY[] {5}", "Yo!", " UID 9)", "A1 OK done"])
    });
    let mut c = started(&server).await;
    let got = c.whole_messages(&[9, 4]).await.unwrap();
    assert_eq!(got[&4], b"Hi\r\n");
    assert_eq!(got[&9], b"Yo!\r\n");
}

// FolderTests

#[tokio::test]
async fn list_skips_what_cant_hold_mail() {
    let server = FakeServer::new(|line| {
        if !line.starts_with("A1 LIST") {
            return vec![];
        }
        lines(&[
            r#"* LIST (\Noselect \HasChildren) "/" "[Gmail]""#,
            r#"* LIST (\HasNoChildren) "/" "INBOX""#,
            r#"* LIST (\HasNoChildren \Trash) "/" "[Gmail]/Trash""#,
            "A1 OK",
        ])
    });
    let mut c = started(&server).await;
    let folders = c.folders("g").await.unwrap();
    assert_eq!(folders.iter().map(|f| f.name.as_str()).collect::<Vec<_>>(), ["INBOX", "[Gmail]/Trash"]);
    assert_eq!(folders.iter().map(|f| f.role).collect::<Vec<_>>(), [Some(Role::Inbox), Some(Role::Trash)]);
}

#[tokio::test]
async fn moves_with_move_when_offered() {
    let server = FakeServer::new(|line| match line {
        "A1 CAPABILITY" => lines(&["* CAPABILITY IMAP4rev1 MOVE UIDPLUS", "A1 OK"]),
        r#"A2 UID MOVE 42 "Archive""# => lines(&["* 3 EXPUNGE", "A2 OK Done"]),
        _ => vec![],
    });
    let mut c = started(&server).await;
    c.move_to(42, "Archive").await.unwrap();
    assert_eq!(server.written(), ["A1 CAPABILITY", r#"A2 UID MOVE 42 "Archive""#]);
}

#[tokio::test]
async fn copies_and_expunges_without_move() {
    let server = FakeServer::new(|line| {
        if line == "A1 CAPABILITY" {
            return lines(&["* CAPABILITY IMAP4rev1 UIDPLUS", "A1 OK"]);
        }
        match line.split(' ').next() {
            Some(tag) if line.contains("UID") => vec![format!("{tag} OK")],
            _ => vec![],
        }
    });
    let mut c = started(&server).await;
    c.move_to(7, "Trash").await.unwrap();
    assert_eq!(server.written(), ["A1 CAPABILITY", r#"A2 UID COPY 7 "Trash""#, r"A3 UID STORE 7 +FLAGS.SILENT (\Deleted)", "A4 UID EXPUNGE 7"]);
}

#[tokio::test]
async fn empties_the_selected_mailbox() {
    let server = FakeServer::new(|line| vec![format!("{} OK", line.split(' ').next().unwrap_or(""))]);
    let mut c = started(&server).await;
    c.delete_all().await.unwrap();
    assert_eq!(server.written(), [r"A1 UID STORE 1:* +FLAGS.SILENT (\Deleted)", "A2 EXPUNGE"]);
}

#[tokio::test]
async fn sets_and_clears_flagged() {
    let server = FakeServer::new(|line| {
        if line.starts_with("A1") {
            lines(&["A1 OK"])
        } else if line.starts_with("A2") {
            lines(&["A2 OK"])
        } else {
            vec![]
        }
    });
    let mut c = started(&server).await;
    c.set_flagged(5, true).await.unwrap();
    c.set_flagged(5, false).await.unwrap();
    assert_eq!(server.written(), [r"A1 UID STORE 5 +FLAGS.SILENT (\Flagged)", r"A2 UID STORE 5 -FLAGS.SILENT (\Flagged)"]);
}

// DraftTests

/// Saving replaces the earlier copy: find it by Message-ID, delete it, add the new one as \Draft.
#[tokio::test]
async fn saving_replaces_the_earlier_copy() {
    let server = FakeServer::new(|line| {
        let tag = line.split(' ').next().unwrap_or("");
        if line.contains("UID SEARCH HEADER Message-ID") {
            return vec!["* SEARCH 7".into(), format!("{tag} OK")];
        }
        if line.ends_with("CAPABILITY") {
            return vec!["* CAPABILITY IMAP4rev1 UIDPLUS".into(), format!("{tag} OK")];
        }
        if line.contains(" APPEND ") {
            return lines(&["+ go"]);
        }
        if line.ends_with("draft text") {
            return lines(&["A5 OK APPEND done"]);
        }
        vec![format!("{tag} OK")]
    });
    let mut c = started(&server).await;
    c.save_draft(b"Subject: x\r\n\r\ndraft text", "<abc@example.com>", "Drafts").await.unwrap();
    let written = server.written();
    assert_eq!(written[0], r#"A1 UID SEARCH HEADER Message-ID "<abc@example.com>""#);
    assert!(written.iter().any(|l| l == r"A2 UID STORE 7 +FLAGS.SILENT (\Deleted)"));
    assert!(written.iter().any(|l| l == "A4 UID EXPUNGE 7"));
    assert!(written.iter().any(|l| l == r#"A5 APPEND "Drafts" (\Seen \Draft) {24}"#));
}

// OAuthTests (IMAP parts)

fn sasl() -> String {
    xoauth2("me@outlook.com", "tok")
}

#[test]
fn sasl_is_user_then_bearer() {
    let decoded = base64::engine::general_purpose::STANDARD.decode(sasl()).unwrap();
    assert_eq!(String::from_utf8(decoded).unwrap(), "user=me@outlook.com\u{1}auth=Bearer tok\u{1}\u{1}");
}

#[tokio::test]
async fn imap_signs_in_with_the_token() {
    let server = FakeServer::new(|line| if line.starts_with("A1 AUTHENTICATE XOAUTH2 ") { lines(&["A1 OK AUTHENTICATE completed."]) } else { vec![] });
    let mut c = ImapClient::new("t", 0, ConnectionSecurity::Tls, true);
    c.start(server.boxed()).await.unwrap();
    c.login("me@outlook.com", "tok").await.unwrap();
    assert_eq!(server.written(), [format!("A1 AUTHENTICATE XOAUTH2 {}", sasl())]);
}

#[tokio::test]
async fn imap_refusal_ends_instead_of_hanging() {
    let server = FakeServer::new(|line| {
        if line.starts_with("A1 AUTHENTICATE") {
            lines(&["+ eyJzdGF0dXMiOiI0MDAifQ=="])
        } else if line.is_empty() {
            lines(&["A1 NO AUTHENTICATE failed."])
        } else {
            vec![]
        }
    });
    let mut c = ImapClient::new("t", 0, ConnectionSecurity::Tls, true);
    c.start(server.boxed()).await.unwrap();
    assert_eq!(c.login("me@outlook.com", "old").await, Err(ImapError::Refused("NO AUTHENTICATE failed.".into())));
}

#[test]
fn exchanges_mailboxless_sign_in_is_explained() {
    assert!(ImapError::Rejected("NO User is authenticated but not connected.".into()).to_string().contains("no mailbox"));
}

// MailDBTests

#[test]
fn parses_uid_validity() {
    assert_eq!(uid_validity("* OK [UIDVALIDITY 3857529045] UIDs valid\r\n"), Some(3857529045));
    assert_eq!(uid_validity("* 3 EXISTS"), None);
}

// CoreTests: IMAPParserTests, MIMETests.encodedWordsQAndJoin

#[test]
fn parses_fetch_with_literal() {
    let nodes = parse(b"* 3 FETCH (UID 9 FLAGS (\\Seen) BODY[]<0> {5}\r\nhello)\r\n").unwrap();
    assert_eq!(nodes[0], ImapNode::Atom("*".into()));
    assert_eq!(nodes[2], ImapNode::Atom("FETCH".into()));
    let attrs = nodes[3].items();
    assert_eq!(attrs[0], ImapNode::Atom("UID".into()));
    assert_eq!(attrs[3].items(), [ImapNode::Atom("\\Seen".into())]);
    assert_eq!(attrs[4], ImapNode::Atom("BODY[]<0>".into()));
    assert_eq!(attrs[5], ImapNode::Str(b"hello".to_vec()));
}

#[test]
fn parses_envelope() {
    let raw = r#"* 1 FETCH (UID 42 FLAGS () INTERNALDATE "04-Dec-2026 09:41:00 +0100" ENVELOPE ("Thu, 4 Dec 2026 09:41:00 +0100" "=?UTF-8?B?0JLQuNC30LjRgiDQsiDRgdGC0YPQtNC40Y4=?=" (("Mara Lindqvist" NIL "mara" "studio-lindqvist.se")) NIL NIL (("You" NIL "you" "gmail.com")) NIL NIL NIL "<abc@x>"))"#;
    let nodes = parse(raw.as_bytes()).unwrap();
    let m = summary_from_fetch("a", "INBOX", nodes[3].items()).unwrap();
    assert_eq!(m.uid, 42);
    assert_eq!(m.subject, "Визит в студию");
    assert_eq!(m.from, Address::new("Mara Lindqvist", "mara@studio-lindqvist.se"));
    assert_eq!(m.to[0].email, "you@gmail.com");
    assert!(!m.seen);
    assert_eq!(m.message_id, "<abc@x>");
    // Not in the Swift test: both dates read, 09:41 +0100 is 08:41 UTC.
    assert_eq!(m.date, DateTime::parse_from_rfc3339("2026-12-04T08:41:00Z").unwrap());
    assert_eq!(m.received, Some(m.date));
}

#[test]
fn brackets_inside_atoms() {
    let nodes = parse(b"* OK [UIDVALIDITY 3857529045] UIDs valid\r\n").unwrap();
    assert_eq!(nodes[2], ImapNode::Atom("[UIDVALIDITY 3857529045]".into()));
}

#[test]
fn literal_length_on_line() {
    assert_eq!(literal_length(b"* 1 FETCH (BODY[] {1234}\r\n"), Some(1234));
    assert_eq!(literal_length(b"* OK done\r\n"), None);
    assert_eq!(literal_length(b"* 1 FETCH (BODY[] {-5}\r\n"), None);
    assert!(parse(b"* 1 FETCH (BODY[] {-5}\r\nabc)").is_err());
}

#[test]
fn quotes_and_refuses_line_breaks() {
    assert_eq!(quote(r#"pa"ss\w"#).unwrap(), r#""pa\"ss\\w""#);
    assert!(matches!(quote("a\r\nA2 LOGOUT"), Err(ImapError::BadInput(_))));
}

#[test]
fn encoded_words_q_and_join() {
    assert_eq!(decode_encoded_words("=?ISO-8859-1?Q?Gr=FC=DFe?= =?UTF-8?Q?_aus_Berlin?="), "Grüße aus Berlin");
    assert_eq!(decode_encoded_words("Plain subject"), "Plain subject");
}

/// The real TLS path, against Gmail's greeting and CAPABILITY; signs in to nothing.
/// `cargo test -p inbox-mail -- --ignored real_tls`
#[tokio::test]
#[ignore = "network"]
async fn real_tls_greeting() {
    let mut c = ImapClient::new("imap.gmail.com", 993, ConnectionSecurity::Tls, false);
    c.connect().await.unwrap();
    assert!(c.capabilities().await.unwrap().contains("IMAP4REV1"));
    c.logout().await;
}
