import Foundation
import Testing
@testable import InboxCore

/// The calendar widget's word for a free day, and its data in older files.
@Suite struct FreeDayTests {
    @Test func aDifferentWordFromDayToDay() {
        let cal = Calendar(identifier: .gregorian)
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 14))!
        let week = (0..<7).map { Glance.freeDay(cal.date(byAdding: .day, value: $0, to: start)!, calendar: cal).title }
        #expect(Set(week).count == 7)
        #expect(Glance.freeDay(start, calendar: cal) == Glance.freeDay(start.addingTimeInterval(3600), calendar: cal))
    }

    @Test func busyDaysCoverEveryDayAnEventTouches() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func at(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        let days = Glance.daysTouched([(at(14, 22), at(16, 1)),          // over two midnights
                                    (at(18, 20), at(19, 0)),          // ends at midnight: one day
                                    (at(20, 0), at(20, 23))], calendar: cal)
        #expect(days.map { cal.component(.day, from: $0) } == [14, 15, 16, 18, 20])
    }

    @Test func olderFilesStillRead() throws {
        let old = #"{"unread":1,"mails":[],"events":[]}"#
        let g = try JSONDecoder().decode(Glance.self, from: Data(old.utf8))
        #expect(g.upcoming == nil && g.busyDays == nil)
    }
}
