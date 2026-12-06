import SwiftUI
import InboxCore

/// p1 · iPad: the Mac's layout. A sidebar with all inboxes, each account, Calendar and Codes;
/// for mail the list and the open mail beside it, for the others their page across the rest.
struct IPadRoot: View {
    @Environment(PhoneStore.self) private var store
    enum Place: Hashable { case mail(String?), calendar, codes }
    @State private var place: Place? = ProcessInfo.processInfo.arguments.contains("-calendar") ? .calendar : .mail(nil)
    @State private var selected: String?

    var body: some View {
        Group {
            if case .mail = place ?? .mail(nil) {
                NavigationSplitView {
                    sidebar
                } content: {
                    NavigationStack { MailList(selection: $selected) }
                } detail: {
                    NavigationStack {
                        if let id = selected, let m = store.messages.first(where: { $0.id == id }) {
                            // A readable line on the wide screen, as in Mail.
                            MessageView(message: m).id(id).frame(maxWidth: 760)
                        } else {
                            ContentUnavailableView("No mail selected".ui, systemImage: "envelope")
                        }
                    }
                }
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    if place == .calendar { CalendarTab() } else { CodesTab() }
                }
            }
        }
        .onChange(of: place) { _, now in
            if case .mail(let account) = now ?? .mail(nil) { store.selectedAccount = account }
        }
        .onChange(of: store.showCodes) { _, now in if now { place = .codes; store.showCodes = false } }
        // A notification tapped: that mail, in all inboxes.
        .onChange(of: store.opening) { _, id in
            guard let id else { return }
            place = .mail(nil)
            selected = id
            store.opening = nil
        }
        .onAppear {
            // `-open 3`: the fourth mail, for screenshots.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-open") {
                let n = args.indices.contains(i + 1) ? Int(args[i + 1]) ?? 0 : 0
                if store.visible.indices.contains(n) { selected = store.visible[n].id }
            }
        }
    }

    private var sidebar: some View {
        List {
            Section {
                place(.mail(nil), unread: store.messages.filter { !$0.seen && $0.mailbox == "INBOX" }.count) {
                    Label("All inboxes".ui, systemImage: "tray.2")
                }
                ForEach(store.accounts) { a in
                    place(.mail(a.id), unread: store.messages.filter { !$0.seen && $0.mailbox == "INBOX" && $0.accountID == a.id }.count) {
                        Label {
                            Text(a.email).lineLimit(1)
                        } icon: {
                            Text(a.provider.mark).font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.muted)
                                .frame(width: 26, height: 26)
                                .background(Ink.chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
            Section {
                place(.calendar) { Label("Calendar".ui, systemImage: "calendar") }
                place(.codes) { Label("Codes".ui, systemImage: "number") }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Inbox")
    }

    /// A sidebar row: the chosen one on a light grey, its text and icon staying ink.
    private func place<L: View>(_ p: Place, unread: Int = 0, @ViewBuilder label: () -> L) -> some View {
        let on = place == p
        return Button { place = p } label: {
            HStack {
                label().foregroundStyle(Ink.ink)
                Spacer()
                if unread > 0 { Text("\(unread)").font(.system(size: 14).monospacedDigit()).foregroundStyle(Ink.muted) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .listRowBackground(on ? RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.chip).padding(.horizontal, 10) : nil)
    }
}
