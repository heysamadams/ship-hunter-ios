import Foundation
import Observation

/// Fetches the wind at the weather stations straight from Environment Canada, about once a minute while the app is on screen.
/// Their rules (eccc-msc.github.io/open-data): no key, a User-Agent, and no more than about one request a second.
@MainActor @Observable
final class WindWatch {
    private(set) var stations: [String: WindStation] = [:]
    private(set) var reports: [String: KeeperReport] = [:]           // by the lighthouse's id
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var kinds: Set<WindStation.Kind> = []
    @ObservationIgnored private var asked: [String: Date] = [:]      // when each buoy was last asked for older readings too
    @ObservationIgnored private var hourRead: Date?                  // when the last hour's readings were fetched along

    @ObservationIgnored private var bulletins: Set<String> = []      // the keepers' bulletins already read
    @ObservationIgnored private var bulletinsAsked = Date.distantPast

    /// Only what Settings › Weather shows is fetched. With nothing switched on, or off screen, nothing is.
    func run(_ wanted: Set<WindStation.Kind>) {
        task?.cancel()
        kinds = wanted
        asked = [:]; hourRead = nil
        guard !wanted.isEmpty else { task = nil; return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let began = Date()
                let fine = await self?.round() ?? true
                // Without a signal, try again sooner than the next minute.
                try? await Task.sleep(for: .seconds(max(5, (fine ? 60 : 25) - Date().timeIntervalSince(began))))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    /// False when nothing could be fetched.
    private func round() async -> Bool {
        var fine = true
        if !kinds.isDisjoint(with: [.lighthouse, .land]) {
            let now = Date(), hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
            func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
            // The stations that report every minute, or every quarter of an hour, and then the hourly ones, which all measure on the hour.
            var spans = [iso(now.addingTimeInterval(-600)) + "/.."]
            if hourRead == nil { spans.append(iso(hour.addingTimeInterval(-3600))) }
            if hourRead.map({ $0 < hour.addingTimeInterval(1800) }) ?? true { spans.append(iso(hour)) }
            var all = true
            for s in spans {
                if let got = await shore(s) { take(got) } else { all = false }
                await pause()
                if Task.isCancelled { return true }
            }
            if all { hourRead = now } else { fine = false }
        }
        if kinds.contains(.buoy) {
            var misses = 0
            for b in WeatherBuoy.all {
                let now = Date(), times = b.toAsk(at: now, have: stations[b.id]?.measured, asked: asked[b.id])
                if times.isEmpty { continue }
                var answered = true
                for t in times {
                    let (data, ok) = await get(b.url(t))
                    if Task.isCancelled { return true }
                    if !ok { answered = false; misses += 1; break }
                    await pause()
                    if let r = data.flatMap(b.read) { take([r]); break }
                }
                if answered, times.count > 1 || asked[b.id] == nil || now.timeIntervalSince(times[0]) >= 900 { asked[b.id] = now }
                if misses >= 3 { return false }      // no signal: the others won't do better now
            }
            if misses > 0 { fine = false }
        }
        if kinds.contains(.lighthouse), Date().timeIntervalSince(bulletinsAsked) >= 240 {
            if await readKeepers() { bulletinsAsked = Date() } else { fine = false }
        }
        return fine
    }

    /// The lighthouse keepers' reports. New ones come every three hours or so, and special ones in between when the weather turns:
    /// every 4 minutes a short list says which there are, and only those not read yet are fetched.
    private func readKeepers() async -> Bool {
        let from = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-KeeperReport.goneAfter))
        var u = URLComponents(string: "https://api.weather.gc.ca/collections/bulletins-realtime/items")!
        u.queryItems = [("f", "json"), ("limit", "200"), ("issuer_code", "CWVR"), ("type", "SX"), ("datetime", from + "/..")].map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = u.url, let data = await get(url).data, let list = try? JSONDecoder().decode(BulletinList.self, from: data) else { return false }
        var all = true
        for b in list.features where KeeperReport.isReport(b.id) && !bulletins.contains(b.id) {
            await pause()
            if Task.isCancelled { return false }
            guard let url = URL(string: b.properties.url), url.scheme == "https", url.host == "dd.weather.gc.ca" else { continue }
            let (text, ok) = await get(url)
            guard let text else { if !ok { all = false }; continue }
            bulletins.insert(b.id)
            var next = reports
            for (id, r) in KeeperReport.read(String(decoding: text, as: UTF8.self)) where r.time >= next[id]?.time ?? .distantPast { next[id] = r }
            if next != reports { reports = next; onChange?() }
        }
        bulletins.formIntersection(list.features.map(\.id))
        return all
    }

    private struct BulletinList: Decodable {
        struct Item: Decodable { struct Props: Decodable { let url: String }; let id: String; let properties: Props }
        let features: [Item]
    }

    private func take(_ got: [WindStation]) {
        var next = stations
        for s in got { next[s.id] = WindStation.pick(next[s.id], s) }
        next = next.filter { !$0.value.isGone(at: Date()) }
        if next != stations { stations = next; onChange?() }
    }

    private func pause() async { try? await Task.sleep(for: .seconds(1)) }

    private func shore(_ span: String) async -> [WindStation]? {
        var u = URLComponents(string: "https://api.weather.gc.ca/collections/swob-realtime/items")!
        u.queryItems = [("f", "json"), ("limit", "2000"), ("bbox", "-137,48,-122,55.5"), ("data_pvdr-value", "MSC"), ("datetime", span),
                        ("properties", WindStation.shoreFields.joined(separator: ","))].map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = u.url, let data = await get(url).data else { return nil }
        return await Task.detached { try? WindStation.shore(data) }.value     // hundreds of readings: not on the main thread
    }

    /// No data with `ok`: the server answered that there is no such reading, yet.
    private func get(_ url: URL) async -> (data: Data?, ok: Bool) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 15
        req.setValue(CellFeed.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req), let code = (resp as? HTTPURLResponse)?.statusCode else { return (nil, false) }
        return code == 200 ? (data, true) : (nil, code == 404)
    }
}
