import Foundation
import CoreLocation

/// The helicopter: the iPad's own GPS (iPad mini Wi-Fi + Cellular has GPS).
/// In Demo Mode it flies the prototype's loop: YVR -> Sand Heads -> East Point -> shore -> YVR at 90 kn.
struct OwnShip {
    var coord: CLLocationCoordinate2D
    var track: Double?     // true course over ground
    var heading: Double?   // true heading (device compass; demo = track)
    var groundSpeed: Double  // kn
    var time: Date
}

final class LocationProvider: NSObject, CLLocationManagerDelegate {
    var onUpdate: ((OwnShip) -> Void)?
    var onAuth: ((CLAuthorizationStatus) -> Void)?

    private let lm = CLLocationManager()
    private var lastHeading: Double?
    private var demoTimer: Timer?
    private var demo = DemoFlight()
    private var steady = SteadyFix()

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        lm.activityType = .airborne
        lm.distanceFilter = kCLDistanceFilterNone
        lm.headingFilter = 1
    }

    func start(demo isDemo: Bool) {
        stop()
        if isDemo {
            demo = DemoFlight()
            demoTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.onUpdate?(self.demo.step(dt: 1))
            }
            onUpdate?(demo.step(dt: 0))
        } else {
            steady = SteadyFix()
            if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
            lm.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { lm.startUpdatingHeading() }
        }
    }

    func stop() {
        demoTimer?.invalidate(); demoTimer = nil
        lm.stopUpdatingLocation()
        lm.stopUpdatingHeading()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        for l in locs {
            if let fix = steady.take(l) { onUpdate?(OwnShip(coord: fix.coord, track: fix.track, heading: lastHeading,
                                                            groundSpeed: fix.kn, time: l.timestamp)) }
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        if h.headingAccuracy >= 0 { lastHeading = h.trueHeading >= 0 ? h.trueHeading : nil }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        onAuth?(m.authorizationStatus)
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            m.startUpdatingLocation()
        }
    }
}

/// Keeps the map still while the iPad sits still and the GPS is settling (like ForeFlight).
/// - Drops cached fixes (older than 10 s) and poor fixes (worse than 100 m) while a good one is
///   recent; if accuracy stays poor for 20 s, the poor fixes are shown so the real position is never hidden.
/// - Speed only counts when iOS says it's accurate (indoors it can report a false 2-5 kn).
/// - Below 3 kn the position is held until a fix is clearly somewhere else (further than both
///   accuracy circles) or is much more accurate. At 3 kn and above every fix goes straight through, no lag.
/// - Track only comes from GPS course at 5 kn and above; below that the last good track is kept,
///   so the map (track up) and helicopter icon don't spin while parked.
struct SteadyFix {
    struct Fix { var coord: CLLocationCoordinate2D; var acc: Double; var track: Double?; var kn: Double; var time: Date }
    static let maxAge = 10.0, poorAcc = 100.0, poorWait = 20.0
    static let holdBelowKn = 3.0, trackFromKn = 5.0, movingAcc = 50.0

    private(set) var held: Fix?
    private var lastGood: Date?
    private var track: Double?

    mutating func take(_ l: CLLocation) -> Fix? {
        let now = Date()
        guard l.horizontalAccuracy >= 0, now.timeIntervalSince(l.timestamp) < Self.maxAge else { return nil }
        let acc = l.horizontalAccuracy
        if acc > Self.poorAcc, let g = lastGood, now.timeIntervalSince(g) < Self.poorWait { return nil }
        if acc <= Self.poorAcc { lastGood = now }

        // Indoors or with a weak signal iOS can report a false 2-5 kn. Only trust the speed
        // when its own accuracy is good (within 1.5 m/s) and the fix is reasonably sharp.
        let speedOK = l.speed >= 0 && l.speedAccuracy >= 0 && l.speedAccuracy <= 1.5 && acc <= Self.movingAcc
        let kn = speedOK ? l.speed * 1.943844 : 0
        var courseOK = speedOK && l.course >= 0 && kn >= Self.trackFromKn
        if l.courseAccuracy < 0 || l.courseAccuracy > 20 { courseOK = false }
        if courseOK { track = l.course }

        if kn < Self.holdBelowKn, let h = held {
            let moved = Nav.distanceNM(h.coord, l.coordinate) * 1852
            let elsewhere = moved > h.acc + acc
            let sharper = acc < h.acc * 0.5
            if !elsewhere && !sharper {
                held?.track = track; held?.kn = 0; held?.time = l.timestamp
                return held
            }
        }
        let f = Fix(coord: l.coordinate, acc: acc, track: track, kn: kn < 1 ? 0 : kn, time: l.timestamp)
        held = f
        return f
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
        return OwnShip(coord: p, track: trk, heading: trk, groundSpeed: knots, time: Date())
    }
}
