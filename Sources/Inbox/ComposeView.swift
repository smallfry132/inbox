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
    @State private var sender = Sender(account: "", email: "")
    @State private var attachments: [URL] = []
    @State private var importing = false
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var subject = ""
    @State private var text = ""
    /// The text formatted, as HTML; nil while it's plain.
    @State private var html: String?
    @State private var editor = RichEditor(normal: 14 * (UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1))
    /// "Aa": the formatting bar shown or folded away.
    @AppStorage("composeFormatBar") private var showFormat = true
    /// Puts the cursor in the text (a reply, a template); the text view isn't a SwiftUI focus field.
    @State private var focusBody = false
    @State private var error: String?
    /// The ";;word" being typed, for the snippet strip.
    @State private var typing: (word: String, start: Int, length: Int)?
    @State private var savingTemplate = false
    @State private var templateName = ""
    @FocusState private var focus: Field?
    /// Everyone in your mail, best first, for the address suggestions.
    @State private var people: [Address] = []
    @State private var confirmNoReply = false
    /// Sending with an empty subject asks once; `sendingAt` is the Send Later time it was asked for.
    @State private var confirmNoSubject = false
    @State private var noSubjectOK = false
    @State private var sendingAt: Date?
    /// Bcc stays folded until asked for (or already filled, as in a draft).
    @State private var showBcc = false
    /// So does Cc: both are buttons at the end of the To row until asked for.
    @State private var showCc = false
    /// A forward's attachments being fetched; Send waits for them.
    @State private var addingForwarded = false
    /// Closed (sent or cancelled): files that arrive after are deleted, not left behind.
    @State private var closed = false
    /// The mail as the window opened: only a change from it makes a draft.
    @State private var start: OutgoingMessage?

    private var draftID: String { request.message.messageID }
    private var isDraft: Bool { store.drafts.contains { $0.id == draftID } }
    /// Everything that's typed, to save a second after it last changed.
    private var typed: String { [sender.email, to, cc, bcc, subject, text, html ?? "", attachments.map(\.path).joined()].joined(separator: "\u{1}") }

    enum Field { case to, cc, bcc, subject, body }

    /// The address field being typed in, if any.
    private var addressField: Binding<String>? {
        switch focus {
        case .to: $to
        case .cc: $cc
        case .bcc: $bcc
        default: nil
        }
    }

    /// People matching what's typed in the focused address field.
    private var suggestions: [Address] {
        guard let field = addressField?.wrappedValue else { return [] }
        let already = Set(AddressList.parse(field).map { $0.email.lowercased() })
        return Recipients.matches(Recipients.typing(field).word, in: people, excluding: already)
    }

    private func suggest(_ person: Address) {
        guard let field = addressField else { return }
        field.wrappedValue = Recipients.complete(field.wrappedValue, with: Self.typed(person))
    }

    /// Recipients that won't read a reply: no-reply and bounce addresses.
    private var noReply: [String] {
        (AddressList.parse(to) + AddressList.parse(cc) + AddressList.parse(bcc)).map(\.email).filter(Recipients.isNoReply)
    }

    /// One address to send from, and the account that sends it.
    struct Sender: Hashable { var account: String; var email: String }

    private var senders: [Sender] {
        store.accounts.flatMap { a in store.sendAs(a).map { Sender(account: a.id, email: $0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if senders.count > 1 {
                    row("From") {
                        Picker("From", selection: $sender) {
                            ForEach(senders, id: \.self) { Text($0.email).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                    }
                }
                row("To") {
                    HStack(spacing: 12) {
                        TextField("Name <address>, …", text: $to).focused($focus, equals: .to).onKeyPress(.tab, action: takeSuggestion).accessibilityLabel("To")
                        if !showCc && cc.isEmpty {
                            Button("Cc") { showCc = true; focus = .cc }
                                .buttonStyle(.plain).font(size: 12).foregroundStyle(Palette.muted)
                                .help("Add people who should get a copy".ui)
                        }
                        if !showBcc && bcc.isEmpty {
                            Button("Bcc") { showBcc = true; focus = .bcc }
                                .buttonStyle(.plain).font(size: 12).foregroundStyle(Palette.muted)
                                .help("Add people the others won't see".ui)
                        }
                    }
                }
                if showCc || !cc.isEmpty {
                    row("Cc") {
                        TextField("", text: $cc).focused($focus, equals: .cc).onKeyPress(.tab, action: takeSuggestion).accessibilityLabel("Cc")
                    }
                }
                if showBcc || !bcc.isEmpty {
                    row("Bcc") {
                        TextField("Not shown to the others", text: $bcc).focused($focus, equals: .bcc).onKeyPress(.tab, action: takeSuggestion).accessibilityLabel("Bcc")
                    }
                }
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(suggestions.enumerated()), id: \.element.email) { i, p in
                                Button { suggest(p) } label: {
                                    HStack(spacing: 6) {
                                        if !p.name.isEmpty, p.name.lowercased() != p.email.lowercased() { Text(p.name) }
                                        Text(p.email).foregroundStyle(Palette.muted)
                                        if i == 0 { Text("⇥").foregroundStyle(Palette.muted) }
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(i == 0 ? Palette.hairline : Palette.wash, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .font(size: 12)
                        .padding(.vertical, 8)
                    }
                    .accessibilityLabel("Suggested people")
                }
                row("Subject") { TextField("", text: $subject).focused($focus, equals: .subject).accessibilityLabel("Subject") }
                if !attachments.isEmpty || addingForwarded {
                    row("Files") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if addingForwarded {
                                    ProgressView().controlSize(.small)
                                    Text("Adding the attachments…").font(size: 12).foregroundStyle(Palette.muted)
                                }
                                ForEach(attachments, id: \.self) { url in
                                    HStack(spacing: 4) {
                                        Image(systemName: "paperclip").foregroundStyle(Palette.muted)
                                        Text(url.lastPathComponent).lineLimit(1)
                                        Text(Self.size(of: [url])).foregroundStyle(Palette.muted)
                                        Button { remove(url) } label: { Image(systemName: "xmark") }
                                            .buttonStyle(.plain).foregroundStyle(Palette.muted)
                                            .accessibilityLabel("Remove \(url.lastPathComponent)")
                                    }
                                    .font(size: 12)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Palette.tile, in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)

            FormatBar(editor: editor, shown: showFormat)
            if showFormat { Divider().overlay(Palette.hairline) }
            RichTextEditor(text: $text, html: $html, editor: editor, focused: focusBody,
                           onFocus: { focusBody = false }) {
                guard let first = snippetMatches.first else { return false }
                insert(first)
                return true
            }
            .onChange(of: text) { old, new in typing = SnippetTyping.token(old: old, new: new) }

            if typing != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if snippetMatches.isEmpty {
                            Text(store.snippets.isEmpty ? "No snippets yet: add them in Settings › General." : "No snippet starts with that.")
                                .foregroundStyle(Palette.muted)
                        }
                        ForEach(Array(snippetMatches.enumerated()), id: \.element.id) { i, s in
                            Button { insert(s) } label: {
                                HStack(spacing: 6) {
                                    Text(s.name)
                                    Text(";;\(s.key)").font(size: 11, design: .monospaced).foregroundStyle(Palette.muted)
                                    if i == 0 { Text("⇥").foregroundStyle(Palette.muted) }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(i == 0 ? Palette.hairline : Palette.wash, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(s.text)
                        }
                    }
                    .font(size: 12)
                    .padding(.horizontal, 20).padding(.vertical, 8)
                }
            }

            Divider().overlay(Palette.hairline)
            HStack(spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(size: 12).foregroundStyle(Palette.unsafe).lineLimit(2)
                } else if let first = noReply.first {
                    Label("\(first) doesn't take replies: nobody will read this.", systemImage: "exclamationmark.triangle")
                        .font(size: 12).foregroundStyle(Palette.unsafe).lineLimit(2)
                } else if let tooBig {
                    Label(tooBig, systemImage: "exclamationmark.triangle")
                        .font(size: 12).foregroundStyle(Palette.unsafe).lineLimit(2)
                } else if Self.bytes(of: attachments) > 20_000_000 {
                    Label("\(Self.size(of: attachments)) attached. Most servers refuse mail over 20–25 MB.", systemImage: "exclamationmark.triangle")
                        .font(size: 11.5).foregroundStyle(Palette.muted).lineLimit(2)
                } else {
                    Text(store.undoSeconds > 0 ? "Waits \(Int(store.undoSeconds)) s in the Outbox, so you can undo."
                                               : "Goes at once.")
                        .font(size: 11.5).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button { showFormat.toggle() } label: { Text(verbatim: "Aa").font(size: 13, weight: .medium) }
                    .buttonStyle(.borderless)
                    .help(showFormat ? "Hide Formatting".ui : "Show Formatting".ui)
                    .accessibilityLabel(showFormat ? "Hide Formatting".ui : "Show Formatting".ui)
                Menu {
                    ForEach(store.templates) { t in Button(t.name) { apply(t) } }
                    if !store.templates.isEmpty { Divider() }
                    Button("Save as Template…") { templateName = subject; savingTemplate = true }
                } label: { Image(systemName: "doc.text").accessibilityLabel("Templates") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Templates")
                Button { Task { await offerFreeTimes() } } label: { Image(systemName: "calendar.badge.clock").accessibilityLabel("Offer Free Times") }
                    .buttonStyle(.borderless)
                    .help("Offer Free Times: your free hours of the next working days, from your calendar")
                Button { importing = true } label: { Image(systemName: "paperclip").accessibilityLabel("Attach Files…") }
                    .buttonStyle(.borderless)
                    .help("Attach Files… (⇧⌘A)")
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Menu {
                    Picker("Remind me if no reply", selection: $followUp) {
                        Text("Don't remind me").tag(0)
                        Text("Remind me in 1 day if no reply").tag(1)
                        Text("Remind me in 3 days if no reply").tag(3)
                        Text("Remind me in a week if no reply").tag(7)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: followUp > 0 ? "bell.badge" : "bell").accessibilityLabel("Remind me if no reply")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help(followUp > 0 ? "Reminds you in \(followUp) day\(followUp == 1 ? "" : "s") if nobody answers" : "Remind me if no reply")
                if isDraft {
                    Button(role: .destructive) {
                        closed = true
                        store.discardDraft(draftID)
                        store.dropAttachments(attachments)
                        dismiss()
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete this draft".ui).accessibilityLabel("Delete Draft".ui)
                }
                // Close keeps what's written in Drafts; nothing to lose, so nothing to ask.
                Button("Close") {
                    saveDraft()
                    closed = true
                    if isDraft { store.notice = "Saved in Drafts".ui } else { store.dropAttachments(attachments) }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Menu {
                    ForEach(SendLater.choices(), id: \.title) { c in Button(c.title.ui) { attempt(at: c.date) } }
                    Divider()
                    Button("Choose a Time…") { choosing = true }
                } label: { Text("Send Later") }
                .fixedSize()
                .popover(isPresented: $choosing) {
                    VStack(alignment: .trailing, spacing: 10) {
                        DatePicker("Send at", selection: $later, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical).labelsHidden()
                        Button("Schedule") { choosing = false; attempt(at: later) }.keyboardShortcut(.defaultAction)
                    }
                    .padding(14)
                }
                Button("Send") { attempt() }
                    .disabled(addingForwarded || tooBig != nil)
                    .keyboardShortcut(.return, modifiers: .command)
                    .confirmationDialog("Send without a subject?".ui, isPresented: $confirmNoSubject) {
                        Button("Send Without Subject".ui) { noSubjectOK = true; attempt(at: sendingAt) }
                        Button("Add a Subject".ui, role: .cancel) { focus = .subject }
                    } message: {
                        Text("A subject helps the others find and sort your mail.".ui)
                    }
                    .confirmationDialog("Send to an address that doesn't take replies?", isPresented: $confirmNoReply) {
                        Button("Send Anyway") { send() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("\(noReply.joined(separator: ", ")) is an automatic sender. Mail to it usually bounces or is never read. Look in the mail for a real contact address or a link instead.")
                    }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
        }
        .textFieldStyle(.plain)
        .frame(minWidth: 660, minHeight: 540)
        .background(Palette.ground)
        .onAppear {
            fill()
            start = current()
            store.flushDrafts[request.id] = { saveDraft() }
        }
        .onDisappear { store.flushDrafts[request.id] = nil }
        .task(id: typed) {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { saveDraft() }
        }
        .onChange(of: sender) { old, new in
            if old != new, !old.account.isEmpty { swapSignature(store.signature(old.account, email: old.email), store.signature(new.account, email: new.email)) }
        }
        .alert("Save as Template", isPresented: $savingTemplate) {
            TextField("Name", text: $templateName)
            Button("Save") {
                // The text without the signature: that's added per account.
                var body = text
                let sig = store.signature(sender.account, email: sender.email)
                if !sig.isEmpty { body = body.replacingOccurrences(of: OutgoingMessage.signatureMark + sig, with: "") }
                store.saveTemplates(store.templates + [MailTemplate(name: templateName.isEmpty ? "Untitled" : templateName, subject: subject, body: body)])
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Write {name} for the first recipient's first name and {date} for the day. Other words in braces, like {project}, stay for you to fill in.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { attach(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL && !$0.hasDirectoryPath }
            attach(files)
            return !files.isEmpty
        }
    }

    /// ⇥ in an address field: the first suggestion, else on to the next field as usual.
    private func takeSuggestion() -> KeyPress.Result {
        guard let first = suggestions.first else { return .ignored }
        suggest(first)
        return .handled
    }

    private var snippetMatches: [Snippet] {
        typing.map { SnippetTyping.matches($0.word, in: store.snippets) } ?? []
    }

    /// The snippet in place of ";;word".
    private func insert(_ s: Snippet) {
        guard let t = typing, t.start + t.length <= text.count else { return }
        let from = text.index(text.startIndex, offsetBy: t.start)
        text.replaceSubrange(from..<text.index(from, offsetBy: t.length), with: s.text)
        typing = nil
    }

    /// Your free hours of the next working days, above the signature and the quoted mail.
    private func offerFreeTimes() async {
        let model = CalendarModel.shared
        if !model.allowed { await model.ask() }
        guard model.allowed else { return }
        let now = Date(), store = model.events
        let until = now.addingTimeInterval(21 * 86_400)
        let busy = (MailStore.demo ? model.events(from: now, to: until) : store.events(matching: store.predicateForEvents(withStart: now, end: until, calendars: nil)))
            .filter { !$0.isAllDay && $0.availability != .free }
            .map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
        let d = UserDefaults.standard
        let hours = FreeTimes.hours(dayStart: d.object(forKey: "calendarDayStart") as? Int ?? 0, dayEnd: d.object(forKey: "calendarDayEnd") as? Int ?? 24)
        let days = FreeTimes.find(busy: busy, now: now, hours: hours)
        guard !days.isEmpty else { return }
        let at = FreeTimes.insertionPoint(in: text)
        let before = text[..<at]
        text.insert(contentsOf: (before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + FreeTimes.text(days) + "\n", at: at)
        focusBody = true
    }

    /// A template's text above what's there (the signature, a quote); its subject if there's none yet.
    private func apply(_ t: MailTemplate) {
        let first = AddressList.parse(to).first.map { $0.name.split(separator: " ").first.map(String.init) ?? "" } ?? ""
        if subject.isEmpty { subject = MailTemplate.fill(t.subject, firstName: first, date: Date()) }
        text = MailTemplate.fill(t.body, firstName: first, date: Date()) + text
        focusBody = true
    }

    private func attach(_ urls: [URL]) {
        for url in urls {
            do { attachments.append(try store.keepForSending(url)) } catch { self.error = "Couldn't attach \(url.lastPathComponent): \(error.localizedDescription)" }
        }
    }

    private func remove(_ url: URL) {
        attachments.removeAll { $0 == url }
        store.dropAttachments([url])
    }

    static func bytes(of urls: [URL]) -> Int {
        urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Over the sending account's limit (iCloud's 20 MB…), as sent: why it can't go. Its server would refuse it
    /// only after it left the Outbox, so Send waits until it's smaller.
    private var tooBig: String? {
        guard !attachments.isEmpty, let provider = store.account(sender.account)?.provider, let limit = provider.maxMailBytes else { return nil }
        let sent = Provider.sentSize(attachments: Self.bytes(of: attachments), text: text.utf8.count + (html?.utf8.count ?? 0))
        guard sent > limit else { return nil }
        let mb = { (n: Int) in ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
        return String(format: "About %@ as sent; %@ takes at most %@. Attach less, or share big files as a link (iCloud Drive, Dropbox).".ui,
                      mb(sent), provider.name, mb(limit))
    }

    static func size(of urls: [URL]) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes(of: urls)), countStyle: .file) }

    /// From another account: its signature in place of the old one, if that's still there unchanged.
    private func swapSignature(_ old: String, _ new: String) {
        guard old != new else { return }
        if old.isEmpty { text = OutgoingMessage.signed(text, new); return }
        if let r = text.range(of: OutgoingMessage.signatureMark + old) {
            text.replaceSubrange(r, with: new.isEmpty ? "" : OutgoingMessage.signatureMark + new)
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label.ui).font(size: 12).foregroundStyle(Palette.muted).frame(width: 56, alignment: .leading)
                content()
            }
            .font(size: 13)
            .frame(minHeight: 40)
            Divider().overlay(Palette.hairline)
        }
    }

    private func fill() {
        people = store.people()
        if let original = request.forwarding {
            addingForwarded = true
            Task {
                do {
                    let files = try await store.forwardedAttachments(of: original)
                    if closed { store.dropAttachments(files) } else {
                        attachments += files
                        // Part of how the forward opened, not a change to it.
                        start?.attachments = (start?.attachments ?? []) + files
                    }
                } catch {
                    self.error = String(format: "Couldn't add the attachments: %@".ui, error.localizedDescription)
                }
                addingForwarded = false
            }
        }
        let m = request.message
        sender = Sender(account: request.account, email: m.from.email.isEmpty ? (store.account(request.account)?.email ?? "") : m.from.email)
        attachments = m.attachments ?? []
        to = m.to.map(Self.typed).joined(separator: ", ")
        cc = m.cc.map(Self.typed).joined(separator: ", ")
        bcc = m.bcc.map(Self.typed).joined(separator: ", ")
        subject = m.subject
        text = request.sign ? OutgoingMessage.signed(m.body, store.signature(request.account, email: sender.email)) : m.body
        html = m.html
        editor.load(text: text, html: html)
        // A reply starts at the top of the text; a new mail or a forward at To.
        if m.to.isEmpty { focus = .to } else { focusBody = true }
    }

    static func typed(_ a: Address) -> String {
        guard !a.name.isEmpty else { return a.email }
        // "Doe, John" quoted, so the comma isn't read as a second address.
        let name = a.name.replacingOccurrences(of: "\"", with: "")
        return name.contains(where: { ",;<>@".contains($0) }) ? "\"\(name)\" <\(a.email)>" : "\(name) <\(a.email)>"
    }

    /// Tomorrow morning and the like, from now.
    /// The mail as it stands in the window.
    private func current() -> OutgoingMessage {
        var message = request.message
        if let account = store.account(sender.account) { message.from = Address(name: store.me(account).name, email: sender.email) }
        message.attachments = attachments.isEmpty ? nil : attachments
        message.to = AddressList.parse(to)
        message.cc = AddressList.parse(cc)
        message.bcc = AddressList.parse(bcc)
        message.subject = subject
        message.body = text
        message.html = html
        return message
    }

    /// Into Drafts, once it differs from how the window opened (or is a draft already).
    private func saveDraft() {
        guard !closed, let start, !sender.account.isEmpty else { return }
        let now = current()
        guard isDraft || Draft.changed(now, from: start) else { return }
        store.keepDraft(Draft(account: sender.account, message: now))
    }

    /// Send (now or at `date`), first asking about what's easy to miss: no subject, then an address that takes no replies.
    private func attempt(at date: Date? = nil) {
        if !noSubjectOK, subject.trimmingCharacters(in: .whitespaces).isEmpty {
            sendingAt = date
            confirmNoSubject = true
        } else if date == nil, !noReply.isEmpty {
            confirmNoReply = true
        } else {
            send(at: date)
        }
    }

    private func send(at date: Date? = nil) {
        guard let account = store.account(sender.account) else { error = "Choose an account to send from."; return }
        let message = current()
        do {
            try store.queue(message, account: account, at: date, followUp: followUp)
            closed = true
            store.discardDraft(draftID, keepFiles: true)
            if let date { store.notice = "Scheduled for \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())). Inbox needs to be open then." }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The window a mail is written in. One restored after a relaunch has nothing to show (its draft is in
/// Drafts, saved as it was written), so it closes.
struct ComposeWindow: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID?

    var body: some View {
        if let id, let request = store.composeWindows[id] {
            ComposeView(request: request)
                .navigationTitle(request.message.subject.isEmpty ? "New Message".ui : request.message.subject)
                .onDisappear { store.composeWindows[id] = nil }
        } else {
            Color.clear.frame(width: 1, height: 1).onAppear { dismiss() }
        }
    }
}
