import SwiftUI
import EventKit
import InboxCore

/// The calendar card: Next (the list), Week and Month, with ‹ Today ›.
struct CalendarMain: View {
    let model: CalendarModel
    @AppStorage("calendarMode") private var mode = Mode.week
    @State private var anchor = Date()
    @State private var swipes: CalendarSwipe?
    /// The event clicked last, shown in the panel on the right.
    @State private var selected: EKEvent?
    @State private var creating = false
    /// Where the next page comes from: the side you stepped to, or nowhere (a fade).
    @State private var from: Edge?
    @Environment(\.accessibilityReduceMotion) private var reduce

    enum Mode: String, CaseIterable { case next = "Next", week = "Week", month = "Month" }

    private var cal: Calendar { Calendar.current }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(size: 15, weight: .semibold).lineLimit(1)
                Spacer()
                if mode != .next {
                    HStack(spacing: 2) {
                        Door(icon: "chevron.left", help: (mode == .week ? "Previous week" : "Previous month").ui + "  ⌘←") { step(-1) }
                        Button("Today") { go(to: Date()) }.buttonStyle(.plain).font(size: 12)
                            .padding(.horizontal, 8).frame(height: Metrics.door)
                            .help("Today".ui + "  ⌘T")
                        Door(icon: "chevron.right", help: (mode == .week ? "Next week" : "Next month").ui + "  ⌘→") { step(1) }
                    }
                }
                Door(icon: "plus", help: "New event") { creating = true }
                Picker("View", selection: Binding(get: { mode }, set: { new in
                    from = nil
                    withAnimation(Motion.quick(reduce)) { mode = new }
                })) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue.ui).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .help("Next ⌘1 · Week ⌘2 · Month ⌘3".ui)
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Open Calendar").accessibilityLabel("Open Calendar")
            }
            .padding(.horizontal, 20).frame(height: Metrics.strip)
            Divider().overlay(Palette.hairline)
            ZoneStrip(model: model)
            Divider().overlay(Palette.hairline)
            // Each week or month is its own page: stepping slides it in from that side.
            Group {
                switch mode {
                case .next: Agenda(model: model)
                case .week: WeekGrid(model: model, start: weekStart, selected: $selected)
                case .month: MonthGrid(model: model, month: anchor, selected: $selected) { day in
                    from = nil
                    withAnimation(Motion.quick(reduce)) { anchor = day; mode = .week }
                }
                }
            }
            .id(page)
            .transition(from.map { reduce ? AnyTransition.opacity : .push(from: $0) } ?? .opacity)
            .frame(maxHeight: .infinity)
            .clipped()
        }
        // Next to the event clicked: on its right when there's room, else its left.
        .overlayPreferenceValue(SelectedEventFrame.self) { anchor in
            GeometryReader { g in
                if let e = selected, mode != .next {
                    // Where the event sits isn't always reported yet on the first click after the
                    // calendar opens; then the panel shows near the top and slides over once it is.
                    let rect = anchor.map { g[$0] } ?? CGRect(x: g.size.width / 2 - 150, y: 60, width: 0, height: 0)
                    let width: CGFloat = 300, gap: CGFloat = 8
                    let x = rect.maxX + gap + width <= g.size.width - 8 ? rect.maxX + gap : max(8, rect.minX - gap - width)
                    let y = min(max(8, rect.minY), max(8, g.size.height - 380))
                    EventDetail(event: e) { withAnimation(Motion.quick(reduce)) { selected = nil } }
                        .transition(.scale(scale: 0.96, anchor: x > rect.minX ? .leading : .trailing).combined(with: .opacity))
                        .offset(x: x, y: y)
                        .animation(Motion.glide(reduce), value: x)
                        .animation(Motion.glide(reduce), value: y)
                }
            }
        }
        .sheet(isPresented: $creating) {
            EventEditor(event: nil, suggestedStart: Calendar.current.isDate(anchor, equalTo: Date(), toGranularity: .day) ? Date() : Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: anchor) ?? anchor)
        }
        .onChange(of: mode) { selected = nil }
        .onChange(of: anchor) { selected = nil }
        // Two fingers sideways on the trackpad: the next or previous week or month.
        .onAppear {
            swipes = CalendarSwipe { step($0) }
        }
        .onDisappear { swipes = nil }
        // ⌘← / ⌘→ step, ⌘T today, as in Calendar.
        .background {
            Group {
                Button("") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("") { step(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("") { go(to: Date()) }.keyboardShortcut("t", modifiers: .command)
                Button("") { withAnimation(Motion.quick(reduce)) { selected = nil } }.keyboardShortcut(.cancelAction)
            }
            .hidden()
        }
    }

    private var weekStart: Date { cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? cal.startOfDay(for: anchor) }

    private func step(_ n: Int) {
        guard mode != .next else { return }
        from = n > 0 ? .trailing : .leading
        withAnimation(reduce ? nil : .easeOut(duration: 0.24)) {
            anchor = cal.date(byAdding: mode == .week ? .weekOfYear : .month, value: n, to: anchor) ?? anchor
        }
    }

    /// Today from wherever you are: slides from the side today lies on.
    private func go(to day: Date) {
        from = day > anchor ? .trailing : .leading
        withAnimation(reduce ? nil : .easeOut(duration: 0.24)) { anchor = day }
    }

    private var page: String {
        switch mode {
        case .next: "next"
        case .week: "w\(weekStart.timeIntervalSince1970)"
        case .month: "m\(cal.dateInterval(of: .month, for: anchor)?.start.timeIntervalSince1970 ?? 0)"
        }
    }

    private var title: String {
        switch mode {
        case .next: return String(format: "Next %lld days".ui, CalendarModel.days)
        case .month: return anchor.formatted(.dateTime.month(.wide).year())
        case .week:
            // "December 7 – 13, 2026", "November 30 – December 6, 2026", as the system writes ranges.
            let end = cal.date(byAdding: .day, value: 6, to: weekStart)!
            return (weekStart..<end).formatted(Date.IntervalFormatStyle().day().month(.wide).year())
        }
    }
}

