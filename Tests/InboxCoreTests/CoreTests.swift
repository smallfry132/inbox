import Foundation
import Testing
@testable import InboxCore

@Suite struct CodeDetectorTests {
    @Test func findsCodeNearKeyword() {
        #expect(CodeDetector.find(subject: "Your sign-in code", body: "Use 482913 to sign in. It expires in 10 minutes.") == "482913")
    }

    @Test func notEveryNumberNearAWord() {
        // "pin" inside a word, a postcode, a job id in a link, a promo code.
        #expect(CodeDetector.find(subject: "Shopping tips", body: "Your order ships to 91208 Erlangen.") == nil)
        #expect(CodeDetector.find(subject: "New job", body: "Login to see it: https://jobs.example/job/91208 now") == nil)
        #expect(CodeDetector.find(subject: "Sale", body: "Use promo code at checkout, ends 31.12. Order 482913") == nil)
        #expect(CodeDetector.find(subject: "Your code", body: "Postcode 40219, code 552190") == "552190")
        // A newsletter needs "code" in its subject.
        #expect(CodeDetector.find(subject: "Du passt perfekt", body: "Anmelden mit Code 91208 hier", bulk: true) == nil)
        #expect(CodeDetector.find(subject: "Dein Anmeldecode", body: "Code: 448812", bulk: true) == "448812")
        // German compounds still count.
        #expect(CodeDetector.find(subject: "Zugang", body: "Ihr Zugangscode lautet 774109") == "774109")
    }

    @Test func keepsSpacedCodes() {
        #expect(CodeDetector.find(subject: "Verification", body: "Your code is 482 913") == "482 913")
    }

    @Test func russianAndGerman() {
        #expect(CodeDetector.find(subject: "Яндекс ID", body: "Ваш код подтверждения: 5521") == "5521")
        #expect(CodeDetector.find(subject: "Anmeldung", body: "Dein Bestätigungscode lautet 778201.") == "778201")
    }

    @Test func ignoresMailWithoutKeyword() {
        #expect(CodeDetector.find(subject: "Order 123456 shipped", body: "Total 49.90 EUR, tracking 99887766") == nil)
    }

    @Test func skipsYearsAndPrices() {
        #expect(CodeDetector.find(subject: "Your code", body: "© 2026 Example. Code: 3391. Price 12.50") == "3391")
    }

    /// A bank's legal footer: a company code, an authorisation code, a Lithuanian postcode.
    @Test func ignoresLegalFooters() {
        let body = """
            Alex, congrats on ordering your card. View card.
            Revolut Bank UAB, company code 304580906 and authorisation code of LB002119.
            Revolut Securities Europe UAB (company code: 305799582, address: Konstitucijos ave. 21B, Vilnius, LT-08130).
            """
        #expect(CodeDetector.find(subject: "Alex, congrats on ordering your card", body: body) == nil)
        #expect(CodeDetector.find(subject: "Your code", body: "Your sign-in code is 482913. Zürich, CH-8001") == "482913")
    }

    /// A newsletter with a promo code and digits inside a hex tracking id: no sign-in code.
    @Test func ignoresIdsInLinksAndWords() {
        let body = """
            See the deals ( https://shop.example/cashback?user_id=f9fb&template_id=d-2a93e1e0812945d6b67b6e60de0c417b )
            Black Friday Code: BF2026
            Order ref A81234567B
            """
        #expect(CodeDetector.find(subject: "Your December deals", body: body) == nil)
        #expect(CodeDetector.find(subject: "Sign in", body: "Your code is 482913 ( https://x.example/?t=ab0812945cd )") == "482913")
    }
}

@Suite struct ProviderTests {
    @Test func detectsKnownProviders() {
        #expect(Provider.detect("me@icloud.com") == .icloud)
        #expect(Provider.detect("Someone@GMAIL.com") == .gmail)
        #expect(Provider.detect("x@hotmail.com") == .outlook)
        #expect(Provider.detect("x@yahoo.co.uk") == .yahoo)
        #expect(Provider.detect("x@ya.ru") == .yandex)
        #expect(Provider.detect("x@gmx.de") == .gmx)
        #expect(Provider.detect("x@gmx.com")?.imapHost == "imap.gmx.com")
        #expect(Provider.detect("x@web.de") == .webde)
        #expect(Provider.detect("x@magenta.de") == .tonline)
        #expect(Provider.detect("x@posteo.net") == .posteo)
        #expect(Provider.detect("x@mailbox.org") == .mailboxOrg)
        #expect(Provider.detect("x@aol.de") == .aol)
        #expect(Provider.detect("x@zohomail.com") == .zoho)
        #expect(Provider.detect("x@zoho.eu")?.smtpHost == "smtp.zoho.eu")
        #expect(Provider.detect("x@zoho.eu")?.id == "zoho")
    }

