import WidgetKit
import SwiftUI
import AppIntents
#if os(iOS)
import EventKit
#endif

/// The Home Screen, Lock Screen and Control Center pieces on iPhone and iPad, and the watch
/// face's complications: one file for both widget extensions. They only read `Glance`, which
/// the app writes; mail text never reaches them, and sender, subject and code are hidden
/// while the device is locked (`privacySensitive`).
@main
struct InboxWidgets: WidgetBundle {
    var body: some Widget {
        // The mail and code widgets read what the app shares through the App Group, which a free team can't sign.
        #if !FREE_TEAM
        MailWidget()
        CodeWidget()
        #endif
        #if os(iOS)
        CalendarWidget()
        NextEventWidget()
        TodayWidget()
        #if !FREE_TEAM
        DigestWidget()
        TripWidget()
        NewMailControl()
        #endif
        #endif
    }
}

extension String {
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}

/// Green for codes, as in the app; everything else greyscale.
private let codeGreen = Color(red: 0.08, green: 0.50, blue: 0.24)

// MARK: Timeline

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: Glance
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: Date(), glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: Date(), glance: context.isPreview ? .sample : Glance.load() ?? .empty))
    }

    /// Now, then each moment something drops out: the code going stale, an event ending.
    /// The app reloads the widgets whenever the inbox changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date()
        let glance = Glance.load() ?? .empty
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let later = ([glance.codeExpiry, midnight].compactMap { $0 } + glance.events.map(\.end) + (glance.upcoming ?? []).map(\.end))
            .filter { $0 > now }.sorted().prefix(12)
        let entries = ([now] + later).map { GlanceEntry(date: $0, glance: glance) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension Glance {
    /// Made-up, for the widget gallery.
    static var sample: Glance {
        let now = Date()
        return Glance(unread: 3, mails: [
            Mail(id: "1", from: "Mara Lindqvist", subject: "Studio floor plan", date: now.addingTimeInterval(-600)),
            Mail(id: "2", from: "Train Tickets", subject: "Your booking for Friday", date: now.addingTimeInterval(-3600)),
            Mail(id: "3", from: "Jonas Weber", subject: "Dinner on Saturday?", date: now.addingTimeInterval(-7200)),
        ], code: Code(code: "482913", from: "Bank", date: now, mailID: "4"),
        events: [Event(id: "e", title: "Design review", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(5400), allDay: false)])
    }
}

private func openURL(_ id: String) -> URL { URL(string: "inbox://open?id=\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")")! }

// MARK: Unread mail

struct MailWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "mail", provider: GlanceProvider()) { entry in
            MailWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Unread Mail".ui)
        .description("The newest unread mail in all inboxes.".ui)
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct MailWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry
    private var g: Glance { entry.glance }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(g.unread == 0 ? "No unread mail".ui : String(format: "%lld unread".ui, g.unread), systemImage: "tray")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "tray").font(.system(size: 12, weight: .semibold))
                    Text("\(g.unread)").font(.system(size: 20, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                }
            }
            .widgetURL(URL(string: "inbox://inbox"))
            .accessibilityLabel(String(format: "%lld unread".ui, g.unread))
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "tray").font(.system(size: 20))
                .widgetLabel(String(format: "%lld unread".ui, g.unread))
        #endif
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(g.unread == 0 ? "No unread mail".ui : String(format: "%lld unread".ui, g.unread), systemImage: "tray")
                    .font(.headline).widgetAccentable()
                if let m = g.mails.first {
                    Text(m.from).font(.system(size: 13, weight: .semibold)).lineLimit(1).privacySensitive()
                    Text(m.subject).font(.system(size: 13)).lineLimit(1).privacySensitive()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(g.mails.first.map { openURL($0.id) })
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                count
                Spacer(minLength: 0)
                if let m = g.mails.first {
                    Text(m.from).font(.system(size: 14, weight: .semibold)).lineLimit(1).privacySensitive()
                    Text(m.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2).privacySensitive()
                } else {
                    Text("All read".ui).font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(g.mails.first.map { openURL($0.id) })
        default:
            let rows = large ? 5 : 3
            VStack(alignment: .leading, spacing: 8) {
                HStack { count; Spacer() }
                if g.mails.isEmpty {
                    Spacer()
                    Text("All read".ui).font(.system(size: 15)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ForEach(g.mails.prefix(rows)) { m in
                        // Greyscale as in the app: links would turn system blue.
                        Link(destination: openURL(m.id)) { row(m) }.tint(.primary)
                    }
                    Spacer(minLength: 0)
                }
                if large {
                    let events = g.events(after: entry.date).prefix(3)
                    if !events.isEmpty {
                        Divider()
                        ForEach(events) { e in
                            HStack(spacing: 8) {
                                Text(e.allDay ? "All day".ui : e.start.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 58, alignment: .leading)
                                Text(e.title).font(.system(size: 13, weight: .medium)).lineLimit(1).privacySensitive()
                            }
                        }
                    }
                }
            }
        }
    }

    #if !os(watchOS)
    private var large: Bool { family == .systemLarge }
    #else
    private var large: Bool { false }
    #endif

    private var count: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(g.unread)").font(.system(size: 30, weight: .bold, design: .rounded)).contentTransition(.numericText())
            Text(g.unread == 1 ? "unread mail".ui : "unread mails".ui).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ m: Glance.Mail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(m.from).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(m.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(m.date, style: .time).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .privacySensitive()
    }
}

