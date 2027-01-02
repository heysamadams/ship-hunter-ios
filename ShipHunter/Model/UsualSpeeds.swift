import Foundation
import CoreLocation

/// How ships usually go on the way to a pilot station, for each mile left, from `usual-speeds.json`. They slow down in the turns and under the bridges
/// (Sam), so the speed a ship is doing now says little about the hours ahead. Measured on real trips, and only used on the ways that were measured.
struct UsualSpeeds {
    let from: CLLocationCoordinate2D    // where the measured way begins
    let after: String?                  // the station it begins at, if that has its own list
    let minutes: [Double]               // for each mile, the last one first
    let kn: [Double]                    // the speed ships report there

    static let all: [String: UsualSpeeds] = {
        guard let file = Bundle.main.url(forResource: "usual-speeds", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [:] }
        return read(data)
    }()

    static func read(_ data: Data) -> [String: UsualSpeeds] {
        struct Entry: Decodable { let from: String, after: String?, minutes: [Double], kn: [Double] }
        struct Contents: Decodable { let ways: [String: Entry] }
        let ways = (try? JSONDecoder().decode(Contents.self, from: data))?.ways ?? [:]
        return ways.compactMapValues { e in
            guard let from = Nav.coordinate(printed: e.from), !e.minutes.isEmpty, e.minutes.count == e.kn.count else { return nil }
            return UsualSpeeds(from: from, after: e.after, minutes: e.minutes, kn: e.kn)
        }
    }

    /// The usual time for the last miles. Further out than the list goes, ships are taken to go on as in its first mile.
    private func hours(_ nm: Double) -> Double {
        let whole = min(Int(nm), minutes.count - 1)
        return (minutes.prefix(whole).reduce(0, +) + (nm - Double(whole)) * minutes[whole]) / 60
    }

    /// The usual speed that far out. Each number in the list is for the middle of its mile, and it goes evenly from one to the next: in steps, the time
    /// left jumped at every whole mile.
    private func usual(_ nm: Double) -> Double {
        let at = min(max(nm - 0.5, 0), Double(kn.count - 1)), i = Int(at), next = min(i + 1, kn.count - 1)
        return kn[i] + (kn[next] - kn[i]) * (at - Double(i))
    }

    /// Hours to a station: the usual ones for the miles this ship is on now, how much slower than usual it goes (1.1 at most, 0.9 when faster), and the
    /// usual ones for a way it isn't on yet.
    struct Left {
        var usual: Double, pace: Double, later = 0.0
        var hours: Double { usual * pace + later }
    }

    /// The time left for a ship that is `nm` from a station and doing `sog` knots, or nil when it isn't on a way that was measured.
    /// One that is faster or slower than usual now is taken to stay half as much so, and 10% at most: in the harbour ships barely move at first.
    /// On 71 real trips from TAZ to RSZ that was 18 minutes off with 60 miles to go, where the present speed was 39 off. From
    /// before the bridges to TAZ it was 7 minutes off, and 90.
    static func left(to station: PilotStation, nm: Double, from here: CLLocationCoordinate2D, sog: Double, ways: ShipWays, speeds: [String: UsualSpeeds]) -> Left? {
        guard let s = speeds[station.code] else { return nil }
        let ways = ways.ways(to: station)
        let whole = ways.way(from: s.from, to: station.coord).nm, back = ways.way(from: here, to: s.from).nm
        if back + nm < whole + 3 {      // between the two
            let usual = s.usual(nm)
            return Left(usual: s.hours(nm), pace: min(1.1, max(0.9, (usual / sog).squareRoot())))
        }
        // Not there yet: the time to where this way begins comes first.
        guard let code = s.after, abs(back + whole - nm) < 3 else { return nil }
        let first = PilotStation(code: code, place: "", note: nil, coord: s.from)
        var left = left(to: first, nm: back, from: here, sog: sog, ways: ways, speeds: speeds) ?? Left(usual: back / sog, pace: 1)
        left.later += s.hours(whole)
        return left
    }
}
