import Foundation

public enum IMAPError: LocalizedError, Equatable {
    case closed
    case timedOut
    case rejected(String)
    /// A NO to the sign-in itself (wrong password, dead token), not a server's bad moment.
    case refused(String)
    case badInput(String)

    public var errorDescription: String? {
        switch self {
        case .closed: return "The server closed the connection."
        case .timedOut: return "The server didn't answer in time."
        case .rejected(let said), .refused(let said):
            let lower = said.lowercased()
            if lower.contains("authenticationfailed") || lower.contains("invalid credentials") || lower.contains("login failed") {
                return "The app password wasn't accepted. Make a new one and paste it here."
            }
            if lower.contains("authenticated but not connected") {
                return "Microsoft signed you in, but this account has no mailbox Inbox can reach. Sign in with the account that has the mailbox, or try again in a minute."
            }
            return "The server said: \(said)"
        case .badInput(let what): return what
        }
    }

    /// Whether an error refuses the account's sign-in for good (a wrong app password, an OAuth
    /// sign-in that ran out), so trying again would only get it locked; anything else may pass.
    public static func refusesSignIn(_ error: Error) -> Bool {
        if case IMAPError.refused = error { return true }
        // SMTP's 535 too, unless the mailbox has sending turned off: signing in again won't change that.
        if case SMTPError.rejected(535, let text) = error { return !text.contains("SmtpClientAuthentication is disabled") }
        return (error as? OAuth.Failure)?.signInAgain == true
    }
}

/// How the connection is encrypted. There is deliberately no plain-text
/// option: an app password must never cross the network readable.
public enum ConnectionSecurity: String, Codable, Sendable, CaseIterable {
    /// TLS from the first byte, usually port 993.
    case tls
    /// A plain connection upgraded with STARTTLS before LOGIN, usually 143.
    case starttls

    public var defaultPort: Int { self == .tls ? 993 : 143 }
}

/// The bytes under the client: a TLS stream to the server, or a scripted
/// server in tests.
protocol IMAPTransport: AnyObject, Sendable {
    func write(_ data: Data) async throws
    /// Some bytes; nil if none came within `timeout`. Throws `closed` at the end.
    func read(timeout: TimeInterval) async throws -> Data?
    func startTLS()
    func close()
}

