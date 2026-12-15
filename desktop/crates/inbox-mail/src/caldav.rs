//! Calendars over CalDAV (RFC 4791), found as RFC 6764 says: the server's principal, its calendar
//! home, the calendars in it; events in a span, created, changed and deleted with their ETags.
//!
//! Every call blocks on the network: run them off the UI thread (a thread, or
//! `tokio::task::spawn_blocking`).

mod ics;
#[cfg(test)]
mod tests;

use std::ops::Range;
use std::sync::{Arc, LazyLock};
use std::time::Duration;

use base64::Engine;
use chrono::{DateTime, Utc};
use chrono_tz::Tz;
use inbox_core::account::Account;
use roxmltree::{Document, Node};
use url::Url;

pub use ics::{escape, fold, unescape, unfold};

const DAV: &str = "DAV:";
const CALDAV: &str = "urn:ietf:params:xml:ns:caldav";
const APPLE: &str = "http://apple.com/ns/ical/";
const CALSERVER: &str = "http://calendarserver.org/ns/";

/// Where discovery starts for an account: the provider's CalDAV server, else the domain's
/// `/.well-known/caldav` (RFC 6764).
pub fn server(account: &Account) -> String {
    let domain = account.email.rsplit_once('@').map_or("", |d| d.1).to_lowercase();
    match account.provider_id.as_str() {
        "icloud" => "https://caldav.icloud.com".into(),
        "fastmail" => "https://caldav.fastmail.com/dav/".into(),
        "yahoo" => "https://caldav.calendar.yahoo.com".into(),
        _ if domain.starts_with("posteo.") => "https://posteo.de:8443".into(),
        _ if domain == "mailbox.org" => "https://dav.mailbox.org/caldav".into(),
        _ => format!("https://{domain}/.well-known/caldav"),
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    /// 401: the server refused the password (or token). Ask for it again.
    SignInRefused,
    /// 404: not there (deleted elsewhere, or a wrong address).
    NotFound,
    /// 412: changed elsewhere since it was read, or (creating) already there. Reload and try again.
    Conflict,
    /// Any other refusal, e.g. 403 writing to a read-only calendar.
    Status(u16),
    /// Nothing came back: offline, DNS, TLS, a timeout.
    Network(String),
    /// An answer that can't be used, or an address that isn't https.
    Invalid(String),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::SignInRefused => f.write_str("The calendar server refused the sign-in."),
            Error::NotFound => f.write_str("Not found on the calendar server."),
            Error::Conflict => f.write_str("Changed on the calendar server in the meantime."),
            Error::Status(s) => write!(f, "The calendar server answered {s}."),
            Error::Network(e) => write!(f, "Couldn't reach the calendar server: {e}"),
            Error::Invalid(e) => write!(f, "Unexpected answer from the calendar server: {e}"),
        }
    }
}

impl std::error::Error for Error {}

/// A calendar in the account.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Calendar {
    pub url: String,
    pub name: String,
    /// 0xRRGGBB, as `Account::PALETTE`.
    pub color: Option<u32>,
    /// No write privilege: show its events, offer no editing.
    pub read_only: bool,
    /// Changes when anything in it does (`getctag`, `sync-token`): unchanged means no refetch needed.
    pub ctag: Option<String>,
    pub sync_token: Option<String>,
}

/// One occurrence of an event (a repeating event comes once per occurrence in the span).
#[derive(Clone, Debug, PartialEq)]
pub struct Event {
    pub uid: String,
    /// The resource's address and version: what `update` and `delete` need.
    pub href: String,
    pub etag: String,
    pub title: String,
    pub start: DateTime<Utc>,
    /// All-day: midnight (in the reader's zone) of the day after.
    pub end: DateTime<Utc>,
    pub all_day: bool,
    pub location: Option<String>,
    pub notes: Option<String>,
    pub url: Option<String>,
    /// The organizer's address, without `mailto:`.
    pub organizer: Option<String>,
    /// Part of a series; `update` then changes the whole series' text, not its times.
    pub recurring: bool,
    /// The occurrence's original start, for a repeating event.
    pub recurrence_id: Option<DateTime<Utc>>,
    /// The resource as the server has it, so `update` keeps what Inbox doesn't edit.
    pub ics: Arc<str>,
}

/// What the person typed in the event editor. Empty strings leave a property out.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Draft {
    pub title: String,
    pub start: DateTime<Utc>,
    /// All-day: any time on the last day, or the day after; at least one day is written.
    pub end: DateTime<Utc>,
    pub all_day: bool,
    pub location: String,
    pub notes: String,
    pub url: String,
}

