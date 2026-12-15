import Foundation

/// The ways a mailing list says how to leave it (RFC 2369, RFC 8058).
public struct Unsubscribe: Codable, Equatable, Sendable {
    /// RFC 8058: a POST to this address unsubscribes, no page to visit.
    public var oneClick: URL?
    /// A page to open in the browser.
    public var web: URL?
    /// A mail to send.
    public var mail: URL?

    public var isEmpty: Bool { oneClick == nil && web == nil && mail == nil }

    public static func parse(_ raw: Data) -> Unsubscribe? {
        guard let header = MailAuth.headers(raw, named: "list-unsubscribe").first else { return nil }
        let post = MailAuth.headers(raw, named: "list-unsubscribe-post").first?
            .replacingOccurrences(of: " ", with: "").lowercased() == "list-unsubscribe=one-click"
        var out = Unsubscribe()
        // "<https://…>, <mailto:…>": each address in angle brackets.
        for piece in header.components(separatedBy: "<").dropFirst() {
            guard let end = piece.firstIndex(of: ">"),
                  let url = URL(string: piece[..<end].trimmingCharacters(in: .whitespaces)) else { continue }
            switch url.scheme?.lowercased() {
            case "https": if post, out.oneClick == nil { out.oneClick = url } else if out.web == nil { out.web = url }
            case "mailto": if out.mail == nil, Mailto(url)?.to.isEmpty == false { out.mail = url }
            default: break   // http: and anything else: not sent anywhere
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// Signs that a mail pretends to be someone it isn't. Read on the Mac only;
/// each sign is a sentence for the warning.
public enum Phishing {
    /// Brands phishers wear. Everyday words (meta, steam, hermes) aren't here: they'd flag honest newsletters.
    static let brands = ["paypal", "apple", "icloud", "amazon", "microsoft", "outlook", "google", "gmail", "netflix", "dhl", "dpd",
                         "ups", "fedex", "sparkasse", "volksbank", "commerzbank", "deutsche bank", "postbank", "n26",
                         "revolut", "ing", "instagram", "facebook", "whatsapp", "linkedin", "ebay", "docusign", "dropbox",
                         "yandex", "telekom", "vodafone", "o2", "finanzamt", "elster", "coinbase", "binance",
                         // Shops worn by "you've won" and survey scams.
                         "lidl", "aldi", "rewe", "edeka", "kaufland", "ikea", "mediamarkt", "media markt", "saturn",
                         "tchibo", "adac", "rossmann", "otto", "zalando", "temu", "shein"]

    /// Where a brand really sends from: its own name as the domain (instagram.com, paypal.de, amazon.co.uk),
    /// or these other domains of its own, written as the domain's name ("facebookmail") or whole ("live.com").
    /// A domain that only has the name in it (instagram-help.com, paypal-secure.net) is not the brand's.
    static let home: [String: [String]] = [
        "dhl": ["dhl", "deutschepost"], "dpd": ["dpd"], "ups": ["ups"], "fedex": ["fedex"],
        "telekom": ["telekom", "t-online"], "vodafone": ["vodafone"], "o2": ["o2online", "o2", "telefonica"],
        "microsoft": ["microsoft", "office", "office365", "live.com", "outlook", "xbox", "microsoftonline", "microsoftrewards",
                      "microsoftstore", "msn", "bing", "skype"],
        "outlook": ["microsoft", "outlook", "live.com"],
        "apple": ["apple", "icloud", "itunes"], "icloud": ["apple", "icloud"],
        "google": ["google", "gmail", "googlemail", "youtube"], "gmail": ["google", "gmail", "googlemail"],
        "instagram": ["instagram", "facebookmail", "meta", "fb"], "facebook": ["facebook", "facebookmail", "meta", "fb"],
        "whatsapp": ["whatsapp", "facebookmail", "meta"], "linkedin": ["linkedin"],
        "deutsche bank": ["deutsche-bank", "db"], "ing": ["ing", "ing-diba"], "volksbank": ["vr", "volksbank", "vrbank"],
        "finanzamt": ["elster", "finanzamt"], "elster": ["elster"],
        "dropbox": ["dropbox", "dropboxmail"], "docusign": ["docusign"], "netflix": ["netflix"],
        "aldi": ["aldi"], "media markt": ["mediamarkt"], "saturn": ["saturn", "mediamarkt"],
        "temu": ["temu", "temuemail"], "shein": ["shein", "sheinemail"],
    ]

    /// Brands with a domain per region or branch: sparkasse-hannover.de, volksbank-mittelhessen.de, aldi-sued.de.
    static let branches: [String: [String]] = [
        "sparkasse": ["sparkasse-", "ksk-", "spk-"], "volksbank": ["volksbank-", "vrbank-", "vr-"], "aldi": ["aldi-"],
    ]

    /// `site` (a registrable domain, as Leaks.site gives it) is one of the brand's own.
    static func sendsFrom(_ brand: String, site: String) -> Bool {
        let labels = site.split(separator: ".").map(String.init)
        // The domain's name: its first label (paypal.de, amazon.co.uk), or the one before the ending when
        // Leaks.site kept a subdomain because the name is short (info.o2.de).
        let names = Set([labels.first, labels.count >= 3 ? labels[labels.count - 2] : nil].compactMap { $0 })
        let own = (home[brand] ?? []) + [brand.replacingOccurrences(of: " ", with: "")]
        return !names.isDisjoint(with: own) || own.contains(site)
            || (branches[brand] ?? []).contains { b in names.contains { $0.hasPrefix(b) } }
    }

    /// Two or three letters ("ups", "o2", "ing"): a sign only as the name's first word, not inside a sentence-like name.
    static func wears(_ brand: String, _ name: String) -> Bool {
        let word = #"\b\#(NSRegularExpression.escapedPattern(for: brand))\b"#
        return name.range(of: brand.count <= 3 ? "^" + word : word, options: .regularExpression) != nil
    }

    public static func check(from: Address, html: String?, text: String) -> [String] {
        var signs: [String] = []
        let senderSite = Leaks.site(from.email)
        let name = from.name.lowercased()

        // "service@paypal.com" <x@elsewhere.example>
        if let shown = name.range(of: #"[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}"#, options: .regularExpression),
           Leaks.site(String(name[shown])) != senderSite {
            signs.append("The name shows the address \(name[shown]), but the mail comes from \(from.email).")
        }
        // "PayPal Security" <x@elsewhere.example>
        for brand in brands where wears(brand, name) {
            let email = from.email.lowercased()
            // Hide My Email: no-reply_at_revolut_com_abc@privaterelay.appleid.com came from revolut.com.
            let relay = email.components(separatedBy: "_at_").dropFirst().first?.split(separator: "@").first?
                .split(separator: "_").map(String.init) ?? []
            let relayed = [2, 3, 4].contains { n in relay.count >= n && sendsFrom(brand, site: Leaks.site("x@" + relay.prefix(n).joined(separator: "."))) }
            if !sendsFrom(brand, site: senderSite) && !relayed {
                signs.append("It's signed \u{201C}\(from.name)\u{201D}, but comes from \(senderSite), not from \(brand.capitalized).")
                break
            }
        }
        // Links that say one place and go to another; odd hosts.
        var seen = Set<String>()
        for link in links(in: html ?? "") {
            guard let host = link.href.host?.lowercased(), seen.insert(host + link.text).inserted else { continue }
            if host.hasPrefix("xn--") || host.contains(".xn--") {
                signs.append("A link goes to \(host), an address written in look-alike letters.")
            } else if host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil {
                signs.append("A link goes to a bare number address (\(host)) instead of a name.")
            } else if let shown = shownSite(link.text), shown != Leaks.site("x@" + host) {
                signs.append("A link reads \u{201C}\(link.text)\u{201D} but goes to \(host).")
            }
            if signs.count >= 4 { break }
        }
        return signs
    }

    /// <a href="…">text</a> pairs, text without tags.
    static func links(in html: String) -> [(href: URL, text: String)] {
        guard let re = try? NSRegularExpression(pattern: #"<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#,
                                                options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: min(ns.length, 400_000))).compactMap { m in
            let href = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
            guard let url = URL(string: href.trimmingCharacters(in: .whitespaces)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            let text = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (url, text)
        }
    }

    /// The site a link's text names, when the text is an address ("paypal.com/login", "https://…").
    static func shownSite(_ text: String) -> String? {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.contains(" "), let m = t.range(of: #"^(https?://)?(www\.)?([a-z0-9-]+\.)+[a-z]{2,}(/|$)"#, options: .regularExpression) else { return nil }
        let host = String(t[m]).replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return Leaks.site("x@" + host)
    }
}
