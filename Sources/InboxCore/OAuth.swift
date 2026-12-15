import CryptoKit
import Foundation

/// A provider's own sign-in (OAuth 2 with PKCE) for the mail it serves, the only way some let a
/// mail app in. Each needs an app registration: the built-in one, or another named in the app's
/// Info.plist; with neither, Inbox doesn't offer that sign-in. The refresh token sits in the keychain where an app
/// password would; access tokens live an hour, in memory only. Another provider is one more
/// `static let` here, in `all`.
public struct OAuth: Sendable {
    public let id: String
    public let name: String
    /// Where /authorize and /token live.
    let endpoint: String
    let scopes: String
    let clientIDKey: String
    /// The app registration both apps ship with, unless Info.plist names another.
    let builtInClientID: String?
    /// Providers (Provider.id) whose addresses always sign in this way.
    let providerIDs: [String]
    /// MX hosts that give away a domain this provider serves (a company's own domain).
    let mxSuffixes: [String]
    /// The account, with its servers, for the address that signed in.
    let account: @Sendable (String) -> Account

    /// Microsoft Entra, "personal and work accounts", a public client with the redirect below
    /// under "Mobile and desktop applications". Outlook.com and Microsoft 365 share the servers.
    public static let microsoft = OAuth(
        id: "microsoft", name: "Microsoft", endpoint: "https://login.microsoftonline.com/common/oauth2/v2.0/",
        scopes: "offline_access openid email https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send",
        clientIDKey: "InboxMicrosoftClientID", builtInClientID: "f1027c76-203c-4f6a-b684-d1e350ce1b5e", providerIDs: ["outlook"],
        mxSuffixes: ["mail.protection.outlook.com", "mx.microsoft"],
        account: { Account(email: $0, provider: .outlook, smtpHost: "smtp.office365.com", smtpPort: 587, oauth: "microsoft") })

    public static let all = [microsoft]

    /// Caught by the sign-in sheet, never opened.
    public static let callbackScheme = "io.github.smallfry132.inbox"
    static let redirect = callbackScheme + "://oauth"

