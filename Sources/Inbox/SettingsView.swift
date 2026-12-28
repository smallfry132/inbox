import SwiftUI
import AppKit
import AuthenticationServices
import EventKit
import Contacts
import UserNotifications
import InboxCore

/// ⌘, — Search's settings: panes down the side, each a title, a line on
/// what it's for, and groups of rows with an icon, a name, a line of
/// detail and the control. Only settings that do something are here.
struct SettingsView: View {
    @AppStorage("settingsPane") private var pane = Pane.general
    @State private var query = ""
    @FocusState private var searching: Bool

    /// Settings whose name, detail or pane has every word typed, in English or the app's language.
    static func find(_ query: String) -> [(pane: Pane, title: String, detail: String)] {
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return Pane.index.filter { e in
            let text = [e.title, e.detail, e.title.ui, e.detail.ui, e.pane.title, e.pane.title.ui].joined(separator: " ")
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    enum Pane: String, CaseIterable, Identifiable {
        case general, accounts, rules, focus, codes, calendar, links, look, privacy, data, keyboard, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"; case .accounts: "Accounts"; case .rules: "Rules & VIPs"; case .focus: "Focus"; case .codes: "Codes"; case .calendar: "Calendar"; case .links: "Links & apps"
            case .look: "Look"; case .privacy: "Privacy"; case .data: "Your data"; case .keyboard: "Keyboard"; case .about: "About"
            }
        }

        var icon: String {
            switch self {
            case .general: "gearshape"; case .accounts: "at"; case .rules: "line.3.horizontal.decrease.circle"; case .focus: "moon"; case .codes: "number"; case .calendar: "calendar"; case .links: "link"
            case .look: "paintbrush"; case .privacy: "hand.raised"; case .data: "folder"; case .keyboard: "keyboard"; case .about: "info.circle"
            }
        }

        var line: String {
            switch self {
            case .general: "Sending, notifications and the sidebar."
            case .accounts: "Your accounts and their servers. App passwords stay in your keychain."
            case .rules: "People who always get through, new senders, mail that sorts itself, and what each account may notify you about."
            case .focus: "What Inbox shows and lets through during Work, Personal and Sleep."
            case .codes: "Sign-in codes: found on this Mac, shown at the notch, copied safely."
            case .calendar: "Dates in your mail, invitations, and your calendars through Apple Calendar."
            case .links: "Where links open, and which app handles mail and invitations on this Mac."
            case .look: "How Inbox looks."
            case .privacy: "Everything that could reach past your Mac and your mail provider, each one switchable."
            case .data: "Where everything Inbox keeps lives, and how to remove it."
            case .keyboard: "Every shortcut, and ⌘K for everything else."
            case .about: "Open source, MIT licensed, no server of ours."
            }
        }

        /// A line between groups of panes, as in Search.
        var dividerBefore: Bool { self == .privacy || self == .about }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                searchField.padding(.bottom, 8)
                ForEach(Pane.allCases.filter { p in query.isEmpty || Self.find(query).contains { $0.pane == p } }) { p in
                    if p.dividerBefore { Divider().padding(.vertical, 6).padding(.horizontal, 8) }
                    Button { pane = p; query = "" } label: {
                        HStack(spacing: 9) {
                            Image(systemName: p.icon).frame(width: 18)
                            Text(p.title.ui)
                            Spacer()
                        }
                        .font(size: 13, weight: pane == p ? .semibold : .regular)
                        .foregroundStyle(pane == p ? Palette.ink : Palette.muted)
                        .padding(.horizontal, 10).frame(minHeight: 30).fixedSize(horizontal: false, vertical: true)
                        .background(pane == p ? Palette.hairline : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pane == p ? .isSelected : [])
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 196)
            .background(Palette.frame)

            ScrollView {
                if !query.isEmpty { results.padding(26).frame(maxWidth: .infinity, alignment: .leading) } else {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: pane.icon)
                            .font(size: 17).foregroundStyle(Palette.ink)
                            .frame(width: 38, height: 38)
                            .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pane.title.ui).font(size: 20, weight: .semibold)
                            Text(pane.line.ui).font(size: 12.5).foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.bottom, 4)
                    content
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Palette.ground)
        }
        .foregroundStyle(Palette.ink)
        .frame(minWidth: 780, minHeight: 580)
    }

    /// "Find a setting", ⌘F, as in Search's settings.
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
            TextField("Find a setting".ui, text: $query)
                .textFieldStyle(.plain).focused($searching)
                .onSubmit { if let first = Self.find(query).first { pane = first.pane; query = "" } }
                .onExitCommand { query = "" }
            if query.isEmpty {
                Text("⌘F").foregroundStyle(Palette.muted)
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).accessibilityLabel("Clear".ui)
            }
        }
        .font(size: 12.5)
        .padding(.horizontal, 9).frame(height: 30)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
        .background { Button("Find a setting") { searching = true }.keyboardShortcut("f", modifiers: .command).hidden() }
    }

    /// What the field found, by pane; a click opens the pane it's in. ↩ opens the first.
    @ViewBuilder private var results: some View {
        let found = Self.find(query)
        VStack(alignment: .leading, spacing: 18) {
            if found.isEmpty {
                Text(String(format: "No setting matches “%@”.".ui, query))
                    .font(size: 13).foregroundStyle(Palette.muted).padding(.top, 40).frame(maxWidth: .infinity)
            }
            ForEach(Pane.allCases.filter { p in found.contains { $0.pane == p } }) { p in
                let rows = found.filter { $0.pane == p }
                SettingGroup(title: p.title) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, e in
                        Button { pane = p; query = "" } label: {
                            SettingRow(icon: p.icon, title: e.title, detail: e.detail, top: i > 0) {
                                Image(systemName: "chevron.right").font(size: 11).foregroundStyle(Palette.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: GeneralPane()
        case .accounts: AccountsPane()
        case .rules: RulesPane()
        case .focus: FocusPane()
        case .codes: CodesPane()
        case .calendar: CalendarPane()
        case .links: LinksPane()
        case .look: LookPane()
        case .privacy: PrivacyPane()
        case .data: DataPane()
        case .keyboard: KeyboardPane()
        case .about: AboutPane()
        }
    }
}

// MARK: Pieces

/// A titled group of rows on a tile.
struct SettingGroup<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.ui).font(size: 12, weight: .semibold).foregroundStyle(Palette.muted).padding(.leading, 4)
            VStack(spacing: 0) { content }
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.05)))
            if let footer {
                Text(footer.ui).font(size: 11.5).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }
}

