import Testing
@testable import InboxCore

struct ScrollHandoffTests {
    let down = -10.0, up = 10.0

    @Test func aMailThatFitsNeverScrolls() {
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, bottomAbove: 0, innerY: 0, innerMax: 0))
    }

    @Test func downwards() {
        // The header still shows: the reader moves first.
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 120, bottomAbove: -120, innerY: 0, innerMax: 5000))
        // The mail fills the reader: now it scrolls.
        #expect(ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, bottomAbove: 0, innerY: 0, innerMax: 5000))
        #expect(ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, bottomAbove: 0, innerY: 2400, innerMax: 5000))
        // Its end: the reader again, for the attachments below.
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, bottomAbove: 0, innerY: 5000, innerMax: 5000))
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: -300, bottomAbove: 300, innerY: 5000, innerMax: 5000))
    }

    @Test func upwards() {
        // Below the mail (attachments showing): the reader brings it back first.
        #expect(!ScrollHandoff.mailTakes(deltaY: up, topBelow: -300, bottomAbove: 300, innerY: 5000, innerMax: 5000))
        // The mail fills the reader again: it scrolls back to its top.
        #expect(ScrollHandoff.mailTakes(deltaY: up, topBelow: 0, bottomAbove: 0, innerY: 5000, innerMax: 5000))
        // At its top: the reader shows the header.
        #expect(!ScrollHandoff.mailTakes(deltaY: up, topBelow: 0, bottomAbove: 0, innerY: 0, innerMax: 5000))
    }
}
