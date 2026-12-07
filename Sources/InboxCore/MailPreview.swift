import Foundation

/// The two lines of a mail's text the list shows under its subject: what's new in it, not the
/// quote of the mail it answers, the signature or the blank lines.
public enum MailPreview {
    public static func text(_ body: String, limit: Int = 200) -> String {
        var words: [String] = []
        var length = 0
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // A signature or the quoted mail below ends what's new.
            if line == "--" || line == "-- " { break }
            if line.hasPrefix("On "), line.hasSuffix("wrote:") { break }
            if line.hasPrefix("Am "), line.contains(" schrieb"), line.hasSuffix(":") { break }
            if line.isEmpty || line.hasPrefix(">") { continue }
            let folded = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            words.append(folded)
            length += folded.count + 1
            if length > limit { break }
        }
        let joined = words.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }
}
