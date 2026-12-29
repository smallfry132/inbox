import SwiftUI
import EventKit
import InboxCore

/// Your calendars, read through EventKit only after you ask: grouped by
/// where they live (iCloud, Google, Subscribed for holidays, Other for
/// birthdays), each with its colour, each one can be hidden.
@MainActor @Observable
final class CalendarModel {
    static let shared = CalendarModel()

    let events = EKEventStore()
    private(set) var allowed = MailStore.demo || EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var denied = !MailStore.demo && [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: .event))
    private(set) var groups: [(title: String, calendars: [EKCalendar])] = []
    private(set) var upcoming: [EKEvent] = []
    /// Goes up whenever calendars change, so the week and month ask again.
    private(set) var revision = 0
    private var shown: [EKCalendar] = []
    /// Events being deleted: hidden while EventKit removes them (see remove).
    @ObservationIgnored private var removing: Set<String> = []
    /// Why a delete didn't go through, for the calendar page to say once.
    var failure: String?
    private static func key(_ e: EKEvent) -> String { "\(e.calendarItemIdentifier)|\(e.startDate.timeIntervalSince1970)" }
    /// Calendar IDs you turned off here (only in Inbox, not in Calendar).
    var hidden: Set<String> = MailStore.demo ? [] : Set((UserDefaults.standard.string(forKey: "hiddenCalendars") ?? "").split(separator: ",").map(String.init)) {
        didSet {
            if !MailStore.demo { UserDefaults.standard.set(hidden.sorted().joined(separator: ","), forKey: "hiddenCalendars") }
            load()
        }
    }
    /// Demo mode: made-up calendars (by group) and events, in memory only. Your calendar is never read or written.
    private var demoGroups: [(title: String, calendars: [EKCalendar])] = []
    private var demoEvents: [EKEvent] = []
    /// Demo mode: its events by the ids handed out for them (they have no EventKit identifier).
    private var demoIDs: [String: EKEvent] = [:]
    /// Invitations put in the calendar from this Mac, by UID (Invitation.savedKey). Demo: in memory only.
    var saved: [String: Invitation.Saved] = MailStore.demo ? [:]
        : (try? JSONDecoder().decode([String: Invitation.Saved].self, from: UserDefaults.standard.data(forKey: "savedInvitations") ?? Data())) ?? [:] {
        didSet { if !MailStore.demo { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: "savedInvitations") } }
    }
    static let days = 30
    private var watching = false

    /// Other clocks shown beside yours, as entries ("Asia/Tokyo", "Europe/Berlin#Hamburg").
    var zones: [String] = (UserDefaults.standard.string(forKey: "calendarZones") ?? "").split(separator: ",").map(String.init) {
        didSet { UserDefaults.standard.set(zones.joined(separator: ","), forKey: "calendarZones") }
    }
    /// Your own city in your zone (Hamburg rather than Berlin); nil: the zone's.
    var home: String? = UserDefaults.standard.string(forKey: "homeCity") {
        didSet { UserDefaults.standard.set(home, forKey: "homeCity") }
    }
    /// Where you are now, as an entry.
    var here: String { Zones.here(home: home) }

    func ask() async {
        if MailStore.demo { load(); return }
        allowed = (try? await events.requestFullAccessToEvents()) ?? false
        denied = !allowed
        load()
    }

    func load() {
        if MailStore.demo { loadDemo(); return }
        guard allowed else { return }
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { _ in
                MainActor.assumeIsolated { CalendarModel.shared.load() }
            }
        }
        let calendars = events.calendars(for: .event)
        groups = Dictionary(grouping: calendars) { $0.source.title }
            .map { (title: $0.key, calendars: $0.value.sorted { $0.title < $1.title }) }
            .sorted { $0.title < $1.title }
        shown = calendars.filter { !hidden.contains($0.calendarIdentifier) }
        revision += 1
        guard !shown.isEmpty else { upcoming = []; return }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: Self.days, to: start)!
        upcoming = events.events(matching: events.predicateForEvents(withStart: start, end: end, calendars: shown))
            .filter { $0.endDate > Date() || $0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
    }

    /// Events of the shown calendars touching [start, end), earliest first.
    func events(from start: Date, to end: Date) -> [EKEvent] {
        _ = revision
        if MailStore.demo {
            return demoEvents.filter { !hidden.contains($0.calendar.calendarIdentifier) && $0.startDate < end && $0.endDate > start }
                .sorted { $0.startDate < $1.startDate }
        }
        guard allowed, !shown.isEmpty else { return [] }
        return events.events(matching: events.predicateForEvents(withStart: start, end: end, calendars: shown))
            .filter { removing.isEmpty || !removing.contains(Self.key($0)) }
            .sorted { $0.startDate < $1.startDate }
    }
}

