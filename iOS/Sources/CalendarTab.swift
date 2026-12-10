import SwiftUI
import MapKit
import EventKit
import EventKitUI
import InboxCore

/// i7 · The week (or the month) on top, the day's events below, each with the time in your other zones.
struct CalendarTab: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(PhoneStore.self) private var store
    /// iPhone: the menu at the top left and the bottom bar (PhoneShell); iPad: its toolbar.
    var bar = false
    @AppStorage("calendarMonth") private var month = false
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var adding = false
    @State private var showingCalendars = false
    @State private var showingZones = false
    private var cal: Calendar { Calendar.current }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.calendarPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if bar {
                        header
                        // The week, or the month around it: pull down or tap the title for the month.
                        CalendarStrip(day: $day, month: $month)
                    } else {
                        WeekStrip(day: $day)
                    }
                    ZoneChips()
                    if bar, !store.calendarQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        results
                    } else if !calendar.allowed {
                        access
                    } else {
                        let events = calendar.events(from: day, to: cal.date(byAdding: .day, value: 1, to: day)!)
                        if events.isEmpty {
                            Text(String(format: "Nothing on %@.".ui, day.formatted(.dateTime.weekday(.wide))))
                                .font(.system(size: 15)).foregroundStyle(Ink.muted)
                                .frame(maxWidth: .infinity).padding(.top, 30)
                        }
                        let next = cal.isDateInToday(day) ? events.first { !$0.allDay && $0.end > Date() }?.id : nil
                        ForEach(events) { e in
                            NavigationLink(value: e) { EventCard(event: e, highlighted: e.id == next) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .navigationTitle(bar ? "" : day.formatted(.dateTime.month(.wide)))
            .navigationBarTitleDisplayMode(bar ? .inline : .large)
            .navigationDestination(for: PhoneCalendar.Event.self) { EventDetail(event: $0) }
            .toolbar {
                if bar {
                    ToolbarItem(placement: .topBarLeading) { MenuButton() }
                } else { padToolbar }
            }
            // New Event from the bar at the root.
            .onChange(of: store.addingEvent) { _, now in if now { adding = true; store.addingEvent = false } }
            // `-month`, `-names`: the month, with event names, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-month") { month = true }
                if args.contains("-names") { UserDefaults.standard.set(100.0, forKey: "monthRowHeight") }
            }
            .sheet(isPresented: $adding) {
                AddEventSheet(proposal: .init(title: "", start: cal.date(bySettingHour: 10, minute: 0, second: 0, of: day)!, allDay: false, zone: nil, sender: nil))
            }
            .sheet(isPresented: $showingCalendars) { CalendarsView() }
            .sheet(isPresented: $showingZones) { ZonesView() }
        }
    }

    /// The month's name: a tap opens the month or folds it back to the week. Today appears only
    /// while the week or month on screen doesn't hold it.
    private var header: some View {
        let today = Date()
        let showsToday = cal.isDate(day, equalTo: today, toGranularity: month ? .month : .weekOfYear)
        return HStack(alignment: .firstTextBaseline) {
            Button { withAnimation(CalendarStrip.fold) { month.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.formatted(.dateTime.month(.wide))).font(.system(size: 34, weight: .bold))
                    if !cal.isDate(day, equalTo: today, toGranularity: .year) {
                        Text(day.formatted(.dateTime.year())).font(.system(size: 34, weight: .bold)).foregroundStyle(Ink.muted)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.muted)
                        .rotationEffect(.degrees(month ? 180 : 0))
                }
                .foregroundStyle(Ink.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityHint(month ? "Shows the week".ui : "Shows the month".ui)
            Spacer()
            if !showsToday {
                Button { withAnimation(.snappy) { day = cal.startOfDay(for: today) } } label: {
                    Text("Today".ui).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 14).frame(height: 34).background(Ink.chip, in: Capsule())
                        .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
                }
                .buttonStyle(PressStyle())
                .transition(.opacity)
            }
        }
        .padding(.top, 4)
    }

    /// Events a year back and a year ahead whose title, place or notes hold the search.
    private var results: some View {
        let q = store.calendarQuery.trimmingCharacters(in: .whitespaces)
        let now = Date()
        let hits = calendar.events(from: cal.date(byAdding: .year, value: -1, to: now)!, to: cal.date(byAdding: .year, value: 1, to: now)!)
            .filter { e in [e.title, e.location ?? "", e.notes ?? ""].contains { $0.localizedCaseInsensitiveContains(q) } }
            .prefix(80)
        let days = Dictionary(grouping: hits) { cal.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }
        return VStack(alignment: .leading, spacing: 10) {
            if hits.isEmpty {
                Text("No events found.".ui).font(.system(size: 15)).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity).padding(.top, 30)
            }
            ForEach(days, id: \.key) { d, events in
                Text(d.formatted(date: .complete, time: .omitted)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                    .padding(.top, 6)
                ForEach(events) { e in
                    NavigationLink(value: e) { EventCard(event: e, highlighted: false) }.buttonStyle(.plain)
                }
            }
        }
    }

    @ToolbarContentBuilder private var padToolbar: some ToolbarContent {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingCalendars = true } label: { Label("Calendars".ui, systemImage: "square.stack") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingZones = true } label: {
                        Label(String(format: "%lld zones".ui, calendar.zones.count + 1), systemImage: "globe").labelStyle(.titleAndIcon)
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Label("New Event".ui, systemImage: "plus") }
                }
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("See your calendars here".ui).font(.system(size: 17, weight: .semibold))
            Text("Inbox reads the calendars on this iPhone (iCloud, Google, Exchange: whatever Calendar has). Nothing leaves the iPhone.".ui)
                .font(.system(size: 14)).foregroundStyle(Ink.muted)
            if calendar.asked {
                Button("Open Settings".ui) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    .font(.system(size: 15, weight: .semibold))
            } else {
                PrimaryButton(title: "Show my calendars".ui, height: 46) { Task { await calendar.ask() } }
            }
        }
        .padding(18)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Seven days; swipe for the next or previous week, tap a day.
