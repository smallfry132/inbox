import SwiftUI
import AppKit
import InboxCore

/// ⌘, — General and Accounts for now; the rest of the canvas's settings
/// (Look, Privacy, Calendar, Rules…) arrive with their features.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            AccountSettings().tabItem { Label("Accounts", systemImage: "at") }
            CodeSettings().tabItem { Label("Codes", systemImage: "number") }
        }
        .frame(width: 560, height: 460)
    }
}

/// Light, dark, or the Mac's own: set on the app, so every window agrees.
enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String { rawValue.capitalized }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct GeneralSettings: View {
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @AppStorage("loadRemoteImages") private var loadRemoteImages = false
    @AppStorage("undoSendSeconds") private var undoSeconds = 10.0
    @AppStorage("showCalendar") private var showCalendar = true

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, new in Appearance(rawValue: new)?.apply() }

            Section {
                Picker("Undo send", selection: $undoSeconds) {
                    Text("Off").tag(0.0)
                    ForEach([5.0, 10, 20, 30], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                }
            } footer: {
                Text("How long a sent mail waits in the Outbox, so it can be taken back.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Load images from the web in every mail", isOn: $loadRemoteImages)
            } footer: {
                Text("Off: senders can't see when, where or whether you opened their mail. You can still load images for one message at a time.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Calendar in the sidebar", isOn: $showCalendar)
            } footer: {
                Text("Inbox reads your calendars only after you allow it on the Calendar page, and only on this Mac. Off hides the page; access is withdrawn in System Settings › Privacy & Security › Calendars.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AccountSettings: View {
    @Environment(MailStore.self) private var store
    @State private var adding = false
    @State private var removing: Account?

    var body: some View {
        Form {
            Section {
                if store.accounts.isEmpty {
                    Text("No accounts yet.").foregroundStyle(.secondary)
                }
                ForEach(store.accounts) { a in
                    HStack(spacing: 12) {
                        Mark(text: a.provider.mark, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.email).font(.system(size: 13, weight: .medium))
                            Text("\(a.username) · \(a.imapHost):\(a.imapPort) · \(a.security == .tls ? "SSL/TLS" : "STARTTLS")")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                            if let error = store.errors[a.id] {
                                Text(error).font(.system(size: 11.5)).foregroundStyle(Palette.unsafe)
                            }
                        }
                        Spacer()
                        Button("Remove…") { removing = a }
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("App passwords are in your Mac's keychain. Removing an account deletes its password and what Inbox shows of it; nothing changes on the server.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Button("Add account…") { adding = true }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $adding) { AddAccountView() }
        .confirmationDialog("Remove \(removing?.email ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let a = removing { store.removeAccount(a.id) }; removing = nil }
        } message: {
            Text("Its app password is deleted from the keychain. Your mail stays on the server.")
        }
    }
}


/// Sign-in codes and notifications; each one can be off.
struct CodeSettings: View {
    @AppStorage("findCodes") private var findCodes = true
    @AppStorage("codesAtNotch") private var atNotch = true
    @AppStorage("notifyCodes") private var notifyCodes = true
    @AppStorage("codeInNotification") private var codeInNotification = true
    @AppStorage("deleteAfterCopy") private var deleteAfterCopy = false
    @AppStorage("notifyMail") private var notifyMail = true

    var body: some View {
        Form {
            Section {
                Toggle("Find sign-in codes in new mail", isOn: $findCodes)
                Toggle("Show them at the notch", isOn: $atNotch).disabled(!findCodes)
                Toggle("Notify with a Copy button", isOn: $notifyCodes).disabled(!findCodes)
                Toggle("Show the code in the notification", isOn: $codeInNotification).disabled(!findCodes || !notifyCodes)
                Toggle("Move the mail to Trash after copying its code", isOn: $deleteAfterCopy).disabled(!findCodes)
            } footer: {
                Text("Codes are found on this Mac and never sent anywhere. A copied code is hidden from clipboard managers and cleared after 90 seconds.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Notify about new mail", isOn: $notifyMail)
            } footer: {
                Text("Only while Inbox is open; it has no server to tell you otherwise. Allow notifications for Inbox in System Settings if none appear.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
