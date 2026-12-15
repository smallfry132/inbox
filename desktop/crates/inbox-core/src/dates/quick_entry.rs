//! An event typed as a sentence: "Mittagessen mit Anna Fr 13 Uhr im Café", "Standup tomorrow
//! 9-9:15am", "Konzert 5. Januar 20 Uhr for 2 hours". Read in German or English by rules: no model,
//! nothing sent anywhere; what the rules don't know, the date detector gets a try at (port of QuickEntry.swift).

use std::sync::LazyLock;

use chrono::{DateTime, Datelike, Duration, NaiveDate, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

use super::detector::{self, month, upcoming, weekday};
use super::finder::{has_day, has_time};
use super::{day_of, is_punctuation, local, re};

#[derive(Clone, Debug, PartialEq)]
pub struct QuickEvent {
    /// What's left once the day, time and place are taken out.
    pub title: String,
    /// None: no day or time in the text.
    pub start: Option<DateTime<Utc>>,
    pub end: Option<DateTime<Utc>>,
    pub all_day: bool,
    pub location: Option<String>,
}

impl QuickEvent {
    /// Something besides the title was understood.
    pub fn understood(&self) -> bool {
        self.start.is_some() || self.location.is_some()
    }
}

const LEAD: &str = r"(?:\s|^)(?:am\s+|on\s+|the\s+)?";
const T: &str = r"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|uhr|h)?";

/// Each pattern of the rules, compiled once: case-insensitive unless said.
static PATTERNS: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    let i = |p: String| re(&format!("(?i){p}"));
    vec![
        i(format!(r"{LEAD}(übermorgen|day after tomorrow)(?=\s|[,.]|$)")),
        i(format!(r"{LEAD}(morgen|tomorrow)(?=\s|[,.]|$)")),
        i(format!(r"{LEAD}(heute|today|tonight|heute abend)(?=\s|[,.]|$)")),
        i(r"(?:\s|^)in\s+(\d+)\s+(tag(?:en)?|days?|woche(?:n)?|weeks?)(?=\s|[,.]|$)".into()),
        i(format!(r"{LEAD}(\d{{1,2}})\.(\d{{1,2}})\.(\d{{2,4}})?(?=\s|[,]|$)")),
        i(format!(
            r"{LEAD}(\d{{1,2}})\.?\s+(januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember|january|february|march|may|june|july|october|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|okt|nov|dec|dez)\.?(?:\s+(\d{{4}}))?(?=\s|[,]|$)"
        )),
        i(format!(
            r"{LEAD}(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec)\.?\s+(\d{{1,2}})(?:st|nd|rd|th)?(?:,?\s+(\d{{4}}))?(?=\s|[,]|$)"
        )),
        i(format!(
            r"{LEAD}(nächste[nmr]?|kommende[nmr]?|next|this|diese[nmr]?)?\s*(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\.?(?=\s|[,.]|$)"
        )),
        // Two-letter German days only next to a time: "so" and "do" are words too.
        i(format!(r"{LEAD}(mo|di|mi|do|fr|sa|so)\.?(?=\s*(?:\d|um\b|ab\b))")),
        // The time: a range first ("13-14 Uhr", "20 Uhr bis 23 Uhr", "9-9:15am", "von 10 bis 11:30"), then one time.
        i(format!(r"(?:\s|^)(?:von\s+|from\s+|um\s+|at\s+)?{T}\s*(?:-|–|—|bis|to|until)\s*{T}\s*(uhr|h)?(?=\s|[,.]|$)")),
        i(r"(?:\s|^)(?:um\s+|at\s+|@\s*|ab\s+)?(\d{1,2})[:.](\d{2})\s*(am|pm|uhr|h)?(?=\s|[,]|$)".into()),
        i(r"(?:\s|^)(?:um\s+|at\s+|ab\s+)?(\d{1,2})\s*(am|pm|uhr|h)(?=\s|[,.]|$)".into()),
        i(r"(?:\s|^)(?:um|at)\s+(\d{1,2})(?=\s|[,.]|$)".into()),
        i(r"(?:\s|^)(?:mittags|zu mittag|at noon|noon)(?=\s|[,.]|$)".into()),
        // How long: "für 2 Stunden", "for 30 min", "1,5h".
        i(r"(?:\s|^)(?:für|for)?\s*(\d+(?:[.,]\d+)?)\s*(h|std\.?|stunden?|hours?|hrs?|min\.?|minuten?|minutes?|mins?)(?=\s|[,.]|$)".into()),
        // The place: "@ Café", "im Café Bloom", "at Blue Bottle", "bei Mara".
        i(r"(?:\s|^)@\s*([^\s].*?)\s*$".into()),
        re(r"(?:\s|^)(?:im|in der|in|beim|bei|at the|at)\s+(\p{Lu}[^,]*?)\s*$"),
    ]
});

