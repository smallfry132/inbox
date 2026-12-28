import Testing
import Foundation
@testable import InboxCore

/// Repeating invitations, several VEVENTs in one mail, and what a later mail means for the calendar.
@Suite struct InvitationCalendarTests {
    static func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    static func ics(method: String = "REQUEST", _ events: String...) -> String {
        "BEGIN:VCALENDAR\r\nMETHOD:\(method)\r\n" + events.map { "BEGIN:VEVENT\r\n\($0)\r\nEND:VEVENT\r\n" }.joined() + "END:VCALENDAR\r\n"
    }

    @Test func outlookWeeklyOnWednesdays() throws {
        let i = try #require(Invitation(InvitationTests.outlook))
        #expect(i.recurrence == Recurrence(frequency: .weekly, weekdays: [4]))
        #expect(i.exceptions.isEmpty && i.occurrence == nil)
    }

    @Test func googleEveryOtherWeekUntil() throws {
        let i = try #require(Invitation(Self.ics("UID:abc@google.com\r\nDTSTART;TZID=Europe/Berlin:20270104T100000\r\nDTEND;TZID=Europe/Berlin:20270104T103000\r\nRRULE:FREQ=WEEKLY;WKST=MO;UNTIL=20280131T225959Z;INTERVAL=2;BYDAY=MO,TH\r\nSUMMARY:1:1")))
        let r = try #require(i.recurrence)
        #expect(r.frequency == .weekly && r.interval == 2 && r.weekdays == [2, 5] && r.count == nil)
        #expect(r.until == Self.iso("2028-01-31T22:59:59Z"))
    }

    @Test func iCloudMonthlyCountAndDailyDateUntil() throws {
        let monthly = try #require(Invitation(Self.ics("UID:1\r\nDTSTART:20270115T090000Z\r\nRRULE:FREQ=MONTHLY;COUNT=6")))
        #expect(monthly.recurrence == Recurrence(frequency: .monthly, count: 6))
        // A DATE UNTIL keeps that day's occurrence.
        let daily = try #require(Invitation(Self.ics("UID:2\r\nDTSTART;VALUE=DATE:20270101\r\nRRULE:FREQ=DAILY;UNTIL=20270105")))
        let until = try #require(daily.recurrence?.until)
        #expect(Calendar.current.isDate(until, inSameDayAs: Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 5))!))
        #expect(until > Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 23))!)
    }

    @Test func outlookYearlyAndRulesACalendarCantKeep() throws {
        let yearly = try #require(Invitation(Self.ics("UID:3\r\nDTSTART:20271217T120000Z\r\nRRULE:FREQ=YEARLY;BYMONTHDAY=17;BYMONTH=12")))
        #expect(yearly.recurrence?.frequency == .yearly)
        // The third Thursday, a day the start isn't on, an unknown part: repeats, but no rule rather than a wrong one.
        for rule in ["FREQ=MONTHLY;BYDAY=3TH", "FREQ=MONTHLY;BYMONTHDAY=3", "FREQ=WEEKLY;BYSETPOS=1", "FREQ=HOURLY", "FREQ=WEEKLY;BYDAY=1MO"] {
            let i = try #require(Invitation(Self.ics("UID:4\r\nDTSTART:20271217T120000Z\r\nRRULE:\(rule)")))
            #expect(i.repeats && i.recurrence == nil, "\(rule)")
        }
    }

