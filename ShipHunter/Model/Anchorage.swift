import Foundation
import CoreLocation

/// The official ship anchorages, under the short codes the pilots use, from `anchorages.json` (the map's marks are made from the same list).
struct Anchorage {
    let area: String   // "English Bay"
    let code: String   // "E04"
    let coord: CLLocationCoordinate2D

    var name: String { "\(area) \(code)" }

    /// How far a ship can be from its anchorage, at most. English Bay's are about 900 m apart.
    static let reach = 500.0   // metres

    /// The anchorage a ship lies in, or nil when it isn't at anchor, isn't near one, or could be in either of two.
    static func of(_ ship: Ship) -> Anchorage? {
        guard ship.statusText == "At Anchor", let r = ship.report else { return nil }
        // The position is the antenna's, near the stern. The anchor lies ahead of the bow, as the ship always points at it.
        let ahead = r.heading == nil ? 0 : (ship.length ?? 0) * 0.8 + 120
        let anchor = Nav.destination(r.coord, nm: ahead / 1852, bearing: r.heading ?? 0)
        let near = all.map { (place: $0, metres: Nav.distanceNM(anchor, $0.coord) * 1852) }.sorted { $0.metres < $1.metres }
        guard let first = near.first, first.metres <= reach, near.count < 2 || near[1].metres >= first.metres * 1.5 else { return nil }
        return first.place
    }

    static let all: [Anchorage] = {
        guard let file = Bundle.main.url(forResource: "anchorages", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [] }
        return read(data)
    }()

    /// The file has them by area, each position as its source prints it: north, then west, in degrees and minutes, or degrees, minutes and seconds.
    static func read(_ data: Data) -> [Anchorage] {
        let areas = (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
        return areas.flatMap { area, places in
            places.compactMap { code, position in
                let n = position.split(separator: " ").compactMap { Double($0) }
                guard n.count == 4 || n.count == 6 else { return nil }
                func degrees(_ part: ArraySlice<Double>) -> Double { part.reversed().reduce(0) { $0 / 60 + $1 } }
                return Anchorage(area: area, code: code,
                                 coord: CLLocationCoordinate2D(latitude: degrees(n.prefix(n.count / 2)), longitude: -degrees(n.suffix(n.count / 2))))
            }
        }
    }
}
