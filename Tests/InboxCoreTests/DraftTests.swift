import Foundation
import Testing
@testable import InboxCore

@Suite struct DraftTests {
    private let me = Address(name: "Me", email: "me@example.com")

    @Test func untouchedReplyIsNoDraft() {
        let start = OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de")], subject: "Re: Hi", body: "\n\n> quoted")
        var now = start
        #expect(!Draft.changed(now, from: start))
        now.body = "Thanks!\n\n> quoted"
        #expect(Draft.changed(now, from: start))
        now = start
        now.attachments = [URL(fileURLWithPath: "/tmp/x.pdf")]
        #expect(Draft.changed(now, from: start))
    }

    @Test func titleFallsBackFromSubjectToTextToRecipient() {
        var m = OutgoingMessage(from: me, to: [Address(name: "Ana", email: "ana@b.de")], subject: "  ", body: "\nFirst line\nsecond")
        #expect(Draft(account: "a", message: m).title == "First line")
        m.subject = "Plan"
        #expect(Draft(account: "a", message: m).title == "Plan")
        m.subject = ""; m.body = ""
        #expect(Draft(account: "a", message: m).title == "Ana")
    }

    @Test func keptAsJSON() throws {
        let d = Draft(account: "a", message: OutgoingMessage(from: me, to: [], subject: "S", body: "B"), saved: Date(timeIntervalSince1970: 1000))
        #expect(try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(d)) == d)
    }

    @Test func draftNeedsNoRecipientButSendingDoes() throws {
        let m = OutgoingMessage(from: me, to: [], subject: "Not yet", body: "Hello")
        #expect(throws: (any Error).self) { try m.rfc822() }
        let raw = String(decoding: try m.rfc822(draft: true), as: UTF8.self)
        #expect(raw.contains("Subject: Not yet"))
        #expect(!raw.contains("To:"))
    }

    /// Saving replaces the earlier copy: find it by Message-ID, delete it, add the new one as \Draft.
    @Test func savingReplacesTheEarlierCopy() async throws {
        let server = FakeServer { line in
            let tag = line.split(separator: " ").first.map(String.init) ?? ""
            if line.contains("UID SEARCH HEADER Message-ID") { return ["* SEARCH 7", "\(tag) OK"] }
            if line.hasSuffix("CAPABILITY") { return ["* CAPABILITY IMAP4rev1 UIDPLUS", "\(tag) OK"] }
            if line.contains(" APPEND ") { return ["+ go"] }
            if line.hasSuffix("draft text") { return ["A5 OK APPEND done"] }
            return ["\(tag) OK"]
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.saveDraft(Data("Subject: x\r\n\r\ndraft text".utf8), messageID: "<abc@example.com>", in: "Drafts")
        #expect(server.written[0] == #"A1 UID SEARCH HEADER Message-ID "<abc@example.com>""#)
        #expect(server.written.contains("A2 UID STORE 7 +FLAGS.SILENT (\\Deleted)"))
        #expect(server.written.contains("A4 UID EXPUNGE 7"))
        #expect(server.written.contains(#"A5 APPEND "Drafts" (\Seen \Draft) {24}"#))
    }

    @Test func draftFromAnotherDeviceComesBackWhole() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString).txt")
        try Data("the plan".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var written = OutgoingMessage(from: me, to: [Address(name: "Haruto", email: "haruto@example.com")],
                                      cc: [Address(name: "", email: "kenji@example.com")], bcc: [Address(name: "", email: "boss@example.com")],
                                      subject: "Grüße zum Termin", body: "Hallo,\nbis Mittwoch.",
                                      inReplyTo: "<a@example.com>", references: ["<root@example.com>", "<a@example.com>"])
        written.attachments = [file]
        let back = Draft.fromServer(try written.rfc822(draft: true), sender: Address(name: "Fallback", email: "me@example.com"))
        #expect(back.message.messageID == written.messageID)
        #expect(back.message.to == written.to)
        #expect(back.message.cc.map(\.email) == ["kenji@example.com"])
        #expect(back.message.bcc.map(\.email) == ["boss@example.com"])
        #expect(back.message.subject == "Grüße zum Termin")
        #expect(back.message.body.contains("bis Mittwoch."))
        #expect(back.message.inReplyTo == "<a@example.com>")
        #expect(back.message.references == ["<root@example.com>", "<a@example.com>"])
        #expect(back.message.from == me)
        #expect(back.attachments == [file.lastPathComponent])
    }
}
