import SwiftUI
import InboxCore

/// Your accounts on this iPhone: add, remove.
struct AccountsView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false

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
            }
            .navigationTitle("Settings".ui)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done".ui) { dismiss() } } }
            .sheet(isPresented: $adding) { AddAccountView() }
        }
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
