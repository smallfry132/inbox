import Foundation
import Testing
@testable import InboxCore

@Suite struct ZoneCountriesTests {
    @Test func countriesFindTheirZones() {
        #expect(ZoneCountries.matches("Asia/Ho_Chi_Minh", "Vietnam", locale: Locale(identifier: "en")))
        #expect(ZoneCountries.matches("Asia/Shanghai", "china", locale: Locale(identifier: "en")))
        #expect(ZoneCountries.matches("Asia/Shanghai", "China", locale: Locale(identifier: "de")))
        #expect(ZoneCountries.matches("Asia/Ho_Chi_Minh", "Việt Nam", locale: Locale(identifier: "vi")))
    }

    @Test func citiesAndIdentifiersStillWork() {
        #expect(ZoneCountries.matches("America/New_York", "new york"))
        #expect(ZoneCountries.matches("Europe/Berlin", "berl"))
        #expect(!ZoneCountries.matches("Europe/Berlin", "Vietnam", locale: Locale(identifier: "en")))
        #expect(!ZoneCountries.matches("Europe/Berlin", " "))
    }
}
