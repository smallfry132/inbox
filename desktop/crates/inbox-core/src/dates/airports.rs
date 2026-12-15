//! Cities by their airports, for picking a time zone by the place people actually say: "HAM",
//! "Hamburg", "SGN", "Saigon" is Ho Chi Minh City. The list (IATA, city, country, zone) ships with
//! the app (iOS/Airports.tsv, from github.com/mwgg/Airports, MIT). Port of Airports.swift.

use std::collections::HashSet;

use super::fold;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Airport {
    pub code: String,
    pub city: String,
    pub country: String,
    pub zone: String,
}

impl Airport {
    pub fn new(code: &str, city: &str, country: &str, zone: &str) -> Self {
        Airport { code: code.into(), city: city.into(), country: country.into(), zone: zone.into() }
    }

    /// "HAM\tHamburg\tDE\tEurope/Berlin" per line; # starts a comment.
    pub fn parse(text: &str) -> Vec<Airport> {
        text.split('\n')
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .filter_map(|line| match line.split('\t').collect::<Vec<_>>()[..] {
                [code, city, country, zone] => Some(Airport::new(code, city, country, zone)),
                _ => None,
            })
            .collect()
    }

    /// The code itself first ("ham"), then cities starting with the words, then cities holding
    /// them; one row per city and zone, the city's own airport code kept.
    pub fn search<'a>(query: &str, airports: &'a [Airport], limit: usize) -> Vec<&'a Airport> {
        let q = fold(query.trim_matches([' ', '\t']));
        if q.chars().count() < 2 {
            return vec![];
        }
        let by_code = airports.iter().filter(|a| q.chars().count() == 3 && fold(&a.code) == q);
        let starts = airports.iter().filter(|a| fold(&a.city).starts_with(&q));
        let holds = airports.iter().filter(|a| !fold(&a.city).starts_with(&q) && fold(&a.city).contains(&q));
        let mut seen = HashSet::new();
        by_code.chain(starts).chain(holds).filter(|a| seen.insert(fold(&a.city) + "|" + &a.zone)).take(limit).collect()
    }

    /// A city's code, short enough for clocks side by side: its city code, else its only airport's; None when unclear.
    pub fn code(city: &str, zone: &str, airports: &[Airport]) -> Option<String> {
        let key = format!("{city}|{zone}");
        if let Some((_, m)) = METRO.iter().find(|(k, _)| *k == key) {
            return Some(m.to_string());
        }
        let hits: Vec<&Airport> = airports.iter().filter(|a| a.zone == zone && fold(&a.city) == fold(city)).collect();
        if let [one] = hits[..] {
            return Some(one.code.clone());
        }
        // Hamburg: HAM over the factory field XFW, the code that starts as the city does.
        let first = fold(city).to_uppercase().chars().next();
        match hits.iter().filter(|a| a.code.chars().next() == first).collect::<Vec<_>>()[..] {
            [one] => Some(one.code.clone()),
            _ => None,
        }
    }
}

/// Cities with several airports go by their IATA city code; keyed "city|zone".
const METRO: &[(&str, &str)] = &[
    ("London|Europe/London", "LON"),
    ("New York|America/New_York", "NYC"),
    ("Paris|Europe/Paris", "PAR"),
    ("Tokyo|Asia/Tokyo", "TYO"),
    ("Berlin|Europe/Berlin", "BER"),
    ("Milan|Europe/Rome", "MIL"),
    ("Rome|Europe/Rome", "ROM"),
    ("Moscow|Europe/Moscow", "MOW"),
    ("Chicago|America/Chicago", "CHI"),
    ("Washington|America/New_York", "WAS"),
    ("Sao Paulo|America/Sao_Paulo", "SAO"),
    ("Rio de Janeiro|America/Sao_Paulo", "RIO"),
    ("Buenos Aires|America/Argentina/Buenos_Aires", "BUE"),
    ("Osaka|Asia/Tokyo", "OSA"),
    ("Seoul|Asia/Seoul", "SEL"),
    ("Beijing|Asia/Shanghai", "BJS"),
    ("Shanghai|Asia/Shanghai", "SHA"),
    ("Stockholm|Europe/Stockholm", "STO"),
    ("Toronto|America/Toronto", "YTO"),
    ("Montreal|America/Toronto", "YMQ"),
    ("Jakarta|Asia/Jakarta", "JKT"),
    ("Istanbul|Europe/Istanbul", "IST"),
    ("Bangkok|Asia/Bangkok", "BKK"),
    ("Dubai|Asia/Dubai", "DXB"),
    ("Ho Chi Minh|Asia/Ho_Chi_Minh", "SGN"),
    ("Ho Chi Minh City|Asia/Ho_Chi_Minh", "SGN"),
    ("Los Angeles|America/Los_Angeles", "LAX"),
    ("Sydney|Australia/Sydney", "SYD"),
    ("Singapore|Asia/Singapore", "SIN"),
    ("Hong Kong|Asia/Hong_Kong", "HKG"),
];

#[cfg(test)]
mod tests {
    use super::*;

    // AirportsTests.swift
    fn list() -> Vec<Airport> {
        Airport::parse(
            "# IATA\tcity\tcountry\ttime zone\nHAM\tHamburg\tDE\tEurope/Berlin\nXFW\tHamburg\tDE\tEurope/Berlin\n\
             SGN\tHo Chi Minh City\tVN\tAsia/Ho_Chi_Minh\nBER\tBerlin\tDE\tEurope/Berlin\nBKK\tBangkok\tTH\tAsia/Bangkok\n\
             MUC\tMünchen\tDE\tEurope/Berlin\nbroken line",
        )
    }
    fn search(q: &str) -> Vec<Airport> {
        Airport::search(q, &list(), 30).into_iter().cloned().collect()
    }
    fn codes(q: &str) -> Vec<String> {
        search(q).into_iter().map(|a| a.code).collect()
    }

    #[test]
    fn parses_the_list() {
        assert_eq!(list().len(), 6);
        assert_eq!(list()[0], Airport::new("HAM", "Hamburg", "DE", "Europe/Berlin"));
    }

    #[test]
    fn finds_by_code_and_city() {
        assert_eq!(search("sgn")[0].city, "Ho Chi Minh City");
        assert_eq!(search("ham")[0].code, "HAM");
        assert_eq!(codes("ho chi"), ["SGN"]);
        assert_eq!(codes("munchen"), ["MUC"]);
    }

    #[test]
    fn one_row_per_city() {
        assert_eq!(search("Hamburg").len(), 1);
    }

    #[test]
    fn short_codes_for_clocks_side_by_side() {
        let list = list();
        assert_eq!(Airport::code("Hamburg", "Europe/Berlin", &list).as_deref(), Some("HAM"));
        assert_eq!(Airport::code("Bangkok", "Asia/Bangkok", &list).as_deref(), Some("BKK"));
        assert_eq!(Airport::code("London", "Europe/London", &list).as_deref(), Some("LON"));
        assert_eq!(Airport::code("Ho Chi Minh", "Asia/Ho_Chi_Minh", &list).as_deref(), Some("SGN"));
        assert_eq!(Airport::code("Hamburg", "America/New_York", &list), None);
        assert_eq!(Airport::code("Nowhere", "Europe/Berlin", &list), None);
    }

    #[test]
    fn too_short_finds_nothing() {
        assert!(search("h").is_empty());
    }
}
