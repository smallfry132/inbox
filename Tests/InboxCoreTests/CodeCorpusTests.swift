import Foundation
import Testing
@testable import InboxCore

/// Real shapes of sign-in code mails, and of mails full of numbers that are
/// not one. A code shown where there is none is the worst mistake here: it
/// lands at the notch and in a notification, so every miss below is checked.
@Suite struct CodeCorpusTests {
    struct Mail { let subject: String; let body: String; var bulk = false; let code: String? }

    static let codes: [Mail] = [
        Mail(subject: "G-482913 is your Google verification code", body: "", code: "482913"),
        Mail(subject: "Your Apple Account code", body: "Your Apple Account code is: 718204\n\nDon't share it with anyone.", code: "718204"),
        Mail(subject: "Microsoft account security code", body: "Please use the following security code for the Microsoft account ab***@icloud.com.\n\nSecurity code: 3814207\n\nIf you don't recognize the Microsoft account, you can click here to remove your email address from that account.", code: "3814207"),
        Mail(subject: "[GitHub] Please verify your device", body: "Hey alex!\n\nA sign in attempt requires further verification because we did not recognize your device. To complete the sign in, enter the verification code on the unrecognized device.\n\nDevice: Safari on macOS\nVerification code: 52918403\n\nIf you did not attempt to sign in to your account, your password may be compromised.", code: "52918403"),
        Mail(subject: "Your Amazon one-time password", body: "To authenticate, please use the following One Time Password (OTP):\n\n209384\n\nDon't share this OTP with anyone.", code: "209384"),
        Mail(subject: "Your verification code", body: "Hi Alex,\n\nUse this code to verify your new device: 591 204\n\nThis code expires in 10 minutes.\n\nLinkedIn Corporation, 1000 W Maude Ave, Sunnyvale, CA 94085", code: "591 204"),
        Mail(subject: "Your ChatGPT code is 604932", body: "Your ChatGPT code is 604932\n\nEnter this temporary verification code to continue.", code: "604932"),
        Mail(subject: "Dein Bestätigungscode", body: "Hallo,\n\ndein Bestätigungscode lautet 830174. Er ist 15 Minuten gültig.\n\nDeine Sparkasse Berlin, Alexanderplatz 2, 10178 Berlin", code: "830174"),
        Mail(subject: "Anmeldung bei PayPal", body: "Ihr Sicherheitscode: 512 908\nGeben Sie diesen Code nicht weiter.", code: "512 908"),
        Mail(subject: "Код подтверждения", body: "Ваш код подтверждения: 4821\n\nНикому не сообщайте этот код.", code: "4821"),
        Mail(subject: "验证码", body: "您的验证码是 392817，10分钟内有效。", code: "392817"),
        Mail(subject: "Revolut", body: "Your Revolut verification code is 284 019. Never share it.", code: "284 019"),
        Mail(subject: "Steam Guard", body: "Here is the login code you need to sign in: 72910\n\nIf you are not trying to log in, change your password.", code: "72910"),
        Mail(subject: "Login code", body: "Your login code: 59302\n\nTelegram", code: "59302"),
        Mail(subject: "Confirm your email", body: "Welcome! Enter this code to confirm your email address:\n\n118 822\n\nThe Netflix team", code: "118 822"),
        Mail(subject: "Two-step verification", body: "Your PIN is 7741. It expires in 5 minutes.", code: "7741"),
        Mail(subject: "Sign in to Trade Republic", body: "Your code: 9035\n\nTrade Republic Bank GmbH, Brunnenstraße 19-21, 10119 Berlin. HRB 244347 B.", code: "9035"),
        // From the real mailbox the rules were checked on: subjects only, no body kept.
        Mail(subject: "Supercell ID Login [151 189]", body: "", code: "151 189"),
        Mail(subject: "Your Vercel security code: 944441", body: "", code: "944441"),
        Mail(subject: "872728 is your 6-digit code", body: "", code: "872728"),
    ]

