import Foundation
import AppKit
import Network
import os

let log = Logger(subsystem: "io.github.smallfry132.inbox", category: "sync")
import Observation
import InboxCore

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
    var filter = ""
    /// Messages whose web images the reader chose to load, this session.
    var remoteAllowed: Set<String> = []

    private static let accountsKey = "accounts"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
    }

    var visibleMessages: [MessageSummary] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return messages.filter { m in
            (selectedAccount == nil || m.accountID == selectedAccount) &&
            (needle.isEmpty || m.subject.lowercased().contains(needle) || m.from.display.lowercased().contains(needle))
        }
    }

    var unreadCount: Int { visibleMessages.filter { !$0.seen }.count }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// The sign-in code in a message: from its body once fetched, else its subject.
    func code(for m: MessageSummary) -> String? {
        CodeDetector.find(subject: m.subject, body: bodies[m.id]?.text ?? "")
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
        messages.removeAll { $0.accountID == id }
        errors[id] = nil
        if selectedAccount == id { selectedAccount = nil }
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

    /// One account's newest 50, on a connection of its own.
    func refresh(_ account: Account) async {
        guard let password = Keychain.password(for: account.id) else {
            errors[account.id] = "No app password in the keychain."
            return
        }
        do {
            let list = try await Self.fetchList(account, password: password)
            errors[account.id] = nil
            messages.removeAll { $0.accountID == account.id }
            messages.append(contentsOf: list)
            messages.sort { $0.date > $1.date }
            lastRefresh = Date()
        } catch {
            errors[account.id] = error.localizedDescription
        }
    }

    nonisolated private static func fetchList(_ account: Account, password: String) async throws -> [MessageSummary] {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        let total = try await client.select()
        let list = try await client.fetchRecent(count: 50, total: total, accountID: account.id)
        await client.logout()
        return list
    }

    // MARK: Real time

    private(set) var offline = false
    private var pathMonitor: NWPathMonitor?

    /// Starts the watchers and keeps them right across sleep, wake and
    /// network changes. Called once, after the first refresh.
    func goLive() {
        startWatching()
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

    /// The mail above (-1) or below (+1) the open one in the list, opened.
    /// With none open, ↓ opens the first.
    func step(_ delta: Int) async {
        let list = visibleMessages
        guard !list.isEmpty else { return }
        let next = list.firstIndex { $0.id == selectedMessage }.map { min(max($0 + delta, 0), list.count - 1) } ?? 0
        guard list[next].id != selectedMessage else { return }
        await open(list[next].id)
    }

    /// Opens a message: its body, and marks it read.
    func open(_ id: String?) async {
        selectedMessage = id
        guard let id, let m = messages.first(where: { $0.id == id }) else { return }
        if bodies[id] == nil { await loadBody(m, markSeen: true) }
        if let i = messages.firstIndex(where: { $0.id == id }) { messages[i].seen = true }
    }

    /// Bodies of a few new mails that sound like codes, so the chip shows
    /// in the list without opening them. Not marked read.
    private func prefetchCodes() async {
        let keywords = ["code", "verif", "sign-in", "login", "код", "kod"]
        let candidates = messages.filter { m in
            !m.seen && bodies[m.id] == nil && Date().timeIntervalSince(m.date) < 3600 &&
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
            bodies[m.id] = MIME.body(of: raw)
        } catch {
            bodies[m.id] = MIME.Body(text: "Couldn't load this message. \(error.localizedDescription)", attachments: [])
        }
    }
}