static SPACES: LazyLock<Regex> = LazyLock::new(|| re(r"\s+"));
static DANGLING: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)(?:\s|^)(?:am|um|on|at|von|from|für|for|ab|,|-|–|·)$"));

/// `zone` is the reader's: "tomorrow at 7" is 7 on that clock.
pub fn parse(text: &str, now: DateTime<Utc>, zone: Tz) -> QuickEvent {
    let mut s = format!(" {} ", text.trim());
    let today = day_of(now, zone);

    // Take the first match of pattern `p` out of `s` (it becomes a space) and hand back its groups.
    let mut take = |p: usize| -> Option<Vec<Option<String>>> {
        let c = PATTERNS[p].captures(&s).ok()??;
        let groups = c.iter().map(|g| g.map(|g| g.as_str().to_string())).collect();
        let range = c.get(0)?.range();
        s.replace_range(range, " ");
        Some(groups)
    };
    let num = |g: &[Option<String>], i: usize| g.get(i)?.as_deref()?.parse::<u32>().ok();
    let low = |g: &[Option<String>], i: usize| g.get(i).cloned().flatten().map(|s| s.to_lowercase());

    // The day. A branch whose words were taken but don't make a valid day ends the search all the same.
    let day: Option<NaiveDate> = take(0)
        .map(|_| Some(today + Duration::days(2)))
        .or_else(|| take(1).map(|_| Some(today + Duration::days(1))))
        .or_else(|| take(2).map(|_| Some(today)))
        .or_else(|| {
            take(3).and_then(|g| {
                let n = num(&g, 1)? as i64;
                Some(Some(today + Duration::days(if low(&g, 2)?.starts_with('w') { n * 7 } else { n })))
            })
        })
        .or_else(|| take(4).and_then(|g| Some(dated(num(&g, 1)?, num(&g, 2)?, num(&g, 3), today))))
        .or_else(|| take(5).and_then(|g| Some(dated(num(&g, 1)?, month(&low(&g, 2)?)?, num(&g, 3), today))))
        .or_else(|| take(6).and_then(|g| Some(dated(num(&g, 2)?, month(&low(&g, 1)?)?, num(&g, 3), today))))
        .or_else(|| {
            take(7).and_then(|g| {
                let next = low(&g, 1).is_some_and(|n| !["this", "diese", "dieser", "diesen", "diesem"].contains(&n.as_str()));
                Some(Some(upcoming(weekday(&low(&g, 2)?)?, next, today)))
            })
        })
        .or_else(|| take(8).and_then(|g| Some(Some(upcoming(weekday(&low(&g, 1)?)?, false, today)))))
        .flatten();

    // The time, and where a range ends. As in Swift, a pattern that matched but didn't make a
    // time still has its words taken out, and the next pattern gets its try.
    let is = |g: &[Option<String>], i: usize, v: &str| low(g, i).as_deref() == Some(v);
    let (mut time, mut end_time) = take(9)
        .and_then(|g| {
            let (h1, h2) = (num(&g, 1)?, num(&g, 4)?);
            let marked = (2..=7).any(|i| g[i].is_some()) || low(&g, 0).is_some_and(|w| w.chars().any(|c| "vfua".contains(c)));
            if !marked {
                return None;
            }
            let pm2 = is(&g, 6, "pm");
            let pm1 = if g[3].is_some() { is(&g, 3, "pm") } else { pm2 };
            Some((Some(clock(h1, num(&g, 2).unwrap_or(0), pm1, is(&g, 3, "am"))), Some(clock(h2, num(&g, 5).unwrap_or(0), pm2, is(&g, 6, "am")))))
        })
        .or_else(|| take(10).and_then(|g| Some((Some(clock(num(&g, 1)?, num(&g, 2).unwrap_or(0), is(&g, 3, "pm"), is(&g, 3, "am"))), None))))
        .or_else(|| take(11).and_then(|g| Some((Some(clock(num(&g, 1)?, 0, is(&g, 2, "pm"), is(&g, 2, "am"))), None))))
        .or_else(|| take(12).and_then(|g| Some((Some(clock(num(&g, 1)?, 0, false, false)), None))))
        .or_else(|| take(13).map(|_| (Some((12, 0)), None)))
        .unwrap_or((None, None));
    if time.is_some_and(|(h, m)| h > 23 || m > 59) {
        time = None;
        end_time = None;
    }

    // How long.
    let minutes = take(14).and_then(|g| {
        let n = low(&g, 1)?.replace(',', ".").parse::<f64>().ok()?;
        let in_minutes = low(&g, 2).is_some_and(|u| u.starts_with('m'));
        Some((if in_minutes { n } else { n * 60.0 }).round() as i64)
    });

    // The place.
    let location = take(15)
        .or_else(|| take(16))
        .and_then(|g| g[1].clone())
        .map(|l| l.trim_matches(|c: char| c.is_whitespace() || is_punctuation(c)).to_string())
        .filter(|l| !l.is_empty());
    let length = Duration::minutes(minutes.unwrap_or(60));

    // Nothing read by rule: let the detector try ("the 3rd of March at 5").
    if day.is_none()
        && time.is_none()
        && let Some(d) = detector::detect(&s, today).into_iter().next()
        && (has_day(&s[d.start..d.end]) || has_time(&s[d.start..d.end]))
    {
        let all_day = !has_time(&s[d.start..d.end]);
        let start = local(zone, d.date);
        s.replace_range(d.start..d.end, " ");
        return QuickEvent { title: clean(&s), start: Some(start), end: Some(if all_day { start } else { start + length }), all_day, location };
    }

    let mut out = QuickEvent { title: clean(&s), start: None, end: None, all_day: false, location };
    let at = |d: NaiveDate, (h, m): (u32, u32)| local(zone, d.and_hms_opt(h, m, 0).expect("checked time"));
    match (day, time) {
        (None, None) => {}
        (_, Some(t)) => {
            // A time without a day: today, or tomorrow once it's past. A range still running
            // ("19 bis 23 Uhr" typed at 20:00) stays today.
            let mut base = day.unwrap_or(today);
            let mut start = at(base, t);
            let end_at = end_time.filter(|&(h, m)| h <= 23 && m <= 59);
            let running = end_at.is_some_and(|e| at(base, e) > now || at(base, e) <= start);
            if day.is_none() && start < now && !running {
                base += Duration::days(1);
                start = at(base, t);
            }
            out.start = Some(start);
            out.end = Some(match end_at {
                Some(e) => {
                    let end = at(base, e);
                    // "22-1 Uhr"
                    if end <= start { at(base + Duration::days(1), e) } else { end }
                }
                None => start + length,
            });
        }
        (Some(d), None) => {
            let midnight = local(zone, d.and_hms_opt(0, 0, 0).expect("midnight"));
            out.start = Some(midnight);
            out.end = Some(midnight);
            out.all_day = true;
        }
    }
    out
}

