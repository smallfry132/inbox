import Testing
@testable import InboxCore

/// Codes of letters and digits, and the look-alikes that must stay quiet.
@Suite struct CodeLettersTests {
    struct Mail { let subject: String; let body: String; var bulk = false; let code: String? }

    static let mails: [Mail] = [
        // name.com: the shape that was missed.
        Mail(subject: "Your requested validation information",
             body: "Verify Your Contact Information\n\nYour verification code:\n\n7BF7C5\n\nReturn to verification page\n\nUse the above verification code to validate the email address associated with your domain and/or account.",
             code: "7BF7C5"),
        Mail(subject: "Your sign-in code", body: "Your one-time code is: K7P2Q9\nIt expires in 10 minutes.", code: "K7P2Q9"),
        Mail(subject: "Bestätige deine Anmeldung", body: "Dein Code lautet 4XH7TQ. Gib ihn in der App ein.", code: "4XH7TQ"),
        Mail(subject: "Verify your email", body: "Enter this verification code to continue:\n\nAB12CD\n", code: "AB12CD"),
        // A number in the same mail still wins.
        Mail(subject: "Your verification code", body: "Your verification code is 482913.\nReference: XK29PL", code: "482913"),

        // Look-alikes.
        Mail(subject: "Winter sale", body: "Use code WINTER25 at checkout for 25% off.", code: nil),
        Mail(subject: "Dein Gutschein", body: "Dein Code: SPAR20X für 20 % Rabatt im Shop.", code: nil),
        Mail(subject: "Flugbuchungsbestätigung", body: "Pegasus Airlines PC1034 | Economy | Airbus A321\nBuchungscode der Fluggesellschaft: 2NMAW8", code: nil),
        Mail(subject: "Your order", body: "Order code: AB12CD9\nThanks for shopping with us.", code: nil),
        Mail(subject: "Welcome", body: "Your account ID is X7Y8Z9Q. Log in any time.", code: nil),
        Mail(subject: "Weekly update", body: "The new M4 chip and the A18 Pro: what changed in 2026.", code: nil),
        // Mailing list, subject not about a code.
        Mail(subject: "News from us", body: "Verification code: Q8W7E6\n", bulk: true, code: nil),
        // A code word, but nothing about signing in.
        Mail(subject: "Party", body: "The dress at the door: code BLUE77 gets you in.", code: nil),
    ]

    @Test func lettered() {
        for m in Self.mails {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if got != m.code { print("LETTERS: \(m.subject) → \(got ?? "nil"), wanted \(m.code ?? "nil")") }
            #expect(got == m.code, "\(m.subject)")
        }
    }
}
