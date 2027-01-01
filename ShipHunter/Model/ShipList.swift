import Foundation
import CoreLocation
import Observation

enum ShipSort: String, CaseIterable, Identifiable {
    case distance = "Distance", alphabetical = "A–Z", recent = "Recent"
    var id: String { rawValue }
}

/// A starred ship as it was last heard, kept after a restart.
struct StarredShip: Codable, Equatable {
    var id: Int
    var name: String?
    var nameSource: String?
    var typeCode: Int?
    var length: Double?
    var navStatus: Int?
    var direct: Bool            // heard by our own receiver
    var cellSource: String?
    var lat, lon, sog: Double
    var cog, heading: Double?
    var time: Date
    var since: Date?            // when the star was tapped; nil only in one saved before stars ran out

    init?(_ s: Ship, since: Date?) {
        self.since = since
        guard let r = s.report else { return nil }
        id = s.id; name = s.name; nameSource = s.nameSource; typeCode = s.aisTypeCode; length = s.length; navStatus = s.navStatus
        direct = s.source == .ais; cellSource = s.cellSource
        lat = r.coord.latitude; lon = r.coord.longitude; sog = r.sog; cog = r.cog; heading = r.heading; time = r.time
    }

    var ship: Ship {
        let r = Report(coord: .init(latitude: lat, longitude: lon), cog: cog, sog: sog, heading: heading, time: time)
        var s = Ship(id: id, name: name, type: ShipType(aisCode: typeCode), aisTypeCode: typeCode, navStatus: navStatus, length: length)
        s.nameSource = nameSource
        if direct { s.direct = r } else { s.cell = r; s.cellSource = cellSource }
        return s
    }
}

/// The ships to choose from, for the ship list and its search: the map's own ships, the internet's up to 100 nm from the middle
/// of the map, the starred ones wherever they are (Sam), and any ship in the world by its name.
/// Only the map's ships are live. The others never go on the map, and are downloaded only while a list is open.
@MainActor
@Observable
final class ShipList {
    /// How far the list reaches around the middle of the map (Sam). The map itself keeps `CellArea.radiusNM`.
    static let radiusNM = 100.0
    static let refreshEvery: TimeInterval = 120

    /// A ship found by name online, and the town or region it's near.
    struct Found: Identifiable { var ship: Ship; var near: String?; var id: Int { ship.id }
        /// For a list that also has the ship in another part: with the same id in both, a starred ship that moves up can keep its old row drawn.
        var rowID: String { "online\(ship.id)" }
    }
    enum Search { case none, running, done, failed }

    /// A star goes away by itself after a day (Sam).
    static let starFor: TimeInterval = 24 * 3600

    private(set) var starred: [StarredShip] = []
    private(set) var online: Search = .none
    private(set) var open = false
    private var farShips: [Int: Ship] = [:]
    private var found: [Found] = []

    @ObservationIgnored private unowned let store: AppStore
    @ObservationIgnored private let feed: CellFeed
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud = StarCloud()
    @ObservationIgnored private var unstarred: [Int: Date] = [:]      // stars taken off, so an older one from another device doesn't bring them back
    @ObservationIgnored private var fetchedAt: (centre: CLLocationCoordinate2D, time: Date)?
    @ObservationIgnored private var pause = RetryPause()
    @ObservationIgnored private var searchPause = RetryPause()

    init(store: AppStore, feed: CellFeed, defaults: UserDefaults = .standard) {
        self.store = store; self.feed = feed; self.defaults = defaults
        if let d = defaults.data(forKey: "starred") { starred = (try? JSONDecoder().decode([StarredShip].self, from: d)) ?? [] }
        if let d = defaults.data(forKey: "unstarred") { unstarred = (try? JSONDecoder().decode([Int: Date].self, from: d)) ?? [:] }
        for i in starred.indices where starred[i].since == nil { starred[i].since = Date() }
        clearOldStars()
        cloud.onNews = { [weak self] in self?.take($0) }
        cloud.start()
    }

    // MARK: Stars

    func isStarred(_ id: Int) -> Bool { starred.contains { $0.id == id } }

    func toggleStar(_ s: Ship) {
        let now = Date()
        if isStarred(s.id) {
            starred.removeAll { $0.id == s.id }
            unstarred[s.id] = now
            cloud.send(StarNews(at: now), for: s.id)
        } else if let new = StarredShip(s, since: now) {
            starred.append(new)
            unstarred[s.id] = nil
            cloud.send(StarNews(at: now, ship: new), for: s.id)
        }
        save()
    }

