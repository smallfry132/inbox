//! Wraps a mail's HTML for display (port of MailHTML.swift). A Content-Security-Policy at the top
//! forbids scripts, frames, forms and, unless allowed, anything fetched from the web:
//! no tracking pixels, no "opened at 09:41 in Berlin" for the sender.

use std::sync::LazyLock;

use fancy_regex::Regex;

use super::{re, trackers};

/// Images allowed: "http://" and "//" ones (no base address here) go over https.
static INSECURE: LazyLock<Regex> =
    LazyLock::new(|| re(r#"(?i)((?:src|background)\s*=\s*["']?\s*|url\(\s*["']?\s*)(?:http:)?//"#));
static REMOTE: LazyLock<Regex> =
    LazyLock::new(|| re(r#"(?i)(src|background)\s*=\s*["']?\s*(https?:)?//|url\(\s*["']?\s*(https?:)?//"#));

pub fn secured(html: &str) -> String {
    INSECURE.replace_all(html, "${1}https://").into_owned()
}

/// With images allowed, the ones that only report the open (1×1 pixels, tracking hosts) still stay out;
/// and nothing may make the web view look up a host ahead of time.
pub fn document(html: &str, allow_remote: bool) -> String {
    let mut html = trackers::without_prefetch(html);
    if allow_remote {
        html = secured(&trackers::remove(&html).0);
    }
    let web = if allow_remote { " https: http:" } else { "" };
    let policy = [
        "default-src 'none'".to_string(),
        "script-src 'none'".to_string(),
        format!("style-src 'unsafe-inline'{web}"),
        format!("img-src data: cid:{web}"),
        format!("font-src data:{web}"),
        "media-src 'none'".to_string(),
        "frame-src 'none'".to_string(),
        "object-src 'none'".to_string(),
        "form-action 'none'".to_string(),
    ]
    .join("; ");
    // Mail is designed on white; keep it there in dark mode too, like Search shows pages as their sites made them.
    format!(
        r#"<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="{policy}">
<meta http-equiv="x-dns-prefetch-control" content="off">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width">
<meta name="color-scheme" content="light only">
<style>
:root {{ color-scheme: light only; }}
html {{ background: #fff; color: #171717; }}
body {{ margin: 0; padding: 14px 18px; font: 14px/1.6 -apple-system, BlinkMacSystemFont, sans-serif; word-wrap: break-word; }}
img {{ max-width: 100%; height: auto; }}
table {{ max-width: 100%; }}
pre {{ white-space: pre-wrap; }}
</style>
{html}"#
    )
}

/// A remote image address in an attribute, quoted or not: what a renderer without a CSP would fetch.
static REMOTE_ATTRIBUTE: LazyLock<Regex> = LazyLock::new(|| {
    re(r#"(?i)\b(?:src|background|srcset)\s*=\s*(?:"\s*(?:https?:)?//[^"]*"|'\s*(?:https?:)?//[^']*'|(?:https?:)?//[^\s>]+)"#)
});

/// The HTML for a renderer that fetches whatever it's given (the desktop's, which has no CSP):
/// remote images taken out unless allowed; allowed, the tracking ones still out and the rest over https.
pub fn for_renderer(html: &str, allow_remote: bool) -> String {
    let html = trackers::without_prefetch(html);
    if allow_remote {
        secured(&trackers::remove(&html).0)
    } else {
        REMOTE_ATTRIBUTE.replace_all(&html, "").into_owned()
    }
}

/// Whether the mail would load anything from the web if allowed.
pub fn has_remote_content(html: &str) -> bool {
    REMOTE.is_match(html).unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn renderer_gets_no_remote_images_unless_allowed() {
        let html = r#"<p>Hi</p><img src="https://t.example/p.gif" alt="x"><img src='//cdn.example/a.png'><img src=http://x.example/b.png>
<td background="https://bg.example/c.jpg">cell</td><img src="cid:logo"><img src="data:image/png;base64,AAAA">"#;
        let blocked = for_renderer(html, false);
        assert!(!blocked.contains("t.example") && !blocked.contains("cdn.example") && !blocked.contains("x.example") && !blocked.contains("bg.example"));
        // Inline pictures and the text stay.
        assert!(blocked.contains("cid:logo") && blocked.contains("data:image/png") && blocked.contains("<p>Hi</p>") && blocked.contains("cell"));
        let allowed = for_renderer(r#"<img src="http://x.example/b.png" width="300">"#, true);
        assert!(allowed.contains("https://x.example/b.png"));
    }

    #[test]
    fn blocks_scripts_and_web_by_default() {
        let doc = document("<img src=\"https://t.example/p.gif\">", false);
        assert!(doc.contains("script-src 'none'"));
        assert!(doc.contains("img-src data: cid:;"));
        assert!(!doc.contains("https:;"));
    }

    #[test]
    fn allows_web_images_when_asked() {
        assert!(document("x", true).contains("img-src data: cid: https: http:"));
    }

    /// Plain http and "//" images load over https once allowed; links and blocked mail stay as written.
    #[test]
    fn allowed_images_go_over_https() {
        let html = r#"<img src="http://cdn.example/logo.png"><img src='//cdn.example/plane.png'><td style="background:url(//x.example/b.png)"><a href="http://shop.example">"#;
        assert_eq!(
            secured(html),
            r#"<img src="https://cdn.example/logo.png"><img src='https://cdn.example/plane.png'><td style="background:url(https://x.example/b.png)"><a href="http://shop.example">"#
        );
        assert!(document(html, false).contains(r#"src="http://cdn.example/logo.png""#));
        assert!(has_remote_content(r#"<img src="//cdn.example/a.png">"#));
    }

    #[test]
    fn finds_remote_content() {
        assert!(has_remote_content(r#"<img src="https://t.example/p.gif">"#));
        assert!(has_remote_content(r#"<td style="background:url('http://x/y.png')">"#));
        assert!(!has_remote_content(r#"<a href="https://example.com">link</a><img src="cid:logo">"#));
    }
}
