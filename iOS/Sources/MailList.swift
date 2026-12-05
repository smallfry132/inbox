import SwiftUI
import InboxCore

/// All inboxes, or one account's: newest first, pull to check for new mail.
struct MailList: View {
    @Environment(PhoneStore.self) private var store
    @State private var showingAccounts = false

    var body: some View {
        @Bindable var store = store
        List {
            ForEach(Array(store.errors.keys.sorted()), id: \.self) { id in
                Label("\(id): \(store.errors[id] ?? "")", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.red)
            }
            ForEach(store.visible) { m in
                NavigationLink(value: m.id) { MailRow(message: m, account: store.accounts.count > 1 && store.selectedAccount == nil ? store.account(m.accountID)?.provider.name : nil) }
            }
            if store.visible.isEmpty {
                Text(store.refreshing ? "Checking for mail…".ui : "No mail.".ui)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationDestination(for: String.self) { id in
            if let m = store.messages.first(where: { $0.id == id }) { MessageView(message: m) }
        }
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Account", selection: $store.selectedAccount) {
                        Text("All inboxes".ui).tag(String?.none)
                        ForEach(store.accounts) { a in Text(a.email).tag(String?.some(a.id)) }
                    }
                } label: { Label("Accounts".ui, systemImage: "person.crop.circle") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAccounts = true } label: { Label("Settings".ui, systemImage: "gearshape") }
            }
        }
        .sheet(isPresented: $showingAccounts) { AccountsView() }
    }

    private var title: String {
        store.selectedAccount.flatMap { store.account($0)?.provider.name } ?? "All inboxes".ui
    }
}

struct MailRow: View {
    let message: MessageSummary
    let account: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(message.seen ? Color.clear : Color.accentColor).frame(width: 8, height: 8).padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(message.from.display).font(.body.weight(message.seen ? .regular : .semibold)).lineLimit(1)
                    Spacer()
                    Text(Self.time(message.date)).font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 4)
                    if let account {
                        Text(account).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(message.seen ? "" : "Unread".ui)
    }

    static func time(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday".ui }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
