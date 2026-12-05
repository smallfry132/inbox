import SwiftUI
import InboxCore

/// Writing a mail: new, a reply, a forward, or one taken back with Undo.
struct ComposeView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let request: ComposeRequest

    @State private var followUp = 0
    @State private var choosing = false
    @State private var later = Date().addingTimeInterval(3600)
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
                Menu {
                    Picker("Remind me if no reply", selection: $followUp) {
                        Text("Don't remind me").tag(0)
                        Text("Remind me in 1 day if no reply").tag(1)
                        Text("Remind me in 3 days if no reply").tag(3)
                        Text("Remind me in a week if no reply").tag(7)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: followUp > 0 ? "bell.badge" : "bell")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(followUp > 0 ? "Reminds you in \(followUp) day\(followUp == 1 ? "" : "s") if nobody answers" : "Remind me if no reply")
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Menu {
                    ForEach(Self.laterChoices(), id: \.title) { c in Button(c.title) { send(at: c.date) } }
                    Divider()
                    Button("Choose a Time…") { choosing = true }
                } label: { Text("Send Later") }
                .fixedSize()
                .popover(isPresented: $choosing) {
                    VStack(alignment: .trailing, spacing: 10) {
                        DatePicker("Send at", selection: $later, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical).labelsHidden()
                        Button("Schedule") { choosing = false; send(at: later) }.keyboardShortcut(.defaultAction)
                    }
                    .padding(14)
                }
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

    /// Tomorrow morning and the like, from now.
    static func laterChoices(now: Date = Date()) -> [(title: String, date: Date)] {
        let cal = Calendar.current
        func at(_ h: Int, daysFrom d: Int) -> Date { cal.date(bySettingHour: h, minute: 0, second: 0, of: cal.date(byAdding: .day, value: d, to: now)!)! }
        var out: [(String, Date)] = [("In an hour", now.addingTimeInterval(3600))]
        if cal.component(.hour, from: now) < 17 { out.append(("This evening, 18:00", at(18, daysFrom: 0))) }
        out.append(("Tomorrow morning, 8:00", at(8, daysFrom: 1)))
        let monday = cal.nextDate(after: now, matching: DateComponents(hour: 8, minute: 0, weekday: 2), matchingPolicy: .nextTime)!
        out.append(("Monday morning, 8:00", monday))
        return out.map { (title: $0.0, date: $0.1) }
    }

    private func send(at date: Date? = nil) {
        guard let account = store.account(accountID) else { error = "Choose an account to send from."; return }
        var message = request.message
        message.from = store.me(account)
        message.to = AddressList.parse(to)
        message.cc = AddressList.parse(cc)
        message.bcc = AddressList.parse(bcc)
        message.subject = subject
        message.body = text
        do {
            try store.queue(message, account: account, at: date, followUp: followUp)
            if let date { store.notice = "Scheduled for \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())). Inbox needs to be open then." }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