    static let none: [Mail] = [
        Mail(subject: "Your December: cashback overview", body: "Code: BF2026\nSee the deals ( https://woolsocks.eu/cashback?user_id=f9fb&template_id=d-2a93e1e0812945d6b67b6e60de0c417b )\nGet 20% discount code for the beauty collection until 31 December.", bulk: true, code: nil),
        Mail(subject: "Alex, congrats on ordering your card", body: "View card\n\nRevolut Bank UAB, company code 304580906 and authorisation code of LB002119.\nRevolut Securities Europe UAB (company code: 305799582, address: Konstitucijos ave. 21B, Vilnius, LT-08130).", code: nil),
        Mail(subject: "Deine Bestellung ist unterwegs", body: "Deine Bestellung mit der Nummer #9631553736 wurde versendet.\nHier ist die Sendungsnummer für deine Bestellung: 13309236733967\nRabattcode für deinen nächsten Einkauf: SPORT15", code: nil),
        Mail(subject: "Ihre Rechnung", body: "Rechnungsnummer: 2026-48213\nKundennummer: 5512093\nBetrag: 49,90 €\nBei Fragen: Code der Rechnung angeben.", code: nil),
        Mail(subject: "Order confirmation", body: "Thanks for your order 482913. Use code SAVE10 next time. Total: $59.99", bulk: true, code: nil),
        Mail(subject: "Your flight LH 1234 is confirmed", body: "Booking code: XK9P2L. Flight LH 1234 departs at 10:45 from gate 23. Seat 14C.", code: nil),
        Mail(subject: "Call us", body: "Need help with your code? Call +49 30 1234567 or 0800 123456 (free).", code: nil),
        Mail(subject: "Newsletter", body: "Our dress code for the event on 12.12.2026: smart casual. Tickets 1500 left. Promo code WINTER: 25% off.", bulk: true, code: nil),
        Mail(subject: "Lieferung", body: "Ihr Paket 00340434161094042 kommt heute. PLZ 10119 Berlin. Abholcode in der Filiale nicht nötig.", code: nil),
        Mail(subject: "Bank transfer received", body: "IBAN DE89 3704 0044 0532 0130 00\nBIC COBADEFFXXX\nReference 201394 for your code of conduct training.", code: nil),
        Mail(subject: "Security alert", body: "A new sign-in to your account from Chrome on Windows. Time: 2026-12-04 13:10. Location: Berlin 10115.\nIf this wasn't you, reset your password.", code: nil),
        Mail(subject: "Mobalytics", body: "TFT Set 19 is live! Use creator code MOBA at checkout. 3500 players joined this week. © 2026 Mobalytics, 1234 Market St.", bulk: true, code: nil),
        Mail(subject: "Your code of the week", body: "Weekly coding challenge #4821: write a function that sorts 10000 numbers.", bulk: true, code: nil),
        Mail(subject: "Student? This one is for you!", body: "Get up to 7000 bonus Avios. Membership number 382910455. Code of the offer in your account.", bulk: true, code: nil),
        Mail(subject: "Verify your new device", body: "Hi Alex, we noticed a new sign-in. Was it you? Yes, it was me / No, secure my account.\n\nLinkedIn Corporation, 1000 W Maude Ave, Sunnyvale, CA 94085. Unsubscribe.", code: nil),
        Mail(subject: "Postcode change", body: "Your new postcode 94085 has been saved. Verification of your address happens by letter.", code: nil),
        Mail(subject: "Rabatt", body: "Dein Gutscheincode: 4711 gilt bis 31.12. Mindestbestellwert 50 €.", bulk: true, code: nil),
        Mail(subject: "Shipping update", body: "Tracking 1Z999AA10123456784. Your verification is complete. Order 551209 ships in 2 days.", code: nil),
        Mail(subject: "Kontoauszug", body: "Ihr Kontoauszug Nr. 12 für Konto 4821093 ist da. PIN-Brief folgt separat.", code: nil),
    ]