impl From<&Event> for Draft {
    fn from(e: &Event) -> Self {
        Draft {
            title: e.title.clone(),
            start: e.start,
            end: e.end,
            all_day: e.all_day,
            location: e.location.clone().unwrap_or_default(),
            notes: e.notes.clone().unwrap_or_default(),
            url: e.url.clone().unwrap_or_default(),
        }
    }
}

/// A created event: where it lives and its version (None when the server didn't say; refetch).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Written {
    pub uid: String,
    pub href: String,
    pub etag: Option<String>,
}

/// How requests sign in: an app password, or an OAuth access token.
#[derive(Clone)]
pub enum Auth {
    Basic { user: String, password: String },
    Bearer(String),
}

impl Auth {
    fn header(&self) -> String {
        match self {
            Auth::Basic { user, password } => {
                format!("Basic {}", base64::engine::general_purpose::STANDARD.encode(format!("{user}:{password}")))
            }
            Auth::Bearer(token) => format!("Bearer {token}"),
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct Response {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|h| h.0.eq_ignore_ascii_case(name)).map(|h| h.1.as_str())
    }
}

/// One HTTP exchange, redirects not followed: the server over HTTPS, or a script in tests.
pub trait Transport: Send + Sync {
    /// The answer, or why none came.
    fn send(&self, method: &str, url: &str, headers: &[(&str, String)], body: &[u8]) -> Result<Response, String>;
}

/// The real thing: ureq over rustls with ring, as the OAuth token endpoint.
pub struct Http;

impl Transport for Http {
    fn send(&self, method: &str, url: &str, headers: &[(&str, String)], body: &[u8]) -> Result<Response, String> {
        static AGENT: LazyLock<ureq::Agent> = LazyLock::new(|| {
            ureq::Agent::config_builder()
                .tls_config(crate::oauth::tls())
                .http_status_as_error(false)
                .allow_non_standard_methods(true) // PROPFIND, REPORT
                .max_redirects(0) // followed by the client, which decides where the password goes
                .timeout_global(Some(Duration::from_secs(60)))
                .build()
                .into()
        });
        let mut request = ureq::http::Request::builder().method(method).uri(url);
        for (name, value) in headers {
            request = request.header(*name, value.as_str());
        }
        let request = request.body(body.to_vec()).map_err(|e| e.to_string())?;
        let mut response = AGENT.run(request).map_err(|e| e.to_string())?;
        let headers = response
            .headers()
            .iter()
            .map(|(k, v)| (k.as_str().to_string(), String::from_utf8_lossy(v.as_bytes()).into_owned()))
            .collect();
        let body = response.body_mut().read_to_vec().map_err(|e| e.to_string())?;
        Ok(Response { status: response.status().as_u16(), headers, body })
    }
}

pub struct Client<T: Transport = Http> {
    pub transport: T,
    auth: Auth,
}

impl Client<Http> {
    pub fn new(auth: Auth) -> Self {
        Client { transport: Http, auth }
    }
}

impl<T: Transport> Client<T> {
    pub fn with(transport: T, auth: Auth) -> Self {
        Client { transport, auth }
    }

    /// The account's calendars that hold events, from its server (see `server`). A server address
    /// that doesn't answer for the principal is tried again at its `/.well-known/caldav`.
    pub fn discover(&self, server: &str) -> Result<Vec<Calendar>, Error> {
        let principal = match self.principal(server) {
            Ok(p) => p,
            Err(Error::SignInRefused) => return Err(Error::SignInRefused),
            Err(e) => match Url::parse(server).ok().and_then(|u| u.join("/.well-known/caldav").ok()) {
                Some(known) if known.as_str() != server => self.principal(known.as_str())?,
                _ => return Err(e),
            },
        };
        let home = self.href_prop(&principal, CALDAV, "calendar-home-set")?;
        self.calendars(&home)
    }

    /// The signed-in user's principal (`current-user-principal`).
    pub fn principal(&self, server: &str) -> Result<String, Error> {
        self.href_prop(server, DAV, "current-user-principal")
    }

