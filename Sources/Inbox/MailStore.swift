import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Network
import Observation
import os
import InboxCore

let log = Logger(subsystem: "io.github.smallfry132.inbox", category: "sync")

/// What the window shows: accounts, the newest mail of each, the open
/// message. Passwords are read from the keychain each time they're needed.
@MainActor @Observable
final class MailStore {
    private(set) var accounts: [Account] = []
    private(set) var messages: [MessageSummary] = []
    /// Only the codes of mails whose body came or went are worked out again: clearing them all made every
    /// row of the list fetch and scan its mail again each time one mail was opened.
    private(set) var bodies: [String: MIME.Body] = [:] {
        didSet { for id in Set(bodies.keys).symmetricDifference(oldValue.keys) { codes[id] = nil } }
    }
    private(set) var errors: [String: String] = [:]
    private(set) var refreshing = false
    private(set) var lastRefresh: Date?
    var selectedAccount: String?     // nil = all accounts
    /// The account folders as last listed, kept for an offline start.
    private(set) var folders: [Folder] = [] { didSet { byRole = Dictionary(folders.compactMap { f in f.role.map { ("\(f.account)/\($0.rawValue)", f) } }, uniquingKeysWith: { a, _ in a }) } }
    /// What the list shows: a role across accounts, or one folder.
    private(set) var place: Place = .role(.inbox)
    /// A short message about an action that didn't go through.
    var notice: String?
    var selectedMessage: String?
    /// The calendar page instead of the mail columns.
    /// Sites of people you've written to: website icons are fetched only for them.
    var writtenToSites: Set<String> {
        let mine = Set(accounts.map { $0.email.lowercased() })
        return Set(messages.filter { mine.contains($0.from.email.lowercased()) }.flatMap { $0.to }.compactMap { SenderSite.of($0.email) })
    }

    /// An .ics file opened from outside, shown as Add to Calendar.
    var openedInvite: OpenedInvite?
    var calendarOpen = false { didSet { if calendarOpen { selectedMessage = nil } } }
    var filter = "" { didSet { updateSearch() } }
    /// Search leaves the Trash out unless this is on.
    var searchTrash = UserDefaults.standard.bool(forKey: "searchTrash") {
        didSet { UserDefaults.standard.set(searchTrash, forKey: "searchTrash") }
    }
    /// Ids matching `filter` in the local index; nil when not searching.
    private var searchIDs: Set<String>?
    /// Matches older than the newest 10,000 the list keeps in memory.
    private var searchExtras: [MessageSummary] = []
    /// Messages whose web images the reader chose to load, this session.
    var remoteAllowed: Set<String> = []

    private static let accountsKey = "accounts"

    /// Mail kept on the Mac: ~/Library/Application Support/Inbox/mail.sqlite.
    /// In memory only if the file can't be opened, so the app still works.
    let db: MailDB = {
        if MailStore.demo { return try! MailDB(path: ":memory:") }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
        if let db = try? MailDB(path: dir.appendingPathComponent("mail.sqlite").path) { return db }
        log.error("mail.sqlite can't be opened; keeping mail in memory")
        return try! MailDB(path: ":memory:")
    }()

    /// INBOX_DEMO=1: made-up accounts and mail in memory, for screenshots. Never online, never
    /// reads or saves the real accounts, nothing written to disk but ordinary preferences.
    static let demo = ProcessInfo.processInfo.environment["INBOX_DEMO"] == "1"

