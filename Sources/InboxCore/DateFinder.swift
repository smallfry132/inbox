import Foundation

/// A date written in a mail, read on the Mac.
public struct FoundDate: Equatable, Sendable {
    /// As written: "Wednesday 17 December at 15:00 Tokyo time".
    public var text: String
    public var start: Date
    /// No time was written: an all-day event.
    public var allDay: Bool
    /// The zone written next to it, when there was one.
    public var zone: TimeZone?
    /// The end, when a range was written ("2:00 – 3:30 PM").
    public var end: Date?

    public init(text: String, start: Date, allDay: Bool, zone: TimeZone?, end: Date? = nil) {
        self.text = text; self.start = start; self.allDay = allDay; self.zone = zone; self.end = end
    }
}

/// Dates and times in text: NSDataDetector, plus the zone written next
/// to them ("CET", "UTC+9", "Tokyo time"), which wins over the Mac's own.
public enum DateFinder {
    /// Words right before a date that make it a reference, not something to put in a calendar:
    /// "as of Dec 6", "Stand: 5.12.", "issued on", "expires", "valid until", "seit".
    static let notAnEvent = #"(as of|as at|stand|dated|issued( on)?|since|seit|vom|expires?( on)?|expiry( date)?|valid (until|through|thru)|gültig (bis|ab)|effective( from)?|(last )?updated( on)?|posted( on)?|ordered( on)?|bestellt am|purchased( on)?|statement (date|for)|summary (as of|for)|sent|gesendet|by|bis)\s*[:,]?\s*$"#

    /// `bulk`: a newsletter or other mass mail (it has an unsubscribe header). Its dates without
    /// a time are nearly always offers and balances, so only dates with a time are kept there.
    /// Where the quoted history starts: "Am 14. Dezember 2026 um 10:20 UTC schrieb …", "On … wrote:",
    /// "-----Original Message-----", or Outlook's "From: … / Sent: …" block. Its dates are when older
    /// mails were written, not events.
    static let quoteStart = try! NSRegularExpression(pattern: [
        #"^[ \t]*(am|on|le|el|il|op)\b[^\n]{0,160}\b(schrieb|wrote|a écrit|escribió|ha scritto|schreef|написал[аи]?)\b"#,
        #"^[ \t]*-{2,}[ \t]*(original message|ursprüngliche nachricht|forwarded message|weitergeleitete nachricht)"#,
        #"^[ \t]*(from|von):[^\n]*\n[ \t]*(sent|gesendet|date|datum):"#,
    ].joined(separator: "|"), options: [.caseInsensitive, .anchorsMatchLines])

