import Foundation
import CoreLocation

/// One point of a breadcrumb trail. `gap` starts a new stretch: nothing was heard for a while before it, so no line is drawn to it.
struct TrailPoint: Codable, Equatable {
    var lat: Double
    var lon: Double
    var t: Double          // seconds since 1970
    var gap = false
    var coord: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    init(_ c: CLLocationCoordinate2D, _ time: Date, gap: Bool = false) {
        lat = c.latitude; lon = c.longitude; t = time.timeIntervalSince1970; self.gap = gap
    }
}

/// Where the helicopter or a ship has been. Keeps only the points that hold the shape of the path, so a full day stays small.
struct Trail: Codable {
    static let keep: Double = 24 * 3600     // the longest trail in Settings

    var tolerance: Double       // metres a dropped point may lie off the line
    var gapAfter: Double        // seconds of silence that break the line
    private(set) var points: [TrailPoint] = []
    private var pending: [TrailPoint] = []  // heard since the last kept point
    private var lastHeard: Double = 0

    /// Helicopter: every GPS fix, so a 2 minute hole means it was on the ground or the app wasn't running.
    static var helicopter: Trail { Trail(tolerance: 10, gapAfter: 120) }
    /// Ships report every few seconds to every few minutes, and can be out of range for a while.
    static var ship: Trail { Trail(tolerance: 15, gapAfter: 1800) }

    init(tolerance: Double, gapAfter: Double) { self.tolerance = tolerance; self.gapAfter = gapAfter }

    /// The kept points plus the newest one.
    var all: [TrailPoint] { pending.last.map { points + [$0] } ?? points }

    mutating func add(_ c: CLLocationCoordinate2D, at time: Date) {
        let p = TrailPoint(c, time)
        guard p.t > lastHeard else { return }       // the same fix again, or a late report
        let gap = lastHeard > 0 && p.t - lastHeard > gapAfter
        lastHeard = p.t
        trim(before: p.t - Self.keep)
        guard let anchor = points.last, !gap else {
            if let l = pending.last { points.append(l) }
            pending = []
            points.append(TrailPoint(c, time, gap: !points.isEmpty))
            return
        }
        let tail = pending.last ?? anchor
        if Self.metres(tail, p) < 10 { return }     // sitting still
        // Keep the previous point when a straight line would no longer pass close to everything since the last kept one.
        if let l = pending.last, pending.count >= 60 || p.t - anchor.t > 120 || pending.contains(where: { Self.offLine($0, anchor, p) > tolerance }) {
            points.append(l)
            pending = [p]
        } else {
            pending.append(p)
        }
    }

    mutating func trim(before t: Double) {
        if let l = pending.last, l.t < t { pending = [] }
        guard let f = points.first, f.t < t else { return }
        points.removeFirst(points.firstIndex { $0.t >= t } ?? points.count)
        if !points.isEmpty { points[0].gap = false }
    }

    static func metres(_ a: TrailPoint, _ b: TrailPoint) -> Double {
        let y = (b.lat - a.lat) * 111_120, x = (b.lon - a.lon) * 111_120 * cos(a.lat * .pi / 180)
        return (x * x + y * y).squareRoot()
    }

    /// Metres from `p` to the stretch a–b (flat earth, fine at these distances).
    private static func offLine(_ p: TrailPoint, _ a: TrailPoint, _ b: TrailPoint) -> Double {
        let k = 111_120 * cos(a.lat * .pi / 180)
        let bx = (b.lon - a.lon) * k, by = (b.lat - a.lat) * 111_120
        let px = (p.lon - a.lon) * k, py = (p.lat - a.lat) * 111_120
        let len2 = bx * bx + by * by
        let f = len2 > 0 ? max(0, min(1, (px * bx + py * by) / len2)) : 0
        let dx = px - f * bx, dy = py - f * by
        return (dx * dx + dy * dy).squareRoot()
    }

    /// The trail as lines to draw: split at gaps, and by age. The last 2 hours are solid; with `fade`, older parts fade in
    /// steps, so a ferry's day of crossings stays readable.
    static func strokes(_ pts: [TrailPoint], now: Date, hours: Int, fade: Bool = true) -> [(coords: [CLLocationCoordinate2D], opacity: Double)] {
        let t1 = now.timeIntervalSince1970, from = t1 - Double(hours) * 3600
        func band(_ p: TrailPoint) -> Int {
            let h = (t1 - p.t) / 3600
            return h <= 2 || !fade ? 0 : 1 + min(6, Int((h - 2) / 22 * 7))
        }
        var out: [(coords: [CLLocationCoordinate2D], opacity: Double)] = []
        var run: [CLLocationCoordinate2D] = [], runBand = 0
        func flush() {
            if run.count > 1 { out.append((run, runBand == 0 ? 1 : 0.75 - Double(runBand - 1) * 0.08)) }
            run = []
        }
        for p in pts where p.t >= from {
            let b = band(p)
            if p.gap { flush() }
            else if !run.isEmpty, b != runBand {
                run.append(p.coord)     // the older band runs up to this point, the newer one starts from it
                flush()
            }
            runBand = b
            run.append(p.coord)
        }
        flush()
        return out
    }

    // MARK: - The helicopter's trail on disk, so restarting the app doesn't lose it. It never leaves the iPad.

    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("helicopter-trail.json")
    }

    static func loadHelicopter() -> Trail {
        guard let d = try? Data(contentsOf: file), var t = try? JSONDecoder().decode(Trail.self, from: d) else { return .helicopter }
        t.trim(before: Date().timeIntervalSince1970 - keep)
        return t
    }

    func saveHelicopter() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        // Readable while the iPad is locked: the trail keeps recording then.
        try? d.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func eraseHelicopter() { try? FileManager.default.removeItem(at: file) }
}
