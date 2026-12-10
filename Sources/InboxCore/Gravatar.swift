import Foundation
import CryptoKit

/// A sender's picture from Gravatar, only when you turn it on: asking sends Gravatar a hash
/// (SHA-256) of the sender's address. d=404 means no picture rather than a made-up one.
public enum Gravatar {
    public static func url(for email: String, size: Int) -> URL? {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard address.contains("@") else { return nil }
        let hash = SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL(string: "https://gravatar.com/avatar/\(hash)?s=\(size)&d=404")
    }
}
