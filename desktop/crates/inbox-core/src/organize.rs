//! Who gets into the inbox and where mail goes: Screener and rules, Focus, Send Later, mbox
//! export, a mail's language, the call link in an invitation (ports of Screener.swift, Focus.swift,
//! SendLater.swift, Mbox.swift, MailLanguage.swift, MeetingLink.swift).

pub mod focus;
pub mod language;
pub mod mbox;
pub mod meeting_link;
pub mod rules;
pub mod screener;
pub mod send_later;
pub mod snooze;

pub use focus::FocusProfile;
pub use rules::{MailRule, RuleAction, RuleField};
pub use screener::{Screener, Verdict};

/// A Foundation `Date` as `JSONEncoder` writes it by default: seconds since 1 January 2001, UTC.
pub(crate) mod swift_date {
    use chrono::{DateTime, Utc};
    use serde::{Deserialize, Deserializer, Serializer, de::Error};

    const REFERENCE: i64 = 978_307_200;

    pub fn serialize<S: Serializer>(date: &DateTime<Utc>, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_f64((date.timestamp_micros() - REFERENCE * 1_000_000) as f64 / 1e6)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<DateTime<Utc>, D::Error> {
        let secs = f64::deserialize(d)?;
        DateTime::from_timestamp_micros(((secs + REFERENCE as f64) * 1e6).round() as i64)
            .ok_or_else(|| D::Error::custom("date out of range"))
    }
}
