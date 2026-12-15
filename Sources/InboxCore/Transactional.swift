import Foundation

/// A mail about something you did (a booking, an order, a payment, a sign-in), as opposed to a
/// newsletter or an ad. Many senders put an unsubscribe header on these too, through the same
/// mailing service; offering Unsubscribe there would suggest it's a list you could leave.
public enum Transactional {
    /// Words in a subject that mark a mail about your own booking, order, payment or account,
    /// in the languages Inbox speaks. Matched as whole words or word starts, case-insensitive.
    static let words = [
        // English
        "booking", "reservation", "your order", "order confirm", "order #", "order no", "receipt", "invoice",
        "ticket", "e-ticket", "boarding pass", "itinerary", "shipped", "shipping confirm", "delivery", "dispatched",
        "payment", "refund", "password", "sign-in", "sign in", "verification", "verify", "security code",
        "confirmation", "confirm your", "appointment",
        // German
        "buchung", "reservierung", "bestellung", "auftrag", "rechnung", "quittung", "beleg", "zahlung", "erstattung",
        "versand", "sendung", "lieferung", "zustellung", "passwort", "anmeldung", "anmelde", "bestätigung",
        "bestätige", "termin", "eintrittskarte",
        // Russian
        "бронирован", "заказ", "чек", "счёт", "счет", "билет", "оплат", "доставк", "пароль", "подтвержд",
        // Vietnamese
        "đặt chỗ", "đặt phòng", "đơn hàng", "hóa đơn", "vé", "thanh toán", "giao hàng", "mật khẩu", "xác nhận",
        // Chinese
        "预订", "订单", "收据", "发票", "机票", "门票", "付款", "支付", "发货", "配送", "密码", "验证", "确认",
    ]

    /// True for a mail about something you did. `found`: Inbox already found a booking, a code or an
    /// invitation in it, which says so by itself.
    public static func check(subject: String, found: Bool = false) -> Bool {
        if found { return true }
        let s = " " + subject.lowercased()
        for word in words {
            var from = s.startIndex
            while let r = s.range(of: word, range: from..<s.endIndex) {
                // A word start: not inside another word ("order" in "border"). CJK has no spaces.
                let before = s[s.index(before: r.lowerBound)]
                if !before.isLetter || word.unicodeScalars.first.map({ $0.value >= 0x3000 }) == true { return true }
                from = r.upperBound
            }
        }
        return false
    }
}
