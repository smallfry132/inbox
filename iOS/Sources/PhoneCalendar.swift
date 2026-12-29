import Foundation
import EventKit
import UIKit
import InboxCore

/// The iPhone's calendar: Apple Calendar's events through EventKit, read and written on this
/// iPhone only. In `-demo`, made-up events instead, so screenshots never show a real calendar.
@Observable @MainActor
final class PhoneCalendar {
    /// One event as the screens need it; an EKEvent behind it unless it's demo.
    struct Event: Identifiable, Hashable {
        let id: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var calendar: String
        var calendarID: String
        var color: UIColor
        var location: String?
        var url: URL?
        var notes: String?
        var repeats: String?
        var alarmMinutes: Int?
        /// Marked as free in Calendar (birthdays, holidays): it doesn't take the time.
        var free = false

        /// "From Mara's mail": written into the notes when added from a mail.
        var fromMail: String? {
            notes?.split(separator: "\n").first { $0.hasPrefix(PhoneCalendar.fromPrefix) }
                .map { String($0.dropFirst(PhoneCalendar.fromPrefix.count)) }
        }
        var join: URL? { MeetingLink.find(in: url?.absoluteString, location, notes) }
    }

    struct Group: Identifiable { let id: String; let title: String; var calendars: [Cal] }
    struct Cal: Identifiable, Hashable { let id: String; let title: String; let detail: String; var color: UIColor; let editable: Bool }

