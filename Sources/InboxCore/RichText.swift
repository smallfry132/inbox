import Foundation

/// Formatted text as compose writes it, free of AppKit and UIKit: paragraphs of styled runs.
/// Lists and quote levels live in the text itself ("• ", "1. ", "> "), as in a plain-text mail,
/// so the text/plain part reads the same; the HTML turns them into <ul>, <ol> and <blockquote>.
public struct RichStyle: Equatable, Sendable {
    public var bold = false, italic = false, underline = false, strike = false
    /// A family from `RichText.families`, or nil for the reader's own.
    public var font: String?
    /// In mail points (`RichText.sizes`); nil: normal.
    public var size: Int?
    /// "#rrggbb"; nil: the reader's text colour.
    public var color: String?
    public var link: String?

    public init(bold: Bool = false, italic: Bool = false, underline: Bool = false, strike: Bool = false,
                font: String? = nil, size: Int? = nil, color: String? = nil, link: String? = nil) {
        self.bold = bold; self.italic = italic; self.underline = underline; self.strike = strike
        self.font = font; self.size = size; self.color = color; self.link = link
    }
}

public struct RichRun: Equatable, Sendable {
    public var text: String
    public var style: RichStyle
    public init(_ text: String, _ style: RichStyle = RichStyle()) { self.text = text; self.style = style }
}

public struct RichParagraph: Equatable, Sendable {
    public enum Alignment: String, Sendable { case left, center, right }
    public var runs: [RichRun]
    public var alignment: Alignment
    public init(_ runs: [RichRun], alignment: Alignment = .left) { self.runs = runs; self.alignment = alignment }
    public var text: String { runs.map(\.text).joined() }
}

public enum RichText {
    public static let families = ["Helvetica", "Georgia", "Times New Roman", "Courier", "Verdana"]
    /// Small, Normal, Large, Huge.
    public static let sizes = [10, 13, 18, 24]
    public static let normalSize = 13
    public static let swatches = ["#d70015", "#c93400", "#248a3d", "#0040dd", "#8944ab", "#6e6e73"]

    static let stacks = ["Helvetica": "Helvetica, Arial, sans-serif", "Georgia": "Georgia, serif",
                         "Times New Roman": "'Times New Roman', Times, serif",
                         "Courier": "'Courier New', Courier, monospace", "Verdana": "Verdana, Geneva, sans-serif"]
    /// Marks the HTML as Inbox's own, so a draft from Drafts comes back formatted.
    static let generator = "<meta name=\"generator\" content=\"Inbox\">"

    /// Whether the text needs an HTML part at all.
    public static func hasFormatting(_ paragraphs: [RichParagraph]) -> Bool {
        paragraphs.contains { p in p.alignment != .left || p.runs.contains { $0.style != RichStyle() && !$0.text.isEmpty } }
    }

    // MARK: Lists and quotes, in the text

    /// "> > text" → (2, "text").
    public static func quoteLevel(_ line: Substring) -> (level: Int, rest: Substring) {
        var level = 0, rest = line
        while rest.first == ">" {
            level += 1
            rest = rest.dropFirst()
            if rest.first == " " { rest = rest.dropFirst() }
        }
        return (level, rest)
    }

    public enum ListKind: Equatable, Sendable { case bullet, number }

    /// The list marker a line starts with, and how long it is.
    public static func listMarker(_ line: Substring) -> (kind: ListKind, length: Int)? {
        if line.hasPrefix("• ") { return (.bullet, 2) }
        let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count < 4, line.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return (.number, digits.count + 2)
    }

    /// Return pressed at the end of `line`: the marker the next line starts with, or "" to end an empty item.
    public static func continueList(_ line: String) -> String? {
        let (level, rest) = quoteLevel(Substring(line))
        let quote = String(repeating: "> ", count: level)
        guard let marker = listMarker(rest) else { return nil }
        if rest.count == marker.length { return "" }
        switch marker.kind {
        case .bullet: return quote + "• "
        case .number: return quote + "\((Int(rest.prefix(marker.length - 2)) ?? 0) + 1). "
        }
    }

