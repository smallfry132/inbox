import Foundation
import Testing
@testable import InboxCore

@Suite struct ZonesTests {
    let airports = Airport.parse("HAM\tHamburg\tDE\tEurope/Berlin\nXFW\tHamburg\tDE\tEurope/Berlin\nBER\tBerlin\tDE\tEurope/Berlin")
    let berlin = TimeZone(identifier: "Europe/Berlin")!

    @Test func entriesKeepThePickedCity() {
        let e = Zones.entry("Europe/Berlin", name: "Hamburg, DE")
        #expect(e == "Europe/Berlin#Hamburg  DE")
        #expect(Zones.name("Europe/Berlin#Hamburg") == "Hamburg")
        #expect(Zones.name("Europe/Berlin") == "Berlin")
        #expect(Zones.zone("Europe/Berlin#Hamburg") == berlin)
        #expect(Zones.short("Europe/Berlin#Hamburg", airports: airports) == "HAM")
        #expect(Zones.short("Europe/Berlin", airports: airports) == "BER")
    }

    @Test func homeCountsWhileYouAreInItsZone() {
        #expect(Zones.here(home: "Europe/Berlin#Hamburg", now: berlin) == "Europe/Berlin#Hamburg")
        #expect(Zones.here(home: nil, now: berlin) == "Europe/Berlin")
        // Travelling: Tokyo is Tokyo, whatever home is.
        #expect(Zones.here(home: "Europe/Berlin#Hamburg", now: TimeZone(identifier: "Asia/Tokyo")!) == "Asia/Tokyo")
    }
}
