import Foundation

/// Who gets into the inbox. A sender's first mail waits until you say Yes,
/// Feed or No, once; people you know never wait. Inbox's own: other mail
/// apps still show these mails in the inbox.
public struct Screener: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable { case yes, feed, no }

    /// Lowercased address → your answer.
    public var verdicts: [String: Verdict] = [:]
    /// Always get through, and may notify when an account is set to VIPs.
    public var vips: Set<String> = []
    /// Senders whose first mail came before this are known already, so
    /// switching the Screener on doesn't put the whole inbox in it.
    public var since: Date

    public init(since: Date = Date()) { self.since = since }

    /// nil: waiting in the Screener. `known`: lowercased addresses you've written
    /// to and your own. `firstSeen`: the sender's oldest mail kept.
    public func verdict(for email: String, firstSeen: Date?, known: Set<String>) -> Verdict? {
        let e = email.lowercased()
        if vips.contains(e) { return .yes }
        if let v = verdicts[e] { return v }
        if known.contains(e) || e.isEmpty { return .yes }
        if let firstSeen, firstSeen < since { return .yes }
        return nil
    }

    public func isVIP(_ email: String) -> Bool { vips.contains(email.lowercased()) }
}

/// "When the sender or subject contains …, do …": run on new inbox mail on this Mac.
public struct MailRule: Codable, Equatable, Identifiable, Sendable {
    public enum Field: String, Codable, CaseIterable, Sendable { case from, subject }
    public enum Action: String, Codable, CaseIterable, Sendable { case archive, markRead, move, feed }

    public var id = UUID()
    public var on = true
    public var field: Field
    public var contains: String
    public var action: Action
    /// For `move`: the folder's name as shown, looked up in each account.
    public var folder: String?

    public init(field: Field, contains: String, action: Action, folder: String? = nil) {
        self.field = field
        self.contains = contains
        self.action = action
        self.folder = folder
    }

    public func matches(_ m: MessageSummary) -> Bool {
        let needle = contains.trimmingCharacters(in: .whitespaces)
        guard on, !needle.isEmpty else { return false }
        let haystack = field == .from ? "\(m.from.name) \(m.from.email)" : m.subject
        return haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
