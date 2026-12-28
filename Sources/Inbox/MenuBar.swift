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
        let unread = Array(store.unreadInbox.prefix(6))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Inbox").font(size: 13, weight: .semibold)
                Text(unread.isEmpty ? "Nothing unread" : "\(store.unread(.inbox)) unread")
                    .font(size: 12).foregroundStyle(Palette.muted)
                Spacer()
                Menu { FocusMenu() } label: {
                    Label(store.focus?.name.ui ?? "Focus".ui, systemImage: store.focus == nil ? "moon" : "moon.fill")
                        .font(size: 11.5)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            if !unread.isEmpty {
                VStack(spacing: 2) {
                    ForEach(unread) { m in MenuBarRow(message: m) }
                }
                .padding(.horizontal, 6)
            }

            Rectangle().fill(Palette.hairline).frame(height: 1).padding(.top, 8)
            HStack(spacing: 2) {
                Door(icon: "tray", help: "Open Inbox") { Live.showWindow() }
                Door(icon: "arrow.clockwise", help: "Check for New Mail") { Task { await store.refresh() } }
                SettingsLink {
                    Image(systemName: "slider.horizontal.3")
                        .font(size: 13, weight: .medium).foregroundStyle(Palette.muted)
                        .frame(width: Metrics.door, height: Metrics.door).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Settings…".ui).accessibilityLabel("Settings…".ui)
                Spacer()
                Door(icon: "power", help: "Quit Inbox") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(width: 340)
        .background(Palette.ground)
        .foregroundStyle(Palette.ink)
    }
}

/// One unread mail: sender and time, the subject under it. Opens it.
private struct MenuBarRow: View {
    @Environment(MailStore.self) private var store
    let message: MessageSummary
    @State private var hovering = false

    var body: some View {
        Button {
            Live.showWindow()
            store.reveal(message.id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.from.display).font(size: 12.5, weight: .semibold).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(message.date, format: Calendar.current.isDateInToday(message.date) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated))
                        .font(size: 11).foregroundStyle(Palette.muted)
                }
                Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                    .font(size: 12).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Palette.wash : .clear, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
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
        messages.filter { !$0.seen && focusShows($0.accountID) && folder(.inbox, of: $0.accountID)?.name == $0.mailbox && verdict($0) == .yes }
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
        NSApp.activate()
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
            // A minimised window, or Inbox hidden with ⌘H, isn't "visible" but is still there: the icon stays.
            guard keepsRunning, !NSApp.isHidden,
                  !NSApp.windows.contains(where: { !($0 is NSPanel) && $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) else { return }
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
                      detail: "New mail and codes still notify with the window closed; the Dock icon hides until you open it again. Quit from the menu bar or with ⌘Q.", isOn: $menuBar, top: false)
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
