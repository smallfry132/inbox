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

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