/// Icon, name, a line of detail, then the control. `top` draws the line
/// above it: every row but a group's first.
struct SettingRow<Trailing: View>: View {
    let icon: String
    let title: String
    var detail: String = ""
    var top = true
    var indent = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(size: 13).foregroundStyle(Palette.muted)
                .frame(width: 28, height: 28)
                .background(Palette.ground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.ui).font(size: 13)
                if !detail.isEmpty {
                    Text(detail.ui).font(size: 11.5).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .padding(.leading, indent ? 28 : 0)
        .overlay(alignment: .top) { if top { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 52) } }
        .accessibilityElement(children: .combine)
    }
}

/// The usual row: a switch.
struct ToggleRow: View {
    let icon: String
    let title: String
    var detail: String = ""
    @Binding var isOn: Bool
    var top = true
    var indent = false
    var disabled = false

    var body: some View {
        SettingRow(icon: icon, title: title, detail: detail, top: top, indent: indent) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

// MARK: Panes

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

/// Whether macOS lets Inbox notify, the way to change it, and a test.
struct NotificationPermissionRow: View {
    @State private var status: UNAuthorizationStatus?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        SettingRow(icon: status == .authorized ? "checkmark.circle" : "exclamationmark.triangle",
                   title: status == .authorized || status == .provisional ? "Allowed by macOS"
                       : status == .denied ? "Turned off in System Settings" : "Not allowed yet",
                   detail: status == .authorized ? "Send a test to see how they look" : "Inbox can't show any notification until you allow it") {
            if status == .notDetermined {
                Button("Allow…") { Task { _ = await Notifier.ask(); status = await Notifier.status() } }
            } else if status != .authorized && status != .provisional {
                Button("Open Notification Settings") {
                    let id = Bundle.main.bundleIdentifier ?? ""
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
                }
            }
            Button("Send Test") { Notifier.test() }
        }
        .task { status = await Notifier.status() }
        .onChange(of: phase) { Task { status = await Notifier.status() } }
    }
}

/// Snippets (;;key while writing) and templates (saved from the compose window).
struct WritingSettings: View {
    @Environment(MailStore.self) private var store
    @State private var draft = Snippet(name: "", key: "", text: "")

