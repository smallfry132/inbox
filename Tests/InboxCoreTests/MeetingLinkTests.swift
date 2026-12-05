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
        #expect(MeetingLink.find(in: "http://zoom.us/j/1") == nil)
    }
}
