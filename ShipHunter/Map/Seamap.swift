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
        URL.cachesDirectory.appending(path: "Seamap/\(dark ? "night" : "day").json")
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
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let day = adapt(data, dark: false), let night = adapt(data, dark: true) else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: file(dark: true).deletingLastPathComponent(), withIntermediateDirectories: true)
        try day.write(to: file(dark: false), options: .atomic)
        try night.write(to: file(dark: true), options: .atomic)
    }

    // MARK: - Changes to the style

    /// Makes the web style work in MapLibre on the iPad, and gives it night colours, which it doesn't have itself.
    /// Returns nil if the data isn't a map style.
    static func adapt(_ data: Data, dark: Bool) -> Data? {
        guard var style = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let layers = style["layers"] as? [[String: Any]] else { return nil }
        style["layers"] = layers.map { layer in
            var layer = layer
            if let layout = layer["layout"] as? [String: Any] { layer["layout"] = adaptLayout(layout) }
            if dark { layer["paint"] = nightPaint(layer) }
            return layer
        }
        return try? JSONSerialization.data(withJSONObject: style)
    }

    private static func adaptLayout(_ layout: [String: Any]) -> [String: Any] {
        var layout = layout
        // MapLibre on iOS doesn't know "icon-overlap" and would hide most lights, marks and lane arrows.
        for kind in ["icon", "text"] {
            if let overlap = layout.removeValue(forKey: "\(kind)-overlap") as? String {
                layout["\(kind)-allow-overlap"] = overlap == "always"
            }
        }
        // Symbols name a list of images and use the first one that exists. Until the symbols are downloaded, MapLibre
        // on iOS takes the first of the list, so buoys, whose list starts with one that is empty for most, didn't show.
        if var images = layout["icon-image"] as? [Any], images.first as? String == "coalesce", images.count > 2,
           let first = images[1] as? [Any], let choice = first.last as? [Any],
           choice.first as? String == "case", choice.last as? String == "" {
            images.remove(at: 1)
            layout["icon-image"] = images
        }
        return layout
    }

    /// Every colour gets the treatment that `MapController.applyAppearance` gives the Esri tiles at night.
    private static func nightPaint(_ layer: [String: Any]) -> [String: Any] {
        var paint = layer["paint"] as? [String: Any] ?? [:]
        // Colours that the style leaves out are black.
        let inks = ["line": "line-color", "circle": "circle-color", "symbol": "text-color"]
        if let type = layer["type"] as? String, let ink = inks[type], paint[ink] == nil { paint[ink] = "black" }
        // Strong colours of the chart itself (lanes, ferries, light sectors) stay: they read well on dark water.
        let keepStrong = layer["source"] as? String == "seamap"
        for (key, value) in paint where key.hasSuffix("-color") { paint[key] = darken(value, keepStrong: keepStrong) }
        // The dotted blue of lakes and unsurveyed water is an image, so it can only be faded.
        if (paint["fill-pattern"] as? String)?.hasSuffix(":unsurveyed") == true { paint["fill-opacity"] = 0.35 }
        return paint
    }

    /// A colour, or an expression with colours in it. Other words in an expression are left alone.
    private static func darken(_ value: Any, keepStrong: Bool) -> Any {
        if let list = value as? [Any] { return list.map { darken($0, keepStrong: keepStrong) } }
        guard let text = value as? String, let c = rgba(text) else { return value }
        if keepStrong, max(c.r, c.g, c.b) - min(c.r, c.g, c.b) > 0.4 { return value }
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
