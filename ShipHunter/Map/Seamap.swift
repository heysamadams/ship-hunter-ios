import Foundation

/// Test run (Settings › Testing): the Open Waters Seamap in place of the Esri chart.
/// Its style comes from Open Waters and is kept on the iPad in a day and a night version, so the map still opens
/// without internet. Areas already looked at then come from MapLibre's own cache.
///
/// The tiles are free for non-commercial use only (https://openwaters.io/license/). Get Open Waters' permission
/// before this becomes more than a test. The credits show under MapLibre's (i) button. Not for navigation.
enum Seamap {
    private static let source = URL(string: "https://tiles.openwaters.io/seamap/style.json")!

    /// Layers that the Depth Lines and Shipping Lanes switches turn on and off.
    static let depthLayers = ["contour-lines", "contour-labels", "soundings"]
    static let laneLayers = ["TSS-separation-zone", "TSS-crossing-zone", "TSS-separation-lane-arrows",
                             "TSS-separation-boundary", "TSS-separation-line"]

    private static func file(dark: Bool) -> URL {
        URL.applicationSupportDirectory.appending(path: "Seamap/\(dark ? "night" : "day").json")
    }

    /// The saved style, or nil before the first download.
    static func styleURL(dark: Bool) -> URL? {
        let f = file(dark: dark)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    /// Gets the current style. Its symbols are served beside it and have to match, so this runs at every start.
    static func download() async throws {
        var req = URLRequest(url: source)
        req.timeoutInterval = 20
        req.setValue(CellFeed.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let nightData = night(data) else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: file(dark: true).deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file(dark: false), options: .atomic)
        try nightData.write(to: file(dark: true), options: .atomic)
    }

    // MARK: - Night version

    /// Seamap only comes in day colours. This gives every colour in the style the same treatment that
    /// `MapController.applyAppearance` gives the Esri tiles at night. Returns nil if the data isn't a map style.
    static func night(_ data: Data) -> Data? {
        guard var style = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let layers = style["layers"] as? [[String: Any]] else { return nil }
        style["layers"] = layers.map { layer in
            var layer = layer
            if var paint = layer["paint"] as? [String: Any] {
                for (key, value) in paint where key.hasSuffix("-color") { paint[key] = darken(value) }
                layer["paint"] = paint
            }
            return layer
        }
        return try? JSONSerialization.data(withJSONObject: style)
    }

    /// A colour, or an expression with colours in it. Other words in an expression are left alone.
    private static func darken(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(darken) }
        guard let text = value as? String, let c = rgba(text) else { return value }
        // Hue turned by 180°, 40% less saturation, then lightness inverted between 0.815 and 0.05.
        let sum = c.r + c.g + c.b, grey = sum / 3
        let out = [c.r, c.g, c.b].map { v -> Int in
            let turned = (sum - v) * 2 / 3 - v / 3
            let muted = turned + (grey - turned) * 0.4
            return Int((min(1, max(0, 0.815 - 0.765 * muted)) * 255).rounded())
        }
        return "rgba(\(out[0]),\(out[1]),\(out[2]),\(c.a))"
    }

    /// Reads #rgb, #rrggbb, rgb(), rgba() and the two colour names the style uses for ink. Channels are 0 to 1.
    private static func rgba(_ text: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        if text == "black" { return (0, 0, 0, 1) }
        if text == "gray" { return (0.5, 0.5, 0.5, 1) }
        if text.hasPrefix("#") {
            var hex = String(text.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let v = Int(hex, radix: 16) else { return nil }
            return (Double(v >> 16) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255, 1)
        }
        guard text.hasPrefix("rgb"), let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return nil }
        let n = text[text.index(after: open)...].dropLast().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard n.count == 3 || n.count == 4 else { return nil }
        return (n[0] / 255, n[1] / 255, n[2] / 255, n.count == 4 ? n[3] : 1)
    }
}
