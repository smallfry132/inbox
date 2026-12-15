//! Known data leaks an address appears in, from XposedOrNot (free, open, no account): asked only
//! when the person checks an address, and only that address is sent. The request is the caller's;
//! here are its address and the reading of its answer.

use serde::Deserialize;
use serde::de::IgnoredAny;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Breach {
    pub name: String,
    pub domain: String,
    pub year: String,
    pub records: i64,
    /// What leaked: "Email addresses", "Passwords", "Phone numbers"…
    pub exposed: Vec<String>,
    pub details: String,
}

impl Breach {
    pub fn id(&self) -> &str {
        &self.name
    }

    pub fn passwords(&self) -> bool {
        self.exposed.iter().any(|e| e.to_lowercase().contains("password"))
    }
}

/// The API's answer: deserialize the body into this (`serde_json::from_slice`, which fails on a
/// non-JSON page as the Mac's parse throws), then take its `breaches()`.
#[derive(Debug, Default, Deserialize)]
pub struct Answer {
    #[serde(rename = "ExposedBreaches", default)]
    exposed: Option<Loose<Exposed>>,
}

#[derive(Debug, Deserialize)]
struct Exposed {
    #[serde(default)]
    breaches_details: Option<Loose<Vec<Loose<Raw>>>>,
}

#[derive(Debug, Deserialize)]
struct Raw {
    breach: Option<Value>,
    domain: Option<Value>,
    xposed_date: Option<Value>,
    xposed_records: Option<Value>,
    xposed_data: Option<Value>,
    details: Option<Value>,
}

/// As the Mac reads it: a value of another shape counts as missing, never fails the whole answer.
#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum Loose<T> {
    Is(T),
    Other(IgnoredAny),
}

#[derive(Debug, Deserialize)]
#[serde(untagged)]
enum Value {
    Int(i64),
    Text(String),
    Other(IgnoredAny),
}

impl Value {
    fn text(v: &Option<Value>) -> Option<String> {
        match v {
            Some(Value::Text(s)) => Some(s.clone()),
            _ => None,
        }
    }

    fn int(v: &Option<Value>) -> Option<i64> {
        match v {
            Some(Value::Int(n)) => Some(*n),
            _ => None,
        }
    }
}

impl Answer {
    /// The breaches in the answer, newest first; none when the address isn't in any.
    pub fn breaches(self) -> Vec<Breach> {
        let Some(Loose::Is(Exposed { breaches_details: Some(Loose::Is(list)) })) = self.exposed else { return Vec::new() };
        let mut out: Vec<Breach> = list
            .into_iter()
            .map(|b| match b {
                Loose::Is(b) => b,
                Loose::Other(_) => Raw { breach: None, domain: None, xposed_date: None, xposed_records: None, xposed_data: None, details: None },
            })
            .map(|b| Breach {
                name: Value::text(&b.breach).unwrap_or_else(|| "?".into()),
                domain: Value::text(&b.domain).unwrap_or_default(),
                year: Value::text(&b.xposed_date).or_else(|| Value::int(&b.xposed_date).map(|n| n.to_string())).unwrap_or_default(),
                records: Value::int(&b.xposed_records).unwrap_or(0),
                exposed: Value::text(&b.xposed_data)
                    .unwrap_or_default()
                    .split(';')
                    .filter(|s| !s.is_empty())
                    .map(|s| s.trim_matches([' ', '\t']).to_string())
                    .collect(),
                details: Value::text(&b.details).unwrap_or_default(),
            })
            .collect();
        out.sort_by(|a, b| b.year.cmp(&a.year));
        out
    }
}

/// The address to ask, with only the (trimmed, lowercased) address in it.
pub fn url(email: &str) -> String {
    let email = email.trim_matches([' ', '\t']).to_lowercase();
    let encoded: String = email
        .bytes()
        .map(|b| if b.is_ascii_alphanumeric() || b"-._~@".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") })
        .collect();
    format!("https://api.xposedornot.com/v1/breach-analytics?email={encoded}")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(json: &str) -> serde_json::Result<Vec<Breach>> {
        serde_json::from_str::<Answer>(json).map(Answer::breaches)
    }

    // BreachesTests.swift
    #[test]
    fn reads_breaches_newest_first() {
        let json = r#"
        {"BreachMetrics":{},"ExposedBreaches":{"breaches_details":[
          {"breach":"Adobe","domain":"adobe.com","xposed_date":"2013","xposed_records":152445165,"xposed_data":"Email addresses;Password hints;Passwords;Usernames","details":"In 2013…"},
          {"breach":"Neogen","domain":"neogen.com","xposed_date":"2026","xposed_records":445899,"xposed_data":"Email addresses;Names;Phone numbers","details":"In 2026…"}]}}
        "#;
        let found = parse(json).unwrap();
        assert_eq!(found.iter().map(|b| b.name.as_str()).collect::<Vec<_>>(), ["Neogen", "Adobe"]);
        assert!(found[1].passwords() && !found[0].passwords());
        assert_eq!(found[0].exposed, ["Email addresses", "Names", "Phone numbers"]);
        assert_eq!(found[1].records, 152_445_165);
    }

    #[test]
    fn no_breaches_is_empty_not_an_error() {
        let json = r#"{"BreachMetrics":null,"BreachesSummary":{"site":""},"ExposedBreaches":null,"ExposedPastes":null}"#;
        assert!(parse(json).unwrap().is_empty());
        assert!(parse("<html>").is_err());
        // Beyond the Swift tests: a year written as a number.
        let year = parse(r#"{"ExposedBreaches":{"breaches_details":[{"breach":"X","xposed_date":2020}]}}"#).unwrap();
        assert_eq!(year[0].year, "2020");
    }

    #[test]
    fn only_the_address_is_sent() {
        let url = url(" Me+Shop@Example.com ");
        assert!(url.starts_with("https://api.xposedornot.com/"));
        assert!(url.ends_with("?email=me%2Bshop@example.com"));
    }
}
