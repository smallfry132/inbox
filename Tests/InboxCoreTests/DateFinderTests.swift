import Foundation
import Testing
@testable import InboxCore

@Suite struct DateFinderTests {
    // Friday 4 December 2026, 22:20 in Berlin.
    let now = ISO8601DateFormatter().date(from: "2026-12-04T21:20:00Z")!
    var berlin: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }

    func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func zonesWrittenAfterTheDateWin() {
        let found = DateFinder.find(in: "Could we do the review on 17 December 2026 at 15:00 Tokyo time? Thanks", now: now, calendar: berlin)
        #expect(found.count == 1)
        #expect(found.first?.start == utc("2026-12-17T06:00:00Z"))   // 15:00 JST
        #expect(found.first?.zone?.identifier == "Asia/Tokyo")
        #expect(found.first?.allDay == false)
    }

    @Test func abbreviationsAndOffsets() {
        #expect(DateFinder.zone(in: "at 10:30 CET")?.identifier == "Europe/Berlin")
        #expect(DateFinder.zone(in: "15:00 UTC+9")?.secondsFromGMT() == 9 * 3600)
        #expect(DateFinder.zone(in: "9am GMT-5:30")?.secondsFromGMT() == -(5 * 3600 + 1800))
        #expect(DateFinder.zone(in: "meet at the CAFE") == nil)          // capitals that aren't a zone
        #expect(DateFinder.zone(in: "Tokyo is nice") == nil)             // a city, but not "time"
    }

    @Test func dateWithoutTimeIsAllDay() {
        let found = DateFinder.find(in: "Please send the slides by 22 December 2026.", now: now, calendar: berlin)
        #expect(found.first?.allDay == true)
    }

    @Test func pastDatesAreLeftOut() {
        #expect(DateFinder.find(in: "We met on 1 December 2026 at 10:00.", now: now, calendar: berlin).isEmpty)
    }

    /// "until 31 December" is an offer ending, not something on that day.
    @Test func deadlinesAreNotEvents() {
        #expect(DateFinder.find(in: "Use your voucher until 31 December and get 20% off.", now: now, calendar: berlin).isEmpty)
        #expect(DateFinder.find(in: "Gültig bis 31. Dezember.", now: now, calendar: berlin).isEmpty)
    }

    @Test func timeWords() {
        #expect(DateFinder.hasTime("Thursday at 10:30"))
        #expect(DateFinder.hasTime("tomorrow at 3pm"))
        #expect(DateFinder.hasTime("Donnerstag um 15 Uhr"))
        #expect(!DateFinder.hasTime("on 22 December"))
    }
}
