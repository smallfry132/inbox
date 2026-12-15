//! An invitation sent by mail (iMIP, RFC 6047): the first VEVENT of a text/calendar part, and the
//! REPLY or COUNTER that answers it (port of Invitation.swift). The answer goes out as
//! `OutgoingMessage::calendar_reply`.

use std::collections::HashMap;
use std::sync::LazyLock;

use chrono::{DateTime, NaiveDate, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

use super::{local, re};
use crate::message::Address;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Method {
    Request,
    Cancel,
    Publish,
    Reply,
    Other,
}

impl Method {
    fn parse(s: &str) -> Method {
        match s {
            "REQUEST" => Method::Request,
            "CANCEL" => Method::Cancel,
            "PUBLISH" => Method::Publish,
            "REPLY" => Method::Reply,
            _ => Method::Other,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Answer {
    Accepted,
    Tentative,
    Declined,
}

impl Answer {
    pub const ALL: [Answer; 3] = [Answer::Accepted, Answer::Tentative, Answer::Declined];

    pub fn as_str(self) -> &'static str {
        match self {
            Answer::Accepted => "ACCEPTED",
            Answer::Tentative => "TENTATIVE",
            Answer::Declined => "DECLINED",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Invitation {
    pub method: Method,
    pub uid: String,
    pub sequence: i64,
    pub title: String,
    pub start: DateTime<Utc>,
    pub end: Option<DateTime<Utc>>,
    pub all_day: bool,
    /// The zone the organizer keeps it in, when it named one.
    pub zone: Option<Tz>,
    pub location: Option<String>,
    pub notes: Option<String>,
    pub url: Option<String>,
    pub organizer: Option<Address>,
    /// Attendees by address (lowercased), with how each answered.
    pub attendees: Vec<(String, String)>,
    pub repeats: bool,
    /// The event's own lines, kept to write the reply from.
    dtstart_line: String,
    recurrence_id: Option<String>,
    /// The reader's zone: floating and all-day times are read, and whole days written, on its clock.
    local: Tz,
}

impl PartialEq for Invitation {
    fn eq(&self, b: &Self) -> bool {
        self.uid == b.uid && self.sequence == b.sequence && self.method == b.method && self.start == b.start
    }
}

type Params = HashMap<String, String>;

impl Invitation {
    /// An event known from a calendar rather than a mail: enough to propose a new time for it.
    /// `uid` is the iCalendar UID the organizer's app gave it. Set `sequence` after if it has one.
    pub fn new(
        uid: impl Into<String>,
        title: impl Into<String>,
        start: DateTime<Utc>,
        end: Option<DateTime<Utc>>,
        all_day: bool,
        organizer: Option<Address>,
        local: Tz,
    ) -> Self {
        Invitation {
            method: Method::Request,
            uid: uid.into(),
            sequence: 0,
            title: title.into(),
            start,
            end,
            all_day,
            zone: None,
            location: None,
            notes: None,
            url: None,
            organizer,
            attendees: vec![],
            repeats: false,
            dtstart_line: if all_day { format!("DTSTART;VALUE=DATE:{}", day(start, local)) } else { format!("DTSTART:{}", utc(start)) },
            recurrence_id: None,
            local,
        }
    }

    /// The one occurrence of a repeating event it is.
    pub fn occurrence(mut self, recurrence_id: DateTime<Utc>) -> Self {
        self.recurrence_id = Some(format!("RECURRENCE-ID:{}", utc(recurrence_id)));
        self
    }

    /// None when there's no VEVENT with a start. `local` is the reader's zone.
    pub fn parse(ics: &str, local: Tz) -> Option<Self> {
        // Unfold (RFC 5545 §3.1): a line starting with a space or tab continues the one before.
        let text = UNFOLD.replace_all(&ics.replace("\r\n", "\n"), "").into_owned();
        let mut method = Method::Other;
        let mut props: Vec<(String, Params, String, String)> = vec![];
        let (mut in_event, mut depth) = (false, 0);
        for line in text.split('\n').filter(|l| !l.is_empty()) {
            let upper = line.to_uppercase();
            if let Some(m) = upper.strip_prefix("METHOD:") {
                method = Method::parse(m.trim());
            }
            if upper == "BEGIN:VEVENT" {
                in_event = true;
                continue;
            }
            if !in_event {
                continue;
            }
            if upper.starts_with("BEGIN:") {
                depth += 1; // VALARM inside the event
                continue;
            }
            if upper.starts_with("END:") {
                if depth == 0 {
                    break;
                }
                depth -= 1;
                continue;
            }
            if depth == 0
                && let Some((name, params, value)) = property(line)
            {
                props.push((name, params, value, line.to_string()));
            }
        }
        let first = |n: &str| props.iter().find(|p| p.0 == n);
        let dtstart = first("DTSTART")?;
        let (start, all_day, zone) = date(&dtstart.2, &dtstart.1, local)?;
        let end = first("DTEND")
            .and_then(|p| date(&p.2, &p.1, local).map(|d| d.0))
            .or_else(|| first("DURATION").and_then(|p| duration(&p.2)).map(|s| start + chrono::Duration::seconds(s)));
        Some(Invitation {
            method,
            uid: first("UID").map(|p| p.2.clone()).unwrap_or_default(),
            sequence: first("SEQUENCE").and_then(|p| p.2.parse().ok()).unwrap_or(0),
            title: first("SUMMARY").map(|p| unescape(&p.2)).unwrap_or_default(),
            start,
            end,
            all_day,
            zone,
            location: first("LOCATION").map(|p| unescape(&p.2)).filter(|l| !l.is_empty()),
            notes: first("DESCRIPTION").map(|p| unescape(&p.2)),
            url: first("URL").map(|p| p.2.clone()),
            organizer: first("ORGANIZER").map(|p| Address::new(unquote(p.1.get("CN").map_or("", |s| s)), mailto(&p.2))),
            attendees: props
                .iter()
                .filter(|p| p.0 == "ATTENDEE")
                .map(|p| (mailto(&p.2).to_lowercase(), p.1.get("PARTSTAT").cloned().unwrap_or_else(|| "NEEDS-ACTION".into())))
                .collect(),
            repeats: first("RRULE").is_some(),
            dtstart_line: dtstart.3.clone(),
            recurrence_id: first("RECURRENCE-ID").map(|p| p.3.clone()),
            local,
        })
    }

    /// Asked for an answer: a REQUEST you're not the organizer of.
    pub fn wants_answer(&self, me: &str) -> bool {
        self.method == Method::Request
            && self.organizer.as_ref().is_some_and(|o| o.email.to_lowercase() != me.to_lowercase() && !o.email.is_empty())
    }

    pub fn status(&self, me: &str) -> Option<Answer> {
        let me = me.to_lowercase();
        let status = &self.attendees.iter().find(|a| a.0 == me)?.1;
        Answer::ALL.into_iter().find(|a| a.as_str() == status)
    }

    /// The REPLY to send the organizer: the same event, only you, your answer.
    pub fn reply(&self, me: &Address, answer: Answer, now: DateTime<Utc>) -> String {
        let mut lines = self.head("REPLY", now);
        lines.push(self.dtstart_line.clone());
        self.tail(&mut lines, me, answer.as_str());
        finish(lines)
    }

    /// A COUNTER (RFC 5546 §3.2.7): you propose another time to the organizer.
    /// Outlook and Teams show it as "New time proposed" with Accept.
    pub fn counter(&self, me: &Address, start: DateTime<Utc>, end: DateTime<Utc>, comment: &str, now: DateTime<Utc>) -> String {
        let mut lines = self.head("COUNTER", now);
        if self.all_day {
            lines.push(format!("DTSTART;VALUE=DATE:{}", day(start, self.local)));
            lines.push(format!("DTEND;VALUE=DATE:{}", day(end, self.local)));
        } else {
            lines.push(format!("DTSTART:{}", utc(start)));
            lines.push(format!("DTEND:{}", utc(end)));
        }
        self.tail(&mut lines, me, "TENTATIVE");
        let note = comment.trim();
        if !note.is_empty() {
            let end = lines.len() - 2;
            lines.insert(end, format!("COMMENT:{}", escape(note)));
        }
        finish(lines)
    }

    fn head(&self, method: &str, now: DateTime<Utc>) -> Vec<String> {
        vec![
            "BEGIN:VCALENDAR".into(),
            "PRODID:-//Inbox//Inbox//EN".into(),
            "VERSION:2.0".into(),
            format!("METHOD:{method}"),
            "BEGIN:VEVENT".into(),
            format!("UID:{}", clean(&self.uid)),
            format!("SEQUENCE:{}", self.sequence),
            format!("DTSTAMP:{}", utc(now)),
        ]
    }

    fn tail(&self, lines: &mut Vec<String>, me: &Address, partstat: &str) {
        let cn = if me.name.is_empty() { String::new() } else { format!(";CN=\"{}\"", clean(&me.name).replace('"', "'")) };
        lines.extend(self.recurrence_id.clone());
        if let Some(o) = &self.organizer {
            lines.push(format!("ORGANIZER:mailto:{}", clean(&o.email)));
        }
        lines.push(format!("ATTENDEE;PARTSTAT={partstat}{cn}:mailto:{}", clean(&me.email)));
        lines.push(format!("SUMMARY:{}", escape(&self.title)));
        lines.push("END:VEVENT".into());
        lines.push("END:VCALENDAR".into());
    }
}

static UNFOLD: LazyLock<Regex> = LazyLock::new(|| re(r"\n[ \t]"));
static MAILTO: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)^mailto:"));

fn finish(lines: Vec<String>) -> String {
    lines.iter().map(|l| fold(l)).collect::<Vec<_>>().join("\r\n") + "\r\n"
}

fn day(d: DateTime<Utc>, local: Tz) -> String {
    d.with_timezone(&local).format("%Y%m%d").to_string()
}

fn utc(d: DateTime<Utc>) -> String {
    d.format("%Y%m%dT%H%M%SZ").to_string()
}

// Reading

fn property(line: &str) -> Option<(String, Params, String)> {
    // The value starts at the first colon outside quotes.
    let mut quoted = false;
    let colon = line.char_indices().find(|&(_, c)| {
        if c == '"' {
            quoted = !quoted;
        }
        c == ':' && !quoted
    })?;
    let mut head = line[..colon.0].split(';').filter(|s| !s.is_empty());
    let name = head.next()?.to_uppercase();
    let params = head.filter_map(|p| p.split_once('=')).map(|(k, v)| (k.to_uppercase(), v.to_string())).collect();
    Some((name, params, line[colon.0 + 1..].to_string()))
}

/// "20261217T150000Z", "20261217T150000" with TZID, or "20261217" (VALUE=DATE).
fn date(value: &str, params: &Params, local_zone: Tz) -> Option<(DateTime<Utc>, bool, Option<Tz>)> {
    let v = value.trim();
    let digits: String = v.chars().filter(char::is_ascii_digit).collect();
    let num = |from: usize, len: usize| digits.get(from..from + len).and_then(|d| d.parse::<u32>().ok());
    if digits.len() < 8 {
        return None;
    }
    let day = NaiveDate::from_ymd_opt(num(0, 4)? as i32, num(4, 2)?, num(6, 2)?)?;
    let all_day = params.get("VALUE").is_some_and(|v| v.eq_ignore_ascii_case("DATE")) || !v.contains('T');
    if all_day {
        return Some((local(local_zone, day.and_hms_opt(0, 0, 0)?), true, None));
    }
    if digits.len() < 12 {
        return None;
    }
    let t = day.and_hms_opt(num(8, 2)?, num(10, 2)?, num(12, 2).unwrap_or(0))?;
    if v.ends_with('Z') {
        return Some((t.and_utc(), false, None));
    }
    let zone = params.get("TZID").map(|id| unquote(id)).and_then(|id| {
        id.parse::<Tz>().ok().or_else(|| WINDOWS.iter().find(|w| w.0 == id).map(|w| w.1))
    });
    // No zone: floating time, the reader's own clock.
    Some((local(zone.unwrap_or(local_zone), t), false, zone))
}

/// Outlook writes Windows zone names.
pub const WINDOWS: &[(&str, Tz)] = &[
    ("W. Europe Standard Time", Tz::Europe__Berlin),
    ("Central Europe Standard Time", Tz::Europe__Budapest),
    ("Romance Standard Time", Tz::Europe__Paris),
    ("GMT Standard Time", Tz::Europe__London),
    ("Russian Standard Time", Tz::Europe__Moscow),
    ("Eastern Standard Time", Tz::America__New_York),
    ("Central Standard Time", Tz::America__Chicago),
    ("Mountain Standard Time", Tz::America__Denver),
    ("Pacific Standard Time", Tz::America__Los_Angeles),
    ("Tokyo Standard Time", Tz::Asia__Tokyo),
    ("China Standard Time", Tz::Asia__Shanghai),
    ("India Standard Time", Tz::Asia__Kolkata),
    ("AUS Eastern Standard Time", Tz::Australia__Sydney),
    ("UTC", Tz::UTC),
    ("FLE Standard Time", Tz::Europe__Kiev),
    ("E. Europe Standard Time", Tz::Europe__Chisinau),
    ("Singapore Standard Time", Tz::Asia__Singapore),
    ("Korea Standard Time", Tz::Asia__Seoul),
];

/// "PT1H30M", "P1D", in seconds.
fn duration(v: &str) -> Option<i64> {
    let (mut total, mut number, mut in_time) = (0i64, String::new(), false);
    for ch in v.to_uppercase().chars() {
        if ch.is_ascii_digit() {
            number.push(ch);
            continue;
        }
        let n: i64 = number.parse().unwrap_or(0);
        number.clear();
        match ch {
            'T' => in_time = true,
            'W' => total += n * 604_800,
            'D' => total += n * 86_400,
            'H' => total += n * 3600,
            'M' if in_time => total += n * 60,
            'S' => total += n,
            _ => {}
        }
    }
    (total > 0).then_some(total)
}

fn mailto(v: &str) -> String {
    MAILTO.replace(v, "").trim().to_string()
}

fn unquote(s: &str) -> String {
    s.trim_matches('"').to_string()
}

fn unescape(s: &str) -> String {
    s.replace("\\n", "\n").replace("\\N", "\n").replace("\\,", ",").replace("\\;", ";").replace("\\\\", "\\")
}

// Writing

/// No line breaks in a value: they would start a new property.
fn clean(s: &str) -> String {
    s.chars().filter(|c| !matches!(c, '\r' | '\n' | '\0')).collect()
}

fn escape(s: &str) -> String {
    clean(&s.replace('\\', "\\\\").replace(';', "\\;").replace(',', "\\,").replace("\r\n", "\\n").replace('\n', "\\n"))
}

/// Lines of at most 75 bytes, continued with a space, never splitting a character.
fn fold(line: &str) -> String {
    let (mut out, mut count) = (String::new(), 0);
    for ch in line.chars() {
        let n = ch.len_utf8();
        if count + n > 75 {
            out.push_str("\r\n ");
            count = 1;
        }
        out.push(ch);
        count += n;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::outgoing::OutgoingMessage;

    // InvitationTests.swift
    const OUTLOOK: &str = "BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nPRODID:Microsoft Exchange Server 2010\r\nBEGIN:VTIMEZONE\r\n\
        TZID:W. Europe Standard Time\r\nEND:VTIMEZONE\r\nBEGIN:VEVENT\r\nORGANIZER;CN=\"Mara Lind\":mailto:mara@example.com\r\n\
        ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE;CN=me@example.org:mailto:me@example.org\r\n\
        SUMMARY;LANGUAGE=en-US:Roadmap review\\, Q1\r\nDTSTART;TZID=W. Europe Standard Time:20271217T150000\r\n\
        DTEND;TZID=W. Europe Standard Time:20271217T160000\r\nUID:040000008200E00074C5B7101A82E008\r\nSEQUENCE:2\r\n\
        LOCATION:https://teams.microsoft.com/l/meetup-join/abc\r\n\
        DESCRIPTION:Line one\\nLine two that is long enough to be folded by the serv\r\n er when it writes it\r\n\
        RRULE:FREQ=WEEKLY;BYDAY=WE\r\nBEGIN:VALARM\r\nTRIGGER:-PT15M\r\nDESCRIPTION:Reminder\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
    const HERE: Tz = Tz::Europe__Lisbon;

    fn utc_at(s: &str) -> DateTime<Utc> {
        s.parse().unwrap()
    }
    fn epoch() -> DateTime<Utc> {
        DateTime::from_timestamp(0, 0).unwrap()
    }

    #[test]
    fn reads_outlook_request() {
        let i = Invitation::parse(OUTLOOK, HERE).unwrap();
        assert_eq!(i.method, Method::Request);
        assert_eq!(i.title, "Roadmap review, Q1");
        assert_eq!(i.zone, Some(Tz::Europe__Berlin));
        assert_eq!(i.start, utc_at("2027-12-17T14:00:00Z"));
        assert_eq!(i.end, Some(utc_at("2027-12-17T15:00:00Z")));
        assert_eq!(i.organizer, Some(Address::new("Mara Lind", "mara@example.com")));
        assert_eq!(i.notes.as_deref(), Some("Line one\nLine two that is long enough to be folded by the server when it writes it"));
        assert!(i.repeats && i.sequence == 2 && !i.all_day);
        assert!(i.wants_answer("ME@example.org"));
        assert!(!i.wants_answer("mara@example.com"));
        assert_eq!(i.status("me@example.org"), None); // NEEDS-ACTION: not answered yet
    }

    #[test]
    fn utc_all_day_and_duration() {
        let utc = Invitation::parse("BEGIN:VCALENDAR\nMETHOD:PUBLISH\nBEGIN:VEVENT\nDTSTART:20271201T090000Z\nDURATION:PT1H30M\nEND:VEVENT\nEND:VCALENDAR", HERE).unwrap();
        assert_eq!(utc.end.map(|e| (e - utc.start).num_seconds()), Some(5400));
        assert!(!utc.wants_answer("me@example.org"));
        let day = Invitation::parse("BEGIN:VEVENT\nDTSTART;VALUE=DATE:20271224\nSUMMARY:Holiday\nEND:VEVENT", HERE).unwrap();
        assert!(day.all_day);
        assert!(Invitation::parse("BEGIN:VEVENT\nSUMMARY:no start\nEND:VEVENT", HERE).is_none());
    }

    #[test]
    fn reply_carries_only_me_and_cannot_be_injected() {
        let i = Invitation::parse(OUTLOOK, HERE).unwrap();
        let reply = i.reply(&Address::new("Me\r\nATTENDEE:mailto:evil@x.com", "me@example.org"), Answer::Accepted, epoch());
        assert!(reply.contains("METHOD:REPLY"));
        assert!(reply.contains("UID:040000008200E00074C5B7101A82E008"));
        assert!(reply.contains("SEQUENCE:2"));
        assert!(reply.contains("DTSTAMP:19700101T000000Z"));
        assert!(reply.contains("DTSTART;TZID=W. Europe Standard Time:20271217T150000"));
        assert!(reply.contains("PARTSTAT=ACCEPTED"));
        let lines: Vec<&str> = reply.split("\r\n").collect();
        assert_eq!(lines.iter().filter(|l| l.starts_with("ATTENDEE")).count(), 1);
        assert!(lines.iter().all(|l| l.len() <= 75));
    }

    #[test]
    fn mime_finds_the_calendar_part() {
        let raw = format!(
            "Content-Type: multipart/alternative; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/plain\r\n\r\nYou're invited.\r\n--b\r\n\
             Content-Type: text/calendar; method=REQUEST; charset=utf-8\r\n\r\n{OUTLOOK}\r\n--b--\r\n"
        );
        let body = crate::mime::body(raw.as_bytes());
        assert_eq!(body.text, "You're invited.");
        assert!(body.attachments.is_empty());
        assert_eq!(body.calendar.and_then(|c| Invitation::parse(&c, HERE)).map(|i| i.title).as_deref(), Some("Roadmap review, Q1"));
    }

    #[test]
    fn counter_proposes_the_new_time() {
        let i = Invitation::parse(OUTLOOK, HERE).unwrap();
        let start = utc_at("2027-12-18T09:00:00Z");
        let ics = i.counter(&Address::new("Me", "me@example.org"), start, start + chrono::Duration::hours(1), "Thursday is full;\nFriday works", epoch());
        let lines: Vec<&str> = ics.split("\r\n").collect();
        for expected in [
            "METHOD:COUNTER",
            "UID:040000008200E00074C5B7101A82E008",
            "SEQUENCE:2",
            "DTSTART:20271218T090000Z",
            "DTEND:20271218T100000Z",
            "ORGANIZER:mailto:mara@example.com",
            "COMMENT:Thursday is full\\;\\nFriday works",
        ] {
            assert!(lines.contains(&expected), "{expected}");
        }
        assert_eq!(lines.iter().filter(|l| l.starts_with("ATTENDEE")).count(), 1);
        // The comment sits inside the event.
        assert!(lines.iter().position(|l| l.starts_with("COMMENT")) < lines.iter().position(|l| *l == "END:VEVENT"));
    }

    #[test]
    fn counter_from_a_calendar_event() {
        let start = utc_at("2027-12-18T09:00:00Z");
        let i = Invitation::new("abc@example.com", "Sync", start, None, false, Some(Address::new("", "boss@example.com")), HERE);
        let ics = i.counter(&Address::new("", "me@example.org"), start, start + chrono::Duration::minutes(30), "", Utc::now());
        assert!(ics.contains("UID:abc@example.com"));
        assert!(!ics.contains("COMMENT"));
        let mut m = OutgoingMessage::new(Address::new("", "me@example.org"), vec![Address::new("", "boss@example.com")], "New Time Proposed: Sync", "How about this?");
        m.calendar_reply = Some(ics);
        assert!(String::from_utf8(m.rfc822(Utc::now(), false).unwrap()).unwrap().contains("method=COUNTER"));
    }
}
