import Foundation
import Testing
@testable import InboxCore

@Suite struct HTMLTextTests {
    let html = """
        <html><head><title>Bestellung</title><style>p { color: red }</style></head>
        <body><h1>Deine Bestellung</h1><p>Sie kommt <b>morgen</b> &amp; ist versandt.</p>
        <!-- Tracking Kommentar --><script>var x = "Text";</script><a href="https://x.example/de">Zum Shop</a> 42 €</body></html>
        """

    @Test func findsOnlyReadableText() {
        let texts = HTMLText.runs(html).map { HTMLText.decode(String(html[$0])).trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(texts == ["Deine Bestellung", "Sie kommt", "morgen", "& ist versandt.", "Zum Shop"])
    }

    @Test func putsTranslationsBackInPlace() {
        let runs = HTMLText.runs(html)
        let out = HTMLText.replacing(html, runs, with: ["Your order", "It arrives", "tomorrow", "& has shipped <today>.", "To the shop"])
        #expect(out.contains("<h1>Your order</h1>"))
        #expect(out.contains("<p>It arrives <b>tomorrow</b> &amp; has shipped &lt;today&gt;.</p>"))
        #expect(out.contains("<a href=\"https://x.example/de\">To the shop</a> 42 €"))
        #expect(out.contains("<style>p { color: red }</style>"))           // untouched
        #expect(out.contains("<title>Bestellung</title>"))
        #expect(out.contains("var x = \"Text\";"))
    }

    @Test func decodesEntities() {
        #expect(HTMLText.decode("A&nbsp;&#8211;&#x2014;&lt;b&gt; &unknown; &") == "A\u{00A0}–—<b> &unknown; &")
    }
}
