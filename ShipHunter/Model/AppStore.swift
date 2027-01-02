import Foundation
import SwiftUI
import CoreLocation
import Observation

struct LogEntry: Identifiable {
    let id = UUID()
    let time: Date
    let source: Source
    let mmsi: Int
    let name: String
    let coord: CLLocationCoordinate2D?
    let sog: Double?
    let cog: Double?
    let raw: String
}

/// The pilot station picked for a ship, whose time shows in the ship panel.
struct StationPick: Codable { var ship: Int; var station: String }

/// A pilot station tapped on the map, and where: the button to go Direct-To it shows there.
struct StationTap: Equatable {
    let station: PilotStation, at: CGPoint
    static func == (a: StationTap, b: StationTap) -> Bool { a.station.code == b.station.code && a.at == b.at }
}

struct SavedTime: Identifiable, Codable {
    var id = UUID()
    var time: Date
    var lat: Double
    var lon: Double
    var coord: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

enum Screen { case map, ships, settings }

/// How long to leave Open Waters alone after a request failed: 10 seconds, doubled each time, 5 minutes at most.
/// It shuts out an app that keeps asking after a refusal, for longer each time.
struct RetryPause {
    private(set) var seconds = 0.0
    private var until = Date.distantPast
    var over: Bool { Date() >= until }
    mutating func failed() {
        seconds = min(max(10, seconds * 2), 300)
        until = Date().addingTimeInterval(seconds)
    }
}

@MainActor
@Observable
final class AppStore {
    let settings = AppSettings()
    let scratchpad = Scratchpad()
    private(set) var flightTimer: FlightTimer      // with the flight log
    let logCloud: LogCloud

    // Live data
    var ships: [Int: Ship] = [:]
    var me: OwnShip?
    var receiverState: ReceiverClient.State = .off
    var cellStatus = "Off"
    /// Open Waters credit line per source kind; only sources of CELL ships being shown are credited
    /// (https://openwaters.io/ais/faq/license/).
    var cellCreditByKind: [String: String] = [:]
    var cellCredits: [String] {
        let kinds = Set(ships.values.compactMap { $0.source == .cell ? $0.cellSource : nil })
            .union(ships.values.compactMap(\.nameSource))
            .union(shipList.open ? shipList.sources : [])
            .union(settings.shipTrailOn && shipHistory?.mmsi == selectedID ? shipHistory?.kinds ?? [] : [])
        // A source heard on the stream before a snapshot named its licence still gets credited.
        return Array(Set(kinds.map { cellCreditByKind[$0] ?? "Open Waters AIS (https://openwaters.io/ais/)" })).sorted()
    }
    var showDataSources = false
    var cellFeedName: String { "Raw AIS" }
    var rxDiag = RxDiag()            // receiver (Pico) counters for Settings → AIS Connections → Ship Hunter Connection → Diagnostics
    var cellDiag = CellDiag()        // copied from the stream once a second for the Diagnostics page
    var cellStreamLimit = 0          // streams the token allows at once (from Open Waters' welcome), 0 = unknown
    var cellAreaLimit = 0.0          // square degrees the token allows
    var measure: Measure?      // two-finger measure, until the next tap
    var mapTick = 0            // bumped while the map moves, so overlays drawn in SwiftUI follow it
    var cellUpdated: Date?
    var tick = Date()          // drives once-a-second redraws (ages, clock)

    /// The tail number the connected hunter gives. Nil without a hunter, or with one that doesn't know its helicopter.
    private(set) var hunterTail: TailNumber?
    private var tailByHand = false
    /// The connected hunter is the spare one. The app asks once which helicopter it's in, and remembers it, also after a restart,
    /// until another hunter is heard (Sam).
    private(set) var spareHunter = false
    private var sparePicked = UserDefaults.standard.bool(forKey: "sparepicked") { didSet { UserDefaults.standard.set(sparePicked, forKey: "sparepicked") } }
    private var askLater = false      // the question's X, until the app is opened again
    var asksTail: Bool { tailJustPicked != nil || (spareHunter && !sparePicked && !askLater) }
    var tailJustPicked: TailNumber?   // tapped in the question, which stays a moment longer to show it in blue (Sam)

    // UI state
    var loading = true            // the loading screen covers the map
    @ObservationIgnored let opened = Date()
    @ObservationIgnored var mapDrawn = false
    var screen: Screen = .map
    var selectedID: Int? { didSet { if oldValue != selectedID { showStations = false; mapMoved(); fetchShipHistory(); map.refreshTrails() } } }   // stream follows the target by MMSI
    var followShipID: Int?
    var followMe = false
    var trackUp = false
    var mapBearing: Double = 0
    /// The iPhone's helicopter button (Sam). Off, the map has no rings and lines and shows a dot for where you are; the iPad always shows the flight view.
    /// Remembered, so an app that iOS had to restart in flight comes back as it was.
    private(set) var flightView = UserDefaults.standard.bool(forKey: "flightview") { didSet { UserDefaults.standard.set(flightView, forKey: "flightview") } }
    var flying: Bool { !Device.phone || flightView }
    /// The card at the bottom of the iPhone's map without the flight view. It's a sheet, so nothing else may open one while it's up.
    var phoneCardShows: Bool { !flying && screen == .map && !padOpen && !loading }
    var compass: Double?          // where the iPhone points, true; only followed without the flight view
    /// North isn't at the top of the screen.
    var mapTurned: Bool { abs(Nav.norm(mapBearing + 180) - 180) > 0.5 }
    var toast: String?
    var showMarks = false
    var showStyleMenu = false     // the Day/Night menu on the map
    var showStations = false      // the list of pilot stations in the ship panel
    var padOpen = false           // gPad is open
    var padTappedAway = 0         // counts the taps on the open map that close gPad (Sam)
    var clearCrumbsAt: CGPoint?   // where the helicopter's breadcrumbs were tapped: the button to clear them shows there
    var stationTap: StationTap?   // a pilot station tapped on the map: the button to go Direct-To it shows there
    var windTap: String?          // the weather station whose readings are open on the map
    /// The pilot station that Direct-To goes to (Sam). A selected ship keeps its panel meanwhile; picking a ship takes Direct-To back to that ship.
    private(set) var directStation: PilotStation?
    var systemDark = true         // what the iPad itself shows now, for Appearance › Automatic
    var recent: [Int] = UserDefaults.standard.array(forKey: "recent") as? [Int] ?? []
    var savedTimes: [SavedTime] = {
        guard let d = UserDefaults.standard.data(forKey: "marks") else { return [] }
        return (try? JSONDecoder().decode([SavedTime].self, from: d)) ?? []
    }()
    private var stationPicks: [StationPick] = {
        guard let d = UserDefaults.standard.data(forKey: "stationpicks") else { return [] }
        return (try? JSONDecoder().decode([StationPick].self, from: d)) ?? []
    }()
    @ObservationIgnored private var stationPassed: [Int: Date] = [:]     // since when a ship looks to be past the station picked for it
    var log: [LogEntry] = []
    var logCounts: [Source: Int] = [.ais: 0, .cell: 0]

