import Foundation
import Testing
@testable import InboxCore

@Suite struct GlanceTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func mail(_ n: Int) -> Glance.Mail {
        Glance.Mail(id: "a/INBOX/\(n)", from: "Sender \(n)", subject: "Subject \(n)", date: now.addingTimeInterval(Double(n)), text: "Text \(n)")
    }

    @Test func keepsTheNewestMailFirst() {
        let g = Glance(unread: 12, mails: (0..<12).map(mail), code: nil, events: [])
        #expect(g.mails.count == Glance.keep)
        #expect(g.mails.first?.id == "a/INBOX/11")
        #expect(g.unread == 12)
    }

    @Test func aCodeCountsForTenMinutes() {
        let code = Glance.Code(code: "482913", from: "Bank", date: now, mailID: "a/INBOX/1")
        let g = Glance(unread: 1, mails: [], code: code, events: [])
        #expect(g.code(at: now.addingTimeInterval(9 * 60)) == code)
        #expect(g.code(at: now.addingTimeInterval(10 * 60)) == nil)
        #expect(g.codeExpiry == now.addingTimeInterval(600))
    }

    @Test func eventsStillToComeAllDayFirst() {
        let past = Glance.Event(id: "p", title: "Done", start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600), allDay: false)
        let later = Glance.Event(id: "l", title: "Later", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200), allDay: false)
        let day = Glance.Event(id: "d", title: "Holiday", start: now.addingTimeInterval(-36000), end: now.addingTimeInterval(36000), allDay: true)
        let g = Glance(unread: 0, mails: [], code: nil, events: [later, past, day])
        #expect(g.events(after: now).map(\.id) == ["d", "l"])
    }

    @Test func widgetsGetNoMailText() {
        let g = Glance(unread: 2, mails: [mail(1), mail(2)], code: nil, events: [])
        #expect(g.withoutText.mails.allSatisfy { $0.text == nil })
        #expect(g.withoutText.mails.map(\.subject) == g.mails.map(\.subject))
    }

    @Test func savedOnlyWhenChanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Glance.json")
        let g = Glance(unread: 1, mails: [mail(1)], code: nil, events: [])
        #expect(g.save(to: url))
        #expect(!g.save(to: url))
        #expect(Glance.load(from: url) == g)
    }
}
