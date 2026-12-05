import SwiftUI

/// Help › Keyboard Shortcuts (⌘/): every key Inbox answers to. They work
/// from anywhere in the window, the open mail included, except while
/// typing in a field.
struct ShortcutsView: View {
    static let groups: [(String, [(String, String)])] = [
        ("Moving around", [("↑ ↓", "Previous / next mail"), ("⌘K", "Jump to a mail, folder or action"),
                           ("⌥⌘F", "Search; esc clears it"), ("⇧⌘N", "Check for new mail"),
                           ("⌘1 … ⌘9", "All accounts, then each account; hold ⌘ to see the numbers")]),
        ("Writing", [("⌘N", "New mail"), ("⌘R", "Reply"), ("⇧⌘R", "Reply all"), ("⇧⌘F", "Forward"),
                     ("⌘↩", "Send"), ("⌘Z", "Undo send, while it waits")]),
        ("The open mail", [("⌃⌘A", "Archive"), ("⌫  ⌘⌫", "Delete (to Trash)"), ("⇧⌘L", "Flag or unflag"), ("⇧⌘U", "Mark as unread or read"), ("⌃⌘V", "Add or remove the sender as a VIP"), ("⌘P", "Print the conversation"), ("⌥⌘P", "Save as PDF"), ("⌘Y", "Preview its attachments")]),
        ("Calendar", [("⌘← ⌘→", "Previous / next week or month"), ("⌘T", "Today"), ("⌘1 ⌘2 ⌘3", "Next, Week, Month (in mail: inboxes)"),
                      ("Two fingers sideways", "Previous / next week or month")]),
        ("Inbox", [("⌘,", "Settings"), ("⌘/", "This list")]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Self.groups, id: \.0) { title, rows in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title.ui).font(size: 12, weight: .semibold).foregroundStyle(Palette.muted)
                        ForEach(rows, id: \.0) { key, what in
                            HStack {
                                Text(key).font(size: 13, design: .monospaced).frame(width: 90, alignment: .leading)
                                Text(what.ui).font(size: 13)
                                Spacer()
                            }
                        }
                    }
                }
                Text("They work anywhere in the window, inside an open mail too, but never while you type in a field.")
                    .font(size: 11.5).foregroundStyle(Palette.muted)
            }
            .padding(24)
        }
        .frame(width: 380, height: 480)
        .background(Palette.ground)
    }
}

struct ShortcutsMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Keyboard Shortcuts") { openWindow(id: "shortcuts") }
            .keyboardShortcut("/", modifiers: .command)
    }
}
