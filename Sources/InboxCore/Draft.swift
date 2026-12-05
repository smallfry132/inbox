import Foundation

/// A mail being written, kept on the Mac as it's typed and copied to the account's Drafts
/// folder, so closing the window, quitting or a crash loses nothing. Its id is the mail's
/// Message-ID, which also finds its copy on the server.
public struct Draft: Codable, Identifiable, Equatable, Sendable {
    public var account: String
    public var message: OutgoingMessage
    public var saved: Date
    public var id: String { message.messageID }

    public init(account: String, message: OutgoingMessage, saved: Date = Date()) {
        self.account = account
        self.message = message
        self.saved = saved
    }

    /// What the list shows: the subject, else the start of the text, else who it's to.
    public var title: String {
        let subject = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subject.isEmpty { return subject }
        let line = message.body.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        if !line.isEmpty { return String(line.prefix(80)) }
        return message.to.first.map { $0.name.isEmpty ? $0.email : $0.name } ?? "No subject"
    }

    /// Whether what's typed differs from how the window opened: a reply opened and closed
    /// untouched is no draft.
    public static func changed(_ now: OutgoingMessage, from start: OutgoingMessage) -> Bool {
        now.to != start.to || now.cc != start.cc || now.bcc != start.bcc || now.subject != start.subject
            || now.body != start.body || (now.attachments ?? []) != (start.attachments ?? [])
    }
}
