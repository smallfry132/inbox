import Foundation
import Testing
@testable import InboxCore

@Suite struct RichTextTests {
    func body(_ html: String) -> String {
        let s = html.components(separatedBy: "<body>")[1]
        return String(s.dropLast("</body></html>".count))
    }

    @Test func eachStyle() {
        let p = RichParagraph([
            RichRun("a", RichStyle(bold: true)), RichRun("b", RichStyle(italic: true)),
            RichRun("c", RichStyle(underline: true)), RichRun("d", RichStyle(strike: true)),
            RichRun("e", RichStyle(font: "Georgia")), RichRun("f", RichStyle(size: 18)),
            RichRun("g", RichStyle(color: "#d70015")),
        ])
        #expect(body(RichText.html([p])) == "<div><b>a</b><i>b</i><u>c</u><s>d</s>"
            + "<span style=\"font-family:Georgia, serif\">e</span><span style=\"font-size:18px\">f</span>"
            + "<span style=\"color:#d70015\">g</span></div>")
    }

    @Test func nestingAndMergedRuns() {
        let s = RichStyle(bold: true, italic: true, font: "Times New Roman", link: "https://x.example/?a=1&b=2")
        let html = body(RichText.html([RichParagraph([RichRun("Hi ", s), RichRun("there", s)], alignment: .center)]))
        #expect(html == "<div style=\"text-align:center\"><a href=\"https://x.example/?a=1&amp;b=2\">"
            + "<span style=\"font-family:&#39;Times New Roman&#39;, Times, serif\"><b><i>Hi there</i></b></span></a></div>")
    }

    @Test func escapesTextAndDropsUnsafeLinks() {
        let html = body(RichText.html([RichParagraph([RichRun("<script>&\"'", RichStyle(link: "javascript:alert(1)")),
                                                      RichRun("x", RichStyle(link: " JavaScript:alert(1)")),
                                                      RichRun("y", RichStyle(color: "red;background:url(x)"))])]))
        #expect(html == "<div>&lt;script&gt;&amp;&quot;&#39;xy</div>")
        #expect(RichText.safeLink("mailto:a@b.de") == "mailto:a@b.de")
        #expect(RichText.safeLink("data:text/html,x") == nil)
    }

    @Test func listsQuotesAndEmptyLines() {
        let lines = ["Plan:", "• one", "• two", "1. first", "2. second", "", "On Monday, Mara wrote:", "> Hello", ">", "> > old"]
        let html = body(RichText.html(lines.map { RichParagraph([RichRun($0)]) }))
        #expect(html == "<div>Plan:</div><ul><li>one</li><li>two</li></ul><ol><li>first</li><li>second</li></ol><div><br></div>"
            + "<div>On Monday, Mara wrote:</div><blockquote style=\"margin:0 0 0 0.8ex;border-left:2px solid #ccc;padding-left:1ex\">"
            + "<div>Hello</div><div><br></div><blockquote style=\"margin:0 0 0 0.8ex;border-left:2px solid #ccc;padding-left:1ex\">"
            + "<div>old</div></blockquote></blockquote>")
    }

    @Test func markerSplitAcrossStyledRuns() {
        let p = RichParagraph([RichRun("• "), RichRun("bold", RichStyle(bold: true))])
        #expect(body(RichText.html([p])) == "<ul><li><b>bold</b></li></ul>")
    }

    @Test func formattingNeedsMoreThanText() {
        #expect(!RichText.hasFormatting([RichParagraph([RichRun("• plain"), RichRun("> quote")])]))
        #expect(RichText.hasFormatting([RichParagraph([RichRun("x")], alignment: .right)]))
        #expect(RichText.hasFormatting([RichParagraph([RichRun("x", RichStyle(underline: true))])]))
    }

    @Test func roundTripsItsOwnHTML() {
        let ps = [
            RichParagraph([RichRun("Hello "), RichRun("you", RichStyle(bold: true, underline: true, size: 24, color: "#0040dd"))], alignment: .center),
            RichParagraph([RichRun("• "), RichRun("Courier", RichStyle(font: "Courier"))]),
            RichParagraph([RichRun("1. a & <b>")]),
            RichParagraph([RichRun("2. link", RichStyle(link: "https://x.example/a?b=1&c=\"2\""))]),
            RichParagraph([]),
            RichParagraph([RichRun("> quoted")]),
            RichParagraph([RichRun(">")]),
            RichParagraph([RichRun("> > deeper")]),
            RichParagraph([RichRun("> • quoted item")]),
            RichParagraph([RichRun("after", RichStyle(italic: true, strike: true, font: "Times New Roman"))]),
        ]
        let back = RichText.parse(RichText.html(ps))
        #expect(back?.map(\.text) == ps.map(\.text))
        #expect(back?.map(\.alignment) == ps.map(\.alignment))
        #expect(back?[0].runs.last?.style == ps[0].runs.last?.style)
        #expect(back?[1].runs.last?.style.font == "Courier")
        #expect(back?[3].runs.last?.style.link == "https://x.example/a?b=1&c=\"2\"")
        #expect(back?.last?.runs.first?.style == ps.last?.runs.first?.style)
        #expect(RichText.parse("<p><b>someone else's</b></p>") == nil)
    }

    @Test func returnContinuesALists() {
        #expect(RichText.continueList("• milk") == "• ")
        #expect(RichText.continueList("9. nine") == "10. ")
        #expect(RichText.continueList("> • q") == "> • ")
        #expect(RichText.continueList("• ") == "")
        #expect(RichText.continueList("plain") == nil)
        #expect(RichText.continueList("2026. year") == nil)
    }
}

