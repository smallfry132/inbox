//! Send Later's quick choices, the same on every device. There's no Inbox server, so a scheduled
//! mail waits in this device's Outbox and goes when Inbox runs at (or after) that time.

use chrono::{DateTime, Datelike, Days, Duration, NaiveDate, TimeZone, Timelike, Utc, Weekday};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Choice {
    /// English; the app translates it.
    pub title: &'static str,
    pub date: DateTime<Utc>,
}

/// `now` in the person's time zone (`Local::now()` in the app): "this evening" and "8:00" are theirs.
pub fn choices<Tz: TimeZone>(now: DateTime<Tz>) -> Vec<Choice> {
    let tz = now.timezone();
    let at = |day: NaiveDate, hour: u32| -> DateTime<Utc> {
        let local = day.and_hms_opt(hour, 0, 0).expect("valid hour");
        // shortcut: an hour skipped by a DST change reads as UTC; 8:00 and 18:00 are never skipped in practice.
        tz.from_local_datetime(&local).earliest().map_or_else(|| Utc.from_utc_datetime(&local), |d| d.with_timezone(&Utc))
    };
    let today = now.date_naive();
    let now_utc = now.with_timezone(&Utc);
    let mut out = vec![Choice { title: "In an hour", date: now_utc + Duration::seconds(3600) }];
    if now.hour() < 17 {
        out.push(Choice { title: "This evening, 18:00", date: at(today, 18) });
    }
    out.push(Choice { title: "Tomorrow morning, 8:00", date: at(today + Days::new(1), 8) });
    // The next Monday 8:00 strictly after now: today's when it's Monday before 8.
    let monday = (0..=7)
        .map(|d| today + Days::new(d))
        .filter(|d| d.weekday() == Weekday::Mon)
        .map(|d| at(d, 8))
        .find(|d| *d > now_utc)
        .expect("a Monday within a week");
    out.push(Choice { title: "Monday morning, 8:00", date: monday });
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::FixedOffset;

    // SendLaterTests.swift runs in Europe/Berlin; in December that's UTC+1.
    fn date(y: i32, m: u32, d: u32, h: u32, min: u32) -> DateTime<FixedOffset> {
        FixedOffset::east_opt(3600).unwrap().with_ymd_and_hms(y, m, d, h, min, 0).unwrap()
    }

    #[test]
    fn morning_offers_the_evening() {
        // Thursday 10 December 2026, 10:30
        let now = date(2026, 12, 10, 10, 30);
        let c = choices(now);
        let titles: Vec<_> = c.iter().map(|c| c.title).collect();
        assert_eq!(titles, ["In an hour", "This evening, 18:00", "Tomorrow morning, 8:00", "Monday morning, 8:00"]);
        assert_eq!(c[0].date, now + Duration::seconds(3600));
        assert_eq!(c[1].date, date(2026, 12, 10, 18, 0));
        assert_eq!(c[2].date, date(2026, 12, 11, 8, 0));
        assert_eq!(c[3].date, date(2026, 12, 14, 8, 0));
    }

    #[test]
    fn evening_skips_it() {
        assert!(!choices(date(2026, 12, 10, 19, 0)).iter().any(|c| c.title == "This evening, 18:00"));
    }

    #[test]
    fn monday_is_always_ahead() {
        // A Monday at 7: this Monday's 8:00 is still ahead.
        assert_eq!(choices(date(2026, 12, 14, 7, 0)).last().unwrap().date, date(2026, 12, 14, 8, 0));
        // A Monday at 9: next week's.
        assert_eq!(choices(date(2026, 12, 14, 9, 0)).last().unwrap().date, date(2026, 12, 21, 8, 0));
    }
}
