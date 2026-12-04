import SwiftUI
import EventKit
import InboxCore

/// "2 dates in this mail": each found date as a chip, in your time, with
/// the written time beside it when the mail named another zone.
struct DateChips: View {
    let message: MessageSummary
    let text: String
    @State private var adding: FoundDate?

    var body: some View {
        let found = DateFinder.find(in: text)
        if !found.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(Palette.muted)
                Text(found.count == 1 ? "A date in this mail" : "\(found.count) dates in this mail")
                    .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                ForEach(Array(found.enumerated()), id: \.offset) { _, d in
                    Button { adding = d } label: {
                        Text(Self.label(d))
                            .font(.system(size: 12))
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Palette.ground, in: Capsule())
                            .overlay(Capsule().strokeBorder(Palette.hairline))
                    }
                    .buttonStyle(.plain)
                    .help("Add to Calendar: \u{201C}\(d.text)\u{201D}")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .sheet(item: Binding(get: { adding.map { Identified(date: $0) } }, set: { adding = $0?.date })) { item in
                AddEventView(found: item.date, message: message)
            }
        }
    }

    struct Identified: Identifiable { let date: FoundDate; var id: Date { date.start } }

    static func label(_ d: FoundDate) -> String {
        if d.allDay { return d.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        let mine = d.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        guard let zone = d.zone, zone.secondsFromGMT(for: d.start) != TimeZone.current.secondsFromGMT(for: d.start) else { return mine }
        return "\(mine) · \(written(d.start, in: zone))"
    }

    /// "15:00 Tokyo": the time as the mail wrote it.
    static func written(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = zone
        let place = zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
        return "\(date.formatted(style)) \(place)"
    }
}

/// The event, checked before it goes into Calendar: title, time (yours,
/// and as written), length, alert.
struct AddEventView: View {
    let found: FoundDate
    /// nil for an .ics file opened from Finder.
    let message: MessageSummary?
    /// From an invitation: its own title, end and place.
    var title0: String? = nil
    var end: Date? = nil
    var location: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var start = Date()
    @State private var minutes = 60
    @State private var allDay = false
    @State private var alert = UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true
    @State private var error: String?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add to Calendar").font(.system(size: 18, weight: .semibold))
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            Toggle("All day", isOn: $allDay)
            DatePicker("Starts", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
            if !allDay {
                Picker("Length", selection: $minutes) {
                    ForEach(Array(Set([15, 30, 45, 60, 90, 120, minutes])).sorted(), id: \.self) { Text($0 < 60 ? "\($0) min" : "\(Double($0) / 60, specifier: "%.4g") h").tag($0) }
                }
                if let zone = found.zone, zone.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) {
                    Label("Written as \(DateChips.written(start, in: zone)). Shown in your time; Calendar keeps the event in \(zone.identifier).",
                          systemImage: "globe")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Alert 15 minutes before", isOn: $alert).disabled(allDay)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Goes into your default calendar.").font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(adding ? "Adding…" : "Add") { Task { await add() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || adding)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            title = title0 ?? (message?.subject ?? "").replacingOccurrences(of: #"^(re|fwd?|aw|wg):\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            start = found.start
            allDay = found.allDay
            if let end, end > found.start { minutes = max(5, Int(end.timeIntervalSince(found.start) / 60)) }
        }
    }

    /// Write-only access: Inbox can add events but never read your calendar.
    private func add() async {
        adding = true
        defer { adding = false }
        let events = EKEventStore()
        do {
            guard try await events.requestWriteOnlyAccessToEvents() else {
                error = "Inbox isn't allowed to add to Calendar. Turn it on in System Settings › Privacy & Security › Calendars."
                return
            }
            let event = EKEvent(eventStore: events)
            event.title = title
            event.isAllDay = allDay
            event.startDate = start
            event.endDate = allDay ? start : start.addingTimeInterval(TimeInterval(minutes * 60))
            if let zone = found.zone, !allDay { event.timeZone = zone }
            event.location = location
            if let message { event.notes = "From \(message.from.display) <\(message.from.email)>, \u{201C}\(message.subject)\u{201D}" }
            if alert, !allDay { event.addAlarm(EKAlarm(relativeOffset: -15 * 60)) }
            event.calendar = events.defaultCalendarForNewEvents
            try events.save(event, span: .thisEvent)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
