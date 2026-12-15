//! Made-up mail for screenshots and trying Inbox without an account (as the Mac's INBOX_DEMO=1).
//! Every name, address and text here is invented.

use crate::message::{Address, MessageSummary};
use chrono::{Duration, Utc};

/// One made-up mail with its text.
pub struct DemoMail {
    pub summary: MessageSummary,
    pub body: String,
    /// The HTML version, for the newsletter.
    pub html: Option<String>,
    /// An invitation's iCalendar, for the design review.
    pub calendar: Option<String>,
}

pub struct DemoAccount {
    pub id: &'static str,
    pub email: &'static str,
    /// The letter on its square in the sidebar.
    pub mark: &'static str,
}

const ICLOUD: &str = "alex.rivera@icloud.example";
const GMAIL: &str = "alexrivera.mail@gmail.example";

pub fn accounts() -> Vec<DemoAccount> {
    vec![
        DemoAccount { id: ICLOUD, email: ICLOUD, mark: "i" },
        DemoAccount { id: GMAIL, email: GMAIL, mark: "G" },
    ]
}

pub fn mails() -> Vec<DemoMail> {
    let now = Utc::now();
    let mail = |account: &str, uid: u32, name: &str, email: &str, subject: &str, minutes: i64, seen: bool, flagged: bool, body: &str| DemoMail {
        summary: MessageSummary {
            account_id: account.into(),
            mailbox: "INBOX".into(),
            uid,
            from: Address::new(name, email),
            to: vec![Address::new("Alex Rivera", "alex.rivera@icloud.example")],
            subject: subject.into(),
            date: now - Duration::minutes(minutes),
            seen,
            flagged,
            message_id: format!("<demo-{uid}@inbox.example>"),
            in_reply_to: None,
            received: None,
        },
        body: body.into(),
        html: None,
        calendar: None,
    };
    let mut all = vec![
        mail(GMAIL, 1, "GitHub", "noreply@github.example", "[GitHub] Your sign-in code", 2, false, false,
             "Here is your GitHub sign-in code: 482913\n\nIf you didn't try to sign in, you can ignore this mail."),
        mail(ICLOUD, 2, "Mara Lindqvist", "mara@studio.example", "Studio visit on Thursday", 14, false, false,
             "Hi Alex,\n\nThursday at 10 works well for us. We'll show you the new floor plan and the light in the morning.\n\nSee you then,\nMara"),
        mail(GMAIL, 3, "Lumen Bank", "security@lumenbank.example", "Unusual sign-in: confirm it was you", 38, false, false,
             "Dear customer,\n\nWe noticed a sign-in from a new device. If this was you, there's nothing to do."),
        mail(GMAIL, 4, "Nordbahn", "tickets@nordbahn.example", "Your ticket: Hamburg → Berlin", 52, true, false,
             "Have a good trip! ICE 1003, Friday 08:14 from Hamburg Hbf, coach 7, seat 64."),
        mail(ICLOUD, 5, "Jo Okafor", "jo@okafor.example", "Re: Photos from the weekend", 95, false, false,
             "These came out so well! I'll send the rest tonight."),
        mail(GMAIL, 6, "Field Notes", "hello@fieldnotes.example", "Five small habits for a calmer week", 180, true, false,
             "Five small habits for a calmer week: batch the small replies, leave the long ones for the morning…"),
        mail(ICLOUD, 7, "Priya Natarajan", "priya@natarajan.example", "Dinner on Saturday?", 300, true, true,
             "We're having a small dinner on Saturday, nothing fancy. Would you like to come? Around 7."),
        mail(GMAIL, 8, "Kenji Watanabe", "kenji@design.example", "Design review · Wed 16 Dec", 1500, true, false,
             "Hi Alex, can we do the review on Wednesday at 3? Haruto joins from Tokyo."),
    ];
    // The newsletter comes as HTML too, with a picture from the web (blocked until asked) and a tracking pixel.
    if let Some(news) = all.iter_mut().find(|m| m.summary.uid == 6) {
        news.html = Some(NEWSLETTER.into());
    }
    // The design review comes as an invitation for tomorrow at 15:00 UTC, to answer.
    if let Some(review) = all.iter_mut().find(|m| m.summary.uid == 8) {
        let start = (now + Duration::days(1)).format("%Y%m%dT150000Z");
        let end = (now + Duration::days(1)).format("%Y%m%dT160000Z");
        review.calendar = Some(format!(
            "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nUID:design-review@design.example\r\n\
             DTSTART:{start}\r\nDTEND:{end}\r\nSUMMARY:Design review\r\nORGANIZER;CN=Kenji Watanabe:mailto:kenji@design.example\r\n\
             ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:alexrivera.mail@gmail.example\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        ));
    }
    all
}

const NEWSLETTER: &str = r#"<h2>Five small habits for a calmer week</h2>
<p>Notes on reading less and answering better.</p>
<p><img src="https://images.fieldnotes.example/calm.jpg" alt="A quiet desk by a window" width="560"></p>
<table><tr><td><b>1. Batch the small replies</b></td><td>Twice a day, not all day.</td></tr>
<tr><td><b>2. Leave the long ones for the morning</b></td><td>They read better with fresh eyes.</td></tr>
<tr><td><b>3. Let newsletters wait</b></td><td>The weekend is soon enough.</td></tr></table>
<p><a href="https://fieldnotes.example/calm?utm_source=newsletter">Read the whole piece</a></p>
<img src="https://open.fieldnotes.example/o/1x1.gif" width="1" height="1">"#;

