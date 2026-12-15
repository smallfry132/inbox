import CryptoKit
import Foundation
import Testing
@testable import InboxCore

@Suite struct OAuthTests {
    static let sasl = IMAPClient.xoauth2(user: "me@outlook.com", token: "tok")

    @Test func saslIsUserThenBearer() {
        #expect(String(decoding: Data(base64Encoded: Self.sasl)!, as: UTF8.self) == "user=me@outlook.com\u{1}auth=Bearer tok\u{1}\u{1}")
    }

    @Test func imapSignsInWithTheToken() async throws {
        let server = FakeServer { $0.hasPrefix("A1 AUTHENTICATE XOAUTH2 ") ? ["A1 OK AUTHENTICATE completed."] : [] }
        let client = IMAPClient(host: "t", port: 0, oauth: true)
        try await client.start(server)
        try await client.login(user: "me@outlook.com", password: "tok")
        #expect(server.written == ["A1 AUTHENTICATE XOAUTH2 \(Self.sasl)"])
    }

    @Test func imapRefusalEndsInsteadOfHanging() async throws {
        let server = FakeServer { line in
            switch line {
            case _ where line.hasPrefix("A1 AUTHENTICATE"): return ["+ eyJzdGF0dXMiOiI0MDAifQ=="]
            case "": return ["A1 NO AUTHENTICATE failed."]
            default: return []
            }
        }
        let client = IMAPClient(host: "t", port: 0, oauth: true)
        try await client.start(server)
        await #expect(throws: IMAPError.refused("NO AUTHENTICATE failed.")) { try await client.login(user: "me@outlook.com", password: "old") }
    }

    @Test func smtpSignsInWithTheTokenAndExplainsATurnedOffMailbox() async throws {
        let ok = FakeServer(greeting: "220 ready") { line in
            line.hasPrefix("EHLO") ? ["250-smtp", "250 AUTH LOGIN XOAUTH2"] : line.hasPrefix("AUTH XOAUTH2 ") ? ["235 2.7.0 Authentication successful"] : []
        }
        let client = SMTPClient(host: "t", port: 0, security: .tls, oauth: true)
        try await client.start(ok)
        try await client.login(user: "me@outlook.com", password: "tok")
        #expect(ok.written.last == "AUTH XOAUTH2 \(Self.sasl)")

        let off = FakeServer(greeting: "220 ready") { line in
            switch line {
            case _ where line.hasPrefix("EHLO"): return ["250 AUTH XOAUTH2"]
            case _ where line.hasPrefix("AUTH"): return ["334 eyJzdGF0dXMiOiI1MzUifQ=="]
            case "": return ["535 5.7.139 Authentication unsuccessful, SmtpClientAuthentication is disabled for the Tenant."]
            default: return []
            }
        }
        let refused = SMTPClient(host: "t", port: 0, security: .tls, oauth: true)
        try await refused.start(off)
        do {
            try await refused.login(user: "me@contoso.com", password: "tok")
            Issue.record("signed in")
        } catch {
            #expect(error.localizedDescription.contains("SMTP AUTH"))
        }
    }

    @Test func addressFromTheIDToken() {
        func token(_ claims: String) -> String {
            "x." + OAuth.base64URL(Data(claims.utf8)) + ".sig"
        }
        #expect(OAuth.address(token(#"{"email":"Me@Outlook.com","preferred_username":"+4915112345678"}"#)) == "me@outlook.com")
        #expect(OAuth.address(token(#"{"preferred_username":"anna@contoso.com"}"#)) == "anna@contoso.com")
        #expect(OAuth.address(token(#"{"preferred_username":"+4915112345678"}"#)) == nil)
        #expect(OAuth.address("not a token") == nil)
    }