// Writes go through here, so demo mode keeps them in memory.
extension CalendarModel {
    /// Calendars you can add to, by name.
    var writable: [EKCalendar] {
        if MailStore.demo { return demoGroups.flatMap(\.calendars).filter { $0.title != "Holidays" } }
        return events.calendars(for: .event).filter(\.allowsContentModifications).sorted { $0.title < $1.title }
    }

    var defaultCalendar: EKCalendar? { MailStore.demo ? writable.first : events.defaultCalendarForNewEvents }

    func save(_ e: EKEvent, span: EKSpan) throws {
        guard MailStore.demo else { try events.save(e, span: span, commit: true); return }
        if !demoEvents.contains(where: { $0 === e }) { demoEvents.append(e) }
        load()
    }

    func remove(_ e: EKEvent, span: EKSpan) throws {
        guard !MailStore.demo else {
            demoEvents.removeAll { $0 === e }
            load()
            return
        }
        // Out of the calendar at once; EventKit's own removing (it saves and syncs) runs beside the window.
        // On the main thread it held the calendar still until it was done.
        let key = Self.key(e)
        removing.insert(key)
        revision += 1
        nonisolated(unsafe) let event = e
        nonisolated(unsafe) let store = events
        DispatchQueue.global(qos: .userInitiated).async {
            var message: String?
            do { try store.remove(event, span: span, commit: true) } catch { message = error.localizedDescription }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Refused: it shows again, and the page says why.
                    self.removing.remove(key)
                    self.failure = message
                    self.revision += 1
                }
            }
        }
    }

    // MARK: Invitations

    struct Refused: LocalizedError { let errorDescription: String? }

    /// Adding needs only write-only access; changing or removing what was added needs Full Access
    /// (without it EventKit can't find any event, not even its own). Asked only when it's needed.
    private func access(full: Bool) async throws {
        if MailStore.demo { return }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess || (!full && status == .writeOnly) { return }
        let ok = full ? (try? await events.requestFullAccessToEvents()) ?? false : (try? await events.requestWriteOnlyAccessToEvents()) ?? false
        if full, ok { allowed = true; denied = false; load() }
        guard ok else {
            throw Refused(errorDescription: full
                ? "Calendar access is off for Inbox. Turn it on in System Settings › Privacy & Security › Calendars, under Full Access.".ui
                : "Inbox isn't allowed to add to Calendar. Turn it on in System Settings › Privacy & Security › Calendars.".ui)
        }
    }

    /// The event saved from an invitation (the series, or that occurrence); nil when it's gone.
    private func find(_ id: String, at occurrence: Date?) async throws -> EKEvent? {
        // The demo's events don't repeat: no occurrence to find.
        if MailStore.demo { return occurrence == nil ? demoIDs[id].flatMap { e in demoEvents.contains { $0 === e } ? e : nil } : nil }
        try await access(full: true)
        return events.event(id, at: occurrence)
    }

    /// The id kept for an event in `saved`: EventKit's, or in demo mode one handed out here.
    func remember(_ e: EKEvent) -> String {
        guard MailStore.demo else { return e.eventIdentifier ?? "" }
        if let id = demoIDs.first(where: { $0.value === e })?.key { return id }
        let id = UUID().uuidString
        demoIDs[id] = e
        return id
    }

    /// Accept, Maybe, Update in Calendar: the invitation into the default calendar, or onto the
    /// event saved from it before (the whole series, or the one occurrence the mail is about).
    func keep(_ i: Invitation) async throws {
        let meaning = i.meaning(in: saved)
        guard meaning != .current, meaning != .cancellation else { return }
        let known = (saved[i.savedKey] ?? saved[i.uid]).flatMap { $0.removed == true ? nil : $0 }
        var found: EKEvent?
        if let known { found = try await find(known.event, at: i.occurrence) }
        // An occurrence of a series that isn't there (any more): nothing to put it on.
        if let known, found == nil, i.occurrence != nil { saved[i.savedKey] = .init(event: known.event, of: i); return }
        if found == nil { try await access(full: false) }
        let event = found ?? EKEvent(eventStore: events)
        event.fill(i)
        if found == nil {
            event.calendar = defaultCalendar
            if UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true, !i.allDay { event.addAlarm(EKAlarm(relativeOffset: -15 * 60)) }
        }
        try save(event, span: found == nil ? .thisEvent : EKEvent.span(i))
        saved[i.savedKey] = .init(event: remember(event), of: i)
    }

    /// Decline, Remove from Calendar: the event saved from it goes (the series, or that occurrence).
    func drop(_ i: Invitation) async throws {
        guard let known = saved[i.savedKey] ?? saved[i.uid], known.removed != true else { return }
        if let e = try await find(known.event, at: i.occurrence) { try remove(e, span: EKEvent.span(i)) }
        saved[i.savedKey] = .init(event: known.event, of: i, removed: true)
    }

    /// Work, Home and Holidays with a week of made-up events around today.
    private func loadDemo() {
        if demoGroups.isEmpty {
            func calendar(_ title: String, _ hue: CGFloat) -> EKCalendar {
                let c = EKCalendar(for: .event, eventStore: events)
                c.title = title
                c.cgColor = NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor
                return c
            }
            let (work, home, holidays) = (calendar("Work", 0.6), calendar("Home", 0.36), calendar("Holidays", 0.08))
            demoGroups = [("iCloud", [home, work]), ("Fastmail", [holidays])]
            let today = Calendar.current.startOfDay(for: Date())
            func event(_ title: String, _ c: EKCalendar, day: Int, hour: Double, hours: Double, place: String? = nil) {
                let e = EKEvent(eventStore: events)
                e.title = title
                e.calendar = c
                e.isAllDay = hour < 0
                e.startDate = today.addingTimeInterval(Double(day) * 86_400 + max(0, hour) * 3600)
                e.endDate = e.isAllDay ? e.startDate.addingTimeInterval(86_399) : e.startDate.addingTimeInterval(hours * 3600)
                e.location = place
                demoEvents.append(e)
            }
            event("Standup", work, day: 0, hour: 9, hours: 0.5)
            event("Design review · Haruto, Kenji", work, day: 1, hour: 15, hours: 1, place: "Room 3")
            event("Studio visit", work, day: 2, hour: 10, hours: 2, place: "Studio Lindqvist")
            event("Train to Berlin", home, day: 3, hour: 8, hours: 2, place: "Hamburg Hbf")
            event("Dinner at Priya's", home, day: 4, hour: 19, hours: 3, place: "Harbour Street 4")
            event("Standup", work, day: 7, hour: 9, hours: 0.5)
            event("Yoga", home, day: -2, hour: 18, hours: 1)
            event("Winter break", holidays, day: 9, hour: -1, hours: 0)
        }
        groups = demoGroups
        revision += 1
        let start = Calendar.current.startOfDay(for: Date())
        upcoming = events(from: start, to: start.addingTimeInterval(Double(Self.days) * 86_400)).filter { $0.endDate > Date() || $0.isAllDay }
    }
}