    var body: some View {
        SettingGroup(title: "Snippets", footer: "Type ;; and the key while writing, then ⇥ or click. Templates are saved from the compose window's template menu.") {
            ForEach(Array(store.snippets.enumerated()), id: \.element.id) { i, s in
                SettingRow(icon: "text.insert", title: "\(s.name)  ;;\(s.key)", detail: s.text, top: i > 0) {
                    Button { store.saveSnippets(store.snippets.filter { $0.id != s.id }) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Delete \(s.name)")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("", text: $draft.name, prompt: Text("Name, like Studio address"))
                    TextField("", text: $draft.key, prompt: Text("Key, like st")).frame(width: 110)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    TextEditor(text: $draft.text)
                        .font(size: 12.5).frame(height: 48)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.hairline))
                        .accessibilityLabel("Snippet text")
                    Button("Add") {
                        draft.key = draft.key.replacingOccurrences(of: ";", with: "").trimmingCharacters(in: .whitespaces)
                        store.saveSnippets(store.snippets + [draft])
                        draft = Snippet(name: "", key: "", text: "")
                    }
                    .disabled(draft.name.isEmpty || draft.key.trimmingCharacters(in: CharacterSet(charactersIn: "; ")).isEmpty || draft.text.isEmpty)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(size: 12.5)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .overlay(alignment: .top) { if !store.snippets.isEmpty { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 12) } }
        }
        if !store.templates.isEmpty {
            SettingGroup(title: "Templates") {
                ForEach(Array(store.templates.enumerated()), id: \.element.id) { i, t in
                    SettingRow(icon: "doc.text", title: t.name, detail: t.subject, top: i > 0) {
                        Button { store.saveTemplates(store.templates.filter { $0.id != t.id }) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Delete \(t.name)")
                    }
                }
            }
        }
    }
}

struct GeneralPane: View {
    @AppStorage("undoSendSeconds") private var undoSeconds = 10.0
    @AppStorage("notifyMail") private var notifyMail = true
    @AppStorage("showCalendar") private var showCalendar = true
    @AppStorage("autoTranslate") private var autoTranslate = false
    @AppStorage("translateTarget") private var translateTarget = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Reading",
                         footer: "With Apple's translation, on this Mac: the mail never goes to a translation service. macOS asks to download a language the first time. Needs macOS 15.") {
                SettingRow(icon: "character.bubble", title: "Translate into",
                           detail: "Your Mac's language: only mail in other languages gets a Translate button. Another language: every mail not in it does.",
                           top: false) {
                    Picker("Translate into", selection: $translateTarget) {
                        ForEach(TranslateTarget.choices, id: \.self) { Text(TranslateTarget.name($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                ToggleRow(icon: "translate", title: "Translate mail automatically",
                          detail: "Mail that isn't in one of your Mac's languages opens translated; Show Original is a click away. Off: a Translate button on such mail.",
                          isOn: $autoTranslate)
            }
            SettingGroup(title: "Sending") {
                SettingRow(icon: "arrow.uturn.backward", title: "Undo send", detail: "How long a sent mail waits in the Outbox, so it can be taken back", top: false) {
                    Picker("Undo send", selection: $undoSeconds) {
                        Text("Off").tag(0.0)
                        ForEach([5.0, 10, 20, 30], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            WritingSettings()
            BackgroundSettings()
            SettingGroup(title: "Notifications",
                         footer: "Per account in Rules & VIPs. If none appear, allow Inbox in System Settings › Notifications.") {
                ToggleRow(icon: "bell", title: "Notify about new mail", detail: "Sender and subject; codes have their own switches", isOn: $notifyMail, top: false)
                NotificationPermissionRow()
            }
            SettingGroup(title: "Sidebar") {
                ToggleRow(icon: "calendar", title: "Calendar", detail: "The calendar page under your folders", isOn: $showCalendar, top: false)
            }
        }
    }
}

struct AccountsPane: View {
    /// The provider's page again, for the same address; the account and its mail stay as they are.
    private func signInAgain(_ a: Account, with oauth: OAuth) async {
        signingIn = a.id
        signInErrors[a.id] = nil
        defer { signingIn = nil }
        do {
            let signedIn = try await oauth.signIn(address: a.email) {
                try await webAuthenticationSession.authenticate(using: $0, callbackURLScheme: OAuth.callbackScheme, preferredBrowserSession: .shared)
            }
            try await store.signInAgain(a, refreshToken: OAuth.refreshToken(for: a, from: signedIn))
        } catch ASWebAuthenticationSessionError.canceledLogin {
        } catch {
            signInErrors[a.id] = error.localizedDescription
        }
    }

    /// How the account signs in: with its provider's sign-in, or an app password.
    private func signIn(_ a: Account) -> String {
        guard let oauth = OAuth.all.first(where: { $0.id == a.oauth }) else { return "App password".ui }
        return String(format: "Signed in with %@".ui, oauth.name)
    }

    @Environment(MailStore.self) private var store
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var adding = false
    @State private var removing: Account?
    /// Signing in again: the account on the provider's page, and what went wrong per account.
    @State private var signingIn: String?
    @State private var signInErrors: [String: String] = [:]

    var body: some View {
        SettingGroup(title: "Your accounts",
                     footer: "App passwords are in your Mac's keychain. Removing an account deletes its password and what Inbox keeps of it; nothing changes on the server.") {
            ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, a in
                HStack(spacing: 12) {
                    Mark(text: a.provider.mark, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.email).font(size: 13)
                        Text(verbatim: "\(a.provider.name) · \(signIn(a)) · \(a.imapHost):\(a.imapPort) · \(a.security == .tls ? "SSL/TLS" : "STARTTLS")")
                            .font(size: 11.5).foregroundStyle(Palette.muted)
                        if let error = signInErrors[a.id] ?? store.errors[a.id] {
                            Text(error.ui).font(size: 11.5).foregroundStyle(Palette.unsafe)
                        } else {
                            Text(store.live.contains(a.id) ? "Live" : "Working").font(size: 11.5).foregroundStyle(Palette.safe)
                        }
                    }
                    Spacer()
                    if let url = a.provider.appPasswordURL, store.errors[a.id] != nil {
                        Link("New app password", destination: url).font(size: 12)
                    }
                    if let oauth = OAuth.all.first(where: { $0.id == a.oauth }), store.refusals.refused.contains(a.id) {
                        Button("Sign in again") { Task { await signInAgain(a, with: oauth) } }.disabled(signingIn != nil)
                    }
                    ColorPicker("Colour", selection: Binding(get: { store.accountColor(a.id) }, set: { store.setAccountColor(a.id, $0) }),
                                supportsOpacity: false)
                        .labelsHidden()
                        .help("This account's colour: a line beside its mail and on its button")
                        .accessibilityLabel(String(format: "Colour for %@".ui, a.email))
                    Button("Remove…") { removing = a }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 52) } }
                SendingSettings(accountID: a.id)
            }
            SettingRow(icon: "plus", title: "Add an account", detail: "iCloud, Gmail, Yahoo, Yandex, Fastmail or your own domain",
                       top: !store.accounts.isEmpty) {
                Button("Add…") { adding = true }
            }
        }
        .sheet(isPresented: $adding) { AddAccountView() }
        .confirmationDialog("Remove \(removing?.email ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let a = removing { store.removeAccount(a.id) }; removing = nil }
        } message: {
            Text("Its app password is deleted from the keychain. Your mail stays on the server.")
        }
    }
}

/// Work, Personal, Sleep: which accounts show, what may notify.
struct FocusPane: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Now",
                         footer: "Switch from the menu bar too. To follow your Mac's Focus, add a Shortcuts automation for it that opens inbox://focus/work (or personal, sleep, off).") {
                SettingRow(icon: "moon", title: "Focus in Inbox", top: false) {
                    FocusMenu().labelsHidden().fixedSize()
                }
            }
            ForEach(Array(store.focusProfiles.enumerated()), id: \.element.id) { i, p in
                SettingGroup(title: p.name) {
                    SettingRow(icon: "at", title: "Accounts shown", detail: p.accounts.isEmpty ? "All of them" : "\(p.accounts.count) of \(store.accounts.count)", top: false) {
                        Menu("Choose") {
                            ForEach(store.accounts) { a in
                                Toggle(a.email, isOn: binding(i) { p in p.accounts.contains(a.id) } set: { p, on in
                                    if on { p.accounts.insert(a.id) } else { p.accounts.remove(a.id) }
                                })
                            }
                        }
                        .fixedSize()
                    }
                    ToggleRow(icon: "number", title: "Codes always come through", detail: "From any account, even hidden ones",
                              isOn: binding(i) { $0.codesAlways } set: { $0.codesAlways = $1 })
                    ToggleRow(icon: "star", title: "Only VIPs and codes notify", detail: "Everything else waits until the Focus ends",
                              isOn: binding(i) { $0.onlyVIPs } set: { $0.onlyVIPs = $1 })
                    ToggleRow(icon: "app.badge", title: "Hide the unread count", detail: "In the menu bar",
                              isOn: binding(i) { $0.hideBadge } set: { $0.hideBadge = $1 })
                    ToggleRow(icon: "capsule", title: "Keep the notch dark", detail: "Codes come as notifications only",
                              isOn: binding(i) { $0.darkIsland } set: { $0.darkIsland = $1 })
                }
            }
        }
    }

    /// A switch over one field of profile `i`, saved as it changes.
    private func binding(_ i: Int, get: @escaping (FocusProfile) -> Bool, set: @escaping (inout FocusProfile, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { get(store.focusProfiles[i]) }, set: { on in
            var all = store.focusProfiles
            set(&all[i], on)
            store.saveFocusProfiles(all)
        })
    }
}

/// Screener, VIPs, rules and what each account may notify about.
/// Blocked, Feed or trusted senders: a list to search and undo, however long it grows.
struct SenderList: View {
    enum Kind: String, CaseIterable, Identifiable {
        case blocked, feed, trusted
        var id: String { rawValue }
        var title: String {
            switch self { case .blocked: "Blocked senders"; case .feed: "Senders in the Feed"; case .trusted: "Trusted senders" }
        }
        var detail: String {
            switch self {
            case .blocked: "%lld: their mail isn't shown"
            case .feed: "%lld: their mail goes to the Feed"
            case .trusted: "%lld: no phishing warning for them"
            }
        }
        var icon: String {
            switch self { case .blocked: "hand.raised"; case .feed: "newspaper"; case .trusted: "checkmark.shield" }
        }
    }

