import Foundation

/// A booking a mail describes: a flight, a hotel stay, an event, a train or
/// bus ride, a table. Read from the schema.org data airlines, hotels and
/// booking sites put in their mails (JSON-LD, the same Gmail reads for its
/// cards), on the Mac. Mails without it get the plain date chips instead.
public struct Reservation: Equatable, Sendable {
    public enum Kind: String, Sendable { case flight, hotel, event, train, bus, restaurant }

    public var kind: Kind
    /// "LH 1234 BER → LIS", "Hotel Alfama Lisboa".
    public var title: String
    public var start: Date
    public var end: Date?
    /// Hotel stays: whole days, check-in to check-out.
    public var allDay: Bool
    public var location: String?
    public var confirmation: String?
    /// The place on its own, for Calendar: its name, and where it is ("Fatih, Istanbul, TR").
    public var placeName: String? = nil
    public var address: String? = nil
    /// The place's phone, as the booking wrote it.
    public var phone: String? = nil
    /// The zone the booking was written in, when it said (+01:00).
    public var zone: TimeZone?
}

public enum Reservations {
    private static let script = try! NSRegularExpression(
        pattern: #"<script[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    public static func find(inHTML html: String) -> [Reservation] {
        let ns = html as NSString
        var out: [Reservation] = []
        for m in script.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let json = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = json.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data) else { continue }
            for item in flatten(any) { if let r = reservation(item), !out.contains(r) { out.append(r) } }
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Arrays and @graph lists, down to single objects.
    static func flatten(_ any: Any) -> [[String: Any]] {
        if let list = any as? [Any] { return list.flatMap(flatten) }
        guard let dict = any as? [String: Any] else { return [] }
        if let graph = dict["@graph"] { return flatten(graph) }
        return [dict]
    }

    static func type(_ d: [String: Any]) -> String {
        let t = d["@type"]
        return ((t as? String) ?? (t as? [String])?.first ?? "").replacingOccurrences(of: "http://schema.org/", with: "")
    }

