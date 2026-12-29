import AuthenticationServices
import SwiftUI
import PhotosUI
import InboxCore

/// i6 · Settings: accounts and your name, then a page each for the list, reading, codes, the calendar and the look.
struct AccountsView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var showingZones = false
    @AppStorage("photosFromContacts") private var fromContacts = false
    @AppStorage("listLines") private var listLines = 4
    @AppStorage("listDensity") private var density = ListDensity.comfortable
    @AppStorage("leftHanded") private var leftHanded = false
    @AppStorage("accountChips") private var accountChips = true
    @AppStorage("labPinch2") private var labPinch = 0
    @AppStorage("websiteIcons") private var websiteIcons = false
    @AppStorage("findCodes") private var findCodes = true
    @AppStorage("codeInNotification") private var codeInNotification = true
    @AppStorage("loadRemoteImages") private var loadRemoteImages = false
    @AppStorage("swipeLeft") private var left = SwipeAction.archive
    @AppStorage("swipeLeft2") private var left2 = SwipeAction.delete
    @AppStorage("swipeRight") private var right = SwipeAction.snooze
    @AppStorage("swipeRight2") private var right2 = SwipeAction.read
    @AppStorage("appearance") private var appearance = "system"
    @Bindable private var text = TextSize.shared
    @AppStorage("deleteAfterCopy") private var deleteAfterCopy = false
    @AppStorage("autoTranslate") private var autoTranslate = false
    @AppStorage("findDates") private var findDates = true
    @AppStorage("answerInvites") private var answerInvites = true
    @AppStorage("undoSendSeconds") private var undoSeconds = 5.0
    @AppStorage("calendarWeekends") private var weekends = true
    @AppStorage("keepMail") private var keepMail = PhoneStore.Keep.year.rawValue

    var body: some View {
        NavigationStack {
            List {
              Group {
                // Accounts first: what people come to Settings for most; the look further down.
                accountsSection
                Section {
                    TextField("Your name".ui, text: Binding(get: { store.myName }, set: { store.myName = $0 }))
                        .textContentType(.name)
                } header: {
                    Text("Your name".ui)
                }
                // The rest by what it's about, a page each: one long page had grown past finding things in.
                Section {
                    page("Mail list".ui, icon: "list.bullet") { listPage }
                    page("Reading".ui, icon: "envelope.open") { readingPage }
                    page("Codes".ui, icon: "number") { codesPage }
                    page("Calendar".ui, icon: "calendar") { calendarPage }
                    page("Appearance".ui, icon: "paintbrush") { lookPage }
                }
                Section {
                    Picker("Undo send".ui, selection: $undoSeconds) {
                        Text("Off".ui).tag(0.0)
                        ForEach([5.0, 10, 20, 30], id: \.self) { Text(String(format: "%lld s".ui, Int($0))).tag($0) }
                    }
                    .tint(Ink.muted)
                } header: {
                    Text("Sending".ui)
                } footer: {
                    Text("A sent mail waits this long in the Outbox, so you can take it back.".ui)
                }
                Section {
                    Picker("Keep mail on this iPhone".ui, selection: $keepMail) {
                        ForEach(PhoneStore.Keep.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .tint(Ink.muted)
                } header: {
                    Text("Your data".ui)
                } footer: {
                    Text("Older mail leaves this iPhone; it stays on your mail server. Starred mail stays here.".ui)
                }
                Section {
                    Link("Privacy".ui, destination: URL(string: "https://github.com/smallfry132/inbox/blob/main/PRIVACY.md")!)
                    Link("Source code".ui, destination: URL(string: "https://github.com/smallfry132/inbox")!)
                    LabeledContent("Version".ui, value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                } header: {
                    Text("About".ui)
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .navigationTitle("Settings".ui)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            .sheet(isPresented: $adding) { AddAccountView() }
            .sheet(isPresented: $showingZones) { ZonesView() }
        }
    }

    /// A row to one of Settings' pages, drawn as the first page is.
    private func page<C: View>(_ title: String, icon: String, @ViewBuilder _ content: @escaping () -> C) -> some View {
        NavigationLink {
            List { Group(content: content).listRowBackground(Ink.card) }
                .scrollContentBackground(.hidden)
                .background(Ink.ground)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
        } label: {
            // Not a Label: the accessibility audit read a Label's title here as clipped.
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Ink.muted).frame(width: 26).accessibilityHidden(true)
                Text(title).foregroundStyle(Ink.ink)
            }
        }
    }

    @ViewBuilder private var listPage: some View {
        Section {
            swipePicker("Swipe left, long".ui, $left)
            swipePicker("Swipe left, also shows".ui, $left2)
            swipePicker("Swipe right, long".ui, $right)
            swipePicker("Swipe right, also shows".ui, $right2)
        } header: {
            Text("Swipe actions".ui)
        }
        Section {
            Picker("Lines per mail".ui, selection: $listLines) {
                ForEach([4, 3, 2], id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Lines per mail".ui)
        }
        // The pinch on the list, for whoever can't or won't pinch.
        Section {
            Picker("Density".ui, selection: $density) {
                ForEach(ListDensity.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Density".ui)
        } footer: {
            Text("Pinch the mail list to change it.".ui)
        }
        if store.accounts.count > 1 {
            Section {
                Toggle("Accounts row above the list".ui, isOn: $accountChips).tint(Ink.accent)
            } footer: {
                Text("Off, you switch accounts by swiping the search field left or right, or from the menu.".ui)
            }
        }
        Section {
            Toggle("Website icons".ui, isOn: $websiteIcons).tint(Ink.accent)
            Toggle("From Contacts".ui, isOn: $fromContacts).tint(Ink.accent)
                .onChange(of: fromContacts) { _, on in
                    guard on else { return }
                    Task {
                        if await ContactPhotos.allow() { ContactPhotos.shared.reset() } else { fromContacts = false }
                    }
                }
        } header: {
            Text("Sender pictures".ui)
        } footer: {
            Text("Contact photos stay on this iPhone. Icons come from the company's own website.".ui)
        }
    }

    @ViewBuilder private var readingPage: some View {
        Section {
            Toggle("Load images from the web".ui, isOn: $loadRemoteImages).tint(Ink.accent)
            Toggle("Translate automatically".ui, isOn: $autoTranslate).tint(Ink.accent)
            Toggle("Find dates in mail".ui, isOn: $findDates).tint(Ink.accent)
            Toggle("Answer invitations here".ui, isOn: $answerInvites).tint(Ink.accent)
        } header: {
            Text("Opening mail".ui)
        } footer: {
            Text("Off: senders can't see when you open their mail.".ui)
        }
        Section {
            Toggle("Screen new senders".ui, isOn: Binding(get: { store.screenOn }, set: { store.screenOn = $0 })).tint(Ink.accent)
        } header: {
            Text("Screener".ui)
        } footer: {
            Text("A new sender's first mail waits until you decide.".ui)
        }
        Section {
            NavigationLink {
                RulesView()
            } label: {
                LabeledContent("Rules".ui, value: store.rules.isEmpty ? "None".ui : String(store.rules.filter(\.on).count))
            }
        }
    }

    @ViewBuilder private var codesPage: some View {
        Section {
            Toggle("Find codes in new mail".ui, isOn: $findCodes).tint(Ink.accent)
            Toggle("Show the code in the notification".ui, isOn: $codeInNotification).disabled(!findCodes).tint(Ink.accent)
            Toggle("Delete the mail after copying its code".ui, isOn: $deleteAfterCopy).disabled(!findCodes).tint(Ink.accent)
            Button("Notification previews".ui) {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            }
        } header: {
            Text("Codes".ui)
        }
    }

    @ViewBuilder private var calendarPage: some View {
        Section {
            Toggle("Show weekends".ui, isOn: $weekends).tint(Ink.accent)
            // Set once and left alone: here, not in the menu beside the inboxes.
            Button { showingZones = true } label: {
                HStack {
                    Text("Time zones".ui).foregroundStyle(Ink.ink)
                    Spacer()
                    Text(String(format: "%lld zones".ui, calendar.zones.count + 1)).foregroundStyle(Ink.muted)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } header: {
            Text("Calendar".ui)
        }
        // To try out on the device; goes once a variant is chosen.
        Section {
            Picker(selection: $labPinch) {
                Text(verbatim: "Smooth").tag(0); Text(verbatim: "Follows the fingers").tag(1); Text(verbatim: "Quick (old)").tag(2)
            } label: { Text(verbatim: "Calendar pinch") }
        } header: { Text(verbatim: "Animation (test)") }
    }

    @ViewBuilder private var lookPage: some View {
        themeSection
        Section {
            Toggle("Left-handed".ui, isOn: $leftHanded).tint(Ink.accent)
        } footer: {
            Text("The bottom bars' main buttons move to the left, under your thumb.".ui)
        }
    }

    private var accountsSection: some View {
        Section {
            ForEach(store.accounts) { a in
                NavigationLink {
                    AccountDetail(account: a)
                } label: {
                    AccountRow(account: a)
                }
            }
            .onDelete { offsets in for i in offsets { store.remove(store.accounts[i]) } }
            Button("Add an account".ui) { adding = true }
        } header: {
            Text("Accounts".ui)
        } footer: {
            Text("Passwords stay in this iPhone's keychain.".ui).foregroundStyle(Ink.muted)
        }
    }

    private var themeSection: some View {
        Section {
            ThemePicker()
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            Picker("Appearance".ui, selection: $appearance) {
                Text("Automatic".ui).tag("system"); Text("Light".ui).tag("light"); Text("Dark".ui).tag("dark")
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Text size".ui)
                    Spacer()
                    Text(text.scale.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(Ink.muted).monospacedDigit()
                }
                Slider(value: $text.scale, in: 0.85...1.3, step: 0.05) {
                    Text("Text size".ui)
                } minimumValueLabel: { Image(systemName: "textformat.size.smaller") } maximumValueLabel: { Image(systemName: "textformat.size.larger") }
                .tint(Ink.accent)
            }
        } header: {
            Text("Theme".ui)
        } footer: {
            Text("Each theme has a light and a dark look, following your iPhone. Verified stays green in every one.".ui)
        }
    }

    private func swipePicker(_ title: String, _ value: Binding<SwipeAction>) -> some View {
        Picker(title, selection: value) {
            ForEach(SwipeAction.allCases) { Text($0.title).tag($0) }
        }
        .tint(Ink.muted)
    }
}

/// An account in Settings; once its sign-in is refused, why, and Sign in again.
struct AccountRow: View {
    @Environment(PhoneStore.self) private var store
    let account: Account
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(store.accountColor(account.id)).frame(width: 12, height: 12).padding(.top, 5)
            VStack(alignment: .leading) {
                Text(account.email)
                Text(account.provider.name).font(.footnote).foregroundStyle(Ink.muted)
                if store.refusals.refused.contains(account.id) {
                    if let text = error ?? store.errors[account.id] { Text(text.ui).font(.footnote).foregroundStyle(.red) }
                    SignInAgainButton(account: account, error: $error).buttonStyle(.borderless)
                }
            }
        }
    }
}

/// Sign in again: the provider's page for an OAuth account, else its (app) password asked for again.
/// The account and its mail stay as they are.
struct SignInAgainButton: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    let account: Account
    @Binding var error: String?
    @State private var working = false
    @State private var asking = false
    @State private var password = ""

    var body: some View {
        Button("Sign in again".ui) {
            if let oauth = OAuth.all.first(where: { $0.id == account.oauth }) { Task { await signIn(with: oauth) } } else { asking = true }
        }
        .disabled(working)
        .alert(String(format: "Sign in again to %@".ui, account.email), isPresented: $asking) {
            SecureField(account.provider.id == "custom" ? "Password or app password".ui : "App password".ui, text: $password)
            Button("Cancel".ui, role: .cancel) { password = "" }
            Button("Sign in again".ui) { Task { await keep(password) } }
        } message: {
            Text(account.provider.appPasswordHelp)
        }
    }

    private func signIn(with oauth: OAuth) async {
        working = true
        error = nil
        defer { working = false }
        do {
            let signedIn = try await oauth.signIn(address: account.email) {
                try await webAuthenticationSession.authenticate(using: $0, callbackURLScheme: OAuth.callbackScheme, preferredBrowserSession: .shared)
            }
            try await store.signInAgain(account, refreshToken: OAuth.refreshToken(for: account, from: signedIn))
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The new password, checked with the server before it replaces the old one in the keychain.
    private func keep(_ typed: String) async {
        working = true
        error = nil
        defer { working = false; password = "" }
        // App passwords are often shown in groups of four ("abcd efgh …"), as when adding the account.
        let pass = account.provider.id == "custom" ? typed : typed.replacingOccurrences(of: " ", with: "")
        do { try await store.signInAgain(account, refreshToken: pass) } catch { self.error = error.localizedDescription }
    }
}

/// An account in trouble, at the top of the list: in plain words, what to do; the server's own text under Details.
struct AccountErrorCard: View {
    @Environment(PhoneStore.self) private var store
    let id: String
    @State private var error: String?
    @State private var details = false

    var body: some View {
        let account = store.account(id)
        let refused = store.refusals.refused.contains(id)
        let said = (error ?? store.errors[id] ?? "").ui
        VStack(alignment: .leading, spacing: 8) {
            Label(refused ? String(format: "Sign in again to %@".ui, account?.email ?? id) : String(format: "Couldn't check %@".ui, account?.email ?? id),
                  systemImage: refused ? "person.crop.circle.badge.exclamationmark" : "exclamationmark.triangle")
                .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
            if refused, let account {
                SignInAgainButton(account: account, error: $error)
                    .font(.ui(size: 15, weight: .semibold)).buttonStyle(.borderedProminent).tint(Ink.ink).foregroundStyle(Ink.onInk)
            }
            DisclosureGroup("Details".ui, isExpanded: $details) {
                Text(said).font(.ui(size: 13)).foregroundStyle(Ink.muted).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.ui(size: 13)).tint(Ink.muted)
        }
        .padding(14)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// An address and an app password: the provider is found from the address. Where the provider
/// has its own sign-in (Outlook.com, Yandex, Zoho; a company domain by its MX), that takes the password's place.
struct AddAccountView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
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

    private var guessed: Provider? { Provider.detect(email) }
    /// An address on a domain Inbox doesn't know by name: its MX may still give the provider away.
    private var ownDomain: Bool { guessed?.id == "custom" }
    private var provider: Provider? { ownDomain ? foundProvider ?? guessed : guessed }
    private var isCustom: Bool { provider?.id == "custom" }
    /// A provider's own sign-in found from the domain's mail servers (Microsoft 365, Zoho or Yandex 360 on a company domain).
    @State private var foundOAuth: OAuth?
    /// The provider hosting the domain, found from its mail servers (Google Workspace, iCloud, …).
    @State private var foundProvider: Provider?
    private var oauth: OAuth? { provider.flatMap { OAuth.forProvider($0.id) } ?? (ownDomain ? foundOAuth : nil) }

    var body: some View {
        NavigationStack {
            Form {
              Group {
                Section {
                    TextField("you@example.com", text: $email)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: email) { _, _ in guess() }
                        .task(id: ownDomain ? email.split(separator: "@").last.map(String.init) : nil) {
                            foundOAuth = nil
                            if foundProvider != nil { foundProvider = nil; guess() }  // another domain: back to the guess
                            guard ownDomain, let domain = email.split(separator: "@").last.map(String.init), domain.contains(".") else { return }
                            try? await Task.sleep(for: .milliseconds(400))  // not on every key typed
                            guard !Task.isCancelled else { return }
                            let hosts = await MX.hosts(domain)
                            guard !Task.isCancelled else { return }
                            foundOAuth = OAuth.forMX(hosts)
                            foundProvider = Provider.forMX(hosts)
                            guess()
                        }
                    if let found = foundProvider, ownDomain {
                        // Why the servers below aren't a guess; Google Workspace says "own domain" by its name.
                        Text(found.id == "gmail" ? String(format: "%@ · IMAP".ui, found.name) : String(format: "%@ (own domain) · IMAP".ui, found.name))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let oauth {
                        // No password at all: the provider's own sign-in instead of the field.
                        Button(String(format: "Sign in with %@".ui, oauth.name)) { Task { await signIn(with: oauth) } }
                            .disabled(working)
                    } else {
                        SecureField(isCustom ? "Password or app password".ui : "App password".ui, text: $password).textContentType(.password)
                    }
                } footer: {
                    if let provider, oauth == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isCustom ? "Your own server: check the settings below. Use an app password if your server offers them.".ui : provider.appPasswordHelp)
                            if let url = provider.appPasswordURL {
                                Link(String(format: "Make an app password at %@".ui, provider.name), destination: url)
                            }
                        }
                    }
                }
                if provider != nil, oauth == nil {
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
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .navigationTitle("Add an account".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("Add".ui) { add() }.disabled(provider == nil || oauth != nil || password.isEmpty || host.isEmpty)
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

    /// The provider's page over the app; what comes back is the account and a refresh token.
    private func signIn(with oauth: OAuth) async {
        working = true
        error = nil
        defer { working = false }
        do {
            let (account, refreshToken) = try await oauth.signIn(address: email) {
                try await webAuthenticationSession.authenticate(using: $0, callbackURLScheme: OAuth.callbackScheme, preferredBrowserSession: .shared)
            }
            try await store.add(account, password: refreshToken)
            dismiss()
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            self.error = error.localizedDescription
        }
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

/// One account: its signature, and whether its address is in known data leaks.
struct AccountDetail: View {
    @Environment(PhoneStore.self) private var store
    let account: Account
    @State private var signature = ""
    @State private var asking = false
    @State private var checking = false
    @State private var found: [Breaches.Breach]?
    @State private var failed: String?
    /// A picture of your own for this account (the accounts row shows it).
    @State private var icon: UIImage?
    @State private var photo: PhotosPickerItem?
    @State private var name = ""
    /// What the paste came to, said here on the page (a notice on the list is behind Settings).
    @State private var pasteNote: String?
    @State private var pasting = false

    /// The clipboard's picture, also one copied on the Mac (it arrives when asked for, so not at once).
    private func paste() {
        pasteNote = nil
        if let picture = UIPasteboard.general.image { setIcon(picture); return }
        guard let provider = UIPasteboard.general.itemProviders.first(where: { $0.canLoadObject(ofClass: UIImage.self) }) else {
            pasteNote = "There's no picture on the clipboard.".ui
            return
        }
        pasting = true
        _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
            let png = (object as? UIImage)?.pngData()
            Task { @MainActor in
                pasting = false
                if let picture = png.flatMap(UIImage.init(data:)) { setIcon(picture) }
                else { pasteNote = "Couldn't read the clipboard's picture.".ui }
            }
        }
    }

    private func setIcon(_ picture: UIImage?) {
        try? AccountIcons.set(picture.flatMap { AccountChips.small($0) }, for: account.id)
        icon = AccountIcons.data(account.id).flatMap(UIImage.init(data:))
        store.iconsChanged += 1
    }

    var body: some View {
        Form {
          Group {
            Section {
                TextField(AccountChips.name(account, in: store.accounts), text: $name)
                    .onAppear { name = store.accountNames[account.id] ?? "" }
                    .onChange(of: name) { _, new in store.setAccountName(account.id, new) }
            } header: {
                Text("Name".ui)
            } footer: {
                Text("Your own name for this account, for example Personal or Work. Empty, it's called by its provider.".ui)
            }
            Section {
                PhotosPicker(selection: $photo, matching: .images) {
                    HStack(spacing: 12) {
                        if let icon {
                            Image(uiImage: icon).resizable().aspectRatio(contentMode: .fill).frame(width: 32, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        Text("Choose from Photos".ui)
                    }
                }
                // From the Mac: right-click the account there › Copy Icon, then this (the clipboard your devices share).
                Button { paste() } label: {
                    HStack { Text("Paste from Clipboard".ui); Spacer(); if pasting { ProgressView().controlSize(.small) } }
                }
                .disabled(pasting)
                if let pasteNote { Text(pasteNote).font(.footnote).foregroundStyle(.red) }
                if icon != nil { Button("Remove Icon".ui, role: .destructive) { setIcon(nil) } }
            } header: {
                Text("Icon".ui)
            } footer: {
                Text("Your own picture for this account. To take the Mac's: right-click the account there, Copy Icon, then paste here.".ui)
            }
            .onAppear { icon = AccountIcons.data(account.id).flatMap(UIImage.init(data:)) }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let picture = UIImage(data: data) { setIcon(picture) }
                    photo = nil
                }
            }
            Section {
                // The palette's colours a tap away; any other in the picker.
                HStack(spacing: 10) {
                    ForEach(Account.palette, id: \.self) { v in
                        let on = store.accountColors[account.id].map { UInt32($0) == v } ?? (store.defaultColor(account.id) == v)
                        Button { store.setAccountColor(account.id, Color(light: v, dark: v)) } label: {
                            Circle().fill(Color(light: v, dark: v)).frame(width: 28, height: 28)
                                .overlay { if on { Image(systemName: "checkmark").font(.ui(size: 12, weight: .bold)).foregroundStyle(.white) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: "Colour %lld".ui, (Account.palette.firstIndex(of: v) ?? 0) + 1))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity)
                ColorPicker("Other colour".ui, selection: Binding(get: { store.accountColor(account.id) },
                                                                 set: { store.setAccountColor(account.id, $0) }), supportsOpacity: false)
                if store.accountColors[account.id] != nil {
                    Button("Reset colour".ui) { store.setAccountColor(account.id, nil) }
                }
            } header: {
                Text("Colour".ui)
            } footer: {
                Text("Marks this account's mail in the list, next to the sender.".ui)
            }
            Section {
                TextField("Signature".ui, text: $signature, axis: .vertical).lineLimit(3...8)
                    .onChange(of: signature) { _, new in store.setSignature(new, for: account.id) }
            } header: {
                Text("Signature".ui)
            } footer: {
                Text("Under every new mail, reply and forward from this account, after “-- ” so mail apps know it's a signature.".ui)
            }
            Section {
                if checking {
                    HStack { Text("Checking…".ui); Spacer(); ProgressView() }
                } else if let found {
                    Text(found.isEmpty ? "In no known leak".ui : found.count == 1 ? "In 1 leak".ui : String(format: "In %lld leaks".ui, found.count))
                        .foregroundStyle(found.isEmpty ? Ink.safe : .red)
                    if !found.isEmpty {
                        if found.contains(where: \.passwords) {
                            Label("A password leaked: change it wherever you used it, and use a different one for each site.".ui, systemImage: "key")
                                .font(.footnote).foregroundStyle(.red)
                        } else {
                            Label("No password leaked: nothing to change. Deleting the account later doesn't take the data back.".ui, systemImage: "checkmark.circle")
                                .font(.footnote).foregroundStyle(Ink.muted)
                        }
                        Label("Expect mail that knows what leaked, like your name, and treat it as a scam until proven otherwise. Don't use a leaked birthday as a security answer.".ui, systemImage: "exclamationmark.bubble")
                            .font(.footnote).foregroundStyle(Ink.muted)
                        ForEach(found) { b in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(b.name)\(b.year.isEmpty ? "" : " · " + b.year)\(b.domain.isEmpty ? "" : " · " + b.domain)").font(.ui(size: 15, weight: .medium))
                                Text(b.exposed.joined(separator: ", ")).font(.footnote).foregroundStyle(b.passwords ? .red : Ink.muted)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    Button("Check for Data Leaks".ui) { asking = true }
                }
                if let failed { Text(failed).font(.footnote).foregroundStyle(.red) }
            } header: {
                Text("Data leaks".ui)
            } footer: {
                Text("Whether an address appears in known data leaks, and what leaked with it. Checked only when you ask.".ui)
            }
                  }
          .listRowBackground(Ink.card)
        }
        .scrollContentBackground(.hidden)
        .background(Ink.ground)
        .navigationTitle(account.email)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { signature = UserDefaults.standard.string(forKey: "signature.\(account.id)") ?? "" }
        .confirmationDialog(String(format: "Check %@ for data leaks?".ui, account.email), isPresented: $asking, titleVisibility: .visible) {
            Button("Check".ui) { Task { await check() } }
            Button("Cancel".ui, role: .cancel) {}
        } message: {
            Text("The address is sent to XposedOrNot, a free, open database of data leaks. Nothing else is sent, and Inbox keeps the answer only while this page is open.".ui)
        }
    }

    /// Only the address, only now: an ephemeral session, nothing kept.
    private func check() async {
        guard let url = Breaches.url(for: account.email) else { return }
        checking = true
        failed = nil
        defer { checking = false }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("Inbox", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            // XposedOrNot answers 404 when an address is in no leak.
            if (response as? HTTPURLResponse)?.statusCode == 404 { found = []; return }
            found = try Breaches.parse(data)
        } catch {
            failed = String(format: "Couldn't check: %@".ui, error.localizedDescription)
        }
    }
}

/// The themes side by side, each drawn in its own colours: ground, a card, its accent.
struct ThemePicker: View {
    @Bindable private var themes = ThemeStore.shared

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppTheme.allCases) { t in
                let p = t.palette
                let on = themes.theme == t
                Button { withAnimation(.smooth(duration: 0.35)) { themes.theme = t } } label: {
                    VStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(light: p.card.light, dark: p.card.dark))
                                .frame(height: 22)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color(light: p.ink.light, dark: p.ink.dark).opacity(0.7)).frame(width: 26, height: 4).padding(.leading, 6)
                                }
                            Capsule().fill(Color(light: p.accent.light, dark: p.accent.dark)).frame(width: 30, height: 8)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                        .background(Color(light: p.ground.light, dark: p.ground.dark), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(on ? Ink.ink : Ink.hairline, lineWidth: on ? 2 : 1))
                        Text(t.name.ui).font(.ui(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? Ink.ink : Ink.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.name.ui)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
