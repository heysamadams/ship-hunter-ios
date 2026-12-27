import Foundation
import CoreLocation

/// The helicopter's breadcrumbs: one flight at a time, from 30 ft to the shutdown (see FlightDetector). After the flight they're gone, and the next
/// one starts on a clean map.
struct FlightTrail {
    static let fastest = 130.0      // m/s, about 250 kn: a longer step is the GPS jumping, not the helicopter
    static let before = 120.0       // s kept from before it was sure to be flying

    private(set) var trail: Trail
    private(set) var flying = false
    private var last: TrailPoint?
    private var waiting: [TrailPoint] = []

    /// A trail saved by the app before it was restarted goes on if the helicopter still flies. If not, the first position clears it.
    init(saved: Trail = .helicopter) { trail = saved }

    /// What to draw.
    var points: [TrailPoint] { flying ? trail.all : [] }

    mutating func take(_ me: OwnShip) {
        guard me.flying else {
            flying = false; trail = .helicopter; last = nil
            if me.sharp {
                waiting.append(TrailPoint(me.coord, me.time))
                waiting.removeAll { me.time.timeIntervalSince1970 - $0.t > Self.before }
            }
            return
        }
        if !flying {
            flying = true
            if let up = me.upSince { for p in waiting where p.t >= up.timeIntervalSince1970 { add(p) } }
            waiting = []
        }
        // Indoors the iPad only guesses where it is, and the guesses jump around (Sam's screenshot, 2026-12-26). No breadcrumbs from those.
        if me.sharp { add(TrailPoint(me.coord, me.time)) }
    }

    private mutating func add(_ p: TrailPoint) {
        if let l = last, p.t <= l.t || Trail.metres(l, p) / (p.t - l.t) > Self.fastest { return }
        last = p
        trail.add(p.coord, at: Date(timeIntervalSince1970: p.t))
    }

    mutating func trim(before t: Double) { trail.trim(before: t) }
}
