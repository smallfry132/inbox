import Testing
import Foundation
@testable import InboxCore

@Suite struct UnsubscribeTests {
    func raw(_ headers: String) -> Data { Data((headers + "\r\n\r\nbody").utf8) }

    @Test func oneClickWebAndMail() throws {
        let u = try #require(Unsubscribe.parse(raw("""
        From: news@shop.example\r
        List-Unsubscribe: <mailto:leave@shop.example?subject=unsubscribe>,\r
         <https://shop.example/u/123>\r
        List-Unsubscribe-Post: List-Unsubscribe=One-Click
        """)))
        #expect(u.oneClick?.absoluteString == "https://shop.example/u/123")
        #expect(u.mail?.absoluteString == "mailto:leave@shop.example?subject=unsubscribe")
        #expect(u.web == nil)
    }

    @Test func withoutPostIsAPageAndHTTPIsIgnored() throws {
        let u = try #require(Unsubscribe.parse(raw("List-Unsubscribe: <https://shop.example/u>, <http://shop.example/plain>")))
        #expect(u.oneClick == nil && u.web?.host == "shop.example" && u.mail == nil)
        #expect(Unsubscribe.parse(raw("Subject: hi")) == nil)
        #expect(Unsubscribe.parse(raw("List-Unsubscribe: <http://only.example/plain>")) == nil)
    }
}

@Suite struct PhishingTests {
    @Test func brandAndAddressInTheName() {
        let fake = Phishing.check(from: Address(name: "PayPal Service", email: "noreply@secure-login.example"), html: nil, text: "")
        #expect(fake.count == 1 && fake[0].contains("Paypal"))
        let shown = Phishing.check(from: Address(name: "support@apple.com", email: "x@mailer.example"), html: nil, text: "")
        #expect(shown.contains { $0.contains("support@apple.com") })
        #expect(Phishing.check(from: Address(name: "PayPal", email: "service@mail.paypal.com"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Tracking Team", email: "a@shop.example"), html: nil, text: "").isEmpty)   // "ing" is a word only
        // Honest senders that used to be flagged.
        #expect(Phishing.check(from: Address(name: "Shop: shipping with UPS", email: "a@shop.example"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Deutsche Post DHL", email: "noreply@deutschepost.de"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Volksbank Mittelhessen", email: "info@vrbank-mh.de"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Steam Deals Weekly", email: "news@games.example"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Instagram", email: "security@mail.instagram.com"), html: nil, text: "").isEmpty)
        // Through Hide My Email: the real sender is before "_at_".
        #expect(Phishing.check(from: Address(name: "Revolut", email: "no-reply_at_revolut_com_b8f0@icloud.com"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "PayPal", email: "service_at_mail_paypal_de_x1@privaterelay.appleid.com"), html: nil, text: "").isEmpty)        // Still caught.
        #expect(!Phishing.check(from: Address(name: "UPS Delivery", email: "x@parcel-help.example"), html: nil, text: "").isEmpty)
        // A prize scam wearing a shop, sent from a throwaway domain that passes DKIM for itself.
        let lidl = Phishing.check(from: Address(name: "Lidl ®", email: "return@gurqzgfq.voidbanana.co.uk"), html: nil, text: "")
        #expect(lidl.count == 1 && lidl[0].contains("voidbanana.co.uk") && lidl[0].contains("Lidl"))
        #expect(Phishing.check(from: Address(name: "Lidl", email: "newsletter@mail.lidl.de"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "ALDI SÜD", email: "info@aldi-sued.de"), html: nil, text: "").isEmpty)
        #expect(Phishing.check(from: Address(name: "Ottos Fahrradladen", email: "a@rad.example"), html: nil, text: "").isEmpty)   // "otto" is a word only
    }

    @Test func linksThatLie() {
        let html = """
        <p><a href="https://evil.example/login">https://www.paypal.com/signin</a>
        <a href="https://shop.example/a">Read more</a>
        <a href='https://news.shop.example/x?a=1&amp;b=2'>shop.example/deals</a>
        <a href="https://xn--pple-43d.com/">Apple</a>
        <a href="http://192.168.1.4/">Click</a></p>
        """
        let signs = Phishing.check(from: Address(name: "Shop", email: "news@shop.example"), html: html, text: "")
        #expect(signs.contains { $0.contains("paypal.com/signin") && $0.contains("evil.example") })
        #expect(signs.contains { $0.contains("xn--pple-43d.com") })
        #expect(signs.contains { $0.contains("192.168.1.4") })
        #expect(!signs.contains { $0.contains("deals") })        // same site behind a subdomain is fine
        #expect(!signs.contains { $0.contains("Read more") })
    }
}

/// A brand's name counts only from the brand's own domains (Christoph's trusted-domains list), not from
/// any domain that has the name in it.
@Suite struct TrustedDomainTests {
    func flagged(_ name: String, _ email: String) -> Bool {
        !Phishing.check(from: Address(name: name, email: email), html: nil, text: "").isEmpty
    }

    @Test func theBrandsOwnDomains() {
        #expect(!flagged("Instagram", "security@mail.instagram.com"))
        #expect(!flagged("Instagram", "notification@facebookmail.com"))
        #expect(!flagged("PayPal", "service@paypal.de"))
        #expect(!flagged("Amazon.co.uk", "order-update@amazon.co.uk"))
        #expect(!flagged("Microsoft account team", "account-security-noreply@accountprotection.microsoft.com"))
        #expect(!flagged("Sparkasse Hannover", "info@sparkasse-hannover.de"))
        #expect(!flagged("Volksbank Mittelhessen", "service@volksbank-mittelhessen.de"))
        #expect(!flagged("Revolut", "no-reply_at_revolut_com_ab12cd@privaterelay.appleid.com"))
        // Found on a real inbox: a short name with a subdomain, the same behind Hide My Email, and another Microsoft domain.
        #expect(!flagged("o2", "service@info.o2.de"))
        #expect(!flagged("DPD", "noreply_at_info_dpd_de_x1y2@privaterelay.appleid.com"))
        #expect(!flagged("Microsoft Rewards", "microsoftrewards@email.microsoftrewards.com"))
    }

    @Test func aDomainThatOnlyHasTheNameInIt() {
        #expect(flagged("Instagram", "no-reply@instagram-help.com"))
        #expect(flagged("PayPal Security", "service@paypal-secure.net"))
        #expect(flagged("Apple Support", "support@apple-id-verify.com"))
        #expect(flagged("Netflix", "billing@netflix.account-update.com"))
    }
}

@Suite struct MailSizeTests {
    /// The mail that iCloud refused: a 30 MB ZIP is about 41 MB as sent, over iCloud's 20 MB.
    @Test func aThirtyMegabyteZipIsTooBigForICloud() throws {
        let sent = Provider.sentSize(attachments: 29_900_000)
        #expect(sent > 40_000_000 && sent < 41_500_000)
        let limit = try #require(Provider.icloud.maxMailBytes)
        #expect(sent > limit)
    }

    @Test func aSmallAttachmentFits() throws {
        let limit = try #require(Provider.icloud.maxMailBytes)
        #expect(Provider.sentSize(attachments: 10_000_000) < limit)
    }

    @Test func ownServersHaveNoKnownLimit() {
        #expect(Provider.detect("me@example.org")?.maxMailBytes == nil)
    }

    @Test func aRefusedSizeSaysWhatToDo() {
        let text = SMTPError.rejected(code: 552, text: "5.3.4 Error: message file too big").errorDescription ?? ""
        #expect(text.contains("too big") && text.contains("link"))
    }
}