    /// Made-up hosts in the shapes each provider's MX takes.
    @Test func findsTheProviderBehindAnOwnDomain() {
        #expect(Provider.forMX(["alt1.aspmx.l.google.com"])?.name == "Google Workspace")
        #expect(Provider.forMX(["smtp.google.com."])?.id == "gmail")
        #expect(Provider.forMX(["mx02.mail.icloud.com"])?.id == "icloud")
        #expect(Provider.forMX(["in9-smtp.messagingengine.com"]) == .fastmail)
        #expect(Provider.forMX(["mx.yandex.net"]) == .yandex)
        #expect(Provider.forMX(["mxext7.mailbox.org"]) == .mailboxOrg)
        #expect(Provider.forMX(["mx9.posteo.de"]) == .posteo)
        #expect(Provider.forMX(["mx01.kundenserver.de"]) == .ionos)
        #expect(Provider.forMX(["mx00.ionos.co.uk"])?.imapHost == "imap.ionos.co.uk")
        #expect(Provider.forMX(["MX.ZOHO.EU"])?.imapHost == "imappro.zoho.eu")
        #expect(Provider.forMX(["mx2.zoho.com.au"])?.smtpHost == "smtppro.zoho.com.au")
        #expect(Provider.forMX(["mx.zoho.com"])?.id == "zoho")
        // Look-alikes and everything else stay with the guess; Microsoft 365 is OAuth's.
        #expect(Provider.forMX(["mx.notgoogle.com", "zoho.example.org", "contoso.mail.protection.outlook.com"]) == nil)
        #expect(Provider.forMX([]) == nil)
    }

    @Test func guessesCustomDomains() {
        let p = Provider.detect("q@studio.de")
        #expect(p?.imapHost == "imap.studio.de")
        #expect(p?.id == "custom")
    }

    @Test func rejectsNonAddresses() {
        #expect(Provider.detect("nope") == nil)
        #expect(Provider.detect("a@localhost") == nil)
    }
}

@Suite struct IMAPParserTests {
    @Test func parsesFetchWithLiteral() throws {
        let raw = Data("* 3 FETCH (UID 9 FLAGS (\\Seen) BODY[]<0> {5}\r\nhello)\r\n".utf8)
        let nodes = try IMAPParser.parse(raw)
        #expect(nodes[0] == .atom("*"))
        #expect(nodes[2] == .atom("FETCH"))
        let attrs = nodes[3].items
        #expect(attrs[0] == .atom("UID"))
        #expect(attrs[3].items == [.atom("\\Seen")])
        #expect(attrs[4] == .atom("BODY[]<0>"))
        #expect(attrs[5] == .string(Data("hello".utf8)))
    }

