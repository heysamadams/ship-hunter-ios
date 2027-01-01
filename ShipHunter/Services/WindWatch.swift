import Foundation
import Observation

/// Fetches the wind at the weather stations straight from Environment Canada, about once a minute while the app is on screen,
/// and the airports' METARs from the U.S. Aviation Weather Center every 2 minutes (aviationweather.gov/data/api: no key, up to 100 requests a minute).
/// Their rules (eccc-msc.github.io/open-data): no key, a User-Agent, and no more than about one request a second.
@MainActor @Observable
final class WindWatch {
    private(set) var stations: [String: WindStation] = [:]
    private(set) var reports: [String: KeeperReport] = [:]           // by the lighthouse's id
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var kinds: Set<WindStation.Kind> = []
    @ObservationIgnored private var asked: [String: Date] = [:]      // when each buoy was last asked for older readings too
    @ObservationIgnored private var newest: Date?                    // when the newest reading fetched so far was published; nil = start with a full picture
    @ObservationIgnored private var hourRead: Date?                  // when the hour's readings were last fetched along

    @ObservationIgnored private var bulletins: Set<String> = []      // the keepers' bulletins already read
    @ObservationIgnored private var bulletinsAsked = Date.distantPast
    @ObservationIgnored private var airportsAsked = Date.distantPast
    @ObservationIgnored private var addresses = WeatherAddresses.saved()
    @ObservationIgnored private var addressesAsked = Date.distantPast

