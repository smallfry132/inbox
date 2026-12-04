import Foundation
import Testing
@testable import InboxCore

@Suite struct MailDBTests {
    func message(_ uid: UInt32, subject: String, from: String = "Mara Lindqvist", account: String = "a", date: Double = 0, seen: Bool = false) -> MessageSummary {
        MessageSummary(accountID: account, uid: uid, from: Address(name: from, email: "m@studio.se"), to: [Address(name: "", email: "me@x.com")],
                       subject: subject, date: Date(timeIntervalSince1970: 1_800_000_000 + date), seen: seen, flagged: false, messageID: "<\(uid)@x>")
    }

    @Test func storesAndReadsBackNewestFirst() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "Old", date: 0), message(2, subject: "New", date: 100)])
        let all = db.messages()
        #expect(all.map(\.subject) == ["New", "Old"])
        #expect(all[0].to.first?.email == "me@x.com")
        #expect(db.count(account: "a") == 2)
    }

    @Test func upsertUpdatesFlagsWithoutDuplicates() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "Hi")])
        db.upsert([message(1, subject: "Hi", seen: true)])
        #expect(db.messages().count == 1)
        #expect(db.messages()[0].seen)
    }

    @Test func searchesSenderSubjectAndOpenedBody() throws {
        let db = try MailDB(path: ":memory:")
        let a = message(1, subject: "Studio visit on Thursday")
        let b = message(2, subject: "Grüße aus Berlin", from: "Kenji Watanabe")
        db.upsert([a, b])
        db.saveBody(MIME.Body(text: "I've attached the floor plan", attachments: []), for: a)
        #expect(db.search("floor pl") == ["a/1"])
        #expect(db.search("kenji") == ["a/2"])
        #expect(db.search("gruße") == ["a/2"])           // ü folds to u (ß is a letter, not an accent)
        #expect(db.search("GRÜSSE").isEmpty)
        #expect(db.search("visit thursday") == ["a/1"])
        // Headers written again keep the indexed body.
        db.upsert([a])
        #expect(db.search("floor") == ["a/1"])
    }

    @Test func typedOperatorsAreJustText() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "a \"quoted\" OR NOT thing")])
        #expect(db.search("\"quoted\" OR") == ["a/1"])
        #expect(db.search("NEAR( *") == [])
        #expect(MailDB.ftsQuery("   ") == nil)
    }

    @Test func bodiesRoundTrip() throws {
        let db = try MailDB(path: ":memory:")
        let m = message(7, subject: "x")
        db.upsert([m])
        db.saveBody(MIME.Body(text: "plain", html: "<p>html</p>", attachments: ["a.pdf"]), for: m)
        #expect(db.body(account: "a", uid: 7) == MIME.Body(text: "plain", html: "<p>html</p>", attachments: ["a.pdf"]))
        #expect(db.body(account: "a", uid: 8) == nil)
    }

    @Test func deletesWhatTheServerNoLongerHas() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([1, 2, 3, 4].map { message($0, subject: "m\($0)", date: Double($0)) })
        db.deleteMissing(account: "a", from: 2, present: [2, 4])
        #expect(Set(db.messages().map(\.uid)) == [1, 2, 4])   // 1 is below the window: kept
    }

    @Test func newUIDValidityStartsOver() throws {
        let db = try MailDB(path: ":memory:")
        #expect(!db.resetIfChanged(account: "a", uidValidity: 10))
        db.upsert([message(1, subject: "x")])
        #expect(!db.resetIfChanged(account: "a", uidValidity: 10))
        #expect(db.count(account: "a") == 1)
        #expect(db.resetIfChanged(account: "a", uidValidity: 11))
        #expect(db.count(account: "a") == 0)
        #expect(db.search("x").isEmpty)
    }

    @Test func removingAnAccountLeavesOthers() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "mine"), message(1, subject: "theirs", account: "b")])
        db.removeAccount("a")
        #expect(db.messages().map(\.accountID) == ["b"])
    }

    @Test func parsesUIDValidity() {
        #expect(IMAPClient.uidValidity(in: "* OK [UIDVALIDITY 3857529045] UIDs valid\r\n") == 3857529045)
        #expect(IMAPClient.uidValidity(in: "* 3 EXISTS") == nil)
    }
}
