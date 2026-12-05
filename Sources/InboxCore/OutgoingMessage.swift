import Foundation

/// A mail being sent: what the compose window holds, turned into RFC 5322
/// bytes at the moment it goes out.
public struct OutgoingMessage: Codable, Equatable, Sendable {
    public var from: Address
    public var to: [Address]
    public var cc: [Address]
    public var bcc: [Address]
    public var subject: String
    public var body: String
    /// The Message-ID of the mail answered, so threads stay together.
    public var inReplyTo: String?
    public var references: [String]
    /// Chosen when the mail is queued, so a retry sends the same one.
    public var messageID: String
    /// An invitation answer (iCalendar REPLY or COUNTER) sent beside the text.
    public var calendarReply: String?

    public init(from: Address, to: [Address], cc: [Address] = [], bcc: [Address] = [], subject: String, body: String,
                inReplyTo: String? = nil, references: [String] = [], messageID: String? = nil) {
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.inReplyTo = inReplyTo
        self.references = references
        let domain = from.email.split(separator: "@").last.map(String.init) ?? "inbox.local"
        self.messageID = messageID ?? "<\(UUID().uuidString.lowercased())@\(domain)>"
    }

    /// Everyone the server is asked to deliver to; Bcc included, never written in a header.
    public var recipients: [String] { (to + cc + bcc).map(\.email) }

    public enum Problem: LocalizedError, Equatable {
        case noRecipient
        case badAddress(String)

        public var errorDescription: String? {
            switch self {
            case .noRecipient: return "Add at least one recipient."
            case .badAddress(let a): return "\u{201C}\(a)\u{201D} isn't an email address."
            }
        }
    }

    /// Refuses what would break the mail or smuggle headers into it.
    public func validate() throws {
        guard !recipients.isEmpty else { throw Problem.noRecipient }
        for a in [from] + to + cc + bcc where !Self.isAddress(a.email) { throw Problem.badAddress(a.email) }
    }

    static func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix(".") else { return false }
        return !s.unicodeScalars.contains { $0.value < 0x21 || $0 == "<" || $0 == ">" || $0 == "," || $0 == "\"" || $0 == "(" || $0 == ")" || $0 == ";" }
    }

    /// The mail as sent: headers, then the text as UTF-8 in base64, which
    /// survives every server unchanged.
    public func rfc822(date: Date = Date()) throws -> Data {
        try validate()
        var h: [String] = []
        h.append("From: \(Self.header(from))")
        if !to.isEmpty { h.append("To: \(to.map(Self.header).joined(separator: ", "))") }
        if !cc.isEmpty { h.append("Cc: \(cc.map(Self.header).joined(separator: ", "))") }
        h.append("Subject: \(Self.encodedSubject(subject))")
        h.append("Date: \(Self.dateFormatter.string(from: date))")
        h.append("Message-ID: \(Self.clean(messageID))")
        if let inReplyTo { h.append("In-Reply-To: \(Self.clean(inReplyTo))") }
        if !references.isEmpty { h.append("References: \(references.map(Self.clean).joined(separator: " "))") }
        h.append("MIME-Version: 1.0")
        h.append("User-Agent: Inbox")
        let text = Self.base64(body)
        guard let calendarReply else {
            h += ["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64"]
            return Data((h.joined(separator: "\r\n") + "\r\n\r\n" + text + "\r\n").utf8)
        }
        // Calendar apps read the text/calendar part; everyone else, the text.
        let boundary = "inbox-" + UUID().uuidString
        h.append("Content-Type: multipart/alternative; boundary=\"\(boundary)\"")
        let parts = [
            "--\(boundary)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(text)\r\n",
            "--\(boundary)\r\nContent-Type: text/calendar; charset=utf-8; method=\(Self.method(of: calendarReply))\r\nContent-Transfer-Encoding: base64\r\n\r\n\(Self.base64(calendarReply))\r\n",
            "--\(boundary)--\r\n",
        ]
        return Data((h.joined(separator: "\r\n") + "\r\n\r\n" + parts.joined()).utf8)
    }

    /// The METHOD line of an iCalendar text, for the part's Content-Type.
    static func method(of ics: String) -> String {
        let line = ics.components(separatedBy: .newlines).first { $0.uppercased().hasPrefix("METHOD:") }
        let value = line.map { String($0.dropFirst(7)).trimmingCharacters(in: .whitespaces).uppercased() } ?? "REPLY"
        return value.allSatisfy { $0.isLetter || $0 == "-" } && !value.isEmpty ? value : "REPLY"
    }

    static func base64(_ s: String) -> String {
        let normalized = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        return Data(normalized.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    /// Header text can never carry a line break of its own.
    static func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0 != "\r" && $0 != "\n" && $0 != "\0" }))
    }

    static func header(_ a: Address) -> String {
        let name = clean(a.name).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return "<\(a.email)>" }
        if name.unicodeScalars.allSatisfy({ $0.isASCII }) {
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\" <\(a.email)>"
        }
        return "\(encodedWords(name)) <\(a.email)>"
    }

    static func encodedSubject(_ s: String) -> String {
        let subject = clean(s)
        if subject.unicodeScalars.allSatisfy({ $0.isASCII }), subject.count <= 900 { return subject }
        return encodedWords(subject)
    }

    /// =?UTF-8?B?…?= words of at most 45 bytes each (75 characters encoded),
    /// split between characters, folded onto new lines.
    static func encodedWords(_ s: String) -> String {
        var words: [String] = []
        var chunk = ""
        for ch in s {
            if !chunk.isEmpty, (chunk + String(ch)).utf8.count > 45 {
                words.append(chunk)
                chunk = ""
            }
            chunk.append(ch)
        }
        if !chunk.isEmpty { words.append(chunk) }
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return f
    }()
}