    let map = MapController()
    let wind = WindWatch()
    @ObservationIgnored private(set) lazy var follow = ShipFollow(store: self, feed: cellFeed)     // the ship on the iPhone's Lock Screen
    @ObservationIgnored private(set) lazy var shipList = ShipList(store: self, feed: cellFeed)     // the ship list, its search and the stars

    // Breadcrumb trails
    /// The selected ship's path from before we heard it ourselves, from Open Waters.
    struct ShipHistory { var mmsi: Int; var hours: Int; var points: [TrailPoint]; var kinds: Set<String>; var fetched: Date }
    var shipHistory: ShipHistory?
    @ObservationIgnored private var heliTrail = FlightTrail()
    @ObservationIgnored private var shipTrails: [Int: Trail] = [:]
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var trailSaved = Date()

    private let receiver = ReceiverClient()
    private let decoder = AISDecoder()
    private let location = LocationProvider()
    private let cellFeed = CellFeed()
    private let cellStream = CellStream()
    @ObservationIgnored private var pendingCell: [CellEvent] = []
    @ObservationIgnored private var streamLive = false
    @ObservationIgnored private var cellLastUp: Date?      // last second the internet stream was answering
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var leftAt = Date()
    @ObservationIgnored private var lastArea: CellArea?
    @ObservationIgnored private var lastSnapshot = Date.distantPast
    /// Names, types and lengths already heard, kept when a ship leaves the area so it comes back named.
    @ObservationIgnored private var knownStatic: [Int: (name: String?, typeCode: Int?, length: Double?, from: String?, more: Particulars)] = [:]
    /// When each unnamed ship was last looked up (at most every 10 min a ship), and how many MMSIs a call may name.
    @ObservationIgnored private var nameAsked: [Int: Date] = [:]
    @ObservationIgnored private var nameBatch = 50
    @ObservationIgnored private var nameTask: Task<Void, Never>?
    /// After a request that failed (no signal, or Open Waters refused it) the next one waits, longer each time.
    @ObservationIgnored private var namePause = RetryPause()
    @ObservationIgnored private var boxPause = RetryPause()
    @ObservationIgnored private var missedBoxes: [[Double]] = []      // parts of the area whose download failed
    /// The app is off screen (another app, or the screen locked).
    @ObservationIgnored private(set) var inBackground = false
    @ObservationIgnored private var receiverPaused = false
    /// Without location access iOS won't let the app run in the background.
    var locationAllowed = false
    var locationRough = false                               // Precise Location is off: iOS gives a place a few miles wide, a few times an hour
    var locationRefused = false                             // switched off for this app, or for the whole iPad
    @ObservationIgnored private var gpsWasLost = false
    private var timer: Timer?
    private var cellTask: Task<Void, Never>?
    private var started = false

    var selected: Ship? { selectedID.flatMap { ships[$0] } }

    /// Where the course line, the Direct-To course, DST and ETE go: a pilot station, else the selected ship.
    var target: Report? { !flying ? nil : directStation?.target ?? selected?.report }

    // MARK: - Lifecycle

    init() {
        let timer = FlightTimer(settings: settings)
        flightTimer = timer
        logCloud = LogCloud(log: timer.log, settings: settings)
        findLandings()
        map.store = self     // before the map is made: it asks where to open
    }

    /// The flight log asks where the helicopter is when Down is tapped.
    private func findLandings() {
        flightTimer.log.here = { [weak self] in
            guard let self, let at = self.liveMe?.coord else { return nil }
            return .find(at: at, ships: Array(self.ships.values), selected: self.selectedID, named: self.flightTimer.log.named)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        startedAt = Date()
        receiver.onLine = { [weak self] in self?.handle(line: $0) }
        receiver.onState = { [weak self] st in
            guard let self else { return }
            self.receiverState = st
            switch st {
            case .connected: if self.rxDiag.connectedAt == nil { self.rxDiag.connectedAt = Date() }
            default: self.rxDiag.connectedAt = nil; self.hunterTail = nil; self.spareHunter = false
            }
        }
        receiver.onBytes = { [weak self] n in self?.rxDiag.packets += 1; self?.rxDiag.bytes += n; self?.rxDiag.lastData = Date() }
        location.onUpdate = { [weak self] in
            // Off screen only for a followed ship, location just keeps the app awake: no trail, as Run in Background is off.
            guard let self, !self.inBackground || self.staysAwake else { return }
            self.handle(me: $0)
        }
        cellStream.onEvent = { [weak self] in self?.pendingCell.append($0) }
        cellStream.onLimits = { [weak self] streams, area in self?.cellStreamLimit = streams; self?.cellAreaLimit = area }
        cellStream.onState = { [weak self] st in
            guard let self else { return }
            switch st {
            case .live: self.streamLive = true; self.boxPause = RetryPause(); self.namePause = RetryPause()     // the signal is back
            case .failed(let why): self.streamLive = false; if self.settings.cellOn { self.cellStatus = why }
            case .connecting: self.streamLive = false; if self.settings.cellOn { self.cellStatus = "Connecting…" }
            case .off: self.streamLive = false
            }
        }
        location.onAuth = { [weak self] in self?.noteLocation($0) }
        location.onCompass = { [weak self] in
            guard let self, !self.flying else { return }
            self.compass = $0
            self.map.refreshOverlays()
        }
        location.compassOn = !flying
        location.gyroOn = flying
        noteLocation(location.status)
        applyBackground()
        follow.resume()
        shipList.clearOldStars()        // also brings in the stars of Sam's other devices, by making the list
        logCloud.apply()
        if settings.heliTrailOn { heliTrail = FlightTrail(saved: Trail.loadHelicopter()) }
        restartReceiver()
        restartLocation()
        restartCell()
        wind.onChange = { [weak self] in self?.map.refreshWind() }
        wind.run(settings.weatherKinds)
        applyScreenOn()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onTick() }
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            inBackground = true
            location.sparing = follow.current != nil && !staysAwake
            leftAt = Date()
            // Not staying awake: hang up now. iOS suspends the app within seconds, and a suspended iPad would
            // keep one of the hunter's 4 connections without reading it.
            if !staysAwake { receiverPaused = true; receiver.stop() }
            pauseCell()
            wind.stop()     // no cellular data off screen, as with CELL
            saveHeliTrail()
            logCloud.sendNow()
            shipList.noteStarred()
        case .active:
            applyScreenOn()
            let wasAway = inBackground
            inBackground = false
            location.sparing = false
            // No tick for a while means iOS suspended us anyway: the connection can look alive but be dead.
            let slept = Date().timeIntervalSince(tick) > 5
            if receiverPaused || slept || receiverState != .connected {
                receiverPaused = false
                if wasAway { startedAt = Date() }   // "Connecting…" instead of a red "Not Connected" flash
                restartReceiver()
            }
            if wasAway {
                if Date().timeIntervalSince(leftAt) > 3600 { map.opensHere = true; tailByHand = false; askLater = false }   // iOS keeps the app for days: that is opening it again
                location.wake()
                map.refreshShips()
                map.ownShipMoved()
                resumeCell()
                wind.run(settings.weatherKinds)
                map.refreshWind()
                if shipHistory.map({ Date().timeIntervalSince($0.fetched) > 300 }) ?? true { fetchShipHistory() }   // fill in what CELL missed
                map.refreshTrails()
            }
        default: break
        }
    }

