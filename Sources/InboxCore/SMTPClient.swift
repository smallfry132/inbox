import Foundation

public enum SMTPError: LocalizedError, Equatable {
    case closed
    case timedOut
    /// The server answered with a code it shouldn't have at that step.
    case rejected(code: Int, text: String)
    /// One recipient refused; nothing was sent.
    case recipientRefused(String, text: String)

    public var errorDescription: String? {
        switch self {
        case .closed: return "The outgoing mail server closed the connection."
        case .timedOut: return "The outgoing mail server didn't answer in time."
        case .rejected(let code, let text):
            if text.contains("SmtpClientAuthentication is disabled") {
                return "Sending is turned off for this Microsoft 365 mailbox. Its administrator can turn on SMTP AUTH for it."
            }
            if code == 535 || code == 534 { return "The app password wasn't accepted for sending." }
            // 552 5.3.4 "message file too big", 552 5.2.3 "message size exceeds…": the same answer every time.
            if code == 552 || text.lowercased().contains("too big") || text.lowercased().contains("size exceeds") {
                return "The mail is too big for this account's server (\(code) \(text)). Attach less, or share big files as a link (iCloud Drive, Dropbox) instead."
            }
            return "The outgoing mail server said: \(code) \(text)"
        case .recipientRefused(let who, let text): return "\(who) was refused: \(text)"
        }
    }

    /// A 5xx answer won't change by trying again; a 4xx or a dropped line might.
    public var isPermanent: Bool {
        switch self {
        case .rejected(let code, _): return code >= 500
        case .recipientRefused: return true
        default: return false
        }
    }
}

/// SMTP submission (RFC 6409): TLS from the start (465) or STARTTLS (587),
/// AUTH with the app password, one message per connection.
public actor SMTPClient {
    private let host: String
    private let port: Int
    private let security: ConnectionSecurity
    /// Signs in with an access token (XOAUTH2) instead of a password.
    private let oauth: Bool
    private var transport: IMAPTransport?
    private var buffer = Data()
    private var extensions: Set<String> = []
    private let timeout: TimeInterval = 30

    public init(host: String, port: Int, security: ConnectionSecurity, oauth: Bool = false) {
        self.host = host
        self.port = port
        self.security = security
        self.oauth = oauth
    }

    struct Reply { let code: Int; let text: String }

    public func connect() async throws {
        try await start(StreamTransport(host: host, port: port, tls: security == .tls))
    }

    func start(_ transport: IMAPTransport) async throws {
        self.transport?.close()
        self.transport = transport
        buffer.removeAll()
        try expect(try await read(), 220)
        try await hello()
        if security == .starttls {
            // No STARTTLS offered, or refused: stop rather than send the password in the clear.
            guard extensions.contains("STARTTLS") else { throw SMTPError.rejected(code: 0, text: "This server doesn't offer STARTTLS.") }
            try expect(try await say("STARTTLS"), 220)
            buffer.removeAll()
            transport.startTLS()
            try await hello()   // capabilities may differ once encrypted
        }
    }

    private func hello() async throws {
        let reply = try await say("EHLO [127.0.0.1]")
        try expect(reply, 250)
        extensions = Set(reply.text.split(separator: "\n").map { $0.uppercased().split(separator: " ").first.map(String.init) ?? "" })
        authMethods = Set(reply.text.split(separator: "\n").filter { $0.uppercased().hasPrefix("AUTH") }
            .flatMap { $0.uppercased().split(separator: " ").dropFirst().map(String.init) })
    }

    private var authMethods: Set<String> = []

    /// AUTH PLAIN, or AUTH LOGIN for the servers that only know that one;
    /// XOAUTH2 with the access token for an OAuth account.
    public func login(user: String, password: String) async throws {
        if oauth {
            var reply = try await say("AUTH XOAUTH2 \(IMAPClient.xoauth2(user: user, token: password))")
            if reply.code == 334 { reply = try await say("") }  // the reason, as a challenge; answered empty, it ends
            try expect(reply, 235)
        } else if authMethods.contains("PLAIN") || !authMethods.contains("LOGIN") {
            let token = Data("\0\(user)\0\(password)".utf8).base64EncodedString()
            try expect(try await say("AUTH PLAIN \(token)"), 235)
        } else {
            try expect(try await say("AUTH LOGIN"), 334)
            try expect(try await say(Data(user.utf8).base64EncodedString()), 334)
            try expect(try await say(Data(password.utf8).base64EncodedString()), 235)
        }
    }

    /// Hands one message to the server. Every recipient must be accepted
    /// before DATA, so a refused one means nothing went out.
    public func send(from: String, to recipients: [String], message: Data) async throws {
        try expect(try await say("MAIL FROM:<\(from)>"), 250)
        for r in recipients {
            let reply = try await say("RCPT TO:<\(r)>")
            guard reply.code == 250 || reply.code == 251 else {
                _ = try? await say("RSET")
                if reply.code >= 500 { throw SMTPError.recipientRefused(r, text: reply.text) }
                throw SMTPError.rejected(code: reply.code, text: reply.text)
            }
        }
        try expect(try await say("DATA"), 354)
        try await write(Self.dotStuffed(message) + Data("\r\n.\r\n".utf8))
        try expect(try await read(), 250)
    }

    public func quit() async {
        _ = try? await say("QUIT")
        transport?.close()
        transport = nil
    }

    /// A line starting with "." gets another, so it can't end the DATA early
    /// (RFC 5321 §4.5.2). The text is CRLF-terminated before stuffing.
    static func dotStuffed(_ data: Data) -> Data {
        var text = String(decoding: data, as: UTF8.self)
        if text.hasSuffix("\r\n") { text.removeLast() }   // "\r\n" is one Character
        let lines = text.components(separatedBy: "\r\n").map { $0.hasPrefix(".") ? "." + $0 : $0 }
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    // MARK: Wire

    private func say(_ line: String) async throws -> Reply {
        try await write(Data((line + "\r\n").utf8))
        return try await read()
    }

    private func write(_ data: Data) async throws {
        guard let transport else { throw SMTPError.closed }
        try await transport.write(data)
    }

    private func expect(_ reply: Reply, _ code: Int) throws {
        guard reply.code == code else { throw SMTPError.rejected(code: reply.code, text: reply.text) }
    }

    /// One reply: "250-first", "250-…", "250 last" → 250 and the lines' text.
    private func read() async throws -> Reply {
        var texts: [String] = []
        while true {
            let line = try await readLine()
            guard line.count >= 3, let code = Int(line.prefix(3)) else { throw SMTPError.rejected(code: 0, text: line) }
            texts.append(String(line.dropFirst(4)))
            if line.count == 3 || line[line.index(line.startIndex, offsetBy: 3)] != "-" {
                return Reply(code: code, text: texts.joined(separator: "\n"))
            }
        }
    }

    private func readLine() async throws -> String {
        while true {
            if let r = buffer.range(of: Data("\r\n".utf8)) {
                let line = String(decoding: buffer[buffer.startIndex..<r.lowerBound], as: UTF8.self)
                buffer = Data(buffer[r.upperBound...])
                return line
            }
            guard let transport else { throw SMTPError.closed }
            do {
                guard let data = try await transport.read(timeout: timeout) else { throw SMTPError.timedOut }
                buffer.append(data)
            } catch IMAPError.closed {
                throw SMTPError.closed
            }
        }
    }
}
