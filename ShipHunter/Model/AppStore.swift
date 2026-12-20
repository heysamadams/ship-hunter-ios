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

struct SavedTime: Identifiable, Codable {
    var id = UUID()
    var time: Date
    var lat: Double
    var lon: Double
    var coord: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

enum Screen { case map, ships, settings }

@MainActor
@Observable
final class AppStore {
    let settings = AppSettings()

    // Live data
    var ships: [Int: Ship] = [:]
    var me: OwnShip?
    var receiverState: ReceiverClient.State = .off
    var cellStatus = "Off"
    /// Open Waters credit line, shown on the map while cell ships are on it (their terms require it).
    var cellCredits: [String] = []
    var showDataSources = false
    var cellUpdated: Date?
    var tick = Date()          // drives once-a-second redraws (ages, clock)

    // UI state
    var screen: Screen = .map
    var selectedID: Int?
    var followShipID: Int?
    var followMe = false
    var trackUp = false
    var mapBearing: Double = 0
    var toast: String?
    var showMarks = false
    var recent: [Int] = UserDefaults.standard.array(forKey: "recent") as? [Int] ?? []
    var savedTimes: [SavedTime] = {
        guard let d = UserDefaults.standard.data(forKey: "marks") else { return [] }
        return (try? JSONDecoder().decode([SavedTime].self, from: d)) ?? []
    }()
    var log: [LogEntry] = []
    var logCounts: [Source: Int] = [.ais: 0, .cell: 0]

    let map = MapController()

    private let receiver = ReceiverClient()
    private let decoder = AISDecoder()
    private let location = LocationProvider()
    private let cellFeed = CellFeed()
    private var timer: Timer?
    private var cellTask: Task<Void, Never>?
    private var started = false

