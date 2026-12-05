import SwiftUI
import AppKit

/// The Inbox menu, in Search's order: About, Check for Updates, What's New;
/// Settings and Add Account; then the system's own.
struct AppMenu: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Inbox") { AppMenu.about() }
            Button("Check for Updates…") {
                // No updater yet (that comes with notarised releases): the releases page.
                NSWorkspace.shared.open(URL(string: "https://github.com/smallfry132/inbox/releases")!)
            }
            Button("What's New…") { openWindow(id: "whatsnew") }
        }
        CommandGroup(replacing: .printItem) {
            Button("Print Conversation…") { NotificationCenter.default.post(name: .printMail, object: nil) }
                .keyboardShortcut("p", modifiers: .command)
            Button("Save as PDF…") { NotificationCenter.default.post(name: .savePDF, object: nil) }
                .keyboardShortcut("p", modifiers: [.command, .option])
        }
        // Asks before losing a mail being written, instead of macOS silently not quitting.
        CommandGroup(replacing: .appTermination) {
            Button("Quit Inbox") { QuitGuard.quit() }.keyboardShortcut("q", modifiers: .command)
        }
        CommandGroup(replacing: .appSettings) {
            SettingsLink { Text("Settings…") }.keyboardShortcut(",", modifiers: .command)
            Button("Add Account…") { NotificationCenter.default.post(name: .addAccount, object: nil) }
                .keyboardShortcut("a", modifiers: [.command, .option])
        }
    }

    /// The standard panel, with what it's built on and where it lives.
    @MainActor static func about() {
        let credits = NSMutableAttributedString(
            string: "Open source, MIT licensed. No server of ours, no analytics.\nDesign after Search by Office Commun.\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        credits.append(NSAttributedString(string: "github.com/smallfry132/inbox",
                                          attributes: [.font: NSFont.systemFont(ofSize: 11),
                                                       .link: URL(string: "https://github.com/smallfry132/inbox")!]))
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}

extension Notification.Name {
    static let addAccount = Notification.Name("InboxAddAccount")
}

/// What changed, newest first: the short version of the git log.
struct WhatsNewView: View {
    static let notes: [(version: String, items: [String])] = [
        ("0.11", ["Snooze, Send Later, and a reminder when nobody answers",
                  "Unsubscribe in one click; warnings for mail that pretends to be someone else",
                  "Fewer false sign-in codes; deleted mail stays gone"]),
        ("0.10", ["A new icon, with its own dark look; nine to choose from",
                  "Inbox as your default mail app; links in the browser you choose, cleaned of tracking",
                  "Sender pictures from Contacts and website icons, both off until you turn them on",
                  "Calendar: week and month, edit events, propose new times, Join Meeting"]),
        ("0.9", ["Invitations: Accept, Maybe, Decline from the mail",
                 "Which of your addresses got a mail, to spot a leaked Hide My Email alias",
                 "Settings in Search's style"]),
        ("0.8", ["Dates found in mail, added to Calendar in the right time zone", "Your calendars next to your mail"]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("What's New").font(size: 22, weight: .semibold)
                ForEach(Self.notes, id: \.version) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Inbox \(note.version)").font(size: 13, weight: .semibold).foregroundStyle(Palette.muted)
                        ForEach(note.items, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Palette.ink).frame(width: 5, height: 5).offset(y: -2)
                                Text(item.ui).font(size: 13.5).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                Link("Every change on GitHub", destination: URL(string: "https://github.com/smallfry132/inbox/commits/main")!)
                    .font(size: 12.5)
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460, height: 520)
        .background(Palette.ground)
    }
}
