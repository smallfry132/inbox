import Foundation

/// Text you insert by typing ;; and its key: ";;st" → the studio address.
public struct Snippet: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// Without the ";;".
    public var key: String
    public var text: String

    public init(name: String, key: String, text: String) {
        self.name = name
        self.key = key
        self.text = text
    }
}

/// A whole mail to start from: {name} and {date} are filled in, other
/// {fields} stay for you to fill.
public struct MailTemplate: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var subject: String
    public var body: String

    public init(name: String, subject: String, body: String) {
        self.name = name
        self.subject = subject
        self.body = body
    }

    /// `firstName` of the first recipient, or empty (then "Hi {name}," becomes "Hi,").
    public static func fill(_ text: String, firstName: String, date: Date) -> String {
        var out = firstName.isEmpty ? text.replacingOccurrences(of: " {name}", with: "") : text
        out = out.replacingOccurrences(of: "{name}", with: firstName)
        return out.replacingOccurrences(of: "{date}", with: date.formatted(date: .long, time: .omitted))
    }
}

public enum SnippetTyping {
    /// After an edit from `old` to `new`: the word after ";;" right where the
    /// edit ended, and where ";;word" sits in `new` (character offsets).
    /// nil when the edit wasn't typing one.
    public static func token(old: String, new: String) -> (word: String, start: Int, length: Int)? {
        let a = Array(old), b = Array(new)
        guard b.count >= a.count else { return nil }   // typing, not deleting
        var prefix = 0
        while prefix < a.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let end = b.count - suffix
        var i = end
        while i > 0, !b[i - 1].isWhitespace, end - i <= 24 {
            if i >= 2, b[i - 1] == ";", b[i - 2] == ";" {
                let word = String(b[i..<end])
                return word.contains(";") ? nil : (word, i - 2, end - i + 2)
            }
            i -= 1
        }
        return nil
    }

    /// Snippets whose key or name starts with what's typed; an exact key first.
    public static func matches(_ word: String, in snippets: [Snippet]) -> [Snippet] {
        let w = word.lowercased()
        return snippets.filter { $0.key.lowercased().hasPrefix(w) || $0.name.lowercased().hasPrefix(w) }
            .sorted { ($0.key.lowercased() == w ? 0 : 1, $0.key) < ($1.key.lowercased() == w ? 0 : 1, $1.key) }
    }
}
