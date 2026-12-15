import Foundation
import Testing
@testable import InboxCore

@Suite struct FolderTests {
    @Test func rolesFromAttributesThenNames() {
        #expect(Folder(account: "a", name: "INBOX", delimiter: "/", attributes: []).role == .inbox)
        #expect(Folder(account: "a", name: "[Gmail]/Sent Mail", delimiter: "/", attributes: ["\\HasNoChildren", "\\Sent"]).role == .sent)
        #expect(Folder(account: "a", name: "[Gmail]/All Mail", delimiter: "/", attributes: ["\\All"]).role == .archive)
        #expect(Folder(account: "a", name: "Deleted Messages", delimiter: "/", attributes: []).role == .trash)
        #expect(Folder(account: "a", name: "Spam", delimiter: ".", attributes: []).role == .junk)
        #expect(Folder(account: "a", name: "Receipts", delimiter: "/", attributes: []).role == nil)
    }

    @Test func displayNamesAreDecoded() {
        let sent = Folder(account: "a", name: "&BB4EQgQ,BEAEMAQyBDsENQQ9BD0ESwQ1-", delimiter: "|", attributes: [])
        #expect(sent.display == "Отправленные")
        #expect(sent.role == .sent)
        #expect(Folder(account: "a", name: "[Gmail]/Sent Mail", delimiter: "/", attributes: []).display == "Sent Mail")
        #expect(ModifiedUTF7.decode("Entw&APw-rfe") == "Entwürfe")
        #expect(ModifiedUTF7.decode("Tom &- Jerry") == "Tom & Jerry")
        #expect(ModifiedUTF7.decode("broken &abc") == "broken &abc")
    }

    @Test func listSkipsWhatCantHoldMail() async throws {
        let server = FakeServer { line in
            line.hasPrefix("A1 LIST") ? [#"* LIST (\Noselect \HasChildren) "/" "[Gmail]""#,
                                         #"* LIST (\HasNoChildren) "/" "INBOX""#,
                                         #"* LIST (\HasNoChildren \Trash) "/" "[Gmail]/Trash""#, "A1 OK"] : []
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        let folders = try await client.folders(account: "g")
        #expect(folders.map(\.name) == ["INBOX", "[Gmail]/Trash"])
        #expect(folders.map(\.role) == [.inbox, .trash])
    }

    @Test func movesWithMOVEWhenOffered() async throws {
        let server = FakeServer { line in
            switch line {
            case "A1 CAPABILITY": return ["* CAPABILITY IMAP4rev1 MOVE UIDPLUS", "A1 OK"]
            case #"A2 UID MOVE 42 "Archive""#: return ["* 3 EXPUNGE", "A2 OK Done"]
            default: return []
            }
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.move(uid: 42, to: "Archive")
        #expect(server.written == ["A1 CAPABILITY", #"A2 UID MOVE 42 "Archive""#])
    }

    @Test func copiesAndExpungesWithoutMOVE() async throws {
        let server = FakeServer { line in
            if line == "A1 CAPABILITY" { return ["* CAPABILITY IMAP4rev1 UIDPLUS", "A1 OK"] }
            if let tag = line.split(separator: " ").first, line.contains("UID") { return ["\(tag) OK"] }
            return []
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.move(uid: 7, to: "Trash")
        #expect(server.written == ["A1 CAPABILITY", #"A2 UID COPY 7 "Trash""#, #"A3 UID STORE 7 +FLAGS.SILENT (\Deleted)"#, "A4 UID EXPUNGE 7"])
    }

    @Test func emptiesTheSelectedMailbox() async throws {
        let server = FakeServer { line in
            if let tag = line.split(separator: " ").first { return ["\(tag) OK"] }
            return []
        }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.deleteAll()
        #expect(server.written == [#"A1 UID STORE 1:* +FLAGS.SILENT (\Deleted)"#, "A2 EXPUNGE"])
    }

    @Test func flags() async throws {
        let server = FakeServer { line in line.hasPrefix("A1") ? ["A1 OK"] : line.hasPrefix("A2") ? ["A2 OK"] : [] }
        let client = IMAPClient(host: "t", port: 0)
        try await client.start(server)
        try await client.setFlagged(uid: 5, true)
        try await client.setFlagged(uid: 5, false)
        #expect(server.written == [#"A1 UID STORE 5 +FLAGS.SILENT (\Flagged)"#, #"A2 UID STORE 5 -FLAGS.SILENT (\Flagged)"#])
    }
}

@Suite struct ExchangeInboxTests {
    /// Exchange lists "Inbox"; mail is fetched and kept as "INBOX". Told apart, the inbox showed nothing.
    @Test func inboxIsOneNameWhateverTheCase() {
        let f = Folder(account: "me@outlook.com", name: "Inbox", delimiter: "/", attributes: ["\\HasNoChildren"])
        #expect(f.role == .inbox && f.name == "INBOX")
        #expect(Folder(account: "a", name: "Inbox/Receipts", delimiter: "/", attributes: []).name == "Inbox/Receipts")
    }
}