    @Test func exceptionBeforeTheMasterKeepsTheSeries() throws {
        let i = try #require(Invitation(Self.ics(
            "UID:series@example.com\r\nRECURRENCE-ID:20270113T140000Z\r\nDTSTART:20270114T150000Z\r\nSEQUENCE:1\r\nSUMMARY:Sync (moved)",
            "UID:series@example.com\r\nDTSTART:20270106T140000Z\r\nDTEND:20270106T150000Z\r\nRRULE:FREQ=WEEKLY\r\nSEQUENCE:1\r\nSUMMARY:Sync\r\nBEGIN:VALARM\r\nTRIGGER:-PT15M\r\nEND:VALARM",
            "UID:other@example.com\r\nRECURRENCE-ID:20270120T140000Z\r\nDTSTART:20270120T140000Z")))
        #expect(i.title == "Sync" && i.recurrence?.frequency == .weekly && i.occurrence == nil)
        #expect(i.exceptions.count == 1)
        #expect(i.exceptions.first?.occurrence == Self.iso("2027-01-13T14:00:00Z"))
        #expect(i.exceptions.first?.start == Self.iso("2027-01-14T15:00:00Z"))
        // Only an occurrence: it's what the mail is about.
        let one = try #require(Invitation(Self.ics("UID:series@example.com\r\nRECURRENCE-ID;TZID=Europe/Berlin:20270113T150000\r\nDTSTART:20270114T150000Z")))
        #expect(one.occurrence == Self.iso("2027-01-13T14:00:00Z") && one.savedKey != one.uid)
    }

    static let base = Invitation(Self.ics("UID:m@x\r\nSEQUENCE:1\r\nDTSTART:20270106T140000Z\r\nDTEND:20270106T150000Z\r\nSUMMARY:Sync\r\nLOCATION:Room 3"))!

    @Test func meaningOfALaterMail() throws {
        let saved = [Self.base.uid: Invitation.Saved(event: "E1", of: Self.base)]
        #expect(Self.base.meaning(in: [:]) == .new)
        #expect(Self.base.meaning(in: saved) == .current)
        let moved = try #require(Invitation(Self.ics("UID:m@x\r\nSEQUENCE:2\r\nDTSTART:20270107T130000Z\r\nDTEND:20270107T140000Z\r\nSUMMARY:Sync\r\nLOCATION:Room 4")))
        #expect(moved.meaning(in: saved) == .update([.moved(to: Self.iso("2027-01-07T13:00:00Z"), allDay: false), .place("Room 4")]))
        // A higher SEQUENCE for the notes alone: an update with nothing to name.
        let notes = try #require(Invitation(Self.ics("UID:m@x\r\nSEQUENCE:2\r\nDTSTART:20270106T140000Z\r\nDTEND:20270106T150000Z\r\nSUMMARY:Sync\r\nLOCATION:Room 3\r\nDESCRIPTION:Agenda")))
        #expect(notes.meaning(in: saved) == .update([]))
        // An older mail opened after the update: nothing to do.
        #expect(Self.base.meaning(in: [Self.base.uid: .init(event: "E1", of: moved)]) == .current)
    }

    @Test func cancellations() throws {
        let cancel = try #require(Invitation(Self.ics(method: "CANCEL", "UID:m@x\r\nSEQUENCE:2\r\nDTSTART:20270106T140000Z\r\nSTATUS:CANCELLED")))
        #expect(cancel.meaning(in: [:]) == .new)
        #expect(cancel.meaning(in: [Self.base.uid: .init(event: "E1", of: Self.base)]) == .cancellation)
        #expect(cancel.meaning(in: [Self.base.uid: .init(event: "E1", of: cancel, removed: true)]) == .current)
        // Invited again after declining: news only when newer.
        let removed = [Self.base.uid: Invitation.Saved(event: "E1", of: Self.base, removed: true)]
        #expect(Self.base.meaning(in: removed) == .current)
        var again = Self.base
        again.sequence = 3
        #expect(again.meaning(in: removed) == .new)
    }

    @Test func oneOccurrenceOfAKnownSeries() throws {
        let series = try #require(Invitation(Self.ics("UID:m@x\r\nSEQUENCE:1\r\nDTSTART:20270106T140000Z\r\nDTEND:20270106T150000Z\r\nRRULE:FREQ=WEEKLY\r\nSUMMARY:Sync")))
        let saved = [series.uid: Invitation.Saved(event: "E1", of: series)]
        let same = try #require(Invitation(Self.ics("UID:m@x\r\nSEQUENCE:1\r\nRECURRENCE-ID:20270113T140000Z\r\nDTSTART:20270113T140000Z\r\nDTEND:20270113T150000Z\r\nSUMMARY:Sync")))
        #expect(same.meaning(in: saved) == .current)
        let moved = try #require(Invitation(Self.ics("UID:m@x\r\nSEQUENCE:2\r\nRECURRENCE-ID:20270113T140000Z\r\nDTSTART:20270114T140000Z\r\nDTEND:20270114T150000Z\r\nSUMMARY:Sync")))
        #expect(moved.meaning(in: saved) == .update([.moved(to: Self.iso("2027-01-14T14:00:00Z"), allDay: false)]))
        // Once applied, that occurrence is current; the series isn't touched.
        var after = saved
        after[moved.savedKey] = .init(event: "E1", of: moved)
        #expect(moved.meaning(in: after) == .current && series.meaning(in: after) == .current)
        let cancelOne = try #require(Invitation(Self.ics(method: "CANCEL", "UID:m@x\r\nSEQUENCE:2\r\nRECURRENCE-ID:20270120T140000Z\r\nDTSTART:20270120T140000Z")))
        #expect(cancelOne.meaning(in: saved) == .cancellation)
    }
}
