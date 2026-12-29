import Foundation
import SQLite3

/// Mail kept on the Mac: the list, opened bodies, and a full-text index.
/// SQLite with FTS5, both part of macOS. Used from one thread (the app's
/// main actor); `:memory:` for tests.
public final class MailDB {
    private var db: OpaquePointer?

    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// A second, read-only connection to the same file, for reading bodies off the main thread (the store is
    /// in WAL mode, so it reads beside the writer). Nil for a store in memory or one that can't be opened.
    public static func reader(path: String) -> MailDB? {
        guard path != ":memory:" else { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        sqlite3_busy_timeout(handle, 2000)
        return MailDB(readOnly: handle)
    }

    private init(readOnly handle: OpaquePointer?) { db = handle }

    public init(path: String) throws {
        if path != ":memory:" {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Failure(description: "Can't open \(path)") }
        // A cache from before folders (0.2.x) knows no mailbox column: it is
        // only a copy of the server, so it's dropped and fetched again.
        var columns: [String] = []
        query("PRAGMA table_info(message)", []) { columns.append($0.text(1)) }
        if !columns.isEmpty, !columns.contains("mailbox") {
            try exec("DROP TABLE message; DROP TABLE IF EXISTS body; DROP TABLE IF EXISTS search; DROP TABLE IF EXISTS mailbox;")
        }
        try exec("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS message (
              account TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
              from_name TEXT, from_email TEXT, recipients TEXT, subject TEXT,
              date REAL, seen INTEGER, flagged INTEGER, message_id TEXT,
              PRIMARY KEY (account, mailbox, uid));
            CREATE INDEX IF NOT EXISTS message_date ON message (date DESC);
            CREATE TABLE IF NOT EXISTS body (
              account TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
              text TEXT, html TEXT, attachments TEXT,
              PRIMARY KEY (account, mailbox, uid));
            CREATE TABLE IF NOT EXISTS mailbox (
              account TEXT NOT NULL, name TEXT NOT NULL, uidvalidity INTEGER,
              PRIMARY KEY (account, name));
            CREATE TABLE IF NOT EXISTS folder (account TEXT NOT NULL, list TEXT NOT NULL, PRIMARY KEY (account));
            CREATE TABLE IF NOT EXISTS outbox (
              id TEXT PRIMARY KEY, account TEXT NOT NULL, message TEXT NOT NULL,
              send_after REAL NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT, failed INTEGER NOT NULL DEFAULT 0);
            CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(
              account UNINDEXED, mailbox UNINDEXED, uid UNINDEXED, sender, subject, body,
              tokenize = 'unicode61 remove_diacritics 2');
            """)
        // Columns added in 0.6: added in place, the rest of the cache kept.
        addColumn("message", "in_reply_to TEXT")
        addColumn("body", "auth TEXT")
        addColumn("body", "calendar TEXT")
        addColumn("body", "unsubscribe TEXT")
        addColumn("body", "smime TEXT")
        addColumn("body", "files TEXT")
        // 0.12: when the server got it (a sender can't fake it), and the Screener's lookup by sender.
        addColumn("message", "received REAL")
        try? exec("CREATE INDEX IF NOT EXISTS message_sender ON message (lower(from_email))")
        // 0.12: a search row's rowid is its message's rowid, so it's found directly. Before, each
        // write looked it up by account/mailbox/uid, which a full-text table can only scan.
        var version: Int64 = 0
        query("PRAGMA user_version", []) { version = $0.int(0) }
        if version < 1 {
            transaction {
                run("DELETE FROM search")
                run("""
                    INSERT INTO search (rowid, account, mailbox, uid, sender, subject, body)
                    SELECT m.rowid, m.account, m.mailbox, m.uid, COALESCE(m.from_name, '') || ' ' || COALESCE(m.from_email, ''),
                      COALESCE(m.subject, ''), COALESCE(b.text, '')
                    FROM message m LEFT JOIN body b ON b.account = m.account AND b.mailbox = m.mailbox AND b.uid = m.uid
                    """)
                run("PRAGMA user_version = 1")
            }
        }
    }

    /// The message's rowid, which its search row shares.
    private func rowid(_ account: String, _ mailbox: String, _ uid: Int64) -> Int64? {
        var id: Int64?
        query("SELECT rowid FROM message WHERE account = ? AND mailbox = ? AND uid = ?", [account, mailbox, uid]) { id = $0.int(0) }
        return id
    }

    private func addColumn(_ table: String, _ column: String) {
        var have: [String] = []
        query("PRAGMA table_info(\(table))", []) { have.append($0.text(1)) }
        let name = String(column.split(separator: " ")[0])
        if !have.contains(name) { try? exec("ALTER TABLE \(table) ADD COLUMN \(column)") }
    }

    deinit { sqlite3_close(db) }

    // MARK: Messages

    public func upsert(_ messages: [MessageSummary]) {
        transaction {
            for m in messages {
                run("""
                    INSERT INTO message (account, mailbox, uid, from_name, from_email, recipients, subject, date, seen, flagged,
                      message_id, in_reply_to, received) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT (account, mailbox, uid) DO UPDATE SET seen = excluded.seen, flagged = excluded.flagged,
                      subject = excluded.subject, from_name = excluded.from_name, from_email = excluded.from_email,
                      in_reply_to = excluded.in_reply_to, received = COALESCE(excluded.received, received)
                    """, m.accountID, m.mailbox, Int64(m.uid), m.from.name, m.from.email, Self.json(m.to), m.subject,
                    m.date.timeIntervalSince1970, m.seen ? 1 : 0, m.flagged ? 1 : 0, m.messageID, m.inReplyTo,
                    m.received?.timeIntervalSince1970)
                index(m, body: nil)
            }
        }
    }

    /// Newest first, every mailbox.
    public func messages(limit: Int = 10000) -> [MessageSummary] {
        var out: [MessageSummary] = []
        query("""
            SELECT account, mailbox, uid, from_name, from_email, recipients, subject, date, seen, flagged, message_id, in_reply_to
            FROM message ORDER BY date DESC LIMIT ?
            """, [Int64(limit)]) { out.append(Self.summary($0)) }
        return out
    }

    /// A row of account, mailbox, uid, from_name, from_email, recipients, subject, date, seen, flagged, message_id, in_reply_to.
    private static func summary(_ row: Row) -> MessageSummary {
        MessageSummary(
            accountID: row.text(0), mailbox: row.text(1), uid: UInt32(row.int(2)),
            from: Address(name: row.text(3), email: row.text(4)),
            to: (try? JSONDecoder().decode([Address].self, from: Data(row.text(5).utf8))) ?? [],
            subject: row.text(6), date: Date(timeIntervalSince1970: row.double(7)),
            seen: row.int(8) != 0, flagged: row.int(9) != 0, messageID: row.text(10), inReplyTo: row.optionalText(11))
    }

    /// The mail matching some words, newest first, from everything kept:
    /// search reaches past what the list holds in memory.
    public func searchMessages(_ typed: String, limit: Int = 500) -> [MessageSummary] {
        guard let match = Self.ftsQuery(typed) else { return [] }
        var out: [MessageSummary] = []
        query("""
            SELECT m.account, m.mailbox, m.uid, m.from_name, m.from_email, m.recipients, m.subject, m.date, m.seen, m.flagged,
              m.message_id, m.in_reply_to
            FROM search s JOIN message m ON m.account = s.account AND m.mailbox = s.mailbox AND m.uid = s.uid
            WHERE search MATCH ? ORDER BY m.date DESC LIMIT ?
            """, [match, Int64(limit)]) { out.append(Self.summary($0)) }
        return out
    }

    public func count(account: String, mailbox: String = "INBOX") -> Int {
        var n = 0
        query("SELECT count(*) FROM message WHERE account = ? AND mailbox = ?", [account, mailbox]) { n = Int($0.int(0)) }
        return n
    }

    /// Messages the server no longer has: among UIDs from `lowest` up to the
    /// highest fetched, any not in `present` were deleted or moved elsewhere.
    /// Above the highest stays: mail that came after this fetch began.
    @discardableResult
    public func deleteMissing(account: String, mailbox: String = "INBOX", from lowest: UInt32, present: Set<UInt32>) -> Int {
        var gone: [Int64] = []
        let highest = present.max().map(Int64.init) ?? .max   // nothing fetched: the mailbox is empty
        query("SELECT uid FROM message WHERE account = ? AND mailbox = ? AND uid >= ? AND uid <= ?",
              [account, mailbox, Int64(lowest), highest]) { row in
            if !present.contains(UInt32(row.int(0))) { gone.append(row.int(0)) }
        }
        transaction { for uid in gone { delete(account: account, mailbox: mailbox, uid: uid) } }
        return gone.count
    }

    // MARK: Full sync

    public func uids(account: String, mailbox: String) -> Set<UInt32> {
        var out = Set<UInt32>()
        query("SELECT uid FROM message WHERE account = ? AND mailbox = ?", [account, mailbox]) { out.insert(UInt32($0.int(0))) }
        return out
    }

    /// Lowercased sender → their oldest mail kept, for the Screener.
    public func senderFirstSeen() -> [String: Date] {
        var out: [String: Date] = [:]
        // The server's receive time where known: a spammer writing "Date: 2000" isn't an old friend.
        query("SELECT lower(from_email), min(COALESCE(received, date)) FROM message GROUP BY lower(from_email)", []) {
            out[$0.text(0)] = Date(timeIntervalSince1970: $0.double(1))
        }
        return out
    }

    /// UID → sender and date, oldest first, for an export's "From " lines.
    public func envelopes(account: String, mailbox: String) -> [(uid: UInt32, from: String, date: Date)] {
        var out: [(uid: UInt32, from: String, date: Date)] = []
        query("SELECT uid, from_email, date FROM message WHERE account = ? AND mailbox = ? ORDER BY date", [account, mailbox]) {
            out.append((UInt32($0.int(0)), $0.text(1), Date(timeIntervalSince1970: $0.double(2))))
        }
        return out
    }

    /// Mailboxes with mail kept for an account.
    public func mailboxes(account: String) -> [String] {
        var out: [String] = []
        query("SELECT DISTINCT mailbox FROM message WHERE account = ?", [account]) { out.append($0.text(0)) }
        return out
    }

    /// Read and flagged as the server has them now.
    public func applyFlags(account: String, mailbox: String, _ flags: [UInt32: (seen: Bool, flagged: Bool)]) {
        transaction {
            for (uid, f) in flags {
                run("UPDATE message SET seen = ?, flagged = ? WHERE account = ? AND mailbox = ? AND uid = ? AND (seen != ? OR flagged != ?)",
                    f.seen ? 1 : 0, f.flagged ? 1 : 0, account, mailbox, Int64(uid), f.seen ? 1 : 0, f.flagged ? 1 : 0)
            }
        }
    }

    public func remove(account: String, mailbox: String, uids: Set<UInt32>) {
        transaction { for uid in uids { delete(account: account, mailbox: mailbox, uid: Int64(uid)) } }
    }

    /// Mail older than `date` leaves the Mac, flagged mail excepted. Returns how many.
    @discardableResult
    public func prune(before date: Date, keeping: Set<String> = []) -> Int {
        var old: [(String, String, Int64)] = []
        // By when the server got it, as the sync's SEARCH SINCE does: a fresh mail with an old
        // Date: header isn't fetched and pruned again every pass. `keeping`: ids still wanted (snoozed).
        query("SELECT account, mailbox, uid FROM message WHERE COALESCE(received, date) < ? AND flagged = 0", [date.timeIntervalSince1970]) {
            let id = "\($0.text(0))/\($0.text(1))/\($0.int(2))"
            if !keeping.contains(id) { old.append(($0.text(0), $0.text(1), $0.int(2))) }
        }
        transaction { for (a, m, u) in old { delete(account: a, mailbox: m, uid: u) } }
        return old.count
    }

    public func setSeen(_ m: MessageSummary, _ seen: Bool) {
        run("UPDATE message SET seen = ? WHERE account = ? AND mailbox = ? AND uid = ?", seen ? 1 : 0, m.accountID, m.mailbox, Int64(m.uid))
    }

    public func setFlagged(_ m: MessageSummary, _ on: Bool) {
        run("UPDATE message SET flagged = ? WHERE account = ? AND mailbox = ? AND uid = ?", on ? 1 : 0, m.accountID, m.mailbox, Int64(m.uid))
    }

    /// Gone from this mailbox (moved, deleted); its body and index entry too.
    public func remove(_ m: MessageSummary) {
        transaction { delete(account: m.accountID, mailbox: m.mailbox, uid: Int64(m.uid)) }
    }

    /// UIDs only mean something within one UIDVALIDITY. When the server
    /// starts a new one for a mailbox, everything kept for it is dropped.
    /// Returns whether it was.
    @discardableResult
    public func resetIfChanged(account: String, mailbox: String = "INBOX", uidValidity: UInt32) -> Bool {
        var stored: Int64?
        query("SELECT uidvalidity FROM mailbox WHERE account = ? AND name = ?", [account, mailbox]) { stored = $0.int(0) }
        run("INSERT INTO mailbox VALUES (?, ?, ?) ON CONFLICT (account, name) DO UPDATE SET uidvalidity = excluded.uidvalidity",
            account, mailbox, Int64(uidValidity))
        guard let stored, stored != Int64(uidValidity) else { return false }
        transaction {
            for table in ["message", "body", "search"] { run("DELETE FROM \(table) WHERE account = ? AND mailbox = ?", account, mailbox) }
        }
        return true
    }

    /// Everything kept for an account: mail, folders, UIDVALIDITYs, unsent mail.
    public func removeAccount(_ account: String) {
        transaction {
            for table in ["message", "body", "search", "mailbox", "folder", "outbox"] {
                run("DELETE FROM \(table) WHERE account = ?", account)
            }
        }
    }

    private func delete(account: String, mailbox: String, uid: Int64) {
        if let id = rowid(account, mailbox, uid) { run("DELETE FROM search WHERE rowid = ?", id) }
        for table in ["message", "body"] {
            run("DELETE FROM \(table) WHERE account = ? AND mailbox = ? AND uid = ?", account, mailbox, uid)
        }
    }

    // MARK: Folders

    public func saveFolders(_ folders: [Folder], account: String) {
        run("INSERT OR REPLACE INTO folder VALUES (?, ?)", account, Self.json(folders))
    }

    public func folders() -> [Folder] {
        var out: [Folder] = []
        query("SELECT list FROM folder", []) { row in
            out += (try? JSONDecoder().decode([Folder].self, from: Data(row.text(0).utf8))) ?? []
        }
        return out
    }

    // MARK: Bodies

    public func saveBody(_ body: MIME.Body, for m: MessageSummary) {
        transaction {
            run("INSERT OR REPLACE INTO body (account, mailbox, uid, text, html, attachments, auth, calendar, unsubscribe, smime, files) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                m.accountID, m.mailbox, Int64(m.uid), body.text, body.html, Self.json(body.attachments), body.auth.map(Self.json), body.calendar,
                body.unsubscribe.map(Self.json), body.smime.map(Self.json), body.files.map(Self.json))
            index(m, body: body.text)
        }
    }

    /// Kept bodies of this account whose sender check said nothing: fetched again when next opened,
    /// so a better check (iCloud's split results, Hide My Email) can run on the headers.
    public func forgetUncheckedBodies(account: String) {
        run("DELETE FROM body WHERE account = ? AND (auth IS NULL OR auth NOT LIKE '%verdict%')", account)
    }

    /// Kept bodies read as Latin-1 though they were UTF-8 ("Ã¤" for "ä"): fetched again when next opened,
    /// now that the charset is read right. Returns how many.
    @discardableResult
    public func forgetGarbledBodies() -> Int {
        let soup = ["Ã¤", "Ã¶", "Ã¼", "ÃŸ", "Ã„", "Ã–", "Ãœ", "Ã©", "Ã¨", "Ã¡", "Ã³", "Ã±", "â€™", "â€œ", "â€“", "â€¦"]
        let test = soup.map { _ in "text LIKE ?" }.joined(separator: " OR ")
        var ids: [(String, String, Int64)] = []
        query("SELECT account, mailbox, uid FROM body WHERE \(test)", soup.map { "%\($0)%" }) { row in
            ids.append((row.text(0), row.text(1), row.int(2)))
        }
        for (a, m, u) in ids { run("DELETE FROM body WHERE account = ? AND mailbox = ? AND uid = ?", a, m, u) }
        return ids.count
    }

    /// Kept bodies of mail from Sign in with Apple's relay: fetched again when next opened, so the
    /// real sender is read from the headers.
    public func forgetAppleRelayBodies() {
        run("""
            DELETE FROM body WHERE EXISTS (SELECT 1 FROM message WHERE message.account = body.account
              AND message.mailbox = body.mailbox AND message.uid = body.uid
              AND message.from_email LIKE '%@privaterelay.appleid.com')
            """)
    }

    /// The uids of a mailbox whose text is kept: one query, where asking `body(of:)` per mail reads and
    /// decodes every body just to learn it's there.
    public func uidsWithBody(account: String, mailbox: String = "INBOX") -> Set<UInt32> {
        var out = Set<UInt32>()
        query("SELECT uid FROM body WHERE account = ? AND mailbox = ?", [account, mailbox]) { row in out.insert(UInt32(row.int(0))) }
        return out
    }

    public func body(of m: MessageSummary) -> MIME.Body? {
        var out: MIME.Body?
        query("SELECT text, html, attachments, auth, calendar, unsubscribe, smime, files FROM body WHERE account = ? AND mailbox = ? AND uid = ?",
              [m.accountID, m.mailbox, Int64(m.uid)]) { row in
            out = MIME.Body(text: row.text(0), html: row.optionalText(1),
                            attachments: (try? JSONDecoder().decode([String].self, from: Data(row.text(2).utf8))) ?? [],
                            auth: row.optionalText(3).flatMap { try? JSONDecoder().decode(MailAuth.Result.self, from: Data($0.utf8)) },
                            calendar: row.optionalText(4),
                            unsubscribe: row.optionalText(5).flatMap { try? JSONDecoder().decode(Unsubscribe.self, from: Data($0.utf8)) },
                            smime: row.optionalText(6).flatMap { try? JSONDecoder().decode(SMIME.self, from: Data($0.utf8)) })
            out?.files = row.optionalText(7).flatMap { try? JSONDecoder().decode([MIME.File].self, from: Data($0.utf8)) }
        }
        return out
    }

    // MARK: Attachments

    public static func isPicture(_ name: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "bmp", "svg", "heic", "tif", "tiff"].contains((name as NSString).pathExtension.lowercased())
    }

    /// Every attachment named in a kept body: the message's id and the
    /// file's name, newest mail first. `inline`: a picture in a mail whose HTML places pictures of its
    /// own (cid:), so most likely a logo or an icon of the mail's layout, not a file sent along; `bytes`
    /// its size. Both by the file itself for mail read since files are kept (MIME.File). For a body kept
    /// before, by the mail (any picture in a mail that places pictures), and no size.
    public func attachments(limit: Int = 2000) -> [(id: String, name: String, inline: Bool, bytes: Int?)] {
        var out: [(String, String, Bool, Int?)] = []
        query("""
            SELECT b.account, b.mailbox, b.uid, b.attachments, (b.html LIKE '%cid:%'), b.files FROM body b
            JOIN message m ON m.account = b.account AND m.mailbox = b.mailbox AND m.uid = b.uid
            WHERE b.attachments != '[]' ORDER BY m.date DESC LIMIT ?
            """, [Int64(limit)]) { row in
            let names = (try? JSONDecoder().decode([String].self, from: Data(row.text(3).utf8))) ?? []
            let id = "\(row.text(0))/\(row.text(1))/\(row.int(2))"
            if let files = row.optionalText(5).flatMap({ try? JSONDecoder().decode([MIME.File].self, from: Data($0.utf8)) }), files.map(\.name) == names {
                for f in files { out.append((id, f.name, f.inline, f.bytes)) }
            } else {
                for name in names { out.append((id, name, row.int(4) != 0 && Self.isPicture(name), nil)) }
            }
        }
        return out
    }

    // MARK: Outbox

    /// Mail waiting to go: queued with a short delay for Undo, kept across
    /// quits, retried after failures.
    public func enqueue(_ item: OutboxItem) {
        run("INSERT OR REPLACE INTO outbox VALUES (?,?,?,?,?,?,?)", item.id, item.account, Self.json(item.message),
            item.sendAfter.timeIntervalSince1970, Int64(item.attempts), item.lastError, item.failed ? 1 : 0)
    }

    public func outbox() -> [OutboxItem] {
        var out: [OutboxItem] = []
        query("SELECT id, account, message, send_after, attempts, last_error, failed FROM outbox ORDER BY send_after", []) { row in
            guard let message = try? JSONDecoder().decode(OutgoingMessage.self, from: Data(row.text(2).utf8)) else { return }
            out.append(OutboxItem(id: row.text(0), account: row.text(1), message: message,
                                  sendAfter: Date(timeIntervalSince1970: row.double(3)), attempts: Int(row.int(4)),
                                  lastError: row.optionalText(5), failed: row.int(6) != 0))
        }
        return out
    }

    public func removeFromOutbox(_ id: String) {
        run("DELETE FROM outbox WHERE id = ?", id)
    }

    /// A failed try: when to try again, or, if `permanent`, not until asked.
    public func recordFailure(_ id: String, error: String, retryAt: Date, permanent: Bool) {
        run("UPDATE outbox SET attempts = attempts + 1, last_error = ?, send_after = ?, failed = ? WHERE id = ?",
            error, retryAt.timeIntervalSince1970, permanent ? 1 : 0, id)
    }

    // MARK: Search

    /// Ids ("account/mailbox/uid") of messages whose sender, subject or opened body
    /// match every word typed, as a prefix, newest first.
    public func search(_ typed: String, limit: Int = 500) -> [String] {
        guard let match = Self.ftsQuery(typed) else { return [] }
        var out: [String] = []
        query("""
            SELECT s.account, s.mailbox, s.uid FROM search s
            JOIN message m ON m.account = s.account AND m.mailbox = s.mailbox AND m.uid = s.uid
            WHERE search MATCH ? ORDER BY m.date DESC LIMIT ?
            """, [match, Int64(limit)]) { row in out.append("\(row.text(0))/\(row.text(1))/\(row.int(2))") }
        return out
    }

    /// Each word quoted (so FTS operators and quotes in what was typed are
    /// just text) and matched as a prefix: `floor pl` → `"floor"* "pl"*`.
    static func ftsQuery(_ typed: String) -> String? {
        let words = typed.split(whereSeparator: { $0.isWhitespace }).map { w in
            "\"" + w.replacingOccurrences(of: "\"", with: "\"\"") + "\"*"
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private func index(_ m: MessageSummary, body: String?) {
        guard let id = rowid(m.accountID, m.mailbox, Int64(m.uid)) else { return }
        // Keep an indexed body when only the headers are written again.
        var kept: String?
        if body == nil { query("SELECT body FROM search WHERE rowid = ?", [id]) { kept = $0.optionalText(0) } }
        run("DELETE FROM search WHERE rowid = ?", id)
        run("INSERT INTO search (rowid, account, mailbox, uid, sender, subject, body) VALUES (?,?,?,?,?,?,?)", id,
            m.accountID, m.mailbox, Int64(m.uid), "\(m.from.name) \(m.from.email)", m.subject, body ?? kept ?? "")
    }

    // MARK: SQLite

    private static func json<T: Encodable>(_ value: T) -> String {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw Failure(description: message)
        }
    }

    private func transaction(_ body: () -> Void) {
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        body()
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    private func run(_ sql: String, _ args: Any?...) {
        query(sql, args) { _ in }
    }

    struct Row {
        let statement: OpaquePointer?
        func text(_ i: Int32) -> String { optionalText(i) ?? "" }
        func optionalText(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func query(_ sql: String, _ args: [Any?], row: (Row) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            assertionFailure("SQL: \(String(cString: sqlite3_errmsg(db))) in \(sql)")
            return
        }
        defer { sqlite3_finalize(statement) }
        for (i, arg) in args.enumerated() {
            let n = Int32(i + 1)
            switch arg {
            case let v as String: sqlite3_bind_text(statement, n, v, -1, Self.transient)
            case let v as Int64: sqlite3_bind_int64(statement, n, v)
            case let v as Int: sqlite3_bind_int64(statement, n, Int64(v))
            case let v as Double: sqlite3_bind_double(statement, n, v)
            default: sqlite3_bind_null(statement, n)
            }
        }
        while sqlite3_step(statement) == SQLITE_ROW { row(Row(statement: statement)) }
    }
}

public struct OutboxItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var account: String
    public var message: OutgoingMessage
    public var sendAfter: Date
    public var attempts: Int
    public var lastError: String?
    /// Stopped after a refusal that retrying won't fix; waits for the person.
    public var failed: Bool

    public init(account: String, message: OutgoingMessage, sendAfter: Date) {
        self.init(id: message.messageID, account: account, message: message, sendAfter: sendAfter, attempts: 0, lastError: nil, failed: false)
    }

    init(id: String, account: String, message: OutgoingMessage, sendAfter: Date, attempts: Int, lastError: String?, failed: Bool) {
        self.id = id
        self.account = account
        self.message = message
        self.sendAfter = sendAfter
        self.attempts = attempts
        self.lastError = lastError
        self.failed = failed
    }
}
