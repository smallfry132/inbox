//! The video-call link in an invitation, for a Join button.

use std::sync::LazyLock;

use fancy_regex::Regex;

use crate::mime::re;

const SERVICES: &[(&str, &str)] = &[
    ("zoom.us", "Zoom"),
    ("meet.google.com", "Google Meet"),
    ("teams.microsoft.com", "Microsoft Teams"),
    ("teams.live.com", "Microsoft Teams"),
    ("webex.com", "Webex"),
    ("whereby.com", "Whereby"),
    ("facetime.apple.com", "FaceTime"),
    ("meet.jit.si", "Jitsi Meet"),
    ("gotomeeting.com", "GoTo Meeting"),
    ("telemost.yandex.ru", "Yandex Telemost"),
];

fn on(host: &str, domain: &str) -> bool {
    host == domain || host.strip_suffix(domain).is_some_and(|h| h.ends_with('.'))
}

/// "Zoom", "Google Meet"…: for the button's help; else the link's host.
pub fn service(url: &str) -> String {
    let host = host(url).unwrap_or_default();
    SERVICES.iter().find(|(d, _)| on(&host, d)).map_or(host, |(_, name)| name.to_string())
}

/// The first https call link in these texts, in order.
pub fn find(texts: &[Option<&str>]) -> Option<String> {
    // shortcut: a plain pattern where the Mac uses NSDataDetector; links without "https://" never count there either.
    static LINK: LazyLock<Regex> = LazyLock::new(|| re(r#"(?i)\bhttps://[^\s<>"'`{}|\\^\[\]]+"#));
    texts.iter().flatten().flat_map(|text| LINK.find_iter(text).flatten()).find_map(|m| {
        let url = m.as_str().trim_end_matches(['.', ',', ';', ':', '!', '?', ')']);
        let host = host(url)?;
        SERVICES.iter().any(|(d, _)| on(&host, d)).then(|| url.to_string())
    })
}

/// "https://user@Us02Web.zoom.us:443/j/1" → "us02web.zoom.us". None without "scheme://" or a host.
pub(crate) fn host(url: &str) -> Option<String> {
    let (_, rest) = url.split_once("://")?;
    let authority = &rest[..rest.find(['/', '?', '#']).unwrap_or(rest.len())];
    let authority = authority.rsplit_once('@').map_or(authority, |(_, h)| h);
    let host = if authority.starts_with('[') {
        &authority[..authority.find(']').map_or(authority.len(), |i| i + 1)]
    } else {
        authority.split(':').next().unwrap_or("")
    };
    (!host.is_empty()).then(|| host.to_lowercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    // MeetingLinkTests.swift
    #[test]
    fn finds_the_call_not_other_links() {
        let notes = "Agenda: https://example.com/doc\nJoin: https://us02web.zoom.us/j/123456?pwd=abc";
        assert_eq!(find(&[None, Some(notes)]).and_then(|u| host(&u)).as_deref(), Some("us02web.zoom.us"));
        assert_eq!(find(&[Some("https://meet.google.com/abc-defg-hij")]).and_then(|u| host(&u)).as_deref(), Some("meet.google.com"));
        assert_eq!(service("https://us02web.zoom.us/j/1"), "Zoom");
        assert_eq!(service("https://teams.microsoft.com/l/x"), "Microsoft Teams");
    }

    #[test]
    fn ignores_lookalikes_and_plain_http() {
        assert_eq!(find(&[Some("https://zoom.us.evil.example/j/1")]), None);
        assert_eq!(find(&[Some("https://notzoom.us/j/1")]), None);
        assert_eq!(find(&[Some("http://zoom.us/j/1")]), None);
    }
}
