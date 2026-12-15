//! A subscription or contract about to renew, end, or with a last day to cancel, read from a mail:
//! "renews on 12 January 2027", "cancel by 31 December", "date of termination", "verlängert sich am",
//! "Kündigungsfrist bis zum 30.11.". Worth a reminder a week before, while there's time to cancel
//! (port of Renewals.swift).

use std::sync::LazyLock;

use chrono::{DateTime, Duration, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

use super::finder::{day_first, german_dates, has_day, quote_start};
use super::{chars_after, chars_before, detector, found, local, re, start_of_day};
use crate::reading::preview;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RenewalKind {
    Renews,
    Ends,
    CancelBy,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Renewal {
    pub kind: RenewalKind,
    pub date: DateTime<Utc>,
    /// As written in the mail.
    pub text: String,
}

impl Renewal {
    /// A week before, while there's time to cancel; today if that's already past.
    pub fn remind_on(&self, now: DateTime<Utc>, zone: Tz) -> DateTime<Utc> {
        let local_date = self.date.with_timezone(&zone).naive_local() - Duration::days(7);
        start_of_day(local(zone, local_date).max(now), zone)
    }
}

/// Words shortly before a date that make it a renewal, an end or the last day to cancel.
static CUES: LazyLock<Vec<(RenewalKind, Regex)>> = LazyLock::new(|| {
    [
        (RenewalKind::CancelBy, r"(cancel(l?ation)?|kündig\w*|widerruf\w*)\b[^.\n]{0,30}\b(by|before|until|no later than|bis|spätestens|zum)\b"),
        (RenewalKind::CancelBy, r"(date of termination|termination date|notice period|cancellation deadline|kündigungsfrist|kündigungstermin|kündbar)"),
        (RenewalKind::Renews, r"(renews?\b|renewal|auto-?renew\w*|will be (charged|billed)|next (billing|payment|charge)|verlängert sich|verlängerung|nächste (abbuchung|zahlung|abrechnung)|wird [^.\n]{0,25}abgebucht)"),
        (RenewalKind::Ends, r"((subscription|plan|membership|contract|trial)[^.\n]{0,20}\b(ends|expires|will end)|vertragsende|laufzeitende|probezeitraum endet|abo endet|läuft [^.\n]{0,20}\bab\b|endet am)"),
    ]
    .into_iter()
    .map(|(kind, p)| (kind, re(&format!("(?i){p}"))))
    .collect()
});

/// A date's own dots don't end its sentence.
static DATE_DOTS: LazyLock<Regex> = LazyLock::new(|| re(r"(\d)\.(?=\s?[\d\p{L}])"));

/// The first such date still ahead, or nil. Only the mail's own words, not its quoted history.
/// `zone` is the reader's: a day without a time is read on that clock.
pub fn find(text: &str, now: DateTime<Utc>, zone: Tz) -> Option<Renewal> {
    let clean = preview::clean(text);
    let s = chars_after(&clean[..quote_start(&clean)], 0, 20_000);
    let mut dates: Vec<(std::ops::Range<usize>, DateTime<Utc>)> = detector::detect(s, super::day_of(now, zone))
        .into_iter()
        .filter(|d| has_day(&s[d.start..d.end]))
        .map(|d| (d.start..d.end, local(zone, day_first(&s[d.start..d.end], d.date))))
        .collect();
    for g in german_dates(s, now, zone) {
        if !dates.iter().any(|(r, _)| r.start < g.0.end && g.0.start < r.end) {
            dates.push(g);
        }
    }
    let mut best: Option<Renewal> = None;
    for (range, date) in dates {
        if date <= now {
            continue;
        }
        // The cue sits in the 90 characters before the date (or in the date's own words, "ends on"),
        // in the same sentence.
        let before = chars_before(s, range.start, 90).to_string() + &s[range.clone()];
        let joined = DATE_DOTS.replace_all(&before, "$1");
        let sentence = joined.split(['.', '!', '?', '\n']).next_back().unwrap_or(&joined);
        let Some(kind) = CUES.iter().find(|(_, cue)| found(cue, sentence)).map(|(k, _)| *k) else { continue };
        if best.as_ref().is_none_or(|b| date < b.date) {
            best = Some(Renewal { kind, date, text: s[range].to_string() });
        }
    }
    best
}

#[cfg(test)]
mod tests {
    use chrono::{Datelike, TimeZone};

    use super::*;

    // RenewalsTests.swift
    fn now() -> DateTime<Utc> {
        "2026-12-04T12:00:00Z".parse().unwrap()
    }
    const BERLIN: Tz = Tz::Europe__Berlin;
    fn kind(text: &str) -> Option<RenewalKind> {
        find(text, now(), BERLIN).map(|r| r.kind)
    }

    #[test]
    fn renewals_ends_and_last_days_to_cancel() {
        assert_eq!(kind("Your Premium plan renews on 12 January 2027 for €9.99."), Some(RenewalKind::Renews));
        assert_eq!(kind("Your subscription ends on 20 December 2026."), Some(RenewalKind::Ends));
        assert_eq!(kind("Date of termination: 31 December 2026"), Some(RenewalKind::CancelBy));
        assert_eq!(kind("Ihr Vertrag verlängert sich am 01.02.2027 automatisch um 12 Monate."), Some(RenewalKind::Renews));
        assert_eq!(
            kind("Sie können bis zum 30. Dezember 2026 kündigen. Kündigungsfrist bis zum 30. Dezember 2026."),
            Some(RenewalKind::CancelBy)
        );
        assert_eq!(kind("Next billing date: 5 January 2027"), Some(RenewalKind::Renews));
        assert_eq!(kind("Vertragsende: 30. Dezember 2026"), Some(RenewalKind::Ends));
        // Dots mean day.month: the 1st of February, not the 2nd of January.
        let feb = find("Ihr Vertrag verlängert sich am 01.02.2027 automatisch.", now(), BERLIN).unwrap().date;
        assert_eq!(feb.with_timezone(&BERLIN).month(), 2);
        // A span's end: "ends on 20 December" is the 20th, not today.
        let end = find("Your subscription ends on 20 December 2026.", now(), BERLIN).unwrap().date;
        assert_eq!(end.with_timezone(&BERLIN).day(), 20);
    }

    #[test]
    fn ordinary_dates_and_the_past_are_not() {
        assert_eq!(kind("Let's meet on 17 December 2026 at 15:00."), None);
        assert_eq!(kind("Your plan renewed on 1 December 2026."), None);
        // Quoted history isn't this mail's news.
        assert_eq!(kind("Thanks!\n\nOn 3 Dec 2026, Shop wrote:\n> Your plan renews on 12 January 2027."), None);
    }

    #[test]
    fn reminded_a_week_before() {
        let r = find("Your Premium plan renews on 12 January 2027.", now(), BERLIN).unwrap();
        assert_eq!(r.remind_on(now(), BERLIN), BERLIN.with_ymd_and_hms(2027, 1, 5, 0, 0, 0).unwrap());
        assert_eq!(r.remind_on("2027-01-10T12:00:00Z".parse().unwrap(), BERLIN), BERLIN.with_ymd_and_hms(2027, 1, 10, 0, 0, 0).unwrap());
    }

    /// A newsletter's whole style sheet in its text (Preply's): read in a blink (MailPreviewTests.swift).
    #[test]
    fn long_style_sheets_are_quick() {
        let rule = ".tableClass td.cell a:hover, .col-2 > .x span[data-a=\"b\"] { margin: 0px 0px; padding: 0 } ";
        let unclosed = "self .tableClass td.cell .x .y .z .w .v .u .t .s { margin: 0px 0px; padding: 0 ";
        let text = format!("Show up for your future {}{} Your lesson is at 10.", rule.repeat(400), unclosed.repeat(40));
        let start = std::time::Instant::now();
        let _ = find(&text, now(), BERLIN);
        assert!(start.elapsed().as_secs_f64() < 1.0, "took {:?}", start.elapsed());
    }
}
