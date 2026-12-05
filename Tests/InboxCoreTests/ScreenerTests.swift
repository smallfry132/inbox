import Foundation
import Testing
@testable import InboxCore

@Suite struct ScreenerTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func onlyNewStrangersWait() {
        var s = Screener(since: start)
        let later = start.addingTimeInterval(60), earlier = start.addingTimeInterval(-60)
        #expect(s.verdict(for: "new@x.com", firstSeen: later, known: []) == nil)           // waits
        #expect(s.verdict(for: "old@x.com", firstSeen: earlier, known: []) == .yes)        // wrote before
        #expect(s.verdict(for: "Friend@x.com", firstSeen: later, known: ["friend@x.com"]) == .yes)
        s.verdicts["new@x.com"] = .feed
        #expect(s.verdict(for: "NEW@x.com", firstSeen: later, known: []) == .feed)
        s.verdicts["vip@x.com"] = .no
        s.vips.insert("vip@x.com")
        #expect(s.verdict(for: "vip@x.com", firstSeen: later, known: []) == .yes)          // VIP beats No
        #expect(s.isVIP("VIP@x.com"))
    }

    @Test func rulesMatchSenderOrSubject() {
        let m = MessageSummary(accountID: "a", mailbox: "INBOX", uid: 1, from: Address(name: "GitHub", email: "notifications@github.com"),
                               to: [], subject: "Your Rechnung is ready", date: start, seen: false, flagged: false, messageID: "")
        #expect(MailRule(field: .from, contains: "github.com", action: .archive).matches(m))
        #expect(MailRule(field: .subject, contains: "rechnung", action: .move, folder: "Receipts").matches(m))
        #expect(!MailRule(field: .subject, contains: "github", action: .archive).matches(m))
        var off = MailRule(field: .from, contains: "github", action: .archive)
        off.on = false
        #expect(!off.matches(m))
        #expect(!MailRule(field: .from, contains: "  ", action: .archive).matches(m))
    }
}
