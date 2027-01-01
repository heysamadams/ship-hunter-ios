import Foundation
import CoreLocation

enum Nav {
    static let earthNM = 3440.065

    static func distanceNM(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * r, dLon = (b.longitude - a.longitude) * r
        let x = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * r) * cos(b.latitude * r) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthNM * asin(min(1, sqrt(x)))
    }

    /// Initial true bearing a -> b, 0..<360
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180
        let y = sin((b.longitude - a.longitude) * r) * cos(b.latitude * r)
        let x = cos(a.latitude * r) * sin(b.latitude * r) - sin(a.latitude * r) * cos(b.latitude * r) * cos((b.longitude - a.longitude) * r)
        return norm(atan2(y, x) / r)
    }

    /// Point at a distance (nm) and true bearing from a start point.
    static func destination(_ a: CLLocationCoordinate2D, nm: Double, bearing brg: Double) -> CLLocationCoordinate2D {
        let r = Double.pi / 180, d = nm / earthNM, b = brg * r
        let la1 = a.latitude * r, lo1 = a.longitude * r
        let la2 = asin(sin(la1) * cos(d) + cos(la1) * sin(d) * cos(b))
        let lo2 = lo1 + atan2(sin(b) * sin(d) * cos(la1), cos(d) - sin(la1) * sin(la2))
        return CLLocationCoordinate2D(latitude: la2 / r, longitude: lo2 / r)
    }

    /// A position as charts and notices print it: north, then west, each in degrees and minutes, or degrees, minutes and seconds ("48 21 54 123 23 00").
    static func coordinate(printed: String) -> CLLocationCoordinate2D? {
        let n = printed.split(separator: " ").compactMap { Double($0) }
        guard n.count == 4 || n.count == 6 else { return nil }
        func degrees(_ part: ArraySlice<Double>) -> Double { part.reversed().reduce(0) { $0 / 60 + $1 } }
        return CLLocationCoordinate2D(latitude: degrees(n.prefix(n.count / 2)), longitude: -degrees(n.suffix(n.count / 2)))
    }

    static func norm(_ d: Double) -> Double { let x = d.truncatingRemainder(dividingBy: 360); return x < 0 ? x + 360 : x }

    /// Magnetic variation in degrees, east positive.
    static func magvar(_ p: CLLocationCoordinate2D) -> Double { WMM.variation(p) }
    static func toMag(_ trueDeg: Double, at p: CLLocationCoordinate2D) -> Double { norm(trueDeg - magvar(p)) }

    /// Intercept course (true) and time (hours) for a helicopter at `me` doing `gs` kn
    /// to meet a ship moving in a straight line. Flat-earth, no wind (same as prototype).
    static func intercept(me: CLLocationCoordinate2D, gs: Double, ship: Report) -> (course: Double, hours: Double)? {
        guard gs > 5 else { return nil }
        let la = me.latitude * .pi / 180
        let rx = (ship.coord.longitude - me.longitude) * 60 * cos(la)
        let ry = (ship.coord.latitude - me.latitude) * 60
        let sp = (ship.sog >= 0.5 && ship.cog != nil) ? ship.sog : 0
        let c = (ship.cog ?? 0) * .pi / 180
        let vx = sp * sin(c), vy = sp * cos(c)
        let A = vx * vx + vy * vy - gs * gs, B = 2 * (rx * vx + ry * vy), C = rx * rx + ry * ry
        var t: Double
        if abs(A) < 1e-9 {
            t = B < 0 ? -C / B : -1
        } else {
            let D = B * B - 4 * A * C
            guard D >= 0 else { return nil }
            let q = sqrt(D), t1 = (-B - q) / (2 * A), t2 = (-B + q) / (2 * A)
            t = min(t1 > 0 ? t1 : 1e9, t2 > 0 ? t2 : 1e9)
            if t >= 1e9 { t = -1 }
        }
        guard t > 0 else { return nil }
        let px = rx + vx * t, py = ry + vy * t
        return (norm(atan2(px, py) * 180 / .pi), t)
    }
}

/// Text formatting that follows the Units settings.
struct Fmt {
    let s: AppSettings

