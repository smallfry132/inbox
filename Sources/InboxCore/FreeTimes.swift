import Foundation

/// The free hours of the next working days, written out to offer in a mail:
/// "Tue, Dec 15: 9:00 – 11:00, 14:00 – 18:00". Read from the calendar on this device; no booking page, no server.
public enum FreeTimes {
    public struct Day: Equatable, Sendable {
        public let day: Date
        public let slots: [DateInterval]
    }

    /// `busy`: events that take time (all-day ones only when they're marked busy, like a holiday away).
    /// From the next full hour, `days` working days (Monday to Friday), within `hours`; gaps under `minimum` left out.
    public static func find(busy: [DateInterval], now: Date, days: Int = 5, hours: WorkHours, minimum: TimeInterval = 30 * 60,
                            calendar: Calendar = .current) -> [Day] {
        var out: [Day] = []
        var day = calendar.startOfDay(for: now)
        let earliest = calendar.dateInterval(of: .hour, for: now.addingTimeInterval(30 * 60))?.end ?? now
        var looked = 0
        while out.count < days, looked < 21 {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day)!; looked += 1 }
            guard !calendar.isDateInWeekend(day),
                  let open = calendar.date(byAdding: .hour, value: hours.start, to: day),
                  let close = calendar.date(byAdding: .hour, value: hours.end, to: day) else { continue }
            guard close > max(open, earliest) else { continue }
            var free = [DateInterval(start: max(open, earliest), end: close)]
            for b in busy where b.end > open && b.start < close {
                free = free.flatMap { f -> [DateInterval] in
                    guard b.end > f.start, b.start < f.end else { return [f] }
                    return [DateInterval(start: f.start, end: max(f.start, b.start)), DateInterval(start: min(f.end, b.end), end: f.end)]
                        .filter { $0.duration > 0 }
                }
            }
            free = free.filter { $0.duration >= minimum }
            // A day with no time left isn't offered.
            if !free.isEmpty { out.append(Day(day: day, slots: free)) }
        }
        return out
    }

    /// One line a day, in the reader's own words for days and times.
    public static func text(_ days: [Day], locale: Locale = .current, zone: TimeZone = .current) -> String {
        var dayStyle = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.abbreviated).month(.abbreviated).day()
        dayStyle.locale = locale; dayStyle.timeZone = zone
        var timeStyle = Date.FormatStyle(date: .omitted, time: .shortened)
        timeStyle.locale = locale; timeStyle.timeZone = zone
        return days.map { d in
            d.day.formatted(dayStyle) + ": " + d.slots.map { $0.start.formatted(timeStyle) + " – " + $0.end.formatted(timeStyle) }.joined(separator: ", ")
                + " (\(abbreviation(zone, d.day)))"   // the zone, for a reader somewhere else
        }.joined(separator: "\n")
    }

    /// "CET", "EST", "GMT+9". Foundation writes Europe's zones as "GMT+1"; British English names them "CET".
    static func abbreviation(_ zone: TimeZone, _ date: Date) -> String {
        let short = zone.abbreviation(for: date) ?? ""
        guard short.hasPrefix("GMT+") || short.hasPrefix("GMT-") else { return short }
        return zone.localizedName(for: zone.isDaylightSavingTime(for: date) ? .shortDaylightSaving : .shortStandard,
                                  locale: Locale(identifier: "en_GB")) ?? short
    }

    /// The working hours to offer: the calendar's own day range when it's narrowed, otherwise 9 to 18.
    public static func hours(dayStart: Int, dayEnd: Int) -> WorkHours {
        dayStart == 0 && dayEnd == 24 ? WorkHours(start: 9, end: 18) : WorkHours(start: dayStart, end: dayEnd)
    }

    /// Where offered times go in a mail being written: above the signature and the quoted mail, else at the end.
    public static func insertionPoint(in body: String) -> String.Index {
        let ns = body as NSString
        var cut = ns.length
        if let q = DateFinder.quoteStart.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) { cut = min(cut, q.range.location) }
        let sig = ns.range(of: "\n-- \n")
        if sig.location != NSNotFound { cut = min(cut, sig.location) }
        if let r = body.range(of: #"\n>"#, options: .regularExpression) { cut = min(cut, NSRange(r, in: body).location) }
        return Range(NSRange(location: cut, length: 0), in: body)!.lowerBound
    }
}
