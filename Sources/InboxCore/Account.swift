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
    /// What the server wants at LOGIN: the address for the big providers,
    /// often a bare user name on a self-hosted server.
    public var username: String
    public var security: ConnectionSecurity

    public init(email: String, provider: Provider, username: String? = nil,
                imapHost: String? = nil, imapPort: Int? = nil, security: ConnectionSecurity = .tls,
                smtpHost: String? = nil, smtpPort: Int? = nil) {
        self.email = email.lowercased()
        providerID = provider.id
        self.imapHost = imapHost ?? provider.imapHost
        self.imapPort = imapPort ?? provider.imapPort
        self.smtpHost = smtpHost ?? provider.smtpHost
        self.smtpPort = smtpPort ?? provider.smtpPort
        let user = username?.trimmingCharacters(in: .whitespaces) ?? ""
        self.username = user.isEmpty ? self.email : user
        self.security = security
    }

    // Accounts saved by 0.1.0 have no username or security; they were the address and TLS.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = try c.decode(String.self, forKey: .email)
        providerID = try c.decode(String.self, forKey: .providerID)
        imapHost = try c.decode(String.self, forKey: .imapHost)
        imapPort = try c.decode(Int.self, forKey: .imapPort)
        smtpHost = try c.decode(String.self, forKey: .smtpHost)
        smtpPort = try c.decode(Int.self, forKey: .smtpPort)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? email
        security = try c.decodeIfPresent(ConnectionSecurity.self, forKey: .security) ?? .tls
    }

    public func client() -> IMAPClient {
        IMAPClient(host: imapHost, port: imapPort, security: security)
    }

    /// 465 is TLS from the first byte; 587 and the rest upgrade with STARTTLS.
    public var smtpSecurity: ConnectionSecurity { smtpPort == 465 ? .tls : .starttls }

    public func smtpClient() -> SMTPClient {
        SMTPClient(host: smtpHost, port: smtpPort, security: smtpSecurity)
    }

    /// Gmail and Outlook file what's sent through SMTP in Sent themselves;
    /// the others don't, so Inbox appends a copy.
    public var serverKeepsSentCopy: Bool { ["gmail", "outlook"].contains(providerID) }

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