    @Test func signInPageAsksForMailWithPKCE() throws {
        let s = OAuth.microsoft.start(clientID: "abc", address: "anna@contoso.com")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: s.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["client_id"] == "abc")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == OAuth.base64URL(Data(SHA256.hash(data: Data(s.verifier.utf8)))))
        #expect(items["scope"]!.contains("IMAP.AccessAsUser.All"))
        #expect(items["redirect_uri"] == "io.github.smallfry132.inbox://oauth")
        #expect(items["login_hint"] == "anna@contoso.com")
    }

    @Test func finishRefusesAForeignState() async {
        let s = OAuth.microsoft.start(clientID: "abc")
        await #expect(throws: OAuth.Failure.self) {
            try await OAuth.microsoft.finish(s, callback: URL(string: "io.github.smallfry132.inbox://oauth?code=x&state=other")!)
        }
    }

    @Test func accountsSavedBeforeKeepPasswords() throws {
        let old = #"{"email":"a@b.de","providerID":"custom","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":465}"#
        #expect(try JSONDecoder().decode(Account.self, from: Data(old.utf8)).oauth == nil)
        let ms = OAuth.microsoft.account("anna@contoso.com")
        #expect(ms.oauth == "microsoft" && ms.smtpHost == "smtp.office365.com" && ms.serverKeepsSentCopy)
        #expect(try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(ms)) == ms)
        // The first test build saved `"oauth": true`; that used to drop every account at launch.
        let bool = #"[{"email":"me@outlook.com","providerID":"outlook","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":587,"oauth":true},"#
            + #"{"email":"a@b.de","providerID":"custom","imapHost":"i","imapPort":993,"smtpHost":"s","smtpPort":465,"oauth":7}]"#
        #expect(try JSONDecoder().decode([Account].self, from: Data(bool.utf8)).map(\.oauth) == ["microsoft", nil])
    }

    @Test func removedAccountsTokensAreForgotten() async {
        await OAuth.cache.keep("gone@outlook.com", access: "a", expires: 3600, refresh: "r")
        await OAuth.forget("gone@outlook.com")
        #expect(await OAuth.cache.access("gone@outlook.com") == nil)
        #expect(await OAuth.cache.refresh("gone@outlook.com") == nil)
    }

    @Test func exchangesMailboxlessSignInIsExplained() {
        let said = IMAPError.rejected("NO User is authenticated but not connected.").localizedDescription
        #expect(said.contains("no mailbox"))
    }

    /// The whole way against Outlook: a refresh token in, mail headers and an SMTP sign-in out.
    /// INBOX_NETWORK_TESTS=1 INBOX_MS_REFRESH_TOKEN=… swift test --filter realOutlook; sends nothing.
    /// A rotated refresh token is printed to stdout as `NEW_REFRESH_TOKEN …`, for the caller to store.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["INBOX_NETWORK_TESTS"] == "1"
                   && ProcessInfo.processInfo.environment["INBOX_MS_REFRESH_TOKEN"] != nil))
    func realOutlook() async throws {
        let env = ProcessInfo.processInfo.environment
        let o = OAuth.microsoft
        let t = try await o.token(["client_id": env["INBOX_MS_CLIENT_ID"] ?? "f1027c76-203c-4f6a-b684-d1e350ce1b5e",
                                   "grant_type": "refresh_token", "scope": o.scopes, "refresh_token": env["INBOX_MS_REFRESH_TOKEN"]!])
        if let new = t.refresh_token { print("NEW_REFRESH_TOKEN", new) }
        let email = try #require(t.id_token.flatMap(OAuth.address) ?? env["INBOX_MS_EMAIL"])
        let account = o.account(email)
        let imap = account.client()
        try await imap.connect()
        try await imap.login(user: account.username, password: t.access_token)
        let folders = try await imap.folders(account: account.id)
        print("folders:", folders.map { "\($0.name)=\($0.role?.rawValue ?? "-")" })
        #expect(folders.contains { $0.role == .inbox && $0.name == "INBOX" })
        let count = try await imap.select("INBOX")
        print("INBOX holds", count)
        let list = try await imap.fetchRecent(count: 3, total: count, accountID: account.id)
        print("fetched", list.count, "headers")
        #expect(count == 0 || !list.isEmpty)
        await imap.logout()
        let smtp = account.smtpClient()
        try await smtp.connect()
        try await smtp.login(user: account.username, password: t.access_token)
        await smtp.quit()
    }

    @Test func mailServersGiveAwayMicrosoft365() {
        #expect(OAuth.microsoft.serves(["contoso-com.mail.protection.outlook.com"]))
        #expect(OAuth.microsoft.serves(["contoso-com.l-v1.mx.microsoft"]))
        #expect(!OAuth.microsoft.serves(["mx.contoso.com", "aspmx.l.google.com"]))
        #expect(!OAuth.microsoft.serves(["evil-mx.microsoft.example.com", "notmail.protection.outlook.com.evil"]))
    }

    /// No Info.plist key here (the test runner's bundle): the built-in registration, so both apps offer it.
    @Test func microsoftIsOfferedWithTheBuiltInRegistration() {
        #expect(OAuth.microsoft.clientID == "f1027c76-203c-4f6a-b684-d1e350ce1b5e")
        #expect(OAuth.forProvider("outlook")?.id == "microsoft")
        #expect(OAuth.forProvider("gmail") == nil)
        #expect(OAuth.forMX(["contoso-com.mail.protection.outlook.com"])?.id == "microsoft")
        #expect(OAuth.forMX(["aspmx.l.google.com"]) == nil)
    }

    @Test func mxRecordData() {
        // preference 10, then "mx" "contoso" "com" as labels
        let rdata: [UInt8] = [0, 10, 2, 0x6D, 0x78, 7] + Array("Contoso".utf8) + [3] + Array("com".utf8) + [0]
        #expect(MX.host(rdata) == "mx.contoso.com")
        #expect(MX.host([0, 10, 0xC0, 0x0C]) == nil)        // a compression pointer
        #expect(MX.host([0, 10, 9, 0x61]) == nil)            // a label longer than what's there
        #expect(MX.host([0, 10, 0]) == nil)                  // the root, no host
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["INBOX_NETWORK_TESTS"] == "1"))
    func microsoftsOwnDomainIsMicrosoft365() async {
        let hosts = await MX.hosts("microsoft.com")
        print("MX microsoft.com:", hosts)
        #expect(OAuth.microsoft.serves(hosts))
        #expect(await MX.hosts("no-such-domain-\(UUID().uuidString.prefix(8)).invalid").isEmpty)
    }

    /// An OAuth refusal gets one more try with a fresh token; a refused fresh token or a dead
    /// refresh token is for good; Exchange's passing "not connected" never is. Signing in clears it.
    @Test func signInRefusalsRetryOnceThenSignInAgain() {
        let outlook = Account(email: "me@outlook.com", provider: .outlook, oauth: "microsoft")
        let icloud = Account(email: "me@icloud.com", provider: .icloud)
        var r = SignInRefusals()
        let refused = IMAPError.refused("NO AUTHENTICATE failed.")
        #expect(r.judge(outlook, IMAPError.rejected("NO User is authenticated but not connected."), token: "a") == .passing)
        #expect(r.judge(outlook, IMAPError.timedOut, token: "a") == .passing)
        #expect(r.refused.isEmpty)
        #expect(r.judge(outlook, refused, token: "a") == .retry)
        // Watcher and refresh both tried the stale token after a wake: the second isn't the fresh one refused.
        #expect(r.judge(outlook, refused, token: "a") == .retry)
        #expect(r.refused.isEmpty)
        #expect(r.judge(outlook, refused, token: "b") == .forGood)
        #expect(r.refused == [outlook.id])
        r.signedIn(outlook.id)
        #expect(r.refused.isEmpty)
        #expect(r.judge(outlook, refused, token: "b") == .retry)
        // Sending: a stale token's 535 is tried again; a mailbox with sending turned off isn't a sign-in to renew.
        var smtp = SignInRefusals()
        #expect(smtp.judge(outlook, SMTPError.rejected(code: 535, text: "5.7.3 Authentication unsuccessful"), token: "a") == .retry)
        #expect(smtp.judge(outlook, SMTPError.rejected(code: 535, text: "5.7.3 Authentication unsuccessful"), token: "b") == .forGood)
        let off = SMTPError.rejected(code: 535, text: "5.7.139 Authentication unsuccessful, SmtpClientAuthentication is disabled for the Mailbox.")
        var once = SignInRefusals()
        #expect(once.judge(outlook, off, token: "a") == .passing && off.isPermanent)

        var dead = OAuth.Failure(text: "Microsoft sign-in: expired")
        dead.signInAgain = true
        var fresh = SignInRefusals()
        #expect(fresh.judge(outlook, dead, token: "") == .forGood)
        #expect(fresh.judge(outlook, OAuth.Failure(text: "offline"), token: "") == .passing)
        #expect(fresh.judge(outlook, URLError(.notConnectedToInternet), token: "") == .passing)
        // An app password gets no second try: that only gets the account locked.
        #expect(fresh.judge(icloud, refused, token: "pw") == .forGood)
        #expect(SignInRefusals.text(icloud, refused) == refused.localizedDescription)
        // What the server said stays in view: it may be another reason than a sign-in run out.
        #expect(SignInRefusals.text(outlook, dead) == "This sign-in has run out or was withdrawn. Sign in again to go on.\nMicrosoft sign-in: expired")
        #expect(SignInRefusals.text(outlook, SMTPError.rejected(code: 535, text: "5.7.3 nope")).hasSuffix("\n535 5.7.3 nope"))
    }

    /// Signing in again takes the new token only from the same address as when it was added: the
    /// one signed in (username), as the typed one (email) is the account's whoever signs in.
    @Test func signingInAgainMustBeTheSameAddress() throws {
        let account = Account(email: "me@outlook.com", provider: .outlook, oauth: "microsoft")
        #expect(try OAuth.refreshToken(for: account, from: (OAuth.microsoft.account("Me@Outlook.com"), "new")) == "new")
        #expect(throws: OAuth.Failure.self) { try OAuth.refreshToken(for: account, from: (OAuth.microsoft.account("other@outlook.com"), "new")) }
        let work = Account(email: "anna@contoso.com", provider: .outlook, username: "anna.b@contoso.onmicrosoft.com", oauth: "microsoft")
        var same = OAuth.microsoft.account("anna@contoso.com")
        same.username = "Anna.B@contoso.onmicrosoft.com"
        #expect(try OAuth.refreshToken(for: work, from: (same, "new")) == "new")
        var other = same
        other.username = "bob@contoso.onmicrosoft.com"
        #expect(throws: OAuth.Failure.self) { try OAuth.refreshToken(for: work, from: (other, "new")) }
    }

    /// Everyone asking while a refresh is under way shares it: one /token call.
    @Test func oneRefreshAtATime() async throws {
        let calls = TokenCalls()
        let cache = OAuth.Cache()
        let fetch: @Sendable (String) async throws -> OAuth.Token = { old in
            calls.add(old)
            try await Task.sleep(for: .milliseconds(100))
            return OAuth.Token(access_token: "a1", expires_in: 3600, refresh_token: nil, id_token: nil)
        }
        async let one = cache.fresh("me@outlook.com", refreshToken: "r", fetch: fetch)
        async let two = cache.fresh("me@outlook.com", refreshToken: "r", fetch: fetch)
        #expect(try await [one, two] == ["a1", "a1"])
        #expect(calls.all == ["r"])
        #expect(await cache.access("me@outlook.com") == "a1")
    }

    /// An account removed while its token was being refreshed: nothing of it is kept, and it can come back.
    @Test func aRefreshFinishingAfterRemovalKeepsNothing() async throws {
        let cache = OAuth.Cache()
        // No rotated refresh token: the keychain isn't touched even if this broke.
        let fetch: @Sendable (String) async throws -> OAuth.Token = { _ in
            try await Task.sleep(for: .milliseconds(100))
            return OAuth.Token(access_token: "a1", expires_in: 3600, refresh_token: nil, id_token: nil)
        }
        let under = Task { try await cache.fresh("gone@outlook.com", refreshToken: "r", fetch: fetch) }
        try await Task.sleep(for: .milliseconds(20))
        await cache.forget("gone@outlook.com")
        #expect(try await under.value == "a1")
        #expect(await cache.access("gone@outlook.com") == nil)
        #expect(await cache.refresh("gone@outlook.com") == nil)
        // Added again.
        #expect(try await cache.fresh("gone@outlook.com", refreshToken: "r2", fetch: fetch) == "a1")
        #expect(await cache.access("gone@outlook.com") == "a1")
    }

    /// Microsoft's text can name the user: a log shows only its codes in public.
    @Test func logsShowOnlyTheCode() {
        let f = OAuth.microsoft.refusal(Data(#"{"error":"invalid_grant","error_description":"AADSTS50173: The grant for anna@contoso.com expired."}"#.utf8))
        #expect(OAuth.loggable(f) == "OAuth.Failure(invalid_grant AADSTS50173)")
        #expect(OAuth.loggable(IMAPError.timedOut) == "timedOut")
    }
}

final class TokenCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.withLock { list.append(s) } }
    var all: [String] { lock.withLock { list } }
}
