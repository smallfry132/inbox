import Foundation

/// Who to suggest while typing To, Cc or Bcc, and addresses nobody reads.
public enum Recipients {
    /// Everyone in your mail, best first: people you've written to count most,
    /// then people who wrote to you; recent mail counts more. Your own
    /// addresses and no-reply senders are left out.
    public static func ranked(sent: [MessageSummary], received: [MessageSummary], own: Set<String>, now: Date = Date()) -> [Address] {
        var best: [String: (address: Address, score: Double)] = [:]
        func add(_ a: Address, _ weight: Double, _ date: Date) {
            let key = a.email.lowercased()
            guard !key.isEmpty, !own.contains(key), !isNoReply(key) else { return }
            // Halves every 90 days: someone from last week beats someone from three years ago.
            let recency = pow(0.5, max(0, now.timeIntervalSince(date)) / (90 * 86_400))
            let old = best[key]
            let name = old.map { $0.address.name.isEmpty ? a.name : $0.address.name } ?? a.name
            best[key] = (Address(name: name, email: a.email), (old?.score ?? 0) + weight * (0.2 + recency))
        }
        for m in sent { for a in m.to { add(a, 5, m.date) } }
        for m in received { add(m.from, 1, m.date) }
        return best.values.sorted { $0.score > $1.score }.map(\.address)
    }

    /// People whose name (any word) or address starts with what's typed, not already in the field.
    public static func matches(_ typed: String, in people: [Address], excluding: Set<String> = [], limit: Int = 6) -> [Address] {
        let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return [] }
        return Array(people.lazy.filter { p in
            let email = p.email.lowercased()
            guard !excluding.contains(email) else { return false }
            if email.hasPrefix(t) { return true }
            let name = p.name.lowercased()
            return name.hasPrefix(t) || name.split(separator: " ").contains { $0.hasPrefix(t) }
        }.prefix(limit))
    }

    /// The part of a To field being typed: after the last , or ; (outside quotes).
    public static func typing(_ field: String) -> (word: String, start: String.Index) {
        var quoted = false, start = field.startIndex
        for i in field.indices {
            if field[i] == "\"" { quoted.toggle() }
            if !quoted, field[i] == "," || field[i] == ";" { start = field.index(after: i) }
        }
        return (String(field[start...]).trimmingCharacters(in: .whitespaces), start)
    }

    /// The field with what's being typed replaced by the chosen person, ready for the next.
    public static func complete(_ field: String, with person: String) -> String {
        let prefix = field[..<typing(field).start].trimmingCharacters(in: .whitespaces)
        return (prefix.isEmpty ? "" : prefix + " ") + person + ", "
    }

    /// An address that doesn't read what it gets: no-reply, do-not-reply, bounces.
    /// Hide My Email relays keep the original in front of "_at_".
    public static func isNoReply(_ email: String) -> Bool {
        let local = email.lowercased().split(separator: "@").first.map(String.init) ?? ""
        let original = local.components(separatedBy: "_at_").first ?? local
        let squashed = original.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: ".", with: "")
        return ["noreply", "donotreply", "donotrespond", "noresponse", "mailerdaemon", "postmaster"].contains { squashed.contains($0) }
            || original.hasPrefix("bounce")
    }
}