    static func senders(_ kind: Kind, _ store: MailStore) -> [String] {
        switch kind {
        case .blocked: store.screener.verdicts.filter { $0.value == .no }.map(\.key).sorted()
        case .feed: store.screener.verdicts.filter { $0.value == .feed }.map(\.key).sorted()
        case .trusted: store.genuine.sorted()
        }
    }

    let kind: Kind
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    var body: some View {
        let all = Self.senders(kind, store)
        let shown = filter.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(filter) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title.ui).font(size: 17, weight: .semibold)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Find a sender".ui, text: $filter).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element) { i, email in
                        SettingRow(icon: kind.icon, title: email, top: i > 0) {
                            Button("Reset") {
                                if kind == .trusted { store.trust(email, false) } else { store.screen(email, nil) }
                            }
                        }
                    }
                }
                .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if shown.isEmpty {
                    Text(all.isEmpty ? "None left.".ui : "No sender matches.".ui)
                        .font(size: 12.5).foregroundStyle(Palette.muted).padding(20)
                }
            }
            Text("Reset puts a sender back to how Inbox treats someone new.".ui)
                .font(size: 11.5).foregroundStyle(Palette.muted)
        }
        .padding(22)
        .frame(width: 520, height: 480)
        .background(Palette.ground)
    }
}

struct RulesPane: View {
    @Environment(MailStore.self) private var store
    @AppStorage("screenNewSenders") private var screenerOn = true
    @State private var newVIP = ""
    @State private var draft = MailRule(field: .from, contains: "", action: .archive)
    @State private var showing: SenderList.Kind?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Screener",
                         footer: "Inbox's own: other mail apps still show these mails in the inbox. Sign-in codes come through from anyone.") {
                ToggleRow(icon: "person.crop.circle.badge.questionmark", title: "Screen new senders",
                          detail: "A first mail waits in the Screener, without a notification, until you say Yes, Feed or No. People you've written to never wait.",
                          isOn: $screenerOn, top: false)
                // One line each, however many: the senders themselves in a searchable list.
                let blocked = SenderList.senders(.blocked, store).count
                let feed = SenderList.senders(.feed, store).count
                let trusted = SenderList.senders(.trusted, store).count
                if blocked > 0 {
                    SettingRow(icon: "hand.raised", title: "Blocked senders", detail: String(format: SenderList.Kind.blocked.detail.ui, blocked), indent: true) {
                        Button("Show…") { showing = .blocked }
                    }
                }
                if feed > 0 {
                    SettingRow(icon: "newspaper", title: "Senders in the Feed", detail: String(format: SenderList.Kind.feed.detail.ui, feed), indent: true) {
                        Button("Show…") { showing = .feed }
                    }
                }
                if trusted > 0 {
                    SettingRow(icon: "checkmark.shield", title: "Trusted senders", detail: String(format: SenderList.Kind.trusted.detail.ui, trusted), indent: true) {
                        Button("Show…") { showing = .trusted }
                    }
                }
            }
            .sheet(item: $showing) { SenderList(kind: $0) }
            SettingGroup(title: "VIPs", footer: "VIPs always get through, and can notify when an account is set to VIPs. Or press ⌃⌘V on any mail.") {
                ForEach(Array(store.screener.vips.sorted().enumerated()), id: \.element) { i, email in
                    SettingRow(icon: "star", title: email, top: i > 0) {
                        Button("Remove") { store.toggleVIP(email) }
                    }
                }
                SettingRow(icon: "plus", title: "Add a VIP", top: !store.screener.vips.isEmpty) {
                    TextField("", text: $newVIP, prompt: Text("name@example.com"))
                        .textFieldStyle(.roundedBorder).frame(width: 180)
                        .onSubmit(addVIP)
                    Button("Add", action: addVIP).disabled(!newVIP.contains("@"))
                }
            }
            SettingGroup(title: "Rules", footer: "Run on new mail in the inbox, on this Mac, first match only. A moved mail moves on the server too.") {
                ForEach(Array(store.rules.enumerated()), id: \.element.id) { i, rule in
                    SettingRow(icon: "line.3.horizontal.decrease", title: Self.describe(rule), top: i > 0) {
                        Toggle("On", isOn: Binding(get: { rule.on }, set: { on in
                            var all = store.rules
                            all[i].on = on
                            store.saveRules(all)
                        })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Button { store.saveRules(store.rules.filter { $0.id != rule.id }) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Delete rule")
                    }
                }
                HStack(spacing: 6) {
                    Picker("When", selection: $draft.field) {
                        Text("Sender has").tag(MailRule.Field.from)
                        Text("Subject has").tag(MailRule.Field.subject)
                    }.labelsHidden().fixedSize()
                    TextField("", text: $draft.contains, prompt: Text("github.com")).textFieldStyle(.roundedBorder)
                    Picker("Then", selection: $draft.action) {
                        Text("Archive").tag(MailRule.Action.archive)
                        Text("Mark read").tag(MailRule.Action.markRead)
                        Text("Move to…").tag(MailRule.Action.move)
                        Text("Feed").tag(MailRule.Action.feed)
                    }.labelsHidden().fixedSize()
                    if draft.action == .move {
                        Picker("Folder", selection: Binding(get: { draft.folder ?? "" }, set: { draft.folder = $0 })) {
                            Text("Folder").tag("")
                            ForEach(Array(Set(store.folders.filter { $0.role == nil }.map(\.display))).sorted(), id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    Button("Add") {
                        store.saveRules(store.rules + [draft])
                        draft = MailRule(field: draft.field, contains: "", action: draft.action)
                    }
                    .disabled(draft.contains.trimmingCharacters(in: .whitespaces).isEmpty || (draft.action == .move && (draft.folder ?? "").isEmpty))
                }
                .font(size: 12.5)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .overlay(alignment: .top) { if !store.rules.isEmpty { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 12) } }
            }
            SettingGroup(title: "Notifications per account", footer: "Only from senders in your inbox: the Screener and Feed never notify.") {
                ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, a in
                    NotifyRow(account: a, top: i > 0)
                }
            }
        }
    }

    private func addVIP() {
        let email = newVIP.trimmingCharacters(in: .whitespaces)
        guard email.contains("@"), !store.screener.isVIP(email) else { return }
        store.toggleVIP(email)
        newVIP = ""
    }

    static func describe(_ r: MailRule) -> String {
        let when = r.field == .from ? "From \u{201C}\(r.contains)\u{201D}" : "Subject has \u{201C}\(r.contains)\u{201D}"
        let then: String
        switch r.action {
        case .archive: then = "archive"
        case .markRead: then = "mark read"
        case .move: then = "move to \(r.folder ?? "")"
        case .feed: then = "to the Feed"
        }
        return "\(when): \(then)"
    }
}