    static func string(_ any: Any?) -> String? {
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    /// A place's name and its address apart, for Calendar's location.
    static func parts(_ any: Any?) -> (name: String?, address: String?) {
        if let s = string(any) { return (s, nil) }
        guard let d = any as? [String: Any] else { return (nil, nil) }
        if let a = d["address"] as? [String: Any] {
            let parts = ["streetAddress", "postalCode", "addressLocality", "addressRegion", "addressCountry"].compactMap { k -> String? in
                if let c = a[k] as? [String: Any] { return string(c["name"]) }
                return string(a[k])
            }
            return (string(d["name"]), parts.isEmpty ? nil : parts.joined(separator: ", "))
        }
        return (string(d["name"]), string(d["address"]))
    }

    /// The booking with its place's name, address and phone filled in.
    static func with(_ r: Reservation?, place: Any?) -> Reservation? {
        guard var r else { return nil }
        let p = parts(place)
        r.placeName = p.name
        r.address = p.address
        r.phone = (place as? [String: Any]).flatMap { string($0["telephone"]) }
        return r
    }

    /// A place's name, or its address on one line.
    static func place(_ any: Any?) -> String? {
        if let s = string(any) { return s }
        guard let d = any as? [String: Any] else { return nil }
        if let a = d["address"] as? [String: Any] {
            let parts = ["streetAddress", "postalCode", "addressLocality", "addressCountry"].compactMap { k -> String? in
                if let c = a[k] as? [String: Any] { return string(c["name"]) }
                return string(a[k])
            }
            let address = parts.joined(separator: ", ")
            if let name = string(d["name"]) { return address.isEmpty ? name : "\(name), \(address)" }
            return address.isEmpty ? nil : address
        }
        return string(d["address"]).map { a in string(d["name"]).map { "\($0), \(a)" } ?? a } ?? string(d["name"])
    }

    static func reservation(_ d: [String: Any]) -> Reservation? {
        let kind = type(d)
        let what = d["reservationFor"] as? [String: Any] ?? [:]
        let confirmation = string(d["reservationNumber"]) ?? string(d["confirmationNumber"])
        switch kind {
        case "FlightReservation":
            guard let (start, zone) = date(what["departureTime"]) else { return nil }
            let airline = (what["airline"] as? [String: Any]).flatMap { string($0["iataCode"]) ?? string($0["name"]) } ?? ""
            let number = string(what["flightNumber"]) ?? ""
            func code(_ a: Any?) -> String { (a as? [String: Any]).flatMap { string($0["iataCode"]) ?? string($0["name"]) } ?? "" }
            let from = code(what["departureAirport"]), to = code(what["arrivalAirport"])
            let flight = [airline, number].filter { !$0.isEmpty }.joined(separator: number.hasPrefix(airline) ? "" : " ")
            let route = from.isEmpty || to.isEmpty ? "" : " \(from) → \(to)"
            return Reservation(kind: .flight, title: (flight.isEmpty ? "Flight" : flight) + route, start: start,
                               end: date(what["arrivalTime"])?.0, allDay: false,
                               location: place(what["departureAirport"]), confirmation: confirmation, zone: zone)
        case "LodgingReservation":
            guard let (start, zone) = date(d["checkinTime"] ?? d["checkinDate"]) else { return nil }
            return with(Reservation(kind: .hotel, title: string(what["name"]) ?? "Hotel", start: start,
                                    end: date(d["checkoutTime"] ?? d["checkoutDate"])?.0, allDay: true,
                                    location: place(what), confirmation: confirmation, zone: zone), place: what)
        case "EventReservation":
            guard let (start, zone) = date(what["startDate"]) else { return nil }
            return with(Reservation(kind: .event, title: string(what["name"]) ?? "Event", start: start, end: date(what["endDate"])?.0,
                                    allDay: false, location: place(what["location"]), confirmation: confirmation, zone: zone),
                        place: what["location"])
        case "TrainReservation", "BusReservation":
            let train = kind == "TrainReservation"
            guard let (start, zone) = date(what["departureTime"]) else { return nil }
            func stop(_ a: Any?) -> String { (a as? [String: Any]).flatMap { string($0["name"]) } ?? "" }
            let from = stop(what[train ? "departureStation" : "departureBusStop"]), to = stop(what[train ? "arrivalStation" : "arrivalBusStop"])
            let number = string(what[train ? "trainNumber" : "busNumber"]) ?? (train ? "Train" : "Bus")
            return Reservation(kind: train ? .train : .bus, title: number + (from.isEmpty || to.isEmpty ? "" : " \(from) → \(to)"),
                               start: start, end: date(what["arrivalTime"])?.0, allDay: false,
                               location: from.isEmpty ? nil : from, confirmation: confirmation, zone: zone)
        case "FoodEstablishmentReservation":
            guard let (start, zone) = date(d["startTime"]) else { return nil }
            return with(Reservation(kind: .restaurant, title: string(what["name"]) ?? "Table", start: start, end: date(d["endTime"])?.0,
                                    allDay: false, location: place(what), confirmation: confirmation, zone: zone), place: what)
        default:
            return nil
        }
    }

    /// ISO 8601 as bookings write it: with or without seconds, with an offset,
    /// or a plain date. The offset becomes the event's zone.
    static func date(_ any: Any?) -> (Date, TimeZone?)? {
        guard let s = string(any) else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime]
        if let d = full.date(from: s) { return (d, offset(s)) }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: s) { return (d, offset(s)) }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mmXXX", "yyyy-MM-dd"] {
            local.dateFormat = format
            if let d = local.date(from: s) { return (d, format.hasSuffix("XXX") ? offset(s) : nil) }
        }
        return nil
    }

    /// "+01:00" / "Z" at the end → that zone.
    static func offset(_ s: String) -> TimeZone? {
        if s.hasSuffix("Z") { return TimeZone(identifier: "UTC") }
        guard let r = s.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) else { return nil }
        let o = s[r].replacingOccurrences(of: ":", with: "")
        guard let h = Int(o.dropFirst().prefix(2)), let m = Int(o.suffix(2)) else { return nil }
        return TimeZone(secondsFromGMT: (o.hasPrefix("-") ? -1 : 1) * (h * 3600 + m * 60))
    }
}
