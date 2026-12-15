//! When a snoozed mail comes back (the Mac's SnoozeMenu.choices): later today, this evening,
//! tomorrow morning, this weekend, next week.

use chrono::{DateTime, Datelike, Duration, NaiveDate, TimeZone, Timelike, Utc, Weekday};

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
        // shortcut: an hour skipped by a DST change reads as UTC; 8:00, 9:00 and 18:00 are never skipped in practice.
        tz.from_local_datetime(&local).earliest().map_or_else(|| Utc.from_utc_datetime(&local), |d| d.with_timezone(&Utc))
    };
    let today = now.date_naive();
    let mut out = vec![Choice { title: "Later today", date: now.with_timezone(&Utc) + Duration::hours(3) }];
    if now.hour() < 17 {
        out.push(Choice { title: "This evening", date: at(today, 18) });
    }
    out.push(Choice { title: "Tomorrow", date: at(today + Duration::days(1), 8) });
    let weekday = now.weekday();
    if weekday != Weekday::Sat && weekday != Weekday::Sun {
        let to_saturday = (Weekday::Sat.num_days_from_monday() - weekday.num_days_from_monday()) as i64;
        out.push(Choice { title: "This weekend", date: at(today + Duration::days(to_saturday), 9) });
    }
    let to_monday = 7 - weekday.num_days_from_monday() as i64;
    out.push(Choice { title: "Next week", date: at(today + Duration::days(to_monday), 8) });
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::FixedOffset;

    fn berlin(y: i32, m: u32, d: u32, h: u32) -> DateTime<FixedOffset> {
        FixedOffset::east_opt(3600).unwrap().with_ymd_and_hms(y, m, d, h, 0, 0).unwrap()
    }

    #[test]
    fn a_tuesday_afternoon() {
        // Tue 15 Dec 2026, 14:00 in Berlin.
        let c = choices(berlin(2026, 12, 15, 14));
        let titles: Vec<_> = c.iter().map(|c| c.title).collect();
        assert_eq!(titles, ["Later today", "This evening", "Tomorrow", "This weekend", "Next week"]);
        let local = |i: usize| c[i].date.with_timezone(&FixedOffset::east_opt(3600).unwrap()).format("%a %d %H:%M").to_string();
        assert_eq!(local(0), "Tue 15 17:00");
        assert_eq!(local(1), "Tue 15 18:00");
        assert_eq!(local(2), "Wed 16 08:00");
        assert_eq!(local(3), "Sat 19 09:00");
        assert_eq!(local(4), "Mon 21 08:00");
    }

    #[test]
    fn evening_and_weekend_drop_out_when_past() {
        // Saturday 19 Dec, 20:00: no evening (past 17:00), no "this weekend" (it is one).
        let titles: Vec<_> = choices(berlin(2026, 12, 19, 20)).iter().map(|c| c.title).collect();
        assert_eq!(titles, ["Later today", "Tomorrow", "Next week"]);
    }
}