@Suite struct RichLineEditTests {
    @Test func listsOnAndOff() {
        let on = RichText.listEdits(["milk", "> eggs", "1. bread"], .bullet)
        #expect(on.map { $0!.at } == [0, 2, 0])
        #expect(on.map { $0!.length } == [0, 0, 3])
        #expect(on.map { $0!.insert } == ["• ", "• ", "• "])
        #expect(RichText.listEdits(["a", "b"], .number).map { $0!.insert } == ["1. ", "2. "])
        let off = RichText.listEdits(["• a", "> • b"], .bullet)
        #expect(off.map { $0!.insert } == ["", ""])
        #expect(off.map { $0!.at } == [0, 2])
    }

    @Test func quoteLevels() {
        #expect(RichText.quoteEdit("x", by: 1)! == (0, 0, "> "))
        #expect(RichText.quoteEdit("> x", by: -1)! == (0, 2, ""))
        #expect(RichText.quoteEdit(">", by: -1)! == (0, 1, ""))
        #expect(RichText.quoteEdit("x", by: -1) == nil)
    }
}

@Suite struct RichMailTests {
    let me = Address(name: "", email: "me@icloud.com")
    let html = RichText.html([RichParagraph([RichRun("Hi", RichStyle(bold: true))])])

    func raw(_ m: OutgoingMessage) throws -> String { String(decoding: try m.rfc822(), as: UTF8.self) }

    @Test func plainMailStaysPlain() throws {
        let s = try raw(OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de")], subject: "x", body: "Hi"))
        #expect(!s.contains("multipart"))
        #expect(!s.contains("text/html"))
    }

    @Test func formattedMailIsAlternative() throws {
        var m = OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de")], subject: "x", body: "Hi")
        m.html = html
        let data = try m.rfc822()
        let s = String(decoding: data, as: UTF8.self)
        #expect(s.contains("Content-Type: multipart/alternative"))
        #expect(!s.contains("multipart/mixed"))
        #expect(s.range(of: "text/plain")!.lowerBound < s.range(of: "text/html")!.lowerBound)
        let body = MIME.body(of: data)
        #expect(body.text == "Hi")
        #expect(body.html?.contains("<b>Hi</b>") == true)
    }

    @Test func formattedMailWithAttachmentIsMixed() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).txt")
        try Data("made up".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var m = OutgoingMessage(from: me, to: [Address(name: "", email: "a@b.de")], subject: "x", body: "Hi")
        m.html = html
        m.attachments = [file]
        let data = try m.rfc822()
        let s = String(decoding: data, as: UTF8.self)
        #expect(s.range(of: "multipart/mixed")!.lowerBound < s.range(of: "multipart/alternative")!.lowerBound)
        let body = MIME.body(of: data)
        #expect(body.text == "Hi")
        #expect(body.attachments == [file.lastPathComponent])
        #expect(body.html != nil)
    }

    @Test func draftKeepsItsFormatting() throws {
        var m = OutgoingMessage(from: me, to: [], subject: "x", body: "Hi")
        m.html = html
        let back = Draft.fromServer(try m.rfc822(draft: true), sender: me).message
        #expect(back.body == "Hi")
        #expect(back.html == html)
        #expect(Draft.changed(back, from: OutgoingMessage(from: me, to: [], subject: "x", body: "Hi", messageID: back.messageID)))
    }
}
