import Foundation

/// Tells when a flight begins and ends, so the helicopter's breadcrumbs start at 30 ft, also in a hover at 0 kn, and turn off after the flight (Sam).
///
/// It begins 30 ft above the ground. There's no terrain map in the app, so that is a climb of 30 ft on the iPad's pressure sensor, within
/// 60 m of travel: a car on a hill climbs too, but not that steeply. At 70 kn it's flying whatever the sensor says, faster than any car
/// should go. That covers a shallow take-off, and opening the app in the air.
///
/// It ends with the engine off. A helicopter that runs always shakes, on the ground (about 0.1 g) and in a steady hover over a ship, so
/// a stop with the rotor turning, on deck, stays the same flight. A minute at one place without shaking is the end. So is the cooldown in
/// gPad, 15 minutes at one place, or coming back to the app after 10 minutes and finding the helicopter standing.
struct FlightDetector {
    static let liftOff = 30 * 0.3048        // m
    static let steepWithin = 60.0           // m of travel
    static let climbWindow = 120.0          // s; short, as the weather moves the pressure too
    static let climbHold = 2.0              // s above 30 ft, so a gust or a door closing doesn't count
    static let surelyFlyingKn = 70.0
    static let fastHold = 3.0               // s
    static let standingKn = 3.0
    static let quietG = 0.015               // an iPad lying still measures about 0.002
    static let quietWindow = 60.0           // s
    static let quietSeconds = 45            // of those 60: writing on the iPad shakes it now and then
    static let standingFor = 900.0          // s
    static let awayFor = 600.0              // s without the app running
    static let goneFor = 3600.0             // s; after that it's another flight
    static let speedLasts = 30.0            // s

    private(set) var flying = false
    /// When it came above 30 ft, up to 2 minutes before it was sure to be flying.
    private(set) var upSince: Date?

    private var lastAt: Date?
    private var kn: Double?
    private var knAt: Date?
    private var way = 0.0                   // m travelled
    private var climb: [(at: Date, h: Double, way: Double)] = []
    private var steepSince: Date?
    private var fastSince: Date?
    private var standingSince: Date?
    private var backSince: Date?            // back after a while away, and not yet sure whether it's still flying
    private var second = 0
    private var shakes: [(Double, Double, Double)] = []
    private var quiet: [Int] = []           // the seconds without shaking

    init() {}
    /// The app was restarted while the helicopter was flying, at the last breadcrumb.
    init(flyingAt last: Date) { flying = true; lastAt = last }

    /// Height in metres from any fixed zero.
    mutating func height(_ h: Double, at now: Date) {
        woke(now)
        let dt = climb.last.map { min(5, max(0, now.timeIntervalSince($0.at))) } ?? 0
        way += (knownSpeed(now) ?? 0) * 0.514444 * dt
        climb.append((now, h, way))
        climb.removeAll { now.timeIntervalSince($0.at) > Self.climbWindow }
        guard !flying else { checkEnd(now); return }
        guard h - lowest(within: .infinity) >= Self.liftOff else { upSince = nil; steepSince = nil; return }
        if upSince == nil { upSince = now }
        // Without a speed the iPad is indoors: a lift or the stairs.
        guard knownSpeed(now) != nil, h - lowest(within: Self.steepWithin) >= Self.liftOff else { steepSince = nil; return }
        if steepSince == nil { steepSince = now }
        if let s = steepSince, now.timeIntervalSince(s) >= Self.climbHold { begin() }
    }

    /// Heights now come from another sensor with another zero.
    mutating func newSensor() { climb = []; upSince = nil; steepSince = nil }

    /// nil is a speed the GPS can't tell, as in a hangar.
    mutating func speed(_ kn: Double?, at now: Date) {
        woke(now)
        self.kn = kn; knAt = now
        if let b = backSince {
            if let kn { backSince = nil; if kn < Self.standingKn { end() } }
            else if now.timeIntervalSince(b) > 20 { end() }
        }
        if let kn, kn >= Self.surelyFlyingKn {
            if fastSince == nil { fastSince = now }
            if let f = fastSince, !flying, now.timeIntervalSince(f) >= Self.fastHold { begin() }
        } else { fastSince = nil }
        checkEnd(now)
    }

    /// The iPad's own acceleration in g, several times a second.
    mutating func shake(_ x: Double, _ y: Double, _ z: Double, at now: Date) {
        woke(now)
        let s = Int(now.timeIntervalSince1970)
        if s != second {
            if shakes.count >= 5, Self.spread(shakes) < Self.quietG { quiet.append(second) }
            quiet.removeAll { Double(s - $0) > Self.quietWindow }
            shakes = []; second = s
            checkEnd(now)
        }
        shakes.append((x, y, z))
    }

    /// The cooldown is done. In the air it was tapped by mistake.
    mutating func shutDown(at now: Date) { if flying, let kn = knownSpeed(now), kn < Self.standingKn { end() } }

    private mutating func begin() { flying = true; backSince = nil; steepSince = nil; standingSince = nil; quiet = [] }
    private mutating func end() { flying = false; newSensor(); fastSince = nil; backSince = nil }

    /// The lowest height in the last metres of travel.
    private func lowest(within m: Double) -> Double { climb.filter { way - $0.way <= m }.map(\.h).min() ?? 0 }
    private func knownSpeed(_ now: Date) -> Double? { knAt.map { now.timeIntervalSince($0) <= Self.speedLasts } == true ? kn : nil }
    private func standing(_ now: Date) -> Bool { (knownSpeed(now) ?? 0) < Self.standingKn }

    private mutating func checkEnd(_ now: Date) {
        guard standing(now) else { standingSince = nil; return }
        guard let since = standingSince else { standingSince = now; return }
        guard flying else { return }
        let t = now.timeIntervalSince(since)
        if t >= Self.standingFor || (t >= Self.quietWindow && quiet.count >= Self.quietSeconds) { end() }
    }

    /// iOS stops the app when it's off screen. What was measured before that says nothing about now.
    private mutating func woke(_ now: Date) {
        defer { lastAt = now }
        guard let last = lastAt, now.timeIntervalSince(last) > Self.awayFor else { return }
        newSensor(); quiet = []; shakes = []; kn = nil; knAt = nil; fastSince = nil; standingSince = nil
        guard flying else { return }
        if now.timeIntervalSince(last) > Self.goneFor { end() } else { backSince = now }
    }

    /// How far the readings lie from their own middle (root mean square). A sensor that is off by a fixed amount doesn't matter that way.
    private static func spread(_ a: [(Double, Double, Double)]) -> Double {
        func variance(_ v: [Double]) -> Double {
            let mean = v.reduce(0, +) / Double(v.count)
            return v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(v.count)
        }
        return (variance(a.map(\.0)) + variance(a.map(\.1)) + variance(a.map(\.2))).squareRoot()
    }
}
