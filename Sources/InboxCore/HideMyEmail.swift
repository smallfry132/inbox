import Foundation

/// iCloud's Hide My Email writes the real sender into the relay address it forwards from:
/// "support_at_example_com_ab12cd@icloud.com" (or @privaterelay.appleid.com) came from support@example.com.
public enum HideMyEmail {
    static let relayDomains: Set<String> = ["icloud.com", "privaterelay.appleid.com"]

    /// The real sender of a relay address; nil for any other address. Read from the address alone, so it
    /// works for mails kept without their authentication results too.
    public static func sender(of relay: String) -> String? {
        let parts = relay.lowercased().split(separator: "@", maxSplits: 1)
        guard parts.count == 2, relayDomains.contains(String(parts[1])),
              let at = parts[0].range(of: "_at_") else { return nil }
        let user = parts[0][..<at.lowerBound]
        // Domain labels, then Apple's code last: "example_com_ab12cd" → example.com. Domains have no "_".
        var labels = parts[0][at.upperBound...].split(separator: "_")
        guard !user.isEmpty, labels.count >= 3 else { return nil }
        labels.removeLast()
        return "\(user)@\(labels.joined(separator: "."))"
    }
}
