import Foundation
import Testing
@testable import InboxCore

struct SendLaterTests {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func morningOffersTheEvening() {
        // Thursday 10 December 2026, 10:30
        let now = date(2026, 12, 10, 10, 30)
        let c = SendLater.choices(now: now, calendar: cal)
        #expect(c.map(\.title) == ["In an hour", "This evening, 18:00", "Tomorrow morning, 8:00", "Monday morning, 8:00"])
        #expect(c[0].date == now.addingTimeInterval(3600))
        #expect(c[1].date == date(2026, 12, 10, 18))
        #expect(c[2].date == date(2026, 12, 11, 8))
        #expect(c[3].date == date(2026, 12, 14, 8))
    }

    @Test func eveningSkipsIt() {
        let c = SendLater.choices(now: date(2026, 12, 10, 19), calendar: cal)
        #expect(!c.map(\.title).contains("This evening, 18:00"))
    }

    @Test func mondayIsAlwaysAhead() {
        // A Monday at 7: this Monday's 8:00 is still ahead.
        let c = SendLater.choices(now: date(2026, 12, 14, 7), calendar: cal)
        #expect(c.last?.date == date(2026, 12, 14, 8))
        // A Monday at 9: next week's.
        #expect(SendLater.choices(now: date(2026, 12, 14, 9), calendar: cal).last?.date == date(2026, 12, 21, 8))
    }
}
