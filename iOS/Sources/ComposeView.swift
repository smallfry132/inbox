import SwiftUI
import PhotosUI
import InboxCore

/// Writing: a new mail, a reply (quote below), a forward, or one taken back with Undo.
struct ComposeView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(PhoneCalendar.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    let start: PhoneStore.Compose

    @State private var account = ""
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var subject = ""
    @State private var text = ""
    /// The text formatted, as HTML; nil while it's plain.
    @State private var html: String?
    @State private var editor = RichEditor(normal: 16)
    /// A reply's cursor at the very start, above the quote.
    @State private var focusBody = false
    @State private var error: String?
    /// Days after sending to remind you if nobody answered; 0: don't.
    @State private var followUp = 0
    /// Cancel with something written: keep it in Drafts, throw it away, or go on.
    @State private var leaving = false
    @State private var savingDraft = false
    @State private var choosingTime = false
    @State private var later = Date().addingTimeInterval(3600)
    @FocusState private var field: Field?
    enum Field { case to, cc, bcc, subject, body }
    /// Everyone in your mail, best first, for the address suggestions.
    @State private var people: [Address] = []
    /// Cc and Bcc stay folded until asked for (or already filled, as in a draft), as on the Mac.
    @State private var showCc = false
    @State private var showBcc = false
    /// Sending with an empty subject asks once; `sendingAt` is the Send Later time it was asked for.
    @State private var confirmNoSubject = false
    @State private var noSubjectOK = false
    @State private var sendingAt: Date?
    /// Files going with the mail: a forward's, a signed PDF, or added here from Photos or Files.
    @State private var attachments: [URL] = []
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false

    /// The address field being typed in, if any.
    private var addressField: Binding<String>? {
        switch field {
        case .to: $to
        case .cc: $cc
        case .bcc: $bcc
        default: nil
        }
    }

    /// People matching what's typed in the focused address field.
    private var suggestions: [Address] {
        guard let typed = addressField?.wrappedValue else { return [] }
        let already = Set(AddressList.parse(typed).map { $0.email.lowercased() })
        return Recipients.matches(Recipients.typing(typed).word, in: people, excluding: already)
    }

    var body: some View {
        NavigationStack {
            Form {
              Group {
                Section {
                    if store.accounts.count > 1 {
                        Picker("From".ui, selection: $account) {
                            ForEach(store.accounts) { Text($0.email).tag($0.id) }
                        }
                    }
                    HStack {
                        row("To".ui, $to, .to)
                        if !showCc && cc.isEmpty {
                            Button("Cc".ui) { showCc = true; field = .cc }
                                .buttonStyle(.borderless).foregroundStyle(Ink.muted)
                        }
                        if !showBcc && bcc.isEmpty {
                            Button("Bcc".ui) { showBcc = true; field = .bcc }
                                .buttonStyle(.borderless).foregroundStyle(Ink.muted)
                                .accessibilityHint("Add people the others won't see".ui)
                        }
                    }
                    if showCc || !cc.isEmpty { row("Cc".ui, $cc, .cc) }
                    if showBcc || !bcc.isEmpty { row("Bcc".ui, $bcc, .bcc) }
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(suggestions, id: \.email) { p in
                                    Button {
                                        if let f = addressField { f.wrappedValue = Recipients.complete(f.wrappedValue, with: Self.typed(p)) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(p.name.isEmpty ? p.email : p.name).font(.ui(size: 14, weight: .medium)).foregroundStyle(Ink.ink)
                                            if !p.name.isEmpty { Text(p.email).font(.ui(size: 12)).foregroundStyle(Ink.muted) }
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(Ink.chip, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(p.name.isEmpty ? p.email : "\(p.name), \(p.email)")
                                }
                            }
                        }
                        .accessibilityLabel("Suggested people".ui)
                    }
                    // Wraps at large text instead of hiding the end of a long subject.
                    TextField("Subject".ui, text: oneLine($subject), axis: .vertical).focused($field, equals: .subject)
                }
                Section {
                    // The files going along: a small icon each; a tap names it and can take it out.
                    if !attachments.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(attachments, id: \.self) { file in
                                    Menu {
                                        Section(file.lastPathComponent) {
                                            Button("Remove".ui, systemImage: "trash", role: .destructive) { attachments.removeAll { $0 == file } }
                                        }
                                    } label: {
                                        Image(systemName: Self.icon(file)).font(.ui(size: 17)).foregroundStyle(Ink.ink)
                                            .frame(width: 40, height: 40).background(Ink.chip, in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .accessibilityLabel(file.lastPathComponent)
                                }
                            }
                        }
                        if let tooBig { Text(tooBig).font(.footnote).foregroundStyle(.red) }
                    }
                    RichTextEditor(text: $text, html: $html, editor: editor, focused: $focusBody)
                        .frame(minHeight: 280)
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            // Attach, free times and the text's formatting: always here, above the keyboard, however long the mail.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 4) {
                    Menu {
                        Button("Photos".ui, systemImage: "photo.on.rectangle") { pickingPhotos = true }
                        Button("Files".ui, systemImage: "folder") { importing = true }
                    } label: { barIcon("paperclip") }
                    .accessibilityLabel("Attach".ui)
                    Button {
                        Task {
                            guard let free = await calendar.freeTimesText() else { error = "No free hours found in the next working days, or Calendar isn't allowed.".ui; return }
                            let at = FreeTimes.insertionPoint(in: text)
                            let before = text[..<at]
                            text.insert(contentsOf: (before.isEmpty || before.hasSuffix("\n") ? "" : "\n") + free + "\n", at: at)
                        }
                    } label: { barIcon("calendar.badge.clock") }
                    .accessibilityLabel("Offer Free Times".ui)
                    Divider().frame(height: 22)
                    FormatBar(editor: editor)
                }
                .foregroundStyle(Ink.ink)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.bar)
            }
            .navigationTitle(subject.isEmpty ? "New Message".ui : subject)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel".ui) { if written { leaving = true } else { dismiss() } }
                        .confirmationDialog("Keep this mail?".ui, isPresented: $leaving, titleVisibility: .visible) {
                            if store.canSaveDraft(account) {
                                Button("Save Draft".ui) { Task { await saveDraft() } }
                            }
                            Button("Discard".ui, role: .destructive) { dismiss() }
                            Button("Keep Writing".ui, role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // Tap sends; hold for Send Later.
                    Menu {
                        ForEach(SendLater.choices(), id: \.title) { c in
                            Button(c.title.ui) { attempt(at: c.date) }
                        }
                        Button("Choose a Time…".ui, systemImage: "calendar") { choosingTime = true }
                        Picker(selection: $followUp) {
                            Text("Don't remind me".ui).tag(0)
                            Text("Remind me in 1 day if no reply".ui).tag(1)
                            Text("Remind me in 3 days if no reply".ui).tag(3)
                            Text("Remind me in a week if no reply".ui).tag(7)
                        } label: { Label("Remind me if no reply".ui, systemImage: followUp > 0 ? "bell.badge" : "bell") }
                        .pickerStyle(.menu)
                    } label: {
                        Label("Send".ui, systemImage: "arrow.up")
                    } primaryAction: { attempt() }
                    .disabled(to.trimmingCharacters(in: .whitespaces).isEmpty || tooBig != nil)
                }
            }
            .onAppear(perform: fill)
            .photosPicker(isPresented: $pickingPhotos, selection: $photos, matching: .images)
            .onChange(of: photos) { _, items in if !items.isEmpty { Task { await attach(items) } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): urls.forEach(attach)
                case .failure(let e): error = e.localizedDescription
                }
            }
            .confirmationDialog("Send without a subject?".ui, isPresented: $confirmNoSubject, titleVisibility: .visible) {
                Button("Send Without Subject".ui) { noSubjectOK = true; attempt(at: sendingAt) }
                Button("Add a Subject".ui, role: .cancel) { field = .subject }
            } message: {
                Text("A subject helps the others find and sort your mail.".ui)
            }
            // A swipe down would lose what's written: Cancel asks instead.
            .interactiveDismissDisabled(written)
            .sheet(isPresented: $choosingTime) {
                NavigationStack {
                    Form {
                      Group {
                        DatePicker("Send at".ui, selection: $later, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.graphical)
                        Section {} footer: {
                            Text("There's no Inbox server, so this iPhone sends it: on time when iOS lets Inbox run, otherwise you get a reminder to open Inbox.".ui)
                        }
                                          }
                      .listRowBackground(Ink.card)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Ink.ground)
                    .navigationTitle("Send Later".ui)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { choosingTime = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Schedule".ui) { choosingTime = false; attempt(at: later) } }
                    }
                }
                .presentationDetents([.large])
            }
        }
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name).font(.ui(size: 17)).frame(minWidth: 40, minHeight: 40).contentShape(Rectangle())
    }

    /// A picture for a file of this kind.
    static func icon(_ file: URL) -> String {
        guard let type = UTType(filenameExtension: file.pathExtension) else { return "doc" }
        return type.conforms(to: .image) ? "photo" : type.conforms(to: .pdf) ? "doc.richtext" : type.conforms(to: .movie) ? "film"
            : type.conforms(to: .audio) ? "waveform" : type.conforms(to: .archive) ? "doc.zipper" : "doc"
    }

    private func row(_ label: String, _ value: Binding<String>, _ which: Field) -> some View {
        HStack {
            Text(label).foregroundStyle(Ink.muted)
            // Wraps at large text, so the whole list of people stays readable.
            TextField("", text: oneLine(value), axis: .vertical)
                .accessibilityLabel(label)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($field, equals: which)
        }
    }

    /// A wrapping field's Return would type a line break into an address or subject: kept out.
    private func oneLine(_ value: Binding<String>) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.replacingOccurrences(of: "\n", with: "") })
    }

    /// Photos as JPEG (HEIC doesn't open everywhere), each copied next to the mail until it's sent.
    private func attach(_ items: [PhotosPickerItem]) async {
        photos = []
        for item in items {
            let name = "Photo \(attachments.count + 1).jpg"
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                let file = try Self.outgoing(name)
                try (UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data).write(to: file, options: [.atomic, .completeFileProtection])
                attachments.append(file)
            } catch {
                self.error = String(format: "Couldn't attach %@: %@".ui, name, error.localizedDescription)
            }
        }
    }

    /// A file from Files, copied while iOS lets Inbox read it.
    private func attach(_ url: URL) {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try Self.outgoing(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: file)
            attachments.append(file)
        } catch {
            self.error = String(format: "Couldn't attach %@: %@".ui, url.lastPathComponent, error.localizedDescription)
        }
    }

    /// A folder of its own in Outgoing, where a signed PDF waits too (PhoneStore.reply(to:with:)).
    private static func outgoing(_ name: String) throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox/Outgoing/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(MIME.safeFileName(name))
    }

    /// Over the sending account's limit (iCloud's 20 MB…), as sent: why it can't go, as on the Mac.
    /// Its server would refuse it only after it left the Outbox, so Send waits until it's smaller.
    private var tooBig: String? {
        guard !attachments.isEmpty, let provider = store.account(account)?.provider, let limit = provider.maxMailBytes else { return nil }
        let bytes = attachments.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let sent = Provider.sentSize(attachments: bytes, text: text.utf8.count + (html?.utf8.count ?? 0))
        guard sent > limit else { return nil }
        let mb = { (n: Int) in ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
        return String(format: "About %@ as sent; %@ takes at most %@. Attach less, or share big files as a link (iCloud Drive, Dropbox).".ui,
                      mb(sent), provider.name, mb(limit))
    }

    private func fill() {
        let m = start.message
        account = start.account
        attachments = m.attachments ?? []
        to = m.to.map(Self.typed).joined(separator: ", ")
        cc = m.cc.map(Self.typed).joined(separator: ", ")
        bcc = m.bcc.map(Self.typed).joined(separator: ", ")
        subject = m.subject
        text = start.sign ? OutgoingMessage.signed(m.body, store.signature(start.account)) : m.body
        html = m.html
        editor.load(text: text, html: html)
        // A reply starts in the text, above the quote; a new mail at To.
        if m.to.isEmpty { field = .to } else { focusBody = true }
        people = store.people()
    }

    static func typed(_ a: Address) -> String { a.name.isEmpty ? a.email : "\(a.name) <\(a.email)>" }

    /// Anything typed beyond what the sheet opened with (a reply's quote alone isn't worth keeping).
    private var written: Bool {
        text != start.message.body || html != start.message.html || subject != start.message.subject
            || to != start.message.to.map(Self.typed).joined(separator: ", ")
            || attachments != (start.message.attachments ?? [])
    }

    /// The mail as it stands in the sheet.
    private func current() -> OutgoingMessage? {
        guard let from = store.account(account) else { return nil }
        var message = start.message
        message.from = store.me(from)
        message.to = AddressList.parse(to)
        message.cc = AddressList.parse(cc)
        message.bcc = AddressList.parse(bcc)
        message.subject = subject
        message.body = text
        message.html = html
        message.attachments = attachments.isEmpty ? nil : attachments
        return message
    }

    private func saveDraft() async {
        guard let message = current() else { return }
        savingDraft = true
        defer { savingDraft = false }
        do {
            try await store.saveDraft(message, account: account)
            dismiss()
        } catch {
            self.error = String(format: "Couldn't save the draft: %@".ui, error.localizedDescription)
        }
    }

    /// Send (now or at `date`), first asking once if the subject is empty.
    private func attempt(at date: Date? = nil) {
        if !noSubjectOK, subject.trimmingCharacters(in: .whitespaces).isEmpty {
            sendingAt = date
            confirmNoSubject = true
        } else {
            send(at: date)
        }
    }

    private func send(at date: Date? = nil) {
        guard let from = store.account(account), let message = current() else { return }
        do {
            try store.queue(message, account: from.id, at: date, followUp: followUp)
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
                        .font(.ui(size: 15, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Undo".ui) { store.undo(item.id) }
                        .font(.ui(size: 15, weight: .semibold))
                }
                .padding(.horizontal, 18).frame(height: 50)
                .glassEffect(.regular, in: Capsule())
                .padding(.horizontal, 16).padding(.bottom, 70)
                .transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
            }
        }
    }
}
