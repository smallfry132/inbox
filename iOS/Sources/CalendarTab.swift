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
    /// The month's row height while a pinch is on; see CalendarStrip.
    @State private var pinch: Double?
    /// Two fingers on the page: the strip's own swipe (which also opens and closes the month) keeps still.
    @State private var pinching = false
    /// How far the month is open while a gesture or a fold is on: 0 the week, 1 the month (nil: at rest).
    @State private var unfold: Double?
    @AppStorage("monthRowHeight") private var rowHeight = 48.0
    /// Which way the last change of day went (+1 later): the week and the day's events slide in from that side.
    @State private var dayStep = 1
    /// The day's events while they come in after a change of day (see dayEvents' use).
    @State private var eventsShift: CGFloat = 0
    @State private var eventsShown = 1.0
    private var cal: Calendar { Calendar.current }
    /// `day`, noting which way it moves, in the same transaction as the change.
    private var stepping: Binding<Date> {
        Binding(get: { day }, set: { new in dayStep = new < day ? -1 : 1; day = new })
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.calendarPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if bar {
                        header
                        // While searching the days step aside: under an open month the results lay below the
                        // screen's end, behind the keyboard.
                        if store.calendarQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        // The week, or the month around it: pull down or tap the title for the month.
                        // Another week or month pushes in from the side it lies on (one over the other, not stacked).
                        ZStack(alignment: .top) {
                            CalendarStrip(day: stepping, month: $month, pinch: $pinch, pinching: $pinching, unfold: $unfold)
                                .id(stripKey)
                                .transition(Motion.push(from: dayStep > 0 ? .trailing : .leading))
                        }
                        }
                    } else {
                        WeekStrip(day: stepping)
                    }
                    ZoneChips()
                    if bar, !store.calendarQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        results
                    } else if !calendar.allowed {
                        access
                    } else {
                        // Another day's events slide in from its side, rather than cross-fading over the last day's.
                        // An offset, not a new identity: with .id(day) the accessibility audit read titles as clipped.
                        dayEvents
                            .transaction { $0.animation = nil }   // the old day's cards go at once, no cross-fade
                            .offset(x: eventsShift).opacity(eventsShown)
                            .onChange(of: day) { old, new in
                                var now = Transaction()
                                now.disablesAnimations = true
                                withTransaction(now) { eventsShift = Motion.reduced ? 0 : (new < old ? -40 : 40); eventsShown = 0 }
                                // Next frame, from there to rest; set together, SwiftUI would draw only the end.
                                DispatchQueue.main.async { withAnimation(Motion.or(Motion.nav)) { eventsShift = 0; eventsShown = 1 } }
                            }
                    }
                }
                .padding(.horizontal, 16)
                // Room after the last event, as after a mail's end: it can scroll up clear of the bar.
                .padding(.bottom, bar ? 120 : 24)
                // Pinch anywhere, as in Calendar: out from the week to the month, then to the events' names;
                // in from the names to dots, then back to the week. UIKit's pinch, on the page's scroll view, so
                // fingers on the zone chips' own scroll view count too.
                .background { if bar { PinchCatcher(changed: zoom, ended: settle) } }
            }
            .background(Ink.ground.ignoresSafeArea())

            .navigationTitle(bar ? "" : day.formatted(.dateTime.month(.wide)))
            .navigationBarTitleDisplayMode(bar ? .inline : .large)
            .navigationDestination(for: PhoneCalendar.Event.self) { EventDetail(event: $0) }
            .toolbar {
                if bar {
                    ToolbarItem(placement: .topBarLeading) { MenuButton() }
                    // Which calendars show: here, where it applies, not in the side menu.
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingCalendars = true } label: { Image(systemName: "square.stack") }
                            .accessibilityLabel("Calendars".ui)
                    }
                } else { padToolbar }
            }
            .onChange(of: calendar.failure) { _, why in if let why { store.notice = why; calendar.failure = nil } }
            // New Event from the bar at the root.
            .onChange(of: store.addingEvent) { _, now in if now { adding = true; store.addingEvent = false } }
            // `-month`, `-names`: the month, with event names, for screenshots.
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-month") { month = true }
                // `-unfold 0.5`: the fold held halfway, to check its in-between layout.
                if let i = args.firstIndex(of: "-unfold"), i + 1 < args.count { unfold = Double(args[i + 1]) }
                // `-pinch 70`: the month's rows held at a height mid-pinch, to check the dots turning into bars.
                if let i = args.firstIndex(of: "-pinch"), i + 1 < args.count { pinch = Double(args[i + 1]) }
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
            Button { store.buzz(.impact(weight: .light)); CalendarStrip.fold(to: !month, month: $month, unfold: $unfold) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.formatted(.dateTime.month(.wide))).font(.ui(size: 34, weight: .bold))
                        .contentTransition(.numericText(countsDown: dayStep < 0))
                    if !cal.isDate(day, equalTo: today, toGranularity: .year) {
                        Text(day.formatted(.dateTime.year())).font(.ui(size: 34, weight: .bold)).foregroundStyle(Ink.muted)
                            .contentTransition(.numericText(countsDown: dayStep < 0))
                    }
                    Image(systemName: "chevron.down").font(.ui(size: 17, weight: .semibold)).foregroundStyle(Ink.muted)
                        // With the fold from the tap on, not once it has landed (`month` changes only then).
                        .rotationEffect(.degrees(180 * (unfold ?? (month ? 1 : 0))))
                }
                .foregroundStyle(Ink.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityHint(month ? "Shows the week".ui : "Shows the month".ui)
            Spacer()
            if !showsToday {
                Button { withAnimation(Motion.or(Motion.nav)) { stepping.wrappedValue = cal.startOfDay(for: today) } } label: {
                    Text("Today".ui).font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 14).frame(height: 34).background(Ink.chip, in: Capsule())
                        .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
                }
                .buttonStyle(PressStyle())
                .transition(.opacity)
            }
        }
        .padding(.top, 4)
    }

    /// The pinch as it goes: out from the week opens the month; in from the month's dots closes it to the
    /// week (one switch per pinch); within the month, the rows follow the fingers from dots to names.
    private func zoom(_ magnification: CGFloat) {
        pinching = true
        // Only within the month, as in Calendar: week and month switch by the arrow or a swipe on the strip.
        // (The pinch going through week, dots and names in one go felt rushed.)
        if month {
            // Dots ↔ names by the same modest pinch, not the rows' own ratio (that took 2×);
            // past the ends it gives less and less, then springs back: a boundary you can feel.
            let span = Self.tallest - 48
            let raw = rowHeight < 60 ? 48 + span * (magnification - 1) / Self.openBy
                                     : Self.tallest - span * (1 - magnification) / Self.closeBy
            pinch = raw < 48 ? 48 - Self.rubber(48 - raw) : raw > Self.tallest ? Self.tallest + Self.rubber(raw - Self.tallest) : raw
        }
    }

    /// How far a pinch goes for a whole step, as UIKit counts it: from where it recognised the pinch, so a
    /// finger's 1.2× out reads about 1.1× and 0.85× in about 0.88× (measured on the simulator's pinches).
    static var openBy: Double { Motion.pinchOpen }
    static var closeBy: Double { Motion.pinchClose }

    /// The month's tallest rows: four names a day, and the whole month (six weeks) still on screen.
    static let tallest = 100.0

    /// Apple's rubber band: the further past the end, the less it follows.
    static func rubber(_ over: Double, dimension: Double = 120, c: Double = 0.55) -> Double {
        over * dimension * c / (dimension + c * over)
    }

    /// Fingers up (or the pinch cancelled): the week or the month, the rows at dots or names, never between.
    /// Where the fingers were heading counts (0.15 s on at their speed), so a quick small pinch is enough.
    private func settle(_ velocity: CGFloat) {
        let ahead = Double(velocity) * 0.15
        if let u = unfold {
            CalendarStrip.fold(to: u + ahead / (month ? Self.closeBy : Self.openBy) > 0.5, month: $month, unfold: $unfold, with: Motion.pinchSettle)
        }
        if let p = pinch {
            let heading = p + (Self.tallest - 48) * ahead / (rowHeight < 60 ? Self.openBy : Self.closeBy)
            // One transaction: the rows go from where the fingers left them to dots or names, on a soft spring.
            withAnimation(Motion.or(Motion.pinchSettle)) {
                rowHeight = heading < 74 ? 48 : Self.tallest
                pinch = nil
            }
        } else {
            pinch = nil
        }
        // After the strip's swipe has ended too, which this pinch also was.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { pinching = false }
    }

    /// Which week (or month) the strip shows: a new one slides in. With Reduce Motion the fold cross-fades too.
    private var stripKey: String {
        let unit: Calendar.Component = month ? .month : .weekOfYear
        let start = cal.dateInterval(of: unit, for: day)!.start
        return "\(start.timeIntervalSince1970)" + (Motion.reduced ? "\(month)" : "")
    }

    /// The chosen day's events, the next one marked.
    @ViewBuilder private var dayEvents: some View {
        let events = calendar.events(from: day, to: cal.date(byAdding: .day, value: 1, to: day)!)
        VStack(alignment: .leading, spacing: 16) {
            if events.isEmpty {
                Text(String(format: "Nothing on %@.".ui, day.formatted(.dateTime.weekday(.wide))))
                    .font(.ui(size: 15)).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity).padding(.top, 30)
            }
            let next = cal.isDateInToday(day) ? events.first { !$0.allDay && $0.end > Date() }?.id : nil
            ForEach(events) { e in
                NavigationLink(value: e) { EventCard(event: e, highlighted: e.id == next) }
                    .buttonStyle(.plain)
                    .modifier(EventActions(event: e))
            }
        }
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
                Text("No events found.".ui).font(.ui(size: 15)).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity).padding(.top, 30)
            }
            ForEach(days, id: \.key) { d, events in
                Text(d.formatted(date: .complete, time: .omitted)).font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                    .padding(.top, 6)
                ForEach(events) { e in
                    NavigationLink(value: e) { EventCard(event: e, highlighted: false) }.buttonStyle(.plain)
                        .modifier(EventActions(event: e))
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
            Text("See your calendars here".ui).font(.ui(size: 17, weight: .semibold))
            Text("Inbox reads the calendars on this iPhone (iCloud, Google, Exchange: whatever Calendar has). Nothing leaves the iPhone.".ui)
                .font(.ui(size: 14)).foregroundStyle(Ink.muted)
            if calendar.asked {
                Button("Open Settings".ui) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    .font(.ui(size: 15, weight: .semibold))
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
    @AppStorage("calendarWeekends") private var weekends = true
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let start = cal.dateInterval(of: .weekOfYear, for: day)!.start
        let days = (0..<7).map { cal.date(byAdding: .day, value: $0, to: start)! }.filter { weekends || !cal.isDateInWeekend($0) }
        let busy = calendar.days(with: calendar.events(from: start, to: cal.date(byAdding: .day, value: 7, to: start)!))
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { d in
                let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
                Button { withAnimation(Motion.or(Motion.nav)) { day = d } } label: {
                    VStack(spacing: 3) {
                        Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.ui(size: 11)).foregroundStyle(on ? Ink.onInk.opacity(0.7) : Ink.muted)
                        Text(d.formatted(.dateTime.day())).font(.ui(size: 17, weight: .semibold).monospacedDigit())
                            .foregroundStyle(on ? Ink.onInk : today ? Ink.accent : Ink.ink)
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
            withAnimation(Motion.or(Motion.nav)) { day = cal.date(byAdding: .weekOfYear, value: g.translation.width < 0 ? 1 : -1, to: day)! }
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
    /// The height while a pinch is on (CalendarTab's, which pinches the whole page).
    @Binding var pinch: Double?
    @Binding var pinching: Bool
    @Binding var unfold: Double?
    @AppStorage("calendarWeekends") private var weekends = true
    private var cal: Calendar { Calendar.current }
    /// A height saved before the cap (up to 140) shows at the cap.
    /// At rest only dots (48) or names (the tallest): in between, the dots showed behind the names.
    private var height: Double { pinch ?? (rowHeight < 60 ? 48 : CalendarTab.tallest) }
    private var names: Bool { month && height >= 70 }
    /// 0 at dots, 1 with names: how far the month has opened, following the fingers.
    private var detail: Double { min(1, max(0, (height - 48) / 32)) }
    /// Opening and closing the month from a tap: the weeks growing out of yours.
    static let fold = Motion.nav
    /// 0 the week, 1 the month: where a gesture holds it, else where it rests.
    private var progress: Double { unfold ?? (month ? 1 : 0) }

    /// From wherever it is (mid-gesture or at rest) to the week or the month, on the fold's spring;
    /// `month` changes once it's there, so the layout never jumps.
    static func fold(to open: Bool, month: Binding<Bool>, unfold: Binding<Double?>, with animation: Animation = fold) {
        // Reduce Motion: no weeks growing; the strip cross-fades to the other (its id holds `month` then).
        if Motion.reduced {
            withAnimation(Motion.fade) { month.wrappedValue = open; unfold.wrappedValue = nil }
            return
        }
        if unfold.wrappedValue == nil { unfold.wrappedValue = month.wrappedValue ? 1 : 0 }
        withAnimation(animation) { unfold.wrappedValue = open ? 1 : 0 } completion: {
            month.wrappedValue = open
            unfold.wrappedValue = nil
        }
    }

    var body: some View {
        let range = cal.dateInterval(of: .month, for: day)!
        let first = cal.dateInterval(of: .weekOfYear, for: range.start)!.start
        let last = cal.dateInterval(of: .weekOfYear, for: range.end.addingTimeInterval(-1))!.start
        let weeks = stride(from: 0, through: cal.dateComponents([.weekOfYear], from: first, to: last).weekOfYear ?? 0, by: 1)
            .map { cal.date(byAdding: .weekOfYear, value: $0, to: first)! }
        let current = cal.dateInterval(of: .weekOfYear, for: day)!.start
        let shown = calendar.events(from: first, to: cal.date(byAdding: .day, value: 7, to: last)!)
        // Each day's events once, not at every frame of the fold.
        let onDay = Dictionary(uniqueKeysWithValues: weeks.flatMap { w in (0..<7).map { cal.date(byAdding: .day, value: $0, to: w)! } }.map { d in
            (d, shown.filter { $0.start < cal.date(byAdding: .day, value: 1, to: d)! && $0.end > d }) })
        // Settings › Calendar › Show weekends off: the weekend columns go, in every week.
        let columns = (0..<7).filter { weekends || !cal.isDateInWeekend(cal.date(byAdding: .day, value: $0, to: first)!) }
        let symbols = Array(cal.veryShortStandaloneWeekdaySymbols[(cal.firstWeekday - 1)...] + cal.veryShortStandaloneWeekdaySymbols[..<(cal.firstWeekday - 1)])
            .enumerated().filter { columns.contains($0.offset) }.map(\.element)
        let weekRow: CGFloat = 56
        let drag = DragGesture(minimumDistance: 20)
            .onChanged { g in
                guard !month, !pinching, abs(g.translation.height) > abs(g.translation.width) else { return }
                unfold = min(1, max(0, g.translation.height / 160))
            }
            .onEnded { g in
                guard !pinching else { return }
                let dx = g.translation.width, dy = g.translation.height
                if abs(dy) > abs(dx) {
                    guard !month else { return }
                    // Where the swipe was heading, momentum included.
                    Self.fold(to: g.predictedEndTranslation.height / 160 > 0.5, month: $month, unfold: $unfold, with: Motion.settle)
                } else if abs(dx) > 40 {
                    unfold = nil
                    withAnimation(Motion.or(Motion.nav)) { day = cal.date(byAdding: month ? .month : .weekOfYear, value: dx < 0 ? 1 : -1, to: day)! }
                }
            }
        // Redrawn for every frame of the fold: animating `unfold` alone only cross-faded the weeks in, late
        // (the chevron's tap had no fingers driving it frame by frame, as a pinch or a drag does).
        FoldDriver(p: progress) { p in
        VStack(spacing: 2 * p) {
            if p > 0 {
                HStack(spacing: 0) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                        Text(s).font(.ui(size: 12, weight: .semibold)).foregroundStyle(Ink.muted).frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 16 * p, alignment: .bottom).clipped().opacity(p)
                .accessibilityHidden(true)
            }
            ForEach(weeks, id: \.self) { w in
                let mine = cal.isDate(w, inSameDayAs: current)
                if p > 0 || mine {
                    let monthRow = HStack(spacing: 0) {
                        ForEach(columns, id: \.self) { i in
                            let d = cal.date(byAdding: .day, value: i, to: w)!
                            monthCell(d, events: onDay[d] ?? [],
                                      inMonth: cal.isDate(d, equalTo: day, toGranularity: .month))
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(Ink.hairline).frame(height: 1).opacity(detail * p) }
                    if mine {
                        // Your week: its tiles fade into the month's numbers as the row settles to the month's height.
                        ZStack(alignment: .top) {
                            if p < 1 {
                                HStack(spacing: 6) {
                                    ForEach(columns, id: \.self) { i in
                                        let d = cal.date(byAdding: .day, value: i, to: w)!
                                        cell(d, events: onDay[d] ?? [], inMonth: cal.isDate(d, equalTo: day, toGranularity: .month))
                                    }
                                }
                                .opacity(max(0, 1 - p / 0.45))   // gone before the month's numbers come
                            }
                            if p > 0 { monthRow.opacity(min(1, max(0, (p - 0.35) / 0.65))) }
                        }
                        .frame(height: weekRow + (height - weekRow) * p, alignment: .top)
                    } else {
                        // The other weeks grow out of yours: up above it, down below it.
                        monthRow
                            .frame(height: height * p, alignment: w < current ? .bottom : .top)
                            .clipped()
                            .opacity(p)
                    }
                }
            }
        }
        }
        .accessibilityAction(named: names ? "Show dots".ui : "Show event names".ui) {
            withAnimation(Motion.or(Motion.settle)) { rowHeight = names ? 48 : CalendarTab.tallest }
        }
        .contentShape(Rectangle())
        // The week's strip: a swipe down pulls it open into the month, before the page's scrolling.
        // The month: up and down is the page scrolling (a scroll that began on the month used to fold it back
        // to the week); only sideways counts, beside the scrolling. Back to the week by the arrow.
        .highPriorityGesture(month ? nil : drag)
        .simultaneousGesture(month ? drag : nil)
        .accessibilityAction(named: month ? "Next month".ui : "Next week".ui) {
            day = cal.date(byAdding: month ? .month : .weekOfYear, value: 1, to: day)!
        }
        .accessibilityAction(named: month ? "Previous month".ui : "Previous week".ui) {
            day = cal.date(byAdding: month ? .month : .weekOfYear, value: -1, to: day)!
        }
        .accessibilityAction(named: month ? "Show the week".ui : "Show the month".ui) { Self.fold(to: !month, month: $month, unfold: $unfold) }
    }

    /// A day of the month at any row height: its number (shrinking as the row grows), a dot when it
    /// has events (fading out), then the events' names in their calendar's colour (fading in), as many
    /// as the row holds, and how many more. One cell for all heights, so a pinch never swaps layouts.
    private func monthCell(_ d: Date, events: [PhoneCalendar.Event], inMonth: Bool) -> some View {
        let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
        // 0 at dots, 1 at the tallest rows, following the fingers all the way.
        let t = min(1, max(0, (height - 48) / (CalendarTab.tallest - 48)))
        let circle = 36 - 10 * t
        // As many names as the tallest row holds (a lower row clips the rest), so nothing pops in mid-pinch.
        let fit = max(1, Int((CalendarTab.tallest - 30) / 15))
        let shown = events.count > fit ? fit - 1 : fit
        // One dot an event, in its calendar's colour, side by side (four at most). Pinched open they first
        // line up under each other (a), then widen into bars that take the events' names (b).
        let dots = min(events.count, 4)
        let a = min(1, t / 0.4), b = max(0, (t - 0.4) / 0.6)
        return Button { withAnimation(Motion.or(Motion.nav)) { day = d } } label: {
            VStack(spacing: 2) {
                Text(d.formatted(.dateTime.day())).font(.ui(size: 17, weight: on || today ? .semibold : .regular).monospacedDigit())
                    .scaleEffect(1 - 0.18 * t)
                    .foregroundStyle(on ? Ink.onInk : today ? Ink.accent : inMonth ? Ink.ink : Ink.muted)
                    .frame(width: circle, height: circle)
                    .background(on ? Ink.ink : .clear, in: Circle())
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(events.prefix(max(dots, shown)).enumerated()), id: \.element.id) { i, e in
                            let inRow = (w - CGFloat(dots) * 7 + 2) / 2 + CGFloat(i) * 7
                            RoundedRectangle(cornerRadius: 2.5 + 0.5 * b, style: .continuous)
                                .fill(Color(e.color).opacity(1 - 0.7 * b))
                                .overlay(alignment: .leading) {
                                    Text(e.title).font(.ui(size: 9.5, weight: .medium)).lineLimit(1).foregroundStyle(Ink.ink)
                                        .padding(.horizontal, 3).opacity(max(0, (b - 0.5) / 0.5))
                                }
                                .frame(width: 5 + (w - 5) * b, height: 5 + 8 * b).clipped()
                                .offset(x: inRow * (1 - a) + (w - 5) / 2 * a * (1 - b), y: CGFloat(i) * (7 * a * (1 - b) + 15 * b))
                                // A dot with no name's place goes as the bars come; a name with no dot comes with the column.
                                .opacity(i >= shown ? 1 - b : i >= dots ? a : 1)
                        }
                        if events.count > shown {
                            Text("+\(events.count - shown)").font(.ui(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.muted)
                                .frame(width: w).offset(y: CGFloat(shown) * 15).opacity(max(0, (b - 0.6) / 0.4))
                        }
                    }
                }
            }
            // Always from the top: at 48 points the number and dot sit as they always did, centred.
            .padding(.horizontal, 1).padding(.top, 3)
            .frame(maxWidth: .infinity).frame(height: height, alignment: .top)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(date: .complete, time: .omitted))
        .accessibilityValue(events.map(\.title).joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func cell(_ d: Date, events: [PhoneCalendar.Event], inMonth: Bool) -> some View {
        let month = false   // the week's tile; the month draws monthCell
        let on = cal.isDate(d, inSameDayAs: day), today = cal.isDateInToday(d)
        let number = on && month ? Ink.onInk : on ? Ink.onInk : today ? Ink.accent : (month && !inMonth ? Ink.muted : Ink.ink)
        return Button { withAnimation(Motion.or(Motion.nav)) { day = d } } label: {
            VStack(spacing: 3) {
                if !month {
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.ui(size: 11))
                        .foregroundStyle(on ? Ink.onInk.opacity(0.7) : Ink.muted)
                }
                Text(d.formatted(.dateTime.day())).font(.ui(size: 17, weight: on || today || !month ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(number)
                    .frame(width: 36, height: month ? 36 : 22)
                    .background(on && month ? Ink.ink : .clear, in: Circle())
                HStack(spacing: 2) {
                    ForEach(events.prefix(4)) { e in Circle().fill(Color(e.color)).frame(width: 5, height: 5) }
                }
                .frame(height: 5)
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
                    // A tap shows the events' times in that zone (the filled one); yours, or the same one again, goes back.
                    chip(.current, name: Zones.short(calendar.here), at: context.date, entry: nil)
                    ForEach(calendar.zones, id: \.self) { entry in
                        if let z = Zones.zone(entry) { chip(z, name: Zones.short(entry), at: context.date, entry: entry) }
                    }
                }
            }
        }
    }

    private func chip(_ zone: TimeZone, name: String, at date: Date, entry: String?) -> some View {
        let on = calendar.shownZone == entry
        return Button {
            withAnimation(Motion.or(Motion.quick)) { calendar.shownZone = on ? nil : entry }
        } label: {
            Text("\(name) \(Zones.time(date, in: zone))")
                .font(.ui(size: 13, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 12).frame(height: 28)
                .foregroundStyle(on ? Ink.onInk : Ink.ink)
                .background(on ? Ink.ink : Ink.chip, in: Capsule())
                // 44 points to tap, the 28-pt capsule as it looks.
                .padding(.vertical, 8).contentShape(Rectangle()).padding(.vertical, -8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) \(Zones.time(date, in: zone))")
        .accessibilityHint("Shows the events' times in this zone".ui)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The core's Zones with the app's airport list, and "night" in the reader's language.
extension Zones {
    /// The airports' cities (iOS/Airports.tsv), read the first time they're needed.
    static let airports: [Airport] = Bundle.main.url(forResource: "Airports", withExtension: "tsv")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(Airport.parse) ?? []

    static func short(_ entry: String) -> String { short(entry, airports: airports) }

    /// Your other zones at that time, as ("TYO", zone), leaving out those that match yours.
    static func others(_ date: Date, _ entries: [String]) -> [(String, TimeZone)] {
        entries.compactMap { e in zone(e).map { (short(e), $0) } }.filter { $0.1.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) }
    }
}

/// "NYC 01:00 ☾": a small moon right after the time when it's night there (read out as "night"),
/// so it can't be taken for the next city's, as a separate word could.
struct ZoneTime: View {
    var prefix = ""
    let date: Date
    let zone: TimeZone
    var body: some View {
        HStack(spacing: 3) {
            Text(prefix + Zones.time(date, in: zone))
            if Zones.night(date, in: zone) {
                Image(systemName: "moon.fill").imageScale(.small).accessibilityLabel("night".ui)
            }
        }
    }
}

struct EventCard: View {
    @Environment(PhoneCalendar.self) private var calendar
    let event: PhoneCalendar.Event
    var highlighted = false

    /// "Wed " when `date` is another day in `zone` than here, else nothing: 23:00 in Berlin is Wednesday in Tokyo.
    static func otherDay(_ date: Date, in zone: TimeZone, here: TimeZone = .current) -> String {
        var there = Calendar(identifier: .gregorian), mine = Calendar(identifier: .gregorian)
        there.timeZone = zone; mine.timeZone = here
        guard there.dateComponents([.year, .month, .day], from: date) != mine.dateComponents([.year, .month, .day], from: date) else { return "" }
        var style = Date.FormatStyle().weekday(.abbreviated)
        style.timeZone = zone
        return date.formatted(style) + " "
    }

    var body: some View {
        let fg = highlighted ? Ink.onInk : Ink.ink, muted = highlighted ? Ink.onInk.opacity(0.7) : Ink.muted
        // The zone tapped among the chips leads (with its weekday when the event falls on another day there);
        // yours and the others follow in the small line.
        let home = (Zones.short(calendar.here), TimeZone.current)
        let named = calendar.zones.compactMap { e in Zones.zone(e).map { (e, Zones.short(e), $0) } }
        let lead = named.first { $0.0 == calendar.shownZone }.map { ($0.1, $0.2) }
        let main = lead ?? home
        let others = ([home] + named.map { ($0.1, $0.2) })
            .filter { $0.1.secondsFromGMT(for: event.start) != main.1.secondsFromGMT(for: event.start) }
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Color(event.color)).frame(width: 4).frame(minHeight: 36)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.title).font(.ui(size: 16, weight: .semibold)).foregroundStyle(fg).lineLimit(2)
                    Spacer(minLength: 8)
                    Group {
                        if event.allDay { Text("all day".ui) }
                        else if lead != nil { ZoneTime(prefix: main.0 + " " + Self.otherDay(event.start, in: main.1), date: event.start, zone: main.1) }
                        else { Text(event.start.formatted(date: .omitted, time: .shortened)) }
                    }
                    .font(.ui(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(fg)
                }
                if !event.allDay {
                    if !others.isEmpty {
                        // Space between cities, no "·": a lone dot glyph fails the contrast audit.
                        HStack(spacing: 12) {
                            ForEach(others, id: \.0) { o in ZoneTime(prefix: o.0 + " ", date: event.start, zone: o.1) }
                        }
                        .font(.ui(size: 12.5)).foregroundStyle(muted)
                    }
                }
                if let from = event.fromMail {
                    Label(String(format: "From %@".ui, from), systemImage: "envelope").font(.ui(size: 12.5)).foregroundStyle(muted)
                } else if let place = event.location, !place.isEmpty {
                    Label(place, systemImage: "mappin").font(.ui(size: 12.5)).foregroundStyle(muted).lineLimit(1)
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
                    Text(event.calendar).font(.ui(size: 14)).foregroundStyle(Ink.muted)
                }
                Text(event.title).font(.ui(size: 26, weight: .bold)).foregroundStyle(Ink.ink)
                Text(when).font(.ui(size: 16)).foregroundStyle(Ink.body)
                if let join = event.join {
                    PrimaryButton(title: String(format: "Join in %@".ui, Self.service(join)), height: 56) { UIApplication.shared.open(join) }
                }
                if !event.allDay {
                    card {
                        row(Zones.name(calendar.here), Text(Zones.time(event.start, in: .current)), bold: true)
                        ForEach(calendar.zones, id: \.self) { entry in
                            if let z = Zones.zone(entry) {
                                Divider().overlay(Ink.hairline)
                                row(Zones.name(entry), ZoneTime(date: event.start, zone: z))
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
                                Text(d.0).font(.ui(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
                                if let more = d.1 { Text(more).font(.ui(size: 13)).foregroundStyle(Ink.muted) }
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
                    Button("Edit".ui) { editing = calendar.occurrence(event) }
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

    private func row(_ name: String, _ value: some View, bold: Bool = false) -> some View {
        HStack {
            Text(name).font(.ui(size: 15, weight: bold ? .semibold : .regular))
            Spacer()
            value.font(.ui(size: 15, weight: bold ? .semibold : .regular).monospacedDigit())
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
              Group {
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
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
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
    @State private var places: [Zones.Place] = []
    /// Searching for your own city (Hamburg rather than Berlin) instead of another one to show.
    @State private var pickingHome = false
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
              Group {
                Section {
                    // Your city: Berlin by the zone, Hamburg if you say so.
                    Button { pickingHome = true; query = ""; searching = true } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Zones.name(calendar.here)) · \(Zones.short(calendar.here))").foregroundStyle(Ink.ink)
                                Text("this iPhone".ui).font(.footnote).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Text(pickingHome ? "Type your city".ui : "Change".ui).font(.footnote).foregroundStyle(Ink.muted)
                        }
                    }
                    .deleteDisabled(true).moveDisabled(true)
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
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .searchable(text: $query, isPresented: $searching, prompt: pickingHome ? "Your city".ui : "City, airport or zone".ui)
            // Leaving the search ends picking home too.
            .onChange(of: searching) { _, on in if !on { pickingHome = false } }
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
        let found = await Zones.places(q)
        guard !Task.isCancelled else { return }
        places = found
    }

    /// A city picked: shown beside yours, or, while picking home, yours.
    private func add(_ entry: String) {
        if pickingHome {
            calendar.home = entry
            pickingHome = false
            searching = false
        } else if !calendar.zones.contains(entry) {
            calendar.zones.append(entry)
        }
        query = ""
    }

    private var matches: [String] {
        // City, country ("Vietnam", "China"), zone name, in this language or English.
        TimeZone.knownTimeZoneIdentifiers.filter { !calendar.zones.contains($0) && ZoneCountries.matches($0, query) }.prefix(40).map { $0 }
    }
}

/// Hold an event: Join, Edit, Duplicate, Copy, and Delete (red; a repeating one asks which).
struct EventActions: ViewModifier {
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(PhoneStore.self) private var store
    let event: PhoneCalendar.Event
    @State private var editing: EKEvent?
    @State private var deleting = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let join = event.join {
                    Button { UIApplication.shared.open(join) } label: {
                        Label(String(format: "Join in %@".ui, EventDetail.service(join)), systemImage: "video")
                    }
                }
                if !calendar.demo {
                    Button { editing = calendar.occurrence(event) } label: { Label("Edit".ui, systemImage: "pencil") }
                }
                Button {
                    do { try calendar.duplicate(event); store.notice = "Duplicated".ui } catch { store.notice = error.localizedDescription }
                } label: { Label("Duplicate".ui, systemImage: "plus.square.on.square") }
                Button {
                    UIPasteboard.general.string = copyText
                    store.notice = "Copied".ui
                } label: { Label("Copy".ui, systemImage: "doc.on.doc") }
                Divider()
                Button(role: .destructive) { deleting = true } label: { Label("Delete Event".ui, systemImage: "trash") }
            }
            .confirmationDialog(event.title, isPresented: $deleting, titleVisibility: .visible) {
                if event.repeats != nil {
                    Button("Delete This Event Only".ui, role: .destructive) { delete(future: false) }
                    Button("Delete All Future Events".ui, role: .destructive) { delete(future: true) }
                } else {
                    Button("Delete Event".ui, role: .destructive) { delete(future: false) }
                }
            }
            .sheet(item: Binding(get: { editing.map(EventDetail.EditBox.init) }, set: { editing = $0?.event })) { box in
                EventEditor(event: box.event, store: calendar.store).ignoresSafeArea()
            }
    }

    private func delete(future: Bool) {
        do { try calendar.delete(event, future: future) } catch { store.notice = error.localizedDescription }
    }

    /// "Dinner at Priya's · Sat 19 Dec, 19:00–22:00 · Harbour Street 4"
    private var copyText: String {
        let when = event.allDay ? event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", " + (event.start..<event.end).formatted(.interval.hour().minute())
        return ([event.title, when] + [event.location].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }
}

/// A pinch anywhere in the scroll view it sits in, alongside every other gesture there (scrolling, a nested
/// scroll view's pan, buttons): UIKit hands touches to recognizers on the views above the one touched.
struct PinchCatcher: UIViewRepresentable {
    var changed: (CGFloat) -> Void
    /// The pinch's velocity (scale per second) as the fingers lift; 0 if cancelled.
    var ended: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Anchor {
        let v = Anchor()
        v.coordinator = context.coordinator
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: Anchor, context: Context) {
        context.coordinator.changed = changed
        context.coordinator.ended = ended
    }
    static func dismantleUIView(_ v: Anchor, coordinator: Coordinator) {
        coordinator.pinch.view?.removeGestureRecognizer(coordinator.pinch)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var changed: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat) -> Void = { _ in }
        let pinch = UIPinchGestureRecognizer()
        override init() {
            super.init()
            pinch.addTarget(self, action: #selector(handle))
            pinch.delegate = self
            pinch.cancelsTouchesInView = false
        }
        @objc func handle(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .changed: changed(g.scale)
            case .ended: ended(g.velocity)
            case .cancelled, .failed: ended(0)
            default: break
            }
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    /// Puts the pinch on the nearest scroll view above it once it's in a window.
    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let c = coordinator, window != nil else { return }
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            guard let host = v ?? superview, c.pinch.view !== host else { return }
            c.pinch.view?.removeGestureRecognizer(c.pinch)
            host.addGestureRecognizer(c.pinch)
        }
    }
}

/// Runs its content for every frame of an animated change of `p` (0 the week, 1 the month).
private struct FoldDriver<Content: View>: View, @MainActor Animatable {
    var p: Double
    @ViewBuilder let content: (Double) -> Content
    var animatableData: Double { get { p } set { p = newValue } }
    var body: some View { content(p) }
}
