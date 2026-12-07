import SwiftUI
import EventKit
import EventKitUI
import InboxCore

/// i7 · The week (or the month) on top, the day's events below, each with the time in your other zones.
struct CalendarTab: View {
    @Environment(PhoneCalendar.self) private var calendar
    /// iPhone: the menu at the top left and the bottom bar (PhoneShell); iPad: its toolbar.
    var bar = false
    @AppStorage("calendarMonth") private var month = false
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var adding = false
    @State private var showingCalendars = false
    @State private var showingZones = false
    private var cal: Calendar { Calendar.current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if month { MonthGrid(day: $day) } else { WeekStrip(day: $day) }
                    ZoneChips()
                    if !calendar.allowed {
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
            .navigationTitle(day.formatted(.dateTime.month(.wide)))
            .navigationDestination(for: PhoneCalendar.Event.self) { EventDetail(event: $0) }
            .toolbar {
                if bar {
                    ToolbarItem(placement: .topBarLeading) { MenuButton() }
                } else { padToolbar }
            }
            .safeAreaInset(edge: .bottom) {
                if bar {
                    BottomBar { modePicker } trailing: { BarButton(title: "New Event".ui, icon: "plus") { adding = true } }
                }
            }
            .sheet(isPresented: $adding) {
                AddEventSheet(proposal: .init(title: "", start: cal.date(bySettingHour: 10, minute: 0, second: 0, of: day)!, allDay: false, zone: nil, sender: nil))
            }
            .sheet(isPresented: $showingCalendars) { CalendarsView() }
            .sheet(isPresented: $showingZones) { ZonesView() }
        }
    }

    /// Today · Week · Month, in the bar's middle.
    private var modePicker: some View {
        HStack(spacing: 2) {
            mode("Today".ui, on: false) { withAnimation(.snappy) { day = cal.startOfDay(for: Date()) } }
            mode("Week".ui, on: !month) { withAnimation(.snappy) { month = false } }
            mode("Month".ui, on: month) { withAnimation(.snappy) { month = true } }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func mode(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                .frame(maxWidth: .infinity).frame(height: 42)
                .background(on ? Color.primary.opacity(0.12) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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

/// The month: a dot under days with events, today green, the chosen day filled; swipe for the
/// next or previous month, tap a day for its events below.
struct MonthGrid: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Binding var day: Date
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let month = cal.dateInterval(of: .month, for: day)!
        let lead = (cal.component(.weekday, from: month.start) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: day)!.count
        let days = (0..<count).map { cal.date(byAdding: .day, value: $0, to: month.start)! }
        let busy = calendar.days(with: calendar.events(from: month.start, to: month.end))
        let symbols = Array(cal.veryShortStandaloneWeekdaySymbols[(cal.firstWeekday - 1)...] + cal.veryShortStandaloneWeekdaySymbols[..<(cal.firstWeekday - 1)])
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 48) }
                ForEach(days, id: \.self) { d in
                    let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
                    Button { withAnimation(.snappy) { day = d } } label: {
                        VStack(spacing: 3) {
                            Text(d.formatted(.dateTime.day())).font(.system(size: 17, weight: on || today ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(on ? Ink.onInk : today ? Ink.safe : Ink.ink)
                                .frame(width: 36, height: 36)
                                .background(on ? Ink.ink : .clear, in: Circle())
                            Circle().fill(busy.contains(d) ? Ink.muted : .clear).frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity).frame(height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { g in
            guard abs(g.translation.width) > abs(g.translation.height) else { return }
            withAnimation(.snappy) { day = cal.date(byAdding: .month, value: g.translation.width < 0 ? 1 : -1, to: day)! }
        })
        .accessibilityAction(named: "Next month".ui) { day = cal.date(byAdding: .month, value: 1, to: day)! }
        .accessibilityAction(named: "Previous month".ui) { day = cal.date(byAdding: .month, value: -1, to: day)! }
    }
}

/// Your zone first (filled), then the others, with the time there now.
struct ZoneChips: View {
    @Environment(PhoneCalendar.self) private var calendar

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(.current, at: context.date, mine: true)
                    ForEach(calendar.zones, id: \.self) { id in
                        if let z = TimeZone(identifier: id) { chip(z, at: context.date, mine: false) }
                    }
                }
            }
        }
    }

    private func chip(_ zone: TimeZone, at date: Date, mine: Bool) -> some View {
        Text("\(Zones.city(zone)) \(Zones.time(date, in: zone))")
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 12).frame(height: 28)
            .foregroundStyle(mine ? Ink.onInk : Ink.ink)
            .background(mine ? Ink.ink : Ink.chip, in: Capsule())
            .accessibilityLabel("\(Zones.city(zone)) \(Zones.time(date, in: zone))")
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
    /// "Tokyo 15:00 · New York 01:00 · night"
    static func others(_ date: Date, _ ids: [String]) -> String {
        ids.compactMap(TimeZone.init(identifier:)).filter { $0.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) }
            .map { "\(city($0)) \(time(date, in: $0))" + (night(date, in: $0) ? " · " + "night".ui : "") }
            .joined(separator: " · ")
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
                        ForEach(calendar.zones, id: \.self) { id in
                            if let z = TimeZone(identifier: id) {
                                Divider().overlay(Ink.hairline)
                                row(Zones.city(z), Zones.time(event.start, in: z) + (Zones.night(event.start, in: z) ? " · " + "night".ui : ""))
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

/// Your other time zones: shown on the chips, the cards and the events.
struct ZonesView: View {
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(Zones.city(.current)) · \("this iPhone".ui)").foregroundStyle(Ink.muted)
                    ForEach(calendar.zones, id: \.self) { id in
                        let city = TimeZone(identifier: id).map(Zones.city) ?? id
                        HStack {
                            Text(city)
                            Spacer()
                            Button(role: .destructive) { withAnimation { calendar.zones.removeAll { $0 == id } } } label: {
                                Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(.white, .red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: "Remove %@".ui, city))
                        }
                    }
                } header: { Text("Shown".ui) }
                if !query.isEmpty {
                    Section("Add".ui) {
                        ForEach(matches, id: \.self) { id in
                            Button { calendar.zones.append(id); query = "" } label: {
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
            .searchable(text: $query, prompt: "Add a city or zone".ui)
            .navigationTitle("Time zones".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        }
    }

    private var matches: [String] {
        // City, country ("Vietnam", "China"), zone name, in this language or English.
        TimeZone.knownTimeZoneIdentifiers.filter { !calendar.zones.contains($0) && ZoneCountries.matches($0, query) }.prefix(40).map { $0 }
    }
}
