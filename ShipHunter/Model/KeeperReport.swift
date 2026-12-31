import Foundation
import CoreLocation

/// What the keeper of a staffed lighthouse reported (Sam): visibility and sea state, about every three hours by day and once at night.
/// Environment Canada publishes them as lines of text, "MERRY  OVC 15R- E24E 5FT MOD", decoded after
/// canada.ca › Decode information for lighthouse reports.
struct KeeperReport: Equatable {
    var time: Date
    var visibility: String         // miles, as reported: "15", "1/2"
    var weather: String?           // "Light Rain, Fog"
    var seaFeet: Int?
    var sea: String?               // "Moderate"
    var swell: String?             // "Moderate"
    var swellFrom: String?         // "SW"
    var windFrom: String?          // one of eight points of the compass; nil in a calm
    var windSpeed: Double          // kn
    var gust: Double?
    var estimated: Bool

    func age(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(time)) }
    /// The next report is due after three hours. A little later, when it didn't come, this one is too old to go by.
    static let goneAfter: TimeInterval = 4 * 3600

    /// The staffed lighthouses as the reports write them. `code` = Environment Canada's own station there, which gives the wind.
    struct Lighthouse { let written, name: String; var code: String?; let lat, lon: Double
        var id: String { code ?? "keeper-\(written)" }
    }
    static let lighthouses = [
        Lighthouse(written: "GREEN", name: "Green Island", lat: 54.5686, lon: -130.7088), Lighthouse(written: "TRIPLE", name: "Triple Islands", lat: 54.2946, lon: -130.8805),
        Lighthouse(written: "LANGARA", name: "Langara Point", code: "WJU", lat: 54.2554, lon: -133.0592), Lighthouse(written: "BONILLA", name: "Bonilla Island", code: "WWL", lat: 53.4925, lon: -130.6375),
        Lighthouse(written: "BOAT BLUFF", name: "Boat Bluff", lat: 52.6429, lon: -128.5237), Lighthouse(written: "IVORY", name: "Ivory Island", lat: 52.2695, lon: -128.4067),
        Lighthouse(written: "MCINNES", name: "McInnes Island", lat: 52.2614, lon: -128.7218), Lighthouse(written: "DRYAD", name: "Dryad Point", lat: 52.1852, lon: -128.1117),
        Lighthouse(written: "ADDENBROKE", name: "Addenbroke Island", lat: 51.6033, lon: -127.8638), Lighthouse(written: "EGG", name: "Egg Island", lat: 51.2482, lon: -127.8337),
        Lighthouse(written: "PINE", name: "Pine Island", lat: 50.9756, lon: -127.728), Lighthouse(written: "SCARLETT", name: "Scarlett Point", lat: 50.8606, lon: -127.6124),
        Lighthouse(written: "CAPE SCOTT", name: "Cape Scott", lat: 50.7824, lon: -128.4275), Lighthouse(written: "PULTENEY", name: "Pulteney Point", lat: 50.6305, lon: -127.1549),
        Lighthouse(written: "QUATSINO", name: "Quatsino", lat: 50.4412, lon: -128.0324), Lighthouse(written: "CHATHAM", name: "Chatham Point", lat: 50.3335, lon: -125.4405),
        Lighthouse(written: "CAPE MUDGE", name: "Cape Mudge", lat: 49.9986, lon: -125.1956), Lighthouse(written: "NOOTKA", name: "Nootka", lat: 49.5926, lon: -126.6154),
        Lighthouse(written: "CHROME", name: "Chrome Island", lat: 49.4721, lon: -124.684), Lighthouse(written: "MERRY", name: "Merry Island", lat: 49.4675, lon: -123.9122),
        Lighthouse(written: "ESTEVAN", name: "Estevan Point", code: "WEB", lat: 49.383, lon: -126.544), Lighthouse(written: "ENTRANCE", name: "Entrance Island", code: "WEL", lat: 49.2092, lon: -123.8082),
        Lighthouse(written: "LENNARD", name: "Lennard Island", lat: 49.1104, lon: -125.9235), Lighthouse(written: "CAPE BEALE", name: "Cape Beale", lat: 48.7865, lon: -125.2155),
        Lighthouse(written: "PACHENA", name: "Pachena Point", lat: 48.7223, lon: -125.0974), Lighthouse(written: "CARMANAH", name: "Carmanah Point", lat: 48.6118, lon: -124.7513),
        Lighthouse(written: "TRIAL", name: "Trial Islands", lat: 48.3951, lon: -123.3052)]

    /// The bulletins that hold them: "SXCN23" (north coast) to "SXCN26" (Strait of Georgia).
    static func isReport(_ id: String) -> Bool { ["SXCN23", "SXCN24", "SXCN25", "SXCN26"].contains { id.contains($0) } }

    /// The reports in one bulletin, by lighthouse. A line that isn't written as expected is left out, never guessed at.
    /// The first line gives the day of the month and the time, "SXCN26 CWVR 310540", in UTC.
    static func read(_ text: String, now: Date = Date()) -> [String: KeeperReport] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        guard let first = lines.first, let stamp = first.split(separator: " ").last, let time = time(String(stamp), now: now) else { return [:] }
        var out: [String: KeeperReport] = [:]
        for l in lines.dropFirst() {
            guard let house = lighthouses.first(where: { l.hasPrefix($0.written + " ") }), out[house.id] == nil, let r = line(l, at: time) else { continue }
            out[house.id] = r
        }
        return out
    }

    static func time(_ stamp: String, now: Date) -> Date? {
        guard stamp.count == 6, let n = Int(stamp) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // The month isn't given: it is the last such day there was.
        for back in 0...1 {
            guard let day = cal.date(byAdding: .day, value: -back, to: now) else { continue }
            var c = cal.dateComponents([.year, .month, .day], from: day)
            guard c.day == n / 10000 else { continue }
            c.hour = n / 100 % 100; c.minute = n % 100
            if let t = cal.date(from: c), t < now.addingTimeInterval(900) { return t }
        }
        return nil
    }

    private static let points = "NE|NW|SE|SW|N|E|S|W"
    private static let form = try! NSRegularExpression(pattern:
        "^[A-Z ]+?\\s+(?:CLR|PC|CLDY|OVC|X|-X|PO|OBSC)\\s+(\\d+/\\d|\\d+)([A-Z+-]*)\\s+(?:CLM|(\(points))(\\d{1,3})(E?)(?:G(\\d{0,3}))?)" +
        "(?:\\s+(\\d+)FT)?(?:\\s+(SMTH|SM|RPLD|CHP|MOD|MDT|RUF)\\b)?(?:\\s+(LO|MOD|MDT|HVY)(?:-(LO|MOD|MDT|HVY))?\\s+(\(points))\\b)?")
    private static let words = ["SMTH": "Smooth", "SM": "Smooth", "RPLD": "Rippled", "CHP": "Choppy", "MOD": "Moderate", "MDT": "Moderate", "RUF": "Rough", "LO": "Low", "HVY": "Heavy"]

    private static func line(_ l: String, at time: Date) -> KeeperReport? {
        guard let m = form.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { return nil }
        func part(_ i: Int) -> String? { Range(m.range(at: i), in: l).map { String(l[$0]) }.flatMap { $0.isEmpty ? nil : $0 } }
        guard let seen = part(1) else { return nil }
        let swell = [part(9), part(10)].compactMap { $0.flatMap { words[$0] } }
        return KeeperReport(time: time, visibility: Int(seen).map(String.init) ?? seen, weather: part(2).flatMap(weather), seaFeet: part(7).flatMap(Int.init),
                            sea: part(8).flatMap { words[$0] }, swell: swell.isEmpty ? nil : swell.joined(separator: " to "), swellFrom: part(11),
                            windFrom: part(3), windSpeed: part(4).flatMap(Double.init) ?? 0, gust: part(6).flatMap(Double.init), estimated: part(5) != nil)
    }

    private static let kinds: [(String, String)] = [("IPW", "Ice Pellets"), ("IP", "Ice Pellets"), ("ZR", "Freezing Rain"), ("ZL", "Freezing Drizzle"), ("RW", "Showers"),
                                                    ("SW", "Snow Showers"), ("BS", "Blowing Snow"), ("R", "Rain"), ("L", "Drizzle"), ("S", "Snow"), ("F", "Fog"), ("T", "Thunder"), ("A", "Hail"), ("H", "Haze"), ("K", "Smoke")]

    /// "R-F" is light rain and fog.
    static func weather(_ s: String) -> String? {
        var rest = Substring(s), out: [String] = []
        while !rest.isEmpty {
            if rest.first == "-" || rest.first == "+" { rest = rest.dropFirst(); continue }
            guard let k = kinds.first(where: { rest.hasPrefix($0.0) }) else { return nil }
            rest = rest.dropFirst(k.0.count)
            out.append((rest.first == "-" ? "Light " : rest.first == "+" ? "Heavy " : "") + k.1)
        }
        return out.isEmpty ? nil : out.joined(separator: ", ")
    }

    /// Where the keeper is the only one to report the wind, it is shown like a station's.
    func station(_ h: Lighthouse) -> WindStation {
        let degrees = windFrom.flatMap { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"].firstIndex(of: $0) }.map { Double($0) * 45 }
        return WindStation(id: h.id, name: h.name, kind: .lighthouse, coord: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon), measured: time,
                           speed: windSpeed, from: degrees, gust: gust, keeper: self, byKeeper: true)
    }

    /// The stations with what their keepers report, and the lighthouses that only have a keeper.
    static func join(_ stations: [String: WindStation], _ reports: [String: KeeperReport], now: Date) -> [WindStation] {
        var all = stations.filter { !$0.value.isGone(at: now) }
        for h in lighthouses {
            guard let r = reports[h.id], r.age(at: now) <= goneAfter else { continue }
            if all[h.id] != nil { all[h.id]?.keeper = r } else { all[h.id] = r.station(h) }
        }
        return Array(all.values)
    }
}
