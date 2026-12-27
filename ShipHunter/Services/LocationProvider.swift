import Foundation
import CoreLocation
import CoreMotion
import UIKit

/// The helicopter: the iPad's own GPS (iPad mini Wi-Fi + Cellular has GPS).
/// In Demo Mode it flies the prototype's loop: YVR -> Sand Heads -> East Point -> shore -> YVR at 90 kn.
struct OwnShip {
    var coord: CLLocationCoordinate2D
    var track: Double?     // true course over ground
    var heading: Double?   // true direction from HeadingTracker (GPS course, gyro in a hover); nil = unknown
    var groundSpeed: Double?  // kn; nil = unknown (moving but GPS speed unreliable)
    var time: Date
    var flying = false        // from 30 ft to the shutdown, see FlightDetector
    var upSince: Date?        // when it came above 30 ft
    var sharp = true          // the GPS knows the place and the speed; false for a guess, as indoors
}

final class LocationProvider: NSObject, CLLocationManagerDelegate {
    var onUpdate: ((OwnShip) -> Void)?
    var onAuth: ((CLAuthorizationStatus) -> Void)?

    /// Keep the app running in the background. iOS only does that while location updates are active and were
    /// started with the app on screen, so a change restarts them.
    var background = false {
        didSet {
            guard background != oldValue else { return }
            applyBackground()
            if running { lm.stopUpdatingLocation(); startUpdates() }
        }
    }
    var status: CLAuthorizationStatus { lm.authorizationStatus }

    private let lm = CLLocationManager()
    private var running = false
    private var isDemo = false
    private var demoTimer: Timer?
    private var flight = DemoFlight()
    private var steady = SteadyFix()
    private var dir = HeadingTracker()
    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private var flight30 = FlightDetector()
    private var pressureWorks = false
    private var lastFix: SteadyFix.Fix?
    private var lastSentDir: Double?
    private var lastSentAt: Date?
    private var orientationObs: NSObjectProtocol?
    private var lastOrientation: UIDeviceOrientation?

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        lm.activityType = .airborne
        lm.distanceFilter = kCLDistanceFilterNone
        // iOS may otherwise pause the GPS after a long sit on deck, and it doesn't start again by itself.
        lm.pausesLocationUpdatesAutomatically = false
    }

    private func applyBackground() { lm.allowsBackgroundLocationUpdates = background }

    /// Starts the GPS again, in case iOS stopped it while the app was away.
    func wake() {
        guard running else { return }
        lm.stopUpdatingLocation()
        startUpdates()
    }

    func locationManagerDidPauseLocationUpdates(_ m: CLLocationManager) { wake() }

    /// Demo Flight doesn't need the real GPS, except to keep the app running in the background.
    private func startUpdates() {
        guard !isDemo || background else { return }
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        lm.startUpdatingLocation()
    }

    /// `flyingAt`: the app was restarted, and the helicopter was flying then.
    func start(demo: Bool, flyingAt: Date? = nil) {
        stop()
        running = true
        isDemo = demo
        startUpdates()
        if isDemo {
            flight = DemoFlight()
            demoTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.onUpdate?(self.flight.step(dt: 1))
            }
            onUpdate?(flight.step(dt: 0))
        } else {
            steady = SteadyFix(); dir = HeadingTracker(); lastFix = nil; lastSentDir = nil
            flight30 = flyingAt.map(FlightDetector.init(flyingAt:)) ?? FlightDetector()
            startGyro()
            startAltimeter()
        }
    }

    /// Gyro turns the heading while hovering (GPS course needs speed). Uses only gyro + gravity,
    /// so it works however the iPad is mounted (portrait, landscape, tilted).
    private func startGyro() {
        guard motion.isDeviceMotionAvailable else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        if orientationObs == nil {
            orientationObs = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                let o = UIDevice.current.orientation
                guard o.isPortrait || o.isLandscape, o != self.lastOrientation else { return }
                if self.lastOrientation != nil { self.dir.deviceRotated(at: Date()); if let f = self.lastFix { self.send(f) } }
                self.lastOrientation = o
            }
        }
        motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            self.dir.gyro(m, at: Date())
            let a = m.userAcceleration
            self.sense { $0.shake(a.x, a.y, a.z, at: Date()) }
            // Re-send between GPS fixes so the map and helicopter turn smoothly in a hover.
            guard let d = self.dir.value, let f = self.lastFix else { return }
            if let s = self.lastSentDir, abs(Nav.norm(d - s + 180) - 180) < 1 { return }
            if let t = self.lastSentAt, Date().timeIntervalSince(t) < 0.1 { return }   // max 10 redraws a second
            self.send(f)
        }
    }

    /// The climb at lift-off, for the breadcrumbs. iOS asks for Motion & Fitness once; if refused, GPS altitude is used instead.
    private func startAltimeter() {
        pressureWorks = false
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] d, _ in
            guard let self, let d else { return }
            if !self.pressureWorks { self.pressureWorks = true; self.flight30.newSensor() }   // its zero isn't the GPS's
            self.sense { $0.height(d.relativeAltitude.doubleValue, at: Date()) }
        }
    }

    /// The end of a flight can come while the GPS is silent, in a hangar.
    private func sense(_ reading: (inout FlightDetector) -> Void) {
        let was = flight30.flying
        reading(&flight30)
        if flight30.flying != was, let f = lastFix { send(f) }
    }

    /// gPad's cooldown is done: the helicopter is shut down.
    func shutDown() { sense { $0.shutDown(at: Date()) } }

    private func send(_ f: SteadyFix.Fix) {
        lastSentDir = dir.value; lastSentAt = Date()
        onUpdate?(OwnShip(coord: f.coord, track: dir.value, heading: dir.value, groundSpeed: f.kn, time: f.time, flying: flight30.flying,
                          upSince: flight30.upSince, sharp: f.kn != nil && f.acc <= SteadyFix.movingAcc))
    }

    func stop() {
        running = false
        demoTimer?.invalidate(); demoTimer = nil
        lm.stopUpdatingLocation()
        lm.stopUpdatingHeading()
        motion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard !isDemo else { return }
        for l in locs {
            guard let fix = steady.take(l) else { continue }
            if fix.gpsTrack, let t = fix.track { dir.gps(t) }
            if !pressureWorks, l.verticalAccuracy > 0, l.verticalAccuracy <= 8 { flight30.height(l.altitude, at: Date()) }
            flight30.speed(fix.kn, at: Date())
            lastFix = fix
            send(fix)
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        onAuth?(m.authorizationStatus)
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            if running { startUpdates() }
        }
    }
}

