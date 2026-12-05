import Foundation

/// Known data leaks an address appears in, from XposedOrNot (free, open, no account): asked
/// only when the person checks an address, and only that address is sent.
public enum Breaches {
    public struct Breach: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let domain: String
        public let year: String
        public let records: Int
        /// What leaked: "Email addresses", "Passwords", "Phone numbers"…
        public let exposed: [String]
        public let details: String
        public var passwords: Bool { exposed.contains { $0.localizedCaseInsensitiveContains("password") } }
    }

    public static func url(for email: String) -> URL? {
        var parts = URLComponents(string: "https://api.xposedornot.com/v1/breach-analytics")
        parts?.queryItems = [URLQueryItem(name: "email", value: email.trimmingCharacters(in: .whitespaces).lowercased())]
        return parts?.url
    }

    /// The breaches in an answer, newest first; none when the address isn't in any.
    public static func parse(_ data: Data) throws -> [Breach] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        let list = (root["ExposedBreaches"] as? [String: Any])?["breaches_details"] as? [[String: Any]] ?? []
        return list.map { b in
            Breach(name: b["breach"] as? String ?? "?",
                   domain: b["domain"] as? String ?? "",
                   year: (b["xposed_date"] as? String) ?? (b["xposed_date"] as? Int).map(String.init) ?? "",
                   records: b["xposed_records"] as? Int ?? 0,
                   exposed: (b["xposed_data"] as? String ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) },
                   details: b["details"] as? String ?? "")
        }
        .sorted { $0.year > $1.year }
    }
}
