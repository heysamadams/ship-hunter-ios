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
        // Steadied (Sam): one report alone moved the time by minutes each time the ship slowed down in a turn and sped up again.
        let heard = ship.recent.filter { $0.time < r.time && r.time.timeIntervalSince($0.time) <= Self.paceOver }.map { old in
            (ago: r.time.timeIntervalSince(old.time), sog: old.sog, left: Self.to(station, from: old.coord, ways: ways)?.left(old, ways: ways, speeds: speeds))
        }
        let now = left(r, ways: ways, speeds: speeds), before = heard.filter { $0.ago <= Self.steadyOver && max($0.sog, r.sog) <= 1.25 * min($0.sog, r.sog) }
        // One report alone that seems to head elsewhere, as where two ways meet, doesn't take the time away. Two do.
        guard let newest = now ?? before.last?.left else { return nil }
        let hours: Double
        if newest.measured {
            // Where the usual time is known, the miles left say most of it: the average of the last five minutes. How much slower or faster than usual
            // the ship goes is the average of the last fifteen, as it starts a turn a little sooner or later than others. On 71 real trips the time
            // jumped by two minutes or more a third as often as with both over five, and was as close to the real arrival.
            let all = (heard.compactMap { h in h.left.map { (h.ago, $0) } } + (now.map { [(0, $0)] } ?? [])).filter { $0.1.measured }
            let close = all.filter { $0.0 <= Self.steadyOver }
            func mean(_ x: [Double]) -> Double { x.reduce(0, +) / Double(max(1, x.count)) }
            hours = mean(close.map { $0.1.time.usual - $0.0 / 3600 }) * mean(all.map(\.1.time.pace)) + mean(close.map(\.1.time.later))
        } else {
            // Elsewhere it's the average of what the reports of the last five minutes say, each less the time since. Averaged as speeds are, so a slow
            // one counts for little. Those from when it did over a quarter more or less are left out, so a real change of speed shows at once. On the
            // tracks of 170 real ships the time turned back and forth less than half as often, and was as close to the real arrival.
            let all = (before.compactMap { b in b.left.map { $0.time.hours - b.ago / 3600 } } + (now.map { [$0.time.hours] } ?? [])).map { max($0, 0.01) }
            hours = Double(all.count) / all.reduce(0) { $0 + 1 / $1 }
        }
        return max(0, hours - ship.age / 3600)   // it has kept going since it was last heard
    }

    static let steadyOver: TimeInterval = 300      // ten was calmer still, but slower to follow (Sam: "maybe 5?")
    static let paceOver: TimeInterval = 900

    /// What one report says by itself.
    private func left(_ r: Report, ways: ShipWays, speeds: [String: UsualSpeeds]) -> (time: UsualSpeeds.Left, measured: Bool)? {
        guard r.sog >= 1 else { return nil }
        if let off = off(r), off > 100 { return nil }
        if let usual = UsualSpeeds.left(to: station, nm: nm, from: r.coord, sog: r.sog, ways: ways, speeds: speeds) { return (usual, true) }
        return (UsualSpeeds.Left(usual: nm / r.sog, pace: 1), false)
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
