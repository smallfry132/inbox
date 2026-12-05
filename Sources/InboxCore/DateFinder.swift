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

    public init(text: String, start: Date, allDay: Bool, zone: TimeZone?) {
        self.text = text; self.start = start; self.allDay = allDay; self.zone = zone
    }
}

/// Dates and times in text: NSDataDetector, plus the zone written next
/// to them ("CET", "UTC+9", "Tokyo time"), which wins over the Mac's own.
public enum DateFinder {
    /// Words right before a date that make it a reference, not something to put in a calendar:
    /// "as of Dec 6", "Stand: 5.12.", "issued on", "expires", "valid until", "seit".
    static let notAnEvent = #"(as of|as at|stand|dated|issued( on)?|since|seit|vom|expires?( on)?|expiry( date)?|valid (until|through|thru)|gültig (bis|ab)|effective( from)?|(last )?updated( on)?|posted( on)?|ordered( on)?|bestellt am|purchased( on)?|statement (date|for)|summary (as of|for))\s*[:,]?\s*$"#

    /// `bulk`: a newsletter or other mass mail (it has an unsubscribe header). Its dates without
    /// a time are nearly always offers and balances, so only dates with a time are kept there.
    public static func find(in text: String, now: Date = Date(), calendar: Calendar = .current, bulk: Bool = false) -> [FoundDate] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let ns = text as NSString
        var out: [FoundDate] = []
        for match in detector.matches(in: text, range: NSRange(location: 0, length: min(ns.length, 20_000))) {
            guard var date = match.date else { continue }
            let written = ns.substring(with: match.range)
            // "until 31 December": a deadline (an offer ending), read as starting now. Not an event.
            if written.range(of: #"^(until|till|til|by|through|bis|до)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            let before = ns.substring(with: NSRange(location: max(0, match.range.location - 28),
                                                    length: min(28, match.range.location)))
            if before.range(of: notAnEvent, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            guard hasDay(written) else { continue }
            let allDay = !hasTime(written)
            if bulk, allDay { continue }
            // The few words after the date may name its zone.
            let tail = ns.substring(with: NSRange(location: match.range.upperBound,
                                                  length: min(24, ns.length - match.range.upperBound)))
            let writtenZone = match.timeZone ?? Self.zone(in: written) ?? Self.zone(in: tail)
            if let zone = writtenZone, match.timeZone == nil, !allDay {
                // The detector read the clock time as the Mac's; read it again in the written zone.
                var local = calendar
                local.timeZone = .current
                var c = local.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                c.timeZone = zone
                date = Calendar(identifier: .gregorian).date(from: c) ?? date
            }
            // Only what's still ahead (from an hour ago), and each once.
            guard date > now.addingTimeInterval(-3600), !out.contains(where: { $0.start == date }) else { continue }
            let named = writtenZone != nil && Self.zone(in: written) == nil && match.timeZone == nil
            out.append(FoundDate(text: written + (named ? zoneWords(in: tail) : ""), start: date, allDay: allDay, zone: writtenZone))
            if out.count == 5 { break }
        }
        return out
    }

    /// Something that names a day, not only a clock time ("10:00-14:00" is opening hours), and
    /// not "Hier": German "here", which the detector reads as French "yesterday".
    static func hasDay(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t == "hier" { return false }
        let words = t.replacingOccurrences(of: #"\b(am|pm|uhr|h)\b"#, with: "", options: .regularExpression)
        return words.rangeOfCharacter(from: .letters) != nil
            || t.range(of: #"\d{1,2}[./]\d{1,2}"#, options: .regularExpression) != nil
    }

    static func hasTime(_ s: String) -> Bool {
        // "at 10" and "um 10" are a time too: without this, "Thursday at 10" read as a day.
        s.range(of: #"\d{1,2}[:.]\d{2}|\b\d{1,2}\s?(am|pm|a\.m\.|p\.m\.|h)\b|\b(at|um|ab|à)\s+\d{1,2}\b|\bUhr\b|\bnoon\b|\bmidnight\b"#,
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

    /// "UTC+9", "GMT-5", "CET", "Tokyo time", "по московскому времени".
    static func zone(in s: String) -> TimeZone? {
        if let r = s.range(of: #"\b(UTC|GMT)\s?([+-−])\s?(\d{1,2})(?::?(\d{2}))?"#, options: .regularExpression) {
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
