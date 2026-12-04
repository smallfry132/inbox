import Foundation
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
        await refresh()
    }

    func removeAccount(_ id: String) {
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
    /// shortcut: a fresh connection per refresh and per message; keep one
    /// open with IDLE in milestone 2 for real-time mail.
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; lastRefresh = Date() }
        let snapshot = accounts.compactMap { a in Keychain.password(for: a.id).map { (a, $0) } }
        for a in accounts where Keychain.password(for: a.id) == nil { errors[a.id] = "No app password in the keychain." }

        await withTaskGroup(of: (String, Result<[MessageSummary], Error>).self) { group in
            for (account, password) in snapshot {
                group.addTask {
                    do {
                        let client = account.client()
                        try await client.connect()
                        try await client.login(user: account.username, password: password)
                        let total = try await client.select()
                        let list = try await client.fetchRecent(count: 50, total: total, accountID: account.id)
                        await client.logout()
                        return (account.id, .success(list))
                    } catch {
                        return (account.id, .failure(error))
                    }
                }
            }
            for await (id, result) in group {
                switch result {
                case .success(let list):
                    errors[id] = nil
                    messages.removeAll { $0.accountID == id }
                    messages.append(contentsOf: list)
                case .failure(let error):
                    errors[id] = error.localizedDescription
                }
            }
        }
        messages.sort { $0.date > $1.date }
        await prefetchCodes()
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