    /// The stars of the other devices. For each ship the newest tap counts, wherever it was made.
    private func take(_ news: [Int: StarNews]) {
        let old = Date().addingTimeInterval(-Self.starFor)
        var new = starred
        for (id, n) in news.sorted(by: { $0.value.at < $1.value.at }) where n.at > old {
            let k = new.firstIndex { $0.id == id }
            if let mine = k.flatMap({ new[$0].since }) ?? unstarred[id], mine >= n.at { continue }
            if var s = n.ship {
                s.since = n.at
                // This device may have heard the ship later than the other had when it was starred.
                if let k, new[k].time > s.time { new[k].since = n.at } else if let k { new[k] = s } else { new.append(s) }
                unstarred[id] = nil
            } else {
                if let k { new.remove(at: k) }
                unstarred[id] = n.at
            }
        }
        // And what the others don't know yet, such as stars from before they were shared.
        for s in new { if let at = s.since, at > news[s.id]?.at ?? .distantPast { cloud.send(StarNews(at: at, ship: s), for: s.id) } }
        for (id, at) in unstarred where at > news[id]?.at ?? .distantPast && at > old { cloud.send(StarNews(at: at), for: id) }
        if new != starred { starred = new }
        save()
    }

    /// Stars of more than a day ago go, here and in iCloud.
    func clearOldStars(now: Date = Date()) {
        let old = now.addingTimeInterval(-Self.starFor)
        let gone = starred.contains { ($0.since ?? now) <= old }
        guard gone || unstarred.values.contains(where: { $0 <= old }) else { return }
        if gone { starred.removeAll { ($0.since ?? now) <= old } }
        unstarred = unstarred.filter { $0.value > old }
        cloud.forget(before: old)
        save()
    }

    /// Keeps where each starred ship was last heard, for when it's out of range.
    func noteStarred() {
        clearOldStars()
        var new = starred
        for (i, old) in new.enumerated() {
            if let s = newest(old.id), let n = StarredShip(s, since: old.since), n.time > old.time || (n.name != nil && n.name != old.name) { new[i] = n }
        }
        if new != starred { starred = new; save() }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(starred) { defaults.set(d, forKey: "starred") }
        if let d = try? JSONEncoder().encode(unstarred) { defaults.set(d, forKey: "unstarred") }
    }

    /// The newest this app has of a ship, apart from what its star remembers.
    private func newest(_ id: Int) -> Ship? {
        if let s = store.ships[id], s.report != nil { return s }
        return farShips[id]
    }

    // MARK: What the list shows

    struct Listing {
        var rows: [Ship] = []
        var online: [Found] = []     // by name, from anywhere; none of them is in `rows`
        var hidden = 0               // matches of the search whose type is switched off
        var total = 0
        var counts: [Source: Int] = [:]
    }

    /// Everything a list shows for this search. Starred ships come first in every order, whatever their type (Sam).
    func listing(search: String = "", sort: ShipSort, showHidden: Bool = false) -> Listing {
        let q = Self.query(search), settings = store.settings
        let stars = Set(starred.map(\.id))
        let all = self.all
        var out = Listing(total: all.count)
        for s in all.values { out.counts[s.source, default: 0] += 1 }

        func matches(_ s: Ship) -> Bool { q.isEmpty || s.displayName.lowercased().contains(q) || String(s.id).contains(q) }
        func typeIsOff(_ s: Ship) -> Bool { settings.hiddenTypes.contains(s.type) || settings.hiddenInList.contains(s.type) }
        let any = !q.isEmpty && showHidden
        var list = all.values.filter(matches)
        // Recent holds only the ships that were opened, so nothing from elsewhere.
        var far = q.isEmpty || sort == .recent ? [] : found.filter { all[$0.id] == nil && matches($0.ship) }
        if !q.isEmpty && !any && sort != .recent {
            out.hidden = list.filter { !stars.contains($0.id) && typeIsOff($0) }.count + far.filter { typeIsOff($0.ship) }.count
        }
        if !any {
            list.removeAll { !stars.contains($0.id) && typeIsOff($0) }
            far.removeAll { typeIsOff($0.ship) }
        }

        switch sort {
        case .distance:
            let d = Dictionary(uniqueKeysWithValues: list.map { ($0.id, store.distanceNM(to: $0) ?? .infinity) })
            list.sort { (d[$0.id]!, $0.id) < (d[$1.id]!, $1.id) }
        case .alphabetical:
            list.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .recent:
            var idx: [Int: Int] = [:]
            for (i, id) in store.recent.enumerated() where idx[id] == nil { idx[id] = i }
            list = list.filter { idx[$0.id] != nil || stars.contains($0.id) }.sorted { (idx[$0.id] ?? .max, $0.id) < (idx[$1.id] ?? .max, $1.id) }
        }
        out.rows = list.filter { stars.contains($0.id) } + list.filter { !stars.contains($0.id) }
        out.online = far          // nearest to the map first, as Open Waters sorts them
        return out
    }

