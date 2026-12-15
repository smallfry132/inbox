//! iCalendar (RFC 5545) as CalDAV serves it: VEVENTs read into the occurrences in a span, and
//! written back. Recurrences are expanded here, not by the server (many don't do `<C:expand>`).

use std::ops::Range;
use std::sync::Arc;

use chrono::{DateTime, Datelike, Duration, NaiveDate, NaiveDateTime, NaiveTime, TimeZone, Utc, Weekday};
use chrono_tz::Tz;
use inbox_core::dates::invitation::WINDOWS;

use super::{Draft, Event};

/// One content line, `NAME;PARAM=v:value`, the value still escaped.
#[derive(Clone, Debug)]
struct Prop {
    name: String,
    params: Vec<(String, String)>,
    value: String,
}

impl Prop {
    fn param(&self, key: &str) -> Option<&str> {
        self.params.iter().find(|p| p.0 == key).map(|p| p.1.trim_matches('"'))
    }
}

/// Lines joined back: one starting with a space or tab continues the one before (RFC 5545 §3.1).
pub fn unfold(ics: &str) -> Vec<String> {
    let mut lines: Vec<String> = vec![];
    for line in ics.split('\n') {
        let line = line.strip_suffix('\r').unwrap_or(line);
        match (line.strip_prefix([' ', '\t']), lines.last_mut()) {
            (Some(rest), Some(last)) => last.push_str(rest),
            _ if line.is_empty() => {}
            _ => lines.push(line.to_string()),
        }
    }
    lines
}

/// At most 75 bytes a line, continued with a space, never splitting a character.
pub fn fold(line: &str) -> String {
    let (mut out, mut count) = (String::new(), 0);
    for ch in line.chars() {
        if count + ch.len_utf8() > 75 {
            out.push_str("\r\n ");
            count = 1;
        }
        out.push(ch);
        count += ch.len_utf8();
    }
    out
}

/// A TEXT value: `\` `;` `,` and line breaks escaped.
pub fn escape(s: &str) -> String {
    let mut out = String::new();
    for c in s.replace("\r\n", "\n").chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            ';' => out.push_str("\\;"),
            ',' => out.push_str("\\,"),
            '\n' => out.push_str("\\n"),
            '\r' | '\0' => {}
            c => out.push(c),
        }
    }
    out
}

pub fn unescape(s: &str) -> String {
    let (mut out, mut chars) = (String::new(), s.chars());
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('n' | 'N') => out.push('\n'),
            Some(next) => out.push(next),
            None => out.push('\\'),
        }
    }
    out
}

/// A value that isn't TEXT (a URL): kept on one line.
fn clean(s: &str) -> String {
    s.chars().filter(|c| !matches!(c, '\r' | '\n' | '\0')).collect()
}

fn property(line: &str) -> Option<Prop> {
    let mut quoted = false;
    let colon = line
        .char_indices()
        .find(|&(_, c)| {
            if c == '"' {
                quoted = !quoted;
            }
            c == ':' && !quoted
        })?
        .0;
    let mut head = line[..colon].split(';');
    let name = head.next()?.trim().to_uppercase();
    let params = head.filter_map(|p| p.split_once('=')).map(|(k, v)| (k.trim().to_uppercase(), v.to_string())).collect();
    Some(Prop { name, params, value: line[colon + 1..].to_string() })
}

fn name_of(line: &str) -> String {
    property(line).map(|p| p.name).unwrap_or_default()
}

/// Each VEVENT's own properties (not its VALARMs').
fn vevents(ics: &str) -> Vec<Vec<Prop>> {
    let (mut out, mut current, mut depth) = (vec![], None::<Vec<Prop>>, 0);
    for line in unfold(ics) {
        let upper = line.to_ascii_uppercase();
        if upper == "BEGIN:VEVENT" {
            (current, depth) = (Some(vec![]), 0);
            continue;
        }
        let Some(props) = current.as_mut() else { continue };
        if upper.starts_with("BEGIN:") {
            depth += 1;
        } else if upper.starts_with("END:") {
            if depth == 0 {
                out.extend(current.take());
            } else {
                depth -= 1;
            }
        } else if depth == 0
            && let Some(p) = property(&line)
        {
            props.push(p);
        }
    }
    out
}

fn get<'a>(props: &'a [Prop], name: &str) -> Option<&'a Prop> {
    props.iter().find(|p| p.name == name)
}

// Times

#[derive(Clone, Copy, Debug, PartialEq)]
enum Zone {
    Utc,
    Named(Tz),
}

/// A DATE or DATE-TIME as written: the wall clock and its zone (floating and all-day: the reader's).
#[derive(Clone, Copy, Debug)]
struct When {
    t: NaiveDateTime,
    zone: Zone,
    all_day: bool,
}

