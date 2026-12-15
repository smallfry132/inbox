use std::sync::Mutex;

use chrono::{TimeZone, Utc};
use chrono_tz::Tz;
use inbox_core::Provider;

use super::*;

#[derive(Debug)]
struct Sent {
    method: String,
    url: String,
    headers: Vec<(String, String)>,
    body: String,
}

impl Sent {
    fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|h| h.0.eq_ignore_ascii_case(name)).map(|h| h.1.as_str())
    }
}

/// Recorded-style answers by method and address (a trailing `*` matches any rest), and what was sent.
#[derive(Default)]
struct Script {
    replies: Vec<(&'static str, String, Response)>,
    sent: Mutex<Vec<Sent>>,
}

impl Script {
    fn on(mut self, method: &'static str, url: &str, status: u16, headers: &[(&str, &str)], body: &str) -> Self {
        let headers = headers.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
        self.replies.push((method, url.into(), Response { status, headers, body: body.as_bytes().to_vec() }));
        self
    }
    fn sent(&self) -> std::sync::MutexGuard<'_, Vec<Sent>> {
        self.sent.lock().unwrap()
    }
}

impl Transport for Script {
    fn send(&self, method: &str, url: &str, headers: &[(&str, String)], body: &[u8]) -> Result<Response, String> {
        self.sent.lock().unwrap().push(Sent {
            method: method.into(),
            url: url.into(),
            headers: headers.iter().map(|(k, v)| (k.to_string(), v.clone())).collect(),
            body: String::from_utf8_lossy(body).into_owned(),
        });
        self.replies
            .iter()
            .find(|(m, u, _)| *m == method && (u == url || u.strip_suffix('*').is_some_and(|p| url.starts_with(p))))
            .map(|r| r.2.clone())
            .ok_or_else(|| format!("unscripted {method} {url}"))
    }
}

fn basic() -> Auth {
    Auth::Basic { user: "me@example.com".into(), password: "app-pass".into() }
}

const BERLIN: Tz = Tz::Europe__Berlin;

fn utc(y: i32, mo: u32, d: u32, h: u32, mi: u32) -> DateTime<Utc> {
    Utc.with_ymd_and_hms(y, mo, d, h, mi, 0).unwrap()
}

// Discovery

/// iCloud: default namespace DAV:, CalDAV and Apple namespaces declared inline, the home on another host.
const ICLOUD_ROOT: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<multistatus xmlns="DAV:"><response><href>/</href><propstat><prop><current-user-principal><href>/1234567890/principal/</href></current-user-principal></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;

const ICLOUD_PRINCIPAL: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<multistatus xmlns="DAV:"><response><href>/1234567890/principal/</href><propstat><prop><calendar-home-set xmlns="urn:ietf:params:xml:ns:caldav"><href xmlns="DAV:">https://p42-caldav.icloud.com:443/1234567890/calendars/</href></calendar-home-set></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;

