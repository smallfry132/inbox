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
        /// iCloud's Hide My Email relayed it: the real sender (noreply@name.com) behind the relay
        /// address in From, when iCloud vouched for it. Replies still go to the relay address.
        public var relayedFrom: String?

        public init(verdict: Verdict?, reasons: [String], relayedFrom: String? = nil) {
            self.verdict = verdict
            self.reasons = reasons
            self.relayedFrom = relayedFrom
        }
    }

    /// The receiving provider's own results count, nothing below them: it adds its headers on top,
    /// anything further down could have been written by the sender. Some write one header per
    /// check (iCloud: bimi, arc, dmarc, dkim, spf), so the run of headers at the top from the same
    /// provider is read together, the first result of each kind winning.
    public static func check(_ raw: Data) -> Result {
        let all = headers(raw, named: "authentication-results")
        guard let top = all.first else { return Result(verdict: nil, reasons: []) }
        let provider = site(authserv(top))
        var found: [String: String] = [:]
        var dmarcFrom: String?
        for header in all.prefix(while: { site(authserv($0)) == provider }) {
            for clause in header.split(separator: ";").dropFirst() {
                let words = clause.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard let first = words.first, let eq = first.firstIndex(of: "=") else { continue }
                let method = first[..<eq].lowercased(), result = first[first.index(after: eq)...].lowercased()
                guard ["dkim", "spf", "dmarc"].contains(method), found[method] == nil else { continue }
                found[method] = result
                if method == "dmarc" {
                    dmarcFrom = words.first { $0.lowercased().hasPrefix("header.from=") }.map { String($0.dropFirst(12)).lowercased() }
                }
            }
        }
        let dkim = found["dkim"], spf = found["spf"], dmarc = found["dmarc"]
        // Hide My Email: iCloud checked the real sender before putting its relay address in From.
        if provider == "icloud.com", let real = hideMyEmailSender(raw), dmarc == "pass",
           dmarcFrom == real.split(separator: "@").last.map(String.init) {
            return Result(verdict: .verified, reasons: [], relayedFrom: real)
        }
        // Sign in with Apple's Hide My Email: really from Apple's relay (DMARC for its domain), which
        // only passes on mail from senders the app registered with Apple; the sender is in the address.
        if dmarc == "pass", dmarcFrom == appleRelay, let real = appleRelaySender(raw) {
            return Result(verdict: .verified, reasons: [], relayedFrom: real)
        }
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

    /// The real sender of a mail iCloud relayed for Hide My Email, when it all fits: the relay
    /// address in From (noreply_at_name_com_…@icloud.com) spells the address in iCloud's
    /// X-Icloud-Hme header (s=noreply@name.com). Either alone could be written by anyone.
    static func hideMyEmailSender(_ raw: Data) -> String? {
        guard let hme = headers(raw, named: "x-icloud-hme").first,
              let s = hme.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { $0.hasPrefix("s=") }),
              let from = headers(raw, named: "from").first else { return nil }
        let real = String(s.dropFirst(2)).lowercased()
        guard real.contains("@"), real.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil else { return nil }
        let address = (from.range(of: #"<([^>]+)>"#, options: .regularExpression).map { String(from[$0].dropFirst().dropLast()) } ?? from)
            .trimmingCharacters(in: .whitespaces).lowercased()
        let spelled = real.replacingOccurrences(of: "@", with: "_at_").replacingOccurrences(of: ".", with: "_")
        guard address.hasSuffix("@icloud.com"), address.hasPrefix(spelled + "_") else { return nil }
        return real
    }

    static let appleRelay = "privaterelay.appleid.com"

    /// The sender a Sign in with Apple relay address spells:
    /// info_at_jobagent_stepstone_de_<your relay id>_<tag>@privaterelay.appleid.com → info@jobagent.stepstone.de.
    /// Only when the id in it is the one in To (your relay address), so the cut is never a guess.
    static func appleRelaySender(_ raw: Data) -> String? {
        func address(_ header: String) -> String {
            (header.range(of: #"<([^>]+)>"#, options: .regularExpression).map { String(header[$0].dropFirst().dropLast()) } ?? header)
                .trimmingCharacters(in: .whitespaces).lowercased()
        }
        guard let from = headers(raw, named: "from").first.map(address), from.hasSuffix("@" + appleRelay),
              let to = headers(raw, named: "to").first.map(address), to.hasSuffix("@" + appleRelay) else { return nil }
        let local = String(from.dropLast(appleRelay.count + 1)), id = String(to.dropLast(appleRelay.count + 1))
        guard !id.isEmpty, let cut = local.range(of: "_" + id + "_", options: .backwards),
              local[cut.upperBound...].range(of: #"^[a-z0-9]{4,}$"#, options: .regularExpression) != nil else { return nil }
        let spelled = String(local[..<cut.lowerBound])
        guard let at = spelled.range(of: "_at_", options: .backwards) else { return nil }
        let user = spelled[..<at.lowerBound], domain = spelled[at.upperBound...].replacingOccurrences(of: "_", with: ".")
        guard !user.isEmpty, domain.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+$"#, options: .regularExpression) != nil else { return nil }
        return "\(user)@\(domain)"
    }

    /// "dkim-verifier.icloud.com; dkim=…" → "dkim-verifier.icloud.com".
    static func authserv(_ header: String) -> String {
        header.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    /// The last two labels: "dkim-verifier.icloud.com" → "icloud.com", "mx.google.com" → "google.com".
    static func site(_ host: String) -> String {
        host.split(separator: " ").first.map { $0.split(separator: ".").suffix(2).joined(separator: ".") } ?? ""
    }

    /// Every header of that name, top to bottom, unfolded.
    static func headers(_ raw: Data, named name: String) -> [String] {
        let crlfcrlf = Data("\r\n\r\n".utf8), lflf = Data("\n\n".utf8)
        let end = raw.range(of: crlfcrlf)?.lowerBound ?? raw.range(of: lflf)?.lowerBound ?? raw.endIndex
        let text = (MIME.string(Data(raw[raw.startIndex..<end]), charset: "") ?? "")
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