impl When {
    fn utc(&self) -> DateTime<Utc> {
        at(self.t, self.zone)
    }
}

/// A wall-clock time in `zone`: the earlier of a repeated hour, past a skipped one.
fn at(t: NaiveDateTime, zone: Zone) -> DateTime<Utc> {
    match zone {
        Zone::Utc => t.and_utc(),
        Zone::Named(tz) => tz
            .from_local_datetime(&t)
            .earliest()
            .or_else(|| tz.from_local_datetime(&(t + Duration::hours(1))).earliest())
            .map_or_else(|| t.and_utc(), |d| d.with_timezone(&Utc)),
    }
}

fn wall(t: DateTime<Utc>, zone: Zone) -> NaiveDateTime {
    match zone {
        Zone::Utc => t.naive_utc(),
        Zone::Named(tz) => t.with_timezone(&tz).naive_local(),
    }
}

/// A TZID: an IANA name, one behind a vendor prefix ("/mozilla.org/20050126_1/Europe/Berlin"),
/// or Outlook's Windows name.
// shortcut: VTIMEZONE bodies aren't read, an unknown TZID counts as the reader's zone; read them if a server sends custom zones.
fn zone(id: &str) -> Option<Tz> {
    let id = id.trim_matches('"');
    std::iter::once(id)
        .chain(id.match_indices('/').map(|(i, _)| &id[i + 1..]))
        .find_map(|s| s.parse().ok())
        .or_else(|| WINDOWS.iter().find(|w| w.0 == id).map(|w| w.1))
}

/// "20261217", "20261217T150000Z", or "20261217T150000" in TZID (or floating, in `local`).
fn when(v: &str, tzid: Option<&str>, local: Tz) -> Option<When> {
    let v = v.trim();
    if v.len() == 8 {
        let day = NaiveDate::parse_from_str(v, "%Y%m%d").ok()?;
        return Some(When { t: day.and_time(NaiveTime::MIN), zone: Zone::Named(local), all_day: true });
    }
    let t = NaiveDateTime::parse_from_str(v.trim_end_matches('Z'), "%Y%m%dT%H%M%S").ok()?;
    let zone = if v.ends_with('Z') { Zone::Utc } else { Zone::Named(tzid.and_then(zone).unwrap_or(local)) };
    Some(When { t, zone, all_day: false })
}

/// All the values of a property (EXDATE can list several).
fn whens(p: &Prop, local: Tz) -> Vec<When> {
    p.value.split(',').filter_map(|v| when(v, p.param("TZID"), local)).collect()
}

fn first_when(props: &[Prop], name: &str, local: Tz) -> Option<When> {
    get(props, name).and_then(|p| whens(p, local).into_iter().next())
}

/// "PT1H30M", "P1D", "P1W".
fn duration(v: &str) -> Option<Duration> {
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
    (total > 0).then(|| Duration::seconds(total))
}

// Recurrence

fn weekday(s: &str) -> Option<Weekday> {
    Some(match s.trim() {
        "MO" => Weekday::Mon,
        "TU" => Weekday::Tue,
        "WE" => Weekday::Wed,
        "TH" => Weekday::Thu,
        "FR" => Weekday::Fri,
        "SA" => Weekday::Sat,
        "SU" => Weekday::Sun,
        _ => return None,
    })
}

/// The same day of the month `months` later; None in a month without it (the 31st, 29 February).
fn month(t: NaiveDateTime, months: i64) -> Option<NaiveDateTime> {
    let m = t.year() as i64 * 12 + t.month0() as i64 + months;
    NaiveDate::from_ymd_opt((m / 12) as i32, (m % 12) as u32 + 1, t.day()).map(|d| d.and_time(t.time()))
}

