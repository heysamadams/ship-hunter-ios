import Foundation

/// The map itself: our own chart of the BC coast in eight files inside the app, so it needs no internet.
/// `chart-style.json` says how they are drawn. How the files are made: MapData/README.md.
enum Chart {
    /// How far the map zooms in. Lines and names stay sharp all the way.
    static let zoomRange = 4.0...18.0

    /// The map data's licences ask for these credits. The info button on the map shows them, with the links in `sources`.
    static let credits = """
        Map © OpenStreetMap contributors. Depths and island names contain information licensed under the Open Government \
        Licence – Canada; U.S. depths from NOAA, U.S. island names from the USGS. Lights and lit buoys contain information \
        published by the Canadian Coast Guard and Department of Fisheries and Oceans, licensed under the Canadian Coast Guard \
        Open Information Licence: List of Lights, Buoys and Fog Signals, Pacific Coast, 2026 Edition, corrected to December \
        2026. The original is free to download from the Canadian \
        Coast Guard and NOTMAR websites. Ship anchorages are from lists by the Pacific Pilotage Authority, the Vancouver \
        Fraser, Nanaimo and Prince Rupert port authorities and the Royal Canadian Navy, and pilot boarding stations from the \
        Pacific Pilotage Authority and the Canadian Hydrographic Service. None of them endorses this app. The pilot stations \
        RSZ, REZ and PTS, and the lines to Prince Rupert, are estimates from ship tracks by Open Waters AIS. The mid-channel corridor \
        to Kitimat is traced from the pictures in the British Columbia North Coast Waterway Management Guidelines of November \
        2024. Airspace is drawn from Transport Canada's Designated \
        Airspace Handbook, published by NAV CANADA, and from FAA data, both of December 24, 2026. It is not an official copy, and \
        neither endorses it. Wind and waves: Data Source: Environment and Climate Change Canada. Airport weather is from the U.S. National Weather Service's Aviation Weather Center. The map, its depths, airspace and waypoints are not for navigation.
        """

    /// The licences behind them, the same as in the map files' own credits.
    static let sources: [(name: String, url: URL)] = [
        ("© OpenStreetMap Contributors", "https://www.openstreetmap.org/copyright"),
        ("Open Government Licence – Canada: Depths, Island Names", "https://open.canada.ca/en/open-government-licence-canada"),
        ("Canadian Coast Guard Open Information Licence: Lights, Buoys", "https://www.canada.ca/en/canadian-coast-guard/corporate/publications/open-information-licence.html"),
        ("NOAA: U.S. Depths", "https://www.ncei.noaa.gov/"),
        ("Terrain Tiles: Mountains", "https://github.com/tilezen/joerd/blob/master/docs/attribution.md"),
        ("Environment and Climate Change Canada: Wind and Waves", "https://eccc-msc.github.io/open-data/licence/readme_en/"),
        ("U.S. Aviation Weather Center: METARs", "https://aviationweather.gov/data/api/"),
        ("NAV CANADA: Airspace", "https://www.navcanada.ca"),
        ("Open Waters AIS: Ship Tracks", "https://openwaters.io/ais/"),
    ].compactMap { name, link in URL(string: link).map { (name, $0) } }

    /// MapLibre needs full addresses for the files, and they change with every install, so fill them in at launch.
    static let styleURL: URL? = {
        guard let source = Bundle.main.url(forResource: "chart-style", withExtension: "json"),
              let style = try? String(contentsOf: source, encoding: .utf8),
              let folder = Bundle.main.resourceURL?.absoluteString else { return nil }
        let ready = FileManager.default.temporaryDirectory.appendingPathComponent("chart-style.json")
        do {
            try style.replacingOccurrences(of: "{app}/", with: folder.hasSuffix("/") ? folder : folder + "/")
                .write(to: ready, atomically: true, encoding: .utf8)
        } catch { return nil }
        return ready
    }()

    /// What each switch in Settings › Map shows and hides. The helicopter boarding station NTS has none, so it always shows (Sam).
    static let laneLayers = ["laneZones", "laneEdges", "laneArrows"]
    /// Our own lines to Prince Rupert, from real ship tracks, have their own switch (Sam).
    static let rupertRouteLayers = ["shipRoutes"]
    /// The guidelines' corridor from NTS to Kitimat has its own switch (Sam).
    static let corridorLayers = ["corridorZones", "corridorEdges"]
    static let seamarkLayers = ["marinas", "anchorages", "anchorageNames", "beacons", "buoys", "buoyNames", "lights", "lighthouseNames", "flares", "hazards"]
    static let pilotStationLayers = ["pilotStations", "pilotStationNames"]
    static let airspaceLayers = ["airspaceZones", "airspaceZonesE", "airspaceZoneNames",
                                 "airspaceRestricted", "airspaceRestrictedArea", "airspaceDanger", "airspaceRestrictedNames",
                                 "airspaceAdvisory", "airspaceAdvisoryArea", "airspaceAdvisoryNames"]
    /// Aviation waypoints near a shipping lane, and the rest. Each has its symbol and its name in one layer.
    static let laneWaypointLayer = "waypointsLane", otherWaypointLayer = "waypointsOther"
    /// Layers of dark symbols, and their light twins that take over on the night map.
    static let nightSymbols = ["lights": "lightsNight", "hazards": "hazardsNight"]
    static let depthLayers = ["depthShade50", "depthShade20", "depthLines", "depthNames"]
    /// How strong the shading of water under 50 m and under 20 m is; the seabed shading below it shows through.
    /// The 20 m one lies on top of the 50 m one. Deeper water has none (Sam). The land is green with grey towns at night
    /// only, over the mountain shading; by day those two layers are clear.
    static let shadeOpacity: [String: (day: Double, night: Double)] = ["depthShade50": (day: 0.23, night: 0.46),
                                                                      "depthShade20": (day: 0.26, night: 0.82),
                                                                      "landGreen": (day: 0, night: 0.6),
                                                                      "landTowns": (day: 0, night: 0.85)]
    static let reliefLayers = ["sea", "landRelief"]
    /// The night look of the two pictures: the day ones dimmed, with a little more colour, so the blues keep their order
    /// and the seabed is lit from the same side as by day (Sam).
    static let reliefNight: [String: (brightness: Double, saturation: Double)] = ["sea": (brightness: 0.237, saturation: 0.734),
                                                                                 "landRelief": (brightness: 0.115, saturation: 0.684)]

