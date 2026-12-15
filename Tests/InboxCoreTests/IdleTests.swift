import Foundation
import Network
import Testing
@testable import InboxCore

/// A scripted server: answers each line the client writes with the lines
/// `script` gives for it; a read with nothing queued times out.
final class FakeServer: IMAPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Data]
    private(set) var written: [String] = []
    private(set) var tlsStarted = false
    private let script: (String) -> [String]

    init(greeting: String = "* OK ready", script: @escaping (String) -> [String]) {
        queue = [Data((greeting + "\r\n").utf8)]
        self.script = script
    }

    func write(_ data: Data) async throws {
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        lock.withLock {
            written.append(line)
            queue += script(line).map { Data(($0 + "\r\n").utf8) }
        }
    }

    func read(timeout: TimeInterval) async throws -> Data? {
        if let next = lock.withLock({ queue.isEmpty ? nil : queue.removeFirst() }) { return next }
        try await Task.sleep(for: .milliseconds(5))
        return nil
    }

    func startTLS() { lock.withLock { tlsStarted = true } }
    func close() {}
}

@Suite struct IdleTests {
    @Test func reportsNewMailAndEndsIdle() async throws {
        let server = FakeServer { line in
            switch line {
            case "A1 IDLE": return ["+ idling", "* 5 EXISTS"]
            case "DONE": return ["A1 OK IDLE terminated"]
            default: return []
            }
        }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        #expect(try await client.idle(for: 5) == true)
        #expect(server.written == ["A1 IDLE", "DONE"])
    }

    @Test func quietIdleEndsAtItsTime() async throws {
        let server = FakeServer { line in
            switch line {
            case "A1 IDLE": return ["+ idling"]
            case "DONE": return ["A1 OK IDLE terminated"]
            default: return []
            }
        }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        #expect(try await client.idle(for: 0.1, poll: 0.02) == false)
        #expect(server.written.last == "DONE")
    }

    @Test func idleRefusedIsAnError() async throws {
        let server = FakeServer { $0 == "A1 IDLE" ? ["A1 BAD IDLE not supported"] : [] }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        await #expect(throws: IMAPError.self) { try await client.idle(for: 1) }
    }

    @Test func readsCapabilities() async throws {
        let server = FakeServer { $0 == "A1 CAPABILITY" ? ["* CAPABILITY IMAP4rev1 IDLE UIDPLUS", "A1 OK"] : [] }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        #expect(try await client.capabilities().contains("IDLE"))
    }

    @Test func changeLines() {
        #expect(IMAPClient.isChange("* 12 EXISTS\r\n"))
        #expect(IMAPClient.isChange("* 3 EXPUNGE"))
        #expect(IMAPClient.isChange("* 4 FETCH (FLAGS (\\Seen))"))
        #expect(!IMAPClient.isChange("* OK Still here"))
        #expect(!IMAPClient.isChange("* 0 RECENT"))
    }

    @Test func responseEndWaitsForWholeLiteral() {
        let partial = Data("* 1 FETCH (BODY[] {10}\r\nhello".utf8)
        #expect(IMAPClient.responseEnd(partial) == nil)
        let whole = Data("* 1 FETCH (BODY[] {10}\r\nhelloworld)\r\nA1 OK\r\n".utf8)
        let end = IMAPClient.responseEnd(whole)
        #expect(end.map { String(decoding: whole[..<$0], as: UTF8.self) } == "* 1 FETCH (BODY[] {10}\r\nhelloworld)\r\n")
        #expect(IMAPClient.responseEnd(Data("* OK no line end".utf8)) == nil)
    }
}

@Suite struct StartTLSTests {
    @Test func upgradesAfterServerAgrees() async throws {
        let server = FakeServer { $0 == "A1 STARTTLS" ? ["A1 OK Begin TLS"] : [] }
        let client = IMAPClient(host: "test", port: 0, security: .starttls)
        try await client.start(server)
        #expect(server.tlsStarted)
    }

    @Test func refusedUpgradeNeverSendsPassword() async throws {
        let server = FakeServer { $0 == "A1 STARTTLS" ? ["A1 NO TLS not available"] : [] }
        let client = IMAPClient(host: "test", port: 0, security: .starttls)
        await #expect(throws: IMAPError.self) { try await client.start(server) }
        #expect(!server.tlsStarted)
        #expect(!server.written.contains { $0.contains("LOGIN") })
    }
}