    @Test func parsesEnvelope() throws {
        let raw = Data(#"* 1 FETCH (UID 42 FLAGS () INTERNALDATE "04-Dec-2026 09:41:00 +0100" ENVELOPE ("Thu, 4 Dec 2026 09:41:00 +0100" "=?UTF-8?B?0JLQuNC30LjRgiDQsiDRgdGC0YPQtNC40Y4=?=" (("Mara Lindqvist" NIL "mara" "studio-lindqvist.se")) NIL NIL (("You" NIL "you" "gmail.com")) NIL NIL NIL "<abc@x>"))"#.utf8)
        let nodes = try IMAPParser.parse(raw)
        let m = try #require(MessageSummary(accountID: "a", fetch: nodes[3].items))
        #expect(m.uid == 42)
        #expect(m.subject == "Визит в студию")
        #expect(m.from == Address(name: "Mara Lindqvist", email: "mara@studio-lindqvist.se"))
        #expect(m.to.first?.email == "you@gmail.com")
        #expect(m.seen == false)
        #expect(m.messageID == "<abc@x>")
    }

    @Test func bracketsInsideAtoms() throws {
        let nodes = try IMAPParser.parse(Data("* OK [UIDVALIDITY 3857529045] UIDs valid\r\n".utf8))
        #expect(nodes[2] == .atom("[UIDVALIDITY 3857529045]"))
    }

    @Test func literalLengthOnLine() {
        #expect(IMAPClient.literalLength(Data("* 1 FETCH (BODY[] {1234}\r\n".utf8)) == 1234)
        #expect(IMAPClient.literalLength(Data("* OK done\r\n".utf8)) == nil)
        #expect(IMAPClient.literalLength(Data("* 1 FETCH (BODY[] {-5}\r\n".utf8)) == nil)
        #expect(throws: (any Error).self) { try IMAPParser.parse(Data("* 1 FETCH (BODY[] {-5}\r\nabc)".utf8)) }
    }

    @Test func quotesAndRefusesLineBreaks() throws {
        #expect(try IMAPClient.quote(#"pa"ss\w"#) == #""pa\"ss\\w""#)
        #expect(throws: IMAPError.self) { try IMAPClient.quote("a\r\nA2 LOGOUT") }
    }
}

@Suite struct MIMETests {
    @Test func encodedWordsQAndJoin() {
        #expect(EncodedWords.decode("=?ISO-8859-1?Q?Gr=FC=DFe?= =?UTF-8?Q?_aus_Berlin?=") == "Grüße aus Berlin")
        #expect(EncodedWords.decode("Plain subject") == "Plain subject")
    }

    @Test func prefersPlainTextPart() {
        let raw = """
        Content-Type: multipart/alternative; boundary="b1"\r
        \r
        --b1\r
        Content-Type: text/plain; charset=utf-8\r
        Content-Transfer-Encoding: quoted-printable\r
        \r
        Hello =E2=80=94 code 482913\r
        --b1\r
        Content-Type: text/html\r
        \r
        <p>Hello</p>\r
        --b1--\r
        """
        let body = MIME.body(of: Data(raw.utf8))
        #expect(body.text == "Hello — code 482913")
        #expect(body.html?.contains("<p>Hello</p>") == true)
    }

    @Test func listsAttachmentsAndStripsHTML() {
        let raw = """
        Content-Type: multipart/mixed; boundary=XX\r
        \r
        --XX\r
        Content-Type: text/html; charset=utf-8\r
        \r
        <html><head><style>p{}</style></head><body><p>Hi&nbsp;there</p><p>Second</p></body></html>\r
        --XX\r
        Content-Type: application/pdf; name="floor-plan.pdf"\r
        Content-Disposition: attachment; filename="floor-plan.pdf"\r
        Content-Transfer-Encoding: base64\r
        \r
        JVBERi0=\r
        --XX--\r
        """
        let body = MIME.body(of: Data(raw.utf8))
        #expect(body.text.hasPrefix("Hi there"))
        #expect(body.text.contains("Second"))
        #expect(body.attachments == ["floor-plan.pdf"])
    }

    @Test func survivesTruncatedMultipart() {
        let raw = "Content-Type: multipart/mixed; boundary=Z\r\n\r\n--Z\r\nContent-Type: text/plain\r\n\r\nStill readable"
        #expect(MIME.body(of: Data(raw.utf8)).text == "Still readable")
    }

    @Test func base64Koi8() {
        // "Привет" in KOI8-R, base64.
        let raw = "Content-Type: text/plain; charset=koi8-r\r\nContent-Transfer-Encoding: base64\r\n\r\n8NLJ18XU\r\n"
        #expect(MIME.body(of: Data(raw.utf8)).text == "Привет")
    }
}

/// Talks to a real server: INBOX_NETWORK_TESTS=1 swift test
@Suite(.enabled(if: ProcessInfo.processInfo.environment["INBOX_NETWORK_TESTS"] == "1"))
struct LiveIMAPTests {
    @Test func wrongPasswordIsRejectedCleanly() async throws {
        let client = IMAPClient(host: "imap.gmail.com", port: 993)
        try await client.connect()
        await #expect(throws: IMAPError.self) {
            try await client.login(user: "inbox.test.nobody@gmail.com", password: "not-a-real-app-password")
        }
        await client.logout()
    }

