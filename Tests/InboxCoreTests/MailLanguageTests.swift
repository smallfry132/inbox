import Foundation
import Testing
@testable import InboxCore

@Suite struct MailLanguageTests {
    @Test func tellsLanguagesApart() {
        #expect(MailLanguage.detect("Hallo Quang, deine Bestellung wurde heute versandt und kommt morgen bei dir an.") == "de")
        #expect(MailLanguage.detect("Здравствуйте! Ваш заказ отправлен и будет доставлен завтра.") == "ru")
        #expect(MailLanguage.detect("Xin chào, đơn hàng của bạn đã được gửi và sẽ đến vào ngày mai.") == "vi")
        #expect(MailLanguage.detect("Your order has shipped and will arrive tomorrow, thanks for shopping.") == "en")
        #expect(MailLanguage.detect("OK") == nil)
    }

    @Test func foreignMeansNotOneOfTheMacsLanguages() {
        let mine = ["en-US", "vi-US"]
        #expect(MailLanguage.isForeign("de", preferred: mine))
        #expect(!MailLanguage.isForeign("vi", preferred: mine))
        #expect(!MailLanguage.isForeign("en", preferred: mine))
        #expect(!MailLanguage.isForeign("zh-Hans", preferred: ["zh-Hans-CN"]))
        #expect(MailLanguage.paragraphs("A\r\n\r\nB\n\nC") == ["A", "B", "C"])
        #expect(MailLanguage.same("zh", "zh-Hans"))
        #expect(!MailLanguage.same("en", "vi"))
    }
}