    /// The calendars in a calendar home.
    pub fn calendars(&self, home: &str) -> Result<Vec<Calendar>, Error> {
        let props = "<d:resourcetype/><d:displayname/><a:calendar-color/><c:supported-calendar-component-set/>\
                     <d:current-user-privilege-set/><cs:getctag/><d:sync-token/>";
        let (at, body) = self.propfind(home, "1", props)?;
        let doc = parse(&body)?;
        let mut out = vec![];
        for (href, props) in responses(&doc) {
            if !prop(&props, DAV, "resourcetype").is_some_and(|t| child(t, CALDAV, "calendar").is_some()) {
                continue;
            }
            // Absent means it takes every kind; present, it must list VEVENT (not only tasks).
            if prop(&props, CALDAV, "supported-calendar-component-set")
                .is_some_and(|set| !set.children().any(|c| is(c, CALDAV, "comp") && c.attribute("name") == Some("VEVENT")))
            {
                continue;
            }
            let url = join(&at, &href)?;
            let name = text(&props, DAV, "displayname")
                .unwrap_or_else(|| url.trim_end_matches('/').rsplit('/').next().unwrap_or_default().to_string());
            out.push(Calendar {
                name,
                color: text(&props, APPLE, "calendar-color").and_then(|c| {
                    let hex = c.trim().trim_start_matches('#');
                    hex.get(..6).and_then(|h| u32::from_str_radix(h, 16).ok())
                }),
                read_only: prop(&props, DAV, "current-user-privilege-set").is_some_and(|set| {
                    !set.descendants().any(|n| {
                        n.is_element() && n.tag_name().namespace() == Some(DAV) && matches!(n.tag_name().name(), "write" | "write-content" | "all")
                    })
                }),
                ctag: text(&props, CALSERVER, "getctag"),
                sync_token: text(&props, DAV, "sync-token"),
                url,
            });
        }
        Ok(out)
    }

    /// The events in `calendar` that overlap `range`, repeating ones expanded here; floating and
    /// all-day times are read in `local` (`inbox_core::dates::local_zone()`).
    pub fn events(&self, calendar: &str, range: Range<DateTime<Utc>>, local: Tz) -> Result<Vec<Event>, Error> {
        let stamp = |t: DateTime<Utc>| t.format("%Y%m%dT%H%M%SZ");
        let body = format!(
            r#"<?xml version="1.0" encoding="utf-8"?><c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><d:getetag/><c:calendar-data/></d:prop><c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"><c:time-range start="{}" end="{}"/></c:comp-filter></c:comp-filter></c:filter></c:calendar-query>"#,
            stamp(range.start),
            stamp(range.end)
        );
        let (at, response) = self.request("REPORT", calendar, &[("Depth", "1".into()), xml()], body.as_bytes())?;
        let body = String::from_utf8_lossy(&response.body).into_owned();
        let doc = parse(&body)?;
        let mut out = vec![];
        for (href, props) in responses(&doc) {
            let Some(data) = text(&props, CALDAV, "calendar-data") else { continue };
            let etag = text(&props, DAV, "getetag").unwrap_or_default();
            out.extend(ics::occurrences(&data, &join(&at, &href)?, &etag, &range, local));
        }
        out.sort_by_key(|e| e.start);
        Ok(out)
    }

    /// A new event in `calendar`, at `<calendar>/<uid>.ics`; never over an existing one.
    pub fn create(&self, calendar: &str, draft: &Draft, local: Tz, now: DateTime<Utc>) -> Result<Written, Error> {
        let uid = format!("{:032x}", rand::random::<u128>());
        let href = format!("{}/{uid}.ics", calendar.trim_end_matches('/'));
        let body = ics::new_event(&uid, draft, local, now);
        let (href, response) = self.request("PUT", &href, &[calendar_type(), ("If-None-Match", "*".into())], body.as_bytes())?;
        Ok(Written { uid, href, etag: response.header("ETag").map(String::from) })
    }

    /// The event changed to the draft, if nobody changed it since `event.etag`. The new ETag, when
    /// the server gives one. A repeating event: the series' text changes, its times stay.
    pub fn update(&self, event: &Event, draft: &Draft, local: Tz, now: DateTime<Utc>) -> Result<Option<String>, Error> {
        let body = ics::patch(&event.ics, draft, local, now);
        let headers = [calendar_type(), ("If-Match", event.etag.clone())];
        let (_, response) = self.request("PUT", &event.href, &headers, body.as_bytes())?;
        Ok(response.header("ETag").map(String::from))
    }

    /// The event (the whole series, for a repeating one), if nobody changed it since `etag`.
    pub fn delete(&self, href: &str, etag: &str) -> Result<(), Error> {
        self.request("DELETE", href, &[("If-Match", etag.into())], b"").map(|_| ())
    }

    fn propfind(&self, url: &str, depth: &str, props: &str) -> Result<(String, String), Error> {
        let body = format!(
            r#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:a="http://apple.com/ns/ical/"><d:prop>{props}</d:prop></d:propfind>"#
        );
        let (at, response) = self.request("PROPFIND", url, &[("Depth", depth.into()), xml()], body.as_bytes())?;
        Ok((at, String::from_utf8_lossy(&response.body).into_owned()))
    }

