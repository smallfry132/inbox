import Foundation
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
