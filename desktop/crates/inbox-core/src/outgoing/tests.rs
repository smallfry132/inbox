//! The Mac's SendingTests (OutgoingMessageTests, OutboxItem), DraftTests, RecipientsTests, SnippetTests
//! and InvitationTests' outgoing ones.

use std::collections::HashSet;

use base64::Engine;
use chrono::{DateTime, TimeZone, Utc};
use mail_parser::MessageParser;

use super::*;

fn me() -> Address {
    Address::new("Quang", "me@icloud.com")
}

fn at(secs: i64) -> DateTime<Utc> {
    Utc.timestamp_opt(secs, 0).unwrap()
}

fn text(m: &OutgoingMessage) -> String {
    String::from_utf8(m.rfc822(at(1_800_000_000), false).unwrap()).unwrap()
}

fn summary(from: Address, to: Vec<Address>, subject: &str, date: DateTime<Utc>, message_id: &str) -> MessageSummary {
    MessageSummary {
        account_id: "a".into(), mailbox: "INBOX".into(), uid: 1, from, to, subject: subject.into(), date, seen: true,
        flagged: false, message_id: message_id.into(), in_reply_to: None, received: None,
    }
}

fn temp_dir() -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

// OutgoingMessageTests

#[test]
fn plain_headers_and_base64_body() {
    let mut m = OutgoingMessage::new(me(), vec![Address::new("Mara Lindqvist", "mara@studio.se")], "Studio visit", "10:30 works.\nSee you.");
    m.bcc = vec![Address::new("", "secret@x.com")];
    let s = text(&m);
    assert!(s.contains("From: \"Quang\" <me@icloud.com>\r\n"));
    assert!(s.contains("To: \"Mara Lindqvist\" <mara@studio.se>\r\n"));
    assert!(s.contains("Subject: Studio visit\r\n"));
    assert!(s.contains("Content-Transfer-Encoding: base64\r\n"));
    assert!(!s.contains("secret@x.com")); // Bcc never in a header
    assert_eq!(m.recipients(), ["mara@studio.se", "secret@x.com"]);
    let body = s.split("\r\n\r\n").nth(1).unwrap().replace("\r\n", "");
    assert_eq!(base64::engine::general_purpose::STANDARD.decode(body).unwrap(), b"10:30 works.\r\nSee you.");
}

#[test]
fn encodes_non_ascii_subjects_and_names() {
    let subject = format!("Grüße aus Berlin — {}", "ä".repeat(40));
    let m = OutgoingMessage::new(Address::new("Квант", "me@yandex.ru"), vec![Address::new("", "a@b.de")], subject.clone(), "x");
    let s = text(&m);
    assert!(s.contains("From: =?UTF-8?B?"));
    let encoded = s.split("\r\nDate:").next().unwrap().split("Subject: ").nth(1).unwrap();
    assert!(encoded.contains("\r\n ")); // folded into several words
    for line in encoded.split("\r\n") {
        assert!(line.chars().count() <= 78);
    }
    let parsed = MessageParser::new().parse(s.as_bytes()).unwrap();
    assert_eq!(parsed.subject(), Some(subject.as_str()));
    assert_eq!(parsed.from().unwrap().first().unwrap().name(), Some("Квант"));
}

#[test]
fn line_breaks_cant_inject_headers() {
    let m = OutgoingMessage::new(me(), vec![Address::new("x\r\nBcc: victim@evil.com", "a@b.de")], "Hi\r\nBcc: victim@evil.com", "x");
    assert!(!text(&m).contains("\r\nBcc:"));
    let bad = OutgoingMessage::new(me(), vec![Address::new("", "a@b.de>\r\nX: y")], "", "");
    assert!(bad.validate().is_err());
}

#[test]
fn needs_a_recipient_and_real_addresses() {
    assert_eq!(OutgoingMessage::new(me(), vec![], "", "").validate(), Err(Problem::NoRecipient));
    assert_eq!(OutgoingMessage::new(me(), vec![Address::new("", "mara")], "", "").validate(), Err(Problem::BadAddress("mara".into())));
}

