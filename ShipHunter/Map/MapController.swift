import UIKit
import MapLibre
import CoreLocation

/// Owns the MapLibre map: chart layers, ships, helicopter, rings, vectors and camera.
@MainActor
final class MapController: NSObject, @preconcurrency MLNMapViewDelegate, UIGestureRecognizerDelegate {
    weak var store: AppStore?
    private(set) var mapView: MLNMapView?
    private var style: MLNStyle?
    private var styleDark: Bool?
    private var heliFaded = false
    private var registeredImages = Set<String>()

    private var shipsSrc: MLNShapeSource?
    private var shipVecSrc: MLNShapeSource?
    private var parkedSrc: MLNShapeSource?
    private var overlaySrc: MLNShapeSource?
    private var overlayPtsSrc: MLNShapeSource?
    private var heliSrc: MLNShapeSource?
    private var markSrc: MLNShapeSource?
    private var trailSrc: MLNShapeSource?
    private var windSrc: MLNShapeSource?
    private var ignoreRegionChange = false
    private weak var pan: UIPanGestureRecognizer?   // MapLibre's own one-finger drag
    private var lockedDrag = CGPoint.zero           // how far the map has been pulled while locating
    private var turnsNorth = false                  // Pan Mode North Up: turn the map once the drag is over
    private var holdsNorth = false                  // following a ship in North Up, until the map is turned by hand
    private var dragging: Bool { pan?.state == .began || pan?.state == .changed }
    var bottomInset: CGFloat = 0 { didSet { if oldValue != bottomInset { ownShipMoved() } } }
    var rightInset: CGFloat = 0 { didSet { if oldValue != rightInset { ownShipMoved() } } }   // gPad, with the iPad on its side
    var topInset: CGFloat = 0        // how much of the map the top bars cover
    var markToShow: SavedTime?
    var opensHere = true             // the map still has to go to where the iPad is

    var centre: CLLocationCoordinate2D? { mapView?.centerCoordinate }

    // MARK: - Setup

