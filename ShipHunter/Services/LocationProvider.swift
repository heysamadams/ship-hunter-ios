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
        guard let l = locs.last, l.horizontalAccuracy >= 0 else { return }
        let kn = max(0, l.speed) * 1.943844
        onUpdate?(OwnShip(coord: l.coordinate, track: l.course >= 0 ? l.course : nil, heading: lastHeading,
                          groundSpeed: kn, time: l.timestamp))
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
