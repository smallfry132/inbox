//! The Mac's SMTPTests (SendingTests.swift), OAuthTests' SMTP sign-in and CoreTests' live SMTP ones.

use super::*;
use crate::imap::IoFuture;
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use std::time::Duration;

type Script = Box<dyn Fn(&str) -> Vec<String> + Send>;

struct State {
    queue: VecDeque<Vec<u8>>,
    written: Vec<String>,
    tls_started: bool,
    script: Script,
}

/// A scripted server, as in the IMAP tests: answers each write with the lines `script` gives for it
/// (CR and LF trimmed off the ends); a read with nothing queued times out.
#[derive(Clone)]
struct FakeServer(Arc<Mutex<State>>);

impl FakeServer {
    fn new(greeting: &str, script: impl Fn(&str) -> Vec<String> + Send + 'static) -> Self {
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
        Box::pin(async move { Ok(next) })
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

fn server(auth: &'static str, rcpt: &'static str) -> FakeServer {
    FakeServer::new("220 smtp.test ready", move |line| {
        if line.starts_with("EHLO") {
            vec!["250-smtp.test".into(), "250-STARTTLS".into(), format!("250-{auth}"), "250 8BITMIME".into()]
        } else if line.starts_with("AUTH PLAIN") {
            lines(&["235 2.7.0 Accepted"])
        } else if line == "AUTH LOGIN" {
            lines(&["334 VXNlcm5hbWU6"])
        } else if line.starts_with("MAIL FROM") || line == "RSET" {
            lines(&["250 OK"])
        } else if line.starts_with("RCPT TO") {
            lines(&[rcpt])
        } else if line == "DATA" {
            lines(&["354 Go ahead"])
        } else if line.ends_with("\r\n.") {
            lines(&["250 2.0.0 queued"])
        } else if line == "STARTTLS" {
            lines(&["220 Ready"])
        } else {
            vec![]
        }
    })
}

fn client(security: ConnectionSecurity, oauth: bool) -> SmtpClient {
    SmtpClient::new("t", 0, security, oauth)
}

#[tokio::test]
async fn sends_a_message() {
    let s = server("AUTH PLAIN LOGIN", "250 OK");
    let mut c = client(ConnectionSecurity::Tls, false);
    c.start(s.boxed()).await.unwrap();
    c.login("me@icloud.com", "abcd-efgh").await.unwrap();
    c.send("me@icloud.com", &["a@b.de".into(), "c@d.de".into()], b"Subject: x\r\n\r\n.hidden\r\nbye\r\n").await.unwrap();
    let w = s.written();
    assert!(w.contains(&format!("AUTH PLAIN {}", STANDARD.encode("\0me@icloud.com\0abcd-efgh"))));
    assert_eq!(w.iter().filter(|l| l.starts_with("RCPT TO")).collect::<Vec<_>>(), ["RCPT TO:<a@b.de>", "RCPT TO:<c@d.de>"]);
    assert_eq!(w.last().unwrap(), "Subject: x\r\n\r\n..hidden\r\nbye\r\n."); // dot-stuffed and terminated
    assert_eq!(w[0], "EHLO [127.0.0.1]");
}

#[tokio::test]
async fn login_only_server_gets_auth_login() {
    let s = server("AUTH LOGIN", "250 OK");
    let mut c = client(ConnectionSecurity::Tls, false);
    c.start(s.boxed()).await.unwrap();
    // The fake answers the user with 334 nowhere, so the second step is refused; the lines sent are what count.
    assert!(c.login("me@x.com", "pw").await.is_err());
    assert_eq!(s.written()[1..], ["AUTH LOGIN", STANDARD.encode("me@x.com").as_str()]);
}

#[tokio::test]
async fn refused_recipient_sends_nothing() {
    let s = server("AUTH PLAIN LOGIN", "550 5.1.1 No such user");
    let mut c = client(ConnectionSecurity::Tls, false);
    c.start(s.boxed()).await.unwrap();
    let e = c.send("me@x.com", &["nobody@b.de".into()], b"x\r\n").await.unwrap_err();
    assert_eq!(e, SmtpError::RecipientRefused { who: "nobody@b.de".into(), text: "5.1.1 No such user".into() });
    assert!(!s.written().contains(&"DATA".to_string()));
    assert!(s.written().contains(&"RSET".to_string()));
    assert!(SmtpError::RecipientRefused { who: "a".into(), text: String::new() }.is_permanent());
    assert!(!SmtpError::Rejected { code: 451, text: "try later".into() }.is_permanent());
}

#[tokio::test]
async fn start_tls_before_auth() {
    let s = server("AUTH PLAIN LOGIN", "250 OK");
    let mut c = client(ConnectionSecurity::Starttls, false);
    c.start(s.boxed()).await.unwrap();
    assert!(s.tls_started());
    assert_eq!(s.written(), ["EHLO [127.0.0.1]", "STARTTLS", "EHLO [127.0.0.1]"]); // again once encrypted
}

#[tokio::test]
async fn no_start_tls_offered_means_no_password() {
    let s = FakeServer::new("220 old", |l| if l.starts_with("EHLO") { lines(&["250-old", "250 AUTH PLAIN"]) } else { vec![] });
    let mut c = client(ConnectionSecurity::Starttls, false);
    assert!(matches!(c.start(s.boxed()).await, Err(SmtpError::Rejected { code: 0, .. })));
    assert!(!s.written().iter().any(|l| l.starts_with("AUTH")));
}

#[test]
fn dot_stuffing() {
    assert_eq!(dot_stuffed(b".\r\n..x\r\nok\r\n"), b"..\r\n...x\r\nok");
}

#[test]
fn explains_refusals() {
    let off = SmtpError::Rejected { code: 535, text: "5.7.139 Authentication unsuccessful, SmtpClientAuthentication is disabled for the Mailbox.".into() };
    assert!(off.to_string().contains("SMTP AUTH"));
    assert_eq!(SmtpError::Rejected { code: 535, text: "5.7.3 nope".into() }.to_string(), "The app password wasn't accepted for sending.");
    assert_eq!(SmtpError::Rejected { code: 554, text: "no".into() }.to_string(), "The outgoing mail server said: 554 no");
}

// OAuthTests

#[tokio::test]
async fn smtp_signs_in_with_the_token_and_explains_a_turned_off_mailbox() {
    let ok = FakeServer::new("220 ready", |l| {
        if l.starts_with("EHLO") {
            lines(&["250-smtp", "250 AUTH LOGIN XOAUTH2"])
        } else if l.starts_with("AUTH XOAUTH2 ") {
            lines(&["235 2.7.0 Authentication successful"])
        } else {
            vec![]
        }
    });
    let mut c = client(ConnectionSecurity::Tls, true);
    c.start(ok.boxed()).await.unwrap();
    c.login("me@outlook.com", "tok").await.unwrap();
    assert_eq!(ok.written().last().unwrap(), &format!("AUTH XOAUTH2 {}", xoauth2("me@outlook.com", "tok")));

    let off = FakeServer::new("220 ready", |l| match l {
        _ if l.starts_with("EHLO") => lines(&["250 AUTH XOAUTH2"]),
        _ if l.starts_with("AUTH") => lines(&["334 eyJzdGF0dXMiOiI1MzUifQ=="]),
        "" => lines(&["535 5.7.139 Authentication unsuccessful, SmtpClientAuthentication is disabled for the Tenant."]),
        _ => vec![],
    });
    let mut refused = client(ConnectionSecurity::Tls, true);
    refused.start(off.boxed()).await.unwrap();
    let e = refused.login("me@contoso.com", "tok").await.unwrap_err();
    assert!(e.to_string().contains("SMTP AUTH"));
    assert_eq!(off.written().last().unwrap(), ""); // the challenge answered empty
}

// CoreTests' live ones: `cargo test -p inbox-mail -- --ignored real_smtp`

#[tokio::test]
#[ignore = "network"]
async fn real_smtp_wrong_password_over_tls() {
    let mut c = SmtpClient::new("smtp.gmail.com", 465, ConnectionSecurity::Tls, false);
    c.connect().await.unwrap();
    assert!(c.login("inbox.test.nobody@gmail.com", "not-a-real-app-password").await.is_err());
    c.quit().await;
}

#[tokio::test]
#[ignore = "network"]
async fn real_smtp_starttls_on_587() {
    let mut c = SmtpClient::new("smtp.mail.me.com", 587, ConnectionSecurity::Starttls, false);
    c.connect().await.unwrap();
    assert!(c.login("inbox.test.nobody@icloud.com", "not-a-real-app-password").await.is_err());
    c.quit().await;
}
