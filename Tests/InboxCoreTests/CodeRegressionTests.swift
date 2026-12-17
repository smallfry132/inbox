import Testing
@testable import InboxCore

/// A tester's report, December 2026: each miss and false code as made-up mails.
/// Codes come back as written (spaces and dashes kept); copying strips them.
@Suite struct CodeRegressionTests {
    struct Mail { let subject: String; let body: String; var bulk = false; let code: String? }

    static let mails: [Mail] = [
        // 1. Two groups of four, or three and four.
        Mail(subject: "Your sign-in code", body: "Your code is 1234 5678", code: "1234 5678"),
        Mail(subject: "Verify your email", body: "Your code: 4821-9037", code: "4821-9037"),
        // 2. Other-number words only as words.
        Mail(subject: "OTP", body: "OTP for your transaction of INR 25000 is 482019", code: "482019"),
        Mail(subject: "Anmeldung", body: "Login-Code für Heinrich: 482019", code: "482019"),
        Mail(subject: "Your sign-in code", body: "sign-in code (shown in the border below): 482019", code: "482019"),
        Mail(subject: "Verify", body: "verification code to navigate: 482019", code: "482019"),
        // 6. Apple: the code alone, its paragraph above says "code".
        Mail(subject: "Verify your Apple Account email address",
             body: "Enter the following code in the window where you began creating your new Apple Account.\n\n583014\n\nVerification codes expire after 10 minutes.",
             code: "583014"),
        // 7. "Konto" is the account the code is for, not a number's name.
        Mail(subject: "DB Konto", body: "Ihr Bestätigungscode für Ihr DB Konto: 582913", code: "582913"),
        // 8. Promo codes.
        Mail(subject: "Your code inside", body: "code: SAVE20", bulk: true, code: nil),
        Mail(subject: "Your code", body: "Here is your code: WINTER25", code: nil),
        Mail(subject: "Your code", body: "Merry Christmas! Your code: XMAS24", code: nil),
        Mail(subject: "Your code", body: "Hi! Please use code 482019 for 10% off.", code: nil),
        // 9. Codes that aren't for signing in.
        Mail(subject: "Ihre Sendung", body: "Ihre Paket-PIN: 4821", code: nil),
        Mail(subject: "Welcome to your stay", body: "WiFi code: 48291027", code: nil),
        Mail(subject: "Your stay", body: "Door code: 4829", code: nil),
        Mail(subject: "Ihre Wohnung", body: "Ihr Türcode: 4829", code: nil),
        Mail(subject: "Your gift", body: "Your gift card code: 4829-1027-3849", code: nil),
        Mail(subject: "Dein Konzert", body: "Dein Ticketcode: 48291027", code: nil),
        Mail(subject: "Your hotel booking", body: "Confirmation code: 48291027\nCheck-in from 15:00.", code: nil),
        Mail(subject: "Sign in for the new version", body: "Sign in to get version 4.8.2 build 48291.", code: nil),
        // 10. Misses.
        Mail(subject: "Welcome to Acme!", body: "Thanks for joining.\nYour verification code: 482019", bulk: true, code: "482019"),
        Mail(subject: "Ihr Einmalpasswort", body: "Ihr Einmalpasswort: 482019", code: "482019"),
        Mail(subject: "Security", body: "Your one-time password: 482019", code: "482019"),
        Mail(subject: "动态码", body: "您的动态码为482019。", code: "482019"),
        Mail(subject: "校验码", body: "校验码：482019", code: "482019"),
        Mail(subject: "确认码", body: "您的确认码是482019", code: "482019"),
        Mail(subject: "Your sign-in code", body: "Your code: MX4-K9P", code: "MX4-K9P"),
        Mail(subject: "Your Steam account: Access from new computer", body: "Steam Guard code:\n\nQ9RTX\n\nThe Steam Team", code: "Q9RTX"),
        Mail(subject: "Ihre TAN", body: "Ihre TAN für die Überweisung von 120,00 EUR an Max Mustermann lautet: 583920", code: "583920"),
    ]

    @Test func testerReport() {
        for m in Self.mails {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if got != m.code { print("REGRESSION: \(m.subject) | \(m.body.prefix(40)) → \(got ?? "nil"), wanted \(m.code ?? "nil")") }
            #expect(got == m.code, "\(m.subject): \(m.body)")
        }
    }

    // 3, 4. HTML: table cells apart, entities and zero-width spaces gone.
    @Test func htmlText() {
        let cells = MIME.stripHTML("<table><tr><td>Your verification code</td><td>738201</td></tr></table>")
        #expect(CodeDetector.find(subject: "Verify", body: cells) == "738201")
        #expect(CodeDetector.find(subject: "Sign in", body: MIME.stripHTML("<p>Your code&#58;&nbsp;<b>592018</b></p>")) == "592018")
        #expect(CodeDetector.find(subject: "Sign in", body: MIME.stripHTML("<p>Your code:</p><p>&#8203;592018</p>")) == "592018")
        #expect(CodeDetector.find(subject: "Sign in", body: "Your code:\n\n\u{200B}592018\u{FEFF}\n") == "592018")
    }

    // 5. A plain part that says "view this in HTML", the code only in the HTML.
    @Test func htmlOnlyCode() {
        let body = MIME.Body(text: "Your mail app can't show this mail.", html: "<p>Your sign-in code is <b>592018</b></p>", attachments: [])
        #expect(CodeDetector.find(subject: "Sign in", in: body) == "592018")
        #expect(CodeDetector.find(subject: "Sign in", in: nil) == nil)
    }
}