    /// `forwarded`: a Fwd/WG mail; the mail it passes on, below Outlook's first From/Sent block, counts too.
    public static func find(in text: String, now: Date = Date(), calendar: Calendar = .current, bulk: Bool = false,
                            forwarded: Bool = false) -> [FoundDate] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        // Only what's new in this mail: up to its quoted history, and no "> " lines.
        let all = text as NSString
        let cut = historyStart(in: text, forwarded: forwarded)
        let fresh = all.substring(to: cut).components(separatedBy: "\n").filter { !$0.hasPrefix(">") }.joined(separator: "\n")
        let text = fresh
        let ns = text as NSString
        let lines = text.components(separatedBy: "\n")
        var starts: [Int] = [], at = 0
        for l in lines { starts.append(at); at += (l as NSString).length + 1 }
        func line(_ r: NSRange) -> Int { starts.lastIndex { $0 <= r.location } ?? 0 }
        let matches = detector.matches(in: text, range: NSRange(location: 0, length: min(ns.length, 20_000))).filter { $0.date != nil }
        var out: [(line: Int, date: FoundDate)] = []
        for (i, match) in matches.enumerated() {
            guard var date = match.date else { continue }
            let written = ns.substring(with: match.range)
            date = dayFirst(written, date, calendar: calendar)
            // "until 31 December": a deadline (an offer ending), read as starting now. Not an event.
            if written.range(of: #"^(until|till|til|by|through|bis|до)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            let before = ns.substring(with: NSRange(location: max(0, match.range.location - 28),
                                                    length: min(28, match.range.location)))
            if before.range(of: notAnEvent, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            // The few words after the date may name its zone.
            let tail = ns.substring(with: NSRange(location: match.range.upperBound,
                                                  length: min(24, ns.length - match.range.upperBound)))
            let writtenZone = match.timeZone ?? Self.zone(in: written) ?? Self.zone(in: tail)
            // The detector reads a clock time in the zone it found, else in the Mac's.
            var clock = calendar
            clock.timeZone = match.timeZone ?? .current
            let row = line(match.range)
            if !hasDay(written) {
                // "10am PT / 1pm ET / 7pm CET on Monday 21 Dec": a time with only a zone takes the day written on its line.
                let others = Array(matches[(i + 1)...]) + matches[..<i].reversed()
                guard let zone = writtenZone, hasTime(written),
                      let other = others.first(where: { line($0.range) == row && hasDay(ns.substring(with: $0.range)) }),
                      let otherDate = other.date else { continue }
                var there = calendar
                there.timeZone = other.timeZone ?? .current
                let day = there.dateComponents([.year, .month, .day], from: otherDate)
                let time = clock.dateComponents([.hour, .minute], from: date)
                date = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: zone, year: day.year, month: day.month, day: day.day,
                                                                                  hour: time.hour, minute: time.minute)) ?? date
            } else if let zone = writtenZone, match.timeZone == nil, hasTime(written) {
                // The detector read the clock time as the Mac's; read it again in the written zone.
                var c = clock.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                c.timeZone = zone
                date = Calendar(identifier: .gregorian).date(from: c) ?? date
            }
            let allDay = !hasTime(written)
            if bulk, allDay { continue }
            let named = writtenZone != nil && Self.zone(in: written) == nil && match.timeZone == nil
            out.append((row, FoundDate(text: written + (named ? zoneWords(in: tail) : ""), start: date, allDay: allDay, zone: writtenZone,
                                       end: match.duration > 0 ? date.addingTimeInterval(match.duration) : nil)))
        }
        // German lines the detector doesn't read ("Termin am 18.12. um 14:30 Uhr"): QuickEntry's rules, line by line.
        for (row, l) in lines.enumerated() where !out.contains(where: { $0.line == row && !$0.date.allDay }) {
            guard let found = german(l, now: now, calendar: calendar) else { continue }
            out.removeAll { $0.line == row }
            out.insert((row, found), at: out.firstIndex { $0.line > row } ?? out.count)
        }
        // Only what's still ahead (from an hour ago), and each once: one meeting written in three zones is one date.
        var kept: [FoundDate] = []
        for (_, d) in out where d.start > now.addingTimeInterval(-3600) && !kept.contains(where: { $0.start == d.start }) {
            kept.append(d)
            if kept.count == 5 { break }
        }
        return kept
    }

    /// Where the quoted history starts. A forward isn't history: Gmail's "Forwarded message" line and the
    /// header below it, or in a Fwd/WG mail Outlook's first From/Sent block, have the forwarded mail after them.
    static func historyStart(in text: String, forwarded: Bool) -> Int {
        let ns = text as NSString
        var skip = forwarded ? 1 : 0
        for m in quoteStart.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let s = ns.substring(with: m.range).lowercased()
            if s.contains("forwarded") || s.contains("weitergeleitet") { skip = 1; continue }
            if skip > 0, s.range(of: #"^\s*(-|from:|von:)"#, options: .regularExpression) != nil { skip -= 1; continue }
            return m.range.location
        }
        return ns.length
    }

    /// "Fwd:", "WG:", "TR:": a forwarded mail.
    public static func forwarded(_ subject: String) -> Bool {
        subject.range(of: #"^\s*(fwd?|wg|tr):"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let germanCue = try! NSRegularExpression(
        pattern: #"\b(übermorgen|morgen|heute|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)\b|\b\d{1,2}\.\s*(\d{1,2}\.|januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)"#,
        options: .caseInsensitive)

    /// A German day and time on one line, read by QuickEntry's rules. Only with a day word and a time:
    /// QuickEntry reads loosely, and a line without both is rarely an appointment.
    static func german(_ line: String, now: Date, calendar: Calendar) -> FoundDate? {
        guard line.count < 300, hasTime(line),
              germanCue.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil else { return nil }
        // "Guten Morgen" greets; it isn't tomorrow.
        let q = QuickEntry.parse(line.replacingOccurrences(of: "guten morgen", with: " ", options: .caseInsensitive), now: now, calendar: calendar)
        guard let start = q.start, !q.allDay else { return nil }
        return FoundDate(text: line.trimmingCharacters(in: .whitespaces), start: start, allDay: false, zone: q.zone, end: q.end)
    }

    /// Something that names a day, not only a clock time ("10:00-14:00" is opening hours), and
    /// not "Hier": German "here", which the detector reads as French "yesterday".
    /// "01.02.2027" is the 1st of February wherever it's written with dots; the detector, on an
    /// English Mac, reads it the American way (2 January). The day and month put right, the time kept.
    static func dayFirst(_ written: String, _ date: Date, calendar: Calendar) -> Date {
        guard let m = written.range(of: #"\b(\d{1,2})\.(\d{1,2})\.(\d{2,4})?"#, options: .regularExpression) else { return date }
        let parts = written[m].split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2, (1...31).contains(parts[0]), (1...12).contains(parts[1]) else { return date }
        var c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        c.day = parts[0]; c.month = parts[1]
        if parts.count == 3 { c.year = parts[2] < 100 ? 2000 + parts[2] : parts[2] }
        return calendar.date(from: c) ?? date
    }

    static let germanMonths = ["januar": 1, "jänner": 1, "februar": 2, "märz": 3, "april": 4, "mai": 5, "juni": 6, "juli": 7,
                               "august": 8, "september": 9, "oktober": 10, "november": 11, "dezember": 12]
    static let germanDate = try! NSRegularExpression(
        pattern: #"\b(\d{1,2})\.\s*(januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)(\s+\d{4})?"#,
        options: .caseInsensitive)

    /// "30. Dezember 2026", which the detector doesn't read on an English Mac: (range, day at noon).
    static func germanDates(in s: NSString, now: Date, calendar: Calendar) -> [(NSRange, Date)] {
        germanDate.matches(in: s as String, range: NSRange(location: 0, length: s.length)).compactMap { m in
            guard let day = Int(s.substring(with: m.range(at: 1))),
                  let month = germanMonths[s.substring(with: m.range(at: 2)).lowercased()] else { return nil }
            var year = m.range(at: 3).location != NSNotFound ? Int(s.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)) : nil
            if year == nil {
                // No year: the next such day.
                let y = calendar.component(.year, from: now)
                let thisYear = calendar.date(from: DateComponents(year: y, month: month, day: day, hour: 12))
                year = (thisYear ?? now) < now ? y + 1 : y
            }
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return nil }
            return (m.range, date)
        }
    }

    static func hasDay(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t == "hier" { return false }
        // "10am PT": a zone is no day either.
        let words = t.replacingOccurrences(of: #"(\b|(?<=\d))(am|pm|uhr|h)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: zoneWord, with: "", options: .regularExpression)
        return words.rangeOfCharacter(from: .letters) != nil
            || t.range(of: #"\d{1,2}[./]\d{1,2}"#, options: .regularExpression) != nil
    }

    static func hasTime(_ s: String) -> Bool {
        // "at 10" and "um 10" are a time too: without this, "Thursday at 10" read as a day.
        // "14:30" and "14.30", but not "18.12." (a day and month).
        s.range(of: #"(?<![\d.])\d{1,2}(:\d{2}|\.\d{2}(?![.\d]))|\b\d{1,2}\s?(am|pm|a\.m\.|p\.m\.|h)\b|\b(at|um|ab|à)\s+\d{1,2}\b|\bUhr\b|\bnoon\b|\bmidnight\b"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let cities: [String: String] = [
        "tokyo": "Asia/Tokyo", "berlin": "Europe/Berlin", "london": "Europe/London", "paris": "Europe/Paris",
        "new york": "America/New_York", "san francisco": "America/Los_Angeles", "los angeles": "America/Los_Angeles",
        "moscow": "Europe/Moscow", "moskau": "Europe/Moscow", "москв": "Europe/Moscow", "sydney": "Australia/Sydney",
        "singapore": "Asia/Singapore", "hong kong": "Asia/Hong_Kong", "seoul": "Asia/Seoul", "dubai": "Asia/Dubai",
        "stockholm": "Europe/Stockholm", "vienna": "Europe/Vienna", "zurich": "Europe/Zurich", "chicago": "America/Chicago",
    ]

    private static let abbreviations: [String: String] = [
        "CET": "Europe/Berlin", "CEST": "Europe/Berlin", "MEZ": "Europe/Berlin", "MESZ": "Europe/Berlin",
        "GMT": "GMT", "UTC": "UTC", "BST": "Europe/London", "WET": "Europe/Lisbon", "EET": "Europe/Athens",
        "MSK": "Europe/Moscow", "JST": "Asia/Tokyo", "KST": "Asia/Seoul", "IST": "Asia/Kolkata", "SGT": "Asia/Singapore",
        "EST": "America/New_York", "EDT": "America/New_York", "CST": "America/Chicago", "CDT": "America/Chicago",
        "MST": "America/Denver", "MDT": "America/Denver", "PST": "America/Los_Angeles", "PDT": "America/Los_Angeles",
        "PT": "America/Los_Angeles", "ET": "America/New_York", "AEST": "Australia/Sydney", "AEDT": "Australia/Sydney",
    ]

    static let zoneWord = #"\b("# + abbreviations.keys.map { $0.lowercased() }.joined(separator: "|") + #")\b"#

    /// "UTC+9", "GMT-5", "CET", "Tokyo time", "по московскому времени".
    static func zone(in s: String) -> TimeZone? {
        if let r = s.range(of: #"\b(UTC|GMT)\s?([+\-−])\s?(\d{1,2})(?::?(\d{2}))?"#, options: .regularExpression) {
            let m = String(s[r]).replacingOccurrences(of: "−", with: "-")
            let sign = m.contains("-") ? -1 : 1
            let numbers = m.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if let h = numbers.first { return TimeZone(secondsFromGMT: sign * (h * 3600 + (numbers.dropFirst().first ?? 0) * 60)) }
        }
        for word in s.split(whereSeparator: { !$0.isLetter }) where word.count >= 2 && word == word.uppercased() {
            if let id = abbreviations[String(word)] { return TimeZone(identifier: id) }
        }
        let lower = s.lowercased()
        for (city, id) in cities where lower.contains(city) && (lower.contains("time") || lower.contains("zeit") || lower.contains("врем")) {
            return TimeZone(identifier: id)
        }
        return nil
    }

    /// The words naming a zone at the start of `tail`, to show with the date.
    private static func zoneWords(in tail: String) -> String {
        let words = tail.split(separator: " ", omittingEmptySubsequences: false).prefix(3).joined(separator: " ")
        return " " + words.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
    }
}
