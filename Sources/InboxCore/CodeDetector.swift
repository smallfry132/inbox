import Foundation

/// Finds a sign-in code in a mail, on the device. A code is 4–8 digits (or
/// two groups of three) near a word that says "code" in one of the languages
/// Inbox ships in. Without such a word nothing is returned, so order numbers
/// and prices don't light up the island.
public enum CodeDetector {
    static let keywords = [
        "code", "passcode", "verification", "one-time", "otp", "pin", "sign-in", "login",
        "kod", "bestätigungscode", "anmeldecode", "sicherheitscode",
        "код", "пароль", "código", "codice", "验证码",
    ]

    // 482913, 482 913, 482-913. Not part of a longer number or a decimal
    // (12.50), but a full stop after it ("is 778201.") is fine.
    private static let candidate = try! NSRegularExpression(
        pattern: #"(?<!\d)(?<!\d[.,])(\d{3}[ -]\d{3}|\d{4,8})(?!\d)(?![.,]\d)"#)

    /// The code, as written (spaces kept), or nil.
    public static func find(subject: String, body: String) -> String? {
        let text = subject + "\n" + body.prefix(4000)
        let lower = text.lowercased()
        let hits = keywords.compactMap { lower.range(of: $0) }
        guard !hits.isEmpty else { return nil }

        let ns = text as NSString
        var best: (code: String, distance: Int)?
        for match in candidate.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let code = ns.substring(with: match.range(at: 1))
            if looksLikeYear(code) { continue }
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let at = text.distance(from: text.startIndex, to: range.lowerBound)
            let distance = hits.map { abs(lower.distance(from: lower.startIndex, to: $0.lowerBound) - at) }.min() ?? .max
            // Further than a few sentences away, it isn't the code the word means.
            if distance < 300, distance < (best?.distance ?? .max) { best = (code, distance) }
        }
        return best?.code
    }

    private static func looksLikeYear(_ code: String) -> Bool {
        guard code.count == 4, let n = Int(code) else { return false }
        return (1900...2100).contains(n)
    }
}
