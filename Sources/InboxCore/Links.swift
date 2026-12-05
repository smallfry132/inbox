import Foundation

/// Links from mail, made quiet before they open: the tracking parameters
/// marketing tools add, taken off (as Search does).
public enum LinkCleaner {
    static let exact: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "igshid", "twclid", "ttclid",
                                     "mc_eid", "mc_cid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
                                     "mkt_tok", "oly_anon_id", "oly_enc_id", "vero_id", "vero_conv", "_openstat", "s_cid", "ref_src", "spm"]
    static let prefixes = ["utm_", "pk_", "mtm_", "ga_"]

    /// A signature covers the whole query: taking anything off breaks the link (S3, Google Cloud, CloudFront…).
    static let signed: Set<String> = ["signature", "sig", "x-amz-signature", "x-goog-signature", "hmac", "expires", "key-pair-id", "policy"]

    public static func clean(_ url: URL) -> URL {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.percentEncodedQueryItems, !items.isEmpty,
              !items.contains(where: { signed.contains($0.name.lowercased()) }) else { return url }
        // Percent-encoded as written: what stays is byte for byte what the sender sent.
        let kept = items.filter { item in
            let name = (item.name.removingPercentEncoding ?? item.name).lowercased()
            return !exact.contains(name) && !prefixes.contains { name.hasPrefix($0) }
        }
        guard kept.count != items.count else { return url }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.url ?? url
    }
}

/// A mailto: link (RFC 6068), for compose.
public struct Mailto: Equatable, Sendable {
    public var to: [Address] = []
    public var cc: [Address] = []
    public var bcc: [Address] = []
    public var subject = ""
    public var body = ""

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "mailto" else { return nil }
        let s = url.absoluteString.dropFirst("mailto:".count)
        let q = s.firstIndex(of: "?")
        let path = q.map { String(s[..<$0]) } ?? String(s)
        to = Self.addresses(path.removingPercentEncoding ?? path)
        if let q {
            for pair in s[s.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                // "+" is a plus here, not a space (RFC 6068 §5).
                let value = kv[1].removingPercentEncoding ?? kv[1]
                switch kv[0].lowercased() {
                case "to": to += Self.addresses(value)
                case "cc": cc += Self.addresses(value)
                case "bcc": bcc += Self.addresses(value)
                case "subject": subject = Self.oneLine(value)
                case "body": body = value
                default: break   // other headers a link could set (In-Reply-To, From…) are ignored on purpose
                }
            }
        }
    }

    static func addresses(_ s: String) -> [Address] { AddressList.parse(s) }
    static func oneLine(_ s: String) -> String { s.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ") }
}
