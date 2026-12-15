import Foundation

/// What the widgets and the Watch show: the newest unread mail, the newest sign-in code and
/// today's events, written by the iPhone app. Foundation only: the widget and Watch targets
/// compile this file on its own (iOS/project.yml), without the rest of InboxCore.
public struct Glance: Codable, Equatable, Sendable {
    public struct Mail: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var from: String
        public var subject: String
        public var date: Date
        /// The mail's text, for reading on the Watch; never written for the widgets.
        public var text: String?
        public init(id: String, from: String, subject: String, date: Date, text: String? = nil) {
            self.id = id; self.from = from; self.subject = subject; self.date = date; self.text = text
        }
    }

    public struct Code: Codable, Equatable, Sendable {
        public var code: String
        public var from: String
        public var date: Date
        public var mailID: String
        public init(code: String, from: String, date: Date, mailID: String) {
            self.code = code; self.from = from; self.date = date; self.mailID = mailID
        }
    }

    public struct Event: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var start: Date
        public var end: Date
        public var allDay: Bool
        /// The calendar's colour, 0xRRGGBB.
        public var color: UInt32?
        /// Its video call, for Join.
        public var join: URL?
        public init(id: String, title: String, start: Date, end: Date, allDay: Bool, color: UInt32? = nil, join: URL? = nil) {
            self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay; self.color = color; self.join = join
        }
    }

    /// One of your other cities: "TYO" and its zone.
    public struct Zone: Codable, Equatable, Sendable {
        public var short: String
        public var id: String
        public init(short: String, id: String) { self.short = short; self.id = id }
    }

    /// An account's letter, colour and unread mail.
    public struct Account: Codable, Equatable, Sendable {
        public var mark: String
        public var color: UInt32
        public var unread: Int
        public init(mark: String, color: UInt32, unread: Int) { self.mark = mark; self.color = color; self.unread = unread }
    }

    /// The next flight, train or bus found in your mail.
    public struct Trip: Codable, Equatable, Sendable {
        /// "flight", "train", "bus".
        public var kind: String
        public var title: String
        public var start: Date
        public var place: String?
        public init(kind: String, title: String, start: Date, place: String?) {
            self.kind = kind; self.title = title; self.start = start; self.place = place
        }
    }

    public var unread: Int
    /// Newest first, at most `keep`.
    public var mails: [Mail]
    public var code: Code?
    public var events: [Event]
    /// The next two weeks' events not over yet, soonest first (the calendar widget's right half).
    public var upcoming: [Event]?
    /// The days of this month and next with something on them (its dots).
    public var busyDays: [Date]?
    /// Your other cities, for the next meeting's times there.
    public var zones: [Zone]?
    /// Unread per account, for the inbox widget.
    public var accounts: [Account]?
    /// The next trip in your mail.
    public var trip: Trip?

    public static let keep = 8
    /// A code is only worth showing this long after it came.
    public static let codeLife: TimeInterval = 10 * 60

    public init(unread: Int, mails: [Mail], code: Code?, events: [Event]) {
        self.unread = unread
        self.mails = Array(mails.sorted { $0.date > $1.date }.prefix(Self.keep))
        self.code = code
        self.events = events.sorted { $0.start < $1.start }
    }

    public static let empty = Glance(unread: 0, mails: [], code: nil, events: [])

    /// The code while it's fresh, else none.
    public func code(at now: Date) -> Code? {
        guard let code, now.timeIntervalSince(code.date) < Self.codeLife else { return nil }
        return code
    }

    /// When the fresh code stops counting, for the widget's next timeline entry.
    public var codeExpiry: Date? { code.map { $0.date.addingTimeInterval(Self.codeLife) } }

    /// Events not over yet at `now`, all-day ones first.
    public func events(after now: Date) -> [Event] {
        events.filter { $0.end > now }.sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    /// Every day an event touches (start of day), from its start up to its end.
    public static func daysTouched(_ events: [(start: Date, end: Date)], calendar: Calendar = .current) -> [Date] {
        var busy = Set<Date>()
        for e in events {
            var d = calendar.startOfDay(for: e.start)
            repeat {
                busy.insert(d)
                d = calendar.date(byAdding: .day, value: 1, to: d)!
            } while d < e.end
        }
        return busy.sorted()
    }

    /// A free day's word for the calendar widget, a different one from day to day: an SF Symbol, a line
    /// and a smaller one (English; the widget translates).
    public static func freeDay(_ day: Date, calendar: Calendar = .current) -> (symbol: String, title: String, line: String) {
        let all: [(String, String, String)] = [
            ("sun.max.fill", "Nothing planned today", "The day is yours."),
            ("cup.and.saucer.fill", "A free day", "Time for a slow coffee."),
            ("leaf.fill", "All clear", "Take a breath."),
            ("figure.walk", "Nothing on today", "Maybe a walk?"),
            ("book.fill", "Your day is free", "A good one for reading."),
            ("moon.stars.fill", "All quiet", "Nothing on the calendar."),
            ("sparkles", "No plans", "Room for something new."),
        ]
        let n = calendar.dateComponents([.day], from: Date(timeIntervalSinceReferenceDate: 0), to: calendar.startOfDay(for: day)).day ?? 0
        return all[(n % all.count + all.count) % all.count]
    }

    /// Without the mail text: what the widgets get.
    public var withoutText: Glance {
        var g = self
        g.mails = mails.map { var m = $0; m.text = nil; return m }
        return g
    }

    // MARK: The shared file

    /// The App Group the iPhone app and its widgets share (and the Watch app with its complications).
    public static let group = "group.io.github.smallfry132.inbox"

    public static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("Glance.json")
    }

    public static func load(from url: URL? = file) -> Glance? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Glance.self, from: data)
    }

    /// Written only when it changed; true then. Readable after the first unlock, so the
    /// Lock Screen widgets can show the count (they hide the rest while locked).
    @discardableResult
    public func save(to url: URL? = file) -> Bool {
        guard let url, Glance.load(from: url) != self, let data = try? JSONEncoder().encode(self) else { return false }
        #if os(macOS)
        return (try? data.write(to: url, options: .atomic)) != nil
        #else
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
        #endif
    }
}
