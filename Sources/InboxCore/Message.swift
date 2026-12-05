import Foundation

public struct Address: Codable, Equatable, Sendable, Hashable {
    public var name: String
    public var email: String

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }

    public var display: String { name.isEmpty ? email : name }
    public var initials: String {
        let words = display.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" }).prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// A message as the list knows it: headers only. The body is fetched when opened.
public struct MessageSummary: Identifiable, Equatable, Sendable {
    public var id: String { "\(accountID)/\(mailbox)/\(uid)" }
    public var accountID: String
    /// The server's name for the mailbox it's in.
    public var mailbox: String = "INBOX"
    public var uid: UInt32
    public var from: Address
    public var to: [Address]
    public var subject: String
    public var date: Date
    public var seen: Bool
    public var flagged: Bool
    public var messageID: String
    /// The Message-ID this answers, for conversations.
    public var inReplyTo: String? = nil
    /// When the server got it (INTERNALDATE). `date` is what the sender wrote, which
    /// they can fake; the Screener and pruning go by this.
    public var received: Date? = nil
}

extension MessageSummary {
    /// One made by hand: the iPhone's demo mail, tests.
    public init(accountID: String, mailbox: String = "INBOX", uid: UInt32, from: Address, to: [Address] = [],
                subject: String, date: Date, seen: Bool = false, flagged: Bool = false, messageID: String = "") {
        self.accountID = accountID
        self.mailbox = mailbox
        self.uid = uid
        self.from = from
        self.to = to
        self.subject = subject
        self.date = date
        self.seen = seen
        self.flagged = flagged
        self.messageID = messageID
    }

    /// From one FETCH response's attribute list: UID, FLAGS, INTERNALDATE, ENVELOPE.
    public init?(accountID: String, mailbox: String = "INBOX", fetch attributes: [IMAPNode]) {
        var uid: UInt32?
        var flags: [String] = []
        var internalDate: Date?
        var envelope: [IMAPNode] = []
        var k = 0
        while k + 1 < attributes.count {
            let key = attributes[k].text?.uppercased() ?? ""
            let value = attributes[k + 1]
            switch key {
            case "UID": uid = value.text.flatMap { UInt32($0) }
            case "FLAGS": flags = value.items.compactMap(\.text)
            case "INTERNALDATE": internalDate = value.text.flatMap(IMAPDate.parse)
            case "ENVELOPE": envelope = value.items
            default: break
            }
            k += 2
        }
        guard let uid, envelope.count >= 10 else { return nil }
        func addresses(_ node: IMAPNode) -> [Address] {
            node.items.compactMap { a in
                let f = a.items
                guard f.count >= 4 else { return nil }
                let mailbox = f[2].text ?? "", host = f[3].text ?? ""
                return Address(name: EncodedWords.decode(f[0].text ?? ""), email: host.isEmpty ? mailbox : "\(mailbox)@\(host)")
            }
        }
        self.accountID = accountID
        self.mailbox = mailbox
        self.uid = uid
        self.from = addresses(envelope[2]).first ?? Address(name: "", email: "")
        self.to = addresses(envelope[5])
        self.subject = EncodedWords.decode(envelope[1].text ?? "")
        self.date = envelope[0].text.flatMap(IMAPDate.parseHeader) ?? internalDate ?? .distantPast
        self.seen = flags.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame }
        self.flagged = flags.contains { $0.caseInsensitiveCompare("\\Flagged") == .orderedSame }
        self.messageID = envelope[9].text ?? ""
        self.inReplyTo = envelope[8].text.flatMap { $0.isEmpty ? nil : $0 }
        self.received = internalDate
    }
}

enum IMAPDate {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    // 04-Dec-2026 09:41:00 +0100
    private static let internal_ = formatter("dd-MMM-yyyy HH:mm:ss Z")
    // Thu, 4 Dec 2026 09:41:00 +0100 (CET)
    private static let header = [formatter("EEE, d MMM yyyy HH:mm:ss Z"), formatter("d MMM yyyy HH:mm:ss Z"), formatter("EEE, d MMM yyyy HH:mm Z")]

    static func parse(_ s: String) -> Date? {
        internal_.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    static func parseHeader(_ s: String) -> Date? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if let paren = t.range(of: " (") { t = String(t[..<paren.lowerBound]) }
        for f in header { if let d = f.date(from: t) { return d } }
        return nil
    }
}