#[test]
fn reply_keeps_the_thread() {
    let original = summary(
        Address::new("Mara", "mara@studio.se"),
        vec![me(), Address::new("Jo", "jo@studio.se")],
        "Studio visit",
        Utc::now(),
        "<abc@studio.se>",
    );
    let r = OutgoingMessage::reply(&original, "Would 10:30 work?", &me(), false);
    assert_eq!(r.to.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["mara@studio.se"]);
    assert!(r.cc.is_empty());
    assert_eq!(r.subject, "Re: Studio visit");
    assert_eq!(r.in_reply_to.as_deref(), Some("<abc@studio.se>"));
    assert!(r.body.contains("> Would 10:30 work?"));
    let all = OutgoingMessage::reply(&original, "", &me(), true);
    assert_eq!(all.cc.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["jo@studio.se"]); // not me
    let mut re = original.clone();
    re.subject = "RE: x".into();
    assert_eq!(OutgoingMessage::reply(&re, "", &me(), false).subject, "RE: x");
    // eBay's padding isn't quoted as code.
    let padded = OutgoingMessage::reply(&original, "Versand mit DHL\n\n\n\n&#847;&zwnj; &#847;&zwnj; &#847;&zwnj;", &me(), false);
    assert!(!padded.body.contains("&#847;") && !padded.body.contains("&zwnj;"));
    assert!(padded.body.ends_with("> Versand mit DHL"));
}

#[test]
fn parses_typed_address_lists() {
    let list = parse_address_list("Mara Lindqvist <mara@studio.se>, jo@studio.se; \"Kenji W\" <k@x.jp>");
    assert_eq!(list, [Address::new("Mara Lindqvist", "mara@studio.se"), Address::new("", "jo@studio.se"), Address::new("Kenji W", "k@x.jp")]);
}

/// Outlook's "Doe, John" is one person, quoted or not.
#[test]
fn commas_in_names_stay_one_address() {
    let emails = |s: &str| parse_address_list(s).into_iter().map(|a| a.email).collect::<Vec<_>>();
    assert_eq!(emails("\"Doe, John\" <j@x.com>, Mara <m@x.se>"), ["j@x.com", "m@x.se"]);
    assert_eq!(emails("Doe, John <j@x.com>; jo@y.de"), ["j@x.com", "jo@y.de"]);
    assert_eq!(parse_address_list("Doe, John <j@x.com>")[0].name, "Doe, John");
    assert_eq!(parse_address_list("a@x.com, b@y.com").len(), 2);
}

#[test]
fn signature_sits_above_the_quote() {
    assert_eq!(OutgoingMessage::signed("", "Q"), "\n\n-- \nQ");
    assert_eq!(OutgoingMessage::signed("\n\nOn Monday, Mara wrote:\n> Hi", "Q"), "\n\n-- \nQ\n\nOn Monday, Mara wrote:\n> Hi");
    assert_eq!(OutgoingMessage::signed("Hello from a link", "Q"), "Hello from a link\n\n-- \nQ");
    assert_eq!(OutgoingMessage::signed("\n\n> x", ""), "\n\n> x");
}

