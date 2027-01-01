import Foundation
import CoreLocation

/// Where an Up or a Down was tapped, for the flight log: the ship the helicopter is on, a place it knows by name, or just the coordinates.
struct LandingPlace {
    var coord: CLLocationCoordinate2D
    /// nil: only the coordinates are sure.
    var name: String?
    var onShip = false
    /// Other names close by, nearest first, to pick from when the first one is wrong.
    var nearby: [String] = []

    /// A name Sam typed for a spot. It is used again for the next Up or Down there.
    struct Named: Codable, Equatable {
        var name: String, lat: Double, lon: Double
        var at: Date?      // when it was typed: of two devices the newest name counts
        static let reach = 150.0   // metres
    }

    /// An airport or helipad from `landing-places.json` (made by MapData/places.py), and how far from its middle still counts as there, in metres.
    /// The log shows its code, CBC7 or CYVR (Sam: "codes are better"), and its name where there is none.
    struct Known: Decodable {
        var code: String?
        var name: String, lat: Double, lon: Double, reach: Double
        var label: String { code ?? name }
    }

    static let known: [Known] = {
        guard let file = Bundle.main.url(forResource: "landing-places", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Known].self, from: data)) ?? []
    }()

    static func find(at here: CLLocationCoordinate2D, ships: [Ship], selected: Int?, named: [Named],
                     known: [Known] = known, now: Date = .now) -> LandingPlace {
        func metres(_ lat: Double, _ lon: Double) -> Double { Nav.distanceNM(here, .init(latitude: lat, longitude: lon)) * 1852 }

        let mine = named.map { (name: $0.name, metres: metres($0.lat, $0.lon)) }.sorted { $0.metres < $1.metres }
        let places = known.map { (name: $0.label, metres: metres($0.lat, $0.lon), reach: $0.reach) }.sorted { $0.metres < $1.metres }
        // Only big ships: nobody lands on a small boat, and marinas are full of them. The selected one counts whatever it says it is.
        let decks = ships.filter { $0.id == selected || !$0.isSmallCraft }.compactMap { s -> (id: Int, name: String, metres: Double, length: Double)? in
            guard let r = s.report else { return nil }
            // Where the ship has got to since its last report: at 12 knots it's 370 m a minute.
            let age = now.timeIntervalSince(r.time)
            let moved = r.sog >= 0.5 && r.cog != nil && age > 0 ? r.sog * min(age, 600) / 3600 : 0
            let p = Nav.destination(r.coord, nm: moved, bearing: r.cog ?? 0)
            return (s.id, s.displayName, metres(p.latitude, p.longitude), (s.length ?? 0) > 0 ? s.length! : 200)
        }.sorted { $0.metres < $1.metres }

        var out = LandingPlace(coord: here)
        // The antenna is near the stern and the deck to land on can be most of the ship's length away from it.
        // The selected ship is where the helicopter was going, so it may be a little further off, and goes before everything but a helipad:
        // nobody lands on a ship that close to one (Sam), and the ship can still be selected on the way home.
        let typed = mine.first.flatMap { $0.metres <= Named.reach ? $0.name : nil }
        if let p = places.first(where: { $0.reach < 500 && $0.metres <= $0.reach }) {
            out.name = typed ?? p.name
        } else if let s = decks.first(where: { $0.id == selected && $0.metres <= $0.length + 100 }) {
            out.name = s.name; out.onShip = true
        } else if let typed {
            out.name = typed
        } else if let p = places.first(where: { $0.metres <= $0.reach }) {
            out.name = p.name
        } else if let s = decks.first(where: { $0.metres <= $0.length + 50 }) {
            out.name = s.name; out.onShip = true
        }
        let others = decks.filter { $0.metres <= 1000 || ($0.id == selected && $0.metres <= 3000) }.prefix(3).map { ($0.name, $0.metres) }
            + mine.filter { $0.metres <= 1000 }.prefix(2).map { ($0.name, $0.metres) }
            + places.filter { $0.metres <= max(1000, $0.reach * 1.5) }.prefix(2).map { ($0.name, $0.metres) }
        for (name, _) in others.sorted(by: { $0.1 < $1.1 }) where name != out.name && !out.nearby.contains(name) { out.nearby.append(name) }
        out.nearby = Array(out.nearby.prefix(4))
        return out
    }
}
