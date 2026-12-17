import Foundation

/// Finds a sign-in code in a mail, on the device. A code shown where there's
/// none is the worst mistake (it goes to the notch and a notification), so a
/// number counts only when everything around it says "this is your code":
///
/// - a strong word (code, PIN, OTP, код, 验证码…) right before it (60
///   characters) or right after ("G-482913 is your … code", 40);
/// - or a weak one (verification, sign-in, login) within 40 characters, when
///   the subject also speaks of a code or signing in;
/// - nothing closer to it naming it something else: an order, an invoice, a
///   customer, an account, a flight, a phone, a reference, "#";
/// - not part of a longer run of numbers (phone, IBAN), not a count followed
///   by a word ("10000 numbers"), not a year, a postcode, a price, a link;
/// - not in the small print at the end of a long mail;
/// - in a mailing-list mail, only when the subject is about a code or "code:" stands right before it.
///
/// Codes of letters and digits (7BF7C5) count on stricter terms, since words, flight numbers and
/// promo codes look alike: capitals mixed with digits, 5–10 long, right after "code:", "PIN" or
/// "OTP" (or alone on the next line), in a mail about signing in or verifying, nothing about
/// shopping nearby. A number in the same mail still wins.
///
/// Tests: CodeCorpusTests holds the real shapes, both kinds; CodeLettersTests the lettered ones.
public enum CodeDetector {
    /// "code" may end a compound (Bestätigungscode, Zugangscode, Einmalcode).
    public static let strong = ["code", "codes", "kod", "код", "passcode", "otp", "pin", "tan", "einmalpasswort", "one-time password",
                                "验证码", "驗證碼", "动态码", "校验码", "确认码", "código", "codice", "mã"]
    public static let weak = ["verification", "verify", "one-time", "sign-in", "sign in", "login", "log in", "anmeldung", "bestätigung",
                       "подтверждения", "вход", "xác minh", "đăng nhập"]

