import Foundation

/// The two lines of a mail's text the list shows under its subject: what's new in it, not the
/// quote of the mail it answers, the signature or the blank lines.
public enum MailPreview {
    /// Characters that print nothing: newsletters pad their preview line with them.
    static let invisible: Set<Unicode.Scalar> = ["\u{034F}", "\u{00AD}", "\u{061C}", "\u{180E}", "\u{200B}", "\u{200C}",
                                                  "\u{200D}", "\u{200E}", "\u{200F}", "\u{2060}", "\u{FEFF}"]

    /// A mail's text as people read it: entities some senders leave in their plain text
    /// (eBay's "&#847;&zwnj;" padding) decoded, invisible padding gone, runs of spaces folded.
    public static func clean(_ text: String) -> String {
        // Invisible ones go before decoding: a zero-width joiner would fuse with the ";" before it.
        var raw = text.replacingOccurrences(of: #"&(zwnj|zwj|shy|lrm|rlm);"#, with: "", options: [.regularExpression, .caseInsensitive])
        raw.unicodeScalars.removeAll { invisible.contains($0) }
        var s = HTMLText.decode(raw)
        s.unicodeScalars.removeAll { invisible.contains($0) }
        s = withoutCSS(s)
        s = withoutTemplate(s)
        return s.components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" || $0 == "\t" }).joined(separator: " ") }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What a mail template leaves in a sender's plain text (Preply's): placeholders it never filled,
    /// "%(subject_name)s", "{{ name }}", "*|FNAME|*"; the templates' own hint "(Optional) This text will
    /// appear in the inbox preview…"; and a class name standing alone (".tableClass", ".mobile-hide").
    static func withoutTemplate(_ text: String) -> String {
        var s = text
        for pattern in [
            #"%\([A-Za-z_][\w]*\)[sd]"#,
            #"\{\{\s*[A-Za-z_][\w.]*\s*\}\}"#,
            #"\*\|[A-Z_][A-Z0-9_]*\|\*"#,
            #"\(Optional\) This text will appear in the inbox preview[^.]*\.(\s*It can be used to supplement[^.]*\.)?"#,
            #"(?<![\w.])\.(?:[a-z]+[A-Z][A-Za-z0-9]*|[a-z]+[-_][A-Za-z0-9_-]+)(?![\w.])"#,
        ] {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return s
    }

    /// HTML tags a style sheet names as selectors ("td", "a:hover"); plain words never count.
    static let cssTags: Set<String> = ["td", "th", "tr", "table", "tbody", "thead", "body", "html", "div", "span", "p", "a", "img",
                                       "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "center", "font", "b", "i", "u", "u"]
    static let ruleMark: Character = "\u{1}"

    /// ".tableClass", "#main", "td.cell", "a:hover", ">", "span[data-a=b]": a selector, not a word of the mail.
    static func isSelector(_ t: Substring) -> Bool {
        guard let f = t.first else { return false }
        if ".#*>+~[".contains(f) { return true }
        let name = t.prefix { $0.isLetter || $0.isNumber }
        guard cssTags.contains(name.lowercased()) else { return false }
        return name.count == t.count || ".#:[>".contains(t[t.index(t.startIndex, offsetBy: name.count)])
    }

    /// Style sheets some senders leave in their plain text (Preply's ".tableClass { margin: 0px … }"):
    /// each rule's block becomes a mark, then the selectors before each mark go, word by word from the
    /// end; an @media block left empty goes too. Linear: no pattern here can try a text two ways.
    static func withoutCSS(_ text: String) -> String {
        guard text.contains("{") else { return text }
        var s = text
        for _ in 0..<4 {
            var next = s.replacingOccurrences(of: #"\{[^{}:]*:[^{}]*\}"#, with: String(ruleMark), options: .regularExpression)
            next = stripSelectors(next)
            next = next.replacingOccurrences(of: #"@media[^{}]*\{[\s]*\}"#, with: "", options: .regularExpression)
            if next == s { break }
            s = next
        }
        // A rule the text was cut off in.
        s = s.replacingOccurrences(of: #"\{[^{}:\n]*:[^{}]*$"#, with: String(ruleMark), options: .regularExpression)
        return stripSelectors(s)
    }

    /// Takes out each mark and the selectors right before it.
    private static func stripSelectors(_ s: String) -> String {
        guard s.contains(ruleMark) else { return s }
        let pieces = s.split(separator: ruleMark, omittingEmptySubsequences: false)
        var out = ""
        for (n, piece) in pieces.enumerated() {
            var p = piece
            if n < pieces.count - 1 {
                // Before a mark: drop trailing selectors, one at a time, until a word of the mail.
                while !p.isEmpty {
                    let trimmed = p.prefix(through: p.lastIndex(where: { !" \t,".contains($0) }) ?? p.startIndex)
                    guard !trimmed.isEmpty, !(trimmed.count == 1 && " \t,".contains(trimmed.first!)) else { p = trimmed.dropLast(trimmed.count); break }
                    let start = trimmed.lastIndex(where: { " \t\n,".contains($0) }).map { trimmed.index(after: $0) } ?? trimmed.startIndex
                    let token = trimmed[start...]
                    guard isSelector(token) else { p = trimmed + " "; break }
                    p = trimmed[..<start]
                }
            }
            out += p
        }
        return out
    }

    /// What reads as noise in two preview lines: bare links, "( https://… )", an image's "[Logo](https://…)",
    /// and placeholders a mailing tool left unfilled ("%opentrack%"). The mail itself keeps them.
    static func withoutLinks(_ line: String) -> String {
        var s = line
        for pattern in [#"\[[^\]]*\]\(\s*https?://[^)]*\)"#, #"\(\s*https?://[^)\s]*\s*\)"#, #"<?https?://\S+>?"#, #"%[A-Za-z_]+%"#] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "()[]|·-")))
    }

    public static func text(_ body: String, limit: Int = 200) -> String {
        var words: [String] = []
        var length = 0
        for raw in clean(body).components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // A signature or the quoted mail below ends what's new.
            if line == "--" || line == "-- " { break }
            if line.hasPrefix("On "), line.hasSuffix("wrote:") { break }
            if line.hasPrefix("Am "), line.contains(" schrieb"), line.hasSuffix(":") { break }
            if line.isEmpty || line.hasPrefix(">") { continue }
            let folded = withoutLinks(line).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if folded.isEmpty { continue }
            words.append(folded)
            length += folded.count + 1
            if length > limit { break }
        }
        let joined = words.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }
}
