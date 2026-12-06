import SwiftUI
import InboxCore

/// Writing: a new mail, a reply (quote below), a forward, or one taken back with Undo.
struct ComposeView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let start: PhoneStore.Compose

    @State private var account = ""
    @State private var to = ""
    @State private var cc = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var showCc = false
    /// A reply's cursor at the very start, above the quote.
    @State private var selection: TextSelection?
    @State private var error: String?
    @State private var choosingTime = false
    @State private var later = Date().addingTimeInterval(3600)
    @FocusState private var field: Field?
    enum Field { case to, cc, subject, body }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.accounts.count > 1 {
                        Picker("From".ui, selection: $account) {
                            ForEach(store.accounts) { Text($0.email).tag($0.id) }
                        }
                    }
                    row("To".ui, $to, .to)
                    if showCc || !cc.isEmpty { row("Cc".ui, $cc, .cc) }
                    TextField("Subject".ui, text: $subject).focused($field, equals: .subject)
                }
                Section {
                    TextEditor(text: $text, selection: $selection)
                        .focused($field, equals: .body)
                        .frame(minHeight: 280)
                        .font(.system(size: 16))
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(subject.isEmpty ? "New Message".ui : subject)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    // Tap sends; hold for Send Later.
                    Menu {
                        ForEach(SendLater.choices(), id: \.title) { c in
                            Button(c.title.ui) { send(at: c.date) }
                        }
                        Button("Choose a Time…".ui, systemImage: "calendar") { choosingTime = true }
                    } label: {
                        Label("Send".ui, systemImage: "arrow.up")
                    } primaryAction: { send() }
                    .disabled(to.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: fill)
            .sheet(isPresented: $choosingTime) {
                NavigationStack {
                    Form {
                        DatePicker("Send at".ui, selection: $later, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                        Section {} footer: {
                            Text("There's no Inbox server, so this iPhone sends it: on time when iOS lets Inbox run, otherwise you get a reminder to open Inbox.".ui)
                        }
                    }
                    .navigationTitle("Send Later".ui)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { choosingTime = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Schedule".ui) { choosingTime = false; send(at: later) } }
                    }
                }
                .presentationDetents([.large])
            }
        }
    }

    private func row(_ label: String, _ value: Binding<String>, _ which: Field) -> some View {
        HStack {
            Text(label).foregroundStyle(Ink.muted)
            TextField("", text: value)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($field, equals: which)
            if which == .to, !showCc, cc.isEmpty {
                Button("Cc") { showCc = true; field = .cc }.font(.footnote).buttonStyle(.borderless)
            }
        }
    }

    private func fill() {
        let m = start.message
        account = start.account
        to = m.to.map(Self.typed).joined(separator: ", ")
        cc = m.cc.map(Self.typed).joined(separator: ", ")
        subject = m.subject
        text = m.body
        selection = TextSelection(insertionPoint: text.startIndex)
        // A reply starts in the text, above the quote; a new mail at To.
        field = m.to.isEmpty ? .to : .body
    }

    static func typed(_ a: Address) -> String { a.name.isEmpty ? a.email : "\(a.name) <\(a.email)>" }

    private func send(at date: Date? = nil) {
        guard let from = store.account(account) else { return }
        var message = start.message
        message.from = store.me(from)
        message.to = AddressList.parse(to)
        message.cc = AddressList.parse(cc)
        message.subject = subject
        message.body = text
        do {
            try store.queue(message, account: from.id, at: date)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// "Sending to Mara… Undo": the few seconds a sent mail waits.
struct UndoToast: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let item = store.outbox.last(where: { $0.attempts == 0 && !$0.failed && $0.sendAfter > context.date
                && $0.sendAfter.timeIntervalSince(context.date) <= PhoneStore.undoSeconds + 1 }) {
                HStack(spacing: 12) {
                    Text(String(format: "Sending to %@".ui, item.message.to.first?.display ?? ""))
                        .font(.system(size: 15, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Undo".ui) { store.undo(item.id) }
                        .font(.system(size: 15, weight: .semibold))
                }
                .padding(.horizontal, 18).frame(height: 50)
                .glassEffect(.regular, in: Capsule())
                .padding(.horizontal, 16).padding(.bottom, 70)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
            }
        }
    }
}
