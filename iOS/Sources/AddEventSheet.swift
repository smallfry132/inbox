import SwiftUI
import InboxCore

/// i8 · A date from a mail (or a new event): the time as written, in your other zones,
/// which calendar, an alert. Saved on this iPhone through Calendar.
struct AddEventSheet: View {
    struct Proposal {
        var title: String
        var start: Date
        var allDay: Bool
        /// The zone written in the mail ("15:00 Tokyo time"), when there was one.
        var zone: TimeZone?
        /// "Mara's mail", for the event's notes.
        var sender: String?
        /// A written range's end, or an all-day event's last day.
        var end: Date? = nil
        var location: String? = nil
        /// More for the notes: an invitation's description, a call's dial-in numbers.
        var notes: String? = nil
        /// The call to join, set as the event's URL.
        var url: URL? = nil
        /// From an invitation: its series' rule goes along, and the event is remembered for its later mails.
        var invite: Invitation? = nil
    }

    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    let proposal: Proposal
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var allDay = false
    @State private var calendarID: String?
    @State private var location = ""
    /// What the title line was read as, for a new event typed as a sentence.
    @State private var quick: QuickEvent?
    @State private var alert = UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    card {
                        TextField(proposal.title.isEmpty ? "Title, or “Lunch with Anna Fri 1pm at Café”".ui : "Title".ui, text: $title, axis: .vertical)
                            .font(.ui(size: 17, weight: .semibold))
                            .onChange(of: title) { _, typed in if proposal.title.isEmpty { read(typed) } }
                        if let quick, quick.understood {
                            QuickLine(quick: quick).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Divider().overlay(Ink.hairline)
                        Toggle("All day".ui, isOn: $allDay.animation()).tint(Ink.accent)
                        DatePicker("Starts".ui, selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                            .onChange(of: start) { old, new in
                                // Set by the typed sentence: its end is already right.
                                if quick?.start != new { end = end.addingTimeInterval(new.timeIntervalSince(old)) }
                            }
                        if !allDay {
                            DatePicker("Ends".ui, selection: $end, in: start..., displayedComponents: [.date, .hourAndMinute])
                        }
                        if let zone = proposal.zone, zone.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) {
                            Text(String(format: "%@ %@, as written".ui, Zones.city(zone), Zones.time(start, in: zone)))
                                .font(.ui(size: 13)).italic().foregroundStyle(Ink.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !allDay, !zoneRows.isEmpty {
                        card {
                            row(Zones.name(calendar.here) + " · " + "you".ui, Text(Zones.time(start, in: .current)), bold: true)
                            ForEach(zoneRows, id: \.identifier) { z in
                                Divider().overlay(Ink.hairline)
                                row(Zones.city(z), ZoneTime(date: start, zone: z))
                            }
                        }
                    }
                    card {
                        if !calendar.writable.isEmpty {
                            Picker("Calendar".ui, selection: $calendarID) {
                                ForEach(calendar.writable) { c in Text("\(c.title) · \(c.detail)").tag(Optional(c.id)) }
                            }
                            .tint(Ink.ink)
                            Divider().overlay(Ink.hairline)
                        }
                        Toggle("Alert 15 minutes before".ui, isOn: $alert).tint(Ink.accent)
                        Divider().overlay(Ink.hairline)
                        TextField("Location".ui, text: $location)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(16)
            }
            .navigationTitle("Add to Calendar".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Words, as in compose and Settings: every sheet closes the same way.
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add".ui) { Task { await add() } }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                title = proposal.title
                start = proposal.start
                end = proposal.end ?? (proposal.allDay ? proposal.start : proposal.start.addingTimeInterval(3600))
                allDay = proposal.allDay
                location = proposal.location ?? ""
                calendarID = calendar.defaultCalendar
            }
        }
        .presentationDetents([.large])
    }

    /// A new event typed as a sentence: the day, time and place it names fill the fields as you type.
    private func read(_ typed: String) {
        let q = QuickEntry.parse(typed)
        quick = q
        if let s = q.start { start = s; end = q.end ?? s.addingTimeInterval(3600); allDay = q.allDay }
        if let l = q.location { location = l }
    }

    /// The written zone, then your other zones; never your own twice.
    private var zoneRows: [TimeZone] {
        var out: [TimeZone] = []
        for z in [proposal.zone].compactMap({ $0 }) + calendar.zones.compactMap(Zones.zone)
        where z.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) && !out.contains(where: { $0.identifier == z.identifier }) {
            out.append(z)
        }
        return out
    }

    private func add() async {
        if !calendar.allowed { await calendar.ask() }
        guard calendar.allowed else { error = "Inbox needs access to Calendar to add this. You can allow it in Settings › Apps › Inbox.".ui; return }
        do {
            let name = quick.map { $0.understood && !$0.title.isEmpty ? $0.title : title } ?? title
            // All day: through the last day, which may be later than the first (a two-day workshop).
            let invite = proposal.invite
            let id = try calendar.add(title: name, start: start, end: allDay ? max(start, end) : end, allDay: allDay, zone: proposal.zone,
                                      calendar: calendarID, alert: alert, from: proposal.sender, location: location.isEmpty ? nil : location,
                                      notes: proposal.notes, url: proposal.url, recurrence: invite?.occurrence == nil ? invite?.recurrence : nil)
            if let invite { calendar.saved[invite.savedKey] = .init(event: id, of: invite) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 10) { content() }
            .padding(16)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func row(_ name: String, _ value: some View, bold: Bool = false) -> some View {
        HStack {
            Text(name).font(.ui(size: 15, weight: bold ? .semibold : .regular))
            Spacer()
            value.font(.ui(size: 15, weight: bold ? .semibold : .regular).monospacedDigit())
        }
        .foregroundStyle(bold ? Ink.ink : Ink.body)
    }
}

/// Codes from recent mail, newest first, each a tap from the clipboard;
/// those past a code's life (Glance.codeLife) greyed under "Older".
struct CodesTab: View {
    @Environment(PhoneStore.self) private var store
    /// iPhone: reached from the menu, with the menu button and the bottom bar (PhoneShell).
    var bar = false
    /// The mail whose code was just copied.
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            let now = Date()
            // When it arrived here, as the Glance counts it; the Date header can be off.
            let recent = store.messages.filter { $0.mailbox == "INBOX" && $0.date > now.addingTimeInterval(-7 * 86_400) }
                .compactMap { m in store.code(for: m).map { (m, $0, m.received ?? m.date) } }
                .sorted { $0.2 > $1.2 }
            let fresh = recent.filter { now.timeIntervalSince($0.2) < Glance.codeLife }
            let older = recent.filter { now.timeIntervalSince($0.2) >= Glance.codeLife }
            List {
              Group {
                ForEach(fresh, id: \.0.id) { m, code, at in row(m, code, at, expired: false) }
                if !older.isEmpty {
                    Section("Older".ui) {
                        ForEach(older, id: \.0.id) { m, code, at in row(m, code, at, expired: true) }
                    }
                }
              }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .listStyle(.plain)
            // Pull down for new mail (and its codes), as in the inbox.
            .refreshable { await store.refresh() }
            .overlay {
                if recent.isEmpty {
                    ContentUnavailableView("No codes this week".ui, systemImage: "number",
                                           description: Text("Sign-in codes from your mail show up here, ready to copy.".ui))
                }
            }
            // The same feedback as the list and the mail: a tap felt, "Copied" for 2 s.
            .sensoryFeedback(.success, trigger: copied) { _, now in now != nil }
            .task(id: copied) {
                guard copied != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { withAnimation(Motion.quick) { copied = nil } }
            }
            .navigationTitle("Codes".ui)
            .toolbar { if bar { ToolbarItem(placement: .topBarLeading) { MenuButton() } } }
        }
    }

    private func row(_ m: MessageSummary, _ code: String, _ at: Date, expired: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.from.display).font(.ui(size: 15, weight: .semibold)).foregroundStyle(expired ? Ink.muted : Ink.ink)
                Text(MailRow.spaced(code)).font(.ui(size: 24, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(expired ? Ink.muted : Ink.accent)
                Text(at.formatted(.relative(presentation: .named))).font(.ui(size: 12.5)).foregroundStyle(Ink.muted)
            }
            Spacer()
            Button { store.copy(code); withAnimation(Motion.quick) { copied = m.id } } label: {
                Text(copied == m.id ? "Copied".ui : "Copy".ui).contentTransition(.interpolate)
                    .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.onInk)
                    .padding(.horizontal, 16).frame(height: 36).background(expired ? Ink.muted : Ink.ink, in: Capsule())
                    // 44 points to tap, the pill as it looks.
                    .padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

/// What a typed sentence was read as: "Lunch with Anna · Fri 18 Dec, 13:00–14:00 · Café".
struct QuickLine: View {
    let quick: QuickEvent
    var body: some View {
        Label(text, systemImage: "wand.and.sparkles.inverse")
            .labelStyle(.titleAndIcon)
            .font(.ui(size: 13)).foregroundStyle(Ink.muted)
            .accessibilityLabel(Text(text))
    }
    private var text: String {
        var parts = [quick.title.isEmpty ? "Untitled".ui : quick.title]
        if let s = quick.start {
            parts.append(quick.allDay ? s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                : s.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                  + (quick.end.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
        }
        if let l = quick.location { parts.append(l) }
        return parts.joined(separator: " · ")
    }
}