    var selected: Ship? { selectedID.flatMap { ships[$0] } }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        map.store = self
        receiver.onLine = { [weak self] in self?.handle(line: $0) }
        receiver.onState = { [weak self] in self?.receiverState = $0 }
        location.onUpdate = { [weak self] in self?.handle(me: $0) }
        restartReceiver()
        restartLocation()
        restartCell()
        applyScreenOn()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onTick() }
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        if phase == .active { applyScreenOn(); restartReceiver() }
    }

    func restartReceiver() {
        if settings.aisOn {
            receiver.start(proto: settings.rxProtocol, host: settings.rxHost, port: settings.rxPort)
        } else {
            receiver.stop()
        }
    }

    func restartLocation() { location.start(demo: settings.demoMode) }

    func applyScreenOn() { UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn }

    func restartCell() {
        cellTask?.cancel()
        guard settings.cellOn else { cellStatus = "Off"; cellCredits = []; removeCellOnly(); return }
        cellTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCell()
                let s = self?.settings.cellInterval ?? 30
                try? await Task.sleep(for: .seconds(s))
            }
        }
    }

    private func onTick() {
        tick = Date()
        // drop ships not heard from either feed for 30 min
        let cutoff = Date().addingTimeInterval(-1800)
        ships = ships.filter { ($0.value.report?.time ?? .distantPast) > cutoff || $0.key == selectedID }
        map.refreshShips()
    }

    // MARK: - Receiver

    private func handle(line: String) {
        guard let m = decoder.decode(line: line) else { return }
        switch m {
        case let .position(mmsi, coord, sog, cog, heading, nav):
            var s = ships[mmsi] ?? Ship(id: mmsi)
            s.direct = Report(coord: coord, cog: cog, sog: sog ?? 0, heading: heading ?? cog, time: Date())
            if let nav { s.navStatus = nav }
            ships[mmsi] = s
            addLog(.ais, s, s.direct, raw: line)
        case let .staticData(mmsi, name, type, dest, len):
            var s = ships[mmsi] ?? Ship(id: mmsi)
            if let name { s.name = name }
            if let type { s.aisTypeCode = type; s.type = ShipType(aisCode: type) }
            if let dest { s.destination = dest }
            if let len { s.length = len }
            ships[mmsi] = s
            addLog(.ais, s, nil, raw: line)
        }
        map.refreshShips()
    }

    private func addLog(_ src: Source, _ s: Ship, _ r: Report?, raw: String) {
        logCounts[src, default: 0] += 1
        log.append(LogEntry(time: Date(), source: src, mmsi: s.id, name: s.name ?? "", coord: r?.coord, sog: r?.sog, cog: r?.cog, raw: raw))
        if log.count > 300 { log.removeFirst(log.count - 300) }
    }

    // MARK: - Cellular AIS

    private func pollCell() async {
        guard settings.cellOn else { return }
        let box = map.cellBox(me: me?.coord)
        do {
            let res = try await cellFeed.fetch(box: box, maxAgeMin: settings.cellMaxAgeMin, token: settings.cellToken)
            await MainActor.run { self.cellCredits = res.credits; self.merge(cell: res.vessels) }
        } catch {
            await MainActor.run { self.cellStatus = "Can't Reach: \(error.localizedDescription)" }
        }
    }

    @MainActor private func merge(cell list: [CellVessel]) {
        let centre = map.centre ?? me?.coord ?? CLLocationCoordinate2D(latitude: 49.19, longitude: -123.18)
        let nearest = list.sorted { Nav.distanceNM(centre, $0.report.coord) < Nav.distanceNM(centre, $1.report.coord) }
            .prefix(settings.cellMaxShips)
        for v in nearest {
            var s = ships[v.mmsi] ?? Ship(id: v.mmsi)
            let changed = s.cell?.time != v.report.time
            s.cell = v.report
            if s.name == nil { s.name = v.name }
            if s.aisTypeCode == nil, let t = v.typeCode { s.aisTypeCode = t; s.type = ShipType(aisCode: t) }
            if let d = v.destination, !d.isEmpty { s.destination = d }
            if let n = v.navStatus { s.navStatus = n }
            if s.length == nil { s.length = v.length }
            ships[v.mmsi] = s
            if changed {
                addLog(.cell, s, v.report, raw: "{\"mmsi\":\(v.mmsi),\"lat\":\(v.report.coord.latitude),\"lon\":\(v.report.coord.longitude),\"sog\":\(v.report.sog),\"cog\":\(v.report.cog ?? -1)}")
            }
        }
        cellUpdated = Date()
        cellStatus = "Live · \(nearest.count) Ships"
        map.refreshShips()
    }

    private func removeCellOnly() {
        for (k, s) in ships where s.direct == nil && k != selectedID { ships[k] = nil }
        for k in ships.keys { ships[k]?.cell = nil }
        map.refreshShips()
    }

    // MARK: - Helicopter

    private func handle(me new: OwnShip) {
        me = new
        map.ownShipMoved()
    }

    // MARK: - Actions

    func select(_ id: Int?) {
        selectedID = id
        if let id {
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

    func toggleFollowShip() {
        guard let id = selectedID else { return }
        followShipID = followShipID == id ? nil : id
        if followShipID != nil { followMe = false }
        showToast(followShipID != nil ? "Following \(ships[id]?.displayName ?? "")" : "Stopped Following")
        map.ownShipMoved()
    }

    /// Locate button: follow the helicopter in track up (ForeFlight style).
    func locateTapped() {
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

    func toggleOrientation() {
        trackUp.toggle()
        showToast(trackUp ? "Track Up" : "North Up")
        map.ownShipMoved(animated: true)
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
        guard let p = me?.coord else { showToast("No GPS Position Yet"); return }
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
        ships.values.filter { $0.report != nil && !settings.hiddenTypes.contains($0.type) }
    }

    var liveCount: Int { ships.values.filter { $0.report != nil }.count }

    func distanceNM(to s: Ship) -> Double? {
        guard let me = me?.coord, let r = s.report else { return nil }
        return Nav.distanceNM(me, r.coord)
    }

    var isDark: Bool {
        switch settings.appearance {
        case .day: false
        case .night: true
        case .automatic: UITraitCollection.current.userInterfaceStyle == .dark
        }
    }
}
