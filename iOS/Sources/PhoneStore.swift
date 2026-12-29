import Foundation
import SwiftUI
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
    /// Which way the last account switch went along All, account 1, account 2…: +1 onward, -1 back.
    /// The list and the bar's label slide that way.
    private(set) var accountStep = 1

    /// Shows an account's inbox (nil: all), sliding the way it lies from the one shown.
    func show(account id: String?) {
        let ids: [String?] = [nil] + accounts.map(\.id)
        let (from, to) = (ids.firstIndex(of: selectedAccount) ?? 0, ids.firstIndex(of: id) ?? 0)
        guard from != to else { return }
        accountStep = to > from ? 1 : -1
        withAnimation(Motion.or(Motion.nav)) { selectedAccount = id }
    }
    /// A line shown for a moment at the top: "Reminder set for Tue 15 Dec, 08:00."
    var notice: String?
    /// Message-ID of a mail you sent → when to remind you if nobody has answered it.
    private(set) var followUps: [String: Date] = (UserDefaults.standard.dictionary(forKey: "followUps") as? [String: Date]) ?? [:]
    /// The search field at the bottom: sender and subject here, the full text in the cache.
    var query = ""
    private var folders: [Folder] = []
    /// Not observed: rows read it and fill it as they draw; observed, each row caching its code made every
    /// visible row draw again. `previewRevision` tells the list when codes worked out ahead have landed.
    @ObservationIgnored private var codes: [String: String?] = [:]
    /// `-demo`: made-up accounts and mail, for screenshots; nothing is saved or sent.
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    private let db: MailDB
    /// The store's file, for the reader that warms the rows (nil while the store is in memory).
    @ObservationIgnored private var dbPath: String?
    var storePath: String? { demo ? nil : dbPath }
    private static let accountsKey = "accounts"

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // shortcut: a database that can't open falls back to memory; the Mac shows an error instead.
        let path = dir.appendingPathComponent("mail.sqlite").path
        if let opened = try? MailDB(path: path) { db = opened; dbPath = path } else { db = try! MailDB(path: ":memory:") }
        Self.live = self
        if demo { loadDemo(); return }
        // Once: mail kept as "Ã¤" soup before the charset fix is fetched and read again.
        if !UserDefaults.standard.bool(forKey: "refetchedGarbled") {
            db.forgetGarbledBodies()
            UserDefaults.standard.set(true, forKey: "refetchedGarbled")
        }
        if let data = UserDefaults.standard.data(forKey: Self.accountsKey),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        folders = db.folders()
        reload()
        // Mail left in the Outbox last time goes now.
        if !db.outbox().isEmpty { startSending() }
    }

    /// Only unread mail. A mail read meanwhile stays only while it's open (so it doesn't vanish under
    /// the finger); back in the list, or on to the next mail, it goes.
    var unreadOnly = false
    /// The mail open right now (MessagePager), if any.
    var reading: String?

    var visible: [MessageSummary] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let found = words.isEmpty || demo ? nil : Set(db.search(words))
        return messages.filter { m in
            m.mailbox == "INBOX" && (selectedAccount == nil || m.accountID == selectedAccount) && snoozed[m.id] == nil
                && verdict(m) == .yes
                && (!unreadOnly || !m.seen || m.id == reading)
                && (words.isEmpty || found?.contains(m.id) == true
                    || m.subject.localizedCaseInsensitiveContains(words) || m.from.display.localizedCaseInsensitiveContains(words))
        }
        // Back from snooze: on top, as if it had just come.
        .sorted { (resurfaced[$0.id] ?? $0.date) > (resurfaced[$1.id] ?? $1.date) }
    }

    // MARK: Screener

    /// Settings › Screen new senders: off until turned on, as on the Mac.
    var screenOn = UserDefaults.standard.bool(forKey: "screenOn") {
        didSet {
            UserDefaults.standard.set(screenOn, forKey: "screenOn")
            // From now: everyone who wrote before is known; only new senders wait.
            if screenOn { screener.since = Date(); saveScreener() }
        }
    }
    private(set) var screener: Screener = PhoneStore.load("screener") ?? Screener()
    /// Lowercased sender → their oldest mail kept (the server's time, which a sender can't fake).
    private var firstSeen: [String: Date] = [:]
    /// Your own addresses and the people you write to from this iPhone: they never wait.
    private var knownPeople: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "knownPeople") ?? [])

    /// nil while the sender waits in the Screener.
    func verdict(_ m: MessageSummary) -> Screener.Verdict? {
        guard screenOn else { return .yes }
        let known = knownPeople.union(accounts.map { $0.email.lowercased() })
        return screener.verdict(for: m.from.email, firstSeen: firstSeen[m.from.email.lowercased()], known: known)
    }

    /// Senders waiting, newest mail first, one row each.
    var waiting: [MessageSummary] {
        var seen: Set<String> = []
        return messages.filter { $0.mailbox == "INBOX" && verdict($0) == nil }
            .filter { seen.insert($0.from.email.lowercased()).inserted }
    }

    var feed: [MessageSummary] { messages.filter { $0.mailbox == "INBOX" && verdict($0) == .feed } }

    /// Your answer for a sender: in, the Feed, or out (out of sight in Inbox; still on the server).
    func screen(_ email: String, _ v: Screener.Verdict?) {
        screener.verdicts[email.lowercased()] = v
        saveScreener()
    }

    private func saveScreener() { Self.save(screener, "screener") }

    private func learnFirstSeen() { if !demo { firstSeen = db.senderFirstSeen() } }

    /// Someone you write to is someone you know.
    private func know(_ message: OutgoingMessage) {
        let fresh = message.recipients.map { $0.lowercased() }.filter { !knownPeople.contains($0) }
        guard !fresh.isEmpty else { return }
        knownPeople.formUnion(fresh)
        UserDefaults.standard.set(Array(knownPeople), forKey: "knownPeople")
    }

    // MARK: Rules

    /// "When the sender or subject contains …, do …": run on new inbox mail on this iPhone.
    private(set) var rules: [MailRule] = PhoneStore.load("rules") ?? []

    func saveRules(_ rules: [MailRule]) {
        self.rules = rules
        Self.save(rules, "rules")
    }

    /// Every folder name, once, for "Move to".
    var folderNames: [String] {
        var seen: Set<String> = []
        return folders.filter { $0.role != .inbox }.map(\.display).filter { seen.insert($0).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The first matching rule's action, straight to the server (nobody is there to undo it);
    /// true when it took the mail out of the inbox's way.
    private func applyRules(to m: MessageSummary) -> Bool {
        guard let rule = rules.first(where: { $0.matches(m) }) else { return false }
        switch rule.action {
        case .archive: archive(m); commitRemovalNow(); removal = nil
        case .markRead: if !m.seen { toggleSeen(m) }
        case .feed: screen(m.from.email, .feed)
        case .move:
            guard let target = folders.first(where: { $0.account == m.accountID && $0.display == rule.folder })?.name else { return false }
            takeOut(m, String(format: "Moved to %@".ui, rule.folder ?? "")) { try await $0.move(uid: m.uid, to: target) }
            commitRemovalNow(); removal = nil
        }
        return true
    }

    // MARK: Invitations

    static func answerKey(_ i: Invitation) -> String { "answered.\(i.uid).\(i.sequence)" }

    /// What you answered to this invitation, here or on this iPhone before.
    func answered(_ i: Invitation) -> Invitation.Answer? {
        UserDefaults.standard.string(forKey: Self.answerKey(i)).flatMap(Invitation.Answer.init(rawValue:))
    }

    /// Accept, Maybe or Decline: an iMIP REPLY to the organizer through the Outbox, as on the Mac.
    func answer(_ invite: Invitation, in m: MessageSummary, with answer: Invitation.Answer) throws {
        guard let account = account(m.accountID), let organizer = invite.organizer else { return }
        let me = me(account)
        let verb = switch answer { case .accepted: "Accepted"; case .tentative: "Tentative"; case .declined: "Declined" }
        let who = me.name.isEmpty ? me.email : me.name
        let said = switch answer { case .accepted: "accepted"; case .tentative: "tentatively accepted"; case .declined: "declined" }
        var reply = OutgoingMessage(from: me, to: [organizer], subject: "\(verb): \(invite.title)",
                                    body: "\(who) has \(said) this invitation.", inReplyTo: m.messageID.isEmpty ? nil : m.messageID,
                                    references: m.messageID.isEmpty ? [] : [m.messageID])
        reply.calendarReply = invite.reply(from: me, answer: answer)
        try queue(reply, account: account.id)
        UserDefaults.standard.set(answer.rawValue, forKey: Self.answerKey(invite))
    }

    // MARK: Drafts

    /// Drafts being continued (their Message-ID): once sent, the copy in Drafts goes.
    private var continuedDrafts: Set<String> = []

    func canSaveDraft(_ account: String) -> Bool { demo || folder(.drafts, of: account) != nil }

    func isDraft(_ m: MessageSummary) -> Bool { folder(.drafts, of: m.accountID)?.name == m.mailbox }

    /// Into the account's Drafts folder on the server, replacing an earlier copy of the same draft.
    func saveDraft(_ message: OutgoingMessage, account id: String) async throws {
        if demo { return }
        guard let account = account(id), let password = await password(account), let drafts = folder(.drafts, of: id)?.name else {
            throw IMAPError.badInput("This account has no Drafts folder.".ui)
        }
        let raw = try message.rfc822(draft: true)
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        _ = try await client.select(drafts)
        try await client.saveDraft(raw, messageID: message.messageID, in: drafts)
        await client.logout()
    }

    /// A draft from Drafts back into writing, keeping its Message-ID so sending it removes the draft.
    /// The whole draft, as written on any device: CC, BCC, attachments and what it answers come along,
    /// so saving it again (same Message-ID) replaces the server's copy without losing any of it.
    func continueDraft(_ m: MessageSummary) {
        guard let account = account(m.accountID) else { return }
        if demo {
            let message = OutgoingMessage(from: me(account), to: m.to, subject: m.subject, body: bodies[m.id]?.text ?? "",
                                          inReplyTo: m.inReplyTo, messageID: m.messageID.isEmpty ? nil : m.messageID)
            composing = Compose(account: account.id, message: message, sign: false)
            return
        }
        Task {
            do {
                let raw = try await onServer(m) { try await $0.fetchRaw(uid: m.uid, whole: true) }
                var (message, names) = Draft.fromServer(raw, sender: me(account))
                var files: [URL] = []
                for name in names { files.append(try await attachment(name, of: m)) }
                message.attachments = files.isEmpty ? nil : files
                continuedDrafts.insert(message.messageID)
                composing = Compose(account: account.id, message: message, sign: false)
            } catch { notice = String(format: "Couldn't open the draft: %@".ui, error.localizedDescription) }
        }
    }

    /// After sending a continued draft: its copy in Drafts goes.
    private func dropDraft(_ message: OutgoingMessage, account: Account, password: String) async {
        guard continuedDrafts.remove(message.messageID) != nil, let drafts = folder(.drafts, of: account.id)?.name else { return }
        let client = account.client()
        try? await client.connect()
        try? await client.login(user: account.username, password: password)
        _ = try? await client.select(drafts)
        try? await client.deleteDrafts(messageID: message.messageID)
        await client.logout()
    }

    // MARK: Unsubscribe

    /// Senders left, and when: the button then says so (the Mac keeps the same list on its own).
    private(set) var unsubscribed: [String: Date] = (UserDefaults.standard.dictionary(forKey: "unsubscribed") as? [String: Date]) ?? [:]

    enum Left: Equatable { case done, outbox, page, failed(String) }

    /// Leaves the list the way the mail asks: one POST (RFC 8058, no page, no cookies), else a mail
    /// through the Outbox, else its page in Safari (only that page knows whether it worked).
    func unsubscribe(_ m: MessageSummary) async -> Left {
        guard let how = bodies[m.id]?.unsubscribe, let account = account(m.accountID) else { return .failed("") }
        let key = m.from.email.lowercased()
        func done() { unsubscribed[key] = Date(); UserDefaults.standard.set(unsubscribed, forKey: "unsubscribed") }
        if demo { done(); return .done }
        if let url = how.oneClick {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("Inbox", forHTTPHeaderField: "User-Agent")
            request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            if let (_, response) = try? await session.data(for: request), let code = (response as? HTTPURLResponse)?.statusCode, code < 400 {
                done(); return .done
            }
            if let page = how.web { await UIApplication.shared.open(page); return .page }
            return .failed(String(format: "%@ didn't take the request. Try again later.".ui, Leaks.site(m.from.email)))
        }
        if let url = how.mail, let mailto = Mailto(url) {
            let mail = OutgoingMessage(from: me(account), to: mailto.to, subject: mailto.subject.isEmpty ? "unsubscribe" : mailto.subject,
                                       body: mailto.body.isEmpty ? "unsubscribe" : mailto.body)
            do { try queue(mail, account: account.id); done(); return .outbox } catch { return .failed(error.localizedDescription) }
        }
        if let page = how.web { await UIApplication.shared.open(page); return .page }
        return .failed("")
    }

    // MARK: Attachments

    struct Attached: Identifiable {
        let message: MessageSummary
        let name: String
        /// A picture of the mail's own layout (a logo, an icon), not a file sent along.
        var inline = false
        var bytes: Int?
        var id: String { message.id + "/" + name }
    }

    /// All mail kept on this iPhone, in every folder it has read (the list holds the inbox only).
    var keptMessages: [MessageSummary] {
        guard !demo else { return messages }
        let known = Set(accounts.map(\.id))
        return db.messages().filter { known.contains($0.accountID) }
    }

    /// Every attachment named in mail whose text is kept here, in any folder, newest mail first.
    func allAttachments() -> [Attached] {
        if demo { return messages.flatMap { m in (bodies[m.id]?.attachments ?? []).map { Attached(message: m, name: $0) } } }
        let byID = Dictionary(keptMessages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return db.attachments().compactMap { e in byID[e.id].map { Attached(message: $0, name: e.name, inline: e.inline, bytes: e.bytes) } }
    }

    /// An attachment as a file for Quick Look: the whole mail fetched once (not marked read), the
    /// part decoded, written to a folder of its own in Caches that iOS may clear.
    func attachment(_ name: String, of m: MessageSummary) async throws -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Attachments/" + Self.stableName(m.id), isDirectory: true)
        let file = folder.appendingPathComponent(MIME.safeFileName(name))
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let raw: Data
        if demo, name.lowercased().hasSuffix(".pdf") {
            // A made-up one-page form, to sign in the demo.
            let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
                ctx.beginPage()
                ("Studio floor plan · agreement" as NSString).draw(at: CGPoint(x: 60, y: 70), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
                ("Please sign below and send it back before Thursday." as NSString).draw(at: CGPoint(x: 60, y: 110), withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
                UIColor.lightGray.setFill(); UIRectFill(CGRect(x: 60, y: 700, width: 220, height: 1))
                ("Signature" as NSString).draw(at: CGPoint(x: 60, y: 706), withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.gray])
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try pdf.write(to: file, options: .atomic)
            return file
        }
        if demo {
            raw = Data("Content-Type: text/plain\r\nContent-Disposition: attachment; filename=\"\(name)\"\r\n\r\nA made-up attachment.\r\n".utf8)
        } else {
            raw = try await onServer(m) { try await $0.fetchRaw(uid: m.uid, whole: true) }
        }
        guard let data = MIME.attachment(named: name, in: raw) ?? (demo ? Data("A made-up attachment.".utf8) : nil) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }

    /// The same name for the same mail on every launch (Swift's hashValue changes per launch).
    private static func stableName(_ id: String) -> String {
        String(id.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }, radix: 16)
    }

    /// Opens a reply to the mail the PDF came in, the signed copy attached (kept until sent).
    func reply(to m: MessageSummary, with signed: Data, named name: String) throws {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox/Outgoing/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension
        let file = folder.appendingPathComponent(MIME.safeFileName("\(base) (signed).pdf"))
        try signed.write(to: file, options: [.atomic, .completeFileProtection])
        reply(m, all: false)
        composing?.message.attachments = [file]
    }

    // MARK: Safety

    /// Senders you said are genuine: no warning for them again (the same list as the Mac keeps).
    private(set) var genuine: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "genuineSenders") ?? [])

    /// Senders whose mail loads its images by itself ("Always Load from This Sender"), as on the Mac.
    /// Tracking pixels stay out.
    /// Your own names for accounts ("Personal", "Work"), on this iPhone.
    private(set) var accountNames: [String: String] = UserDefaults.standard.dictionary(forKey: "accountNames") as? [String: String] ?? [:]

    func setAccountName(_ id: String, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        accountNames[id] = name.isEmpty ? nil : name
        UserDefaults.standard.set(accountNames, forKey: "accountNames")
    }

    /// What an account is called: your name for it, else its provider ("iCloud"), or its address when two share one.
    func name(of a: Account) -> String { accountNames[a.id] ?? AccountChips.name(a, in: accounts) }

    /// Counts up when an account's own picture changes (Settings), so the accounts row reads them again.
    var iconsChanged = 0
    private(set) var imageSenders: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "imageSenders") ?? [])

    /// Both ways a sender can show: the real one behind Hide My Email and the From address.
    private func senderKeys(_ m: MessageSummary) -> Set<String> {
        Set([bodies[m.id]?.auth?.relayedFrom ?? HideMyEmail.sender(of: m.from.email) ?? m.from.email, m.from.email]
            .map { $0.lowercased() }.filter { !$0.isEmpty })
    }

    func imagesFrom(_ m: MessageSummary) -> Bool { !imageSenders.isDisjoint(with: senderKeys(m)) }

    func loadImages(from m: MessageSummary, _ on: Bool = true) {
        if on { imageSenders.formUnion(senderKeys(m)) } else { imageSenders.subtract(senderKeys(m)) }
        UserDefaults.standard.set(Array(imageSenders), forKey: "imageSenders")
    }
    private var phishingSigns: [String: [String]] = [:]

    func trust(_ email: String) {
        genuine.insert(email.lowercased())
        UserDefaults.standard.set(Array(genuine), forKey: "genuineSenders")
        phishingSigns = [:]
    }

    /// Signs the mail pretends to be someone else, as on the Mac; worked out once per mail.
    /// A Hide My Email relay address isn't the sender: the one Apple checked is judged.
    func phishing(_ m: MessageSummary) -> [String] {
        if genuine.contains(m.from.email.lowercased()) { return [] }
        if let known = phishingSigns[m.id] { return known }
        guard let body = bodies[m.id] else { return [] }
        let from = body.auth?.relayedFrom.map { Address(name: m.from.name, email: $0) } ?? m.from
        let signs = Phishing.check(from: from, html: body.html, text: body.text)
        phishingSigns[m.id] = signs
        return signs
    }

    // MARK: Snooze

    /// Message id → when it comes back. On this iPhone, as on the Mac.
    private(set) var snoozed: [String: Date] = PhoneStore.load("snoozed") ?? [:]
    /// Message id → when it came back, to put it on top (a week).
    private(set) var resurfaced: [String: Date] = PhoneStore.load("resurfaced") ?? [:]

    var snoozedMail: [MessageSummary] {
        messages.filter { snoozed[$0.id] != nil }.sorted { snoozed[$0.id]! < snoozed[$1.id]! }
    }

    func snooze(_ m: MessageSummary, until: Date) {
        if let earlier = removal { commit(earlier) }
        buzz(.success)
        snoozed[m.id] = until
        resurfaced[m.id] = nil
        saveSnooze()
        PhoneNotifier.snoozed(m, until: until, account: account(m.accountID).map(name(of:)) ?? "")
        removal = Removal(message: m, what: String(format: "Snoozed until %@".ui,
                                                   until.formatted(.dateTime.weekday(.abbreviated).hour().minute())), work: nil)
        let r = removal!
        Task {
            try? await Task.sleep(for: .seconds(Self.removalSeconds))
            if removal?.id == r.id { removal = nil }
        }
    }

    func unsnooze(_ m: MessageSummary) {
        snoozed[m.id] = nil
        resurfaced[m.id] = Date()
        saveSnooze()
        PhoneNotifier.unschedule(snooze: m.id)
    }

    /// Snoozed mail that's due comes back (its notification was set when it was snoozed).
    func wakeSnoozed() {
        let now = Date()
        var changed = false
        for (id, until) in snoozed where until <= now { snoozed[id] = nil; resurfaced[id] = until; changed = true }
        let fresh = resurfaced.filter { $0.value > now.addingTimeInterval(-7 * 86_400) }
        if fresh.count != resurfaced.count { resurfaced = fresh; changed = true }
        if changed { saveSnooze() }
    }

    private func saveSnooze() {
        Self.save(snoozed, "snoozed")
        Self.save(resurfaced, "resurfaced")
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    var unread: Int { visible.filter { !$0.seen }.count }

    /// Unread in all inboxes, as the list shows them without a search: for the widgets and the Watch.
    var inboxUnread: [MessageSummary] {
        messages.filter { $0.mailbox == "INBOX" && !$0.seen && snoozed[$0.id] == nil && verdict($0) == .yes }
            .sorted { $0.date > $1.date }
    }

    /// A mail's HTML if it's been fetched already; nothing is fetched for this.
    func cachedHTML(_ m: MessageSummary) -> String? {
        (bodies[m.id] ?? (demo ? nil : db.body(of: m)))?.html
    }

    /// A mail's text if it's been fetched already; nothing is fetched for this.
    func cachedText(_ m: MessageSummary) -> String? {
        (bodies[m.id] ?? (demo ? nil : db.body(of: m)))?.text
    }

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// Colours chosen in Settings › Accounts (account id → 0xRRGGBB); the rest by the order added.
    private(set) var accountColors: [String: Int] = (UserDefaults.standard.dictionary(forKey: "accountColors") as? [String: Int]) ?? [:]

    /// The account's colour: the one chosen, else by the order added, from the same palette as the Mac's.
    func accountColor(_ id: String) -> Color {
        if let v = accountColors[id] { return Color(light: UInt32(v), dark: UInt32(v)) }
        return Color(light: defaultColor(id), dark: defaultColor(id))
    }

    func defaultColor(_ id: String) -> UInt32 {
        let i = accounts.firstIndex { $0.id == id } ?? 0
        return Account.palette[i % Account.palette.count]
    }

    /// nil: back to the palette's.
    func setAccountColor(_ id: String, _ color: Color?) {
        if let color {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            accountColors[id] = Int(max(0, min(1, r)) * 255) << 16 | Int(max(0, min(1, g)) * 255) << 8 | Int(max(0, min(1, b)) * 255)
        } else {
            accountColors[id] = nil
        }
        UserDefaults.standard.set(accountColors, forKey: "accountColors")
    }

    /// The sign-in code in a mail: from its text once fetched, else its subject.
    func code(for m: MessageSummary) -> String? {
        // Settings › Codes: off, no chips, cards or code notifications.
        guard CodesSetting.on else { return nil }
        if let known = codes[m.id] { return known }
        // Being worked out ahead (warmRows): the row waits for that instead of reading its mail on the main thread.
        if warming, bodies[m.id] == nil { return nil }
        let code = CodeDetector.find(subject: m.subject, in: bodies[m.id] ?? (demo ? nil : db.body(of: m)))
        codes[m.id] = code
        return code
    }

    /// Copied as concealed, gone from the clipboard after 90 seconds, as on the Mac.
    /// Settings › Your data: how far back mail is kept on this iPhone, as on the Mac.
    enum Keep: String, CaseIterable, Identifiable {
        case threeMonths = "3m", year = "1y", everything = "all"
        var id: String { rawValue }
        var title: String {
            switch self { case .threeMonths: "3 months".ui; case .year: "1 year".ui; case .everything: "Everything".ui }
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

    /// A code copied from a mail; with Settings › Codes › Delete after copying, the mail goes to Trash
    /// a little later, so the code can be pasted first.
    func copyCode(_ code: String, from m: MessageSummary) {
        copy(code)
        guard UserDefaults.standard.bool(forKey: "deleteAfterCopy") else { return }
        notice = "Code copied. The mail goes to Trash in 20 seconds.".ui
        Task {
            try? await Task.sleep(for: .seconds(20))
            if let still = messages.first(where: { $0.id == m.id }) { delete(still) }
        }
    }

    func copy(_ code: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: code.filter { $0 != " " && $0 != "-" }]],
                                      options: [.expirationDate: Date().addingTimeInterval(90), .localOnly: true])
    }

    private func reload() {
        guard !demo else { return }
        let known = Set(accounts.map(\.id))
        let now = db.messages().filter { known.contains($0.accountID) && $0.mailbox == "INBOX" && !takingOut.contains($0.id) }
            .sorted { $0.date > $1.date }
        // Nothing new (most refreshes): the list isn't told to build itself again.
        if now != messages { messages = now }
        learnFirstSeen()
        settleFollowUps()
        warmRows()
    }

    /// The preview lines and codes of the inbox, worked out ahead over a read-only connection off the main
    /// thread. Without this, each row scrolling into view read its mail's whole text from the database twice
    /// and ran the preview and code rules on it, on the main thread: scrolling a real inbox stuttered.
    @ObservationIgnored private var warming = false
    private func warmRows() {
        guard !demo, !warming, let path = dbPath else { return }
        let cold = messages.filter { previews[$0.id] == nil && bodies[$0.id] == nil && !textless.contains($0.id) }
        guard !cold.isEmpty else { return }
        warming = true
        Task {
            let found = await Task.detached(priority: .utility) { () -> [String: (preview: String, code: String?)] in
                guard let reader = MailDB.reader(path: path) else { return [:] }
                var out: [String: (preview: String, code: String?)] = [:]
                for m in cold {
                    guard let body = reader.body(of: m) else { continue }
                    out[m.id] = (MailPreview.text(body.text), CodeDetector.find(subject: m.subject, in: body))
                }
                return out
            }.value
            for (id, row) in found {
                if previews[id] == nil { previews[id] = row.preview }
                if codes[id] == nil { codes[id] = .some(row.code) }
            }
            // The rest have no text here yet: not asked again row by row.
            for m in cold where found[m.id] == nil { textless.insert(m.id) }
            warming = false
            if !found.isEmpty { previewRevision += 1 }
        }
    }

    /// Answered (a mail in reply, from someone else) or long past: no reminder any more.
    private func settleFollowUps() {
        guard !followUps.isEmpty else { return }
        let mine = Set(accounts.map { $0.email.lowercased() })
        for (id, due) in followUps {
            let answered = messages.contains { $0.inReplyTo == id && !mine.contains($0.from.email.lowercased()) }
            if answered { PhoneNotifier.unschedule(followUp: id) }
            if answered || due < Date().addingTimeInterval(-86_400) { followUps[id] = nil }
        }
        UserDefaults.standard.set(followUps, forKey: "followUps")
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey)
    }

    // MARK: Accounts

    /// Signs in once to check the password, then keeps the account and its password (keychain).
    /// For an OAuth account the password is its refresh token.
    func add(_ account: Account, password: String) async throws {
        try await checkAndKeep(account, password: password)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        save()
        // The sign-in works; the first sync goes on without the sheet, as on the Mac.
        Task {
            await refresh(account)
            await PhoneNotifier.ask()
        }
    }

    /// An OAuth account whose sign-in ran out, signed in again as the same address: the new refresh
    /// token takes the old one's place and sync starts again. Its mail stays.
    func signInAgain(_ account: Account, refreshToken: String) async throws {
        await OAuth.forget(account.id)
        try await checkAndKeep(account, password: refreshToken)
        errors[account.id] = nil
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
        refusals.signedIn(account.id)
    }

    /// Which sign-ins failed, and whether for good, as on the Mac: `refused` OAuth accounts show Sign in again.
    private(set) var refusals = SignInRefusals()

    /// What IMAP and SMTP sign in with: the keychain's password, or for an OAuth account a fresh
    /// access token from the refresh token there. Throws when that refresh fails.
    private func secret(_ account: Account) async throws -> String? {
        let secret = Keychain.password(for: account.id)
        guard let secret, account.oauth != nil else { return secret }
        return try await OAuth.accessToken(for: account, refreshToken: secret)
    }

    private func password(_ account: Account) async -> String? { try? await secret(account) }

    func remove(_ account: Account) {
        Keychain.delete(for: account.id)
        // Again once forgotten: a token refresh finishing before then may have saved a rotated one.
        Task { await OAuth.forget(account.id); Keychain.delete(for: account.id) }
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
        var used: String?
        do {
            guard let password = try await secret(account) else {
                errors[account.id] = "No password in the keychain."
                return
            }
            used = password
            let first = db.count(account: account.id) == 0
            let known = Set(messages.filter { $0.accountID == account.id }.map(\.id))
            let fetched = try await Self.fetch(account, password: password, count: first ? 200 : 50)
            // Removed meanwhile: its mail stays gone.
            guard self.account(account.id) != nil else { return }
            // Settings › Your data: older mail leaves this iPhone (starred and snoozed stay).
            if let cutoff = Keep.chosen.cutoff { db.prune(before: cutoff, keeping: Set(snoozed.keys)) }
            if let listed = fetched.folders {
                db.saveFolders(listed, account: account.id)
                folders = db.folders()
            }
            if let validity = fetched.validity, db.resetIfChanged(account: account.id, uidValidity: validity) {
                bodies = bodies.filter { !$0.key.hasPrefix("\(account.id)/INBOX/") }
            }
            // Archived or deleted a moment ago: the server may not have done it yet (the undo seconds, then the
            // move itself), and its list would bring the mail back for a refresh.
            db.upsert(fetched.list.filter { !takingOut.contains($0.id) })
            _ = db.deleteMissing(account: account.id, from: fetched.list.map(\.uid).min() ?? 0, present: Set(fetched.list.map(\.uid)))
            errors[account.id] = nil
            refusals.signedIn(account.id)
            reload()
            // New since the last look, unread, recent: a notification each (none on a first sync).
            let news = Announce.news(known: known, now: messages.filter { $0.accountID == account.id })
            // Rules first, as on the Mac; only what they leave is announced.
            let unsorted = news.filter { !applyRules(to: $0) }
            if !unsorted.isEmpty { await announce(unsorted, account: account, password: password) }
            await prefetchBodies(account, password: password)
        } catch {
            switch refusals.judge(account, error, token: used ?? "") {
            // A dropped OAuth token: again at once, with a fresh one; a fresh one refused is for good.
            case .retry: await OAuth.dropAccessToken(account.id, token: used ?? ""); await refresh(account)
            case .forGood: errors[account.id] = SignInRefusals.text(account, error)
            case .passing: errors[account.id] = error.localizedDescription
            }
        }
    }

    /// The text of new mail, fetched without marking it read, to find a code; then a notification.
    private func announce(_ news: [MessageSummary], account: Account, password: String) async {
        for m in news.prefix(10) {
            if db.body(of: m) == nil, let raw = try? await onServer(m, { try await $0.fetchRaw(uid: m.uid) }) {
                db.saveBody(MIME.body(of: raw), for: m)
            }
            codes[m.id] = nil
            if let code = code(for: m) {
                PhoneNotifier.code(code, in: m, account: name(of: account))
            } else if verdict(m) == .yes {
                PhoneNotifier.mail(m, account: name(of: account))
            }
        }
    }

    /// A notification tapped: the mail to open (RootView pushes it).
    var opening: String?
    /// The Codes widget tapped.
    var showCodes = false
    /// iPhone: Mail, Calendar or Codes; the menu at the top left; a sheet it opened.
    var place = ProcessInfo.processInfo.arguments.contains("-calendar") ? PhonePlace.calendar : .mail
    var menuOpen = ProcessInfo.processInfo.arguments.contains("-menu")
    var sheet: PhoneSheet?
    /// Choosing mails (Select, or holding one): the bar steps aside.
    var selecting = false
    /// The last action's haptic; RootView plays it, so every way to archive or send (swipe, menu, button) feels the same.
    struct Haptic: Equatable { let id = UUID(); let feedback: SensoryFeedback }
    private(set) var haptic: Haptic?
    func buzz(_ feedback: SensoryFeedback) { haptic = Haptic(feedback: feedback) }
    /// The calendar's search, its pushed event, and New Event from the bar.
    var calendarQuery = ""
    var calendarPath: [PhoneCalendar.Event] = []
    var addingEvent = false
    /// The store the notification buttons reach, from outside SwiftUI.
    nonisolated(unsafe) static weak var live: PhoneStore?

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

    // MARK: Folders

    /// An account's folders: the known kinds first, in the Mac's order, then the rest by name.
    func folderList(of account: String) -> [Folder] {
        let order: [Folder.Role] = [.inbox, .sent, .archive, .drafts, .junk, .trash]
        return folders.filter { $0.account == account }.sorted { a, b in
            let x = a.role.flatMap { order.firstIndex(of: $0) } ?? order.count
            let y = b.role.flatMap { order.firstIndex(of: $0) } ?? order.count
            return x != y ? x < y : a.display.localizedStandardCompare(b.display) == .orderedAscending
        }
    }

    /// A folder's newest 100, fetched now. In the demo, the made-up mail of that kind.
    /// Demo only: mail deleted this session.
    private var demoTrash: [MessageSummary] = []

    /// Back to the inbox from the Trash, the Archive or any folder.
    func restore(_ m: MessageSummary) async throws {
        if demo {
            demoTrash.removeAll { $0.id == m.id }
            var back = m
            back.mailbox = "INBOX"
            messages.append(back)
            messages.sort { $0.date > $1.date }
            return
        }
        try await onServer(m) { try await $0.move(uid: m.uid, to: "INBOX") }
        if let account = account(m.accountID) { await refresh(account) }
    }

    /// A folder emptied for good (the Trash): what's in it can't come back.
    func empty(_ folder: Folder) async throws {
        if demo { demoTrash.removeAll { $0.accountID == folder.account }; return }
        guard let account = account(folder.account), let password = await password(account) else {
            throw IMAPError.badInput("The account or its password is gone.")
        }
        let client = account.client()
        do {
            try await client.connect()
            try await client.login(user: account.username, password: password)
            if try await client.select(folder.name) > 0 { try await client.deleteAll() }
            await client.logout()
        } catch {
            await client.close()
            throw error
        }
    }

    func folderMail(_ folder: Folder) async throws -> [MessageSummary] {
        if demo {
            switch folder.role {
            case .inbox: return messages.filter { $0.accountID == folder.account }
            case .trash: return demoTrash.filter { $0.accountID == folder.account }.sorted { $0.date > $1.date }
            default: return []
            }
        }
        guard let account = account(folder.account), let password = await password(account) else {
            throw IMAPError.badInput("The account or its password is gone.")
        }
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        let total = try await client.select(folder.name)
        let list = try await client.fetchRecent(count: 100, total: total, accountID: account.id)
        await client.logout()
        return list.sorted { $0.date > $1.date }
    }

    // MARK: Archive, delete, read

    private func folder(_ role: Folder.Role, of account: String) -> Folder? {
        folders.first { $0.account == account && $0.role == role }
    }

    func canArchive(_ m: MessageSummary) -> Bool { demo || folder(.archive, of: m.accountID) != nil }

    func archive(_ m: MessageSummary) {
        buzz(.success)
        guard let target = folder(.archive, of: m.accountID)?.name else { takeOut(m, "Archived".ui) { _ in }; return }
        takeOut(m, "Archived".ui) { try await $0.move(uid: m.uid, to: target) }
    }

    /// To the Trash; from the Trash, or without one, gone for good.
    func delete(_ m: MessageSummary) {
        buzz(.impact(weight: .medium))
        // The demo keeps what's deleted, so its Trash can be emptied and mail restored.
        if demo, let trash = folder(.trash, of: m.accountID)?.name, trash != m.mailbox {
            var gone = m
            gone.mailbox = trash
            demoTrash.append(gone)
        }
        if let trash = folder(.trash, of: m.accountID)?.name, trash != m.mailbox {
            takeOut(m, "Moved to the Trash".ui) { try await $0.move(uid: m.uid, to: trash) }
        } else {
            takeOut(m, "Deleted".ui) { try await $0.deletePermanently(uid: m.uid) }
        }
    }

    /// The star: IMAP's \Flagged, so Mail, Gmail and the Mac see it too.
    func toggleFlagged(_ m: MessageSummary) {
        let on = !m.flagged
        buzz(.impact(weight: .light))
        if let i = messages.firstIndex(where: { $0.id == m.id }) { messages[i].flagged = on }
        guard !demo else { return }
        db.setFlagged(m, on)
        Task { try? await onServer(m) { try await $0.setFlagged(uid: m.uid, on) } }
    }

    /// Two lines of a mail's text for the list (MailPreview), once its text is here.
    @ObservationIgnored private var previews: [String: String] = [:]
    /// Rises when fetched texts arrive, so the list shows their previews.
    private(set) var previewRevision = 0
    @ObservationIgnored private var textless: Set<String> = []

    /// What the open mail's view finds in its text (a renewal, dates, a call link, an invitation, the language),
    /// kept per mail, text and day. The view is redrawn often while it scrolls; a profile on a real iPhone
    /// showed these scans running again each time (Apple's data detector alone took most of a second in 30).
    @ObservationIgnored private var scans: [String: Any] = [:]
    private final class Found<T> { let value: T; init(_ value: T) { self.value = value } }

    func scan<T>(_ kind: String, _ id: String, _ text: String, _ work: () -> T) -> T {
        let key = "\(kind)|\(id)|\(text.utf8.count)|\(Int(Date().timeIntervalSince1970 / 86_400))"
        if let known = scans[key] as? Found<T> { return known.value }
        if scans.count > 400 { scans.removeAll() }
        let value = work()
        scans[key] = Found(value)
        return value
    }

    func preview(_ m: MessageSummary) -> String? {
        if let p = previews[m.id] { return p.isEmpty ? nil : p }
        // No text kept yet: remembered, or every redraw of the list asked the database again for each such row.
        if textless.contains(m.id), bodies[m.id] == nil { return nil }
        guard let text = cachedText(m) else { textless.insert(m.id); return nil }
        let p = MailPreview.text(text)
        previews[m.id] = p
        return p.isEmpty ? nil : p
    }

    /// The newest mails' text, fetched once over one connection without marking them read.
    private func prefetchBodies(_ account: Account, password: String) async {
        // One query for which texts are here (asking per mail read and decoded every body, on the main thread).
        let have = db.uidsWithBody(account: account.id)
        let missing = messages.filter { $0.accountID == account.id && $0.mailbox == "INBOX" && !have.contains($0.uid) }.prefix(25).map { $0 }
        guard !missing.isEmpty else { return }
        let raws = (try? await Self.fetchRaws(account, password: password, uids: missing.map(\.uid))) ?? [:]
        // Parsed off the main thread: 25 mails' MIME held the list up while it scrolled.
        let parsed = await Task.detached(priority: .utility) { raws.mapValues { MIME.body(of: $0) } }.value
        for m in missing { if let body = parsed[m.uid] { db.saveBody(body, for: m); previews[m.id] = nil; codes[m.id] = nil; textless.remove(m.id) } }
        previewRevision += 1
        warmRows()
    }

    nonisolated private static func fetchRaws(_ account: Account, password: String, uids: [UInt32]) async throws -> [UInt32: Data] {
        let client = account.client()
        try await client.connect()
        try await client.login(user: account.username, password: password)
        _ = try await client.select("INBOX")
        var out: [UInt32: Data] = [:]
        for uid in uids { if let raw = try? await client.fetchRaw(uid: uid) { out[uid] = raw } }
        await client.logout()
        return out
    }

    func toggleSeen(_ m: MessageSummary) {
        let seen = !m.seen
        buzz(.impact(weight: .light))
        if let i = messages.firstIndex(where: { $0.id == m.id }) { messages[i].seen = seen }
        guard !demo else { return }
        db.setSeen(m, seen)
        Task { try? await onServer(m) { try await $0.markSeen(uid: m.uid, seen) } }
    }

    /// A mail just archived or deleted, still on the server for a few seconds: Undo brings it back.
    struct Removal: Identifiable {
        let id = UUID()
        let message: MessageSummary
        let what: String
        /// What happens on the server once the undo seconds are over; nil for snooze (on this iPhone only).
        let work: (@Sendable (IMAPClient) async throws -> Void)?
    }
    private(set) var removal: Removal?
    /// Mail archived or deleted here that the server may still list: a refresh mustn't show it again.
    @ObservationIgnored private var takingOut: Set<String> = []
    static let removalSeconds: Double = 4

    /// Out of the list at once; to the server after the undo seconds (if Inbox closes before, the
    /// mail simply stays where it was); back if the server says no.
    private func takeOut(_ m: MessageSummary, _ what: String, _ work: @escaping @Sendable (IMAPClient) async throws -> Void) {
        if let earlier = removal { commit(earlier) }
        takingOut.insert(m.id)
        messages.removeAll { $0.id == m.id }
        let r = Removal(message: m, what: what, work: work)
        removal = r
        if !demo { db.remove(m) }
        Task {
            try? await Task.sleep(for: .seconds(Self.removalSeconds))
            if removal?.id == r.id { commit(r) }
        }
    }

    /// Straight to the server: a notification's Delete, where iOS may not wait the undo seconds.
    func commitRemovalNow() { if let r = removal { commit(r) } }

    func undoRemoval() {
        guard let r = removal else { return }
        removal = nil
        takingOut.remove(r.message.id)
        buzz(.impact(flexibility: .soft))
        if r.work == nil { snoozed[r.message.id] = nil; saveSnooze(); PhoneNotifier.unschedule(snooze: r.message.id); return }
        if !demo { db.upsert([r.message]) }
        messages.append(r.message)
        messages.sort { $0.date > $1.date }
    }

    @ObservationIgnored private let lane = ServerLane<Removal>()

    private func commit(_ r: Removal) {
        if removal?.id == r.id { removal = nil }
        guard !demo, r.work != nil else { return }
        // One connection at a time per account, everything waiting on the same one (see ServerLane).
        lane.add(r, lane: r.message.accountID) { [weak self] batch in await self?.carryOut(batch) }
    }

    /// The removals waiting for one account, a connection per folder they are in; back if the server says no.
    private func carryOut(_ batch: [Removal]) async {
        for (_, group) in Dictionary(grouping: batch, by: \.message.mailbox) {
            let works = group.compactMap(\.work)
            do {
                try await onServer(group[0].message) { client in for work in works { try await work(client) } }
            } catch {
                for r in group { takingOut.remove(r.message.id); db.upsert([r.message]) }
                reload()
                errors[group[0].message.accountID] = error.localizedDescription
                continue
            }
            // A refresh that began before the server moved them may still list them: out a little longer.
            let ids = group.map(\.message.id)
            Task { try? await Task.sleep(for: .seconds(10)); for id in ids { takingOut.remove(id) } }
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

    // MARK: Writing

    /// What's being written: a new mail, a reply, a forward, or one taken back with Undo.
    var composing: Compose?
    struct Compose: Identifiable {
        let id = UUID()
        var account: String
        var message: OutgoingMessage
        /// Add the account's signature; not to a mail taken back from the Outbox or a draft, which have it.
        var sign = true
    }

    /// The account's signature (Settings › Accounts), kept under the same key as on the Mac.
    func signature(_ accountID: String) -> String {
        UserDefaults.standard.string(forKey: "signature.\(accountID)")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func setSignature(_ text: String, for accountID: String) {
        UserDefaults.standard.set(text, forKey: "signature.\(accountID)")
    }

    /// Mail waiting to go: a few seconds to undo, then retried while the app is open.
    private(set) var outbox: [OutboxItem] = []
    /// Settings › Sending: how long a sent mail waits so it can be taken back (0: goes at once).
    static var undoSeconds: TimeInterval { UserDefaults.standard.object(forKey: "undoSendSeconds") as? Double ?? 5 }
    private var sender: Task<Void, Never>?
    private var sending: Set<String> = []

    /// Your name on mail you send: Settings, else none (the address alone).
    var myName = UserDefaults.standard.string(forKey: "myName") ?? "" {
        didSet { UserDefaults.standard.set(myName, forKey: "myName") }
    }

    func me(_ account: Account) -> Address { Address(name: myName, email: account.email) }

    /// Everyone to suggest in To, Cc and Bcc, best first: from the mail on this iPhone (as on the Mac).
    func people() -> [Address] {
        let sentBoxes = Set(accounts.compactMap { a in folder(.sent, of: a.id).map { "\(a.id)/\($0.name)" } })
        let sent = messages.filter { sentBoxes.contains("\($0.accountID)/\($0.mailbox)") }
        let received = messages.filter { !sentBoxes.contains("\($0.accountID)/\($0.mailbox)") }
        return Recipients.ranked(sent: sent, received: received, own: Set(accounts.map { $0.email.lowercased() }))
    }

    /// A new mail; to someone, from the account their mail came to.
    func newMail(to person: Address? = nil, from accountID: String? = nil) {
        guard let account = accounts.first(where: { $0.id == (accountID ?? selectedAccount) }) ?? accounts.first else { return }
        composing = Compose(account: account.id, message: OutgoingMessage(from: me(account), to: person.map { [$0] } ?? [], subject: "", body: ""))
    }

    func reply(_ m: MessageSummary, all: Bool) {
        guard let account = account(m.accountID) else { return }
        composing = Compose(account: account.id, message: .reply(to: m, body: bodies[m.id]?.text ?? "", from: me(account), all: all))
    }

    func forward(_ m: MessageSummary) {
        guard let account = account(m.accountID) else { return }
        composing = Compose(account: account.id, message: .forward(m, body: bodies[m.id]?.text ?? "", from: me(account)))
    }

    /// Into the Outbox: it goes after the undo seconds, or at `at` (Send Later). There's no
    /// server: the iPhone sends it then if iOS lets Inbox run, else a notification asks to open it.
    func queue(_ message: OutgoingMessage, account: String, at: Date? = nil, followUp days: Int = 0) throws {
        try message.validate()
        if days > 0 {
            // A notification set now comes even with Inbox closed; a reply that arrives first takes it back.
            let due = (at ?? Date()).addingTimeInterval(TimeInterval(days) * 86_400)
            followUps[message.messageID] = due
            UserDefaults.standard.set(followUps, forKey: "followUps")
            PhoneNotifier.followUp(message.messageID, subject: message.subject, to: message.to.map(\.display).joined(separator: ", "), at: due)
        }
        know(message)
        let item = OutboxItem(account: account, message: message, sendAfter: at ?? Date().addingTimeInterval(Self.undoSeconds))
        if demo { outbox.append(item) } else { db.enqueue(item); outbox = db.outbox() }
        if at != nil { PhoneNotifier.scheduled(item) }
        buzz(.success)
        startSending()
    }

    /// Mail waiting for a time set with Send Later (not the few undo seconds), soonest first.
    var scheduled: [OutboxItem] {
        outbox.filter { !$0.failed && $0.attempts == 0 && $0.sendAfter.timeIntervalSinceNow > Self.undoSeconds + 1 }
            .sorted { $0.sendAfter < $1.sendAfter }
    }

    /// When the next scheduled mail is due, for asking iOS to wake Inbox then.
    var nextScheduled: Date? { scheduled.first?.sendAfter }

    func sendNow(_ id: String) {
        guard var item = outbox.first(where: { $0.id == id }) else { return }
        item.sendAfter = Date()
        if demo { outbox.removeAll { $0.id == id }; outbox.append(item) } else { db.enqueue(item); outbox = db.outbox() }
        PhoneNotifier.unschedule(id)
    }

    /// Deleted before it went; nothing reaches anyone.
    func cancelScheduled(_ id: String) {
        if !demo { db.removeFromOutbox(id) }
        outbox.removeAll { $0.id == id }
        PhoneNotifier.unschedule(id)
    }

    /// Woken in the background: whatever is due goes now, one after another.
    func sendDue() async {
        if !demo { outbox = db.outbox() }
        for item in outbox where !item.failed && item.sendAfter <= Date() && !sending.contains(item.id) {
            sending.insert(item.id)
            await deliver(item)
        }
    }

    /// Taken back before it went: back into the compose sheet.
    func undo(_ id: String) {
        guard let item = outbox.first(where: { $0.id == id }), !sending.contains(id) else { return }
        if !demo { db.removeFromOutbox(id) }
        outbox.removeAll { $0.id == id }
        PhoneNotifier.unschedule(id)
        buzz(.impact(flexibility: .soft))
        composing = Compose(account: item.account, message: item.message, sign: false)
    }

    func startSending() {
        guard sender == nil else { return }
        if !demo { outbox = db.outbox() }
        sender = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for item in self.outbox where !item.failed && item.sendAfter <= Date() && !self.sending.contains(item.id) {
                    self.sending.insert(item.id)
                    Task { await self.deliver(item) }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// SMTP, then a copy in Sent where the server keeps none, as on the Mac. A refusal that won't
    /// change stops; anything else is tried again later, waiting longer each time.
    private func deliver(_ item: OutboxItem) async {
        defer { sending.remove(item.id) }
        if demo { outbox.removeAll { $0.id == item.id }; return }
        defer { outbox = db.outbox() }
        var used: String?
        do {
            // An OAuth token refresh that fails (offline, the provider's bad moment) throws: tried again later.
            guard let account = account(item.account), let password = try await secret(account) else {
                db.recordFailure(item.id, error: "The account or its password is gone.", retryAt: Date(), permanent: true)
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
            PhoneNotifier.unschedule(item.id)
            await dropDraft(item.message, account: account, password: password)
            if !account.serverKeepsSentCopy {
                let client = account.client()
                try? await client.connect()
                try? await client.login(user: account.username, password: password)
                if let sent = try? await client.sentMailbox() { try? await client.append(raw, to: sent) }
                await client.logout()
            }
        } catch {
            var permanent = (error as? SMTPError)?.isPermanent ?? (error is OutgoingMessage.Problem)
            var text = error.localizedDescription
            if let account = account(item.account), account.oauth != nil, IMAPError.refusesSignIn(error) {
                // A stale access token is dropped and the mail goes again at once; only a sign-in refused for good stops it.
                if refusals.judge(account, error, token: used ?? "") == .retry {
                    await OAuth.dropAccessToken(account.id, token: used ?? "")
                    await deliver(item)
                    return
                }
                permanent = true
                text = SignInRefusals.text(account, error)
                errors[account.id] = text
            }
            let wait = min(30 * pow(2, Double(item.attempts)), 1800)
            db.recordFailure(item.id, error: text, retryAt: Date().addingTimeInterval(wait), permanent: permanent)
        }
    }

    // MARK: Conversations

    /// A mail and the others of its conversation, newest first.
    func conversation(of m: MessageSummary) -> [MessageSummary] {
        Threads.conversation(of: m, in: messages.filter { $0.accountID == m.accountID })
    }

    // MARK: Demo

    /// Two made-up accounts and a morning's mail, a code among it: what the screenshots show.
    private func loadDemo() {
        accounts = [Account(email: "you@icloud.com", provider: .icloud), Account(email: "you@gmail.com", provider: .gmail)]
        folders = accounts.flatMap { a in
            [Folder(account: a.id, name: "INBOX", delimiter: "/", attributes: []),
             Folder(account: a.id, name: "Archive", delimiter: "/", attributes: ["\\Archive"]),
             Folder(account: a.id, name: "Trash", delimiter: "/", attributes: ["\\Trash"])]
        }
        // `-expired`: a Microsoft account whose sign-in ran out, to show Sign in again.
        if ProcessInfo.processInfo.arguments.contains("-expired") {
            let outlook = Account(email: "you@outlook.com", provider: .outlook, smtpHost: "smtp.office365.com", smtpPort: 587, oauth: OAuth.microsoft.id)
            accounts.append(outlook)
            refusals.refused.insert(outlook.id)
            errors[outlook.id] = SignInRefusals.text(outlook, IMAPError.refused("NO AUTHENTICATE failed."))
        }
        // `-compose`: a formatted made-up draft open, to show the formatting bar.
        if ProcessInfo.processInfo.arguments.contains("-compose") {
            let lines = [RichParagraph([RichRun("Hi Mara,")]), RichParagraph([]),
                         RichParagraph([RichRun("The "), RichRun("studio visit", RichStyle(bold: true)), RichRun(" is "),
                                        RichRun("Thursday", RichStyle(underline: true, color: "#0040dd")), RichRun(":")]),
                         RichParagraph([RichRun("• bring the "), RichRun("floor plan", RichStyle(italic: true))]),
                         RichParagraph([RichRun("• "), RichRun("samples", RichStyle(font: "Georgia", size: 18))])]
            var draft = OutgoingMessage(from: Address(name: "", email: "you@icloud.com"), to: [Address(name: "Mara Lindqvist", email: "mara@studio.example")],
                                        subject: "Studio visit", body: lines.map(\.text).joined(separator: "\n"))
            draft.html = RichText.html(lines)
            composing = Compose(account: accounts[0].id, message: draft, sign: false)
        }
        let now = Date()
        func mail(_ uid: UInt32, _ account: Int, _ name: String, _ email: String, _ subject: String, minutes: Double, seen: Bool, _ text: String,
                  mailbox: String = "INBOX", id: String = "", replyTo: String? = nil, html: String? = nil, calendar: String? = nil) {
            var m = MessageSummary(accountID: accounts[account].id, mailbox: mailbox, uid: uid, from: Address(name: name, email: email),
                                   to: [Address(name: "", email: accounts[account].email)],
                                   subject: subject, date: now.addingTimeInterval(-minutes * 60), seen: seen, messageID: id)
            m.inReplyTo = replyTo
            messages.append(m)
            bodies[m.id] = MIME.Body(text: text, html: html, attachments: name == "Mara Lindqvist" ? ["floor-plan.pdf"] : [],
                                     auth: MailAuth.Result(verdict: email.hasSuffix("github.com") ? .verified : nil, reasons: []),
                                     calendar: calendar,
                                     smime: name == "Mara Lindqvist" ? SMIME(kind: .signed) : nil)
        }
        // `-many 400`: that many older mails with long bodies, to measure the list as a real inbox.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-many"), args.indices.contains(i + 1), let n = Int(args[i + 1]) {
            let long = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ", count: 300)
            for k in 0..<n {
                mail(UInt32(10_000 + k), k % 2, "Sender \(k)", "sender\(k)@shop.example", "Newsletter number \(k)", minutes: Double(60 * 30 + k * 60), seen: k % 3 == 0,
                     long, html: "<table><tr><td><p>" + long + "</p><img src=\"https://img.shop.example/\(k).png\"></td></tr></table>")
            }
        }
        // A subscription about to renew, three weeks from now (made up), for the renewal card.
        let renews = now.addingTimeInterval(21 * 86_400).formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "en_GB")))
        mail(21, 0, "Streamly", "billing@streamly.example", "Your Premium plan", minutes: 60 * 30, seen: true,
             "Thanks for watching with Streamly.\n\nYour Premium plan renews on \(renews) for €9.99. You can cancel any time in your account.")
        mail(1, 1, "GitHub", "noreply@github.com", "Your GitHub sign-in code", minutes: 1, seen: false,
             "Here is your GitHub sign-in code: 482913\n\nIt expires in 10 minutes. If you didn't try to sign in, you can ignore this mail.")
        mail(2, 0, "Mara Lindqvist", "mara@studio.example", "Studio visit on Thursday", minutes: 18, seen: false,
             "Hi! Thursday at 10 works for us. I'll send the floor plan before then. Shall we meet at the entrance?")
        mail(3, 1, "Deutsche Bahn", "noreply@bahn.de", "Ihre Fahrkarte: Hamburg → Berlin", minutes: 64, seen: true,
             "Gute Reise! Ihre Fahrkarte für den 17. Dezember liegt im Anhang.")
        // A conversation: yours, Jo's answer, then Jo again.
        mail(10, 0, "You", "you@icloud.com", "Photos from the weekend", minutes: 60 * 50, seen: true,
             "Here are the first ones from the lake! More once I've sorted them.", mailbox: "Sent Messages", id: "<t1@demo>")
        mail(11, 0, "Jo Okafor", "jo@example.org", "Re: Photos from the weekend", minutes: 60 * 26, seen: true,
             "Wow, the light on the water! Can you send the one with the boat in full size?", id: "<t2@demo>", replyTo: "<t1@demo>")
        mail(4, 0, "Jo Okafor", "jo@example.org", "Re: Photos from the weekend", minutes: 190, seen: true,
             "These came out so well. Sending the rest tonight.", id: "<t3@demo>", replyTo: "<t2@demo>")
        // A made-up invitation, in Tokyo time.
        mail(8, 0, "Kenji Watanabe", "kenji@watanabe-design.example", "Invitation: Design review", minutes: 30, seen: false,
             "Kenji invited you to Design review.", calendar: """
             BEGIN:VCALENDAR
             METHOD:REQUEST
             BEGIN:VEVENT
             UID:demo-design-review@watanabe-design.example
             SEQUENCE:0
             SUMMARY:Design review
             DTSTART;TZID=Asia/Tokyo:20261217T150000
             DTEND;TZID=Asia/Tokyo:20261217T160000
             LOCATION:Zoom
             ORGANIZER;CN=Kenji Watanabe:mailto:kenji@watanabe-design.example
             END:VEVENT
             END:VCALENDAR
             """)
        // A made-up scam: its link says one site and goes to another.
        mail(7, 1, "Lumen Bank", "security@lumen-bank-verify.example", "Unusual sign-in: confirm your account", minutes: 95, seen: false,
             "We noticed an unusual sign-in. Confirm your details within 24 hours.", html: """
             <p>Dear customer,</p><p>We noticed an unusual sign-in to your account. Please confirm your details within 24 hours.</p>
             <p><a href="https://lumen-bank-verify.example/login">lumenbank.example</a></p>
             """)
        mail(5, 0, "Apple", "no_reply@email.apple.com", "Your receipt from Apple", minutes: 60 * 26, seen: true,
             "Thank you for your purchase.", html: """
             <div style="font:15px -apple-system;max-width:560px;margin:auto">
             <img src="https://receipts.example/logo.png" width="40" height="40" alt="">
             <h2>Receipt</h2><p>Thank you for your purchase.</p>
             <table width="100%"><tr><td>iCloud+ 50 GB</td><td align="right">0,99 €</td></tr>
             <tr><td><b>Total</b></td><td align="right"><b>0,99 €</b></td></tr></table></div>
             """)
        messages.sort { $0.date > $1.date }
        // One mail snoozed until tomorrow morning, so the Snoozed row shows (not saved).
        if let receipt = messages.first(where: { $0.subject == "Your receipt from Apple" }) {
            snoozed[receipt.id] = SendLater.choices(now: now).first { $0.title == "Tomorrow morning, 8:00" }?.date
        }
        // One mail held with Send Later, so the Scheduled row shows.
        let monday = SendLater.choices(now: now).last!.date
        outbox.append(OutboxItem(account: accounts[0].id, message: OutgoingMessage(
            from: Address(name: "", email: accounts[0].email), to: [Address(name: "Jo Okafor", email: "jo@example.org")],
            subject: "The rest of the lake photos", body: "Here they are, as promised!"), sendAfter: monday))
        lastRefresh = now
    }

    private func onServer<T: Sendable>(_ m: MessageSummary, _ work: @escaping @Sendable (IMAPClient) async throws -> T) async throws -> T {
        guard let account = account(m.accountID), let password = await password(account) else {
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

/// Settings › Codes › Find codes, read once and kept in step: every row asks for it at every draw, and
/// asking UserDefaults each time showed up in the profile of a scrolling list.
@MainActor
private enum CodesSetting {
    static var on: Bool { _ = watch; return value }
    private static var value = read()
    private static func read() -> Bool { UserDefaults.standard.object(forKey: "findCodes") as? Bool ?? true }
    private static let watch: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { value = read() } }
}
