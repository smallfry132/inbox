import Foundation

/// An RRULE a calendar can keep as written (EKRecurrenceRule in the apps): every n days,
/// weeks (on some weekdays), months or years, n times or until a day. Anything more
/// (the 2nd Tuesday, BYSETPOS…) is nil rather than a wrong series.
public struct Recurrence: Equatable, Sendable {
    public enum Frequency: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    public var frequency: Frequency
    public var interval = 1
    public var count: Int?
    /// The last moment an occurrence may start (a DATE UNTIL counts its whole day).
    public var until: Date?
    /// A weekly rule's days: 1 Sunday … 7 Saturday, as Calendar and EKWeekday count them.
    public var weekdays: [Int] = []
}

extension Recurrence {
    static let days = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    /// "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;UNTIL=20280131T225959Z". `start`, `zone`: the event's, to check
    /// that a BYMONTHDAY or BYMONTH (Outlook writes them) only repeat what the start says.
    public init?(_ rule: String, start: Date, zone: TimeZone? = nil, zones: [String: TimeZone] = [:]) {
        var parts: [String: String] = [:]
        for p in rule.split(separator: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2 { parts[kv[0].uppercased()] = kv[1] }
        }
        guard let f = parts["FREQ"].flatMap({ Frequency(rawValue: $0.uppercased()) }) else { return nil }
        frequency = f
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone ?? .current
        for (key, value) in parts {
            switch key {
            case "FREQ", "WKST": break
            case "INTERVAL":
                guard let n = Int(value), n > 0 else { return nil }
                interval = n
            case "COUNT":
                guard let n = Int(value), n > 0 else { return nil }
                count = n
            case "UNTIL":
                guard let d = Invitation.date(value, params: [:], zones: zones) else { return nil }
                until = d.allDay ? Calendar.current.date(byAdding: .day, value: 1, to: d.date)!.addingTimeInterval(-1) : d.date
            case "BYDAY" where f == .weekly:
                // Only plain days: "1MO" (the first Monday) is a monthly idea.
                let days = value.uppercased().split(separator: ",").map { Self.days[String($0)] }
                guard !days.isEmpty, !days.contains(nil) else { return nil }
                weekdays = days.compactMap { $0 }
            case "BYMONTHDAY" where f == .monthly || f == .yearly:
                guard Int(value) == cal.component(.day, from: start) else { return nil }
            case "BYMONTH" where f == .yearly:
                guard Int(value) == cal.component(.month, from: start) else { return nil }
            default: return nil
            }
        }
    }
}

extension Invitation {
    /// What's in the calendar from an invitation, on this device: the event, and the
    /// invitation as it was when written there.
    public struct Saved: Codable, Equatable, Sendable {
        /// EventKit's eventIdentifier (or the demo's own id).
        public var event: String
        public var sequence: Int
        public var start: Date
        public var end: Date?
        public var title: String
        public var place: String?
        /// Taken out again (declined, cancelled): a later mail of it is news only if it's newer.
        public var removed: Bool?

        public init(event: String, of i: Invitation, removed: Bool = false) {
            self.event = event
            sequence = i.sequence
            start = i.start
            end = i.end
            title = i.title
            place = i.place
            self.removed = removed ? true : nil
        }
    }

    public enum Change: Equatable, Sendable {
        case moved(to: Date, allDay: Bool)
        case place(String?)
        case title(String)
    }

    public enum Meaning: Equatable, Sendable {
        /// Not in the calendar from here (also a cancellation of something never added).
        case new
        /// Newer than what's in the calendar: what changed (empty when only the details did).
        case update([Change])
        /// The organizer cancelled what's in the calendar.
        case cancellation
        /// Nothing to do: what's in the calendar already says this, or the mail is older.
        case current
    }

    /// Where it's kept in the saved map: the UID, and for one occurrence also which.
    public var savedKey: String {
        occurrence.map { "\(uid)#\(Int($0.timeIntervalSince1970))" } ?? uid
    }

    /// What this mail means for the calendar, given what's been saved from invitations (by `savedKey`).
    public func meaning(in saved: [String: Saved]) -> Meaning {
        var known = saved[savedKey]
        // An occurrence not touched before: the series as it would have it that day.
        if known == nil, let occurrence, var series = saved[uid] {
            series.end = series.end.map { occurrence.addingTimeInterval($0.timeIntervalSince(series.start)) }
            series.start = occurrence
            known = series
        }
        guard let known, !uid.isEmpty else { return .new }
        if sequence < known.sequence { return .current }
        switch method {
        case .cancel:
            return known.removed == true ? .current : .cancellation
        case .request, .publish:
            if known.removed == true { return sequence > known.sequence ? .new : .current }
            var changes: [Change] = []
            if start != known.start || end != known.end { changes.append(.moved(to: start, allDay: allDay)) }
            if place != known.place { changes.append(.place(place)) }
            if title != known.title { changes.append(.title(title)) }
            return changes.isEmpty && sequence == known.sequence ? .current : .update(changes)
        default:
            return .current
        }
    }
}
