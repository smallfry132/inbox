import SwiftUI
import InboxCore

/// Writing a mail: new, a reply, a forward, or one taken back with Undo.
struct ComposeView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let request: ComposeRequest

    @State private var accountID = ""
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var showCopies = false
    @State private var subject = ""
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focus: Field?

    enum Field { case to, subject, body }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if store.accounts.count > 1 {
                    row("From") {
                        Picker("From", selection: $accountID) {
                            ForEach(store.accounts) { Text($0.email).tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                    }
                }
                row("To") {
                    TextField("Name <address>, …", text: $to).focused($focus, equals: .to)
                    Button(showCopies ? "Hide Cc, Bcc" : "Cc, Bcc") { showCopies.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                }
                if showCopies {
                    row("Cc") { TextField("", text: $cc) }
                    row("Bcc") { TextField("Not shown to the others", text: $bcc) }
                }
                row("Subject") { TextField("", text: $subject).focused($focus, equals: .subject) }
            }
            .padding(.horizontal, 20)

            TextEditor(text: $text)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .focused($focus, equals: .body)

            Divider().overlay(Palette.hairline)
            HStack(spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12)).foregroundStyle(Palette.unsafe).lineLimit(2)
                } else {
                    Text(store.undoSeconds > 0 ? "Waits \(Int(store.undoSeconds)) s in the Outbox, so you can undo."
                                               : "Goes at once.")
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send") { send() }.keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
        }
        .textFieldStyle(.plain)
        .frame(width: 660, height: 540)
        .background(Palette.ground)
        .onAppear(perform: fill)
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label).font(.system(size: 12)).foregroundStyle(Palette.muted).frame(width: 56, alignment: .leading)
                content()
            }
            .font(.system(size: 13))
            .frame(minHeight: 40)
            Divider().overlay(Palette.hairline)
        }
    }

    private func fill() {
        let m = request.message
        accountID = request.account
        to = m.to.map(Self.typed).joined(separator: ", ")
        cc = m.cc.map(Self.typed).joined(separator: ", ")
        bcc = m.bcc.map(Self.typed).joined(separator: ", ")
        showCopies = !m.cc.isEmpty || !m.bcc.isEmpty
        subject = m.subject
        text = m.body
        // A reply starts at the top of the text; a new mail or a forward at To.
        focus = m.to.isEmpty ? .to : .body
    }

    static func typed(_ a: Address) -> String { a.name.isEmpty ? a.email : "\(a.name) <\(a.email)>" }

    private func send() {
        guard let account = store.account(accountID) else { error = "Choose an account to send from."; return }
        var message = request.message
        message.from = store.me(account)
        message.to = AddressList.parse(to)
        message.cc = AddressList.parse(cc)
        message.bcc = AddressList.parse(bcc)
        message.subject = subject
        message.body = text
        do {
            try store.queue(message, account: account)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
