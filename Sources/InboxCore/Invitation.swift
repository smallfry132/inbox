import Foundation

/// An invitation sent by mail (iMIP, RFC 6047): the first VEVENT of a
/// text/calendar part, and the REPLY that answers it.
public struct Invitation: Equatable, Sendable {
    public enum Method: String, Sendable { case request = "REQUEST", cancel = "CANCEL", publish = "PUBLISH", reply = "REPLY", other }
    public enum Answer: String, Sendable, CaseIterable { case accepted = "ACCEPTED", tentative = "TENTATIVE", declined = "DECLINED" }

    public var method: Method
    public var uid: String
    public var sequence: Int
    public var title: String
    public var start: Date
    public var end: Date?
    public var allDay: Bool
    /// The zone the organizer keeps it in, when it named one.
    public var zone: TimeZone?
    public var location: String?
    public var notes: String?
    public var url: String?
    public var organizer: Address?
    /// Attendees by address, with how each answered.
    public var attendees: [(email: String, status: String)]
    public var repeats: Bool
    /// The event's own lines, kept to write the reply from.
    var dtstartLine: String
    var recurrenceID: String?

    public static func == (a: Invitation, b: Invitation) -> Bool {
        a.uid == b.uid && a.sequence == b.sequence && a.method == b.method && a.start == b.start
    }

    /// An event known from a calendar rather than a mail: enough to propose
    /// a new time for it. `uid` is the iCalendar UID the organizer's app gave it.
    public init(uid: String, sequence: Int = 0, title: String, start: Date, end: Date?, allDay: Bool,
                organizer: Address?, recurrenceID: Date? = nil) {
        method = .request
        self.uid = uid
        self.sequence = sequence
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        zone = nil
        location = nil
        notes = nil
        url = nil
        self.organizer = organizer
        attendees = []
        repeats = false
        dtstartLine = allDay ? "DTSTART;VALUE=DATE:\(Self.day(start))" : "DTSTART:\(Self.utc(start))"
        self.recurrenceID = recurrenceID.map { "RECURRENCE-ID:\(Self.utc($0))" }
    }

    /// nil when there's no VEVENT with a start.
    public init?(_ ics: String) {
        // Unfold (RFC 5545 §3.1): a line starting with a space or tab continues the one before.
        let text = ics.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: #"\n[ \t]"#, with: "", options: .regularExpression)
        var method = Method.other, props: [(name: String, params: [String: String], value: String, line: String)] = []
        var inEvent = false, depth = 0, done = false
        for line in text.split(separator: "\n").map(String.init) where !done {
            let upper = line.uppercased()
            if upper.hasPrefix("METHOD:") { method = Method(rawValue: String(upper.dropFirst(7)).trimmingCharacters(in: .whitespaces)) ?? .other }
            if upper == "BEGIN:VEVENT" { inEvent = true; continue }
            guard inEvent else { continue }
            if upper.hasPrefix("BEGIN:") { depth += 1; continue }      // VALARM inside the event
            if upper.hasPrefix("END:") { if depth == 0 { done = true } else { depth -= 1 }; continue }
            guard depth == 0, let p = Self.property(line) else { continue }
            props.append((p.name, p.params, p.value, line))
        }
        func first(_ n: String) -> (params: [String: String], value: String, line: String)? {
            props.first { $0.name == n }.map { ($0.params, $0.value, $0.line) }
        }
        guard let dtstart = first("DTSTART"), let start = Self.date(dtstart.value, params: dtstart.params) else { return nil }
        self.method = method
        uid = first("UID")?.value ?? ""
        sequence = Int(first("SEQUENCE")?.value ?? "") ?? 0
        title = first("SUMMARY").map { Self.unescape($0.value) } ?? ""
        self.start = start.date
        allDay = start.allDay
        zone = start.zone
        end = first("DTEND").flatMap { Self.date($0.value, params: $0.params)?.date }
            ?? first("DURATION").flatMap { Self.duration($0.value) }.map { start.date.addingTimeInterval($0) }
        location = first("LOCATION").map { Self.unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 }
        notes = first("DESCRIPTION").map { Self.unescape($0.value) }
        url = first("URL")?.value
        organizer = first("ORGANIZER").map { Address(name: Self.unquote($0.params["CN"] ?? ""), email: Self.mailto($0.value)) }
        attendees = props.filter { $0.name == "ATTENDEE" }.map { (Self.mailto($0.value).lowercased(), $0.params["PARTSTAT"] ?? "NEEDS-ACTION") }
        repeats = first("RRULE") != nil
        dtstartLine = dtstart.line
        recurrenceID = first("RECURRENCE-ID")?.line
    }

