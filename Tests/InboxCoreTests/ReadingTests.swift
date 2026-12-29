import Foundation
import Testing
import SQLite3
@testable import InboxCore

@Suite struct MailAuthTests {
    func raw(_ headers: String) -> Data { Data((headers + "\r\n\r\nbody").utf8) }

    @Test func dmarcPassIsVerified() {
        let r = MailAuth.check(raw("Authentication-Results: mx.icloud.com; dkim=pass header.d=github.com;\r\n spf=pass smtp.mailfrom=github.com; dmarc=pass header.from=github.com\r\nFrom: x"))
        #expect(r.verdict == .verified)
    }

    @Test func dmarcFailIsSuspiciousWithReasons() {
        let r = MailAuth.check(raw("Authentication-Results: mx.google.com; dkim=fail header.d=n0rthbank-secure.com; spf=softfail; dmarc=fail (p=REJECT)"))
        #expect(r.verdict == .suspicious)
        #expect(r.reasons.count == 3)
    }

    @Test func onlyTheTopmostHeaderCounts() {
        // A forged "pass" further down, written by the sender, is ignored.
        let r = MailAuth.check(raw("Authentication-Results: mx.icloud.com; dkim=none; spf=fail; dmarc=fail\r\nAuthentication-Results: evil.example; dkim=pass; spf=pass; dmarc=pass"))
        #expect(r.verdict == .suspicious)
    }

    @Test func nothingToSayWithoutHeader() {
        #expect(MailAuth.check(raw("From: a@b.c")).verdict == nil)
        #expect(MailAuth.check(raw("Authentication-Results: mx; dkim=pass; spf=neutral")).verdict == nil)
    }
}

@Suite struct ThreadTests {
    func m(_ uid: UInt32, id: String, replyTo: String? = nil, box: String = "INBOX", t: Double) -> MessageSummary {
        MessageSummary(accountID: "a", mailbox: box, uid: uid, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                       date: Date(timeIntervalSince1970: t), seen: true, flagged: false, messageID: id, inReplyTo: replyTo)
    }

    @Test func followsRepliesBothWaysAcrossMailboxes() {
        let a = m(1, id: "<a>", t: 1), b = m(1, id: "<b>", replyTo: "<a>", box: "Sent Messages", t: 2)
        let c = m(2, id: "<c>", replyTo: "<b>", t: 3), other = m(3, id: "<z>", t: 4)
        let thread = Threads.conversation(of: b, in: [a, b, c, other])
        #expect(thread.map(\.messageID) == ["<c>", "<b>", "<a>"])          // newest first, not <z>
    }

    @Test func sameMailInTwoMailboxesOnce() {
        let inbox = m(1, id: "<a>", t: 1), allMail = m(9, id: "<a>", box: "[Gmail]/All Mail", t: 1)
        #expect(Threads.conversation(of: inbox, in: [inbox, allMail]).count == 1)
    }
}

@Suite struct QuoteTests {
    @Test func cutsAtTheIntroLine() {
        let r = Quotes.strip("10:30 works.\n\nOn 4 Dec 2026, at 09:41, Mara wrote:\n> Would 10:30 work?")
        #expect(r.text == "10:30 works." && r.hidden)
    }

    @Test func germanAndRussianIntros() {
        #expect(Quotes.strip("Danke!\nAm 04.12.2026 um 09:41 schrieb Mara:\n> Hallo").text == "Danke!")
        #expect(Quotes.strip("Спасибо\nВ пятницу Ксения пишет:\n> Привет").text == "Спасибо")
    }

    @Test func keepsInlineAnswers() {
        let text = "> Does Thursday work?\nYes.\n> And 10:30?\nAlso yes, see you then.\nBest"
        #expect(Quotes.strip(text).hidden == false)
    }
}

@Suite struct SearchQueryTests {
    @Test func splitsFiltersFromWords() {
        let q = SearchQuery("floor plan from:mara is:unread")
        #expect(q.words == "floor plan" && q.from == "mara" && q.unread && !q.flagged)
        #expect(SearchQuery("is:flagged").words.isEmpty)
        #expect(SearchQuery("  ").isEmpty)
        let to = SearchQuery("to:Quick-Fox@icloud.com")
        #expect(to.to == "quick-fox@icloud.com" && to.words.isEmpty && !to.isEmpty)
    }

    @Test func matchesFilters() {
        let m = MessageSummary(accountID: "a", uid: 1, from: Address(name: "Mara Lindqvist", email: "mara@studio.se"), to: [],
                               subject: "s", date: Date(), seen: false, flagged: true, messageID: "")
        #expect(SearchQuery("from:lindq is:unread is:flagged").matches(m))
        #expect(!SearchQuery("from:kenji").matches(m))
    }
}

@Suite struct ReadingStorageTests {
    @Test func keepsReplyLinksAndVerdicts() throws {
        let db = try MailDB(path: ":memory:")
        let m = MessageSummary(accountID: "a", uid: 1, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                               date: Date(), seen: false, flagged: false, messageID: "<b>", inReplyTo: "<a>")
        db.upsert([m])
        #expect(db.messages().first?.inReplyTo == "<a>")
        let body = MIME.Body(text: "t", attachments: [], auth: MailAuth.Result(verdict: .suspicious, reasons: ["x"]))
        db.saveBody(body, for: m)
        #expect(db.body(of: m)?.auth?.verdict == .suspicious)
    }

