//! A booking a mail describes: a flight, a hotel stay, an event, a train or bus ride, a table.
//! Read from the schema.org data airlines, hotels and booking sites put in their mails (JSON-LD,
//! the same Gmail reads for its cards). Mails without it get the plain date chips instead
//! (port of Reservations.swift).

use std::sync::LazyLock;

use chrono::{DateTime, FixedOffset, NaiveDate, NaiveDateTime, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;
use serde_json::Value;

use super::{Zone, local, re};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReservationKind {
    Flight,
    Hotel,
    Event,
    Train,
    Bus,
    Restaurant,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Reservation {
    pub kind: ReservationKind,
    /// "LH 1234 BER → LIS", "Hotel Alfama Lisboa".
    pub title: String,
    pub start: DateTime<Utc>,
    pub end: Option<DateTime<Utc>>,
    /// Hotel stays: whole days, check-in to check-out.
    pub all_day: bool,
    pub location: Option<String>,
    pub confirmation: Option<String>,
    /// The place on its own, for Calendar: its name, and where it is ("Fatih, Istanbul, TR").
    pub place_name: Option<String>,
    pub address: Option<String>,
    /// The place's phone, as the booking wrote it.
    pub phone: Option<String>,
    /// The zone the booking was written in, when it said (+01:00).
    pub zone: Option<Zone>,
}

impl Reservation {
    pub(crate) fn new(kind: ReservationKind, title: String, start: DateTime<Utc>, end: Option<DateTime<Utc>>, all_day: bool) -> Self {
        Reservation { kind, title, start, end, all_day, location: None, confirmation: None, place_name: None, address: None, phone: None, zone: None }
    }
}

static SCRIPT: LazyLock<Regex> = LazyLock::new(|| re(r#"(?is)<script[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>"#));

/// `local`: the reader's zone, for times a booking writes without one.
pub fn find_in_html(html: &str, local: Tz) -> Vec<Reservation> {
    let mut out: Vec<Reservation> = vec![];
    for c in SCRIPT.captures_iter(html).flatten() {
        let Some(json) = c.get(1) else { continue };
        let Ok(any) = serde_json::from_str::<Value>(json.as_str().trim()) else { continue };
        for item in flatten(&any) {
            if let Some(r) = reservation(item, local)
                && !out.contains(&r)
            {
                out.push(r);
            }
        }
    }
    out.sort_by_key(|r| r.start);
    out
}

/// Arrays and @graph lists, down to single objects.
fn flatten(any: &Value) -> Vec<&Value> {
    match any {
        Value::Array(list) => list.iter().flat_map(flatten).collect(),
        Value::Object(d) => d.get("@graph").map_or_else(|| vec![any], flatten),
        _ => vec![],
    }
}

fn kind_of(d: &Value) -> String {
    let t = &d["@type"];
    t.as_str().or_else(|| t.get(0).and_then(Value::as_str)).unwrap_or("").replace("http://schema.org/", "")
}

fn string(any: &Value) -> Option<String> {
    match any {
        Value::String(s) if !s.trim().is_empty() => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

/// A place's name and its address apart, for Calendar's location.
fn parts(any: &Value) -> (Option<String>, Option<String>) {
    if let Some(s) = string(any) {
        return (Some(s), None);
    }
    if !any.is_object() {
        return (None, None);
    }
    if any["address"].is_object() {
        let parts = address(&any["address"], &["streetAddress", "postalCode", "addressLocality", "addressRegion", "addressCountry"]);
        return (string(&any["name"]), (!parts.is_empty()).then_some(parts));
    }
    (string(&any["name"]), string(&any["address"]))
}

/// An address's parts on one line, comma by comma.
fn address(a: &Value, keys: &[&str]) -> String {
    keys.iter()
        .filter_map(|k| if a[k].is_object() { string(&a[k]["name"]) } else { string(&a[k]) })
        .collect::<Vec<_>>()
        .join(", ")
}

/// The booking with its place's name, address and phone filled in.
fn with(r: Option<Reservation>, place: &Value) -> Option<Reservation> {
    let mut r = r?;
    (r.place_name, r.address) = parts(place);
    r.phone = string(&place["telephone"]);
    Some(r)
}

/// A place's name, or its address on one line.
fn place(any: &Value) -> Option<String> {
    if let Some(s) = string(any) {
        return Some(s);
    }
    if !any.is_object() {
        return None;
    }
    let name = string(&any["name"]);
    if any["address"].is_object() {
        let address = address(&any["address"], &["streetAddress", "postalCode", "addressLocality", "addressCountry"]);
        return match name {
            Some(n) if address.is_empty() => Some(n),
            Some(n) => Some(format!("{n}, {address}")),
            None => (!address.is_empty()).then_some(address),
        };
    }
    match string(&any["address"]) {
        Some(a) => Some(name.map_or(a.clone(), |n| format!("{n}, {a}"))),
        None => name,
    }
}

fn reservation(d: &Value, local: Tz) -> Option<Reservation> {
    let kind = kind_of(d);
    let what = &d["reservationFor"];
    let confirmation = string(&d["reservationNumber"]).or_else(|| string(&d["confirmationNumber"]));
    let either = |a: &str, b: &str| if d[a].is_null() { &d[b] } else { &d[a] };
    let mut r = match kind.as_str() {
        "FlightReservation" => {
            let (start, zone) = date(&what["departureTime"], local)?;
            let code = |a: &Value| string(&a["iataCode"]).or_else(|| string(&a["name"])).unwrap_or_default();
            let airline = code(&what["airline"]);
            let number = string(&what["flightNumber"]).unwrap_or_default();
            let (from, to) = (code(&what["departureAirport"]), code(&what["arrivalAirport"]));
            let flight = [airline.as_str(), number.as_str()]
                .into_iter()
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join(if number.starts_with(&airline) { "" } else { " " });
            let route = if from.is_empty() || to.is_empty() { String::new() } else { format!(" {from} → {to}") };
            let title = (if flight.is_empty() { "Flight".into() } else { flight }) + &route;
            let mut r = Reservation::new(ReservationKind::Flight, title, start, date(&what["arrivalTime"], local).map(|d| d.0), false);
            r.location = place(&what["departureAirport"]);
            r.zone = zone;
            r
        }
        "LodgingReservation" => {
            let (start, zone) = date(either("checkinTime", "checkinDate"), local)?;
            let title = string(&what["name"]).unwrap_or_else(|| "Hotel".into());
            let mut r = Reservation::new(ReservationKind::Hotel, title, start, date(either("checkoutTime", "checkoutDate"), local).map(|d| d.0), true);
            r.location = place(what);
            r.zone = zone;
            with(Some(r), what)?
        }
        "EventReservation" => {
            let (start, zone) = date(&what["startDate"], local)?;
            let title = string(&what["name"]).unwrap_or_else(|| "Event".into());
            let mut r = Reservation::new(ReservationKind::Event, title, start, date(&what["endDate"], local).map(|d| d.0), false);
            r.location = place(&what["location"]);
            r.zone = zone;
            with(Some(r), &what["location"])?
        }
        "TrainReservation" | "BusReservation" => {
            let train = kind == "TrainReservation";
            let (start, zone) = date(&what["departureTime"], local)?;
            let stop = |k: &str| string(&what[k]["name"]).unwrap_or_default();
            let from = stop(if train { "departureStation" } else { "departureBusStop" });
            let to = stop(if train { "arrivalStation" } else { "arrivalBusStop" });
            let number = string(&what[if train { "trainNumber" } else { "busNumber" }]).unwrap_or_else(|| (if train { "Train" } else { "Bus" }).into());
            let title = number + &if from.is_empty() || to.is_empty() { String::new() } else { format!(" {from} → {to}") };
            let kind = if train { ReservationKind::Train } else { ReservationKind::Bus };
            let mut r = Reservation::new(kind, title, start, date(&what["arrivalTime"], local).map(|d| d.0), false);
            r.location = (!from.is_empty()).then_some(from);
            r.zone = zone;
            r
        }
        "FoodEstablishmentReservation" => {
            let (start, zone) = date(&d["startTime"], local)?;
            let title = string(&what["name"]).unwrap_or_else(|| "Table".into());
            let mut r = Reservation::new(ReservationKind::Restaurant, title, start, date(&d["endTime"], local).map(|d| d.0), false);
            r.location = place(what);
            r.zone = zone;
            with(Some(r), what)?
        }
        _ => return None,
    };
    r.confirmation = confirmation;
    Some(r)
}

/// ISO 8601 as bookings write it: with or without seconds, with an offset, or a plain date.
/// The offset becomes the event's zone.
fn date(any: &Value, local_zone: Tz) -> Option<(DateTime<Utc>, Option<Zone>)> {
    let s = string(any)?;
    if let Ok(d) = DateTime::parse_from_rfc3339(&s) {
        return Some((d.with_timezone(&Utc), offset(&s)));
    }
    for format in ["%Y-%m-%dT%H:%M:%S", "%Y-%m-%dT%H:%M"] {
        if let Ok(t) = NaiveDateTime::parse_from_str(&s, format) {
            return Some((local(local_zone, t), None));
        }
    }
    if let Ok(d) = DateTime::parse_from_str(&s, "%Y-%m-%dT%H:%M%:z") {
        return Some((d.with_timezone(&Utc), offset(&s)));
    }
    let day = NaiveDate::parse_from_str(&s, "%Y-%m-%d").ok()?;
    Some((local(local_zone, day.and_hms_opt(0, 0, 0)?), None))
}

static OFFSET: LazyLock<Regex> = LazyLock::new(|| re(r"[+-]\d{2}:?\d{2}$"));

/// "+01:00" / "Z" at the end → that zone.
fn offset(s: &str) -> Option<Zone> {
    if s.ends_with('Z') {
        return Some(Zone::Named(Tz::UTC));
    }
    let o = OFFSET.find(s).ok()??.as_str().replace(':', "");
    let (h, m): (i32, i32) = (o[1..3].parse().ok()?, o[o.len() - 2..].parse().ok()?);
    FixedOffset::east_opt(if o.starts_with('-') { -1 } else { 1 } * (h * 3600 + m * 60)).map(Zone::Offset)
}

#[cfg(test)]
mod tests {
    use super::*;

    // ReservationsTests.swift
    const HERE: Tz = Tz::Europe__Lisbon;
    fn utc(s: &str) -> DateTime<Utc> {
        s.parse().unwrap()
    }

    #[test]
    fn reads_a_flight() {
        let html = r#"<html><head><script type="application/ld+json">
            {"@context": "http://schema.org", "@type": "FlightReservation", "reservationNumber": "XK9P2L",
             "underName": {"@type": "Person", "name": "Alex Muster"},
             "reservationFor": {"@type": "Flight", "flightNumber": "1234", "airline": {"@type": "Airline", "name": "Lufthansa", "iataCode": "LH"},
               "departureAirport": {"@type": "Airport", "name": "Berlin Brandenburg", "iataCode": "BER"}, "departureTime": "2026-12-18T10:45:00+01:00",
               "arrivalAirport": {"@type": "Airport", "name": "Lisbon", "iataCode": "LIS"}, "arrivalTime": "2026-12-18T13:20:00+00:00"}}
            </script></head><body>Your flight is booked.</body></html>"#;
        let r = find_in_html(html, HERE).into_iter().next().unwrap();
        assert_eq!(r.kind, ReservationKind::Flight);
        assert_eq!(r.title, "LH 1234 BER → LIS");
        assert_eq!(r.confirmation.as_deref(), Some("XK9P2L"));
        assert_eq!(r.start, utc("2026-12-18T09:45:00Z"));
        assert_eq!(r.end, Some(utc("2026-12-18T13:20:00Z")));
        assert_eq!(r.zone.map(|z| z.seconds_from_gmt(r.start)), Some(3600));
        assert_eq!(r.location.as_deref(), Some("Berlin Brandenburg"));
    }

    #[test]
    fn reads_a_hotel_stay_and_several_in_a_graph() {
        let html = r#"<script type='application/ld+json'>
            {"@context": "https://schema.org", "@graph": [
              {"@type": "LodgingReservation", "reservationNumber": "4829103776",
               "reservationFor": {"@type": "LodgingBusiness", "name": "Hotel Alfama Lisboa",
                 "address": {"@type": "PostalAddress", "streetAddress": "Rua de São Miguel 12", "postalCode": "1100-544", "addressLocality": "Lisboa", "addressCountry": "PT"}},
               "checkinDate": "2026-12-18", "checkoutDate": "2026-12-27"},
              {"@type": "FoodEstablishmentReservation", "startTime": "2026-12-19T20:00:00+00:00",
               "reservationFor": {"@type": "FoodEstablishment", "name": "Taberna da Rua", "address": "Rua das Flores 5, Lisboa"}},
              {"@type": "Organization", "name": "Booking.example"}
            ]}
            </script>"#;
        let found = find_in_html(html, HERE);
        assert_eq!(found.iter().map(|r| r.kind).collect::<Vec<_>>(), [ReservationKind::Hotel, ReservationKind::Restaurant]);
        let hotel = &found[0];
        assert!(hotel.title == "Hotel Alfama Lisboa" && hotel.all_day);
        assert_eq!(hotel.location.as_deref(), Some("Hotel Alfama Lisboa, Rua de São Miguel 12, 1100-544, Lisboa, PT"));
        assert!(hotel.end.is_some_and(|e| e > hotel.start));
        assert_eq!(found[1].location.as_deref(), Some("Taberna da Rua, Rua das Flores 5, Lisboa"));
    }

    #[test]
    fn a_stay_keeps_its_place_address_and_phone_apart_for_calendar() {
        let html = r#"<script type="application/ld+json">
            {"@type": "LodgingReservation", "reservationNumber": "HMTEST1234", "checkinDate": "2027-01-22", "checkoutDate": "2027-01-28",
             "reservationFor": {"@type": "LodgingBusiness", "name": "Garden Loft with Terrace", "telephone": "+351 210 000 000",
               "address": {"@type": "PostalAddress", "addressLocality": "Alfama", "addressRegion": "Lisboa", "addressCountry": "PT"}}}
            </script>"#;
        let stay = &find_in_html(html, HERE)[0];
        assert_eq!(stay.place_name.as_deref(), Some("Garden Loft with Terrace"));
        assert_eq!(stay.address.as_deref(), Some("Alfama, Lisboa, PT"));
        assert_eq!(stay.phone.as_deref(), Some("+351 210 000 000"));
        assert_eq!(stay.confirmation.as_deref(), Some("HMTEST1234"));
    }

    #[test]
    fn trains_events_and_nothing_without_data() {
        let html = r#"<script type="application/ld+json">[{"@type": "TrainReservation", "reservationFor": {"@type": "TrainTrip", "trainNumber": "ICE 707",
              "departureStation": {"name": "Berlin Hbf"}, "arrivalStation": {"name": "München Hbf"}, "departureTime": "2026-12-20T08:29:00+01:00"}},
             {"@type": "EventReservation", "reservationFor": {"@type": "Event", "name": "Concert", "startDate": "2026-12-21T19:30:00Z",
              "location": {"@type": "Place", "name": "Philharmonie"}}}]</script>"#;
        assert_eq!(find_in_html(html, HERE).iter().map(|r| r.title.as_str()).collect::<Vec<_>>(), ["ICE 707 Berlin Hbf → München Hbf", "Concert"]);
        assert!(find_in_html("<p>Your flight LH 1234 on 18 Dec</p>", HERE).is_empty());
        assert!(find_in_html("<script type=\"application/ld+json\">{broken</script>", HERE).is_empty());
    }
}
