import ActivityKit
import Foundation
import Observation

/// Follow mode (Sam): a status on the iPhone's Lock Screen and at the top of the screen with the time until the ship is at its pilot station.
/// The status can't load anything itself, so the app stays awake by location while a ship is followed, and asks the internet for that one ship.
@MainActor
@Observable
final class ShipFollow {
    private(set) var current: Follow?

    @ObservationIgnored private unowned let store: AppStore
    @ObservationIgnored private let feed: CellFeed
    @ObservationIgnored private var activity: Activity<FollowAttributes>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var asked = Date.distantPast
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var looked = Date.distantPast
    @ObservationIgnored private var sent: (status: Follow.Status, at: Date)?
    private static let key = "follow"

    init(store: AppStore, feed: CellFeed) { self.store = store; self.feed = feed }

    func follows(_ id: Int) -> Bool { current?.mmsi == id }

    /// The app was started again: goes on with a status that is still up, and clears away any other.
    func resume() {
        guard Device.phone else { return }
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Follow.self, from: $0) }
        for a in Activity<FollowAttributes>.activities {
            if let saved, a.attributes.mmsi == saved.mmsi, activity == nil, a.activityState == .active || a.activityState == .stale {
                activity = a
                current = saved
                watchState(a)
            } else {
                Task { await a.end(nil, dismissalPolicy: .immediate) }
            }
        }
        if current == nil { UserDefaults.standard.removeObject(forKey: Self.key) }
        store.applyBackground()
    }

    /// The Follow button. Without a station picked it takes the nearest one.
    func toggle(_ ship: Ship) {
        if follows(ship.id) { stop(); store.mapLetsGo(); return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { store.showToast("Turn On Live Activities in Settings"); return }
        if store.pickedStation(for: ship.id) == nil { store.pickStation(StationAhead.around(ship).first?.station.code, for: ship.id) }
        guard let station = store.pickedStation(for: ship.id) else { return }
        if Follow.arrived(ship, at: station) { store.showToast("Already at \(station.code)"); return }
        stop()
        let new = Follow(mmsi: ship.id, start: Date())
        let status = new.status(ship, to: station, settings: store.settings)
        do {
            let a = try Activity.request(attributes: FollowAttributes(mmsi: ship.id), content: content(status, ship), pushType: nil)
            activity = a
            watchState(a)
        } catch {
            store.showToast("Couldn't Show the Status")
            return
        }
        keep(new)
        sent = (status, Date())
        store.applyBackground()
        store.mapFollows(ship.id)
        if !store.locationAllowed { store.showToast("Turn On Location to Keep It Up to Date") }
    }

    private func keep(_ f: Follow) {
        current = f
        if let d = try? JSONEncoder().encode(f) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// Takes the status away at once, or, for a ship that has arrived, after 15 minutes.
    func stop(_ last: ActivityContent<FollowAttributes.ContentState>? = nil) {
        watch?.cancel(); watch = nil
        asking?.cancel(); asking = nil
        looking?.cancel(); looking = nil
        looked = .distantPast
        if let a = activity { Task { await a.end(last, dismissalPolicy: last == nil ? .immediate : .after(Date().addingTimeInterval(900))) } }
        activity = nil; current = nil; sent = nil
        asked = .distantPast
        UserDefaults.standard.removeObject(forKey: Self.key)
        store.applyBackground()
    }

    /// Every second, also while another app is open.
    func tick() {
        guard let c = current, let a = activity else { return }
        let ship = store.ships[c.mmsi]
        ask(c.mmsi, age: ship?.age ?? .infinity)
        guard let ship, let report = ship.report else { return }
        if c.left == nil, report.sog >= 1 { findLeft(c.mmsi) }      // one that still lies at its berth is asked about once it goes
        guard let station = store.pickedStation(for: c.mmsi) else { stop(); return }      // None was picked
        let status = c.status(ship, to: station, settings: store.settings)
        if status.arrived { stop(content(status, ship)); return }
        guard Follow.worthSending(status, after: sent?.status, sent: sent?.at) else { return }
        sent = (status, Date())
        let new = content(status, ship)
        Task { await a.update(new) }
    }

    private func content(_ s: Follow.Status, _ ship: Ship) -> ActivityContent<FollowAttributes.ContentState> {
        let state = FollowAttributes.ContentState(ship: s.ship, color: s.color, station: s.station, start: s.start, arrival: s.arrival,
                                                  clock: s.clock, half: s.half, heard: s.heard,
                                                  distance: s.distance, speed: s.speed, arrived: s.arrived)
        return ActivityContent(state: state, staleDate: s.arrived ? nil : ship.report?.time.addingTimeInterval(Follow.oldAfter))
    }

    /// Our own receiver and the map's stream come first. This asks only when they've been quiet, as they are off screen.
    private func ask(_ id: Int, age: TimeInterval) {
        guard store.settings.cellOn, age > Follow.askAfter, asking == nil, Date().timeIntervalSince(asked) >= Follow.askAfter else { return }
        asked = Date()
        asking = Task { [weak self] in
            defer { self?.asking = nil }
            guard let self, let res = try? await feed.places(mmsi: [id], token: store.settings.cellToken), !Task.isCancelled else { return }
            store.took(bytes: res.bytes, credits: res.credits)
            store.takeFollowed(res.vessels.filter { $0.mmsi == id })
        }
    }

    /// When the ship left, from its track: one answer of about 10 KB for each Follow. Asked again after 5 minutes only when there was no answer.
    private func findLeft(_ id: Int) {
        guard store.settings.cellOn, looking == nil, Date().timeIntervalSince(looked) >= 300 else { return }
        looked = Date()
        looking = Task { [weak self] in
            defer { self?.looking = nil }
            guard let self, let res = try? await feed.track(mmsi: id, hours: Follow.trackHours, token: store.settings.cellToken), !Task.isCancelled,
                  var f = current, f.mmsi == id else { return }
            store.took(bytes: res.bytes, credits: res.credits)
            f.left = Follow.left(res.points).map { min($0, Date()) } ?? f.start
            keep(f)
        }
    }

    /// Swiped off the Lock Screen, or ended by iOS after 8 hours: then the app stops following too.
    private func watchState(_ a: Activity<FollowAttributes>) {
        watch = Task { [weak self] in
            for await s in a.activityStateUpdates where s == .dismissed || s == .ended {
                guard !Task.isCancelled else { return }
                self?.stop()
                return
            }
        }
    }
}