    /// Off screen the app records the helicopter's trail and receives from the hunter. With both off there is nothing to stay awake for.
    private var wantsBackground: Bool { settings.backgroundOn && (settings.aisOn || settings.heliTrailOn) }

    /// Settings → Run in Background is on, and iOS will let it work.
    private var staysAwake: Bool { wantsBackground && locationAllowed }

    func applyBackground() { location.background = wantsBackground || follow.current != nil }

    /// CELL never runs off screen, so it uses no cellular data there (Sam, 2026-12-25).
    private func pauseCell() {
        cellTask?.cancel()
        moveTask?.cancel()
        cellStream.stop()
    }

    /// Back on screen: reopens the stream. The area is kept, so a short trip to another app doesn't
    /// download a new snapshot; after 5 minutes away `refreshCellArea` fetches one.
    private func resumeCell() {
        guard settings.cellOn else { return }
        cellStream.start(token: settings.cellToken)
        watchCellArea()
    }

    private func noteLocation(_ s: CLAuthorizationStatus) {
        locationAllowed = s == .authorizedWhenInUse || s == .authorizedAlways
        locationRefused = s == .denied || s == .restricted
        locationRough = locationAllowed && !location.precise
    }

    func restartReceiver() {
        if settings.aisOn {
            receiver.start(proto: settings.rxProtocol, host: settings.rxHost, port: settings.rxPort)
        } else {
            receiver.stop()
        }
    }

    func restartLocation() { location.start() }

    /// Where the map opens until the GPS has a position: where iOS last knew the iPad to be.
    var lastPlace: CLLocationCoordinate2D? { location.lastPlace }

    // MARK: - Breadcrumb trails

    /// Switched off, nothing is recorded and the saved trail is erased.
    func heliTrailChanged() {
        if !settings.heliTrailOn { heliTrail = FlightTrail(); Trail.eraseHelicopter() }
        applyBackground()
        map.refreshTrails()
    }

    /// Clear Breadcrumbs, after a tap on the helicopter's on the map (Sam).
    func clearHeliTrail() {
        clearCrumbsAt = nil
        heliTrail.clear()
        Trail.eraseHelicopter()
        map.refreshTrails()
        showToast("Breadcrumbs Cleared")
    }

    func shipTrailChanged() {
        if !settings.shipTrailOn { shipTrails = [:] }
        fetchShipHistory()
        map.refreshTrails()
    }

    /// The helicopter's breadcrumbs clear by themselves, on the iPad too, not just on the map.
    func clearOldBreadcrumbs() { heliTrail.trim(before: Date().timeIntervalSince1970 - Double(settings.heliTrailHours) * 3600) }

    private func saveHeliTrail() {
        trailSaved = Date()
        if settings.heliTrailOn { heliTrail.trail.saveHelicopter() }
    }

    private func recordTrail(_ id: Int, _ r: Report?) {
        guard settings.shipTrailOn, let r else { return }
        shipTrails[id, default: .ship].add(r.coord, at: r.time)
    }

    /// One small request when a ship is selected (a few KB). After that the trail grows from what the app hears anyway.
    private func fetchShipHistory() {
        historyTask?.cancel()
        if shipHistory?.mmsi != selectedID { shipHistory = nil }
        guard settings.shipTrailOn, settings.cellOn, !inBackground, let id = selectedID else { shipHistory = nil; return }
        let hours = settings.trailHours
        historyTask = Task { [weak self] in
            guard let self, let res = try? await self.cellFeed.track(mmsi: id, hours: hours, token: self.settings.cellToken) else { return }
            self.cellStream.addSnapshotBytes(res.bytes)
            guard !Task.isCancelled, self.selectedID == id else { return }
            self.cellCreditByKind.merge(res.credits) { _, new in new }
            self.shipHistory = ShipHistory(mmsi: id, hours: hours, points: res.points, kinds: Set(res.credits.keys), fetched: Date())
            self.map.refreshTrails()
        }
    }

    /// The trails to draw now. The helicopter's always shows, a ship's while that ship is selected (Sam).
    var heliTrailPoints: [TrailPoint] { settings.heliTrailOn ? heliTrail.trail.all : [] }
    var shipTrailPoints: [TrailPoint] {
        guard settings.shipTrailOn, let id = selectedID else { return [] }
        let own = shipTrails[id]?.all ?? []
        guard settings.cellOn, let h = shipHistory, h.mmsi == id, let last = h.points.last else { return own }
        var newer = own.filter { $0.t > last.t }
        if let f = newer.first { newer[0].gap = f.t - last.t > Trail.ship.gapAfter }
        return h.points + newer
    }

    func applyScreenOn() { UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn }

    /// CELL ships: a live Open Waters stream for a large fixed area around the helicopter (plus the
    /// map on screen and the selected ship by MMSI, so a target never drops off when it's off screen).
    /// A one-off /v1/vessels snapshot fills in the starting picture (names, types, parked ships),
    /// and again only when the area moves or every 5 minutes.
    func restartCell() {
        cellTask?.cancel()
        cellStream.stop()
        lastArea = nil
        pendingCell.removeAll()
        missedBoxes = []; boxPause = RetryPause(); namePause = RetryPause()
        guard settings.cellOn else { cellStatus = "Off"; cellCreditByKind = [:]; removeCellOnly(); return }
        cellStatus = "Connecting…"
        cellStream.start(token: settings.cellToken)
        watchCellArea()
    }

    private func watchCellArea() {
        cellTask?.cancel()
        cellTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshCellArea()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// Called when the map stops moving: after a short pause, snapshot the new view right away
    /// (ships show in about a second) and extend the stream to it.
    @ObservationIgnored private var moveTask: Task<Void, Never>?
    func mapMoved() {
        guard settings.cellOn, !inBackground else { return }
        moveTask?.cancel()
        moveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            // On its own, so the next move can't cut off a download: the area counts as fetched from here on.
            Task { [weak self] in await self?.refreshCellArea() }
        }
    }