const ICLOUD_HOME: &str = r##"<?xml version="1.0" encoding="UTF-8"?>
<multistatus xmlns="DAV:">
 <response><href>/1234567890/calendars/</href>
  <propstat><prop><resourcetype><collection/></resourcetype></prop><status>HTTP/1.1 200 OK</status></propstat>
 </response>
 <response><href>/1234567890/calendars/home/</href>
  <propstat><prop>
   <resourcetype><collection/><calendar xmlns="urn:ietf:params:xml:ns:caldav"/></resourcetype>
   <displayname>Home</displayname>
   <calendar-color xmlns="http://apple.com/ns/ical/" symbolic-color="red">#FF2968FF</calendar-color>
   <supported-calendar-component-set xmlns="urn:ietf:params:xml:ns:caldav"><comp name="VEVENT"/></supported-calendar-component-set>
   <current-user-privilege-set><privilege><read/></privilege><privilege><write/></privilege></current-user-privilege-set>
   <getctag xmlns="http://calendarserver.org/ns/">HwoQEgwAAAh</getctag>
   <sync-token>https://www.icloud.com/sync/1</sync-token>
  </prop><status>HTTP/1.1 200 OK</status></propstat>
 </response>
 <response><href>/1234567890/calendars/tasks/</href>
  <propstat><prop>
   <resourcetype><collection/><calendar xmlns="urn:ietf:params:xml:ns:caldav"/></resourcetype>
   <displayname>Reminders</displayname>
   <supported-calendar-component-set xmlns="urn:ietf:params:xml:ns:caldav"><comp name="VTODO"/></supported-calendar-component-set>
  </prop><status>HTTP/1.1 200 OK</status></propstat>
 </response>
 <response><href>/1234567890/calendars/inbox/</href>
  <propstat><prop><resourcetype><collection/><schedule-inbox xmlns="urn:ietf:params:xml:ns:caldav"/></resourcetype></prop><status>HTTP/1.1 200 OK</status></propstat>
 </response>
 <response><href>/1234567890/calendars/shared%20holidays/</href>
  <propstat><prop>
   <resourcetype><collection/><calendar xmlns="urn:ietf:params:xml:ns:caldav"/></resourcetype>
   <displayname>Holidays</displayname>
   <calendar-color xmlns="http://apple.com/ns/ical/">#34AADC</calendar-color>
   <current-user-privilege-set><privilege><read/></privilege><privilege><read-current-user-privilege-set/></privilege></current-user-privilege-set>
  </prop><status>HTTP/1.1 200 OK</status></propstat>
  <propstat><prop><getctag xmlns="http://calendarserver.org/ns/"/><sync-token/></prop><status>HTTP/1.1 404 Not Found</status></propstat>
 </response>
</multistatus>"##;

#[test]
fn discovers_icloud_calendars() {
    let script = Script::default()
        .on("PROPFIND", "https://caldav.icloud.com/", 207, &[], ICLOUD_ROOT)
        .on("PROPFIND", "https://caldav.icloud.com/1234567890/principal/", 207, &[], ICLOUD_PRINCIPAL)
        .on("PROPFIND", "https://p42-caldav.icloud.com/1234567890/calendars/", 207, &[], ICLOUD_HOME);
    let account = Account::new("me@icloud.com", &Provider::icloud(), "");
    let client = Client::with(script, basic());
    let calendars = client.discover(&server(&account)).unwrap();
    assert_eq!(
        calendars,
        vec![
            Calendar {
                url: "https://p42-caldav.icloud.com/1234567890/calendars/home/".into(),
                name: "Home".into(),
                color: Some(0xFF2968),
                read_only: false,
                ctag: Some("HwoQEgwAAAh".into()),
                sync_token: Some("https://www.icloud.com/sync/1".into()),
            },
            Calendar {
                url: "https://p42-caldav.icloud.com/1234567890/calendars/shared%20holidays/".into(),
                name: "Holidays".into(),
                color: Some(0x34AADC),
                read_only: true,
                ctag: None,
                sync_token: None,
            },
        ]
    );
    let sent = client.transport.sent();
    assert_eq!(sent.iter().map(|s| s.header("Depth").unwrap()).collect::<Vec<_>>(), ["0", "0", "1"]);
    assert!(sent.iter().all(|s| s.method == "PROPFIND" && s.header("Authorization").is_some()));
    assert!(sent[0].body.contains("current-user-principal") && sent[1].body.contains("calendar-home-set"));
    assert!(sent[2].body.contains("<a:calendar-color/>") && sent[2].body.contains("<d:current-user-privilege-set/>"));
}