    @Test func smtpWrongPasswordOverTLS() async throws {
        let client = SMTPClient(host: "smtp.gmail.com", port: 465, security: .tls)
        try await client.connect()
        await #expect(throws: SMTPError.self) { try await client.login(user: "inbox.test.nobody@gmail.com", password: "not-a-real-app-password") }
        await client.quit()
    }

    @Test func smtpStartTLSOn587() async throws {
        let client = SMTPClient(host: "smtp.mail.me.com", port: 587, security: .starttls)
        try await client.connect()
        await #expect(throws: SMTPError.self) { try await client.login(user: "inbox.test.nobody@icloud.com", password: "not-a-real-app-password") }
        await client.quit()
    }

    @Test func startTLSUpgradesBeforeLogin() async throws {
        let client = IMAPClient(host: "imap.yandex.com", port: 143, security: .starttls)
        try await client.connect()
        await #expect(throws: IMAPError.self) {
            try await client.login(user: "inbox.test.nobody@yandex.ru", password: "not-a-real-app-password")
        }
        await client.logout()
    }
}

@Suite struct AccountTests {
    @Test func oldSavedAccountsStillLoad() throws {
        let json = #"{"email":"me@icloud.com","providerID":"icloud","imapHost":"imap.mail.me.com","imapPort":993,"smtpHost":"smtp.mail.me.com","smtpPort":587}"#
        let a = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        #expect(a.username == "me@icloud.com")
        #expect(a.security == .tls)
    }

    @Test func selfHostedSettingsRoundTrip() throws {
        let a = Account(email: "Q@Studio.de", provider: Provider.detect("q@studio.de")!, username: " q ",
                        imapHost: "mail.studio.de", imapPort: 143, security: .starttls)
        let b = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(a))
        #expect(b == a)
        #expect(b.email == "q@studio.de")
        #expect(b.username == "q")
        #expect(b.imapHost == "mail.studio.de")
    }

    @Test func emptyUsernameMeansAddress() {
        let a = Account(email: "q@studio.de", provider: Provider.detect("q@studio.de")!, username: "")
        #expect(a.username == "q@studio.de")
    }
}

@Suite struct AppPasswordLinkTests {
    @Test func everyKnownProviderLinksOverHTTPS() {
        // Outlook has no app-password page any more (Microsoft's own sign-in only): no link, not a wrong one.
        for p in Provider.known where p.id != "outlook" {
            #expect(p.appPasswordURL?.scheme == "https", "\(p.name)")
        }
        #expect(Provider.outlook.appPasswordURL == nil)
    }

    @Test func ownServersHaveNoLink() {
        #expect(Provider.detect("q@studio.de")?.appPasswordURL == nil)
    }
}

@Suite struct MailHTMLTests {
    @Test func blocksScriptsAndWebByDefault() {
        let doc = MailHTML.document("<img src=\"https://t.example/p.gif\">", allowRemote: false)
        #expect(doc.contains("script-src 'none'"))
        #expect(doc.contains("img-src data: cid:;"))
        #expect(!doc.contains("https:;"))
    }

    @Test func allowsWebImagesWhenAsked() {
        #expect(MailHTML.document("x", allowRemote: true).contains("img-src data: cid: https: http:"))
    }

    /// Plain http and "//" images load over https once allowed; links and blocked mail stay as written.
    @Test func allowedImagesGoOverHTTPS() {
        let html = #"<img src="http://cdn.example/logo.png"><img src='//cdn.example/plane.png'><td style="background:url(//x.example/b.png)"><a href="http://shop.example">"#
        #expect(MailHTML.secured(html) == #"<img src="https://cdn.example/logo.png"><img src='https://cdn.example/plane.png'><td style="background:url(https://x.example/b.png)"><a href="http://shop.example">"#)
        #expect(MailHTML.document(html, allowRemote: false).contains(#"src="http://cdn.example/logo.png""#))
        #expect(MailHTML.hasRemoteContent(#"<img src="//cdn.example/a.png">"#))
    }

    @Test func findsRemoteContent() {
        #expect(MailHTML.hasRemoteContent(#"<img src="https://t.example/p.gif">"#))
        #expect(MailHTML.hasRemoteContent(#"<td style="background:url('http://x/y.png')">"#))
        #expect(!MailHTML.hasRemoteContent(#"<a href="https://example.com">link</a><img src="cid:logo">"#))
    }
}
