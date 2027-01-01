import Foundation
import CoreLocation

/// The ways ships go through these waters, from `ship-ways.json`, to tell how far a ship still has to go.
/// A straight line runs over the islands: from Roberts Bank to Brotchie Ledge it is 35 nm, and 48 for a ship.
final class ShipWays {   // for the main thread only: it keeps what it has worked out
    static let shared: ShipWays = {
        guard let file = Bundle.main.url(forResource: "ship-ways", withExtension: "json"), let data = try? Data(contentsOf: file) else { return ShipWays([:]) }
        return ShipWays(read(data))
    }()

    /// The file has a list of [latitude, longitude] for each way. Ways meet where they have exactly the same point.
    static func read(_ data: Data) -> [String: [[Double]]] {
        (try? JSONDecoder().decode([String: [[Double]]].self, from: data)) ?? [:]
    }

    private let all: [String: [[Double]]]
    private var fewer: [String: ShipWays] = [:]             // what `without` made
    private var points: [CLLocationCoordinate2D] = []       // a point at least every half mile along every way
    private var links: [[(to: Int, nm: Double)]] = []       // the points next to each one
    private var worked: [String: [Double]] = [:]            // what `rest` found for each place
    private var recent: [(here: CLLocationCoordinate2D, near: [(point: Int, nm: Double)])] = []    // what `near` found for the last few places

    init(_ ways: [String: [[Double]]]) {
        all = ways
        var known: [[Double]: Int] = [:]
        func add(_ c: CLLocationCoordinate2D) -> Int {
            points.append(c); links.append([])
            return points.count - 1
        }
        func corner(_ p: [Double]) -> Int {
            if let i = known[p] { return i }
            let i = add(CLLocationCoordinate2D(latitude: p[0], longitude: p[1]))
            known[p] = i
            return i
        }
        for way in ways.values {
            for (a, b) in zip(way, way.dropFirst()) where a.count == 2 && b.count == 2 {
                var before = corner(a)
                let end = corner(b), from = points[before], to = points[end]
                let steps = max(1, Int((Nav.distanceNM(from, to) / 0.5).rounded(.up)))
                for i in 1...steps {
                    let part = Double(i) / Double(steps)
                    let next = i == steps ? end : add(CLLocationCoordinate2D(latitude: from.latitude + (to.latitude - from.latitude) * part,
                                                                             longitude: from.longitude + (to.longitude - from.longitude) * part))
                    let nm = Nav.distanceNM(points[before], points[next])
                    links[before].append((next, nm)); links[next].append((before, nm))
                    before = next
                }
            }
        }
    }

    /// The same ways but one, for ships that never take it.
    func without(_ name: String) -> ShipWays {
        if let known = fewer[name] { return known }
        let rest = ShipWays(all.filter { $0.key != name })
        fewer[name] = rest
        return rest
    }

    func ways(to station: PilotStation) -> ShipWays { station.notBy.map(without) ?? self }

    /// How far it is from one position to another for a ship, and the point it heads for first.
    /// The ship goes straight to whichever point of the ways makes the whole trip shortest. It can only pick from the ones around it, so it doesn't cut
    /// across an island to a way on the other side. Against the tracks of 34 real ships this came out within a few percent on average.
    func way(from here: CLLocationCoordinate2D, to place: CLLocationCoordinate2D) -> (nm: Double, next: CLLocationCoordinate2D) {
        let straight = Nav.distanceNM(here, place)
        guard straight > 3 else { return (straight, place) }
        let rest = self.rest(to: place)
        guard let best = around(here).min(by: { $0.nm + rest[$0.point] < $1.nm + rest[$1.point] }) else { return (straight, place) }
        return (max(straight, best.nm + rest[best.point]), points[best.point])
    }

    private func around(_ here: CLLocationCoordinate2D) -> [(point: Int, nm: Double)] {
        if let known = recent.first(where: { $0.here.latitude == here.latitude && $0.here.longitude == here.longitude }) { return known.near }
        recent.insert((here, near(here)), at: 0)
        if recent.count > 40 { recent.removeLast() }      // a ship's last ten minutes, and a few more
        return recent[0].near
    }

    /// The points around a position: close to a way only those just ahead and behind, further off the ones over a wider stretch.
    private func near(_ here: CLLocationCoordinate2D, atLeast: Double = 0) -> [(point: Int, nm: Double)] {
        let all = points.indices.map { (point: $0, nm: Nav.distanceNM(here, points[$0])) }
        guard let first = all.map(\.nm).min() else { return [] }
        let reach = max(3 * first + 1, atLeast)
        return all.filter { $0.nm <= reach }
    }

    /// From every point to a place, along the ways. Worked out once for each place, spreading out from there and going on only where it gets shorter.
    private func rest(to place: CLLocationCoordinate2D) -> [Double] {
        let key = "\(place.latitude) \(place.longitude)"
        if let known = worked[key] { return known }
        var nm = [Double](repeating: .infinity, count: points.count)
        // Ships pass a station in either lane, so all the points within 4 nm count as next to it.
        var turn = near(place, atLeast: 4).sorted { $0.nm < $1.nm }.map { p in nm[p.point] = p.nm; return p.point }
        while !turn.isEmpty {
            var then: [Int] = []
            for a in turn {
                for (b, step) in links[a] where nm[a] + step < nm[b] {
                    nm[b] = nm[a] + step
                    then.append(b)
                }
            }
            turn = then
        }
        worked[key] = nm
        return nm
    }
}