/// Fastmail-ish: prefixed elements with prefixes of its own.
const FASTMAIL_HOME: &str = r##"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:" xmlns:CAL="urn:ietf:params:xml:ns:caldav" xmlns:X1="http://apple.com/ns/ical/" xmlns:CS="http://calendarserver.org/ns/">
 <D:response><D:href>/dav/calendars/user/me@fastmail.com/</D:href>
  <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
 <D:response><D:href>/dav/calendars/user/me@fastmail.com/Default/</D:href>
  <D:propstat><D:prop>
   <D:resourcetype><D:collection/><CAL:calendar/></D:resourcetype>
   <D:displayname>Calendar</D:displayname>
   <X1:calendar-color>#3a429c</X1:calendar-color>
   <CAL:supported-calendar-component-set><CAL:comp name="VEVENT"/><CAL:comp name="VTODO"/></CAL:supported-calendar-component-set>
   <D:current-user-privilege-set><D:privilege><D:read/></D:privilege><D:privilege><D:write-content/></D:privilege><D:privilege><D:bind/></D:privilege></D:current-user-privilege-set>
   <CS:getctag>3145-1734260000</CS:getctag>
   <D:sync-token>https://caldav.fastmail.com/sync/3145</D:sync-token>
  </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
 <D:response><D:href>/dav/calendars/user/me@fastmail.com/Untitled/</D:href>
  <D:propstat><D:prop><D:resourcetype><D:collection/><CAL:calendar/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
</D:multistatus>"##;

#[test]
fn discovers_fastmail_calendars() {
    let principal = r#"<D:multistatus xmlns:D="DAV:"><D:response><D:href>/dav/</D:href><D:propstat><D:prop><D:current-user-principal><D:href>/dav/principals/user/me@fastmail.com/</D:href></D:current-user-principal></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>"#;
    let home = r#"<D:multistatus xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:response><D:href>/dav/principals/user/me@fastmail.com/</D:href><D:propstat><D:prop><C:calendar-home-set><D:href>/dav/calendars/user/me@fastmail.com/</D:href></C:calendar-home-set></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>"#;
    let script = Script::default()
        .on("PROPFIND", "https://caldav.fastmail.com/dav/", 207, &[], principal)
        .on("PROPFIND", "https://caldav.fastmail.com/dav/principals/user/me@fastmail.com/", 207, &[], home)
        .on("PROPFIND", "https://caldav.fastmail.com/dav/calendars/user/me@fastmail.com/", 207, &[], FASTMAIL_HOME);
    let account = Account::new("me@fastmail.com", &Provider::fastmail(), "");
    let calendars = Client::with(script, basic()).discover(&server(&account)).unwrap();
    assert_eq!(calendars.len(), 2);
    assert_eq!((calendars[0].name.as_str(), calendars[0].color, calendars[0].read_only), ("Calendar", Some(0x3A429C), false));
    assert_eq!(calendars[0].ctag.as_deref(), Some("3145-1734260000"));
    // No name, colour or privileges given: named after its path, writable.
    assert_eq!((calendars[1].name.as_str(), calendars[1].color, calendars[1].read_only), ("Untitled", None, false));
}

#[test]
fn well_known_redirect_keeps_the_password_on_the_same_host_only() {
    let principal = r#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/</d:href><d:propstat><d:prop><d:current-user-principal><d:href>/remote.php/dav/principals/users/me/</d:href></d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#;
    let home = r#"<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/remote.php/dav/principals/users/me/</d:href><d:propstat><d:prop><cal:calendar-home-set><d:href>/remote.php/dav/calendars/me/</d:href></cal:calendar-home-set></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#;
    let script = Script::default()
        .on("PROPFIND", "https://example.org/", 404, &[], "")
        .on("PROPFIND", "https://example.org/.well-known/caldav", 301, &[("Location", "/remote.php/dav/")], "")
        .on("PROPFIND", "https://example.org/remote.php/dav/", 207, &[], principal)
        .on("PROPFIND", "https://example.org/remote.php/dav/principals/users/me/", 207, &[], home)
        .on("PROPFIND", "https://example.org/remote.php/dav/calendars/me/", 207, &[], FASTMAIL_HOME);
    let client = Client::with(script, basic());
    // A bare server address that doesn't answer is tried at its /.well-known/caldav.
    assert_eq!(client.discover("https://example.org").unwrap().len(), 2);
    let sent = client.transport.sent();
    let urls: Vec<&str> = sent.iter().map(|s| s.url.as_str()).collect();
    assert_eq!(&urls[..3], ["https://example.org/", "https://example.org/.well-known/caldav", "https://example.org/remote.php/dav/"]);
    assert_eq!(sent[2].method, "PROPFIND");
    assert_eq!(sent[2].header("Authorization"), Some("Basic bWVAZXhhbXBsZS5jb206YXBwLXBhc3M="));

    // Another host: no password there, and its refusal asks for signing in again.
    let script = Script::default()
        .on("PROPFIND", "https://example.org/.well-known/caldav", 302, &[("Location", "https://dav.elsewhere.net/caldav/")], "")
        .on("PROPFIND", "https://dav.elsewhere.net/caldav/", 401, &[], "");
    let client = Client::with(script, basic());
    assert_eq!(client.principal("https://example.org/.well-known/caldav"), Err(Error::SignInRefused));
    assert_eq!(client.transport.sent()[1].header("Authorization"), None);

    // Never over plain http.
    let script = Script::default().on("PROPFIND", "https://example.org/", 301, &[("Location", "http://example.org/dav/")], "");
    assert!(matches!(Client::with(script, basic()).principal("https://example.org/"), Err(Error::Invalid(_))));
}

