import Foundation
import Testing
@testable import InboxCore

@Suite struct RecipientsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func mail(from: Address = Address(name: "", email: "me@x.com"), to: [Address] = [], daysAgo: Double) -> MessageSummary {
        MessageSummary(accountID: "a", uid: 1, from: from, to: to, subject: "", date: now.addingTimeInterval(-daysAgo * 86_400),
                       seen: true, flagged: false, messageID: "")
    }

    @Test func peopleYouWriteToComeFirst() {
        let mara = Address(name: "Mara Lindqvist", email: "mara@studio.se")
        let shop = Address(name: "Shop", email: "news@shop.example")
        let people = Recipients.ranked(
            sent: [mail(to: [mara], daysAgo: 30)],
            received: [mail(from: shop, daysAgo: 1), mail(from: shop, daysAgo: 2),
                       mail(from: Address(name: "eBay", email: "noreply@ebay.com"), daysAgo: 0),
                       mail(from: Address(name: "Me", email: "me@x.com"), daysAgo: 0)],
            own: ["me@x.com"], now: now)
        #expect(people.map(\.email) == ["mara@studio.se", "news@shop.example"])   // no no-reply, not me
        #expect(Recipients.matches("lind", in: people).map(\.email) == ["mara@studio.se"])
        #expect(Recipients.matches("ma", in: people, excluding: ["mara@studio.se"]).isEmpty)
        #expect(Recipients.matches("news", in: people).count == 1)
    }

    @Test func completesTheWordBeingTyped() {
        #expect(Recipients.typing("Jo <jo@y.de>, ma").word == "ma")
        #expect(Recipients.typing("\"Doe, John\" <j@x.com>").word == "\"Doe, John\" <j@x.com>")
        #expect(Recipients.complete("Jo <jo@y.de>, ma", with: "Mara <mara@studio.se>") == "Jo <jo@y.de>, Mara <mara@studio.se>, ")
        #expect(Recipients.complete("ma", with: "Mara <mara@studio.se>") == "Mara <mara@studio.se>, ")
    }

    @Test func knowsAddressesNobodyReads() {
        for a in ["noreply@ebay.com", "no-reply@accounts.google.com", "do_not_reply@bank.de", "DoNotReply@x.com",
                  "mailer-daemon@googlemail.com", "bounces+123@mail.example", "no-reply_at_woolsocks_eu_sb4@privaterelay.appleid.com"] {
            #expect(Recipients.isNoReply(a), "\(a)")
        }
        for a in ["mara@studio.se", "reply@x.com", "info@noreply-shop.example", "nora.eply@x.com"] {
            #expect(!Recipients.isNoReply(a), "\(a)")
        }
    }
}
