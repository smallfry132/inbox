import Foundation

/// The hours the week view shows (Settings › Calendar), and which of a day's events fall
/// outside them, so they're counted at the edge instead of vanishing.
public struct WorkHours: Equatable, Sendable {
    public var start: Int
    public var end: Int

    /// 0–24 whatever is stored: at least an hour, never past midnight.
    public init(start: Int, end: Int) {
        self.start = min(max(start, 0), 23)
        self.end = min(max(end, self.start + 1), 24)
    }

    public static let all = WorkHours(start: 0, end: 24)
    public var count: Int { end - start }

    public enum Side: Equatable, Sendable { case before, inside, after }

    /// Where a span sits on the day starting at `day` (midnight).
    public func side(of span: (start: Date, end: Date), day: Date, calendar cal: Calendar = .current) -> Side {
        let from = cal.date(byAdding: .hour, value: start, to: day)!
        let to = cal.date(byAdding: .hour, value: end, to: day)!
        if span.end <= from { return .before }
        if span.start >= to { return .after }
        return .inside
    }
}
