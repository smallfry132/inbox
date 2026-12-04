import Foundation
import AppKit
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
    private(set) var bodies: [String: MIME.Body] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var refreshing = false
    private(set) var lastRefresh: Date?
    var selectedAccount: String?     // nil = all accounts
    var selectedMessage: String?
    var filter = "" { didSet { updateSearch() } }
    /// Ids matching `filter` in the local index; nil when not searching.
    private var searchIDs: Set<String>?
    /// Messages whose web images the reader chose to load, this session.
    var remoteAllowed: Set<String> = []

    private static let accountsKey = "accounts"

    /// Mail kept on the Mac: ~/Library/Application Support/Inbox/mail.sqlite.
    /// In memory only if the file can't be opened, so the app still works.
    private let db: MailDB = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
        if let db = try? MailDB(path: dir.appendingPathComponent("mail.sqlite").path) { return db }
        log.error("mail.sqlite can't be opened; keeping mail in memory")
        return try! MailDB(path: ":memory:")
    }()

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        // What was there last time, before any network: the list shows at once.
        reloadMessages()
        outbox = db.outbox()
    }

    private func reloadMessages() {
        let known = Set(accounts.map(\.id))
        messages = db.messages().filter { known.contains($0.accountID) }
    }

    private func updateSearch() {
        let typed = filter.trimmingCharacters(in: .whitespaces)
        searchIDs = typed.isEmpty ? nil : Set(db.search(typed))
    }

    var visibleMessages: [MessageSummary] {
        messages.filter { m in
            (selectedAccount == nil || m.accountID == selectedAccount) && (searchIDs?.contains(m.id) ?? true)
        }
    }

    var unreadCount: Int { visibleMessages.filter { !$0.seen }.count }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// The sign-in code in a message: from its body once fetched, else its subject.
    func code(for m: MessageSummary) -> String? {
        CodeDetector.find(subject: m.subject, body: (bodies[m.id] ?? db.body(account: m.accountID, uid: m.uid))?.text ?? "")
    }

    // MARK: Accounts

    /// Signs in once to check the password, then keeps the account.
    func addAccount(_ account: Account, password: String) async throws {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        await client.logout()
        try Keychain.save(password, for: account.id)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        save()
        await refresh(account)
        startWatching()
    }

    func removeAccount(_ id: String) {
        watchers.removeValue(forKey: id)?.cancel()
        live.remove(id)
        Keychain.delete(for: id)
        accounts.removeAll { $0.id == id }
        db.removeAccount(id)
        messages.removeAll { $0.accountID == id }
        bodies = bodies.filter { !$0.key.hasPrefix(id + "/") }
        errors[id] = nil
        if selectedAccount == id { selectedAccount = nil }
        outbox = db.outbox()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) { UserDefaults.standard.set(data, forKey: Self.accountsKey) }
    }

    // MARK: Mail

    /// The newest 50 of every inbox, side by side.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; lastRefresh = Date() }
        await withTaskGroup(of: Void.self) { group in
            for account in accounts { group.addTask { await self.refresh(account) } }
        }
        await prefetchCodes()
    }

    /// One account, on a connection of its own: the newest 500 the first
    /// time, then the newest 50 (new mail, read and flag changes,
    /// deletions), merged into what's kept on the Mac.
    func refresh(_ account: Account) async {
        guard let password = Keychain.password(for: account.id) else {
            errors[account.id] = "No app password in the keychain."
            return
        }
        do {
            let started = Date()
            let fetched = try await Self.fetchList(account, password: password, firstSync: db.count(account: account.id) == 0)
            log.info("refresh \(account.providerID, privacy: .public): \(fetched.list.count) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
            errors[account.id] = nil
            if let validity = fetched.uidValidity, db.resetIfChanged(account: account.id, uidValidity: validity) {
                bodies = bodies.filter { !$0.key.hasPrefix(account.id + "/") }
            }
            db.upsert(fetched.list)
            // The window fetched runs from its lowest UID to the newest; what's
            // missing inside it was deleted or moved on the server.
            db.deleteMissing(account: account.id, from: fetched.list.map(\.uid).min() ?? 0, present: Set(fetched.list.map(\.uid)))
            reloadMessages()
            updateSearch()
            lastRefresh = Date()
        } catch {
            errors[account.id] = error.localizedDescription
        }
    }

    nonisolated private static func fetchList(_ account: Account, password: String, firstSync: Bool) async throws
        -> (list: [MessageSummary], uidValidity: UInt32?) {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        let total = try await client.select()
        let list = try await client.fetchRecent(count: firstSync ? 500 : 50, total: total, accountID: account.id)
        let validity = await client.uidValidity
        await client.logout()
        return (list, validity)
    }

    // MARK: Real time

    private(set) var offline = false
    private var pathMonitor: NWPathMonitor?

    /// Starts the watchers and keeps them right across sleep, wake and
    /// network changes. Called once, after the first refresh.
    func goLive() {
        startWatching()
        startSending()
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
    /// minutes instead. Dropped connections come back after 5 s, doubling
    /// up to 5 minutes; a refused password stops it, so a wrong one isn't
    /// tried over and over until the provider locks the account.
    private func watch(_ account: Account) async {
        var backoff: Double = 5
        log.info("watch \(account.providerID, privacy: .public): start")
        while !Task.isCancelled {
            guard let password = Keychain.password(for: account.id) else {
                log.error("watch \(account.providerID, privacy: .public): no password")
                return
            }
            let client = account.client()
            do {
                try await client.connect()
                try await client.login(user: account.username, password: password)
                if try await client.capabilities().contains("IDLE") {
                    _ = try await client.select()
                    live.insert(account.id)
                    log.info("watch \(account.providerID, privacy: .public): idling")
                    backoff = 5
                    while !Task.isCancelled {
                        if try await client.idle() {
                            log.info("watch \(account.providerID, privacy: .public): change")
                            await refresh(account)
                            await prefetchCodes()
                        }
                    }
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
            } catch IMAPError.rejected(let said) {
                errors[account.id] = IMAPError.rejected(said).localizedDescription
                live.remove(account.id)
                await client.close()
                return
            } catch {
                // Dropped or timed out: try again shortly.
                log.error("watch \(account.providerID, privacy: .public): \(String(describing: error), privacy: .public); retry in \(backoff)s")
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
    private var sender: Task<Void, Never>?

    /// Seconds a sent mail waits in the Outbox, so Undo can take it back.
    var undoSeconds: Double {
        UserDefaults.standard.object(forKey: "undoSendSeconds") as? Double ?? 10
    }

    /// Who you are when writing from an account: the Mac's full name.
    func me(_ account: Account) -> Address { Address(name: NSFullUserName(), email: account.email) }

    /// Queues a mail; it goes once the undo delay has passed.
    func queue(_ message: OutgoingMessage, account: Account) throws {
        try message.validate()
        db.enqueue(OutboxItem(account: account.id, message: message, sendAfter: Date().addingTimeInterval(undoSeconds)))
        outbox = db.outbox()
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
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// SMTP, then a copy in Sent where the server doesn't keep one. A
    /// refusal that won't change (wrong password, unknown recipient) stops
    /// and waits for the person; anything else is tried again after 30 s,
    /// doubling up to 30 minutes.
    private func deliver(_ item: OutboxItem) async {
        defer { sending.remove(item.id); outbox = db.outbox() }
        guard let account = account(item.account), let password = Keychain.password(for: account.id) else {
            db.recordFailure(item.id, error: "The account or its app password is gone.", retryAt: Date(), permanent: true)
            return
        }
        do {
            let raw = try item.message.rfc822()
            let smtp = account.smtpClient()
            try await smtp.connect()
            try await smtp.login(user: account.username, password: password)
            try await smtp.send(from: account.email, to: item.message.recipients, message: raw)
            await smtp.quit()
            db.removeFromOutbox(item.id)
            log.info("sent via \(account.providerID, privacy: .public)")
            if !account.serverKeepsSentCopy { await fileInSent(raw, account: account, password: password) }
        } catch {
            let permanent = (error as? SMTPError)?.isPermanent ?? (error is OutgoingMessage.Problem)
            let wait = min(30 * pow(2, Double(item.attempts)), 1800)
            db.recordFailure(item.id, error: error.localizedDescription, retryAt: Date().addingTimeInterval(wait), permanent: permanent)
            log.error("send failed: \(String(describing: error), privacy: .public)")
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
        let list = visibleMessages
        guard !list.isEmpty else { return }
        let next = list.firstIndex { $0.id == selectedMessage }.map { min(max($0 + delta, 0), list.count - 1) } ?? 0
        guard list[next].id != selectedMessage else { return }
        await open(list[next].id)
    }

    /// Opens a message: its body from the Mac if kept, else from the
    /// server, and marks it read in both places.
    func open(_ id: String?) async {
        selectedMessage = id
        guard let id, let m = messages.first(where: { $0.id == id }) else { return }
        if bodies[id] == nil, let kept = db.body(account: m.accountID, uid: m.uid) { bodies[id] = kept }
        if bodies[id] == nil {
            await loadBody(m, markSeen: true)
        } else if !m.seen {
            Task { await markSeenOnServer(m) }
        }
        db.setSeen(account: m.accountID, uid: m.uid, true)
        if let i = messages.firstIndex(where: { $0.id == id }) { messages[i].seen = true }
    }

    private func markSeenOnServer(_ m: MessageSummary) async {
        guard let account = account(m.accountID), let password = Keychain.password(for: account.id) else { return }
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select()
            try await client.markSeen(uid: m.uid)
        } catch {
            log.error("mark read failed: \(String(describing: error), privacy: .public)")
        }
        await client.logout()
    }

    /// Bodies of a few new mails that sound like codes, so the chip shows
    /// in the list without opening them. Not marked read.
    private func prefetchCodes() async {
        let keywords = ["code", "verif", "sign-in", "login", "код", "kod"]
        let candidates = messages.filter { m in
            !m.seen && bodies[m.id] == nil && db.body(account: m.accountID, uid: m.uid) == nil &&
            Date().timeIntervalSince(m.date) < 3600 &&
            keywords.contains { m.subject.lowercased().contains($0) }
        }.prefix(5)
        for m in candidates { await loadBody(m, markSeen: false) }
    }

    private func loadBody(_ m: MessageSummary, markSeen: Bool) async {
        guard let account = account(m.accountID), let password = Keychain.password(for: account.id) else { return }
        do {
            let client = account.client()
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select()
            let raw = try await client.fetchRaw(uid: m.uid)
            if markSeen { try await client.markSeen(uid: m.uid) }
            await client.logout()
            let body = MIME.body(of: raw)
            bodies[m.id] = body
            db.saveBody(body, for: m)
            if markSeen { db.setSeen(account: m.accountID, uid: m.uid, true) }
            updateSearch()
        } catch {
            bodies[m.id] = MIME.Body(text: "Couldn't load this message. \(error.localizedDescription)", attachments: [])
        }
    }
}

/// What the compose window opens with: a new mail, a reply, a forward, or
/// one taken back with Undo.
struct ComposeRequest: Identifiable {
    let id = UUID()
    var account: String
    var message: OutgoingMessage
}
