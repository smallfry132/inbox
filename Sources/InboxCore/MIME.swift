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
        decode(bytes: Array(s.utf8), header: header)
    }

    /// On the bytes as they came: a body that carries raw 8-bit bytes (against the rules, but common)
    /// keeps them as they are, instead of their turning into U+FFFD on the way through a String.
    public static func decode(bytes: [UInt8], header: Bool = false) -> Data? {
        var out = Data()
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3D /* = */ {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }            // soft break \n
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 2 < bytes.count, let hi = hex(bytes[i + 1]), let lo = hex(bytes[i + 2]) {
                    out.append(hi << 4 | lo); i += 3; continue
                }
            }
            out.append(header && b == 0x5F ? 0x20 : b) // _ is a space in headers
            i += 1
        }
        return out
    }

    private static func hex(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: b - 0x30
        case 0x41...0x46: b - 0x41 + 10
        case 0x61...0x66: b - 0x61 + 10
        default: nil
        }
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
        /// The same files with what the list of all attachments needs: how big each is, and whether the
        /// mail's own layout places it (a logo, an icon). nil for a body kept before this was read.
        public var files: [File]?
        /// What the receiving provider found about the sender, when it said.
        public var auth: MailAuth.Result?
        /// The first text/calendar part (an invitation), as text.
        public var calendar: String?
        /// How to leave the mailing list it came from, when it says.
        public var unsubscribe: Unsubscribe?
        /// Signed or encrypted with S/MIME, and what the Mac found.
        public var smime: SMIME?

        public init(text: String, html: String? = nil, attachments: [String], auth: MailAuth.Result? = nil, calendar: String? = nil,
                    unsubscribe: Unsubscribe? = nil, smime: SMIME? = nil) {
            self.smime = smime
            self.calendar = calendar
            self.unsubscribe = unsubscribe
            self.text = text
            self.html = html
            self.attachments = attachments
            self.auth = auth
        }
    }

    /// One attached file: `inline` when it's a picture the mail's HTML shows by its Content-ID, or one the
    /// sender marked as part of the text.
    public struct File: Codable, Equatable, Sendable {
        public var name: String
        public var bytes: Int
        public var inline: Bool
        public init(name: String, bytes: Int, inline: Bool) { self.name = name; self.bytes = bytes; self.inline = inline }
    }

    public static func body(of raw: Data) -> Body {
        let part = Part(raw)
        var plain: String?
        var html: String?
        var attachments: [String] = []
        var found: [(name: String, bytes: Int, cid: String?, marked: Bool, picture: Bool)] = []
        var calendar: String?
        part.walk { p in
            let isICS = p.contentType.lowercased() == "text/calendar" || p.contentType.lowercased() == "application/ics"
                || p.filename?.lowercased().hasSuffix(".ics") == true
            if isICS, calendar == nil { calendar = p.decodedText }
            if let name = p.filename {
                if !SMIME.isSignatureFile(name) {
                    attachments.append(name)
                    // Base64 carries three bytes in four characters; near enough without decoding the file.
                    let base64 = p.headers["content-transfer-encoding"]?.lowercased() == "base64"
                    let cid = p.headers["content-id"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t"))
                    found.append((name, base64 ? p.body.count * 3 / 4 : p.body.count, cid.flatMap { $0.isEmpty ? nil : $0 },
                                  p.headers["content-disposition"]?.lowercased().hasPrefix("inline") == true,
                                  p.contentType.lowercased().hasPrefix("image/")))
                }
                return
            }
            if isICS { return }
            let type = p.contentType.lowercased()
            if type == "text/plain", plain == nil { plain = p.decodedText }
            if type == "text/html", html == nil { html = p.decodedText }
        }
        let text = plain ?? html.map(stripHTML) ?? ""
        var body = Body(text: text.trimmingCharacters(in: .whitespacesAndNewlines), html: html, attachments: attachments,
                        auth: MailAuth.check(raw), calendar: calendar, unsubscribe: Unsubscribe.parse(raw),
                        smime: SMIME.kind(of: raw).map { SMIME(kind: $0) })
        // A picture counts as the layout's own when the HTML shows it (cid:…), or, with HTML that shows
        // pictures of its own at all, when the sender marked it as part of the text. A photo sent along
        // in the same mail has neither.
        let shown = html?.lowercased() ?? ""
        body.files = found.map { f in
            let placed = f.cid.map { shown.contains("cid:" + $0.lowercased()) } ?? false
            return File(name: f.name, bytes: f.bytes, inline: f.picture && (placed || (f.marked && f.cid != nil && shown.contains("cid:"))))
        }
        return body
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

    /// Text in its charset, without the two ways it turns into "Ã¤" soup: UTF-8 labelled Latin-1 (it's read
    /// as UTF-8 when it is valid UTF-8 with non-ASCII in it), and UTF-8 cut short by a partial fetch or
    /// with a stray bad byte (read as UTF-8 anyway, the bad bytes alone as U+FFFD, not all of it as Latin-1).
    static func string(_ data: Data, charset: String) -> String? {
        let name = charset.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).lowercased()
        let utf8Label = name.isEmpty || name == "utf-8" || name == "utf8"
        let western = ["us-ascii", "ascii", "iso-8859-1", "latin1", "iso-8859-15", "windows-1252", "cp1252"].contains(name)
        if utf8Label || western, let s = strictUTF8(data), !western || s.unicodeScalars.contains(where: { !$0.isASCII }) {
            return s
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if !utf8Label, cf != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let s = String(data: data, encoding: enc) { return s }
        }
        if utf8Label, let s = mostlyUTF8(data) { return s }
        return strictUTF8(data) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Valid UTF-8, allowing one character cut off at the very end.
    static func strictUTF8(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        for cut in 1...3 where data.count > cut {
            if let s = String(data: data.prefix(data.count - cut), encoding: .utf8) { return s }
        }
        return nil
    }

    /// UTF-8 with a few bad bytes (at most one in 200 characters): those alone become U+FFFD.
    static func mostlyUTF8(_ data: Data) -> String? {
        let s = String(decoding: data, as: UTF8.self)
        let bad = s.unicodeScalars.lazy.filter { $0 == "\u{FFFD}" }.count
        return bad * 200 <= max(1, s.count) ? s : nil
    }

    static func stripHTML(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"(?is)<(script|style|head)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        // Table cells and list items apart: "<td>Your code</td><td>738201</td>" isn't "code738201".
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</tr>|</h\d>|</td>|</th>|</li>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        // Every entity (&#58; too), no-break spaces as spaces, zero-width spaces gone.
        s = HTMLText.decode(s).replacingOccurrences(of: "\u{00A0}", with: " ")
        s.unicodeScalars.removeAll { ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}"].contains($0) }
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
            // UTF-8, or raw Latin-1 from an old mailer (not every header is encoded as it should be).
            let text = (MIME.string(Data(head), charset: "") ?? "").replacingOccurrences(of: #"\r?\n[ \t]+"#, with: " ", options: .regularExpression)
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
                return QuotedPrintable.decode(bytes: Array(body)) ?? body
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
