import Foundation

/// Send Later's quick choices, the same on the Mac and the iPhone. There's no Inbox server, so a
/// scheduled mail waits in this device's Outbox and goes when Inbox runs at (or after) that time.
public enum SendLater {
    public struct Choice: Sendable, Equatable {
        /// English; the apps translate it.
        public let title: String
        public let date: Date
    }

    public static func choices(now: Date = Date(), calendar cal: Calendar = .current) -> [Choice] {
        func at(_ hour: Int, daysFrom days: Int) -> Date {
            cal.date(bySettingHour: hour, minute: 0, second: 0, of: cal.date(byAdding: .day, value: days, to: now)!)!
        }
        var out = [Choice(title: "In an hour", date: now.addingTimeInterval(3600))]
        if cal.component(.hour, from: now) < 17 { out.append(Choice(title: "This evening, 18:00", date: at(18, daysFrom: 0))) }
        out.append(Choice(title: "Tomorrow morning, 8:00", date: at(8, daysFrom: 1)))
        let monday = cal.nextDate(after: now, matching: DateComponents(hour: 8, minute: 0, weekday: 2), matchingPolicy: .nextTime)!
        out.append(Choice(title: "Monday morning, 8:00", date: monday))
        return out
    }
}