    /// Asked for an answer: a REQUEST you're not the organizer of.
    public func wantsAnswer(from me: String) -> Bool {
        method == .request && organizer.map { $0.email.lowercased() != me.lowercased() && !$0.email.isEmpty } == true
    }

    public func status(of me: String) -> Answer? {
        attendees.first { $0.email == me.lowercased() }.flatMap { Answer(rawValue: $0.status) }
    }

    /// The REPLY to send the organizer: the same event, only you, your answer.
    public func reply(from me: Address, answer: Answer, now: Date = Date()) -> String {
        let cn = me.name.isEmpty ? "" : ";CN=\"\(Self.clean(me.name).replacingOccurrences(of: "\"", with: "'"))\""
        var lines = ["BEGIN:VCALENDAR", "PRODID:-//Inbox//Inbox//EN", "VERSION:2.0", "METHOD:REPLY", "BEGIN:VEVENT",
                     "UID:\(Self.clean(uid))", "SEQUENCE:\(sequence)", "DTSTAMP:\(Self.utc(now))", dtstartLine]
        if let recurrenceID { lines.append(recurrenceID) }
        if let organizer { lines.append("ORGANIZER:mailto:\(Self.clean(organizer.email))") }
        lines.append("ATTENDEE;PARTSTAT=\(answer.rawValue)\(cn):mailto:\(Self.clean(me.email))")
        lines.append("SUMMARY:\(Self.escape(title))")
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.map(Self.fold).joined(separator: "\r\n") + "\r\n"
    }

    /// A COUNTER (RFC 5546 §3.2.7): you propose another time to the organizer.
    /// Outlook and Teams show it as "New time proposed" with Accept.
    public func counter(from me: Address, start newStart: Date, end newEnd: Date, comment: String = "", now: Date = Date()) -> String {
        let cn = me.name.isEmpty ? "" : ";CN=\"\(Self.clean(me.name).replacingOccurrences(of: "\"", with: "'"))\""
        var lines = ["BEGIN:VCALENDAR", "PRODID:-//Inbox//Inbox//EN", "VERSION:2.0", "METHOD:COUNTER", "BEGIN:VEVENT",
                     "UID:\(Self.clean(uid))", "SEQUENCE:\(sequence)", "DTSTAMP:\(Self.utc(now))"]
        if allDay {
            lines += ["DTSTART;VALUE=DATE:\(Self.day(newStart))", "DTEND;VALUE=DATE:\(Self.day(newEnd))"]
        } else {
            lines += ["DTSTART:\(Self.utc(newStart))", "DTEND:\(Self.utc(newEnd))"]
        }
        if let recurrenceID { lines.append(recurrenceID) }
        if let organizer { lines.append("ORGANIZER:mailto:\(Self.clean(organizer.email))") }
        lines.append("ATTENDEE;PARTSTAT=TENTATIVE\(cn):mailto:\(Self.clean(me.email))")
        lines.append("SUMMARY:\(Self.escape(title))")
        let note = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { lines.append("COMMENT:\(Self.escape(note))") }
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.map(Self.fold).joined(separator: "\r\n") + "\r\n"
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyyMMdd"
        return f.string(from: d)
    }

    // MARK: Reading

    static func property(_ line: String) -> (name: String, params: [String: String], value: String)? {
        // The value starts at the first colon outside quotes.
        var quoted = false, colon: String.Index?
        for i in line.indices {
            if line[i] == "\"" { quoted.toggle() } else if line[i] == ":", !quoted { colon = i; break }
        }
        guard let colon else { return nil }
        let head = line[..<colon].split(separator: ";").map(String.init)
        guard let name = head.first?.uppercased() else { return nil }
        var params: [String: String] = [:]
        for p in head.dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { params[kv[0].uppercased()] = kv[1] }
        }
        return (name, params, String(line[line.index(after: colon)...]))
    }

    /// "20261217T150000Z", "20261217T150000" with TZID, or "20261217" (VALUE=DATE).
    static func date(_ value: String, params: [String: String]) -> (date: Date, allDay: Bool, zone: TimeZone?)? {
        let v = value.trimmingCharacters(in: .whitespaces)
        let digits = v.filter(\.isNumber)
        guard digits.count >= 8, let y = Int(digits.prefix(4)), let mo = Int(digits.dropFirst(4).prefix(2)), let d = Int(digits.dropFirst(6).prefix(2)) else { return nil }
        var c = DateComponents(year: y, month: mo, day: d)
        let allDay = params["VALUE"]?.uppercased() == "DATE" || !v.contains("T")
        var zone: TimeZone?
        if allDay {
            c.timeZone = .current
        } else {
            guard digits.count >= 12 else { return nil }
            c.hour = Int(digits.dropFirst(8).prefix(2)); c.minute = Int(digits.dropFirst(10).prefix(2))
            c.second = Int(digits.dropFirst(12).prefix(2)) ?? 0
            if v.hasSuffix("Z") { c.timeZone = TimeZone(identifier: "UTC") }
            else if let id = params["TZID"].map(unquote) {
                zone = TimeZone(identifier: id) ?? windows[id] .flatMap { TimeZone(identifier: $0) }
                c.timeZone = zone ?? .current
            } else { c.timeZone = .current }   // floating time: the reader's own clock
        }
        return Calendar(identifier: .gregorian).date(from: c).map { ($0, allDay, zone) }
    }

    /// Outlook writes Windows zone names.
    static let windows: [String: String] = [
        "W. Europe Standard Time": "Europe/Berlin", "Central Europe Standard Time": "Europe/Budapest",
        "Romance Standard Time": "Europe/Paris", "GMT Standard Time": "Europe/London", "Russian Standard Time": "Europe/Moscow",
        "Eastern Standard Time": "America/New_York", "Central Standard Time": "America/Chicago",
        "Mountain Standard Time": "America/Denver", "Pacific Standard Time": "America/Los_Angeles",
        "Tokyo Standard Time": "Asia/Tokyo", "China Standard Time": "Asia/Shanghai", "India Standard Time": "Asia/Kolkata",
        "AUS Eastern Standard Time": "Australia/Sydney", "UTC": "UTC", "FLE Standard Time": "Europe/Kiev",
        "E. Europe Standard Time": "Europe/Chisinau", "Singapore Standard Time": "Asia/Singapore", "Korea Standard Time": "Asia/Seoul",
    ]

    /// "PT1H30M", "P1D".
    static func duration(_ v: String) -> TimeInterval? {
        var total = 0.0, number = "", inTime = false
        for ch in v.uppercased() {
            if ch.isNumber { number.append(ch); continue }
            let n = Double(number) ?? 0; number = ""
            switch ch {
            case "T": inTime = true
            case "W": total += n * 604_800
            case "D": total += n * 86_400
            case "H": total += n * 3600
            case "M" where inTime: total += n * 60
            case "S": total += n
            default: break
            }
        }
        return total > 0 ? total : nil
    }

    static func mailto(_ v: String) -> String {
        v.replacingOccurrences(of: "^mailto:", with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
    }
    static func unquote(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\\\", with: "\\")
    }

    // MARK: Writing

    /// No line breaks in a value: they would start a new property.
    static func clean(_ s: String) -> String { String(s.unicodeScalars.filter { $0 != "\r" && $0 != "\n" && $0 != "\0" }.map(Character.init)) }
    static func escape(_ s: String) -> String {
        clean(s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n"))
    }
    static func utc(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: d)
    }
    /// Lines of at most 75 bytes, continued with a space, never splitting a character.
    static func fold(_ line: String) -> String {
        var out = "", count = 0
        for ch in line {
            let n = String(ch).utf8.count
            if count + n > 75 { out += "\r\n "; count = 1 }
            out.append(ch); count += n
        }
        return out
    }
}