/// What Inbox sends, Inbox reads back: text, both files, their names.
#[test]
fn attachments_round_trip() {
    let dir = temp_dir();
    // A quote in a file's name is escaped in the header; Windows allows no quote in a file name, so there it's plain.
    let (name, header) = if cfg!(windows) { ("Plan v2.pdf", "name=\"Plan v2.pdf\"") } else { ("Plan \"v2\".pdf", "name=\"Plan \\\"v2\\\".pdf\"") };
    let (pdf, photo) = (dir.join(name), dir.join("Grüße.jpg"));
    let bytes: Vec<u8> = (0..3000).map(|i| (i % 256) as u8).collect();
    std::fs::write(&pdf, &bytes).unwrap();
    std::fs::write(&photo, b"jpeg").unwrap();
    let mut m = OutgoingMessage::new(me(), vec![Address::new("", "a@b.de")], "Files", "Both attached.");
    m.attachments = Some(vec![pdf, photo]);
    let raw = m.rfc822(Utc::now(), false).unwrap();
    let s = String::from_utf8(raw.clone()).unwrap();
    assert!(s.contains("Content-Type: multipart/mixed; boundary="));
    assert!(s.contains(&format!("Content-Type: application/pdf; {header}")));
    assert!(s.contains("filename*=UTF-8''Gr%C3%BC%C3%9Fe.jpg"));
    let parsed = MessageParser::new().parse(&raw).unwrap();
    assert!(parsed.body_text(0).unwrap().contains("Both attached."));
    let files: Vec<_> = parsed.attachments().collect();
    assert_eq!(files.len(), 2);
    let plan = files.iter().find(|p| p.attachment_name() == Some(name)).unwrap();
    assert_eq!(plan.decoded().as_ref(), bytes.as_slice());

    m.attachments = Some(vec![dir.join("gone.zip")]);
    assert_eq!(m.rfc822(Utc::now(), false), Err(Problem::MissingAttachment("gone.zip".into())));
    std::fs::remove_dir_all(dir).ok();
}

// OutboxTests (the item; the queue itself lives in inbox-mail's db)

#[test]
fn outbox_item_starts_untried_under_the_message_id() {
    let m = OutgoingMessage::new(Address::new("", "me@x.com"), vec![Address::new("", "a@b.de")], "s", "b");
    let item = OutboxItem::new("me@x.com", m.clone(), at(100));
    assert_eq!(item.id, m.message_id);
    assert!(item.attempts == 0 && item.last_error.is_none() && !item.failed);
    let json = serde_json::to_string(&item).unwrap();
    assert_eq!(serde_json::from_str::<OutboxItem>(&json).unwrap(), item);
}

// InvitationTests

#[test]
fn outgoing_reply_is_multipart() {
    let mut m = OutgoingMessage::new(Address::new("", "me@example.org"), vec![Address::new("", "mara@example.com")], "Accepted: Roadmap", "Accepted.");
    m.calendar_reply = Some("BEGIN:VCALENDAR\r\nMETHOD:REPLY\r\nEND:VCALENDAR\r\n".into());
    let raw = m.rfc822(Utc::now(), false).unwrap();
    let s = String::from_utf8(raw.clone()).unwrap();
    assert!(s.contains("Content-Type: multipart/alternative"));
    assert!(s.contains("Content-Type: text/calendar; charset=utf-8; method=REPLY"));
    let parsed = MessageParser::new().parse(&raw).unwrap();
    assert_eq!(parsed.body_text(0).unwrap().trim(), "Accepted.");
    let calendar = parsed.parts().find(|p| p.is_content_type("text", "calendar")).unwrap();
    assert!(calendar.text().unwrap().contains("METHOD:REPLY"));
}

#[test]
fn counter_method_is_named() {
    let mut m = OutgoingMessage::new(Address::new("", "me@example.org"), vec![Address::new("", "boss@example.com")], "New Time Proposed: Sync", "How about this?");
    m.calendar_reply = Some("BEGIN:VCALENDAR\r\nMETHOD:COUNTER\r\nEND:VCALENDAR\r\n".into());
    assert!(text(&m).contains("method=COUNTER"));
    m.calendar_reply = Some("BEGIN:VCALENDAR\r\nMETHOD:RE PLY;X\r\n".into());
    assert!(text(&m).contains("method=REPLY\r\n")); // what isn't a method name isn't written
}

// DraftTests

fn draft_me() -> Address {
    Address::new("Me", "me@example.com")
}

