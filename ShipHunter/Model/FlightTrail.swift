import Foundation

/// Records the helicopter's breadcrumbs, by ground speed alone (Sam): they start above 5 kn for 5 seconds and pause below 5 kn for 5 seconds.
/// Pausing clears nothing: after a landing they go on with the next take-off. Only the time in Settings clears them, or Sam's own tap.
struct FlightTrail {
    static let startKn = 5.0
    static let hold = 5.0           // s
    static let fastest = 130.0      // m/s, about 250 kn: a longer step is the GPS jumping, not the helicopter

    private(set) var trail: Trail
    private(set) var recording = false
    private var lastAt: Date?
    private var changing: Date?     // above 5 kn while paused, or below it while recording, since then
    private var last: TrailPoint?

    init(saved: Trail = .helicopter) { trail = saved }

    mutating func take(_ me: OwnShip) {
        if let l = lastAt, me.time.timeIntervalSince(l) > 10 { changing = nil }     // no GPS, or the app was away: count again
        lastAt = me.time
        if ((me.groundSpeed ?? 0) > Self.startKn) == recording { changing = nil } else {
            let since = changing ?? me.time
            changing = since
            if me.time.timeIntervalSince(since) >= Self.hold { recording.toggle(); changing = nil }
        }
        // Indoors the iPad only guesses where it is, and the guesses jump around (Sam's screenshot, 2026-12-26). No breadcrumbs from those.
        guard recording, me.sharp else { return }
        let p = TrailPoint(me.coord, me.time)
        if let l = last, p.t <= l.t || Trail.metres(l, p) / (p.t - l.t) > Self.fastest { return }
        last = p
        trail.add(me.coord, at: me.time)
    }

    mutating func trim(before t: Double) { trail.trim(before: t) }

    /// Clears what is there. In flight they go on from here.
    mutating func clear() { trail = .helicopter }
}
