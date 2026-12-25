import Foundation

/// Tells flying from standing on the ground, so the helicopter's breadcrumbs start at 30 ft, also in a hover at 0 kn (Sam).
///
/// There's no terrain map in the app, so height is measured from where the helicopter was standing: the iPad's pressure
/// sensor gives the climb since then to within a few feet. (Over ground that rises or falls it isn't true AGL, which only
/// matters at lift-off.) At 40 kn it's flying whatever the sensor says: that covers opening the app in the air.
struct FlightDetector {
    static let liftOff = 30 * 0.3048            // m
    static let holdFor = 2.0                    // s above 30 ft, so a gust or a door closing doesn't count
    static let surelyFlyingKn = 40.0
    static let landedAfter = 300.0              // s standing still at one height
    static let landedSpread = 1.0               // m

    private(set) var flying = false
    private var ground: Double?
    private var lastAt: Date?
    private var above: Date?
    private var still: (since: Date, low: Double, high: Double)?
    private var kn: Double? = 0

    /// Height in metres from any fixed zero.
    mutating func height(_ h: Double, at now: Date) {
        let dt = lastAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        lastAt = now
        if flying { checkLanded(h, now); return }
        guard let g = ground, dt < 60 else { ground = h; above = nil; return }
        if h - g >= Self.liftOff {
            if let a = above {
                if now.timeIntervalSince(a) >= Self.holdFor { takeOff() }
            } else { above = now }
            return
        }
        above = nil
        // The weather moves the pressure by up to 30 ft an hour or more, so the ground level follows slowly while parked.
        ground = g + (h - g) * (1 - exp(-dt / (h > g ? 300 : 20)))
    }

    /// Heights now come from another sensor with another zero.
    mutating func newSensor() { ground = nil; above = nil; still = nil }

    mutating func speed(_ kn: Double?) {
        self.kn = kn
        if let kn, kn >= Self.surelyFlyingKn, !flying { takeOff() }
    }

    private mutating func takeOff() { flying = true; above = nil; still = nil }

    /// Landed: standing still at one height for 5 minutes. A hover over a ship moves up and down more than that.
    /// A speed the GPS can't tell, as in a hangar, doesn't stand in the way.
    private mutating func checkLanded(_ h: Double, _ now: Date) {
        guard (kn ?? 0) < 3 else { still = nil; return }
        guard let s = still else { still = (now, h, h); return }
        let low = min(s.low, h), high = max(s.high, h)
        if high - low > Self.landedSpread { still = (now, h, h); return }
        still = (s.since, low, high)
        if now.timeIntervalSince(s.since) >= Self.landedAfter { flying = false; ground = h; above = nil; still = nil }
    }
}
