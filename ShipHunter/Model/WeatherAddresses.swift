import Foundation

/// Where the weather comes from. The app has today's addresses built in, and looks for newer ones in a small file on the
/// Ship Hunter page on GitHub, so when a service moves, changing that file is enough and nobody needs a new build (Sam, 150).
/// It helps when an address changes, not when a service changes how it writes its answers.
struct WeatherAddresses: Equatable {
    var stations = "https://api.weather.gc.ca/collections/swob-realtime/items"
    var bulletins = "https://api.weather.gc.ca/collections/bulletins-realtime/items"
    var buoys = "https://dd.weather.gc.ca/{day}/WXO-DD/observations/swob-ml/marine/moored-buoys/{day}/{buoy}/{time}-{buoy}-AUTO-swob.xml"
    var airports = "https://aviationweather.gov/api/data/metar"

    static let file = URL(string: "https://heysamadams.github.io/ship-hunter/weather.json")!

    /// Nil when it isn't the file. An address that is missing or not allowed is the built-in one.
    static func read(_ data: Data) -> WeatherAddresses? {
        guard data.count < 20_000, let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var a = WeatherAddresses()
        func take(_ key: String, _ into: WritableKeyPath<WeatherAddresses, String>, _ hosts: [String], holds: [String] = []) {
            guard let s = d[key] as? String, holds.allSatisfy({ s.contains($0) }) else { return }
            let plain = holds.reduce(s) { $0.replacingOccurrences(of: $1, with: "0") }
            guard !plain.contains(where: { "{}?#".contains($0) }), let u = URL(string: plain), allowed(u, hosts) else { return }
            a[keyPath: into] = s
        }
        take("stations", \.stations, canada)
        take("bulletins", \.bulletins, canada)
        take("buoys", \.buoys, canada, holds: ["{day}", "{buoy}", "{time}"])
        take("airports", \.airports, usa)
        return a
    }

    /// Only the two governments' own servers (Sam: official sources), whatever the file says.
    static let canada = ["weather.gc.ca", "ec.gc.ca", "canada.ca"], usa = ["aviationweather.gov", "weather.gov", "noaa.gov"]

    static func allowed(_ u: URL, _ hosts: [String]) -> Bool {
        guard u.scheme == "https", let host = u.host?.lowercased(), u.user == nil, u.password == nil, u.port == nil else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: - The last ones read, for when the page can't be reached

    private static let key = "wxaddresses"
    static func saved(_ d: UserDefaults = .standard) -> WeatherAddresses { d.data(forKey: key).flatMap(read) ?? WeatherAddresses() }
    static func save(_ data: Data, _ d: UserDefaults = .standard) { d.set(data, forKey: key) }
}