    /// Re-checks the area every 10 s (and after each map move): re-subscribes when it changed, snapshots what's new.
    private func refreshCellArea() async {
        guard settings.cellOn, !inBackground else { return }
        let area = CellArea(around: map.centre, view: map.cellBox(me: nil), selected: selectedID,
                            selectedAt: selectedID.flatMap { ships[$0]?.report?.coord })
        let moved = lastArea.map { !$0.heliBoxCovers(area) } ?? true
        let oldBoxes = lastArea?.boxes ?? []
        if area != lastArea { cellStream.subscribe(boxes: area.boxes, mmsi: area.mmsi); lastArea = area }
        // A full snapshot at start, after a big move, and every 15 min (every 5 while the stream is down).
        // A pan that only adds a map box fetches just that box: the stream already covers the rest.
        let every: TimeInterval = streamLive ? 900 : 300
        if moved || Date().timeIntervalSince(lastSnapshot) > every {
            lastSnapshot = Date()
            missedBoxes = []
            await pollCell(boxes: area.boxes)
        } else {
            var added = area.boxes.filter { !oldBoxes.contains($0) && $0 != area.heli }
            // The circle moved a little (the stream already follows it): fetch just the strips it gained,
            // so the parked ships there show at once, with names, instead of over the next minutes.
            if let old = oldBoxes.first, area.heli != old { added += CellArea.strips(of: area.heli, outside: old) }
            // What failed before (no signal for a moment) is tried again within seconds, not at the next full snapshot.
            if !missedBoxes.isEmpty, boxPause.over { added += missedBoxes.filter { !added.contains($0) }; missedBoxes = [] }
            if !added.isEmpty { await pollCell(boxes: added) }
        }
    }

    private func onTick() {
        if cellStream.isUp { cellLastUp = Date() }
        tick = Date()
        flushCell()
        if Int(tick.timeIntervalSince1970) % 3 == 0 { lookUpMissingNames(); followStations() }
        if Int(tick.timeIntervalSince1970) % 10 == 0 { shipList.noteStarred() }
        follow.tick()
        cellDiag = cellStream.diag
        // drop ships not heard from either feed for 30 min, and CELL-only ships past "Hide Ships Not Heard For"; big ships at anchor stay longer
        let cellMaxAge = Double(settings.cellMaxAgeMin) * 60
        holdShipsLeftBehind()
        ships = ships.filter { k, s in
            if k == selectedID || follow.follows(k) { return true }
            if let t = s.heldSince, tick.timeIntervalSince(t) >= Ship.holdFor { return false }
            return s.age < max(s.direct == nil ? cellMaxAge : 1800, s.staysFor)
        }
        if shipTrails.count > ships.count { shipTrails = shipTrails.filter { ships[$0.key] != nil } }
        clearOldBreadcrumbs()
        if Date().timeIntervalSince(trailSaved) > 60 { saveHeliTrail() }
        if gpsLost != gpsWasLost { gpsWasLost = gpsLost; map.refreshOverlays() }
        map.refreshShips()
        map.refreshTrails()
        if Int(tick.timeIntervalSince1970) % 60 == 0 { map.refreshWind() }     // readings that got old meanwhile
    }

    /// The map moved away from these ships. They stay at their last known position for 5 minutes, so they're there
    /// when the map comes back (Sam). They used to be dropped at once.
    private func holdShipsLeftBehind() {
        guard let a = lastArea else { return }
        for (k, s) in ships where !s.held && s.source == .cell {
            if let c = s.cell, !a.keeps(c.coord) { ships[k]?.heldSince = tick }
        }
        // They count under "Most Ships Shown" too, but only small boats give way, the longest unheard first. Never a big ship (Sam).
        let held = ships.values.filter(\.held)
        let over = held.isEmpty ? 0 : ships.values.filter { $0.cell != nil }.count - settings.cellMaxShips
        guard over > 0 else { return }
        for s in held.filter({ $0.isSmallCraft && $0.id != selectedID }).sorted(by: { $0.age > $1.age }).prefix(over) { ships[s.id] = nil }
    }

    // MARK: - Receiver

    private func handle(line: String) {
        rxDiag.note(line)
        if line.hasPrefix("$PSHOK") { return hear(alive: line) }
        guard let m = decoder.decode(line: line) else { return }
        rxDiag.reports += 1; rxDiag.lastReport = Date()
        switch m {
        case let .position(mmsi, coord, sog, cog, heading, nav):
            var s = ships[mmsi] ?? remembered(Ship(id: mmsi))
            s.direct = Report(coord: coord, cog: cog, sog: sog ?? 0, heading: heading, time: Date())
            s.heldSince = nil
            if let nav { s.navStatus = nav }
            ships[mmsi] = s
            recordTrail(mmsi, s.direct)
            addLog(.ais, s, s.direct, raw: line)
        case let .staticData(mmsi, name, type, dest, len, more):
            var s = ships[mmsi] ?? remembered(Ship(id: mmsi))
            if let name { s.name = name; s.nameSource = nil }
            if let type { s.aisTypeCode = type; s.type = ShipType(aisCode: type) }
            if let dest { s.destination = dest }
            if let len { s.length = len }
            s.more.update(more)
            remember(s)
            ships[mmsi] = s
            addLog(.ais, s, nil, raw: line)
        }
        // The map takes it over with the next tick. A busy area sends dozens of these a second, and each redraw draws every ship.
    }

    /// The hunter's "I'm alive", every 2 s, also says which helicopter it's in (Sam). With a tail number in it the hunter decides. The plain
    /// one means C-GTVD, whose Pico can't be changed for now, but a spare hunter can send that too, so a pick by hand wins over it.
    private func hear(alive line: String) {
        if line == TailNumber.spareHunterLine {
            if !spareHunter { spareHunter = true; hunterTail = nil }
            if tailByHand { tailByHand = false }     // only when it changes: this comes every 2 s, and Settings follows it
            return
        }
        if let t = TailNumber(hunterLine: line) {
            if hunterTail != t { hunterTail = t }
            if tailByHand { tailByHand = false }
            if settings.tailNumber != t { settings.tailNumber = t }
        } else if line == TailNumber.plainHunterLine {
            if !tailByHand, settings.tailNumber != .gtvd { settings.tailNumber = .gtvd }
        } else { return }     // damaged, or a tail number we don't know
        // Another hunter than the spare one: the next time the spare one is there, it may be in the other helicopter.
        if spareHunter { spareHunter = false }
        if sparePicked { sparePicked = false }
    }

    /// Picked in Settings. Holds until the app is opened again, or until a hunter gives its tail number.
    /// With the spare hunter it is the answer to the app's question, there or in Settings.
    func pick(tail t: TailNumber) {
        if spareHunter { sparePicked = true } else { tailByHand = true }
        settings.tailNumber = t
    }
    func askTailLater() { askLater = true }

