//! Dates and times in a mail, plus the zone written next to them ("CET", "UTC+9", "Tokyo time"),
//! which wins over the reader's own (port of DateFinder.swift).

use std::sync::LazyLock;

use chrono::{DateTime, Datelike, Duration, FixedOffset, NaiveDate, NaiveDateTime, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

use super::detector::{self, Detected};
use super::{Zone, chars_after, chars_before, day_of, found, is_punctuation, local, re};

/// A date written in a mail.
#[derive(Clone, Debug, PartialEq)]
pub struct FoundDate {
    /// As written: "Wednesday 17 December at 15:00 Tokyo time".
    pub text: String,
    pub start: DateTime<Utc>,
    /// No time was written: an all-day event.
    pub all_day: bool,
    /// The zone written next to it, when there was one.
    pub zone: Option<Zone>,
}

/// Words right before a date that make it a reference, not something to put in a calendar:
/// "as of Dec 6", "Stand: 5.12.", "issued on", "expires", "valid until", "seit".
static NOT_AN_EVENT: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(?i)(as of|as at|stand|dated|issued( on)?|since|seit|vom|expires?( on)?|expiry( date)?|valid (until|through|thru)|gültig (bis|ab)|effective( from)?|(last )?updated( on)?|posted( on)?|ordered( on)?|bestellt am|purchased( on)?|statement (date|for)|summary (as of|for))\s*[:,]?\s*$")
});

/// Where the quoted history starts: "Am 14. Dezember 2026 um 10:20 UTC schrieb …", "On … wrote:",
/// "-----Original Message-----", or Outlook's "From: … / Sent: …" block. Its dates are when older
/// mails were written, not events.
pub(crate) static QUOTE_START: LazyLock<Regex> = LazyLock::new(|| {
    re(&format!(
        "(?im){}|{}|{}",
        r"^[ \t]*(am|on|le|el|il|op)\b[^\n]{0,160}\b(schrieb|wrote|a écrit|escribió|ha scritto|schreef|написал[аи]?)\b",
        r"^[ \t]*-{2,}[ \t]*(original message|ursprüngliche nachricht|forwarded message|weitergeleitete nachricht)",
        r"^[ \t]*(from|von):[^\n]*\n[ \t]*(sent|gesendet|date|datum):",
    ))
});

/// Where the quoted history starts in `text` (bytes), else its end.
pub(crate) fn quote_start(text: &str) -> usize {
    QUOTE_START.find(text).ok().flatten().map_or(text.len(), |m| m.start())
}

static DEADLINE: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)^(until|till|til|by|through|bis|до)\b"));

/// `bulk`: a newsletter or other mass mail (it has an unsubscribe header). Its dates without a time
/// are nearly always offers and balances, so only dates with a time are kept there. `zone` is the
/// reader's: a time written without one is read on that clock.
pub fn find(text: &str, now: DateTime<Utc>, zone: Tz, bulk: bool) -> Vec<FoundDate> {
    // Only what's new in this mail: up to its quoted history, and no "> " lines.
    let fresh = text[..quote_start(text)].split('\n').filter(|l| !l.starts_with('>')).collect::<Vec<_>>().join("\n");
    let text = chars_after(&fresh, 0, 20_000);
    let mut out: Vec<FoundDate> = vec![];
    for Detected { start, end, date } in detector::detect(text, day_of(now, zone)) {
        let written = &text[start..end];
        let date = day_first(written, date);
        // "until 31 December": a deadline (an offer ending), read as starting now. Not an event.
        if found(&DEADLINE, written) || found(&NOT_AN_EVENT, chars_before(text, start, 28)) || !has_day(written) {
            continue;
        }
        let all_day = !has_time(written);
        if bulk && all_day {
            continue;
        }
        // The few words after the date may name its zone.
        let tail = chars_after(text, end, 24);
        let own = zone_in(written);
        let written_zone = own.or_else(|| zone_in(tail));
        let start = match written_zone {
            Some(z) if !all_day => z.at(date).unwrap_or_else(|| local(zone, date)),
            _ => local(zone, date),
        };
        // Only what's still ahead (from an hour ago), and each once.
        if start <= now - Duration::hours(1) || out.iter().any(|f| f.start == start) {
            continue;
        }
        let named = written_zone.is_some() && own.is_none();
        let text = written.to_string() + &if named { zone_words(tail) } else { String::new() };
        out.push(FoundDate { text, start, all_day, zone: written_zone });
        if out.len() == 5 {
            break;
        }
    }
    out
}