/// The real transport, against a local socket: why IDLE waits in one read.
@Suite struct StreamTransportTests {
    /// A server on localhost that answers IDLE with "+ idling" and, after `delay`, new mail.
    final class Server: @unchecked Sendable {
        let listener: NWListener
        init(delay: TimeInterval) throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { c in
                c.start(queue: .global())
                c.send(content: Data("* OK ready\r\n".utf8), completion: .idempotent)
                c.receive(minimumIncompleteLength: 1, maximumLength: 1000) { data, _, _, _ in
                    guard let line = data.map({ String(decoding: $0, as: UTF8.self) }), line.hasPrefix("A1 IDLE") else { return }
                    c.send(content: Data("+ idling\r\n".utf8), completion: .idempotent)
                    DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                        c.send(content: Data("* 4 EXISTS\r\n".utf8), completion: .idempotent)
                        c.receive(minimumIncompleteLength: 1, maximumLength: 1000) { _, _, _, _ in
                            c.send(content: Data("A1 OK IDLE terminated\r\n".utf8), completion: .idempotent)
                        }
                    }
                }
            }
            listener.start(queue: .global())
        }
        func port() async throws -> Int {
            for _ in 0..<100 where listener.port?.rawValue ?? 0 == 0 { try await Task.sleep(for: .milliseconds(20)) }
            return Int(try #require(listener.port).rawValue)
        }
    }

    @Test func idleWaitsInOneReadBecauseATimedOutStreamIsDead() async throws {
        let server = try Server(delay: 1.5)
        defer { server.listener.cancel() }
        let port = try await server.port()
        // A poll shorter than the wait times the read out, and the stream with it: what reconnected every minute.
        let polled = IMAPClient(host: "127.0.0.1", port: port, security: .tls)
        try await polled.start(StreamTransport(host: "127.0.0.1", port: port, tls: false))
        await #expect(throws: (any Error).self) { try await polled.idle(for: 5, poll: 0.5) }
        // One read for the whole wait hears the new mail.
        let client = IMAPClient(host: "127.0.0.1", port: port, security: .tls)
        try await client.start(StreamTransport(host: "127.0.0.1", port: port, tls: false))
        #expect(try await client.idle(for: 5) == true)
    }

    /// A server that answers every IDLE and every DONE, and is quiet otherwise.
    final class Quiet: @unchecked Sendable {
        let listener: NWListener
        private let lock = NSLock()
        private var tag = ""
        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [unowned self] c in
                c.start(queue: .global())
                c.send(content: Data("* OK ready\r\n".utf8), completion: .idempotent)
                self.answer(c)
            }
            listener.start(queue: .global())
        }
        func port() async throws -> Int {
            for _ in 0..<100 where listener.port?.rawValue ?? 0 == 0 { try await Task.sleep(for: .milliseconds(20)) }
            return Int(try #require(listener.port).rawValue)
        }
        private func answer(_ c: NWConnection) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1000) { [unowned self] data, _, _, _ in
                guard let data else { return }
                for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n") where !line.isEmpty {
                    let reply = lock.withLock {
                        if line.hasSuffix(" IDLE") { tag = String(line.prefix { $0 != " " }); return "+ idling" }
                        return "\(tag) OK IDLE terminated"
                    }
                    c.send(content: Data((reply + "\r\n").utf8), completion: .idempotent)
                }
                self.answer(c)
            }
        }
    }

    /// IDLE ends at its time with DONE while the read waits, so the connection lives on for the next.
    @Test func idleIsRenewedOnTheSameConnection() async throws {
        let server = try Quiet()
        defer { server.listener.cancel() }
        let port = try await server.port()
        let client = IMAPClient(host: "127.0.0.1", port: port, security: .tls)
        try await client.start(StreamTransport(host: "127.0.0.1", port: port, tls: false))
        #expect(try await client.idle(for: 1) == false)
        #expect(try await client.idle(for: 1) == false)
    }
}

@Suite struct PagedFetchTests {
    private func fetches(total: Int) async throws -> (commands: [String], sizes: [Int]) {
        let server = FakeServer { line in
            let parts = line.split(separator: " ")
            guard parts.count > 2, parts[1] == "FETCH" else { return [] }
            let range = parts[2].split(separator: ":").compactMap { Int($0) }
            return (range[0]...range[1]).map { "* \($0) FETCH (UID \($0) FLAGS () INTERNALDATE \"01-Jan-2026 10:00:00 +0000\" ENVELOPE (NIL \"s\" NIL NIL NIL NIL NIL NIL NIL NIL))" }
                + ["\(parts[0]) OK"]
        }
        let client = IMAPClient(host: "test", port: 0)
        try await client.start(server)
        var sizes: [Int] = []
        try await client.fetchRecent(pages: [50, 200, 500], total: total, accountID: "a") { sizes.append($0.count) }
        return (server.written, sizes)
    }

