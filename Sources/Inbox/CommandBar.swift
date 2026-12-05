import SwiftUI
import InboxCore

/// ⌘K: one field to jump to a mail, a folder or an action. ↑↓ to choose,
/// ↩ to go, esc to close.
struct CommandBar: View {
    @Environment(MailStore.self) private var store
    @Binding var shown: Bool
    @State private var typed = ""
    @State private var choice = 0
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id: String
        let section: String
        let icon: String
        let title: String
        let detail: String
        let shortcut: String
        let run: () -> Void
    }

    var body: some View {
        let entries = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Mail, folders, actions", text: $typed)
                    .textFieldStyle(.plain)
                    .font(size: 16)
                    .focused($focused)
                    .onSubmit { run(entries) }
                    .onKeyPress(.downArrow) { choice = min(choice + 1, max(entries.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { choice = max(choice - 1, 0); return .handled }
                    .onKeyPress(.escape) { shown = false; return .handled }
                    .onChange(of: typed) { choice = 0 }
                Text("esc").font(size: 11).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            Divider().overlay(Palette.hairline)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                            if i == 0 || entries[i - 1].section != e.section {
                                Text(e.section.ui).font(size: 11.5).foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                            }
                            Button { choice = i; run(entries) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: e.icon).frame(width: 18).foregroundStyle(Palette.muted)
                                    Text(e.title.ui).lineLimit(1)
                                    Text(e.detail).foregroundStyle(Palette.muted).lineLimit(1)
                                    Spacer()
                                    Text(e.shortcut).font(size: 11).foregroundStyle(Palette.muted)
                                }
                                .font(size: 13)
                                .padding(.horizontal, 12).frame(minHeight: 34).fixedSize(horizontal: false, vertical: true)
                                .background(i == choice ? Palette.wash : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(i == choice ? .isSelected : [])
                            .id(e.id)
                        }
                        if entries.isEmpty {
                            Text("Nothing matches.").font(size: 13).foregroundStyle(Palette.muted).padding(16)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: choice) { _, i in
                    guard entries.indices.contains(i) else { return }
                    proxy.scrollTo(entries[i].id)
                    // The choice is shown by a wash; VoiceOver hears it.
                    AccessibilityNotification.Announcement(entries[i].title.ui).post()
                }
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 560)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        .onAppear { focused = true }
        // A dialog over the window: VoiceOver stays in it, and esc closes it wherever focus is.
        .accessibilityAddTraits(.isModal)
        .onExitCommand { shown = false }
    }

    private func run(_ entries: [Entry]) {
        guard entries.indices.contains(choice) else { return }
        shown = false
        entries[choice].run()
    }

    private func matches(_ text: String) -> Bool {
        let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
        return t.isEmpty || t.split(separator: " ").allSatisfy { text.lowercased().contains($0) }
    }

    /// Actions first when nothing is typed; with words, mails, then
    /// folders, then actions that match.
    private var results: [Entry] {
        var out: [Entry] = []
        let open = store.selectedMessage.flatMap { id in store.messages.first { $0.id == id } }
        var actions: [Entry] = [
            Entry(id: "new", section: "Actions", icon: "square.and.pencil", title: "New message", detail: "", shortcut: "⌘N") {
                if let a = store.account(store.selectedAccount ?? "") ?? store.accounts.first {
                    store.composing = ComposeRequest(account: a.id, message: OutgoingMessage(from: store.me(a), to: [], subject: "", body: ""))
                }
            },
            Entry(id: "check", section: "Actions", icon: "arrow.clockwise", title: "Check for new mail", detail: "", shortcut: "⇧⌘N") {
                Task { await store.refresh() }
            },
            Entry(id: "unread", section: "Actions", icon: "envelope.badge", title: "Show unread", detail: "", shortcut: "") {
                store.filter = "is:unread"
            },
            Entry(id: "flagged", section: "Actions", icon: "flag", title: "Show flagged", detail: "", shortcut: "") {
                store.filter = "is:flagged"
            },
            Entry(id: "calendar", section: "Actions", icon: "calendar", title: "Calendar", detail: "", shortcut: "") {
                store.calendarOpen = true
            },
            Entry(id: "addresses", section: "Actions", icon: "eye.slash", title: "Your addresses", detail: "· leaked aliases", shortcut: "") {
                NotificationCenter.default.post(name: .showAddresses, object: nil)
            },
            Entry(id: "files", section: "Actions", icon: "paperclip", title: "All attachments", detail: "", shortcut: "") {
                NotificationCenter.default.post(name: .showAttachments, object: nil)
            },
        ]
        if let m = open {
            actions += [
                Entry(id: "reply", section: "Actions", icon: "arrowshape.turn.up.left", title: "Reply", detail: m.from.display, shortcut: "⌘R") {
                    store.answer(m, all: false)
                },
                Entry(id: "archive", section: "Actions", icon: "archivebox", title: "Archive", detail: m.subject, shortcut: "⌃⌘A") { store.archive(m) },
                Entry(id: "delete", section: "Actions", icon: "trash", title: "Delete", detail: m.subject, shortcut: "⌫") { store.requestDelete(m) },
                Entry(id: "snooze", section: "Actions", icon: "moon.zzz", title: "Snooze until tomorrow", detail: m.subject, shortcut: "") {
                    if let t = SnoozeMenu.choices().first(where: { $0.title == "Tomorrow" }) { store.snooze(m, until: t.date) }
                },
                Entry(id: "flag", section: "Actions", icon: "flag", title: m.flagged ? "Unflag" : "Flag", detail: m.subject, shortcut: "⇧⌘L") {
                    store.toggleFlag(m)
                },
                Entry(id: "unread", section: "Actions", icon: "envelope.badge", title: m.seen ? "Mark as Unread" : "Mark as Read",
                      detail: m.subject, shortcut: "⇧⌘U") { store.toggleSeen(m) },
            ]
        }
        let words = typed.trimmingCharacters(in: .whitespaces)
        if !words.isEmpty {
            let ids = Set(store.searchIndex(words))
            let mails = store.messages.filter { ids.contains($0.id) || matches("\($0.from.display) \($0.subject)") }.prefix(6)
            out += mails.map { m in
                Entry(id: "m" + m.id, section: "Mail", icon: "envelope", title: m.subject.isEmpty ? "(no subject)" : m.subject,
                      detail: "· \(m.from.display) · \(MessageRow.time(m.date))", shortcut: "↩") {
                    store.reveal(m.id)
                }
            }
        }
        let places: [Entry] = store.roles.map { role in
            Entry(id: "r" + role.rawValue, section: "Folders", icon: role.symbol, title: role.title, detail: "", shortcut: "") {
                store.filter = ""
                store.show(.role(role))
            }
        } + store.folders.filter { $0.role == nil && $0.name != "INBOX" }.map { f in
            Entry(id: "f" + f.id, section: "Folders", icon: "folder", title: f.display,
                  detail: "· \(store.account(f.account)?.provider.name ?? "")", shortcut: "") {
                store.filter = ""
                store.selectedAccount = f.account
                store.show(.folder(f.id))
            }
        }
        out += places.filter { matches($0.title) }.prefix(words.isEmpty ? 0 : 6)
        out += actions.filter { matches("\($0.title) \($0.detail)") }
        return out
    }
}