struct WeekStrip: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Binding var day: Date
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let start = cal.dateInterval(of: .weekOfYear, for: day)!.start
        let days = (0..<7).map { cal.date(byAdding: .day, value: $0, to: start)! }
        let busy = calendar.days(with: calendar.events(from: start, to: cal.date(byAdding: .day, value: 7, to: start)!))
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { d in
                let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
                Button { withAnimation(.snappy) { day = d } } label: {
                    VStack(spacing: 3) {
                        Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11)).foregroundStyle(on ? Ink.onInk.opacity(0.7) : Ink.muted)
                        Text(d.formatted(.dateTime.day())).font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .foregroundStyle(on ? Ink.onInk : today ? Ink.safe : Ink.ink)
                        Circle().fill(busy.contains(d) ? (on ? Ink.onInk : Ink.muted) : .clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity).frame(height: 56)
                    .background(on ? Ink.ink : Ink.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { g in
            guard abs(g.translation.width) > abs(g.translation.height) else { return }
            withAnimation(.snappy) { day = cal.date(byAdding: .weekOfYear, value: g.translation.width < 0 ? 1 : -1, to: day)! }
        })
        .accessibilityAction(named: "Next week".ui) { day = cal.date(byAdding: .weekOfYear, value: 1, to: day)! }
        .accessibilityAction(named: "Previous week".ui) { day = cal.date(byAdding: .weekOfYear, value: -1, to: day)! }
    }
}