    /// Turning lines into a list of `kind`, or out of it when all are one: per line, what to replace
    /// (UTF-16 offset and length in the line) with what. Quote marks stay in front.
    public static func listEdits(_ lines: [String], _ kind: ListKind) -> [(at: Int, length: Int, insert: String)?] {
        let parsed = lines.map { line -> (Int, (kind: ListKind, length: Int)?) in
            let rest = quoteLevel(Substring(line)).rest
            return (line.utf16.count - rest.utf16.count, listMarker(rest))
        }
        let all = parsed.allSatisfy { $0.1?.kind == kind }
        return parsed.enumerated().map { i, p in
            if all { return (p.0, p.1!.length, "") }
            return (p.0, p.1?.length ?? 0, kind == .bullet ? "• " : "\(i + 1). ")
        }
    }

    /// One quote level more (`by` 1) or less (-1) for a line.
    public static func quoteEdit(_ line: String, by: Int) -> (at: Int, length: Int, insert: String)? {
        if by > 0 { return (0, 0, "> ") }
        guard line.hasPrefix(">") else { return nil }
        return (0, line.hasPrefix("> ") ? 2 : 1, "")
    }

    // MARK: HTML

    /// Clean, inline-styled HTML for the text/html part.
    public static func html(_ paragraphs: [RichParagraph]) -> String {
        var out = "<html><head>\(generator)<meta charset=\"utf-8\"></head><body>"
        var depth = 0
        var list: ListKind?
        func closeList() { if let l = list { out += l == .bullet ? "</ul>" : "</ol>"; list = nil } }
        for p in paragraphs {
            let (level, afterQuote) = quoteLevel(Substring(p.text))
            let marker = listMarker(afterQuote)
            if level != depth || marker?.kind != list { closeList() }
            while depth < level { out += "<blockquote style=\"margin:0 0 0 0.8ex;border-left:2px solid #ccc;padding-left:1ex\">"; depth += 1 }
            while depth > level { out += "</blockquote>"; depth -= 1 }
            if let marker, list == nil {
                list = marker.kind
                out += marker.kind == .bullet ? "<ul>" : "<ol>"
            }
            let cut = p.text.count - afterQuote.count + (marker?.length ?? 0)
            let body = runsHTML(drop(cut, from: p.runs))
            let align = p.alignment == .left ? "" : " style=\"text-align:\(p.alignment.rawValue)\""
            let tag = marker == nil ? "div" : "li"
            out += "<\(tag)\(align)>\(body.isEmpty ? "<br>" : body)</\(tag)>"
        }
        closeList()
        out += String(repeating: "</blockquote>", count: depth)
        return out + "</body></html>"
    }

    static func drop(_ n: Int, from runs: [RichRun]) -> [RichRun] {
        var left = n
        return runs.compactMap { r in
            guard left > 0 else { return r }
            let take = min(left, r.text.count)
            left -= take
            let rest = String(r.text.dropFirst(take))
            return rest.isEmpty ? nil : RichRun(rest, r.style)
        }
    }

    static func runsHTML(_ runs: [RichRun]) -> String {
        // Neighbours of one style as one run, so the HTML has no needless tag pairs.
        var merged: [RichRun] = []
        for r in runs where !r.text.isEmpty {
            if merged.last?.style == r.style { merged[merged.count - 1].text += r.text } else { merged.append(r) }
        }
        return merged.map { r in
            let s = r.style
            var html = escape(r.text)
            if s.strike { html = "<s>\(html)</s>" }
            if s.underline { html = "<u>\(html)</u>" }
            if s.italic { html = "<i>\(html)</i>" }
            if s.bold { html = "<b>\(html)</b>" }
            var css: [String] = []
            if let f = s.font { css.append("font-family:\(stacks[f] ?? cssString(f))") }
            if let size = s.size { css.append("font-size:\(size)px") }
            if let c = s.color, isHex(c) { css.append("color:\(c)") }
            if !css.isEmpty { html = "<span style=\"\(escape(css.joined(separator: ";")))\">\(html)</span>" }
            if let link = s.link, let safe = safeLink(link) { html = "<a href=\"\(escape(safe))\">\(html)</a>" }
            return html
        }.joined()
    }

