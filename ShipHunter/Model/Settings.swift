import Foundation
import Observation

/// All user settings. Keys match the web prototype's localStorage names (without "sh_"),
/// so an exported prototype settings file can be imported later.
@Observable
final class AppSettings {
    private let d = UserDefaults.standard

    // Ship types shown on the map
    var hiddenTypes: Set<ShipType> { didSet { d.set(hiddenTypes.map(\.rawValue), forKey: "hiddenTypes") } }

    // Map
    var showLanes: Bool { didSet { d.set(showLanes, forKey: "lanes") } }
    var showShipNames: Bool { didSet { d.set(showShipNames, forKey: "labels") } }
    var showDepth: Bool { didSet { d.set(showDepth, forKey: "depth") } }

    // Helicopter
    var locateMode: LocateMode { didSet { d.set(locateMode.rawValue, forKey: "tu") } }
    var panMode: PanMode { didSet { d.set(panMode.rawValue, forKey: "panup") } }
    var trackVectorOn: Bool { didSet { d.set(trackVectorOn, forKey: "ptron") } }
    var trackVectorNM: Double { didSet { d.set(trackVectorNM, forKey: "ptr") } }
    var ringsOn: Bool { didSet { d.set(ringsOn, forKey: "rings") } }
    var ringSet: RingSet { didSet { d.set(ringSet.rawValue, forKey: "rset") } }
    var courseLineFeature: Bool { didSet { d.set(courseLineFeature, forKey: "clf") } }
    var courseLineOn: Bool { didSet { d.set(courseLineOn, forKey: "cline") } }

    // Display
    var appearance: Appearance { didSet { d.set(appearance.rawValue, forKey: "appear") } }
    var keepScreenOn: Bool { didSet { d.set(keepScreenOn, forKey: "wake") } }
    var clockOn: Bool { didSet { d.set(clockOn, forKey: "clk") } }
    var clockZulu: Bool { didSet { d.set(clockZulu, forKey: "clkz") } }

    // Units
    var distanceUnit: DistanceUnit { didSet { d.set(distanceUnit.rawValue, forKey: "units") } }
    var speedUnit: SpeedUnit { didSet { d.set(speedUnit.rawValue, forKey: "spdu") } }
    var timeFormat: TimeFormat { didSet { d.set(timeFormat.rawValue, forKey: "timeu") } }
    var coordFormat: CoordFormat { didSet { d.set(coordFormat.rawValue, forKey: "coord") } }
    var clock12h: Bool { didSet { d.set(clock12h, forKey: "clkf12") } }

    // Receiver
    var aisOn: Bool { didSet { d.set(aisOn, forKey: "ais") } }
    var rxProtocol: RxProtocol { didSet { d.set(rxProtocol.rawValue, forKey: "rxp") } }
    var rxHost: String { didSet { d.set(rxHost, forKey: "rxip") } }
    var rxPort: Int { didSet { d.set(rxPort, forKey: "rxport") } }

    // Cellular AIS
    var cellOn: Bool { didSet { d.set(cellOn, forKey: "cell") } }
    var cellProvider: CellProvider { didSet { d.set(cellProvider.rawValue, forKey: "cxp") } }
    /// Token built into the app from Secrets.xcconfig on Sam's Mac (empty if that file is missing).
    static let builtInToken: String = {
        let t = (Bundle.main.object(forInfoDictionaryKey: "OpenWatersToken") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("$(") ? "" : t
    }()
    /// What the feed uses: a token typed in Settings wins, else the built-in one.
    var cellToken: String { cellAPIKey.isEmpty ? Self.builtInToken : cellAPIKey }
    var cellAPIKey: String { didSet { Keychain.set(cellAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), for: "cxkey") } }   // Keychain, not UserDefaults
    var cellInterval: Int { didSet { d.set(cellInterval, forKey: "cxint") } }   // seconds
    var cellMaxAgeMin: Int { didSet { d.set(cellMaxAgeMin, forKey: "cxage") } }
    var cellMaxShips: Int { didSet { d.set(cellMaxShips, forKey: "cxmax") } }

    // Testing
    var demoMode: Bool { didSet { d.set(demoMode, forKey: "demo") } }

