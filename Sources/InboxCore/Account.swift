import Foundation
import Security

/// An account as Inbox keeps it: never the password, which lives in the
/// keychain under the same id.
public struct Account: Codable, Identifiable, Equatable, Sendable {
    public var id: String { email }
    public var email: String
    public var providerID: String
    public var imapHost: String
    public var imapPort: Int
    public var smtpHost: String
    public var smtpPort: Int

    public init(email: String, provider: Provider) {
        self.email = email.lowercased()
        providerID = provider.id
        imapHost = provider.imapHost
        imapPort = provider.imapPort
        smtpHost = provider.smtpHost
        smtpPort = provider.smtpPort
    }

    public var provider: Provider {
        Provider.known.first { $0.id == providerID } ?? Provider.detect(email)!
    }
}

/// App passwords in the login keychain, as generic passwords tagged "Inbox".
public enum Keychain {
    static let service = "Inbox"

    public static func save(_ password: String, for account: String) throws {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public static func password(for account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(for account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service,
                       kSecAttrAccount as String: account] as CFDictionary)
    }

    public struct KeychainError: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? {
            "The keychain refused to save the password (\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))."
        }
    }
}