    nonisolated static let fromPrefix = "From Inbox: "
    let store = EKEventStore()
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")
    private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var asked = EKEventStore.authorizationStatus(for: .event) != .notDetermined
    private(set) var groups: [Group] = []
    private(set) var revision = 0
    /// The zone the events' times are shown in: one of `zones`, tapped among the chips; nil, yours.
    /// Until Inbox is closed: a look at a partner's day, not a setting.
    var shownZone: String?
    private var demoEvents: [Event] = []
    /// Invitations put in the calendar from this iPhone, by UID (Invitation.savedKey). Demo: in memory only.
    var saved: [String: Invitation.Saved] = ProcessInfo.processInfo.arguments.contains("-demo") ? [:]
        : (try? JSONDecoder().decode([String: Invitation.Saved].self, from: UserDefaults.standard.data(forKey: "savedInvitations") ?? Data())) ?? [:] {
        didSet { if !demo { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "savedInvitations") } }
    }

    /// Calendars turned off here, only in Inbox.
    var hidden: Set<String> = Set((UserDefaults.standard.string(forKey: "hiddenCalendars") ?? "").split(separator: ",").map(String.init)) {
        didSet { UserDefaults.standard.set(hidden.sorted().joined(separator: ","), forKey: "hiddenCalendars"); revision += 1 }
    }

    /// Other time zones shown next to yours (i7's chips), as identifiers.
    /// The demo always starts with Tokyo and New York and keeps no changes.
    var zones: [String] = (ProcessInfo.processInfo.arguments.contains("-demo") ? nil : UserDefaults.standard.string(forKey: "calendarZones"))
        .map { $0.split(separator: ",").map(String.init) } ?? ["Asia/Tokyo", "America/New_York"] {
        didSet { if !demo { UserDefaults.standard.set(zones.joined(separator: ","), forKey: "calendarZones") } }
    }

    /// Your own city in your zone (Hamburg rather than Berlin), an entry; nil: the zone's.
    var home: String? = ProcessInfo.processInfo.arguments.contains("-demo") ? nil : UserDefaults.standard.string(forKey: "homeCity") {
        didSet { if !demo { UserDefaults.standard.set(home, forKey: "homeCity") } }
    }
    /// Where you are now, as an entry.
    var here: String { Zones.here(home: home) }

    init() {
        if demo { loadDemo(); allowed = true; asked = true; return }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    func ask() async {
        guard !demo else { return }
        allowed = (try? await store.requestFullAccessToEvents()) ?? false
        asked = true
        reload()
    }

    func reload() {
        revision += 1
        guard allowed, !demo else { return }
        groups = Dictionary(grouping: store.calendars(for: .event)) { $0.source.title }
            .map { source, cals in
                Group(id: source, title: source, calendars: cals.sorted { $0.title < $1.title }.map {
                    Cal(id: $0.calendarIdentifier, title: $0.title, detail: $0.source.title, color: UIColor(cgColor: $0.cgColor), editable: $0.allowsContentModifications)
                })
            }
            .sorted { $0.title < $1.title }
    }

    /// Asked for at every draw of the strip and the day (each frame of a swipe or a pinch); EventKit took
    /// its time each time. Kept until the calendars change (`revision`).
    @ObservationIgnored private var kept: (revision: Int, events: [ClosedRange<Date>: [Event]]) = (0, [:])

    func events(from: Date, to: Date) -> [Event] {
        guard from <= to else { return [] }
        if kept.revision != revision || kept.events.count > 60 { kept = (revision, [:]) }
        if let known = kept.events[from...to] { return known }
        let found = fetch(from: from, to: to)
        kept.events[from...to] = found
        return found
    }

    private func fetch(from: Date, to: Date) -> [Event] {
        _ = revision
        if demo { return demoEvents.filter { $0.start < to && $0.end > from && !hidden.contains($0.calendarID) }.sorted { $0.start < $1.start } }
        guard allowed else { return [] }
        let cals = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: cals)).map(Self.make)
            .filter { !removing.contains($0.id) }
    }

    func days(with events: [Event]) -> Set<Date> {
        Set(events.map { Calendar.current.startOfDay(for: $0.start) })
    }

    func setColor(_ color: UIColor, of id: String) {
        if demo {
            for g in groups.indices { for c in groups[g].calendars.indices where groups[g].calendars[c].id == id { groups[g].calendars[c].color = color } }
            for e in demoEvents.indices where demoEvents[e].calendarID == id { demoEvents[e].color = color }
            revision += 1
            return
        }
        guard let cal = store.calendar(withIdentifier: id), cal.allowsContentModifications else { return }
        cal.cgColor = color.cgColor
        try? store.saveCalendar(cal, commit: true)
        reload()
    }

    /// Writable calendars, for "Add to Calendar".
    var writable: [Cal] { groups.flatMap(\.calendars).filter(\.editable) }
    var defaultCalendar: String? {
        demo ? writable.first?.id : store.defaultCalendarForNewEvents?.calendarIdentifier
    }

    /// i8 · Saved with where it came from in the notes, so the event can say "From Mara's mail".
    /// Returns the event's identifier. `recurrence`: an invitation's series.
    @discardableResult
    func add(title: String, start: Date, end: Date, allDay: Bool, zone: TimeZone?, calendar id: String?, alert: Bool, from sender: String?,
             location: String? = nil, notes more: String? = nil, url: URL? = nil, recurrence: Recurrence? = nil) throws -> String {
        // The "From Inbox:" line first: fromMail reads it from there.
        let lines = [sender.map { Self.fromPrefix + $0 }, more].compactMap { $0 }
        let notes = lines.isEmpty ? nil : lines.joined(separator: "\n")
        if demo {
            let cal = writable.first { $0.id == id } ?? writable[0]
            let event = Event(id: UUID().uuidString, title: title, start: start, end: end, allDay: allDay, calendar: cal.title, calendarID: cal.id,
                              color: cal.color, location: location, url: url, notes: notes, alarmMinutes: alert ? 15 : nil)
            demoEvents.append(event)
            revision += 1
            return event.id
        }
        let e = EKEvent(eventStore: store)
        e.title = title
        e.startDate = start
        e.endDate = end
        e.isAllDay = allDay
        if let zone { e.timeZone = zone }
        e.calendar = id.flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewEvents
        e.notes = notes
        e.location = location
        e.url = url
        if alert { e.addAlarm(EKAlarm(relativeOffset: -15 * 60)) }
        if let recurrence { e.recurrenceRules = [EKRecurrenceRule(recurrence)] }
        try store.save(e, span: .thisEvent, commit: true)
        return e.eventIdentifier ?? ""
    }

    // MARK: Invitations

    struct Refused: LocalizedError { let errorDescription: String? }

    /// Accept, Maybe, Update in Calendar: the invitation into the default calendar, or onto the
    /// event saved from it before (the whole series, or the one occurrence the mail is about).
    func keep(_ i: Invitation) async throws {
        let meaning = i.meaning(in: saved)
        guard meaning != .current, meaning != .cancellation else { return }
        if !demo, !allowed { await ask() }
        guard demo || allowed else { throw Refused(errorDescription: "Inbox needs access to Calendar to add this. You can allow it in Settings › Apps › Inbox.".ui) }
        let known = (saved[i.savedKey] ?? saved[i.uid]).flatMap { $0.removed == true ? nil : $0 }
        let alert = UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true
        if demo {
            // The demo's events don't repeat: an occurrence has nothing to go on.
            if let known, i.occurrence != nil { saved[i.savedKey] = .init(event: known.event, of: i); return }
            let old = demoEvents.first { $0.id == known?.event }
            demoEvents.removeAll { $0.id == old?.id }
            let id = try add(title: i.title, start: i.start, end: i.allDay ? max(i.start, i.lastDay ?? i.start) : i.end ?? i.start.addingTimeInterval(3600),
                             allDay: i.allDay, zone: i.zone, calendar: old?.calendarID ?? defaultCalendar, alert: alert && !i.allDay, from: nil,
                             location: i.place, notes: i.notes, url: i.join)
            saved[i.savedKey] = .init(event: id, of: i)
            return
        }
        let found = known.flatMap { store.event($0.event, at: i.occurrence) }
        // An occurrence of a series that isn't there (any more): nothing to put it on.
        if let known, found == nil, i.occurrence != nil { saved[i.savedKey] = .init(event: known.event, of: i); return }
        let e = found ?? EKEvent(eventStore: store)
        e.fill(i)
        if found == nil {
            e.calendar = store.defaultCalendarForNewEvents
            if alert, !i.allDay { e.addAlarm(EKAlarm(relativeOffset: -15 * 60)) }
        }
        try store.save(e, span: found == nil ? .thisEvent : EKEvent.span(i), commit: true)
        saved[i.savedKey] = .init(event: e.eventIdentifier ?? "", of: i)
        revision += 1
    }

    /// Decline, Remove from Calendar: the event saved from it goes (the series, or that occurrence).
    func drop(_ i: Invitation) async throws {
        guard let known = saved[i.savedKey] ?? saved[i.uid], known.removed != true else { return }
        if demo {
            if i.occurrence == nil { demoEvents.removeAll { $0.id == known.event }; revision += 1 }
        } else {
            if !allowed { await ask() }
            guard allowed else { throw Refused(errorDescription: "Inbox needs access to Calendar to add this. You can allow it in Settings › Apps › Inbox.".ui) }
            if let e = store.event(known.event, at: i.occurrence) { try store.remove(e, span: EKEvent.span(i), commit: true); revision += 1 }
        }
        saved[i.savedKey] = .init(event: known.event, of: i, removed: true)
    }

    /// The next working days' free hours, written out for a mail ("Tue 15 Dec: 9:00 – 11:00, 14:00 – 18:00").
    /// Asks for Calendar first; nil when it isn't allowed.
    func freeTimesText() async -> String? {
        if !demo, !allowed { await ask() }
        guard allowed || demo else { return nil }
        let now = Date()
        let busy = events(from: now, to: now.addingTimeInterval(21 * 86_400))
            .filter { !$0.free && !$0.allDay }.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        let d = UserDefaults.standard
        let hours = FreeTimes.hours(dayStart: d.object(forKey: "calendarDayStart") as? Int ?? 0, dayEnd: d.object(forKey: "calendarDayEnd") as? Int ?? 24)
        let days = FreeTimes.find(busy: busy, now: now, hours: hours)
        return days.isEmpty ? nil : FreeTimes.text(days)
    }

    /// "Remind Me" on a mail: a reminder in Reminders, titled with the subject, with the sender and a link back.
    /// nil when it's saved; otherwise what went wrong.
    func remind(_ m: MessageSummary, at due: Date) async -> String? {
        if demo { return nil }
        if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
            guard (try? await store.requestFullAccessToReminders()) == true else {
                return "Inbox needs access to Reminders for this. You can allow it in Settings › Apps › Inbox.".ui
            }
        }
        guard let list = store.defaultCalendarForNewReminders() else { return "There's no Reminders list to add to.".ui }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        r.title = m.subject.isEmpty ? "(no subject)".ui : m.subject
        r.notes = String(format: "From %@".ui, m.from.display + (m.from.email.isEmpty ? "" : " <\(m.from.email)>"))
        var link = URLComponents(string: "inbox://message")
        link?.queryItems = [URLQueryItem(name: "id", value: m.id)]
        r.url = link?.url
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        r.addAlarm(EKAlarm(absoluteDate: due))
        do { try store.save(r, commit: true); return nil } catch { return error.localizedDescription }
    }

    func ekEvent(_ id: String) -> EKEvent? { demo ? nil : store.event(withIdentifier: id) }

    /// The very occurrence shown (a repeating event's 3rd of March, not its first), to edit or delete.
    func occurrence(_ e: Event) -> EKEvent? {
        guard !demo, let id = e.id.split(separator: "|").first.map(String.init) else { return nil }
        let found = store.events(matching: store.predicateForEvents(withStart: e.start.addingTimeInterval(-1), end: e.end.addingTimeInterval(1), calendars: nil))
            .first { $0.calendarItemIdentifier == id && $0.startDate == e.start }
        return found ?? store.event(withIdentifier: id)
    }

    /// `future`: this and every later one of a repeating event.
    func delete(_ e: Event, future: Bool = false) throws {
        if demo { demoEvents.removeAll { $0.id == e.id }; revision += 1; return }
        guard let ek = occurrence(e) else { return }
        // Out of every list at once; EventKit's own removing (it saves and syncs) runs beside the screen.
        // On the main thread it held the calendar still until it was done.
        removing.insert(e.id)
        revision += 1
        nonisolated(unsafe) let event = ek
        nonisolated(unsafe) let store = store
        let id = e.id
        DispatchQueue.global(qos: .userInitiated).async {
            var message: String?
            do { try store.remove(event, span: future ? .futureEvents : .thisEvent, commit: true) } catch { message = error.localizedDescription }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Refused: it shows again, and the calendar says why.
                    self.removing.remove(id)
                    self.failure = message
                    self.revision += 1
                }
            }
        }
    }

    /// Events being deleted: hidden while EventKit removes them.
    @ObservationIgnored private var removing: Set<String> = []
    /// Why a delete didn't go through, for the calendar to say once.
    var failure: String?

    /// A copy at the same time, in the same calendar, with the same alert.
    func duplicate(_ e: Event) throws {
        try add(title: e.title, start: e.start, end: e.end, allDay: e.allDay, zone: nil, calendar: e.calendarID,
                alert: e.alarmMinutes != nil, from: nil, location: e.location)
        revision += 1
    }

    private static func make(_ e: EKEvent) -> Event {
        Event(id: e.calendarItemIdentifier + "|" + String(e.startDate.timeIntervalSince1970), title: e.title ?? "",
              start: e.startDate, end: e.endDate, allDay: e.isAllDay, calendar: e.calendar.title, calendarID: e.calendar.calendarIdentifier,
              color: UIColor(cgColor: e.calendar.cgColor), location: e.location, url: e.url, notes: e.notes,
              repeats: e.recurrenceRules?.first.map(describe), alarmMinutes: e.alarms?.first.map { Int(-$0.relativeOffset / 60) },
              free: e.availability == .free)
    }

    /// "Every other week", "Every day": whole phrases, so each language can word them its way.
    static func describe(_ r: EKRecurrenceRule) -> String {
        let n = r.interval
        switch r.frequency {
        case .daily: return n == 1 ? "Every day".ui : String(format: "Every %lld days".ui, n)
        case .weekly: return n == 1 ? "Every week".ui : n == 2 ? "Every other week".ui : String(format: "Every %lld weeks".ui, n)
        case .monthly: return n == 1 ? "Every month".ui : String(format: "Every %lld months".ui, n)
        case .yearly: return n == 1 ? "Every year".ui : String(format: "Every %lld years".ui, n)
        @unknown default: return ""
        }
    }

    // MARK: Demo

    private func loadDemo() {
        let work = Cal(id: "work", title: "Work", detail: "iCloud", color: UIColor(red: 0.357, green: 0.490, blue: 0.694, alpha: 1), editable: true)
        let team = Cal(id: "team", title: "Team", detail: "Gmail", color: UIColor(red: 0.690, green: 0.478, blue: 0.357, alpha: 1), editable: true)
        let personal = Cal(id: "personal", title: "Personal", detail: "iCloud", color: UIColor(red: 0.541, green: 0.604, blue: 0.357, alpha: 1), editable: true)
        let family = Cal(id: "family", title: "Family", detail: "Shared by Priya", color: UIColor(red: 0.780, green: 0.635, blue: 0.231, alpha: 1), editable: false)
        let birthdays = Cal(id: "birthdays", title: "Birthdays", detail: "From Contacts", color: UIColor(red: 0.710, green: 0.329, blue: 0.420, alpha: 1), editable: false)
        groups = [Group(id: "Work", title: "Work", calendars: [work, team]),
                  Group(id: "Personal", title: "Personal", calendars: [personal, family]),
                  Group(id: "Birthdays and holidays", title: "Birthdays and holidays", calendars: [birthdays])]
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        func at(_ day: Int, _ h: Double, _ len: Double, _ title: String, _ c: Cal, location: String? = nil, url: String? = nil, notes: String? = nil, repeats: String? = nil, allDay: Bool = false) -> Event {
            let start = cal.date(byAdding: .minute, value: Int(h * 60), to: cal.date(byAdding: .day, value: day, to: today)!)!
            return Event(id: UUID().uuidString, title: title, start: start, end: start.addingTimeInterval(len * 3600), allDay: allDay, calendar: c.title, calendarID: c.id,
                         color: c.color, location: location, url: url.flatMap(URL.init(string:)), notes: notes, repeats: repeats, alarmMinutes: 5)
        }
        demoEvents = [
            at(0, 9.5, 0.5, "Standup", team, url: "https://zoom.us/j/8812045", repeats: "Every weekday"),
            at(0, 15, 1, "Design review · Haruto, Kenji", work, url: "https://zoom.us/j/8812046", notes: Self.fromPrefix + "Haruto's mail"),
            at(0, 19, 2, "Dinner at Priya's", family, location: "Harbour Street 4"),
            at(1, 8, 0.5, "Team sync", work, url: "https://meet.google.com/abc-defg-hij", repeats: "Every other week"),
            at(1, 12.5, 1, "Lunch with Alma", personal),
            at(2, 10, 1.5, "Studio visit", work, location: "Harbour Street 12", notes: Self.fromPrefix + "Mara's mail"),
            at(3, 7, 1, "Yoga", personal, repeats: "Every week"),
            at(4, 0, 24, "Jo's birthday", birthdays, allDay: true),
            at(5, 20, 2, "Dinner at Lucía's", personal, notes: Self.fromPrefix + "Lucía's mail"),
        ]
    }
}