    /// The address in an href-valued property of `url` itself.
    fn href_prop(&self, url: &str, ns: &str, name: &str) -> Result<String, Error> {
        let (at, body) = self.propfind(url, "0", &format!("<{}:{name}/>", if ns == DAV { "d" } else { "c" }))?;
        let doc = parse(&body)?;
        let href = responses(&doc)
            .iter()
            .find_map(|(_, props)| prop(props, ns, name).and_then(|p| child(p, DAV, "href")).and_then(|h| h.text()).map(str::trim).map(String::from))
            .ok_or_else(|| Error::Invalid(format!("no {name}")))?;
        join(&at, &href)
    }

    /// The answer and the address it finally came from. Redirects are followed with the same
    /// method; the password goes only to the host first asked, and never over plain http.
    fn request(&self, method: &str, url: &str, headers: &[(&str, String)], body: &[u8]) -> Result<(String, Response), Error> {
        let mut url = Url::parse(url).map_err(|e| Error::Invalid(e.to_string()))?;
        let first = (url.host_str().map(String::from), url.port_or_known_default());
        let mut signed = true;
        for _ in 0..5 {
            if url.scheme() != "https" {
                return Err(Error::Invalid(format!("{} isn't https", url.host_str().unwrap_or_default())));
            }
            signed &= (url.host_str().map(String::from), url.port_or_known_default()) == first;
            let mut all = headers.to_vec();
            if signed {
                all.push(("Authorization", self.auth.header()));
            }
            let response = self.transport.send(method, url.as_str(), &all, body).map_err(Error::Network)?;
            if matches!(response.status, 301 | 302 | 303 | 307 | 308)
                && let Some(location) = response.header("Location")
            {
                url = url.join(location).map_err(|e| Error::Invalid(e.to_string()))?;
                continue;
            }
            return match response.status {
                200..=299 => Ok((url.to_string(), response)),
                401 => Err(Error::SignInRefused),
                404 => Err(Error::NotFound),
                412 => Err(Error::Conflict),
                s => Err(Error::Status(s)),
            };
        }
        Err(Error::Invalid("too many redirects".into()))
    }
}

fn xml() -> (&'static str, String) {
    ("Content-Type", "application/xml; charset=utf-8".into())
}

fn calendar_type() -> (&'static str, String) {
    ("Content-Type", "text/calendar; charset=utf-8".into())
}

fn join(base: &str, href: &str) -> Result<String, Error> {
    Url::parse(base).and_then(|b| b.join(href)).map(String::from).map_err(|e| Error::Invalid(e.to_string()))
}

// Multistatus (RFC 4918 §13), read by namespace whatever the prefixes.

fn parse(body: &str) -> Result<Document<'_>, Error> {
    Document::parse(body).map_err(|e| Error::Invalid(e.to_string()))
}

fn is(n: Node, ns: &str, name: &str) -> bool {
    n.is_element() && n.tag_name().name() == name && n.tag_name().namespace() == Some(ns)
}

fn child<'a, 'i>(n: Node<'a, 'i>, ns: &str, name: &str) -> Option<Node<'a, 'i>> {
    n.children().find(|c| is(*c, ns, name))
}

/// Each response's href and its properties that came back 200.
fn responses<'a, 'i>(doc: &'a Document<'i>) -> Vec<(String, Vec<Node<'a, 'i>>)> {
    doc.descendants()
        .filter(|n| is(*n, DAV, "response"))
        .filter_map(|r| {
            let href = child(r, DAV, "href")?.text()?.trim().to_string();
            let props = r
                .children()
                .filter(|n| is(*n, DAV, "propstat"))
                .filter(|ps| child(*ps, DAV, "status").and_then(|s| s.text()).is_none_or(|s| s.contains(" 200")))
                .filter_map(|ps| child(ps, DAV, "prop"))
                .collect();
            Some((href, props))
        })
        .collect()
}

fn prop<'a, 'i>(props: &[Node<'a, 'i>], ns: &str, name: &str) -> Option<Node<'a, 'i>> {
    props.iter().find_map(|p| child(*p, ns, name))
}

/// A property's text (CDATA included), None when empty.
fn text(props: &[Node], ns: &str, name: &str) -> Option<String> {
    let n = prop(props, ns, name)?;
    let s: String = n.descendants().filter(|d| d.is_text()).filter_map(|d| d.text()).collect();
    (!s.trim().is_empty()).then(|| s.trim().to_string())
}