    static let keys = ["hiddenTypes", "lanes", "labels", "depth", "tu", "panup", "ptron", "ptr", "rings", "rset", "clf", "cline",
                       "appear", "wake", "clk", "clkz", "units", "spdu", "timeu", "coord", "clkf12",
                       "ais", "rxp", "rxip", "rxport", "cell", "cxp", "cxint", "cxage", "cxmax"]

    /// Settings file shared between iPads (no saved times, recent ships or API key), like the prototype's Export.
    func exportData() -> Data {
        var s: [String: Any] = [:]
        for k in Self.keys { if let v = d.object(forKey: k) { s[k] = v } }
        let doc: [String: Any] = ["app": "Ship Hunter", "kind": "settings", "v": 1,
                                  "saved": ISO8601DateFormatter().string(from: Date()), "settings": s]
        return (try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// Clears this iPad's settings, applies the file's and reloads the values. Returns false if the file isn't a settings file.
    func importData(_ data: Data) -> Bool {
        guard let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = doc["settings"] as? [String: Any] else { return false }
        for k in Self.keys { d.removeObject(forKey: k) }
        for (k, v) in s where Self.keys.contains(k) { d.set(v, forKey: k) }
        let fresh = AppSettings()
        hiddenTypes = fresh.hiddenTypes; showLanes = fresh.showLanes; showShipNames = fresh.showShipNames
        locateMode = fresh.locateMode; panMode = fresh.panMode; trackVectorOn = fresh.trackVectorOn; trackVectorNM = fresh.trackVectorNM
        ringsOn = fresh.ringsOn; ringSet = fresh.ringSet; courseLineFeature = fresh.courseLineFeature; courseLineOn = fresh.courseLineOn
        appearance = fresh.appearance; keepScreenOn = fresh.keepScreenOn; clockOn = fresh.clockOn; clockZulu = fresh.clockZulu
        distanceUnit = fresh.distanceUnit; speedUnit = fresh.speedUnit; timeFormat = fresh.timeFormat; coordFormat = fresh.coordFormat
        clock12h = fresh.clock12h; aisOn = fresh.aisOn; rxProtocol = fresh.rxProtocol; rxHost = fresh.rxHost; rxPort = fresh.rxPort
        cellOn = fresh.cellOn; cellProvider = fresh.cellProvider; cellInterval = fresh.cellInterval
        cellMaxAgeMin = fresh.cellMaxAgeMin; cellMaxShips = fresh.cellMaxShips
        return true
    }

    init() {
        let d = UserDefaults.standard
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        func s(_ k: String, _ def: String) -> String { d.string(forKey: k) ?? def }
        func i(_ k: String, _ def: Int) -> Int { d.object(forKey: k) as? Int ?? def }
        func x(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }

        // Defaults = Sam's own prototype settings (2026-12-18)
        let hidden = d.stringArray(forKey: "hiddenTypes") ?? [ShipType.fishing.rawValue, ShipType.pleasure.rawValue]
        hiddenTypes = Set(hidden.compactMap(ShipType.init(rawValue:)))
        showLanes = b("lanes", true)
        showShipNames = b("labels", true)
        showDepth = b("depth", true)
        locateMode = LocateMode(rawValue: s("tu", "forward")) ?? .forward
        panMode = PanMode(rawValue: s("panup", "trackup")) ?? .trackUp
        trackVectorOn = b("ptron", true)
        trackVectorNM = x("ptr", 5)
        ringsOn = b("rings", true)
        ringSet = RingSet(rawValue: s("rset", "auto")) ?? .auto
        courseLineFeature = b("clf", true)
        courseLineOn = b("cline", true)
        appearance = Appearance(rawValue: s("appear", "night")) ?? .night
        keepScreenOn = b("wake", true)
        clockOn = b("clk", true)
        clockZulu = b("clkz", false)
        distanceUnit = DistanceUnit(rawValue: s("units", "nm")) ?? .nm
        speedUnit = SpeedUnit(rawValue: s("spdu", "kn")) ?? .kn
        timeFormat = TimeFormat(rawValue: s("timeu", "min")) ?? .minutes
        coordFormat = CoordFormat(rawValue: s("coord", "dms")) ?? .dms
        clock12h = b("clkf12", false)
        aisOn = b("ais", true)
        rxProtocol = RxProtocol(rawValue: s("rxp", "tcp")) ?? .tcp
        rxHost = s("rxip", "192.168.4.1")
        rxPort = i("rxport", 10110)
        cellOn = b("cell", true)
        cellProvider = CellProvider(rawValue: s("cxp", "openwaters")) ?? .openWaters
        // Older builds kept the key in UserDefaults; move it into the Keychain once.
        if let legacy = d.string(forKey: "cxkey"), !legacy.isEmpty, Keychain.get("cxkey").isEmpty {
            Keychain.set(legacy, for: "cxkey")
        }
        d.removeObject(forKey: "cxkey")
        cellAPIKey = Keychain.get("cxkey")
        cellInterval = i("cxint", 30)
        cellMaxAgeMin = i("cxage", 15)
        cellMaxShips = i("cxmax", 400)
        demoMode = b("demo", false)
    }
}

enum LocateMode: String, CaseIterable, Identifiable {
    case forward, centred
    var id: String { rawValue }
    var title: String { self == .forward ? "Forward (Track Up)" : "Centred (Track Up)" }
}
enum PanMode: String, CaseIterable, Identifiable {
    case trackUp = "trackup", northUp = "northup"
    var id: String { rawValue }
    var title: String { self == .trackUp ? "Track Up" : "North Up" }
}
enum RingSet: String, CaseIterable, Identifiable {
    case auto, s2 = "2", s5 = "5", s10 = "10", s20 = "20"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Automatic"
        case .s2: "2 / 4 / 10 nm"
        case .s5: "5 / 10 / 25 nm"
        case .s10: "10 / 20 / 50 nm"
        case .s20: "20 / 40 / 100 nm"
        }
    }
    var rings: [Double]? {
        switch self {
        case .auto: nil
        case .s2: [2, 4, 10]
        case .s5: [5, 10, 25]
        case .s10: [10, 20, 50]
        case .s20: [20, 40, 100]
        }
    }
}
enum Appearance: String, CaseIterable, Identifiable {
    case automatic = "auto", day, night
    var id: String { rawValue }
    var title: String { switch self { case .automatic: "Automatic"; case .day: "Day"; case .night: "Night" } }
}
enum DistanceUnit: String, CaseIterable, Identifiable {
    case nm, km, mi
    var id: String { rawValue }
    var title: String { switch self { case .nm: "Nautical Miles (nm)"; case .km: "Kilometres (km)"; case .mi: "Statute Miles (mi)" } }
    var factor: Double { switch self { case .nm: 1; case .km: 1.852; case .mi: 1.15078 } }
}
enum SpeedUnit: String, CaseIterable, Identifiable {
    case kn, kmh, mph
    var id: String { rawValue }
    var title: String { switch self { case .kn: "Knots (kn)"; case .kmh: "Kilometres per Hour (km/h)"; case .mph: "Miles per Hour (mph)" } }
    var label: String { switch self { case .kn: "kn"; case .kmh: "km/h"; case .mph: "mph" } }
    var factor: Double { switch self { case .kn: 1; case .kmh: 1.852; case .mph: 1.15078 } }
}
enum TimeFormat: String, CaseIterable, Identifiable {
    case hm, hms, minutes = "min"
    var id: String { rawValue }
    var title: String { switch self { case .hm: "H:MM (0:12)"; case .hms: "H:MM:SS (0:12:30)"; case .minutes: "Minutes (12 min)" } }
}
enum CoordFormat: String, CaseIterable, Identifiable {
    case dm, dms, dd, utm
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dm: "DD° MM.MMM′  (49°17.120′N)"
        case .dms: "DD° MM′ SS″  (49°17′07″N)"
        case .dd: "DD.DDDD°  (49.2853°)"
        case .utm: "UTM  (10U 491234E 5459876N)"
        }
    }
}
enum RxProtocol: String, CaseIterable, Identifiable {
    case tcp, udp
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}
enum CellProvider: String, CaseIterable, Identifiable {
    case openWaters = "openwaters", myShipTracking = "mst", datalastic
    var id: String { rawValue }
    var short: String { switch self { case .openWaters: "Open Waters"; case .myShipTracking: "MyShipTracking"; case .datalastic: "Datalastic" } }
    var title: String {
        switch self {
        case .openWaters: "Open Waters"
        case .myShipTracking: "MyShipTracking (Paid)"
        case .datalastic: "Datalastic (Paid)"
        }
    }
}
