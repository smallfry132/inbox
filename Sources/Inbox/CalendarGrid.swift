import SwiftUI
import EventKit
import InboxCore

/// The calendar card: Next (the list), Week and Month, with ‹ Today ›.
struct CalendarMain: View {
    let model: CalendarModel
    @AppStorage("calendarMode") private var mode = Mode.week
    @State private var anchor = Date()

    enum Mode: String, CaseIterable { case next = "Next", week = "Week", month = "Month" }

    private var cal: Calendar { Calendar.current }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                if mode != .next {
                    HStack(spacing: 2) {
                        Door(icon: "chevron.left", help: mode == .week ? "Previous week" : "Previous month") { step(-1) }
                        Button("Today") { anchor = Date() }.buttonStyle(.plain).font(.system(size: 12))
                            .padding(.horizontal, 8).frame(height: Metrics.door)
                        Door(icon: "chevron.right", help: mode == .week ? "Next week" : "Next month") { step(1) }
                    }
                }
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Open Calendar")
            }
            .padding(.horizontal, 20).frame(height: Metrics.strip)
            Divider().overlay(Palette.hairline)
            switch mode {
            case .next: Agenda(model: model)
            case .week: WeekGrid(model: model, start: weekStart)
            case .month: MonthGrid(model: model, month: anchor) { day in anchor = day; mode = .week }
            }
        }
        // ⌘← / ⌘→ step, ⌘T today, as in Calendar.
        .background {
            Group {
                Button("") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("") { step(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("") { anchor = Date() }.keyboardShortcut("t", modifiers: .command)
            }
            .hidden()
        }
    }

    private var weekStart: Date { cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? cal.startOfDay(for: anchor) }

    private func step(_ n: Int) {
        guard mode != .next else { return }
        anchor = cal.date(byAdding: mode == .week ? .weekOfYear : .month, value: n, to: anchor) ?? anchor
    }

    private var title: String {
        switch mode {
        case .next: return "Next \(CalendarModel.days) days"
        case .month: return anchor.formatted(.dateTime.month(.wide).year())
        case .week:
            let end = cal.date(byAdding: .day, value: 6, to: weekStart)!
            let sameMonth = cal.isDate(weekStart, equalTo: end, toGranularity: .month)
            let first = weekStart.formatted(sameMonth ? .dateTime.day() : .dateTime.day().month(.wide))
            return "\(first) – \(end.formatted(.dateTime.day().month(.wide).year()))"
        }
    }
}

/// Seven days side by side, all-day events on top, the hours below.
struct WeekGrid: View {
    let model: CalendarModel
    let start: Date
    @State private var picked: String?
    private let hour: CGFloat = 44
    private let gutter: CGFloat = 46
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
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
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 32)
            if !allDay.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    Text("all-day").font(.system(size: 9.5)).foregroundStyle(Palette.muted).frame(width: gutter, alignment: .trailing).padding(.trailing, 6)
                    ForEach(days, id: \.self) { day in
                        VStack(spacing: 2) {
                            ForEach(allDay.filter { Self.touches($0, day) }.prefix(3), id: \.occurrenceID) { e in
                                chip(e, line: e.title ?? "")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(.horizontal, 2)
                    }
                }
                .padding(.bottom, 4)
            }
            Divider().overlay(Palette.hairline)
            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(h == 0 ? "" : cal.date(bySettingHour: h, minute: 0, second: 0, of: start)!.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 9.5)).foregroundStyle(Palette.muted)
                                    .frame(width: gutter - 6, height: hour, alignment: .topTrailing)
                                    .offset(y: -6)
                                    .id(h)
                            }
                        }
                        .padding(.trailing, 6)
                        ForEach(days, id: \.self) { day in
                            dayColumn(day, events: timed.filter { Self.touches($0, day) })
                        }
                    }
                }
                .onAppear { proxy.scrollTo(7, anchor: .top) }
            }
        }
    }

    private func dayColumn(_ day: Date, events: [EKEvent]) -> some View {
        let dayStart = cal.startOfDay(for: day), dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let places = DayLayout.columns(events.map { (start: $0.startDate, end: $0.endDate) })
        let placed = zip(events, places).map { (event: $0, column: $1.column, of: $1.of) }
        return GeometryReader { g in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { _ in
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
                if cal.isDateInToday(day) {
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
        .frame(height: hour * 24)
        .frame(maxWidth: .infinity)
    }

    /// An event as a coloured block; click for its details.
    private func chip(_ e: EKEvent, line: String, time: Date? = nil, tall: Bool = false) -> some View {
        let colour = Color(cgColor: e.calendar.cgColor)
        return Button { picked = e.occurrenceID } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(line).font(.system(size: 11, weight: .medium)).lineLimit(tall ? 2 : 1)
                if tall, let time { Text(time.formatted(date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(Palette.muted) }
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(colour.opacity(0.18), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(colour).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(get: { picked == e.occurrenceID }, set: { if !$0 { picked = nil } })) {
            EventRow(event: e).padding(12).frame(width: 320)
        }
        .accessibilityLabel("\(line), \(e.startDate.formatted(date: .abbreviated, time: e.isAllDay ? .omitted : .shortened))")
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
    var open: (Date) -> Void
    private var cal: Calendar { Calendar.current }

    var body: some View {
        let first = cal.dateInterval(of: .month, for: month)!.start
        let gridStart = cal.dateInterval(of: .weekOfYear, for: first)!.start
        let days = (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: gridStart) }
        let all = model.events(from: gridStart, to: cal.date(byAdding: .day, value: 42, to: gridStart)!)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { d in
                    Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { day in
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
        return Button { open(day) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 12, weight: today ? .semibold : .regular))
                    .foregroundStyle(today ? Palette.ground : (inMonth ? Palette.ink : Palette.faint))
                    .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
                    .background(today ? Palette.ink : .clear, in: Capsule())
                ForEach(events.prefix(3), id: \.occurrenceID) { e in
                    let colour = Color(cgColor: e.calendar.cgColor)
                    HStack(spacing: 4) {
                        if e.isAllDay {
                            Text(e.title ?? "").font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
                                .background(colour.opacity(0.22), in: RoundedRectangle(cornerRadius: 3))
                        } else {
                            Circle().fill(colour).frame(width: 6, height: 6)
                            Text(e.title ?? "").font(.system(size: 10.5)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .opacity(inMonth ? 1 : 0.5)
                }
                if events.count > 3 {
                    Text("\(events.count - 3) more").font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the week of \(day.formatted(date: .complete, time: .omitted))")
        .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(events.count) events")
    }
}
