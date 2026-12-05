import Foundation

/// The mbox format (mboxrd) Apple Mail, Thunderbird and most mail apps import:
/// each message after a "From " line, lines that start with ">*From " get
/// one more ">" so they can't be taken for the next message.
public enum Mbox {
    public static func entry(_ raw: Data, from sender: String, date: Date) -> Data {
        let who = sender.isEmpty || sender.contains(where: \.isWhitespace) ? "MAILER-DAEMON" : sender
        var out = Data("From \(who) \(stamp.string(from: date))\n".utf8)
        // Lines kept as bytes: a mail may not be UTF-8.
        var lines = raw.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        for var line in lines {
            if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
            if isFromLine(line) { out.append(UInt8(ascii: ">")) }
            out.append(contentsOf: line)
            out.append(UInt8(ascii: "\n"))
        }
        out.append(UInt8(ascii: "\n"))
        return out
    }

    /// ">>From " or "From ": any number of ">" then "From ".
    static func isFromLine(_ line: Data.SubSequence) -> Bool {
        let rest = line.drop { $0 == UInt8(ascii: ">") }
        return rest.starts(with: Data("From ".utf8))
    }

    /// asctime, in UTC: "Sat Dec  5 10:02:00 2026".
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f
    }()
}