    func makeMapView() -> MLNMapView {
        let mv = MLNMapView(frame: .zero, styleURL: Chart.styleURL)
        mv.delegate = self
        mv.maximumZoomLevel = Chart.zoomRange.upperBound
        mv.minimumZoomLevel = Chart.zoomRange.lowerBound
        mv.compassView.isHidden = true
        mv.attributionButton.isHidden = true   // CreditsButton has all credits in one place
        mv.showsScale = false
        mv.automaticallyAdjustsContentInset = false
        mv.isPitchEnabled = false
        mv.setCenter(store?.lastPlace ?? CLLocationCoordinate2D(latitude: 49.1939, longitude: -123.1844), zoomLevel: 11, animated: false)  // else YVR
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        for g in mv.gestureRecognizers ?? [] where (g as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 {
            tap.require(toFail: g)
        }
        mv.addGestureRecognizer(tap)
        // Two-finger measure (ForeFlight style): hold two fingers still for half a second. Moving them is a pinch-zoom.
        let hold = TwoFingerHold(target: self, action: #selector(measureHold(_:)))
        hold.delegate = self
        mv.addGestureRecognizer(hold)
        pan = mv.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first { $0.maximumNumberOfTouches == 1 }
        pan?.addTarget(self, action: #selector(panChanged(_:)))
        mv.gestureRecognizers?.compactMap { $0 as? UIPinchGestureRecognizer }.first?.addTarget(self, action: #selector(pinchChanged(_:)))
        mapView = mv
        return mv
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        self.style = style
        registeredImages = []
        styleDark = nil
        heliFaded = false

        let ships = MLNShapeSource(identifier: "ships", shape: nil, options: nil)
        let parked = MLNShapeSource(identifier: "parked", shape: nil, options: nil)
        let ov = MLNShapeSource(identifier: "overlay", shape: nil, options: nil)
        let ovp = MLNShapeSource(identifier: "overlaypts", shape: nil, options: nil)
        let heli = MLNShapeSource(identifier: "heli", shape: nil, options: nil)
        let mark = MLNShapeSource(identifier: "mark", shape: nil, options: nil)
        let svec = MLNShapeSource(identifier: "shipvecs", shape: nil, options: nil)
        [ships, parked, ov, ovp, heli, mark, svec].forEach(style.addSource)
        shipVecSrc = svec
        let trails = MLNShapeSource(identifier: "trails", shape: nil, options: nil)
        style.addSource(trails)
        trailSrc = trails
        let wind = MLNShapeSource(identifier: "wind", shape: nil, options: nil)
        style.addSource(wind)
        windSrc = wind
        shipsSrc = ships; parkedSrc = parked; overlaySrc = ov; overlayPtsSrc = ovp; heliSrc = heli; markSrc = mark

        // Lines: rings (white with thin black edge), track vector (blue, black edge), course line (magenta, black edge)
        func line(_ id: String, kind: String, color: UIColor, width: Double, under: Bool) -> MLNLineStyleLayer {
            let l = MLNLineStyleLayer(identifier: id, source: ov)
            l.predicate = NSPredicate(format: "kind == %@", kind)
            l.lineColor = NSExpression(forConstantValue: color)
            l.lineWidth = NSExpression(forConstantValue: width)
            l.lineCap = NSExpression(forConstantValue: "round")
            l.lineJoin = NSExpression(forConstantValue: "round")
            if under { l.lineOpacity = NSExpression(forConstantValue: 0.85) }
            return l
        }
        // Breadcrumb trails, under everything else we draw. ForeFlight's thickness (2.6 pt, measured on Sam's screenshot
        // against its 6 pt route line) with a 0.8 pt black edge (Sam).
        // With Gluten-Free on, the helicopter's is a dashed line in the colour of toast (Sam): layers of their own, because dashes can't follow an attribute.
        for (id, width, color, dashed) in [("trailO", 4.2, NSExpression(forConstantValue: UIColor.black), false), ("trail", 2.6, NSExpression(forKeyPath: "color"), false),
                                           ("toastO", 4.2, NSExpression(forConstantValue: UIColor.black), true), ("toast", 2.6, NSExpression(forKeyPath: "color"), true)] {
            let l = MLNLineStyleLayer(identifier: id, source: trails)
            l.predicate = NSPredicate(format: dashed ? "toast == YES" : "toast == NO")
            l.lineColor = color
            l.lineWidth = NSExpression(forConstantValue: width)
            // 6 pt and 9 pt between, before the round ends. Counted in line widths, so the black edge stays in step with the line.
            if dashed { l.lineDashPattern = NSExpression(forConstantValue: [6 / width, 9 / width].map { NSNumber(value: $0) }) }
            l.lineCap = NSExpression(forConstantValue: "round")
            l.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(l)
        }

        // Wind at the weather stations, under the ships. Beside the station, so its buoy or light stays in plain view (Sam): moved on the screen,
        // not on the map, so also in Track Up. The arrow turns with the map, because its direction is true (Sam); the number stays upright.
        for (id, icon, at) in [("windArrows", "arrow", Self.windArrowAt), ("windSpeeds", "speed", Self.windSpeedAt)] {
            let l = MLNSymbolStyleLayer(identifier: id, source: wind)
            configureIcon(l, image: NSExpression(forKeyPath: icon), rotate: id == "windArrows")
            if id == "windArrows" { l.predicate = NSPredicate(format: "blows == YES") }     // none in a calm, or without a direction
            l.iconTranslation = NSExpression(forConstantValue: NSValue(cgVector: at))
            l.iconTranslationAnchor = NSExpression(forConstantValue: "viewport")
            l.iconOpacity = NSExpression(forKeyPath: "strength")
            l.minimumZoomLevel = Self.windFromZoom
            style.addLayer(l)
        }

        image("src-ais") { MapImages.dot(hex: Source.ais.hex) }
        image("src-cell") { MapImages.dot(hex: Source.cell.hex) }
        // Ship track vectors: type colour (prototype), length from Settings
        func vectors(_ id: String, _ which: String) {
            let l = MLNLineStyleLayer(identifier: id, source: svec)
            l.predicate = NSPredicate(format: which)
            l.lineColor = NSExpression(forKeyPath: "color")
            l.lineWidth = NSExpression(forConstantValue: 4)
            l.lineOpacity = NSExpression(forConstantValue: 0.9)
            l.lineCap = NSExpression(forConstantValue: "round")
            style.addLayer(l)
        }
        func symbols(_ id: String, _ src: MLNShapeSource, _ which: String, image: NSExpression, rotate: Bool = false, offset: CGVector? = nil, fromZoom: Float = 0) {
            let l = MLNSymbolStyleLayer(identifier: id, source: src)
            l.predicate = NSPredicate(format: which)
            configureIcon(l, image: image, rotate: rotate)
            if let offset { l.iconOffset = NSExpression(forConstantValue: NSValue(cgVector: offset)) }
            l.minimumZoomLevel = fromZoom
            style.addLayer(l)
        }
        let icon = NSExpression(forKeyPath: "icon"), dot = NSExpression(forKeyPath: "src"), oldRing = NSExpression(forConstantValue: "old-ring")
        // Source dot (prototype .mk .src): 12 pt, white 2 pt edge, blue = AIS (our receiver),
        // green = CELL; upper right of the ship, hidden when zoomed out past 10.
        let dotAt = CGVector(dx: 18, dy: -16)

        // All ships but the selected one, which is only ever in `ships`
        vectors("shipvec", "sel == NO")
        symbols("parkedLayer", parked, "sel == NO", image: icon, rotate: true, fromZoom: 12)
        symbols("shipLayer", ships, "sel == NO", image: icon, rotate: true)
        // Old signal: above the icon and the selected ship's disc, which used to hide it (Sam)
        symbols("oldring", ships, "old == YES AND sel == NO", image: oldRing)
        symbols("psrc", parked, "sel == NO", image: dot, offset: dotAt, fromZoom: 12)
        symbols("ssrc", ships, "sel == NO", image: dot, offset: dotAt, fromZoom: 10)

        // Names (images, beside the icon). Ships: names from zoom 10 (3 minus taps further out than before, 1 zoom level a tap; Sam),
        // big ships at anchor included. Small craft sitting still (`isMarinaClutter`): zoom 12, to keep marinas clean (Sam);
        // the selected ship always. Other names skip any spot where they'd cover another name, so busy
        // anchorages like English Bay don't turn into a pile of labels. The ship icons always show.
        // Placement goes top layer first, so the marina names sit BELOW the other names (they used to sit above
        // and won every clash); inside a layer big ships go first ("rank"), so a big ship's name is the one that shows.
        // Under the course line, except the selected ship's (Sam), so the rings and the track vector cross them too.
        func names(_ id: String, _ src: MLNShapeSource, _ which: String, fromZoom: Float) {
            let l = MLNSymbolStyleLayer(identifier: id, source: src)
            l.predicate = NSPredicate(format: which)
            configureIcon(l, image: NSExpression(forKeyPath: "label"), rotate: false)
            l.iconAnchor = NSExpression(forConstantValue: "left")
            l.iconOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 30, dy: 0)))
            l.iconIgnoresPlacement = NSExpression(forConstantValue: false)   // no other name, a buoy's included, is written across it
            if id != "selname" {
                l.iconAllowsOverlap = NSExpression(forConstantValue: false)
                l.symbolSortKey = NSExpression(forKeyPath: "rank")
            }
            l.minimumZoomLevel = fromZoom
            style.addLayer(l)
        }
        names("pnames", parked, "sel == NO", fromZoom: 12)
        names("names", ships, "sel == NO", fromZoom: 10)

        // The course line: above the other ships and their names, below the selected one (Sam).
        // Magenta as thick as ForeFlight's route line (6 pt). Black edge 0.8 pt a side, thinner than theirs (Sam)
        style.addLayer(line("courseO", kind: "course", color: .black, width: 7.6, under: false))
        style.addLayer(line("course", kind: "course", color: .shMagenta, width: 6, under: false))

        // The selected ship, on top of the line
        vectors("selvec", "sel == YES")
        symbols("selring", ships, "sel == YES", image: NSExpression(forConstantValue: "sel-ring"))
        symbols("selship", ships, "sel == YES", image: icon, rotate: true)
        symbols("seloldring", ships, "old == YES AND sel == YES", image: oldRing)
        symbols("selsrc", ships, "sel == YES", image: dot, offset: dotAt, fromZoom: 10)

        // Distance rings: above the course line and the ship icons (Sam)
        style.addLayer(line("ringsO", kind: "ring", color: .black, width: 3.2, under: true))
        style.addLayer(line("rings", kind: "ring", color: .white, width: 1.6, under: false))

        // Track vector: above the ship icons (Sam) and the rings, below the selected ship's name.
        // ForeFlight's 3 pt of blue, with the same 0.8 pt black edge as the course line (Sam)
        style.addLayer(line("vecO", kind: "vector", color: .black, width: 4.6, under: true))
        style.addLayer(line("vec", kind: "vector", color: .shBlue, width: 3, under: false))

        names("selname", ships, "sel == YES", fromZoom: 0)

        // Ring tags and arrows
        let pts = MLNSymbolStyleLayer(identifier: "overlayPts", source: ovp)
        configureIcon(pts, image: NSExpression(forKeyPath: "icon"), rotate: true)
        style.addLayer(pts)

        // Saved-time dot
        let mk = MLNSymbolStyleLayer(identifier: "markLayer", source: mark)
        configureIcon(mk, image: NSExpression(forKeyPath: "icon"), rotate: false)
        style.addLayer(mk)

        // Helicopter on top
        let h = MLNSymbolStyleLayer(identifier: "heliLayer", source: heli)
        configureIcon(h, image: NSExpression(forKeyPath: "icon"), rotate: true)
        style.addLayer(h)

        applyAppearance()
        refreshShips()
        ownShipMoved()
    }

    /// The whole map is on the screen, so the loading screen can go.
    func mapViewDidFinishRenderingMap(_ mapView: MLNMapView, fullyRendered: Bool) {
        if fullyRendered { store?.mapDrawn = true }
    }

    private func configureIcon(_ l: MLNSymbolStyleLayer, image: NSExpression, rotate: Bool) {
        l.iconImageName = image
        l.iconAllowsOverlap = NSExpression(forConstantValue: true)
        l.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        if rotate {
            l.iconRotation = NSExpression(forKeyPath: "rot")
            l.iconRotationAlignment = NSExpression(forConstantValue: "map")
        } else {
            l.iconRotationAlignment = NSExpression(forConstantValue: "viewport")
        }
    }

    private func image(_ name: String, _ make: () -> UIImage?) {
        guard let style, !registeredImages.contains(name), let img = make() else { return }
        style.setImage(img, forName: name)
        registeredImages.insert(name)
    }

    // MARK: - Appearance

    func applyAppearance() {
        guard let style, let store else { return }
        let dark = store.isDark
        if styleDark == dark { return }
        styleDark = dark
        // At night the sea and mountain pictures are dimmed, not inverted, so the map keeps the look of the day one (Sam).
        for id in Chart.reliefLayers {
            guard let l = style.layer(withIdentifier: id) as? MLNRasterStyleLayer, let night = Chart.reliefNight[id] else { continue }
            l.maximumRasterBrightness = NSExpression(forConstantValue: dark ? night.brightness : 1)
            l.rasterSaturation = NSExpression(forConstantValue: dark ? night.saturation : 0)
        }
        for p in Chart.paints {
            let color = NSExpression(forConstantValue: UIColor(hex: dark ? p.night : p.day))
            switch style.layer(withIdentifier: p.layer) {
            case let l as MLNBackgroundStyleLayer: l.backgroundColor = color
            case let l as MLNFillStyleLayer:
                l.fillColor = color
                if let o = Chart.shadeOpacity[p.layer] { l.fillOpacity = NSExpression(forConstantValue: dark ? o.night : o.day) }
            case let l as MLNLineStyleLayer: l.lineColor = color
            case let l as MLNSymbolStyleLayer:
                l.textColor = color
                l.textHaloColor = NSExpression(forConstantValue: UIColor(hex: dark ? p.haloNight : p.haloDay))
            default: break
            }
        }
        style.setImage(MapImages.selectedRing(dark: dark), forName: "sel-ring")
        style.setImage(MapImages.oldRing(), forName: "old-ring")
        style.setImage(MapImages.ringArrow(), forName: "ring-arrow")
        style.setImage(MapImages.markDot(), forName: "mark-dot")
        style.setImage(UIImage(named: dark ? "HeliNight" : "HeliDay")!, forName: "heli")
        registeredImages = registeredImages.filter { !$0.hasPrefix("ring-") }
        applyLayerToggles()
        refreshShips()
        refreshWind()
        refreshOverlays()
    }

    func applyLayerToggles() {
        guard let style, let store else { return }
        for id in Chart.laneLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showLanes }
        for id in Chart.rupertRouteLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showRupertRoutes }
        for id in Chart.corridorLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showCorridor }
        for id in Chart.seamarkLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showSeamarks }
        for (dark, light) in Chart.nightSymbols {
            style.layer(withIdentifier: dark)?.isVisible = store.settings.showSeamarks && !store.isDark
            style.layer(withIdentifier: light)?.isVisible = store.settings.showSeamarks && store.isDark
        }
        for id in Chart.pilotStationLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showPilotStations }
        for id in Chart.airspaceLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showAirspace }
        style.layer(withIdentifier: Chart.laneWaypointLayer)?.isVisible = store.settings.waypoints != .off
        style.layer(withIdentifier: Chart.otherWaypointLayer)?.isVisible = store.settings.waypoints == .all
        for id in ["names", "pnames"] { style.layer(withIdentifier: id)?.isVisible = store.settings.showShipNames }
        for id in Chart.depthLayers { style.layer(withIdentifier: id)?.isVisible = store.settings.showDepth }
    }

    // MARK: - Ships

    /// Settings › Ships › Bigger Ship Names.
    func shipNameSizeChanged() {
        let old = pictures("lbl-")
        refreshShips()
        drop(old)
    }

    private func pictures(_ prefix: String) -> Set<String> { registeredImages.filter { $0.hasPrefix(prefix) } }

    /// The old size's pictures aren't needed any more.
    private func drop(_ old: Set<String>) {
        for name in old.intersection(registeredImages) { style?.removeImage(forName: name) }
        registeredImages.subtract(old)
    }

    func refreshShips() {
        guard let store, !store.inBackground, let shipsSrc, let parkedSrc else { return }   // nothing to draw off screen
        let dark = store.isDark
        // Bigger is the size of the ship's name in the top menu.
        let nameSize: CGFloat = store.settings.bigShipNames ? 19 : 14
        var moving: [MLNPointFeature] = [], parked: [MLNPointFeature] = []
        var vecs: [MLNPolylineFeature] = []
        var labels = Set<String>()
        for s in store.visibleShips() {
            guard let r = s.report else { continue }
            let isMoving = r.sog >= 0.5 && r.cog != nil
            let iconName = MapImages.shipName(type: s.type, moving: isMoving, old: s.isOld, dark: dark)
            image(iconName) { MapImages.ship(type: s.type, moving: isMoving, old: s.isOld, dark: dark) }
            let labelName = "lbl-\(s.id)-\(s.displayName.hashValue)-\(dark)-\(Int(nameSize))"
            labels.insert(labelName)
            image(labelName) { MapImages.pill(s.displayName, dark: dark, size: nameSize, pad: CGSize(width: 10, height: 5)) }
            let f = MLNPointFeature()
            f.coordinate = r.coord
            let sel = s.id == store.selectedID
            let rot = isMoving ? (r.cog ?? r.heading ?? 0) : (mapView?.direction ?? 0)
            f.attributes = ["id": s.id, "icon": iconName, "label": labelName, "rot": rot,
                            "sel": sel, "old": s.isOld, "src": s.source == .cell ? "src-cell" : "src-ais",
                            "rank": s.isSmallCraft ? 1 : 0]   // lower goes first: big ships' names win
            let ahead = store.settings.vectorMinutes(selected: sel)
            if ahead > 0, isMoving, !s.isOld, let cog = r.cog {
                var c = [r.coord, Nav.destination(r.coord, nm: r.sog * Double(ahead) / 60, bearing: cog)]
                let l = MLNPolylineFeature(coordinates: &c, count: 2)
                l.attributes = ["color": s.type.hex, "sel": sel]
                vecs.append(l)
            }
            if s.isMarinaClutter && !sel { parked.append(f) } else { moving.append(f) }
        }
        shipsSrc.shape = MLNShapeCollectionFeature(shapes: moving)
        parkedSrc.shape = MLNShapeCollectionFeature(shapes: parked)
        shipVecSrc?.shape = MLNShapeCollectionFeature(shapes: vecs)
        // Names of ships that are gone, or in the other colours. They used to stay in memory for as long as the app ran.
        let unused = pictures("lbl-").subtracting(labels)
        if unused.count > 300 { drop(unused) }
        if store.followShipID != nil { ownShipMoved() }
    }

    // MARK: - Wind

    /// From the station to the middle of its arrow and of its speed, in points on the screen.
    static let windArrowAt = CGVector(dx: -37, dy: -11), windSpeedAt = CGVector(dx: -19.5, dy: -11)
    /// Further out they would lie over each other.
    private static let windFromZoom: Float = 8

    func refreshWind() {
        guard let store, !store.inBackground, let windSrc else { return }
        let dark = store.isDark, now = Date()
        windSrc.shape = MLNShapeCollectionFeature(shapes: store.windShown.map { s in
            let f = MLNPointFeature()
            f.coordinate = s.coord
            let number = Fmt(s: store.settings).groundSpeed(s.speed).0, speed = s.isCalm ? "wind-calm-\(dark)" : "windkn-\(number)-\(dark)"
            image(speed) { s.isCalm ? MapImages.windCalm(dark: dark) : MapImages.windSpeed(number, dark: dark) }
            f.attributes = ["speed": speed, "strength": s.isOld(at: now) ? 0.45 : 1.0, "blows": s.arrow != nil]
            if let to = s.arrow {
                let band = store.settings.weatherColours ? s.band : nil, arrow = "wind-\(band ?? -1)-\(dark)"
                image(arrow) { MapImages.windArrow(band: band, dark: dark) }
                f.attributes["arrow"] = arrow
                f.attributes["rot"] = to
            }
            return f
        })
    }

    /// The weather station whose arrow, number or own place is under a tap.
    private func windStation(at p: CGPoint, in mv: MLNMapView) -> String? {
        guard let store, mv.zoomLevel >= Double(Self.windFromZoom) else { return nil }
        return store.windShown.map { s -> (id: String, off: CGFloat) in
            let c = mv.convert(s.coord, toPointTo: mv)
            return (s.id, [CGVector.zero, Self.windArrowAt, Self.windSpeedAt].map { hypot(c.x + $0.dx - p.x, c.y + $0.dy - p.y) }.min() ?? .infinity)
        }.filter { $0.off <= 24 }.min { $0.off < $1.off }?.id
    }

    // MARK: - Breadcrumb trails

    static let shipTrailColor = "#5AB0FF"     // light blue (Sam)
    static let heliTrailColor = "#2FE929"     // ForeFlight's green, from Sam's screenshot (Sam)
    static let toastTrailColor = "#DB8F3E"    // the helicopter's with Gluten-Free on

    /// The helicopter's trail always shows. A ship's ends at the ship and shows while that ship is selected.
    func refreshTrails() {
        guard let store, !store.inBackground, let trailSrc else { return }
        var lines: [MLNPolylineFeature] = []
        let now = Date()
        let toast = store.settings.glutenFree
        for (pts, color, hours, dashed) in [(store.shipTrailPoints, Self.shipTrailColor, store.settings.trailHours, false),
                                            (store.heliTrailPoints, toast ? Self.toastTrailColor : Self.heliTrailColor, store.settings.heliTrailHours, toast)] {
            for var c in Trail.strokes(pts, now: now, hours: hours) {
                let l = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
                l.attributes = ["color": color, "toast": dashed]   // the colour in hex, like the ship vectors
                lines.append(l)
            }
        }
        if lines.isEmpty && trailSrc.shape == nil { return }
        trailSrc.shape = lines.isEmpty ? nil : MLNShapeCollectionFeature(shapes: lines)
    }

    // MARK: - Helicopter, rings, vectors

    /// Settings › Bigger Map Text. The measure follows by itself.
    func mapTextSizeChanged() {
        let old = pictures("ring-")
        refreshOverlays()
        drop(old)
    }

    /// Re-centres the camera if following, then redraws the helicopter overlays.
    func ownShipMoved(animated: Bool = false) {
        guard let mv = mapView, let store, !store.inBackground else { return }
        let size = mv.bounds.size
        // While locating, a pinch zooms around the helicopter instead of the fingers, so it stays in place.
        mv.anchorRotateOrZoomGesturesToCenterCoordinate = store.followMe && store.me != nil
        if store.followMe, let me = store.me {
            let forward = store.trackUp && store.settings.locateMode == .forward
            let top = forward ? max(0, (size.height - bottomInset) * 0.64) : 0
            let inset = UIEdgeInsets(top: top, left: 0, bottom: bottomInset, right: rightInset)
            if mv.contentInset != inset { mv.contentInset = inset }
            if !dragging {   // a finger is pulling the map: wait for it to let go
                ignoreRegionChange = true
                mv.setCenter(me.coord, zoomLevel: mv.zoomLevel, direction: store.trackUp ? (me.track ?? mv.direction) : 0, animated: animated)
                ignoreRegionChange = false
            }
        } else if let id = store.followShipID, let r = store.ships[id]?.report {
            if mv.contentInset != UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: rightInset) {
                mv.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: rightInset)
            }
            if animated && !store.trackUp { holdsNorth = true }   // the compass was tapped
            ignoreRegionChange = true
            mv.setCenter(r.coord, zoomLevel: mv.zoomLevel, direction: holdsNorth && !store.trackUp ? 0 : mv.direction, animated: animated)
            ignoreRegionChange = false
        } else if animated && !store.trackUp && mv.direction != 0 {
            mv.setDirection(0, animated: true)
        }
        store.mapBearing = mv.direction
        refreshOverlays()
    }

    func refreshOverlays() {
        guard let store, let overlaySrc, let overlayPtsSrc, let heliSrc, let mv = mapView else { return }
        guard let me = store.me else {
            overlaySrc.shape = nil; overlayPtsSrc.shape = nil; heliSrc.shape = nil
            return
        }
        let s = store.settings
        let dark = store.isDark
        var lines: [MLNPolylineFeature] = []
        var pts: [MLNPointFeature] = []
        let track = me.track ?? me.heading ?? 0
        // No GPS: the helicopter stays where it was last seen, faded, without the rings and lines that start from it.
        let lost = store.gpsLost
        let flying = store.flying     // always on the iPad

        // Distance rings
        if s.ringsOn, !lost, flying {
            let rings = s.ringSet.rings ?? autoRings(mv)
            let tagSize: CGFloat = s.bigMapText ? 18 : 12
            // Bigger tags sit a little higher on the ring, so close rings' tags don't cover each other.
            let tagAngle: Double = s.bigMapText ? 50 : 65
            for nm in rings {
                var c = (0...72).map { Nav.destination(me.coord, nm: nm, bearing: Double($0) * 5) }
                let l = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
                l.attributes = ["kind": "ring"]
                lines.append(l)
                // Tag at a fixed screen angle (~2 o'clock), always upright
                let tag = "ring-\(fmtNM(nm))-\(dark)-\(Int(tagSize))"
                image(tag) { MapImages.pill("\(fmtNM(nm)) nm", dark: dark, size: tagSize) }
                let p = MLNPointFeature()
                p.coordinate = Nav.destination(me.coord, nm: nm, bearing: tagAngle + mv.direction)
                p.attributes = ["icon": tag, "rot": mv.direction]
                pts.append(p)
                // Green arrow where the ring crosses the track line
                if (me.groundSpeed ?? 0) > 5 {
                    let a = MLNPointFeature()
                    a.coordinate = Nav.destination(me.coord, nm: nm, bearing: track)
                    a.attributes = ["icon": "ring-arrow", "rot": track]
                    pts.append(a)
                }
            }
        }
        // Track vector
        if s.trackVectorOn, !lost, flying, (me.groundSpeed ?? 0) > 5 {
            var c = [me.coord, Nav.destination(me.coord, nm: s.trackVectorNM, bearing: track)]
            let l = MLNPolylineFeature(coordinates: &c, count: 2)
            l.attributes = ["kind": "vector"]
            lines.append(l)
        }
        // Course line to the selected ship or the pilot station Direct-To goes to (starts at the rotor hub, ~8 pt ahead of the icon centre)
        if !lost, let to = store.target {
            let mpp = mv.metersPerPoint(atLatitude: me.coord.latitude)
            let start = Nav.destination(me.coord, nm: 8 * mpp / 1852, bearing: track)
            var c = [start, to.coord]
            let l = MLNPolylineFeature(coordinates: &c, count: 2)
            l.attributes = ["kind": "course"]
            lines.append(l)
        }
        overlaySrc.shape = MLNShapeCollectionFeature(shapes: lines)
        overlayPtsSrc.shape = MLNShapeCollectionFeature(shapes: pts)

        let h = MLNPointFeature()
        h.coordinate = me.coord
        if flying {
            h.attributes = ["icon": "heli", "rot": track]
        } else {
            let beam = lost ? nil : store.compass, dot = beam == nil ? "me-dot" : "me-beam"
            image(dot) { MapImages.meDot(beam: beam != nil) }
            h.attributes = ["icon": dot, "rot": beam ?? 0]
        }
        heliSrc.shape = h
        if heliFaded != lost {
            heliFaded = lost
            (style?.layer(withIdentifier: "heliLayer") as? MLNSymbolStyleLayer)?.iconOpacity = NSExpression(forConstantValue: lost ? 0.45 : 1)
        }

        if let m = markToShow, let markSrc {
            let f = MLNPointFeature(); f.coordinate = m.coord; f.attributes = ["icon": "mark-dot"]
            markSrc.shape = f
        } else {
            markSrc?.shape = nil
        }
    }

    private func fmtNM(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// ForeFlight-like automatic ring sets: the biggest set whose outer ring fits the screen.
    private func autoRings(_ mv: MLNMapView) -> [Double] {
        let sets: [[Double]] = [[2, 4, 10], [3, 6, 15], [5, 10, 25], [10, 20, 50]]
        let lat = store?.me?.coord.latitude ?? mv.centerCoordinate.latitude
        let halfPts = min(mv.bounds.width - rightInset, mv.bounds.height - bottomInset) / 2 * 0.92
        let fitNM = Double(halfPts) * mv.metersPerPoint(atLatitude: lat) / 1852
        return sets.last { $0[2] <= fitNM } ?? sets[0]
    }

    // MARK: - Camera helpers

    /// The app opens where you are (Sam): the first position moves the map there, once. Not when it was moved before that, or a ship was picked.
    func open(at here: CLLocationCoordinate2D) {
        guard opensHere, let mv = mapView, let store else { return }
        opensHere = false
        guard !store.followMe, store.followShipID == nil else { return }
        ignoreRegionChange = true
        mv.setCenter(here, zoomLevel: mv.zoomLevel, direction: mv.direction, animated: false)
        ignoreRegionChange = false
    }

    /// The iPhone's helicopter button: the dot and the helicopter change places, and the map follows the right way up.
    func flightViewChanged() {
        opensHere = false
        holdsNorth = false
        ownShipMoved(animated: true)
    }

    func zoom(by d: Double) {
        guard let mv = mapView else { return }
        mv.setZoomLevel(min(Chart.zoomRange.upperBound, max(Chart.zoomRange.lowerBound, mv.zoomLevel + d)), animated: true)
    }

    /// Moves the map up and to the left (or back) when something covers its lower or right part, so the middle stays in view.
    /// While following, `bottomInset` and `rightInset` already do this.
    func shift(left: CGFloat, up: CGFloat) {
        guard let mv = mapView, let store, !store.followMe, store.followShipID == nil else { return }
        let c = mv.convert(mv.centerCoordinate, toPointTo: mv)
        mv.setCenter(mv.convert(CGPoint(x: c.x + left, y: c.y + up), toCoordinateFrom: mv), animated: true)
    }

    /// Brings a place to the middle of the open part of the map, between the top bars and the ship panel.
    func show(_ coord: CLLocationCoordinate2D, minZoom: Double = 12) {
        opensHere = false
        // A ship picked just now still has to open its row and panel, so wait until it's known how much they cover.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, let mv = self.mapView else { return }
            let zoom = max(mv.zoomLevel, minZoom)
            // MapLibre centres inside its own inset, which locate mode leaves low on the screen. Aim past the place by the difference.
            let open = (self.topInset + mv.bounds.height - self.bottomInset) / 2
            let middle = (mv.contentInset.top + mv.bounds.height - mv.contentInset.bottom) / 2
            let openX = (mv.bounds.width - self.rightInset) / 2
            let middleX = (mv.contentInset.left + mv.bounds.width - mv.contentInset.right) / 2
            let metres = mv.metersPerPoint(atLatitude: coord.latitude) * pow(2, mv.zoomLevel - zoom)
            let ahead = Nav.destination(coord, nm: Double(open - middle) * metres / 1852, bearing: mv.direction)
            let centre = openX == middleX ? ahead : Nav.destination(ahead, nm: Double(middleX - openX) * metres / 1852, bearing: mv.direction + 90)
            mv.setCenter(centre, zoomLevel: zoom, animated: true)
        }
    }

    /// Area to ask the internet AIS feed for: screen + 25% margin + helicopter area, max 9.5°.
    func cellBox(me: CLLocationCoordinate2D?) -> (Double, Double, Double, Double) {
        guard let mv = mapView else { return (48.8, -123.8, 49.6, -122.6) }
        let b = mv.visibleCoordinateBounds
        let dLat = (b.ne.latitude - b.sw.latitude) * 0.25, dLon = (b.ne.longitude - b.sw.longitude) * 0.25
        var s = b.sw.latitude - dLat, n = b.ne.latitude + dLat, w = b.sw.longitude - dLon, e = b.ne.longitude + dLon
        if let p = me {
            s = min(s, p.latitude - 0.6); n = max(n, p.latitude + 0.6)
            w = min(w, p.longitude - 0.9); e = max(e, p.longitude + 0.9)
        }
        let c = mv.centerCoordinate
        if n - s > 9.5 { s = c.latitude - 4.75; n = c.latitude + 4.75 }
        if e - w > 9.5 { w = c.longitude - 4.75; e = c.longitude + 4.75 }
        return (s, w, n, e)
    }

    // MARK: - Delegate

    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        guard !ignoreRegionChange else { return }
        if reason.contains(.gesturePan) || reason.contains(.gesturePinch) { opensHere = false }
        // While locating, only a long drag counts as a pan: see shouldChangeFrom below.
        if reason.contains(.gesturePan), store?.followMe != true { store?.userPanned() }
    }

    /// How far one finger has to drag the map to leave locate mode, about half an inch (Sam).
    private static let leaveLocateDrag: CGFloat = 80

    /// Locate mode survives zooming and small drags. MapLibre asks here before each step of a gesture.
    /// The map moves with the finger from the start, but stays locked until the drag is longer than `leaveLocateDrag`.
    @objc(mapView:shouldChangeFromCamera:toCamera:reason:)
    func mapView(_ mapView: MLNMapView, shouldChangeFrom oldCamera: MLNMapCamera, to newCamera: MLNMapCamera, reason: MLNCameraChangeReason) -> Bool {
        if reason.contains(.gestureRotate) { holdsNorth = false }
        guard let store, store.followMe, reason.contains(.gesturePan), let pan else { return true }
        // A pinch or a twist is never a pan, even if one finger touched first or lifts last.
        if pinching(mapView) { return true }
        // Let go while still locked: no glide, panChanged slides the map back.
        if pan.state == .ended || pan.state == .cancelled { return false }
        guard dragging else { return true }
        let step = pan.translation(in: mapView)   // since the last step: MapLibre zeroes it each time
        lockedDrag.x += step.x; lockedDrag.y += step.y
        if hypot(lockedDrag.x, lockedDrag.y) > (store.flying ? Self.leaveLocateDrag : 12) {     // in Apple Maps any drag lets go
            store.userPanned()
            turnsNorth = !store.trackUp
            mapView.anchorRotateOrZoomGesturesToCenterCoordinate = false
        }
        return true
    }

    private func pinching(_ mv: MLNMapView) -> Bool {
        (mv.gestureRecognizers ?? []).contains {
            ($0 is UIPinchGestureRecognizer || $0 is UIRotationGestureRecognizer) && [.began, .changed, .ended].contains($0.state)
        }
    }

    /// Runs after MapLibre's own handling of the same drag.
    @objc private func panChanged(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began: lockedDrag = .zero; store?.clearCrumbsAt = nil; store?.stationTap = nil
        case .ended, .cancelled: slideBack()
        default: break
        }
    }

    /// After a pinch, in case one finger had pulled the map first. Waits for the zoom to finish gliding.
    @objc private func pinchChanged(_ g: UIPinchGestureRecognizer) {
        guard g.state == .ended || g.state == .cancelled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.slideBack() }
    }

    /// Still locked once the fingers are off the map: back to the helicopter.
    private func slideBack() {
        guard let mv = mapView, store?.followMe == true, !dragging, !pinching(mv) else { return }
        ownShipMoved(animated: true)
    }

    func mapViewRegionIsChanging(_ mapView: MLNMapView) {
        if store?.mapBearing != mapView.direction { store?.mapBearing = mapView.direction }
        if store?.measure != nil || store?.windTap != nil { store?.mapTick &+= 1 }
        refreshOverlays()
    }

    func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        store?.mapBearing = mapView.direction
        if store?.measure != nil || store?.windTap != nil { store?.mapTick &+= 1 }
        store?.mapMoved()
        refreshOverlays()
        turnNorthAfterDrag()
    }

    /// Pan Mode North Up: the drag that left locate mode also turns the map to north, once the finger is off and the map stands still.
    private func turnNorthAfterDrag() {
        guard turnsNorth, let mv = mapView, !dragging, !pinching(mv) else { return }
        turnsNorth = false
        DispatchQueue.main.async { [weak self] in     // MapLibre is still finishing the drag here
            guard let self, let store = self.store, !store.followMe, !store.trackUp else { return }
            self.ownShipMoved(animated: true)
        }
    }

    @objc private func measureHold(_ g: UILongPressGestureRecognizer) {
        guard let mv = mapView, let store else { return }
        func ends() -> Measure? {
            guard g.numberOfTouches >= 2 else { return nil }
            return Measure(a: mv.convert(g.location(ofTouch: 0, in: mv), toCoordinateFrom: mv),
                           b: mv.convert(g.location(ofTouch: 1, in: mv), toCoordinateFrom: mv))
        }
        switch g.state {
        case .began:
            // While measuring, the fingers move the ends, not the map.
            mv.isZoomEnabled = false; mv.isScrollEnabled = false; mv.isRotateEnabled = false
            if let m = ends() { store.measure = m }
        case .changed:
            if let m = ends() { store.measure = m }
        default:
            mv.isZoomEnabled = true; mv.isScrollEnabled = true; mv.isRotateEnabled = true
        }
    }

    /// Screen point of a coordinate, for SwiftUI overlays drawn over the map.
    func point(_ c: CLLocationCoordinate2D) -> CGPoint? {
        guard let mv = mapView else { return nil }
        return mv.convert(c, toPointTo: mv)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let mv = mapView, let store else { return }
        if store.showMarks { store.showMarks = false; return }
        if store.showStyleMenu { store.showStyleMenu = false; return }
        if store.showStations { store.showStations = false; return }
        if store.clearCrumbsAt != nil { store.clearCrumbsAt = nil; return }
        if store.stationTap != nil { store.stationTap = nil; return }
        if store.measure != nil { store.measure = nil; return }   // measure stays until the next tap
        let hadWind = store.windTap != nil
        store.windTap = nil          // closed by any tap on the map, which can open another one
        let p = g.location(in: mv)
        let rect = CGRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48)
        let feats = mv.visibleFeatures(in: rect, styleLayerIdentifiers: ["selship", "shipLayer", "parkedLayer"])
        let nearest = feats.min { a, b in
            hypot(mv.convert(a.coordinate, toPointTo: mv).x - p.x, mv.convert(a.coordinate, toPointTo: mv).y - p.y) <
            hypot(mv.convert(b.coordinate, toPointTo: mv).x - p.x, mv.convert(b.coordinate, toPointTo: mv).y - p.y)
        }
        if markToShow != nil { markToShow = nil; refreshOverlays() }
        // A tap on the open map keeps the ship selected: only the panel's X (on the iPhone's card a swipe down), or picking another ship, lets go of it (Sam).
        if let id = (nearest?.attribute(forKey: "id") as? NSNumber)?.intValue {
            store.select(id)
            // Without the iPhone's flight view the map centres on it, at the same zoom (Sam). In flight the map stays, as on the iPad.
            if !store.flying, let c = store.ships[id]?.report?.coord { store.followMe = false; show(c, minZoom: 0) }
            return
        }
        // No ship there: with gPad open the tap closes it (Sam). Only on the part of the map that shows, never through gPad or a bar.
        let open = mv.bounds.inset(by: UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: rightInset))
        if store.padOpen { if open.contains(p) { store.padTappedAway += 1 }; return }
        // Then the helicopter's breadcrumbs, not a ship's (Sam). This tap only shows the button, so a stray one clears nothing.
        let near = CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)
        let crumbs = mv.visibleFeatures(in: near, styleLayerIdentifiers: ["trail", "toast"])
        if let id = windStation(at: p, in: mv) { store.windTap = id; return }
        if hadWind { return }
        if crumbs.contains(where: { [Self.heliTrailColor, Self.toastTrailColor].contains($0.attribute(forKey: "color") as? String) }) { store.clearCrumbsAt = p; return }
        // Then a pilot station, anywhere in its circle. This too only shows a button, so a stray tap never takes Direct-To off a ship.
        guard store.flying else { return }     // no Direct-To without the iPhone's flight view
        if let s = station(at: p, in: mv) { store.stationTap = StationTap(station: s, at: p) }
    }

    /// The pilot station whose circle, or a finger's width around its middle, is under a tap. Only one that the map shows, and not the one Direct-To already goes to.
    private func station(at p: CGPoint, in mv: MLNMapView) -> PilotStation? {
        guard let store else { return nil }
        let here = mv.convert(p, toCoordinateFrom: mv)
        return PilotStation.all
            .filter { ($0.always || store.settings.showPilotStations) && mv.zoomLevel >= $0.fromZoom && $0.code != store.directStation?.code }
            .map { (station: $0, nm: Nav.distanceNM(here, $0.coord)) }
            .filter { $0.nm <= max($0.station.circleNM, 24 * mv.metersPerPoint(atLatitude: here.latitude) / 1852) }
            .min { $0.nm < $1.nm }?.station
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