#[test]
fn servers_by_provider() {
    let at = |email: &str| server(&Account::new(email, &Provider::detect(email).unwrap(), ""));
    assert_eq!(at("me@icloud.com"), "https://caldav.icloud.com");
    assert_eq!(at("me@fastmail.com"), "https://caldav.fastmail.com/dav/");
    assert_eq!(at("me@yahoo.co.uk"), "https://caldav.calendar.yahoo.com");
    assert_eq!(at("me@posteo.net"), "https://posteo.de:8443");
    assert_eq!(at("me@mailbox.org"), "https://dav.mailbox.org/caldav");
    assert_eq!(at("me@example.org"), "https://example.org/.well-known/caldav");
}

// Events

const REPORT: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<multistatus xmlns="DAV:">
 <response><href>/1234567890/calendars/home/berlin.ics</href><propstat><prop><getetag>"e-berlin"</getetag><calendar-data xmlns="urn:ietf:params:xml:ns:caldav">BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTIMEZONE
TZID:Europe/Berlin
BEGIN:STANDARD
DTSTART:19701025T030000
TZOFFSETFROM:+0200
TZOFFSETTO:+0100
END:STANDARD
END:VTIMEZONE
BEGIN:VEVENT
UID:berlin-1
DTSTAMP:20261201T100000Z
DTSTART;TZID=Europe/Berlin:20261217T150000
DTEND;TZID=Europe/Berlin:20261217T160000
SUMMARY:Studio visit\; floor plan\, light
LOCATION:Kastanienallee 12\, Berlin
DESCRIPTION:Bring the plan\nand the keys. This line is long enough to be fol
 ded by the server.
URL:https://example.com/visit
ORGANIZER;CN="Mara K":mailto:mara@example.com
ATTENDEE;PARTSTAT=ACCEPTED:mailto:me@example.com
BEGIN:VALARM
ACTION:DISPLAY
DESCRIPTION:Reminder
TRIGGER:-PT15M
END:VALARM
END:VEVENT
END:VCALENDAR
</calendar-data></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/1234567890/calendars/home/holiday.ics</href><propstat><prop><getetag>"e-holiday"</getetag><calendar-data xmlns="urn:ietf:params:xml:ns:caldav"><![CDATA[BEGIN:VCALENDAR
BEGIN:VEVENT
UID:holiday-1
DTSTART;VALUE=DATE:20261218
DTEND;VALUE=DATE:20261219
SUMMARY:Day off
END:VEVENT
END:VCALENDAR
]]></calendar-data></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/1234567890/calendars/home/call.ics</href><propstat><prop><getetag>"e-call"</getetag><calendar-data xmlns="urn:ietf:params:xml:ns:caldav">BEGIN:VCALENDAR&#13;
BEGIN:VEVENT&#13;
UID:call-1&#13;
DTSTART:20261219T090000Z&#13;
DURATION:PT30M&#13;
SUMMARY:Call &amp; notes&#13;
END:VEVENT&#13;
END:VCALENDAR&#13;
</calendar-data></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/1234567890/calendars/home/floating.ics</href><propstat><prop><getetag>"e-float"</getetag><calendar-data xmlns="urn:ietf:params:xml:ns:caldav">BEGIN:VCALENDAR
BEGIN:VEVENT
UID:float-1
DTSTART:20261220T080000
DTEND:20261220T090000
SUMMARY:Run
END:VEVENT
END:VCALENDAR
</calendar-data></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/1234567890/calendars/home/old.ics</href><propstat><prop><getetag>"e-old"</getetag><calendar-data xmlns="urn:ietf:params:xml:ns:caldav">BEGIN:VCALENDAR
BEGIN:VEVENT
UID:old-1
DTSTART:20250101T090000Z
SUMMARY:Outside the span
END:VEVENT
END:VCALENDAR
</calendar-data></prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>"#;