    /// What Settings shows as picked. Nil is Automatic (Sam): the hunter decides, and without one the last helicopter stays.
    var tailChoice: TailNumber? { (spareHunter ? sparePicked : tailByHand) ? settings.tailNumber : nil }
    /// Back to Automatic without opening the app again. The spare hunter doesn't know its helicopter, so with that one the app asks again.
    func pickTailAutomatically() {
        if spareHunter { sparePicked = false; askLater = false } else { tailByHand = false }
    }

    private func addLog(_ src: Source, _ s: Ship, _ r: Report?, raw: String) {
        logCounts[src, default: 0] += 1
        log.append(LogEntry(time: Date(), source: src, mmsi: s.id, name: s.name ?? "", coord: r?.coord, sog: r?.sog, cog: r?.cog, raw: raw))
        if log.count > 300 { log.removeFirst(log.count - 300) }
    }

    // MARK: - Cellular AIS

    /// What the ship list downloaded: counted in Diagnostics, and credited.
    func took(bytes: Int, credits: [String: String]) {
        cellStream.addSnapshotBytes(bytes)
        cellCreditByKind.merge(credits) { _, new in new }
    }

    private func pollCell(boxes: [[Double]]) async {
        guard settings.cellOn else { return }
        var failed = false
        for b in boxes where b.count == 4 {
            do {
                let res = try await cellFeed.fetch(box: (b[0], b[1], b[2], b[3]), maxAgeMin: settings.cellMaxAgeMin, token: settings.cellToken)
                self.cellStream.addSnapshotBytes(res.bytes)
                self.cellCreditByKind.merge(res.credits) { _, new in new }
                self.merge(cell: res.vessels)
            } catch {
                failed = true
                if !missedBoxes.contains(b) { missedBoxes.append(b) }
                if inBackground { lastSnapshot = .distantPast }   // cut off by leaving the app: fetch it on return
                if !streamLive { self.cellStatus = "Can't Reach: \(error.localizedDescription)" }
            }
        }
        if missedBoxes.count > 6 { missedBoxes = lastArea?.boxes ?? [] }      // flown on without signal: the area as it is now
        if failed { boxPause.failed() } else { boxPause = RetryPause() }
    }

    /// Folds the stream's events in once a second (a busy area sends dozens a second).
    private func flushCell() {
        guard !pendingCell.isEmpty else { return }
        let batch = pendingCell
        pendingCell.removeAll()
        var cellCount = ships.values.filter { $0.cell != nil && !$0.held }.count
        for e in batch where CellLicence.allowed(e.sourceKind) {
            if let a = e.attribution, cellCreditByKind[e.sourceKind] == nil {
                cellCreditByKind[e.sourceKind] = CellLicence.complete(a)
            }
            let known = ships[e.mmsi]
            // A ship not on the map yet needs a position, and room under "Most Ships Shown".
            // Big ships never wait for room: a Class A ship (big ships must carry Class A) always gets in, so a full map of marina boats can't push out a ship at anchor (Sam).
            if known?.cell == nil && known?.direct == nil {
                let big = e.msgType == "PositionReport"
                guard let lat = e.lat, let lon = e.lon, cellCount < settings.cellMaxShips || big || e.mmsi == selectedID else { continue }
                if e.mmsi != selectedID, let a = lastArea, !a.keeps(CLLocationCoordinate2D(latitude: lat, longitude: lon)) { continue }
            }
            var s = known ?? remembered(Ship(id: e.mmsi))
            // AISHub lags minutes behind the live feeds, so a late report never drags a ship backwards.
            let stale = (s.cell?.time).map { e.time < $0.addingTimeInterval(-1) } ?? false
            if let lat = e.lat, let lon = e.lon, !stale, !e.isUTCResponse {
                var r = s.cell ?? Report(coord: CLLocationCoordinate2D(latitude: lat, longitude: lon), cog: nil, sog: 0, heading: nil, time: e.time)
                r.coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                r.time = e.time
                if e.isPosition { r.cog = e.cog; r.sog = e.sog ?? 0; r.heading = e.heading }
                if s.cell == nil { cellCount += 1 }
                s.cell = r
                s.heldSince = nil
                s.cellSource = e.sourceKind
                if e.isPosition { recordTrail(e.mmsi, r) }
                addLog(.cell, s, r, raw: "{\"mmsi\":\(e.mmsi),\"source\":\"\(e.sourceKind)\",\"msg\":\"\(e.msgType)\",\"lat\":\(lat),\"lon\":\(lon),\"sog\":\(r.sog),\"cog\":\(r.cog ?? -1)}")
            }
            if !stale, let n = e.navStatus { s.navStatus = n }
            if let n = e.name, n != s.name || s.nameSource != nil { s.name = n; s.nameSource = e.sourceKind }
            if let t = e.shipType { s.aisTypeCode = t; s.type = ShipType(aisCode: t) }
            if let d = e.destination { s.destination = d }
            if let l = e.length { s.length = l }
            s.more.update(e.more)
            remember(s)
            ships[e.mmsi] = s
        }
        cellUpdated = Date()
        cellStatus = "Live · \(cellFeedName) · \(cellCount) Ships"
    }

    @MainActor private func merge(cell list: [CellVessel]) {
        let centre = map.centre ?? me?.coord ?? CLLocationCoordinate2D(latitude: 49.19, longitude: -123.18)
        // Big ships first, then nearest: when the area holds more than "Most Ships Shown", it's
        // the small boats far from the map centre that are left out, never a big ship (Sam).
        func small(_ v: CellVessel) -> Bool {
            if ShipType(aisCode: v.typeCode) == .pleasure { return true }
            if let l = v.length, l > 0 { return l < 30 }
            return false
        }
        let nearest = list.sorted {
            let a = small($0), b = small($1)
            if a != b { return !a }
            return Nav.distanceNM(centre, $0.report.coord) < Nav.distanceNM(centre, $1.report.coord)
        }.prefix(settings.cellMaxShips)
        for v in nearest {
            if v.mmsi != selectedID, ships[v.mmsi]?.direct == nil, let a = lastArea, !a.keeps(v.report.coord) { continue }
            var s = ships[v.mmsi] ?? remembered(Ship(id: v.mmsi))
            let changed = s.cell?.time != v.report.time
            s.heldSince = nil      // its last position is the newest there is
            s.more.fill(v.more)
            // Never replace a newer streamed position with an older snapshot one.
            if let old = s.cell, old.time > v.report.time { ships[v.mmsi] = s; continue }
            s.cell = v.report
            s.cellSource = v.sourceKind
            recordTrail(v.mmsi, v.report)
            if s.name == nil, let n = v.name { s.name = n; s.nameSource = v.sourceKind }
            if s.aisTypeCode == nil, let t = v.typeCode { s.aisTypeCode = t; s.type = ShipType(aisCode: t) }
            if let d = v.destination, !d.isEmpty { s.destination = d }
            if let n = v.navStatus { s.navStatus = n }
            if s.length == nil { s.length = v.length }
            remember(s)
            ships[v.mmsi] = s
            if changed {
                addLog(.cell, s, v.report, raw: "{\"mmsi\":\(v.mmsi),\"lat\":\(v.report.coord.latitude),\"lon\":\(v.report.coord.longitude),\"sog\":\(v.report.sog),\"cog\":\(v.report.cog ?? -1)}")
            }
        }
        cellUpdated = Date()
        if !streamLive { cellStatus = "Live · \(nearest.count) Ships" }
        map.refreshShips()
    }