    func deg(_ d: Double?) -> String {
        guard let d else { return "–" }
        return String(format: "%03.0f°", Nav.norm(d.rounded()))
    }
    /// One decimal (Sam, 2026-12-18), and none from 100 up, so the number stays big in its pill (Sam, 2026-12-26).
    func dist(_ nm: Double) -> (String, String) {
        let v = nm * s.distanceUnit.factor
        return (tenths(v), s.distanceUnit.rawValue)
    }
    private func tenths(_ v: Double) -> String { String(format: v < 99.95 ? "%.1f" : "%.0f", v) }
    /// One decimal below 10 and none above. With `tenths`, the decimal stays up to 100.
    func speed(_ kn: Double, tenths always: Bool = false) -> (String, String) {
        let v = kn * s.speedUnit.factor
        return (always || v < 10 ? tenths(v) : String(format: "%.0f", v), s.speedUnit.label)
    }
    /// The helicopter's ground speed: no decimal at any speed (Sam, 2026-12-28). Ships keep theirs.
    func groundSpeed(_ kn: Double) -> (String, String) {
        (String(format: "%.0f", (kn * s.speedUnit.factor).rounded()), s.speedUnit.label)
    }
    /// Time to target, split into number and small unit.
    func time(hours h: Double?) -> (String, String) {
        guard let h, h.isFinite else { return ("–", "") }
        switch s.timeFormat {
        case .hms:
            let t = Int((h * 3600).rounded())
            return (String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60), "")
        case .hm:
            let m = Int((h * 60).rounded())
            return (String(format: "%d:%02d", m / 60, m % 60), "")
        case .minutes:
            let m = Int((h * 60).rounded())
            return m < 60 ? ("\(m)", "min") : ("\(m / 60) h \(m % 60)", "min")
        }
    }
    /// ETE in the top menu, 60 minutes at most (Sam, 2026-12-25): "60+" past the hour, so it never looks like a real time.
    /// Hours, minutes and seconds drops its leading "0:" so it fits the short pill.
    func ete(hours h: Double?) -> (String, String) {
        let unit = s.timeFormat == .minutes ? "min" : ""
        guard let h, h.isFinite else { return ("–", unit) }
        if s.timeFormat == .hms {
            let t = Int((min(h, 24) * 3600).rounded())
            return t > 3600 ? ("60+", "min") : (String(format: "%d:%02d", t / 60, t % 60), unit)
        }
        return (min(h, 24) * 60).rounded() > 60 ? ("60+", "min") : (s.timeFormat == .minutes ? "\(Int((h * 60).rounded()))" : time(hours: h).0, unit)
    }
    /// How long until a ship is at a pilot station: "42 min", then "1 h 25", as one never has to count minutes past the hour.
    func toStation(hours h: Double?) -> (String, String) {
        guard let h, h.isFinite else { return ("–", "min") }
        let m = Int((h * 60).rounded())
        if m <= 60 { return ("\(m)", "min") }
        return m < 24 * 60 ? (String(format: "%d h %02d", m / 60, m % 60), "") : ("24+", "h")
    }
    /// The age in the ship panel's AIS/CELL pill: number and small unit, "5 s", "3 m" or "2 h", no "Ago" (Sam).
    func age(_ a: TimeInterval) -> (String, String) {
        guard a.isFinite else { return ("–", "") }
        let s = max(0, Int(a))
        if s < 60 { return ("\(s)", "s") }
        return s < 3600 ? ("\(s / 60)", "m") : s < 48 * 3600 ? ("\(s / 3600)", "h") : ("\(s / 86400)", "d")
    }
    func ago(_ a: TimeInterval) -> String {
        guard a.isFinite else { return "–" }
        return a < 60 ? "\(Int(a)) s Ago" : shortAge(a) + " Ago"
    }
    /// "15 min", and "3 h" or "2 d" for starred ships and ones found by name, which can be from long ago.
    func shortAge(_ a: TimeInterval) -> String {
        guard a.isFinite else { return "–" }
        return a < 2 * 3600 ? "\(Int(a / 60)) min" : a < 48 * 3600 ? "\(Int(a / 3600)) h" : "\(Int(a / 86400)) d"
    }
    /// With the iPad's own 24-Hour Time switched the other way, iOS changes "HH" and "h" in a format back, whatever Clock Format says here.
    /// It doesn't with this locale. AM and PM stay as the iPad writes them.
    private func formatter() -> DateFormatter {
        let f = DateFormatter()
        let am = f.amSymbol, pm = f.pmSymbol
        f.locale = Locale(identifier: "en_US_POSIX")
        f.amSymbol = am; f.pmSymbol = pm
        return f
    }
    func clock(_ date: Date, seconds: Bool = false) -> String {
        let f = formatter()
        if s.clockZulu {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = seconds ? "HHmm:ss'Z'" : "HHmm'Z'"
        } else {
            f.dateFormat = s.clock12h ? (seconds ? "h:mm:ss a" : "h:mm a") : (seconds ? "HH:mm:ss" : "HH:mm")
        }
        return f.string(from: date)
    }
    /// The flight log's time: always local (Sam), in the Clock Format, with the AM or PM apart so it can be small.
    func local(_ date: Date) -> (time: String, half: String) {
        let f = formatter()
        f.dateFormat = s.clock12h ? "h:mm" : "HH:mm"
        let time = f.string(from: date)
        guard s.clock12h else { return (time, "") }
        f.dateFormat = " a"
        return (time, f.string(from: date))
    }
    func coord(_ c: CLLocationCoordinate2D) -> String {
        func part(_ v: Double, _ pos: String, _ neg: String) -> String {
            let h = v >= 0 ? pos : neg, a = abs(v)
            // Rounded as a whole before it is split, so 59.6″ becomes the next minute, never 60 or 00.
            switch s.coordFormat {
            case .dm:
                let t = Int((a * 60_000).rounded())
                return String(format: "%d°%06.3f′%@", t / 60_000, Double(t % 60_000) / 1000, h)
            case .dms:
                let t = Int((a * 3600).rounded())
                return String(format: "%d°%02d′%02d″%@", t / 3600, t / 60 % 60, t % 60, h)
            default: return String(format: "%.4f°", v)
            }
        }
        if s.coordFormat == .utm { return UTM.string(c) }
        return part(c.latitude, "N", "S") + " " + part(c.longitude, "E", "W")
    }
}

