import Foundation
import UIKit
import UniformTypeIdentifiers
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
    private(set) var lastRefresh: Date?
    var selectedAccount: String?
    /// The search field at the bottom: sender and subject here, the full text in the cache.
    var query = ""
    private var folders: [Folder] = []
    private var codes: [String: String?] = [:]
    /// `-demo`: made-up accounts and mail, for screenshots; nothing is saved or sent.
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    private let db: MailDB
    private static let accountsKey = "accounts"

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // shortcut: a database that can't open falls back to memory; the Mac shows an error instead.
        db = (try? MailDB(path: dir.appendingPathComponent("mail.sqlite").path)) ?? (try! MailDB(path: ":memory:"))
        if demo { loadDemo(); return }
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        folders = db.folders()
        reload()
    }

    var visible: [MessageSummary] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let found = words.isEmpty || demo ? nil : Set(db.search(words))
        return messages.filter { m in
            (selectedAccount == nil || m.accountID == selectedAccount)
                && (words.isEmpty || found?.contains(m.id) == true
                    || m.subject.localizedCaseInsensitiveContains(words) || m.from.display.localizedCaseInsensitiveContains(words))
        }
    }

    var unread: Int { visible.filter { !$0.seen }.count }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// The sign-in code in a mail: from its text once fetched, else its subject.
    func code(for m: MessageSummary) -> String? {
        if let known = codes[m.id] { return known }
        let body = bodies[m.id] ?? (demo ? nil : db.body(of: m))
        let code = CodeDetector.find(subject: m.subject, body: body?.text ?? "", bulk: body?.unsubscribe != nil)
        codes[m.id] = code
        return code
    }

    /// Copied as concealed, gone from the clipboard after 90 seconds, as on the Mac.
    func copy(_ code: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: code.replacingOccurrences(of: " ", with: "")]],
                                      options: [.expirationDate: Date().addingTimeInterval(90), .localOnly: true])
    }

    private func reload() {
        guard !demo else { return }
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
        guard !demo else { lastRefresh = Date(); return }
        refreshing = true
        defer { lastRefresh = Date() }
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
            if let listed = fetched.folders {
                db.saveFolders(listed, account: account.id)
                folders = db.folders()
            }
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

    nonisolated private static func fetch(_ account: Account, password: String, count: Int)
        async throws -> (list: [MessageSummary], validity: UInt32?, folders: [Folder]?) {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        let folders = try? await client.folders(account: account.id)
        let total = try await client.select("INBOX")
        let list = try await client.fetchRecent(count: count, total: total, accountID: account.id)
        let validity = await client.uidValidity
        await client.logout()
        return (list, validity, folders)
    }

    // MARK: Archive, delete, read

    private func folder(_ role: Folder.Role, of account: String) -> Folder? {
        folders.first { $0.account == account && $0.role == role }
    }

    func canArchive(_ m: MessageSummary) -> Bool { demo || folder(.archive, of: m.accountID) != nil }

    func archive(_ m: MessageSummary) {
        guard let target = folder(.archive, of: m.accountID)?.name else { takeOut(m) { _ in }; return }
        takeOut(m) { try await $0.move(uid: m.uid, to: target) }
    }

    /// To the Trash; from the Trash, or without one, gone for good.
    func delete(_ m: MessageSummary) {
        if let trash = folder(.trash, of: m.accountID)?.name, trash != m.mailbox {
            takeOut(m) { try await $0.move(uid: m.uid, to: trash) }
        } else {
            takeOut(m) { try await $0.deletePermanently(uid: m.uid) }
        }
    }

    func toggleSeen(_ m: MessageSummary) {
        let seen = !m.seen
        if let i = messages.firstIndex(where: { $0.id == m.id }) { messages[i].seen = seen }
        guard !demo else { return }
        db.setSeen(m, seen)
        Task { try? await onServer(m) { try await $0.markSeen(uid: m.uid, seen) } }
    }

    /// Out of the list at once; back if the server says no.
    private func takeOut(_ m: MessageSummary, _ work: @escaping @Sendable (IMAPClient) async throws -> Void) {
        messages.removeAll { $0.id == m.id }
        guard !demo else { return }
        db.remove(m)
        Task {
            do { try await onServer(m, work) } catch {
                db.upsert([m])
                reload()
                errors[m.accountID] = error.localizedDescription
            }
        }
    }

    // MARK: Reading

    /// A mail's text, kept after the first fetch; opening it marks it read here and on the server.
    func open(_ m: MessageSummary) async {
        if demo {
            if let i = messages.firstIndex(where: { $0.id == m.id }) { messages[i].seen = true }
            return
        }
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

    // MARK: Demo

    /// Two made-up accounts and a morning's mail, a code among it: what the screenshots show.
    private func loadDemo() {
        accounts = [Account(email: "you@icloud.com", provider: .icloud), Account(email: "you@gmail.com", provider: .gmail)]
        let now = Date()
        func mail(_ uid: UInt32, _ account: Int, _ name: String, _ email: String, _ subject: String, minutes: Double, seen: Bool, _ text: String) {
            let m = MessageSummary(accountID: accounts[account].id, uid: uid, from: Address(name: name, email: email),
                                   subject: subject, date: now.addingTimeInterval(-minutes * 60), seen: seen)
            messages.append(m)
            bodies[m.id] = MIME.Body(text: text, attachments: [],
                                     auth: MailAuth.Result(verdict: email.hasSuffix("github.com") ? .verified : nil, reasons: []))
        }
        mail(1, 1, "GitHub", "noreply@github.com", "Your GitHub sign-in code", minutes: 1, seen: false,
             "Here is your GitHub sign-in code: 482913\n\nIt expires in 10 minutes. If you didn't try to sign in, you can ignore this mail.")
        mail(2, 0, "Mara Lindqvist", "mara@studio.example", "Studio visit on Thursday", minutes: 18, seen: false,
             "Hi! Thursday at 10 works for us. I'll send the floor plan before then. Shall we meet at the entrance?")
        mail(3, 1, "Deutsche Bahn", "noreply@bahn.de", "Ihre Fahrkarte: Hamburg → Berlin", minutes: 64, seen: true,
             "Gute Reise! Ihre Fahrkarte für den 17. Dezember liegt im Anhang.")
        mail(4, 0, "Jo Okafor", "jo@example.org", "Re: Photos from the weekend", minutes: 190, seen: true,
             "These came out so well. Sending the rest tonight.")
        mail(5, 0, "Apple", "no_reply@email.apple.com", "Your receipt from Apple", minutes: 60 * 26, seen: true,
             "Thank you for your purchase.")
        lastRefresh = now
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
