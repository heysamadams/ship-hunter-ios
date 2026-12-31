import Foundation
import CoreLocation

/// The last reading of one of Environment Canada's weather stations on the B.C. coast: a lighthouse, a buoy or a station on land (Sam),
/// or of an airport there.
/// Directions are true, as published, to match the map (Sam). Speeds are published in km/h and kept in knots.
struct WindStation: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case lighthouse, buoy, airport, land
        var title: String { switch self { case .lighthouse: "Lighthouse"; case .buoy: "Buoy"; case .airport: "Airport"; case .land: "Land Station" } }
    }

    let id: String
    let name: String
    let kind: Kind
    let coord: CLLocationCoordinate2D
    let measured: Date
    var published: Date?
    var speed: Double              // average, kn
    var from: Double?              // where it blows from, ° true
    var gust: Double?              // kn
    var waves: Double?             // significant height, m; buoys only
    var keeper: KeeperReport?      // of a staffed lighthouse
    var airport: AirportReport?    // the whole METAR
    var byKeeper = false           // the wind is the keeper's too: no instrument there

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.measured == b.measured && a.published == b.published && a.speed == b.speed && a.from == b.from && a.gust == b.gust && a.waves == b.waves && a.keeper == b.keeper && a.airport == b.airport
    }

    func age(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(measured)) }
    /// Most stations report once an hour, out up to 20 minutes later. Past this one is overdue: its arrow fades and its age turns orange.
    static let oldAfter: TimeInterval = 90 * 60
    /// By then it says nothing about the wind now, so it's off the map.
    static let goneAfter: TimeInterval = 3 * 3600
    func isOld(at now: Date) -> Bool { age(at: now) > Self.oldAfter }
    func isGone(at now: Date) -> Bool { age(at: now) > Self.goneAfter }

    var isCalm: Bool { speed.rounded() < 1 }

    /// The way the arrow points: where the wind blows to. None in a calm, or when the station gives no direction.
    var arrow: Double? { isCalm ? nil : from.map { Nav.norm($0 + 180) } }

    /// Settings › Weather › Coloured Wind Speed: 0 under 10 kn, 1 from 10, 2 from 20, 3 from 28, 4 from 34 (gale).
    var band: Int { [10, 20, 28, 34].filter { speed.rounded() >= $0 }.count }

    /// Which of two readings of a station to show. The newest, but every few minutes one comes without a direction:
    /// then the last whole one stays for up to 10 minutes, with its own time. In a METAR that means variable, so it counts.
    static func pick(_ old: WindStation?, _ new: WindStation) -> WindStation {
        guard let old else { return new }
        if new.measured < old.measured { return old }
        if new.kind != .airport, new.from == nil, new.speed.rounded() >= 1, old.from != nil, new.measured.timeIntervalSince(old.measured) < 600 { return old }
        return new
    }
}

// MARK: - Lighthouses and stations on land

extension WindStation {
    /// Environment Canada's codes of the stations that stand at a lighthouse, with the names on our map. The others are on land.
    static let lighthouses = ["WQK": "Race Rocks", "WSB": "Point Atkinson", "WVF": "Sand Heads", "WEZ": "East Point", "WZO": "Kelp Reefs",
                              "WDR": "Discovery Island", "WEL": "Entrance Island", "WGB": "Ballenas Islands", "WGT": "Sisters Islets",
                              "WSP": "Sheringham Point", "WEB": "Estevan Point", "WZV": "Cape St. James", "WWL": "Bonilla Island",
                              "WHL": "Holland Rock", "WLC": "Lucy Islands", "WJU": "Langara Point"]
    private static let landNames = ["WAS": "Pam Rocks", "VVR": "Sea Island", "WHC": "Vancouver Harbour", "WLM": "Gonzales", "WYJ": "University of Victoria",
                                    "VTS": "Saturna Capmon", "VSA": "Saanichton", "VBB": "Burns Bog", "WPN": "Pemberton Airport"]

