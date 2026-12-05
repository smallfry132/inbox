import SwiftUI
import AppKit
import UserNotifications

@main
struct InboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = MailStore()

    var body: some Scene {
        WindowGroup("Inbox") {
            ContentView()
                .environment(store)
                .onAppear { Live.store = store; Live.flush() }
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            // ⌘F is Forward here; finding is search (⌥⌘F) and ⌘K.
            CommandGroup(replacing: .textEditing) {}
            CommandGroup(replacing: .help) { ShortcutsMenu() }
            AppMenu()
        }

        Settings {
            SettingsView().environment(store)
        }

        Window("What's New", id: "whatsnew") { WhatsNewView() }
            .windowResizability(.contentSize)

        Window("Keyboard Shortcuts", id: "shortcuts") { ShortcutsView() }
            .windowResizability(.contentSize)
    }
}

/// The window's store, for callbacks that come from outside SwiftUI.
@MainActor enum Live {
    static weak var store: MailStore?
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Notifier.setUp(delegate: self)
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
        NSApp.activate(ignoringOtherApps: true)
        Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "")?.apply()
        AppIcon.apply(AppIcon.chosen)
        AppDelegate.tidyAppMenu()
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
            default: Live.store?.reveal(id)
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
