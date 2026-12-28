import Foundation

/// An invitation sent by mail (iMIP, RFC 6047): the series' VEVENT of a
/// text/calendar part (or its only one), the changed occurrences sent
/// along, and the REPLY that answers it.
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
    /// The call to join: Teams' and Google's own properties, then the URL, place, notes and HTML description.
    public var join: URL?
    public var organizer: Address?
    /// Attendees by address, with how each answered.
    public var attendees: [(email: String, status: String)]
    public var repeats: Bool
    /// The RRULE, when it's one a calendar can keep as written; nil for none, or one it can't.
    public var recurrence: Recurrence?
    /// The series' changed occurrences sent along: the other VEVENTs with this UID and a RECURRENCE-ID.
    public var exceptions: [Invitation] = []
    /// One occurrence of a series: which one (its RECURRENCE-ID, the time it had).
    public var occurrence: Date?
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
        join = nil
        self.organizer = organizer
        attendees = []
        repeats = false
        occurrence = recurrenceID
        dtstartLine = allDay ? "DTSTART;VALUE=DATE:\(Self.day(start))" : "DTSTART:\(Self.utc(start))"
        self.recurrenceID = recurrenceID.map { "RECURRENCE-ID:\(Self.utc($0))" }
    }

    /// nil when there's no VEVENT with a start.
    public init?(_ ics: String) {
        // Unfold (RFC 5545 §3.1): a line starting with a space or tab continues the one before.
        let text = ics.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: #"\n[ \t]"#, with: "", options: .regularExpression)
        var method = Method.other, events: [[Prop]] = [], event: [Prop]?, depth = 0
        // The sender's own VTIMEZONEs, for a TZID no table knows: their standard offset.
        var offsets: [String: TimeZone] = [:], zoneID: String?, standard = false
        for line in text.split(separator: "\n").map(String.init) {
            let upper = line.uppercased()
            if upper.hasPrefix("METHOD:") { method = Method(rawValue: String(upper.dropFirst(7)).trimmingCharacters(in: .whitespaces)) ?? .other }
            if upper == "BEGIN:VEVENT", event == nil { event = []; depth = 0; continue }
            guard event != nil else {
                if upper.hasPrefix("TZID:") { zoneID = String(line.dropFirst(5)); standard = false }
                if upper == "BEGIN:STANDARD" { standard = true }
                if upper == "BEGIN:DAYLIGHT" { standard = false }
                if upper.hasPrefix("TZOFFSETTO:"), let id = zoneID, standard || offsets[id] == nil, let z = Self.offset(String(line.dropFirst(11))) {
                    offsets[id] = z
                }
                continue
            }
            if upper.hasPrefix("BEGIN:") { depth += 1; continue }      // VALARM inside the event
            if upper.hasPrefix("END:") { if depth == 0 { events.append(event!); event = nil } else { depth -= 1 }; continue }
            guard depth == 0, let p = Self.property(line) else { continue }
            event!.append((p.name, p.params, p.value, line))
        }
        // The series, wherever it is: Outlook may send a changed occurrence before it.
        let master = events.firstIndex { !$0.contains { $0.name == "RECURRENCE-ID" } } ?? 0
        guard events.indices.contains(master), let me = Self(method: method, props: events[master], zones: offsets) else { return nil }
        self = me
        exceptions = events.indices.filter { $0 != master }.compactMap { Self(method: method, props: events[$0], zones: offsets) }
            .filter { $0.uid == uid && $0.occurrence != nil }
    }

    typealias Prop = (name: String, params: [String: String], value: String, line: String)

    private init?(method: Method, props: [Prop], zones offsets: [String: TimeZone]) {
        func first(_ n: String) -> (params: [String: String], value: String, line: String)? {
            props.first { $0.name == n }.map { ($0.params, $0.value, $0.line) }
        }
        guard let dtstart = first("DTSTART"), let start = Self.date(dtstart.value, params: dtstart.params, zones: offsets) else { return nil }
        self.method = method
        uid = first("UID")?.value ?? ""
        sequence = Int(first("SEQUENCE")?.value ?? "") ?? 0
        title = first("SUMMARY").map { Self.unescape($0.value) } ?? ""
        self.start = start.date
        allDay = start.allDay
        zone = start.zone
        end = first("DTEND").flatMap { Self.date($0.value, params: $0.params, zones: offsets)?.date }
            ?? first("DURATION").flatMap { Self.duration($0.value) }.map { start.date.addingTimeInterval($0) }
        location = first("LOCATION").map { Self.unescape($0.value) }.flatMap { $0.isEmpty ? nil : $0 }
        notes = first("DESCRIPTION").map { Self.unescape($0.value) }
        url = first("URL")?.value
        join = MeetingLink.find(in: first("X-MICROSOFT-SKYPETEAMSMEETINGURL")?.value, first("X-GOOGLE-CONFERENCE")?.value,
                                url, location, notes, first("X-ALT-DESC")?.value)
        organizer = first("ORGANIZER").map { Address(name: Self.unquote($0.params["CN"] ?? ""), email: Self.mailto($0.value)) }
        attendees = props.filter { $0.name == "ATTENDEE" }.map { (Self.mailto($0.value).lowercased(), $0.params["PARTSTAT"] ?? "NEEDS-ACTION") }
        let rule = first("RRULE")?.value
        repeats = rule != nil
        recurrence = rule.flatMap { Recurrence($0, start: start.date, zone: start.zone, zones: offsets) }
        dtstartLine = dtstart.line
        let rid = first("RECURRENCE-ID")
        recurrenceID = rid?.line
        occurrence = rid.flatMap { Self.date($0.value, params: $0.params, zones: offsets)?.date }
    }

    /// The end to put in a calendar: an all-day event's DTEND is the day after its last (RFC 5545), so one day back.
    public var lastDay: Date? {
        guard allDay, let end else { return end }
        return max(start, Calendar.current.date(byAdding: .day, value: -1, to: end) ?? end)
    }

    /// Where it is, unless the location is only the call link (Teams and Zoom put it there).
    public var place: String? { location.flatMap { MeetingLink.find(in: $0) == nil ? $0 : nil } }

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
    /// `zones`: the ICS's own VTIMEZONE offsets, the last resort for a TZID.
    static func date(_ value: String, params: [String: String], zones: [String: TimeZone] = [:]) -> (date: Date, allDay: Bool, zone: TimeZone?)? {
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
                zone = TimeZone(identifier: id) ?? windows[id].flatMap { TimeZone(identifier: $0) } ?? legacy(id) ?? zones[id]
                c.timeZone = zone ?? .current
            } else { c.timeZone = .current }   // floating time: the reader's own clock
        }
        return Calendar(identifier: .gregorian).date(from: c).map { ($0, allDay, zone) }
    }

    /// Outlook's older zone names: "(UTC+01:00) Amsterdam, Berlin, …".
    /// shortcut: a fixed offset, so no summer time; map the city names if that ever matters.
    static func legacy(_ id: String) -> TimeZone? {
        guard let r = id.range(of: #"^\((UTC|GMT)([+-]\d{2}:?\d{2})?\)"#, options: .regularExpression) else { return nil }
        let sign = String(id[r].dropFirst(4).dropLast())
        return sign.isEmpty ? TimeZone(identifier: "UTC") : offset(sign)
    }

    /// "+0530", "-08:00": a fixed zone.
    static func offset(_ v: String) -> TimeZone? {
        let d = v.filter(\.isNumber)
        guard d.count >= 4, let h = Int(d.prefix(2)), let m = Int(d.dropFirst(2).prefix(2)) else { return nil }
        return TimeZone(secondsFromGMT: (v.trimmingCharacters(in: .whitespaces).hasPrefix("-") ? -1 : 1) * (h * 3600 + m * 60))
    }

    /// Outlook writes Windows zone names: CLDR's windowsZones.xml, each name's main ("001") zone.
    static let windows: [String: String] = [
        "Dateline Standard Time": "Etc/GMT+12", "UTC-11": "Etc/GMT+11", "Aleutian Standard Time": "America/Adak",
        "Hawaiian Standard Time": "Pacific/Honolulu", "Marquesas Standard Time": "Pacific/Marquesas", "Alaskan Standard Time": "America/Anchorage",
        "UTC-09": "Etc/GMT+9", "Pacific Standard Time (Mexico)": "America/Tijuana", "UTC-08": "Etc/GMT+8",
        "Pacific Standard Time": "America/Los_Angeles", "US Mountain Standard Time": "America/Phoenix",
        "Mountain Standard Time (Mexico)": "America/Mazatlan", "Mountain Standard Time": "America/Denver", "Yukon Standard Time": "America/Whitehorse",
        "Central America Standard Time": "America/Guatemala", "Central Standard Time": "America/Chicago", "Easter Island Standard Time": "Pacific/Easter",
        "Central Standard Time (Mexico)": "America/Mexico_City", "Canada Central Standard Time": "America/Regina",
        "SA Pacific Standard Time": "America/Bogota", "Eastern Standard Time (Mexico)": "America/Cancun", "Eastern Standard Time": "America/New_York",
        "Haiti Standard Time": "America/Port-au-Prince", "Cuba Standard Time": "America/Havana", "US Eastern Standard Time": "America/Indiana/Indianapolis",
        "Turks And Caicos Standard Time": "America/Grand_Turk", "Paraguay Standard Time": "America/Asuncion", "Atlantic Standard Time": "America/Halifax",
        "Venezuela Standard Time": "America/Caracas", "Central Brazilian Standard Time": "America/Cuiaba", "SA Western Standard Time": "America/La_Paz",
        "Pacific SA Standard Time": "America/Santiago", "Newfoundland Standard Time": "America/St_Johns", "Tocantins Standard Time": "America/Araguaina",
        "E. South America Standard Time": "America/Sao_Paulo", "SA Eastern Standard Time": "America/Cayenne",
        "Argentina Standard Time": "America/Argentina/Buenos_Aires", "Greenland Standard Time": "America/Nuuk",
        "Montevideo Standard Time": "America/Montevideo", "Magallanes Standard Time": "America/Punta_Arenas",
        "Saint Pierre Standard Time": "America/Miquelon", "Bahia Standard Time": "America/Bahia", "UTC-02": "Etc/GMT+2",
        "Mid-Atlantic Standard Time": "Etc/GMT+2", "Azores Standard Time": "Atlantic/Azores", "Cape Verde Standard Time": "Atlantic/Cape_Verde",
        "UTC": "UTC", "Coordinated Universal Time": "UTC", "GMT Standard Time": "Europe/London", "Greenwich Standard Time": "Atlantic/Reykjavik",
        "Sao Tome Standard Time": "Africa/Sao_Tome", "Morocco Standard Time": "Africa/Casablanca",
        "W. Europe Standard Time": "Europe/Berlin", "Central Europe Standard Time": "Europe/Budapest", "Romance Standard Time": "Europe/Paris",
        "Central European Standard Time": "Europe/Warsaw", "W. Central Africa Standard Time": "Africa/Lagos",
        "Jordan Standard Time": "Asia/Amman", "GTB Standard Time": "Europe/Bucharest", "Middle East Standard Time": "Asia/Beirut",
        "Egypt Standard Time": "Africa/Cairo", "E. Europe Standard Time": "Europe/Chisinau", "Syria Standard Time": "Asia/Damascus",
        "West Bank Standard Time": "Asia/Hebron", "South Africa Standard Time": "Africa/Johannesburg", "FLE Standard Time": "Europe/Kiev",
        "Israel Standard Time": "Asia/Jerusalem", "South Sudan Standard Time": "Africa/Juba", "Kaliningrad Standard Time": "Europe/Kaliningrad",
        "Sudan Standard Time": "Africa/Khartoum", "Libya Standard Time": "Africa/Tripoli", "Namibia Standard Time": "Africa/Windhoek",
        "Arabic Standard Time": "Asia/Baghdad", "Turkey Standard Time": "Europe/Istanbul", "Arab Standard Time": "Asia/Riyadh",
        "Belarus Standard Time": "Europe/Minsk", "Russian Standard Time": "Europe/Moscow", "E. Africa Standard Time": "Africa/Nairobi",
        "Volgograd Standard Time": "Europe/Volgograd", "Iran Standard Time": "Asia/Tehran", "Arabian Standard Time": "Asia/Dubai",
        "Astrakhan Standard Time": "Europe/Astrakhan", "Azerbaijan Standard Time": "Asia/Baku", "Russia Time Zone 3": "Europe/Samara",
        "Mauritius Standard Time": "Indian/Mauritius", "Saratov Standard Time": "Europe/Saratov", "Georgian Standard Time": "Asia/Tbilisi",
        "Caucasus Standard Time": "Asia/Yerevan", "Afghanistan Standard Time": "Asia/Kabul", "West Asia Standard Time": "Asia/Tashkent",
        "Ekaterinburg Standard Time": "Asia/Yekaterinburg", "Pakistan Standard Time": "Asia/Karachi", "Qyzylorda Standard Time": "Asia/Qyzylorda",
        "India Standard Time": "Asia/Kolkata", "Sri Lanka Standard Time": "Asia/Colombo", "Nepal Standard Time": "Asia/Kathmandu",
        "Central Asia Standard Time": "Asia/Almaty", "Bangladesh Standard Time": "Asia/Dhaka", "Omsk Standard Time": "Asia/Omsk",
        "Myanmar Standard Time": "Asia/Yangon", "SE Asia Standard Time": "Asia/Bangkok", "Altai Standard Time": "Asia/Barnaul",
        "W. Mongolia Standard Time": "Asia/Hovd", "North Asia Standard Time": "Asia/Krasnoyarsk", "N. Central Asia Standard Time": "Asia/Novosibirsk",
        "Tomsk Standard Time": "Asia/Tomsk", "China Standard Time": "Asia/Shanghai", "North Asia East Standard Time": "Asia/Irkutsk",
        "Singapore Standard Time": "Asia/Singapore", "W. Australia Standard Time": "Australia/Perth", "Taipei Standard Time": "Asia/Taipei",
        "Ulaanbaatar Standard Time": "Asia/Ulaanbaatar", "Aus Central W. Standard Time": "Australia/Eucla", "Transbaikal Standard Time": "Asia/Chita",
        "Tokyo Standard Time": "Asia/Tokyo", "North Korea Standard Time": "Asia/Pyongyang", "Korea Standard Time": "Asia/Seoul",
        "Yakutsk Standard Time": "Asia/Yakutsk", "Cen. Australia Standard Time": "Australia/Adelaide", "AUS Central Standard Time": "Australia/Darwin",
        "E. Australia Standard Time": "Australia/Brisbane", "AUS Eastern Standard Time": "Australia/Sydney",
        "West Pacific Standard Time": "Pacific/Port_Moresby", "Tasmania Standard Time": "Australia/Hobart", "Vladivostok Standard Time": "Asia/Vladivostok",
        "Lord Howe Standard Time": "Australia/Lord_Howe", "Bougainville Standard Time": "Pacific/Bougainville", "Russia Time Zone 10": "Asia/Srednekolymsk",
        "Magadan Standard Time": "Asia/Magadan", "Norfolk Standard Time": "Pacific/Norfolk", "Sakhalin Standard Time": "Asia/Sakhalin",
        "Central Pacific Standard Time": "Pacific/Guadalcanal", "Russia Time Zone 11": "Asia/Kamchatka", "Kamchatka Standard Time": "Asia/Kamchatka",
        "New Zealand Standard Time": "Pacific/Auckland", "UTC+12": "Etc/GMT-12", "Fiji Standard Time": "Pacific/Fiji",
        "Chatham Islands Standard Time": "Pacific/Chatham", "UTC+13": "Etc/GMT-13", "Tonga Standard Time": "Pacific/Tongatapu",
        "Samoa Standard Time": "Pacific/Apia", "Line Islands Standard Time": "Pacific/Kiritimati",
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
