import Foundation
import Testing
@testable import InboxCore

@Suite struct ReservationsTests {
    @Test func readsAFlight() throws {
        let html = """
            <html><head><script type="application/ld+json">
            {"@context": "http://schema.org", "@type": "FlightReservation", "reservationNumber": "XK9P2L",
             "underName": {"@type": "Person", "name": "Alex Muster"},
             "reservationFor": {"@type": "Flight", "flightNumber": "1234", "airline": {"@type": "Airline", "name": "Lufthansa", "iataCode": "LH"},
               "departureAirport": {"@type": "Airport", "name": "Berlin Brandenburg", "iataCode": "BER"}, "departureTime": "2026-12-18T10:45:00+01:00",
               "arrivalAirport": {"@type": "Airport", "name": "Lisbon", "iataCode": "LIS"}, "arrivalTime": "2026-12-18T13:20:00+00:00"}}
            </script></head><body>Your flight is booked.</body></html>
            """
        let r = try #require(Reservations.find(inHTML: html).first)
        #expect(r.kind == .flight)
        #expect(r.title == "LH 1234 BER → LIS")
        #expect(r.confirmation == "XK9P2L")
        #expect(r.start == ISO8601DateFormatter().date(from: "2026-12-18T09:45:00Z"))
        #expect(r.end == ISO8601DateFormatter().date(from: "2026-12-18T13:20:00Z"))
        #expect(r.zone?.secondsFromGMT() == 3600)
        #expect(r.location == "Berlin Brandenburg")
    }

    @Test func readsAHotelStayAndSeveralInAGraph() throws {
        let html = """
            <script type='application/ld+json'>
            {"@context": "https://schema.org", "@graph": [
              {"@type": "LodgingReservation", "reservationNumber": "4829103776",
               "reservationFor": {"@type": "LodgingBusiness", "name": "Hotel Alfama Lisboa",
                 "address": {"@type": "PostalAddress", "streetAddress": "Rua de São Miguel 12", "postalCode": "1100-544", "addressLocality": "Lisboa", "addressCountry": "PT"}},
               "checkinDate": "2026-12-18", "checkoutDate": "2026-12-27"},
              {"@type": "FoodEstablishmentReservation", "startTime": "2026-12-19T20:00:00+00:00",
               "reservationFor": {"@type": "FoodEstablishment", "name": "Taberna da Rua", "address": "Rua das Flores 5, Lisboa"}},
              {"@type": "Organization", "name": "Booking.example"}
            ]}
            </script>
            """
        let found = Reservations.find(inHTML: html)
        #expect(found.map(\.kind) == [.hotel, .restaurant])
        let hotel = found[0]
        #expect(hotel.title == "Hotel Alfama Lisboa" && hotel.allDay)
        #expect(hotel.location == "Hotel Alfama Lisboa, Rua de São Miguel 12, 1100-544, Lisboa, PT")
        #expect(hotel.end != nil && hotel.end! > hotel.start)
        #expect(found[1].location == "Taberna da Rua, Rua das Flores 5, Lisboa")
    }

    @Test func aStayKeepsItsPlaceAddressAndPhoneApartForCalendar() {
        let html = """
            <script type="application/ld+json">
            {"@type": "LodgingReservation", "reservationNumber": "HMTEST1234", "checkinDate": "2027-01-22", "checkoutDate": "2027-01-28",
             "reservationFor": {"@type": "LodgingBusiness", "name": "Garden Loft with Terrace", "telephone": "+351 210 000 000",
               "address": {"@type": "PostalAddress", "addressLocality": "Alfama", "addressRegion": "Lisboa", "addressCountry": "PT"}}}
            </script>
            """
        let stay = Reservations.find(inHTML: html)[0]
        #expect(stay.placeName == "Garden Loft with Terrace")
        #expect(stay.address == "Alfama, Lisboa, PT")
        #expect(stay.phone == "+351 210 000 000")
        #expect(stay.confirmation == "HMTEST1234")
    }

    @Test func trainsEventsAndNothingWithoutData() {
        let html = """
            <script type="application/ld+json">[{"@type": "TrainReservation", "reservationFor": {"@type": "TrainTrip", "trainNumber": "ICE 707",
              "departureStation": {"name": "Berlin Hbf"}, "arrivalStation": {"name": "München Hbf"}, "departureTime": "2026-12-20T08:29:00+01:00"}},
             {"@type": "EventReservation", "reservationFor": {"@type": "Event", "name": "Concert", "startDate": "2026-12-21T19:30:00Z",
              "location": {"@type": "Place", "name": "Philharmonie"}}}]</script>
            """
        #expect(Reservations.find(inHTML: html).map(\.title) == ["ICE 707 Berlin Hbf → München Hbf", "Concert"])
        #expect(Reservations.find(inHTML: "<p>Your flight LH 1234 on 18 Dec</p>").isEmpty)
        #expect(Reservations.find(inHTML: "<script type=\"application/ld+json\">{broken</script>").isEmpty)
    }
}
