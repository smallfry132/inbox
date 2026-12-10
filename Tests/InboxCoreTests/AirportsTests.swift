import Testing
@testable import InboxCore

@Suite struct AirportsTests {
    let list = Airport.parse("""
    # IATA\tcity\tcountry\ttime zone
    HAM\tHamburg\tDE\tEurope/Berlin
    XFW\tHamburg\tDE\tEurope/Berlin
    SGN\tHo Chi Minh City\tVN\tAsia/Ho_Chi_Minh
    BER\tBerlin\tDE\tEurope/Berlin
    BKK\tBangkok\tTH\tAsia/Bangkok
    MUC\tMünchen\tDE\tEurope/Berlin
    broken line
    """)

    @Test func parsesTheList() {
        #expect(list.count == 6)
        #expect(list.first == Airport(code: "HAM", city: "Hamburg", country: "DE", zone: "Europe/Berlin"))
    }

    @Test func findsByCodeAndCity() {
        #expect(Airport.search("sgn", in: list).first?.city == "Ho Chi Minh City")
        #expect(Airport.search("ham", in: list).first?.code == "HAM")
        #expect(Airport.search("ho chi", in: list).map(\.code) == ["SGN"])
        #expect(Airport.search("munchen", in: list).map(\.code) == ["MUC"])
    }

    @Test func oneRowPerCity() {
        #expect(Airport.search("Hamburg", in: list).count == 1)
    }

    @Test func shortCodesForClocksSideBySide() {
        #expect(Airport.code(city: "Hamburg", zone: "Europe/Berlin", in: list) == "HAM")
        #expect(Airport.code(city: "Bangkok", zone: "Asia/Bangkok", in: list) == "BKK")
        #expect(Airport.code(city: "London", zone: "Europe/London", in: list) == "LON")
        #expect(Airport.code(city: "Ho Chi Minh", zone: "Asia/Ho_Chi_Minh", in: list) == "SGN")
        #expect(Airport.code(city: "Hamburg", zone: "America/New_York", in: list) == nil)
        #expect(Airport.code(city: "Nowhere", zone: "Europe/Berlin", in: list) == nil)
    }

    @Test func tooShortFindsNothing() {
        #expect(Airport.search("h", in: list).isEmpty)
    }
}
