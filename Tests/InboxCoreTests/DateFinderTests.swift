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
        let found = DateFinder.find(in: "The workshop is on 22 December 2026.", now: now, calendar: berlin)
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

extension DateFinderTests {
    func one(_ s: String, forwarded: Bool = false) -> FoundDate? {
        let found = DateFinder.find(in: s, now: now, calendar: berlin, forwarded: forwarded)
        return found.count == 1 ? found[0] : nil
    }

    /// German dates the detector doesn't read on an English Mac.
    @Test func germanDatesAndTimes() {
        #expect(one("Termin am 18.12. um 14:30 Uhr")?.start == utc("2026-12-18T13:30:00Z"))
        let range = one("morgen 10-11 Uhr")
        #expect(range?.start == utc("2026-12-05T09:00:00Z") && range?.end == utc("2026-12-05T10:00:00Z"))
        #expect(one("übermorgen um 15 Uhr")?.start == utc("2026-12-06T14:00:00Z"))
        #expect(one("Mittwoch, 23. Dezember 2026 um 9:00")?.start == utc("2026-12-23T08:00:00Z"))
        #expect(one("Am Montag, den 21.12. ab 13 Uhr")?.start == utc("2026-12-21T12:00:00Z"))
        #expect(one("Dienstag 14 Uhr MEZ")?.start == utc("2026-12-08T13:00:00Z"))
        #expect(one("Dienstag 14 Uhr MEZ")?.zone?.identifier == "Europe/Berlin")
        #expect(one("5.1. 9 Uhr")?.start == utc("2027-01-05T08:00:00Z"))
        #expect(one("18.12.2026 um 14:30 Uhr")?.start == utc("2026-12-18T13:30:00Z"))
        #expect(one("18.12.2026 um 14:30 Uhr")?.allDay == false)
        // A greeting is no day.
        #expect(DateFinder.find(in: "Guten Morgen Anna, wie geht's?", now: now, calendar: berlin).isEmpty)
        #expect(one("Guten Morgen, passt Montag um 10 Uhr?")?.start == utc("2026-12-07T09:00:00Z"))
    }

    @Test func dottedDatesAreNotTimes() {
        #expect(!DateFinder.hasTime("18.12.2026"))
        #expect(!DateFinder.hasTime("am 18.12."))
        #expect(DateFinder.hasTime("um 14.30 Uhr"))
    }

    /// A forwarded meeting keeps its date; the old mail below a reply's quote still doesn't count.
    @Test func forwardedMeetings() {
        let gmail = """
            FYI

            ---------- Forwarded message ---------
            From: Mara <mara@example.com>
            Date: Wed, 2 Dec 2026 at 09:12
            Subject: Workshop

            The workshop is on 17 December 2026 at 14:00.
            """
        #expect(one(gmail)?.start == utc("2026-12-17T13:00:00Z"))
        let outlook = """
            See below.

            From: Mara
            Sent: Wednesday, 2 December 2026 09:12
            Subject: Workshop

            The workshop is on 17 December 2026 at 14:00.

            From: Jo
            Sent: Tuesday, 1 December 2026 08:00
            Subject: Old

            Old plan: 20 December 2026 at 10:00
            """
        #expect(one(outlook, forwarded: true)?.start == utc("2026-12-17T13:00:00Z"))
        #expect(DateFinder.find(in: outlook, now: now, calendar: berlin).isEmpty)
        #expect(DateFinder.forwarded("WG: Workshop") && DateFinder.forwarded("Fwd: x") && !DateFinder.forwarded("Re: x"))
    }

    @Test func byIsADeadline() {
        #expect(DateFinder.find(in: "Please reply by Friday 18 December.", now: now, calendar: berlin).isEmpty)
    }

    /// "2:00 – 3:30 PM": an hour and a half, not one.
    @Test func rangesKeepTheirLength() {
        let pt = one("Dec 21, 2:00 – 3:30 PM PT")
        #expect(pt?.start == utc("2026-12-21T22:00:00Z") && pt?.end == utc("2026-12-21T23:30:00Z"))
        let cet = one("Join us Monday 21 December 2026, 14:00 to 15:30 (CET)")
        #expect(cet.map { $0.end?.timeIntervalSince($0.start) } == 5400)
    }

    /// One meeting in three zones is one date, on the day written after them.
    @Test func oneMeetingInSeveralZones() {
        #expect(one("10am PT / 1pm ET / 7pm CET on Monday 21 Dec")?.start == utc("2026-12-21T18:00:00Z"))
    }
}
