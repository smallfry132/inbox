import SwiftUI
import InboxCore

/// "Snooze until…": the quick choices (as for Send Later) or a day and time.
struct SnoozeChooser: ViewModifier {
    @Environment(PhoneStore.self) private var store
    @Binding var message: MessageSummary?
    @State private var choosingTime: MessageSummary?
    @State private var until = Date().addingTimeInterval(3600)

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Snooze until".ui, isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }),
                                titleVisibility: .visible, presenting: message) { m in
                ForEach(SendLater.choices(), id: \.title) { c in
                    Button(c.title.ui) { store.snooze(m, until: c.date) }
                }
                Button("Choose a Time…".ui) { choosingTime = m }
            }
            .sheet(item: $choosingTime) { m in
                NavigationStack {
                    Form {
                      Group {
                        DatePicker("Until".ui, selection: $until, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                                          }
                      .listRowBackground(Ink.card)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Ink.ground)
                    .navigationTitle("Snooze".ui)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { choosingTime = nil } }
                        ToolbarItem(placement: .confirmationAction) { Button("Snooze".ui) { store.snooze(m, until: until); choosingTime = nil } }
                    }
                }
            }
    }
}

extension View {
    func snoozeChooser(_ message: Binding<MessageSummary?>) -> some View { modifier(SnoozeChooser(message: message)) }
}

/// The row on top of the list while mail is snoozed.
struct SnoozedRow: View {
    @Environment(PhoneStore.self) private var store
    @State private var showing = false

    var body: some View {
        let items = store.snoozedMail
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "moon.zzz").font(.ui(size: 17)).foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(items.count == 1 ? "1 snoozed mail".ui : String(format: "%lld snoozed mails".ui, items.count))
                        .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                    if let next = items.first, let when = store.snoozed[next.id] {
                        Text(String(format: "Next back: %@".ui, when.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())))
                            .font(.ui(size: 13)).foregroundStyle(Ink.muted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }
            .padding(.vertical, 4)
        }
        .sheet(isPresented: $showing) { SnoozedView() }
    }
}

/// Snoozed mail, soonest back first: bring one back now.
struct SnoozedView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
              Group {
                ForEach(store.snoozedMail) { m in
                    VStack(alignment: .leading, spacing: 3) {
                        if let when = store.snoozed[m.id] {
                            Text(when.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                                .font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                        }
                        Text(m.from.display).font(.ui(size: 16, weight: .semibold)).foregroundStyle(Ink.ink)
                        Text(m.subject).font(.ui(size: 15)).foregroundStyle(Ink.body).lineLimit(1)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { store.unsnooze(m) } label: { Label("Back Now".ui, systemImage: "tray.and.arrow.down") }.tint(Ink.swipe)
                    }
                    .contextMenu { Button("Back Now".ui, systemImage: "tray.and.arrow.down") { store.unsnooze(m) } }
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay { if store.snoozedMail.isEmpty { ContentUnavailableView("Nothing snoozed".ui, systemImage: "moon.zzz") } }
            .navigationTitle("Snoozed".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        }
    }
}
