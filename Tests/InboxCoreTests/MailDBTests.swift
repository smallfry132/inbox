import Foundation
import Testing
import SQLite3
@testable import InboxCore

@Suite struct MailDBTests {
    func message(_ uid: UInt32, subject: String, from: String = "Mara Lindqvist", account: String = "a", date: Double = 0, seen: Bool = false,
                 mailbox: String = "INBOX") -> MessageSummary {
        MessageSummary(accountID: account, mailbox: mailbox, uid: uid, from: Address(name: from, email: "m@studio.se"), to: [Address(name: "", email: "me@x.com")],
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

    @Test func knowsWhichMailsHaveTheirText() throws {
        let db = try MailDB(path: ":memory:")
        let (one, two, other) = (message(1, subject: "A"), message(2, subject: "B"), message(3, subject: "C", account: "b"))
        db.upsert([one, two, other])
        db.saveBody(MIME.Body(text: "hello", attachments: []), for: one)
        db.saveBody(MIME.Body(text: "there", attachments: []), for: other)
        #expect(db.uidsWithBody(account: "a") == [1])
        #expect(db.uidsWithBody(account: "b") == [3])
    }

    /// A second, read-only connection sees what the first wrote (the iPhone warms its list's rows with it).
    @Test func aReaderReadsBesideTheStore() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("reader-\(UUID().uuidString).sqlite").path
        defer { for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + ext) } }
        let db = try MailDB(path: path)
        let one = message(1, subject: "A")
        db.upsert([one])
        db.saveBody(MIME.Body(text: "hello there", attachments: []), for: one)
        let reader = try #require(MailDB.reader(path: path))
        #expect(reader.body(of: one)?.text == "hello there")
        #expect(MailDB.reader(path: ":memory:") == nil)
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
        #expect(db.search("floor pl") == ["a/INBOX/1"])
        #expect(db.search("kenji") == ["a/INBOX/2"])
        #expect(db.search("gruße") == ["a/INBOX/2"])           // ü folds to u (ß is a letter, not an accent)
        #expect(db.search("GRÜSSE").isEmpty)
        #expect(db.search("visit thursday") == ["a/INBOX/1"])
        // Headers written again keep the indexed body.
        db.upsert([a])
        #expect(db.search("floor") == ["a/INBOX/1"])
    }

    @Test func typedOperatorsAreJustText() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "a \"quoted\" OR NOT thing")])
        #expect(db.search("\"quoted\" OR") == ["a/INBOX/1"])
        #expect(db.search("NEAR( *") == [])
        #expect(MailDB.ftsQuery("   ") == nil)
    }

    @Test func bodiesRoundTrip() throws {
        let db = try MailDB(path: ":memory:")
        let m = message(7, subject: "x")
        db.upsert([m])
        db.saveBody(MIME.Body(text: "plain", html: "<p>html</p>", attachments: ["a.pdf"]), for: m)
        #expect(db.body(of: m) == MIME.Body(text: "plain", html: "<p>html</p>", attachments: ["a.pdf"]))
        #expect(db.body(of: message(8, subject: "y")) == nil)
    }

    @Test func deletesWhatTheServerNoLongerHas() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([1, 2, 3, 4, 9].map { message($0, subject: "m\($0)", date: Double($0)) })
        db.deleteMissing(account: "a", from: 2, present: [2, 4])
        // 1 is below the window; 9 came after this fetch began (another refresh stored it): both kept.
        #expect(Set(db.messages().map(\.uid)) == [1, 2, 4, 9])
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

    @Test func mailboxesAreSeparate() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, subject: "in inbox"), message(1, subject: "in sent", mailbox: "Sent Messages")])
        #expect(db.messages().count == 2)
        #expect(db.count(account: "a", mailbox: "Sent Messages") == 1)
        db.deleteMissing(account: "a", mailbox: "Sent Messages", from: 0, present: [])
        #expect(db.messages().map(\.subject) == ["in inbox"])
        let inbox = db.messages()[0]
        db.setFlagged(inbox, true)
        #expect(db.messages()[0].flagged)
        db.remove(inbox)
        #expect(db.messages().isEmpty)
    }

    @Test func foldersRoundTrip() throws {
        let db = try MailDB(path: ":memory:")
        let f = Folder(account: "a", name: "Sent Messages", delimiter: "/", attributes: ["\\Sent"])
        db.saveFolders([f], account: "a")
        #expect(db.folders() == [f])
        db.removeAccount("a")
        #expect(db.folders().isEmpty)
    }

    @Test func oldCacheWithoutMailboxesIsRebuilt() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-migrate-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var raw: OpaquePointer?
        sqlite3_open(path, &raw)
        sqlite3_exec(raw, "CREATE TABLE message (account TEXT, uid INTEGER, PRIMARY KEY (account, uid)); INSERT INTO message VALUES ('a', 1);", nil, nil, nil)
        sqlite3_close(raw)
        let db = try MailDB(path: path)
        #expect(db.messages().isEmpty)
        db.upsert([message(1, subject: "fresh")])
        #expect(db.messages().first?.mailbox == "INBOX")
    }
}
