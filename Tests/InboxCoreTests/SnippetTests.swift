import Foundation
import Testing
@testable import InboxCore

@Suite struct SnippetTests {
    @Test func findsTheWordBeingTyped() {
        let t = SnippetTyping.token(old: "Our address is ;;s\n\n-- \nQ", new: "Our address is ;;st\n\n-- \nQ")
        #expect(t?.word == "st" && t?.start == 15 && t?.length == 4)
        #expect(SnippetTyping.token(old: "x", new: "x;;")?.word == "")
        #expect(SnippetTyping.token(old: "a ;;st", new: "a ;;st ") == nil)        // a space ends it
        #expect(SnippetTyping.token(old: "a ;;stx", new: "a ;;st") == nil)        // deleting
        #expect(SnippetTyping.token(old: "hello", new: "hello!") == nil)
    }

    @Test func exactKeyComesFirst() {
        let s = [Snippet(name: "Studio address", key: "studio", text: "A"), Snippet(name: "Signature long", key: "st", text: "B"),
                 Snippet(name: "Invoice", key: "inv", text: "C")]
        #expect(SnippetTyping.matches("st", in: s).map(\.key) == ["st", "studio"])
        #expect(SnippetTyping.matches("inv", in: s).map(\.text) == ["C"])
        #expect(SnippetTyping.matches("", in: s).count == 3)
    }

    @Test func templatesFillNameAndDate() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let filled = MailTemplate.fill("Hi {name},\nas of {date}, {project} is done.", firstName: "Lena", date: date)
        #expect(filled.hasPrefix("Hi Lena,\nas of "))
        #expect(filled.contains("{project} is done."))
        #expect(MailTemplate.fill("Hi {name},", firstName: "", date: date) == "Hi,")
    }
}
