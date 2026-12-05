import Foundation
import Observation
import InboxCore

/// The iPhone's mail: the same core as the Mac (IMAP, MIME, the SQLite cache, the keychain),
/// with only what the phone shows. Accounts are this device's own for now; iCloud sync of
/// settings comes later.
@Observable @MainActor
final class PhoneStore {
    private(set) var accounts: [Account] = []
    /// Every account's inbox, newest first.
    private(set) var messages: [MessageSummary] = []
    private(set) var bodies: [String: MIME.Body] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var refreshing = false
    var selectedAccount: String?

    private let db: MailDB
    private static let accountsKey = "accounts"

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // shortcut: a database that can't open falls back to memory; the Mac shows an error instead.
        db = (try? MailDB(path: dir.appendingPathComponent("mail.sqlite").path)) ?? (try! MailDB(path: ":memory:"))
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        reload()
    }

    var visible: [MessageSummary] {
        messages.filter { selectedAccount == nil || $0.accountID == selectedAccount }
    }

    var unread: Int { visible.filter { !$0.seen }.count }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    private func reload() {
        let known = Set(accounts.map(\.id))
        messages = db.messages().filter { known.contains($0.accountID) && $0.mailbox == "INBOX" }
            .sorted { $0.date > $1.date }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey)
    }

    // MARK: Accounts

    /// Signs in once to check the password, then keeps the account and its password (keychain).
    func add(_ account: Account, password: String) async throws {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        await client.logout()
        try Keychain.save(password, for: account.id)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        save()
        await refresh(account)
    }

    func remove(_ account: Account) {
        Keychain.delete(for: account.id)
        db.removeAccount(account.id)
        accounts.removeAll { $0.id == account.id }
        if selectedAccount == account.id { selectedAccount = nil }
        save()
        reload()
    }

    // MARK: Sync

    func refresh() async {
        refreshing = true
        await withTaskGroup(of: Void.self) { group in
            for account in accounts { group.addTask { await self.refresh(account) } }
        }
        refreshing = false
    }

    /// The newest mail of an account's inbox: 200 the first time, then the latest 50, as on the Mac.
    func refresh(_ account: Account) async {
        guard let password = Keychain.password(for: account.id) else {
            errors[account.id] = "No password in the keychain."
            return
        }
        do {
            let first = db.count(account: account.id) == 0
            let fetched = try await Self.fetch(account, password: password, count: first ? 200 : 50)
            if let validity = fetched.validity, db.resetIfChanged(account: account.id, uidValidity: validity) {
                bodies = bodies.filter { !$0.key.hasPrefix("\(account.id)/INBOX/") }
            }
            db.upsert(fetched.list)
            _ = db.deleteMissing(account: account.id, from: fetched.list.map(\.uid).min() ?? 0, present: Set(fetched.list.map(\.uid)))
            errors[account.id] = nil
            reload()
        } catch {
            errors[account.id] = error.localizedDescription
        }
    }

    nonisolated private static func fetch(_ account: Account, password: String, count: Int) async throws -> (list: [MessageSummary], validity: UInt32?) {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        let total = try await client.select("INBOX")
        let list = try await client.fetchRecent(count: count, total: total, accountID: account.id)
        let validity = await client.uidValidity
        await client.logout()
        return (list, validity)
    }

    // MARK: Reading

    /// A mail's text, kept after the first fetch; opening it marks it read here and on the server.
    func open(_ m: MessageSummary) async {
        if bodies[m.id] == nil, let kept = db.body(of: m) { bodies[m.id] = kept }
        if bodies[m.id] == nil {
            do {
                let raw = try await onServer(m) { try await $0.fetchRaw(uid: m.uid) }
                let body = MIME.body(of: raw)
                bodies[m.id] = body
                db.saveBody(body, for: m)
            } catch {
                bodies[m.id] = MIME.Body(text: "Couldn't load this message. \(error.localizedDescription)", attachments: [])
                return
            }
        }
        if !m.seen {
            db.setSeen(m, true)
            reload()
            Task { try? await onServer(m) { try await $0.markSeen(uid: m.uid) } }
        }
    }

    private func onServer<T: Sendable>(_ m: MessageSummary, _ work: @escaping @Sendable (IMAPClient) async throws -> T) async throws -> T {
        guard let account = account(m.accountID), let password = Keychain.password(for: account.id) else {
            throw IMAPError.badInput("The account or its password is gone.")
        }
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            _ = try await client.select(m.mailbox)
            let result = try await work(client)
            await client.logout()
            return result
        } catch {
            await client.close()
            throw error
        }
    }
}