    private func remember(_ s: Ship) {
        guard s.name != nil || s.aisTypeCode != nil || s.length != nil else { return }
        knownStatic[s.id] = (s.name, s.aisTypeCode, s.length, s.nameSource, s.more)
        if knownStatic.count > 20_000 { knownStatic.removeAll() }   // a few MB at most; start over if it ever gets there
    }

    private func remembered(_ s: Ship) -> Ship {
        guard let k = knownStatic[s.id] else { return s }
        var s = s
        if s.name == nil { s.name = k.name; s.nameSource = k.from }
        if s.aisTypeCode == nil, let t = k.typeCode { s.aisTypeCode = t; s.type = ShipType(aisCode: t) }
        if s.length == nil { s.length = k.length }
        s.more.fill(k.more)
        return s
    }

    /// Ships placed without a name, by the stream or by the hunter: ask Open Waters for their static data by MMSI, in batches,
    /// at most once every 10 minutes per ship. Names show within a few seconds instead of up to 6 minutes.
    private func lookUpMissingNames() {
        guard settings.cellOn, !inBackground, nameTask == nil, namePause.over else { return }
        let now = Date()
        let missing = ships.values.filter { s in
            s.name == nil && s.report != nil &&
                (nameAsked[s.id].map { now.timeIntervalSince($0) > 600 } ?? true)
        }.map(\.id)
        guard !missing.isEmpty else { return }
        let batch = Array(missing.prefix(nameBatch * 4))
        for id in batch { nameAsked[id] = now }
        if nameAsked.count > 20_000 { nameAsked = nameAsked.filter { now.timeIntervalSince($0.value) < 600 } }
        nameTask = Task { [weak self] in
            defer { self?.nameTask = nil }
            guard let self else { return }
            var i = 0
            while i < batch.count, !Task.isCancelled {
                let part = Array(batch[i..<min(i + self.nameBatch, batch.count)])
                do {
                    let res = try await self.cellFeed.lookup(mmsi: part, token: self.settings.cellToken)
                    self.cellStream.addSnapshotBytes(res.bytes)
                    self.cellCreditByKind.merge(res.credits) { _, new in new }
                    self.namePause = RetryPause()
                    for v in res.vessels { self.fillStatic(v) }
                    i += part.count
                } catch CellFeedError.http(400) where self.nameBatch > 10 {
                    self.nameBatch = 10          // over this token's MMSI cap: smaller calls from now on
                } catch {
                    for id in batch[i...] { self.nameAsked[id] = nil }
                    self.namePause.failed()
                    return
                }
            }
            self.map.refreshShips()
        }
    }

    private func fillStatic(_ v: CellVessel) {
        guard var s = ships[v.mmsi] else { return }
        if s.name == nil, let n = v.name, !n.isEmpty { s.name = n; s.nameSource = v.sourceKind }
        if s.aisTypeCode == nil, let t = v.typeCode { s.aisTypeCode = t; s.type = ShipType(aisCode: t) }
        if s.length == nil { s.length = v.length }
        s.more.fill(v.more)
        if s.destination == nil, let d = v.destination, !d.isEmpty { s.destination = d }
        remember(s)
        ships[v.mmsi] = s
    }

    private func removeCellOnly() {
        for (k, s) in ships where s.direct == nil && k != selectedID { ships[k] = nil }
        for k in ships.keys { ships[k]?.cell = nil }
        map.refreshShips()
    }

    // MARK: - Helicopter

    private func handle(me new: OwnShip) {
        let newFix = me?.time != new.time      // between GPS fixes only the heading changes
        me = new
        if newFix { map.open(at: new.coord) }
        if newFix, settings.heliTrailOn { heliTrail.take(new) }
        map.ownShipMoved()
        if newFix { map.refreshTrails() }
    }

    // MARK: - Weather

    /// A switch in Settings › Weather.
    func weatherChanged() {
        wind.run(settings.weatherKinds)
        map.refreshWind()
        if openWind == nil { windTap = nil }
    }

    /// The weather stations on the map now.
    var windShown: [WindStation] {
        let kinds = settings.weatherKinds
        return AirportReport.withoutDoubles(KeeperReport.join(wind.stations, wind.reports, now: tick).filter { kinds.contains($0.kind) }, now: tick)
    }

    /// The one whose readings are open. It follows new readings by itself.
    var openWind: WindStation? { windTap.flatMap { id in windShown.first { $0.id == id } } }

    // MARK: - Actions

    func select(_ id: Int?) {
        selectedID = id
        stationTap = nil
        windTap = nil
        if let id {
            directStation = nil
            map.opensHere = false
            if ships[id]?.held == true { mapMoved() }     // listen for it right away
            recent.removeAll { $0 == id }
            recent.insert(id, at: 0)
            if recent.count > 20 { recent.removeLast() }
            UserDefaults.standard.set(recent, forKey: "recent")
        } else if followShipID != nil {
            followShipID = nil
        }
        map.refreshShips()
        map.refreshOverlays()
    }

    /// Direct-To a pilot station, or with nil back to the selected ship, if there is one.
    func goDirect(to station: PilotStation?) {
        stationTap = nil
        directStation = station
        map.refreshOverlays()
    }

    func toggleFollowShip() {
        guard let id = selectedID else { return }
        followShipID = followShipID == id ? nil : id
        if followShipID != nil { followMe = false }
        showToast(followShipID != nil ? "Following \(ships[id]?.displayName ?? "")" : "Stopped Following")
        map.ownShipMoved()
    }

    /// The iPhone's helicopter button. On, it goes straight to the helicopter in track up; off, back to north up.
    func toggleFlightView() {
        flightView.toggle()
        location.compassOn = !flying
        location.gyroOn = flying
        if flying { compass = nil }
        followShipID = nil
        followMe = flying || followMe
        trackUp = flying
        clearCrumbsAt = nil; stationTap = nil
        map.flightViewChanged()
    }

