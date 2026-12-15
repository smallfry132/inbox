//! Dates and times in running text, English and German: what NSDataDetector does for the Swift
//! app. A day ("17 December 2026", "Dec 6, 2026", "01.02.2027", "Thursday", "tomorrow"), what
//! stands before it ("until", a weekday) and a clock time after it ("at 15:00", "um 10 Uhr").
// shortcut: no time written before its day ("15:00 on 17 December") and no time spans; extend the patterns when mail needs them.

use std::sync::LazyLock;

use chrono::{Datelike, Duration, NaiveDate, NaiveDateTime, NaiveTime};
use fancy_regex::{Captures, Regex};

use super::re;

const MONTHS: &str = "january|januar|jänner|february|februar|march|märz|april|may|mai|june|juni|july|juli|august|september|october|oktober|november|december|dezember|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|okt|nov|dec|dez";
const WEEKDAYS: &str = "monday|tuesday|wednesday|thursday|friday|saturday|sunday|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag";

static DAY_MONTH: LazyLock<Regex> =
    LazyLock::new(|| re(&format!(r"(?i)\b(\d{{1,2}})(?:st|nd|rd|th|\.)?\s+(?:of\s+)?({MONTHS})\b\.?(?:,?\s+(\d{{4}})\b)?")));
static MONTH_DAY: LazyLock<Regex> =
    LazyLock::new(|| re(&format!(r"(?i)\b({MONTHS})\b\.?\s+(\d{{1,2}})(?:st|nd|rd|th)?\b(?:,?\s+(\d{{4}})\b)?")));
static DOTTED: LazyLock<Regex> = LazyLock::new(|| re(r"(?<![\d.])(\d{1,2})\.(\d{1,2})\.(\d{4}|\d{2})?(?!\d)"));
/// As an English Mac reads it: month first.
static SLASHED: LazyLock<Regex> = LazyLock::new(|| re(r"(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\d/])"));
static ISO: LazyLock<Regex> = LazyLock::new(|| re(r"(?<!\d)(\d{4})-(\d{2})-(\d{2})(?!\d)"));
static WEEKDAY: LazyLock<Regex> =
    LazyLock::new(|| re(&format!(r"(?i)\b(?:(next|this|nächsten|nächste|kommenden|kommende|diesen|diese)\s+)?({WEEKDAYS})\b")));
static RELATIVE: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)(?<!\w)(day after tomorrow|übermorgen|tomorrow|today|tonight|heute)(?!\w)"));
/// "until", a weekday or "the" right before a day belong to it.
static PREFIX: LazyLock<Regex> = LazyLock::new(|| {
    re(&format!(
        r"(?i)(?:(?<!\w)(?:until|till|til|through|thru|bis zum|bis|до)\s+)?(?:(?<!\w)(?:{WEEKDAYS}|tues|thurs|thur|mon|tue|wed|thu|fri|sat|sun|mo|di|mi|do|fr|sa|so)\.?,?\s+(?:the\s+|den\s+)?)?$"
    ))
});
static TIME: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(?i)^,?\s*(?:(at|um|ab|à|from|von)\s+|(@)\s*)?(?:(\d{1,2})(?:[:.](\d{2}))?(?::\d{2})?(?:\s*(a\.m\.|p\.m\.|am\b|pm\b|uhr\b|h\b))?(?![\d:.]\d)|(noon|midnight|mittags)\b)")
});

/// A date found: where it's written (bytes) and the wall-clock time it names; noon when no time was written.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Detected {
    pub start: usize,
    pub end: usize,
    pub date: NaiveDateTime,
}

