import SwiftUI
import AppKit

@main
struct InboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = MailStore()

    var body: some Scene {
        WindowGroup("Inbox") {
            ContentView()
                .environment(store)
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)

        Settings {
            SettingsView().environment(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` without a bundle, the process starts as a
        // background tool; make it a regular app with a Dock icon.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "")?.apply()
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
