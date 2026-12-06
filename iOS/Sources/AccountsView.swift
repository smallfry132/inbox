import SwiftUI
import InboxCore

/// i6 · Settings: your name, accounts, codes, opening mail, about.
struct AccountsView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @AppStorage("findCodes") private var findCodes = true
    @AppStorage("codeInNotification") private var codeInNotification = true
    @AppStorage("loadRemoteImages") private var loadRemoteImages = false
    @AppStorage("swipeLeft") private var left = SwipeAction.archive
    @AppStorage("swipeLeft2") private var left2 = SwipeAction.delete
    @AppStorage("swipeRight") private var right = SwipeAction.snooze
    @AppStorage("swipeRight2") private var right2 = SwipeAction.read

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Your name".ui, text: Binding(get: { store.myName }, set: { store.myName = $0 }))
                        .textContentType(.name)
                } header: {
                    Text("Your name".ui)
                } footer: {
                    Text("Shown next to your address on mail you send.".ui)
                }
                Section {
                    ForEach(store.accounts) { a in
                        VStack(alignment: .leading) {
                            Text(a.email)
                            Text(a.provider.name).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in for i in offsets { store.remove(store.accounts[i]) } }
                    Button("Add an account".ui) { adding = true }
                } header: {
                    Text("Accounts".ui)
                } footer: {
                    Text("App passwords stay in this iPhone's keychain. Removing an account deletes its password and what Inbox keeps of it; nothing changes on the server.".ui)
                }
                Section {
                    Toggle("Find codes in new mail".ui, isOn: $findCodes)
                    Toggle("Show the code in the notification".ui, isOn: $codeInNotification).disabled(!findCodes)
                    Button("Notification previews".ui) {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } header: {
                    Text("Codes".ui)
                } footer: {
                    Text("Codes are found on this iPhone; nothing is sent anywhere. Whether notifications show on the locked screen is set in iOS.".ui)
                }
                Section {
                    Toggle("Load images from the web".ui, isOn: $loadRemoteImages)
                } header: {
                    Text("Opening mail".ui)
                } footer: {
                    Text("Off: senders can't see when or where you open their mail. Each mail still has Load images.".ui)
                }
                Section {
                    swipePicker("Swipe left, long".ui, $left)
                    swipePicker("Swipe left, also shows".ui, $left2)
                    swipePicker("Swipe right, long".ui, $right)
                    swipePicker("Swipe right, also shows".ui, $right2)
                } header: {
                    Text("Swipe actions".ui)
                } footer: {
                    Text("A long swipe does it at once; a short one shows the buttons. Archive, Delete and Snooze can be undone for a few seconds.".ui)
                }
                Section {
                    IconPicker()
                } header: {
                    Text("App icon".ui)
                } footer: {
                    Text("Each one follows iOS: dark, clear or tinted when you choose that for your Home Screen.".ui)
                }
                Section {
                    Link("Privacy".ui, destination: URL(string: "https://github.com/smallfry132/inbox/blob/main/PRIVACY.md")!)
                    Link("Source code".ui, destination: URL(string: "https://github.com/smallfry132/inbox")!)
                    LabeledContent("Version".ui, value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                } header: {
                    Text("About".ui)
                } footer: {
                    Text("There is no Inbox server: no sign-up, no tracking, no analytics.".ui)
                }
            }
            .navigationTitle("Settings".ui)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            .sheet(isPresented: $adding) { AddAccountView() }
        }
    }

    private func swipePicker(_ title: String, _ value: Binding<SwipeAction>) -> some View {
        Picker(title, selection: value) {
            ForEach(SwipeAction.allCases) { Text($0.title).tag($0) }
        }
        .tint(Ink.muted)
    }
}

/// An address and an app password: the provider is found from the address.
struct AddAccountView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    private var provider: Provider? { Provider.detect(email) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("you@example.com", text: $email)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("App password".ui, text: $password).textContentType(.password)
                } footer: {
                    if let provider {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(provider.appPasswordHelp)
                            if let url = provider.appPasswordURL {
                                Link(String(format: "Make an app password at %@".ui, provider.name), destination: url)
                            }
                        }
                    } else if !email.isEmpty {
                        Text("Your own domain or server: its settings come with the next version; use iCloud, Gmail, Outlook, Yahoo, Yandex or Fastmail for now.".ui)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Add an account".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("Add".ui) { add() }.disabled(provider == nil || password.isEmpty)
                    }
                }
            }
        }
    }

    private func add() {
        guard let provider else { return }
        working = true
        error = nil
        Task {
            do {
                try await store.add(Account(email: email, provider: provider), password: password)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
