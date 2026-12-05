import Foundation
import Testing
@testable import InboxCore

@Suite struct OutgoingMessageTests {
    let me = Address(name: "Quang", email: "me@icloud.com")

    func text(_ m: OutgoingMessage) throws -> String {
        String(decoding: try m.rfc822(date: Date(timeIntervalSince1970: 1_800_000_000)), as: UTF8.self)
    }

    @Test func plainHeadersAndBase64Body() throws {
        let m = OutgoingMessage(from: me, to: [Address(name: "Mara Lindqvist", email: "mara@studio.se")],
                                bcc: [Address(name: "", email: "secret@x.com")], subject: "Studio visit", body: "10:30 works.\nSee you.")
        let s = try text(m)
        #expect(s.contains("From: \"Quang\" <me@icloud.com>\r\n"))
        #expect(s.contains("To: \"Mara Lindqvist\" <mara@studio.se>\r\n"))
        #expect(s.contains("Subject: Studio visit\r\n"))
        #expect(s.contains("Content-Transfer-Encoding: base64\r\n"))
        #expect(!s.contains("secret@x.com"))                       // Bcc never in a header
        #expect(m.recipients == ["mara@studio.se", "secret@x.com"])
        let body = s.components(separatedBy: "\r\n\r\n")[1].replacingOccurrences(of: "\r\n", with: "")
        #expect(String(decoding: Data(base64Encoded: body)!, as: UTF8.self) == "10:30 works.\r\nSee you.")
    }

    @Test func encodesNonASCIISubjectsAndNames() throws {
        let m = OutgoingMessage(from: Address(name: "Квант", email: "me@yandex.ru"), to: [Address(name: "", email: "a@b.de")],
                                subject: "Grüße aus Berlin — " + String(repeating: "ä", count: 40), body: "x")
        let s = try text(m)
        #expect(s.contains("From: =?UTF-8?B?"))
        let subject = s.components(separatedBy: "\r\nDate:")[0].components(separatedBy: "Subject: ")[1]
        #expect(subject.contains("\r\n "))                              // folded into several words
        for line in subject.components(separatedBy: "\r\n") { #expect(line.count <= 78) }
        #expect(EncodedWords.decode(subject.replacingOccurrences(of: "\r\n ", with: " ")) == m.subject)
    }

    @Test func lineBreaksCantInjectHeaders() throws {
        let m = OutgoingMessage(from: me, to: [Address(name: "x\r\nBcc: victim@evil.com", email: "a@b.de")],
                                subject: "Hi\r\nBcc: victim@evil.com", body: "x")
        let s = try text(m)
        #expect(!s.contains("\r\nBcc:"))
        #expect(throws: OutgoingMessage.Problem.self) {
            try OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de>\r\nX: y")], subject: "", body: "").validate()
        }
    }

