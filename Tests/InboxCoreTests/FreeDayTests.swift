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

    @Test func olderFilesStillRead() throws {
        let old = #"{"unread":1,"mails":[],"events":[]}"#
        let g = try JSONDecoder().decode(Glance.self, from: Data(old.utf8))
        #expect(g.upcoming == nil && g.busyDays == nil)
    }
}