extension EKEvent {
    /// One occurrence of a repeating event: they share their identifier.
    var occurrenceID: String { "\(calendarItemIdentifier)@\(startDate.timeIntervalSince1970)" }
}

struct CalendarPage: View {
    @State private var model = CalendarModel.shared

    var body: some View {
        Group {
            if model.allowed {
                HStack(spacing: Metrics.cardGap) {
                    CalendarList(model: model).frame(width: 240).card()
                    CalendarMain(model: model).frame(maxWidth: .infinity).card()
                }
            } else {
                ask.card()
            }
        }
        .onAppear { model.load() }
        .alert("Couldn't delete the event", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") { model.failure = nil }
        } message: { Text(model.failure ?? "") }
    }

    private var ask: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar").font(size: 34, weight: .light).foregroundStyle(Palette.muted)
            Text("Your calendars, next to your mail").font(size: 18, weight: .semibold)
            Text("Inbox reads your calendars on this Mac only to show them here. Nothing leaves it. Adding a date from a mail doesn't need this.")
                .font(size: 13).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 380)
            if model.denied {
                Text("Calendar access is off for Inbox. Turn it on in System Settings › Privacy & Security › Calendars, under Full Access.")
                    .font(size: 12).foregroundStyle(Palette.unsafe).multilineTextAlignment(.center).frame(maxWidth: 380)
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
            } else {
                Button("Show my calendars") { Task { await model.ask() } }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Each calendar with its colour and a checkbox, by account.
struct CalendarList: View {
    let model: CalendarModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.groups, id: \.title) { group in
                    Text(group.title).font(size: 11.5).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 2)
                    ForEach(group.calendars, id: \.calendarIdentifier) { c in
                        let on = !model.hidden.contains(c.calendarIdentifier)
                        Button {
                            withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.18)) {
                                if on { model.hidden.insert(c.calendarIdentifier) } else { model.hidden.remove(c.calendarIdentifier) }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(on ? Color(cgColor: c.cgColor) : .clear)
                                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(cgColor: c.cgColor), lineWidth: 1.5))
                                    .overlay { if on { Image(systemName: "checkmark").font(size: 8, weight: .bold).foregroundStyle(.white) } }
                                    .frame(width: 14, height: 14)
                                Text(c.title).lineLimit(1)
                                Spacer()
                                if let kind = Self.kind(c) { Image(systemName: kind).foregroundStyle(Palette.muted) }
                            }
                            .font(size: 13)
                            .padding(.horizontal, 10).frame(minHeight: 30).fixedSize(horizontal: false, vertical: true)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.title).accessibilityValue(on ? "Shown".ui : "Hidden".ui)
                    }
                }
                Text("Unticked calendars are hidden here only. Add or colour calendars in the Calendar app; they appear here.")
                    .font(size: 11).foregroundStyle(Palette.muted).padding(10).padding(.top, 8)
            }
            .padding(6)
        }
    }

    static func kind(_ c: EKCalendar) -> String? {
        switch c.type {
        case .birthday: "gift"
        case .subscription: "globe"
        default: c.allowsContentModifications ? nil : "lock"
        }
    }
}

