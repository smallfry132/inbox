import Testing
import Foundation
@testable import InboxCore

@Suite struct InvitationTests {
    static let outlook = """
    BEGIN:VCALENDAR\r
    METHOD:REQUEST\r
    PRODID:Microsoft Exchange Server 2010\r
    BEGIN:VTIMEZONE\r
    TZID:W. Europe Standard Time\r
    END:VTIMEZONE\r
    BEGIN:VEVENT\r
    ORGANIZER;CN="Mara Lind":mailto:mara@example.com\r
    ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION;RSVP=TRUE;CN=me@example.org:mailto:me@example.org\r
    SUMMARY;LANGUAGE=en-US:Roadmap review\\, Q1\r
    DTSTART;TZID=W. Europe Standard Time:20271217T150000\r
    DTEND;TZID=W. Europe Standard Time:20271217T160000\r
    UID:040000008200E00074C5B7101A82E008\r
    SEQUENCE:2\r
    LOCATION:https://teams.microsoft.com/l/meetup-join/abc\r
    DESCRIPTION:Line one\\nLine two that is long enough to be folded by the serv\r
     er when it writes it\r
    RRULE:FREQ=WEEKLY;BYDAY=WE\r
    BEGIN:VALARM\r
    TRIGGER:-PT15M\r
    DESCRIPTION:Reminder\r
    END:VALARM\r
    END:VEVENT\r
    END:VCALENDAR\r
    """

    @Test func readsOutlookRequest() throws {
        let i = try #require(Invitation(Self.outlook))
        #expect(i.method == .request)
        #expect(i.title == "Roadmap review, Q1")
        #expect(i.zone?.identifier == "Europe/Berlin")
        #expect(i.start == ISO8601DateFormatter().date(from: "2027-12-17T14:00:00Z"))
        #expect(i.end == ISO8601DateFormatter().date(from: "2027-12-17T15:00:00Z"))
        #expect(i.organizer == Address(name: "Mara Lind", email: "mara@example.com"))
        #expect(i.notes == "Line one\nLine two that is long enough to be folded by the server when it writes it")
        #expect(i.repeats && i.sequence == 2 && !i.allDay)
        #expect(i.wantsAnswer(from: "ME@example.org"))
        #expect(!i.wantsAnswer(from: "mara@example.com"))
        #expect(i.status(of: "me@example.org") == nil)       // NEEDS-ACTION: not answered yet
    }

    @Test func utcAllDayAndDuration() throws {
        let utc = try #require(Invitation("BEGIN:VCALENDAR\nMETHOD:PUBLISH\nBEGIN:VEVENT\nDTSTART:20271201T090000Z\nDURATION:PT1H30M\nEND:VEVENT\nEND:VCALENDAR"))
        #expect(utc.end?.timeIntervalSince(utc.start) == 5400)
        #expect(!utc.wantsAnswer(from: "me@example.org"))
        let day = try #require(Invitation("BEGIN:VEVENT\nDTSTART;VALUE=DATE:20271224\nSUMMARY:Holiday\nEND:VEVENT"))
        #expect(day.allDay)
        #expect(Invitation("BEGIN:VEVENT\nSUMMARY:no start\nEND:VEVENT") == nil)
    }

    @Test func replyCarriesOnlyMeAndCannotBeInjected() throws {
        let i = try #require(Invitation(Self.outlook))
        let reply = i.reply(from: Address(name: "Me\r\nATTENDEE:mailto:evil@x.com", email: "me@example.org"), answer: .accepted,
                            now: Date(timeIntervalSince1970: 0))
        #expect(reply.contains("METHOD:REPLY"))
        #expect(reply.contains("UID:040000008200E00074C5B7101A82E008"))
        #expect(reply.contains("SEQUENCE:2"))
        #expect(reply.contains("DTSTAMP:19700101T000000Z"))
        #expect(reply.contains("DTSTART;TZID=W. Europe Standard Time:20271217T150000"))
        #expect(reply.contains("PARTSTAT=ACCEPTED"))
        let lines = reply.components(separatedBy: "\r\n")
        #expect(lines.filter { $0.hasPrefix("ATTENDEE") }.count == 1)
        #expect(lines.allSatisfy { $0.utf8.count <= 75 })
    }

    @Test func mimeFindsTheCalendarPart() {
        let raw = Data("""
        Content-Type: multipart/alternative; boundary="b"\r
        \r
        --b\r
        Content-Type: text/plain\r
        \r
        You're invited.\r
        --b\r
        Content-Type: text/calendar; method=REQUEST; charset=utf-8\r
        \r
        \(Self.outlook)\r
        --b--\r
        """.utf8)
        let body = MIME.body(of: raw)
        #expect(body.text == "You're invited.")
        #expect(body.attachments.isEmpty)
        #expect(body.calendar.flatMap(Invitation.init)?.title == "Roadmap review, Q1")
    }

    @Test func outgoingReplyIsMultipart() throws {
        var m = OutgoingMessage(from: Address(name: "", email: "me@example.org"), to: [Address(name: "", email: "mara@example.com")],
                                subject: "Accepted: Roadmap", body: "Accepted.")
        m.calendarReply = "BEGIN:VCALENDAR\r\nMETHOD:REPLY\r\nEND:VCALENDAR\r\n"
        let text = String(decoding: try m.rfc822(), as: UTF8.self)
        #expect(text.contains("Content-Type: multipart/alternative"))
        #expect(text.contains("Content-Type: text/calendar; charset=utf-8; method=REPLY"))
        let back = MIME.body(of: try m.rfc822())
        #expect(back.text == "Accepted.")
        #expect(back.calendar?.contains("METHOD:REPLY") == true)
    }

