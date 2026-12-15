import Foundation
import Testing
@testable import InboxCore

@Suite struct DateFinderTests {
    // Friday 4 December 2026, 22:20 in Berlin.
    let now = ISO8601DateFormatter().date(from: "2026-12-04T21:20:00Z")!
    var berlin: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }

    func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// The quoted history's "Am … um … UTC schrieb" is when an older mail was written, not an event.
    @Test func quotedHistoryHasNoEvents() {
        let reply = """
            Danke für den Hinweis, das hilft uns.

            Am 14. Dezember 2026 um 10:20:58 UTC schrieb Kundenservice:
            > Wir melden uns am 18. Dezember 2026 um 10:00.
            """
        #expect(DateFinder.find(in: reply, now: now, calendar: berlin).isEmpty)
        let outlook = "Passt.\n\nFrom: Mara\nSent: Monday, 14 December 2026 22:20\nSubject: Visit\n\nShall we meet on 18 December 2026 at 10:00?"
        #expect(DateFinder.find(in: outlook, now: now, calendar: berlin).isEmpty)
        let quoted = "Agreed.\n> Thursday 17 December 2026 at 15:00 works"
        #expect(DateFinder.find(in: quoted, now: now, calendar: berlin).isEmpty)
        // What's new above the quote still counts.
        let fresh = "Let's meet on 17 December 2026 at 15:00.\n\nOn 14 Dec 2026, at 10:20, Jo wrote:\n> ok"
        #expect(DateFinder.find(in: fresh, now: now, calendar: berlin).count == 1)
    }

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
        // A time after UTC is a time, not an offset: "[+-−]" read as a range took the "1" for a sign.
        #expect(DateFinder.zone(in: "UTC 15:00")?.secondsFromGMT() != 15 * 3600)
        #expect(DateFinder.zone(in: "GMT −3")?.secondsFromGMT() == -3 * 3600)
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

    /// A balance "as of" a day, a statement date, an expiry: references, not appointments.
    @Test func referenceDatesAreNotEvents() {
        #expect(DateFinder.find(in: "* Total Trip Coins as of Dec 6, 2026. Unless otherwise specified", now: now, calendar: berlin).isEmpty)
        #expect(DateFinder.find(in: "Kontostand, Stand: 7. Dezember 2026", now: now, calendar: berlin).isEmpty)
        #expect(DateFinder.find(in: "Your card expires on 20 December 2026.", now: now, calendar: berlin).isEmpty)
        #expect(DateFinder.find(in: "Invoice dated 10 December 2026", now: now, calendar: berlin).isEmpty)
        // A real appointment still counts.
        #expect(DateFinder.find(in: "See you on 10 December 2026 at 14:00", now: now, calendar: berlin).count == 1)
    }

    /// In a newsletter, a bare day is an offer or a balance; a day with a time can be an event.
    @Test func bulkMailKeepsOnlyDatesWithATime() {
        #expect(DateFinder.find(in: "Big sale on 12 December 2026!", now: now, calendar: berlin, bulk: true).isEmpty)
        #expect(DateFinder.find(in: "Big sale on 12 December 2026!", now: now, calendar: berlin).count == 1)
        #expect(DateFinder.find(in: "Webinar on 12 December 2026 at 18:00 CET", now: now, calendar: berlin, bulk: true).count == 1)
    }

    /// Opening hours and German "Hier" (here) aren't days.
    @Test func onlyTimesAndHierAreNotDates() {
        #expect(!DateFinder.hasDay("10:00-14:00"))
        #expect(!DateFinder.hasDay("Hier"))
        #expect(DateFinder.hasDay("17.12."))
        #expect(DateFinder.hasDay("Thursday at 10"))
        #expect(DateFinder.find(in: "Geöffnet 10:00-14:00. Hier klicken.", now: now, calendar: berlin).isEmpty)
    }

    @Test func timeWords() {
        #expect(DateFinder.hasTime("Thursday at 10"))
        #expect(DateFinder.hasTime("Donnerstag um 10"))
        #expect(DateFinder.hasTime("Thursday at 10:30"))
        #expect(DateFinder.hasTime("tomorrow at 3pm"))
        #expect(DateFinder.hasTime("Donnerstag um 15 Uhr"))
        #expect(!DateFinder.hasTime("on 22 December"))
    }
}