/// Every date in `text`, in order, none overlapping. `today` resolves "Thursday", "tomorrow" and days without a year.
pub(crate) fn detect(text: &str, today: NaiveDate) -> Vec<Detected> {
    let mut found: Vec<(usize, usize, NaiveDate)> = vec![];
    let mut each = |pattern: &Regex, day: &dyn Fn(&Captures) -> Option<NaiveDate>| {
        for c in pattern.captures_iter(text).flatten() {
            let m = c.get(0).expect("whole match");
            if let Some(d) = day(&c) {
                found.push((m.start(), m.end(), d));
            }
        }
    };
    let n = |c: &Captures, i: usize| c.get(i).and_then(|m| m.as_str().parse::<u32>().ok());
    let s = |c: &Captures, i: usize| c.get(i).map_or("", |m| m.as_str()).to_lowercase();
    each(&DAY_MONTH, &|c| dated(n(c, 1)?, month(&s(c, 2))?, n(c, 3), today));
    each(&MONTH_DAY, &|c| dated(n(c, 2)?, month(&s(c, 1))?, n(c, 3), today));
    each(&DOTTED, &|c| dated(n(c, 1)?, n(c, 2)?, n(c, 3), today));
    each(&SLASHED, &|c| dated(n(c, 2)?, n(c, 1)?, n(c, 3), today));
    each(&ISO, &|c| dated(n(c, 3)?, n(c, 2)?, n(c, 1), today));
    each(&WEEKDAY, &|c| {
        let next = matches!(s(c, 1).as_str(), "next" | "nächsten" | "nächste" | "kommenden" | "kommende");
        Some(upcoming(weekday(&s(c, 2))?, next, today))
    });
    each(&RELATIVE, &|c| {
        let ahead = match s(c, 1).as_str() {
            "tomorrow" => 1,
            "übermorgen" | "day after tomorrow" => 2,
            _ => 0,
        };
        Some(today + Duration::days(ahead))
    });

    // The words before it, then the earliest and longest of overlapping ones.
    for f in &mut found {
        let window = super::chars_before(text, f.0, 40);
        if let Ok(Some(p)) = PREFIX.find(window) {
            f.0 -= window.len() - p.start();
        }
    }
    found.sort_by_key(|f| (f.0, std::cmp::Reverse(f.1)));
    let mut out: Vec<Detected> = vec![];
    for (start, end, day) in found {
        if out.last().is_some_and(|last| start < last.end) {
            continue;
        }
        let (end, time) = match time_after(&text[end..]) {
            Some((len, t)) => (end + len, t),
            None => (end, NaiveTime::from_hms_opt(12, 0, 0).expect("noon")),
        };
        out.push(Detected { start, end, date: day.and_time(time) });
    }
    out
}

/// "at 15:00", "um 10 Uhr", ", 3pm", "noon" at the start of `rest`: its length and the time.
fn time_after(rest: &str) -> Option<(usize, NaiveTime)> {
    let c = TIME.captures(rest).ok()??;
    let len = c.get(0)?.end();
    if let Some(word) = c.get(6) {
        let h = if word.as_str().eq_ignore_ascii_case("midnight") { 0 } else { 12 };
        return Some((len, NaiveTime::from_hms_opt(h, 0, 0)?));
    }
    let h: u32 = c.get(3)?.as_str().parse().ok()?;
    let m: u32 = c.get(4).map_or(Some(0), |m| m.as_str().parse().ok())?;
    let suffix = c.get(5).map(|m| m.as_str().to_lowercase());
    // A bare number after a day is a time only when something says so: "at 10", "10:30", "10 Uhr".
    if c.get(1).is_none() && c.get(2).is_none() && c.get(4).is_none() && suffix.is_none() {
        return None;
    }
    let pm = matches!(suffix.as_deref(), Some("pm" | "p.m."));
    let am = matches!(suffix.as_deref(), Some("am" | "a.m."));
    if (pm || am) && !(1..=12).contains(&h) {
        return None;
    }
    // English "at 3" with no minutes and no am/pm is the afternoon (nobody meets at 3 at night), as Apple's
    // detector reads it. German writes afternoons as "15 Uhr", so "um 3" stays 3.
    let english = c.get(1).is_some_and(|w| ["at", "from"].contains(&w.as_str().to_lowercase().as_str()));
    let afternoon = english && suffix.is_none() && c.get(4).is_none() && (1..=7).contains(&h);
    let h = if (pm || afternoon) && h < 12 { h + 12 } else if am && h == 12 { 0 } else { h };
    Some((len, NaiveTime::from_hms_opt(h, m, 0)?))
}

/// A day and month, with the year written or the next such day.
fn dated(d: u32, m: u32, y: Option<u32>, today: NaiveDate) -> Option<NaiveDate> {
    if let Some(y) = y {
        return NaiveDate::from_ymd_opt(if y < 100 { 2000 + y as i32 } else { y as i32 }, m, d);
    }
    let this = NaiveDate::from_ymd_opt(today.year(), m, d)?;
    if this < today { NaiveDate::from_ymd_opt(today.year() + 1, m, d) } else { Some(this) }
}

