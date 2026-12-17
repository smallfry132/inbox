import Foundation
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

    @Test func paddingAndEntitiesAreGone() {
        let ebay = "Weitere Informationen liegen bei.\n\n&#847;&zwnj; &#847;&zwnj; &#847;&zwnj;\u{200B}\nIhre Bestellung &amp; Versand"
        #expect(MailPreview.text(ebay) == "Weitere Informationen liegen bei. Ihre Bestellung & Versand")
        #expect(MailPreview.clean("a\n\n\n\n&nbsp;b") == "a\n\nb")
        #expect(MailPreview.clean("&#847;\u{200C} &#847;\u{200C} Hallo") == "Hallo")
    }

    /// A newsletter's whole style sheet in its text (Preply's): cleaned in a blink, not minutes.
    @Test func longStyleSheetsAreQuick() {
        let rule = ".tableClass td.cell a:hover, .col-2 > .x span[data-a=\"b\"] { margin: 0px 0px; padding: 0 } "
        let unclosed = "self .tableClass td.cell .x .y .z .w .v .u .t .s { margin: 0px 0px; padding: 0 "
        let text = "Show up for your future " + String(repeating: rule, count: 400) + String(repeating: unclosed, count: 40) + " Your lesson is at 10."
        let start = Date()
        _ = MailPreview.clean(text)
        _ = Renewals.find(in: text)
        #expect(Date().timeIntervalSince(start) < 1, "took \(Date().timeIntervalSince(start)) s")
    }

    @Test func styleSheetsInTheTextAreGone() {
        #expect(MailPreview.text("Show up for your future self .tableClass { margin: 0px 0px; padding: 0 } Your lesson is at 10.")
                == "Show up for your future self Your lesson is at 10.")
        #expect(MailPreview.clean("Hi\n@media screen and (max-width:600px) { .col { width: 100% !important; } td { display: block; } }\nBye")
                == "Hi\n\nBye")
        #expect(MailPreview.clean("Lesson soon .tableClass { margin: 0px 0px") == "Lesson soon")
        #expect(MailPreview.clean("Use {name} in templates.") == "Use {name} in templates.")
        // Rules back to back, or first in the text: nothing before them to look at.
        #expect(MailPreview.clean("{ margin: 0 }{ padding: 0 } Hi") == "Hi")
        #expect(MailPreview.clean(".a { margin: 0 } .b { padding: 0 }") == "")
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

    /// Preply's plain text, as its template left it: the preview reads as the mail does.
    @Test func templateLeftoversLeaveThePreview() {
        let text = "Book your next %(subject_name)s lesson .tableClass (Optional) This text will appear in the inbox preview, but not the email body. It can be used to supplement the email subject line or even summarize the email's main message. Pick a time that works."
        #expect(MailPreview.clean(text) == "Book your next lesson Pick a time that works.")
        #expect(MailPreview.clean("Hi {{ first_name }}, *|FNAME|* welcome") == "Hi , welcome")
        // Ordinary words with a dot stay: a domain, a file, a version.
        #expect(MailPreview.clean("See example.com, report.pdf and .NET 8 on node.js") == "See example.com, report.pdf and .NET 8 on node.js")
    }

    /// Seen in a real list: Airbnb's "%opentrack% https://…", GitHub's "( https://github.com/… )",
    /// name.com's "[Name.com Logo](https://…)". The preview shows the words, not the links.
    @Test func linksAndUnfilledPlaceholdersLeaveThePreview() {
        #expect(MailPreview.text("%opentrack% https://www.airbnb.example/track?x=1\nYour receipt for the stay") == "Your receipt for the stay")
        #expect(MailPreview.text("( https://github.com/education )\nBuild skills this winter") == "Build skills this winter")
        #expect(MailPreview.text("[Name.com Logo](https://www.name.example/logo.png)\nFlash sale on domains") == "Flash sale on domains")
        #expect(MailPreview.text("Read more at https://example.com/a now") == "Read more at now")
    }
}

