import Testing
@testable import InboxCore

struct HideMyEmailTests {
    @Test func theRealSenderFromTheRelayAddress() {
        #expect(HideMyEmail.sender(of: "support_at_buymeacoffee_example_ab12cd@icloud.com") == "support@buymeacoffee.example")
        #expect(HideMyEmail.sender(of: "no-reply_at_mail_shop_co_uk_x9y8@privaterelay.appleid.com") == "no-reply@mail.shop.co.uk")
        #expect(HideMyEmail.sender(of: "Info_At_Example_Com_ZZ11@iCloud.com") == "info@example.com")
    }

    @Test func otherAddressesAreNotRelays() {
        #expect(HideMyEmail.sender(of: "alex.rivera@icloud.example") == nil)
        #expect(HideMyEmail.sender(of: "someone@icloud.com") == nil)
        #expect(HideMyEmail.sender(of: "a_at_b_c@gmail.com") == nil)
        #expect(HideMyEmail.sender(of: "_at_example_com_x@icloud.com") == nil)
        #expect(HideMyEmail.sender(of: "user_at_example_x@icloud.com") == nil)  // no domain left once the code is off
    }
}
