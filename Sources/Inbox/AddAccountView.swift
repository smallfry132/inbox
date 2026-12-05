import SwiftUI
import InboxCore

/// One field for the address; the provider and where to make an app
/// password follow from it. Own domains and self-hosted servers get the
/// server settings open, prefilled with a guess.
struct AddAccountView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    @State private var showServer = false
    @State private var host = ""
    @State private var port = "993"
    @State private var security = ConnectionSecurity.tls
    @State private var username = ""
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    /// Once the person types a server, a new guess from the address no longer overwrites it.
    @State private var hostEdited = false

    private var provider: Provider? { Provider.detect(email) }
    private var isCustom: Bool { provider?.id == "custom" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add your mail").font(.system(size: 20, weight: .semibold))
                Text("Inbox signs in with an app password, never your real one.")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
            }

            field {
                TextField("you@example.com", text: $email).accessibilityLabel("Email address")
                    .textContentType(.emailAddress)
                if let provider {
                    Text(isCustom ? "Your own server" : "\(provider.name) · IMAP")
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                }
            }
            .onChange(of: email) { applyGuess() }

            if let provider {
                VStack(alignment: .leading, spacing: 6) {
                    field { SecureField(isCustom ? "Password or app password" : "App password", text: $password) }
                    if let url = provider.appPasswordURL {
                        Link(destination: url) {
                            Label("Make an app password at \(provider.name)", systemImage: "arrow.up.right.square")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(Palette.ink)
                        .help(url.absoluteString)
                        .accessibilityHint("Opens \(url.host() ?? "") in your browser")
                    }
                    Text(isCustom ? "Use an app password if your server offers them." : provider.appPasswordHelp)
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                DisclosureGroup(isExpanded: $showServer) {
                    serverSettings.padding(.top, 10)
                } label: {
                    Text("Server settings").font(.system(size: 12.5, weight: .medium))
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text("Stored in your Mac's keychain. Mail goes straight to your server.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(working ? "Signing in…" : "Continue") { Task { await connect() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(provider == nil || password.isEmpty || host.isEmpty || Int(port) == nil || working)
            }
        }
        .padding(28)
        .frame(width: 540)
        .background(Palette.ground)
    }

    private var serverSettings: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label("IMAP server")
                field {
                    TextField("imap.example.com", text: $host).accessibilityLabel("IMAP server")
                        .onChange(of: host) { _, new in if new != provider?.imapHost { hostEdited = true } }
                }
            }
            GridRow {
                label("Security")
                HStack(spacing: 12) {
                    Picker("Security", selection: $security) {
                        Text("SSL/TLS").tag(ConnectionSecurity.tls)
                        Text("STARTTLS").tag(ConnectionSecurity.starttls)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                    .onChange(of: security) { old, new in
                        // Follow the usual port unless someone typed their own.
                        if port == String(old.defaultPort) { port = String(new.defaultPort) }
                    }
                    label("Port")
                    field { TextField("993", text: $port).accessibilityLabel("IMAP port") }.frame(width: 80)
                }
            }
            GridRow {
                label("SMTP server")
                HStack(spacing: 12) {
                    field { TextField("smtp.example.com", text: $smtpHost).accessibilityLabel("SMTP server") }
                    label("Port")
                    field { TextField("465", text: $smtpPort).accessibilityLabel("SMTP port") }.frame(width: 80)
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text("465 is encrypted from the start; 587 upgrades with STARTTLS.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            GridRow {
                label("User name")
                field { TextField(email.isEmpty ? "Same as the address" : email, text: $username).accessibilityLabel("User name") }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.ui).font(.system(size: 12)).foregroundStyle(Palette.muted)
    }

    private func field<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack { content() }
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 14)
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.faint))
    }

    private func applyGuess() {
        guard let provider else { return }
        if !hostEdited {
            host = provider.imapHost
            smtpHost = provider.smtpHost
            smtpPort = String(provider.smtpPort)
        }
        if isCustom { showServer = true }
    }

    private func connect() async {
        guard let provider, let portNumber = Int(port), (1...65535).contains(portNumber),
              let smtpPortNumber = Int(smtpPort), (1...65535).contains(smtpPortNumber) else {
            error = "The port is a number between 1 and 65535."
            return
        }
        working = true
        error = nil
        defer { working = false }
        let account = Account(email: email, provider: provider, username: username,
                              imapHost: host.trimmingCharacters(in: .whitespaces), imapPort: portNumber, security: security,
                              smtpHost: smtpHost.trimmingCharacters(in: .whitespaces), smtpPort: smtpPortNumber)
        do {
            // App passwords are often shown in groups of four ("abcd efgh …").
            let pass = isCustom ? password : password.replacingOccurrences(of: " ", with: "")
            try await store.addAccount(account, password: pass)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            showServer = true
        }
    }
}
