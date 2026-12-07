import Testing
@testable import InboxCore

@Suite struct MailPreviewTests {
    @Test func newTextOnlyFolded() {
        let body = """
        Hi!

        Thursday at 10   works for us.
        See you there.
        --
        Mara
        """
        #expect(MailPreview.text(body) == "Hi! Thursday at 10 works for us. See you there.")
    }

    @Test func stopsAtTheQuote() {
        let body = "Perfect, thanks.\n\nOn Dec 6, 2026 at 10:09 PM, Mara wrote:\n> Thursday at 10?"
        #expect(MailPreview.text(body) == "Perfect, thanks.")
        #expect(MailPreview.text("Passt.\nAm 6. Dez. 2026 um 22:09 schrieb Mara:\n> Donnerstag?") == "Passt.")
    }

    @Test func longTextEndsWithAnEllipsis() {
        let text = MailPreview.text(String(repeating: "word ", count: 100), limit: 50)
        #expect(text.count == 50)
        #expect(text.hasSuffix("…"))
    }

    @Test func emptyStaysEmpty() {
        #expect(MailPreview.text("\n\n> only a quote\n") == "")
    }
}