    // 482913, 482 913, 482-913. Not inside a Latin word or a longer number
    // ("e0812945d" in a hex id), not a decimal (12.50); "is 778201." is fine.
    // A Chinese character right before is fine: 验证码是392817.
    private static let candidate = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?<!\d[.,])(\d{3,4}[ -]\d{3,4}|\d{4,8})(?![A-Za-z0-9])(?![.,]\d)"#)

    // 7BF7C5, K7P2Q9, MX4-K9P: capitals and digits mixed, 5–10 long, on their own (not inside a word or an id).
    private static let lettered = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_/=.-])(?=[A-Z0-9-]*[A-Z])(?=[A-Z0-9-]*[0-9])([A-Z0-9]{3,4}-[A-Z0-9]{3,4}|[A-Z0-9]{5,10})(?![A-Za-z0-9_/-])"#)
    /// SAVE20, WINTER25, XMAS24: a word and a number, a promo code's shape.
    private static let promo = try! NSRegularExpression(pattern: #"^[A-Z]{3,}[0-9]{2,3}$"#)
    /// Between the code word and a lettered code: a colon, "is", "lautet", nothing else.
    private static let introduces = try! NSRegularExpression(pattern: #"^[\s:：\-–]*((is|ist|lautet|est|es|là|是)[\s:：]*)?$"#)
    /// Shopping near a lettered token: a discount, not a sign-in code.
    /// Whole words where a bank's name contains one (Sparkasse, transparent).
    private static let shopping = try! NSRegularExpression(pattern:
        #"(%|\boff\b|rabatt|discount|checkout|\bkasse\b|gutschein|coupon|voucher|\bsave\b|\bspare\b|angebot|\bsale\b|\bshop(s|ping)?\b)"#)
    /// "Your verification code: 482019": in a mailing list, a code word right before is enough.
    private static let stated = try! NSRegularExpression(pattern: #"^\s*([:：]|(is|ist|lautet)\b)[\s:：]*$"#)
    /// An amount, not a code: "INR 25000", "€ 4821".
    private static let currency = try! NSRegularExpression(pattern: #"([€$£₹¥]|\b(inr|eur|usd|gbp|chf|rs\.?))\s?$"#)

    /// Web addresses, blanked before looking: ids in links are never the code.
    private static let link = try! NSRegularExpression(pattern: #"(https?://|www\.)\S+"#, options: .caseInsensitive)

    private static func words(_ list: [String], compoundSuffix: Bool) -> NSRegularExpression {
        // Chinese has no spaces: 验证码是392817. Those words stand without word ends.
        let cjk = list.filter { $0.unicodeScalars.contains { $0.properties.isIdeographic } }
        let alternatives = list.filter { !cjk.contains($0) }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let left = compoundSuffix ? "" : #"(?<![\p{L}])"#
        let latin = left + "(" + alternatives + #")(?![\p{L}])"#
        return try! NSRegularExpression(pattern: cjk.isEmpty ? latin : latin + "|(" + cjk.joined(separator: "|") + ")")
    }
    private static let strongWords = words(strong, compoundSuffix: true)
    private static let weakWords = words(weak, compoundSuffix: false)

    /// What a number is when it isn't a code. German compounds end in these
    /// (Kundennummer, Bestellnummer), so they match at a word's end too.
    /// Short English words only whole: not "nr" in INR or Heinrich, "order" in border, "gate" in navigate.
    /// "Konto" alone is the account a code is for ("Ihr DB Konto: 582913"); Kontonummer ends in "nummer".
    private static let otherNumber = try! NSRegularExpression(pattern:
        #"(nummer|number|\bnr\b\.?|no\.|#|\border\b|bestellung|rechnung|invoice|kunden\w*|customer|konto-nr|account no|tracking|sendung|paket|parcel|"#
        + #"\bref\b|referenz|reference|membership|mitglied\w*|phone|\btel\b|fax|\bcall\b|iban|\bbic\b|flight|\bflug|\bplz\b|ticket|\bgate\b|seat|hrb|ust-?id|\bbuild\b|\bversion\b|"#
        + #"betrag|total|summe|preis|price|\bid\b|\bnif\b|\bcif\b|\bvat\b|steuer|\bkrs\b|\bnip\b|\bkvk\b|\buid\b)"#)

    /// Words that contain a keyword but aren't about signing in.
    static let notCodes = ["postcode", "zipcode", "zip code", "barcode", "bar code", "qr code", "qr-code", "promo code", "promocode",
                           "rabattcode", "gutscheincode", "discount code", "coupon code", "source code", "dress code", "postleitzahl",
                           "aktionscode", "voucher code", "referral code", "empfehlungscode", "code of conduct", "creator code",
                           "booking code", "buchungscode", "abholcode",
                           // Company registers and banks in legal footers.
                           "company code", "authorisation code", "authorization code", "bank code", "sort code", "tax code",
                           "postal code", "swift code", "bic code", "registration code", "bankleitzahl", "pin-brief",
                           // Parcel lockers and shops: a code to collect a parcel isn't for signing in.
                           "collection code", "pickup code", "pick-up code", "locker code", "parcel code", "abholnummer", "paket-pin", "paketpin",
                           // Doors, Wi-Fi, gift cards and tickets: codes, but not for signing in.
                           "wifi code", "wi-fi code", "wlan-code", "door code", "türcode", "gift card code", "ticketcode", "ticket code"]

    /// Words a kind of mail gives a different meaning: a meeting's passcode, a booking's PIN.
    static let contextual: [(signs: [String], words: [String])] = [
        (["meeting id", "meeting-id", "besprechungs-id", "zoom.us", "teams.microsoft", "meet.google", "webex"], ["passcode"]),
        (["booking", "reservation", "buchung", "reservierung", "confirmation number", "check-in", "бронир", "đặt phòng", "预订"],
         ["pin code", "pin-code", "pincode", "pin", "confirmation code"]),
    ]

    /// After a number, these words still go with a code: "482913 is your code".
    private static let goesOn = ["is", "ist", "es", "est", "это", "là", "是", "to", "for", "as", "um", "zum", "als", "для", "để",
                                 "and", "und", "и", "và", "y", "et", "which", "that"]

    /// The code in a fetched mail (or its subject alone, before it is).
    public static func find(subject: String, in body: MIME.Body?) -> String? {
        let bulk = body?.unsubscribe != nil
        if let code = find(subject: subject, body: body?.text ?? "", bulk: bulk) { return code }
        // A text part that only says "view this in HTML": the code is in the HTML.
        guard let html = body?.html else { return nil }
        return find(subject: subject, body: MIME.stripHTML(html), bulk: bulk)
    }

    /// The code, as written (spaces kept), or nil. `bulk`: the mail came
    /// from a mailing list (List-Unsubscribe); then the subject must say so.
    public static func find(subject: String, body: String, bulk: Bool = false) -> String? {
        var text = blankLinks(subject + "\n" + body.prefix(4000)).lowercased()
        for phrase in notCodes { text = text.replacingOccurrences(of: phrase, with: String(repeating: "_", count: phrase.count)) }
        for (signs, words) in contextual where signs.contains(where: text.contains) {
            for word in words { text = text.replacingOccurrences(of: word, with: String(repeating: "_", count: word.count)) }
        }
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        let subjectEnd = (subject.lowercased() as NSString).length
        // "Code: SAVE20", "code BF2026": the word names that token, not some number further on.
        let codeWords = strongWords.matches(in: text, range: all).map(\.range)
        let strongAt = codeWords.filter { k in
            let after = ns.substring(with: NSRange(location: k.upperBound, length: min(24, ns.length - k.upperBound)))
            return after.range(of: #"^[:：\s]*(?=[a-z0-9]*[a-z])(?=[a-z0-9]*[0-9])[a-z0-9]{3,}"#, options: .regularExpression) == nil
        }
        let weakAt = weakWords.matches(in: text, range: all).map(\.range)
        guard !codeWords.isEmpty || !weakAt.isEmpty else { return nil }
        let subjectSays = (strongAt + weakAt).contains { $0.location < subjectEnd }
        // A mailing list whose subject isn't about a code: only "code: 482019" itself counts.
        let statedOnly = bulk && !subjectSays
        let others = otherNumber.matches(in: text, range: all).map(\.range)

        var best: (code: String, distance: Int)?
        for match in candidate.matches(in: text, range: all) {
            let r = match.range(at: 1)
            let code = ns.substring(with: r)
            if looksLikeYear(code) || looksLikePostcode(r, in: ns) || insideLink(r, in: ns) || inRun(r, in: ns) || isCount(r, in: ns)
                || isIdentifier(r, in: ns) || isAmount(r, in: ns) { continue }
            if statedOnly, !strongAt.contains(where: { k in
                k.upperBound <= r.location && r.location - k.upperBound <= 30
                    && matches(stated, ns.substring(with: NSRange(location: k.upperBound, length: r.location - k.upperBound)))
            }) { continue }
            // The small print at the end of a long mail: registers, addresses.
            if ns.length > 1500, r.location > ns.length * 7 / 10 { continue }
            guard let near = nearest(r, strong: strongAt, weak: subjectSays ? weakAt : [], in: ns) else { continue }
            // Named something else just before, on its line, with no code word in between:
            // "Kundennummer: 5512093", "Order 551209" (but "Order code: 1234" is a code).
            if others.contains(where: { o in
                o.upperBound <= r.location && r.location - o.upperBound < 30 && sameLine(o.location, r.location, in: ns)
                    && !(strongAt + weakAt).contains { $0.location >= o.upperBound && $0.upperBound <= r.location }
            }) { continue }
            if nearShopping(r, in: ns) { continue }
            // The first that qualifies wins: codes come at the top, small print at the bottom.
            if best == nil { best = (code, near.distance) }
        }
        if let best { return best.code }
        return letteredCode(subject: subject, body: body, text: text, bulk: bulk, subjectSays: subjectSays,
                            codeWords: codeWords, weak: weakAt, others: others)
    }

    /// A code of letters and digits, on the stricter terms above, or nil.
    private static func letteredCode(subject: String, body: String, text: String, bulk: Bool, subjectSays: Bool,
                                     codeWords: [NSRange], weak: [NSRange], others: [NSRange]) -> String? {
        // The capitals are only in the text as written; the lowercased copy must line up with it.
        let original = blankLinks(subject + "\n" + body.prefix(4000))
        let ns = text as NSString, os = original as NSString
        guard os.length == ns.length else { return nil }
        guard !(bulk && !subjectSays) else { return nil }
        // About signing in or verifying: a weak word anywhere, or the subject naming a code.
        let aboutSignIn = !weak.isEmpty || subjectSays
        for match in lettered.matches(in: original, range: NSRange(location: 0, length: os.length)) {
            let r = match.range
            if ns.length > 1500, r.location > ns.length * 7 / 10 { continue }
            if insideLink(r, in: ns) || isIdentifier(r, in: ns) || matches(promo, os.substring(with: r)) { continue }
            // Right after a code word: "code: 7BF7C5", "OTP is K7P2Q9", or "code:" then the code alone on its line.
            // Alone on its line after "code:" is enough ("Steam Guard code:\n\nQ9RTX"); otherwise the mail must be about signing in.
            guard codeWords.contains(where: { k in
                guard k.upperBound <= r.location, r.location - k.upperBound <= 30 else { return false }
                let between = ns.substring(with: NSRange(location: k.upperBound, length: r.location - k.upperBound))
                if introduces.firstMatch(in: between, range: NSRange(location: 0, length: (between as NSString).length)) != nil {
                    return aboutSignIn && sameLine(k.upperBound, r.location, in: ns) || aloneOnLine(r, in: ns)
                }
                return false
            }) || aboutSignIn && announcedAbove(r, codeWords: codeWords, in: ns) else { continue }
            // Named something else just before on its line (order, booking, flight…).
            if others.contains(where: { o in o.upperBound <= r.location && r.location - o.upperBound < 30 && sameLine(o.location, r.location, in: ns) }) { continue }
            if nearShopping(r, in: ns) { continue }
            return os.substring(with: r)
        }
        return nil
    }

    /// The closest keyword in reach: strong ones 60 before or 40 after, weak ones 40 either way.
    private static func nearest(_ r: NSRange, strong: [NSRange], weak: [NSRange], in ns: NSString) -> (location: Int, distance: Int)? {
        func reach(_ k: NSRange, before: Int, after: Int) -> Int? {
            if k.upperBound <= r.location {
                let d = r.location - k.upperBound
                // "Ihre TAN für … an Max Mustermann lautet: 583920": "lautet"/"is" right before carries it further.
                let reachBefore = before == 60 && precededByIs(r, in: ns) ? 120 : before
                // From an earlier line, only a number standing alone on its own: "Your code:\n\n664 102".
                if d <= reachBefore, sameLine(k.upperBound, r.location, in: ns) || aloneOnLine(r, in: ns) { return d }
                // Apple: "Enter the following code in the window…\n\n583014": a code word in the paragraph above.
                return before == 60 && inParagraphAbove(k, r, in: ns) ? before : nil
            }
            // After the number only on its own line: "G-482913 is your Google verification code".
            if k.location >= r.upperBound {
                let d = k.location - r.upperBound
                // Same sentence: "5000. Use your code at checkout" is about another code.
                let between = ns.substring(with: NSRange(location: r.upperBound, length: d))
                // "40219, code 552190": that word introduces the next number, not this one.
                let next = ns.substring(with: NSRange(location: k.upperBound, length: min(12, ns.length - k.upperBound)))
                if next.range(of: #"^\W{0,4}\d{3,}"#, options: .regularExpression) != nil { return nil }
                // A word before the number says more than one after it: counted a little further.
                return d <= after && !between.contains(where: { ".!?\n。".contains($0) }) ? d + 15 : nil
            }
            return nil
        }
        let found = strong.compactMap { k in reach(k, before: 60, after: 40).map { (k.location, $0) } }
            + weak.compactMap { k in reach(k, before: 40, after: 40).map { (k.location, $0 + 10) } }
        return found.min { $0.1 < $1.1 }.map { (location: $0.0, distance: $0.1) }
    }

    /// The number alone on its line, and `k` in the paragraph just above it.
    private static func inParagraphAbove(_ k: NSRange, _ r: NSRange, in ns: NSString) -> Bool {
        guard aloneOnLine(r, in: ns) else { return false }
        func lineBefore(_ i: Int) -> NSRange { ns.lineRange(for: NSRange(location: i - 1, length: 0)) }
        func blank(_ line: NSRange) -> Bool { ns.substring(with: line).allSatisfy(\.isWhitespace) }
        // Back over the blank lines to the paragraph's end, then to its start at the next blank line.
        var end = ns.lineRange(for: r).location
        while end > 0, blank(lineBefore(end)) { end = lineBefore(end).location }
        var start = end
        while start > 0, !blank(lineBefore(start)) { start = lineBefore(start).location }
        return k.location >= start && k.upperBound <= end
    }

    private static func precededByIs(_ r: NSRange, in ns: NSString) -> Bool {
        let before = ns.substring(with: NSRange(location: max(0, r.location - 10), length: min(10, r.location)))
        return before.range(of: #"\b(is|ist|lautet)[\s:：]*$"#, options: .regularExpression) != nil
    }

    /// Shopping within a line or two around it: a discount code.
    private static func nearShopping(_ r: NSRange, in ns: NSString) -> Bool {
        let around = NSRange(location: max(0, r.location - 80), length: min(ns.length, r.upperBound + 80) - max(0, r.location - 80))
        return shopping.firstMatch(in: ns as String, range: around) != nil
    }

    /// "INR 25000", "€ 4821": an amount.
    static func isAmount(_ r: NSRange, in ns: NSString) -> Bool {
        matches(currency, ns.substring(with: NSRange(location: max(0, r.location - 5), length: min(5, r.location))))
    }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    /// "Enter this verification code to continue:" and the code alone on the next line with text.
    private static func announcedAbove(_ r: NSRange, codeWords: [NSRange], in ns: NSString) -> Bool {
        guard aloneOnLine(r, in: ns) else { return false }
        var start = ns.lineRange(for: r).location
        while start > 0 {
            let line = ns.lineRange(for: NSRange(location: start - 1, length: 0))
            let words = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if words.isEmpty { start = line.location; continue }
            return (words.hasSuffix(":") || words.hasSuffix("：")) && codeWords.contains { NSLocationInRange($0.location, line) }
        }
        return false
    }

    /// Nothing but the number (and maybe a full stop, or Google's "G-") on its line.
    static func aloneOnLine(_ r: NSRange, in ns: NSString) -> Bool {
        // Zero-width spaces some mailers put around the code count as nothing.
        let line = ns.substring(with: ns.lineRange(for: r))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".\u{200B}\u{200C}\u{200D}\u{FEFF}")))
        let code = ns.substring(with: r)
        return line == code || line == "g-" + code
    }

    /// A letter and a hyphen before it: an identifier (NIF A-48265169, Hoja M-55684), not a code.
    /// Google's "G-482913" is the one exception.
    static func isIdentifier(_ r: NSRange, in ns: NSString) -> Bool {
        guard r.location >= 2 else { return false }
        let before = ns.substring(with: NSRange(location: max(0, r.location - 3), length: min(3, r.location)))
        guard before.range(of: #"(^|[^\p{L}])\p{L}-$"#, options: .regularExpression) != nil else { return false }
        return !before.hasSuffix("g-")
    }

    private static func sameLine(_ a: Int, _ b: Int, in ns: NSString) -> Bool {
        !ns.substring(with: NSRange(location: min(a, b), length: abs(b - a))).contains("\n")
    }

    /// Part of a longer run of numbers: +49 30 1234567, 0800 123456, an IBAN in groups.
    static func inRun(_ r: NSRange, in ns: NSString) -> Bool {
        let before = ns.substring(with: NSRange(location: max(0, r.location - 2), length: min(2, r.location)))
        return before.range(of: #"\d[ /]$"#, options: .regularExpression) != nil
    }

    /// A number with a word after it is a count, not a code: "10000 numbers", "1500 left", "7000 bonus".
    static func isCount(_ r: NSRange, in ns: NSString) -> Bool {
        let after = ns.substring(with: NSRange(location: r.upperBound, length: min(16, ns.length - r.upperBound)))
        guard let m = after.range(of: #"^ ?([\p{L}%€$]+)"#, options: .regularExpression) else { return false }
        let word = after[m].trimmingCharacters(in: .whitespaces)
        return !goesOn.contains(word)
    }

    /// Each link replaced by as many spaces (UTF-16 length kept).
    static func blankLinks(_ s: String) -> String {
        let ns = NSMutableString(string: s)
        for m in link.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            ns.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        return ns as String
    }

    /// "91208 Erlangen", "D-40219", "LT-08130", "CH-8001": a postcode. "G-482913" is Google's code, not one.
    static func looksLikePostcode(_ r: NSRange, in ns: NSString) -> Bool {
        let before = ns.substring(with: NSRange(location: max(0, r.location - 4), length: min(4, r.location)))
        if (4...5).contains(r.length), before.range(of: #"(^|[^\p{L}])\p{L}{1,3}-$"#, options: .regularExpression) != nil,
           !before.hasSuffix("g-") { return true }
        guard r.length == 5 else { return false }
        let after = ns.substring(with: NSRange(location: r.upperBound, length: min(24, ns.length - r.upperBound)))
        return after.range(of: #"^ \p{L}{3,}"#, options: .regularExpression) != nil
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