/// Seven days side by side, all-day events on top, the hours below.
struct WeekGrid: View {
    let model: CalendarModel
    let start: Date
    @Binding var selected: EKEvent?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hovered: String?
    /// Settings › Calendar: the hours shown, and whether Saturday and Sunday are.
    @AppStorage("calendarDayStart") private var dayStart = 0
    @AppStorage("calendarDayEnd") private var dayEnd = 24
    @AppStorage("calendarWeekends") private var weekends = true
    private let gutter: CGFloat = 54
    private var cal: Calendar { Calendar.current }
    private var hours: WorkHours { WorkHours(start: dayStart, end: dayEnd) }

    var body: some View {
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { weekends || !cal.isDateInWeekend($0) }
        let end = cal.date(byAdding: .day, value: 7, to: start)!
        let all = model.events(from: start, to: end)
        let allDay = all.filter { $0.isAllDay }
        let timed = all.filter { !$0.isAllDay }
        VStack(spacing: 0) {
            // Day names, then the all-day row.
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter)
                ForEach(days, id: \.self) { day in
                    let today = cal.isDateInToday(day)
                    HStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated))).foregroundStyle(Palette.muted)
                        Text(day.formatted(.dateTime.day()))
                            .fontWeight(.semibold)
                            .foregroundStyle(today ? Palette.ground : Palette.ink)
                            .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
                            .background(today ? Palette.ink : .clear, in: Capsule())
                    }
                    .font(size: 12)
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(minHeight: 32).fixedSize(horizontal: false, vertical: true)
            if !allDay.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day").font(size: 9.5).foregroundStyle(Palette.muted).frame(width: gutter, alignment: .trailing).padding(.trailing, 6)
                    ForEach(days, id: \.self) { day in
                        let today = allDay.filter { Self.touches($0, day) }
                        VStack(spacing: 2) {
                            ForEach(today.prefix(3), id: \.occurrenceID) { e in
                                chip(e, line: e.title ?? "").frame(height: 20)
                            }
                            if today.count > 3 {
                                Text("\(today.count - 3) more").font(size: 10).foregroundStyle(Palette.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(.horizontal, 2)
                    }
                }
                .padding(.bottom, 4)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(Palette.hairline)
            // A short day fills the space; the whole day keeps 44 points an hour and scrolls.
            GeometryReader { g in
            let hour = max(44, (g.size.height - 2) / CGFloat(hours.count))
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(hours.start..<hours.end, id: \.self) { h in
                                Text(h == hours.start ? "" : cal.date(bySettingHour: h, minute: 0, second: 0, of: start)!.formatted(.dateTime.hour()))
                                    .font(size: 9.5).foregroundStyle(Palette.muted).lineLimit(1).fixedSize()
                                    .frame(width: gutter - 6, height: hour, alignment: .topTrailing)
                                    .offset(y: -6)
                                    .id(h)
                            }
                        }
                        .padding(.trailing, 6)
                        ForEach(days, id: \.self) { day in
                            dayColumn(day, events: timed.filter { Self.touches($0, day) }, hour: hour)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(hours.start == 0 ? 7 : hours.start, anchor: .top) }
            }
            }
        }
    }

    private func dayColumn(_ day: Date, events all: [EKEvent], hour: CGFloat) -> some View {
        let midnight = cal.startOfDay(for: day)
        let dayStart = cal.date(byAdding: .hour, value: hours.start, to: midnight)!, dayEnd = cal.date(byAdding: .hour, value: hours.end, to: midnight)!
        // Outside the hours shown: counted at the edge, a click away, never hidden.
        let sides = all.map { hours.side(of: (start: $0.startDate, end: $0.endDate), day: midnight, calendar: cal) }
        let earlier = zip(all, sides).filter { $1 == .before }.map(\.0), later = zip(all, sides).filter { $1 == .after }.map(\.0)
        let events = zip(all, sides).filter { $1 == .inside }.map(\.0)
        let places = DayLayout.columns(events.map { (start: max($0.startDate, dayStart), end: min($0.endDate, dayEnd)) })
        let placed = zip(events, places).map { (event: $0, column: $1.column, of: $1.of) }
        return GeometryReader { g in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<hours.count, id: \.self) { _ in
                        Rectangle().fill(Palette.hairline).frame(height: 1).frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                Rectangle().fill(Palette.hairline).frame(width: 1).frame(maxHeight: .infinity)
                ForEach(placed, id: \.event.occurrenceID) { p in
                    let from = max(p.event.startDate, dayStart), to = min(p.event.endDate, dayEnd)
                    let y = from.timeIntervalSince(dayStart) / 3600 * hour
                    let h = max(to.timeIntervalSince(from) / 3600 * hour, 18)
                    let w = (g.size.width - 4) / CGFloat(p.of)
                    chip(p.event, line: p.event.title ?? "", time: from, tall: h >= 34)
                        .frame(width: w - 2, height: h - 2, alignment: .topLeading)
                        .offset(x: 2 + CGFloat(p.column) * w, y: y + 1)
                }
                if let first = earlier.first {
                    edge("↑ " + String(format: "%lld earlier".ui, earlier.count), first).frame(maxWidth: .infinity, alignment: .top)
                }
                if let first = later.first {
                    edge("↓ " + String(format: "%lld later".ui, later.count), first)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                if cal.isDateInToday(day), Date() >= dayStart, Date() < dayEnd {
                    let y = Date().timeIntervalSince(dayStart) / 3600 * hour
                    HStack(spacing: 0) {
                        Circle().fill(Palette.unsafe).frame(width: 8, height: 8)
                        Rectangle().fill(Palette.unsafe).frame(height: 2)
                    }
                    .frame(height: 8)
                    .offset(x: -4, y: y - 4)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(height: hour * CGFloat(hours.count))
        .frame(maxWidth: .infinity)
    }

    /// "↑ 2 earlier": the first of them opens in the panel.
    private func edge(_ text: String, _ first: EKEvent) -> some View {
        Button { withAnimation(Motion.quick(reduce)) { selected = first } } label: {
            Text(text).font(size: 10, weight: .medium).foregroundStyle(Palette.muted)
                .padding(.horizontal, 6).frame(height: 16).background(Palette.hover, in: Capsule())
        }
        .buttonStyle(.plain).padding(2)
        .help((first.title ?? "") + ", " + first.startDate.formatted(date: .omitted, time: .shortened))
    }

    /// An event as a coloured block; click for its details.
    private func chip(_ e: EKEvent, line: String, time: Date? = nil, tall: Bool = false) -> some View {
        let colour = Color(cgColor: e.calendar.cgColor)
        let on = selected?.occurrenceID == e.occurrenceID
        return Button { withAnimation(Motion.quick(reduce)) { selected = on ? nil : e } } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    if MeetingLink.find(in: e.url?.absoluteString, e.location, e.notes) != nil {
                        Image(systemName: "video.fill").font(size: 8.5).foregroundStyle(colour)
                    }
                    Text(line).font(size: 11, weight: .medium).lineLimit(tall ? 2 : 1)
                }
                if tall, let time { Text(time.formatted(date: .omitted, time: .shortened)).font(size: 10).foregroundStyle(Palette.muted) }
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(colour.opacity(on ? 0.45 : hovered == e.occurrenceID ? 0.28 : 0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(colour).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Motion.quick(reduce)) { hovered = inside ? e.occurrenceID : (hovered == e.occurrenceID ? nil : hovered) } }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .anchorPreference(key: SelectedEventFrame.self, value: .bounds) { on ? $0 : nil }
        .modifier(EventMenu(event: e))
        .accessibilityLabel("\(line), \(e.startDate.formatted(date: .abbreviated, time: e.isAllDay ? .omitted : .shortened)), \(e.calendar.title)")
    }

    static func touches(_ e: EKEvent, _ day: Date) -> Bool {
        let start = Calendar.current.startOfDay(for: day), end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return e.startDate < end && (e.endDate > start || e.startDate == start)
    }

}

/// Six weeks from the week the month starts in; a day opens its week.
struct MonthGrid: View {
    let model: CalendarModel
    let month: Date
    @Binding var selected: EKEvent?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hoveredDay: Date?
    /// Double-click on a day: its week.
    var open: (Date) -> Void
    @AppStorage("calendarWeekends") private var weekends = true
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let first = cal.dateInterval(of: .month, for: month)!.start
        let gridStart = cal.dateInterval(of: .weekOfYear, for: first)!.start
        let days = (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: gridStart) }.filter { weekends || !cal.isDateInWeekend($0) }
        let perWeek = days.count / 6
        let all = model.events(from: gridStart, to: cal.date(byAdding: .day, value: 42, to: gridStart)!)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(perWeek), id: \.self) { d in
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(size: 11.5).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days[(week * perWeek)..<(week * perWeek + perWeek)], id: \.self) { day in
                            cell(day, inMonth: cal.isDate(day, equalTo: month, toGranularity: .month),
                                 events: all.filter { WeekGrid.touches($0, day) })
                        }
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, inMonth: Bool, events: [EKEvent]) -> some View {
        let today = cal.isDateInToday(day)
        return VStack(alignment: .leading, spacing: 2) {
            Text(day.formatted(.dateTime.day()))
                .font(size: 12, weight: today ? .semibold : .regular)
                .foregroundStyle(today ? Palette.ground : (inMonth ? Palette.ink : Palette.muted))
                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
                .background(today ? Palette.ink : .clear, in: Capsule())
            ForEach(events.prefix(3), id: \.occurrenceID) { e in line(e, inMonth: inMonth) }
            if events.count > 3 {
                Text("\(events.count - 3) more").font(size: 10).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(hoveredDay == day ? Palette.hover : .clear)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(Motion.quick(reduce)) { hoveredDay = inside ? day : (hoveredDay == day ? nil : hoveredDay) } }
        .onTapGesture(count: 2) { open(day) }
        .help("Double-click for the week of \(day.formatted(date: .complete, time: .omitted))")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (today ? ", " + "today".ui : "") + ", " + String(format: "%lld events".ui, events.count))
        .accessibilityAddTraits(today ? .isSelected : [])
        .accessibilityAction(named: "Show week") { open(day) }
    }

    /// One event in a day: click for its details, as in the week.
    private func line(_ e: EKEvent, inMonth: Bool) -> some View {
        let colour = Color(cgColor: e.calendar.cgColor)
        let on = selected?.occurrenceID == e.occurrenceID
        return Button { withAnimation(Motion.quick(reduce)) { selected = on ? nil : e } } label: {
            HStack(spacing: 4) {
                if e.isAllDay {
                    Text(e.title ?? "").font(size: 10.5, weight: .medium).lineLimit(1)
                        .padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
                        .background(colour.opacity(on ? 0.45 : 0.22), in: RoundedRectangle(cornerRadius: 3))
                } else {
                    Circle().fill(colour).frame(width: 6, height: 6)
                    Text(e.title ?? "").font(size: 10.5).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            // Selected: a wash behind, nothing that moves or reflows.
            .padding(.horizontal, e.isAllDay ? 0 : 3)
            .background(on && !e.isAllDay ? colour.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(inMonth ? 1 : 0.7)
        .transition(.opacity)
        .anchorPreference(key: SelectedEventFrame.self, value: .bounds) { on ? $0 : nil }
        .modifier(EventMenu(event: e))
        .accessibilityLabel("\(e.title ?? ""), \(e.isAllDay ? "all day".ui : e.startDate.formatted(date: .omitted, time: .shortened)), \(e.calendar.title)")
    }
}

/// What Calendar would show for an event: when, where, which calendar,
/// notes, link, who's invited; Join and Open in Calendar.
struct EventDetail: View {
    @Environment(MailStore.self) private var store
    let event: EKEvent
    var close: () -> Void
    @State private var editing = false
    @State private var proposing: Invitation?
    /// VoiceOver moves to the details when they open, instead of staying on the grid.
    @AccessibilityFocusState private var heard: Bool

    var body: some View {
        let join = MeetingLink.find(in: event.url?.absoluteString, event.location, event.notes)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(Color(cgColor: event.calendar.cgColor)).frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title ?? "").font(size: 15, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($heard)
                        .onAppear { heard = true }
                    Text(event.calendar.title).font(size: 11.5).foregroundStyle(Palette.muted)
                }
                Spacer()
                Door(icon: "arrow.up.forward.app", help: "Open in Calendar") {
                    let id = event.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                    if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more") { NSWorkspace.shared.open(url) }
                }
                Door(icon: "xmark", help: "Close (esc)", action: close)
            }
            if let join {
                Button { LinkOpener.open(join) } label: {
                    Label("Join Meeting", systemImage: "video.fill")
                        .font(size: 13, weight: .semibold)
                        .frame(maxWidth: .infinity).frame(minHeight: 30).fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help(MeetingLink.service(join))
            }
            Label(when, systemImage: "clock").font(size: 12.5)
            if event.hasRecurrenceRules { Label("Repeats", systemImage: "repeat").font(size: 12.5) }
            if let place = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty, MeetingLink.find(in: place) == nil {
                // A place that's only a link shows as the site, not the whole address.
                if let url = URL(string: place), url.scheme?.hasPrefix("http") == true, let host = url.host {
                    Button { LinkOpener.open(url) } label: {
                        Label(host.replacingOccurrences(of: "www.", with: ""), systemImage: "link")
                    }
                    .buttonStyle(.link).font(size: 12.5).help(place)
                } else {
                    Label(place, systemImage: "mappin.and.ellipse").font(size: 12.5).lineLimit(3).textSelection(.enabled)
                }
            }
            if let people = event.attendees, !people.isEmpty {
                Label("\(people.count) invited", systemImage: "person.2").font(size: 12.5)
                    .help(people.compactMap(\.name).joined(separator: ", "))
            }
            if let url = event.url, join == nil, url.absoluteString != event.location {
                Button { LinkOpener.open(url) } label: { Label(url.host ?? url.absoluteString, systemImage: "link") }
                    .buttonStyle(.link).font(size: 12.5)
            }
            if let notes = event.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                ScrollView { Text(Self.readable(notes)).font(size: 12).foregroundStyle(Palette.muted).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 140)
                    .environment(\.openURL, OpenURLAction { LinkOpener.open($0); return .handled })
            }
            HStack {
                Button("Edit") { editing = true }
                if let invite = event.asInvitation {
                    Button("Propose New Time") { proposing = invite }
                }
                Spacer()
            }
            .font(size: 12)
        }
        .padding(14)
        .frame(width: 300)
        .sheet(isPresented: $editing) { EventEditor(event: event) }
        .sheet(item: Binding(get: { proposing.map { ProposeItem(invite: $0) } }, set: { proposing = $0?.invite })) { item in
            ProposeTimeSheet(invite: item.invite,
                             account: store.accounts.first { $0.email.lowercased() == event.myAddress?.lowercased() }?.id)
        }
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
    }

    /// Notes as calendars write them: entities decoded, each link shortened
    /// to its site and clickable.
    static func readable(_ notes: String) -> AttributedString {
        var text = notes
        for (k, v) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "] {
            text = text.replacingOccurrences(of: k, with: v)
        }
        var out = AttributedString()
        let ns = text as NSString
        var last = 0
        let links = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?
            .matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        for m in links {
            guard let url = m.url, url.scheme?.hasPrefix("http") == true else { continue }
            out += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            var link = AttributedString((url.host ?? "link").replacingOccurrences(of: "www.", with: "") + (url.path.count > 1 ? "/…" : ""))
            link.link = url
            out += link
            last = m.range.upperBound
        }
        out += AttributedString(ns.substring(from: last))
        return out
    }

    private var when: String {
        if event.isAllDay {
            let last = event.endDate.addingTimeInterval(-1)
            let same = Calendar.current.isDate(event.startDate, inSameDayAs: last)
            let day = event.startDate.formatted(.dateTime.weekday(.wide).day().month(.wide))
            return same ? "\(day), all day" : "\(day) – \(last.formatted(.dateTime.day().month(.wide))), all day"
        }
        var s = "\(event.startDate.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())) – \(event.endDate.formatted(date: .omitted, time: .shortened))"
        if let zone = event.timeZone, zone.secondsFromGMT(for: event.startDate) != TimeZone.current.secondsFromGMT(for: event.startDate) {
            s += " · \(DateChips.written(event.startDate, in: zone))"
        }
        return s
    }
}

/// Where the selected event sits, for its detail panel.
struct SelectedEventFrame: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

struct ProposeItem: Identifiable {
    let invite: Invitation
    var id: String { invite.uid + "\(invite.start.timeIntervalSince1970)" }
}

/// A two-finger swipe sideways, as Calendar pages weeks: one step per swipe, in the direction
/// the fingers move (left: forward), whichever way the Mac's scrolling is set.
@MainActor final class CalendarSwipe {
    nonisolated(unsafe) private var monitor: Any?
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var done = false

    init(_ step: @escaping (Int) -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.hasPreciseScrollingDeltas else { return event }
            if event.phase == .began { dx = 0; dy = 0; done = false }
            // Fingers' own direction: natural scrolling already follows them, the other setting is flipped.
            dx += event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            dy += abs(event.scrollingDeltaY)
            if !done, abs(dx) > 70, abs(dx) > dy * 1.5 {
                done = true
                step(dx < 0 ? 1 : -1)
            }
            if event.phase == .ended || event.phase == .cancelled { dx = 0; dy = 0; done = false }
            return event
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
