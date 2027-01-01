import Foundation

/// A star put on or taken off, as Sam's devices tell each other. Both are forgotten after 24 hours, as the star itself is.
struct StarNews: Codable, Equatable {
    var at: Date                // when it was tapped
    var ship: StarredShip?      // nil = the star was taken off
}

/// Keeps the starred ships the same on iPad and iPhone (Sam, 2027-01-01), in iCloud's small store for an app's settings.
/// One entry for each ship, and the newest tap wins. Without iCloud the stars stay on the device, as before.
@MainActor
final class StarCloud {
    var onNews: (([Int: StarNews]) -> Void)?
    private let store = NSUbiquitousKeyValueStore.default
    private static let prefix = "star."

    func start() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        store.synchronize()
        look()
    }

    func look() { onNews?(all) }

    private var all: [Int: StarNews] {
        var out: [Int: StarNews] = [:]
        for (key, value) in store.dictionaryRepresentation where key.hasPrefix(Self.prefix) {
            guard let id = Int(key.dropFirst(Self.prefix.count)), let d = value as? Data, let n = try? JSONDecoder().decode(StarNews.self, from: d) else { continue }
            out[id] = n
        }
        return out
    }

    func send(_ n: StarNews, for id: Int) {
        if let d = try? JSONEncoder().encode(n) { store.set(d, forKey: "\(Self.prefix)\(id)") }
    }

    func forget(before old: Date) {
        for (id, n) in all where n.at <= old { store.removeObject(forKey: "\(Self.prefix)\(id)") }
    }
}