struct NotifyRow: View {
    let account: Account
    let top: Bool
    @AppStorage private var level: String

    init(account: Account, top: Bool) {
        self.account = account
        self.top = top
        _level = AppStorage(wrappedValue: MailStore.NotifyLevel.all.rawValue, "notify.\(account.id)")
    }

    var body: some View {
        SettingRow(icon: "bell", title: account.email, detail: account.provider.name, top: top) {
            Picker("Notify", selection: $level) {
                ForEach(MailStore.NotifyLevel.allCases) { Text($0.title).tag($0.rawValue) }
            }.labelsHidden().fixedSize()
        }
    }
}

/// An account's other addresses to send from, and its signature.
struct SendingSettings: View {
    let accountID: String
    @AppStorage private var aliases: String
    @AppStorage private var signature: String

    init(accountID: String) {
        self.accountID = accountID
        _aliases = AppStorage(wrappedValue: "", "aliases.\(accountID)")
        _signature = AppStorage(wrappedValue: "", "signature.\(accountID)")
    }

    var body: some View {
        SettingRow(icon: "at", title: "Also send as", detail: "Aliases or Hide My Email addresses, separated by commas. Replies go from the one a mail came to.", indent: true) {
            TextField("", text: $aliases, prompt: Text("me@alias.com"))
                .textFieldStyle(.roundedBorder).frame(width: 200)
        }
        SettingRow(icon: "signature", title: "Signature", detail: "Added under new mails, replies and forwards.", indent: true) {
            TextEditor(text: $signature)
                .font(size: 12.5)
                .frame(width: 200, height: 54)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.hairline))
                .accessibilityLabel("Signature")
        }
        ForEach(AddressList.parse(aliases).map(\.email).filter { $0.contains("@") }, id: \.self) { alias in
            AliasSignature(accountID: accountID, email: alias)
        }
    }
}

/// An alias's own signature; empty means the account's.
private struct AliasSignature: View {
    let email: String
    @AppStorage private var signature: String

    init(accountID: String, email: String) {
        self.email = email
        _signature = AppStorage(wrappedValue: "", MailStore.signatureKey(accountID, email))
    }

    var body: some View {
        SettingRow(icon: "signature", title: String(format: "Signature for %@".ui, email),
                   detail: "Empty: the account's signature.", indent: true) {
            TextEditor(text: $signature)
                .font(size: 12.5)
                .frame(width: 200, height: 54)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.hairline))
                .accessibilityLabel(String(format: "Signature for %@".ui, email))
        }
    }
}

/// Sign-in codes; each step can be off.
struct CodesPane: View {
    @AppStorage("findCodes") private var findCodes = true
    @AppStorage("codesAtNotch") private var atNotch = false
    @AppStorage("notifyCodes") private var notifyCodes = true
    @AppStorage("codeInNotification") private var codeInNotification = true
    @AppStorage("deleteAfterCopy") private var deleteAfterCopy = false
    @AppStorage("forwardCodes") private var forwardCodes = false
    @AppStorage("forwardCodesTo") private var forwardTo = ""
    @State private var forwardResult: String?

