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

    // 482913, 482 913, 482-913. Not part of a longer number, a word or an id
    // ("e0812945d" in a hex tracking id), nor a decimal (12.50); a full stop
    // after it ("is 778201.") is fine.
    private static let candidate = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}])(?<!\d[.,])(\d{3}[ -]\d{3}|\d{4,8})(?![\p{L}\p{N}])(?![.,]\d)"#)

    /// Web addresses, blanked before looking: ids in links are never the code.
    private static let link = try! NSRegularExpression(pattern: #"(https?://|www\.)\S+"#, options: .caseInsensitive)

    /// "code" may end a compound (Zugangscode, Einmalcode); the rest are whole words.
    private static let keyword = try! NSRegularExpression(
        pattern: "(code|kod|код)(?![\\p{L}])|(?<![\\p{L}\\p{N}])(" + keywords.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")(?![\\p{L}])")

    /// Words that contain a keyword but aren't about signing in.
    static let notCodes = ["postcode", "zipcode", "zip code", "barcode", "bar code", "qr code", "qr-code", "promo code", "promocode",
                           "rabattcode", "gutscheincode", "discount code", "coupon code", "source code", "dress code", "postleitzahl",
                           "aktionscode", "voucher code", "referral code", "empfehlungscode", "code of conduct",
                           // Company registers and banks in legal footers.
                           "company code", "authorisation code", "authorization code", "bank code", "sort code", "tax code",
                           "postal code", "swift code", "bic code", "registration code", "bankleitzahl"]

    /// The code, as written (spaces kept), or nil. `bulk`: the mail came
    /// from a mailing list (List-Unsubscribe); then the subject must say "code".
    public static func find(subject: String, body: String, bulk: Bool = false) -> String? {
        let text = blankLinks(subject + "\n" + body.prefix(4000))
        var lower = text.lowercased()
        for phrase in notCodes { lower = lower.replacingOccurrences(of: phrase, with: String(repeating: "_", count: phrase.count)) }
        // Whole words only: "pin" isn't in "Shopping", "code" isn't in "Barcode".
        let lowerNS = lower as NSString
        let hits = keyword.matches(in: lower, range: NSRange(location: 0, length: lowerNS.length))
            .compactMap { Range($0.range, in: lower) }
        guard !hits.isEmpty else { return nil }
        if bulk, !hits.contains(where: { lower.distance(from: lower.startIndex, to: $0.lowerBound) < subject.count }) { return nil }

        let ns = text as NSString
        var best: (code: String, distance: Int)?
        for match in candidate.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let code = ns.substring(with: match.range(at: 1))
            if looksLikeYear(code) || looksLikePostcode(match.range(at: 1), in: ns) || insideLink(match.range(at: 1), in: ns) { continue }
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let at = text.distance(from: text.startIndex, to: range.lowerBound)
            let distance = hits.map { abs(lower.distance(from: lower.startIndex, to: $0.lowerBound) - at) }.min() ?? .max
            // Further than a few sentences away, it isn't the code the word means.
            if distance < 300, distance < (best?.distance ?? .max) { best = (code, distance) }
        }
        return best?.code
    }

    /// Each link replaced by as many spaces (UTF-16 length kept).
    static func blankLinks(_ s: String) -> String {
        let ns = NSMutableString(string: s)
        for m in link.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            ns.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        return ns as String
    }

    /// "91208 Erlangen", "D-40219": five digits before a place name.
    static func looksLikePostcode(_ r: NSRange, in ns: NSString) -> Bool {
        // A country prefix, any country: D-40219, CH-8001, LT-08130, LV-1010.
        let before = ns.substring(with: NSRange(location: max(0, r.location - 4), length: min(4, r.location)))
        if (4...6).contains(r.length), before.range(of: #"(^|[^\p{L}])\p{Lu}{1,3}-$"#, options: .regularExpression) != nil { return true }
        guard r.length == 5 else { return false }
        let after = ns.substring(with: NSRange(location: r.upperBound, length: min(24, ns.length - r.upperBound)))
        return after.range(of: #"^ \p{Lu}\p{Ll}{2,}"#, options: .regularExpression) != nil
    }

    /// Part of a web address or an id in one ("…/job/91208", "?id=91208").
    static func insideLink(_ r: NSRange, in ns: NSString) -> Bool {
        guard r.location > 0 else { return false }
        let before = ns.substring(with: NSRange(location: r.location - 1, length: 1))
        let after = r.upperBound < ns.length ? ns.substring(with: NSRange(location: r.upperBound, length: 1)) : ""
        return "/=?&#_".contains(before) || "/&_".contains(after) && !after.isEmpty
    }

    private static func looksLikeYear(_ code: String) -> Bool {
        guard code.count == 4, let n = Int(code) else { return false }
        return (1900...2100).contains(n)
    }
}
