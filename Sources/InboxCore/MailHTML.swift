import Foundation

/// Wraps a mail's HTML for display. A Content-Security-Policy at the top
/// forbids scripts, frames, forms and, unless allowed, anything fetched from
/// the web: no tracking pixels, no "opened at 09:41 in Berlin" for the sender.
public enum MailHTML {
    public static func document(_ html: String, allowRemote: Bool) -> String {
        let web = allowRemote ? " https: http:" : ""
        let policy = [
            "default-src 'none'",
            "script-src 'none'",
            "style-src 'unsafe-inline'\(web)",
            "img-src data: cid:\(web)",
            "font-src data:\(web)",
            "media-src 'none'",
            "frame-src 'none'",
            "object-src 'none'",
            "form-action 'none'",
        ].joined(separator: "; ")
        // Mail is designed on white; keep it there in dark mode too, like
        // Search shows pages as their sites made them.
        return """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="viewport" content="width=device-width">
        <meta name="color-scheme" content="light only">
        <style>
        :root { color-scheme: light only; }
        html { background: #fff; color: #171717; }
        body { margin: 0; font: 14px/1.6 -apple-system, BlinkMacSystemFont, sans-serif; word-wrap: break-word; }
        img { max-width: 100%; height: auto; }
        table { max-width: 100%; }
        pre { white-space: pre-wrap; }
        </style>
        \(html)
        """
    }

    private static let remote = try! NSRegularExpression(
        pattern: #"(?i)(src|background)\s*=\s*["']?\s*https?://|url\(\s*["']?\s*https?://"#)

    /// Whether the mail would load anything from the web if allowed.
    public static func hasRemoteContent(_ html: String) -> Bool {
        remote.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) != nil
    }
}