    /// Every ship but the ones found by name online. The map's own win: they're live.
    private var all: [Int: Ship] {
        var out: [Int: Ship] = [:]
        if store.settings.cellOn {
            let maxAge = Double(store.settings.cellMaxAgeMin) * 60
            for (id, s) in farShips where s.age < max(maxAge, s.staysFor) { out[id] = s }
        }
        for s in starred where (out[s.id]?.report?.time ?? .distantPast) < s.time { out[s.id] = s.ship }
        for (id, s) in store.ships where s.report != nil { out[id] = s }
        return out
    }

    static func query(_ search: String) -> String { search.trimmingCharacters(in: .whitespaces).lowercased() }

    /// Licences to credit for what the list shows from the internet.
    var sources: Set<String> {
        guard store.settings.cellOn else { return Set(starred.flatMap { [$0.direct ? nil : $0.cellSource, $0.nameSource].compactMap { $0 } }) }
        let ships = all.values.map { $0 } + found.map(\.ship)
        return Set(ships.flatMap { [$0.source == .cell ? $0.cellSource : nil, $0.nameSource].compactMap { $0 } })
    }

    // MARK: Opening a ship

    /// Picks a ship from a list. One that isn't on the map yet is put there, and from then on it's followed live.
    func pick(_ s: Ship) {
        if store.ships[s.id]?.report == nil { store.ships[s.id] = s }
        store.select(s.id)
    }

    // MARK: Downloads

    /// Runs while a list is open.
    func keepFresh() async {
        open = true
        defer { open = false }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// One request for the 100 nm, and one for starred ships beyond it: when the list opens, every 2 minutes, and after the map moved on.
    private func refresh() async {
        guard store.settings.cellOn, !store.inBackground, pause.over else { return }
        let centre = store.map.centre ?? store.me?.coord ?? CLLocationCoordinate2D(latitude: 49.19, longitude: -123.18)
        if let f = fetchedAt, Date().timeIntervalSince(f.time) < Self.refreshEvery, Nav.distanceNM(f.centre, centre) < 10 { return }
        let token = store.settings.cellToken, dLat = Self.radiusNM / 60
        let dLon = min(dLat / max(cos(centre.latitude * .pi / 180), 0.2), 20)
        do {
            let box = (centre.latitude - dLat, centre.longitude - dLon, centre.latitude + dLat, centre.longitude + dLon)
            let res = try await feed.list(box: box, maxAgeMin: store.settings.cellMaxAgeMin, token: token)
            store.took(bytes: res.bytes, credits: res.credits)
            let near = res.vessels.filter { Nav.distanceNM(centre, $0.report.coord) <= Self.radiusNM }
            farShips = Dictionary(near.map { ($0.mmsi, Self.ship($0)) }, uniquingKeysWith: { a, _ in a })

            let away = starred.map(\.id).filter { newest($0) == nil }
            for i in stride(from: 0, to: away.count, by: 10) {       // 10 is what Open Waters allows without a token
                let res = try await feed.places(mmsi: Array(away[i..<min(i + 10, away.count)]), token: token)
                store.took(bytes: res.bytes, credits: res.credits)
                for v in res.vessels {
                    guard let k = starred.firstIndex(where: { $0.id == v.mmsi }), v.report.time > starred[k].time else { continue }
                    var s = Self.ship(v)
                    if s.name == nil { s.name = starred[k].name; s.nameSource = starred[k].nameSource }
                    if let n = StarredShip(s, since: starred[k].since) { starred[k] = n }
                }
            }
            save()
            fetchedAt = (centre, Date())
            pause = RetryPause()
        } catch {
            if !Task.isCancelled { pause.failed() }      // the list was closed: nothing went wrong
        }
    }

    /// Looks a name (or an MMSI) up online, wherever the ship is. Open Waters finds names that start with what was typed, 50 at most.
    /// Call it on every change of the search, and cancel the one before: it waits for a break in the typing.
    func findOnline(_ search: String) async {
        let q = Self.query(search)
        guard q.count >= 3, store.settings.cellOn else { online = .none; found = []; return }
        online = .running
        try? await Task.sleep(for: .milliseconds(600))
        while !Task.isCancelled {
            if searchPause.over, !store.inBackground {
                do {
                    let res = try await feed.find(q, around: store.map.centre ?? store.me?.coord, token: store.settings.cellToken)
                    store.took(bytes: res.bytes, credits: res.credits)
                    guard !Task.isCancelled else { return }
                    found = res.vessels.map { Found(ship: Self.ship($0), near: $0.near) }
                    online = .done
                    searchPause = RetryPause()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    searchPause.failed()
                }
            }
            online = .failed        // no signal: tried again by itself
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static func ship(_ v: CellVessel) -> Ship {
        var s = Ship(id: v.mmsi, name: v.name, type: ShipType(aisCode: v.typeCode), aisTypeCode: v.typeCode, destination: v.destination,
                     navStatus: v.navStatus, length: v.length, cell: v.report, cellSource: v.sourceKind)
        s.nameSource = v.name == nil ? nil : v.sourceKind
        s.more = v.more
        return s
    }
}
