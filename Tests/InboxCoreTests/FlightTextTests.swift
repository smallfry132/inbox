import Foundation
import Testing
@testable import InboxCore

@Suite struct FlightTextTests {
    /// Trip.com's text, as it arrives (with its invisible direction marks around "|").
    let trip = """
    Buchungscode der Fluggesellschaft: 2NMAW8, 2NMBH6

    Abflug: Hannover - Istanbul \u{202A}|\u{202C} 22. Januar 2027

    * Alle Abflug-/Ankunftszeiten sind in Ortszeit angegeben.

    10:40HAJ Flughafen Hannover-Langenhagen GmbH

    Pegasus Airlines PC1034 \u{202A}|\u{202C} Economy \u{202A}|\u{202C} Airbus A321

    15:45SAW Flughafen Istanbul-Sabiha Gökçen

    Rückflug: Istanbul - Hannover \u{202A}|\u{202C} 28. Januar 2027

    20:35SAW Flughafen Istanbul-Sabiha Gökçen

    Pegasus Airlines PC1035 \u{202A}|\u{202C} Economy \u{202A}|\u{202C} Boeing 737-800

    21:50HAJ Flughafen Hannover-Langenhagen GmbH

    Da die Check-in-Fristen variieren, empfehlen wir dir, 3 Stunden vor Abflug am Flughafen zu sein.
    """

    func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func readsBothLegsInTheAirportsOwnTime() throws {
        let legs = Reservations.flights(inText: trip)
        #expect(legs.count == 2)
        let out = try #require(legs.first)
        #expect(out.title == "PC1034 HAJ → SAW")
        // 10:40 in Hannover (UTC+1 in January) and 15:45 in Istanbul (UTC+3).
        #expect(out.start == utc("2027-01-22T09:40:00Z"))
        #expect(out.end == utc("2027-01-22T12:45:00Z"))
        #expect(out.location == "Flughafen Hannover-Langenhagen GmbH")
        #expect(out.confirmation == "2NMAW8, 2NMBH6")
        let back = legs[1]
        #expect(back.title == "PC1035 SAW → HAJ")
        #expect(back.start == utc("2027-01-28T17:35:00Z"))
        #expect(back.end == utc("2027-01-28T20:50:00Z"))
    }

    @Test func englishAndNightFlights() throws {
        let text = """
        Departure: Berlin - Bangkok | 3 March 2027
        22:15BER Berlin Brandenburg
        Thai Airways TG 921 | Economy
        14:30BKK Suvarnabhumi
        """
        let leg = try #require(Reservations.flights(inText: text).first)
        #expect(leg.title == "TG921 BER → BKK")
        #expect(leg.start == utc("2027-03-03T21:15:00Z"))
        #expect(leg.end == utc("2027-03-04T07:30:00Z"))   // the next day, Bangkok time
    }

    @Test func ordinaryMailHasNoFlights() {
        #expect(Reservations.flights(inText: "Abflug ist um 10:40 Uhr, wir sehen uns am Gate. 15:45 SAW").isEmpty)
        #expect(Reservations.flights(inText: "Our opening hours: 10:00 MON to 18:00 FRI").isEmpty)
    }
}
