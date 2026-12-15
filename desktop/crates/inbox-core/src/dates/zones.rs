//! Clocks in other places. A shown zone is an entry: its identifier, with the city picked for it
//! after a # ("Europe/Berlin#Hamburg"), shown short by airport code (port of Zones.swift; the
//! Apple Maps town search stays on Apple's side).

use chrono::{DateTime, Timelike, Utc};
use chrono_tz::Tz;

use super::{Airport, format_time};

/// The time on that clock, the reader's way ("en_US": "3:00 PM", else "15:00").
pub fn time(date: DateTime<Utc>, zone: Tz, locale: &str) -> String {
    format_time(date, zone, locale)
}

/// The zone's own city: "Europe/Berlin" is Berlin.
pub fn city(zone: Tz) -> String {
    zone.name().rsplit('/').next().unwrap_or(zone.name()).replace('_', " ")
}

pub fn night(date: DateTime<Utc>, zone: Tz) -> bool {
    let h = date.with_timezone(&zone).hour();
    !(7..22).contains(&h)
}

pub fn entry(zone: &str, name: &str) -> String {
    format!("{zone}#{}", name.replace([',', '#'], " "))
}

pub fn zone(entry: &str) -> Option<Tz> {
    entry.split('#').next()?.parse().ok()
}

/// The city picked (Hamburg), else the zone's own (Berlin).
pub fn name(entry: &str) -> String {
    match entry.split_once('#') {
        Some((_, picked)) if !picked.is_empty() => picked.to_string(),
        _ => zone(entry).map_or_else(|| entry.to_string(), city),
    }
}

/// For clocks side by side: the airport code ("SGN"), else the city.
pub fn short(entry: &str, airports: &[Airport]) -> String {
    match zone(entry) {
        Some(z) => Airport::code(&name(entry), z.name(), airports).unwrap_or_else(|| name(entry)),
        None => name(entry),
    }
}

/// Where you are, as an entry: the home city you picked while you're in its zone (Hamburg rather
/// than Berlin), else the zone itself. `now`: the zone you're in.
pub fn here(home: Option<&str>, now: Tz) -> String {
    match home {
        Some(home) if zone(home) == Some(now) => home.to_string(),
        _ => now.name().to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // ZonesTests.swift
    fn airports() -> Vec<Airport> {
        Airport::parse("HAM\tHamburg\tDE\tEurope/Berlin\nXFW\tHamburg\tDE\tEurope/Berlin\nBER\tBerlin\tDE\tEurope/Berlin")
    }
    const BERLIN: Tz = Tz::Europe__Berlin;

    #[test]
    fn entries_keep_the_picked_city() {
        assert_eq!(entry("Europe/Berlin", "Hamburg, DE"), "Europe/Berlin#Hamburg  DE");
        assert_eq!(name("Europe/Berlin#Hamburg"), "Hamburg");
        assert_eq!(name("Europe/Berlin"), "Berlin");
        assert_eq!(zone("Europe/Berlin#Hamburg"), Some(BERLIN));
        assert_eq!(short("Europe/Berlin#Hamburg", &airports()), "HAM");
        assert_eq!(short("Europe/Berlin", &airports()), "BER");
    }

    #[test]
    fn home_counts_while_you_are_in_its_zone() {
        assert_eq!(here(Some("Europe/Berlin#Hamburg"), BERLIN), "Europe/Berlin#Hamburg");
        assert_eq!(here(None, BERLIN), "Europe/Berlin");
        // Travelling: Tokyo is Tokyo, whatever home is.
        assert_eq!(here(Some("Europe/Berlin#Hamburg"), Tz::Asia__Tokyo), "Asia/Tokyo");
    }

    #[test]
    fn clocks() {
        let at: DateTime<Utc> = "2026-12-15T14:05:00Z".parse().unwrap();
        assert_eq!(time(at, BERLIN, "en_GB"), "15:05");
        assert_eq!(time(at, Tz::Asia__Tokyo, "en_US"), "11:05 PM");
        assert!(night(at, Tz::Asia__Tokyo) && !night(at, BERLIN));
        assert_eq!(city(Tz::America__New_York), "New York");
    }
}
