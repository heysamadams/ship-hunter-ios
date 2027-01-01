import Foundation
import Observation

/// All user settings. Keys match the web prototype's localStorage names (without "sh_"),
/// so an exported prototype settings file can be imported later.
@Observable
final class AppSettings {
    private let d = UserDefaults.standard

    // Ship types shown on the map
    var hiddenTypes: Set<ShipType> { didSet { d.set(hiddenTypes.map(\.rawValue), forKey: "hiddenTypes") } }
    /// The ship list's own choice of types, kept until it's changed there (Sam). It doesn't change the map.
    var hiddenInList: Set<ShipType> { didSet { d.set(hiddenInList.map(\.rawValue), forKey: "listhidden") } }

    // Map
    var showLanes: Bool { didSet { d.set(showLanes, forKey: "lanes") } }
    /// Our own purple lines from NTS and TPL to Prince Rupert (Sam).
    var showRupertRoutes: Bool { didSet { d.set(showRupertRoutes, forKey: "rupertroutes") } }
    /// The mid-channel corridor from NTS to Kitimat, named as in the North Coast Waterway Management Guidelines (Sam).
    var showCorridor: Bool { didSet { d.set(showCorridor, forKey: "corridor") } }
    /// Buoys, lights, marinas, anchorages, rocks and wrecks. (Not "marks": that key holds the saved times.)
    var showSeamarks: Bool { didSet { d.set(showSeamarks, forKey: "seamarks") } }
    /// Where the pilot boats meet the ships. The helicopter's station NTS always shows (Sam).
    var showPilotStations: Bool { didSet { d.set(showPilotStations, forKey: "pilots") } }
    /// Control zones, restricted and advisory areas. Off until it's switched on (Sam).
    var showAirspace: Bool { didSet { d.set(showAirspace, forKey: "airspace") } }
    /// Aviation waypoints: none, only those within 1.5 nm of a shipping lane, or all over water, islands and the shore. Off to start with (Sam).
    var waypoints: WaypointChoice { didSet { d.set(waypoints.rawValue, forKey: "wayptset") } }
    var showShipNames: Bool { didSet { d.set(showShipNames, forKey: "labels") } }
    var bigShipNames: Bool { didSet { d.set(bigShipNames, forKey: "bignames") } }
    /// How far ahead the ships' track vectors reach, in minutes: SEAiq's own choices (Sam). 1440 = 1 day.
    static let shipVectorChoices = [1, 3, 6, 12, 60, 1440]
    /// A switch and a length, like the helicopter's (Sam).
    var shipVectorOn: Bool { didSet { saveVectors() } }
    var shipVectorMin: Int { didSet { saveVectors() } }
    /// The selected ship's own length, or the same as all ships (Sam).
    static let sameAsAllShips = -1
    var selectedVectorOn: Bool { didSet { saveVectors() } }
    var selectedVectorMin: Int { didSet { saveVectors() } }
    /// 0 is off, as in build 44, so its settings carry over. The length is kept apart, for when the switch goes on again.
    private func saveVectors() {
        d.set(shipVectorOn ? shipVectorMin : 0, forKey: "shipvec"); d.set(shipVectorMin, forKey: "shipveclen")
        d.set(selectedVectorOn ? selectedVectorMin : 0, forKey: "selvec"); d.set(selectedVectorMin, forKey: "selveclen")
    }
    /// The length a ship is drawn with, in minutes; 0 = no vector.
    func vectorMinutes(selected: Bool) -> Int {
        if selected && !selectedVectorOn { return 0 }
        if selected && selectedVectorMin != Self.sameAsAllShips { return selectedVectorMin }
        return shipVectorOn ? shipVectorMin : 0
    }
    static func vectorTitle(_ min: Int) -> String {
        switch min {
        case sameAsAllShips: "Same as All Ships"
        case 1440: "1 Day"
        default: "\(min) min"
        }
    }
    /// The distance rings' tags and the two-finger measure.
    var bigMapText: Bool { didSet { d.set(bigMapText, forKey: "bigtext") } }
    var showDepth: Bool { didSet { d.set(showDepth, forKey: "depth") } }
    var oldAfterMin: Int { didSet { d.set(oldAfterMin, forKey: "oldmin"); Ship.oldAfter = Double(oldAfterMin) * 60 } }

