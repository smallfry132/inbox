import Foundation

/// One value in an IMAP response: an atom (UID, 123, \Seen, BODY[]), a
/// string (quoted or a {n} literal, kept as bytes), NIL, or a parenthesised list.
public indirect enum IMAPNode: Equatable, Sendable {
    case atom(String)
    case string(Data)
    case nilValue
    case list([IMAPNode])

    public var text: String? {
        switch self {
        case .atom(let s): return s
        case .string(let d): return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
        default: return nil
        }
    }

    public var items: [IMAPNode] {
        if case .list(let l) = self { return l }
        return []
    }
}

/// Reads one untagged or tagged response, literals already inlined, into nodes.
/// `* 3 FETCH (UID 9 BODY[] {5}\r\nhello)` → [*, 3, FETCH, (UID 9 BODY[] "hello")]
public struct IMAPParser {
    private let bytes: [UInt8]
    private var i = 0

    public init(_ data: Data) { bytes = Array(data) }

    public static func parse(_ data: Data) throws -> [IMAPNode] {
        var p = IMAPParser(data)
        return try p.parseSequence(until: nil)
    }

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private mutating func parseSequence(until close: UInt8?) throws -> [IMAPNode] {
        var out: [IMAPNode] = []
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x20 || b == 0x0D || b == 0x0A { i += 1; continue }
            if let close, b == close { i += 1; return out }
            if b == 0x29 /* ) */ { throw Failure(description: "unexpected ) at \(i)") }
            out.append(try parseValue())
        }
        if close != nil { throw Failure(description: "unclosed list") }
        return out
    }

    private mutating func parseValue() throws -> IMAPNode {
        let b = bytes[i]
        switch b {
        case 0x28: // (
            i += 1
            return .list(try parseSequence(until: 0x29))
        case 0x22: // "
            i += 1
            var out = [UInt8]()
            while i < bytes.count, bytes[i] != 0x22 {
                if bytes[i] == 0x5C, i + 1 < bytes.count { i += 1 } // backslash escape
                out.append(bytes[i]); i += 1
            }
            guard i < bytes.count else { throw Failure(description: "unclosed quoted string") }
            i += 1
            return .string(Data(out))
        case 0x7B: // {n}\r\n then n bytes
            guard let end = bytes[i...].firstIndex(of: 0x7D),
                  let n = Int(String(decoding: bytes[(i + 1)..<end], as: UTF8.self).replacingOccurrences(of: "+", with: "")), n >= 0
            else { throw Failure(description: "bad literal at \(i)") }
            var start = end + 1
            if start < bytes.count, bytes[start] == 0x0D { start += 1 }
            if start < bytes.count, bytes[start] == 0x0A { start += 1 }
            guard start + n <= bytes.count else { throw Failure(description: "short literal") }
            i = start + n
            return .string(Data(bytes[start..<(start + n)]))
        default:
            // An atom runs to a space or a bracket that closes a list; brackets
            // inside it (BODY[HEADER.FIELDS (FROM)]) are kept whole.
            var out = [UInt8]()
            var depth = 0
            while i < bytes.count {
                let c = bytes[i]
                if c == 0x5B { depth += 1 }
                if c == 0x5D { depth -= 1 }
                if depth <= 0, c == 0x20 || c == 0x29 || c == 0x28 || c == 0x0D || c == 0x0A { break }
                out.append(c); i += 1
            }
            let s = String(decoding: out, as: UTF8.self)
            return s.uppercased() == "NIL" ? .nilValue : .atom(s)
        }
    }
}