    /// Locate button: follow the helicopter in track up (ForeFlight style).
    /// Without the iPhone's flight view it goes to where you are, north up, as in Apple Maps; dragging the map ends it.
    func locateTapped() {
        if !flying {
            followMe = true
            trackUp = false
            followShipID = nil
            map.ownShipMoved(animated: true)
            return
        }
        if followMe {
            followMe = false
            trackUp = false
        } else {
            followMe = true
            followShipID = nil
            trackUp = true
        }
        map.ownShipMoved(animated: true)
    }

    /// Compass button. A map that was turned by hand goes to North Up first, like the button shows (Sam).
    func toggleOrientation() {
        trackUp = flying && !trackUp && !mapTurned
        showToast(trackUp ? "Track Up" : "North Up")
        map.ownShipMoved(animated: true)
    }

    /// Follow mode keeps the map on the ship, until it's dragged.
    func mapFollows(_ id: Int) {
        followMe = false
        followShipID = id
        map.ownShipMoved(animated: true)
    }
    func mapLetsGo() { followShipID = nil }

    /// The status on the Lock Screen was tapped.
    func openFollowed() {
        guard let id = follow.current?.mmsi else { return }
        screen = .map
        select(id)
        if !flying { mapFollows(id) }
    }

    /// What the internet knows of the followed ship, also off screen and far from the map.
    func takeFollowed(_ list: [CellVessel]) {
        for v in list {
            var s = ships[v.mmsi] ?? remembered(Ship(id: v.mmsi))
            if let old = s.cell, old.time >= v.report.time { continue }
            s.cell = v.report; s.cellSource = v.sourceKind; s.heldSince = nil
            s.more.fill(v.more)
            if let n = v.navStatus { s.navStatus = n }
            if let d = v.destination, !d.isEmpty { s.destination = d }
            ships[v.mmsi] = s
            fillStatic(v)
            recordTrail(v.mmsi, v.report)
        }
        if !inBackground { map.refreshShips() }
    }

    /// Called when the person drags the map.
    func userPanned() {
        if followMe {
            followMe = false
            if settings.panMode == .northUp { trackUp = false }
        }
        followShipID = nil
    }

    func saveTime() {
        guard let p = liveMe?.coord else { showToast(me == nil ? "No GPS Position Yet" : "No GPS"); return }
        savedTimes.insert(SavedTime(time: Date(), lat: p.latitude, lon: p.longitude), at: 0)
        if savedTimes.count > 50 { savedTimes.removeLast(savedTimes.count - 50) }
        persistMarks()
        showToast("Time Saved · " + Fmt(s: settings).clock(Date(), seconds: true))
    }

    func deleteSavedTime(_ t: SavedTime) {
        savedTimes.removeAll { $0.id == t.id }
        persistMarks()
    }

    func clearSavedTimes() { savedTimes = []; persistMarks() }

    func clearRecent() { recent = []; UserDefaults.standard.set(recent, forKey: "recent") }

    /// The pilot station picked for a ship, if any.
    func pickedStation(for ship: Int) -> PilotStation? {
        guard let code = stationPicks.first(where: { $0.ship == ship })?.station else { return nil }
        return PilotStation.all.first { $0.code == code }
    }

    /// Remembered for the last 100 ships, so it's still there when you come back to one.
    func pickStation(_ code: String?, for ship: Int) {
        // Picked for a ship that is past it already: the next one right away.
        let next = ships[ship].flatMap { s in PilotStation.all.first { $0.code == code }.flatMap { StationAhead.next(after: $0, for: s) } }
        let code = next?.code ?? code
        stationPicks.removeAll { $0.ship == ship }
        if let code { stationPicks.insert(StationPick(ship: ship, station: code), at: 0) }
        if stationPicks.count > 100 { stationPicks.removeLast(stationPicks.count - 100) }
        if let d = try? JSONEncoder().encode(stationPicks) { UserDefaults.standard.set(d, forKey: "stationpicks") }
    }

    /// Tango Alpha becomes Race Rocks South once the ship has passed it (Sam). It has to look that way for a minute, so one turn doesn't do it.
    private func followStations() {
        for p in stationPicks where StationAhead.after[p.station] != nil {
            guard let s = ships[p.ship], let r = s.report, let station = pickedStation(for: p.ship), let next = StationAhead.next(after: station, for: s) else {
                stationPassed[p.ship] = nil
                continue
            }
            let since = stationPassed[p.ship] ?? r.time
            stationPassed[p.ship] = since
            if r.time.timeIntervalSince(since) >= 60 { stationPassed[p.ship] = nil; pickStation(next.code, for: p.ship) }
        }
    }

    private func persistMarks() {
        if let d = try? JSONEncoder().encode(savedTimes) { UserDefaults.standard.set(d, forKey: "marks") }
    }

    func showToast(_ s: String) {
        toast = s
        let mine = s
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if self.toast == mine { self.toast = nil }
        }
    }

    // MARK: - Derived

    func visibleShips() -> [Ship] {
        ships.values.filter { $0.report != nil && (!settings.hiddenTypes.contains($0.type) || $0.id == selectedID) }
    }

    /// The GPS has stopped sending positions: nothing for 10 seconds in flight, or 20 parked, where a slow one matters less.
    var gpsLost: Bool {
        guard let me else { return false }
        if locationRough { return true }     // miles off: no numbers rather than wrong ones
        return tick.timeIntervalSince(me.time) > ((me.groundSpeed ?? 0) >= 3 ? 10 : 20)
    }
    /// The helicopter while its GPS works. Everything counted from its position uses this one, so an old position never looks live.
    var liveMe: OwnShip? { gpsLost ? nil : me }

    /// Why there is no helicopter position, for the note beside the Live pill.
    enum NoPosition { case locationOff, notPrecise, noGPS }
    var noPosition: NoPosition? {
        if locationRefused { return .locationOff }
        if locationRough { return .notPrecise }
        return gpsLost || (me == nil && locationAllowed && tick.timeIntervalSince(startedAt) > 20) ? .noGPS : nil
    }

    /// Hunter, internet or nothing. Re-checked every second (tick).
    var link: LinkState {
        LinkState.current(now: tick, started: startedAt,
                          receiverConnected: receiverState == .connected, udp: settings.rxProtocol == .udp,
                          lastReceiverData: rxDiag.lastData, cellOn: settings.cellOn, cellLastUp: cellLastUp)
    }

    /// Ships the connected source is hearing, for the button on the map.
    var liveCount: Int { count(link == .hunter ? .ais : .cell) }

    /// The button and Targets in Diagnostics count the same ships (Sam): the hunter's from the last 10 minutes (Sam), or the internet's
    /// within "Hide Ships Not Heard For". Ships at anchor report every 3 minutes, so a few reports can get lost.
    func count(_ source: Source) -> Int {
        let hunter = source == .ais
        let cutoff = tick.addingTimeInterval(hunter ? -600 : -Double(settings.cellMaxAgeMin) * 60)
        return ships.values.filter { (hunter || !$0.held) && ((hunter ? $0.direct : $0.cell)?.time ?? .distantPast) > cutoff }.count
    }

    func distanceNM(to s: Ship) -> Double? {
        guard let me = me?.coord, let r = s.report else { return nil }
        return Nav.distanceNM(me, r.coord)
    }

    var isDark: Bool {
        switch settings.appearance {
        case .day: false
        case .night: true
        case .automatic: systemDark
        }
    }
}