    @Test func needsARecipientAndRealAddresses() {
        #expect(throws: OutgoingMessage.Problem.noRecipient) { try OutgoingMessage(from: me, to: [], subject: "", body: "").validate() }
        #expect(throws: OutgoingMessage.Problem.badAddress("mara")) {
            try OutgoingMessage(from: me, to: [Address(name: "", email: "mara")], subject: "", body: "").validate()
        }
    }

    @Test func replyKeepsTheThread() {
        let original = MessageSummary(accountID: "a", uid: 1, from: Address(name: "Mara", email: "mara@studio.se"),
                                      to: [me, Address(name: "Jo", email: "jo@studio.se")], subject: "Studio visit",
                                      date: Date(), seen: true, flagged: false, messageID: "<abc@studio.se>")
        let r = OutgoingMessage.reply(to: original, body: "Would 10:30 work?", from: me, all: false)
        #expect(r.to.map(\.email) == ["mara@studio.se"])
        #expect(r.cc.isEmpty)
        #expect(r.subject == "Re: Studio visit")
        #expect(r.inReplyTo == "<abc@studio.se>")
        #expect(r.body.contains("> Would 10:30 work?"))
        let all = OutgoingMessage.reply(to: original, body: "", from: me, all: true)
        #expect(all.cc.map(\.email) == ["jo@studio.se"])               // not me
        #expect(OutgoingMessage.reply(to: { var o = original; o.subject = "RE: x"; return o }(), body: "", from: me, all: false).subject == "RE: x")
    }

    @Test func parsesTypedAddressLists() {
        let list = AddressList.parse("Mara Lindqvist <mara@studio.se>, jo@studio.se; \"Kenji W\" <k@x.jp>")
        #expect(list == [Address(name: "Mara Lindqvist", email: "mara@studio.se"), Address(name: "", email: "jo@studio.se"),
                         Address(name: "Kenji W", email: "k@x.jp")])
    }

    /// Outlook's "Doe, John" is one person, quoted or not.
    @Test func commasInNamesStayOneAddress() {
        #expect(AddressList.parse("\"Doe, John\" <j@x.com>, Mara <m@x.se>").map(\.email) == ["j@x.com", "m@x.se"])
        #expect(AddressList.parse("Doe, John <j@x.com>; jo@y.de").map(\.email) == ["j@x.com", "jo@y.de"])
        #expect(AddressList.parse("Doe, John <j@x.com>").first?.name == "Doe, John")
        #expect(AddressList.parse("a@x.com, b@y.com").count == 2)
    }

    @Test func signatureSitsAboveTheQuote() {
        #expect(OutgoingMessage.signed("", "Q") == "\n\n-- \nQ")
        #expect(OutgoingMessage.signed("\n\nOn Monday, Mara wrote:\n> Hi", "Q") == "\n\n-- \nQ\n\nOn Monday, Mara wrote:\n> Hi")
        #expect(OutgoingMessage.signed("Hello from a link", "Q") == "Hello from a link\n\n-- \nQ")
        #expect(OutgoingMessage.signed("\n\n> x", "") == "\n\n> x")
    }

    /// What Inbox sends, Inbox reads back: text, both files, their names.
    @Test func attachmentsRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pdf = dir.appendingPathComponent("Plan \"v2\".pdf"), photo = dir.appendingPathComponent("Grüße.jpg")
        let bytes = Data((0..<3000).map { UInt8($0 % 256) })
        try bytes.write(to: pdf)
        try Data("jpeg".utf8).write(to: photo)
        var m = OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de")], subject: "Files", body: "Both attached.")
        m.attachments = [pdf, photo]
        let raw = try m.rfc822()
        let s = String(decoding: raw, as: UTF8.self)
        #expect(s.contains("Content-Type: multipart/mixed; boundary="))
        #expect(s.contains("Content-Type: application/pdf; name=\"Plan \\\"v2\\\".pdf\""))
        #expect(s.contains("filename*=UTF-8''Gr%C3%BC%C3%9Fe.jpg"))
        let body = MIME.body(of: raw)
        #expect(body.text.contains("Both attached."))
        #expect(body.attachments.count == 2)
        #expect(MIME.attachment(named: "Plan \"v2\".pdf", in: raw) == bytes)

        m.attachments = [dir.appendingPathComponent("gone.zip")]
        #expect(throws: OutgoingMessage.Problem.missingAttachment("gone.zip")) { try m.rfc822() }
    }
}

@Suite struct SMTPTests {
    func server(auth: String = "AUTH PLAIN LOGIN", rcpt: String = "250 OK", log: Box = Box()) -> FakeServer {
        FakeServer(greeting: "220 smtp.test ready") { line in
            log.lines.append(line)
            switch true {
            case line.hasPrefix("EHLO"): return ["250-smtp.test", "250-STARTTLS", "250-\(auth)", "250 8BITMIME"]
            case line.hasPrefix("AUTH PLAIN"): return ["235 2.7.0 Accepted"]
            case line == "AUTH LOGIN": return ["334 VXNlcm5hbWU6"]
            case line.hasPrefix("MAIL FROM"): return ["250 OK"]
            case line.hasPrefix("RCPT TO"): return [rcpt]
            case line == "RSET": return ["250 OK"]
            case line == "DATA": return ["354 Go ahead"]
            case line.hasSuffix("\r\n."): return ["250 2.0.0 queued"]
            case line == "STARTTLS": return ["220 Ready"]
            default: return []
            }
        }
    }

    final class Box: @unchecked Sendable { var lines: [String] = [] }