    /// Only what Settings › Weather shows is fetched. With nothing switched on, or off screen, nothing is.
    func run(_ wanted: Set<WindStation.Kind>) {
        task?.cancel()
        kinds = wanted
        asked = [:]; newest = nil; hourRead = nil; airportsAsked = .distantPast
        guard !wanted.isEmpty else { task = nil; return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let began = Date()
                await self?.readAddresses()
                if Task.isCancelled { return }
                let fine = await self?.round() ?? true
                if !fine { self?.troubled = true }
                // Without a signal, try again sooner than the next minute.
                try? await Task.sleep(for: .seconds(max(5, (fine ? 60 : 25) - Date().timeIntervalSince(began))))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    /// Something couldn't be fetched since the addresses were last looked up. Mostly that's the signal, but a service may have moved.
    @ObservationIgnored private var troubled = false

    /// Looks for moved services: when the weather starts, then every 6 hours, and every 15 minutes while something can't be fetched.
    /// Without an answer the last addresses stay.
    private func readAddresses() async {
        guard Date().timeIntervalSince(addressesAsked) >= (troubled ? 900 : 6 * 3600) else { return }
        let (data, _) = await get(WeatherAddresses.file)
        if Task.isCancelled { return }
        addressesAsked = Date(); troubled = false
        guard let data, let new = WeatherAddresses.read(data) else { return }
        WeatherAddresses.save(data)
        guard new != addresses else { return }
        addresses = new
        asked = [:]; newest = nil; hourRead = nil; airportsAsked = .distantPast; bulletinsAsked = .distantPast     // a full picture from the new place
    }

    /// False when nothing could be fetched.
    private func round() async -> Bool {
        var fine = true
        if !kinds.isDisjoint(with: [.lighthouse, .land]) {
            if !(await readShore()) { fine = false }
            if Task.isCancelled { return true }
        }
        // A special one is out 1 to 3 minutes after it's measured, the hourly ones about 8. All of them in one answer of about 3 KB.
        if kinds.contains(.airport), Date().timeIntervalSince(airportsAsked) >= 110 {
            let (data, _) = await get(AirportReport.url(addresses.airports))
            if Task.isCancelled { return true }
            if let got = data.flatMap({ try? AirportReport.read($0) }) { take(got); airportsAsked = Date() } else { fine = false }
        }
        if kinds.contains(.buoy) {
            var misses = 0
            for b in WeatherBuoy.all {
                let now = Date(), times = b.toAsk(at: now, have: stations[b.id]?.measured, asked: asked[b.id])
                if times.isEmpty { continue }
                var answered = true
                for t in times {
                    let (data, ok) = await get(b.url(t, addresses.buoys))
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

    /// The lighthouses and stations on land. First a full picture. Then every minute only what was published last, in one small answer:
    /// some stations report every minute, most once an hour on the hour, out up to 20 minutes later.
    private func readShore() async -> Bool {
        let now = Date(), hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
        let since = iso(now.addingTimeInterval(-WindStation.goneAfter)) + "/.."
        // Off for more than 10 minutes, by the signal: start again.
        if let last = newest, now.timeIntervalSince(last) < 600 {
            guard var got = await shore(since, newest: 80) else { return false }
            // More came out than fits in there: ask again for enough.
            if got.count >= 80, let first = got.published?.lowerBound, first > last.addingTimeInterval(-30) {
                await pause()
                guard let more = await shore(since, newest: 600) else { return false }
                got = more
            }
            take(got.stations)
            newest = max(last, got.published?.upperBound ?? last)
            // Once an hour, when they are all out, the whole hour again, so a reading that slipped through isn't missed for long.
            if let read = hourRead, read < hour.addingTimeInterval(1500), now >= hour.addingTimeInterval(1500) {
                await pause()
                guard let all = await shore(iso(hour)) else { return false }
                take(all.stations); hourRead = now
            }
            return true
        }
        var last: Date?
        for span in [iso(now.addingTimeInterval(-600)) + "/..", iso(hour.addingTimeInterval(-3600)), iso(hour)] {
            guard let got = await shore(span) else { return false }
            take(got.stations)
            if let p = got.published?.upperBound { last = max(last ?? p, p) }
            await pause()
            if Task.isCancelled { return true }
        }
        newest = last; hourRead = now
        return true
    }

    /// The lighthouse keepers' reports. New ones come every three hours or so, and special ones in between when the weather turns:
    /// every 4 minutes a short list says which there are, and only those not read yet are fetched.
    private func readKeepers() async -> Bool {
        let from = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-KeeperReport.goneAfter))
        var u = URLComponents(string: addresses.bulletins) ?? URLComponents()
        u.queryItems = [("f", "json"), ("limit", "200"), ("issuer_code", "CWVR"), ("type", "SX"), ("datetime", from + "/..")].map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = u.url, let data = await get(url).data, let list = try? JSONDecoder().decode(BulletinList.self, from: data) else { return false }
        var all = true
        for b in list.features where KeeperReport.isReport(b.id) && !bulletins.contains(b.id) {
            await pause()
            if Task.isCancelled { return false }
            guard let url = URL(string: b.properties.url), WeatherAddresses.allowed(url, WeatherAddresses.canada) else { continue }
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

    /// The readings measured in a span of time; with `newest`, only that many, the last ones published.
    private func shore(_ span: String, newest: Int? = nil) async -> WindStation.Answer? {
        var u = URLComponents(string: addresses.stations) ?? URLComponents()
        var ask = [("f", "json"), ("limit", String(newest ?? 2000)), ("bbox", "-137,48,-122,55.5"), ("data_pvdr-value", "MSC"), ("datetime", span),
                   ("properties", WindStation.shoreFields.joined(separator: ","))]
        if newest != nil { ask.append(("sortby", "-processed_date_tm")) }
        u.queryItems = ask.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = u.url, let data = await get(url).data else { return nil }
        return await Task.detached { try? WindStation.answer(data) }.value     // hundreds of readings: not on the main thread
    }

    /// No data with `ok`: the server answered that there is no such reading, yet.
    private func get(_ url: URL?) async -> (data: Data?, ok: Bool) {
        guard let url else { return (nil, false) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 15
        req.setValue(CellFeed.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req), let code = (resp as? HTTPURLResponse)?.statusCode else { return (nil, false) }
        return code == 200 ? (data, true) : (nil, code == 404)
    }
}
