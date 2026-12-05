import Foundation

/// =?UTF-8?B?...?= and =?koi8-r?Q?...?= in headers (RFC 2047).
public enum EncodedWords {
    private static let word = try! NSRegularExpression(pattern: #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#)

    public static func decode(_ s: String) -> String {
        let ns = s as NSString
        let matches = word.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var out = ""
        var last = 0
        for m in matches {
            let gap = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            // Whitespace between two encoded words is dropped (RFC 2047 §6.2).
            if !(last > 0 && gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { out += gap }
            let charset = ns.substring(with: m.range(at: 1))
            let mode = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            let bytes = mode == "B" ? Data(base64Encoded: padded(text)) : QuotedPrintable.decode(text, header: true)
            out += bytes.flatMap { MIME.string($0, charset: charset) } ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    private static func padded(_ s: String) -> String {
        s + String(repeating: "=", count: (4 - s.count % 4) % 4)
    }
}

public enum QuotedPrintable {
    public static func decode(_ s: String, header: Bool = false) -> Data? {
        var out = Data()
        let bytes = Array(s.utf8)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3D /* = */ {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }            // soft break \n
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 2 < bytes.count, let v = UInt8(String(decoding: bytes[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                    out.append(v); i += 3; continue
                }
            }
            out.append(header && b == 0x5F ? 0x20 : b) // _ is a space in headers
            i += 1
        }
        return out
    }
}

/// Just enough MIME to show a message: the first text/plain part, or
/// text/html with the tags taken out, decoded from its transfer encoding
/// and charset. Attachments are listed by name.
public enum MIME {
    public struct Body: Equatable, Sendable {
        /// Plain text: the text/plain part, or the HTML with its tags taken out.
        /// Used for code detection and as the fallback view.
        public var text: String
        /// The text/html part as the sender wrote it, when there is one.
        public var html: String?
        public var attachments: [String]
        /// What the receiving provider found about the sender, when it said.
        public var auth: MailAuth.Result?
        /// The first text/calendar part (an invitation), as text.
        public var calendar: String?
        /// How to leave the mailing list it came from, when it says.
        public var unsubscribe: Unsubscribe?

        public init(text: String, html: String? = nil, attachments: [String], auth: MailAuth.Result? = nil, calendar: String? = nil,
                    unsubscribe: Unsubscribe? = nil) {
            self.calendar = calendar
            self.unsubscribe = unsubscribe
            self.text = text
            self.html = html
            self.attachments = attachments
            self.auth = auth
        }
    }

    public static func body(of raw: Data) -> Body {
        let part = Part(raw)
        var plain: String?
        var html: String?
        var attachments: [String] = []
        var calendar: String?
        part.walk { p in
            let isICS = p.contentType.lowercased() == "text/calendar" || p.contentType.lowercased() == "application/ics"
                || p.filename?.lowercased().hasSuffix(".ics") == true
            if isICS, calendar == nil { calendar = p.decodedText }
            if let name = p.filename { attachments.append(name); return }
            if isICS { return }
            let type = p.contentType.lowercased()
            if type == "text/plain", plain == nil { plain = p.decodedText }
            if type == "text/html", html == nil { html = p.decodedText }
        }
        let text = plain ?? html.map(stripHTML) ?? ""
        return Body(text: text.trimmingCharacters(in: .whitespacesAndNewlines), html: html, attachments: attachments,
                    auth: MailAuth.check(raw), calendar: calendar, unsubscribe: Unsubscribe.parse(raw))
    }

    /// The bytes of the attachment called `name`, decoded.
    public static func attachment(named name: String, in raw: Data) -> Data? {
        var found: Data?
        Part(raw).walk { p in
            if found == nil, p.filename == name { found = p.decoded }
        }
        return found
    }

    /// A name safe to write in a folder of its own: no path, no hidden file,
    /// nothing a file system refuses, never empty.
    public static func safeFileName(_ name: String) -> String {
        let last = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        var clean = String(last.unicodeScalars.filter { $0.value >= 0x20 && $0 != ":" }.map(Character.init))
        while clean.hasPrefix(".") { clean.removeFirst() }
        clean = String(clean.prefix(200)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "attachment" : clean
    }

    static func string(_ data: Data, charset: String) -> String? {
        let cf = CFStringConvertIANACharSetNameToEncoding(charset.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) as CFString)
        if cf != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let s = String(data: data, encoding: enc) { return s }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    static func stripHTML(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"(?is)<(script|style|head)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</tr>|</h\d>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        return s.replacingOccurrences(of: #"\n[ \t]*\n[\s]*"#, with: "\n\n", options: .regularExpression)
    }

    struct Part {
        var headers: [String: String] = [:]
        var body = Data()

        init(_ raw: Data) {
            let crlfcrlf = Data("\r\n\r\n".utf8), lflf = Data("\n\n".utf8)
            let split = raw.range(of: crlfcrlf) ?? raw.range(of: lflf)
            let head = split.map { raw[raw.startIndex..<$0.lowerBound] } ?? raw
            body = split.map { Data(raw[$0.upperBound...]) } ?? Data()
            // Unfold continuation lines, then split "Name: value".
            let text = String(decoding: head, as: UTF8.self).replacingOccurrences(of: #"\r?\n[ \t]+"#, with: " ", options: .regularExpression)
            for line in text.components(separatedBy: .newlines) {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }

        var contentType: String {
            (headers["content-type"] ?? "text/plain").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "text/plain"
        }

        func parameter(_ name: String, in header: String) -> String? {
            guard let value = headers[header] else { return nil }
            for piece in value.split(separator: ";").dropFirst() {
                let kv = piece.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if kv.count == 2, kv[0].lowercased() == name || kv[0].lowercased() == name + "*" {
                    let value = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    // RFC 2231: name*=UTF-8''Gr%C3%BC%C3%9Fe.jpg
                    if kv[0].hasSuffix("*"), let quotes = value.range(of: "''") {
                        return String(value[quotes.upperBound...]).removingPercentEncoding ?? value
                    }
                    return value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                }
            }
            return nil
        }

        var filename: String? {
            let disposition = headers["content-disposition"]?.lowercased() ?? ""
            let name = parameter("filename", in: "content-disposition") ?? parameter("name", in: "content-type")
            if disposition.hasPrefix("attachment") || (name != nil && !contentType.lowercased().hasPrefix("text/")) {
                return EncodedWords.decode(name ?? "attachment")
            }
            return nil
        }

        var decoded: Data {
            switch headers["content-transfer-encoding"]?.lowercased() {
            case "base64":
                let clean = String(decoding: body, as: UTF8.self).components(separatedBy: .whitespacesAndNewlines).joined()
                return Data(base64Encoded: clean + String(repeating: "=", count: (4 - clean.count % 4) % 4)) ?? Data()
            case "quoted-printable":
                return QuotedPrintable.decode(String(decoding: body, as: UTF8.self)) ?? body
            default:
                return body
            }
        }

        var decodedText: String {
            MIME.string(decoded, charset: parameter("charset", in: "content-type") ?? "utf-8") ?? ""
        }

        func walk(_ visit: (Part) -> Void) {
            guard contentType.lowercased().hasPrefix("multipart/"), let boundary = parameter("boundary", in: "content-type") else {
                visit(self); return
            }
            let delimiter = Data("--\(boundary)".utf8)
            var pieces: [Data] = []
            var rest = body[...]
            while let r = rest.range(of: delimiter) {
                pieces.append(Data(rest[rest.startIndex..<r.lowerBound]))
                rest = rest[r.upperBound...]
            }
            // pieces[0] is the preamble; the last after "--" is the epilogue.
            for piece in pieces.dropFirst() {
                var p = piece
                while let f = p.first, f == 0x0D || f == 0x0A { p = p.dropFirst() }
                if p.starts(with: Data("--".utf8)) { break }
                Part(Data(p)).walk(visit)
            }
            // A body cut short by a partial fetch has no closing delimiter.
            if !pieces.isEmpty, !rest.isEmpty, !rest.starts(with: Data("--".utf8)) {
                Part(Data(rest.drop(while: { $0 == 0x0D || $0 == 0x0A }))).walk(visit)
            }
        }
    }
}
