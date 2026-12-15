//! Flights written out as text, for booking sites that send no schema.org data (Trip.com, many
//! travel agencies):
//!
//! ```text
//! Abflug: Hannover - Istanbul | 22. Januar 2027
//! 10:40HAJ Flughafen Hannover-Langenhagen GmbH
//! Pegasus Airlines PC1034 | Economy | Airbus A321
//! 15:45SAW Flughafen Istanbul-Sabiha Gökçen
//! ```
//!
//! A leg is a heading with a date, then a departure and an arrival: a clock time and an airport's
//! IATA code. Times are the airports' own (that's how itineraries are written). Port of FlightText.swift.

use std::collections::HashMap;
use std::sync::LazyLock;

use chrono::{DateTime, Duration, NaiveDate, NaiveTime, Utc};
use chrono_tz::Tz;
use fancy_regex::Regex;

use super::reservations::{Reservation, ReservationKind};
use super::{Zone, detector, local, re};

struct Stop {
    time: String,
    airport: String,
    name: String,
}

/// `local`: the reader's zone, for an airport not in the table.
pub fn in_text(text: &str, local: Tz) -> Vec<Reservation> {
    let lines = text
        .split(['\n', '\r', '\u{0B}', '\u{0C}', '\u{85}', '\u{2028}', '\u{2029}'])
        .map(|l| l.chars().filter(|c| !matches!(c, '\u{202A}' | '\u{202C}' | '\u{200E}' | '\u{200F}')).collect::<String>())
        .map(|l| l.trim_matches([' ', '\t']).to_string())
        .filter(|l| !l.is_empty());
    let confirmation = booking_code(text);
    let mut out = vec![];
    let mut day: Option<NaiveDate> = None;
    let mut departure: Option<Stop> = None;
    let mut number: Option<String> = None;

    for line in lines {
        if let Some(d) = leg_date(&line) {
            day = Some(d);
            departure = None;
            number = None;
            continue;
        }
        if let (Some(stop), Some(day)) = (stop(&line), day) {
            let Some(from) = departure.take() else {
                departure = Some(stop);
                continue;
            };
            let Some(start) = at(day, &from.time, &from.airport, local) else {
                departure = Some(from);
                continue;
            };
            // Arrives the next day (a night flight): a clock time before the departure's.
            let end = at(day, &stop.time, &stop.airport, local).map(|e| if e < start { e + Duration::days(1) } else { e });
            let title = format!("{} {} → {}", number.take().unwrap_or_else(|| "Flight".into()), from.airport, stop.airport);
            let mut r = Reservation::new(ReservationKind::Flight, title, start, end, false);
            r.location = Some(if from.name.is_empty() { from.airport.clone() } else { from.name });
            r.confirmation = confirmation.clone();
            r.zone = AIRPORT_ZONES.get(from.airport.as_str()).map(|tz| Zone::Named(*tz));
            out.push(r);
            continue;
        }
        if departure.is_some() && number.is_none() {
            number = flight_number(&line);
        }
    }
    out
}

static LEG: LazyLock<Regex> = LazyLock::new(|| re(r"(?i)^(abflug|rückflug|hinflug|flug|departure|return|outbound|inbound|flight)\b"));
static LEG_DATE: LazyLock<Regex> =
    LazyLock::new(|| re(r"(\d{1,2})\.?\s+([A-Za-zÄÖÜäöüé]+)\.?\s+(\d{4})|([A-Za-z]+)\.?\s+(\d{1,2}),\s+(\d{4})"));

/// "Abflug: Hannover - Istanbul | 22. Januar 2027", "Departure · 22 January 2027", "Return flight: Jan 28, 2027".
fn leg_date(line: &str) -> Option<NaiveDate> {
    if !super::found(&LEG, line) {
        return None;
    }
    let c = LEG_DATE.captures(line).ok()??;
    let (d, m, y) = if c.get(1).is_some() { (1, 2, 3) } else { (5, 4, 6) };
    let n = |i: usize| c.get(i).and_then(|g| g.as_str().parse().ok());
    NaiveDate::from_ymd_opt(n(y)? as i32, detector::month(c.get(m)?.as_str())?, n(d)?)
}