/// The next 30 days, a day at a time.
struct Agenda: View {
    let model: CalendarModel

    var body: some View {
        let days = Dictionary(grouping: model.upcoming) { Calendar.current.startOfDay(for: max($0.startDate, Calendar.current.startOfDay(for: Date()))) }
        VStack(alignment: .leading, spacing: 0) {
            if model.upcoming.isEmpty {
                Text("Nothing in the next \(CalendarModel.days) days.").font(size: 13).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(days.keys.sorted(), id: \.self) { day in
                            Text(Self.dayTitle(day)).font(size: 12, weight: .semibold).foregroundStyle(Palette.muted)
                                .padding(.top, 14).padding(.bottom, 2)
                            ForEach(days[day] ?? [], id: \.occurrenceID) { EventRow(event: $0, zones: model.zones) }
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
        }
    }

    static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today".ui }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow".ui }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

struct EventRow: View {
    let event: EKEvent
    /// The other clocks, to show the event's time there too.
    var zones: [String] = []

    var body: some View {
        let join = MeetingLink.find(in: event.url?.absoluteString, event.location, event.notes)
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Color(cgColor: event.calendar.cgColor)).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if event.calendar.type == .birthday { Image(systemName: "gift").foregroundStyle(Palette.muted) }
                    Text(event.title ?? "").font(size: 13.5, weight: .medium).lineLimit(1)
                    if event.hasRecurrenceRules {
                        Image(systemName: "repeat").font(size: 10.5).foregroundStyle(Palette.muted).help("Repeats")
                    }
                }
                Text(detail).font(size: 12).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer()
            if let join {
                Button { LinkOpener.open(join) } label: { Label("Join Meeting", systemImage: "video.fill") }
                    .buttonStyle(.plain)
                    .font(size: 12, weight: .semibold)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Palette.wash, in: Capsule())
                    .help(MeetingLink.service(join))
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .modifier(EventMenu(event: event))
    }

    private var detail: String {
        var parts: [String] = []
        if event.isAllDay { parts.append("All day") }
        else {
            parts.append("\(event.startDate.formatted(date: .omitted, time: .shortened)) – \(event.endDate.formatted(date: .omitted, time: .shortened))")
            // A meeting kept in another zone: its own clock too.
            if let zone = event.timeZone, zone.secondsFromGMT(for: event.startDate) != TimeZone.current.secondsFromGMT(for: event.startDate) {
                parts.append(DateChips.written(event.startDate, in: zone))
            }
            let others = Zones.others(event.startDate, zones)
            if !others.isEmpty { parts.append(others) }
        }
        parts.append(event.calendar.title)
        if let place = event.location, !place.isEmpty, MeetingLink.find(in: place) == nil { parts.append(place) }
        return parts.joined(separator: " · ")
    }
}
