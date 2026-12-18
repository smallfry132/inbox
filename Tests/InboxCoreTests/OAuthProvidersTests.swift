import CryptoKit
import Foundation
import Testing
@testable import InboxCore

/// Yandex and Zoho beside Microsoft: their pages, data centers, addresses and when they're offered.
/// Made-up tokens and addresses only; the token endpoints are answered by `Stub`, never the network.
@Suite(.serialized) struct OAuthProvidersTests {
    static func items(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func yandexPageAsksForMailAndTheAddressWithPKCE() {
        let s = OAuth.yandex.start(clientID: "y1", address: "ivan@yandex.ru")
        #expect(s.url.absoluteString.hasPrefix("https://oauth.yandex.com/authorize?"))
        let items = Self.items(s.url)
        #expect(items["scope"] == "login:email mail:imap_full mail:smtp")
        #expect(items["code_challenge"] == OAuth.base64URL(Data(SHA256.hash(data: Data(s.verifier.utf8)))))
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["redirect_uri"] == "io.github.smallfry132.inbox://oauth")
        #expect(items["force_confirm"] == "yes" && items["prompt"] == nil)
        #expect(items["login_hint"] == "ivan@yandex.ru" && items["state"] == s.state)
    }

    @Test func zohoPageAsksForIMAPAndSMTPOfflineWithPKCE() {
        let s = OAuth.zoho.start(clientID: "1000.Z", address: "")
        #expect(s.url.absoluteString.hasPrefix("https://accounts.zoho.com/oauth/v2/auth?"))
        let items = Self.items(s.url)
        #expect(items["scope"] == "openid,email,ZOHOMAIL.PROTOCOL.IMAP,ZOHOMAIL.PROTOCOL.SMTP")
        #expect(items["access_type"] == "offline" && items["prompt"] == "consent")
        #expect(items["code_challenge"] == OAuth.base64URL(Data(SHA256.hash(data: Data(s.verifier.utf8)))))
        #expect(items["redirect_uri"] == "io.github.smallfry132.inbox://oauth" && items["login_hint"] == nil)
    }

    /// Microsoft keeps its own page as before.
    @Test func microsoftStillChoosesTheAccount() {
        let items = Self.items(OAuth.microsoft.start(clientID: "abc").url)
        #expect(items["prompt"] == "select_account" && items["force_confirm"] == nil && items["access_type"] == nil)
    }

    /// Zoho's servers follow the data center; an organization's own domain is on the "pro" ones.
    @Test func zohoAccountsLiveInTheirDataCenter() {
        let eu = OAuth.zoho.account("Anna@zohomail.eu", region: "zoho.eu")
        #expect((eu.imapHost, eu.smtpHost, eu.smtpPort, eu.oauth, eu.providerID) == ("imap.zoho.eu", "smtp.zoho.eu", 465, "zoho", "zoho"))
        let org = OAuth.zoho.account("anna@zylker.com", region: "zoho.com.au")
        #expect((org.imapHost, org.smtpHost) == ("imappro.zoho.com.au", "smtppro.zoho.com.au"))
        let us = OAuth.zoho.account("anna@zoho.com")
        #expect(us.imapHost == "imap.zoho.com")
        // A refresh goes back to the data center the account signed in at.
        #expect(OAuth.zoho.region(of: org) == "zoho.com.au")
        #expect(OAuth.zoho.tokenURL(region: OAuth.zoho.region(of: eu)).absoluteString == "https://accounts.zoho.eu/oauth/v2/token")
        #expect(OAuth.zoho.region(of: OAuth.zoho.account("a@zohocloud.ca", region: "zohocloud.ca")) == "zohocloud.ca")
        #expect(OAuth.yandex.tokenURL(region: "").absoluteString == "https://oauth.yandex.com/token")
        let y = OAuth.yandex.account("ivan@yandex.ru")
        #expect((y.imapHost, y.smtpHost, y.smtpPort, y.oauth) == ("imap.yandex.com", "smtp.yandex.com", 465, "yandex"))
    }