/// The wall-clock starts (in DTSTART's zone) of a repeating event, from its first up to `before`.
/// None when the rule is beyond what's expanded here.
fn starts(rule: &str, first: When, before: DateTime<Utc>, local: Tz) -> Option<Vec<NaiveDateTime>> {
    let parts: Vec<(String, String)> =
        rule.split(';').filter_map(|p| p.split_once('=')).map(|(k, v)| (k.trim().to_uppercase(), v.trim().to_uppercase())).collect();
    let part = |k: &str| parts.iter().find(|p| p.0 == k).map(|p| p.1.as_str());
    // shortcut: BYMONTHDAY, BYMONTH, BYSETPOS, BYDAY outside WEEKLY ("2TU" monthly), BYHOUR… aren't
    // expanded (the event shows once, at its start), and WKST is taken as Monday; add them when a calendar needs one.
    if parts.iter().any(|p| !matches!(p.0.as_str(), "FREQ" | "INTERVAL" | "COUNT" | "UNTIL" | "BYDAY" | "WKST")) {
        return None;
    }
    let freq = part("FREQ")?;
    let mut days: Vec<Weekday> = match part("BYDAY") {
        None => vec![],
        Some(d) if freq == "WEEKLY" => d.split(',').map(weekday).collect::<Option<_>>()?,
        Some(_) => return None,
    };
    days.sort_by_key(|d| d.num_days_from_monday());
    let interval = i64::from(part("INTERVAL").map_or(Some(1), |i| i.parse::<u32>().ok())?.max(1));
    let count: Option<usize> = match part("COUNT") {
        Some(c) => Some(c.parse().ok()?),
        None => None,
    };
    let until = match part("UNTIL") {
        Some(u) => {
            let mut w = when(u, None, local)?;
            if w.zone != Zone::Utc {
                w.zone = first.zone; // a floating UNTIL is in DTSTART's zone
            }
            Some(w)
        }
        None => None,
    };
    let past = |t: NaiveDateTime| until.is_some_and(|u| if u.all_day { t.date() > u.t.date() } else { at(t, first.zone) > u.utc() });
    let base = first.t;
    let week = base.date() - Duration::days(i64::from(base.weekday().num_days_from_monday()));
    let mut out = vec![];
    // A hard stop for rules that never end: a daily event since 1970 is ~21 000 periods.
    for k in 0..100_000 {
        let step = k * interval;
        let candidates: Vec<NaiveDateTime> = match freq {
            "DAILY" => vec![base + Duration::days(step)],
            "WEEKLY" if days.is_empty() => vec![base + Duration::weeks(step)],
            "WEEKLY" => days
                .iter()
                .map(|d| (week + Duration::weeks(step) + Duration::days(i64::from(d.num_days_from_monday()))).and_time(base.time()))
                .filter(|t| *t >= base)
                .collect(),
            "MONTHLY" => month(base, step).into_iter().collect(),
            "YEARLY" => month(base, step * 12).into_iter().collect(),
            _ => return None,
        };
        for t in candidates {
            if count.is_some_and(|c| out.len() >= c) || past(t) || at(t, first.zone) >= before {
                return Some(out);
            }
            out.push(t);
        }
    }
    Some(out)
}

/// The events of one calendar resource that overlap `range`, a repeating one once per occurrence.
pub(super) fn occurrences(ics: &str, href: &str, etag: &str, range: &Range<DateTime<Utc>>, local: Tz) -> Vec<Event> {
    let raw: Arc<str> = ics.into();
    let all = vevents(ics);
    // An override (RECURRENCE-ID) stands in for the occurrence it names.
    let overridden: Vec<DateTime<Utc>> = all.iter().filter_map(|e| first_when(e, "RECURRENCE-ID", local)).map(|w| w.utc()).collect();
    let mut out = vec![];
    for props in &all {
        let Some(start) = first_when(props, "DTSTART", local) else { continue };
        let recurrence_id = first_when(props, "RECURRENCE-ID", local).map(|w| w.utc());
        if recurrence_id.is_some() && get(props, "STATUS").is_some_and(|s| s.value.eq_ignore_ascii_case("CANCELLED")) {
            continue;
        }
        let end = first_when(props, "DTEND", local)
            .map(|w| w.utc())
            .or_else(|| get(props, "DURATION").and_then(|p| duration(&p.value)).map(|d| at(start.t + d, start.zone)));
        // Its wall-clock length, so 9:00–10:00 stays that across a change to summer time.
        let length = end.map_or(if start.all_day { Duration::days(1) } else { Duration::zero() }, |e| wall(e, start.zone) - start.t);
        let rule = get(props, "RRULE").filter(|_| recurrence_id.is_none());
        let exdates: Vec<DateTime<Utc>> =
            props.iter().filter(|p| p.name == "EXDATE").flat_map(|p| whens(p, local)).map(|w| w.utc()).collect();
        let times = match rule {
            Some(r) => starts(&r.value, start, range.end, local).unwrap_or_else(|| vec![start.t]),
            None => vec![start.t],
        };
        let text = |n: &str| get(props, n).map(|p| unescape(&p.value)).filter(|s| !s.is_empty());
        for t in times {
            let (s, e) = (at(t, start.zone), at(t + length, start.zone));
            if rule.is_some() && (exdates.contains(&s) || overridden.contains(&s)) {
                continue;
            }
            if s < range.end && (e > range.start || s >= range.start) {
                out.push(Event {
                    uid: get(props, "UID").map(|p| p.value.clone()).unwrap_or_default(),
                    href: href.into(),
                    etag: etag.into(),
                    title: text("SUMMARY").unwrap_or_default(),
                    start: s,
                    end: e,
                    all_day: start.all_day,
                    location: text("LOCATION"),
                    notes: text("DESCRIPTION"),
                    url: get(props, "URL").map(|p| p.value.trim().to_string()).filter(|s| !s.is_empty()),
                    organizer: get(props, "ORGANIZER").map(|p| {
                        let v = p.value.trim();
                        v.get(..7).filter(|m| m.eq_ignore_ascii_case("mailto:")).map_or(v, |_| &v[7..]).to_string()
                    }),
                    recurring: rule.is_some() || recurrence_id.is_some(),
                    recurrence_id: rule.map(|_| s).or(recurrence_id),
                    ics: raw.clone(),
                });
            }
        }
    }
    out.sort_by_key(|e| e.start);
    out
}

