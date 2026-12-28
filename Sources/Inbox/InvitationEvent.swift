import Foundation
import EventKit
import InboxCore

// An invitation in Calendar, shared with the iPhone (iOS/project.yml).

extension EKRecurrenceRule {
    convenience init(_ r: Recurrence) {
        let frequency: EKRecurrenceFrequency = switch r.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        let days = r.weekdays.compactMap(EKWeekday.init(rawValue:)).map(EKRecurrenceDayOfWeek.init)
        self.init(recurrenceWith: frequency, interval: r.interval, daysOfTheWeek: days.isEmpty ? nil : days, daysOfTheMonth: nil,
                  monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil,
                  end: r.count.map { EKRecurrenceEnd(occurrenceCount: $0) } ?? r.until.map { EKRecurrenceEnd(end: $0) })
    }
}

extension EKEvent {
    /// The invitation as the organizer has it now. The calendar, alerts and anything else you set stay.
    func fill(_ i: Invitation) {
        title = i.title
        isAllDay = i.allDay
        startDate = i.start
        endDate = i.allDay ? max(i.start, i.lastDay ?? i.start) : (i.end ?? i.start.addingTimeInterval(3600))
        if let zone = i.zone, !i.allDay { timeZone = zone }
        location = i.place
        url = i.join
        notes = i.notes
        // One occurrence keeps the series' rule.
        if i.occurrence == nil { recurrenceRules = i.recurrence.map { [EKRecurrenceRule($0)] } }
    }

    /// How far a change reaches: the whole series for the series, that day for an occurrence.
    static func span(_ i: Invitation) -> EKSpan { i.occurrence == nil ? .futureEvents : .thisEvent }
}

extension EKEventStore {
    /// The event saved from an invitation; for one occurrence, that one (found by the day it had).
    func event(_ id: String, at occurrence: Date?) -> EKEvent? {
        guard let series = event(withIdentifier: id) else { return nil }
        guard let occurrence else { return series }
        let week: TimeInterval = 7 * 86_400
        return events(matching: predicateForEvents(withStart: occurrence - week, end: occurrence + week, calendars: [series.calendar]))
            .first { $0.calendarItemIdentifier == series.calendarItemIdentifier && $0.occurrenceDate == occurrence }
    }
}

extension Invitation.Change {
    /// "New time: Thu 14 Jan, 14:00", "New place: Room 4".
    var text: String {
        switch self {
        case .moved(let to, let allDay):
            String(format: "New time: %@".ui, allDay ? to.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                                                     : to.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
        case .place(let place): place.map { String(format: "New place: %@".ui, $0) } ?? "No place anymore".ui
        case .title(let title): String(format: "Now called %@".ui, title)
        }
    }

    /// The changes in one line; "Changed by the organizer" when only the details did.
    static func text(_ changes: [Self]) -> String {
        changes.isEmpty ? "Changed by the organizer".ui : changes.map(\.text).joined(separator: " · ")
    }
}
