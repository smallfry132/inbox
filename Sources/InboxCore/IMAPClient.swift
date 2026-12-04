import Foundation

public enum IMAPError: LocalizedError, Equatable {
    case closed
    case timedOut
    case rejected(String)
    case badInput(String)

    public var errorDescription: String? {
        switch self {
        case .closed: return "The server closed the connection."
        case .timedOut: return "The server didn't answer in time."
        case .rejected(let said):
            let lower = said.lowercased()
            if lower.contains("authenticationfailed") || lower.contains("invalid credentials") || lower.contains("login failed") {
                return "The app password wasn't accepted. Make a new one and paste it here."
            }
            return "The server said: \(said)"
        case .badInput(let what): return what
        }
    }
}

/// A plain IMAP4rev1 client over TLS: one connection, one command at a time.
/// shortcut: no IDLE, CONDSTORE or QRESYNC yet, so new mail comes on refresh;
/// IDLE is milestone 2 (ROADMAP.md).
/// How the connection is encrypted. There is deliberately no plain-text
/// option: an app password must never cross the network readable.
public enum ConnectionSecurity: String, Codable, Sendable, CaseIterable {
    /// TLS from the first byte, usually port 993.
    case tls
    /// A plain connection upgraded with STARTTLS before LOGIN, usually 143.
    case starttls

    public var defaultPort: Int { self == .tls ? 993 : 143 }
}

public actor IMAPClient {
    private let host: String
    private let port: Int
    private let security: ConnectionSecurity
    private var task: URLSessionStreamTask?
    private var buffer = Data()
    private var tagCounter = 0
    private let timeout: TimeInterval = 30

    public init(host: String, port: Int, security: ConnectionSecurity = .tls) {
        self.host = host
        self.port = port
        self.security = security
    }

    // MARK: Session

    /// Servers sometimes drop a fresh connection before the greeting (seen
    /// with Yandex under parallel connects); one retry after a moment.
    public func connect() async throws {
        do {
            try await open()
        } catch IMAPError.closed {
            task?.cancel()
            buffer.removeAll()
            try await Task.sleep(for: .milliseconds(500))
            try await open()
        }
    }

    private func open() async throws {
        let task = URLSession.shared.streamTask(withHostName: host, port: port)
        if security == .tls { task.startSecureConnection() }
        task.resume()
        self.task = task
        let greeting = String(decoding: try await readResponse(), as: UTF8.self)
        guard greeting.uppercased().hasPrefix("* OK") || greeting.uppercased().hasPrefix("* PREAUTH")
        else { throw IMAPError.rejected(greeting) }
        if security == .starttls {
            // A server that can't upgrade is refused rather than used in the clear.
            try await command("STARTTLS")
            // Bytes read before the handshake were sent in the clear; drop them (RFC 3501 §6.2.1).
            buffer.removeAll()
            task.startSecureConnection()
        }
    }

    public func login(user: String, password: String) async throws {
        _ = try await command("LOGIN \(try Self.quote(user)) \(try Self.quote(password))")
    }

    /// Opens a mailbox and returns how many messages it holds.
    public func select(_ mailbox: String = "INBOX") async throws -> Int {
        let untagged = try await command("SELECT \(try Self.quote(mailbox))")
        for response in untagged {
            let nodes = try IMAPParser.parse(response)
            if nodes.count >= 3, nodes[2].text?.uppercased() == "EXISTS", let n = nodes[1].text.flatMap(Int.init) { return n }
        }
        return 0
    }

    /// The newest `count` messages of the selected mailbox, newest first.
    public func fetchRecent(count: Int, total: Int, accountID: String) async throws -> [MessageSummary] {
        guard total > 0 else { return [] }
        let first = max(1, total - count + 1)
        let untagged = try await command("FETCH \(first):\(total) (UID FLAGS INTERNALDATE ENVELOPE)")
        return try untagged.compactMap { response in
            let nodes = try IMAPParser.parse(response)
            guard nodes.count >= 4, nodes[2].text?.uppercased() == "FETCH" else { return nil }
            return MessageSummary(accountID: accountID, fetch: nodes[3].items)
        }.sorted { $0.date > $1.date }
    }

    /// The raw message, up to 1 MB: enough for the text and HTML of nearly every
    /// mail. shortcut: large attachments are cut off; fetch parts by
    /// BODYSTRUCTURE when attachments become downloadable.
    public func fetchRaw(uid: UInt32) async throws -> Data {
        let untagged = try await command("UID FETCH \(uid) (BODY.PEEK[]<0.1048576>)")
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

    public func markSeen(uid: UInt32) async throws {
        _ = try await command("UID STORE \(uid) +FLAGS.SILENT (\\Seen)")
    }

    public func logout() async {
        _ = try? await command("LOGOUT")
        task?.cancel()
        task = nil
    }

    // MARK: Wire

    /// Sends one command and returns its untagged responses; throws on NO or BAD.
    @discardableResult
    func command(_ text: String) async throws -> [Data] {
        guard let task else { throw IMAPError.closed }
        tagCounter += 1
        let tag = "A\(tagCounter)"
        try await task.write(Data("\(tag) \(text)\r\n".utf8), timeout: timeout)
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
            // "+ " continuation requests never come: Inbox sends no literals.
        }
    }

    /// One response: a line, plus any {n} literals and the lines after them.
    private func readResponse() async throws -> Data {
        var out = Data()
        while true {
            let line = try await readLine()
            out.append(line)
            guard let n = Self.literalLength(line) else { return out }
            out.append(try await readExactly(n))
        }
    }

    static func literalLength(_ line: Data) -> Int? {
        let s = String(decoding: line.suffix(24), as: UTF8.self).trimmingCharacters(in: .newlines)
        guard s.hasSuffix("}"), let open = s.lastIndex(of: "{") else { return nil }
        return Int(s[s.index(after: open)..<s.index(before: s.endIndex)].replacingOccurrences(of: "+", with: ""))
    }

    private func readLine() async throws -> Data {
        while true {
            if let r = buffer.range(of: Data("\r\n".utf8)) {
                let line = buffer[buffer.startIndex..<r.upperBound]
                buffer = Data(buffer[r.upperBound...])
                return Data(line)
            }
            try await fill()
        }
    }

    private func readExactly(_ n: Int) async throws -> Data {
        while buffer.count < n { try await fill() }
        let out = Data(buffer.prefix(n))
        buffer = Data(buffer.dropFirst(n))
        return out
    }

    private func fill() async throws {
        guard let task else { throw IMAPError.closed }
        let (data, atEOF) = try await task.readData(ofMinLength: 1, maxLength: 65536, timeout: timeout)
        if let data, !data.isEmpty { buffer.append(data); return }
        if atEOF { throw IMAPError.closed }
        throw IMAPError.timedOut
    }

    /// A quoted string; CR and LF can't be sent that way, so they're refused.
    static func quote(_ s: String) throws -> String {
        // Scalars, not Characters: "\r\n" is one Character and slips past contains("\r").
        guard !s.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else { throw IMAPError.badInput("Line breaks aren't allowed here.") }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
