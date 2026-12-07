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
    }

    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    let proposal: Proposal
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var allDay = false
    @State private var calendarID: String?
    @State private var alert = UserDefaults.standard.object(forKey: "eventAlert") as? Bool ?? true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    card {
                        TextField("Title".ui, text: $title, axis: .vertical).font(.system(size: 17, weight: .semibold))
                        Divider().overlay(Ink.hairline)
                        Toggle("All day".ui, isOn: $allDay.animation())
                        DatePicker("Starts".ui, selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                            .onChange(of: start) { old, new in end = end.addingTimeInterval(new.timeIntervalSince(old)) }
                        if !allDay {
                            DatePicker("Ends".ui, selection: $end, in: start..., displayedComponents: [.date, .hourAndMinute])
                        }
                        if let zone = proposal.zone, zone.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) {
                            Text(String(format: "%@ %@, as written".ui, Zones.city(zone), Zones.time(start, in: zone)))
                                .font(.system(size: 13)).italic().foregroundStyle(Ink.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !allDay, !zoneRows.isEmpty {
                        card {
                            row(Zones.city(.current) + " · " + "you".ui, Zones.time(start, in: .current), bold: true)
                            ForEach(zoneRows, id: \.identifier) { z in
                                Divider().overlay(Ink.hairline)
                                row(Zones.city(z), Zones.time(start, in: z) + (Zones.night(start, in: z) ? " · " + "night".ui : ""))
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
                        Toggle("Alert 15 minutes before".ui, isOn: $alert)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(16)
            }
            .navigationTitle("Add to Calendar".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Label("Cancel".ui, systemImage: "xmark") } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await add() } } label: { Label("Add".ui, systemImage: "checkmark") }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                title = proposal.title
                start = proposal.start
                end = proposal.allDay ? proposal.start : proposal.start.addingTimeInterval(3600)
                allDay = proposal.allDay
                calendarID = calendar.defaultCalendar
            }
        }
        .presentationDetents([.large])
    }

    /// The written zone, then your other zones; never your own twice.
    private var zoneRows: [TimeZone] {
        var out: [TimeZone] = []
        for z in [proposal.zone].compactMap({ $0 }) + calendar.zones.compactMap(TimeZone.init(identifier:))
        where z.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) && !out.contains(where: { $0.identifier == z.identifier }) {
            out.append(z)
        }
        return out
    }

    private func add() async {
        if !calendar.allowed { await calendar.ask() }
        guard calendar.allowed else { error = "Inbox needs access to Calendar to add this. You can allow it in Settings › Apps › Inbox.".ui; return }
        do {
            try calendar.add(title: title, start: start, end: allDay ? start : end, allDay: allDay, zone: proposal.zone,
                             calendar: calendarID, alert: alert, from: proposal.sender)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 10) { content() }
            .padding(16)
            .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .background(Ink.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func row(_ name: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(name).font(.system(size: 15, weight: bold ? .semibold : .regular))
            Spacer()
            Text(value).font(.system(size: 15, weight: bold ? .semibold : .regular).monospacedDigit())
        }
        .foregroundStyle(bold ? Ink.ink : Ink.body)
    }
}

/// Codes from recent mail, newest first, each a tap from the clipboard.
struct CodesTab: View {
    @Environment(PhoneStore.self) private var store
    /// iPhone: reached from the menu, with the menu button and the bottom bar (PhoneShell).
    var bar = false

    var body: some View {
        NavigationStack {
            let recent = store.messages.filter { $0.mailbox == "INBOX" && $0.date > Date().addingTimeInterval(-7 * 86_400) }
                .compactMap { m in store.code(for: m).map { (m, $0) } }
            List {
                ForEach(recent, id: \.0.id) { m, code in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(m.from.display).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                            Text(code).font(.system(size: 24, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(Ink.safe)
                            Text(m.date.formatted(.relative(presentation: .named))).font(.system(size: 12.5)).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        Button("Copy".ui) { store.copy(code) }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.onInk)
                            .padding(.horizontal, 16).frame(height: 36).background(Ink.ink, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
            .overlay {
                if recent.isEmpty {
                    ContentUnavailableView("No codes this week".ui, systemImage: "number",
                                           description: Text("Sign-in codes from your mail show up here, ready to copy.".ui))
                }
            }
            .navigationTitle("Codes".ui)
            .toolbar { if bar { ToolbarItem(placement: .topBarLeading) { MenuButton() } } }
            .safeAreaInset(edge: .bottom) { if bar { BottomBar { Color.clear.frame(height: 50) } trailing: { EmptyView() } } }
        }
    }
}
