import SwiftUI
import AppKit
import UniformTypeIdentifiers
import InboxCore

/// Every link Inbox opens goes through here: mailto: to compose, web links
/// cleaned of tracking and sent to the browser you chose.
@MainActor enum LinkOpener {
    static func open(_ url: URL) {
        if let mailto = Mailto(url) { Live.compose(mailto); return }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let clean = UserDefaults.standard.object(forKey: "cleanLinks") as? Bool ?? true
        let target = clean ? LinkCleaner.clean(url) : url
        if let path = UserDefaults.standard.string(forKey: "browser"), !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open([target], withApplicationAt: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(target)
        }
    }

    /// The apps that open web pages, for the picker: each browser once, though macOS may know
    /// dozens of copies (every Xcode build of one): the copy in an Applications folder, else the first.
    static var browsers: [URL] {
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .filter { $0.pathExtension == "app" && $0 != Bundle.main.bundleURL }
            .sorted { $0.path.contains("/Applications/") && !$1.path.contains("/Applications/") }
            .filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.lastPathComponent).inserted }
    }

    static func name(of app: URL?) -> String {
        guard let app else { return "None" }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    static var mailApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "mailto:someone@example.com")!) }
    static var icsType: UTType { UTType(filenameExtension: "ics") ?? .calendarEvent }
    static var icsApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: icsType) }
    static func isInbox(_ app: URL?) -> Bool {
        app.flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier
    }
}

extension Live {
    /// URLs macOS handed over before the window (and its store) existed.
    static var pending: [URL] = []

    static func open(_ urls: [URL]) {
        guard store != nil else { pending += urls; return }
        for url in urls {
            if let focus = FocusProfile.id(from: url) {
                store?.setFocus(focus)
                // Any app or web page can open this link: say so, so it never changes unseen.
                store?.notice = store?.focus.map { String(format: "%@ Focus is on.".ui, $0.name.ui) } ?? "Focus is off.".ui
            } else if url.scheme == "inbox", url.host == "message",
                      let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value {
                Live.showWindow()
                store?.reveal(id)
            } else if url.isFileURL {
                guard let text = try? String(contentsOf: url, encoding: .utf8), let invite = Invitation(text) else {
                    store?.notice = "\(url.lastPathComponent) has no event Inbox can read."
                    continue
                }
                store?.openedInvite = OpenedInvite(invite: invite)
            } else {
                LinkOpener.open(url)
            }
        }
    }

    static func flush() {
        let urls = pending
        pending = []
        if !urls.isEmpty { open(urls) }
    }

    static func compose(_ m: Mailto) {
        guard let store else { return }
        guard let account = store.account(store.selectedAccount ?? "") ?? store.accounts.first else {
            store.notice = "Add an account to write mail."
            return
        }
        store.composing = ComposeRequest(account: account.id, message: OutgoingMessage(
            from: store.me(account), to: m.to, cc: m.cc, bcc: m.bcc, subject: m.subject, body: m.body))
        NSApp.activate()
    }
}

/// An .ics file opened from Finder or Mail, waiting in its sheet.
struct OpenedInvite: Identifiable {
    let id = UUID()
    let invite: Invitation
}
