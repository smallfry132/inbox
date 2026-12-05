import Foundation
import Testing
@testable import InboxCore

@Suite struct SyncTests {
    @Test func uidSetsAndDates() {
        #expect(IMAPClient.uidSet([9, 1, 2, 3, 7, 10, 2]) == "1:3,7,9:10")
        #expect(IMAPClient.uidSet([5]) == "5")
        #expect(IMAPClient.searchDate(Date(timeIntervalSince1970: 1_796_428_800)) == "5-Dec-2026")
    }

    @Test func searchesAndReadsFlags() async throws {
        let server = FakeServer { line in
            switch line {
            case "A1 UID SEARCH ALL": return ["* SEARCH 3 4 9", "A1 OK done"]
            case "A2 UID SEARCH SINCE 5-Dec-2026": return ["* SEARCH", "A2 OK done"]
            case "A3 UID FETCH 3:* (UID FLAGS)":
                return ["* 1 FETCH (UID 3 FLAGS (\\Seen \\Flagged))", "* 2 FETCH (FLAGS () UID 4)", "A3 OK done"]
            default: return []
            }
        }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        #expect(try await client.uids() == [3, 4, 9])
        #expect(try await client.uids(since: Date(timeIntervalSince1970: 1_796_428_800)) == [])
        let flags = try await client.flags(from: 3)
        #expect(flags[3]?.seen == true && flags[3]?.flagged == true)
        #expect(flags[4]?.seen == false && flags[4]?.flagged == false)
    }

    @Test func fetchesWholeMessagesByUID() async throws {
        let server = FakeServer { line in
            guard line == "A1 UID FETCH 4,9 (UID BODY.PEEK[])" else { return [] }
            return ["* 1 FETCH (UID 4 BODY[] {4}", "Hi", ")", "* 2 FETCH (BODY[] {5}", "Yo!", " UID 9)", "A1 OK done"]
        }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        let got = try await client.wholeMessages(uids: [9, 4])
        #expect(got[4] == Data("Hi\r\n".utf8))
        #expect(got[9] == Data("Yo!\r\n".utf8))
    }

    func message(_ uid: UInt32, _ subject: String, daysAgo: Double, flagged: Bool = false) -> MessageSummary {
        MessageSummary(accountID: "a", mailbox: "INBOX", uid: uid, from: Address(name: "Mara", email: "m@studio.se"), to: [],
                       subject: subject, date: Date().addingTimeInterval(-daysAgo * 86_400), seen: false, flagged: flagged, messageID: "<\(uid)@x>")
    }

    @Test func flagsFollowTheServerAndOldMailLeaves() throws {
        let db = try MailDB(path: ":memory:")
        db.upsert([message(1, "Ancient plan", daysAgo: 400), message(2, "Ancient but flagged", daysAgo: 400, flagged: true),
                   message(3, "Recent plan", daysAgo: 1), message(4, "Deleted elsewhere", daysAgo: 1)])
        db.applyFlags(account: "a", mailbox: "INBOX", [3: (seen: true, flagged: false)])
        #expect(db.messages().first { $0.uid == 3 }?.seen == true)
        db.remove(account: "a", mailbox: "INBOX", uids: [4])
        #expect(db.prune(before: Date().addingTimeInterval(-365 * 86_400)) == 1)
        #expect(db.uids(account: "a", mailbox: "INBOX") == [2, 3])
        #expect(db.mailboxes(account: "a") == ["INBOX"])
        #expect(db.searchMessages("plan").map(\.uid) == [3])
    }

    /// A spammer's "Date: 2000" doesn't make them an old acquaintance, nor get pruned
    /// and fetched again each pass; snoozed mail isn't pruned.
    @Test func serverTimeBeatsTheDateHeader() throws {
        let db = try MailDB(path: ":memory:")
        var spam = message(5, "Hello old friend", daysAgo: 9000)
        spam.from = Address(name: "", email: "spam@x.example")
        spam.received = Date()
        var snoozed = message(6, "Remind me", daysAgo: 400)
        snoozed.received = Date().addingTimeInterval(-400 * 86_400)
        db.upsert([spam, snoozed])
        #expect(db.senderFirstSeen()["spam@x.example"]!.timeIntervalSinceNow > -60)
        #expect(db.prune(before: Date().addingTimeInterval(-365 * 86_400), keeping: ["a/INBOX/6"]) == 0)
        #expect(db.uids(account: "a", mailbox: "INBOX") == [5, 6])
    }
}
