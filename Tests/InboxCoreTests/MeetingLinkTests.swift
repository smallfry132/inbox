import Testing
import Foundation
@testable import InboxCore

@Suite struct MeetingLinkTests {
    @Test func findsTheCallNotOtherLinks() {
        let notes = "Agenda: https://example.com/doc\nJoin: https://us02web.zoom.us/j/123456?pwd=abc"
        #expect(MeetingLink.find(in: nil, notes)?.host == "us02web.zoom.us")
        #expect(MeetingLink.find(in: "https://meet.google.com/abc-defg-hij")?.host == "meet.google.com")
        #expect(MeetingLink.service(URL(string: "https://us02web.zoom.us/j/1")!) == "Zoom")
        #expect(MeetingLink.service(URL(string: "https://teams.microsoft.com/l/x")!) == "Microsoft Teams")
    }

    @Test func ignoresLookalikesAndPlainHTTP() {
        #expect(MeetingLink.find(in: "https://zoom.us.evil.example/j/1") == nil)
        #expect(MeetingLink.find(in: "https://notzoom.us/j/1") == nil)
        #expect(MeetingLink.find(in: "http://zoom.us/j/1")?.absoluteString == "https://zoom.us/j/1")   // plain http: upgraded, not dropped
    }
}

extension MeetingLinkTests {
    @Test func thePathMustBeAMeeting() {
        #expect(MeetingLink.find(in: "Help: https://support.zoom.us/hc/en-us\nJoin: https://us02web.zoom.us/j/123")?.path == "/j/123")
        let teams = "Options: https://teams.microsoft.com/meetingOptions/?organizerId=1\nJoin: https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0"
        #expect(MeetingLink.find(in: teams)?.path.hasPrefix("/l/meetup-join") == true)
        #expect(MeetingLink.find(in: "https://zoom.us/pricing") == nil)
    }

    @Test func unwrapsRedirects() {
        let safe = "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2F19%253ameeting%2F0&data=x"
        #expect(MeetingLink.find(in: safe)?.host == "teams.microsoft.com")
        #expect(MeetingLink.find(in: "https://www.google.com/url?q=https://meet.google.com/abc-defg-hij&sa=D")?.host == "meet.google.com")
    }

    @Test func moreServices() {
        #expect(MeetingLink.find(in: "https://meet.goto.com/123456789")?.host == "meet.goto.com")
        #expect(MeetingLink.find(in: "https://app.zoom.com/wc/join/123")?.host == "app.zoom.com")
        #expect(MeetingLink.find(in: "https://meet.example.org/TeamStandup")?.host == "meet.example.org")
        #expect(MeetingLink.find(in: "https://jitsi.example.org/abc")?.host == "jitsi.example.org")
        #expect(MeetingLink.service(URL(string: "https://meet.goto.com/1")!) == "GoTo Meeting")
    }

    @Test func dialInLines() {
        let text = "Join: https://zoom.us/j/1\nDial-in: +49 30 1234 5678\nMeeting ID: 123 456 789\nPasscode: 4711\nAgenda: budget 2027"
        #expect(MeetingLink.dialIn(in: text) == "Dial-in: +49 30 1234 5678\nMeeting ID: 123 456 789\nPasscode: 4711")
        #expect(MeetingLink.dialIn(in: "Agenda: budget 2027") == nil)
    }
}
