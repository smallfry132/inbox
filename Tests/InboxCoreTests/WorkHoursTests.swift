import Foundation
import Testing
@testable import InboxCore

struct WorkHoursTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()
    var day: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10))! }
    func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }

    @Test func clampsWhatIsStored() {
        #expect(WorkHours(start: -3, end: 99) == WorkHours.all)
        #expect(WorkHours(start: 18, end: 9) == WorkHours(start: 18, end: 19))
        #expect(WorkHours(start: 23, end: 23).count == 1)
    }

    @Test func sides() {
        let work = WorkHours(start: 8, end: 18)
        #expect(work.side(of: (at(6), at(7)), day: day, calendar: cal) == .before)
        #expect(work.side(of: (at(7), at(8)), day: day, calendar: cal) == .before)
        // Running into the morning: shown, from the top edge.
        #expect(work.side(of: (at(7), at(9)), day: day, calendar: cal) == .inside)
        #expect(work.side(of: (at(17.5), at(19)), day: day, calendar: cal) == .inside)
        #expect(work.side(of: (at(18), at(20)), day: day, calendar: cal) == .after)
        #expect(WorkHours.all.side(of: (at(0), at(1)), day: day, calendar: cal) == .inside)
    }
}
