import Foundation
import Testing
@testable import InboxCore

/// Not a regular test: with INBOX_CORPUS set to a copy of mail.sqlite (or a
/// JSON test set), lists every code the detector would show, to check by hand.
/// Skipped otherwise. Nothing is written or sent anywhere.
@Suite struct LocalCorpusCheck {
    @Test func listCodesInACopyOfRealMail() throws {
        guard let path = ProcessInfo.processInfo.environment["INBOX_CORPUS"] else { return }
        if path.hasSuffix(".json") {
            struct Mail: Decodable { let subject: String; let body: String; let bulk: Bool; let code: String? }
            let mails = try JSONDecoder().decode([Mail].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            var wrong = 0
            for m in mails {
                let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
                if got != m.code { wrong += 1; print("HELDOUT \(m.code == nil ? "FALSE" : "MISS"): \(m.subject) → \(got ?? "nil") (want \(m.code ?? "nil"))") }
            }
            print("HELDOUT: \(mails.count - wrong) of \(mails.count) right; with code \(mails.filter { $0.code != nil }.count)")
            return
        }
        let db = try MailDB(path: path)
        var shown = 0
        for m in db.messages() {
            let body = db.body(of: m)
            if let code = CodeDetector.find(subject: m.subject, body: body?.text ?? "", bulk: body?.unsubscribe != nil) {
                shown += 1
                print("CODE \(code) | \(m.from.display) | \(m.subject.prefix(60)) | body kept: \(body != nil)")
            }
        }
        print("CORPUS: \(shown) codes shown in \(db.messages().count) mails")
    }

    /// Counts only: mails whose plain text carries a template's leftovers (unfilled placeholders, CSS class
    /// names, "(Optional) This text…"), and whether their HTML is clean of them.
    @Test func countTemplateLeftoversInACopyOfRealMail() throws {
        guard let path = ProcessInfo.processInfo.environment["INBOX_CORPUS"], !path.hasSuffix(".json") else { return }
        let db = try MailDB(path: path)
        let placeholder = #"%\([a-z_]+\)s|\{\{\s*[A-Za-z_.]+\s*\}\}|\*\|[A-Z_]+\|\*"#
        let junk = #"\.[a-zA-Z][\w-]*Class\b|\(Optional\) This text"#
        var plain = 0, withHTML = 0, htmlToo = 0, previewJunk = 0, htmlPreviewJunk = 0
        for m in db.messages() {
            guard let b = db.body(of: m), b.text.range(of: placeholder + "|" + junk, options: .regularExpression) != nil else { continue }
            plain += 1
            if MailPreview.clean(b.text).range(of: placeholder + "|" + junk, options: .regularExpression) != nil { previewJunk += 1 }
            guard let html = b.html else { continue }
            withHTML += 1
            let fromHTML = MailPreview.clean(MIME.stripHTML(html))
            if fromHTML.range(of: placeholder + "|" + junk, options: .regularExpression) != nil { htmlPreviewJunk += 1 }
            if html.range(of: placeholder, options: .regularExpression) != nil { htmlToo += 1 }
        }
        print("TEMPLATE: \(plain) mails with leftovers in plain text; \(previewJunk) show them in the preview; \(withHTML) have HTML; \(htmlToo) HTML with placeholders too; \(htmlPreviewJunk) previews from HTML would show leftovers")
    }

    /// Counts only: kept mails whose text or headers look garbled, by kind, so the cause can be found
    /// without reading anyone's mail.
    @Test func countGarbledInACopyOfRealMail() throws {
        guard let path = ProcessInfo.processInfo.environment["INBOX_CORPUS"], !path.hasSuffix(".json") else { return }
        let db = try MailDB(path: path)
        let kinds: [(String, String)] = [
            ("replacement char", "\u{FFFD}"),
            ("utf8 read as latin1", #"Ã[\x{80}-\x{BF}]|â€|Ã¤|Ã¶|Ã¼|ÃŸ"#),
            ("raw base64 run", #"[A-Za-z0-9+/]{76}\r?\n[A-Za-z0-9+/]{20,}"#),
            ("quoted-printable left", #"=[0-9A-F]{2}=[0-9A-F]{2}|=\r?\n"#),
            ("encoded word left", #"=\?[A-Za-z0-9_-]+\?[BbQq]\?"#),
        ]
        var text = [String: Int](), head = [String: Int](), html = [String: Int]()
        var mails = 0, bodies = 0
        for m in db.messages() {
            mails += 1
            let h = m.subject + " " + m.from.display
            for (k, p) in kinds where h.range(of: p, options: .regularExpression) != nil { head[k, default: 0] += 1 }
            guard let b = db.body(of: m) else { continue }
            bodies += 1
            for (k, p) in kinds where b.text.range(of: p, options: .regularExpression) != nil { text[k, default: 0] += 1 }
            for (k, p) in kinds where (b.html ?? "").range(of: p, options: .regularExpression) != nil { html[k, default: 0] += 1 }
        }
        print("GARBLED: \(mails) mails, \(bodies) kept bodies")
        print("GARBLED headers: \(head.sorted { $0.key < $1.key })")
        print("GARBLED text: \(text.sorted { $0.key < $1.key })")
        print("GARBLED html: \(html.sorted { $0.key < $1.key })")
    }

    /// Counts only: how many images the tracker filter would take out of the kept HTML mails, and how
    /// many mails would lose every picture (where it might take too much).
    @Test func countTrackersInACopyOfRealMail() throws {
        guard let path = ProcessInfo.processInfo.environment["INBOX_CORPUS"], !path.hasSuffix(".json") else { return }
        let db = try MailDB(path: path)
        let img = try NSRegularExpression(pattern: #"(?is)<img\b[^>]*>"#)
        var mails = 0, images = 0, removed = 0, emptied = 0, withTrackers = 0
        for m in db.messages() {
            guard let html = db.body(of: m)?.html else { continue }
            let n = img.numberOfMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length))
            guard n > 0 else { continue }
            let r = Trackers.remove(from: html).removed
            mails += 1; images += n; removed += r
            if r > 0 { withTrackers += 1 }
            if r == n, n > 1 { emptied += 1 }
        }
        print("TRACKERS: \(mails) HTML mails with images, \(images) images, \(removed) taken out; \(withTrackers) mails had trackers; \(emptied) mails would lose every picture (more than one)")
    }
}
