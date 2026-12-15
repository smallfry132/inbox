//! The ways a mailing list says how to leave it (RFC 2369, RFC 8058). Port of Unsubscribe (Safety.swift).

use super::auth::headers;
use crate::reading::links::Mailto;
use serde::{Deserialize, Serialize};

/// The links as the list wrote them. JSON field names match the Swift app's.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Unsubscribe {
    /// RFC 8058: a POST to this address unsubscribes, no page to visit.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub one_click: Option<String>,
    /// A page to open in the browser.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub web: Option<String>,
    /// A mail to send.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mail: Option<String>,
}

impl Unsubscribe {
    pub fn is_empty(&self) -> bool {
        self.one_click.is_none() && self.web.is_none() && self.mail.is_none()
    }

    pub fn parse(raw: &[u8]) -> Option<Unsubscribe> {
        let header = headers(raw, "list-unsubscribe").into_iter().next()?;
        let post = headers(raw, "list-unsubscribe-post")
            .first()
            .is_some_and(|p| p.replace(' ', "").to_lowercase() == "list-unsubscribe=one-click");
        let mut out = Unsubscribe::default();
        // "<https://…>, <mailto:…>": each address in angle brackets.
        for piece in header.split('<').skip(1) {
            let Some(end) = piece.find('>') else { continue };
            let url = piece[..end].trim_matches([' ', '\t']);
            match scheme(url).as_deref() {
                Some("https") => {
                    if post && out.one_click.is_none() {
                        out.one_click = Some(url.to_string());
                    } else if out.web.is_none() {
                        out.web = Some(url.to_string());
                    }
                }
                Some("mailto") if out.mail.is_none() && Mailto::parse(url).is_some_and(|m| !m.to.is_empty()) => {
                    out.mail = Some(url.to_string());
                }
                _ => {} // http: and anything else: not sent anywhere
            }
        }
        (!out.is_empty()).then_some(out)
    }
}

/// The URL's scheme, lowercased, when it has a valid one (RFC 3986: a letter, then letters, digits, "+-.").
fn scheme(url: &str) -> Option<String> {
    let (s, _) = url.split_once(':')?;
    let valid = s.starts_with(|c: char| c.is_ascii_alphabetic()) && s.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c));
    valid.then(|| s.to_ascii_lowercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    // SafetyTests.swift: UnsubscribeTests

    fn raw(headers: &str) -> Vec<u8> {
        format!("{headers}\r\n\r\nbody").into_bytes()
    }

    #[test]
    fn one_click_web_and_mail() {
        let u = Unsubscribe::parse(&raw("From: news@shop.example\r\n\
                                         List-Unsubscribe: <mailto:leave@shop.example?subject=unsubscribe>,\r\n \
                                         <https://shop.example/u/123>\r\n\
                                         List-Unsubscribe-Post: List-Unsubscribe=One-Click"))
        .expect("links");
        assert_eq!(u.one_click.as_deref(), Some("https://shop.example/u/123"));
        assert_eq!(u.mail.as_deref(), Some("mailto:leave@shop.example?subject=unsubscribe"));
        assert_eq!(u.web, None);
    }

    #[test]
    fn without_post_is_a_page_and_http_is_ignored() {
        let u = Unsubscribe::parse(&raw("List-Unsubscribe: <https://shop.example/u>, <http://shop.example/plain>")).expect("links");
        // Swift checks `web?.host == "shop.example"`: the whole URL here.
        assert!(u.one_click.is_none() && u.web.as_deref() == Some("https://shop.example/u") && u.mail.is_none());
        assert_eq!(Unsubscribe::parse(&raw("Subject: hi")), None);
        assert_eq!(Unsubscribe::parse(&raw("List-Unsubscribe: <http://only.example/plain>")), None);
    }
}
