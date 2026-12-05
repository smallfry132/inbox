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
}
