//! The hours the week view shows (Settings › Calendar), and which of a day's events fall outside
//! them, so they're counted at the edge instead of vanishing (port of WorkHours.swift).

use chrono::{DateTime, Duration, Utc};

use super::Span;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WorkHours {
    pub start: i64,
    pub end: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Before,
    Inside,
    After,
}

impl WorkHours {
    pub const ALL: WorkHours = WorkHours { start: 0, end: 24 };

    /// 0–24 whatever is stored: at least an hour, never past midnight.
    pub fn new(start: i64, end: i64) -> Self {
        let start = start.clamp(0, 23);
        WorkHours { start, end: end.max(start + 1).min(24) }
    }

    pub fn count(&self) -> i64 {
        self.end - self.start
    }

    /// Where a span sits on the day starting at `day` (midnight).
    pub fn side(&self, span: &Span, day: DateTime<Utc>) -> Side {
        if span.end <= day + Duration::hours(self.start) {
            Side::Before
        } else if span.start >= day + Duration::hours(self.end) {
            Side::After
        } else {
            Side::Inside
        }
    }
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;
    use chrono_tz::Tz;

    use super::*;

    // WorkHoursTests.swift
    fn day() -> DateTime<Utc> {
        Tz::Europe__Berlin.with_ymd_and_hms(2026, 12, 10, 0, 0, 0).unwrap().with_timezone(&Utc)
    }
    fn at(h: f64) -> DateTime<Utc> {
        day() + Duration::seconds((h * 3600.0) as i64)
    }

    #[test]
    fn clamps_what_is_stored() {
        assert_eq!(WorkHours::new(-3, 99), WorkHours::ALL);
        assert_eq!(WorkHours::new(18, 9), WorkHours::new(18, 19));
        assert_eq!(WorkHours::new(23, 23).count(), 1);
    }

    #[test]
    fn sides() {
        let work = WorkHours::new(8, 18);
        assert_eq!(work.side(&(at(6.0)..at(7.0)), day()), Side::Before);
        assert_eq!(work.side(&(at(7.0)..at(8.0)), day()), Side::Before);
        // Running into the morning: shown, from the top edge.
        assert_eq!(work.side(&(at(7.0)..at(9.0)), day()), Side::Inside);
        assert_eq!(work.side(&(at(17.5)..at(19.0)), day()), Side::Inside);
        assert_eq!(work.side(&(at(18.0)..at(20.0)), day()), Side::After);
        assert_eq!(WorkHours::ALL.side(&(at(0.0)..at(1.0)), day()), Side::Inside);
    }
}
