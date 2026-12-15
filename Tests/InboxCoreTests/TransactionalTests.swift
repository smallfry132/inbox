import Testing
@testable import InboxCore

struct TransactionalTests {
    @Test(arguments: [
        "Deine Kino-Buchung: Dune: Part Three (WK9H6CB)",
        "Bestellung bestätigt: Cards Against Humanity",
        "🚚 Update zur Bestellung: Cards Against Humanity",
        "Your order has shipped",
        "Your receipt from Apple",
        "Reservierung bestätigt – Hotel Lindqvist",
        "[GitHub] Your sign-in code",
        "Ваш заказ №1234 оформлен",
        "Xác nhận đơn hàng #5521",
        "您的订单已发货",
    ])
    func aboutSomethingYouDid(_ subject: String) {
        #expect(Transactional.check(subject: subject))
    }

    @Test(arguments: [
        "Five small habits for a calmer inbox",
        "FLASH SALE - Save on domains as low as $1.49",
        "Woolsocks Weekly: See Your Cashback Highlights!",
        "Border control: a short history",                 // "order" inside a word
        "NotchNook Pro 3.0 · a note on the update",
    ])
    func newsletters(_ subject: String) {
        #expect(!Transactional.check(subject: subject))
    }

    /// Erring this way is meant: a newsletter that mentions a delivery loses its Unsubscribe button
    /// (its own link still works); a booking never shows one.
    @Test func aNewsletterAboutDeliveryCountsAsTransactional() {
        #expect(Transactional.check(subject: "Neu bei Kleinanzeigen: Lieferung am selben Tag"))
    }

    @Test func aBookingFoundCounts() {
        #expect(Transactional.check(subject: "Thanks!", found: true))
    }
}