static STOP: LazyLock<Regex> = LazyLock::new(|| re(r"^(\d{1,2}:\d{2})\s*([A-Z]{3})\b\s*(.*)$"));

/// "10:40HAJ Flughafen Hannover-Langenhagen", "15:45 SAW Istanbul".
fn stop(line: &str) -> Option<Stop> {
    let c = STOP.captures(line).ok()??;
    Some(Stop { time: c.get(1)?.as_str().into(), airport: c.get(2)?.as_str().into(), name: c.get(3)?.as_str().trim().into() })
}

static FLIGHT_NUMBER: LazyLock<Regex> = LazyLock::new(|| re(r"\b([A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{1,4}\b"));

/// "Pegasus Airlines PC1034 | Economy" → "PC1034".
fn flight_number(line: &str) -> Option<String> {
    Some(FLIGHT_NUMBER.find(line).ok()??.as_str().replace(' ', ""))
}

static BOOKING_CODE: LazyLock<Regex> = LazyLock::new(|| {
    re(r"(?i)(Buchungscode[^:\n]*|Booking (code|reference)|Airline (booking|confirmation)[^:\n]*|PNR|Confirmation (code|number))\s*:\s*([A-Z0-9]{5,8}(\s*,\s*[A-Z0-9]{5,8})*)")
});

/// "Buchungscode der Fluggesellschaft: 2NMAW8, 2NMBH6" → "2NMAW8, 2NMBH6".
fn booking_code(text: &str) -> Option<String> {
    let m = BOOKING_CODE.find(text).ok()??;
    m.as_str().rsplit(':').next().map(|s| s.trim().to_string())
}

/// The day at a clock time in the airport's zone; the reader's own for an airport not in the table.
fn at(day: NaiveDate, time: &str, airport: &str, local_zone: Tz) -> Option<DateTime<Utc>> {
    let t = NaiveTime::parse_from_str(time, "%H:%M").ok()?;
    Some(local(AIRPORT_ZONES.get(airport).copied().unwrap_or(local_zone), day.and_time(t)))
}