const HOME: &str = "https://p42-caldav.icloud.com/1234567890/calendars/home/";

fn december() -> Range<DateTime<Utc>> {
    utc(2026, 12, 14, 0, 0)..utc(2026, 12, 21, 0, 0)
}

fn fetched() -> (Client<Script>, Vec<Event>) {
    let client = Client::with(Script::default().on("REPORT", HOME, 207, &[], REPORT), basic());
    let events = client.events(HOME, december(), BERLIN).unwrap();
    (client, events)
}

#[test]
fn reads_events_in_a_span() {
    let (client, events) = fetched();
    let sent = &client.transport.sent()[0];
    assert_eq!((sent.method.as_str(), sent.header("Depth")), ("REPORT", Some("1")));
    assert!(sent.body.contains(r#"<c:time-range start="20261214T000000Z" end="20261221T000000Z"/>"#));
    assert!(sent.body.contains(r#"<c:comp-filter name="VEVENT">"#) && sent.body.contains("<c:calendar-data/>"));

    let titles: Vec<&str> = events.iter().map(|e| e.title.as_str()).collect();
    assert_eq!(titles, ["Studio visit; floor plan, light", "Day off", "Call & notes", "Run"]);

    let visit = &events[0];
    assert_eq!((visit.start, visit.end, visit.all_day), (utc(2026, 12, 17, 14, 0), utc(2026, 12, 17, 15, 0), false));
    assert_eq!(visit.uid, "berlin-1");
    assert_eq!(visit.href, format!("{HOME}berlin.ics"));
    assert_eq!(visit.etag, "\"e-berlin\"");
    assert_eq!(visit.location.as_deref(), Some("Kastanienallee 12, Berlin"));
    // Unfolded, unescaped, and the alarm's DESCRIPTION isn't the event's.
    assert_eq!(visit.notes.as_deref(), Some("Bring the plan\nand the keys. This line is long enough to be folded by the server."));
    assert_eq!(visit.url.as_deref(), Some("https://example.com/visit"));
    assert_eq!(visit.organizer.as_deref(), Some("mara@example.com"));
    assert!(!visit.recurring && visit.recurrence_id.is_none());

    // All day: Berlin's midnight to the next.
    let day = &events[1];
    assert_eq!((day.start, day.end, day.all_day), (utc(2026, 12, 17, 23, 0), utc(2026, 12, 18, 23, 0), true));
    // UTC with a DURATION, CRLF line ends.
    assert_eq!((events[2].start, events[2].end), (utc(2026, 12, 19, 9, 0), utc(2026, 12, 19, 9, 30)));
    // Floating: the reader's own clock.
    assert_eq!((events[3].start, events[3].end), (utc(2026, 12, 20, 7, 0), utc(2026, 12, 20, 8, 0)));
}

fn expand(ics: &str, range: Range<DateTime<Utc>>, local: Tz) -> Vec<Event> {
    ics::occurrences(ics, "https://x/e.ics", "\"1\"", &range, local)
}

#[test]
fn weekly_by_day_with_exdate_and_an_override_across_summer_time() {
    let ics = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:standup\r\n\
        DTSTART;TZID=/mozilla.org/20050126_1/Europe/Berlin:20261019T090000\r\nDTEND;TZID=Europe/Berlin:20261019T093000\r\n\
        RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR\r\nEXDATE;TZID=Europe/Berlin:20261104T090000\r\nSUMMARY:Standup\r\nEND:VEVENT\r\n\
        BEGIN:VEVENT\r\nUID:standup\r\nRECURRENCE-ID;TZID=Europe/Berlin:20261106T090000\r\n\
        DTSTART;TZID=Europe/Berlin:20261106T140000\r\nDTEND;TZID=Europe/Berlin:20261106T143000\r\nSUMMARY:Standup (moved)\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
    let events = expand(ics, utc(2026, 10, 26, 0, 0)..utc(2026, 11, 9, 0, 0), BERLIN);
    let got: Vec<(DateTime<Utc>, &str)> = events.iter().map(|e| (e.start, e.title.as_str())).collect();
    assert_eq!(
        got,
        [
            // 9:00 in Berlin: 07:00Z in summer time, 08:00Z after 25 October.
            (utc(2026, 10, 26, 8, 0), "Standup"),
            (utc(2026, 10, 28, 8, 0), "Standup"),
            (utc(2026, 10, 30, 8, 0), "Standup"),
            (utc(2026, 11, 2, 8, 0), "Standup"),
            (utc(2026, 11, 6, 13, 0), "Standup (moved)"),
        ]
    );
    assert!(events.iter().all(|e| e.recurring && e.end - e.start == chrono::Duration::minutes(30)));
    assert_eq!(events[0].recurrence_id, Some(utc(2026, 10, 26, 8, 0)));
    assert_eq!(events[4].recurrence_id, Some(utc(2026, 11, 6, 8, 0)));
    // Before the first change of the clocks: 07:00Z.
    assert_eq!(expand(ics, utc(2026, 10, 19, 0, 0)..utc(2026, 10, 20, 0, 0), BERLIN)[0].start, utc(2026, 10, 19, 7, 0));
}

#[test]
fn monthly_count_skips_months_without_the_day() {
    let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:m\nDTSTART:20260131T100000Z\nDTEND:20260131T110000Z\nRRULE:FREQ=MONTHLY;COUNT=4\nSUMMARY:Rent\nEND:VEVENT\nEND:VCALENDAR\n";
    let starts: Vec<_> = expand(ics, utc(2026, 1, 1, 0, 0)..utc(2027, 1, 1, 0, 0), BERLIN).iter().map(|e| e.start).collect();
    assert_eq!(starts, [utc(2026, 1, 31, 10, 0), utc(2026, 3, 31, 10, 0), utc(2026, 5, 31, 10, 0), utc(2026, 7, 31, 10, 0)]);
    // A span after the first: the count still runs from the start.
    assert_eq!(expand(ics, utc(2026, 6, 1, 0, 0)..utc(2027, 1, 1, 0, 0), BERLIN).len(), 1);
}

#[test]
fn until_is_inclusive_and_intervals_skip() {
    let ny = Tz::America__New_York;
    let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:d\nDTSTART;TZID=America/New_York:20261228T180000\nDTEND;TZID=America/New_York:20261228T190000\n\
        RRULE:FREQ=DAILY;INTERVAL=2;UNTIL=20270103T230000Z\nSUMMARY:Lights\nEND:VEVENT\nEND:VCALENDAR\n";
    let starts: Vec<_> = expand(ics, utc(2026, 12, 1, 0, 0)..utc(2027, 2, 1, 0, 0), ny).iter().map(|e| e.start).collect();
    assert_eq!(starts, [utc(2026, 12, 28, 23, 0), utc(2026, 12, 30, 23, 0), utc(2027, 1, 1, 23, 0), utc(2027, 1, 3, 23, 0)]);

    // Yearly, all day, on 29 February: only in leap years.
    let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:y\nDTSTART;VALUE=DATE:20200229\nRRULE:FREQ=YEARLY\nSUMMARY:Leap\nEND:VEVENT\nEND:VCALENDAR\n";
    let leap = expand(ics, utc(2026, 1, 1, 0, 0)..utc(2030, 1, 1, 0, 0), BERLIN);
    assert_eq!(leap.iter().map(|e| (e.start, e.all_day)).collect::<Vec<_>>(), [(utc(2028, 2, 28, 23, 0), true)]);

    // Beyond what's expanded (the second Tuesday): shown once, at its start.
    let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:t\nDTSTART:20261208T100000Z\nRRULE:FREQ=MONTHLY;BYDAY=2TU\nSUMMARY:Board\nEND:VEVENT\nEND:VCALENDAR\n";
    assert_eq!(expand(ics, utc(2026, 12, 1, 0, 0)..utc(2027, 6, 1, 0, 0), BERLIN).len(), 1);
}

// Writing

#[test]
fn creates_without_overwriting() {
    let script = Script::default().on("PUT", &format!("{HOME}*"), 201, &[("ETag", "\"new-1\"")], "");
    let client = Client::with(script, basic());
    let draft = Draft {
        title: "Lunch, then walk".into(),
        start: utc(2026, 12, 17, 12, 0),
        end: utc(2026, 12, 17, 13, 0),
        location: "Café; corner".into(),
        url: "https://example.com/menu".into(),
        ..Default::default()
    };
    let written = client.create(HOME, &draft, BERLIN, utc(2026, 12, 15, 8, 0)).unwrap();
    assert_eq!(written.href, format!("{HOME}{}.ics", written.uid));
    assert_eq!(written.etag.as_deref(), Some("\"new-1\""));
    let sent = &client.transport.sent()[0];
    assert_eq!((sent.method.as_str(), sent.url.as_str()), ("PUT", written.href.as_str()));
    assert_eq!(sent.header("If-None-Match"), Some("*"));
    assert_eq!(sent.header("If-Match"), None);
    assert_eq!(sent.header("Content-Type"), Some("text/calendar; charset=utf-8"));
    assert!(sent.header("Authorization").unwrap().starts_with("Basic "));
    let body = &sent.body;
    for line in [
        "BEGIN:VCALENDAR\r\n",
        &format!("UID:{}\r\n", written.uid),
        "DTSTAMP:20261215T080000Z\r\n",
        "DTSTART:20261217T120000Z\r\nDTEND:20261217T130000Z\r\n",
        "SUMMARY:Lunch\\, then walk\r\n",
        "LOCATION:Café\\; corner\r\n",
        "URL:https://example.com/menu\r\n",
    ] {
        assert!(body.contains(line), "{line} in {body}");
    }
    assert!(!body.contains("DESCRIPTION"));
    assert!(body.ends_with("END:VEVENT\r\nEND:VCALENDAR\r\n"));

    // All day in Berlin: the dates there, the end the day after.
    let day = Draft { title: "Off".into(), start: utc(2026, 12, 17, 23, 0), end: utc(2026, 12, 17, 23, 0), all_day: true, ..Default::default() };
    let client = Client::with(Script::default().on("PUT", &format!("{HOME}*"), 412, &[], ""), basic());
    assert_eq!(client.create(HOME, &day, BERLIN, utc(2026, 12, 15, 8, 0)), Err(Error::Conflict));
    assert!(client.transport.sent()[0].body.contains("DTSTART;VALUE=DATE:20261218\r\nDTEND;VALUE=DATE:20261219\r\n"));
}

#[test]
fn updates_only_what_was_edited_if_unchanged_since() {
    let (_, events) = fetched();
    let visit = &events[0];
    let href = visit.href.clone();
    let script = Script::default().on("PUT", &href, 204, &[("ETag", "\"e-berlin-2\"")], "");
    let client = Client::with(script, Auth::Bearer("token-1".into()));
    let draft = Draft { title: "Studio visit".into(), start: utc(2026, 12, 18, 9, 0), end: utc(2026, 12, 18, 10, 0), ..Draft::from(visit) };
    assert_eq!(client.update(visit, &draft, BERLIN, utc(2026, 12, 15, 8, 0)), Ok(Some("\"e-berlin-2\"".into())));
    let sent = &client.transport.sent()[0];
    assert_eq!((sent.method.as_str(), sent.header("If-Match")), ("PUT", Some("\"e-berlin\"")));
    assert_eq!(sent.header("If-None-Match"), None);
    assert_eq!(sent.header("Authorization"), Some("Bearer token-1"));
    let body = &sent.body;
    assert!(body.contains("SUMMARY:Studio visit\r\n") && !body.contains("floor plan"));
    assert!(body.contains("DTSTART:20261218T090000Z\r\nDTEND:20261218T100000Z\r\n") && !body.contains("DTSTART;TZID=Europe/Berlin:2026"));
    assert!(body.contains("DTSTAMP:20261215T080000Z") && !body.contains("DTSTAMP:20261201T100000Z"));
    // Kept: attendees, the alarm (after the properties) and its own DESCRIPTION, the zone.
    assert!(body.contains("ATTENDEE;PARTSTAT=ACCEPTED:mailto:me@example.com\r\n"));
    assert!(body.contains("DESCRIPTION:Reminder\r\n") && body.contains("BEGIN:VTIMEZONE\r\n"));
    assert!(body.find("URL:").unwrap() < body.find("BEGIN:VALARM").unwrap());
    assert!(body.lines().all(|l| l.len() <= 75));
    assert_eq!(ics::occurrences(body, &href, "", &december(), BERLIN)[0].notes, visit.notes);

    // A series keeps its rule and times; its text changes.
    let series = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:s\r\nDTSTART;TZID=Europe/Berlin:20261214T090000\r\nDTEND;TZID=Europe/Berlin:20261214T091500\r\n\
        RRULE:FREQ=DAILY\r\nSUMMARY:Old\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
    let occurrence = &expand(series, december(), BERLIN)[2];
    let client = Client::with(Script::default().on("PUT", "https://x/e.ics", 412, &[], ""), basic());
    let renamed = Draft { title: "New".into(), ..Draft::from(occurrence) };
    assert_eq!(client.update(occurrence, &renamed, BERLIN, utc(2026, 12, 15, 8, 0)), Err(Error::Conflict));
    let body = &client.transport.sent()[0].body;
    assert!(body.contains("SUMMARY:New\r\n") && body.contains("RRULE:FREQ=DAILY\r\n"));
    assert!(body.contains("DTSTART;TZID=Europe/Berlin:20261214T090000\r\nDTEND;TZID=Europe/Berlin:20261214T091500\r\n"));
}

#[test]
fn deletes_if_unchanged_since() {
    let href = format!("{HOME}berlin.ics");
    let client = Client::with(Script::default().on("DELETE", &href, 204, &[], ""), basic());
    assert_eq!(client.delete(&href, "\"e-berlin\""), Ok(()));
    let sent = &client.transport.sent()[0];
    assert_eq!((sent.method.as_str(), sent.url.as_str(), sent.header("If-Match")), ("DELETE", href.as_str(), Some("\"e-berlin\"")));
    assert!(sent.body.is_empty());

    for (status, error) in [(404, Error::NotFound), (412, Error::Conflict), (401, Error::SignInRefused), (403, Error::Status(403))] {
        let client = Client::with(Script::default().on("DELETE", &href, status, &[], ""), basic());
        assert_eq!(client.delete(&href, "\"e\""), Err(error));
    }
    let client = Client::with(Script::default(), basic());
    assert!(matches!(client.delete(&href, "\"e\""), Err(Error::Network(_))));
}

#[test]
fn escaping_and_folding_round_trip() {
    let text = "a\\b; c, d\nline two\r\nthree";
    assert_eq!(escape(text), "a\\\\b\\; c\\, d\\nline two\\nthree");
    assert_eq!(unescape(&escape(text)), text.replace("\r\n", "\n"));
    assert_eq!(unescape("Room\\NB\\,2"), "Room\nB,2");

    let line = format!("DESCRIPTION:{}", "Grüße aus München, ".repeat(12));
    let folded = fold(&line);
    assert!(folded.split("\r\n").all(|l| l.len() <= 75));
    assert_eq!(unfold(&folded), [line.clone()]);
    assert_eq!(unfold(&format!("A:1\r\n{folded}\r\n\tx\nB:2\n")), ["A:1".to_string(), format!("{line}x"), "B:2".into()]);
}