    public var clientID: String? {
        (Bundle.main.object(forInfoDictionaryKey: clientIDKey) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? builtInClientID
    }

    /// The sign-in for a provider's addresses (Outlook.com), if this copy of Inbox has one.
    public static func forProvider(_ providerID: String) -> OAuth? {
        all.first { $0.providerIDs.contains(providerID) && $0.clientID != nil }
    }

    /// The sign-in for a domain whose mail servers (MX) are a provider's, if this copy has one.
    public static func forMX(_ hosts: [String]) -> OAuth? {
        all.first { o in o.clientID != nil && o.serves(hosts) }
    }

    func serves(_ hosts: [String]) -> Bool {
        hosts.contains { host in mxSuffixes.contains { host == $0 || host.hasSuffix("." + $0) } }
    }

    /// One sign-in: the page to show, and what's needed to finish it.
    public struct SignIn: Sendable {
        public let url: URL
        let clientID: String
        let verifier: String
        let state: String
    }

    /// `address`, if typed already, fills in the provider's page.
    public func start(clientID: String, address: String = "") -> SignIn {
        let verifier = Self.random()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.random()
        var c = URLComponents(string: endpoint + "authorize")!
        c.queryItems = [.init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
                        .init(name: "redirect_uri", value: Self.redirect), .init(name: "scope", value: scopes),
                        .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
                        .init(name: "state", value: state), .init(name: "prompt", value: "select_account")]
        if address.contains("@") { c.queryItems!.append(.init(name: "login_hint", value: address.trimmingCharacters(in: .whitespaces))) }
        return SignIn(url: c.url!, clientID: clientID, verifier: verifier, state: state)
    }

    /// The page came back to the redirect: trades its code for tokens. Returns the account and
    /// the refresh token, which is what Inbox keeps. The account is the address typed, if one was:
    /// the token's (a work account's sign-in name, an Outlook.com account's first address) may not
    /// be the one mail goes out from. It signs in as the token's address, the mailbox it's for.
    public func finish(_ signIn: SignIn, callback: URL, address: String = "") async throws -> (account: Account, refreshToken: String) {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if let error = value("error_description") ?? value("error") { throw failure(error) }
        guard value("state") == signIn.state, let code = value("code") else { throw failure("The sign-in page came back without a code.") }
        let t = try await token(["client_id": signIn.clientID, "grant_type": "authorization_code", "code": code,
                                 "redirect_uri": Self.redirect, "code_verifier": signIn.verifier, "scope": scopes])
        guard let refresh = t.refresh_token, let email = t.id_token.flatMap(Self.address) else {
            throw failure("\(name) didn't say which address signed in.")
        }
        let typed = address.trimmingCharacters(in: .whitespaces)
        var account = account(typed.contains("@") ? typed : email)
        account.username = email
        await Self.cache.keep(account.id, access: t.access_token, expires: t.expires_in, refresh: refresh)
        return (account, refresh)
    }

    /// The whole sign-in, for adding an account or signing in to one again: the provider's page,
    /// shown by `authenticate` (the app's web authentication session, callback URL back), then the tokens.
    @MainActor public func signIn(address: String, authenticate: (URL) async throws -> URL) async throws -> (account: Account, refreshToken: String) {
        guard let clientID else { throw failure("This copy of Inbox has no \(name) sign-in.") }
        let s = start(clientID: clientID, address: address)
        return try await finish(s, callback: authenticate(s.url), address: address)
    }

    /// Signing in to an account again: its new refresh token, if the same address signed in as when
    /// it was added (its username; the typed address is the account's either way).
    /// Another address's token would quietly turn this account into that one.
    public static func refreshToken(for account: Account, from signIn: (account: Account, refreshToken: String)) throws -> String {
        guard signIn.account.username.lowercased() == account.username.lowercased() else {
            throw Failure(text: "That was a different address. Sign in again with this account's address.")
        }
        return signIn.refreshToken
    }

    /// A valid access token for an OAuth account, refreshed when it's within five minutes of running
    /// out. The provider may hand back a new refresh token; it replaces the old one in the keychain.
    public static func accessToken(for account: Account, refreshToken: String) async throws -> String {
        guard let o = all.first(where: { $0.id == account.oauth }) else { throw Failure(text: "Unknown sign-in for \(account.email).") }
        if let fresh = await cache.access(account.id) { return fresh }
        guard let clientID = o.clientID else { throw o.failure("This copy of Inbox has no \(o.name) sign-in.") }
        return try await cache.fresh(account.id, refreshToken: refreshToken) { old in
            try await o.token(["client_id": clientID, "grant_type": "refresh_token", "scope": o.scopes, "refresh_token": old])
        }
    }

    /// A removed account's tokens, so nothing renews them or puts one back in the keychain.
    public static func forget(_ account: String) async { await cache.forget(account) }

    /// An access token the server refused may only be stale (revoked early): the next sign-in
    /// fetches a fresh one. The refresh token stays, and so does a newer access token.
    public static func dropAccessToken(_ account: String, token: String) async { await cache.dropAccess(account, token) }

    /// How a log shows an error in public: a provider's own text can name the signed-in user, so of
    /// that only its code (the full text goes in privately).
    public static func loggable(_ error: Error) -> String {
        (error as? Failure).map { "OAuth.Failure(\($0.code))" } ?? String(describing: error)
    }

    public struct Failure: LocalizedError, Equatable {
        let text: String
        /// The provider no longer takes the refresh token (run out, revoked, needs MFA again):
        /// only signing in again helps.
        public var signInAgain = false
        /// The provider's error and AADSTS number, without its text.
        var code = ""
        public var errorDescription: String? { text }
    }

    func failure(_ text: String) -> Failure { Failure(text: "\(name) sign-in: \(text)") }

    // MARK: -

    struct Token: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let id_token: String?
    }

    func token(_ form: [String: String]) async throws -> Token {
        var request = URLRequest(url: URL(string: endpoint + "token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // Only unreserved characters stay as they are: "+", "&" and "=" mean something in a form.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain)!)" }
            .joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw refusal(data) }
        return try JSONDecoder().decode(Token.self, from: data)
    }

