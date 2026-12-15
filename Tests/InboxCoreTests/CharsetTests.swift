import Foundation
import Testing
@testable import InboxCore

/// Text in its charset, without "Ã¤" soup.
@Suite struct CharsetTests {
    let umlauts = "Grüße aus Köln: Straße, Bäcker, Öl."

    @Test func utf8CutShortStaysUTF8() {
        var data = Data(umlauts.utf8)
        data.append(0xC3)   // the first byte of an "ä", the rest cut off by a partial fetch
        #expect(MIME.string(data, charset: "utf-8") == umlauts)
    }

    @Test func utf8LabelledLatin1IsReadAsUTF8() {
        #expect(MIME.string(Data(umlauts.utf8), charset: "iso-8859-1") == umlauts)
        #expect(MIME.string(Data(umlauts.utf8), charset: "windows-1252") == umlauts)
    }

    @Test func realLatin1StaysLatin1() {
        let latin = umlauts.data(using: .isoLatin1)!
        #expect(MIME.string(latin, charset: "iso-8859-1") == umlauts)
        // Unlabelled Latin-1 (not valid UTF-8): Windows-1252, which also has € and curly quotes.
        #expect(MIME.string(latin, charset: "") == umlauts)
        #expect(MIME.string(Data([0x80, 0x20, 0x93, 0x61, 0x94]), charset: "") == "€ “a”")
    }

    @Test func aStrayBadByteDoesntTurnEverythingToSoup() {
        var data = Data((umlauts + " " + String(repeating: "Ä", count: 200)).utf8)
        data.insert(0xFF, at: 10)
        let s = MIME.string(data, charset: "utf-8")!
        #expect(s.contains("Köln") && s.contains("Bäcker") && !s.contains("Ã"))
    }

    @Test func rawLatin1HeaderIsReadRight() {
        var raw = Data("From: J".utf8); raw.append(0xFC); raw.append(contentsOf: Data("rgen <j@x.example>\r\nSubject: Gr".utf8))
        raw.append(0xFC); raw.append(0xDF); raw.append(contentsOf: Data("e\r\n\r\nHallo".utf8))
        #expect(MIME.Part(raw).headers["subject"] == "Grüße")
        #expect(MIME.Part(raw).headers["from"] == "Jürgen <j@x.example>")
    }

    @Test func soupKeptBeforeIsFetchedAgain() throws {
        let db = try MailDB(path: ":memory:")
        let soup = MessageSummary(accountID: "a", uid: 1, from: Address(name: "B", email: "b@x.example"), subject: "s", date: Date())
        let fine = MessageSummary(accountID: "a", uid: 2, from: Address(name: "B", email: "b@x.example"), subject: "s", date: Date())
        db.saveBody(MIME.Body(text: "GrÃ¼ÃŸe aus KÃ¶ln", attachments: []), for: soup)
        db.saveBody(MIME.Body(text: "Grüße aus Köln, São Paulo", attachments: []), for: fine)
        #expect(db.forgetGarbledBodies() == 1)
        #expect(db.body(of: soup) == nil && db.body(of: fine) != nil)
    }

    @Test func quotedPrintableKeepsRaw8BitBytes() {
        // "Grüße" with the ü and ß as raw Latin-1 bytes, as some senders put them.
        var raw = Data("Gr".utf8); raw.append(0xFC); raw.append(0xDF); raw.append(contentsOf: Data("e".utf8))
        #expect(QuotedPrintable.decode(bytes: Array(raw)) == raw)
        #expect(QuotedPrintable.decode("a=3Db=C3=A4") == Data("a=bä".utf8))
    }
}