    @Test func counterProposesTheNewTime() throws {
        let i = try #require(Invitation(Self.outlook))
        let start = ISO8601DateFormatter().date(from: "2027-12-18T09:00:00Z")!
        let ics = i.counter(from: Address(name: "Me", email: "me@example.org"), start: start, end: start.addingTimeInterval(3600),
                            comment: "Thursday is full;\nFriday works", now: Date(timeIntervalSince1970: 0))
        let lines = ics.components(separatedBy: "\r\n")
        #expect(lines.contains("METHOD:COUNTER"))
        #expect(lines.contains("UID:040000008200E00074C5B7101A82E008"))
        #expect(lines.contains("SEQUENCE:2"))
        #expect(lines.contains("DTSTART:20271218T090000Z"))
        #expect(lines.contains("DTEND:20271218T100000Z"))
        #expect(lines.contains("ORGANIZER:mailto:mara@example.com"))
        #expect(lines.contains("COMMENT:Thursday is full\\;\\nFriday works"))
        #expect(lines.filter { $0.hasPrefix("ATTENDEE") }.count == 1)
    }

    @Test func counterFromACalendarEvent() {
        let start = ISO8601DateFormatter().date(from: "2027-12-18T09:00:00Z")!
        let i = Invitation(uid: "abc@example.com", title: "Sync", start: start, end: nil, allDay: false,
                           organizer: Address(name: "", email: "boss@example.com"))
        let ics = i.counter(from: Address(name: "", email: "me@example.org"), start: start, end: start.addingTimeInterval(1800))
        #expect(ics.contains("UID:abc@example.com"))
        #expect(!ics.contains("COMMENT"))
        var m = OutgoingMessage(from: Address(name: "", email: "me@example.org"), to: [Address(name: "", email: "boss@example.com")],
                                subject: "New Time Proposed: Sync", body: "How about this?")
        m.calendarReply = ics
        #expect(String(decoding: (try? m.rfc822()) ?? Data(), as: UTF8.self).contains("method=COUNTER"))
    }
}

extension InvitationTests {
    static func ics(_ lines: String, zone: String = "") -> String {
        "BEGIN:VCALENDAR\nMETHOD:REQUEST\n\(zone)BEGIN:VEVENT\nUID:1\nSUMMARY:Sync\n\(lines)\nEND:VEVENT\nEND:VCALENDAR\n"
    }
    func utc(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }

    /// Outlook's Windows zone names beyond the common few, its legacy "(UTC+01:00) …" names, and its own VTIMEZONE.
    @Test func outlookZones() throws {
        let israel = try #require(Invitation(Self.ics("DTSTART;TZID=Israel Standard Time:20271217T150000")))
        #expect(israel.zone?.identifier == "Asia/Jerusalem" && israel.start == utc("2027-12-17T13:00:00Z"))
        let legacy = try #require(Invitation(Self.ics("DTSTART;TZID=\"(UTC+01:00) Amsterdam, Berlin, Bern, Rome, Stockholm, Vienna\":20271217T150000")))
        #expect(legacy.start == utc("2027-12-17T14:00:00Z") && legacy.zone != nil)
        let own = "BEGIN:VTIMEZONE\nTZID:Custom Zone\nBEGIN:DAYLIGHT\nTZOFFSETTO:+0630\nEND:DAYLIGHT\nBEGIN:STANDARD\nTZOFFSETTO:+0530\nEND:STANDARD\nEND:VTIMEZONE\n"
        let custom = try #require(Invitation(Self.ics("DTSTART;TZID=Custom Zone:20271217T150000", zone: own)))
        #expect(custom.start == utc("2027-12-17T09:30:00Z"))
        #expect(Invitation.windows.values.filter { TimeZone(identifier: $0) == nil }.isEmpty)
    }

    /// DTEND of an all-day event is the day after (RFC 5545): a one-day event stays one day.
    @Test func allDayEndIsExclusive() throws {
        let i = try #require(Invitation(Self.ics("DTSTART;VALUE=DATE:20261228\nDTEND;VALUE=DATE:20261229")))
        let last = try #require(i.lastDay)
        #expect(i.allDay && Calendar.current.isDate(last, inSameDayAs: i.start))
        let two = try #require(Invitation(Self.ics("DTSTART;VALUE=DATE:20261228\nDTEND;VALUE=DATE:20261230")))
        let twoLast = try #require(two.lastDay)
        #expect(Calendar.current.component(.day, from: twoLast) == 29)
        let timed = try #require(Invitation(Self.ics("DTSTART:20261228T100000Z\nDTEND:20261228T110000Z")))
        #expect(timed.lastDay == timed.end)
    }

    /// The call link where Teams, Google and Outlook's HTML put it, when nothing else names it.
    @Test func joinLinkFromExtensions() throws {
        let teams = try #require(Invitation(Self.ics("DTSTART:20271217T150000Z\nURL:https://example.com/event\nX-MICROSOFT-SKYPETEAMSMEETINGURL:https://teams.microsoft.com/l/meetup-join/19%3ameeting/0")))
        #expect(teams.join?.host == "teams.microsoft.com")
        let google = try #require(Invitation(Self.ics("DTSTART:20271217T150000Z\nX-GOOGLE-CONFERENCE:https://meet.google.com/abc-defg-hij")))
        #expect(google.join?.host == "meet.google.com")
        let html = try #require(Invitation(Self.ics("DTSTART:20271217T150000Z\nX-ALT-DESC;FMTTYPE=text/html:<a href=\"https://us02web.zoom.us/j/123\">Join</a>")))
        #expect(html.join?.path == "/j/123")
        let outlook = try #require(Invitation(Self.outlook))
        #expect(outlook.join?.host == "teams.microsoft.com")
        #expect(outlook.place == nil)   // the location was only the Teams link
    }
}
