//! What a glance shows (the iPhone's widgets and Watch): the newest unread mail, the newest
//! sign-in code and today's events. Port of Glance.swift's logic; its App Group file is widget-only
//! and stays on Apple's side.

use chrono::{DateTime, Duration, NaiveDate, Utc};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};

use super::{Span, day_of, local, start_of_day};

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct GlanceMail {
    pub id: String,
    pub from: String,
    pub subject: String,
    pub date: DateTime<Utc>,
    /// The mail's text, for reading on the Watch; never written for the widgets.
    pub text: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlanceCode {
    pub code: String,
    pub from: String,
    pub date: DateTime<Utc>,
    #[serde(rename = "mailID")]
    pub mail_id: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GlanceEvent {
    pub id: String,
    pub title: String,
    pub start: DateTime<Utc>,
    pub end: DateTime<Utc>,
    pub all_day: bool,
    /// The calendar's colour, 0xRRGGBB.
    pub color: Option<u32>,
    /// Its video call, for Join.
    pub join: Option<String>,
}

/// One of your other cities: "TYO" and its zone.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlanceZone {
    pub short: String,
    pub id: String,
}

/// An account's letter, colour and unread mail.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlanceAccount {
    pub mark: String,
    pub color: u32,
    pub unread: i64,
}

/// The next flight, train or bus found in your mail.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlanceTrip {
    /// "flight", "train", "bus".
    pub kind: String,
    pub title: String,
    pub start: DateTime<Utc>,
    pub place: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Glance {
    pub unread: i64,
    /// Newest first, at most `KEEP`.
    pub mails: Vec<GlanceMail>,
    pub code: Option<GlanceCode>,
    pub events: Vec<GlanceEvent>,
    /// The next two weeks' events not over yet, soonest first (the calendar widget's right half).
    pub upcoming: Option<Vec<GlanceEvent>>,
    /// The days of this month and next with something on them (its dots).
    pub busy_days: Option<Vec<DateTime<Utc>>>,
    /// Your other cities, for the next meeting's times there.
    pub zones: Option<Vec<GlanceZone>>,
    /// Unread per account, for the inbox widget.
    pub accounts: Option<Vec<GlanceAccount>>,
    /// The next trip in your mail.
    pub trip: Option<GlanceTrip>,
}

impl Glance {
    pub const KEEP: usize = 8;
    /// A code is only worth showing this long after it came.
    pub const CODE_LIFE: Duration = Duration::minutes(10);

    pub fn new(unread: i64, mut mails: Vec<GlanceMail>, code: Option<GlanceCode>, mut events: Vec<GlanceEvent>) -> Self {
        mails.sort_by_key(|m| std::cmp::Reverse(m.date));
        mails.truncate(Self::KEEP);
        events.sort_by_key(|e| e.start);
        Glance { unread, mails, code, events, upcoming: None, busy_days: None, zones: None, accounts: None, trip: None }
    }

    /// The code while it's fresh, else none.
    pub fn code_at(&self, now: DateTime<Utc>) -> Option<&GlanceCode> {
        self.code.as_ref().filter(|c| now - c.date < Self::CODE_LIFE)
    }

    /// When the fresh code stops counting, for the next refresh.
    pub fn code_expiry(&self) -> Option<DateTime<Utc>> {
        self.code.as_ref().map(|c| c.date + Self::CODE_LIFE)
    }

    /// Events not over yet at `now`, all-day ones first.
    pub fn events_after(&self, now: DateTime<Utc>) -> Vec<&GlanceEvent> {
        let mut out: Vec<&GlanceEvent> = self.events.iter().filter(|e| e.end > now).collect();
        out.sort_by_key(|e| (!e.all_day, e.start));
        out
    }

    /// Without the mail text: what the widgets get.
    pub fn without_text(&self) -> Glance {
        let mut g = self.clone();
        g.mails.iter_mut().for_each(|m| m.text = None);
        g
    }

    /// Every day an event touches (its midnight), from its start up to its end.
    pub fn days_touched(events: &[Span], zone: Tz) -> Vec<DateTime<Utc>> {
        let mut busy = std::collections::BTreeSet::new();
        for e in events {
            let mut d = start_of_day(e.start, zone);
            loop {
                busy.insert(d);
                d = local(zone, (day_of(d, zone) + Duration::days(1)).and_hms_opt(0, 0, 0).expect("midnight"));
                if d >= e.end {
                    break;
                }
            }
        }
        busy.into_iter().collect()
    }

