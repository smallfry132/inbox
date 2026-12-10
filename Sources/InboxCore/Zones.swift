import Foundation
#if canImport(MapKit) && !os(watchOS)
import MapKit
#endif

/// Clocks in other places, on the iPhone and the Mac. A shown zone is an entry: its identifier,
/// with the city picked for it after a # ("Europe/Berlin#Hamburg"), shown short by airport code.
public enum Zones {
    public static func time(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    /// The zone's own city: "Europe/Berlin" is Berlin.
    public static func city(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }

    public static func night(_ date: Date, in zone: TimeZone) -> Bool {
        var c = Calendar.current
        c.timeZone = zone
        let h = c.component(.hour, from: date)
        return h < 7 || h >= 22
    }

    public static func entry(_ zone: String, name: String) -> String {
        zone + "#" + name.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "#", with: " ")
    }

    public static func zone(_ entry: String) -> TimeZone? {
        TimeZone(identifier: String(entry.split(separator: "#", maxSplits: 1).first ?? ""))
    }

    /// The city picked (Hamburg), else the zone's own (Berlin).
    public static func name(_ entry: String) -> String {
        let parts = entry.split(separator: "#", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : zone(entry).map(city) ?? entry
    }

    /// For clocks side by side: the airport code ("SGN"), else the city.
    public static func short(_ entry: String, airports: [Airport]) -> String {
        guard let z = zone(entry) else { return name(entry) }
        return Airport.code(city: name(entry), zone: z.identifier, in: airports) ?? name(entry)
    }

    /// Where you are, as an entry: the home city you picked while you're in its zone
    /// (Hamburg rather than Berlin), else the zone itself.
    public static func here(home: String?, now: TimeZone = .current) -> String {
        if let home, zone(home)?.identifier == now.identifier { return home }
        return now.identifier
    }

    /// A town found on the map, with its zone.
    public struct Place: Hashable, Sendable {
        public let city: String
        public let country: String
        public let zone: String
    }

    #if canImport(MapKit) && !os(watchOS)
    /// Any town Apple Maps knows, with its zone, for places without an airport of their own.
    /// The query goes to Apple.
    @MainActor public static func places(_ query: String) async -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .address
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        var seen = Set<Place>()
        return items.compactMap { item -> Place? in
            guard let zone = item.timeZone?.identifier, let city = item.placemark.locality ?? item.name else { return nil }
            let p = Place(city: city, country: item.placemark.isoCountryCode ?? "", zone: zone)
            return seen.insert(p).inserted ? p : nil
        }
    }
    #endif
}