    @Test func newestPageFirstThenOlder() async throws {
        let (commands, sizes) = try await fetches(total: 1000)
        #expect(commands.map { $0.split(separator: " ").dropFirst().joined(separator: " ") }
                == ["FETCH 951:1000 (UID FLAGS INTERNALDATE ENVELOPE)", "FETCH 801:950 (UID FLAGS INTERNALDATE ENVELOPE)", "FETCH 501:800 (UID FLAGS INTERNALDATE ENVELOPE)"])
        #expect(sizes == [50, 200, 500])
    }

    @Test func smallMailboxIsOnePage() async throws {
        let (commands, sizes) = try await fetches(total: 30)
        #expect(commands.count == 1 && sizes == [30])
        let (_, mid) = try await fetches(total: 120)
        #expect(mid == [50, 120])
    }
}

/// What stops a watcher for good and what it tries again (Exchange's passing refusals, a NO to a command).
@Suite struct SignInRefusalTests {
    func login(_ answer: String, oauth: Bool = false) async -> Error? {
        let server = FakeServer { $0.hasPrefix("A1 ") ? ["A1 " + answer] : [] }
        let client = IMAPClient(host: "t", port: 0, oauth: oauth)
        do { try await client.start(server); try await client.login(user: "me@contoso.com", password: "pw"); return nil } catch { return error }
    }

    @Test func aWrongPasswordIsForGood() async throws {
        let error = try #require(await login("NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)"))
        #expect(error as? IMAPError == .refused("NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)"))
        #expect(IMAPError.refusesSignIn(error))
        #expect(error.localizedDescription.contains("app password"))
    }

    @Test func passingRefusalsAreTriedAgain() async throws {
        for said in ["NO User is authenticated but not connected.", "NO [UNAVAILABLE] Try again later"] {
            let error = try #require(await login(said, oauth: true))
            #expect(error as? IMAPError == .rejected(said))
            #expect(!IMAPError.refusesSignIn(error))
        }
    }

    @Test func aRefusedCommandIsNotARefusedSignIn() async throws {
        let server = FakeServer { line in
            switch line {
            case "A1 SELECT \"INBOX\"": return ["A1 NO Mailbox is busy"]
            case "A2 IDLE": return ["A2 NO Server busy"]
            default: return []
            }
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        do { _ = try await client.select(); Issue.record("selected") } catch { #expect(!IMAPError.refusesSignIn(error)) }
        do { _ = try await client.idle(for: 1); Issue.record("idled") } catch { #expect(!IMAPError.refusesSignIn(error)) }
        #expect(!IMAPError.refusesSignIn(IMAPError.timedOut))
        #expect(!IMAPError.refusesSignIn(URLError(.timedOut)))
        #expect(!IMAPError.refusesSignIn(NSError(domain: NSPOSIXErrorDomain, code: 60)))
    }

    @Test func onlyADeadRefreshTokenMeansSignInAgain() {
        func refusal(_ json: String) -> OAuth.Failure { OAuth.microsoft.refusal(Data(json.utf8)) }
        let dead = refusal(#"{"error":"invalid_grant","error_description":"AADSTS700082: The refresh token has expired.\r\nTrace ID: x"}"#)
        #expect(dead.signInAgain && IMAPError.refusesSignIn(dead))
        #expect(dead.localizedDescription == "Microsoft sign-in: AADSTS700082: The refresh token has expired.")
        #expect(refusal(#"{"error":"interaction_required"}"#).signInAgain)
        #expect(!refusal(#"{"error":"temporarily_unavailable"}"#).signInAgain)
        #expect(!refusal("<html>502</html>").signInAgain)
    }

    @Test func aRefusedAccessTokenIsDroppedButTheRefreshTokenKept() async {
        await OAuth.cache.keep("stale@outlook.com", access: "a", expires: 3600, refresh: "r")
        // Only the token refused: a newer one fetched meanwhile stays.
        await OAuth.dropAccessToken("stale@outlook.com", token: "older")
        #expect(await OAuth.cache.access("stale@outlook.com") == "a")
        await OAuth.dropAccessToken("stale@outlook.com", token: "a")
        #expect(await OAuth.cache.access("stale@outlook.com") == nil)
        #expect(await OAuth.cache.refresh("stale@outlook.com") == "r")
    }
}
