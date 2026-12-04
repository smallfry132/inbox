import Foundation

/// Which of your addresses a mail came to, and who writes to each one:
/// with Hide My Email, one alias per site, so a stranger writing to the
/// alias you gave one shop means that shop's list got out.
public enum Leaks {
    /// Hide My Email and Sign in with Apple hand out addresses at these.
    static let relayDomains = ["icloud.com", "me.com", "mac.com", "privaterelay.appleid.com"]

    public static func isRelay(_ email: String) -> Bool {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        return relayDomains.contains(domain)
    }

    /// The address it was sent to that's yours: your own, else an Apple
    /// relay address, else one at your domain, else the only one in To.
    public static func receivedAt(_ m: MessageSummary, me: String) -> String? {
        let to = m.to.map { $0.email.lowercased() }.filter { !$0.isEmpty }
        let me = me.lowercased()
        let myDomain = me.split(separator: "@").last.map(String.init) ?? ""
        if let relay = to.first(where: { $0 != me && isRelay($0) }) { return relay }
        if to.contains(me) { return me }
        if let mine = to.first(where: { $0.hasSuffix("@" + myDomain) }) { return mine }
        return to.count == 1 ? to[0] : nil
    }

    /// "news.shop.example.com" → "example.com": senders count by the site, not the server.
    public static func site(_ email: String) -> String {
        let host = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        let labels = host.split(separator: ".")
        // shortcut: two labels, or three for "co.uk"-style endings; a public-suffix list would be exact.
        let short = labels.count >= 2 && labels[labels.count - 2].count <= 3 && labels.last!.count == 2
        return labels.suffix(short ? 3 : 2).joined(separator: ".")
    }

    public struct Report: Identifiable, Equatable, Sendable {
        public var id: String { address }
        public var address: String
        public var count: Int
        public var firstSeen: Date
        /// The site that wrote first: who you probably gave the address to.
        public var firstSite: String
        /// Every site that wrote, with how many mails and since when, first first.
        public var sites: [(site: String, count: Int, since: Date)]
        /// Sites other than the first: worth a look for a one-site alias.
        public var others: Int { max(0, sites.count - 1) }
        public var relay: Bool

        public static func == (a: Report, b: Report) -> Bool { a.address == b.address && a.count == b.count && a.sites.count == b.sites.count }
    }

    /// One report per address mail came to, aliases with strangers first.
    public static func report(_ messages: [MessageSummary], me: (String) -> String?) -> [Report] {
        var by: [String: [MessageSummary]] = [:]
        for m in messages {
            guard let mine = me(m.accountID), let at = receivedAt(m, me: mine), m.from.email.lowercased() != mine.lowercased() else { continue }
            by[at, default: []].append(m)
        }
        return by.map { address, mails in
            let sorted = mails.sorted { $0.date < $1.date }
            var sites: [String: (count: Int, since: Date)] = [:]
            for m in sorted {
                let s = site(m.from.email)
                sites[s] = ((sites[s]?.count ?? 0) + 1, sites[s]?.since ?? m.date)
            }
            let list = sites.map { (site: $0.key, count: $0.value.count, since: $0.value.since) }.sorted { $0.since < $1.since }
            return Report(address: address, count: mails.count, firstSeen: sorted[0].date, firstSite: list[0].site, sites: list, relay: isRelay(address))
        }
        .sorted { ($0.relay && $0.others > 0 ? 0 : 1, -$0.others, -$0.count) < ($1.relay && $1.others > 0 ? 0 : 1, -$1.others, -$1.count) }
    }
}

/// Whose website icon may stand for a sender: a company's own domain,
/// never a mail provider's (a Gmail address is a person, not Google).
public enum SenderSite {
    static let providers: Set<String> = [
        "gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com", "appleid.com", "outlook.com", "hotmail.com",
        "live.com", "msn.com", "yahoo.com", "ymail.com", "aol.com", "yandex.ru", "yandex.com", "ya.ru", "mail.ru", "gmx.de", "gmx.net",
        "gmx.com", "web.de", "t-online.de", "proton.me", "protonmail.com", "pm.me", "fastmail.com", "zoho.com", "hey.com", "tutanota.com",
    ]

    public static func of(_ email: String) -> String? {
        let site = Leaks.site(email)
        guard site.contains("."), !providers.contains(site),
              !site.hasPrefix("hotmail."), !site.hasPrefix("yahoo."), !site.hasPrefix("outlook.") else { return nil }
        return site
    }
}
