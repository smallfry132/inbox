import SwiftUI
import InboxCore

/// The row on top of the list while mail waits for its time.
struct ScheduledRow: View {
    @Environment(PhoneStore.self) private var store
    @State private var showing = false

    var body: some View {
        let items = store.scheduled
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock").font(.ui(size: 17)).foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(items.count == 1 ? "1 scheduled mail".ui : String(format: "%lld scheduled mails".ui, items.count))
                        .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                    if let next = items.first {
                        Text(String(format: "Next: %@".ui, next.sendAfter.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())))
                            .font(.ui(size: 13)).foregroundStyle(Ink.muted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }
            .padding(.vertical, 4)
        }
        .sheet(isPresented: $showing) { ScheduledView() }
    }
}

/// Scheduled mail: send it now, change it (back into writing), or delete it before it goes.
struct ScheduledView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
              Group {
                ForEach(store.scheduled, id: \.id) { item in
                    Button { store.undo(item.id); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.sendAfter.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                                .font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.accent)
                            Text(item.message.to.first?.display ?? item.message.recipients.first ?? "")
                                .font(.ui(size: 16, weight: .semibold)).foregroundStyle(Ink.ink)
                            Text(item.message.subject.isEmpty ? "(no subject)".ui : item.message.subject)
                                .font(.ui(size: 15)).foregroundStyle(Ink.body).lineLimit(1)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { store.cancelScheduled(item.id) } label: { Label("Delete".ui, systemImage: "trash") }
                            .tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        Button { store.sendNow(item.id) } label: { Label("Send Now".ui, systemImage: "paperplane") }.tint(Ink.swipe)
                    }
                    .contextMenu {
                        Button("Send Now".ui, systemImage: "paperplane") { store.sendNow(item.id) }
                        Button("Edit".ui, systemImage: "pencil") { store.undo(item.id); dismiss() }
                        Button("Delete".ui, systemImage: "trash", role: .destructive) { store.cancelScheduled(item.id) }
                    }
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay {
                if store.scheduled.isEmpty {
                    ContentUnavailableView("Nothing scheduled".ui, systemImage: "clock")
                }
            }
            .navigationTitle("Scheduled".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        }
    }
}