/// Keeps the map still while the iPad sits still and the GPS is settling (like ForeFlight).
/// - Drops cached fixes (older than 10 s), and parked it holds its position through poor fixes (worse than 100 m) while a
///   good one is recent; if accuracy stays poor for 20 s, the poor fixes are shown so the real position is never hidden.
/// - Speed only counts when iOS says it's accurate (indoors it can report a false 2-5 kn).
/// - Parked vs moving: once a good speed says 3 kn or more we stay "moving" until a good speed
///   says otherwise, however long that takes, so poor GPS in flight never freezes the helicopter or shows a false 0 kn.
/// - 0 kn is only shown while a good speed said so in the last 2 minutes. After that the speed is unknown.
/// - Parked: the position is held until a fix is clearly somewhere else (further than both
///   accuracy circles) or is much more accurate. At 3 kn and above every fix goes straight through, no lag.
/// - Track only comes from GPS course at 5 kn and above; below that the last good track is kept,
///   so the map (track up) and helicopter icon don't spin while parked.
struct SteadyFix {
    struct Fix { var coord: CLLocationCoordinate2D; var acc: Double; var track: Double?; var kn: Double?; var time: Date; var gpsTrack = false }
    static let maxAge = 10.0, poorAcc = 100.0, poorWait = 20.0
    static let holdBelowKn = 3.0, trackFromKn = 5.0, movingAcc = 50.0, stillKnown = 120.0

    private(set) var held: Fix?
    private var lastGood: Date?
    private var track: Double?
    private var moving = false
    private var lastTrusted: Date?

    mutating func take(_ l: CLLocation) -> Fix? {
        let now = Date()
        guard l.horizontalAccuracy >= 0, now.timeIntervalSince(l.timestamp) < Self.maxAge else { return nil }
        let acc = l.horizontalAccuracy
        if acc > Self.poorAcc, !moving, let g = lastGood, now.timeIntervalSince(g) < Self.poorWait {
            held?.time = l.timestamp; held?.gpsTrack = false     // too poor to use, but the GPS is alive
            return held
        }
        if acc <= Self.poorAcc { lastGood = now }

        // Indoors or with a weak signal iOS can report a false 2-5 kn. Only trust the speed
        // when its own accuracy is good (within 1.5 m/s) and the fix is reasonably sharp.
        let speedOK = l.speed >= 0 && l.speedAccuracy >= 0 && l.speedAccuracy <= 1.5 && acc <= Self.movingAcc
        if speedOK {
            lastTrusted = now
            moving = l.speed * 1.943844 >= Self.holdBelowKn
        }
        // Speed shown: trusted speed; if we were moving and GPS got worse, iOS's own speed when it's
        // roughly right (within 5 m/s), otherwise unknown (nil, shown as "–"), never a false 0.
        let kn: Double?
        if speedOK { kn = l.speed * 1.943844 }
        else if moving { kn = (l.speed >= 0 && l.speedAccuracy >= 0 && l.speedAccuracy <= 5) ? l.speed * 1.943844 : nil }
        else { kn = lastTrusted.map { now.timeIntervalSince($0) < Self.stillKnown } == true ? 0 : nil }

        var courseOK = speedOK && l.course >= 0 && l.speed * 1.943844 >= Self.trackFromKn
        if l.courseAccuracy < 0 || l.courseAccuracy > 20 { courseOK = false }
        if courseOK { track = l.course }

        // Parked: hold still. Moving (even with poor GPS): every fix goes straight through.
        if !moving, let h = held {
            let moved = Nav.distanceNM(h.coord, l.coordinate) * 1852
            let elsewhere = moved > h.acc + acc
            let sharper = acc < h.acc * 0.5
            if !elsewhere && !sharper {
                held?.track = track; held?.kn = kn.map { _ in 0 }; held?.time = l.timestamp; held?.gpsTrack = false
                return held
            }
        }
        let f = Fix(coord: l.coordinate, acc: acc, track: track, kn: kn.map { $0 < 1 ? 0 : $0 }, time: l.timestamp, gpsTrack: courseOK)
        held = f
        return f
    }
}

