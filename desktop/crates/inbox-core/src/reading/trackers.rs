//! What a mail's HTML would tell its sender, taken out before it's shown (port of Trackers.swift).

use std::sync::LazyLock;

use fancy_regex::Regex;

use super::re;

/// Open-tracking hosts of mailing services: an image from them reports the open and shows nothing.
// Only hosts that serve beacons, not the services' image hosts (sendgrid.net, mjt.lu, exct.net, hubspotemail.net
// carry real pictures too: their open paths are caught below instead).
const HOSTS: &[&str] = &[
    "list-manage.com", "mandrillapp.com", "ct.sendgrid.net", "sparkpostmail.com",
    "track.customer.io", "trk.klaviyomail.com", "awstrack.me", "pstmrk.it", "eotrx.substackcdn.com",
    "track.hubspot.com", "sidekickopen", "mailtrack.io", "track.mixmax.com", "t.yesware.com",
    "r.superhuman.com", "mailfoogae.appspot.com", "getnotify.com", "bananatag.com", "cirrusinsight.com",
    "emltrk.com", "mailstat.us", "pixel.app.returnpath.net", "openedby.com", "sendibt", "mixpanel.com/track",
];

/// Paths that are an open beacon whoever serves them.
static PATHS: LazyLock<Regex> = LazyLock::new(|| re(
    r"(?i)/(track/open|open\.php|open\.aspx|wf/open|e/o/|oo/[a-z0-9]|tracking/open|beacon(\.gif)?(\?|$)|pixel\.(gif|png)|pixel(\?|$)|o\.gif|imp\.gif)",
));
static IMG: LazyLock<Regex> = LazyLock::new(|| re(r"(?is)<img\b[^>]*>"));
static TINY: LazyLock<Regex> = LazyLock::new(|| re(
    r#"(?i)(?<![-\w])(width|height)\s*=\s*["']?\s*[0-2](px)?\s*["']?(\s|/|>|$)|(?<![-\w])(width|height|max-width|max-height)\s*:\s*[0-2](px)?\s*(;|"|'|!|$)|(?<![-\w])display\s*:\s*none|(?<![-\w])visibility\s*:\s*hidden|(?<![-\w])opacity\s*:\s*0(\.0+)?\s*(;|"|'|$)"#,
));
static SRC: LazyLock<Regex> = LazyLock::new(|| re(r#"(?i)\bsrc\s*=\s*["']?\s*([^"'\s>]+)"#));
/// Hints that make the browser look up or contact a host before anything is shown.
static PREFETCH: LazyLock<Regex> = LazyLock::new(|| re(
    r#"(?is)<link\b[^>]*\brel\s*=\s*["']?\s*(dns-prefetch|preconnect|prefetch|preload|prerender|modulepreload)\b[^>]*>"#,
));

/// The images that only report the open: 1×1 or hidden ones, and those from open-tracking hosts and paths.
/// The rest stays. Returns the cleaned HTML and how many were taken out.
pub fn remove(html: &str) -> (String, usize) {
    let mut out = String::with_capacity(html.len());
    let mut last = 0;
    let mut removed = 0;
    for m in IMG.find_iter(html).flatten() {
        if !is_tracker(m.as_str()) {
            continue;
        }
        out.push_str(&html[last..m.start()]);
        last = m.end();
        removed += 1;
    }
    out.push_str(&html[last..]);
    (out, removed)
}

fn is_tracker(tag: &str) -> bool {
    if TINY.is_match(tag).unwrap_or(false) {
        return true;
    }
    let Ok(Some(c)) = SRC.captures(tag) else { return false };
    let url = c[1].to_lowercase();
    // Pictures inside the mail itself are never a beacon.
    if url.starts_with("cid:") || url.starts_with("data:") {
        return false;
    }
    HOSTS.iter().any(|h| url.contains(h)) || PATHS.is_match(&url).unwrap_or(false)
}

/// `<link rel=dns-prefetch|preconnect|…>` out: they'd look up a host (often a unique one per reader) even with images off.
pub fn without_prefetch(html: &str) -> String {
    PREFETCH.replace_all(html, "").into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::reading::mail_html;

    #[test]
    fn pixels_and_beacons_go_pictures_stay() {
        let html = r#"<img src="https://cdn.shop.example/hero.jpg" width="600" height="300" style="border-width:0;line-height:1">
<img src="https://shop.example/logo.png" style="display:block;max-width:100%">
<img src="https://u123.ct.sendgrid.net/wf/open?upn=abc" alt="">
<img src="https://news.example/o.gif?u=42" width="1" height="1">
<img src="https://example.list-manage.com/track/open.php?u=1&id=2" />
<img src="https://mail.example/i/abc" style="width:1px;height:1px">
<img src="https://ads.example/x.gif" style="display: none">
<img src="cid:logo@mail" width="1">
<IMG SRC="https://shop.example/track/open?id=7">"#;
        let (out, removed) = remove(html);
        assert_eq!(removed, 7);
        assert!(out.contains("hero.jpg") && out.contains("logo.png"));
        assert!(!out.contains("sendgrid") && !out.contains("o.gif") && !out.contains("list-manage") && !out.contains("track/open"));
    }

    #[test]
    fn nothing_to_take_out() {
        let html = r#"<p>Hi</p><img src="https://example.com/photo.jpg" width="100%">"#;
        assert_eq!(remove(html), (html.to_string(), 0));
        // Real pictures on a mailing service's image host, and names that only look like a beacon.
        for keep in [
            r#"<img src="https://cdn.mcauto-images-production.sendgrid.net/a/b.png">"#,
            r#"<img src="https://image.s7.exct.net/lib/hero.jpg">"#,
            r#"<img src="https://shop.example/img/pixel-art.png">"#,
            r#"<img src="https://shop.example/beacon-logo.png">"#,
        ] {
            assert_eq!(remove(keep).1, 0, "{keep}");
        }
    }

    #[test]
    fn no_lookups_ahead() {
        let html = r#"<link rel="dns-prefetch" href="//u-8f3a.tracker.example"><link rel=preconnect href="https://x.example"><link rel="stylesheet" href="https://x.example/a.css"><p>Hi</p>"#;
        let out = without_prefetch(html);
        assert!(!out.contains("dns-prefetch") && !out.contains("preconnect") && out.contains("stylesheet"));
        let doc = mail_html::document(html, false);
        assert!(doc.contains("x-dns-prefetch-control") && !doc.contains("u-8f3a"));
    }

    #[test]
    fn document_keeps_trackers_out_with_images_on() {
        let doc = mail_html::document(
            r#"<img src="https://news.example/hero.jpg"><img src="https://x.example/p.gif" height="1" width="1">"#,
            true,
        );
        assert!(doc.contains("hero.jpg") && !doc.contains("p.gif"));
    }
}
