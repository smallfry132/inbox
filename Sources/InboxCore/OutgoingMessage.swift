import Foundation
import UniformTypeIdentifiers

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
    /// Files sent along, read when the mail goes out. Optional so Outbox
    /// items saved before attachments existed still load.
    public var attachments: [URL]?
    /// The text formatted (RichText.html), sent beside `body` as text/html; nil: plain text only.
    public var html: String?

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
        case missingAttachment(String)

        public var errorDescription: String? {
            switch self {
            case .noRecipient: return "Add at least one recipient."
            case .badAddress(let a): return "\u{201C}\(a)\u{201D} isn't an email address."
            case .missingAttachment(let name): return "\u{201C}\(name)\u{201D} can't be read any more. Attach it again."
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
    /// `draft`: for the Drafts folder, so it may have no recipient yet.
    public func rfc822(date: Date = Date(), draft: Bool = false) throws -> Data {
        if !draft { try validate() }
        var h: [String] = []
        h.append("From: \(Self.header(from))")
        if !to.isEmpty { h.append("To: \(to.map(Self.header).joined(separator: ", "))") }
        if !cc.isEmpty { h.append("Cc: \(cc.map(Self.header).joined(separator: ", "))") }
        // Only in the draft kept in your own Drafts folder, so another device finds it; never in what's sent.
        if draft, !bcc.isEmpty { h.append("Bcc: \(bcc.map(Self.header).joined(separator: ", "))") }
        h.append("Subject: \(Self.encodedSubject(subject))")
        h.append("Date: \(Self.dateFormatter.string(from: date))")
        h.append("Message-ID: \(Self.clean(messageID))")
        if let inReplyTo { h.append("In-Reply-To: \(Self.clean(inReplyTo))") }
        if !references.isEmpty { h.append("References: \(references.map(Self.clean).joined(separator: " "))") }
        h.append("MIME-Version: 1.0")
        let text = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(Self.base64(body))\r\n"
        // Most preferred last: the formatted text over the plain, an invitation over both.
        var alternatives = [text]
        if let html { alternatives.append("Content-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(Self.base64(html))\r\n") }
        if let calendarReply {
            // Calendar apps read the text/calendar part; everyone else, the text.
            alternatives.append("Content-Type: text/calendar; charset=utf-8; method=\(Self.method(of: calendarReply))\r\n"
                + "Content-Transfer-Encoding: base64\r\n\r\n\(Self.base64(calendarReply))\r\n")
        }
        var content = alternatives.count == 1 ? text : Self.multipart("alternative", alternatives)
        let files = try (attachments ?? []).map(Self.attachmentPart)
        if !files.isEmpty { content = Self.multipart("mixed", [content] + files) }
        return Data((h.joined(separator: "\r\n") + "\r\n" + content).utf8)
    }

    /// Parts (each its own headers, a blank line, the body) under one boundary.
    static func multipart(_ kind: String, _ parts: [String]) -> String {
        let boundary = "inbox-" + UUID().uuidString
        return "Content-Type: multipart/\(kind); boundary=\"\(boundary)\"\r\n\r\n"
            + parts.map { "--\(boundary)\r\n\($0)" }.joined() + "--\(boundary)--\r\n"
    }

    /// A file as a base64 part. The name in RFC 2231 form, and the older
    /// quoted form for mail apps that only read that.
    static func attachmentPart(_ url: URL) throws -> String {
        // Composed (NFC): file systems hand out "u" + "¨" where mail apps expect "ü".
        let name = clean(url.lastPathComponent).precomposedStringWithCanonicalMapping
        guard let data = try? Data(contentsOf: url) else { throw Problem.missingAttachment(name) }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let quoted = name.unicodeScalars.allSatisfy({ $0.isASCII })
            ? name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            : encodedWords(name).replacingOccurrences(of: "\r\n ", with: " ")
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = name.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "attachment"
        let body = data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return "Content-Type: \(type); name=\"\(quoted)\"\r\n"
            + "Content-Disposition: attachment; filename=\"\(quoted)\"; filename*=UTF-8''\(encoded)\r\n"
            + "Content-Transfer-Encoding: base64\r\n\r\n\(body)\r\n"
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
        return OutgoingMessage(from: me, to: [], subject: subject, body: "\n\n\(header)\n\n\(MailPreview.clean(originalText))")
    }

    /// "-- " on its own line: mail apps know what follows is a signature.
    public static let signatureMark = "\n\n-- \n"

    /// The signature under what you'll write: above a quote or a forward,
    /// after text a mailto: link filled in.
    public static func signed(_ body: String, _ signature: String) -> String {
        guard !signature.isEmpty else { return body }
        let block = signatureMark + signature
        return body.isEmpty || body.hasPrefix("\n\n") ? block + body : body + block
    }

    static func quote(_ m: MessageSummary, _ text: String) -> String {
        let intro = "On \(m.date.formatted(date: .abbreviated, time: .shortened)), \(m.from.display) wrote:"
        // As people read it: newsletters' "&#847;&zwnj;" padding and runs of blank lines gone.
        let lines = MailPreview.clean(text).components(separatedBy: .newlines).map { $0.isEmpty ? ">" : "> \($0)" }
        return intro + "\n" + lines.joined(separator: "\n")
    }
}

/// "Mara <mara@x.se>, jo@y.de; Kenji" → addresses; what isn't one is kept
/// as typed, for validate() to name.
public enum AddressList {
    public static func parse(_ typed: String) -> [Address] {
        split(typed).compactMap { piece in
            let p = piece.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { return nil }
            if let open = p.lastIndex(of: "<"), let close = p.lastIndex(of: ">"), open < close {
                let name = p[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                return Address(name: String(name), email: String(p[p.index(after: open)..<close]).trimmingCharacters(in: .whitespaces))
            }
            return Address(name: "", email: p)
        }
    }

    /// Splits at , ; and line breaks, but not inside "…" or <…>, nor in a
    /// name before its address ("Doe, John <j@x.com>" stays one).
    static func split(_ s: String) -> [String] {
        var out: [String] = [], current = "", quoted = false, angle = false
        for ch in s {
            if ch == "\"" { quoted.toggle() }
            if !quoted { if ch == "<" { angle = true } else if ch == ">" { angle = false } }
            if (ch == "," || ch == ";" || ch == "\n"), !quoted, !angle {
                let isNameOnly = !current.contains("@") && ch == ","
                if !isNameOnly { out.append(current); current = ""; continue }
            }
            current.append(ch)
        }
        out.append(current)
        return out
    }
}
