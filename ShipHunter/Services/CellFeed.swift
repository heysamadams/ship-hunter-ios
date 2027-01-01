import Foundation
import CoreLocation

/// "Cellular AIS": vessels from an internet AIS service.
/// Open Waters: https://ais.openwaters.io/v1/vessels?bbox=minLat,minLon,maxLat,maxLon
/// Free without a token (personal use, area <= 100 sq deg); Sam's commercial token goes in
/// `Authorization: Bearer <token>` (spec: https://ais.openwaters.io/openapi.json).
/// Every request must send a User-Agent naming the app, version and a URL.
struct CellVessel {
    var mmsi: Int
    var name: String?
    var typeCode: Int?
    var destination: String?
    var navStatus: Int?
    var length: Double?
    var sourceKind: String   // Open Waters `source` before the colon: aishub, udp, station, ...
    var report: Report
    var near: String? = nil  // the town or region it's near, only in an answer to a search by name
    var more = Particulars()
}

/// Licence rules from https://openwaters.io/ais/faq/license/ (see README "Data licences").
enum CellLicence {
    /// aisstream.io publishes no terms and shuts down 31 Dec 2026: its records are not shown.
    static func allowed(_ sourceKind: String) -> Bool { sourceKind != "aisstream" }

    /// BarentsWatch data must credit both BarentsWatch and the Norwegian Coastal Administration.
    static func complete(_ credit: String) -> String {
        let c = credit.lowercased()
        if c.contains("barentswatch") && !(c.contains("norwegian coastal administration") || c.contains("kystverket")) {
            return credit + ". Norwegian Coastal Administration (NLOD 2.0, https://data.norge.no/nlod/en/2.0)"
        }
        return credit
    }
}

enum CellFeedError: LocalizedError {
    case http(Int)
    case tokenRefused
    var errorDescription: String? {
        switch self {
        case .tokenRefused: "Open Waters refused the token. Check it in Settings"
        case .http(let c): "Server error \(c)"
        }
    }
}

struct CellFeed {
    var session: URLSession = .shared

