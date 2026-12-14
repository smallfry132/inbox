import SwiftUI
import EventKit
import InboxCore

/// Edit an event, or make a new one, in Apple Calendar's store: what you
/// change here is what Calendar and your other devices see.
struct EventEditor: View {
    /// nil: a new event.
    let event: EKEvent?
    var suggestedStart: Date = Date()
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var allDay = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var location = ""
    @State private var notes = ""
    @State private var calendarID = ""
    @State private var alert = 15
    @State private var repeats = Repeat.never
    @State private var loadedRepeat = Repeat.never
    @State private var askSpan: Action?
    @State private var error: String?
    /// What the title was read as, for a new event typed as a sentence.
    @State private var quick: QuickEvent?

    enum Repeat: String, CaseIterable { case never = "Never", daily = "Every day", weekly = "Every week", monthly = "Every month", yearly = "Every year" }
    enum Action { case save, delete }

    private var store: EKEventStore { CalendarModel.shared.events }
    private var calendars: [EKCalendar] { store.calendars(for: .event).filter(\.allowsContentModifications).sorted { $0.title < $1.title } }
    /// You're invited, not organizing: your copy changes, the invitation doesn't.
    private var invited: Bool { event?.organizer.map { !$0.isCurrentUser } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(event == nil ? "New Event" : "Edit Event").font(size: 18, weight: .semibold)
            TextField(event == nil ? "Title, or “Lunch with Anna Fri 1pm at Café”" : "Title", text: $title).textFieldStyle(.roundedBorder)
                .onChange(of: title) { _, typed in if event == nil { read(typed) } }
            if let quick, quick.understood {
                Label(quickText(quick), systemImage: "text.badge.checkmark").font(size: 12).foregroundStyle(Palette.muted)
            }
            Form {
                Toggle("All day", isOn: $allDay)
                DatePicker("Starts", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                    .onChange(of: start) { old, new in
                                // Set by the typed sentence: its end is already right.
                                if quick?.start != new { end = end.addingTimeInterval(new.timeIntervalSince(old)) }
                            }
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                Picker("Repeat", selection: $repeats) { ForEach(Repeat.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Alert", selection: $alert) {
                    Text("None").tag(-1)
                    ForEach([0, 5, 15, 30, 60, 1440], id: \.self) { m in
                        Text(m == 0 ? "At time of event" : m == 1440 ? "1 day before" : m == 60 ? "1 hour before" : "\(m) minutes before").tag(m)
                    }
                }
                Picker("Calendar", selection: $calendarID) {
                    ForEach(calendars, id: \.calendarIdentifier) { c in
                        Label { Text(c.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(cgColor: c.cgColor)) }
                            .tag(c.calendarIdentifier)
                    }
                }
                TextField("Location or link", text: $location)
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...6)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            if invited {
                Label("You were invited: changes stay in your calendar and the organizer isn't told. To ask for another time, use Propose New Time.",
                      systemImage: "info.circle")
                    .font(size: 11.5).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(size: 12).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if event != nil {
                    Button("Delete Event", role: .destructive) { run(.delete) }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { run(.save) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || calendarID.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear(perform: load)
        .confirmationDialog(askSpan == .delete ? "Delete a repeating event" : "Change a repeating event",
                            isPresented: Binding(get: { askSpan != nil }, set: { if !$0 { askSpan = nil } })) {
            Button("Only This Event") { if let a = askSpan { perform(a, span: .thisEvent) } }
            Button("All Future Events") { if let a = askSpan { perform(a, span: .futureEvents) } }
        }
    }

    private func load() {
        if let e = event {
            title = e.title ?? ""
            allDay = e.isAllDay
            start = e.startDate
            end = e.endDate
            location = e.location ?? ""
            notes = e.notes ?? ""
            calendarID = e.calendar.calendarIdentifier
            alert = e.alarms?.first.map { Int(-$0.relativeOffset / 60) } ?? -1
            loadedRepeat = Self.repeatOf(e)
            repeats = loadedRepeat
        } else {
            let hour = Calendar.current.dateInterval(of: .hour, for: suggestedStart)?.end ?? suggestedStart
            start = hour
            end = hour.addingTimeInterval(3600)
            calendarID = store.defaultCalendarForNewEvents?.calendarIdentifier ?? calendars.first?.calendarIdentifier ?? ""
        }
    }

    /// A new event typed as a sentence: the day, time and place it names fill the fields as you type.
    private func read(_ typed: String) {
        let q = QuickEntry.parse(typed)
        quick = q
        if let s = q.start { start = s; end = q.end ?? s.addingTimeInterval(3600); allDay = q.allDay }
        if let l = q.location { location = l }
    }

    private func quickText(_ q: QuickEvent) -> String {
        var parts = [q.title.isEmpty ? "Untitled" : q.title]
        if let s = q.start {
            parts.append(q.allDay ? s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                : s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                  + (q.end.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
        }
        if let l = q.location { parts.append(l) }
        return parts.joined(separator: " · ")
    }

    private func run(_ action: Action) {
        if event?.hasRecurrenceRules == true { askSpan = action } else { perform(action, span: .thisEvent) }
    }

    private func perform(_ action: Action, span: EKSpan) {
        do {
            if action == .delete, let e = event {
                try store.remove(e, span: span, commit: true)
                dismiss()
                return
            }
            let e = event ?? EKEvent(eventStore: store)
            e.title = quick.map { $0.understood && !$0.title.isEmpty ? $0.title : title } ?? title
            e.isAllDay = allDay
            e.startDate = start
            e.endDate = allDay ? max(end, start) : end
            e.location = location.isEmpty ? nil : location
            e.notes = notes.isEmpty ? nil : notes
            if let c = calendars.first(where: { $0.calendarIdentifier == calendarID }) { e.calendar = c }
            e.alarms = alert < 0 ? nil : [EKAlarm(relativeOffset: TimeInterval(-alert * 60))]
            if repeats != loadedRepeat || event == nil {
                e.recurrenceRules = Self.rule(repeats).map { [$0] }
            }
            try store.save(e, span: span, commit: true)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func rule(_ r: Repeat) -> EKRecurrenceRule? {
        let f: EKRecurrenceFrequency
        switch r {
        case .never: return nil
        case .daily: f = .daily
        case .weekly: f = .weekly
        case .monthly: f = .monthly
        case .yearly: f = .yearly
        }
        return EKRecurrenceRule(recurrenceWith: f, interval: 1, end: nil)
    }

    static func repeatOf(_ e: EKEvent) -> Repeat {
        guard let r = e.recurrenceRules?.first, r.interval == 1 else { return .never }
        switch r.frequency {
        case .daily: return .daily
        case .weekly: return .weekly
        case .monthly: return .monthly
        case .yearly: return .yearly
        @unknown default: return .never
        }
    }
}

/// Propose other times for a meeting, as Teams and Outlook do: the first
/// goes as a proposal the organizer can accept in one click, every one of
/// them is written in the mail.
struct ProposeTimeSheet: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let invite: Invitation
    /// The account it came to, when known.
    var account: String?
    var inReplyTo: String?
    @State private var from = ""
    @State private var starts: [Date] = []
    @State private var comment = ""

    private var length: TimeInterval { max(900, (invite.end ?? invite.start.addingTimeInterval(3600)).timeIntervalSince(invite.start)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Propose New Time").font(size: 18, weight: .semibold)
            Text("\u{201C}\(invite.title)\u{201D} · now \(invite.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))")
                .font(size: 12.5).foregroundStyle(Palette.muted)
            ForEach(starts.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(size: 12, weight: .semibold).foregroundStyle(Palette.muted).frame(width: 14)
                    DatePicker("Time \(i + 1)", selection: $starts[i], displayedComponents: invite.allDay ? [.date] : [.date, .hourAndMinute])
                        .labelsHidden()
                    if !invite.allDay {
                        Text("– \(starts[i].addingTimeInterval(length).formatted(date: .omitted, time: .shortened))")
                            .font(size: 12).foregroundStyle(Palette.muted)
                    }
                    if let zone = invite.zone, zone.secondsFromGMT(for: starts[i]) != TimeZone.current.secondsFromGMT(for: starts[i]) {
                        Text(DateChips.written(starts[i], in: zone)).font(size: 11.5).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    if starts.count > 1 {
                        Button { starts.remove(at: i) } label: { Image(systemName: "minus.circle").accessibilityLabel("Remove this time") }.buttonStyle(.plain).foregroundStyle(Palette.muted)
                            .help("Remove this time")
                    }
                }
            }
            if starts.count < 3 {
                Button { starts.append((starts.last ?? invite.start).addingTimeInterval(86_400)) } label: {
                    Label("Add another time", systemImage: "plus")
                }
                .buttonStyle(.plain).font(size: 12.5).foregroundStyle(Palette.muted)
            }
            TextField("Message to the organizer (optional)", text: $comment, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5)
            if store.accounts.count > 1 {
                Picker("From", selection: $from) {
                    ForEach(store.accounts) { Text($0.email).tag($0.id) }
                }
            }
            Text("Goes to \(invite.organizer?.email ?? "the organizer"). Outlook and Teams show the first time as a proposal they can accept; every time is in the mail text.")
                .font(size: 11.5).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send") {
                    store.proposeTimes(invite, from: from, inReplyTo: inReplyTo, starts: starts, length: length, comment: comment)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(starts.isEmpty || from.isEmpty || invite.organizer == nil)
            }
        }
        .padding(22)
        .frame(width: 480)
        .onAppear {
            from = account ?? store.accounts.first?.id ?? ""
            starts = [invite.start.addingTimeInterval(86_400)]
        }
    }
}

extension EKEvent {
    /// This event as an Invitation, to propose another time to its organizer.
    var asInvitation: Invitation? {
        guard let organizer, !organizer.isCurrentUser,
              let email = organizer.url.absoluteString.split(separator: ":", maxSplits: 1).last.map(String.init), email.contains("@")
        else { return nil }
        return Invitation(uid: calendarItemExternalIdentifier ?? calendarItemIdentifier, title: title ?? "", start: startDate, end: endDate,
                          allDay: isAllDay, organizer: Address(name: organizer.name ?? "", email: email.removingPercentEncoding ?? email),
                          recurrenceID: hasRecurrenceRules ? occurrenceDate : nil)
    }

    /// Which of your addresses was invited, to send from it.
    var myAddress: String? {
        attendees?.first(where: \.isCurrentUser).flatMap { $0.url.absoluteString.split(separator: ":", maxSplits: 1).last.map(String.init) }
    }
}
