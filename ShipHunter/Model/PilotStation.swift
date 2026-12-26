import Foundation
import CoreLocation

/// The pilot boarding stations, under the codes the pilots use, from `boarding.json` (the map's circles are made from the same list).
struct PilotStation {
    let code: String    // "RSZ"
    let place: String   // "Race Rocks South"
    let note: String?   // "Approx.", or the months it is in use
    let coord: CLLocationCoordinate2D

    static let all: [PilotStation] = {
        guard let file = Bundle.main.url(forResource: "boarding", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [] }
        return read(data)
    }()

    static func read(_ data: Data) -> [PilotStation] {
        struct Entry: Decodable { let place: String, position: String, approximate: Bool?, season: String? }
        let entries = (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
        return entries.compactMap { code, e in
            Nav.coordinate(printed: e.position).map {
                PilotStation(code: code, place: e.place.replacingOccurrences(of: ", helicopter", with: ""),
                             note: e.approximate == true ? "Approx." : e.season, coord: $0)
            }
        }
    }
}

/// A pilot station as one ship sees it: how far it still has to go, and where that way leads first.
struct StationAhead {
    let station: PilotStation
    let nm: Double
    let next: CLLocationCoordinate2D

    /// How far off a station can be and still be in the ship's area. Only where there is none that near, as for ships in Kitimat, one up to twice as far is.
    static let area = 100.0   // nm

    /// The stations in a ship's area, nearest first.
    static func around(_ ship: Ship, stations: [PilotStation] = PilotStation.all, ways: ShipWays = .shared) -> [StationAhead] {
        guard let here = ship.report?.coord else { return [] }
        let found = stations.compactMap { to($0, from: here, ways: ways) }.sorted { $0.nm < $1.nm }
        let near = found.filter { $0.nm <= area }
        return near.isEmpty ? found.filter { $0.nm <= 2 * area } : near
    }

    /// The way from a position to one station, or nil when it's too far to matter.
    static func to(_ station: PilotStation, from here: CLLocationCoordinate2D, ways: ShipWays = .shared) -> StationAhead? {
        guard Nav.distanceNM(here, station.coord) <= 2 * area else { return nil }   // the way is never shorter than the straight line
        let way = ways.way(from: here, to: station.coord)
        return StationAhead(station: station, nm: way.nm, next: way.next)
    }

    /// Hours until the ship is there at the speed it's doing now. Nil when it lies still, or is clearly heading somewhere else: on real tracks
    /// the course was more than 100° off the way for 0.5% of the time before the ship came to a station, and for 99% of it afterwards.
    func hours(for ship: Ship) -> Double? {
        guard let r = ship.report, r.sog >= 1 else { return nil }
        if let cog = r.cog {
            let off = Nav.norm(Nav.bearing(r.coord, next) - cog)
            if min(off, 360 - off) > 100 { return nil }
        }
        return max(0, nm / r.sog - ship.age / 3600)   // it has kept going since it was last heard
    }
}
