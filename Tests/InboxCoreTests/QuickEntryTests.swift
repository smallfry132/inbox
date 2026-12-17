import Foundation
import Testing
@testable import InboxCore

@Suite struct QuickEntryTests {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    /// Monday, 14 December 2026, 10:00 in Berlin.
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))! }

    func at(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: m, day: d, hour: h, minute: min))!
    }
    func parse(_ s: String) -> QuickEvent { QuickEntry.parse(s, now: now, calendar: cal) }

    @Test func germanSentence() {
        let e = parse("Mittagessen mit Anna Fr 13 Uhr im Café")
        #expect(e.title == "Mittagessen mit Anna")
        #expect(e.start == at(12, 18, 13) && e.end == at(12, 18, 14))
        #expect(e.location == "Café" && !e.allDay)
    }

    @Test func relativeDaysAndRanges() {
        #expect(parse("Zahnarzt morgen 9:30").start == at(12, 15, 9, 30))
        #expect(parse("Zahnarzt morgen 9:30").title == "Zahnarzt")
        let s = parse("Standup tomorrow 9-9:15am")
        #expect(s.start == at(12, 15, 9) && s.end == at(12, 15, 9, 15) && s.title == "Standup")
        let m = parse("Meeting 14-15 Uhr")
        #expect(m.start == at(12, 14, 14) && m.end == at(12, 14, 15))
        #expect(parse("Abendessen übermorgen um 19").start == at(12, 16, 19))
        #expect(parse("Review von 10 bis 11:30 am Mittwoch").end == at(12, 16, 11, 30))
        // "Uhr" after both times, or written out as hours with "h".
        for text in ["Kino 20 Uhr bis 23 Uhr", "Kino von 20 Uhr bis 23 Uhr", "Kino 20:00 Uhr - 23:00 Uhr", "Kino 20h-23h", "Kino 20 bis 23 Uhr"] {
            let k = parse(text)
            #expect(k.start == at(12, 14, 20) && k.end == at(12, 14, 23) && k.title == "Kino", "\(text)")
        }
    }

    @Test func englishWithDurationAndPlace() {
        let e = parse("Team review Thursday 3pm for 2 hours at Office")
        #expect(e.start == at(12, 17, 15) && e.end == at(12, 17, 17))
        #expect(e.title == "Team review" && e.location == "Office")
        #expect(parse("Dinner Dec 24 7pm").start == at(12, 24, 19))
        #expect(parse("Kaffee @ Blue Bottle heute 16:00").location == "Blue Bottle")
        #expect(parse("Call next Monday 10am").start == at(12, 21, 10))
        #expect(parse("Call Monday 10am").start == at(12, 14, 10))
    }

    @Test func datesWithoutTimeAreAllDay() {
        let e = parse("Geburtstag Lena 20.12.")
        #expect(e.allDay && e.start == at(12, 20) && e.title == "Geburtstag Lena")
        // Past this year: next year.
        #expect(parse("Steuer 3.4.").start == at(4, 3, year: 2027))
        #expect(parse("Konzert 5. Januar 20 Uhr").start == at(1, 5, 20, year: 2027))
    }

    @Test func aTimeAlreadyPastIsTomorrow() {
        #expect(parse("Laufen 8:00").start == at(12, 15, 8))
        #expect(parse("Laufen 18:00").start == at(12, 14, 18))
        // A range still running stays today; one already over goes to tomorrow.
        let evening = at(12, 14, 20)
        #expect(QuickEntry.parse("Kino 19 Uhr bis 23 Uhr", now: evening, calendar: cal).start == at(12, 14, 19))
        #expect(QuickEntry.parse("Party 19-1 Uhr", now: evening, calendar: cal).start == at(12, 14, 19))
        #expect(QuickEntry.parse("Kino 9 bis 11 Uhr", now: evening, calendar: cal).start == at(12, 15, 9))
    }

    @Test func plainWordsStayTitle() {
        let e = parse("Yoga")
        #expect(e.title == "Yoga" && e.start == nil && !e.understood)
        // "so" and "do" are words; only next to a time are they days.
        #expect(parse("So viel zu tun").start == nil)
        #expect(parse("Things to do").title == "Things to do")
        // A lowercase word after "in" isn't a place.
        #expect(parse("Call in morgen 9 Uhr").location == nil)
    }
}

extension QuickEntryTests {
    /// "3pm EST" is New York's 3pm, and "EST" isn't part of the title.
    @Test func writtenZone() {
        let e = parse("Call 3pm-4pm EST")
        #expect(e.title == "Call")
        #expect(e.start == ISO8601DateFormatter().date(from: "2026-12-14T20:00:00Z"))
        #expect(e.end == ISO8601DateFormatter().date(from: "2026-12-14T21:00:00Z"))
        #expect(e.zone?.identifier == "America/New_York")
        #expect(parse("Lunch at ABC 13 Uhr").zone == nil)
    }
}