// MARK: Sign-in code

struct CodeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "code", provider: GlanceProvider()) { entry in
            CodeWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Sign-in Code".ui)
        .description("The newest sign-in code from your mail, for ten minutes.".ui)
        #if os(watchOS)
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
        #else
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct CodeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        let code = entry.glance.code(at: entry.date)
        Group {
            switch family {
            case .accessoryInline:
                if let code { Label(code.code, systemImage: "number").privacySensitive() } else { Label("No new code".ui, systemImage: "number") }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if let code {
                        Text(code.code).font(.system(size: 13, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5).padding(4).privacySensitive()
                    } else {
                        Image(systemName: "number").font(.system(size: 18, weight: .semibold))
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label("Sign-in Code".ui, systemImage: "number").font(.headline).widgetAccentable()
                    if let code {
                        Text(code.code).font(.system(size: 20, weight: .bold, design: .monospaced)).privacySensitive()
                        Text(code.from).font(.system(size: 12)).lineLimit(1).privacySensitive()
                    } else {
                        Text("No new code".ui).font(.system(size: 13))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Sign-in Code".ui, systemImage: "number").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let code {
                        Text(code.code).font(.system(size: 28, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5)
                            .foregroundStyle(codeGreen).privacySensitive()
                        Text(code.from).font(.system(size: 13, weight: .medium)).lineLimit(1).privacySensitive()
                        Text(code.date, style: .time).font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        Text("No new code".ui).font(.system(size: 15, weight: .medium))
                        Text("Codes from your mail show up here.".ui).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(URL(string: "inbox://codes"))
    }
}

// MARK: Control Center

#if os(iOS)
/// Control Center, the Lock Screen or the Action button: a new mail in one press.
struct NewMailControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.smallfry132.inbox.compose") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "inbox://compose")!)) {
                Label("New Mail".ui, systemImage: "square.and.pencil")
            }
        }
        .displayName("New Mail")
    }
}
#endif

// MARK: Calendar

#if os(iOS)
/// 4 × 2: the month on the left, what's next on the right; on a free day, a friendly word instead.
struct CalendarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "calendar", provider: CalendarProvider()) { entry in
            CalendarWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Calendar".ui)
        .description("This month, and what's next.".ui)
        .supportedFamilies([.systemMedium])
    }
}

/// The calendar widget reads Calendar itself (with the access the app was given): fresh whenever
/// iOS asks, even when Inbox hasn't been open; what the app shared fills in otherwise.
struct CalendarProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: Date(), glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(context.isPreview ? GlanceEntry(date: Date(), glance: .sample) : entry(Date()))
    }

    /// Now, each event's end, and midnight, when today moves on.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date()
        let first = entry(now)
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let later = ([midnight] + (first.glance.upcoming ?? []).flatMap { [$0.start, $0.end] }).filter { $0 > now }.sorted().prefix(16)
        completion(Timeline(entries: [first] + later.map { entry($0) }, policy: .atEnd))
    }

    private func entry(_ now: Date) -> GlanceEntry {
        var g = Glance.load() ?? .empty
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return GlanceEntry(date: now, glance: g) }
        let store = EKEventStore(), cal = Calendar.current
        let day = cal.startOfDay(for: now)
        let ahead = store.events(matching: store.predicateForEvents(withStart: now, end: day.addingTimeInterval(15 * 86_400), calendars: nil))
            .filter { $0.endDate > now }.sorted { $0.startDate < $1.startDate }
        g.upcoming = ahead.prefix(8).map {
            Glance.Event(id: $0.calendarItemIdentifier, title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                         color: hex($0.calendar.cgColor), join: MeetingLink.find(in: $0.url?.absoluteString, $0.location, $0.notes))
        }
        let month = cal.dateInterval(of: .month, for: now)!
        let span = store.events(matching: store.predicateForEvents(withStart: month.start, end: cal.date(byAdding: .month, value: 1, to: month.end)!, calendars: nil))
        g.busyDays = Glance.daysTouched(span.map { ($0.startDate, $0.endDate) })
        return GlanceEntry(date: now, glance: g)
    }
}

