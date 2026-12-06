import Testing
@testable import InboxCore

struct ScrollHandoffTests {
    let down = -10.0, up = 10.0

    @Test func aMailThatFitsNeverScrolls() {
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, innerY: 0, innerMax: 0))
    }

    @Test func downwards() {
        // The header still shows: the reader moves first.
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 120, innerY: 0, innerMax: 5000))
        // The mail's top reached the top (or a wheel step went a little past): now it scrolls.
        #expect(ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, innerY: 0, innerMax: 5000))
        #expect(ScrollHandoff.mailTakes(deltaY: down, topBelow: -14, innerY: 2400, innerMax: 5000))
        // Its end: the reader again, for the attachments below.
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: 0, innerY: 5000, innerMax: 5000))
        #expect(!ScrollHandoff.mailTakes(deltaY: down, topBelow: -300, innerY: 5000, innerMax: 5000))
    }

    @Test func upwards() {
        // Below the mail (its top above the reader): the reader brings it back first.
        #expect(!ScrollHandoff.mailTakes(deltaY: up, topBelow: -300, innerY: 5000, innerMax: 5000))
        // The mail's top is back at the top (or a step went a little past): it scrolls back.
        #expect(ScrollHandoff.mailTakes(deltaY: up, topBelow: 0, innerY: 5000, innerMax: 5000))
        #expect(ScrollHandoff.mailTakes(deltaY: up, topBelow: 12, innerY: 3000, innerMax: 5000))
        // At its start: the reader shows the header.
        #expect(!ScrollHandoff.mailTakes(deltaY: up, topBelow: 0, innerY: 0, innerMax: 5000))
    }
}