/// The helicopter's direction (true), for track up and the icon:
/// - Moving (good GPS course, 5 kn+): GPS course, exactly as before.
/// - Hovering or slow: the last GPS direction turned by the gyro, so a pedal turn in the hover turns the map.
///   Rotation is measured around gravity, so tilting the iPad on its pivot (rotation about a level axis)
///   doesn't count. Turns slower than 0.5°/s are ignored, so the map stays still when parked.
/// - Turning the iPad between portrait and landscape: when iOS reports the new orientation, the
///   gyro turn of the last 2 s is taken back out (with the screen tilted back, part of that
///   rotation is around gravity and would otherwise look like a helicopter turn).
/// - Swivelling the mount left/right in a hover can't be told apart from a helicopter turn;
///   the next good GPS course (5 kn+) corrects it.
/// - Compass not used: the iPad is angled toward the pilot on a pivot mount and sits beside the
///   airframe's metal and electrics, so its reading isn't the helicopter's heading.
/// - No GPS course yet: nil, shown as "–", never a made-up heading.
struct HeadingTracker {
    private(set) var value: Double?
    private var lastGyro: Date?
    private var gpsAt: Date?
    private var recent: [(t: Date, d: Double)] = []

    static let deadband = 0.5        // °/s
    static let undoWindow = 2.0      // s

    mutating func gps(_ t: Double) { value = t; gpsAt = Date(); recent.removeAll() }

    /// iPad turned between portrait and landscape: take back the gyro turn of the last 2 s.
    mutating func deviceRotated(at now: Date) {
        guard var v = value else { return }
        let back = recent.filter { now.timeIntervalSince($0.t) <= Self.undoWindow }.reduce(0) { $0 + $1.d }
        v -= back
        value = Nav.norm(v)
        recent.removeAll()
    }

    mutating func gyro(_ m: CMDeviceMotion, at now: Date) {
        defer { lastGyro = now }
        guard let last = lastGyro, var v = value else { return }
        let dt = min(now.timeIntervalSince(last), 0.2)
        // GPS course is fresher while moving: don't fight it.
        if let g = gpsAt, now.timeIntervalSince(g) < 2 { return }
        let r = m.rotationRate, g = m.gravity
        let n = sqrt(g.x * g.x + g.y * g.y + g.z * g.z)
        guard n > 0.5 else { return }
        // Rate around the down axis = clockwise seen from above = heading increasing.
        let rate = (r.x * g.x + r.y * g.y + r.z * g.z) / n * 180 / .pi
        guard abs(rate) >= Self.deadband else { return }
        let d = rate * dt
        v += d
        recent.append((now, d))
        recent.removeAll { now.timeIntervalSince($0.t) > Self.undoWindow }
        value = Nav.norm(v)
    }
}

/// Same loop as the web prototype's simulated helicopter.
struct DemoFlight {
    let route: [CLLocationCoordinate2D] = [
        .init(latitude: 49.1939, longitude: -123.1844),   // YVR
        .init(latitude: 49.1058, longitude: -123.3031),   // Sand Heads lighthouse
        .init(latitude: 48.7831, longitude: -123.0456),   // East Point, Saturna
        .init(latitude: 48.9700, longitude: -123.0900),   // Point Roberts
        .init(latitude: 49.0050, longitude: -123.1500),   // Tsawwassen
        .init(latitude: 49.0700, longitude: -123.2000),   // Roberts Bank
        .init(latitude: 49.1500, longitude: -123.2300),   // Sturgeon Bank
        .init(latitude: 49.1939, longitude: -123.1844),   // YVR
    ]
    let knots = 90.0
    var leg = 0
    var t = 0.0

    mutating func step(dt: Double) -> OwnShip {
        var a = route[leg], b = route[leg + 1]
        var d = max(Nav.distanceNM(a, b), 0.01)
        t += knots * dt / 3600 / d
        while t >= 1 {
            t -= 1
            leg = (leg + 1) % (route.count - 1)
            a = route[leg]; b = route[leg + 1]
            d = max(Nav.distanceNM(a, b), 0.01)
        }
        let p = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                       longitude: a.longitude + (b.longitude - a.longitude) * t)
        let trk = Nav.bearing(a, b)
        return OwnShip(coord: p, track: trk, heading: trk, groundSpeed: knots, time: Date(), flying: true)
    }
}