/// A calendar's colour as 0xRRGGBB.
private func hex(_ c: CGColor?) -> UInt32? {
    guard let c = c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
          let p = c.components, p.count >= 3 else { return nil }
    return UInt32(max(0, min(1, p[0])) * 255) << 16 | UInt32(max(0, min(1, p[1])) * 255) << 8 | UInt32(max(0, min(1, p[2])) * 255)
}

struct CalendarWidgetView: View {
    let entry: GlanceEntry
    /// Tinted or clear Home Screens make every colour white: today then stands out by weight and its bar.
    @Environment(\.widgetRenderingMode) private var mode
    private var cal: Calendar { Calendar.current }
    private var accent: Color { mode == .fullColor ? codeGreen : .primary }

    var body: some View {
        HStack(spacing: 16) {
            month.frame(maxWidth: .infinity)
            agenda.frame(maxWidth: .infinity, alignment: .leading)
        }
        .widgetURL(URL(string: "inbox://calendar"))
    }

    // The month, quietly: days gone by pale, today in the accent with a bar under it, a faint bar
    // under each day with something on it.
    private var month: some View {
        let now = entry.date
        let range = cal.dateInterval(of: .month, for: now)!
        let first = cal.dateInterval(of: .weekOfMonth, for: range.start)!.start
        let busy = Set((entry.glance.busyDays ?? []).map { cal.startOfDay(for: $0) })
        let weeks = Int(ceil(range.end.timeIntervalSince(first) / (7 * 86_400)))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(now.formatted(.dateTime.month(.wide))).font(.system(size: 13, weight: .bold))
                Text(now.formatted(.dateTime.year())).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 0, verticalSpacing: 3) {
                ForEach(0..<weeks, id: \.self) { w in
                    GridRow {
                        ForEach(0..<7, id: \.self) { i in
                            let d = cal.date(byAdding: .day, value: w * 7 + i, to: first)!
                            dayCell(d, inMonth: range.contains(d), today: cal.isDate(d, inSameDayAs: now),
                                    past: d < cal.startOfDay(for: now), busy: busy.contains(cal.startOfDay(for: d)))
                        }
                    }
                }
            }
        }
    }

    private func dayCell(_ d: Date, inMonth: Bool, today: Bool, past: Bool, busy: Bool) -> some View {
        VStack(spacing: 2) {
            Text(d.formatted(.dateTime.day())).font(.system(size: 10.5, weight: today ? .black : .regular).monospacedDigit())
                .foregroundStyle(today ? AnyShapeStyle(accent) : past ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            Capsule().fill(today ? AnyShapeStyle(accent) : busy ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.clear))
                .frame(width: today ? 10 : 6, height: 2)
        }
        .frame(maxWidth: .infinity)
        .opacity(inMonth ? 1 : 0)
    }

    // What's next: today's events as cards in their calendar's colour; on a free day a picture in its
    // circle, a friendly word, and the next thing ahead in a capsule.
    private var agenda: some View {
        let now = entry.date
        let ahead = (entry.glance.upcoming ?? entry.glance.events).filter { $0.end > now }
        let today = ahead.filter { cal.isDate($0.start, inSameDayAs: now) || ($0.start < now && $0.end > now) }
        return Group {
            if today.isEmpty {
                let free = Glance.freeDay(now)
                let tint = mode == .fullColor ? (Self.tints[free.symbol] ?? codeGreen) : Color.primary
                VStack(spacing: 5) {
                    ZStack {
                        Circle().fill(tint.opacity(mode == .fullColor ? 0.22 : 0.15)).frame(width: 50, height: 50)
                        Image(systemName: free.symbol).font(.system(size: 23, weight: .semibold)).foregroundStyle(tint)
                    }
                    Text(free.title.ui).font(.system(size: 12.5, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(free.line.ui).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    if let next = ahead.first {
                        Text(String(format: "Next · %@".ui, nextLabel(next, now: now)))
                            .font(.system(size: 9.5, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.primary.opacity(0.12), in: Capsule())
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(today.prefix(3)) { e in card(e) }
                    if today.count > 3 {
                        Text(String(format: "%lld more".ui, today.count - 3)).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// Each free day's picture in its own colour.
    static let tints: [String: Color] = [
        "sun.max.fill": .yellow, "cup.and.saucer.fill": .brown, "leaf.fill": .green, "figure.walk": .orange,
        "book.fill": .indigo, "moon.stars.fill": .purple, "sparkles": .pink,
    ]

    /// "Tomorrow 10:00", else "Wed 10:00"; all day: just the day.
    private func nextLabel(_ e: Glance.Event, now: Date) -> String {
        let day = cal.isDate(e.start, inSameDayAs: cal.date(byAdding: .day, value: 1, to: now)!) ? "Tomorrow".ui
            : e.start.formatted(.dateTime.weekday(.abbreviated))
        return e.allDay ? day : day + " " + e.start.formatted(date: .omitted, time: .shortened)
    }

    private func card(_ e: Glance.Event) -> some View {
        let color = mode == .fullColor ? e.color.map { Color(red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255,
                                                             blue: Double($0 & 0xFF) / 255) } ?? codeGreen : Color.primary
        return VStack(alignment: .leading, spacing: 0) {
            Text(e.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).privacySensitive()
            Text(e.allDay ? "All day".ui : e.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(mode == .fullColor ? 0.3 : 0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
#endif

#if os(iOS)
// MARK: Next event (Home Screen medium, Lock Screen)

/// The next event: how soon, Join for its call, and the time in your other cities. On the Lock Screen,
/// its time, title and how soon.
struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "next", provider: CalendarProvider()) { entry in
            NextEventView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Event".ui)
        .description("How soon, and Join for its call.".ui)
        .supportedFamilies([.systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct NextEventView: View {
    let entry: GlanceEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    private var cal: Calendar { Calendar.current }
    private var accent: Color { mode == .fullColor ? codeGreen : .primary }

    /// A timed event first; an all-day one only when nothing timed is ahead.
    private var next: Glance.Event? {
        let ahead = (entry.glance.upcoming ?? entry.glance.events).filter { $0.end > entry.date }
        return ahead.first { !$0.allDay } ?? ahead.first
    }

    var body: some View {
        if let e = next {
            switch family {
            case .accessoryInline: Text("\(e.start.formatted(date: .omitted, time: .shortened)) \(e.title)").privacySensitive()
            case .accessoryRectangular: lock(e)
            default: medium(e)
            }
        } else {
            Text("Nothing ahead".ui).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                .widgetURL(URL(string: "inbox://calendar"))
        }
    }

    /// "IN 25 MIN" (ticking by itself), "NOW", "TOMORROW 9:00", "WED 10:00".
    @ViewBuilder private func when(_ e: Glance.Event) -> some View {
        let now = entry.date
        if e.start <= now { Text("Now".ui) }
        else if cal.isDate(e.start, inSameDayAs: now) { Text("In".ui + " ") + Text(e.start, style: .relative) }
        else if cal.isDate(e.start, inSameDayAs: cal.date(byAdding: .day, value: 1, to: now)!) {
            Text("Tomorrow".ui + " " + (e.allDay ? "" : e.start.formatted(date: .omitted, time: .shortened)))
        } else {
            Text(e.start.formatted(.dateTime.weekday(.abbreviated)) + " " + (e.allDay ? "" : e.start.formatted(date: .omitted, time: .shortened)))
        }
    }

    private func medium(_ e: Glance.Event) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                when(e).font(.system(size: 10, weight: .bold)).textCase(.uppercase).foregroundStyle(accent)
                Spacer()
                if e.join != nil { Image(systemName: "video.fill").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Text(e.title).font(.system(size: 17, weight: .bold)).lineLimit(1).privacySensitive()
            Text(e.allDay ? "All day".ui : (e.start..<e.end).formatted(.interval.hour().minute()))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if let join = e.join {
                    Link(destination: join) {
                        Label("Join".ui, systemImage: "video.fill").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(mode == .fullColor ? Color.black : Color.primary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(mode == .fullColor ? AnyShapeStyle(codeGreen) : AnyShapeStyle(.primary.opacity(0.18)), in: Capsule())
                    }
                }
                if !e.allDay {
                    ForEach((entry.glance.zones ?? []).prefix(2), id: \.id) { z in
                        if let tz = TimeZone(identifier: z.id) {
                            let hour = cal.dateComponents(in: tz, from: e.start).hour ?? 12
                            HStack(spacing: 3) {
                                Image(systemName: hour < 7 || hour >= 22 ? "moon.fill" : "sun.max.fill").font(.system(size: 9))
                                    .foregroundStyle(mode == .fullColor ? (hour < 7 || hour >= 22 ? Color.indigo : .yellow) : .primary)
                                Text("\(z.short) \(e.start.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: tz)))")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5).background(.primary.opacity(0.1), in: Capsule())
                        }
                    }
                }
            }
        }
        .widgetURL(URL(string: "inbox://calendar"))
    }

    private func lock(_ e: Glance.Event) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(e.allDay ? "All day".ui : e.start.formatted(date: .omitted, time: .shortened), systemImage: "calendar")
                .font(.system(size: 12, weight: .semibold))
            Text(e.title).font(.system(size: 14, weight: .bold)).lineLimit(1).privacySensitive()
            when(e).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(e.join ?? URL(string: "inbox://calendar"))
    }
}

// MARK: Today (small, like a calendar's icon)

/// The weekday and the day, as a calendar app's icon.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: CalendarProvider()) { entry in
            TodayView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today".ui)
        .description("The date, as a calendar's icon.".ui)
        .supportedFamilies([.systemSmall])
    }
}

struct TodayView: View {
    let entry: GlanceEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(spacing: -4) {
            Text(entry.date.formatted(.dateTime.weekday(.wide))).font(.system(size: 15, weight: .semibold))
                .textCase(.uppercase).foregroundStyle(mode == .fullColor ? codeGreen : .primary).widgetAccentable()
            Text(entry.date.formatted(.dateTime.day())).font(.system(size: 76, weight: .light, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(URL(string: "inbox://calendar"))
    }
}
#endif

#if os(iOS) && !FREE_TEAM
// MARK: Inbox at a glance (large)

/// Unread per account and the newest unread mail; shared by the app through the App Group.
struct DigestWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "digest", provider: GlanceProvider()) { entry in
            DigestView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Inbox at a Glance".ui)
        .description("Unread per account, and the newest mail.".ui)
        .supportedFamilies([.systemLarge])
    }
}

struct DigestView: View {
    let entry: GlanceEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let g = entry.glance
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Inbox").font(.system(size: 18, weight: .bold))
                Spacer()
                ForEach(Array((g.accounts ?? []).enumerated()), id: \.offset) { _, a in
                    HStack(spacing: 4) {
                        Text(a.mark).font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white).frame(width: 17, height: 17)
                            .background(mode == .fullColor ? color(a.color) : Color.primary.opacity(0.4), in: Circle())
                        Text("\(a.unread)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
            }
            if g.mails.isEmpty {
                Spacer()
                Text("All read".ui).font(.system(size: 14)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(g.mails.prefix(6)) { m in
                    Link(destination: openURL(m.id)) {
                        HStack(spacing: 9) {
                            Text(initials(m.from)).font(.system(size: 11, weight: .semibold)).frame(width: 30, height: 30)
                                .background(.primary.opacity(0.12), in: Circle())
                            VStack(alignment: .leading, spacing: 0) {
                                Text(m.from).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).privacySensitive()
                                Text(m.subject).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                            }
                            Spacer(minLength: 4)
                            Text(m.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .widgetURL(URL(string: "inbox://inbox"))
    }

    private func initials(_ name: String) -> String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }
    private func color(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

// MARK: Trip countdown (small)

/// The next flight, train or bus found in your mail, counting down.
struct TripWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "trip", provider: GlanceProvider()) { entry in
            TripView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Trip".ui)
        .description("Your next flight or train, from your mail.".ui)
        .supportedFamilies([.systemSmall])
    }
}

struct TripView: View {
    let entry: GlanceEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if let t = entry.glance.trip, t.start > entry.date {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: entry.date),
                                                       to: Calendar.current.startOfDay(for: t.start)).day ?? 0
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: t.kind == "flight" ? "airplane" : t.kind == "train" ? "tram.fill" : "bus.fill")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(mode == .fullColor ? Color.cyan : .primary)
                Text(days == 0 ? "Today".ui : days == 1 ? "Tomorrow".ui : String(format: "in %lld days".ui, days))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(t.title).font(.system(size: 12, weight: .semibold)).lineLimit(2).privacySensitive()
                Spacer(minLength: 0)
                Text(t.start.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "airplane").font(.system(size: 22)).foregroundStyle(.secondary)
                Text("No trip ahead".ui).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
#endif