// Writing

fn stamp(t: DateTime<Utc>) -> String {
    t.format("%Y%m%dT%H%M%SZ").to_string()
}

fn join(lines: impl IntoIterator<Item = String>) -> String {
    lines.into_iter().map(|l| fold(&l) + "\r\n").collect()
}

/// The draft's lines: its times (unless `times` is false), title, place, notes and link.
fn draft_lines(d: &Draft, local: Tz, times: bool) -> Vec<String> {
    let mut lines = vec![];
    if times && d.all_day {
        // Dates in the reader's zone; the end is the day after, as RFC 5545 has it.
        let from = d.start.with_timezone(&local).date_naive();
        let to = d.end.with_timezone(&local).date_naive().max(from + Duration::days(1));
        lines.push(format!("DTSTART;VALUE=DATE:{}", from.format("%Y%m%d")));
        lines.push(format!("DTEND;VALUE=DATE:{}", to.format("%Y%m%d")));
    } else if times {
        lines.push(format!("DTSTART:{}", stamp(d.start)));
        lines.push(format!("DTEND:{}", stamp(d.end.max(d.start))));
    }
    lines.push(format!("SUMMARY:{}", escape(&d.title)));
    for (name, v) in [("LOCATION", &d.location), ("DESCRIPTION", &d.notes)] {
        if !v.is_empty() {
            lines.push(format!("{name}:{}", escape(v)));
        }
    }
    if !d.url.trim().is_empty() {
        lines.push(format!("URL:{}", clean(d.url.trim())));
    }
    lines
}

/// A new event as a calendar resource.
pub(super) fn new_event(uid: &str, d: &Draft, local: Tz, now: DateTime<Utc>) -> String {
    let head = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Inbox//Desktop//EN", "BEGIN:VEVENT"].map(String::from);
    let tail = ["END:VEVENT", "END:VCALENDAR"].map(String::from);
    join(head.into_iter().chain([format!("UID:{}", clean(uid)), format!("DTSTAMP:{}", stamp(now))]).chain(draft_lines(d, local, true)).chain(tail))
}

/// The stored resource with the draft written over its main event. Everything else stays as the
/// server had it: attendees, alarms, time zones, overrides, and a series' rule and times.
pub(super) fn patch(ics: &str, d: &Draft, local: Tz, now: DateTime<Utc>) -> String {
    const MINE: [&str; 8] = ["DTSTART", "DTEND", "DURATION", "DTSTAMP", "SUMMARY", "LOCATION", "DESCRIPTION", "URL"];
    let (mut out, mut event, mut depth) = (vec![], None::<Vec<(String, bool)>>, 0);
    for line in unfold(ics) {
        let upper = line.to_ascii_uppercase();
        let Some(lines) = event.as_mut() else {
            if upper == "BEGIN:VEVENT" {
                (event, depth) = (Some(vec![]), 0);
            }
            out.push(line);
            continue;
        };
        if upper == "END:VEVENT" && depth == 0 {
            let names: Vec<String> = lines.iter().filter(|l| l.1).map(|l| name_of(&l.0)).collect();
            if !names.iter().any(|n| n == "RECURRENCE-ID") {
                // shortcut: a series keeps its times (moving one would need its EXDATEs and overrides moved too); only its text changes.
                let repeats = names.iter().any(|n| n == "RRULE" || n == "RDATE");
                lines.retain(|(l, top)| {
                    let n = name_of(l);
                    !top || !MINE.contains(&n.as_str()) || (repeats && matches!(n.as_str(), "DTSTART" | "DTEND" | "DURATION"))
                });
                // Properties come before the alarms (RFC 5545's grammar).
                let at = lines.iter().position(|(l, top)| !top && l.to_ascii_uppercase().starts_with("BEGIN:")).unwrap_or(lines.len());
                let new = std::iter::once(format!("DTSTAMP:{}", stamp(now))).chain(draft_lines(d, local, !repeats));
                lines.splice(at..at, new.map(|l| (l, true)));
            }
            out.extend(event.take().into_iter().flatten().map(|l| l.0));
            out.push(line);
            continue;
        }
        let top = depth == 0 && !upper.starts_with("BEGIN:");
        if upper.starts_with("BEGIN:") {
            depth += 1;
        } else if upper.starts_with("END:") {
            depth -= 1;
        }
        lines.push((line, top));
    }
    join(out)
}