/// An IMAP4rev1 client: one connection, one command at a time, plus IDLE
/// so the server can say when new mail arrives.
public actor IMAPClient {
    private let host: String
    private let port: Int
    private let security: ConnectionSecurity
    /// Signs in with an access token (XOAUTH2) instead of a password.
    private let oauth: Bool
    private var transport: IMAPTransport?
    private var buffer = Data()
    private var tagCounter = 0
    private let timeout: TimeInterval = 30

    public init(host: String, port: Int, security: ConnectionSecurity = .tls, oauth: Bool = false) {
        self.host = host
        self.port = port
        self.security = security
        self.oauth = oauth
    }

    // MARK: Session

    /// Servers sometimes drop a fresh connection before the greeting (seen
    /// with Yandex under parallel connects); one retry after a moment.
    public func connect() async throws {
        do {
            try await start(StreamTransport(host: host, port: port, tls: security == .tls))
        } catch IMAPError.closed {
            try await Task.sleep(for: .milliseconds(500))
            try await start(StreamTransport(host: host, port: port, tls: security == .tls))
        }
    }

    /// Reads the greeting on a fresh transport and, for STARTTLS, upgrades it.
    func start(_ transport: IMAPTransport) async throws {
        self.transport?.close()
        self.transport = transport
        buffer.removeAll()
        tagCounter = 0
        let greeting = String(decoding: try await readResponse(), as: UTF8.self)
        guard greeting.uppercased().hasPrefix("* OK") || greeting.uppercased().hasPrefix("* PREAUTH")
        else { throw IMAPError.rejected(greeting) }
        if security == .starttls {
            // A server that can't upgrade is refused rather than used in the clear.
            try await command("STARTTLS")
            // Bytes read before the handshake were sent in the clear; drop them (RFC 3501 §6.2.1).
            buffer.removeAll()
            transport.startTLS()
        }
    }

    /// The password, or for an OAuth account its access token.
    /// A refusal throws `refused`, unless the server says it's passing (RFC 5530 UNAVAILABLE, or
    /// Exchange's "authenticated but not connected", which it says now and then and not again).
    public func login(user: String, password: String) async throws {
        do {
            if oauth {
                _ = try await command("AUTHENTICATE XOAUTH2 \(Self.xoauth2(user: user, token: password))")
            } else {
                _ = try await command("LOGIN \(try Self.quote(user)) \(try Self.quote(password))")
            }
        } catch IMAPError.rejected(let said) {
            let lower = said.lowercased()
            if lower.contains("[unavailable]") || lower.contains("authenticated but not connected") { throw IMAPError.rejected(said) }
            throw IMAPError.refused(said)
        }
    }

    public func capabilities() async throws -> Set<String> {
        var out = Set<String>()
        for response in try await command("CAPABILITY") {
            let words = String(decoding: response, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            if words.count > 1, words[1].uppercased() == "CAPABILITY" { out.formUnion(words.dropFirst(2).map { $0.uppercased() }) }
        }
        capabilitySet = out
        return out
    }

    /// The selected mailbox's UIDVALIDITY: its UIDs only mean something
    /// together with it.
    public private(set) var uidValidity: UInt32?
    /// The mailbox SELECT opened.
    public private(set) var selected = "INBOX"

    /// Opens a mailbox and returns how many messages it holds.
    public func select(_ mailbox: String = "INBOX") async throws -> Int {
        let untagged = try await command("SELECT \(try Self.quote(mailbox))")
        var exists = 0
        uidValidity = nil
        selected = mailbox
        for response in untagged {
            let line = String(decoding: response, as: UTF8.self)
            if let v = Self.uidValidity(in: line) { uidValidity = v }
            let nodes = try IMAPParser.parse(response)
            if nodes.count >= 3, nodes[2].text?.uppercased() == "EXISTS", let n = nodes[1].text.flatMap(Int.init) { exists = n }
        }
        return exists
    }

    /// `* OK [UIDVALIDITY 3857529045] UIDs valid` → 3857529045.
    static func uidValidity(in line: String) -> UInt32? {
        guard let r = line.range(of: "[UIDVALIDITY ", options: .caseInsensitive) else { return nil }
        return UInt32(line[r.upperBound...].prefix { $0.isNumber })
    }

    /// The newest `count` messages of the selected mailbox, newest first.
    public func fetchRecent(count: Int, total: Int, accountID: String) async throws -> [MessageSummary] {
        guard total > 0 else { return [] }
        let first = max(1, total - count + 1)
        let untagged = try await command("FETCH \(first):\(total) (UID FLAGS INTERNALDATE ENVELOPE)")
        return try untagged.compactMap { response in
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 4, nodes[2].text?.uppercased() == "FETCH" else { return nil }
            return MessageSummary(accountID: accountID, mailbox: selected, fetch: nodes[3].items)
        }.sorted { $0.date > $1.date }
    }

    /// The newest `pages.last` mails in growing pages, newest first: `each`
    /// gets everything so far after every page, so a list can fill at once.
    public func fetchRecent(pages: [Int], total: Int, accountID: String, each: ([MessageSummary]) async -> Void) async throws {
        var list: [MessageSummary] = []
        for (i, size) in pages.enumerated() where i == 0 || min(size, total) > list.count {
            // The next page is the older mail just below what's already fetched.
            list += try await fetchRecent(count: size - list.count, total: total - list.count, accountID: accountID)
            await each(list)
        }
    }

    // MARK: Full sync

    /// UIDs in the selected mailbox received since `since`, or all of them.
    public func uids(since: Date? = nil) async throws -> [UInt32] {
        Self.searchUIDs(try await command(since.map { "UID SEARCH SINCE \(Self.searchDate($0))" } ?? "UID SEARCH ALL"))
    }

    /// Headers of these UIDs, in batches short enough for any server's line limit.
    public func summaries(uids: [UInt32], accountID: String) async throws -> [MessageSummary] {
        var out: [MessageSummary] = []
        for start in stride(from: 0, to: uids.count, by: 500) {
            let batch = Array(uids[start..<min(start + 500, uids.count)])
            let untagged = try await command("UID FETCH \(Self.uidSet(batch)) (UID FLAGS INTERNALDATE ENVELOPE)")
            out += try untagged.compactMap { response in
                let nodes = try IMAPParser.parse(response)
                guard nodes.count >= 4, nodes[2].text?.uppercased() == "FETCH" else { return nil }
                return MessageSummary(accountID: accountID, mailbox: selected, fetch: nodes[3].items)
            }
        }
        return out
    }

    /// Read and flagged, for every mail from `lowest` up: one short line each.
    public func flags(from lowest: UInt32) async throws -> [UInt32: (seen: Bool, flagged: Bool)] {
        var out: [UInt32: (seen: Bool, flagged: Bool)] = [:]
        for response in try await command("UID FETCH \(max(lowest, 1)):* (UID FLAGS)") {
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 4, nodes[2].text?.uppercased() == "FETCH" else { continue }
            let attrs = nodes[3].items
            var uid: UInt32?, flags: [String] = []
            var k = 0
            while k + 1 < attrs.count {
                switch attrs[k].text?.uppercased() {
                case "UID": uid = attrs[k + 1].text.flatMap { UInt32($0) }
                case "FLAGS": flags = attrs[k + 1].items.compactMap { $0.text?.lowercased() }
                default: break
                }
                k += 2
            }
            if let uid { out[uid] = (flags.contains("\\seen"), flags.contains("\\flagged")) }
        }
        return out
    }

    /// Whole messages, as the server keeps them, for export: UID → bytes.
    /// Not marked read (BODY.PEEK).
    public func wholeMessages(uids: [UInt32]) async throws -> [UInt32: Data] {
        var out: [UInt32: Data] = [:]
        for response in try await command("UID FETCH \(Self.uidSet(uids)) (UID BODY.PEEK[])") {
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 4, nodes[2].text?.uppercased() == "FETCH" else { continue }
            let attrs = nodes[3].items
            var uid: UInt32?, body: Data?
            var k = 0
            while k + 1 < attrs.count {
                let key = attrs[k].text?.uppercased() ?? ""
                if key == "UID" { uid = attrs[k + 1].text.flatMap { UInt32($0) } }
                if key.hasPrefix("BODY["), case .string(let data) = attrs[k + 1] { body = data }
                k += 2
            }
            if let uid, let body { out[uid] = body }
        }
        return out
    }

    /// `* SEARCH 4 9 12` lines → [4, 9, 12].
    static func searchUIDs(_ untagged: [Data]) -> [UInt32] {
        untagged.flatMap { line -> [UInt32] in
            let words = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard words.count >= 2, words[0] == "*", words[1].uppercased() == "SEARCH" else { return [] }
            return words.dropFirst(2).compactMap { UInt32($0) }
        }
    }

    /// [1, 2, 3, 7, 9, 10] → "1:3,7,9:10".
    static func uidSet(_ uids: [UInt32]) -> String {
        var parts: [String] = []
        var run: (first: UInt32, last: UInt32)?
        for uid in Set(uids).sorted() {
            if let r = run, uid == r.last + 1 { run = (r.first, uid); continue }
            if let r = run { parts.append(r.first == r.last ? "\(r.first)" : "\(r.first):\(r.last)") }
            run = (uid, uid)
        }
        if let r = run { parts.append(r.first == r.last ? "\(r.first)" : "\(r.first):\(r.last)") }
        return parts.joined(separator: ",")
    }

    /// RFC 3501 date: 5-Dec-2026.
    static func searchDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d-MMM-yyyy"
        return f.string(from: date)
    }

    /// The raw message, up to 1 MB: enough for the text and HTML of nearly every
    /// mail. shortcut: large attachments are cut off; fetch parts by
    /// BODYSTRUCTURE when attachments become downloadable.
    public func fetchRaw(uid: UInt32, whole: Bool = false) async throws -> Data {
        // `whole`: the entire message, for saving an attachment.
        let untagged = try await command("UID FETCH \(uid) (BODY.PEEK[]\(whole ? "" : "<0.1048576>"))")
        for response in untagged {
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 4 else { continue }
            let attrs = nodes[3].items
            var k = 0
            while k + 1 < attrs.count {
                if attrs[k].text?.uppercased().hasPrefix("BODY[") == true, case .string(let data) = attrs[k + 1] { return data }
                k += 2
            }
        }
        return Data()
    }

    /// Every mailbox with its attributes and hierarchy delimiter.
    public func list() async throws -> [(name: String, attributes: [String], delimiter: String?)] {
        try await command(#"LIST "" "*""#).compactMap { response in
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 5, nodes[1].text?.uppercased() == "LIST", let name = nodes[4].text else { return nil }
            return (name, nodes[2].items.compactMap(\.text), nodes[3].text)
        }
    }

    /// The account's mailboxes that can hold mail, with their roles.
    public func folders(account: String) async throws -> [Folder] {
        try await list().compactMap { entry in
            let flags = entry.attributes.map { $0.lowercased() }
            if flags.contains("\\noselect") || flags.contains("\\nonexistent") { return nil }
            return Folder(account: account, name: entry.name, delimiter: entry.delimiter, attributes: entry.attributes)
        }
    }

    /// The mailbox for sent mail: marked \Sent (RFC 6154), else by its usual names.
    public func sentMailbox() async throws -> String? {
        try await folders(account: "").first { $0.role == .sent }?.name
    }

    // MARK: Changing mail

    private var capabilitySet: Set<String>?

    private func can(_ capability: String) async throws -> Bool {
        if capabilitySet == nil { capabilitySet = try await capabilities() }
        return capabilitySet?.contains(capability) ?? false
    }

    /// Moves a message of the selected mailbox. MOVE (RFC 6851) where the
    /// server has it; otherwise copy, mark deleted and expunge, only that
    /// message where UIDPLUS allows.
    public func move(uid: UInt32, to mailbox: String) async throws {
        let target = try Self.quote(mailbox)
        if try await can("MOVE") {
            try await command("UID MOVE \(uid) \(target)")
        } else {
            try await command("UID COPY \(uid) \(target)")
            try await deletePermanently(uid: uid)
        }
    }

    /// Gone for good: marked \Deleted and expunged.
    public func deletePermanently(uid: UInt32) async throws {
        try await command("UID STORE \(uid) +FLAGS.SILENT (\\Deleted)")
        try await command(try await can("UIDPLUS") ? "UID EXPUNGE \(uid)" : "EXPUNGE")
    }

    /// Everything in the selected mailbox gone for good: Empty Trash.
    public func deleteAll() async throws {
        try await command("UID STORE 1:* +FLAGS.SILENT (\\Deleted)")
        try await command("EXPUNGE")
    }

    public func setFlagged(uid: UInt32, _ on: Bool) async throws {
        try await command("UID STORE \(uid) \(on ? "+" : "-")FLAGS.SILENT (\\Flagged)")
    }

    /// Files a message in a mailbox, marked read: the server asks for the
    /// bytes with "+" before they're sent (a synchronising literal).
    public func append(_ message: Data, to mailbox: String, flags: String = "\\Seen") async throws {
        guard let transport else { throw IMAPError.closed }
        tagCounter += 1
        let tag = "A\(tagCounter)"
        try await transport.write(Data("\(tag) APPEND \(try Self.quote(mailbox)) (\(flags)) {\(message.count)}\r\n".utf8))
        while true {
            let line = String(decoding: try await readResponse().prefix(200), as: UTF8.self)
            if line.hasPrefix("+") { break }
            if line.hasPrefix(tag + " ") { throw IMAPError.rejected(String(line.dropFirst(tag.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        try await transport.write(message + Data("\r\n".utf8))
        while true {
            let line = String(decoding: try await readResponse().prefix(200), as: UTF8.self)
            if line.hasPrefix(tag + " ") {
                if line.dropFirst(tag.count + 1).uppercased().hasPrefix("OK") { return }
                throw IMAPError.rejected(String(line.dropFirst(tag.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    /// A draft kept in the selected Drafts mailbox: earlier copies (same Message-ID) deleted,
    /// this one added, marked \Draft so every mail app shows it as one.
    public func saveDraft(_ message: Data, messageID: String, in mailbox: String) async throws {
        try await deleteDrafts(messageID: messageID)
        try await append(message, to: mailbox, flags: "\\Seen \\Draft")
    }

    /// Removes a draft's copies from the selected mailbox, once sent or thrown away.
    public func deleteDrafts(messageID: String) async throws {
        let id = messageID.filter { !"\"\\\r\n".contains($0) }
        let uids = Self.searchUIDs(try await command("UID SEARCH HEADER Message-ID \"\(id)\""))
        for uid in uids { try await deletePermanently(uid: uid) }
    }

    public func markSeen(uid: UInt32, _ seen: Bool = true) async throws {
        _ = try await command("UID STORE \(uid) \(seen ? "+" : "-")FLAGS.SILENT (\\Seen)")
    }

    /// Waits in IDLE (RFC 2177) until the selected mailbox changes (new mail,
    /// a deletion, a flag) or `duration` passes, then ends IDLE. Returns
    /// whether anything changed. Callers re-enter it on the same connection:
    /// every 9 minutes (RFC 2177 asks for under 29), so a connection dropped
    /// without a word is found out then. It waits in one read and DONE goes out
    /// while that read waits: a URLSession stream is dead after a read times
    /// out. `poll` only for tests. A watcher that stops closes the connection to end it.
    public func idle(for duration: TimeInterval = 9 * 60, poll: TimeInterval? = nil) async throws -> Bool {
        guard let transport else { throw IMAPError.closed }
        tagCounter += 1
        let tag = "A\(tagCounter)"
        try await transport.write(Data("\(tag) IDLE\r\n".utf8))
        var changed = false

        // The server says "+ idling" before it starts reporting.
        while true {
            let line = String(decoding: try await readResponse().prefix(200), as: UTF8.self)
            if line.hasPrefix("+") { break }
            if line.hasPrefix(tag + " ") { throw IMAPError.rejected(String(line.dropFirst(tag.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)) }
            if Self.isChange(line) { changed = true }
        }

        let deadline = Date().addingTimeInterval(duration)
        idling = tag
        let timer = Task { try await Task.sleep(for: .seconds(duration)); try await done(tag) }
        defer { timer.cancel(); idling = nil }
        if changed { try await done(tag) }
        while true {
            try Task.checkCancellation()
            let response: Data
            do {
                // Long enough for DONE's answer: the read itself mustn't time out.
                response = try await readResponse(timeout: min(poll ?? .infinity, max(deadline.timeIntervalSinceNow, 0) + timeout))
            } catch IMAPError.timedOut where deadline.timeIntervalSinceNow > -timeout {
                continue
            }
            let line = String(decoding: response.prefix(200), as: UTF8.self)
            if line.hasPrefix(tag + " ") {
                if line.dropFirst(tag.count + 1).uppercased().hasPrefix("OK") { return changed }
                throw IMAPError.rejected(String(line.dropFirst(tag.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if Self.isChange(line) {
                changed = true
                try await done(tag)
            }
        }
    }

    /// The IDLE waiting for its DONE, if any: DONE goes out once, at its time or on a change.
    private var idling: String?

    private func done(_ tag: String) async throws {
        guard idling == tag, let transport else { return }
        idling = nil
        try await transport.write(Data("DONE\r\n".utf8))
    }

    /// `* 12 EXISTS`, `* 3 EXPUNGE`, `* 4 FETCH (FLAGS …)`: the mailbox moved.
    static func isChange(_ line: String) -> Bool {
        let words = line.split(separator: " ", maxSplits: 3)
        guard words.count >= 3, words[0] == "*", Int(words[1]) != nil else { return false }
        return ["EXISTS", "EXPUNGE", "FETCH"].contains(words[2].uppercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func logout() async {
        _ = try? await command("LOGOUT")
        close()
    }

    /// Drops the connection at once, without telling the server.
    public func close() {
        transport?.close()
        transport = nil
    }

    // MARK: Wire

    /// Sends one command and returns its untagged responses; throws on NO or BAD.
    @discardableResult
    func command(_ text: String) async throws -> [Data] {
        guard let transport else { throw IMAPError.closed }
        tagCounter += 1
        let tag = "A\(tagCounter)"
        try await transport.write(Data("\(tag) \(text)\r\n".utf8))
        var untagged: [Data] = []
        while true {
            let response = try await readResponse()
            let line = String(decoding: response.prefix(200), as: UTF8.self)
            if line.hasPrefix(tag + " ") {
                let status = line.dropFirst(tag.count + 1)
                if status.uppercased().hasPrefix("OK") { return untagged }
                throw IMAPError.rejected(String(status).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if line.hasPrefix("*") { untagged.append(response) }
            // Inbox sends no literals; a "+" is a refused XOAUTH2 explaining itself, and an
            // empty answer lets the server end it with NO.
            if line.hasPrefix("+") { try await transport.write(Data("\r\n".utf8)) }
        }
    }

    /// One response: a line, plus any {n} literals and the lines after them.
    /// Nothing is taken from the buffer until the whole response is there,
    /// so a timeout halfway loses nothing.
    private func readResponse(timeout: TimeInterval? = nil) async throws -> Data {
        while true {
            if let end = Self.responseEnd(buffer) {
                let out = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[end...])
                return out
            }
            try await fill(timeout: timeout ?? self.timeout)
        }
    }

    /// Where the first complete response in `data` ends, or nil if more is needed.
    static func responseEnd(_ data: Data) -> Data.Index? {
        let crlf = Data("\r\n".utf8)
        var mark = data.startIndex
        while let r = data[mark...].range(of: crlf) {
            let line = data[mark..<r.upperBound]
            mark = r.upperBound
            guard let n = literalLength(Data(line)) else { return mark }
            guard data.endIndex - mark >= n else { return nil }
            mark += n
        }
        return nil
    }

    static func literalLength(_ line: Data) -> Int? {
        let s = String(decoding: line.suffix(24), as: UTF8.self).trimmingCharacters(in: .newlines)
        guard s.hasSuffix("}"), let open = s.lastIndex(of: "{") else { return nil }
        // A negative size from a broken or hostile server would read backwards.
        return Int(s[s.index(after: open)..<s.index(before: s.endIndex)].replacingOccurrences(of: "+", with: "")).flatMap { $0 >= 0 ? $0 : nil }
    }

    private func fill(timeout: TimeInterval) async throws {
        guard let transport else { throw IMAPError.closed }
        guard let data = try await transport.read(timeout: timeout) else { throw IMAPError.timedOut }
        buffer.append(data)
    }

    /// A quoted string; CR and LF can't be sent that way, so they're refused.
    static func quote(_ s: String) throws -> String {
        // Scalars, not Characters: "\r\n" is one Character and slips past contains("\r").
        guard !s.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else { throw IMAPError.badInput("Line breaks aren't allowed here.") }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// TLS (or STARTTLS-upgradable) TCP through URLSessionStreamTask.
final class StreamTransport: IMAPTransport, @unchecked Sendable {
    private let task: URLSessionStreamTask

    init(host: String, port: Int, tls: Bool) {
        task = URLSession.shared.streamTask(withHostName: host, port: port)
        if tls { task.startSecureConnection() }
        task.resume()
    }

    func write(_ data: Data) async throws {
        try await task.write(data, timeout: 30)
    }

    func read(timeout: TimeInterval) async throws -> Data? {
        let (data, atEOF) = try await task.readData(ofMinLength: 1, maxLength: 65536, timeout: timeout)
        if let data, !data.isEmpty { return data }
        if atEOF { throw IMAPError.closed }
        return nil
    }

    func startTLS() { task.startSecureConnection() }
    func close() { task.cancel() }
}
