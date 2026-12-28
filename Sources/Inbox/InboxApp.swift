import SwiftUI
import AppKit
import UserNotifications

/// `Inbox --mcp` is an AI assistant's connection (MCPBridge): no window, just messages.
@main
enum Launch {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--mcp") { MCPBridge.run() }
        InboxApp.main()
    }
}

struct InboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = MailStore()
    @AppStorage("menuBarHelper") private var menuBar = true

    var body: some Scene {
        WindowGroup("Inbox", id: "main") {
            ContentView()
                .environment(store)
                .onAppear { Live.store = store; Live.flush() }
                .modifier(RemembersOpenWindow())
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .help) { ShortcutsMenu() }
            AppMenu()
        }

        Settings {
            SettingsView().environment(store)
        }

        // A mail being written, in its own window beside the inbox.
        WindowGroup("New Message", id: "compose", for: UUID.self) { $id in
            ComposeWindow(id: id).environment(store)
        }
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 720, height: 620)

        // PDF attachments, in Inbox's own viewer.
        WindowGroup("PDF", id: "pdf", for: PDFFile.self) { $file in
            if let file { PDFViewerView(file: file).environment(store) }
        }
        .defaultSize(width: 760, height: 900)

        Window("What's New", id: "whatsnew") { WhatsNewView() }
            .windowResizability(.contentSize)

        Window("Keyboard Shortcuts", id: "shortcuts") { ShortcutsView() }
            .windowResizability(.contentSize)

        MenuBarExtra(isInserted: $menuBar) {
            MenuBarMenu().environment(store)
        } label: {
            MenuBarCount(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Hands the window's openWindow to Live, for when no window is left.
private struct RemembersOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear { Live.openMain = { openWindow(id: "main") } }
    }
}

/// The window's store, for callbacks that come from outside SwiftUI.
@MainActor enum Live {
    static weak var store: MailStore?
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Notifier.setUp(delegate: self)
        MainActor.assumeIsolated { Assistants.shared.set(on: UserDefaults.standard.bool(forKey: "aiAssistants")) }
        // Quit from the Dock, logout or a script: AppKit would refuse it silently while a sheet
        // is open, before asking us. Taken over, so Inbox asks instead.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(quitEvent(_:reply:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
        // INBOX_DEMO_ISLAND=1: shows a sample code at the notch, to check how it sits.
        if ProcessInfo.processInfo.environment["INBOX_DEMO_ISLAND"] == "1" {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                Island.shared.present(.init(messageID: "demo", sender: "GitHub", account: "Gmail", mark: "G", code: "482 913"))
                if ProcessInfo.processInfo.environment["INBOX_DEMO_OPEN"] == "1" { Island.shared.hover(true) }
            }
        }
        // Run from `swift run` without a bundle, the process starts as a
        // background tool; make it a regular app with a Dock icon.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "")?.apply()
        AppDelegate.tidyAppMenu()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            // Only a real window closing can take Inbox off the Dock: not the menu bar's popover or a panel.
            guard let w = note.object as? NSWindow, !(w is NSPanel), w.canBecomeMain else { return }
            MainActor.assumeIsolated { Live.windowClosed() }
        }
        // SwiftUI rebuilds the menu now and then; tidy it again when it does.
        NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.tidyAppMenu() }
        }
    }

    /// Search's app menu has no icons and one Settings item; SwiftUI adds
    /// its own Settings… (with a gear) next to ours. Keep the first, plainly.
    @MainActor static func tidyAppMenu() {
        DispatchQueue.main.async {
            guard let menu = NSApp.mainMenu?.items.first?.submenu else { return }
            var seen = false
            for item in menu.items where item.title == "Settings…" {
                if seen { menu.removeItem(item) } else { seen = true; item.image = nil }
            }
            for item in menu.items { item.image = nil }
        }
    }

    /// With the menu bar on, closing the window keeps Inbox (and its notifications) running.
    @objc func quitEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated { QuitGuard.quit() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { QuitGuard.shouldTerminate() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !Live.keepsRunning }
    }

    /// Clicking the Dock icon with no window open brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { MainActor.assumeIsolated { Live.showWindow() } }
        return true
    }

    /// A mail chosen in Spotlight.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        MainActor.assumeIsolated {
            guard let url = Spotlight.url(for: userActivity) else { return false }
            Live.open([url])
            return true
        }
    }

    /// mailto: links and .ics files, from other apps and Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { Live.open(urls) }
    }

    /// Shown even while Inbox is in front: a code is wanted now.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let id = info["id"] as? String else { return }
        let code = info["code"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case "copy": if let code { Live.store?.copyCode(code, from: id) }
            case "delete": Live.store?.delete(id: id)
            default: Live.showWindow(); Live.store?.reveal(id)
            }
        }
    }
}

/// Codes go on the clipboard marked concealed, so clipboard managers skip
/// them, and leave it after 90 s unless something else was copied since.
enum Clipboard {
    @MainActor static func copyConcealed(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        pb.setString(text, forType: .string)
        let stamp = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            if NSPasteboard.general.changeCount == stamp { NSPasteboard.general.clearContents() }
        }
    }
}

/// The menu bar's icon and unread count. A view of its own: read in the scene's body, every change to the
/// mail list (opening one marks it read) re-ran the whole scene and redrew the menu bar item.
private struct MenuBarCount: View {
    let store: MailStore
    var body: some View {
        let n = store.focus?.hideBadge == true ? 0 : store.unread(.inbox)
        Image(systemName: n > 0 ? "tray.full" : "tray")
        if n > 0 { Text("\(n)") }
    }
}