static DOTTED: LazyLock<Regex> = LazyLock::new(|| re(r"\b(\d{1,2})\.(\d{1,2})\.(\d{2,4})?"));

/// "01.02.2027" is the 1st of February wherever it's written with dots: the day and month put
/// right, the time kept.
pub(crate) fn day_first(written: &str, date: NaiveDateTime) -> NaiveDateTime {
    let Ok(Some(m)) = DOTTED.find(written) else { return date };
    let parts: Vec<i32> = m.as_str().split('.').filter_map(|p| p.parse().ok()).collect();
    if parts.len() < 2 || !(1..=31).contains(&parts[0]) || !(1..=12).contains(&parts[1]) {
        return date;
    }
    let year = match parts.get(2) {
        Some(&y) if y < 100 => 2000 + y,
        Some(&y) => y,
        None => date.year(),
    };
    NaiveDate::from_ymd_opt(year, parts[1] as u32, parts[0] as u32).map_or(date, |d| d.and_time(date.time()))
}

static GERMAN_DATE: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(?i)\b(\d{1,2})\.\s*(januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)(\s+\d{4})?")
});

/// "30. Dezember 2026": (where, the day at noon). No year: the next such day.
pub(crate) fn german_dates(s: &str, now: DateTime<Utc>, zone: Tz) -> Vec<(std::ops::Range<usize>, DateTime<Utc>)> {
    GERMAN_DATE
        .captures_iter(s)
        .flatten()
        .filter_map(|c| {
            let day: u32 = c.get(1)?.as_str().parse().ok()?;
            let month = detector::month(c.get(2)?.as_str())?;
            let noon = |y: i32| NaiveDate::from_ymd_opt(y, month, day).map(|d| local(zone, d.and_hms_opt(12, 0, 0).expect("noon")));
            let year = match c.get(3).and_then(|y| y.as_str().trim().parse().ok()) {
                Some(y) => y,
                None => {
                    let y = now.with_timezone(&zone).year();
                    if noon(y).unwrap_or(now) < now { y + 1 } else { y }
                }
            };
            Some((c.get(0)?.range(), noon(year)?))
        })
        .collect()
}

static CLOCK_WORDS: LazyLock<Regex> = LazyLock::new(|| re(r"\b(am|pm|uhr|h)\b"));
static DAY_DIGITS: LazyLock<Regex> = LazyLock::new(|| re(r"\d{1,2}[./]\d{1,2}"));

/// Something that names a day, not only a clock time ("10:00-14:00" is opening hours), and
/// not "Hier": German "here", which the detector reads as French "yesterday".
pub fn has_day(s: &str) -> bool {
    let t = s.trim().to_lowercase();
    if t == "hier" {
        return false;
    }
    CLOCK_WORDS.replace_all(&t, "").chars().any(char::is_alphabetic) || found(&DAY_DIGITS, &t)
}

static TIME_WORDS: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(?i)\d{1,2}[:.]\d{2}|\b\d{1,2}\s?(am|pm|a\.m\.|p\.m\.|h)\b|\b(at|um|ab|à)\s+\d{1,2}\b|\bUhr\b|\bnoon\b|\bmidnight\b")
});

/// "at 10" and "um 10" are a time too: without this, "Thursday at 10" read as a day.
pub fn has_time(s: &str) -> bool {
    found(&TIME_WORDS, s)
}

const CITIES: &[(&str, Tz)] = &[
    ("tokyo", Tz::Asia__Tokyo),
    ("berlin", Tz::Europe__Berlin),
    ("london", Tz::Europe__London),
    ("paris", Tz::Europe__Paris),
    ("new york", Tz::America__New_York),
    ("san francisco", Tz::America__Los_Angeles),
    ("los angeles", Tz::America__Los_Angeles),
    ("moscow", Tz::Europe__Moscow),
    ("moskau", Tz::Europe__Moscow),
    ("москв", Tz::Europe__Moscow),
    ("sydney", Tz::Australia__Sydney),
    ("singapore", Tz::Asia__Singapore),
    ("hong kong", Tz::Asia__Hong_Kong),
    ("seoul", Tz::Asia__Seoul),
    ("dubai", Tz::Asia__Dubai),
    ("stockholm", Tz::Europe__Stockholm),
    ("vienna", Tz::Europe__Vienna),
    ("zurich", Tz::Europe__Zurich),
    ("chicago", Tz::America__Chicago),
];