extension OutgoingMessage {
    /// The draft for answering `original`: to its sender, or with
    /// `all`, to everyone on it but you.
    public static func reply(to original: MessageSummary, body originalText: String, from me: Address, all: Bool) -> OutgoingMessage {
        let mine = me.email.lowercased()
        var to = [original.from]
        var cc: [Address] = []
        if all { cc = original.to.filter { $0.email.lowercased() != mine && $0.email.lowercased() != original.from.email.lowercased() } }
        to = to.filter { $0.email.lowercased() != mine }
        if to.isEmpty { to = original.to.filter { $0.email.lowercased() != mine } }
        let subject = original.subject.lowercased().hasPrefix("re:") ? original.subject : "Re: \(original.subject)"
        let ids = original.messageID.isEmpty ? [] : [original.messageID]
        return OutgoingMessage(from: me, to: to, cc: cc, subject: subject,
                               body: "\n\n" + quote(original, originalText),
                               inReplyTo: ids.first, references: ids)
    }

    public static func forward(_ original: MessageSummary, body originalText: String, from me: Address) -> OutgoingMessage {
        let subject = original.subject.lowercased().hasPrefix("fwd:") ? original.subject : "Fwd: \(original.subject)"
        let header = """
            ---------- Forwarded message ----------
            From: \(original.from.display) <\(original.from.email)>
            Date: \(original.date.formatted(date: .abbreviated, time: .shortened))
            Subject: \(original.subject)
            """
        return OutgoingMessage(from: me, to: [], subject: subject, body: "\n\n\(header)\n\n\(originalText)")
    }

    static func quote(_ m: MessageSummary, _ text: String) -> String {
        let intro = "On \(m.date.formatted(date: .abbreviated, time: .shortened)), \(m.from.display) wrote:"
        let lines = text.components(separatedBy: .newlines).map { $0.isEmpty ? ">" : "> \($0)" }
        return intro + "\n" + lines.joined(separator: "\n")
    }
}

/// "Mara <mara@x.se>, jo@y.de; Kenji" → addresses; what isn't one is kept
/// as typed, for validate() to name.
public enum AddressList {
    public static func parse(_ typed: String) -> [Address] {
        typed.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" }).compactMap { piece in
            let p = piece.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { return nil }
            if let open = p.lastIndex(of: "<"), let close = p.lastIndex(of: ">"), open < close {
                let name = p[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                return Address(name: String(name), email: String(p[p.index(after: open)..<close]).trimmingCharacters(in: .whitespaces))
            }
            return Address(name: "", email: p)
        }
    }
}