/// "1pm", "12am", "9" as written; 24-hour unless am/pm says otherwise.
fn clock(h: u32, m: u32, pm: bool, am: bool) -> (u32, u32) {
    if pm && h < 12 {
        (h + 12, m)
    } else if am && h == 12 {
        (0, m)
    } else {
        (h, m)
    }
}

// shortcut: an impossible day ("31.2.") reads as none, where Foundation rolls it into March.
fn dated(d: u32, m: u32, y: Option<u32>, today: NaiveDate) -> Option<NaiveDate> {
    if !(1..=31).contains(&d) || !(1..=12).contains(&m) {
        return None;
    }
    if let Some(y) = y {
        return NaiveDate::from_ymd_opt(if y < 100 { 2000 + y as i32 } else { y as i32 }, m, d);
    }
    let this = NaiveDate::from_ymd_opt(today.year(), m, d)?;
    if this < today { NaiveDate::from_ymd_opt(today.year() + 1, m, d) } else { Some(this) }
}

/// The title: spaces folded, and no words left dangling where a date was ("Call am", "Lunch on ,").
fn clean(s: &str) -> String {
    let mut t = SPACES.replace_all(s, " ").trim().to_string();
    while let Ok(Some(m)) = DANGLING.find(&t) {
        t = t[..m.start()].trim().to_string();
    }
    t.trim_matches([' ', ',', '-', '–', '·']).to_string()
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;

    use super::*;

    // QuickEntryTests.swift. Monday, 14 December 2026, 10:00 in Berlin.
    const CAL: Tz = Tz::Europe__Berlin;
    fn now() -> DateTime<Utc> {
        at(12, 14, 10, 0)
    }
    fn at(m: u32, d: u32, h: u32, min: u32) -> DateTime<Utc> {
        at_year(2026, m, d, h, min)
    }
    fn at_year(y: i32, m: u32, d: u32, h: u32, min: u32) -> DateTime<Utc> {
        CAL.with_ymd_and_hms(y, m, d, h, min, 0).unwrap().with_timezone(&Utc)
    }
    fn p(s: &str) -> QuickEvent {
        parse(s, now(), CAL)
    }

    #[test]
    fn german_sentence() {
        let e = p("Mittagessen mit Anna Fr 13 Uhr im Café");
        assert_eq!(e.title, "Mittagessen mit Anna");
        assert!(e.start == Some(at(12, 18, 13, 0)) && e.end == Some(at(12, 18, 14, 0)));
        assert!(e.location.as_deref() == Some("Café") && !e.all_day);
    }

    #[test]
    fn relative_days_and_ranges() {
        assert_eq!(p("Zahnarzt morgen 9:30").start, Some(at(12, 15, 9, 30)));
        assert_eq!(p("Zahnarzt morgen 9:30").title, "Zahnarzt");
        let s = p("Standup tomorrow 9-9:15am");
        assert!(s.start == Some(at(12, 15, 9, 0)) && s.end == Some(at(12, 15, 9, 15)) && s.title == "Standup");
        let m = p("Meeting 14-15 Uhr");
        assert!(m.start == Some(at(12, 14, 14, 0)) && m.end == Some(at(12, 14, 15, 0)));
        assert_eq!(p("Abendessen übermorgen um 19").start, Some(at(12, 16, 19, 0)));
        assert_eq!(p("Review von 10 bis 11:30 am Mittwoch").end, Some(at(12, 16, 11, 30)));
        // "Uhr" after both times, or written out as hours with "h".
        for text in ["Kino 20 Uhr bis 23 Uhr", "Kino von 20 Uhr bis 23 Uhr", "Kino 20:00 Uhr - 23:00 Uhr", "Kino 20h-23h", "Kino 20 bis 23 Uhr"] {
            let k = p(text);
            assert!(k.start == Some(at(12, 14, 20, 0)) && k.end == Some(at(12, 14, 23, 0)) && k.title == "Kino", "{text}: {k:?}");
        }
    }

    #[test]
    fn english_with_duration_and_place() {
        let e = p("Team review Thursday 3pm for 2 hours at Office");
        assert!(e.start == Some(at(12, 17, 15, 0)) && e.end == Some(at(12, 17, 17, 0)));
        assert!(e.title == "Team review" && e.location.as_deref() == Some("Office"));
        assert_eq!(p("Dinner Dec 24 7pm").start, Some(at(12, 24, 19, 0)));
        assert_eq!(p("Kaffee @ Blue Bottle heute 16:00").location.as_deref(), Some("Blue Bottle"));
        assert_eq!(p("Call next Monday 10am").start, Some(at(12, 21, 10, 0)));
        assert_eq!(p("Call Monday 10am").start, Some(at(12, 14, 10, 0)));
    }

    #[test]
    fn dates_without_time_are_all_day() {
        let e = p("Geburtstag Lena 20.12.");
        assert!(e.all_day && e.start == Some(at(12, 20, 0, 0)) && e.title == "Geburtstag Lena");
        // Past this year: next year.
        assert_eq!(p("Steuer 3.4.").start, Some(at_year(2027, 4, 3, 0, 0)));
        assert_eq!(p("Konzert 5. Januar 20 Uhr").start, Some(at_year(2027, 1, 5, 20, 0)));
    }

    #[test]
    fn a_time_already_past_is_tomorrow() {
        assert_eq!(p("Laufen 8:00").start, Some(at(12, 15, 8, 0)));
        assert_eq!(p("Laufen 18:00").start, Some(at(12, 14, 18, 0)));
        // A range still running stays today; one already over goes to tomorrow.
        let evening = at(12, 14, 20, 0);
        assert_eq!(parse("Kino 19 Uhr bis 23 Uhr", evening, CAL).start, Some(at(12, 14, 19, 0)));
        assert_eq!(parse("Party 19-1 Uhr", evening, CAL).start, Some(at(12, 14, 19, 0)));
        assert_eq!(parse("Kino 9 bis 11 Uhr", evening, CAL).start, Some(at(12, 15, 9, 0)));
    }

    #[test]
    fn plain_words_stay_title() {
        let e = p("Yoga");
        assert!(e.title == "Yoga" && e.start.is_none() && !e.understood());
        // "so" and "do" are words; only next to a time are they days.
        assert_eq!(p("So viel zu tun").start, None);
        assert_eq!(p("Things to do").title, "Things to do");
        // A lowercase word after "in" isn't a place.
        assert_eq!(p("Call in morgen 9 Uhr").location, None);
    }

    #[test]
    fn the_detector_reads_what_the_rules_dont() {
        let e = p("Dentist the 3rd of March");
        assert!(e.all_day && e.start == Some(at_year(2027, 3, 3, 12, 0)));
    }
}