    /// "PORT HARDY AIRPORT" and "WEST VANCOUVER AUT" as the app writes names.
    static func landName(_ code: String, _ published: String) -> String {
        if let n = landNames[code] { return n }
        let codes: Set<String> = ["AUT", "AUTO", "CS", "RCS", "(AUT)"]
        return published.split(separator: " ").filter { !codes.contains(String($0)) }.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    /// What the app asks for. Smaller answers than with all 200 values a station publishes.
    static let shoreFields = ["stn_nam-value", "tc_id-value", "obs_date_tm", "processed_date_tm"] +
        ["avg_wnd_spd_10m_pst10mts", "avg_wnd_dir_10m_pst10mts", "max_wnd_spd_10m_pst10mts"].flatMap { [$0, $0 + "-qa"] } + ["avg_wnd_spd_10m_pst10mts-uom"]

    /// An answer of api.weather.gc.ca: the stations in it, how many readings it held and when those were published.
    struct Answer { let stations: [WindStation]; let count: Int; let published: ClosedRange<Date>? }

    static func shore(_ data: Data, now: Date = Date()) throws -> [WindStation] { try answer(data, now: now).stations }

    /// One reading a station. Without a wind speed there is nothing to show.
    static func answer(_ data: Data, now: Date = Date()) throws -> Answer {
        guard let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = doc["features"] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
        let read = rows.compactMap { row -> WindStation? in
            guard let p = row["properties"] as? [String: Any], let c = (row["geometry"] as? [String: Any])?["coordinates"] as? [Double], c.count >= 2,
                  let code = p["tc_id-value"] as? String, let title = p["stn_nam-value"] as? String,
                  let at = (p["obs_date_tm"] as? String).flatMap(time), at < now.addingTimeInterval(300) else { return nil }
            // Stations up in the mountains and on the plateau say nothing about the wind on the water.
            if c.count > 2, c[2] > 300 { return nil }
            func value(_ k: String) -> Double? {
                if let qa = p[k + "-qa"] as? Double, qa <= 0 { return nil }      // Environment Canada's own check refused it
                return p[k] as? Double
            }
            guard p["avg_wnd_spd_10m_pst10mts-uom"] as? String == "km/h", let speed = value("avg_wnd_spd_10m_pst10mts") else { return nil }
            return WindStation(id: code, name: lighthouses[code] ?? landName(code, title), kind: lighthouses[code] == nil ? .land : .lighthouse,
                               coord: CLLocationCoordinate2D(latitude: c[1], longitude: c[0]), measured: at,
                               published: (p["processed_date_tm"] as? String).flatMap(time), speed: speed / 1.852,
                               from: value("avg_wnd_dir_10m_pst10mts"), gust: value("max_wnd_spd_10m_pst10mts").map { $0 / 1.852 })
        }
        var best: [String: WindStation] = [:]
        for r in read.sorted(by: { $0.measured < $1.measured }) { best[r.id] = pick(best[r.id], r) }
        let out = rows.compactMap { (($0["properties"] as? [String: Any])?["processed_date_tm"] as? String).flatMap(time) }
        return Answer(stations: Array(best.values), count: rows.count, published: out.min().flatMap { a in out.max().map { a...$0 } })
    }

    static func time(_ s: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}

// MARK: - Buoys

/// Environment Canada's weather buoys off B.C. They aren't in the same service as the lighthouses: each reading is a file of its own,
/// named after its time, so the app can ask for the next one as soon as it's due.
struct WeatherBuoy {
    let id: String
    let name: String
    var every: TimeInterval = 3600
    var offset: TimeInterval = 300       // hourly ones measure at 5 past

    /// Nearest to Vancouver first: they are asked one after the other.
    static let all = [WeatherBuoy(id: "4600304", name: "English Bay", every: 600, offset: 0), WeatherBuoy(id: "4600303", name: "Southern Georgia Strait", every: 600, offset: 0),
                      WeatherBuoy(id: "4600146", name: "Halibut Bank"), WeatherBuoy(id: "4600131", name: "Sentry Shoal"),
                      WeatherBuoy(id: "4600206", name: "La Perouse Bank"), WeatherBuoy(id: "4600132", name: "South Brooks"),
                      WeatherBuoy(id: "4600181", name: "Nanakwa Shoal"), WeatherBuoy(id: "4600183", name: "North Hecate Strait"),
                      WeatherBuoy(id: "4600185", name: "South Hecate Strait"), WeatherBuoy(id: "4600145", name: "Central Dixon Entrance"),
                      WeatherBuoy(id: "4600205", name: "West Dixon Entrance"), WeatherBuoy(id: "4600207", name: "East Dellwood"),
                      WeatherBuoy(id: "4600147", name: "South Moresby"), WeatherBuoy(id: "4600208", name: "West Moresby"),
                      WeatherBuoy(id: "4600036", name: "South Nomad"), WeatherBuoy(id: "4600004", name: "Middle Nomad"), WeatherBuoy(id: "4600184", name: "North Nomad")]

    /// The last time it measured that can be out by now: nothing is published within a minute.
    func due(at now: Date) -> Date {
        let t = now.timeIntervalSince1970 - 60 - offset
        return Date(timeIntervalSince1970: (t / every).rounded(.down) * every + offset)
    }

    /// The readings to ask for now, newest first. A new one is asked for every minute until it's there, for a quarter of an hour. After that,
    /// and for older ones when a buoy missed its turn, every 10 minutes.
    func toAsk(at now: Date, have: Date?, asked: Date?) -> [Date] {
        let next = due(at: now)
        if let have, have >= next { return [] }
        let again = asked.map { now.timeIntervalSince($0) >= 600 } ?? true
        if !again { return now.timeIntervalSince(next) < 900 ? [next] : [] }
        return (0...2).map { next.addingTimeInterval(-Double($0) * every) }.filter { $0 > have ?? .distantPast }
    }

    /// Always under the reading's own date (UTC), so yesterday's last ones are found too.
    func url(_ at: Date, _ address: String = WeatherAddresses().buoys) -> URL? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd"
        let day = f.string(from: at)
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return URL(string: address.replacingOccurrences(of: "{day}", with: day).replacingOccurrences(of: "{buoy}", with: id)
            .replacingOccurrences(of: "{time}", with: f.string(from: at)))
    }

    /// Nil when the buoy sent no wind.
    func read(_ data: Data) -> WindStation? {
        let x = BuoyFile()
        let parser = XMLParser(data: data)
        parser.delegate = x
        guard parser.parse(), let lat = x.number("lat"), let lon = x.number("long"), let at = x.text("date_tm").flatMap(WindStation.time),
              let speed = x.knots("avg_wnd_spd_pst10mts") else { return nil }
        return WindStation(id: id, name: name, kind: .buoy, coord: CLLocationCoordinate2D(latitude: lat, longitude: lon), measured: at,
                           published: x.published, speed: speed, from: x.number("avg_wnd_dir_pst10mts"),
                           gust: x.knots("max_wnd_spd_pst10mts") ?? x.knots("max_avg_wnd_spd_pst10mts"),
                           waves: x.number("avg_sig_wave_hgt_pst20mts") ?? x.number("sig_wave_hgt_pst20mts"))
    }
}

/// `<element name="avg_wnd_spd_pst10mts" uom="km/h" value="15.8"><qualifier name="qa_summary" value="100"/></element>`, and "MSNG" for a value that is missing.
private final class BuoyFile: NSObject, XMLParserDelegate {
    private var values: [String: (value: String, unit: String)] = [:]
    private(set) var published: Date?
    private var element = "", inResultTime = false, letters = ""

    func text(_ k: String) -> String? { values[k]?.value }
    func number(_ k: String) -> Double? { text(k).flatMap(Double.init) }
    func knots(_ k: String) -> Double? { values[k]?.unit == "km/h" ? number(k).map { $0 / 1.852 } : nil }

    func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        letters = ""
        switch tag {
        case "element":
            element = a["name"] ?? ""
            values[element] = (a["value"] ?? "", a["uom"] ?? "")
        case "qualifier":
            if a["name"] == "qa_summary", let qa = a["value"].flatMap(Double.init), qa <= 0 { values[element] = nil }     // refused by Environment Canada's own check
        case "om:resultTime": inResultTime = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { letters += s }
    func parser(_ parser: XMLParser, didEndElement tag: String, namespaceURI: String?, qualifiedName: String?) {
        if tag == "gml:timePosition", inResultTime { published = WindStation.time(letters.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if tag == "om:resultTime" { inResultTime = false }
    }
}
