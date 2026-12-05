import SwiftUI
import AppKit
import ServiceManagement
import InboxCore

/// Inbox in the menu bar: with the window closed it keeps its live
/// connections, so new mail and codes still notify. No Dock icon then;
/// ⌘Q or Quit here ends it. Settings › General turns it off.
struct MenuBarMenu: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        Button("Open Inbox") { Live.showWindow() }
        let unread = store.unreadInbox.prefix(6)
        if !unread.isEmpty {
            Divider()
            Text("\(store.unread(.inbox)) unread")
            ForEach(unread) { m in
                Button("\(m.from.display) — \(m.subject.isEmpty ? "(no subject)" : m.subject)") {
                    Live.showWindow()
                    store.reveal(m.id)
                }
            }
        }
        Divider()
        FocusMenu()
        Button("Check for New Mail") { Task { await store.refresh() } }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Inbox") { NSApp.terminate(nil) }
    }
}

/// Off, Work, Personal, Sleep: for the menu bar and the column.
struct FocusMenu: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        Picker("Focus", selection: Binding(get: { store.focusID }, set: { store.setFocus($0) })) {
            Text("Off").tag("")
            ForEach(store.focusProfiles) { Text($0.name).tag($0.id) }
        }
    }
}

extension MailStore {
    /// Unread in the inbox (screened senders only), newest first.
    var unreadInbox: [MessageSummary] {
        messages.filter { !$0.seen && folder(.inbox, of: $0.accountID)?.name == $0.mailbox && verdict($0) == .yes }
    }
}

extension Live {
    /// Set by the window, so the menu bar and notifications can bring it back.
    static var openMain: (() -> Void)?

    static func showWindow() {
        NSApp.setActivationPolicy(.regular)
        if let window = NSApp.windows.first(where: isMainWindow) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMain?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The mail window, not the notch panel, a menu or Settings.
    static func isMainWindow(_ w: NSWindow) -> Bool {
        !(w is NSPanel) && w.canBecomeMain && w.identifier?.rawValue.hasPrefix("main") == true
    }

    static var keepsRunning: Bool { UserDefaults.standard.object(forKey: "menuBarHelper") as? Bool ?? true }

    /// No mail window left and the menu bar keeps Inbox: off the Dock.
    static func windowClosed() {
        DispatchQueue.main.async {
            // Any real window still open (Settings too) keeps the Dock icon.
            guard keepsRunning, !NSApp.windows.contains(where: { !($0 is NSPanel) && $0.canBecomeMain && $0.isVisible }) else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// Settings › General: the menu bar, and opening at login.
struct BackgroundSettings: View {
    @AppStorage("menuBarHelper") private var menuBar = true
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        SettingGroup(title: "When the window is closed",
                     footer: loginError ?? "There's no server of ours to wake your Mac: notifications come only while Inbox runs, in the window or the menu bar.") {
            ToggleRow(icon: "menubar.rectangle", title: "Keep running in the menu bar",
                      detail: "New mail and codes still notify with the window closed. Quit from the menu bar or with ⌘Q.", isOn: $menuBar, top: false)
            ToggleRow(icon: "power", title: "Open at login", detail: "Starts with your Mac, so nothing is missed after a restart", isOn: $atLogin)
        }
        .onChange(of: atLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch {
                loginError = "Couldn't change it: \(error.localizedDescription). Check System Settings › General › Login Items."
                atLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
}