    /// Day and night colour of each layer; `halo` is the soft edge around names. The water's night ones are the
    /// day ones dimmed like the sea picture (`reliefNight`).
    struct Paint { var layer, day, night: String; var haloDay = "", haloNight = "" }
    static let paints: [Paint] = [
        Paint(layer: "bg", day: "#BAD4EF", night: "#1D3349"),
        Paint(layer: "earth", day: "#F1EDE1", night: "#1D1B17"),
        Paint(layer: "landGreen", day: "#042824", night: "#042824"),
        Paint(layer: "landTowns", day: "#21222B", night: "#21222B"),
        Paint(layer: "lakes", day: "#C7DFF4", night: "#1D3349"),
        Paint(layer: "coast", day: "#8FAAC0", night: "#5B6C7A"),
        Paint(layer: "piers", day: "#D9D4C8", night: "#2E3743"),
        Paint(layer: "ferries", day: "#7E93A6", night: "#576069"),
        Paint(layer: "major", day: "#F3DDCF", night: "#2E3743"),
        Paint(layer: "streets", day: "#F3DDCF", night: "#2E3743"),
        Paint(layer: "highways", day: "#F6CDBE", night: "#3C4757"),
        Paint(layer: "depthShade50", day: "#0060E0", night: "#010A2F"),
        Paint(layer: "depthShade20", day: "#003CC0", night: "#00061C"),
        Paint(layer: "depthLines", day: "#2F6EA8", night: "#466484"),
        Paint(layer: "depthNames", day: "#2F6EA8", night: "#8EC3F0", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "laneZones", day: "#C295FC", night: "#A379CE"),
        Paint(layer: "laneEdges", day: "#BE86FF", night: "#A379CE"),
        Paint(layer: "corridorZones", day: "#C295FC", night: "#A379CE"),
        Paint(layer: "corridorEdges", day: "#BE86FF", night: "#A379CE"),
        Paint(layer: "shipRoutes", day: "#BE86FF", night: "#A379CE"),
        Paint(layer: "airspaceZones", day: "#1F5FBF", night: "#6FB4FF"),
        Paint(layer: "airspaceZonesE", day: "#1F5FBF", night: "#6FB4FF"),
        Paint(layer: "airspaceZoneNames", day: "#1F5FBF", night: "#6FB4FF", haloDay: "#EAF2FA", haloNight: "#16202B"),
        Paint(layer: "airspaceRestricted", day: "#D0281E", night: "#FF7A70"),
        Paint(layer: "airspaceRestrictedArea", day: "#D0281E", night: "#FF7A70"),
        Paint(layer: "airspaceDanger", day: "#D0281E", night: "#FF7A70"),
        Paint(layer: "airspaceRestrictedNames", day: "#D0281E", night: "#FF7A70", haloDay: "#EAF2FA", haloNight: "#16202B"),
        Paint(layer: "airspaceAdvisory", day: "#B86A00", night: "#F5B04A"),
        Paint(layer: "airspaceAdvisoryArea", day: "#B86A00", night: "#F5B04A"),
        Paint(layer: "airspaceAdvisoryNames", day: "#B86A00", night: "#F5B04A", haloDay: "#EAF2FA", haloNight: "#16202B"),
        Paint(layer: "waypointsOther", day: "#00695C", night: "#5FE0CC", haloDay: "#EAF2FA", haloNight: "#16202B"),
        Paint(layer: "waypointsLane", day: "#00695C", night: "#5FE0CC", haloDay: "#EAF2FA", haloNight: "#16202B"),
        Paint(layer: "boarding", day: "#BE86FF", night: "#A379CE"),
        Paint(layer: "pilotStations", day: "#BE86FF", night: "#A379CE"),
        Paint(layer: "pilotStationNames", day: "#8B4FD0", night: "#C8A2F0", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "boardingName", day: "#8B4FD0", night: "#C8A2F0", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "anchorageNames", day: "#8B4FD0", night: "#C8A2F0", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "lighthouseNames", day: "#4A4F57", night: "#C9CED6", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "buoyNames", day: "#4A4F57", night: "#C9CED6", haloDay: "#D3E5F5", haloNight: "#1B2836"),
        Paint(layer: "seaNames", day: "#5C86AE", night: "#7F9BB5", haloDay: "#CFE2F4", haloNight: "#1B232C"),
        Paint(layer: "islandNames", day: "#6E7276", night: "#8C8F91", haloDay: "#F7F5EE", haloNight: "#0F1D20"),
        Paint(layer: "moreIslandNames", day: "#6E7276", night: "#8C8F91", haloDay: "#F7F5EE", haloNight: "#0F1D20"),
        Paint(layer: "placeNames", day: "#6E7276", night: "#9A9DA0", haloDay: "#F7F5EE", haloNight: "#0F1D20"),
    ]
}
