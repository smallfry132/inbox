import Foundation
import Testing
@testable import InboxCore

@Suite struct RenewalsTests {
    let now = ISO8601DateFormatter().date(from: "2026-12-04T12:00:00Z")!

    @Test func renewalsEndsAndLastDaysToCancel() {
        #expect(Renewals.find(in: "Your Premium plan renews on 12 January 2027 for €9.99.", now: now)?.kind == .renews)
        #expect(Renewals.find(in: "Your subscription ends on 20 December 2030.", now: now)?.kind == .ends)
        #expect(Renewals.find(in: "Date of termination: 31 December 2026", now: now)?.kind == .cancelBy)
        #expect(Renewals.find(in: "Ihr Vertrag verlängert sich am 01.02.2027 automatisch um 12 Monate.", now: now)?.kind == .renews)
        #expect(Renewals.find(in: "Sie können bis zum 30. Dezember 2026 kündigen. Kündigungsfrist bis zum 30. Dezember 2026.", now: now)?.kind == .cancelBy)
        #expect(Renewals.find(in: "Next billing date: 5 January 2027", now: now)?.kind == .renews)
        #expect(Renewals.find(in: "Vertragsende: 30. Dezember 2026", now: now)?.kind == .ends)
        // Dots mean day.month: the 1st of February, not the 2nd of January.
        let feb = Renewals.find(in: "Ihr Vertrag verlängert sich am 01.02.2027 automatisch.", now: now)?.date
        #expect(feb.map { Calendar.current.component(.month, from: $0) } == 2)
        // A span's end: "ends on 20 December" is the 20th, not today. The detector reads a span from the real
        // today (it takes no other), so this date stays in the future: a past one made the test fail.
        let end = Renewals.find(in: "Your subscription ends on 20 December 2030.", now: now)?.date
        #expect(end.map { Calendar.current.component(.day, from: $0) } == 20)
    }

    @Test func ordinaryDatesAndThePastAreNot() {
        #expect(Renewals.find(in: "Let's meet on 17 December 2026 at 15:00.", now: now) == nil)
        #expect(Renewals.find(in: "Your plan renewed on 1 December 2026.", now: now) == nil)
        // Quoted history isn't this mail's news.
        #expect(Renewals.find(in: "Thanks!\n\nOn 3 Dec 2026, Shop wrote:\n> Your plan renews on 12 January 2027.", now: now) == nil)
    }
}
