//! Dates found in mail, invitations, quick entry, free times, time zones: the port of DateFinder,
//! Renewals, Invitation, QuickEntry, FreeTimes, Reservations, FlightText, Airports, Zones,
//! ZoneCountries, WorkHours, DayLayout and Glance.swift.
//!
//! Foundation's `Calendar` becomes a `chrono_tz::Tz` passed in (with `now`), so every
//! calendar-relative reading is deterministic; `local_zone()` is the system's own.

pub mod airports;
mod detector;
pub mod day_layout;
pub mod finder;
pub mod flights;
pub mod free_times;
pub mod glance;
pub mod invitation;
pub mod quick_entry;
pub mod renewals;
pub mod reservations;
pub mod work_hours;
pub mod zone_countries;
pub mod zones;

pub use airports::Airport;
pub use day_layout::Place;
pub use finder::FoundDate;
pub use free_times::FreeDay;
pub use glance::Glance;
pub use invitation::{Answer, Invitation, Method};
pub use quick_entry::QuickEvent;
pub use renewals::{Renewal, RenewalKind};
pub use reservations::{Reservation, ReservationKind};
pub use work_hours::{Side, WorkHours};

use chrono::{DateTime, Duration, FixedOffset, NaiveDate, NaiveDateTime, Offset, TimeZone, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

/// A span of time: Foundation's `DateInterval`.
pub type Span = std::ops::Range<DateTime<Utc>>;

/// A zone written in a mail or a booking: a named one ("Asia/Tokyo"), or only an offset ("UTC+9", "+01:00").
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Zone {
    Named(Tz),
    Offset(FixedOffset),
}

impl Zone {
    pub fn seconds_from_gmt(&self, at: DateTime<Utc>) -> i32 {
        match self {
            Zone::Named(tz) => tz.offset_from_utc_datetime(&at.naive_utc()).fix().local_minus_utc(),
            Zone::Offset(o) => o.local_minus_utc(),
        }
    }

    /// A wall-clock time in this zone.
    pub fn at(&self, t: NaiveDateTime) -> Option<DateTime<Utc>> {
        match self {
            Zone::Named(tz) => Some(local(*tz, t)),
            Zone::Offset(o) => o.from_local_datetime(&t).single().map(|d| d.with_timezone(&Utc)),
        }
    }
}

/// The system's own zone ("Europe/Berlin"), UTC when it can't be told.
pub fn local_zone() -> Tz {
    iana_time_zone::get_timezone().ok().and_then(|id| id.parse().ok()).unwrap_or(Tz::UTC)
}

/// A wall-clock time in `tz`: the earlier of a repeated hour, past a skipped one (as Foundation does).
pub(crate) fn local(tz: Tz, t: NaiveDateTime) -> DateTime<Utc> {
    tz.from_local_datetime(&t)
        .earliest()
        .or_else(|| tz.from_local_datetime(&(t + Duration::hours(1))).earliest())
        .map_or_else(|| t.and_utc(), |d| d.with_timezone(&Utc))
}

/// Midnight of the day `t` falls on, in `tz`.
pub(crate) fn start_of_day(t: DateTime<Utc>, tz: Tz) -> DateTime<Utc> {
    local(tz, day_of(t, tz).and_hms_opt(0, 0, 0).expect("midnight"))
}

/// The day `t` falls on, in `tz`.
pub(crate) fn day_of(t: DateTime<Utc>, tz: Tz) -> NaiveDate {
    t.with_timezone(&tz).date_naive()
}

/// The patterns are constants: a bad one is a bug, caught by the tests.
pub(crate) fn re(pattern: &str) -> Regex {
    Regex::new(pattern).expect("valid pattern")
}

/// Whether the pattern is found; a search that gives up counts as not found.
pub(crate) fn found(re: &Regex, s: &str) -> bool {
    re.is_match(s).unwrap_or(false)
}

/// Foundation's `.punctuationCharacters`, near enough.
pub(crate) fn is_punctuation(c: char) -> bool {
    (c.is_ascii_punctuation() && !"$+<=>^`|~".contains(c)) || "–—‐‒…«»„“”‘’‚‹›¿¡·•§¶".contains(c)
}

/// Up to `n` characters ending at byte `at`.
pub(crate) fn chars_before(s: &str, at: usize, n: usize) -> &str {
    let from = s[..at].char_indices().rev().nth(n.saturating_sub(1)).map_or(0, |(i, _)| i);
    if n == 0 { "" } else { &s[from..at] }
}

/// Up to `n` characters starting at byte `at`.
pub(crate) fn chars_after(s: &str, at: usize, n: usize) -> &str {
    let to = s[at..].char_indices().nth(n).map_or(s.len(), |(i, _)| at + i);
    &s[at..to]
}

/// Case and accents folded: "München" finds "munchen".
// shortcut: Latin letters only (no Unicode decomposition table); add one if other scripts need folding.
pub(crate) fn fold(s: &str) -> String {
    const FROM: &str = "àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňòóôõöøōŏőŕŗřśŝşšţťŧùúûüũūŭůűųŵýÿŷźżžạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộơớờởỡợụủưứừửữựỳỵỷỹ";
    const TO: &str = "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnooooooooorrrsssstttuuuuuuuuuuwyyyzzzaaaaaaaaaaaaeeeeeeeeiiooooooooooooouuuuuuuuyyyy";
    s.to_lowercase().chars().map(|c| FROM.chars().position(|f| f == c).and_then(|i| TO.chars().nth(i)).unwrap_or(c)).collect()
}

/// Days and times as people read them: "Tue 15 Dec", "9:00". English as in Britain unless the
/// locale is German ("de…") or American ("en_US").
// shortcut: three locales by hand (no CLDR data); add a locale crate when the app ships in more languages.
pub(crate) fn format_day(t: DateTime<Utc>, tz: Tz, locale: &str) -> String {
    let l = t.with_timezone(&tz);
    if locale.starts_with("de") {
        const DAYS: [&str; 7] = ["Mo.", "Di.", "Mi.", "Do.", "Fr.", "Sa.", "So."];
        const MONTHS: [&str; 12] = ["Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.", "Nov.", "Dez."];
        use chrono::Datelike;
        format!("{}, {}. {}", DAYS[l.weekday().num_days_from_monday() as usize], l.day(), MONTHS[l.month0() as usize])
    } else if locale == "en_US" {
        l.format("%a, %b %-d").to_string()
    } else {
        l.format("%a %-d %b").to_string()
    }
}

pub(crate) fn format_time(t: DateTime<Utc>, tz: Tz, locale: &str) -> String {
    let l = t.with_timezone(&tz);
    if locale == "en_US" { l.format("%-I:%M %p").to_string() } else { l.format("%-H:%M").to_string() }
}

/// One event as an iCalendar file (RFC 5545) for the system's calendar app to open: a found date
/// added to the calendar without an account in Inbox. An hour long, or the whole day.
pub fn event_file(uid: &str, title: &str, notes: &str, start: DateTime<Utc>, all_day: bool, now: DateTime<Utc>) -> String {
    // Text values escape \\ ; , and line breaks.
    let text = |s: &str| s.replace('\\', "\\\\").replace(';', "\\;").replace(',', "\\,").replace("\r\n", "\\n").replace('\n', "\\n");
    let stamp = |t: DateTime<Utc>| t.format("%Y%m%dT%H%M%SZ").to_string();
    let (from, to) = if all_day {
        let day = start.date_naive();
        (format!("DTSTART;VALUE=DATE:{}", day.format("%Y%m%d")), format!("DTEND;VALUE=DATE:{}", (day + chrono::Duration::days(1)).format("%Y%m%d")))
    } else {
        (format!("DTSTART:{}", stamp(start)), format!("DTEND:{}", stamp(start + chrono::Duration::hours(1))))
    };
    [
        "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Inbox//Desktop//EN", "BEGIN:VEVENT",
        &format!("UID:{uid}"), &format!("DTSTAMP:{}", stamp(now)), &from, &to,
        &format!("SUMMARY:{}", text(title)), &format!("DESCRIPTION:{}", text(notes)),
        "END:VEVENT", "END:VCALENDAR", "",
    ]
    .join("\r\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_event_file_the_calendar_reads() {
        use chrono::TimeZone;
        let start = Utc.with_ymd_and_hms(2026, 12, 17, 9, 0, 0).unwrap();
        let now = Utc.with_ymd_and_hms(2026, 12, 15, 8, 0, 0).unwrap();
        let ics = event_file("a@b", "Studio visit; floor plan, light", "From Mara\nSee you", start, false, now);
        assert!(ics.starts_with("BEGIN:VCALENDAR\r\n") && ics.ends_with("END:VCALENDAR\r\n"));
        assert!(ics.contains("DTSTART:20261217T090000Z\r\nDTEND:20261217T100000Z\r\n"));
        assert!(ics.contains("SUMMARY:Studio visit\\; floor plan\\, light\r\n"));
        assert!(ics.contains("DESCRIPTION:From Mara\\nSee you\r\n"));
        let day = event_file("a@b", "Holiday", "", start, true, now);
        assert!(day.contains("DTSTART;VALUE=DATE:20261217\r\nDTEND;VALUE=DATE:20261218\r\n"));
    }

    #[test]
    fn folds_and_windows() {
        assert_eq!(fold("München"), "munchen");
        assert_eq!(chars_before("ab€cd", 6, 2), "€c");
        assert_eq!(chars_before("abc", 3, 0), "");
        assert_eq!(chars_after("ab€cd", 2, 2), "€c");
        assert_eq!(chars_after("ab", 1, 9), "b");
    }
}
