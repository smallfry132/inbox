import Testing
import Foundation
@testable import InboxCore

@Suite struct DayLayoutTests {
    func at(_ h: Double) -> Date { Date(timeIntervalSince1970: h * 3600) }

    @Test func overlapsShareAlonesDont() {
        let spans = [(at(9), at(10)), (at(9.5), at(11)), (at(10), at(10.5)), (at(12), at(13))].map { (start: $0.0, end: $0.1) }
        let p = DayLayout.columns(spans)
        // 9–10 and 9:30–11 overlap; 10–10:30 reuses the first column; 12–13 is alone.
        #expect(p == [.init(column: 0, of: 2), .init(column: 1, of: 2), .init(column: 0, of: 2), .init(column: 0, of: 1)])
    }

    @Test func backToBackIsNotOverlap() {
        let p = DayLayout.columns([(start: at(9), end: at(10)), (start: at(10), end: at(11))])
        #expect(p == [.init(column: 0, of: 1), .init(column: 0, of: 1)])
        #expect(DayLayout.columns([]).isEmpty)
    }
}