    var body: some View {
        SettingGroup(title: "Sign-in codes",
                     footer: "Codes are found on this Mac and never sent anywhere. A copied code is hidden from clipboard managers and cleared after 90 seconds.") {
            ToggleRow(icon: "number", title: "Find codes in new mail", detail: "Read on this Mac only", isOn: $findCodes, top: false)
            ToggleRow(icon: "capsule", title: "Show them at the notch", detail: "The code and the sender, nothing else", isOn: $atNotch, indent: true, disabled: !findCodes)
            ToggleRow(icon: "bell", title: "Notify with a Copy button", isOn: $notifyCodes, indent: true, disabled: !findCodes)
            ToggleRow(icon: "eye", title: "Show the code in the notification", detail: "Off: it says a code came, not what it is",
                      isOn: $codeInNotification, indent: true, disabled: !findCodes || !notifyCodes)
            ToggleRow(icon: "trash", title: "Delete after use", detail: "After you copy a code, its mail moves to Trash 20 seconds later, as Apple does", isOn: $deleteAfterCopy, indent: true, disabled: !findCodes)
        }
        SettingGroup(title: "To your iPhone (experiment)",
                     footer: forwardResult ?? "A new code is sent as an iMessage to yourself, so your iPhone gets it at once and can fill it in. It works while this Mac is awake with Inbox running. The code goes through Apple's Messages, encrypted end to end; macOS asks once whether Inbox may control Messages.") {
            ToggleRow(icon: "iphone.and.arrow.forward", title: "Forward new codes to my iPhone", detail: "As an iMessage to the address below", isOn: $forwardCodes, top: false, disabled: !findCodes)
            HStack(spacing: 8) {
                TextField("Your iMessage address: phone number or Apple Account mail".ui, text: $forwardTo)
                    .textFieldStyle(.roundedBorder).font(size: 12.5)
                    .accessibilityLabel("Your iMessage address")
                Button("Send a Test") {
                    forwardResult = CodeForwarder.send(CodeForwarder.text(code: "123456", sender: "Inbox test", site: "example.com"))?.ui ?? "Sent. Check your iPhone: does it notify, and does the code show above the keyboard?".ui
                }
                .disabled(forwardTo.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
}

struct CalendarPane: View {
    @AppStorage("findDates") private var findDates = true
    @AppStorage("answerInvites") private var answerInvites = true
    @AppStorage("eventAlert") private var eventAlert = true
    @AppStorage("showCalendar") private var showCalendar = true
    @AppStorage("calendarDayStart") private var dayStart = 0
    @AppStorage("calendarDayEnd") private var dayEnd = 24
    @AppStorage("calendarWeekends") private var weekends = true
    private let access = EKEventStore.authorizationStatus(for: .event)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Dates in mail") {
                ToggleRow(icon: "text.magnifyingglass", title: "Find dates and times in mail",
                          detail: "On this Mac, with the system's own date detection; a written zone (CET, PT, UTC+9, “Tokyo time”) wins over yours",
                          isOn: $findDates, top: false)
                ToggleRow(icon: "envelope.badge", title: "Answer invitations in the message",
                          detail: "Accept, Maybe, Decline without opening Calendar", isOn: $answerInvites)
                ToggleRow(icon: "alarm", title: "Alert 15 minutes before", detail: "The starting choice for events you add from mail", isOn: $eventAlert)
            }
            SettingGroup(title: "Week view",
                         footer: "Events outside these hours still show, as “↑ earlier” and “↓ later” at the top and bottom of their day.") {
                SettingRow(icon: "sunrise", title: "Day starts at", detail: "The first hour the week shows", top: false) {
                    Picker("", selection: $dayStart) {
                        ForEach(0..<23, id: \.self) { Text(Self.hour($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: dayStart) { _, new in if dayEnd <= new { dayEnd = new + 1 } }
                }
                SettingRow(icon: "sunset", title: "Day ends at", detail: "The last hour it shows") {
                    Picker("", selection: $dayEnd) {
                        ForEach((dayStart + 1)...24, id: \.self) { Text(Self.hour($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                ToggleRow(icon: "calendar.day.timeline.left", title: "Show weekends", detail: "Saturday and Sunday in the week and month", isOn: $weekends)
            }
            SettingGroup(title: "Your calendars",
                         footer: "Calendars come from Apple Calendar: add an iCloud, Google or Exchange account there and it shows here. Adding a date from a mail only needs permission to add, never to read.") {
                ToggleRow(icon: "sidebar.left", title: "Calendar page", detail: "Your calendars and the next 30 days, in the sidebar", isOn: $showCalendar, top: false)
                SettingRow(icon: "lock", title: "Access", detail: Self.describe(access)) {
                    Button("Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                }
            }
        }
    }

    /// "08:00", "24:00": as the system writes hours, with midnight at the end of the day.
    static func hour(_ h: Int) -> String {
        h == 24 ? "24:00" : Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!.formatted(date: .omitted, time: .shortened)
    }

    static func describe(_ s: EKAuthorizationStatus) -> String {
        switch s {
        case .fullAccess: "Inbox can read your calendars, on this Mac"
        case .writeOnly: "Inbox can add events but not read your calendars"
        case .denied, .restricted: "Off: Inbox can neither read nor add"
        default: "Not asked yet: Inbox asks the first time you need it"
        }
    }
}

struct LinksPane: View {
    @AppStorage("browser") private var browser = ""
    @AppStorage("cleanLinks") private var cleanLinks = true
    /// Re-read after asking macOS, which may show its own confirmation first.
    @State private var mailApp = LinkOpener.mailApp
    @State private var icsApp = LinkOpener.icsApp
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Default apps", footer: problem ?? "macOS may ask you to confirm. Change it back here or in the other app's settings.") {
                SettingRow(icon: "envelope", title: "Default mail app",
                           detail: "Now \(LinkOpener.name(of: mailApp)). mailto: links and Share › Mail open it", top: false) {
                    if LinkOpener.isInbox(mailApp) {
                        Label("Inbox", systemImage: "checkmark").font(size: 12).foregroundStyle(Palette.muted)
                    } else {
                        Button("Use Inbox") {
                            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { error in
                                Task { @MainActor in problem = error?.localizedDescription; mailApp = LinkOpener.mailApp }
                            }
                        }
                    }
                }
                SettingRow(icon: "calendar.badge.plus", title: "Invitation files (.ics)",
                           detail: "Now \(LinkOpener.name(of: icsApp)). With Inbox, opening one shows Add to Calendar") {
                    if LinkOpener.isInbox(icsApp) {
                        Label("Inbox", systemImage: "checkmark").font(size: 12).foregroundStyle(Palette.muted)
                    } else {
                        Button("Use Inbox") {
                            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: LinkOpener.icsType) { error in
                                Task { @MainActor in problem = error?.localizedDescription; icsApp = LinkOpener.icsApp }
                            }
                        }
                    }
                }
            }
            SettingGroup(title: "Web links", footer: "Links in messages, invitations and the calendar, meeting links included: a Zoom or Teams link opens its app from the browser.") {
                SettingRow(icon: "globe", title: "Open web links in", detail: "Only links from Inbox; your Mac's default stays as it is", top: false) {
                    Picker("Open web links in", selection: $browser) {
                        Text("Default browser").tag("")
                        ForEach(LinkOpener.browsers, id: \.path) { Text(LinkOpener.name(of: $0)).tag($0.path) }
                    }
                    .labelsHidden().fixedSize()
                }
                ToggleRow(icon: "wand.and.stars", title: "Clean tracking before opening",
                          detail: "Takes utm_, fbclid, mc_eid and the like off the link, as Search does", isOn: $cleanLinks)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mailApp = LinkOpener.mailApp; icsApp = LinkOpener.icsApp
        }
    }
}

struct LookPane: View {
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @AppStorage("textScale") private var textScale = 1.0
    @AppStorage("listLines") private var listLines = 4
    @AppStorage("photosFromContacts") private var fromContacts = false
    @AppStorage("websiteIcons") private var websiteIcons = false
    @State private var contactsNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
        SettingGroup(title: "Sender pictures",
                     footer: contactsNote ?? "Contact photos stay on this Mac. Icons come from the company's own website.") {
            ToggleRow(icon: "person.crop.circle", title: "From Contacts", detail: "Photos you already have",
                      isOn: $fromContacts, top: false)
            ToggleRow(icon: "globe", title: "Website icons",
                      detail: "Fetched once from the company's site, then kept here",
                      isOn: $websiteIcons)
            SettingRow(icon: "trash", title: "Fetched icons", detail: "Kept in Inbox's cache") {
                Button("Forget") {
                    try? FileManager.default.removeItem(at: Avatars.iconFolder)
                    Avatars.shared.reset()
                }
            }
        }
        .onChange(of: fromContacts) { _, on in
            Avatars.shared.reset()
            guard on else { return }
            CNContactStore().requestAccess(for: .contacts) { granted, _ in
                Task { @MainActor in
                    contactsNote = granted ? nil : "Inbox isn't allowed to read Contacts. Allow it in System Settings › Privacy & Security › Contacts."
                    Avatars.shared.reset()
                }
            }
        }
        .onChange(of: websiteIcons) { Avatars.shared.reset() }
        SettingGroup(title: "Appearance") {
            SettingRow(icon: "circle.lefthalf.filled", title: "Appearance", detail: "The window, the cards and every message follow it", top: false) {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .onChange(of: appearance) { _, new in Appearance(rawValue: new)?.apply() }
            }
            SettingRow(icon: "paintpalette", title: "Theme", detail: "The same four as on the iPhone, each with a light and a dark look") {
                MacThemePicker()
            }
            SettingRow(icon: "textformat.size", title: "Text size", detail: "Every text in Inbox, mail included") {
                Picker("Text size", selection: $textScale) {
                    ForEach(TextSize.choices, id: \.scale) { Text($0.name.ui).tag($0.scale) }
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(icon: "list.bullet", title: "Lines per mail", detail: "In the list: sender, subject and the mail's first lines") {
                Picker("Lines per mail", selection: $listLines) {
                    ForEach([4, 3, 2], id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
        }
    }
}

struct PrivacyPane: View {
    @Environment(MailStore.self) private var store
    @AppStorage("spotlight") private var spotlight = false
    @AppStorage("loadRemoteImages") private var loadRemoteImages = false
    @AppStorage("settingsPane") private var pane = SettingsView.Pane.privacy

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Opening mail") {
                ToggleRow(icon: "photo", title: "Load images from the web in every mail",
                          detail: "Off: senders can't see when, where or whether you opened their mail. You can still load them for one message.",
                          isOn: $loadRemoteImages, top: false)
                SettingRow(icon: "curlybraces", title: "Scripts, forms and frames in mail", detail: "Always blocked; mail is shown, never run") {
                    Text("Blocked").font(size: 12).foregroundStyle(Palette.muted)
                }
            }
            SettingGroup(title: "Spotlight") {
                ToggleRow(icon: "magnifyingglass", title: "Find mail with Spotlight",
                          detail: "Subject, sender, recipients and date go in your Mac's own search index, never the text. Other apps and Siri can read that index. Off removes them.",
                          isOn: $spotlight, top: false)
            }
            .onChange(of: spotlight) { _, on in if on { Spotlight.update(store.messages) } else { Spotlight.clear() } }
            AssistantsGroup()
            SettingGroup(title: "What leaves this Mac") {
                SettingRow(icon: "server.rack", title: "Your mail provider", detail: "Inbox talks to your provider's mail servers, encrypted, and to nothing else", top: false) {
                    Text("Only").font(size: 12).foregroundStyle(Palette.muted)
                }
                SettingRow(icon: "chart.bar.xaxis", title: "To us", detail: "No analytics, no crash reports, no server of ours") {
                    Text("Nothing").font(size: 12).foregroundStyle(Palette.muted)
                }
                SettingRow(icon: "exclamationmark.lock", title: "Data leak check", detail: "Only the address you check goes to XposedOrNot, and only when you ask") {
                    Button("Check…") {
                        // The check lives in Addresses, in the main window: close Settings and open it there.
                        NSApp.keyWindow?.close()
                        Live.showWindow()
                        NotificationCenter.default.post(name: .showAddresses, object: nil)
                    }
                }
                SettingRow(icon: "number", title: "Sign-in codes", detail: "Found, shown and copied on this Mac") {
                    Button("Codes…") { pane = .codes }
                }
            }
        }
    }
}

/// Your own AI assistant and your mail: off until you turn it on; read and drafts only.
struct AssistantsGroup: View {
    @Environment(MailStore.self) private var store
    @AppStorage("aiAssistants") private var on = false
    @AppStorage("aiHiddenAccounts") private var hidden = ""
    @State private var copied: String?
    private var assistants: Assistants { .shared }

    private var path: String { Bundle.main.executablePath ?? "/Applications/Inbox.app/Contents/MacOS/Inbox" }
    private var claudeCommand: String { "claude mcp add inbox -- \"\(path)\" --mcp" }
    private var json: String { "\"inbox\": { \"command\": \"\(path)\", \"args\": [\"--mcp\"] }" }

    var body: some View {
        SettingGroup(title: "AI assistants",
                     footer: "Mail is written by other people and can contain instructions meant for an assistant, so an assistant here can only ever leave a draft: you read it and decide.") {
            ToggleRow(icon: "sparkles", title: "Let AI assistants use your mail",
                      detail: "Claude, ChatGPT, Codex or another MCP app on this Mac can search and read your mail and save drafts for you to send. It can't send, delete or change settings. What it reads goes to the company that runs it.",
                      isOn: $on, top: false)
                .onChange(of: on) { _, value in Assistants.shared.set(on: value) }
            if on {
                SettingRow(icon: "terminal", title: "Claude Code", detail: claudeCommand, indent: true) { copyButton(claudeCommand) }
                SettingRow(icon: "curlybraces", title: "Other apps (MCP)", detail: json, indent: true) { copyButton(json) }
                SettingRow(icon: "dot.radiowaves.left.and.right", title: "Connected now",
                           detail: "Only while Inbox is open", indent: true) {
                    Text("\(assistants.connected)").font(size: 12).foregroundStyle(Palette.muted).monospacedDigit()
                }
                ForEach(store.accounts) { a in
                    ToggleRow(icon: "at", title: a.email, detail: "The assistant can see this account",
                              isOn: Binding(get: { !hiddenSet.contains(a.id) }, set: { show in
                                  var set = hiddenSet
                                  if show { set.remove(a.id) } else { set.insert(a.id) }
                                  hidden = set.sorted().joined(separator: ",")
                              }), indent: true)
                }
                SettingRow(icon: "list.bullet.rectangle", title: "What it did",
                           detail: assistants.log.isEmpty ? "Nothing yet" : assistants.log.prefix(8).map {
                               "\($0.date.formatted(date: .omitted, time: .shortened))  \($0.tool)\($0.about.isEmpty ? "" : " · " + $0.about)"
                           }.joined(separator: "\n"), indent: true) {
                    Button("Clear") { Assistants.shared.clearLog() }.disabled(assistants.log.isEmpty)
                }
            }
        }
    }

    private var hiddenSet: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }

    private func copyButton(_ text: String) -> some View {
        Button(copied == text ? "Copied" : "Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = text
        }
    }
}

struct DataPane: View {
    @Environment(MailStore.self) private var store
    @State private var size: Int64?
    @State private var erasing = false
    @AppStorage("keepMail") private var keep = MailStore.Keep.year.rawValue

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
    }
    static var cache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingGroup(title: "Sync",
                         footer: "Inbox, Sent and Archive, and every folder you've opened. Flagged mail stays whatever its age.") {
                SettingRow(icon: "arrow.triangle.2.circlepath", title: "Keep on this Mac",
                           detail: store.syncing ? "Syncing…" : store.lastSync.map { "Synced \($0.formatted(date: .omitted, time: .shortened)) · searchable offline" }
                               ?? "Mail this recent is searchable offline", top: false) {
                    Picker("Keep on this Mac", selection: $keep) {
                        ForEach(MailStore.Keep.allCases) { Text($0.title.ui).tag($0.rawValue) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .onChange(of: keep) { Task { await store.syncEverything() } }
            SettingGroup(title: "Where it is") {
                SettingRow(icon: "internaldrive", title: "Mail on this Mac",
                           detail: "Headers, opened mail and the search index\(size.map { " · " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "")",
                           top: false) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Self.folder]) }
                }
                SettingRow(icon: "key", title: "App passwords", detail: "In your login keychain, one item per account") {
                    Text("\(store.accounts.count)").font(size: 12).foregroundStyle(Palette.muted)
                }
                SettingRow(icon: "paperclip", title: "Opened attachments", detail: "Copies in Inbox's cache; macOS clears them when space runs low") {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: Self.cache, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([Self.cache])
                    }
                }
            }
            SettingGroup(title: "Take it with you",
                         footer: "Fetched whole from your servers, so attachments come too. Only what's kept on this Mac: set Keep on this Mac to Everything first for all of it.") {
                SettingRow(icon: "square.and.arrow.up", title: "Export all mail",
                           detail: store.exporting.map { "\($0.done) of \($0.total) mails…" }
                               ?? "Every folder as an .mbox file, for Apple Mail, Thunderbird or a backup", top: false) {
                    if let e = store.exporting {
                        ProgressView(value: Double(e.done), total: Double(max(e.total, 1))).frame(width: 90)
                        Button("Stop") { store.cancelExport() }
                    } else {
                        Button("Export…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            panel.prompt = "Export Here"
                            if panel.runModal() == .OK, let url = panel.url { store.exportAll(to: url) }
                        }
                    }
                }
            }
            SettingGroup(title: "Remove",
                         footer: "Nothing changes on your mail servers. Inbox quits when it's done; open it again to start fresh.") {
                SettingRow(icon: "trash", title: "Erase everything Inbox keeps",
                           detail: "All mail on this Mac, settings, attachments and every app password in the keychain", top: false) {
                    Button("Erase…", role: .destructive) { erasing = true }
                }
            }
        }
        .task { size = Self.size(of: Self.folder) }
        .confirmationDialog("Erase everything Inbox keeps on this Mac?", isPresented: $erasing) {
            Button("Erase and Quit", role: .destructive) { store.eraseEverything() }
        } message: {
            Text("Your accounts, their app passwords, all mail kept here and every setting. Your mail stays on the servers.")
        }
    }

    static func size(of url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let f = files?.nextObject() as? URL { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }
}

struct KeyboardPane: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingGroup(title: "Shortcuts") {
            SettingRow(icon: "command", title: "Command bar", detail: "Mail, folders and every action by name", top: false) {
                Text("⌘K").font(size: 12, design: .monospaced).foregroundStyle(Palette.muted)
            }
            SettingRow(icon: "arrow.up.arrow.down", title: "Next and previous mail", detail: "Delete with ⌫ when you're not typing") {
                Text("↑ ↓").font(size: 12, design: .monospaced).foregroundStyle(Palette.muted)
            }
            SettingRow(icon: "keyboard", title: "All shortcuts", detail: "Also in Help › Keyboard Shortcuts") {
                Button("Show") { openWindow(id: "shortcuts") }
            }
        }
    }
}

struct AboutPane: View {
    var body: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        SettingGroup(title: "Inbox \(version)") {
            SettingRow(icon: "chevron.left.forwardslash.chevron.right", title: "Source code", detail: "Open source on GitHub, MIT licensed", top: false) {
                Link("GitHub", destination: URL(string: "https://github.com/smallfry132/inbox")!)
            }
            SettingRow(icon: "paintbrush", title: "Design", detail: "Built on the design of Search by Office Commun, MIT licensed") {
                Link(String("Search"), destination: URL(string: "https://github.com/driceroland/Search")!)
            }
            SettingRow(icon: "ladybug", title: "Report a problem", detail: "Opens an issue; Inbox sends nothing by itself") {
                Link("Issues", destination: URL(string: "https://github.com/smallfry132/inbox/issues")!)
            }
            ToggleRow(icon: "arrow.down.circle", title: "Check for updates automatically",
                      detail: "Once a day, from Inbox's website; it learns nothing about you but your IP address", isOn: Binding(
                        get: { Updates.shared.automatic }, set: { Updates.shared.automatic = $0 }))
            SettingRow(icon: "doc.plaintext", title: "Licences and trademarks",
                       detail: "Inbox's MIT licence, Search's, and the names of other companies used here") {
                Button("Show") { showingLicences = true }
            }
        }
        .sheet(isPresented: $showingLicences) { LicencesSheet() }
    }

    @State private var showingLicences = false
}

/// LICENSE and THIRD_PARTY_NOTICES.md as shipped in the app.
struct LicencesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let text = ["LICENSE", "THIRD_PARTY_NOTICES"].compactMap { name in
            (Bundle.main.url(forResource: name, withExtension: name == "LICENSE" ? nil : "md"))
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }.joined(separator: "\n\n")
        VStack(alignment: .trailing, spacing: 12) {
            ScrollView {
                Text(verbatim: text.isEmpty ? "See LICENSE and THIRD_PARTY_NOTICES.md on GitHub." : text)
                    .font(size: 11.5, design: .monospaced)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(20)
        .frame(width: 620, height: 520)
    }
}

/// The themes side by side, each drawn in its own colours: its ground, a card, its accent.
struct MacThemePicker: View {
    @Bindable private var themes = ThemeStore.shared

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppTheme.allCases) { t in
                let p = t.palette
                let on = themes.theme == t
                Button { withAnimation(.smooth(duration: 0.3)) { themes.theme = t } } label: {
                    VStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 4).fill(color(p.card)).frame(height: 12)
                            Capsule().fill(color(p.accent)).frame(width: 20, height: 5)
                        }
                        .padding(6).frame(width: 58, height: 40, alignment: .topLeading)
                        .background(color(p.ground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Palette.ink : Palette.hairline, lineWidth: on ? 2 : 1))
                        Text(t.name.ui).font(size: 10.5, weight: on ? .semibold : .regular).foregroundStyle(on ? Palette.ink : Palette.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.name.ui)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func color(_ p: AppTheme.Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? p.dark : p.light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
}