    @Test func xoauth2IsTheFullAddress() {
        let sasl = IMAPClient.xoauth2(user: "ivan@yandex.ru", token: "y0_AgAAAA")
        #expect(String(decoding: Data(base64Encoded: sasl)!, as: UTF8.self) == "user=ivan@yandex.ru\u{1}auth=Bearer y0_AgAAAA\u{1}\u{1}")
    }

    /// Nothing registered (the test runner has no Info.plist keys): neither is offered, and the
    /// password way stays. Registered, both are, by address and by MX; Zoho only with its secret.
    @Test func offeredOnlyWithARegistration() {
        #expect(OAuth.yandex.clientID == nil && OAuth.zoho.clientID == nil)
        #expect(OAuth.forProvider("yandex") == nil && OAuth.forProvider("zoho") == nil)
        #expect(OAuth.forMX(["mx.zoho.eu"]) == nil && OAuth.forMX(["mx.yandex.net"]) == nil)
        #expect(OAuth.forProvider("outlook")?.id == "microsoft")

        var yandex = OAuth.yandex
        yandex.builtInClientID = "y1"
        var zoho = OAuth.zoho
        zoho.builtInClientID = "1000.Z"
        // Registered, but the secret Zoho's /token wants isn't there: still not offered.
        #expect(zoho.clientID == nil && OAuth.forProvider("zoho", in: [zoho]) == nil)
        zoho.clientSecretKey = nil
        let list = [OAuth.microsoft, yandex, zoho]
        #expect(OAuth.forProvider("yandex", in: list)?.id == "yandex")
        #expect(OAuth.forProvider("zoho", in: list)?.id == "zoho")
        #expect(OAuth.forMX(["mx2.zoho.com", "mx3.zoho.com"], in: list)?.id == "zoho")
        #expect(OAuth.forMX(["mx.zoho.com.au"], in: list)?.id == "zoho")
        #expect(OAuth.forMX(["mx.yandex.net"], in: list)?.id == "yandex")
        #expect(OAuth.forMX(["contoso-com.mail.protection.outlook.com"], in: list)?.id == "microsoft")
        #expect(OAuth.forMX(["mx.zoho.com.evil.example", "aspmx.l.google.com"], in: list) == nil)
        #expect(Provider.detect("anna@zohomail.com")?.id == "zoho" && Provider.detect("ivan@ya.ru")?.id == "yandex")
    }

