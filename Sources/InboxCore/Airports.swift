import Foundation

/// Cities by their airports, for picking a time zone by the place people actually say: "HAM",
/// "Hamburg", "SGN", "Saigon" is Ho Chi Minh City. The list (IATA, city, country, zone) ships
/// with the app (iOS/Airports.tsv, from github.com/mwgg/Airports, MIT).
public struct Airport: Equatable, Sendable {
    public var code: String
    public var city: String
    public var country: String
    public var zone: String

    public init(code: String, city: String, country: String, zone: String) {
        self.code = code; self.city = city; self.country = country; self.zone = zone
    }

    /// "HAM\tHamburg\tDE\tEurope/Berlin" per line; # starts a comment.
    public static func parse(_ text: String) -> [Airport] {
        text.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 4 else { return nil }
            return Airport(code: String(f[0]), city: String(f[1]), country: String(f[2]), zone: String(f[3]))
        }
    }

    /// The code itself first ("ham"), then cities starting with the words, then cities holding
    /// them; one row per city and zone, the city's own airport code kept.
    public static func search(_ query: String, in airports: [Airport], limit: Int = 30) -> [Airport] {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard q.count >= 2 else { return [] }
        let byCode = q.count == 3 ? airports.filter { fold($0.code) == q } : []
        let starts = airports.filter { fold($0.city).hasPrefix(q) }
        let holds = airports.filter { !fold($0.city).hasPrefix(q) && fold($0.city).contains(q) }
        var seen = Set<String>()
        var out: [Airport] = []
        for a in byCode + starts + holds where seen.insert(fold(a.city) + "|" + a.zone).inserted {
            out.append(a)
            if out.count == limit { break }
        }
        return out
    }

    /// Cities with several airports go by their IATA city code; keyed "city|zone".
    static let metro: [String: String] = [
        "London|Europe/London": "LON", "New York|America/New_York": "NYC", "Paris|Europe/Paris": "PAR",
        "Tokyo|Asia/Tokyo": "TYO", "Berlin|Europe/Berlin": "BER", "Milan|Europe/Rome": "MIL", "Rome|Europe/Rome": "ROM",
        "Moscow|Europe/Moscow": "MOW", "Chicago|America/Chicago": "CHI", "Washington|America/New_York": "WAS",
        "Sao Paulo|America/Sao_Paulo": "SAO", "Rio de Janeiro|America/Sao_Paulo": "RIO", "Buenos Aires|America/Argentina/Buenos_Aires": "BUE",
        "Osaka|Asia/Tokyo": "OSA", "Seoul|Asia/Seoul": "SEL", "Beijing|Asia/Shanghai": "BJS", "Shanghai|Asia/Shanghai": "SHA",
        "Stockholm|Europe/Stockholm": "STO", "Toronto|America/Toronto": "YTO", "Montreal|America/Toronto": "YMQ",
        "Jakarta|Asia/Jakarta": "JKT", "Istanbul|Europe/Istanbul": "IST", "Bangkok|Asia/Bangkok": "BKK", "Dubai|Asia/Dubai": "DXB",
        "Ho Chi Minh|Asia/Ho_Chi_Minh": "SGN", "Ho Chi Minh City|Asia/Ho_Chi_Minh": "SGN", "Los Angeles|America/Los_Angeles": "LAX",
        "Sydney|Australia/Sydney": "SYD", "Singapore|Asia/Singapore": "SIN", "Hong Kong|Asia/Hong_Kong": "HKG",
    ]

    /// A city's code, short enough for clocks side by side: its city code, else its only airport's; nil when unclear.
    public static func code(city: String, zone: String, in airports: [Airport]) -> String? {
        if let m = metro["\(city)|\(zone)"] { return m }
        let hits = airports.filter { $0.zone == zone && fold($0.city) == fold(city) }
        if hits.count == 1 { return hits[0].code }
        // Hamburg: HAM over the factory field XFW, the code that starts as the city does.
        let alike = hits.filter { $0.code.first == fold(city).uppercased().first }
        return alike.count == 1 ? alike[0].code : nil
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
