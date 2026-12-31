import Foundation
import CoreLocation

/// The last METAR or SPECI of an airport near the coast (Sam), from the U.S. Aviation Weather Center, which passes on the Canadian ones too.
/// The numbers are read from the report itself, so the box never says anything else than the text under it.
struct AirportReport: Equatable {
    let text: String                // "METAR CYVR 311600Z 09005KT 20SM BKN048 06/03 A2960 RMK SC5 SLP025"
    var wind: (from: Double?, speed: Double, gust: Double?)?     // ° true and kn; no direction in a calm and when it's variable
    var variable = false            // VRB
    var visibility: String?         // statute miles, as written: "20", "1 1/2", "P6"
    var ceiling: Ceiling = .notReported
    var altimeter: String?          // inches: "29.60"

    enum Ceiling: Equatable { case feet(Int), clear, notReported }

    static func == (a: Self, b: Self) -> Bool { a.text == b.text }

    init(_ report: String) {
        let words = report.split(whereSeparator: \.isWhitespace).map(String.init)
        text = words.joined(separator: " ")
        var lowest: Int?, sky = false
        // The remarks have numbers of their own.
        let body = Array(words.prefix { $0 != "RMK" })
        for (i, w) in body.enumerated() {
            if wind == nil, let m = w.wholeMatch(of: #/(\d{3}|VRB)(\d{2,3})(?:G(\d{2,3}))?KT/#) {
                let speed = Double(m.2) ?? 0
                variable = m.1 == "VRB" && speed > 0
                wind = (speed > 0 ? Double(m.1) : nil, speed, m.3.flatMap { Double($0) })
            } else if visibility == nil, let m = w.wholeMatch(of: #/([PM]?(?:\d{1,2}|\d\/\d{1,2}))SM/#) {
                // "1 1/2SM" is two words
                let whole = i > 0 && m.1.contains("/") && body[i - 1].wholeMatch(of: #/\d/#) != nil ? body[i - 1] + " " : ""
                visibility = whole + m.1
            } else if let m = w.wholeMatch(of: #/(FEW|SCT|BKN|OVC|VV)(\d{3})(?:CB|TCU)?/#) {
                sky = true
                if m.1 != "FEW", m.1 != "SCT", let h = Int(m.2) { lowest = min(lowest ?? .max, h * 100) }
            } else if ["CLR", "SKC", "NSC", "CAVOK"].contains(w) {
                sky = true
            } else if altimeter == nil, let m = w.wholeMatch(of: #/A(\d{2})(\d{2})/#) {
                altimeter = "\(m.1).\(m.2)"
            }
        }
        ceiling = lowest.map { .feet($0) } ?? (sky ? .clear : .notReported)
    }

    /// The report in lines of at most so many letters, broken between words, so the box knows its height.
    func lines(_ letters: Int) -> [String] {
        text.split(separator: " ").reduce(into: [String]()) { out, w in
            if let last = out.last, last.count + 1 + w.count <= letters { out[out.count - 1] = last + " " + w } else { out.append(String(w)) }
        }
    }
}

extension AirportReport {
    /// Airports on the B.C. coast and just over the border. The other stations of the same service are Environment Canada's lighthouses
    /// and land stations, which the app gets straight from there, and airports in the Interior.
    static let airports = ["CYVR": "Vancouver", "CYWH": "Victoria Harbour", "CYYJ": "Victoria", "CYCD": "Nanaimo", "CYPW": "Powell River",
                           "CYQQ": "Comox", "CYBL": "Campbell River", "CYXX": "Abbotsford", "CYAZ": "Tofino", "CYZT": "Port Hardy", "CBBC": "Bella Bella",
                           "CYBD": "Bella Coola", "CYZP": "Sandspit", "CZMT": "Masset", "CYPR": "Prince Rupert", "CYXT": "Terrace",
                           "KBLI": "Bellingham", "KFHR": "Friday Harbor", "KORS": "Orcas Island", "KS31": "Lopez Island", "KNUW": "Whidbey Island",
                           "KBVS": "Skagit", "KAWO": "Arlington", "K0S9": "Port Townsend", "KCLM": "Port Angeles",
                           "PAKT": "Ketchikan", "PANT": "Annette Island", "PAMM": "Metlakatla", "PAHY": "Hydaburg"]

    static let url = URL(string: "https://aviationweather.gov/api/data/metar?format=json&ids=" + airports.keys.sorted().joined(separator: ","))!

    private struct Row: Decodable {
        let icaoId: String, obsTime: Double, receiptTime: String?, rawOb: String, lat: Double, lon: Double
    }
    /// One report that can't be read doesn't lose the others.
    private struct Maybe: Decodable {
        let row: Row?
        init(from d: Decoder) throws { row = try? Row(from: d) }
    }

    /// The airports in an answer. Without a wind there is no arrow to tap, so those are left out.
    static func read(_ data: Data, now: Date = Date()) throws -> [WindStation] {
        try JSONDecoder().decode([Maybe].self, from: data).compactMap { maybe in
            guard let r = maybe.row, let name = airports[r.icaoId] else { return nil }
            let report = AirportReport(r.rawOb), at = Date(timeIntervalSince1970: r.obsTime)
            guard let wind = report.wind, at < now.addingTimeInterval(300) else { return nil }
            var s = WindStation(id: r.icaoId, name: name, kind: .airport, coord: CLLocationCoordinate2D(latitude: r.lat, longitude: r.lon), measured: at,
                                published: r.receiptTime.flatMap(WindStation.time), speed: wind.speed, from: wind.from, gust: wind.gust)
            s.airport = report
            return s
        }
    }

    /// Some of Environment Canada's stations stand at an airport, and two arrows would lie over each other: the airport's stays,
    /// unless its report is overdue (Powell River has none at night).
    static func withoutDoubles(_ all: [WindStation], now: Date) -> [WindStation] {
        let airports = all.filter { $0.kind == .airport }
        func near(_ a: WindStation, _ b: WindStation) -> Bool { Nav.distanceNM(a.coord, b.coord) < 1 }
        return all.filter { s in
            switch s.kind {
            case .land: !airports.contains { !$0.isOld(at: now) && near($0, s) }
            case .airport: !s.isOld(at: now) || !all.contains { $0.kind == .land && near($0, s) }
            default: true
            }
        }
    }
}