/// The week and the month as one: every week of the month, with only the chosen day's week
/// shown in week view. Opening the month folds the other weeks out around it, closing folds them
/// away, so the week you're in stays where it is. In week view the days are the tiles of
/// WeekStrip; in the month, plain numbers. Swipe sideways for the next week or month, pull down
/// for the month and up for the week.
struct CalendarStrip: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Binding var day: Date
    @Binding var month: Bool
    /// The month's row height: pinch it open for the events' names, closed for dots, as in
    /// Calendar; remembered. 48 shows dots, from 70 the names, as many as fit.
    @AppStorage("monthRowHeight") private var rowHeight = 48.0
    @State private var pinch: Double?
    private var cal: Calendar { Calendar.current }
    private var height: Double { pinch ?? rowHeight }
    private var names: Bool { month && height >= 70 }
    /// Opening and closing the month: a soft spring, the weeks growing out of yours.
    static let fold = Animation.spring(duration: 0.45, bounce: 0.12)

    var body: some View {
        let range = cal.dateInterval(of: .month, for: day)!
        let first = cal.dateInterval(of: .weekOfYear, for: range.start)!.start
        let last = cal.dateInterval(of: .weekOfYear, for: range.end.addingTimeInterval(-1))!.start
        let weeks = stride(from: 0, through: cal.dateComponents([.weekOfYear], from: first, to: last).weekOfYear ?? 0, by: 1)
            .map { cal.date(byAdding: .weekOfYear, value: $0, to: first)! }
        let current = cal.dateInterval(of: .weekOfYear, for: day)!.start
        let shown = calendar.events(from: first, to: cal.date(byAdding: .day, value: 7, to: last)!)
        let busy = calendar.days(with: shown)
        let symbols = Array(cal.veryShortStandaloneWeekdaySymbols[(cal.firstWeekday - 1)...] + cal.veryShortStandaloneWeekdaySymbols[..<(cal.firstWeekday - 1)])
        VStack(spacing: month ? 2 : 0) {
            if month {
                HStack(spacing: 0) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                        Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted).frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                .transition(.opacity)
            }
            ForEach(weeks, id: \.self) { w in
                if month || cal.isDate(w, inSameDayAs: current) {
                    // Weeks above yours grow up out of it, weeks below grow down.
                    let above = w < current
                    HStack(spacing: month ? 0 : 6) {
                        ForEach(0..<7, id: \.self) { i in
                            let d = cal.date(byAdding: .day, value: i, to: w)!
                            if names {
                                namedCell(d, events: shown.filter { $0.start < cal.date(byAdding: .day, value: 1, to: d)! && $0.end > d },
                                          inMonth: cal.isDate(d, equalTo: day, toGranularity: .month))
                            } else {
                                cell(d, busy: busy.contains(d), inMonth: cal.isDate(d, equalTo: day, toGranularity: .month))
                            }
                        }
                    }
                    .overlay(alignment: .top) { if names { Rectangle().fill(Ink.hairline).frame(height: 1) } }
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.9, anchor: above ? .bottom : .top))
                            .combined(with: .offset(y: above ? 14 : -14)),
                        removal: .opacity.combined(with: .scale(scale: 0.95, anchor: above ? .bottom : .top))))
                }
            }
        }
        // Pinch the month: open for names, closed for dots.
        .simultaneousGesture(MagnifyGesture()
            .onChanged { g in if month { pinch = min(140, max(48, rowHeight * g.magnification)) } }
            .onEnded { _ in
                guard let p = pinch else { return }
                withAnimation(.snappy) { rowHeight = p < 60 ? 48 : max(70, p); pinch = nil }
            })
        .accessibilityAction(named: names ? "Show dots".ui : "Show event names".ui) {
            withAnimation(.snappy) { rowHeight = names ? 48 : 100 }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 20).onEnded { g in
            let dx = g.translation.width, dy = g.translation.height
            withAnimation(abs(dy) > abs(dx) ? Self.fold : .snappy) {
                if abs(dy) > abs(dx) {
                    if dy > 30 { month = true } else if dy < -30 { month = false }
                } else {
                    day = cal.date(byAdding: month ? .month : .weekOfYear, value: dx < 0 ? 1 : -1, to: day)!
                }
            }
        })
        .accessibilityAction(named: month ? "Next month".ui : "Next week".ui) {
            day = cal.date(byAdding: month ? .month : .weekOfYear, value: 1, to: day)!
        }
        .accessibilityAction(named: month ? "Previous month".ui : "Previous week".ui) {
            day = cal.date(byAdding: month ? .month : .weekOfYear, value: -1, to: day)!
        }
        .accessibilityAction(named: month ? "Show the week".ui : "Show the month".ui) { withAnimation(Self.fold) { month.toggle() } }
    }

    /// A day of the opened month: its number, then its events' names in their calendar's colour,
    /// as many as the row holds, and how many more.
    private func namedCell(_ d: Date, events: [PhoneCalendar.Event], inMonth: Bool) -> some View {
        let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
        let fit = max(1, Int((height - 30) / 15))
        let shown = events.count > fit ? fit - 1 : fit
        return Button { withAnimation(.snappy) { day = d } } label: {
            VStack(spacing: 2) {
                Text(d.formatted(.dateTime.day())).font(.system(size: 14, weight: on || today ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(on ? Ink.onInk : today ? Ink.safe : inMonth ? Ink.ink : Ink.muted)
                    .frame(width: 26, height: 26)
                    .background(on ? Ink.ink : .clear, in: Circle())
                ForEach(events.prefix(shown)) { e in
                    Text(e.title).font(.system(size: 9.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Ink.ink)
                        .padding(.horizontal, 3).frame(maxWidth: .infinity, alignment: .leading).frame(height: 13)
                        .background(Color(e.color).opacity(0.3), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
                if events.count > shown {
                    Text("+\(events.count - shown)").font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 1).padding(.top, 3)
            .frame(maxWidth: .infinity).frame(height: height, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
        .accessibilityValue(events.map(\.title).joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func cell(_ d: Date, busy: Bool, inMonth: Bool) -> some View {
        let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
        let number = on && month ? Ink.onInk : on ? Ink.onInk : today ? Ink.safe : (month && !inMonth ? Ink.muted : Ink.ink)
        return Button { withAnimation(.snappy) { day = d } } label: {
            VStack(spacing: 3) {
                if !month {
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11))
                        .foregroundStyle(on ? Ink.onInk.opacity(0.7) : Ink.muted)
                }
                Text(d.formatted(.dateTime.day())).font(.system(size: 17, weight: on || today || !month ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(number)
                    .frame(width: 36, height: month ? 36 : 22)
                    .background(on && month ? Ink.ink : .clear, in: Circle())
                Circle().fill(busy ? (on && !month ? Ink.onInk : Ink.muted) : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: month ? 48 : 56)
            .background(month ? Color.clear : (on ? Ink.ink : Ink.card), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Your zone first (filled), then the others, with the time there now.
struct ZoneChips: View {
    @Environment(PhoneCalendar.self) private var calendar

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(.current, name: Zones.short(.current), at: context.date, mine: true)
                    ForEach(calendar.zones, id: \.self) { entry in
                        if let z = Zones.zone(entry) { chip(z, name: Zones.short(entry), at: context.date, mine: false) }
                    }
                }
            }
        }
    }

    private func chip(_ zone: TimeZone, name: String, at date: Date, mine: Bool) -> some View {
        Text("\(name) \(Zones.time(date, in: zone))")
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 12).frame(height: 28)
            .foregroundStyle(mine ? Ink.onInk : Ink.ink)
            .background(mine ? Ink.ink : Ink.chip, in: Capsule())
            .accessibilityLabel("\(name) \(Zones.time(date, in: zone))")
    }
}

enum Zones {
    static func time(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }
    static func city(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }
    static func night(_ date: Date, in zone: TimeZone) -> Bool {
        var c = Calendar.current
        c.timeZone = zone
        let h = c.component(.hour, from: date)
        return h < 7 || h >= 22
    }
    /// The airports' cities (iOS/Airports.tsv), read the first time they're needed.
    static let airports: [Airport] = Bundle.main.url(forResource: "Airports", withExtension: "tsv")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(Airport.parse) ?? []

    /// For clocks side by side: the airport code ("SGN"), else the city.
    static func short(_ entry: String) -> String {
        guard let z = zone(entry) else { return name(entry) }
        return Airport.code(city: name(entry), zone: z.identifier, in: airports) ?? name(entry)
    }
    static func short(_ zone: TimeZone) -> String {
        Airport.code(city: city(zone), zone: zone.identifier, in: airports) ?? city(zone)
    }

    /// "TYO 15:00 · NYC 01:00 · night"
    static func others(_ date: Date, _ entries: [String]) -> String {
        entries.compactMap { e in zone(e).map { (short(e), $0) } }.filter { $0.1.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) }
            .map { "\($0.0) \(time(date, in: $0.1))" + (night(date, in: $0.1) ? " · " + "night".ui : "") }
            .joined(separator: " · ")
    }

    /// A shown zone: its identifier, with the city picked for it after a # ("Europe/Berlin#Hamburg").
    static func entry(_ zone: String, name: String) -> String {
        zone + "#" + name.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "#", with: " ")
    }
    static func zone(_ entry: String) -> TimeZone? {
        TimeZone(identifier: String(entry.split(separator: "#", maxSplits: 1).first ?? ""))
    }
    /// The city picked (Hamburg), else the zone's own (Berlin).
    static func name(_ entry: String) -> String {
        let parts = entry.split(separator: "#", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : zone(entry).map(city) ?? entry
    }
}

struct EventCard: View {
    @Environment(PhoneCalendar.self) private var calendar
    let event: PhoneCalendar.Event
    var highlighted = false

    var body: some View {
        let fg = highlighted ? Ink.onInk : Ink.ink, muted = highlighted ? Ink.onInk.opacity(0.7) : Ink.muted
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Color(event.color)).frame(width: 4).frame(minHeight: 36)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(fg).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(event.allDay ? "all day".ui : event.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(fg)
                }
                if !event.allDay {
                    let others = Zones.others(event.start, calendar.zones)
                    if !others.isEmpty { Text(others).font(.system(size: 12.5)).foregroundStyle(muted) }
                }
                if let from = event.fromMail {
                    Label(String(format: "From %@".ui, from), systemImage: "envelope").font(.system(size: 12.5)).foregroundStyle(muted)
                } else if let place = event.location, !place.isEmpty {
                    Label(place, systemImage: "mappin").font(.system(size: 12.5)).foregroundStyle(muted).lineLimit(1)
                }
            }
        }
        .padding(14)
        .background(highlighted ? Ink.ink : Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// i9 · One event: Join, the zones, how it repeats, where it came from; Edit in Apple's editor.
struct EventDetail: View {
    @Environment(PhoneCalendar.self) private var calendar
    let event: PhoneCalendar.Event
    @State private var editing: EKEvent?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Circle().fill(Color(event.calendar.isEmpty ? .gray : event.color)).frame(width: 10, height: 10)
                    Text(event.calendar).font(.system(size: 14)).foregroundStyle(Ink.muted)
                }
                Text(event.title).font(.system(size: 26, weight: .bold)).foregroundStyle(Ink.ink)
                Text(when).font(.system(size: 16)).foregroundStyle(Ink.body)
                if let join = event.join {
                    PrimaryButton(title: String(format: "Join in %@".ui, Self.service(join)), height: 56) { UIApplication.shared.open(join) }
                }
                if !event.allDay {
                    card {
                        row(Zones.city(.current), Zones.time(event.start, in: .current), bold: true)
                        ForEach(calendar.zones, id: \.self) { entry in
                            if let z = Zones.zone(entry) {
                                Divider().overlay(Ink.hairline)
                                row(Zones.name(entry), Zones.time(event.start, in: z) + (Zones.night(event.start, in: z) ? " · " + "night".ui : ""))
                            }
                        }
                    }
                }
                let details = detailRows
                if !details.isEmpty {
                    card {
                        ForEach(Array(details.enumerated()), id: \.offset) { i, d in
                            if i > 0 { Divider().overlay(Ink.hairline) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.0).font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
                                if let more = d.1 { Text(more).font(.system(size: 13)).foregroundStyle(Ink.muted) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !calendar.demo {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit".ui) { editing = calendar.ekEvent(String(event.id.split(separator: "|").first ?? "")) }
                }
            }
        }
        .sheet(item: Binding(get: { editing.map(EditBox.init) }, set: { editing = $0?.event })) { box in
            EventEditor(event: box.event, store: calendar.store).ignoresSafeArea()
        }
    }

    private var when: String {
        if event.allDay { return event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · " + "all day".ui }
        return event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · "
            + (event.start..<event.end).formatted(.interval.hour().minute())
    }

    private var detailRows: [(String, String?)] {
        var out: [(String, String?)] = []
        if let r = event.repeats { out.append((r, nil)) }
        if let place = event.location, !place.isEmpty { out.append((place, nil)) }
        if let join = event.join { out.append((join.host() ?? join.absoluteString, "Opens in its app".ui)) }
        if let m = event.alarmMinutes { out.append((m == 0 ? "At the start".ui : String(format: "%lld minutes before".ui, m), event.join != nil ? "The alert has a Join button".ui : nil)) }
        if let from = event.fromMail { out.append((String(format: "From %@".ui, from), "Added from Inbox".ui)) }
        return out
    }

    static func service(_ url: URL) -> String {
        let host = url.host() ?? ""
        if host.contains("zoom") { return "Zoom" }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        return host
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func row(_ name: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(name).font(.system(size: 15, weight: bold ? .semibold : .regular))
            Spacer()
            Text(value).font(.system(size: 15, weight: bold ? .semibold : .regular).monospacedDigit())
        }
        .foregroundStyle(bold ? Ink.ink : Ink.body)
        .padding(.vertical, 12)
    }

    struct EditBox: Identifiable { let event: EKEvent; var id: String { event.calendarItemIdentifier } }
}

/// Apple's own event editor: every field Calendar has, nothing to rebuild.
struct EventEditor: UIViewControllerRepresentable {
    let event: EKEvent
    let store: EKEventStore
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let vc = EKEventEditViewController()
        vc.event = event
        vc.eventStore = store
        vc.editViewDelegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) { dismiss() }
    }
}

/// i10 · Which calendars show here, and their colours (where Calendar allows changing them).
struct CalendarsView: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var calendar = calendar
        NavigationStack {
            List {
                ForEach(calendar.groups) { g in
                    Section(g.title) {
                        ForEach(g.calendars) { c in
                            let shown = !calendar.hidden.contains(c.id)
                            HStack(spacing: 12) {
                                if c.editable {
                                    ColorPicker("", selection: Binding(get: { Color(c.color) }, set: { calendar.setColor(UIColor($0), of: c.id) }), supportsOpacity: false)
                                        .labelsHidden().frame(width: 28)
                                        .accessibilityLabel(String(format: "Colour of %@".ui, c.title))
                                } else {
                                    Circle().fill(Color(c.color)).frame(width: 22, height: 22).frame(width: 28)
                                }
                                Button {
                                    if shown { calendar.hidden.insert(c.id) } else { calendar.hidden.remove(c.id) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(c.title).foregroundStyle(Ink.ink)
                                            Text(c.detail).font(.footnote).foregroundStyle(Ink.muted)
                                        }
                                        Spacer()
                                        if shown { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Ink.ink) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(shown ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Calendars".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        }
    }
}

/// Your other time zones: shown on the chips, the cards and the events. Swipe to delete (red);
/// Edit shows the handles to reorder, as in Clock. Found by airport code, city, country or zone.
struct ZonesView: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var editing = false
    /// Any town Apple Maps knows, for places without an airport of their own.
    @State private var places: [Place] = []
    struct Place: Hashable { let city: String; let country: String; let zone: String }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(Zones.city(.current)) · \(Zones.short(.current)) · \("this iPhone".ui)").foregroundStyle(Ink.muted)
                    ForEach(calendar.zones, id: \.self) { entry in
                        Text(Zones.short(entry) == Zones.name(entry) ? Zones.name(entry) : "\(Zones.name(entry)) · \(Zones.short(entry))")
                            // While reordering, only the handles: no minus beside them.
                            .deleteDisabled(editing)
                    }
                    .onDelete { calendar.zones.remove(atOffsets: $0) }
                    .onMove { calendar.zones.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("Shown".ui) }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    let cities = Airport.search(query, in: Zones.airports)
                    if !cities.isEmpty {
                        Section("Cities".ui) {
                            ForEach(cities, id: \.code) { a in
                                Button { add(Zones.entry(a.zone, name: a.city)) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(a.city).foregroundStyle(Ink.ink)
                                        Text([a.code, Locale.current.localizedString(forRegionCode: a.country) ?? a.country,
                                              TimeZone(identifier: a.zone).map { Zones.time(Date(), in: $0) } ?? ""]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(Ink.muted)
                                    }
                                }
                            }
                        }
                    }
                    let more = places.filter { p in !cities.contains { $0.zone == p.zone && $0.city == p.city } }
                    if !more.isEmpty {
                        Section("Places".ui) {
                            ForEach(more, id: \.self) { p in
                                Button { add(Zones.entry(p.zone, name: p.city)) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.city).foregroundStyle(Ink.ink)
                                        Text([Locale.current.localizedString(forRegionCode: p.country) ?? p.country,
                                              TimeZone(identifier: p.zone).map { Zones.time(Date(), in: $0) } ?? ""]
                                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(Ink.muted)
                                    }
                                }
                            }
                        }
                    }
                    let zones = matches
                    if !zones.isEmpty {
                        Section("Time zones".ui) {
                            ForEach(zones, id: \.self) { id in
                                Button { add(id) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(Zones.city(TimeZone(identifier: id)!)).foregroundStyle(Ink.ink)
                                        Text([ZoneCountries.country[id].flatMap { Locale.current.localizedString(forRegionCode: $0) }, id].compactMap { $0 }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(Ink.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .searchable(text: $query, prompt: "City, airport or zone".ui)
            .task(id: query) { await findPlaces() }
            .navigationTitle("Time zones".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editing ? "Done".ui : "Edit".ui) { withAnimation { editing.toggle() } }.disabled(calendar.zones.count < 2 && !editing)
                }
                // One Done at a time: while reordering it ends that, not the sheet.
                if !editing { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            }
        }
    }

    /// Towns from Apple Maps with their zones, a moment after typing stops; the query goes to Apple.
    private func findPlaces() async {
        places = []
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        request.resultTypes = .address
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        guard !Task.isCancelled else { return }
        var seen = Set<Place>()
        places = items.compactMap { item -> Place? in
            guard let zone = item.timeZone?.identifier, let city = item.placemark.locality ?? item.name else { return nil }
            let p = Place(city: city, country: item.placemark.isoCountryCode ?? "", zone: zone)
            return seen.insert(p).inserted ? p : nil
        }
    }

    private func add(_ entry: String) {
        if !calendar.zones.contains(entry) { calendar.zones.append(entry) }
        query = ""
    }

    private var matches: [String] {
        // City, country ("Vietnam", "China"), zone name, in this language or English.
        TimeZone.knownTimeZoneIdentifiers.filter { !calendar.zones.contains($0) && ZoneCountries.matches($0, query) }.prefix(40).map { $0 }
    }
}