    // Weather: the wind at Environment Canada's stations and the airports, each kind with its own switch (Sam)
    var showWeather: Bool { didSet { d.set(showWeather, forKey: "weather") } }
    var weatherLighthouses: Bool { didSet { d.set(weatherLighthouses, forKey: "wxlight") } }
    var weatherBuoys: Bool { didSet { d.set(weatherBuoys, forKey: "wxbuoy") } }
    var weatherAirports: Bool { didSet { d.set(weatherAirports, forKey: "wxairport") } }
    var weatherLand: Bool { didSet { d.set(weatherLand, forKey: "wxland") } }
    /// The arrows coloured by wind speed. Off, they are all one colour (Sam).
    var weatherColours: Bool { didSet { d.set(weatherColours, forKey: "wxcolour") } }
    /// What the map shows and the app fetches.
    var weatherKinds: Set<WindStation.Kind> {
        guard showWeather else { return [] }
        return Set([(WindStation.Kind.lighthouse, weatherLighthouses), (.buoy, weatherBuoys), (.airport, weatherAirports), (.land, weatherLand)].filter(\.1).map(\.0))
    }

    // Helicopter
    /// Picked by hand on each iPad. Not in `keys`: a settings file from the other helicopter must not change it.
    var tailNumber: TailNumber { didSet { d.set(tailNumber.rawValue, forKey: "tail") } }
    var locateMode: LocateMode { didSet { d.set(locateMode.rawValue, forKey: "tu") } }
    var panMode: PanMode { didSet { d.set(panMode.rawValue, forKey: "panup") } }
    var trackVectorOn: Bool { didSet { d.set(trackVectorOn, forKey: "ptron") } }
    var trackVectorNM: Double { didSet { d.set(trackVectorNM, forKey: "ptr") } }
    var ringsOn: Bool { didSet { d.set(ringsOn, forKey: "rings") } }
    var ringSet: RingSet { didSet { d.set(ringSet.rawValue, forKey: "rset") } }
    // Breadcrumb trails: the helicopter's always, a ship's while it is selected (Sam)
    var shipTrailOn: Bool { didSet { d.set(shipTrailOn, forKey: "trship") } }
    var heliTrailOn: Bool { didSet { d.set(heliTrailOn, forKey: "trheli") } }
    /// Each of the helicopter's breadcrumbs clears after this many hours: 1, 2, 4 or 6 (Sam). They can be cleared early on the map.
    var heliTrailHours: Int { didSet { d.set(heliTrailHours, forKey: "trhclr") } }
    /// How far back the ship's go: 3, 6, 12, 18 or 24 hours (Sam).
    static let shipTrailChoices = [3, 6, 12, 18, 24]
    var trailHours: Int { didSet { d.set(trailHours, forKey: "trhrs") } }

