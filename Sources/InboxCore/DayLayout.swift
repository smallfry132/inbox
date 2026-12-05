import Foundation

/// Events of one day placed side by side where they overlap: each takes
/// the first free column of its cluster, and a cluster's events share the width.
public enum DayLayout {
    public struct Place: Equatable, Sendable { public var column: Int; public var of: Int }

    /// One place per span, in the order given.
    public static func columns(_ spans: [(start: Date, end: Date)]) -> [Place] {
        var out = [Place?](repeating: nil, count: spans.count)
        var cluster: [(index: Int, column: Int)] = [], clusterEnd = Date.distantPast
        func flush() {
            let n = (cluster.map(\.column).max() ?? 0) + 1
            for c in cluster { out[c.index] = Place(column: c.column, of: n) }
            cluster = []
        }
        for i in spans.indices.sorted(by: { spans[$0].start < spans[$1].start }) {
            let s = spans[i]
            if s.start >= clusterEnd { flush() }
            var column = 0
            while cluster.contains(where: { $0.column == column && spans[$0.index].end > s.start }) { column += 1 }
            cluster.append((i, column))
            clusterEnd = max(clusterEnd, s.end)
        }
        flush()
        return out.map { $0 ?? Place(column: 0, of: 1) }
    }
}