/// What the CELL stream watches: everything within `radiusNM` of the MAP CENTRE, like SEAiq
/// (Sam, 2026-12-21; was 100 nm around the helicopter), plus a box around the selected ship when it's outside.
/// The stream only takes boxes, so it subscribes to the box around that circle, and the app keeps every ship in it. About 4 square degrees at 49°N for 50 nm.
struct CellArea: Equatable {
    var centre: [Double]        // lat, lon (snapped)
    var heli: [Double]          // s, w, n, e: the box around the circle
    var view: [Double]?
    var selected: Int?

    /// Change the CELL area here. 50 nm until Sam confirms SEAiq's radius.
    static let radiusNM = 50.0

    /// Square degrees of the area's box (for Settings → Plan).
    static var sqDeg: Double {
        let dLat = radiusNM / 60, dLon = radiusNM / (60 * cos(49.2 * .pi / 180))
        return 4 * dLat * dLon
    }

    var selBox: [Double]?       // s, w, n, e: around the selected ship when it's outside both (the raw feed can't follow an MMSI)

    init(around c: CLLocationCoordinate2D?, view v: (Double, Double, Double, Double), selected: Int?, selectedAt: CLLocationCoordinate2D? = nil) {
        let c = c ?? CLLocationCoordinate2D(latitude: 49.19, longitude: -123.18)
        // Snap the centre to a 0.2° grid (about 12 nm) so small pans don't reconnect the stream.
        let lat = (c.latitude * 5).rounded() / 5, lon = (c.longitude * 5).rounded() / 5
        centre = [lat, lon]
        let dLat = Self.radiusNM / 60
        let dLon = min(Self.radiusNM / (60 * max(cos(lat * .pi / 180), 0.2)), 20)
        heli = [lat - dLat, lon - dLon, lat + dLat, lon + dLon]
        // No extra box for the map on screen when zoomed out: the circle follows the map centre instead.
        view = nil
        self.selected = selected
        selBox = nil
        if let p = selectedAt {
            let a = CellArea.box(heli, has: p) || (view.map { CellArea.box($0, has: p) } ?? false)
            if !a {
                // 1° square on a 0.5° grid, so a moving ship only re-subscribes every 30 nm or so.
                let la = (p.latitude * 2).rounded() / 2, lo = (p.longitude * 2).rounded() / 2
                selBox = [la - 0.5, lo - 0.5, la + 0.5, lo + 0.5]
            }
        }
    }

    private static func box(_ b: [Double], has p: CLLocationCoordinate2D) -> Bool {
        p.latitude >= b[0] && p.latitude <= b[2] && p.longitude >= b[1] && p.longitude <= b[3]
    }

    /// The parts of box `n` (s, w, n, e) outside box `o`: up to two strips (east/west, then north/south).
    static func strips(of n: [Double], outside o: [Double]) -> [[Double]] {
        guard n[0] < o[2], n[2] > o[0], n[1] < o[3], n[3] > o[1] else { return [n] }   // no overlap: all of it
        var out: [[Double]] = []
        if n[1] < o[1] { out.append([n[0], n[1], n[2], o[1]]) }
        if n[3] > o[3] { out.append([n[0], o[3], n[2], n[3]]) }
        let w = max(n[1], o[1]), e = min(n[3], o[3])
        if n[0] < o[0] { out.append([n[0], w, o[0], e]) }
        if n[2] > o[2] { out.append([o[2], w, n[2], e]) }
        return out
    }

    var boxes: [[Double]] { [heli] + (view.map { [$0] } ?? []) + (selBox.map { [$0] } ?? []) }
    var mmsi: [Int] { selected.map { [$0] } ?? [] }

    /// Inside what the stream and the snapshots cover. The boxes, corners and all: a move fetches only what the new box adds to the old one,
    /// so a ship left out of a corner would be missing until its next report.
    func keeps(_ p: CLLocationCoordinate2D) -> Bool { boxes.contains { CellArea.box($0, has: p) } }

    /// True while the new area is still mostly the old one (no new snapshot needed).
    func heliBoxCovers(_ o: CellArea) -> Bool {
        abs(centre[0] - o.centre[0]) < 0.3 && abs(centre[1] - o.centre[1]) < 0.5
    }
}

/// The two ends of the two-finger measure.
struct Measure: Equatable {
    var a: CLLocationCoordinate2D
    var b: CLLocationCoordinate2D
    static func == (l: Measure, r: Measure) -> Bool {
        l.a.latitude == r.a.latitude && l.a.longitude == r.a.longitude && l.b.latitude == r.b.latitude && l.b.longitude == r.b.longitude
    }
}

/// Receiver counters, laid out like SEAiq's NMEA/AIS Diagnostics (Sam, 2026-12-20).
struct RxDiag {
    var connectedAt: Date?
    var lastData: Date?
    var packets = 0                 // network reads
    var bytes = 0
    var sentences = 0
    var valid = 0
    var errors = 0
    var checksumErrors = 0
    var lastErrorSentence: String?
    var lastErrorDescription: String?
    var recognized: Set<String> = []
    var unrecognized: Set<String> = []
    var reports = 0                 // AIS reports decoded
    var lastReport: Date?
    var texts = 0                   // AIS safety texts (types 12 and 14)
    var lastText: Date?
    var rawLines: [String] = []     // newest last, at most 40

    mutating func note(_ line: String) {
        sentences += 1
        rawLines.append(line)
        if rawLines.count > 40 { rawLines.removeFirst(rawLines.count - 40) }
        guard line.hasPrefix("!") || line.hasPrefix("$"), line.count >= 6 else {
            fail(line, "Not an NMEA sentence"); return
        }
        let prefix = String(line.prefix(6))
        guard AISDecoder.checksumOK(line) else {
            checksumErrors += 1; fail(line, "Checksum error"); return
        }
        let kind = prefix.suffix(3)
        if kind == "VDM" || kind == "VDO" {
            recognized.insert(prefix)
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            if f.count > 5, f[2] == "1", let c = f[5].first, c == "<" || c == ">" { texts += 1; lastText = Date() }
        } else if prefix == "$PSHOK" {     // the hunter is alive: see ReceiverClient
            recognized.insert(prefix)
        } else {
            unrecognized.insert(prefix)
        }
        valid += 1
    }

    private mutating func fail(_ line: String, _ why: String) {
        errors += 1; lastErrorSentence = line; lastErrorDescription = why
    }
}