    /// Only web, mail and phone links; never javascript:, data: and the like.
    public static func safeLink(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = URL(string: t)?.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) else { return nil }
        return t
    }

    static func isHex(_ s: String) -> Bool {
        s.count == 7 && s.first == "#" && s.dropFirst().allSatisfy(\.isHexDigit)
    }

    static func cssString(_ s: String) -> String {
        "'" + s.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" } + "'"
    }

    public static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: Back from HTML

    /// Inbox's own HTML (a draft) back into paragraphs; nil for anyone else's HTML.
    public static func parse(_ html: String) -> [RichParagraph]? {
        guard html.contains(generator) else { return nil }
        var paragraphs: [RichParagraph] = []
        var styles = [RichStyle()]
        var tags: [String] = []   // open inline tags, to pop styles in step
        var runs: [RichRun] = []
        var alignment = RichParagraph.Alignment.left
        var depth = 0
        var lists: [(ListKind, Int)] = []
        var prefix = ""
        var i = html.startIndex
        func flush() {
            var p = RichParagraph(runs, alignment: alignment)
            if !prefix.isEmpty { p.runs.insert(RichRun(prefix), at: 0) }
            paragraphs.append(p)
            runs = []; alignment = .left; prefix = ""
        }
        while i < html.endIndex {
            if html[i] == "<", let close = html[i...].firstIndex(of: ">") {
                let raw = html[html.index(after: i)..<close]
                i = html.index(after: close)
                let ending = raw.hasPrefix("/")
                let name = raw.drop(while: { $0 == "/" }).prefix(while: { $0.isLetter }).lowercased()
                let style = attribute("style", in: raw)
                switch (name, ending) {
                case ("blockquote", false): depth += 1
                case ("blockquote", true): depth = max(0, depth - 1)
                case ("ul", false): lists.append((.bullet, 0))
                case ("ol", false): lists.append((.number, 0))
                case ("ul", true), ("ol", true): _ = lists.popLast()
                case ("div", false), ("li", false):
                    runs = []
                    alignment = style.flatMap { css("text-align", in: $0) }.flatMap(RichParagraph.Alignment.init) ?? .left
                    prefix = depth > 0 ? String(repeating: "> ", count: depth) : ""
                    if name == "li", let (kind, n) = lists.last {
                        lists[lists.count - 1].1 = n + 1
                        prefix += kind == .bullet ? "• " : "\(n + 1). "
                    }
                    if depth > 0, name == "div" { prefix = String(prefix.dropLast()) }  // "> " → ">" when the line is empty, as plain quoting does
                case ("div", true), ("li", true):
                    if depth > 0, name == "div", !runs.isEmpty { prefix += " " }
                    flush()
                case ("b", false), ("i", false), ("u", false), ("s", false), ("span", false), ("a", false):
                    var s = styles.last!
                    switch name {
                    case "b": s.bold = true
                    case "i": s.italic = true
                    case "u": s.underline = true
                    case "s": s.strike = true
                    case "a": s.link = attribute("href", in: raw).map(unescape)
                    default:
                        let css = style.map(unescape) ?? ""
                        if let f = Self.css("font-family", in: css) {
                            let first = f.split(separator: ",").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) } ?? f
                            s.font = families.first { $0.caseInsensitiveCompare(first) == .orderedSame || (first == "Courier New" && $0 == "Courier") } ?? first
                        }
                        if let size = Self.css("font-size", in: css) { s.size = Int(size.prefix(while: \.isNumber)) }
                        if let c = Self.css("color", in: css), isHex(c) { s.color = c }
                    }
                    styles.append(s); tags.append(name)
                case ("b", true), ("i", true), ("u", true), ("s", true), ("span", true), ("a", true):
                    if let at = tags.lastIndex(of: name) { tags.remove(at: at); styles.remove(at: at + 1) }
                default: break
                }
            } else {
                let end = html[i...].firstIndex(of: "<") ?? html.endIndex
                let text = unescape(String(html[i..<end]))
                if !text.trimmingCharacters(in: .newlines).isEmpty { runs.append(RichRun(text, styles.last!)) }
                i = end
            }
        }
        return paragraphs
    }

    static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let r = tag.range(of: " \(name)=\"") else { return nil }
        return tag[r.upperBound...].firstIndex(of: "\"").map { String(tag[r.upperBound..<$0]) }
    }

    static func css(_ property: String, in style: String) -> String? {
        for decl in style.split(separator: ";") {
            let kv = decl.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces) == property { return kv[1].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