    /// A token endpoint's error answer (RFC 6749 §5.2).
    func refusal(_ data: Data) -> Failure {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // The first line is the reason; the rest are trace and correlation ids.
        let said = (json?["error_description"] as? String)?.components(separatedBy: .newlines).first
        var f = failure(said ?? "the token request failed.")
        f.signInAgain = ["invalid_grant", "interaction_required"].contains(json?["error"] as? String ?? "")
        f.code = [json?["error"] as? String, said?.range(of: #"AADSTS\d+"#, options: .regularExpression).map { String(said![$0]) }]
            .compactMap { $0 }.joined(separator: " ")
        return f
    }

    /// The address in an ID token: "email", else the sign-in name (work accounts).
    /// Not verified: it came straight from the provider over TLS, in answer to our own request.
    static func address(_ idToken: String) -> String? {
        let parts = idToken.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = (claims["email"] ?? claims["preferred_username"]) as? String, email.contains("@") else { return nil }
        return email.lowercased()
    }

    static func random() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static let cache = Cache()

    actor Cache {
        private var tokens: [String: (access: String, until: Date, refresh: String?)] = [:]
        /// Counts an account's removals: a refresh under way then keeps nothing.
        private var generation: [String: Int] = [:]
        /// The refresh under way per account, shared by everyone asking meanwhile (watcher, refresh,
        /// sync): one /token call, and a rotated refresh token can't race another.
        private var running: [String: Task<Token, Error>] = [:]

        func access(_ account: String) -> String? {
            tokens[account].flatMap { $0.until > Date() ? $0.access : nil }
        }

        func refresh(_ account: String) -> String? { tokens[account]?.refresh }

        func forget(_ account: String) {
            tokens[account] = nil
            running[account] = nil
            generation[account, default: 0] += 1
        }

        func dropAccess(_ account: String, _ token: String) {
            if tokens[account]?.access == token { tokens[account]?.until = .distantPast }
        }

        /// A new access token from `fetch` (given the refresh token to use). The rotated refresh token
        /// goes to the keychain, unless the account was removed meanwhile: that would bring its item back.
        func fresh(_ account: String, refreshToken: String, fetch: @escaping @Sendable (String) async throws -> Token) async throws -> String {
            if let fresh = access(account) { return fresh }
            if let under = running[account] { return try await under.value.access_token }
            let started = generation[account, default: 0]
            let old = tokens[account]?.refresh ?? refreshToken
            let task = Task { try await fetch(old) }
            running[account] = task
            defer { if generation[account, default: 0] == started { running[account] = nil } }
            let t = try await task.value
            guard generation[account, default: 0] == started else { return t.access_token }
            if let new = t.refresh_token, new != old { try? Keychain.save(new, for: account) }
            keep(account, access: t.access_token, expires: t.expires_in, refresh: t.refresh_token)
            return t.access_token
        }

        func keep(_ account: String, access: String, expires: Int, refresh: String?) {
            tokens[account] = (access, Date().addingTimeInterval(TimeInterval(expires - 300)), refresh ?? tokens[account]?.refresh)
        }
    }
}

/// Whether a failed sign-in is passing, worth one more try at once, or refused for good, so nothing
/// should try again until the account signs in again (OAuth) or gets a new app password. An OAuth
/// refusal counts only once a freshly fetched token is refused as well: an access token can be
/// withdrawn early while the refresh token still works. Both apps keep one of these.
public struct SignInRefusals: Sendable {
    public enum Verdict: Equatable, Sendable {
        /// A bad moment (a dropped connection, Exchange's "authenticated but not connected").
        case passing
        /// Drop the access token and sign in again at once.
        case retry
        case forGood
    }

    /// OAuth accounts whose access token was refused and dropped: that token. Another connection
    /// refused with it too (watcher and refresh after a wake) isn't the fresh token being refused.
    private var dropped: [String: String] = [:]
    /// Accounts whose sign-in is refused for good: an OAuth one shows Sign in again.
    public var refused: Set<String> = []

    public init() {}

    /// `token`: what the refused sign-in used.
    public mutating func judge(_ account: Account, _ error: Error, token: String) -> Verdict {
        guard IMAPError.refusesSignIn(error) else { return .passing }
        if account.oauth != nil, !(error is OAuth.Failure), dropped[account.id].map({ $0 == token }) ?? true {
            dropped[account.id] = token
            return .retry
        }
        refused.insert(account.id)
        return .forGood
    }

    /// The account signed in: refusals start over.
    public mutating func signedIn(_ id: String) {
        dropped[id] = nil
        refused.remove(id)
    }

    /// What the account says once its sign-in is refused for good; for OAuth with what the server
    /// said, which may be another reason (IMAP turned off for the mailbox looks the same to Inbox).
    public static func text(_ account: Account, _ error: Error) -> String {
        guard account.oauth != nil else { return error.localizedDescription }
        let said = if case SMTPError.rejected(let code, let text) = error { "\(code) \(text)" } else { error.localizedDescription }
        let local = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
        return local("This sign-in has run out or was withdrawn. Sign in again to go on.") + "\n" + local(said)
    }
}

extension IMAPClient {
    /// SASL XOAUTH2, as Google and Microsoft take it over IMAP and SMTP.
    static func xoauth2(user: String, token: String) -> String {
        Data("user=\(user)\u{1}auth=Bearer \(token)\u{1}\u{1}".utf8).base64EncodedString()
    }
}
