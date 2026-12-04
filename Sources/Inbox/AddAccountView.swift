import SwiftUI
import InboxCore

/// One field for the address; the provider and where to make an app
/// password follow from it.
struct AddAccountView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    private var provider: Provider? { Provider.detect(email) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add your mail").font(.system(size: 20, weight: .semibold))
                Text("Inbox signs in with an app password, never your real one.")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
            }

            field {
                TextField("you@example.com", text: $email)
                    .textContentType(.emailAddress)
                if let provider {
                    Text("\(provider.name) · IMAP").font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                }
            }

            if let provider {
                VStack(alignment: .leading, spacing: 6) {
                    field { SecureField("App password", text: $password) }
                    Text("Make one at \(provider.appPasswordHelp).")
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text("Stored in your Mac's keychain. Mail goes straight to your provider.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(working ? "Signing in…" : "Continue") { Task { await connect() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(provider == nil || password.isEmpty || working)
            }
        }
        .padding(28)
        .frame(width: 520)
        .background(Palette.ground)
    }

    private func field<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack { content() }
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 14)
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.faint))
    }

    private func connect() async {
        working = true
        error = nil
        defer { working = false }
        do {
            // App passwords are often shown in groups of four ("abcd efgh …").
            try await store.addAccount(email: email, password: password.replacingOccurrences(of: " ", with: ""))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