    @Test func olderCacheGainsColumnsInPlace() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-cols-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var raw: OpaquePointer?
        sqlite3_open(path, &raw)
        sqlite3_exec(raw, """
            CREATE TABLE message (account TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL, from_name TEXT, from_email TEXT,
              recipients TEXT, subject TEXT, date REAL, seen INTEGER, flagged INTEGER, message_id TEXT, PRIMARY KEY (account, mailbox, uid));
            INSERT INTO message VALUES ('a','INBOX',1,'','x@y.z','[]','kept',0,0,0,'<m>');
            """, nil, nil, nil)
        sqlite3_close(raw)
        let db = try MailDB(path: path)
        #expect(db.messages().map(\.subject) == ["kept"])                 // not dropped
        #expect(db.messages().first?.inReplyTo == nil)
    }
}

@Suite struct AttachmentTests {
    let raw = Data("""
        Content-Type: multipart/mixed; boundary=XX\r
        \r
        --XX\r
        Content-Type: text/plain\r
        \r
        See attached.\r
        --XX\r
        Content-Type: application/pdf; name="floor-plan.pdf"\r
        Content-Disposition: attachment; filename="floor-plan.pdf"\r
        Content-Transfer-Encoding: base64\r
        \r
        JVBERi0xLjQK\r
        --XX--\r
        """.utf8)

    @Test func extractsByName() {
        #expect(MIME.attachment(named: "floor-plan.pdf", in: raw) == Data("%PDF-1.4\n".utf8))
        #expect(MIME.attachment(named: "other.pdf", in: raw) == nil)
    }

    @Test func namesCantEscapeTheirFolder() {
        #expect(MIME.safeFileName("../../Library/LaunchAgents/evil.plist") == "evil.plist")
        #expect(MIME.safeFileName("..\\..\\x.exe") == "x.exe")
        #expect(MIME.safeFileName(".hidden") == "hidden")
        #expect(MIME.safeFileName("a:b\u{0}c.txt") == "abc.txt")
        #expect(MIME.safeFileName("..") == "attachment")
        #expect(MIME.safeFileName("Grundriss Büro.pdf") == "Grundriss Büro.pdf")
    }

    @Test func listsKeptAttachments() throws {
        let db = try MailDB(path: ":memory:")
        let m = MessageSummary(accountID: "a", uid: 3, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                               date: Date(), seen: true, flagged: false, messageID: "")
        db.upsert([m])
        db.saveBody(MIME.Body(text: "", attachments: ["a.pdf", "b.jpg"]), for: m)
        #expect(db.attachments().map(\.name) == ["a.pdf", "b.jpg"])
        #expect(db.attachments().first?.id == "a/INBOX/3")
        #expect(db.attachments().allSatisfy { !$0.inline })
        // A mail that places its own pictures: its pictures count as inline, its other files don't.
        let n = MessageSummary(accountID: "a", uid: 4, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                               date: Date().addingTimeInterval(10), seen: true, flagged: false, messageID: "")
        db.upsert([n])
        db.saveBody(MIME.Body(text: "", html: "<img src=\"cid:logo@x\">", attachments: ["logo.png", "invoice.pdf"]), for: n)
        #expect(db.attachments().filter(\.inline).map(\.name) == ["logo.png"])
        #expect(db.attachments().allSatisfy { $0.bytes == nil })
        // Read since files are kept: by the file itself. The photo sent along in a mail with a logo stays.
        let o = MessageSummary(accountID: "a", uid: 5, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                               date: Date().addingTimeInterval(20), seen: true, flagged: false, messageID: "")
        db.upsert([o])
        var kept = MIME.Body(text: "", html: "<img src=\"cid:logo@x\">", attachments: ["logo.png", "holiday.jpg"])
        kept.files = [MIME.File(name: "logo.png", bytes: 9_000, inline: true), MIME.File(name: "holiday.jpg", bytes: 2_400_000, inline: false)]
        db.saveBody(kept, for: o)
        let newest = db.attachments().filter { $0.id == "a/INBOX/5" }
        #expect(newest.map(\.inline) == [true, false])
        #expect(newest.map(\.bytes) == [9_000, 2_400_000])
        #expect(db.body(of: o)?.files == kept.files)
    }

    /// A mail with a logo its HTML shows and a photo sent along: only the logo is the layout's own.
    @Test func tellsALogoFromAPhotoSentAlong() {
        let raw = [
            "From: a@b.c", "Subject: s", "MIME-Version: 1.0", "Content-Type: multipart/mixed; boundary=X", "",
            "--X", "Content-Type: text/html; charset=utf-8", "", "<p>Hello</p><img src=\"cid:logo123@shop\">",
            "--X", "Content-Type: image/png; name=logo.png", "Content-ID: <logo123@shop>", "Content-Disposition: inline; filename=logo.png",
            "Content-Transfer-Encoding: base64", "", "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
            "--X", "Content-Type: image/jpeg; name=holiday.jpg", "Content-Disposition: attachment; filename=holiday.jpg",
            "Content-Transfer-Encoding: base64", "", "/9j/4AAQSkZJRgABAQ==",
            "--X", "Content-Type: application/pdf; name=invoice.pdf", "Content-Disposition: attachment; filename=invoice.pdf",
            "Content-Transfer-Encoding: base64", "", "JVBERi0xLjQK",
            "--X--", "",
        ].joined(separator: "\r\n")
        let files = MIME.body(of: Data(raw.utf8)).files ?? []
        #expect(files.map(\.name) == ["logo.png", "holiday.jpg", "invoice.pdf"])
        #expect(files.map(\.inline) == [true, false, false])
        #expect(files[0].bytes > 50 && files[0].bytes < 80)
    }
}