    // Display
    var appearance: Appearance { didSet { d.set(appearance.rawValue, forKey: "appear") } }
    var keepScreenOn: Bool { didSet { d.set(keepScreenOn, forKey: "wake") } }
    /// Shows the clock in place of the tail number. New key, not the prototype's "clk": that one was on by default
    /// and would hide the tail number on iPads that already have it saved.
    var clockOn: Bool { didSet { d.set(clockOn, forKey: "clktop") } }
    var clockZulu: Bool { didSet { d.set(clockZulu, forKey: "clkz") } }
    var scratchpadOn: Bool { didSet { d.set(scratchpadOn, forKey: "pad") } }
    /// The timer row and the flight log in gPad. What was logged is in FlightLog.
    var flightTimerOn: Bool { didSet { d.set(flightTimerOn, forKey: "ftimer") } }
    var logCloudOn: Bool { didSet { d.set(logCloudOn, forKey: "logcloud") } }     // the flight log on all of Sam's devices
    /// gPad shows the flight log instead of the writing, and opens on the one used last, also after a restart (Sam). Not a choice in
    /// Settings, so it isn't in `keys`. Without the flight log gPad only has the writing.
    var padShowsLog: Bool { didSet { d.set(padShowsLog, forKey: "padlog") } }
    /// "Matt's Magenta": a thin outline around the Direct-To box in the colour of the course line, which runs straight to the ship too.
    var mattsMagenta: Bool { didSet { d.set(mattsMagenta, forKey: "mattmag") } }
    /// "Gluten-Free": a joke (Sam). On, the loading screen has a gluten-free symbol in its bottom right corner, and Breadcrumbs in Settings is called Gluten-Free Breadcrumbs. On the map the helicopter's are a dashed line in the colour of toast (Sam).
    var glutenFree: Bool { didSet { d.set(glutenFree, forKey: "glutenfree") } }
    /// The helicopter's breadcrumbs in Settings.
    var heliCrumbsName: String { glutenFree ? "Gluten-Free Breadcrumbs" : "Helicopter Breadcrumbs" }

    // Selected ship (the bottom panel)
    /// Settings › Selected Ship: the true headings are always there. Off, it shows magnetic only, and a swipe up adds true (Sam).
    /// Called "North Storm" at first. The key keeps that name, so an iPad that has it on keeps it on.
    var showTrueHeadings: Bool { didSet { d.set(showTrueHeadings, forKey: "northstorm") } }
    var showShipStatus: Bool { didSet { d.set(showShipStatus, forKey: "shipstat") } }
    var showShipRoute: Bool { didSet { d.set(showShipRoute, forKey: "shipdest") } }

    // Units
    var distanceUnit: DistanceUnit { didSet { d.set(distanceUnit.rawValue, forKey: "units") } }
    var speedUnit: SpeedUnit { didSet { d.set(speedUnit.rawValue, forKey: "spdu") } }
    /// Knots the two-finger measure's time is worked out with when no moving ship is selected (Sam). Ships' speeds, then the helicopter's.
    var measureSpeed: Int { didSet { d.set(measureSpeed, forKey: "measspd") } }
    static let measureSpeeds: [Int] = [5, 8, 10, 12, 13, 120, 130]
    func measureSpeedTitle(_ kn: Int) -> String { String(format: "%.0f ", Double(kn) * speedUnit.factor) + speedUnit.label }
    var timeFormat: TimeFormat { didSet { d.set(timeFormat.rawValue, forKey: "timeu") } }
    var coordFormat: CoordFormat { didSet { d.set(coordFormat.rawValue, forKey: "coord") } }
    var clock12h: Bool { didSet { d.set(clock12h, forKey: "clkf12") } }

    // Receiver
    var aisOn: Bool { didSet { d.set(aisOn, forKey: "ais") } }
    var rxProtocol: RxProtocol { didSet { d.set(rxProtocol.rawValue, forKey: "rxp") } }
    var rxHost: String { didSet { d.set(rxHost, forKey: "rxip") } }
    var rxPort: Int { didSet { d.set(rxPort, forKey: "rxport") } }
    /// Keep receiving ships from the hunter (not CELL) and recording the helicopter's trail while another app is open or the screen is locked. Off by default (uses more battery).
    var backgroundOn: Bool { didSet { d.set(backgroundOn, forKey: "bg") } }

    // Cellular AIS
    var cellOn: Bool { didSet { d.set(cellOn, forKey: "cell") } }
    /// Token built into the app from Secrets.xcconfig on Sam's Mac (empty if that file is missing).
    static let builtInToken: String = {
        let t = (Bundle.main.object(forInfoDictionaryKey: "OpenWatersToken") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("$(") ? "" : t
    }()
    /// What the feed uses: a token typed in Settings wins, else the built-in one.
    var cellToken: String { cellAPIKey.isEmpty ? Self.builtInToken : cellAPIKey }
    var cellAPIKey: String { didSet { Keychain.set(cellAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), for: "cxkey") } }   // Keychain, not UserDefaults
    var cellMaxAgeMin: Int { didSet { d.set(cellMaxAgeMin, forKey: "cxage") } }
    var cellMaxShips: Int { didSet { d.set(cellMaxShips, forKey: "cxmax2") } }

