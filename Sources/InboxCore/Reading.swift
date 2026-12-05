import Foundation

/// What the receiving provider found when it checked the sender: DKIM,
/// SPF and DMARC, from the Authentication-Results header (RFC 8601).
public enum MailAuth {
    public enum Verdict: String, Codable, Sendable, Equatable {
        /// DMARC passed, or DKIM and SPF both did.
        case verified
        /// DMARC failed, or nothing vouches for the sender.
        case suspicious
    }

    public struct Result: Codable, Equatable, Sendable {
        public var verdict: Verdict?
        /// For the amber badge: what didn't pass, in words.
        public var reasons: [String]

        public init(verdict: Verdict?, reasons: [String]) {
            self.verdict = verdict
            self.reasons = reasons
        }
    }

    /// Only the topmost header counts: the receiving provider adds its own
    /// on top, and anything below it could have been written by the sender.
    public static func check(_ raw: Data) -> Result {
        guard let header = headers(raw, named: "authentication-results").first else { return Result(verdict: nil, reasons: []) }
        var found: [String: String] = [:]
        for clause in header.split(separator: ";").dropFirst() {
            let words = clause.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = words.first, let eq = first.firstIndex(of: "=") else { continue }
            let method = first[..<eq].lowercased(), result = first[first.index(after: eq)...].lowercased()
            if ["dkim", "spf", "dmarc"].contains(method), found[method] == nil || result == "pass" { found[method] = result }
        }
        let dkim = found["dkim"], spf = found["spf"], dmarc = found["dmarc"]
        var reasons: [String] = []
        if let dmarc, dmarc != "pass" { reasons.append("The sender's domain policy (DMARC) says \(dmarc).") }
        if let dkim, dkim != "pass" { reasons.append("The signature (DKIM) is \(dkim).") }
        if let spf, spf != "pass" { reasons.append("The sending server isn't listed for the domain (SPF \(spf)).") }

        if dmarc == "pass" || (dkim == "pass" && spf == "pass") { return Result(verdict: .verified, reasons: []) }
        if dmarc == "fail" || (dkim != nil && dkim != "pass" && spf != nil && spf != "pass") {
            return Result(verdict: .suspicious, reasons: reasons)
        }
        return Result(verdict: nil, reasons: reasons)
    }

    /// Every header of that name, top to bottom, unfolded.
    static func headers(_ raw: Data, named name: String) -> [String] {
        let crlfcrlf = Data("\r\n\r\n".utf8), lflf = Data("\n\n".utf8)
        let end = raw.range(of: crlfcrlf)?.lowerBound ?? raw.range(of: lflf)?.lowerBound ?? raw.endIndex
        let text = String(decoding: raw[raw.startIndex..<end], as: UTF8.self)
            .replacingOccurrences(of: #"\r?\n[ \t]+"#, with: " ", options: .regularExpression)
        return text.components(separatedBy: .newlines).compactMap { line in
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == name else { return nil }
            return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
}

/// Conversations: messages joined by Message-ID and In-Reply-To, across
/// mailboxes (a reply you sent lives in Sent).
public enum Threads {
    public static func conversation(of m: MessageSummary, in all: [MessageSummary]) -> [MessageSummary] {
        guard !m.messageID.isEmpty else { return [m] }
        var byID: [String: [MessageSummary]] = [:]
        var children: [String: [MessageSummary]] = [:]
        for x in all where !x.messageID.isEmpty {
            byID[x.messageID, default: []].append(x)
            if let parent = x.inReplyTo, !parent.isEmpty { children[parent, default: []].append(x) }
        }
        var seen: Set<String> = [], out: [MessageSummary] = [], queue = [m]
        while let x = queue.popLast() {
            guard seen.insert(x.id).inserted else { continue }
            out.append(x)
            if let parent = x.inReplyTo { queue += byID[parent] ?? [] }
            queue += children[x.messageID] ?? []
            queue += byID[x.messageID] ?? []           // the same mail in another mailbox
        }
        // One copy of each mail (INBOX and All Mail can both hold it), newest first.
        var ids: Set<String> = []
        return out.sorted { $0.date > $1.date }.filter { ids.insert($0.messageID.isEmpty ? $0.id : $0.messageID).inserted }
    }
}

/// The part of a plain-text mail its writer added: without the quote of
/// the mail answered, which the conversation shows anyway.
public enum Quotes {
    public static func strip(_ text: String) -> (text: String, hidden: Bool) {
        let lines = text.components(separatedBy: .newlines)
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            let marker = isIntro(t) || t.hasPrefix("-----Original Message-----") || t.hasPrefix("---------- Forwarded")
            // A ">" line starts the quote only if what follows is mostly quote,
            // not one quoted line answered in between.
            let quoteStart = t.hasPrefix(">") && {
                let rest = lines[i...].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                return rest.filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }.count * 2 >= rest.count
            }()
            if marker || quoteStart {
                return (lines[..<i].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), true)
            }
        }
        return (text, false)
    }

    /// "On 4 Dec 2026, at 09:41, Mara wrote:", "Am … schrieb …:", "… пишет:".
    static func isIntro(_ line: String) -> Bool {
        guard line.hasSuffix(":") else { return false }
        let lower = line.lowercased()
        return (lower.hasPrefix("on ") && lower.contains("wrote")) || (lower.hasPrefix("am ") && lower.contains("schrieb"))
            || lower.contains("пишет") || lower.contains("написал")
    }
}

/// What was typed in search: words for the index, and filters.
public struct SearchQuery: Equatable, Sendable {
    public var words: String = ""
    public var from: String?
    /// "to:alias@icloud.com": mail sent to that address.
    public var to: String?
    public var unread = false
    public var flagged = false

    public init(_ typed: String) {
        var rest: [Substring] = []
        for word in typed.split(whereSeparator: \.isWhitespace) {
            let lower = word.lowercased()
            if lower == "is:unread" { unread = true }
            else if lower == "is:flagged" { flagged = true }
            else if lower.hasPrefix("from:"), word.count > 5 { from = String(word.dropFirst(5)).lowercased() }
            else if lower.hasPrefix("to:"), word.count > 3 { to = String(word.dropFirst(3)).lowercased() }
            else { rest.append(word) }
        }
        words = rest.joined(separator: " ")
    }

    public var isEmpty: Bool { words.isEmpty && from == nil && to == nil && !unread && !flagged }

    public func matches(_ m: MessageSummary) -> Bool {
        (!unread || !m.seen) && (!flagged || m.flagged)
            && (from.map { m.from.email.lowercased().contains($0) || m.from.name.lowercased().contains($0) } ?? true)
            && (to.map { t in m.to.contains { $0.email.lowercased() == t } } ?? true)
    }
}
