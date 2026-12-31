import Foundation
import CoreLocation

/// The pilot boarding stations, under the codes the pilots use, from `boarding.json` (the map's circles are made from the same list).
struct PilotStation {
    let code: String    // "RSZ"
    let place: String   // "Race Rocks South"
    let note: String?   // The months it is in use, "May 1 to Oct 1"
    let coord: CLLocationCoordinate2D
    var notBy: String? = nil    // A way in `ship-ways.json` that its ships never take. The gas carriers that go by NTS don't use Grenville Channel.

    /// How the map draws it: the circle's radius in nautical miles, the zoom it starts at, and whether the Pilot Stations switch leaves it on (MapData/boarding.py).
    var circleNM = 0.5
    var fromZoom = 8.0
    var always = false

    /// Where Direct-To goes: the middle of the circle, as a target that lies still.
    var target: Report { Report(coord: coord, cog: nil, sog: 0, heading: nil, time: Date()) }

    static let all: [PilotStation] = {
        guard let file = Bundle.main.url(forResource: "boarding", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [] }
        return read(data)
    }()

    static func read(_ data: Data) -> [PilotStation] {
        struct Entry: Decodable { let place: String, position: String, season: String?, notBy: String?, helicopter: Bool?, always: Bool? }
        let entries = (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
        return entries.compactMap { code, e in
            Nav.coordinate(printed: e.position).map {
                PilotStation(code: code, place: e.place.replacingOccurrences(of: ", helicopter", with: ""),
                             note: e.season, coord: $0, notBy: e.notBy,
                             circleNM: e.helicopter == true ? 1 : 0.5, fromZoom: e.always == true ? 4 : e.helicopter == true ? 7 : 8, always: e.always == true)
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
        let way = ways.ways(to: station).way(from: here, to: station.coord)
        return StationAhead(station: station, nm: way.nm, next: way.next)
    }

    /// Hours until the ship is there: the way ships usually go where that was measured, else at the speed it's doing now. Nil when it lies still, or is
    /// clearly heading somewhere else: on real tracks the course was more than 100° off the way for 0.5% of the time before the ship came to a station,
    /// and for 99% of it afterwards.
    func hours(for ship: Ship, ways: ShipWays = .shared, speeds: [String: UsualSpeeds] = UsualSpeeds.all) -> Double? {
        guard let r = ship.report, r.sog >= 1 else { return nil }
        if let off = off(r), off > 100 { return nil }
        let hours = UsualSpeeds.hours(to: station, nm: nm, from: r.coord, sog: r.sog, ways: ways, speeds: speeds) ?? nm / r.sog
        return max(0, hours - ship.age / 3600)   // it has kept going since it was last heard
    }

    /// Degrees between the ship's course and the way there.
    private func off(_ r: Report) -> Double? {
        r.cog.map { let d = Nav.norm(Nav.bearing(r.coord, next) - $0); return min(d, 360 - d) }
    }

    /// An outbound ship that has passed Tango Alpha goes on to Race Rocks South (Sam). Only there: a ship past any other station keeps it, with a dash.
    static let after = ["TAZ": "RSZ"]

    /// The station the ship goes on to, once it has passed the picked one: it's on the way between the two, over a mile along, heading away from the first
    /// and for the second. At 8 knots or more, as inbound ships turn around slowly off Victoria to meet their pilot. Against real tracks of about 50 trips
    /// (ship-ways/taz3.py) every outbound ship switched and no inbound one did.
    static func next(after picked: PilotStation, for ship: Ship, stations: [PilotStation] = PilotStation.all, ways: ShipWays = .shared) -> PilotStation? {
        guard let code = after[picked.code], let then = stations.first(where: { $0.code == code }), let r = ship.report, r.sog >= 8,
              let back = to(picked, from: r.coord, ways: ways), let on = to(then, from: r.coord, ways: ways), let whole = to(then, from: picked.coord, ways: ways),
              on.nm < whole.nm - 1, back.nm + on.nm < whole.nm + 3, let away = back.off(r), away > 100, let toward = on.off(r), toward < 80 else { return nil }
        return then
    }
}
