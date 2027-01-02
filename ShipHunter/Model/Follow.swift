import Foundation

/// The ship that's followed on the iPhone's Lock Screen (Sam), and what its status shows. Kept, so an app that iOS had to restart goes on with it.
struct Follow: Codable, Equatable {
    var mmsi: Int
    var start: Date
    /// When the ship left its berth or anchorage: the bar starts there, not where Follow was tapped (Sam). Nil until that's known.
    var left: Date? = nil
    /// iOS ends a status after 8 hours.
    static let longest: TimeInterval = 8 * 3600
    /// The ship is asked for when it wasn't heard for this long.
    static let askAfter: TimeInterval = 60
    /// Without news for this long the status marks the time the ship was last heard as old.
    static let oldAfter: TimeInterval = 600

    struct Status: Equatable {
        var ship: String
        var color: String
        var station: String
        var start: Date
        var arrival: Date?
        var clock: String
        var half: String
        var heard: Date?
        var distance: String
        var speed: String
        var arrived = false
    }

    func status(_ ship: Ship, to station: PilotStation, settings: AppSettings, now: Date = Date()) -> Status {
        let f = Fmt(s: settings)
        let there = Self.arrived(ship, at: station)
        // A time of the day says nothing for an arrival more than a day away.
        let ahead = ship.report.flatMap { StationAhead.to(station, from: $0.coord) }
        let hours = ahead?.hours(for: ship).flatMap { $0 < 24 ? $0 : nil }
        let arrival = there ? ship.report?.time : hours.map { now.addingTimeInterval($0 * 3600) }
        let eta = arrival.map { f.local($0) }
        func text(_ p: (String, String)) -> String { p.0 + " " + p.1 }
        return Status(ship: ship.displayName, color: ship.type.hex, station: station.code,
                      start: left ?? start, arrival: arrival,
                      clock: eta?.time ?? "–", half: (eta?.half ?? "").trimmingCharacters(in: .whitespaces),
                      heard: ship.report.map { min($0.time, now) },
                      distance: there ? "" : ahead.map { text(f.dist($0.nm)) } ?? "", speed: there ? "" : ship.report.map { text(f.speed($0.sog, tenths: true)) } ?? "",
                      arrived: there)
    }

    /// How far back the ship's track is asked for, to find where it left.
    static let trackHours = 47

    /// The end of its last half hour or more within 500 m of one place. A ship that hasn't lain still since it came into range: where it was first heard.
    static func left(_ track: [TrailPoint]) -> Date? {
        for i in track.indices.reversed() {
            var j = i
            while j > 0, Trail.metres(track[j - 1], track[i]) < 500 { j -= 1 }
            guard track[i].t - track[j].t >= 1800 else { continue }
            var k = i       // the first few hundred metres took some minutes: back to where it began to move, at half a knot
            while k > j, Trail.metres(track[k - 1], track[k]) > 0.26 * (track[k].t - track[k - 1].t) { k -= 1 }
            return Date(timeIntervalSince1970: track[k].t)
        }
        return track.first.map { Date(timeIntervalSince1970: $0.t) }
    }

    /// The last report puts the ship in the station's circle.
    static func arrived(_ ship: Ship, at station: PilotStation) -> Bool {
        ship.report.map { Nav.distanceNM($0.coord, station.coord) <= station.circleNM } ?? false
    }

    /// The same news isn't sent again: the arrival moves by a few seconds all the time.
    static func worthSending(_ new: Status, after old: Status?, sent: Date?, now: Date = Date()) -> Bool {
        guard let old, let sent else { return true }
        if new.arrived != old.arrived || new.station != old.station || new.start != old.start { return true }
        guard now.timeIntervalSince(sent) >= 30, new != old else { return false }
        if new.heard != old.heard || new.distance != old.distance || new.speed != old.speed || new.clock != old.clock || new.ship != old.ship || (new.arrival == nil) != (old.arrival == nil) { return true }
        guard let a = new.arrival, let b = old.arrival else { return false }
        return abs(a.timeIntervalSince(b)) >= 20
    }
}
