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
    private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var denied = [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: .event))
    private(set) var groups: [(title: String, calendars: [EKCalendar])] = []
    private(set) var upcoming: [EKEvent] = []
    /// Calendar IDs you turned off here (only in Inbox, not in Calendar).
    var hidden: Set<String> = Set((UserDefaults.standard.string(forKey: "hiddenCalendars") ?? "").split(separator: ",").map(String.init)) {
        didSet { UserDefaults.standard.set(hidden.sorted().joined(separator: ","), forKey: "hiddenCalendars"); load() }
    }
    static let days = 30
    private var watching = false

    func ask() async {
        allowed = (try? await events.requestFullAccessToEvents()) ?? false
        denied = !allowed
        load()
    }

    func load() {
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
        let shown = calendars.filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { upcoming = []; return }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: Self.days, to: start)!
        upcoming = events.events(matching: events.predicateForEvents(withStart: start, end: end, calendars: shown))
            .filter { $0.endDate > Date() || $0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
    }
}

struct CalendarPage: View {
    @State private var model = CalendarModel.shared

    var body: some View {
        Group {
            if model.allowed {
                HStack(spacing: Metrics.cardGap) {
                    CalendarList(model: model).frame(width: 240).card()
                    Agenda(model: model).frame(maxWidth: .infinity).card()
                }
            } else {
                ask.card()
            }
        }
        .onAppear { model.load() }
    }

    private var ask: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar").font(.system(size: 34, weight: .light)).foregroundStyle(Palette.muted)
            Text("Your calendars, next to your mail").font(.system(size: 18, weight: .semibold))
            Text("Inbox reads your calendars on this Mac only to show them here. Nothing leaves it. Adding a date from a mail doesn't need this.")
                .font(.system(size: 13)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 380)
            if model.denied {
                Text("Calendar access is off for Inbox. Turn it on in System Settings › Privacy & Security › Calendars, under Full Access.")
                    .font(.system(size: 12)).foregroundStyle(Palette.unsafe).multilineTextAlignment(.center).frame(maxWidth: 380)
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
                    Text(group.title).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 2)
                    ForEach(group.calendars, id: \.calendarIdentifier) { c in
                        let on = !model.hidden.contains(c.calendarIdentifier)
                        Button {
                            if on { model.hidden.insert(c.calendarIdentifier) } else { model.hidden.remove(c.calendarIdentifier) }
                        } label: {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(on ? Color(cgColor: c.cgColor) : .clear)
                                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(cgColor: c.cgColor), lineWidth: 1.5))
                                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) } }
                                    .frame(width: 14, height: 14)
                                Text(c.title).lineLimit(1)
                                Spacer()
                                if let kind = Self.kind(c) { Image(systemName: kind).foregroundStyle(Palette.muted) }
                            }
                            .font(.system(size: 13))
                            .padding(.horizontal, 10).frame(height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(c.title), \(on ? "shown" : "hidden")")
                    }
                }
                Text("Unticked calendars are hidden here only. Add or colour calendars in the Calendar app; they appear here.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).padding(10).padding(.top, 8)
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
            HStack {
                Text("Next \(CalendarModel.days) days").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) } label: {
                    Label("Open Calendar", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 20).frame(height: Metrics.strip)
            Divider().overlay(Palette.hairline)
            if model.upcoming.isEmpty {
                Text("Nothing in the next \(CalendarModel.days) days.").font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(days.keys.sorted(), id: \.self) { day in
                            Text(Self.dayTitle(day)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                                .padding(.top, 14).padding(.bottom, 2)
                            ForEach(days[day] ?? [], id: \.calendarItemIdentifier) { EventRow(event: $0) }
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
        }
    }

    static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

struct EventRow: View {
    let event: EKEvent

    var body: some View {
        let join = MeetingLink.find(in: event.url?.absoluteString, event.location, event.notes)
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Color(cgColor: event.calendar.cgColor)).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if event.calendar.type == .birthday { Image(systemName: "gift").foregroundStyle(Palette.muted) }
                    Text(event.title ?? "").font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    if event.hasRecurrenceRules {
                        Image(systemName: "repeat").font(.system(size: 10.5)).foregroundStyle(Palette.muted).help("Repeats")
                    }
                }
                Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer()
            if let join {
                Button("Join") { NSWorkspace.shared.open(join) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Palette.wash, in: Capsule())
                    .help(join.host ?? "")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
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
        }
        parts.append(event.calendar.title)
        if let place = event.location, !place.isEmpty, MeetingLink.find(in: place) == nil { parts.append(place) }
        return parts.joined(separator: " · ")
    }
}