const ABBREVIATIONS: &[(&str, Tz)] = &[
    ("CET", Tz::Europe__Berlin),
    ("CEST", Tz::Europe__Berlin),
    ("MEZ", Tz::Europe__Berlin),
    ("MESZ", Tz::Europe__Berlin),
    ("GMT", Tz::GMT),
    ("UTC", Tz::UTC),
    ("BST", Tz::Europe__London),
    ("WET", Tz::Europe__Lisbon),
    ("EET", Tz::Europe__Athens),
    ("MSK", Tz::Europe__Moscow),
    ("JST", Tz::Asia__Tokyo),
    ("KST", Tz::Asia__Seoul),
    ("IST", Tz::Asia__Kolkata),
    ("SGT", Tz::Asia__Singapore),
    ("EST", Tz::America__New_York),
    ("EDT", Tz::America__New_York),
    ("CST", Tz::America__Chicago),
    ("CDT", Tz::America__Chicago),
    ("MST", Tz::America__Denver),
    ("MDT", Tz::America__Denver),
    ("PST", Tz::America__Los_Angeles),
    ("PDT", Tz::America__Los_Angeles),
    ("PT", Tz::America__Los_Angeles),
    ("ET", Tz::America__New_York),
    ("AEST", Tz::Australia__Sydney),
    ("AEDT", Tz::Australia__Sydney),
];

static OFFSET: LazyLock<Regex> = LazyLock::new(|| re(r"\b(UTC|GMT)\s?([+\-−])\s?(\d{1,2})(?::?(\d{2}))?"));

/// "UTC+9", "GMT-5", "CET", "Tokyo time", "по московскому времени".
pub fn zone_in(s: &str) -> Option<Zone> {
    if let Ok(Some(c)) = OFFSET.captures(s) {
        let sign = if c.get(2).is_some_and(|m| m.as_str() != "+") { -1 } else { 1 };
        let h: i32 = c.get(3)?.as_str().parse().ok()?;
        let m: i32 = c.get(4).and_then(|m| m.as_str().parse().ok()).unwrap_or(0);
        return FixedOffset::east_opt(sign * (h * 3600 + m * 60)).map(Zone::Offset);
    }
    for word in s.split(|c: char| !c.is_alphabetic()) {
        if word.chars().count() >= 2
            && word == word.to_uppercase()
            && let Some((_, tz)) = ABBREVIATIONS.iter().find(|(a, _)| *a == word)
        {
            return Some(Zone::Named(*tz));
        }
    }
    let lower = s.to_lowercase();
    let says_time = ["time", "zeit", "врем"].iter().any(|w| lower.contains(w));
    CITIES.iter().find(|(city, _)| says_time && lower.contains(city)).map(|(_, tz)| Zone::Named(*tz))
}

/// The words naming a zone at the start of `tail`, to show with the date.
fn zone_words(tail: &str) -> String {
    let words = tail.split(' ').take(3).collect::<Vec<_>>().join(" ");
    " ".to_string() + words.trim_matches(|c: char| c.is_whitespace() || is_punctuation(c))
}

#[cfg(test)]
mod tests {
    use super::*;

    // DateFinderTests.swift. Friday 4 December 2026, 22:20 in Berlin.
    fn now() -> DateTime<Utc> {
        utc("2026-12-04T21:20:00Z")
    }
    fn utc(s: &str) -> DateTime<Utc> {
        s.parse().unwrap()
    }
    const BERLIN: Tz = Tz::Europe__Berlin;
    fn find_in(text: &str) -> Vec<FoundDate> {
        find(text, now(), BERLIN, false)
    }

