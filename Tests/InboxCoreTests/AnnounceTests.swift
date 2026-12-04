import Foundation
import CoreGraphics
import Testing
@testable import InboxCore

@Suite struct AnnounceTests {
    func m(_ uid: UInt32, ago: TimeInterval, seen: Bool = false) -> MessageSummary {
        MessageSummary(accountID: "a", uid: uid, from: Address(name: "", email: "x@y.z"), to: [], subject: "s",
                       date: Date(timeIntervalSince1970: 10_000 - ago), seen: seen, flagged: false, messageID: "")
    }
    let now = Date(timeIntervalSince1970: 10_000)

    @Test func firstSyncAnnouncesNothing() {
        #expect(Announce.news(known: [], now: [m(1, ago: 5)], at: now).isEmpty)
    }

    @Test func onlyNewUnreadAndRecent() {
        let known: Set = [m(1, ago: 5).id]
        let list = [m(1, ago: 5), m(2, ago: 10), m(3, ago: 10, seen: true), m(4, ago: 3600)]
        #expect(Announce.news(known: known, now: list, at: now).map(\.uid) == [2])
    }
}

@Suite struct IslandGeometryTests {
    // A 14" MacBook Pro at its default size: 1512 × 982, notch 185 wide, 32 tall.
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func findsTheNotch() {
        let g = IslandGeometry(screen: screen, safeTop: 32, leftArea: 663.5, rightArea: 663.5)
        #expect(g.hasNotch)
        #expect(g.notch == CGRect(x: 663.5, y: 950, width: 185, height: 32))
        #expect(g.folded.width == 335)                       // 75 either side
        #expect(g.folded.maxY == 982)                        // flush with the top
        let open = g.open(height: 70)
        #expect(open.width == 340 && open.midX == g.notch.midX && open.maxY == 982 && open.height == 102)
    }

    @Test func drawsAPillWithoutANotch() {
        let g = IslandGeometry(screen: CGRect(x: 1512, y: 0, width: 2560, height: 1440), safeTop: 0, leftArea: nil, rightArea: nil)
        #expect(!g.hasNotch)
        #expect(g.notch.midX == CGFloat(2792))
        #expect(g.notch.maxY == 1440)
    }
}
