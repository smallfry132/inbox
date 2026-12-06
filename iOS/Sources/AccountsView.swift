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
                    Toggle("Screen new senders".ui, isOn: Binding(get: { store.screenOn }, set: { store.screenOn = $0 }))
                } header: {
                    Text("Screener".ui)
                } footer: {
                    Text("A sender's first mail waits until you say Yes, Feed or No, once. People who wrote before and people you write to never wait. Sign-in codes always come through. Other mail apps still show these mails.".ui)
                }
                Section {
                    NavigationLink {
                        RulesView()
                    } label: {
                        LabeledContent("Rules".ui, value: store.rules.isEmpty ? "None".ui : String(store.rules.filter(\.on).count))
                    }
                } footer: {
                    Text("Sort new mail as it comes: archive it, mark it read, move it or put it in the Feed.".ui)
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

    /// Own domains and servers: the settings, prefilled with a guess from the address, as on the Mac.
    @State private var showServer = false
    @State private var host = ""
    @State private var port = "993"
    @State private var security = ConnectionSecurity.tls
    @State private var username = ""
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    /// Once a server is typed, a new guess from the address no longer overwrites it.
    @State private var hostEdited = false

    private var provider: Provider? { Provider.detect(email) }
    private var isCustom: Bool { provider?.id == "custom" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("you@example.com", text: $email)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: email) { _, _ in guess() }
                    SecureField(isCustom ? "Password or app password".ui : "App password".ui, text: $password).textContentType(.password)
                } footer: {
                    if let provider {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isCustom ? "Your own server: check the settings below. Use an app password if your server offers them.".ui : provider.appPasswordHelp)
                            if let url = provider.appPasswordURL {
                                Link(String(format: "Make an app password at %@".ui, provider.name), destination: url)
                            }
                        }
                    }
                }
                if provider != nil {
                    Section {
                        DisclosureGroup("Server settings".ui, isExpanded: $showServer) {
                            LabeledContent("IMAP server".ui) {
                                TextField("imap.example.com", text: Binding(get: { host }, set: { host = $0; hostEdited = true }))
                                    .multilineTextAlignment(.trailing)
                            }
                            Picker("Security".ui, selection: $security) {
                                Text("SSL/TLS").tag(ConnectionSecurity.tls)
                                Text("STARTTLS").tag(ConnectionSecurity.starttls)
                            }
                            .onChange(of: security) { _, s in port = String(s.defaultPort) }
                            LabeledContent("Port".ui) { TextField("993", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                            LabeledContent("User name".ui) {
                                TextField("Your address".ui, text: $username).multilineTextAlignment(.trailing)
                            }
                            LabeledContent("SMTP server".ui) {
                                TextField("smtp.example.com", text: $smtpHost).multilineTextAlignment(.trailing)
                            }
                            LabeledContent("SMTP port".ui) { TextField("465", text: $smtpPort).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                        }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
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
                        Button("Add".ui) { add() }.disabled(provider == nil || password.isEmpty || host.isEmpty)
                    }
                }
            }
        }
    }

    private func guess() {
        guard let provider else { return }
        if !hostEdited {
            host = provider.imapHost
            port = String(provider.imapPort)
            smtpHost = provider.smtpHost
            smtpPort = String(provider.smtpPort)
        }
        if isCustom { showServer = true }
    }

    private func add() {
        guard let provider, let imap = Int(port), (1...65535).contains(imap), let smtp = Int(smtpPort), (1...65535).contains(smtp) else {
            error = "The port is a number between 1 and 65535.".ui
            return
        }
        working = true
        error = nil
        let account = Account(email: email, provider: provider, username: username.trimmingCharacters(in: .whitespaces).isEmpty ? nil : username,
                              imapHost: host.trimmingCharacters(in: .whitespaces), imapPort: imap, security: security,
                              smtpHost: smtpHost.trimmingCharacters(in: .whitespaces), smtpPort: smtp)
        // App passwords are often shown in groups of four ("abcd efgh …").
        let pass = isCustom ? password : password.replacingOccurrences(of: " ", with: "")
        Task {
            do {
                try await store.add(account, password: pass)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                showServer = true
            }
            working = false
        }
    }
}