/// The coming such day (Sunday = 1): today counts, unless "next" was said on that very day.
pub(crate) fn upcoming(weekday: u32, next: bool, today: NaiveDate) -> NaiveDate {
    let mut ahead = (weekday + 7 - today.weekday().number_from_sunday()) % 7;
    if ahead == 0 && next {
        ahead = 7;
    }
    today + Duration::days(ahead as i64)
}

/// Sunday = 1, like Calendar.
pub(crate) fn weekday(w: &str) -> Option<u32> {
    let table: [(u32, &[&str]); 7] = [
        (1, &["so", "sonntag", "sun", "sunday"]),
        (2, &["mo", "montag", "mon", "monday"]),
        (3, &["di", "dienstag", "tue", "tues", "tuesday"]),
        (4, &["mi", "mittwoch", "wed", "wednesday"]),
        (5, &["do", "donnerstag", "thu", "thur", "thurs", "thursday"]),
        (6, &["fr", "freitag", "fri", "friday"]),
        (7, &["sa", "samstag", "sat", "saturday"]),
    ];
    let w = w.to_lowercase();
    table.iter().find(|(_, names)| names.contains(&w.as_str())).map(|(n, _)| *n)
}

/// January = 1, by its English or German name, written out or short.
pub(crate) fn month(m: &str) -> Option<u32> {
    let names: [&[&str]; 12] = [
        &["jan", "januar", "jänner", "january"],
        &["feb", "februar", "february"],
        &["mar", "märz", "march"],
        &["apr", "april"],
        &["mai", "may"],
        &["jun", "juni", "june"],
        &["jul", "juli", "july"],
        &["aug", "august"],
        &["sep", "sept", "september"],
        &["oct", "okt", "oktober", "october"],
        &["nov", "november"],
        &["dec", "dez", "dezember", "december"],
    ];
    let m = m.to_lowercase();
    names.iter().position(|n| n.contains(&m.as_str())).map(|i| i as u32 + 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one(text: &str) -> Option<(String, NaiveDateTime)> {
        let today = NaiveDate::from_ymd_opt(2026, 12, 4).unwrap();
        detect(text, today).first().map(|d| (text[d.start..d.end].to_string(), d.date))
    }
    fn at(y: i32, m: u32, d: u32, h: u32, min: u32) -> NaiveDateTime {
        NaiveDate::from_ymd_opt(y, m, d).unwrap().and_hms_opt(h, min, 0).unwrap()
    }

    #[test]
    fn reads_days_and_times() {
        assert_eq!(one("on 17 December 2026 at 15:00 Tokyo"), Some(("17 December 2026 at 15:00".into(), at(2026, 12, 17, 15, 0))));
        assert_eq!(one("as of Dec 6, 2026. Unless"), Some(("Dec 6, 2026".into(), at(2026, 12, 6, 12, 0))));
        assert_eq!(one("am 01.02.2027 automatisch um 12 Monate"), Some(("01.02.2027".into(), at(2027, 2, 1, 12, 0))));
        assert_eq!(one("Use it until 31 December and"), Some(("until 31 December".into(), at(2026, 12, 31, 12, 0))));
        assert_eq!(one("Am Donnerstag, 17. Dezember um 10 Uhr"), Some(("Donnerstag, 17. Dezember um 10 Uhr".into(), at(2026, 12, 17, 10, 0))));
        assert_eq!(one("next Monday at 3pm"), Some(("next Monday at 3pm".into(), at(2026, 12, 7, 15, 0))));
        // A bare hour after "at" is the afternoon in English; "at 9" and German "um 3" stay as written.
        assert_eq!(one("next Monday at 3"), Some(("next Monday at 3".into(), at(2026, 12, 7, 15, 0))));
        assert_eq!(one("next Monday at 9"), Some(("next Monday at 9".into(), at(2026, 12, 7, 9, 0))));
        assert_eq!(one("next Monday at 3:30"), Some(("next Monday at 3:30".into(), at(2026, 12, 7, 3, 30))));
        assert_eq!(one("tomorrow, noon"), Some(("tomorrow, noon".into(), at(2026, 12, 5, 12, 0))));
        assert_eq!(one("on 2 March, 5 items"), Some(("2 March".into(), at(2027, 3, 2, 12, 0))));
        assert_eq!(one("Things to do. So viel. Yoga. 10:00-14:00"), None);
    }
}
