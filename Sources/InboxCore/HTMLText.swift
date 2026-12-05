import Foundation

/// The readable text of an HTML mail, run by run, so it can be translated
/// and put back where it was: tags, links, images and layout untouched.
public enum HTMLText {
    /// Text between tags worth translating: with a letter in it, outside
    /// <head>, <style>, <script>, <title>, <noscript> and comments.
    public static func runs(_ html: String) -> [Range<String.Index>] {
        guard let tag = try? NSRegularExpression(pattern: #"<!--.*?-->|<[^>]*>"#, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        var out: [Range<String.Index>] = []
        var skipping: String?            // the tag whose content isn't text (style, script…)
        var last = html.startIndex
        func keep(_ end: String.Index) {
            guard skipping == nil, last < end else { return }
            let text = html[last..<end]
            if text.contains(where: \.isLetter) { out.append(last..<end) }
        }
        for m in tag.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard let r = Range(m.range, in: html) else { continue }
            keep(r.lowerBound)
            last = r.upperBound
            let t = html[r].lowercased()
            let name = t.dropFirst(t.hasPrefix("</") ? 2 : 1).prefix { $0.isLetter }
            if let open = skipping {
                if t.hasPrefix("</"), name == open { skipping = nil }
            } else if !t.hasPrefix("</"), !t.hasSuffix("/>"), ["head", "style", "script", "title", "noscript"].contains(String(name)) {
                skipping = String(name)
            }
        }
        keep(html.endIndex)
        return out
    }

    /// &amp; &lt; &gt; &quot; &#39; &nbsp; &#8211; &#x2014; as characters.
    public static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        var out = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let entity = String(s[s.index(after: i)..<semi]).lowercased()
                var char: String?
                if let n = named[entity] { char = n }
                else if entity.hasPrefix("#x"), let v = UInt32(entity.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { char = String(u) }
                else if entity.hasPrefix("#"), let v = UInt32(entity.dropFirst()), let u = Unicode.Scalar(v) { char = String(u) }
                if let char { out += char; i = s.index(after: semi); continue }
            }
            out.append(s[i]); i = s.index(after: i)
        }
        return out
    }

    /// Back into HTML: only what would be read as markup is escaped.
    public static func encode(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The HTML with each run replaced by its new text (already plain; encoded here),
    /// keeping the run's own leading and trailing spaces.
    public static func replacing(_ html: String, _ runs: [Range<String.Index>], with texts: [String]) -> String {
        var out = "", last = html.startIndex
        for (r, text) in zip(runs, texts) {
            out += html[last..<r.lowerBound]
            let original = html[r]
            let lead = original.prefix { $0.isWhitespace }, trail = String(original.reversed().prefix { $0.isWhitespace }.reversed())
            out += lead + encode(text.trimmingCharacters(in: .whitespacesAndNewlines)) + trail
            last = r.upperBound
        }
        out += html[last...]
        return out
    }
}