#[test]
fn untouched_reply_is_no_draft() {
    let start = OutgoingMessage::new(draft_me(), vec![Address::new("", "a@b.de")], "Re: Hi", "\n\n> quoted");
    let mut now = start.clone();
    assert!(!Draft::changed(&now, &start));
    now.body = "Thanks!\n\n> quoted".into();
    assert!(Draft::changed(&now, &start));
    now = start.clone();
    now.attachments = Some(vec!["/tmp/x.pdf".into()]);
    assert!(Draft::changed(&now, &start));
    now.attachments = Some(vec![]);
    assert!(!Draft::changed(&now, &start)); // none and an empty list are the same
}

#[test]
fn title_falls_back_from_subject_to_text_to_recipient() {
    let mut m = OutgoingMessage::new(draft_me(), vec![Address::new("Ana", "ana@b.de")], "  ", "\nFirst line\nsecond");
    assert_eq!(Draft::new("a", m.clone(), Utc::now()).title(), "First line");
    m.subject = "Plan".into();
    assert_eq!(Draft::new("a", m.clone(), Utc::now()).title(), "Plan");
    m.subject = String::new();
    m.body = String::new();
    assert_eq!(Draft::new("a", m, Utc::now()).title(), "Ana");
}

#[test]
fn kept_as_json() {
    let d = Draft::new("a", OutgoingMessage::new(draft_me(), vec![], "S", "B"), at(1000));
    let json = serde_json::to_string(&d).unwrap();
    assert_eq!(serde_json::from_str::<Draft>(&json).unwrap(), d);
    assert_eq!(d.id(), d.message.message_id);
}

#[test]
fn draft_needs_no_recipient_but_sending_does() {
    let m = OutgoingMessage::new(draft_me(), vec![], "Not yet", "Hello");
    assert!(m.rfc822(Utc::now(), false).is_err());
    let raw = String::from_utf8(m.rfc822(Utc::now(), true).unwrap()).unwrap();
    assert!(raw.contains("Subject: Not yet"));
    assert!(!raw.contains("To:"));
}

#[test]
fn draft_from_another_device_comes_back_whole() {
    let dir = temp_dir();
    let file = dir.join("plan.txt");
    std::fs::write(&file, b"the plan").unwrap();
    let mut written = OutgoingMessage::new(draft_me(), vec![Address::new("Haruto", "haruto@example.com")], "Grüße zum Termin", "Hallo,\nbis Mittwoch.");
    written.cc = vec![Address::new("", "kenji@example.com")];
    written.bcc = vec![Address::new("", "boss@example.com")];
    written.in_reply_to = Some("<a@example.com>".into());
    written.references = vec!["<root@example.com>".into(), "<a@example.com>".into()];
    written.attachments = Some(vec![file]);
    let (back, attachments) = Draft::from_server(&written.rfc822(Utc::now(), true).unwrap(), &Address::new("Fallback", "me@example.com"));
    assert_eq!(back.message_id, written.message_id);
    assert_eq!(back.to, written.to);
    assert_eq!(back.cc.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["kenji@example.com"]);
    assert_eq!(back.bcc.iter().map(|a| a.email.as_str()).collect::<Vec<_>>(), ["boss@example.com"]);
    assert_eq!(back.subject, "Grüße zum Termin");
    assert!(back.body.contains("bis Mittwoch."));
    assert_eq!(back.in_reply_to.as_deref(), Some("<a@example.com>"));
    assert_eq!(back.references, ["<root@example.com>", "<a@example.com>"]);
    assert_eq!(back.from, draft_me());
    assert_eq!(attachments, ["plan.txt"]);
    std::fs::remove_dir_all(dir).ok();
}

// RecipientsTests

fn mail(from: Address, to: Vec<Address>, days_ago: f64) -> MessageSummary {
    let now = at(1_800_000_000);
    summary(from, to, "", now - chrono::Duration::milliseconds((days_ago * 86_400_000.0) as i64), "")
}

