import Foundation

/// Flights written out as text, for booking sites that send no schema.org data (Trip.com,
/// many travel agencies):
///
///     Abflug: Hannover - Istanbul | 22. Januar 2027
///     10:40HAJ Flughafen Hannover-Langenhagen GmbH
///     Pegasus Airlines PC1034 | Economy | Airbus A321
///     15:45SAW Flughafen Istanbul-Sabiha Gökçen
///
/// A leg is a heading with a date, then a departure and an arrival: a clock time and an
/// airport's IATA code. Times are the airports' own (that's how itineraries are written).
extension Reservations {
    public static func flights(inText text: String) -> [Reservation] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.filter { !"\u{202A}\u{202C}\u{200E}\u{200F}".unicodeScalars.contains($0.unicodeScalars.first!) }
                .trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let confirmation = bookingCode(in: text)
        var out: [Reservation] = []
        var day: Date?
        var departure: (time: String, airport: String, name: String)?
        var number: String?

        for line in lines {
            if let d = legDate(line) {
                day = d; departure = nil; number = nil
                continue
            }
            if let stop = stop(line), let day {
                guard let from = departure else { departure = stop; continue }
                guard let start = at(day, from.time, airport: from.airport) else { continue }
                var end = at(day, stop.time, airport: stop.airport)
                // Arrives the next day (a night flight): a clock time before the departure's.
                if let e = end, e < start { end = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: e) }
                let title = (number ?? "Flight") + " \(from.airport) → \(stop.airport)"
                out.append(Reservation(kind: .flight, title: title, start: start, end: end, allDay: false,
                                       location: from.name.isEmpty ? from.airport : from.name, confirmation: confirmation,
                                       zone: airportZones[from.airport].flatMap(TimeZone.init(identifier:))))
                departure = nil; number = nil
                continue
            }
            if departure != nil, number == nil, let n = flightNumber(line) { number = n }
        }
        return out
    }

    /// "Abflug: Hannover - Istanbul | 22. Januar 2027", "Departure · 22 January 2027", "Return flight: Jan 28, 2027".
    static func legDate(_ line: String) -> Date? {
        guard line.range(of: #"^(abflug|rückflug|hinflug|flug|departure|return|outbound|inbound|flight)\b"#,
                         options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        let formats: [(String, String)] = [("d. MMMM yyyy", "de_DE"), ("d. MMM yyyy", "de_DE"), ("d MMMM yyyy", "en_GB"),
                                           ("d MMM yyyy", "en_GB"), ("MMMM d, yyyy", "en_US"), ("MMM d, yyyy", "en_US")]
        let pattern = #"\d{1,2}\.?\s+[A-Za-zÄÖÜäöüé]+\.?\s+\d{4}|[A-Za-z]+\.?\s+\d{1,2},\s+\d{4}"#
        guard let r = line.range(of: pattern, options: .regularExpression) else { return nil }
        let written = String(line[r]).replacingOccurrences(of: "Sept", with: "Sep")
        for (format, locale) in formats {
            let f = DateFormatter()
            f.locale = Locale(identifier: locale)
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = format
            if let d = f.date(from: written) { return d }
        }
        return nil
    }

    /// "10:40HAJ Flughafen Hannover-Langenhagen", "15:45 SAW Istanbul".
    static func stop(_ line: String) -> (time: String, airport: String, name: String)? {
        guard let r = line.range(of: #"^(\d{1,2}:\d{2})\s*([A-Z]{3})\b\s*(.*)$"#, options: .regularExpression) else { return nil }
        let parts = String(line[r])
        let time = String(parts.prefix { $0.isNumber || $0 == ":" })
        let rest = parts.dropFirst(time.count).trimmingCharacters(in: .whitespaces)
        return (time, String(rest.prefix(3)), rest.dropFirst(3).trimmingCharacters(in: .whitespaces))
    }

    /// "Pegasus Airlines PC1034 | Economy" → "PC1034".
    static func flightNumber(_ line: String) -> String? {
        guard let r = line.range(of: #"\b([A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{1,4}\b"#, options: .regularExpression) else { return nil }
        return String(line[r]).replacingOccurrences(of: " ", with: "")
    }

    /// "Buchungscode der Fluggesellschaft: 2NMAW8, 2NMBH6" → "2NMAW8, 2NMBH6".
    static func bookingCode(in text: String) -> String? {
        let pattern = #"(Buchungscode[^:\n]*|Booking (code|reference)|Airline (booking|confirmation)[^:\n]*|PNR|Confirmation (code|number))\s*:\s*([A-Z0-9]{5,8}(\s*,\s*[A-Z0-9]{5,8})*)"#
        guard let r = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[r]).components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
    }

    /// The day (midnight UTC, as parsed) at a clock time in the airport's zone; the Mac's own
    /// zone for an airport not in the table.
    static func at(_ day: Date, _ time: String, airport: String) -> Date? {
        let hm = time.split(separator: ":").compactMap { Int($0) }
        guard hm.count == 2 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var c = utc.dateComponents([.year, .month, .day], from: day)
        c.hour = hm[0]; c.minute = hm[1]
        c.timeZone = airportZones[airport].flatMap(TimeZone.init(identifier:)) ?? .current
        return Calendar(identifier: .gregorian).date(from: c)
    }

    /// Airports people fly from and to, by IATA code → time zone.
    // shortcut: a few hundred busy airports; an unknown one reads its times in the Mac's zone.
    static let airportZones: [String: String] = {
        let groups: [String: String] = [
            "Europe/Berlin": "BER FRA MUC HAM DUS CGN STR HAJ NUE LEJ DRS BRE DTM FMM FDH PAD SCN",
            "Europe/Vienna": "VIE SZG INN GRZ", "Europe/Zurich": "ZRH GVA BSL", "Europe/Paris": "CDG ORY NCE LYS MRS TLS BOD NTE",
            "Europe/Amsterdam": "AMS EIN RTM", "Europe/Brussels": "BRU CRL", "Europe/Luxembourg": "LUX",
            "Europe/London": "LHR LGW STN LTN MAN EDI BHX BRS GLA", "Europe/Dublin": "DUB ORK",
            "Europe/Madrid": "MAD BCN AGP PMI ALC VLC SVQ IBZ BIO", "Atlantic/Canary": "LPA TFS TFN ACE FUE",
            "Europe/Lisbon": "LIS OPO FAO", "Atlantic/Madeira": "FNC", "Europe/Rome": "FCO MXP LIN BGY VCE NAP BLQ CTA PMO FLR PSA",
            "Europe/Athens": "ATH SKG HER RHO CFU JTR JMK", "Europe/Istanbul": "IST SAW ESB AYT ADB DLM BJV",
            "Europe/Copenhagen": "CPH BLL", "Europe/Stockholm": "ARN GOT", "Europe/Oslo": "OSL BGO", "Europe/Helsinki": "HEL",
            "Europe/Warsaw": "WAW KRK GDN WRO", "Europe/Prague": "PRG", "Europe/Budapest": "BUD", "Europe/Bucharest": "OTP",
            "Europe/Sofia": "SOF", "Europe/Belgrade": "BEG", "Europe/Zagreb": "ZAG SPU DBV", "Europe/Ljubljana": "LJU",
            "Europe/Riga": "RIX", "Europe/Vilnius": "VNO", "Europe/Tallinn": "TLL", "Europe/Kiev": "KBP", "Europe/Moscow": "SVO DME VKO LED",
            "Europe/Malta": "MLA", "Asia/Nicosia": "LCA PFO", "Atlantic/Reykjavik": "KEF",
            "Asia/Dubai": "DXB AUH SHJ", "Asia/Qatar": "DOH", "Asia/Riyadh": "RUH JED", "Asia/Bahrain": "BAH", "Asia/Kuwait": "KWI",
            "Asia/Jerusalem": "TLV", "Asia/Amman": "AMM", "Africa/Cairo": "CAI HRG SSH", "Africa/Casablanca": "CMN RAK AGA",
            "Africa/Tunis": "TUN DJE", "Asia/Tbilisi": "TBS", "Asia/Yerevan": "EVN", "Asia/Baku": "GYD",
            "Asia/Kolkata": "DEL BOM BLR MAA HYD CCU GOI", "Asia/Bangkok": "BKK DMK HKT CNX USM", "Asia/Singapore": "SIN",
            "Asia/Kuala_Lumpur": "KUL PEN", "Asia/Jakarta": "CGK", "Asia/Makassar": "DPS", "Asia/Manila": "MNL CEB",
            "Asia/Ho_Chi_Minh": "SGN HAN DAD CXR PQC", "Asia/Hong_Kong": "HKG", "Asia/Macau": "MFM", "Asia/Taipei": "TPE",
            "Asia/Shanghai": "PEK PKX PVG SHA CAN SZX CTU CKG XIY HGH KMG", "Asia/Seoul": "ICN GMP PUS",
            "Asia/Tokyo": "NRT HND KIX ITM NGO CTS FUK OKA", "Australia/Sydney": "SYD", "Australia/Melbourne": "MEL",
            "Australia/Brisbane": "BNE", "Australia/Perth": "PER", "Pacific/Auckland": "AKL",
            "America/New_York": "JFK EWR LGA BOS IAD DCA PHL MIA ATL MCO FLL CLT DTW", "America/Chicago": "ORD MDW DFW IAH MSP",
            "America/Denver": "DEN", "America/Phoenix": "PHX", "America/Los_Angeles": "LAX SFO SEA SAN LAS PDX SJC",
            "America/Toronto": "YYZ YOW YUL", "America/Vancouver": "YVR", "America/Mexico_City": "MEX", "America/Cancun": "CUN",
            "America/Sao_Paulo": "GRU GIG", "America/Argentina/Buenos_Aires": "EZE", "America/Bogota": "BOG", "America/Lima": "LIM",
            "Africa/Johannesburg": "JNB CPT", "Africa/Nairobi": "NBO", "Africa/Lagos": "LOS", "Indian/Maldives": "MLE",
            "Indian/Mauritius": "MRU", "Asia/Colombo": "CMB", "Asia/Kathmandu": "KTM",
        ]
        var map: [String: String] = [:]
        for (zone, codes) in groups { for code in codes.split(separator: " ") { map[String(code)] = zone } }
        return map
    }()
}
