import SwiftUI
import EventKit
import CoreLocation
import InboxCore

/// "2 dates in this mail": each found date as a chip, in your time, with
/// the written time beside it when the mail named another zone.
struct DateChips: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary
    let text: String
    /// A newsletter or other mass mail: only dates with a time count there.
    var bulk = false
    /// A renewal's day: its own card says it already.
    var except: Date? = nil
    @State private var adding: FoundDate?

    var body: some View {
        let found = store.scan(bulk ? "dates-bulk" : "dates", message.id, text, nil, empty: [FoundDate]()) { [text, bulk, forwarded = DateFinder.forwarded(message.subject)] in
            DateFinder.find(in: text, bulk: bulk, forwarded: forwarded)
        }.filter { d in except.map { !Calendar.current.isDate($0, inSameDayAs: d.start) } ?? true }
        if !found.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(Palette.muted)
                Text(found.count == 1 ? "A date in this mail" : "\(found.count) dates in this mail")
                    .font(size: 12.5).foregroundStyle(Palette.muted)
                ForEach(Array(found.enumerated()), id: \.offset) { _, d in
                    Button { adding = d } label: {
                        Text(Self.label(d))
                            .font(size: 12)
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
                // The call in the mail, if any: its link on the event, its dial-in numbers in the notes.
                AddEventView(found: item.date, message: message, end: item.date.end, note: MeetingLink.dialIn(in: text), url: MeetingLink.find(in: text))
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

/// A booking found in the mail: a flight, a hotel stay, a table… with its
/// times in your zone, and Add to Calendar.
struct ReservationCard: View {
    let reservation: Reservation
    let message: MessageSummary
    @State private var adding = false

    var body: some View {
        let r = reservation
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: Self.icon(r.kind))
                .font(size: 15).foregroundStyle(Palette.muted)
                .frame(width: 32, height: 32)
                .background(Palette.ground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title).font(size: 13.5, weight: .semibold)
                Text(Self.when(r)).font(size: 12.5)
                if let place = r.location { Text(place).font(size: 12).foregroundStyle(Palette.muted).lineLimit(2) }
                if let c = r.confirmation {
                    Text(String(format: "Booking %@".ui, c)).font(size: 12).foregroundStyle(Palette.muted).textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            Button("Add to Calendar") { adding = true }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $adding) {
            AddEventView(found: FoundDate(text: r.title, start: r.start, allDay: r.allDay, zone: r.zone), message: message,
                         title0: Self.calendarTitle(r), end: r.end,
                         location: r.placeName.map { name in [name, r.address].compactMap { $0 }.joined(separator: "\n") } ?? r.location,
                         address: r.address, note: Self.details(r, from: message), mentionMail: false)
        }
    }

    static func icon(_ kind: Reservation.Kind) -> String {
        switch kind {
        case .flight: "airplane"
        case .hotel: "bed.double"
        case .event: "ticket"
        case .train: "tram"
        case .bus: "bus"
        case .restaurant: "fork.knife"
        }
    }

    /// "Hotel Alfama Lisboa", "Flight LH 1234 BER → LIS": the place itself, as Apple's suggestions name a stay.
    static func calendarTitle(_ r: Reservation) -> String {
        r.kind == .flight ? String(format: "Flight %@".ui, r.title) : r.title
    }

    /// The event's notes as Apple's suggestions write them: who it's booked with, the number, the phone.
    static func details(_ r: Reservation, from message: MessageSummary) -> String {
        [message.from.name.isEmpty ? nil : message.from.name,
         r.confirmation.map { String(format: "Reservation Number: %@".ui, $0) },
         r.phone.map { String(format: "Telephone: %@".ui, $0) }].compactMap { $0 }.joined(separator: "\n")
    }

    /// In your time: "Fri 18 Dec, 10:45 – 14:20", or "Fri 18 Dec – Sun 27 Dec" for a stay.
    static func when(_ r: Reservation) -> String {
        if r.allDay {
            let day = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            return r.end.map { "\(r.start.formatted(day)) – \($0.formatted(day))" } ?? r.start.formatted(day)
        }
        let start = r.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        guard let end = r.end else { return start }
        let sameDay = Calendar.current.isDate(r.start, inSameDayAs: end)
        return "\(start) – \(sameDay ? end.formatted(date: .omitted, time: .shortened) : end.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))"
    }
}

/// The event, checked before it goes into Calendar: title, time (yours,
/// and as written), length, alert.
struct AddEventView: View {
    /// "45 min", "1 hr", "3 hr, 5 min": hours and minutes, in the reader's language.
    static func length(_ minutes: Int) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .short
        return f.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
    }

    let found: FoundDate
    /// nil for an .ics file opened from Finder.
    let message: MessageSummary?
    /// From an invitation: its own title, end and place.
    var title0: String? = nil
    var end: Date? = nil
    var location: String? = nil
    /// Where to look the place up on the map ("Fatih, Istanbul, TR"), so Calendar shows it there.
    var address: String? = nil
    /// Added to the event's notes: a booking number.
    var note: String? = nil
    /// "From Airbnb <…>, “subject”" in the notes; a booking's own details say enough.
    var mentionMail = true
    /// The call to join, set as the event's URL.
    var url: URL? = nil
    /// From an invitation: its series' rule goes along, and the event is remembered for its later mails.
    var invite: Invitation? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var start = Date()
    /// All-day events over several days: a hotel stay, check-in to check-out.
    @State private var lastDay = Date()
    @State private var minutes = 60
    @State private var allDay = false
    @State private var alert = UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true
    @State private var error: String?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add to Calendar").font(size: 18, weight: .semibold)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            Toggle("All day", isOn: $allDay)
            DatePicker("Starts", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
            if allDay {
                DatePicker("Ends", selection: $lastDay, in: start..., displayedComponents: [.date])
            }
            if !allDay {
                Picker("Length", selection: $minutes) {
                    ForEach(Array(Set([15, 30, 45, 60, 90, 120, minutes])).sorted(), id: \.self) { Text(Self.length($0)).tag($0) }
                }
                if let zone = found.zone, zone.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) {
                    Label("Written as \(DateChips.written(start, in: zone)). Shown in your time; Calendar keeps the event in \(zone.identifier).",
                          systemImage: "globe")
                        .font(size: 12).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Alert 15 minutes before", isOn: $alert).disabled(allDay)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(size: 12).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Goes into your default calendar.").font(size: 11.5).foregroundStyle(Palette.muted)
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
            lastDay = (found.allDay ? end : nil) ?? found.start
            if let end, end > found.start { minutes = max(5, Int(end.timeIntervalSince(found.start) / 60)) }
        }
    }

    /// Write-only access: Inbox can add events but never read your calendar.
    private func add() async {
        adding = true
        defer { adding = false }
        // Demo mode: into the made-up calendar, never yours.
        let events = MailStore.demo ? CalendarModel.shared.events : EKEventStore()
        do {
            let may = MailStore.demo ? true : try await events.requestWriteOnlyAccessToEvents()
            guard may else {
                error = "Inbox isn't allowed to add to Calendar. Turn it on in System Settings › Privacy & Security › Calendars."
                return
            }
            let event = EKEvent(eventStore: events)
            event.title = title
            event.isAllDay = allDay
            event.startDate = start
            event.endDate = allDay ? max(start, lastDay) : start.addingTimeInterval(TimeInterval(minutes * 60))
            if let zone = found.zone, !allDay { event.timeZone = zone }
            event.location = location
            event.url = url
            // A place with coordinates: Calendar shows it on a map, its address under its name.
            if let location, let address, let geo = try? await CLGeocoder().geocodeAddressString(address).first?.location {
                let place = EKStructuredLocation(title: location)
                place.geoLocation = geo
                event.structuredLocation = place
            }
            let from = mentionMail ? message.map { "From \($0.from.display) <\($0.from.email)>, \u{201C}\($0.subject)\u{201D}" } : nil
            event.notes = [note, from].compactMap { $0 }.joined(separator: "\n")
            if alert, !allDay { event.addAlarm(EKAlarm(relativeOffset: -15 * 60)) }
            if let invite, invite.occurrence == nil, let r = invite.recurrence { event.recurrenceRules = [EKRecurrenceRule(r)] }
            if MailStore.demo {
                event.calendar = CalendarModel.shared.defaultCalendar
                try CalendarModel.shared.save(event, span: .thisEvent)
            } else {
                event.calendar = events.defaultCalendarForNewEvents
                try events.save(event, span: .thisEvent)
            }
            if let invite { CalendarModel.shared.saved[invite.savedKey] = .init(event: CalendarModel.shared.remember(event), of: invite) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A subscription renewing or ending, or the last day to cancel: a reminder a week before, while
/// there's time to cancel.
struct RenewalCard: View {
    let renewal: Renewal
    let message: MessageSummary
    @State private var adding = false

    var body: some View {
        let day = renewal.date.formatted(.dateTime.day().month(.abbreviated).year())
        let (icon, words): (String, String) = switch renewal.kind {
        case .renews: ("arrow.triangle.2.circlepath", String(format: "Renews on %@".ui, day))
        case .ends: ("calendar.badge.clock", String(format: "Ends on %@".ui, day))
        case .cancelBy: ("calendar.badge.exclamationmark", String(format: "Cancel by %@".ui, day))
        }
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Palette.muted).accessibilityHidden(true)
            Text(words).font(size: 12.5, weight: .semibold)
            Spacer(minLength: 8)
            Button("Remind Me") { adding = true }
                .help("A reminder a week before, while there's time to cancel".ui)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .sheet(isPresented: $adding) {
            AddEventView(found: FoundDate(text: renewal.text, start: renewal.remindOn(), allDay: true, zone: nil), message: message,
                         title0: String(format: "%@ · %@".ui, message.from.display, words))
        }
    }
}