    /// Written after the rules, to check they hold for mails they weren't tuned on.
    static let unseenCodes: [Mail] = [
        Mail(subject: "Verify your email", body: "Enter 482913 to verify your email address.", code: "482913"),
        Mail(subject: "Mã xác minh", body: "Mã xác minh của bạn là 482913. Mã có hiệu lực trong 10 phút.", code: "482913"),
        Mail(subject: "Ihre TAN", body: "Ihre TAN: 829104\nGültig für die Überweisung an Max Mustermann.", code: "829104"),
        Mail(subject: "Uber", body: "Your Uber code is 4821. Never share this code.", code: "4821"),
        Mail(subject: "Log in to Slack", body: "Use 829-104 to log in to your workspace.", code: "829-104"),
        Mail(subject: "Microsoft account", body: "Use 1234567 as your security code for the account.", code: "1234567"),
        Mail(subject: "Your code", body: "Here is your code:\n\n664 102\n\nIt expires in 15 minutes. If you didn't ask for it, ignore this mail.", code: "664 102"),
    ]

    static let unseenNone: [Mail] = [
        Mail(subject: "Shipped!", body: "Your order #482913 has shipped. Track it with the link below.", code: nil),
        Mail(subject: "Black Friday", body: "Your code: SAVE20. Free shipping over 5000 points.", bulk: true, code: nil),
        Mail(subject: "Your code: SAVE20", body: "Free shipping over 5000. Use your code at checkout.", code: nil),
        Mail(subject: "Bonus", body: "Save 3000 points with code SAVE today.", bulk: true, code: nil),
        Mail(subject: "Tickets", body: "Ticket price: 1234 CZK, booking code AB12CD.", code: nil),
        Mail(subject: "Your PIN letter", body: "Never share your PIN. Questions? Call 030 1234 5678.", code: nil),
        Mail(subject: "Order verified", body: "The verification of order 482913 is complete.", code: nil),
        Mail(subject: "Welcome", body: "Welcome to the club! Your member code is in the app. Join 25000 members today.", bulk: true, code: nil),
    ]

    @Test func holdsForMailsItWasNotTunedOn() {
        for m in Self.unseenCodes {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if got != m.code { print("MISSED (unseen): \(m.subject) → \(got ?? "nil"), wanted \(m.code ?? "nil")") }
            #expect(got == m.code, "\(m.subject)")
        }
        for m in Self.unseenNone {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if let got { print("FALSE CODE (unseen): \(m.subject) → \(got)") }
            #expect(got == nil, "\(m.subject)")
        }
    }

    /// 45 mails written by someone who never saw this detector (Fixtures/code-mails.json):
    /// 15 with a code, 30 full of numbers that aren't one. All must come out right.
    @Test func independentSet() throws {
        struct Fixture: Decodable { let subject: String; let body: String; let bulk: Bool; let code: String? }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/code-mails.json")
        let mails = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        #expect(mails.count == 45)
        for m in mails {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if got != m.code { print("INDEPENDENT: \(m.subject) → \(got ?? "nil"), wanted \(m.code ?? "nil")") }
            #expect(got == m.code, "\(m.subject)")
        }
    }

    @Test func findsRealCodes() {
        for m in Self.codes {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if got != m.code { print("MISSED: \(m.subject) → \(got ?? "nil"), wanted \(m.code ?? "nil")") }
            #expect(got == m.code, "\(m.subject)")
        }
    }

    @Test func showsNoCodeWhereThereIsNone() {
        for m in Self.none {
            let got = CodeDetector.find(subject: m.subject, body: m.body, bulk: m.bulk)
            if let got { print("FALSE CODE: \(m.subject) → \(got)") }
            #expect(got == nil, "\(m.subject): \(got ?? "")")
        }
    }
}
