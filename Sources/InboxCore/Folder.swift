import Foundation

/// A mailbox on the server, and what it's for.
public struct Folder: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(account)/\(name)" }
    public var account: String
    /// As the server names it (modified UTF-7); what commands use.
    public var name: String
    /// The last part, decoded, for showing: "[Gmail]/Sent Mail" → "Sent Mail".
    public var display: String
    public var role: Role?

    public enum Role: String, Codable, CaseIterable, Sendable {
        case inbox, sent, archive, junk, trash, drafts

        public var title: String {
            switch self {
            case .inbox: "Inbox"
            case .sent: "Sent"
            case .archive: "Archive"
            case .junk: "Junk"
            case .trash: "Trash"
            case .drafts: "Drafts"
            }
        }

        public var symbol: String {
            switch self {
            case .inbox: "tray"
            case .sent: "paperplane"
            case .archive: "archivebox"
            case .junk: "xmark.bin"
            case .trash: "trash"
            case .drafts: "doc"
            }
        }
    }

    public init(account: String, name: String, delimiter: String?, attributes: [String]) {
        self.account = account
        // INBOX is case-blind (RFC 3501); Exchange lists it as "Inbox", but its mail is kept as "INBOX".
        self.name = name.uppercased() == "INBOX" ? "INBOX" : name
        let last = delimiter.flatMap { name.components(separatedBy: $0).last } ?? name
        display = ModifiedUTF7.decode(last)
        role = Self.role(name: name, attributes: attributes.map { $0.lowercased() })
    }

    /// RFC 6154 attributes first; then the names providers actually use.
    static func role(name: String, attributes: [String]) -> Role? {
        if name.uppercased() == "INBOX" { return .inbox }
        let marks: [(String, Role)] = [("\\sent", .sent), ("\\archive", .archive), ("\\all", .archive), ("\\junk", .junk),
                                       ("\\trash", .trash), ("\\drafts", .drafts)]
        for (mark, role) in marks where attributes.contains(mark) { return role }
        let lower = ModifiedUTF7.decode(name).lowercased()
        let names: [(Role, [String])] = [
            (.sent, ["sent messages", "sent", "sent items", "sent mail", "inbox.sent", "отправленные", "gesendet", "gesendete objekte"]),
            (.archive, ["archive", "archives", "inbox.archive", "архив", "archiv"]),
            (.junk, ["junk", "spam", "junk e-mail", "bulk mail", "inbox.junk", "спам", "spam-verdacht"]),
            (.trash, ["trash", "deleted messages", "deleted items", "bin", "inbox.trash", "удаленные", "удалённые", "papierkorb"]),
            (.drafts, ["drafts", "draft", "inbox.drafts", "черновики", "entwürfe"]),
        ]
        for (role, candidates) in names where candidates.contains(lower) { return role }
        return nil
    }
}

/// IMAP's mailbox-name encoding (RFC 3501 §5.1.3): ASCII as is, anything
/// else as "&" + base64 of UTF-16 (with "," for "/") + "-", and "&-" for "&".
public enum ModifiedUTF7 {
    public static func decode(_ s: String) -> String {
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest.index(after: amp)
            guard let dash = rest[after...].firstIndex(of: "-") else { out += rest[amp...]; return out }
            let chunk = rest[after..<dash]
            if chunk.isEmpty {
                out += "&"
            } else {
                var b64 = chunk.replacingOccurrences(of: ",", with: "/")
                b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
                if let data = Data(base64Encoded: b64), let text = String(data: data, encoding: .utf16BigEndian) {
                    out += text
                } else {
                    out += rest[amp...dash]
                }
            }
            rest = rest[rest.index(after: dash)...]
        }
        return out + rest
    }
}