    static let keys = ["hiddenTypes", "listhidden", "clktop", "mattmag", "glutenfree", "oldmin", "lanes", "rupertroutes", "corridor", "seamarks", "pilots", "airspace", "wayptset", "waypts", "lanewaypts", "labels", "bignames", "shipvec", "shipveclen", "selvec", "selveclen", "bigtext", "depth", "weather", "wxlight", "wxbuoy", "wxairport", "wxland", "wxcolour", "northstorm", "shipstat", "shipdest", "tu", "panup", "ptron", "ptr", "rings", "rset", "trship", "trheli", "trhclr", "trhrs",
                       "appear", "wake", "clk", "clkz", "pad", "units", "spdu", "measspd", "timeu", "coord", "clkf12",
                       "ais", "rxp", "rxip", "rxport", "bg", "cell", "cxage", "cxmax2", "ftimer", "logcloud"]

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
        let file = s.filter { Self.keys.contains($0.key) && !($0.value is NSNull) }     // iOS can't save a null: the app would stop
        for (k, v) in file { d.set(v, forKey: k) }
        reload()
        // As in restoreDefaults: what the file leaves out stays a default, not a choice made here.
        for k in Self.keys where file[k] == nil { d.removeObject(forKey: k) }
        return true
    }

    /// Every setting back to its default. The tail number and API token belong to this iPad and stay, as with an import.
    func restoreDefaults() {
        for k in Self.keys { d.removeObject(forKey: k) }
        reload()
        // Reloading saved each default as if it had been picked here. Clear them again, so later defaults still reach this iPad.
        for k in Self.keys { d.removeObject(forKey: k) }
    }

    /// Takes every value over from what's saved, so the app follows without a restart.
    private func reload() {
        let fresh = AppSettings()
        hiddenTypes = fresh.hiddenTypes; hiddenInList = fresh.hiddenInList; showLanes = fresh.showLanes; showRupertRoutes = fresh.showRupertRoutes; showCorridor = fresh.showCorridor; showSeamarks = fresh.showSeamarks
        showPilotStations = fresh.showPilotStations; showAirspace = fresh.showAirspace
        waypoints = fresh.waypoints
        showShipNames = fresh.showShipNames; bigShipNames = fresh.bigShipNames; shipVectorOn = fresh.shipVectorOn; shipVectorMin = fresh.shipVectorMin
        selectedVectorOn = fresh.selectedVectorOn; selectedVectorMin = fresh.selectedVectorMin; bigMapText = fresh.bigMapText; showDepth = fresh.showDepth
        showWeather = fresh.showWeather; weatherLighthouses = fresh.weatherLighthouses; weatherBuoys = fresh.weatherBuoys; weatherAirports = fresh.weatherAirports; weatherLand = fresh.weatherLand; weatherColours = fresh.weatherColours
        showTrueHeadings = fresh.showTrueHeadings; showShipStatus = fresh.showShipStatus; showShipRoute = fresh.showShipRoute
        oldAfterMin = fresh.oldAfterMin
        locateMode = fresh.locateMode; panMode = fresh.panMode; trackVectorOn = fresh.trackVectorOn; trackVectorNM = fresh.trackVectorNM
        ringsOn = fresh.ringsOn; ringSet = fresh.ringSet
        shipTrailOn = fresh.shipTrailOn; heliTrailOn = fresh.heliTrailOn; trailHours = fresh.trailHours; heliTrailHours = fresh.heliTrailHours
        appearance = fresh.appearance; keepScreenOn = fresh.keepScreenOn; clockOn = fresh.clockOn; clockZulu = fresh.clockZulu
        scratchpadOn = fresh.scratchpadOn; flightTimerOn = fresh.flightTimerOn; logCloudOn = fresh.logCloudOn; mattsMagenta = fresh.mattsMagenta; glutenFree = fresh.glutenFree
        distanceUnit = fresh.distanceUnit; speedUnit = fresh.speedUnit; measureSpeed = fresh.measureSpeed; timeFormat = fresh.timeFormat; coordFormat = fresh.coordFormat
        clock12h = fresh.clock12h; aisOn = fresh.aisOn; rxProtocol = fresh.rxProtocol; rxHost = fresh.rxHost; rxPort = fresh.rxPort
        backgroundOn = fresh.backgroundOn
        cellOn = fresh.cellOn
        cellMaxAgeMin = fresh.cellMaxAgeMin; cellMaxShips = fresh.cellMaxShips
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
        hiddenInList = Set((d.stringArray(forKey: "listhidden") ?? []).compactMap(ShipType.init(rawValue:)))
        showLanes = b("lanes", true)
        showRupertRoutes = b("rupertroutes", true)     // this and the corridor start on for everyone (Sam), also where Shipping Lanes is off
        showCorridor = b("corridor", true)
        // They used to share the lanes' switch: an iPad that hid both keeps them hidden. Only looked at once, or switching the lanes off
        // would hide the buoys too the next time the app opens.
        if !b("marksapart", false) {
            if d.object(forKey: "seamarks") == nil, !b("lanes", true) { d.set(false, forKey: "seamarks") }
            d.set(true, forKey: "marksapart")
        }
        showSeamarks = b("seamarks", true)
        showPilotStations = b("pilots", true)
        showAirspace = b("airspace", false)
        // Build 39 had two switches. What they were set to carries over, also from a settings file.
        waypoints = WaypointChoice(rawValue: s("wayptset", "")) ?? (b("waypts", false) ? .all : b("lanewaypts", false) ? .lanes : .off)
        showShipNames = b("labels", true)
        bigShipNames = b("bignames", false)
        let vec = i("shipvec", 6), selVec = i("selvec", Self.sameAsAllShips)     // 6 minutes is what it always was
        let len = vec == 0 ? i("shipveclen", 6) : vec, selLen = selVec == 0 ? i("selveclen", Self.sameAsAllShips) : selVec
        shipVectorOn = vec != 0
        shipVectorMin = Self.shipVectorChoices.contains(len) ? len : 6
        selectedVectorOn = selVec != 0
        selectedVectorMin = Self.shipVectorChoices.contains(selLen) ? selLen : Self.sameAsAllShips
        bigMapText = b("bigtext", false)
        for k in ["clf", "cline"] { d.removeObject(forKey: k) }   // the course line could be switched off until build 43; now it always shows (Sam)
        d.removeObject(forKey: "bigpills")   // builds 39 and 40: Bigger Badges could be switched off; now the badges are always bigger (Sam)
        showTrueHeadings = b("northstorm", true)     // on to start with (Sam)
        showShipStatus = b("shipstat", Device.phone)     // on the iPhone, as Sam saw it drawn
        showShipRoute = b("shipdest", Device.phone)
        showDepth = b("depth", true)
        showWeather = b("weather", true)
        weatherLighthouses = b("wxlight", true)
        weatherBuoys = b("wxbuoy", true)
        weatherAirports = b("wxairport", true)
        weatherLand = b("wxland", true)
        weatherColours = b("wxcolour", false)
        oldAfterMin = i("oldmin", 10)
        tailNumber = TailNumber(rawValue: s("tail", "")) ?? .gtvv
        locateMode = LocateMode(rawValue: s("tu", "forward")) ?? .forward
        panMode = PanMode(rawValue: s("panup", "trackup")) ?? .trackUp
        trackVectorOn = b("ptron", true)
        trackVectorNM = x("ptr", 5)
        ringsOn = b("rings", true)
        ringSet = RingSet(rawValue: s("rset", "auto")) ?? .auto
        shipTrailOn = b("trship", false)     // both breadcrumbs start switched off (Sam)
        heliTrailOn = b("trheli", false)
        trailHours = Self.shipTrailChoices.contains(i("trhrs", 12)) ? i("trhrs", 12) : 12     // 12 to start with (Sam); earlier test builds had 2
        heliTrailHours = i("trhclr", 4)     // 4 to start with (Sam)
        appearance = Appearance(rawValue: s("appear", "night")) ?? .night
        keepScreenOn = b("wake", true)
        clockOn = b("clktop", false)
        clockZulu = b("clkz", false)
        scratchpadOn = b("pad", Device.phone)     // the iPhone is for checking the flight log (Sam), so its pencil is there from the start
        flightTimerOn = b("ftimer", Device.phone)
        logCloudOn = b("logcloud", true)
        padShowsLog = b("padlog", true)
        d.removeObject(forKey: "padlogfirst")   // build 39: the order of Write and Log could be changed
        mattsMagenta = b("mattmag", false)
        glutenFree = b("glutenfree", false)
        distanceUnit = DistanceUnit(rawValue: s("units", "nm")) ?? .nm
        speedUnit = SpeedUnit(rawValue: s("spdu", "kn")) ?? .kn
        let ms = i("measspd", 10)      // 10 kn is what it always was
        measureSpeed = Self.measureSpeeds.contains(ms) ? ms : 10
        timeFormat = TimeFormat(rawValue: s("timeu", "min")) ?? .minutes
        coordFormat = CoordFormat(rawValue: s("coord", "dms")) ?? .dms
        clock12h = b("clkf12", false)
        aisOn = b("ais", true)
        rxProtocol = RxProtocol(rawValue: s("rxp", "tcp")) ?? .tcp
        rxHost = s("rxip", "192.168.4.1")
        rxPort = i("rxport", 10110)
        backgroundOn = b("bg", false)
        cellOn = b("cell", true)
        d.removeObject(forKey: "cxp")   // provider choice removed: Open Waters only (Sam, 2026-12-20)
        // Older builds kept the key in UserDefaults; move it into the Keychain once.
        if let legacy = d.string(forKey: "cxkey"), !legacy.isEmpty, Keychain.get("cxkey").isEmpty {
            Keychain.set(legacy, for: "cxkey")
        }
        d.removeObject(forKey: "cxkey")
        cellAPIKey = Keychain.get("cxkey")
        d.removeObject(forKey: "cxint")   // polling interval removed: CELL is a live stream now
        cellMaxAgeMin = i("cxage", 15)
        // 400 was too few: Vancouver has 1,000+ ships within 50 nm, and 140 within 4 nm of English Bay
        // alone (Open Waters, 2026-12-25). New key so iPads on the old 400 move up to 2,000.
        d.removeObject(forKey: "cxmax")
        cellMaxShips = i("cxmax2", 2000)
        d.removeObject(forKey: "demo")     // Demo Flight, a switch until build 44 (Sam: remove it)
        Ship.oldAfter = Double(oldAfterMin) * 60
    }
}

enum TailNumber: String, CaseIterable, Identifiable {
    case gtvv = "C-GTVV", gtvd = "C-GTVD"
    var id: String { rawValue }

    /// The helicopter a hunter says it's in: "$PSHOK,GTVV*70" or "$PSHOK,GTVD*62". Nil for a tail number we don't know, for the plain line,
    /// and for one that came damaged or without its checksum.
    init?(hunterLine line: String) {
        guard line.hasPrefix("$PSHOK,"), let star = line.lastIndex(of: "*"), AISDecoder.checksumOK(line) else { return nil }
        self.init(rawValue: "C-" + line[..<star].dropFirst("$PSHOK,".count))
    }
    /// What a hunter says that doesn't know its helicopter.
    static let plainHunterLine = "$PSHOK*4F"
    /// The spare hunter, which can be in either helicopter: the app asks which one (Sam).
    static let spareHunterLine = "$PSHOK,SPARE*36"
}
enum WaypointChoice: String, CaseIterable, Identifiable {
    case off, lanes, all
    var id: String { rawValue }
    var title: String { switch self { case .off: "Off"; case .lanes: "Shipping Lanes"; case .all: "All" } }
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