    init() {
        if Self.demo { accounts = loadDemo() } else if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        // Once: iCloud mail kept before its split sender checks (and Hide My Email) were read is
        // checked again when next opened.
        if !Self.demo, !UserDefaults.standard.bool(forKey: "recheckedICloudAuth") {
            for a in accounts where a.provider == .icloud { db.forgetUncheckedBodies(account: a.id) }
            UserDefaults.standard.set(true, forKey: "recheckedICloudAuth")
        }
        // Once: mail from Sign in with Apple's relay, checked again to show who really sent it.
        if !Self.demo, !UserDefaults.standard.bool(forKey: "recheckedAppleRelay") {
            db.forgetAppleRelayBodies()
            UserDefaults.standard.set(true, forKey: "recheckedAppleRelay")
        }
        // Once: mail kept as "Ã¤" soup before the charset fix is read again when next opened.
        if !Self.demo, !UserDefaults.standard.bool(forKey: "refetchedGarbled") {
            db.forgetGarbledBodies()
            UserDefaults.standard.set(true, forKey: "refetchedGarbled")
        }
        // What was there last time, before any network: the list shows at once.
        reloadMessages()
        outbox = db.outbox()
        folders = db.folders()
        // Drafts saved just before quitting didn't reach the server: copied now, once the network is up.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self else { return }
            for draft in self.drafts { self.upload(draft, after: 0) }
        }
        // The Screener switch in Settings: picked up when it changes, not read per message.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let on = UserDefaults.standard.object(forKey: "screenNewSenders") as? Bool ?? true
                if !MailStore.demo, self?.screenOn != on { self?.screenOn = on }
            }
        }
    }

    /// Animated once the list is showing: taken-out mail closes its gap,
    /// new mail fades in. The first fill isn't (hundreds of rows at once).
    private func reloadMessages() {
        let known = Set(accounts.map(\.id))
        let fresh = db.messages().filter { known.contains($0.accountID) }
        firstSeen = db.senderFirstSeen()
        let sentBoxes = Set(folders.filter { $0.role == .sent }.map(\.id))
        knownPeople = Set(fresh.filter { sentBoxes.contains("\($0.accountID)/\($0.mailbox)") }.flatMap { $0.to.map { $0.email.lowercased() } })
            .union(accounts.flatMap { sendAs($0).map { $0.lowercased() } })
        guard fresh != messages else { return }
        Spotlight.update(fresh)
        if messages.isEmpty || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            messages = fresh
        } else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { messages = fresh }
        }
        // Older search results (not in `messages`) follow archive, delete, read and flag too.
        if !filter.isEmpty { updateSearch() }
    }

    var query: SearchQuery { SearchQuery(filter) }

    private func updateSearch() {
        let words = query.words
        let found = words.isEmpty ? [] : db.searchMessages(words)
        searchIDs = words.isEmpty ? nil : Set(found.map(\.id))
        let inMemory = Set(messages.map(\.id))
        searchExtras = found.filter { !inMemory.contains($0.id) }
    }

    /// Everything the list is worked out from. Unchanged arrays, sets and dictionaries compare by their storage,
    /// so checking it costs next to nothing; any change (a mail read, a folder listed) makes a new copy.
    private struct VisibleInputs: Equatable {
        var messages: [MessageSummary], extras: [MessageSummary], filter: String, searchIDs: Set<String>?
        var account: String?, focus: FocusProfile?, place: Place, snoozed: [String: Date], resurfaced: [String: Date]
        var searchTrash: Bool, folders: [Folder], screener: Screener, screenOn: Bool
        var firstSeen: [String: Date], knownPeople: Set<String>
    }
    @ObservationIgnored private var visibleCache: (inputs: VisibleInputs, list: [MessageSummary])?

    /// The list, worked out again only when what it's made from changes: the window asks for it many
    /// times per redraw, and filtering every mail each time held up moving through the list.
    /// Reading the inputs here also keeps the views that ask watching all of them, as before.
    var visibleMessages: [MessageSummary] {
        let inputs = VisibleInputs(messages: messages, extras: searchExtras, filter: filter, searchIDs: searchIDs,
                                   account: selectedAccount, focus: focus, place: place, snoozed: snoozed, resurfaced: resurfaced,
                                   searchTrash: searchTrash, folders: folders, screener: screener, screenOn: screenOn,
                                   firstSeen: firstSeen, knownPeople: knownPeople)
        if let cache = visibleCache, cache.inputs == inputs { return cache.list }
        let list = filteredMessages()
        visibleCache = (inputs, list)
        return list
    }

    private func filteredMessages() -> [MessageSummary] {
        // Search covers every mailbox; otherwise the list is what the place holds.
        let q = query
        // Searching, one of each mail: Gmail's All Mail holds the inbox's again.
        var once = Set<String>()
        let shown = (q.isEmpty ? messages : messages + searchExtras).filter { m in
            guard selectedAccount == nil || m.accountID == selectedAccount, focusShows(m.accountID) else { return false }
            if q.isEmpty { return isIn(m, place) && (place == .snoozed || snoozed[m.id] == nil) }
            if !searchTrash, folder(.trash, of: m.accountID)?.name == m.mailbox { return false }
            return (searchIDs?.contains(m.id) ?? true) && q.matches(m) && (m.messageID.isEmpty || once.insert(m.messageID).inserted)
        }
        // Back from snooze: on top, as if it had just come.
        guard !resurfaced.isEmpty else { return shown }
        return shown.sorted { (resurfaced[$0.id] ?? $0.date) > (resurfaced[$1.id] ?? $1.date) }
    }

    /// Adds or takes away a filter word (is:unread, is:flagged) in the search.
    func toggle(_ token: String) {
        var words = filter.split(whereSeparator: \.isWhitespace).map(String.init)
        if let i = words.firstIndex(where: { $0.lowercased() == token }) { words.remove(at: i) } else { words.append(token) }
        filter = words.joined(separator: " ")
    }

    /// Ids in the full-text index for some words, for the ⌘K bar.
    func searchIndex(_ words: String) -> [String] { db.search(words, limit: 20) }

    /// Opens compose to answer a message from the account it came to, quoting it.
    func answer(_ m: MessageSummary, all: Bool) {
        guard let account = account(m.accountID) else { return }
        composing = ComposeRequest(account: account.id,
                                   message: .reply(to: m, body: bodies[m.id]?.text ?? "", from: me(account, answering: m), all: all))
    }

    func forward(_ m: MessageSummary) {
        guard let account = account(m.accountID) else { return }
        let hasFiles = !(bodies[m.id]?.attachments.isEmpty ?? true)
        composing = ComposeRequest(account: account.id, message: .forward(m, body: bodies[m.id]?.text ?? "", from: me(account, answering: m)),
                                   forwarding: hasFiles ? m : nil)
    }

    /// A mail's attachments, fetched whole and kept for sending, for a forward.
    func forwardedAttachments(of m: MessageSummary) async throws -> [URL] {
        let raw = try await wholeMail(m)
        let names = bodies[m.id]?.attachments ?? MIME.body(of: raw).attachments
        return try names.compactMap { name in
            guard let data = MIME.attachment(named: name, in: raw) else { return nil }
            let folder = Self.outgoingFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(MIME.safeFileName(name))
            try data.write(to: file, options: .atomic)
            return file
        }
    }

    // MARK: Signatures and send-from addresses (Settings › Accounts, kept on this Mac)

    // MARK: Account colours (Settings › Accounts)

    /// Told apart at a glance: blue, orange, green, purple, pink, teal, red, indigo, by the order added.
    static let accountPalette = Account.palette.map { String(format: "#%06X", $0) }
    /// Account id → "#RRGGBB" chosen in Settings.
    private(set) var accountColors: [String: String] = UserDefaults.standard.dictionary(forKey: "accountColors") as? [String: String] ?? [:]

    func accountColor(_ id: String) -> Color {
        if let chosen = accountColors[id] { return Color(hex: chosen) }
        let i = accounts.firstIndex { $0.id == id } ?? 0
        return Color(hex: Self.accountPalette[i % Self.accountPalette.count])
    }

    /// What the list calls an account: its provider ("iCloud"), or with two of the
    /// same provider, also the start of its address ("Gmail · work").
    func accountLabel(_ id: String) -> String {
        if let own = accountNames[id] { return own }
        guard let a = account(id) else { return "" }
        let same = accounts.filter { $0.providerID == a.providerID }.count > 1
        let local = a.email.split(separator: "@").first.map(String.init) ?? a.email
        return same ? "\(a.provider.name) · \(local.prefix(12))" : a.provider.name
    }

    /// Your own names for accounts ("Personal", "Work"), on this Mac.
    private(set) var accountNames: [String: String] = UserDefaults.standard.dictionary(forKey: "accountNames") as? [String: String] ?? [:]

    func setAccountName(_ id: String, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        accountNames[id] = name.isEmpty ? nil : name
        UserDefaults.standard.set(accountNames, forKey: "accountNames")
    }

    func setAccountColor(_ id: String, _ color: Color) {
        accountColors[id] = color.hex
        UserDefaults.standard.set(accountColors, forKey: "accountColors")
    }

    /// The address's own signature when it has one (an alias), else the account's.
    func signature(_ accountID: String, email: String? = nil) -> String {
        let d = UserDefaults.standard
        func trimmed(_ key: String) -> String { d.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        if let email {
            let own = trimmed(Self.signatureKey(accountID, email))
            if !own.isEmpty { return own }
        }
        return trimmed("signature.\(accountID)")
    }

    static func signatureKey(_ accountID: String, _ email: String) -> String { "signature.\(accountID).\(email.lowercased())" }

    /// The addresses an account sends as: its own, then those added in Settings
    /// (aliases, Hide My Email addresses), as typed there.
    func sendAs(_ account: Account) -> [String] {
        let extra = AddressList.parse(UserDefaults.standard.string(forKey: "aliases.\(account.id)") ?? "").map(\.email)
        return [account.email] + extra.filter { $0.lowercased() != account.email.lowercased() }
    }

    /// You, as the mail was addressed: the alias it came to when it's one of yours.
    func me(_ account: Account, answering m: MessageSummary) -> Address {
        let mine = sendAs(account)
        let hit = m.to.lazy.compactMap { to in mine.first { $0.lowercased() == to.email.lowercased() } }.first
        return Address(name: me(account).name, email: hit ?? account.email)
    }

    // MARK: Files to send

    private static let outgoingFiles = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Inbox/Outgoing", isDirectory: true)

    /// A copy of a file to attach, kept until the mail has gone, so moving
    /// or editing the original before a Send Later doesn't change what's sent.
    func keepForSending(_ url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let folder = Self.outgoingFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    /// Deletes kept copies; only ever inside Outgoing.
    func dropAttachments(_ urls: [URL]?) {
        for url in urls ?? [] {
            let folder = url.deletingLastPathComponent().standardizedFileURL
            guard folder.deletingLastPathComponent().path == Self.outgoingFiles.standardizedFileURL.path else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: Attachments

    /// Attachments named in mail kept on the Mac, newest first.
    func allAttachments() -> [(message: MessageSummary, name: String, inline: Bool, bytes: Int?)] {
        let byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return db.attachments().compactMap { entry in byID[entry.id].map { ($0, entry.name, entry.inline, entry.bytes) } }
    }

    enum AttachmentAction { case preview, open, reveal }

    /// Fetches the whole mail, takes the attachment out, writes it to
    /// ~/Library/Caches/Inbox/Attachments/<new folder>/ marked as a
    /// download (so Gatekeeper checks it), then previews it in Quick Look,
    /// opens it in its app, or shows it in the Finder.
    func openAttachment(_ name: String, of m: MessageSummary, _ action: AttachmentAction = .preview) {
        Task {
            do {
                let file = try await savedAttachment(name, of: m)
                switch action {
                case .preview where name.lowercased().hasSuffix(".pdf"): viewingPDF = PDFFile(url: file, name: name, messageID: m.id)
                case .preview: AttachmentPreview.shared.show(file)
                case .open: NSWorkspace.shared.open(file)
                case .reveal: NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            } catch {
                notice = "Couldn't open \(name): \(error.localizedDescription)"
            }
        }
    }

    /// A copy where the person picks, Downloads first, as the PDF window's Save; the cached file stays.
    func saveAttachment(_ name: String, of m: MessageSummary) {
        Task {
            do {
                let file = try await savedAttachment(name, of: m)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = name
                if let type = UTType(filenameExtension: (name as NSString).pathExtension) { panel.allowedContentTypes = [type] }
                panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                panel.canCreateDirectories = true
                guard panel.runModal() == .OK, let target = panel.url else { return }
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.copyItem(at: file, to: target)
                NSWorkspace.shared.activateFileViewerSelecting([target])
            } catch {
                notice = String(format: "Couldn't save %@: %@".ui, name, error.localizedDescription)
            }
        }
    }

    /// Every attachment of a mail into one folder the person picks; a name taken gets " 2", " 3"…, nothing is overwritten.
    func saveAllAttachments(of m: MessageSummary, names: [String]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save".ui
        panel.message = String(format: "Save %lld attachments to…".ui, names.count)
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Task {
            var saved: [URL] = []
            for name in names {
                do {
                    let file = try await savedAttachment(name, of: m)
                    let safe = MIME.safeFileName(name)
                    let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
                    var target = folder.appendingPathComponent(safe), n = 2
                    while FileManager.default.fileExists(atPath: target.path) {
                        target = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
                        n += 1
                    }
                    try FileManager.default.copyItem(at: file, to: target)
                    saved.append(target)
                } catch {
                    notice = String(format: "Couldn't save %@: %@".ui, name, error.localizedDescription)
                }
            }
            if !saved.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(saved) }
        }
    }

    // MARK: Drafts

    /// Mail being written, newest first: kept on this Mac as typed, copied to each account's Drafts folder.
    private(set) var drafts: [Draft] = MailStore.loadDrafts()
    /// The open compose window's "save now", for quitting between keystrokes and the next save.
    /// Each open compose window's "save to Drafts now", for quitting.
    @ObservationIgnored var flushDrafts: [UUID: () -> Void] = [:]
    var showingDrafts = false
    @ObservationIgnored private var draftUploads: [String: Task<Void, Never>] = [:]

    private static let draftsFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Inbox/Drafts.json")

    private static func loadDrafts() -> [Draft] {
        guard let data = try? Data(contentsOf: draftsFile) else { return [] }
        return (try? JSONDecoder().decode([Draft].self, from: data)) ?? []
    }

    private func writeDrafts() {
        guard !Self.demo else { return }  // made-up drafts never into the real Drafts.json
        try? FileManager.default.createDirectory(at: Self.draftsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(drafts).write(to: Self.draftsFile, options: .atomic)
    }

    /// Saved at once on this Mac; to the server once typing has paused for a few seconds.
    func keepDraft(_ draft: Draft) {
        drafts.removeAll { $0.id == draft.id }
        drafts.insert(draft, at: 0)
        writeDrafts()
        upload(draft, after: 5)
    }

    private func upload(_ draft: Draft, after seconds: Double) {
        draftUploads[draft.id]?.cancel()
        draftUploads[draft.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, let folder = self.folder(.drafts, of: draft.account),
                  let data = try? draft.message.rfc822(draft: true) else { return }
            // shortcut: a failed upload waits for the next save; the copy on this Mac is what counts.
            try? await self.onServer(account: draft.account, mailbox: folder.name) {
                try await $0.saveDraft(data, messageID: draft.id, in: folder.name)
            }
        }
    }

    /// Sent or thrown away: gone here and from the Drafts folder. `keepFiles` when the Outbox now has them.
    func discardDraft(_ id: String, keepFiles: Bool = false) {
        guard let draft = drafts.first(where: { $0.id == id }) else { return }
        drafts.removeAll { $0.id == id }
        writeDrafts()
        draftUploads[id]?.cancel()
        if !keepFiles { dropAttachments(draft.message.attachments) }
        guard let folder = folder(.drafts, of: draft.account) else { return }
        Task { try? await onServer(account: draft.account, mailbox: folder.name) { try await $0.deleteDrafts(messageID: id) } }
    }

    func openDraft(_ draft: Draft) {
        composing = ComposeRequest(account: draft.account, message: draft.message, sign: false)
    }

    func isDraft(_ m: MessageSummary) -> Bool { folder(.drafts, of: m.accountID)?.name == m.mailbox }

    /// A mail in Drafts, written here or on another device, opened to go on writing with all of it:
    /// CC, BCC, attachments, what it answers. It becomes this Mac's draft at once, so saving replaces
    /// the server's copy (same Message-ID) and sending removes it.
    func continueDraft(_ m: MessageSummary) {
        if let mine = drafts.first(where: { $0.id == m.messageID }) { openDraft(mine); return }
        guard let account = account(m.accountID) else { return }
        Task {
            do {
                let raw = try await wholeMail(m)
                // shortcut: a draft without a Message-ID gets a new one, so its old copy stays in Drafts; rare, upgrade if seen.
                var (message, names) = Draft.fromServer(raw, sender: me(account))
                var files: [URL] = []
                for name in names {
                    guard let data = MIME.attachment(named: name, in: raw) else { continue }
                    let folder = Self.outgoingFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent(MIME.safeFileName(name))
                    try data.write(to: file, options: .atomic)
                    files.append(file)
                }
                message.attachments = files.isEmpty ? nil : files
                let draft = Draft(account: account.id, message: message)
                keepDraft(draft)
                openDraft(draft)
            } catch { notice = String(format: "Couldn't open the draft: %@".ui, error.localizedDescription) }
        }
    }

    /// ⌘Y: the open mail's attachments. One PDF in Inbox's viewer; otherwise all of them in Quick Look.
    func previewAttachments() {
        guard let id = selectedMessage, let m = message(id), let names = bodies[id]?.attachments, !names.isEmpty else { return }
        if names.count == 1 { openAttachment(names[0], of: m); return }
        Task {
            do {
                var files: [URL] = []
                for name in names { files.append(try await savedAttachment(name, of: m)) }
                AttachmentPreview.shared.show(files)
            } catch { notice = "Couldn't open the attachments: \(error.localizedDescription)" }
        }
    }

    /// A PDF to show in Inbox's own viewer window; ContentView opens it.
    var viewingPDF: PDFFile?

    /// A PDF open for signing; answered with the signed copy attached.
    var signing: SignRequest?

    func sign(_ name: String, of m: MessageSummary) {
        Task {
            do { signing = SignRequest(name: name, file: try await savedAttachment(name, of: m), message: m) }
            catch { notice = "Couldn't open \(name): \(error.localizedDescription)" }
        }
    }

    /// Opens a reply to the mail the PDF came in, the signed copy attached.
    func reply(to m: MessageSummary, with signed: Data, named name: String) throws {
        let folder = Self.outgoingFiles.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension
        let file = folder.appendingPathComponent(MIME.safeFileName("\(base) (signed).pdf"))
        try signed.write(to: file, options: .atomic)
        answer(m, all: false)
        composing?.message.attachments = [file]
    }

    /// Your handwritten signature, drawn once in the signing window; kept only on this Mac,
    /// and deleted with everything else from Settings › Your data.
    static let handwrittenSignature = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Inbox/Handwritten signature.json")

    /// A ticket (.pkpass) to Wallet: AirDropped to the iPhone, whose Wallet asks to add it,
    /// or opened on the Mac.
    func addToWallet(_ name: String, of m: MessageSummary, viaAirDrop: Bool) {
        Task {
            do {
                let file = try await savedAttachment(name, of: m)
                if viaAirDrop, let airDrop = NSSharingService(named: .sendViaAirDrop), airDrop.canPerform(withItems: [file]) {
                    airDrop.perform(withItems: [file])
                } else {
                    NSWorkspace.shared.open(file)
                }
            } catch {
                notice = "Couldn't open \(name): \(error.localizedDescription)"
            }
        }
    }

    /// The whole mail of the last few opened mails with attachments: opening one then needs
    /// no new connection to the server, which is most of the wait.
    private var wholeMails: [(id: String, raw: Data)] = []
    /// Attachments already written to the cache this session, by "<mail id>/<name>".
    private var savedFiles: [String: URL] = [:]

    private func keepWhole(_ raw: Data, of id: String) {
        wholeMails.removeAll { $0.id == id }
        wholeMails.append((id, raw))
        if wholeMails.count > 4 { wholeMails.removeFirst() }
    }

    private func wholeMail(_ m: MessageSummary) async throws -> Data {
        if let kept = wholeMails.first(where: { $0.id == m.id }) { return kept.raw }
        let raw = try await onServer(m) { try await $0.fetchRaw(uid: m.uid, whole: true) }
        keepWhole(raw, of: m.id)
        return raw
    }

    /// The attachment written to Inbox's cache, marked as a download.
    private func savedAttachment(_ name: String, of m: MessageSummary) async throws -> URL {
        let key = "\(m.id)/\(name)"
        if let file = savedFiles[key], FileManager.default.fileExists(atPath: file.path) { return file }
        let raw = try await wholeMail(m)
        guard let data = MIME.attachment(named: name, in: raw) else { throw IMAPError.badInput("\(name) isn't in this mail any more.") }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox/Attachments/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = folder.appendingPathComponent(MIME.safeFileName(name))
        try data.write(to: file, options: .atomic)
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Inbox",
                                       kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload]
        try file.setResourceValues(values)
        savedFiles[key] = file
        return file
    }

    /// The conversation a message belongs to, newest first, it included.
    func conversation(of m: MessageSummary) -> [MessageSummary] {
        Threads.conversation(of: m, in: messages.filter { $0.accountID == m.accountID })
    }

    /// The body of a mail in a conversation, fetched if it isn't kept (not marked read).
    func ensureBody(_ m: MessageSummary) async {
        if bodies[m.id] == nil, let kept = db.body(of: m) { bodies[m.id] = kept }
        if bodies[m.id] == nil { await loadBody(m, markSeen: false) }
    }

    // MARK: Folders

    enum Place: Hashable {
        case role(Folder.Role)
        /// One account's folder, by Folder.id.
        case folder(String)
        /// Mail snoozed until later, from every account.
        case snoozed
        /// First mail from new senders, waiting for Yes, Feed or No.
        case screener
        /// Newsletters you keep, never in the inbox.
        case feed
    }

    /// The account's folder for a role; INBOX even before folders are listed.
    func folder(_ role: Folder.Role, of account: String) -> Folder? {
        // A dictionary lookup: this runs for every message on every redraw.
        byRole["\(account)/\(role.rawValue)"]
            ?? (role == .inbox ? Folder(account: account, name: "INBOX", delimiter: nil, attributes: []) : nil)
    }
    /// "account/role" → its folder, kept with `folders`.
    @ObservationIgnored private var byRole: [String: Folder] = [:]
    /// Message id → its sign-in code (or none), so a redraw doesn't query and scan every row again.
    @ObservationIgnored private var codes: [String: String?] = [:]
    /// What the reader found in a mail's body (bookings, renewals, dates, language, remote images), by mail,
    /// body and day. The reader is redrawn often (the header folding as you scroll, hovering); scanning the
    /// whole body again each time held up the main thread and made scrolling stutter.
    @ObservationIgnored private var scans: [String: Any] = [:]
    @ObservationIgnored private var scanning: Set<String> = []
    /// Goes up when a scan done in the background lands, so the reader shows what it found.
    private(set) var scansLanded = 0

    /// A scan of a mail's body, worked out once in the background: until it lands, `empty` (the reader shows the
    /// mail at once, its cards a moment later). Scanning on the main thread held up opening each new mail.
    func scan<T: Sendable>(_ kind: String, _ id: String, _ text: String, _ html: String?, empty: T,
                           _ work: @escaping @Sendable () -> T) -> T {
        _ = scansLanded
        let day = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        let key = "\(kind)|\(id)|\(text.utf8.count)|\(html?.utf8.count ?? -1)|\(day)"
        if let known = scans[key], let value = known as? T { return value }
        guard scanning.insert(key).inserted else { return empty }
        Task.detached(priority: .userInitiated) { [weak self] in
            let value = work()
            await MainActor.run {
                guard let self else { return }
                if self.scans.count > 2000 { self.scans.removeAll() }
                self.scans[key] = value
                self.scanning.remove(key)
                self.scansLanded += 1
            }
        }
        return empty
    }
    /// Settings › Rules & VIPs › Screen new senders, read once per change, not per message.
    // The demo has no history of who you write to: every sender would wait in the Screener.
    private var screenOn = MailStore.demo ? false : UserDefaults.standard.object(forKey: "screenNewSenders") as? Bool ?? true

    private func isIn(_ m: MessageSummary, _ place: Place) -> Bool {
        guard focusShows(m.accountID) else { return false }
        switch place {
        // Blocked senders show in neither the inbox nor Junk; only the Trash keeps them.
        case .role(let role): return folder(role, of: m.accountID)?.name == m.mailbox && (role != .inbox || inInbox(m)) && (role != .junk || verdict(m) != .no)
        case .folder(let id): return "\(m.accountID)/\(m.mailbox)" == id
        case .snoozed: return snoozed[m.id] != nil
        case .screener, .feed:
            guard folder(.inbox, of: m.accountID)?.name == m.mailbox else { return false }
            return place == .screener ? verdict(m) == nil : verdict(m) == .feed
        }
    }

    /// The inbox holds only mail from people you've said yes to.
    private func inInbox(_ m: MessageSummary) -> Bool { verdict(m) == .yes }

    /// The folders a place stands for, one per account shown.
    private func mailboxes(of place: Place) -> [Folder] {
        switch place {
        case .role(let role):
            return accounts.filter { selectedAccount == nil || $0.id == selectedAccount }.compactMap { folder(role, of: $0.id) }
        case .folder(let id):
            return folders.filter { $0.id == id }
        case .snoozed:
            return []
        case .screener, .feed:
            return mailboxes(of: .role(.inbox))
        }
    }

    /// Shows a place and fetches what's new in it.
    func show(_ place: Place) {
        self.place = place
        calendarOpen = false
        selectedMessage = nil
        guard place != .role(.inbox) else { return }
        Task {
            for f in mailboxes(of: place) {
                if let account = account(f.account) { await refresh(account, mailbox: f.name) }
            }
        }
    }

    /// The account's own folders, those without a role, for the column.
    func otherFolders(of account: String) -> [Folder] {
        folders.filter { $0.account == account && $0.role == nil }.sorted { $0.display.localizedStandardCompare($1.display) == .orderedAscending }
    }

    var unreadCount: Int { visibleMessages.filter { !$0.seen }.count }

    /// Unread in a role's folders, for the column's counts.
    func unread(_ role: Folder.Role) -> Int {
        messages.filter { !$0.seen && (selectedAccount == nil || $0.accountID == selectedAccount) && isIn($0, .role(role)) }.count
    }

    /// The roles the shown accounts have folders for, in the column's order.
    var roles: [Folder.Role] {
        [.inbox, .sent, .archive, .junk, .trash].filter { role in
            role == .inbox || accounts.contains { (selectedAccount == nil || $0.id == selectedAccount) && folder(role, of: $0.id) != nil }
        }
    }

    var placeTitle: String {
        switch place {
        case .role(let role):
            let account = selectedAccount.flatMap { self.account($0)?.provider.name }
            return role == .inbox && account == nil ? "All inboxes" : [account, role.title].compactMap { $0 }.joined(separator: " · ")
        case .folder(let id): return folders.first { $0.id == id }?.display ?? "Folder"
        case .snoozed: return "Snoozed"
        case .screener: return "Screener"
        case .feed: return "Feed"
        }
    }

    /// Asked before a message is deleted for good.
    var confirmDelete: MessageSummary?

    /// Delete, asking first when it can't be undone.
    func requestDelete(_ m: MessageSummary) {
        if deletesForGood(m) { confirmDelete = m } else { delete(m) }
    }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// The sign-in code in a message: from its body once fetched, else its subject.
    func code(for m: MessageSummary) -> String? {
        // Settings › Codes off: no chips, Copy Code or notch, as on the iPhone.
        guard setting("findCodes", true) else { return nil }
        if let cached = codes[m.id] { return cached }
        let code = CodeDetector.find(subject: m.subject, in: bodies[m.id] ?? db.body(of: m))
        codes[m.id] = code
        return code
    }

    // MARK: Accounts

    /// Signs in once to check the password, then keeps the account.
    /// For an OAuth account the password is its refresh token.
    func addAccount(_ account: Account, password: String) async throws {
        try await checkAndKeep(account, password: password)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        save()
        // Added again: a watcher still running has the old Account.
        watchers.removeValue(forKey: account.id)?.cancel()
        live.remove(account.id)
        // The sign-in works; the first sync (21 s for 500 mails at Outlook) goes on without the sheet.
        Task {
            await refresh(account)
            startWatching()
            // Then the rest of what "Keep on this Mac" holds, in the background.
            Task { await syncEverything() }
            // Now there's mail to tell about: macOS asks (once) whether Inbox may.
            _ = await Notifier.ask()
        }
    }

    /// An OAuth account whose sign-in ran out, signed in again as the same address: the new refresh
    /// token takes the old one's place and sync starts again. Its mail stays.
    func signInAgain(_ account: Account, refreshToken: String) async throws {
        await OAuth.forget(account.id)
        try await checkAndKeep(account, password: refreshToken)
        errors[account.id] = nil
        startWatching()
        Task { await refresh(account) }
    }

    /// Signs in once to check the password (for OAuth the refresh token), then keeps it.
    private func checkAndKeep(_ account: Account, password: String) async throws {
        let client = account.client()
        try await client.connect()
        let secret = account.oauth == nil ? password : try await OAuth.accessToken(for: account, refreshToken: password)
        try await client.login(user: account.username, password: secret)
        await client.logout()
        try Keychain.save(password, for: account.id)
        passwords[account.id] = Task { password }
        refusals.signedIn(account.id)
    }

    /// Settings › Your data: every account and its keychain item, the mail
    /// cache, attachments and settings, then quit. Servers are untouched.
    func eraseEverything() {
        for a in accounts { removeAccount(a.id) }
        let fm = FileManager.default
        try? fm.removeItem(at: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox"))
        try? fm.removeItem(at: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox"))
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        log.info("erased everything")
        // Quit before anything is written again.
        exit(0)
    }

    func removeAccount(_ id: String) {
        Spotlight.clear(account: id)
        // Its drafts go too, on this Mac only: the server's copies stay with the account.
        for draft in drafts where draft.account == id { dropAttachments(draft.message.attachments) }
        drafts.removeAll { $0.account == id }
        writeDrafts()
        watchers.removeValue(forKey: id)?.cancel()
        live.remove(id)
        Keychain.delete(for: id)
        // Again once forgotten: a token refresh finishing before then may have saved a rotated one.
        Task { await OAuth.forget(id); Keychain.delete(for: id) }
        passwords[id] = nil
        accounts.removeAll { $0.id == id }
        db.removeAccount(id)
        messages.removeAll { $0.accountID == id }
        folders.removeAll { $0.account == id }
        bodies = bodies.filter { !$0.key.hasPrefix(id + "/") }
        errors[id] = nil
        if selectedAccount == id { selectedAccount = nil }
        outbox = db.outbox()
        save()
    }

    /// App passwords, read from the keychain once per session and off the
    /// main thread: if macOS asks whether Inbox may read them, the window
    /// keeps working while it waits for an answer. The read itself is kept, so
    /// callers arriving meanwhile wait for it instead of asking again, and a
    /// refused or missing item isn't asked for on every connection.
    private var passwords: [String: Task<String?, Never>] = [:]

    /// For an OAuth account: a fresh access token, from the refresh token in the keychain.
    /// Throws when that refresh fails.
    private func secret(_ id: String) async throws -> String? {
        let read = passwords[id] ?? Task.detached { Keychain.password(for: id) }
        passwords[id] = read
        guard let secret = await read.value else { return nil }
        // Removed: nothing, not its refresh token as a password.
        guard let account = accounts.first(where: { $0.id == id }) else { return nil }
        guard account.oauth != nil else { return secret }
        return try await OAuth.accessToken(for: account, refreshToken: secret)
    }

    private func password(_ id: String) async -> String? { try? await secret(id) }

    /// Which sign-ins failed, and whether for good: `refused` OAuth accounts show Sign in again.
    private(set) var refusals = SignInRefusals()

    /// Whether a failed sign-in is for good, so nothing should try again until the account signs in
    /// again. A refused OAuth token is dropped first, and the fresh one gets a try.
    private func refusedForGood(_ account: Account, _ error: Error, token: String?) async -> Bool {
        switch refusals.judge(account, error, token: token ?? "") {
        case .passing: return false
        case .retry: await OAuth.dropAccessToken(account.id, token: token ?? ""); return false
        case .forGood: return true
        }
    }

    /// What the account says once its sign-in is refused for good.
    private func refusal(_ account: Account, _ error: Error) -> String { SignInRefusals.text(account, error) }

    private func save() {
        guard !Self.demo else { return }
        if let data = try? JSONEncoder().encode(accounts) { UserDefaults.standard.set(data, forKey: Self.accountsKey) }
    }

    // MARK: Mail

    /// The newest 50 of every inbox, side by side.
    func refresh() async {
        guard !refreshing, !Self.demo else { lastRefresh = Date(); return }
        refreshing = true
        defer { refreshing = false; lastRefresh = Date() }
        await withTaskGroup(of: Void.self) { group in
            for account in accounts {
                group.addTask {
                    await self.refresh(account)
                    // Sent too, so your own replies are in conversations.
                    if let sent = await self.folder(.sent, of: account.id) { await self.refresh(account, mailbox: sent.name) }
                }
            }
        }
        await prefetchCodes()
    }

    /// One account's mailbox, on a connection of its own: the newest 500
    /// of the inbox (200 elsewhere) the first time, then the newest 50 (new
    /// mail, read and flag changes, deletions), merged into what's kept.
    /// The inbox's refresh lists the folders too.
    func refresh(_ account: Account, mailbox: String = "INBOX") async {
        // One at a time per mailbox: two overlapping ones could undo each other's
        // new mail (and announce it twice). A call while one runs means "once more after".
        let key = "\(account.id)/\(mailbox)"
        if inFlight[key] != nil { inFlight[key] = true; return }
        inFlight[key] = false
        repeat {
            inFlight[key] = false
            await refreshOnce(account, mailbox: mailbox)
        } while inFlight[key] == true
        inFlight[key] = nil
    }
    /// Mailbox key → asked again while running.
    private var inFlight: [String: Bool] = [:]
    /// Any mailbox being fetched, e.g. a new account's first fill: an empty list then says so.
    var fetching: Bool { refreshing || !inFlight.isEmpty }

    private func refreshOnce(_ account: Account, mailbox: String) async {
        var used: String?
        do {
            guard let password = try await secret(account.id) else {
                errors[account.id] = "No app password in the keychain."
                log.error("refresh \(account.providerID, privacy: .public): no password")
                return
            }
            used = password
            let started = Date()
            let known = Set(messages.filter { $0.accountID == account.id && $0.mailbox == mailbox }.map(\.id))
            let first = db.count(account: account.id, mailbox: mailbox) == 0
            // The first fill comes in growing pages, newest first, so the list fills at once and never looks stuck.
            let pages = first ? (mailbox == "INBOX" ? [50, 200, 500] : [50, 200]) : [50]
            try await Self.fetchList(account, password: password, mailbox: mailbox, pages: pages, listFolders: mailbox == "INBOX") { fetched in
                // Removed meanwhile: its mail stays gone.
                guard self.account(account.id) != nil else { return }
                log.info("refresh \(account.providerID, privacy: .public): \(fetched.list.count) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
                errors[account.id] = nil
                refusals.signedIn(account.id)
                if let validity = fetched.uidValidity, db.resetIfChanged(account: account.id, mailbox: mailbox, uidValidity: validity) {
                    log.info("uidvalidity changed for a mailbox: cache reset")
                    bodies = bodies.filter { !$0.key.hasPrefix("\(account.id)/\(mailbox)/") }
                }
                let list = fetched.list.filter { !takingOut.contains($0.id) && !justTouched($0.id) }
                db.upsert(list)
                // The window fetched runs from its lowest UID to the newest; what's
                // missing inside it was deleted or moved on the server.
                let gone = db.deleteMissing(account: account.id, mailbox: mailbox, from: fetched.list.map(\.uid).min() ?? 0, present: Set(fetched.list.map(\.uid)))
                log.info("refresh merge: \(fetched.list.count) fetched, \(gone) gone, first \(first)")
                if let listed = fetched.folders {
                    db.saveFolders(listed, account: account.id)
                    folders = db.folders()
                }
                reloadMessages()
                updateSearch()
            }
            lastRefresh = Date()
            if mailbox == "INBOX" {
                let news = Announce.news(known: known, now: messages.filter { $0.accountID == account.id && $0.mailbox == "INBOX" })
                let unsorted = news.filter { !applyRules(to: $0) }
                if !unsorted.isEmpty { Task { await announce(unsorted) } }
            }
        } catch {
            let forGood = await refusedForGood(account, error, token: used)
            log.error("refresh \(account.providerID, privacy: .public): \(OAuth.loggable(error), privacy: .public)\(forGood ? " (sign-in refused)" : "") \(String(describing: error), privacy: .private)")
            // A dropped OAuth token: again at once, with a fresh one.
            if !forGood, IMAPError.refusesSignIn(error) { inFlight["\(account.id)/\(mailbox)"] = true; return }
            errors[account.id] = forGood ? refusal(account, error) : error.localizedDescription
        }
    }

    // MARK: Codes and notifications

    /// Settings › Codes; read when needed, so a change applies at once.
    private func setting(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    /// New mail: its text is fetched (not marked read) to look for a code.
    /// A code goes to the notch and a notification with Copy; other mail
    /// gets a plain notification.
    private func announce(_ news: [MessageSummary]) async {
        for m in news.prefix(10) {
            if setting("findCodes", true), bodies[m.id] == nil, db.body(of: m) == nil { await loadBody(m, markSeen: false) }
            let name = account(m.accountID)?.provider.name ?? ""
            let vip = screener.isVIP(m.from.email)
            if setting("findCodes", true), let code = code(for: m) {
                guard focus?.notifies(account: m.accountID, isVIP: vip, isCode: true) ?? true else { continue }
                if setting("codesAtNotch", false), !(focus?.darkIsland ?? false) {
                    Island.shared.present(.init(messageID: m.id, sender: m.from.display, account: name,
                                                mark: account(m.accountID)?.provider.mark ?? "", code: code))
                }
                if setting("notifyCodes", true), notifyLevel(m.accountID) != .off {
                    Notifier.code(code, in: m, account: name, showCode: setting("codeInNotification", true))
                }
                // The experiment: on to the iPhone as an iMessage to yourself. Never in demo mode.
                if CodeForwarder.on, !Self.demo, let problem = CodeForwarder.send(CodeForwarder.text(code: code, sender: m.from.display, site: Leaks.site(realSender(m)))) {
                    notice = String(format: "Couldn't forward the code: %@".ui, problem.ui)
                }
            } else if setting("notifyMail", true), verdict(m) == .yes,
                      focus?.notifies(account: m.accountID, isVIP: vip, isCode: false) ?? true,
                      notifyLevel(m.accountID) == .all || (notifyLevel(m.accountID) == .vips && vip) {
                Notifier.mail(m, account: name)
            }
        }
    }

    /// Copies a code, hidden from clipboard managers and gone after 90 s;
    /// with "Delete after copying" on, the mail goes to Trash.
    func copyCode(_ code: String, from id: String) {
        // Written "591 204" or "4821-9037"; pasted into one field as digits.
        Clipboard.copyConcealed(code.filter { $0 != " " && $0 != "-" })
        Notifier.withdraw(id)
        // Delete after use, as Apple does: to Trash (never for good), a little later,
        // so the code can be pasted first and the mail doesn't vanish while it's read.
        guard setting("deleteAfterCopy", false), let m = messages.first(where: { $0.id == id }), !deletesForGood(m) else { return }
        notice = "Code copied. The mail goes to Trash in 20 seconds.".ui
        Task {
            try? await Task.sleep(for: .seconds(20))
            if let still = messages.first(where: { $0.id == id }) { delete(still) }
        }
    }

    func delete(id: String) {
        Notifier.withdraw(id)
        if let m = messages.first(where: { $0.id == id }) { if deletesForGood(m) { reveal(id); requestDelete(m) } else { delete(m) } }
    }

    /// Brings the window forward on a message, from the notch or a notification.
    func reveal(_ id: String) {
        NSApp.activate()
        NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        // Show the folder it's in, so the list holds it.
        if let m = messages.first(where: { $0.id == id }) {
            filter = ""
            if let role = folders.first(where: { $0.account == m.accountID && $0.name == m.mailbox })?.role ?? (m.mailbox == "INBOX" ? .inbox : nil) {
                place = .role(role)
            } else {
                selectedAccount = m.accountID
                place = .folder("\(m.accountID)/\(m.mailbox)")
            }
        }
        Task { await open(id) }
    }

    /// The notch's buttons act through the store.
    private func wireIsland() {
        Island.shared.copy = { [weak self] item in self?.copyCode(item.code, from: item.messageID) }
        Island.shared.show = { [weak self] item in self?.reveal(item.messageID) }
        Island.shared.delete = { [weak self] item in self?.delete(id: item.messageID) }
    }

    /// The newest `pages.last` mails, in growing pages on one connection:
    /// `merge` gets everything so far after each page, the folders with the first.
    nonisolated private static func fetchList(_ account: Account, password: String, mailbox: String, pages: [Int], listFolders: Bool,
                                              merge: @MainActor (_ fetched: (list: [MessageSummary], uidValidity: UInt32?, folders: [Folder]?)) -> Void) async throws {
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            let folders = listFolders ? try await client.folders(account: account.id) : nil
            let total = try await client.select(mailbox)
            let validity = await client.uidValidity
            var first = true
            try await client.fetchRecent(pages: pages, total: total, accountID: account.id) { list in
                await merge((list, validity, first ? folders : nil))
                first = false
            }
            await client.logout()
        } catch {
            await client.close()
            throw error
        }
    }

    // MARK: Archive, delete, flag, move

    /// Runs `change` on the message's mailbox in a connection of its own.
    @discardableResult
    private func onServer<T: Sendable>(_ m: MessageSummary, _ change: @escaping @Sendable (IMAPClient) async throws -> T) async throws -> T {
        try await onServer(account: m.accountID, mailbox: m.mailbox, change)
    }

    private func onServer<T: Sendable>(account id: String, mailbox: String, _ change: @escaping @Sendable (IMAPClient) async throws -> T) async throws -> T {
        guard let account = account(id), let password = await password(account.id) else {
            throw IMAPError.badInput("The account or its app password is gone.")
        }
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select(mailbox)
            let result = try await change(client)
            await client.logout()
            return result
        } catch {
            await client.close()
            throw error
        }
    }

    /// Takes the message out of the list at once and moves the selection
    /// on to the next; puts it back if the server says no.
    /// A mail just archived, trashed or moved, not yet on the server: Undo (⌘Z, or the toast) brings it back.
    struct Removal: Identifiable { let id = UUID(); let message: MessageSummary; let what: String }
    private(set) var removal: Removal?
    @ObservationIgnored private var undone: Set<UUID> = []
    /// As on the iPhone: long enough to change your mind, short enough that the server is soon in step.
    static let removalSeconds: Double = 5

    /// Back where it was, before the server heard of it.
    func undoRemoval() {
        guard let r = removal else { return }
        removal = nil
        undone.insert(r.id)
        takingOut.remove(r.message.id)
        db.upsert([r.message])
        reloadMessages()
        Task { await open(r.message.id) }
    }

    private func takeOut(_ m: MessageSummary, what: String, change: @escaping @Sendable (IMAPClient) async throws -> Void) {
        let list = visibleMessages
        if selectedMessage == m.id, let i = list.firstIndex(where: { $0.id == m.id }) {
            let next = list.indices.contains(i + 1) ? list[i + 1] : (i > 0 ? list[i - 1] : nil)
            selectedMessage = nil
            if let next { Task { await open(next.id) } }
        }
        db.remove(m)
        takingOut.insert(m.id)
        reloadMessages()
        let r = Removal(message: m, what: what)
        removal = r
        Task {
            // The undo seconds first; if Inbox quits before, the mail simply stays where it was.
            try? await Task.sleep(for: .seconds(Self.removalSeconds))
            if removal?.id == r.id { removal = nil }
            guard undone.remove(r.id) == nil else { return }
            // One connection at a time per account, everything waiting on the same one (see ServerLane).
            lane.add(Pending(message: m, change: change), lane: m.accountID) { [weak self] batch in await self?.carryOut(batch) }
        }
    }

    private struct Pending { let message: MessageSummary; let change: @Sendable (IMAPClient) async throws -> Void }
    @ObservationIgnored private let lane = ServerLane<Pending>()

    /// The removals waiting for one account, a connection per folder they are in; back if the server says no.
    private func carryOut(_ batch: [Pending]) async {
        for (mailbox, group) in Dictionary(grouping: batch, by: \.message.mailbox) {
            let changes = group.map(\.change)
            do {
                try await onServer(account: group[0].message.accountID, mailbox: mailbox) { client in for change in changes { try await change(client) } }
            } catch {
                for p in group { takingOut.remove(p.message.id); db.upsert([p.message]) }
                reloadMessages()
                notice = "Couldn't do that: \(error.localizedDescription)"
                continue
            }
            // A refresh that started before the server moved them may still bring them back; out a little longer.
            let ids = group.map(\.message.id)
            Task { try? await Task.sleep(for: .seconds(10)); for id in ids { takingOut.remove(id) } }
        }
    }

    /// Mail you archived, deleted or moved while the server is still doing
    /// it: a refresh in between mustn't show it again.
    @ObservationIgnored private var takingOut: Set<String> = []

    func archive(_ m: MessageSummary) {
        guard let target = folder(.archive, of: m.accountID), target.name != m.mailbox else {
            notice = "This account has no Archive folder."
            return
        }
        takeOut(m, what: "Archived".ui) { try await $0.move(uid: m.uid, to: target.name) }
    }

    /// To Trash; in Trash already, or with no Trash, gone for good
    /// (the view asks first: `deletesForGood`).
    func delete(_ m: MessageSummary) {
        if let trash = folder(.trash, of: m.accountID), trash.name != m.mailbox {
            takeOut(m, what: "Moved to Trash".ui) { try await $0.move(uid: m.uid, to: trash.name) }
        } else {
            takeOut(m, what: "Deleted".ui) { try await $0.deletePermanently(uid: m.uid) }
        }
    }

    /// Block Sender: nothing more from this address is shown, and what's there goes to the
    /// Trash at once, one connection per folder rather than per mail.
    func block(_ m: MessageSummary) {
        let email = m.from.email.lowercased()
        screen(email, .no)
        let from = messages.filter { $0.from.email.lowercased() == email && !deletesForGood($0) }
        if from.contains(where: { $0.id == selectedMessage }) { selectedMessage = nil }
        for m in from { db.remove(m); takingOut.insert(m.id) }
        reloadMessages()
        notice = String(format: "Blocked %@. %lld mails moved to the Trash.".ui, email, from.count)
        for (_, group) in Dictionary(grouping: from, by: { "\($0.accountID)\u{1}\($0.mailbox)" }) {
            guard let first = group.first, let trash = folder(.trash, of: first.accountID) else { continue }
            let uids = group.map(\.uid)
            Task {
                do {
                    try await onServer(first) { client in for uid in uids { try await client.move(uid: uid, to: trash.name) } }
                } catch {
                    db.upsert(group)
                    reloadMessages()
                    notice = "Couldn't move them all to the Trash: \(error.localizedDescription)"
                }
                try? await Task.sleep(for: .seconds(10))
                for m in group { takingOut.remove(m.id) }
            }
        }
    }

    func deletesForGood(_ m: MessageSummary) -> Bool {
        guard let trash = folder(.trash, of: m.accountID) else { return true }
        return trash.name == m.mailbox
    }

    func move(_ m: MessageSummary, to target: Folder) {
        guard target.name != m.mailbox else { return }
        takeOut(m, what: String(format: "Moved to %@".ui, target.display)) { try await $0.move(uid: m.uid, to: target.name) }
    }

    /// Read ↔ unread, here at once and then on the server; undone here if the server says no.
    func toggleSeen(_ m: MessageSummary) {
        let seen = !m.seen
        db.setSeen(m, seen); touched[m.id] = Date()
        reloadMessages()
        Task {
            do {
                try await onServer(m) { try await $0.markSeen(uid: m.uid, seen) }
            } catch {
                db.setSeen(m, !seen)
                reloadMessages()
                notice = "Couldn't mark it \(seen ? "read" : "unread"): \(error.localizedDescription)"
            }
        }
    }

    func toggleFlag(_ m: MessageSummary) {
        let on = !m.flagged
        db.setFlagged(m, on); touched[m.id] = Date()
        reloadMessages()
        Task {
            do {
                try await onServer(m) { try await $0.setFlagged(uid: m.uid, on) }
            } catch {
                db.setFlagged(m, !on)
                reloadMessages()
                notice = "Couldn't flag it: \(error.localizedDescription)"
            }
        }
    }

    /// The folders a message could be moved to: its account's, not its own.
    func moveTargets(for m: MessageSummary) -> [Folder] {
        folders.filter { $0.account == m.accountID && $0.name != m.mailbox }
            .sorted { ($0.role == nil ? 1 : 0, $0.display) < ($1.role == nil ? 1 : 0, $1.display) }
    }

    // MARK: Real time

    private(set) var offline = false
    private var pathMonitor: NWPathMonitor?

    /// Starts the watchers and keeps them right across sleep, wake and
    /// network changes. Called once, after the first refresh.
    func goLive() {
        guard !Self.demo else { live = Set(accounts.map(\.id)); return }
        startWatching()
        startSending()
        // Accounts from before this asked in context: ask now (a no-op once answered).
        if !accounts.isEmpty { Task { _ = await Notifier.ask() } }
        startFullSync()
        wireIsland()
        guard pathMonitor == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopWatching() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartWatching() }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                if up, self.offline { self.offline = false; self.restartWatching() }
                if !up, !self.offline { self.offline = true; self.stopWatching() }
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private var watchers: [String: Task<Void, Never>] = [:]
    /// Accounts whose server is telling Inbox about new mail as it comes.
    private(set) var live: Set<String> = []

    /// One watcher per account that hasn't got one.
    func startWatching() {
        log.info("startWatching: \(self.accounts.count) accounts, \(self.watchers.count) running")
        for account in accounts where watchers[account.id] == nil {
            watchers[account.id] = Task { await self.watch(account) }
        }
    }

    func stopWatching() {
        watchers.values.forEach { $0.cancel() }
        watchers = [:]
        live = []
    }

    /// After sleep or a network change every connection is suspect: start over.
    func restartWatching() {
        stopWatching()
        startWatching()
        Task { await refresh() }
    }

    /// Keeps a connection open in IDLE and fetches the list whenever the
    /// server reports a change. Servers without IDLE are asked every 2
    /// minutes instead. Dropped connections, refused commands and a server's
    /// bad moment come back after 5 s, doubling up to 5 minutes; only a sign-in
    /// refused for good stops it, so a wrong password isn't tried over and over
    /// until the provider locks the account.
    private func watch(_ account: Account) async {
        var backoff: Double = 5
        log.info("watch \(account.providerID, privacy: .public): start")
        while !Task.isCancelled {
            let client = account.client()
            var used: String?
            do {
                guard let password = try await secret(account.id) else {
                    log.error("watch \(account.providerID, privacy: .public): no password")
                    if !Task.isCancelled { watchers[account.id] = nil }
                    return
                }
                used = password
                try await client.connect()
                try await client.login(user: account.username, password: password)
                refusals.signedIn(account.id)
                if try await client.capabilities().contains("IDLE") {
                    _ = try await client.select()
                    live.insert(account.id)
                    log.info("watch \(account.providerID, privacy: .public): idling")
                    // Back after a failure: what came meanwhile, and a stale warning goes.
                    if backoff > 5 { Task { await self.refresh(account) } }
                    backoff = 5
                    // Stopped (account removed, sleep): drop the connection now, not when IDLE next answers.
                    try await withTaskCancellationHandler {
                        while !Task.isCancelled {
                            if try await client.idle() {
                                log.info("watch \(account.providerID, privacy: .public): change")
                                await refresh(account)
                                await prefetchCodes()
                            }
                        }
                    } onCancel: { Task { await client.close() } }
                } else {
                    await client.logout()
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(120))
                        await refresh(account)
                        await prefetchCodes()
                    }
                }
            } catch is CancellationError {
                log.info("watch \(account.providerID, privacy: .public): stopped")
            } catch {
                if await refusedForGood(account, error, token: used) {
                    log.error("watch \(account.providerID, privacy: .public): sign-in refused, stopped: \(OAuth.loggable(error), privacy: .public) \(String(describing: error), privacy: .private)")
                    errors[account.id] = refusal(account, error)
                    live.remove(account.id)
                    await client.close()
                    // Adding the account again starts a new watcher.
                    if !Task.isCancelled { watchers[account.id] = nil }
                    return
                }
                // Dropped or timed out: try again shortly.
                log.error("watch \(account.providerID, privacy: .public): \(OAuth.loggable(error), privacy: .public); retry in \(backoff)s \(String(describing: error), privacy: .private)")
            }
            live.remove(account.id)
            await client.close()
            if Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(backoff * 2, 300)
        }
    }

    // MARK: Sending

    private(set) var outbox: [OutboxItem] = []
    /// Being handed to the server right now: past the point Undo can reach.
    private(set) var sending: Set<String> = []
    /// The compose window, when one is open.
    var composing: ComposeRequest?
    /// Mails being written, each in its own window (as Apple Mail), so the inbox stays usable beside them.
    /// `composing` is how everything asks for one; the main window hands it on to a window here.
    @ObservationIgnored var composeWindows: [UUID: ComposeRequest] = [:]
    private var sender: Task<Void, Never>?

    /// Seconds a sent mail waits in the Outbox, so Undo can take it back.
    var undoSeconds: Double {
        UserDefaults.standard.object(forKey: "undoSendSeconds") as? Double ?? 10
    }

    /// Who you are when writing from an account: the Mac's full name.
    func me(_ account: Account) -> Address { Address(name: NSFullUserName(), email: account.email) }

    /// Answers an invitation: a REPLY to the organizer, through the Outbox
    /// (so Undo works). Remembered per event and change, on this Mac.
    func answer(_ invite: Invitation, in m: MessageSummary, with answer: Invitation.Answer) {
        guard let account = account(m.accountID), let organizer = invite.organizer else { return }
        let me = me(account)
        let verb = switch answer { case .accepted: "Accepted"; case .tentative: "Tentative"; case .declined: "Declined" }
        let who = me.name.isEmpty ? me.email : me.name
        let said = switch answer { case .accepted: "accepted"; case .tentative: "tentatively accepted"; case .declined: "declined" }
        var reply = OutgoingMessage(from: me, to: [organizer], subject: "\(verb): \(invite.title)",
                                    body: "\(who) has \(said) this invitation.", inReplyTo: m.messageID.isEmpty ? nil : m.messageID,
                                    references: m.messageID.isEmpty ? [] : [m.messageID])
        reply.calendarReply = invite.reply(from: me, answer: answer)
        do {
            try queue(reply, account: account)
            UserDefaults.standard.set(answer.rawValue, forKey: Self.answerKey(invite))
        } catch {
            notice = error.localizedDescription
        }
    }

    /// Other times for a meeting: a COUNTER for the first (Outlook and Teams
    /// offer to accept it), all of them in the text. Through the Outbox.
    func proposeTimes(_ invite: Invitation, from accountID: String, inReplyTo: String?, starts: [Date], length: TimeInterval, comment: String) {
        guard let account = account(accountID), let organizer = invite.organizer, let first = starts.first else { return }
        let me = me(account)
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).hour().minute()
        let zone = TimeZone.current.abbreviation() ?? TimeZone.current.identifier
        let list = starts.enumerated().map { i, d in
            invite.allDay ? "\(i + 1). \(d.formatted(.dateTime.weekday(.wide).day().month(.wide)))"
                          : "\(i + 1). \(d.formatted(style)) – \(d.addingTimeInterval(length).formatted(date: .omitted, time: .shortened)) (\(zone))"
        }
        let who = me.name.isEmpty ? me.email : me.name
        var text = "\(who) proposes \(starts.count == 1 ? "a new time" : "other times") for \u{201C}\(invite.title)\u{201D}:\n\n" + list.joined(separator: "\n")
        let note = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { text += "\n\n" + note }
        var mail = OutgoingMessage(from: me, to: [organizer], subject: "New Time Proposed: \(invite.title)", body: text,
                                   inReplyTo: inReplyTo, references: inReplyTo.map { [$0] } ?? [])
        mail.calendarReply = invite.counter(from: me, start: first, end: first.addingTimeInterval(length), comment: note)
        do { try queue(mail, account: account) } catch { notice = error.localizedDescription }
    }

    // MARK: Safety

    @ObservationIgnored private var phishingSigns: [String: [String]] = [:]

    /// The sender iCloud's Hide My Email relayed this for, when it vouched for them.
    /// The real sender behind Hide My Email: from the mail's checks, else read from the relay address itself
    /// (older mails were kept without the checks).
    func relayed(_ m: MessageSummary) -> String? { bodies[m.id]?.auth?.relayedFrom ?? HideMyEmail.sender(of: m.from.email) }

    /// Who really sent it: the relayed sender, else From.
    func realSender(_ m: MessageSummary) -> String { relayed(m) ?? m.from.email }

    /// Signs the mail pretends to be someone else; worked out once per mail.
    func phishing(_ m: MessageSummary) -> [String] {
        if genuine.contains(m.from.email.lowercased()) { return [] }
        if let known = phishingSigns[m.id] { return known }
        guard let body = bodies[m.id] else { return [] }
        // A Hide My Email relay address isn't the sender: judge the one iCloud checked.
        let from = relayed(m).map { Address(name: m.from.name, email: $0) } ?? m.from
        let signs = Phishing.check(from: from, html: body.html, text: body.text)
        phishingSigns[m.id] = signs
        return signs
    }

    /// Senders you left, and when: the button then says so.
    private(set) var unsubscribed: [String: Date] = (UserDefaults.standard.dictionary(forKey: "unsubscribed") as? [String: Date]) ?? [:]

    /// Leaves the list the way it asks: one POST (RFC 8058, no page, no
    /// cookies), else a mail through the Outbox, else its page in the browser.
    func unsubscribe(_ m: MessageSummary) {
        guard let how = bodies[m.id]?.unsubscribe, let account = account(m.accountID) else { return }
        let key = m.from.email.lowercased()
        func done() {
            unsubscribed[key] = Date()
            UserDefaults.standard.set(unsubscribed, forKey: "unsubscribed")
        }
        if let url = how.oneClick {
            Task {
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.httpMethod = "POST"
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.setValue("Inbox", forHTTPHeaderField: "User-Agent")
                request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
                let session = URLSession(configuration: .ephemeral)
                defer { session.finishTasksAndInvalidate() }
                if let (_, response) = try? await session.data(for: request), let code = (response as? HTTPURLResponse)?.statusCode, code < 400 {
                    done()
                    notice = "Unsubscribed from \(m.from.display)."
                } else if let page = how.web {
                    LinkOpener.open(page)
                } else {
                    notice = "\(Leaks.site(m.from.email)) didn't take the request. Try again later."
                }
            }
        } else if let url = how.mail, let mailto = Mailto(url) {
            let mail = OutgoingMessage(from: me(account), to: mailto.to, subject: mailto.subject.isEmpty ? "unsubscribe" : mailto.subject,
                                       body: mailto.body.isEmpty ? "unsubscribe" : mailto.body)
            do { try queue(mail, account: account); done(); notice = "Unsubscribe mail is in the Outbox." }
            catch { notice = error.localizedDescription }
        } else if let page = how.web {
            // Only their page knows whether it worked: not marked as left until it shows.
            LinkOpener.open(page)
            notice = String(format: "Finish on %@'s page; Inbox can't tell from here whether it worked.".ui, Leaks.site(m.from.email))
        }
    }

    /// A mail about something you did (a booking, order, payment, sign-in), not a list you could leave.
    func transactional(_ m: MessageSummary) -> Bool {
        guard let body = bodies[m.id] else { return false }
        let booked = scan("bookings", m.id, body.text, body.html, empty: [Reservation]()) {
            let found = body.html.map(Reservations.find(inHTML:)) ?? []
            return found.isEmpty ? Reservations.flights(inText: body.text) : found
        }
        return Transactional.check(subject: m.subject, found: !booked.isEmpty || body.calendar != nil || code(for: m) != nil)
    }

    /// Senders whose mail loads its images by itself ("Always Load Images from …"). Tracking pixels stay out.
    private(set) var imageSenders: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "imageSenders") ?? [])


    /// This mail's images may load: asked for once, or its sender is always allowed.
    func imagesAllowed(_ id: String) -> Bool {
        remoteAllowed.contains(id) || (!imageSenders.isEmpty && message(id).map(imagesFrom) == true)
    }

    /// Both ways a sender can show: the real one behind Hide My Email (known once a mail's checks are read)
    /// and the From address. Older mails kept without those checks show only the relay address, so one alone
    /// missed them.
    private func senderKeys(_ m: MessageSummary) -> Set<String> {
        Set([realSender(m), m.from.email].map { $0.lowercased() }.filter { !$0.isEmpty })
    }

    /// This mail's sender is one whose images always load.
    func imagesFrom(_ m: MessageSummary) -> Bool { !imageSenders.isDisjoint(with: senderKeys(m)) }

    /// Always (or no longer) load images from this mail's sender, under every address it shows.
    func loadImages(from m: MessageSummary, _ on: Bool = true) {
        if on { imageSenders.formUnion(senderKeys(m)) } else { imageSenders.subtract(senderKeys(m)) }
        UserDefaults.standard.set(Array(imageSenders), forKey: "imageSenders")
    }

    /// Senders you said are genuine: no phishing warning for them again.
    private(set) var genuine: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "genuineSenders") ?? [])

    func trust(_ email: String, _ on: Bool = true) {
        if on { genuine.insert(email.lowercased()) } else { genuine.remove(email.lowercased()) }
        UserDefaults.standard.set(Array(genuine), forKey: "genuineSenders")
    }

    static func answerKey(_ i: Invitation) -> String { "answered.\(i.uid).\(i.sequence)" }

    /// Queues a mail; it goes once the undo delay has passed, or at `at`
    /// (Send Later: while Inbox is open then, there's no server to send it).
    func queue(_ message: OutgoingMessage, account: Account, at: Date? = nil, followUp days: Int? = nil) throws {
        try message.validate()
        db.enqueue(OutboxItem(account: account.id, message: message, sendAfter: at ?? Date().addingTimeInterval(undoSeconds)))
        outbox = db.outbox()
        if let days, days > 0 {
            followUps[message.messageID] = FollowUp(due: (at ?? Date()).addingTimeInterval(TimeInterval(days) * 86_400), subject: message.subject,
                                                    to: message.to.first?.display ?? message.recipients.first ?? "")
            Self.save(followUps, "followUps")
        }
    }

    // MARK: Screener, VIPs, rules (Settings › Rules & VIPs; kept on this Mac)

    private(set) var screener: Screener = MailStore.load("screener") ?? {
        let fresh = Screener()
        MailStore.save(fresh, "screener")   // `since` is when it was first switched on, kept
        return fresh
    }()
    private(set) var rules: [MailRule] = MailStore.load("rules") ?? []
    /// Lowercased sender → oldest mail kept; addresses you've written to and your own.
    @ObservationIgnored private var firstSeen: [String: Date] = [:]
    @ObservationIgnored private var knownPeople: Set<String> = []

    /// nil while the sender waits in the Screener.
    func verdict(_ m: MessageSummary) -> Screener.Verdict? {
        let v = screener.verdict(for: m.from.email, firstSeen: firstSeen[m.from.email.lowercased()], known: knownPeople)
        return v == nil && !screenOn ? .yes : v
    }

    /// Senders waiting, one each.
    var waitingSenders: Int {
        Set(messages.filter { isIn($0, .screener) && (selectedAccount == nil || $0.accountID == selectedAccount) }.map { $0.from.email.lowercased() }).count
    }
    var hasFeed: Bool { screener.verdicts.values.contains(.feed) }

    /// Your answer for a sender; nil forgets it, so they're screened again.
    func screen(_ email: String, _ verdict: Screener.Verdict?) {
        screener.verdicts[email.lowercased()] = verdict
        Self.save(screener, "screener")
    }

    func toggleVIP(_ email: String) {
        let e = email.lowercased()
        if screener.vips.contains(e) { screener.vips.remove(e) } else { screener.vips.insert(e) }
        Self.save(screener, "screener")
    }

    /// Since now: new senders from here on are screened, everyone before is known.
    func restartScreener() {
        screener.since = Date()
        Self.save(screener, "screener")
    }

    func saveRules(_ rules: [MailRule]) {
        self.rules = rules
        Self.save(rules, "rules")
    }

    // MARK: Export (Settings › Your data)

    /// Mails written so far, of how many; nil when no export runs.
    private(set) var exporting: (done: Int, total: Int)?
    @ObservationIgnored private var exporter: Task<Void, Never>?

    /// Every folder kept on this Mac, fetched whole from the server, as
    /// <folder>/<account>/<folder name>.mbox: what Apple Mail and Thunderbird import.
    func exportAll(to folder: URL) {
        guard exporter == nil else { return }
        let jobs = accounts.flatMap { a in db.mailboxes(account: a.id).map { (account: a, mailbox: $0, mails: db.envelopes(account: a.id, mailbox: $0)) } }
        let total = jobs.reduce(0) { $0 + $1.mails.count }
        exporting = (0, total)
        exporter = Task {
            var done = 0, written = 0, failed: [String] = []
            for job in jobs where !Task.isCancelled {
                var name = folders.first { $0.account == job.account.id && $0.name == job.mailbox }?.display ?? job.mailbox
                // Work/Receipts and Personal/Receipts: the full path, so one file doesn't replace the other.
                if folders.filter({ $0.account == job.account.id && $0.display == name }).count > 1 {
                    name = job.mailbox.replacingOccurrences(of: "/", with: " › ")
                }
                let client = job.account.client()
                defer { Task { await client.close() } }
                do {
                    guard let password = await password(job.account.id) else { throw IMAPError.badInput("No app password in the keychain.") }
                    let dir = folder.appendingPathComponent(MIME.safeFileName(job.account.email), isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent(MIME.safeFileName(name) + ".mbox")
                    FileManager.default.createFile(atPath: file.path, contents: nil)
                    let out = try FileHandle(forWritingTo: file)
                    defer { try? out.close() }
                    try await client.connect()
                    try await client.login(user: job.account.username, password: password)
                    _ = try await client.select(job.mailbox)
                    for start in stride(from: 0, to: job.mails.count, by: 50) where !Task.isCancelled {
                        let batch = job.mails[start..<min(start + 50, job.mails.count)]
                        let raws = try await client.wholeMessages(uids: batch.map(\.uid))
                        for m in batch {
                            if let raw = raws[m.uid] { try out.write(contentsOf: Mbox.entry(raw, from: m.from, date: m.date)); written += 1 }
                        }
                        done += batch.count
                        exporting = (done, total)
                    }
                    await client.logout()
                } catch {
                    failed.append("\(job.account.email) › \(name)")
                    log.error("export failed: \(String(describing: error), privacy: .public)")
                }
            }
            notice = Task.isCancelled ? "Export stopped; what was written is in \(folder.lastPathComponent)."
                : failed.isEmpty ? "Exported \(written) mails to \(folder.lastPathComponent)."
                : "Exported to \(folder.lastPathComponent), except \(failed.joined(separator: ", "))."
            exporting = nil
            exporter = nil
        }
    }

    func cancelExport() { exporter?.cancel() }

    // MARK: Focus (Settings › Focus; kept on this Mac)

    private(set) var focusProfiles: [FocusProfile] = MailStore.load("focusProfiles") ?? FocusProfile.defaults
    /// The profile's id; "" for none.
    private(set) var focusID: String = UserDefaults.standard.string(forKey: "focus") ?? ""
    var focus: FocusProfile? { focusProfiles.first { $0.id == focusID } }

    func setFocus(_ id: String) {
        focusID = focusProfiles.contains { $0.id == id } ? id : ""
        UserDefaults.standard.set(focusID, forKey: "focus")
        if let id = selectedAccount, !(focus?.shows(account: id) ?? true) { selectedAccount = nil }
    }

    func saveFocusProfiles(_ list: [FocusProfile]) {
        focusProfiles = list
        Self.save(list, "focusProfiles")
    }

    /// Accounts the Focus hides stay out of the lists and counts.
    func focusShows(_ accountID: String) -> Bool { focus?.shows(account: accountID) ?? true }

    /// The account squares in the sidebar, in order: ⌘2 is the first, ⌘3 the next (⌘1 is All).
    var pinnedAccounts: [Account] { accounts.filter { focusShows($0.id) } }

    /// Everyone to suggest in To, Cc and Bcc, best first: from the mail kept on this Mac.
    func people() -> [Address] {
        let sentBoxes = Set(accounts.compactMap { folder(.sent, of: $0.id).map { "\($0.account)/\($0.name)" } })
        let sent = messages.filter { sentBoxes.contains("\($0.accountID)/\($0.mailbox)") }
        let received = messages.filter { !sentBoxes.contains("\($0.accountID)/\($0.mailbox)") }
        let own = Set(accounts.flatMap { sendAs($0).map { $0.lowercased() } })
        return Recipients.ranked(sent: sent, received: received, own: own)
    }

    // MARK: Snippets and templates (Settings › General; kept on this Mac)

    private(set) var snippets: [Snippet] = MailStore.load("snippets") ?? []
    private(set) var templates: [MailTemplate] = MailStore.load("templates") ?? []

    func saveSnippets(_ list: [Snippet]) {
        snippets = list
        Self.save(list, "snippets")
    }

    func saveTemplates(_ list: [MailTemplate]) {
        templates = list
        Self.save(list, "templates")
    }

    /// The first matching rule's action; true when it took the mail out of the inbox's way.
    private func applyRules(to m: MessageSummary) -> Bool {
        guard let rule = rules.first(where: { $0.matches(m) }) else { return false }
        switch rule.action {
        case .archive: archive(m)
        case .markRead: if !m.seen { toggleSeen(m) }
        case .feed: screen(m.from.email, .feed)
        case .move:
            guard let target = folders.first(where: { $0.account == m.accountID && $0.display == rule.folder }) else { return false }
            move(m, to: target)
        }
        return true
    }

    enum NotifyLevel: String, CaseIterable, Identifiable {
        case all, vips, codes, off
        var id: String { rawValue }
        var title: String {
            switch self { case .all: "Every new mail"; case .vips: "VIPs and codes"; case .codes: "Codes only"; case .off: "Nothing, the badge only" }
        }
    }

    func notifyLevel(_ accountID: String) -> NotifyLevel {
        NotifyLevel(rawValue: UserDefaults.standard.string(forKey: "notify.\(accountID)") ?? "") ?? .all
    }

    // MARK: Snooze and follow-ups

    /// Message id → when it comes back. On this Mac.
    private(set) var snoozed: [String: Date] = MailStore.load("snoozed") ?? [:]
    /// Message id → when it came back, to put it on top.
    private(set) var resurfaced: [String: Date] = MailStore.load("resurfaced") ?? [:]

    struct FollowUp: Codable { var due: Date; var subject: String; var to: String }
    /// Message-ID of a mail you sent → when to remind you if nobody answered.
    private(set) var followUps: [String: FollowUp] = MailStore.load("followUps") ?? [:]

    func snooze(_ m: MessageSummary, until: Date) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
            snoozed[m.id] = until
            resurfaced[m.id] = nil
            if selectedMessage == m.id { selectedMessage = nil }
        }
        Self.save(snoozed, "snoozed"); Self.save(resurfaced, "resurfaced")
        notice = "Snoozed until \(until.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))."
    }

    func unsnooze(_ m: MessageSummary) {
        snoozed[m.id] = nil
        resurfaced[m.id] = Date()
        Self.save(snoozed, "snoozed"); Self.save(resurfaced, "resurfaced")
    }

    /// Every half minute: snoozed mail that's due comes back (with a
    /// notification), and a sent mail nobody answered in time reminds you.
    private func checkTimers() {
        let now = Date()
        for (id, until) in snoozed where until <= now {
            snoozed[id] = nil
            resurfaced[id] = now
            if let m = messages.first(where: { $0.id == id }), setting("notifyMail", true) {
                Notifier.mail(m, account: account(m.accountID)?.provider.name ?? "", title: "Back from snooze")
            }
        }
        Self.save(snoozed, "snoozed"); Self.save(resurfaced, "resurfaced")
        // Old resurfacing marks fade after a week.
        resurfaced = resurfaced.filter { $0.value > now.addingTimeInterval(-7 * 86_400) }

        let mine = Set(accounts.map { $0.email.lowercased() })
        for (id, f) in followUps {
            let answered = messages.contains { $0.inReplyTo == id && !mine.contains($0.from.email.lowercased()) }
            if answered { followUps[id] = nil; continue }
            guard f.due <= now else { continue }
            followUps[id] = nil
            Notifier.reminder("No reply yet from \(f.to)", body: f.subject.isEmpty ? "(no subject)" : f.subject)
        }
        Self.save(followUps, "followUps")
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    /// Takes a mail back out of the Outbox, if it hasn't started going.
    func undo(_ id: String) -> OutboxItem? {
        guard !sending.contains(id), let item = outbox.first(where: { $0.id == id }) else { return nil }
        db.removeFromOutbox(id)
        outbox = db.outbox()
        return item
    }

    func retry(_ id: String) {
        guard var item = outbox.first(where: { $0.id == id }) else { return }
        item.sendAfter = Date()
        item.failed = false
        db.enqueue(item)
        outbox = db.outbox()
    }

    func discard(_ id: String) {
        guard !sending.contains(id) else { return }
        dropAttachments(outbox.first { $0.id == id }?.message.attachments)
        db.removeFromOutbox(id)
        outbox = db.outbox()
    }

    /// Looks at the Outbox every second and sends what's due.
    private func startSending() {
        guard sender == nil else { return }
        sender = Task {
            while !Task.isCancelled {
                if !offline {
                    for item in outbox where !item.failed && item.sendAfter <= Date() && !sending.contains(item.id) {
                        sending.insert(item.id)
                        Task { await deliver(item) }
                    }
                }
                ticks += 1
                if ticks % 30 == 1 { checkTimers() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    @ObservationIgnored private var ticks = 0

    /// SMTP, then a copy in Sent where the server doesn't keep one. A
    /// refusal that won't change (wrong password, unknown recipient) stops
    /// and waits for the person; anything else is tried again after 30 s,
    /// doubling up to 30 minutes.
    private func deliver(_ item: OutboxItem) async {
        defer { sending.remove(item.id); outbox = db.outbox() }
        var used: String?
        do {
            // An OAuth token refresh that fails (offline, the provider's bad moment) throws: tried again later.
            guard let account = account(item.account), let password = try await secret(account.id) else {
                db.recordFailure(item.id, error: "The account or its app password is gone.", retryAt: Date(), permanent: true)
                return
            }
            used = password
            let raw = try item.message.rfc822()
            let smtp = account.smtpClient()
            try await smtp.connect()
            try await smtp.login(user: account.username, password: password)
            try await smtp.send(from: account.email, to: item.message.recipients, message: raw)
            await smtp.quit()
            db.removeFromOutbox(item.id)
            dropAttachments(item.message.attachments)
            log.info("sent via \(account.providerID, privacy: .public)")
            if !account.serverKeepsSentCopy { await fileInSent(raw, account: account, password: password) }
        } catch {
            var permanent = (error as? SMTPError)?.isPermanent ?? (error is OutgoingMessage.Problem)
            var text = error.localizedDescription
            if let account = account(item.account), account.oauth != nil, IMAPError.refusesSignIn(error) {
                // A stale access token is dropped and the mail goes again at once; only a sign-in refused for good stops it.
                guard await refusedForGood(account, error, token: used) else { await deliver(item); return }
                permanent = true
                text = refusal(account, error)
                errors[account.id] = text
            }
            let wait = min(30 * pow(2, Double(item.attempts)), 1800)
            db.recordFailure(item.id, error: text, retryAt: Date().addingTimeInterval(wait), permanent: permanent)
            log.error("send failed: \(OAuth.loggable(error), privacy: .public) \(String(describing: error), privacy: .private)")
        }
    }

    /// Filing failed is logged, not retried: the mail itself went out.
    private func fileInSent(_ raw: Data, account: Account, password: String) async {
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            if let sent = try await client.sentMailbox() { try await client.append(raw, to: sent) }
        } catch {
            log.error("filing in Sent failed: \(String(describing: error), privacy: .public)")
        }
        await client.logout()
    }

    /// The mail above (-1) or below (+1) the open one in the list, opened.
    /// With none open, ↓ opens the first.
    func step(_ delta: Int) async {
        // ↑ ↓ move one open mail: several chosen ones go back to that.
        picked = []
        let list = visibleMessages
        guard !list.isEmpty else { return }
        let next = list.firstIndex { $0.id == selectedMessage }.map { min(max($0 + delta, 0), list.count - 1) } ?? 0
        guard list[next].id != selectedMessage else { return }
        await open(list[next].id)
    }

    /// Opens a message: its body from the Mac if kept, else from the
    /// server, and marks it read in both places.
    // MARK: Several mails

    /// Mails chosen with ⌘-click or ⇧-click, as in Mail; the reader then acts on all of them.
    var picked: Set<String> = []
    private var pickAnchor: String?
    /// Select mode, as on the iPhone: a plain click ticks a mail instead of opening it.
    var selecting = false { didSet { if !selecting { picked = [] } } }
    /// The reader shows what to do with the chosen mails rather than one mail.
    var multi: Bool { selecting || picked.count > 1 }

    var pickedMessages: [MessageSummary] { visibleMessages.filter { picked.contains($0.id) } }

    /// A click on a mail in the list: ⌘ adds or removes it, ⇧ takes the range from the last one,
    /// a plain click opens just it.
    func click(_ id: String, command: Bool, shift: Bool) async {
        if selecting, !shift {
            if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
            pickAnchor = id
            return
        }
        if command {
            if picked.isEmpty, let open = selectedMessage { picked = [open] }
            if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
            pickAnchor = id
            // One left: it's simply the open mail again.
            if picked.count <= 1 {
                let only = picked.first
                picked = []
                if let only { await open(only) } else { selectedMessage = nil }
            }
            return
        }
        if shift, let anchor = pickAnchor ?? selectedMessage,
           let a = visibleMessages.firstIndex(where: { $0.id == anchor }), let b = visibleMessages.firstIndex(where: { $0.id == id }), a != b {
            picked = Set(visibleMessages[min(a, b)...max(a, b)].map(\.id))
            return
        }
        picked = []
        pickAnchor = id
        await open(id)
    }

    /// ⌘A: every mail in the list or the search results.
    func pickAll() {
        let all = visibleMessages.map(\.id)
        guard all.count > 1 || selecting else { return }
        picked = Set(all)
        pickAnchor = nil
    }

    func archivePicked() { let all = pickedMessages; picked = []; selecting = false; for m in all { archive(m) } }
    func deletePicked() { let all = pickedMessages; picked = []; selecting = false; for m in all { delete(m) } }
    func setPickedSeen(_ seen: Bool) { for m in pickedMessages where m.seen != seen { toggleSeen(m) } }
    func setPickedFlag(_ on: Bool) { for m in pickedMessages where m.flagged != on { toggleFlag(m) } }

    /// "" when there's no text yet; looked at again once its body comes.
    @ObservationIgnored private var previews: [String: String] = [:]

    /// The two lines of a mail's text the list shows, from its body here or in the database.
    func preview(_ m: MessageSummary) -> String? {
        if let p = previews[m.id], !p.isEmpty || bodies[m.id] == nil { return p.isEmpty ? nil : p }
        var p = (bodies[m.id] ?? db.body(of: m)).map { MailPreview.text($0.text) } ?? ""
        // A newsletter's text often opens with its own subject: the row shows that line already.
        if !m.subject.isEmpty, p.hasPrefix(m.subject) {
            p = String(p.dropFirst(m.subject.count)).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        }
        previews[m.id] = p
        return p.isEmpty ? nil : p
    }

    func open(_ id: String?) async {
        selectedMessage = id
        guard let id, let m = message(id) else { return }
        if bodies[id] == nil, let kept = db.body(of: m) { bodies[id] = kept }
        if bodies[id] == nil {
            await loadBody(m, markSeen: true)
        } else if !m.seen {
            Task { await markSeenOnServer(m) }
        }
        // A mail with attachments: fetch it whole while it's read, so they open at once.
        if bodies[id]?.attachments.isEmpty == false, !wholeMails.contains(where: { $0.id == id }) {
            Task { _ = try? await wholeMail(m) }
        }
        db.setSeen(m, true); touched[m.id] = Date()
        if let i = messages.firstIndex(where: { $0.id == id }) { messages[i].seen = true }
        if let i = searchExtras.firstIndex(where: { $0.id == id }) { searchExtras[i].seen = true }
    }

    /// A message in the list, or an older one search found.
    func message(_ id: String) -> MessageSummary? {
        messages.first { $0.id == id } ?? searchExtras.first { $0.id == id }
    }

    // MARK: Full sync

    /// Settings › Your data: how far back mail is kept on this Mac.
    enum Keep: String, CaseIterable, Identifiable {
        case threeMonths = "3m", year = "1y", everything = "all"
        var id: String { rawValue }
        var title: String {
            switch self { case .threeMonths: "3 months"; case .year: "1 year"; case .everything: "Everything" }
        }
        var cutoff: Date? {
            switch self {
            case .threeMonths: Calendar.current.date(byAdding: .month, value: -3, to: Date())
            case .year: Calendar.current.date(byAdding: .year, value: -1, to: Date())
            case .everything: nil
            }
        }
        static var chosen: Keep { Keep(rawValue: UserDefaults.standard.string(forKey: "keepMail") ?? "") ?? .year }
    }

    private(set) var syncing = false
    private(set) var lastSync: Date?
    @ObservationIgnored private var syncer: Task<Void, Never>?

    /// A full pass when Inbox opens and every 30 minutes; IDLE brings new mail in between.
    func startFullSync() {
        guard syncer == nil else { return }
        syncer = Task {
            while !Task.isCancelled {
                if !offline { await syncEverything() }
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    /// Every kept mailbox of every account, matched to the server: mail
    /// that's missing comes in, mail deleted elsewhere goes, read and
    /// flags follow other devices. Then older than "keep" leaves the Mac.
    func syncEverything() async {
        // Asked while one runs (a new account, a changed "keep"): once more after.
        guard !syncing else { syncAgain = true; return }
        syncing = true
        defer { syncing = false; lastSync = Date() }
        repeat {
            syncAgain = false
            await syncOnce()
        } while syncAgain
    }
    @ObservationIgnored private var syncAgain = false

    private func syncOnce() async {
        let cutoff = Keep.chosen.cutoff
        for account in accounts {
            guard let password = await password(account.id) else { continue }
            let roles = [Folder.Role.sent, .archive].compactMap { folder($0, of: account.id)?.name }
            let boxes = Set(["INBOX"] + roles + db.mailboxes(account: account.id)).sorted()
            var client = account.client()
            do {
                try await client.connect()
                try await client.login(user: account.username, password: password)
                for box in boxes {
                    do { try await sync(box, of: account, on: client, since: cutoff) }
                    catch {
                        log.error("sync of a mailbox failed: \(String(describing: error), privacy: .public)")
                        // A fresh connection for the next one: late replies on this one
                        // (a timed-out FETCH) would otherwise be read as the next mailbox's.
                        await client.close()
                        client = account.client()
                        try await client.connect()
                        try await client.login(user: account.username, password: password)
                    }
                }
            } catch {
                log.error("sync failed: \(String(describing: error), privacy: .public)")
            }
            await client.logout()
        }
        if let cutoff { db.prune(before: cutoff, keeping: Set(snoozed.keys)) }
        reloadMessages()
        updateSearch()
    }

    private func sync(_ mailbox: String, of account: Account, on client: IMAPClient, since cutoff: Date?) async throws {
        // Read before asking the server: mail arriving meanwhile isn't taken for deleted.
        var known = db.uids(account: account.id, mailbox: mailbox)
        _ = try await client.select(mailbox)
        // Removed meanwhile: its mail stays gone.
        guard self.account(account.id) != nil else { return }
        if let validity = await client.uidValidity, db.resetIfChanged(account: account.id, mailbox: mailbox, uidValidity: validity) {
            known = []
        }
        let onServer = Set(try await client.uids())
        let gone = known.subtracting(onServer)
        db.remove(account: account.id, mailbox: mailbox, uids: gone)
        let wanted = cutoff == nil ? onServer : Set(try await client.uids(since: cutoff))
        let missing = wanted.subtracting(known).sorted(by: >)
        // Newest first, a page at a time, so the list grows while it runs.
        for start in stride(from: 0, to: missing.count, by: 500) {
            let page = Array(missing[start..<min(start + 500, missing.count)])
            let summaries = try await client.summaries(uids: page, accountID: account.id)
            guard self.account(account.id) != nil else { return }
            db.upsert(summaries.filter { !takingOut.contains($0.id) })
            reloadMessages()
        }
        if let lowest = known.subtracting(gone).min() {
            let flags = try await client.flags(from: lowest).filter { !justTouched("\(account.id)/\(mailbox)/\($0.key)") }
            db.applyFlags(account: account.id, mailbox: mailbox, flags)
        }
        log.info("sync: \(missing.count) in, \(gone.count) gone")
    }

    /// Message id → when read or flag was changed here. The server may not have
    /// it yet; a snapshot taken before would undo it, so for a minute it's left alone.
    @ObservationIgnored private var touched: [String: Date] = [:]

    private func justTouched(_ id: String) -> Bool {
        guard let at = touched[id] else { return false }
        if Date().timeIntervalSince(at) < 60 { return true }
        touched[id] = nil
        return false
    }

    private func markSeenOnServer(_ m: MessageSummary) async {
        guard let account = account(m.accountID), let password = await password(account.id) else { return }
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select(m.mailbox)
            try await client.markSeen(uid: m.uid)
        } catch {
            log.error("mark read failed: \(String(describing: error), privacy: .public)")
        }
        await client.logout()
    }

    /// Bodies of a few new mails that sound like codes, so the chip shows
    /// in the list without opening them. Not marked read.
    private func prefetchCodes() async {
        guard setting("findCodes", true) else { return }
        // The detector's own words, so PIN, TAN, OTP, 验证码, Mã, Anmeldung… count too.
        let keywords = CodeDetector.strong + CodeDetector.weak
        let candidates = messages.filter { m in
            m.mailbox == "INBOX" && !m.seen && bodies[m.id] == nil && db.body(of: m) == nil &&
            Date().timeIntervalSince(m.date) < 3600 &&
            keywords.contains { m.subject.lowercased().contains($0) }
        }.prefix(5)
        for m in candidates { await loadBody(m, markSeen: false) }
    }

    private func loadBody(_ m: MessageSummary, markSeen: Bool) async {
        guard let account = account(m.accountID), let password = await password(account.id) else { return }
        do {
            let client = account.client()
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select(m.mailbox)
            let raw = try await client.fetchRaw(uid: m.uid)
            if markSeen { try await client.markSeen(uid: m.uid) }
            await client.logout()
            let body = SMIMECheck.body(of: raw, from: m.from.email)
            bodies[m.id] = body
            // An encrypted mail opened here stays in memory: written to the cache or the search index,
            // its plain text would sit on the disk unprotected. Opening it again fetches and opens it again.
            let sealed = body.smime?.opened == true
            // Under the 1 MB first fetch, this is the whole mail: its attachments open at once.
            if !sealed, !body.attachments.isEmpty, raw.count < 1_048_576 { keepWhole(raw, of: m.id) }
            if !sealed { db.saveBody(body, for: m) }
            if markSeen { db.setSeen(m, true) }
            updateSearch()
        } catch {
            bodies[m.id] = MIME.Body(text: "Couldn't load this message. \(error.localizedDescription)", attachments: [])
        }
    }
}

/// What the compose window opens with: a new mail, a reply, a forward, or
/// one taken back with Undo.
struct SignRequest: Identifiable {
    let id = UUID()
    let name: String
    let file: URL
    let message: MessageSummary
}

struct ComposeRequest: Identifiable {
    let id = UUID()
    var account: String
    var message: OutgoingMessage
    /// Add the account's signature; not to a mail taken back from the Outbox, which has it.
    var sign = true
    /// A forward: this mail's attachments are fetched and added once compose is open.
    var forwarding: MessageSummary? = nil
}