    /// box = (south, west, north, east)
    static let userAgent: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        return "ShipHunter-\(Device.name)/\(v) (https://heysamadams.github.io/ship-hunter/)"
    }()

    /// Returns the vessels and Open Waters' credit line(s), which must be shown wherever the data appears.
    func fetch(box: (Double, Double, Double, Double), maxAgeMin: Int, token: String = "") async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        let bbox = [box.0, box.1, box.2, box.3].map { String(format: "%.3f", $0) }.joined(separator: ",")
        return try await get("https://ais.openwaters.io/v1/vessels?bbox=\(bbox)&max_age_moving=\(maxAgeMin)m", maxAgeMin: maxAgeMin, token: token)
    }

    /// Names, types and lengths for ships the stream has placed but whose static message hasn't come yet
    /// (it comes only every 6 minutes). About 100 bytes a ship. Open Waters caps how many MMSIs one call
    /// may name (10 without a token); a call over the cap is a 400 (`tooMany`).
    func lookup(mmsi: [Int], token: String = "") async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        let list = mmsi.map { String(format: "%09d", $0) }.joined(separator: ",")
        return try await get("https://ais.openwaters.io/v1/vessels?mmsi=\(list)", maxAgeMin: nil, token: token)
    }

    /// The ship list's wider area, downloaded while the list is open. Ships that lie still for days, which the app wouldn't show, are left out
    /// of the answer: about 75 KB for 100 nm around Vancouver instead of 110.
    func list(box: (Double, Double, Double, Double), maxAgeMin: Int, token: String = "") async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        let bbox = [box.0, box.1, box.2, box.3].map { String(format: "%.3f", $0) }.joined(separator: ",")
        return try await get("https://ais.openwaters.io/v1/vessels?bbox=\(bbox)&max_age_moving=\(maxAgeMin)m&max_age=\(max(maxAgeMin, 30))m",
                             maxAgeMin: maxAgeMin, token: token, byPosition: true)
    }

    /// Where these ships were last heard, however long ago.
    func places(mmsi: [Int], token: String = "") async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        let list = mmsi.map { String(format: "%09d", $0) }.joined(separator: ",")
        return try await get("https://ais.openwaters.io/v1/vessels?mmsi=\(list)", maxAgeMin: nil, token: token, byPosition: true)
    }

    /// Ships anywhere whose name (or MMSI, for digits) starts with this, heard in the last 30 days, nearest first, 50 at most.
    func find(_ name: String, around: CLLocationCoordinate2D?, token: String = "") async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-.")
        var url = "https://ais.openwaters.io/v1/vessels?q=\(name.addingPercentEncoding(withAllowedCharacters: safe) ?? "")&kind=vessel&max_age=720h"
        if let c = around { url += String(format: "&around=%.3f,%.3f", c.latitude, c.longitude) }
        return try await get(url, maxAgeMin: nil, token: token, byPosition: true)
    }

    /// `byPosition`: a ship's time is that of its position. Otherwise it's the last message of any kind, which can be much newer.
    private func get(_ url: String, maxAgeMin: Int?, token: String, byPosition: Bool = false) async throws -> (vessels: [CellVessel], credits: [String: String], bytes: Int) {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 15
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let meter = ByteMeter()
        let (data, resp) = try await session.data(for: req, delegate: meter)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            if !token.isEmpty && (h.statusCode == 401 || h.statusCode == 403) { throw CellFeedError.tokenRefused }
            throw CellFeedError.http(h.statusCode)
        }
        let maxAge = Double(maxAgeMin ?? Int.max / 120) * 60

        let fc = try JSONDecoder().decode(FeatureCollection.self, from: data)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        let now = Date()
        let vessels: [CellVessel] = fc.features.compactMap { f in
            let q = f.properties
            let kind = String((q.source ?? "").split(separator: ":").first ?? "")
            guard CellLicence.allowed(kind), q.kind == "vessel", let mmsi = q.mmsi, let c = f.geometry?.coordinates, c.count >= 2,
                  let seenStr = (byPosition ? q.position_at : nil) ?? q.seen, let seen = iso.date(from: seenStr) ?? isoPlain.date(from: seenStr) else { return nil }
            let cog = (q.cog ?? 360) >= 360 ? nil : q.cog
            let sog = (q.sog ?? 102.3) >= 102 ? 0 : (q.sog ?? 0)
            let hdg = (q.heading ?? 511) < 360 ? q.heading : nil     // a ship that sends no heading has none; it isn't its course
            let report = Report(coord: CLLocationCoordinate2D(latitude: c[1], longitude: c[0]), cog: cog, sog: sog, heading: hdg, time: min(seen, now))
            let ship = Ship(id: mmsi, type: ShipType(aisCode: q.type), navStatus: q.nav_status, length: q.length, cell: report)
            guard now.timeIntervalSince(seen) < max(maxAge, ship.staysFor) else { return nil }
            return CellVessel(mmsi: mmsi, name: q.name, typeCode: q.type, destination: q.destination?.trimmingCharacters(in: .whitespaces),
                              navStatus: q.nav_status, length: q.length, sourceKind: kind,
                              report: report, near: q.near,
                              more: Particulars(imo: q.imo, callSign: q.callsign, beam: q.beam, draught: q.draught))
        }
        // One credit line per data source (keyed by source kind, as the answer keys them), each with
        // its licence link, as https://openwaters.io/ais/faq/license/ asks.
        var credits: [String: String] = [:]
        for k in Set(vessels.map(\.sourceKind)) {
            credits[k] = CellLicence.complete(fc.attribution[k] ?? "Open Waters AIS (https://openwaters.io/ais/)")
        }
        // Bytes on the wire (gzip), from the task's metrics; the decoded size is about 6x bigger.
        return (vessels, credits, meter.bytes > 0 ? meter.bytes : data.count / 6)
    }

    /// Where a ship has been over the last hours, already simplified by Open Waters (a few KB, about 10 for 24 hours).
    func track(mmsi: Int, hours: Int, token: String = "") async throws -> (points: [TrailPoint], credits: [String: String], bytes: Int) {
        let from = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-Double(hours) * 3600))
        var req = URLRequest(url: URL(string: "https://ais.openwaters.io/v1/vessels/\(String(format: "%09d", mmsi))/track?from=\(from)")!)
        req.timeoutInterval = 15
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let meter = ByteMeter()
        let (data, resp) = try await session.data(for: req, delegate: meter)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw CellFeedError.http(h.statusCode) }
        let (points, credits) = try Self.parseTrack(data)
        return (points, credits, meter.bytes > 0 ? meter.bytes : data.count / 4)
    }

    static func parseTrack(_ data: Data) throws -> (points: [TrailPoint], credits: [String: String]) {
        let f = try JSONDecoder().decode(TrackFeature.self, from: data)
        let credits = f.attribution ?? [:]
        // The answer doesn't say which point came from which source, so one with a source we may not show is left out whole.
        guard credits.keys.allSatisfy(CellLicence.allowed) else { return ([], [:]) }
        guard f.geometry?.type == "LineString", let line = f.geometry?.coordinates, line.count == f.properties.times.count else { return ([], [:]) }
        let iso = ISO8601DateFormatter(), frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let breaks = Set(f.properties.breaks ?? [])
        var out: [TrailPoint] = [], gap = false
        for (i, c) in line.enumerated() {
            if breaks.contains(i) { gap = true }
            guard c.count >= 2, let t = iso.date(from: f.properties.times[i]) ?? frac.date(from: f.properties.times[i]) else { continue }
            out.append(TrailPoint(CLLocationCoordinate2D(latitude: c[1], longitude: c[0]), t, gap: gap && !out.isEmpty))
            gap = false
        }
        return (out, credits.mapValues(CellLicence.complete))
    }

    private struct TrackFeature: Decodable {
        struct Geo: Decodable {
            var type: String
            var coordinates: [[Double]]?
            enum K: String, CodingKey { case type, coordinates }
            init(from d: Decoder) throws {      // a single position is a Point, whose coordinates aren't a list of points
                let c = try d.container(keyedBy: K.self)
                type = try c.decode(String.self, forKey: .type)
                coordinates = try? c.decode([[Double]].self, forKey: .coordinates)
            }
        }
        struct Props: Decodable { var times: [String]; var breaks: [Int]? }
        var geometry: Geo?
        var properties: Props
        var attribution: [String: String]?
    }

    private struct FeatureCollection: Decodable {
        var features: [Feature]
        var attribution: [String: String] = [:]
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            attribution = (try? c.decodeIfPresent([String: String].self, forKey: .attribution)) ?? [:]
            var arr = try c.nestedUnkeyedContainer(forKey: .features)
            var out: [Feature] = []
            while !arr.isAtEnd {
                if let f = try? arr.decode(Feature.self) { out.append(f) } else { _ = try? arr.decode(Skip.self) }
            }
            features = out
        }
        enum K: String, CodingKey { case features, attribution }
        struct Skip: Decodable {}
    }
    private struct Feature: Decodable { var properties: Props; var geometry: Geometry? }
    private struct Geometry: Decodable { var coordinates: [Double]? }
    private struct Props: Decodable {
        var kind: String?
        var mmsi: Int?
        var name: String?
        var type: Int?
        var destination: String?
        var nav_status: Int?
        var length: Double?
        var cog: Double?
        var sog: Double?
        var heading: Double?
        var seen: String?
        var position_at: String?
        var near: String?
        var source: String?
        var imo: Int?
        var callsign: String?
        var beam: Double?
        var draught: Double?

        enum K: String, CodingKey { case kind, mmsi, name, type, destination, nav_status, length, cog, sog, heading, seen, position_at, near, source, imo, callsign, beam, draught }
        /// Lenient: a field with an unexpected type is treated as missing instead of failing the whole batch.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            func v<T: Decodable>(_ k: K) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
            kind = v(.kind); mmsi = v(.mmsi); name = v(.name); type = v(.type); destination = v(.destination)
            nav_status = v(.nav_status); length = v(.length); cog = v(.cog); sog = v(.sog); heading = v(.heading); seen = v(.seen); position_at = v(.position_at); near = v(.near); source = v(.source)
            imo = v(.imo); callsign = v(.callsign); beam = v(.beam); draught = v(.draught)
        }
    }
}

/// Reads how many body bytes a request really received (before gzip is undone).
private final class ByteMeter: NSObject, URLSessionTaskDelegate {
    var bytes = 0
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        bytes = metrics.transactionMetrics.reduce(0) { $0 + Int($1.countOfResponseBodyBytesReceived) }
    }
}