    /// A free day's word for a calendar glance, a different one from day to day: an SF Symbol name,
    /// a line and a smaller one (English; the app translates).
    pub fn free_day(day: DateTime<Utc>, zone: Tz) -> (&'static str, &'static str, &'static str) {
        const ALL: [(&str, &str, &str); 7] = [
            ("sun.max.fill", "Nothing planned today", "The day is yours."),
            ("cup.and.saucer.fill", "A free day", "Time for a slow coffee."),
            ("leaf.fill", "All clear", "Take a breath."),
            ("figure.walk", "Nothing on today", "Maybe a walk?"),
            ("book.fill", "Your day is free", "A good one for reading."),
            ("moon.stars.fill", "All quiet", "Nothing on the calendar."),
            ("sparkles", "No plans", "Room for something new."),
        ];
        // Days since Foundation's reference date, 1 January 2001.
        let n = (day_of(day, zone) - NaiveDate::from_ymd_opt(2001, 1, 1).expect("reference day")).num_days();
        ALL[n.rem_euclid(ALL.len() as i64) as usize]
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use chrono::TimeZone;

    use super::*;

    // GlanceTests.swift
    fn now() -> DateTime<Utc> {
        DateTime::from_timestamp(1_800_000_000, 0).unwrap()
    }
    fn mail(n: i64) -> GlanceMail {
        GlanceMail {
            id: format!("a/INBOX/{n}"),
            from: format!("Sender {n}"),
            subject: format!("Subject {n}"),
            date: now() + Duration::seconds(n),
            text: Some(format!("Text {n}")),
        }
    }
    fn event(id: &str, start: i64, end: i64, all_day: bool) -> GlanceEvent {
        GlanceEvent {
            id: id.into(),
            title: id.into(),
            start: now() + Duration::seconds(start),
            end: now() + Duration::seconds(end),
            all_day,
            color: None,
            join: None,
        }
    }

    #[test]
    fn keeps_the_newest_mail_first() {
        let g = Glance::new(12, (0..12).map(mail).collect(), None, vec![]);
        assert_eq!(g.mails.len(), Glance::KEEP);
        assert_eq!(g.mails[0].id, "a/INBOX/11");
        assert_eq!(g.unread, 12);
    }

    #[test]
    fn a_code_counts_for_ten_minutes() {
        let code = GlanceCode { code: "482913".into(), from: "Bank".into(), date: now(), mail_id: "a/INBOX/1".into() };
        let g = Glance::new(1, vec![], Some(code.clone()), vec![]);
        assert_eq!(g.code_at(now() + Duration::minutes(9)), Some(&code));
        assert_eq!(g.code_at(now() + Duration::minutes(10)), None);
        assert_eq!(g.code_expiry(), Some(now() + Duration::seconds(600)));
    }

    #[test]
    fn events_still_to_come_all_day_first() {
        let past = event("p", -7200, -3600, false);
        let later = event("l", 3600, 7200, false);
        let day = event("d", -36000, 36000, true);
        let g = Glance::new(0, vec![], None, vec![later, past, day]);
        assert_eq!(g.events_after(now()).iter().map(|e| e.id.as_str()).collect::<Vec<_>>(), ["d", "l"]);
    }

    #[test]
    fn widgets_get_no_mail_text() {
        let g = Glance::new(2, vec![mail(1), mail(2)], None, vec![]);
        assert!(g.without_text().mails.iter().all(|m| m.text.is_none()));
        assert_eq!(
            g.without_text().mails.iter().map(|m| &m.subject).collect::<Vec<_>>(),
            g.mails.iter().map(|m| &m.subject).collect::<Vec<_>>()
        );
    }

    // FreeDayTests.swift
    #[test]
    fn a_different_word_from_day_to_day() {
        let cal = Tz::UTC;
        let start = cal.with_ymd_and_hms(2026, 12, 14, 0, 0, 0).unwrap().with_timezone(&Utc);
        let week: HashSet<&str> = (0..7).map(|d| Glance::free_day(start + Duration::days(d), cal).1).collect();
        assert_eq!(week.len(), 7);
        assert_eq!(Glance::free_day(start, cal), Glance::free_day(start + Duration::hours(1), cal));
    }

    #[test]
    fn busy_days_cover_every_day_an_event_touches() {
        let cal = Tz::Europe__Berlin;
        let at = |d: u32, h: u32| cal.with_ymd_and_hms(2026, 12, d, h, 0, 0).unwrap().with_timezone(&Utc);
        let days = Glance::days_touched(
            &[
                at(14, 22)..at(16, 1), // over two midnights
                at(18, 20)..at(19, 0), // ends at midnight: one day
                at(20, 0)..at(20, 23),
            ],
            cal,
        );
        use chrono::Datelike;
        assert_eq!(days.iter().map(|d| d.with_timezone(&cal).day()).collect::<Vec<_>>(), [14, 15, 16, 18, 20]);
    }

    #[test]
    fn older_files_still_read() {
        let g: Glance = serde_json::from_str(r#"{"unread":1,"mails":[],"events":[]}"#).unwrap();
        assert!(g.upcoming.is_none() && g.busy_days.is_none());
    }
}