enum UTM {
    static func string(_ c: CLLocationCoordinate2D) -> String {
        let a = 6378137.0, f = 1 / 298.257223563, k0 = 0.9996
        let e2 = f * (2 - f), ep2 = e2 / (1 - e2)
        let zone = Int((c.longitude + 180) / 6) + 1
        let lon0 = Double((zone - 1) * 6 - 180 + 3) * .pi / 180
        let lat = c.latitude * .pi / 180, lon = c.longitude * .pi / 180
        let N = a / sqrt(1 - e2 * sin(lat) * sin(lat)), T = tan(lat) * tan(lat), C = ep2 * cos(lat) * cos(lat)
        let A = cos(lat) * (lon - lon0)
        let M = a * ((1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * pow(e2, 3) / 256) * lat
            - (3 * e2 / 8 + 3 * e2 * e2 / 32 + 45 * pow(e2, 3) / 1024) * sin(2 * lat)
            + (15 * e2 * e2 / 256 + 45 * pow(e2, 3) / 1024) * sin(4 * lat) - (35 * pow(e2, 3) / 3072) * sin(6 * lat))
        let east = k0 * N * (A + (1 - T + C) * pow(A, 3) / 6 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * pow(A, 5) / 120) + 500000
        var north = k0 * (M + N * tan(lat) * (A * A / 2 + (5 - T + 9 * C + 4 * C * C) * pow(A, 4) / 24 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * pow(A, 6) / 720))
        if c.latitude < 0 { north += 10000000 }
        let bands = Array("CDEFGHJKLMNPQRSTUVWXX")
        let band = bands[max(0, min(bands.count - 1, Int((c.latitude + 80) / 8)))]
        return String(format: "%d%@ %.0fE %.0fN", zone, String(band), east, north)
    }
}
