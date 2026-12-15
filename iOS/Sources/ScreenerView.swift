import SwiftUI
import InboxCore

/// "3 new senders": first mail from people you don't know yet, waiting for Yes, Feed or No.
struct ScreenerRow: View {
    @Environment(PhoneStore.self) private var store
    @State private var showing = false

    var body: some View {
        let n = store.waiting.count
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.questionmark").font(.ui(size: 17)).foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(n == 1 ? "1 new sender".ui : String(format: "%lld new senders".ui, n))
                        .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text(store.waiting.prefix(3).map(\.from.display).joined(separator: ", "))
                        .font(.ui(size: 13)).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }
            .padding(.vertical, 4)
        }
        .sheet(isPresented: $showing) { ScreenerView() }
    }
}

struct ScreenerView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
              Group {
                ForEach(store.waiting) { m in
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.from.display).font(.ui(size: 16, weight: .semibold)).foregroundStyle(Ink.ink)
                            Text(m.from.email).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                            Text(m.subject).font(.ui(size: 15)).foregroundStyle(Ink.body).lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            answer("Yes".ui, "In the inbox".ui) { store.screen(m.from.email, .yes) }
                            answer("Feed".ui, "Newsletters".ui) { store.screen(m.from.email, .feed) }
                            answer("No".ui, "Out of sight".ui) { store.screen(m.from.email, .no) }
                        }
                    }
                    .padding(.vertical, 6)
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .overlay { if store.waiting.isEmpty { ContentUnavailableView("Nobody waiting".ui, systemImage: "person.crop.circle.badge.checkmark") } }
            .navigationTitle("New senders".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        }
    }

    private func answer(_ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            VStack(spacing: 1) {
                Text(title).font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                Text(detail).font(.ui(size: 11)).foregroundStyle(Ink.muted)
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(Ink.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Mail from senders put in the Feed: read when there's time.
struct FeedRow: View {
    @Environment(PhoneStore.self) private var store
    @State private var showing = false

    var body: some View {
        let items = store.feed
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "newspaper").font(.ui(size: 17)).foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Feed".ui).font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text(String(format: "%lld unread".ui, items.filter { !$0.seen }.count)).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }
            .padding(.vertical, 4)
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                List(items) { m in
                    NavigationLink { MessageView(message: m) } label: { MailRow(message: m, mark: nil, code: nil) }
                        .navigationLinkIndicatorVisibility(.hidden)
                }
                .listStyle(.plain)
                .navigationTitle("Feed".ui)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { showing = false } } }
            }
        }
    }
}
