import Foundation

/// An event typed as a sentence: "Mittagessen mit Anna Fr 13 Uhr im Café",
/// "Standup tomorrow 9-9:15am", "Konzert 5. Januar 20 Uhr for 2 hours".
public struct QuickEvent: Equatable, Sendable {
    /// What's left once the day, time and place are taken out.
    public var title: String
    /// nil: no day or time in the text.
    public var start: Date?
    public var end: Date?
    public var allDay: Bool
    public var location: String?
    /// The zone written with the time ("3pm EST"); start and end are already in it.
    public var zone: TimeZone? = nil

    /// Something besides the title was understood.
    public var understood: Bool { start != nil || location != nil }
}

/// Reads a typed event in German or English, on this device, by rules: no model, nothing sent anywhere.
/// What it doesn't know, Foundation's date detector gets a try at.
public enum QuickEntry {
    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> QuickEvent {
        var s = " " + text.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        let today = calendar.startOfDay(for: now)
        var day: Date?
        var time: (h: Int, m: Int)?
        var endTime: (h: Int, m: Int)?
        var minutes: Int?

        // Take the first match of `pattern` out of `s` (it becomes a space) and hand back its groups.
        func take(_ pattern: String, caseSensitive: Bool = false) -> [String?]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]) else { return nil }
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            let groups: [String?] = (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i))
            }
            s = ns.replacingCharacters(in: m.range, with: " ")
            return groups
        }
        let lead = #"(?:\s|^)(?:am\s+|on\s+|the\s+)?"#

        // ── The day.
        if take(lead + #"(übermorgen|day after tomorrow)(?=\s|[,.]|$)"#) != nil {
            day = calendar.date(byAdding: .day, value: 2, to: today)
        } else if take(lead + #"(morgen|tomorrow)(?=\s|[,.]|$)"#) != nil {
            day = calendar.date(byAdding: .day, value: 1, to: today)
        } else if take(lead + #"(heute|today|tonight|heute abend)(?=\s|[,.]|$)"#) != nil {
            day = today
        } else if let g = take(#"(?:\s|^)in\s+(\d+)\s+(tag(?:en)?|days?|woche(?:n)?|weeks?)(?=\s|[,.]|$)"#), let n = Int(g[1] ?? "") {
            day = calendar.date(byAdding: .day, value: g[2]!.lowercased().hasPrefix("w") ? n * 7 : n, to: today)
        } else if let g = take(lead + #"(\d{1,2})\.(\d{1,2})\.(\d{2,4})?(?=\s|[,]|$)"#), let d = Int(g[1] ?? ""), let m = Int(g[2] ?? "") {
            day = dated(d, m, g[3].flatMap { Int($0) }, today: today, calendar: calendar)
        } else if let g = take(lead + #"(\d{1,2})\.?\s+(januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember|january|february|march|may|june|july|october|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|okt|nov|dec|dez)\.?(?:\s+(\d{4}))?(?=\s|[,]|$)"#),
                  let d = Int(g[1] ?? ""), let m = month(g[2] ?? "") {
            day = dated(d, m, g[3].flatMap { Int($0) }, today: today, calendar: calendar)
        } else if let g = take(lead + #"(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec)\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?(?=\s|[,]|$)"#),
                  let m = month(g[1] ?? ""), let d = Int(g[2] ?? "") {
            day = dated(d, m, g[3].flatMap { Int($0) }, today: today, calendar: calendar)
        } else if let g = take(lead + #"(nächste[nmr]?|kommende[nmr]?|next|this|diese[nmr]?)?\s*(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\.?(?=\s|[,.]|$)"#),
                  let w = weekday(g[2] ?? "") {
            day = upcoming(w, next: g[1] != nil && !["this", "diese", "dieser", "diesen", "diesem"].contains(g[1]!.lowercased()), today: today, calendar: calendar)
        } else if let g = take(lead + #"(mo|di|mi|do|fr|sa|so)\.?(?=\s*(?:\d|um\b|ab\b))"#), let w = weekday(g[1] ?? "") {
            // Two-letter German days only next to a time: "so" and "do" are words too.
            day = upcoming(w, next: false, today: today, calendar: calendar)
        }

        // ── The time: a range first ("13-14 Uhr", "20 Uhr bis 23 Uhr", "9-9:15am", "von 10 bis 11:30"), then one time.
        let t = #"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|uhr|h)?"#
        if let g = take(#"(?:\s|^)(?:von\s+|from\s+|um\s+|at\s+)?"# + t + #"\s*(?:-|–|—|bis|to|until)\s*"# + t + #"\s*(uhr|h)?(?=\s|[,.]|$)"#),
           let h1 = Int(g[1] ?? ""), let h2 = Int(g[4] ?? ""),
           g[2] != nil || g[3] != nil || g[5] != nil || g[6] != nil || g[7] != nil || g[0]!.lowercased().contains(where: { "vfua".contains($0) }) {
            let pm2 = g[6]?.lowercased() == "pm", pm1 = g[3].map { $0.lowercased() == "pm" } ?? pm2
            time = clock(h1, Int(g[2] ?? "") ?? 0, pm: pm1, am: g[3]?.lowercased() == "am")
            endTime = clock(h2, Int(g[5] ?? "") ?? 0, pm: pm2, am: g[6]?.lowercased() == "am")
        } else if let g = take(#"(?:\s|^)(?:um\s+|at\s+|@\s*|ab\s+)?(\d{1,2})[:.](\d{2})\s*(am|pm|uhr|h)?(?=\s|[,]|$)"#), let h = Int(g[1] ?? "") {
            time = clock(h, Int(g[2] ?? "") ?? 0, pm: g[3]?.lowercased() == "pm", am: g[3]?.lowercased() == "am")
        } else if let g = take(#"(?:\s|^)(?:um\s+|at\s+|ab\s+)?(\d{1,2})\s*(am|pm|uhr|h)(?=\s|[,.]|$)"#), let h = Int(g[1] ?? "") {
            time = clock(h, 0, pm: g[2]?.lowercased() == "pm", am: g[2]?.lowercased() == "am")
        } else if let g = take(#"(?:\s|^)(?:um|at)\s+(\d{1,2})(?=\s|[,.]|$)"#), let h = Int(g[1] ?? "") {
            time = clock(h, 0, pm: false, am: false)
        } else if take(#"(?:\s|^)(?:mittags|zu mittag|at noon|noon)(?=\s|[,.]|$)"#) != nil {
            time = (12, 0)
        }
        if let t0 = time, t0.h > 23 || t0.m > 59 { time = nil; endTime = nil }

        // ── The zone written with the time: "3pm EST", "14 Uhr MEZ", "(UTC+9)".
        var zone: TimeZone?
        if time != nil, let re = try? NSRegularExpression(pattern: #"(?:\s|^)\(?((?:UTC|GMT)\s?[+\-−]\s?\d{1,2}(?::?\d{2})?|\p{Lu}{2,4})\)?(?=\s|[,.]|$)"#) {
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                guard let z = DateFinder.zone(in: ns.substring(with: m.range(at: 1))) else { continue }
                zone = z
                s = ns.replacingCharacters(in: m.range, with: " ")
                break
            }
        }
        var zoned = calendar
        if let zone { zoned.timeZone = zone }
        // The day as counted here, the clock as written in its zone.
        func at(_ t: (h: Int, m: Int), _ base: Date) -> Date? {
            let d = calendar.dateComponents([.year, .month, .day], from: base)
            return zoned.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: t.h, minute: t.m))
        }

        // ── How long: "für 2 Stunden", "for 30 min", "1,5h".
        if let g = take(#"(?:\s|^)(?:für|for)?\s*(\d+(?:[.,]\d+)?)\s*(h|std\.?|stunden?|hours?|hrs?|min\.?|minuten?|minutes?|mins?)(?=\s|[,.]|$)"#),
           let n = Double((g[1] ?? "").replacingOccurrences(of: ",", with: ".")) {
            minutes = Int((g[2]!.lowercased().hasPrefix("m") ? n : n * 60).rounded())
        }

        // ── The place: "@ Café", "im Café Bloom", "at Blue Bottle", "bei Mara".
        var location: String?
        if let g = take(#"(?:\s|^)@\s*([^\s].*?)\s*$"#) {
            location = g[1]
        } else if let g = take(#"(?:\s|^)(?:im|in der|in|beim|bei|at the|at)\s+(\p{Lu}[^,]*?)\s*$"#, caseSensitive: true) {
            location = g[1]
        }
        location = location?.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).nilIfEmpty

        // Nothing read by rule: let the system's detector try ("the 3rd of March at 5").
        if day == nil, time == nil, let found = detected(s) {
            s = found.rest
            var out = QuickEvent(title: clean(s), start: found.start, end: nil, allDay: found.allDay, location: location)
            if !found.allDay { out.end = found.start.addingTimeInterval(found.duration ?? Double(minutes ?? 60) * 60) }
            else { out.end = found.start }
            return out
        }

        var out = QuickEvent(title: clean(s), start: nil, end: nil, allDay: false, location: location, zone: zone)
        guard day != nil || time != nil else { return out }
        if let time {
            // A time without a day: today, or tomorrow once it's past. A range still running ("19 bis 23 Uhr"
            // typed at 20:00) stays today.
            var base = day ?? today
            var start = at(time, base)!
            let running = endTime.flatMap { at($0, base) }.map { $0 > now || $0 <= start } ?? false
            if day == nil, start < now, !running { base = calendar.date(byAdding: .day, value: 1, to: base)!; start = at(time, base)! }
            out.start = start
            if let endTime, var end = at(endTime, base) {
                if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end)! } // "22-1 Uhr"
                out.end = end
            } else {
                out.end = start.addingTimeInterval(Double(minutes ?? 60) * 60)
            }
        } else {
            out.start = day; out.end = day; out.allDay = true
        }
        return out
    }

    /// "1pm", "12am", "9" as written; 24-hour unless am/pm says otherwise.
    private static func clock(_ h: Int, _ m: Int, pm: Bool, am: Bool) -> (h: Int, m: Int) {
        if pm, h < 12 { return (h + 12, m) }
        if am, h == 12 { return (0, m) }
        return (h, m)
    }

    private static func dated(_ d: Int, _ m: Int, _ y: Int?, today: Date, calendar: Calendar) -> Date? {
        guard (1...31).contains(d), (1...12).contains(m) else { return nil }
        if let y { return calendar.date(from: DateComponents(year: y < 100 ? 2000 + y : y, month: m, day: d)) }
        let year = calendar.component(.year, from: today)
        guard let this = calendar.date(from: DateComponents(year: year, month: m, day: d)) else { return nil }
        return this < today ? calendar.date(from: DateComponents(year: year + 1, month: m, day: d)) : this
    }

    /// The coming such day: today counts, unless "next" was said on that very day.
    private static func upcoming(_ weekday: Int, next: Bool, today: Date, calendar: Calendar) -> Date? {
        var ahead = (weekday - calendar.component(.weekday, from: today) + 7) % 7
        if ahead == 0, next { ahead = 7 }
        return calendar.date(byAdding: .day, value: ahead, to: today)
    }

    /// Sunday = 1, like Calendar.
    private static func weekday(_ w: String) -> Int? {
        let w = w.lowercased()
        let table: [(Int, [String])] = [(1, ["so", "sonntag", "sun", "sunday"]), (2, ["mo", "montag", "mon", "monday"]),
            (3, ["di", "dienstag", "tue", "tues", "tuesday"]), (4, ["mi", "mittwoch", "wed", "wednesday"]),
            (5, ["do", "donnerstag", "thu", "thur", "thurs", "thursday"]), (6, ["fr", "freitag", "fri", "friday"]),
            (7, ["sa", "samstag", "sat", "saturday"])]
        return table.first { $0.1.contains(w) }?.0
    }

    private static func month(_ m: String) -> Int? {
        let m = m.lowercased()
        let names = [["jan", "januar", "jänner", "january"], ["feb", "februar", "february"], ["mar", "märz", "march"], ["apr", "april"],
                     ["mai", "may"], ["jun", "juni", "june"], ["jul", "juli", "july"], ["aug", "august"], ["sep", "sept", "september"],
                     ["oct", "okt", "oktober", "october"], ["nov", "november"], ["dec", "dez", "dezember", "december"]]
        return names.firstIndex { $0.contains(m) }.map { $0 + 1 }
    }

    private static func detected(_ s: String) -> (start: Date, allDay: Bool, duration: Double?, rest: String)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let ns = s as NSString
        guard let m = detector.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), let date = m.date else { return nil }
        let written = ns.substring(with: m.range)
        guard DateFinder.hasDay(written) || DateFinder.hasTime(written) else { return nil }
        return (date, !DateFinder.hasTime(written), m.duration > 0 ? m.duration : nil, ns.replacingCharacters(in: m.range, with: " "))
    }

    /// The title: spaces folded, and no words left dangling where a date was ("Call am", "Lunch on ,").
    private static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let dangling = #"(?i)(?:\s|^)(?:am|um|on|at|von|from|für|for|ab|,|-|–|·)$"#
        while let r = t.range(of: dangling, options: .regularExpression) {
            t = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,-–·"))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
