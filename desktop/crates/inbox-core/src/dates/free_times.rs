//! The free hours of the next working days, written out to offer in a mail: "Tue 15 Dec: 9:00 –
//! 11:00, 14:00 – 18:00". Read from the calendar on this device; no booking page, no server
//! (port of FreeTimes.swift).

use chrono::{DateTime, Datelike, Duration, Timelike, Utc, Weekday};
use chrono_tz::Tz;

use super::finder::quote_start;
use super::{Span, WorkHours, format_day, format_time, local, start_of_day};

#[derive(Clone, Debug, PartialEq)]
pub struct FreeDay {
    /// Its midnight.
    pub day: DateTime<Utc>,
    pub slots: Vec<Span>,
}

/// `busy`: events that take time (all-day ones only when they're marked busy, like a holiday away).
/// From the next full hour, `days` working days (Monday to Friday), within `hours`; gaps under
/// `minimum` left out. Swift's defaults: 5 days, 30 minutes.
pub fn find(busy: &[Span], now: DateTime<Utc>, days: usize, hours: WorkHours, minimum: Duration, zone: Tz) -> Vec<FreeDay> {
    let mut out = vec![];
    let mut day = start_of_day(now, zone);
    // The end of the hour half an hour from now.
    let soon = (now + Duration::minutes(30)).with_timezone(&zone).naive_local();
    let earliest = local(zone, soon.date().and_hms_opt(soon.hour(), 0, 0).expect("whole hour") + Duration::hours(1));
    for _ in 0..21 {
        if out.len() >= days {
            break;
        }
        let this = day;
        day = start_of_day(this + Duration::hours(36), zone);
        if matches!(this.with_timezone(&zone).weekday(), Weekday::Sat | Weekday::Sun) {
            continue;
        }
        let open = this + Duration::hours(hours.start);
        let close = this + Duration::hours(hours.end);
        if close <= open.max(earliest) {
            continue;
        }
        let mut free = vec![open.max(earliest)..close];
        for b in busy.iter().filter(|b| b.end > open && b.start < close) {
            free = free
                .into_iter()
                .flat_map(|f| {
                    if b.end <= f.start || b.start >= f.end {
                        return vec![f];
                    }
                    [f.start..f.start.max(b.start), f.end.min(b.end)..f.end].into_iter().filter(|s| s.end > s.start).collect()
                })
                .collect();
        }
        free.retain(|f| f.end - f.start >= minimum);
        // A day with no time left isn't offered.
        if !free.is_empty() {
            out.push(FreeDay { day: this, slots: free });
        }
    }
    out
}

/// One line a day, in the reader's own words for days and times ("en_GB", "en_US", "de…").
pub fn text(days: &[FreeDay], locale: &str, zone: Tz) -> String {
    days.iter()
        .map(|d| {
            let slots: Vec<String> =
                d.slots.iter().map(|s| format!("{} – {}", format_time(s.start, zone, locale), format_time(s.end, zone, locale))).collect();
            format!("{}: {}", format_day(d.day, zone, locale), slots.join(", "))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// The working hours to offer: the calendar's own day range when it's narrowed, otherwise 9 to 18.
pub fn hours(day_start: i64, day_end: i64) -> WorkHours {
    if day_start == 0 && day_end == 24 { WorkHours::new(9, 18) } else { WorkHours::new(day_start, day_end) }
}

/// Where offered times go in a mail being written (a byte offset): above the signature and the
/// quoted mail, else at the end.
pub fn insertion_point(body: &str) -> usize {
    [quote_start(body), body.find("\n-- \n").unwrap_or(body.len()), body.find("\n>").unwrap_or(body.len())].into_iter().min().unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;

    use super::*;

    // FreeTimesTests.swift
    const CAL: Tz = Tz::Europe__Berlin;
    fn at(d: u32, h: u32, m: u32) -> DateTime<Utc> {
        CAL.with_ymd_and_hms(2026, 12, d, h, m, 0).unwrap().with_timezone(&Utc)
    }
    fn day_number(d: &FreeDay) -> u32 {
        d.day.with_timezone(&CAL).day()
    }
    const HALF_HOUR: Duration = Duration::minutes(30);

    #[test]
    fn gaps_between_events_on_workdays() {
        // Friday 18 Dec, 10:10: from 11:00 on; the weekend skipped; Monday 21 has two meetings.
        let busy = [at(18, 13, 0)..at(18, 14, 0), at(21, 9, 0)..at(21, 10, 30), at(21, 12, 0)..at(21, 12, 20), at(21, 12, 30)..at(21, 18, 0)];
        let days = find(&busy, at(18, 10, 10), 3, WorkHours::new(9, 18), HALF_HOUR, CAL);
        assert_eq!(days.len(), 3);
        assert_eq!(days[0].slots, [at(18, 11, 0)..at(18, 13, 0), at(18, 14, 0)..at(18, 18, 0)]);
        assert_eq!(day_number(&days[1]), 21);
        // 12:20–12:30 is too short to offer.
        assert_eq!(days[1].slots, [at(21, 10, 30)..at(21, 12, 0)]);
        assert_eq!(days[2].slots, [at(22, 9, 0)..at(22, 18, 0)]);
    }

    #[test]
    fn a_full_day_is_skipped() {
        let busy = [at(15, 0, 0)..at(16, 0, 0)];
        let days = find(&busy, at(14, 20, 0), 2, WorkHours::new(9, 18), HALF_HOUR, CAL);
        assert_eq!(days.iter().map(day_number).collect::<Vec<_>>(), [16, 17]);
    }

    #[test]
    fn written_out() {
        let days = [FreeDay { day: at(15, 0, 0), slots: vec![at(15, 9, 0)..at(15, 11, 0)] }];
        assert_eq!(text(&days, "en_GB", CAL), "Tue 15 Dec: 9:00 – 11:00");
        assert_eq!(text(&days, "de_DE", CAL), "Di., 15. Dez.: 9:00 – 11:00");
        assert_eq!(text(&days, "en_US", CAL), "Tue, Dec 15: 9:00 AM – 11:00 AM");
        assert_eq!(hours(0, 24), WorkHours::new(9, 18));
        assert_eq!(hours(8, 17), WorkHours::new(8, 17));
    }

    #[test]
    fn offered_above_signature_and_quote() {
        let body = "Hi Mara,\n\nthese work for me:\n\n-- \nAlex\n\nOn Mon, Dec 14 Mara wrote:\n> Hi";
        assert!(body[..insertion_point(body)].ends_with("these work for me:\n"));
        assert_eq!(insertion_point("Hello"), "Hello".len());
    }
}
