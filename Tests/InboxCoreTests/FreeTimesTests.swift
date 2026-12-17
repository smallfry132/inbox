import Foundation
import Testing
@testable import InboxCore

@Suite struct FreeTimesTests {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }

    @Test func gapsBetweenEventsOnWorkdays() {
        // Friday 18 Dec, 10:10: from 11:00 on; the weekend skipped; Monday 21 has two meetings.
        let busy = [DateInterval(start: at(18, 13), end: at(18, 14)),
                    DateInterval(start: at(21, 9), end: at(21, 10, 30)), DateInterval(start: at(21, 12), end: at(21, 12, 20)),
                    DateInterval(start: at(21, 12, 30), end: at(21, 18))]
        let days = FreeTimes.find(busy: busy, now: at(18, 10, 10), days: 3, hours: WorkHours(start: 9, end: 18), calendar: cal)
        #expect(days.count == 3)
        #expect(days[0].slots == [DateInterval(start: at(18, 11), end: at(18, 13)), DateInterval(start: at(18, 14), end: at(18, 18))])
        #expect(cal.component(.day, from: days[1].day) == 21)
        // 12:20–12:30 is too short to offer.
        #expect(days[1].slots == [DateInterval(start: at(21, 10, 30), end: at(21, 12))])
        #expect(days[2].slots == [DateInterval(start: at(22, 9), end: at(22, 18))])
    }

    @Test func aFullDayIsSkipped() {
        let busy = [DateInterval(start: at(15, 0), end: at(16, 0))]
        let days = FreeTimes.find(busy: busy, now: at(14, 20), days: 2, hours: WorkHours(start: 9, end: 18), calendar: cal)
        #expect(days.map { cal.component(.day, from: $0.day) } == [16, 17])
    }

    @Test func writtenOut() {
        let days = [FreeTimes.Day(day: at(15, 0), slots: [DateInterval(start: at(15, 9), end: at(15, 11))])]
        let en = FreeTimes.text(days, locale: Locale(identifier: "en_GB"), zone: cal.timeZone)
        #expect(en == "Tue 15 Dec: 9:00 – 11:00 (CET)")   // the zone, for a reader elsewhere
        #expect(FreeTimes.hours(dayStart: 0, dayEnd: 24) == WorkHours(start: 9, end: 18))
        #expect(FreeTimes.hours(dayStart: 8, dayEnd: 17) == WorkHours(start: 8, end: 17))
    }

    @Test func offeredAboveSignatureAndQuote() {
        let body = "Hi Mara,\n\nthese work for me:\n\n-- \nAlex\n\nOn Mon, Dec 14 Mara wrote:\n> Hi"
        let at = FreeTimes.insertionPoint(in: body)
        #expect(body[..<at].hasSuffix("these work for me:\n"))
        #expect(FreeTimes.insertionPoint(in: "Hello") == "Hello".endIndex)
    }
}