    /// Zoho's page says the account lives in the EU: the code goes to accounts.zoho.eu with the
    /// verifier, and the account is on zoho.eu's servers. The address is the ID token's.
    @Test func zohoFinishesAtTheAccountsDataCenter() async throws {
        let s = OAuth.zoho.start(clientID: "1000.Z")
        let idToken = "x." + OAuth.base64URL(Data(#"{"email":"Anna@Zylker.eu"}"#.utf8)) + ".sig"
        let answer = #"{"access_token":"1000.a","refresh_token":"1000.r","api_domain":"https://www.zohoapis.eu","token_type":"Bearer","expires_in":3600,"id_token":"\#(idToken)"}"#
        let sent = try await Stub.answering(["accounts.zoho.eu": answer]) {
            let callback = URL(string: "io.github.smallfry132.inbox://oauth?state=\(s.state)&code=c0de&location=eu&accounts-server=https%3A%2F%2Faccounts.zoho.eu")!
            let (account, refresh) = try await OAuth.zoho.finish(s, callback: callback)
            #expect((account.email, account.username, refresh) == ("anna@zylker.eu", "anna@zylker.eu", "1000.r"))
            #expect((account.imapHost, account.smtpHost) == ("imappro.zoho.eu", "smtppro.zoho.eu"))
            await OAuth.forget(account.id)
        }
        #expect(sent.map(\.url) == ["https://accounts.zoho.eu/oauth/v2/token"])
        let form = sent[0].form
        #expect(form["grant_type"] == "authorization_code" && form["code"] == "c0de" && form["code_verifier"] == s.verifier)
        #expect(form["redirect_uri"] == "io.github.smallfry132.inbox://oauth" && form["client_id"] == "1000.Z")
    }

    /// A data center Inbox doesn't know never gets the code, whatever `accounts-server` says.
    @Test func zohoRefusesAnUnknownDataCenter() async throws {
        let s = OAuth.zoho.start(clientID: "1000.Z")
        let sent = try await Stub.answering([:]) {
            let callback = URL(string: "io.github.smallfry132.inbox://oauth?state=\(s.state)&code=c&location=xx&accounts-server=https%3A%2F%2Fevil.example")!
            await #expect(throws: OAuth.Failure.self) { try await OAuth.zoho.finish(s, callback: callback) }
        }
        #expect(sent.isEmpty)
    }

    /// Yandex has no ID token: the address is asked of login.yandex.ru with the new token.
    @Test func yandexAsksWhoSignedIn() async throws {
        let s = OAuth.yandex.start(clientID: "y1", address: "ivan@ya.ru")
        let sent = try await Stub.answering([
            "oauth.yandex.com": #"{"access_token":"y0_A","refresh_token":"1:r","token_type":"bearer","expires_in":31536000}"#,
            "login.yandex.ru": #"{"login":"ivan","default_email":"Ivan@yandex.ru","emails":["ivan@yandex.ru"]}"#,
        ]) {
            let (account, refresh) = try await OAuth.yandex.finish(s, callback: URL(string: "io.github.smallfry132.inbox://oauth?code=42&state=\(s.state)")!, address: "ivan@ya.ru")
            #expect((account.email, account.username, refresh, account.oauth) == ("ivan@ya.ru", "ivan@yandex.ru", "1:r", "yandex"))
            #expect(await OAuth.cache.access(account.id) == "y0_A")
            await OAuth.forget(account.id)
        }
        #expect(sent.map(\.url) == ["https://oauth.yandex.com/token", "https://login.yandex.ru/info?format=json"])
        #expect(sent[0].form["code_verifier"] == s.verifier && sent[0].form["client_secret"] == nil)
        #expect(sent[1].authorization == "OAuth y0_A")
    }

    /// Zoho says no with a 200; a dead refresh token there is `invalid_code`.
    @Test func zohoRefusalsAreRefusals() async throws {
        #expect(OAuth.zoho.refusal(Data(#"{"error":"invalid_code"}"#.utf8)).signInAgain)
        _ = try await Stub.answering(["accounts.zoho.in": #"{"error":"invalid_code"}"#]) {
            do {
                _ = try await OAuth.zoho.token(["grant_type": "refresh_token", "refresh_token": "1000.dead"], region: "zoho.in")
                Issue.record("took an error as a token")
            } catch let f as OAuth.Failure {
                #expect(f.signInAgain && f.code == "invalid_code")
            }
        }
    }
}

/// Answers HTTPS requests to the given hosts with 200 and a body, and keeps what was sent.
final class Stub: URLProtocol, @unchecked Sendable {
    struct Sent: Sendable {
        let url: String
        let form: [String: String]
        let authorization: String?
    }

    nonisolated(unsafe) private static var answers: [String: String] = [:]
    nonisolated(unsafe) private static var sent: [Sent] = []
    private static let lock = NSLock()

    static func answering(_ answers: [String: String], _ body: () async throws -> Void) async throws -> [Sent] {
        lock.withLock { Self.answers = answers; sent = [] }
        URLProtocol.registerClass(Stub.self)
        defer { URLProtocol.unregisterClass(Stub.self) }
        try await body()
        return lock.withLock { sent }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.withLock { request.url?.host.map { answers[$0] != nil || $0.hasPrefix("accounts.") || $0.contains("yandex") } ?? false }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable, case let n = stream.read(&buf, maxLength: buf.count), n > 0 { data.append(buf, count: n) }
            stream.close()
        }
        var c = URLComponents()
        c.percentEncodedQuery = String(decoding: data, as: UTF8.self)
        let form = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let url = request.url!
        let answer = Self.lock.withLock {
            Self.sent.append(Sent(url: url.absoluteString, form: form, authorization: request.value(forHTTPHeaderField: "Authorization")))
            return Self.answers[url.host ?? ""]
        }
        let status = answer == nil ? 404 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((answer ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