    @Test func sendsAMessage() async throws {
        let log = Box()
        let client = SMTPClient(host: "t", port: 0, security: .tls)
        try await client.start(server(log: log))
        try await client.login(user: "me@icloud.com", password: "abcd-efgh")
        try await client.send(from: "me@icloud.com", to: ["a@b.de", "c@d.de"], message: Data("Subject: x\r\n\r\n.hidden\r\nbye\r\n".utf8))
        #expect(log.lines.contains("AUTH PLAIN " + Data("\0me@icloud.com\0abcd-efgh".utf8).base64EncodedString()))
        #expect(log.lines.filter { $0.hasPrefix("RCPT TO") } == ["RCPT TO:<a@b.de>", "RCPT TO:<c@d.de>"])
        #expect(log.lines.last == "Subject: x\r\n\r\n..hidden\r\nbye\r\n.")   // dot-stuffed and terminated
    }

    @Test func refusedRecipientSendsNothing() async throws {
        let log = Box()
        let client = SMTPClient(host: "t", port: 0, security: .tls)
        try await client.start(server(rcpt: "550 5.1.1 No such user", log: log))
        await #expect(throws: SMTPError.self) {
            try await client.send(from: "me@x.com", to: ["nobody@b.de"], message: Data("x\r\n".utf8))
        }
        #expect(!log.lines.contains("DATA"))
        #expect(SMTPError.recipientRefused("a", text: "").isPermanent)
        #expect(!SMTPError.rejected(code: 451, text: "try later").isPermanent)
    }

    @Test func startTLSBeforeAuth() async throws {
        let log = Box()
        let client = SMTPClient(host: "t", port: 0, security: .starttls)
        let s = server(log: log)
        try await client.start(s)
        #expect(s.tlsStarted)
        #expect(log.lines.filter { $0.hasPrefix("EHLO") }.count == 2)   // again once encrypted
    }

    @Test func noStartTLSOfferedMeansNoPassword() async throws {
        let s = FakeServer(greeting: "220 old") { $0.hasPrefix("EHLO") ? ["250-old", "250 AUTH PLAIN"] : [] }
        let client = SMTPClient(host: "t", port: 0, security: .starttls)
        await #expect(throws: SMTPError.self) { try await client.start(s) }
        #expect(!s.written.contains { $0.hasPrefix("AUTH") })
    }

    @Test func dotStuffing() {
        #expect(SMTPClient.dotStuffed(Data(".\r\n..x\r\nok\r\n".utf8)) == Data("..\r\n...x\r\nok".utf8))
    }
}

@Suite struct AppendTests {
    @Test func appendWaitsForGoAhead() async throws {
        let server = FakeServer { line in
            if line.hasPrefix("A1 APPEND") { return ["+ Ready for literal data"] }
            if line.hasSuffix("bye") { return ["A1 OK [APPENDUID 1 9] APPEND completed"] }
            return []
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.append(Data("Subject: x\r\n\r\nbye".utf8), to: "Sent Messages")
        #expect(server.written[0] == #"A1 APPEND "Sent Messages" (\Seen) {17}"#)
    }

    @Test func findsSentByMarkerThenName() async throws {
        let marked = FakeServer { $0.hasPrefix("A1 LIST") ? [#"* LIST (\HasNoChildren) "/" "INBOX""#, #"* LIST (\HasNoChildren \Sent) "/" "Gesendet""#, "A1 OK"] : [] }
        let a = IMAPClient(host: "t", port: 0)
        try await a.start(marked)
        #expect(try await a.sentMailbox() == "Gesendet")

        let named = FakeServer { $0.hasPrefix("A1 LIST") ? [#"* LIST () "." "INBOX""#, #"* LIST () "." "Sent Messages""#, "A1 OK"] : [] }
        let b = IMAPClient(host: "t", port: 0)
        try await b.start(named)
        #expect(try await b.sentMailbox() == "Sent Messages")
    }
}

@Suite struct OutboxTests {
    @Test func queueFailAndRemove() throws {
        let db = try MailDB(path: ":memory:")
        let m = OutgoingMessage(from: Address(name: "", email: "me@x.com"), to: [Address(name: "", email: "a@b.de")], subject: "s", body: "b")
        db.enqueue(OutboxItem(account: "me@x.com", message: m, sendAfter: Date(timeIntervalSince1970: 100)))
        #expect(db.outbox().first?.message == m)
        db.recordFailure(m.messageID, error: "busy", retryAt: Date(timeIntervalSince1970: 200), permanent: false)
        let item = try #require(db.outbox().first)
        #expect(item.attempts == 1 && item.lastError == "busy" && !item.failed && item.sendAfter.timeIntervalSince1970 == 200)
        db.removeAccount("me@x.com")
        #expect(db.outbox().isEmpty)
    }
}
