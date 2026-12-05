import Foundation
import Testing
@testable import InboxCore

@Suite struct MboxTests {
    @Test func separatorLineAndEscapedFromLines() {
        let raw = Data("Subject: Hi\r\nFrom: a@b.de\r\n\r\nFrom here on, all good.\r\n>From the archive\r\nbye\r\n".utf8)
        let out = String(decoding: Mbox.entry(raw, from: "a@b.de", date: Date(timeIntervalSince1970: 1_796_464_920)), as: UTF8.self)
        #expect(out.hasPrefix("From a@b.de Sat Dec 5 10:02:00 2026\n"))
        #expect(out.contains("\nFrom: a@b.de\n"))                 // a header, no space after From: left alone
        #expect(out.contains("\n>From here on, all good.\n"))
        #expect(out.contains("\n>>From the archive\n"))
        #expect(out.hasSuffix("bye\n\n"))
        #expect(!out.contains("\r"))
    }

    @Test func oddSendersAndBytes() {
        let raw = Data([0x53, 0x3A, 0x20, 0xE4, 0x0A])          // "S: ä" in Latin-1, not UTF-8
        let out = Mbox.entry(raw, from: "", date: Date(timeIntervalSince1970: 0))
        #expect(String(decoding: out.prefix(19), as: UTF8.self) == "From MAILER-DAEMON ")
        #expect(out.contains(0xE4))
    }
}