    /// The quoted history's "Am … um … UTC schrieb" is when an older mail was written, not an event.
    #[test]
    fn quoted_history_has_no_events() {
        let reply = "Danke für den Hinweis, das hilft uns.\n\nAm 14. Dezember 2026 um 10:20:58 UTC schrieb Kundenservice:\n> Wir melden uns am 18. Dezember 2026 um 10:00.";
        assert!(find_in(reply).is_empty());
        let outlook = "Passt.\n\nFrom: Mara\nSent: Monday, 14 December 2026 22:20\nSubject: Visit\n\nShall we meet on 18 December 2026 at 10:00?";
        assert!(find_in(outlook).is_empty());
        assert!(find_in("Agreed.\n> Thursday 17 December 2026 at 15:00 works").is_empty());
        // What's new above the quote still counts.
        assert_eq!(find_in("Let's meet on 17 December 2026 at 15:00.\n\nOn 14 Dec 2026, at 10:20, Jo wrote:\n> ok").len(), 1);
    }

    #[test]
    fn zones_written_after_the_date_win() {
        let found = find_in("Could we do the review on 17 December 2026 at 15:00 Tokyo time? Thanks");
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].start, utc("2026-12-17T06:00:00Z")); // 15:00 JST
        assert_eq!(found[0].zone, Some(Zone::Named(Tz::Asia__Tokyo)));
        assert!(!found[0].all_day);
        assert_eq!(found[0].text, "17 December 2026 at 15:00 Tokyo time");
    }

    #[test]
    fn abbreviations_and_offsets() {
        let at = now();
        assert_eq!(zone_in("at 10:30 CET"), Some(Zone::Named(Tz::Europe__Berlin)));
        assert_eq!(zone_in("15:00 UTC+9").map(|z| z.seconds_from_gmt(at)), Some(9 * 3600));
        assert_eq!(zone_in("9am GMT-5:30").map(|z| z.seconds_from_gmt(at)), Some(-(5 * 3600 + 1800)));
        assert_eq!(zone_in("meet at the CAFE"), None); // capitals that aren't a zone
        assert_eq!(zone_in("Tokyo is nice"), None); // a city, but not "time"
    }

    #[test]
    fn date_without_time_is_all_day() {
        assert!(find_in("Please send the slides by 22 December 2026.").first().is_some_and(|f| f.all_day));
    }

    #[test]
    fn past_dates_are_left_out() {
        assert!(find_in("We met on 1 December 2026 at 10:00.").is_empty());
    }

    /// "until 31 December" is an offer ending, not something on that day.
    #[test]
    fn deadlines_are_not_events() {
        assert!(find_in("Use your voucher until 31 December and get 20% off.").is_empty());
        assert!(find_in("Gültig bis 31. Dezember.").is_empty());
    }

    /// A balance "as of" a day, a statement date, an expiry: references, not appointments.
    #[test]
    fn reference_dates_are_not_events() {
        assert!(find_in("* Total Trip Coins as of Dec 6, 2026. Unless otherwise specified").is_empty());
        assert!(find_in("Kontostand, Stand: 7. Dezember 2026").is_empty());
        assert!(find_in("Your card expires on 20 December 2026.").is_empty());
        assert!(find_in("Invoice dated 10 December 2026").is_empty());
        // A real appointment still counts.
        assert_eq!(find_in("See you on 10 December 2026 at 14:00").len(), 1);
    }

    /// In a newsletter, a bare day is an offer or a balance; a day with a time can be an event.
    #[test]
    fn bulk_mail_keeps_only_dates_with_a_time() {
        assert!(find("Big sale on 12 December 2026!", now(), BERLIN, true).is_empty());
        assert_eq!(find_in("Big sale on 12 December 2026!").len(), 1);
        assert_eq!(find("Webinar on 12 December 2026 at 18:00 CET", now(), BERLIN, true).len(), 1);
    }

    /// Opening hours and German "Hier" (here) aren't days.
    #[test]
    fn only_times_and_hier_are_not_dates() {
        assert!(!has_day("10:00-14:00"));
        assert!(!has_day("Hier"));
        assert!(has_day("17.12."));
        assert!(has_day("Thursday at 10"));
        assert!(find_in("Geöffnet 10:00-14:00. Hier klicken.").is_empty());
    }

    #[test]
    fn time_words() {
        assert!(has_time("Thursday at 10"));
        assert!(has_time("Donnerstag um 10"));
        assert!(has_time("Thursday at 10:30"));
        assert!(has_time("tomorrow at 3pm"));
        assert!(has_time("Donnerstag um 15 Uhr"));
        assert!(!has_time("on 22 December"));
    }
}