#[test]
fn people_you_write_to_come_first() {
    let mara = Address::new("Mara Lindqvist", "mara@studio.se");
    let shop = Address::new("Shop", "news@shop.example");
    let me = Address::new("", "me@x.com");
    let people = recipients::ranked(
        &[mail(me.clone(), vec![mara], 30.0)],
        &[
            mail(shop.clone(), vec![], 1.0),
            mail(shop, vec![], 2.0),
            mail(Address::new("eBay", "noreply@ebay.com"), vec![], 0.0),
            mail(Address::new("Me", "me@x.com"), vec![], 0.0),
        ],
        &HashSet::from(["me@x.com".to_string()]),
        at(1_800_000_000),
    );
    let emails = |l: &[Address]| l.iter().map(|a| a.email.clone()).collect::<Vec<_>>();
    assert_eq!(emails(&people), ["mara@studio.se", "news@shop.example"]); // no no-reply, not me
    let none = HashSet::new();
    assert_eq!(emails(&recipients::matches("lind", &people, &none, 6)), ["mara@studio.se"]);
    assert!(recipients::matches("ma", &people, &HashSet::from(["mara@studio.se".to_string()]), 6).is_empty());
    assert_eq!(recipients::matches("news", &people, &none, 6).len(), 1);
}

#[test]
fn completes_the_word_being_typed() {
    assert_eq!(recipients::typing("Jo <jo@y.de>, ma").0, "ma");
    assert_eq!(recipients::typing("\"Doe, John\" <j@x.com>").0, "\"Doe, John\" <j@x.com>");
    assert_eq!(recipients::complete("Jo <jo@y.de>, ma", "Mara <mara@studio.se>"), "Jo <jo@y.de>, Mara <mara@studio.se>, ");
    assert_eq!(recipients::complete("ma", "Mara <mara@studio.se>"), "Mara <mara@studio.se>, ");
}

#[test]
fn knows_addresses_nobody_reads() {
    for a in [
        "noreply@ebay.com", "no-reply@accounts.google.com", "do_not_reply@bank.de", "DoNotReply@x.com",
        "mailer-daemon@googlemail.com", "bounces+123@mail.example", "no-reply_at_woolsocks_eu_sb4@privaterelay.appleid.com",
    ] {
        assert!(recipients::is_no_reply(a), "{a}");
    }
    for a in ["mara@studio.se", "reply@x.com", "info@noreply-shop.example", "nora.eply@x.com"] {
        assert!(!recipients::is_no_reply(a), "{a}");
    }
}

// SnippetTests

#[test]
fn finds_the_word_being_typed() {
    let t = snippets::token("Our address is ;;s\n\n-- \nQ", "Our address is ;;st\n\n-- \nQ").unwrap();
    assert!(t.word == "st" && t.start == 15 && t.length == 4);
    assert_eq!(snippets::token("x", "x;;").unwrap().word, "");
    assert_eq!(snippets::token("a ;;st", "a ;;st "), None); // a space ends it
    assert_eq!(snippets::token("a ;;stx", "a ;;st"), None); // deleting
    assert_eq!(snippets::token("hello", "hello!"), None);
}

#[test]
fn exact_key_comes_first() {
    let s = [Snippet::new("Studio address", "studio", "A"), Snippet::new("Signature long", "st", "B"), Snippet::new("Invoice", "inv", "C")];
    assert_eq!(snippets::matches("st", &s).iter().map(|x| x.key.as_str()).collect::<Vec<_>>(), ["st", "studio"]);
    assert_eq!(snippets::matches("inv", &s).iter().map(|x| x.text.as_str()).collect::<Vec<_>>(), ["C"]);
    assert_eq!(snippets::matches("", &s).len(), 3);
}

#[test]
fn templates_fill_name_and_date() {
    let date = at(1_800_000_000);
    let filled = MailTemplate::fill("Hi {name},\nas of {date}, {project} is done.", "Lena", date);
    assert!(filled.starts_with("Hi Lena,\nas of "));
    assert!(filled.contains("{project} is done."));
    assert_eq!(MailTemplate::fill("Hi {name},", "", date), "Hi,");
}
