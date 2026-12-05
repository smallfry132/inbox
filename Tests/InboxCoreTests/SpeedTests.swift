import Foundation
import Testing
@testable import InboxCore

/// What runs after every action (archive, read, flag): it has to stay quick
/// with a full mailbox kept. Generous bounds, so a slow CI machine passes.
@Suite struct SpeedTests {
    @Test func tenThousandMailsLoadQuickly() throws {
        let db = try MailDB(path: ":memory:")
        let me = [Address(name: "Quang", email: "me@icloud.com")]
        var mails: [MessageSummary] = []
        for i in 1...10_000 {
            let from = Address(name: "Sender \(i % 400)", email: "s\(i % 400)@x.example")
            let to: [Address] = i % 10 == 0 ? me + [Address(name: "", email: "cc\(i)@y.example")] : me
            let date = Date(timeIntervalSince1970: 1_800_000_000 + Double(i))
            mails.append(MessageSummary(accountID: "a", mailbox: "INBOX", uid: UInt32(i), from: from, to: to, subject: "Subject \(i)",
                                        date: date, seen: i % 3 == 0, flagged: false, messageID: "<\(i)@x>"))
        }
        var clock = ContinuousClock.now
        db.upsert(mails)
        let save = ContinuousClock.now - clock
        // Saved again, as a sync's flag pass and refreshes do: the index is found by rowid, not scanned.
        db.upsert(Array(mails.prefix(500)))
        clock = ContinuousClock.now
        let all = db.messages()
        let load = ContinuousClock.now - clock
        clock = ContinuousClock.now
        let first = db.senderFirstSeen()
        let seen = ContinuousClock.now - clock
        print("upsert 10k: \(save), messages(): \(load), senderFirstSeen(): \(seen)")
        #expect(all.count == 10_000 && first.count == 400)
        #expect(save < .seconds(4))
        #expect(db.search("Subject 9999").count == 1)
        #expect(load < .milliseconds(400))
        #expect(seen < .milliseconds(150))
    }
}
