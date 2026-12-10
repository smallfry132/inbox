import SwiftUI
import InboxCore

/// The core's Zones with the app's airport list (Airports.tsv in the app) and "night" in the reader's language.
extension Zones {
    static let airports: [Airport] = Bundle.main.url(forResource: "Airports", withExtension: "tsv")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(Airport.parse) ?? []

    static func short(_ entry: String) -> String { short(entry, airports: airports) }

    /// "TYO 15:00 · NYC 01:00 · night", for the zones that differ from yours.
    static func others(_ date: Date, _ entries: [String]) -> String {
        entries.compactMap { e in zone(e).map { (short(e), $0) } }.filter { $0.1.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) }
            .map { "\($0.0) \(time(date, in: $0.1))" + (night(date, in: $0.1) ? " · " + "night".ui : "") }
            .joined(separator: " · ")
    }
}

/// Under the calendar's title: your city's clock, then the others, by airport code so they fit side by side.
struct ZoneStrip: View {
    let model: CalendarModel
    @State private var picking = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 6) {
                chip(model.here, at: context.date, mine: true)
                ForEach(model.zones, id: \.self) { chip($0, at: context.date, mine: false) }
                Button { picking = true } label: {
                    Image(systemName: model.zones.isEmpty ? "plus" : "globe").font(size: 12).foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Time zones")
                .accessibilityLabel("Time zones")
                .popover(isPresented: $picking, arrowEdge: .bottom) { ZonePicker(model: model) }
                Spacer()
            }
            .padding(.horizontal, 20).frame(height: 36)
        }
    }

    private func chip(_ entry: String, at date: Date, mine: Bool) -> some View {
        let zone = Zones.zone(entry) ?? .current
        return Text("\(Zones.short(entry)) \(Zones.time(date, in: zone))")
            .font(size: 12, weight: .semibold).monospacedDigit()
            .padding(.horizontal, 10).frame(height: 24)
            .foregroundStyle(mine ? Palette.ground : Palette.ink)
            .background(mine ? Palette.ink : Palette.wash, in: Capsule())
            .help(Zones.name(entry))
            .accessibilityLabel("\(Zones.name(entry)) \(Zones.time(date, in: zone))")
    }
}

/// Which clocks to show, in which order, and which city is yours: search a city, its airport
/// code (HAM, SGN), any town Apple Maps knows, or a zone or country.
struct ZonePicker: View {
    let model: CalendarModel
    @State private var query = ""
    @State private var places: [Zones.Place] = []
    /// Searching for your own city (Hamburg rather than Berlin) instead of another one to show.
    @State private var pickingHome = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Zones.name(model.here)) · \(Zones.short(model.here))").font(size: 13, weight: .semibold)
                    Text("this Mac").font(size: 11).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(pickingHome ? "Cancel" : "Change") { pickingHome.toggle(); query = ""; focused = pickingHome }
                    .help("Your city in this time zone, e.g. Hamburg instead of Berlin")
            }
            if !model.zones.isEmpty {
                List {
                    ForEach(model.zones, id: \.self) { entry in
                        HStack {
                            Text(Zones.short(entry) == Zones.name(entry) ? Zones.name(entry) : "\(Zones.name(entry)) · \(Zones.short(entry))")
                            Spacer()
                            if let z = Zones.zone(entry) { Text(Zones.time(Date(), in: z)).foregroundStyle(Palette.muted).monospacedDigit() }
                            Button { model.zones.removeAll { $0 == entry } } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.plain).help("Remove").accessibilityLabel("Remove \(Zones.name(entry))")
                        }
                        .font(size: 13)
                    }
                    .onMove { model.zones.move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(height: min(CGFloat(model.zones.count) * 28 + 12, 160))
                .scrollContentBackground(.hidden)
                Text("Drag to reorder.").font(size: 11).foregroundStyle(Palette.muted)
            }
            TextField(pickingHome ? "Your city" : "Add a city, airport or zone", text: $query)
                .textFieldStyle(.roundedBorder).focused($focused)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) { results }
            }
            .frame(height: query.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 220)
        }
        .padding(14)
        .frame(width: 320)
        .task(id: query) {
            places = []
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 3 else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = await Zones.places(q)
            if !Task.isCancelled { places = found }
        }
    }

    @ViewBuilder private var results: some View {
        let cities = Airport.search(query, in: Zones.airports)
        let more = places.filter { p in !cities.contains { $0.zone == p.zone && $0.city == p.city } }
        let zones = TimeZone.knownTimeZoneIdentifiers.filter { !model.zones.contains($0) && ZoneCountries.matches($0, query) }.prefix(20)
        if !cities.isEmpty { header("Cities") }
        ForEach(cities, id: \.code) { a in
            row(a.city, [a.code, country(a.country), clock(a.zone)]) { pick(Zones.entry(a.zone, name: a.city)) }
        }
        if !more.isEmpty { header("Places") }
        ForEach(more, id: \.self) { p in
            row(p.city, [country(p.country), clock(p.zone)]) { pick(Zones.entry(p.zone, name: p.city)) }
        }
        if !zones.isEmpty { header("Time zones") }
        ForEach(Array(zones), id: \.self) { id in
            row(TimeZone(identifier: id).map(Zones.city) ?? id, [ZoneCountries.country[id].map(country) ?? "", id]) { pick(id) }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title.ui).font(size: 11, weight: .semibold).foregroundStyle(Palette.muted).padding(.top, 6)
    }

    private func row(_ title: String, _ detail: [String], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(size: 13)
                Text(detail.filter { !$0.isEmpty }.joined(separator: " · ")).font(size: 11).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func country(_ code: String) -> String { Locale.current.localizedString(forRegionCode: code) ?? code }
    private func clock(_ zone: String) -> String { TimeZone(identifier: zone).map { Zones.time(Date(), in: $0) } ?? "" }

    /// A city picked: shown beside yours, or, while picking home, yours.
    private func pick(_ entry: String) {
        if pickingHome { model.home = entry; pickingHome = false }
        else if !model.zones.contains(entry) { model.zones.append(entry) }
        query = ""
    }
}
