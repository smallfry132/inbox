import Foundation
import Testing
@testable import InboxCore

@Suite struct BreachesTests {
    @Test func readsBreachesNewestFirst() throws {
        let json = #"""
        {"BreachMetrics":{},"ExposedBreaches":{"breaches_details":[
          {"breach":"Adobe","domain":"adobe.com","xposed_date":"2013","xposed_records":152445165,"xposed_data":"Email addresses;Password hints;Passwords;Usernames","details":"In 2013…"},
          {"breach":"Neogen","domain":"neogen.com","xposed_date":"2026","xposed_records":445899,"xposed_data":"Email addresses;Names;Phone numbers","details":"In 2026…"}]}}
        """#
        let found = try Breaches.parse(Data(json.utf8))
        #expect(found.map(\.name) == ["Neogen", "Adobe"])
        #expect(found[1].passwords && !found[0].passwords)
        #expect(found[0].exposed == ["Email addresses", "Names", "Phone numbers"])
        #expect(found[1].records == 152_445_165)
    }

    @Test func noBreachesIsEmptyNotAnError() throws {
        let json = #"{"BreachMetrics":null,"BreachesSummary":{"site":""},"ExposedBreaches":null,"ExposedPastes":null}"#
        #expect(try Breaches.parse(Data(json.utf8)).isEmpty)
        #expect(throws: (any Error).self) { try Breaches.parse(Data("<html>".utf8)) }
    }

    @Test func onlyTheAddressIsSent() {
        let url = Breaches.url(for: " Me+Shop@Example.com ")!
        #expect(url.host() == "api.xposedornot.com")
        #expect(url.query()?.contains("me+shop@example.com") == true || url.query()?.contains("me%2Bshop@example.com") == true)
    }
}