/// Airports people fly from and to, by IATA code → time zone.
// shortcut: a few hundred busy airports; an unknown one reads its times in the reader's zone.
static AIRPORT_ZONES: LazyLock<HashMap<&'static str, Tz>> = LazyLock::new(|| {
    let groups: &[(Tz, &str)] = &[
        (Tz::Europe__Berlin, "BER FRA MUC HAM DUS CGN STR HAJ NUE LEJ DRS BRE DTM FMM FDH PAD SCN"),
        (Tz::Europe__Vienna, "VIE SZG INN GRZ"),
        (Tz::Europe__Zurich, "ZRH GVA BSL"),
        (Tz::Europe__Paris, "CDG ORY NCE LYS MRS TLS BOD NTE"),
        (Tz::Europe__Amsterdam, "AMS EIN RTM"),
        (Tz::Europe__Brussels, "BRU CRL"),
        (Tz::Europe__Luxembourg, "LUX"),
        (Tz::Europe__London, "LHR LGW STN LTN MAN EDI BHX BRS GLA"),
        (Tz::Europe__Dublin, "DUB ORK"),
        (Tz::Europe__Madrid, "MAD BCN AGP PMI ALC VLC SVQ IBZ BIO"),
        (Tz::Atlantic__Canary, "LPA TFS TFN ACE FUE"),
        (Tz::Europe__Lisbon, "LIS OPO FAO"),
        (Tz::Atlantic__Madeira, "FNC"),
        (Tz::Europe__Rome, "FCO MXP LIN BGY VCE NAP BLQ CTA PMO FLR PSA"),
        (Tz::Europe__Athens, "ATH SKG HER RHO CFU JTR JMK"),
        (Tz::Europe__Istanbul, "IST SAW ESB AYT ADB DLM BJV"),
        (Tz::Europe__Copenhagen, "CPH BLL"),
        (Tz::Europe__Stockholm, "ARN GOT"),
        (Tz::Europe__Oslo, "OSL BGO"),
        (Tz::Europe__Helsinki, "HEL"),
        (Tz::Europe__Warsaw, "WAW KRK GDN WRO"),
        (Tz::Europe__Prague, "PRG"),
        (Tz::Europe__Budapest, "BUD"),
        (Tz::Europe__Bucharest, "OTP"),
        (Tz::Europe__Sofia, "SOF"),
        (Tz::Europe__Belgrade, "BEG"),
        (Tz::Europe__Zagreb, "ZAG SPU DBV"),
        (Tz::Europe__Ljubljana, "LJU"),
        (Tz::Europe__Riga, "RIX"),
        (Tz::Europe__Vilnius, "VNO"),
        (Tz::Europe__Tallinn, "TLL"),
        (Tz::Europe__Kiev, "KBP"),
        (Tz::Europe__Moscow, "SVO DME VKO LED"),
        (Tz::Europe__Malta, "MLA"),
        (Tz::Asia__Nicosia, "LCA PFO"),
        (Tz::Atlantic__Reykjavik, "KEF"),
        (Tz::Asia__Dubai, "DXB AUH SHJ"),
        (Tz::Asia__Qatar, "DOH"),
        (Tz::Asia__Riyadh, "RUH JED"),
        (Tz::Asia__Bahrain, "BAH"),
        (Tz::Asia__Kuwait, "KWI"),
        (Tz::Asia__Jerusalem, "TLV"),
        (Tz::Asia__Amman, "AMM"),
        (Tz::Africa__Cairo, "CAI HRG SSH"),
        (Tz::Africa__Casablanca, "CMN RAK AGA"),
        (Tz::Africa__Tunis, "TUN DJE"),
        (Tz::Asia__Tbilisi, "TBS"),
        (Tz::Asia__Yerevan, "EVN"),
        (Tz::Asia__Baku, "GYD"),
        (Tz::Asia__Kolkata, "DEL BOM BLR MAA HYD CCU GOI"),
        (Tz::Asia__Bangkok, "BKK DMK HKT CNX USM"),
        (Tz::Asia__Singapore, "SIN"),
        (Tz::Asia__Kuala_Lumpur, "KUL PEN"),
        (Tz::Asia__Jakarta, "CGK"),
        (Tz::Asia__Makassar, "DPS"),
        (Tz::Asia__Manila, "MNL CEB"),
        (Tz::Asia__Ho_Chi_Minh, "SGN HAN DAD CXR PQC"),
        (Tz::Asia__Hong_Kong, "HKG"),
        (Tz::Asia__Macau, "MFM"),
        (Tz::Asia__Taipei, "TPE"),
        (Tz::Asia__Shanghai, "PEK PKX PVG SHA CAN SZX CTU CKG XIY HGH KMG"),
        (Tz::Asia__Seoul, "ICN GMP PUS"),
        (Tz::Asia__Tokyo, "NRT HND KIX ITM NGO CTS FUK OKA"),
        (Tz::Australia__Sydney, "SYD"),
        (Tz::Australia__Melbourne, "MEL"),
        (Tz::Australia__Brisbane, "BNE"),
        (Tz::Australia__Perth, "PER"),
        (Tz::Pacific__Auckland, "AKL"),
        (Tz::America__New_York, "JFK EWR LGA BOS IAD DCA PHL MIA ATL MCO FLL CLT DTW"),
        (Tz::America__Chicago, "ORD MDW DFW IAH MSP"),
        (Tz::America__Denver, "DEN"),
        (Tz::America__Phoenix, "PHX"),
        (Tz::America__Los_Angeles, "LAX SFO SEA SAN LAS PDX SJC"),
        (Tz::America__Toronto, "YYZ YOW YUL"),
        (Tz::America__Vancouver, "YVR"),
        (Tz::America__Mexico_City, "MEX"),
        (Tz::America__Cancun, "CUN"),
        (Tz::America__Sao_Paulo, "GRU GIG"),
        (Tz::America__Argentina__Buenos_Aires, "EZE"),
        (Tz::America__Bogota, "BOG"),
        (Tz::America__Lima, "LIM"),
        (Tz::Africa__Johannesburg, "JNB CPT"),
        (Tz::Africa__Nairobi, "NBO"),
        (Tz::Africa__Lagos, "LOS"),
        (Tz::Indian__Maldives, "MLE"),
        (Tz::Indian__Mauritius, "MRU"),
        (Tz::Asia__Colombo, "CMB"),
        (Tz::Asia__Kathmandu, "KTM"),
    ];
    groups.iter().flat_map(|&(tz, codes)| codes.split(' ').map(move |c| (c, tz))).collect()
});

#[cfg(test)]
mod tests {
    use super::*;

    // FlightTextTests.swift: Trip.com's text, as it arrives (with its invisible direction marks around "|").
    const TRIP: &str = "Buchungscode der Fluggesellschaft: 2NMAW8, 2NMBH6\n\n\
        Abflug: Hannover - Istanbul \u{202A}|\u{202C} 22. Januar 2027\n\n\
        * Alle Abflug-/Ankunftszeiten sind in Ortszeit angegeben.\n\n\
        10:40HAJ Flughafen Hannover-Langenhagen GmbH\n\n\
        Pegasus Airlines PC1034 \u{202A}|\u{202C} Economy \u{202A}|\u{202C} Airbus A321\n\n\
        15:45SAW Flughafen Istanbul-Sabiha Gökçen\n\n\
        Rückflug: Istanbul - Hannover \u{202A}|\u{202C} 28. Januar 2027\n\n\
        20:35SAW Flughafen Istanbul-Sabiha Gökçen\n\n\
        Pegasus Airlines PC1035 \u{202A}|\u{202C} Economy \u{202A}|\u{202C} Boeing 737-800\n\n\
        21:50HAJ Flughafen Hannover-Langenhagen GmbH\n\n\
        Da die Check-in-Fristen variieren, empfehlen wir dir, 3 Stunden vor Abflug am Flughafen zu sein.";
    const HERE: Tz = Tz::America__New_York;

    fn utc(s: &str) -> DateTime<Utc> {
        s.parse().unwrap()
    }

    #[test]
    fn reads_both_legs_in_the_airports_own_time() {
        let legs = in_text(TRIP, HERE);
        assert_eq!(legs.len(), 2);
        let out = &legs[0];
        assert_eq!(out.title, "PC1034 HAJ → SAW");
        // 10:40 in Hannover (UTC+1 in January) and 15:45 in Istanbul (UTC+3).
        assert_eq!(out.start, utc("2027-01-22T09:40:00Z"));
        assert_eq!(out.end, Some(utc("2027-01-22T12:45:00Z")));
        assert_eq!(out.location.as_deref(), Some("Flughafen Hannover-Langenhagen GmbH"));
        assert_eq!(out.confirmation.as_deref(), Some("2NMAW8, 2NMBH6"));
        let back = &legs[1];
        assert_eq!(back.title, "PC1035 SAW → HAJ");
        assert_eq!(back.start, utc("2027-01-28T17:35:00Z"));
        assert_eq!(back.end, Some(utc("2027-01-28T20:50:00Z")));
    }

    #[test]
    fn english_and_night_flights() {
        let text = "Departure: Berlin - Bangkok | 3 March 2027\n22:15BER Berlin Brandenburg\nThai Airways TG 921 | Economy\n14:30BKK Suvarnabhumi";
        let leg = &in_text(text, HERE)[0];
        assert_eq!(leg.title, "TG921 BER → BKK");
        assert_eq!(leg.start, utc("2027-03-03T21:15:00Z"));
        assert_eq!(leg.end, Some(utc("2027-03-04T07:30:00Z"))); // the next day, Bangkok time
    }

    #[test]
    fn ordinary_mail_has_no_flights() {
        assert!(in_text("Abflug ist um 10:40 Uhr, wir sehen uns am Gate. 15:45 SAW", HERE).is_empty());
        assert!(in_text("Our opening hours: 10:00 MON to 18:00 FRI", HERE).is_empty());
    }
}
