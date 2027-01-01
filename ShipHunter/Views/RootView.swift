import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var shown      // day or night as it is on the screen now

    var body: some View {
        ZStack {
            if Device.phone { PhoneMapScreen() } else { MapScreen() }
            if store.screen == .ships {
                Group { if Device.phone { PhoneShipPage() } else { ShipListView() } }.transition(.move(edge: .leading))
            }
            if store.screen == .settings {
                SettingsView().transition(.move(edge: .leading))
            }
            if store.loading { LoadingScreen().transition(.opacity).zIndex(1) }
        }
        .animation(.snappy(duration: 0.25), value: store.screen)
        // The iPhone's card is a sheet too, and shows this one itself: iOS has one sheet at a time here.
        .sheet(isPresented: Binding(get: { store.showDataSources && !store.phoneCardShows }, set: { store.showDataSources = $0 })) { DataSourcesView() }
        .preferredColorScheme(settings.colorScheme)
        .onChange(of: settings.colorScheme) { _, _ in store.map.applyAppearance() }
        .onChange(of: shown, initial: true) { _, now in store.systemDark = now == .dark; store.map.applyAppearance() }
        .modifier(MapSettings())
        .onChange(of: settings.keepScreenOn) { _, _ in store.applyScreenOn() }
        .modifier(WeatherSettings())
        .modifier(TrailSettings())
        .onChange(of: settings.backgroundOn) { _, _ in store.applyBackground() }
        .onChange(of: settings.aisOn) { _, _ in store.restartReceiver(); store.applyBackground() }
        .modifier(LogSettings())
        .onChange(of: settings.cellOn) { _, _ in store.restartCell() }
    }
}

extension AppSettings {
    /// Day or night as picked; nil follows the device.
    var colorScheme: ColorScheme? {
        switch appearance {
        case .automatic: nil
        case .day: .light
        case .night: .dark
        }
    }
}

struct MapScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var topHeight: CGFloat = 0
    @State private var sheetHeight: CGFloat = 0
    @State private var showTrue = false   // the ship panel's T pills: swipe up shows them, swipe down puts them away
    @State private var padShift = CGSize.zero

    private var padOpen: Bool { store.padOpen }

    /// The iPad on its side: bars across the top, the ship panel on one line, and gPad on the right,
    /// between the bars and the ship panel, which stays (Sam, 2026-12-29).
    private func sideways(_ geo: GeometryProxy) -> Bool { ReadingSize.sideways(geo) }

    /// How much of the bottom of the map the scratchpad or the ship panel covers.
    private func cover(_ geo: GeometryProxy) -> CGFloat {
        if padOpen && !sideways(geo) { return geo.size.height / 2 }
        return store.selected != nil ? sheetHeight : 0
    }

    /// gPad on the right of an iPad on its side: 714 pt on an iPad mini, nearly as wide as upright, so the log keeps all its columns.
    private func padWidth(_ geo: GeometryProxy) -> CGFloat { min(714, (geo.size.width * 0.63).rounded()) }

    /// gPad open in a window that's wider than high, but too small for gPad on the right: little of the map stays open above it.
    private func lowPad(_ geo: GeometryProxy) -> Bool { padOpen && geo.size.width > geo.size.height && !sideways(geo) }

    /// How much of the right of the map gPad covers.
    private func rightCover(_ geo: GeometryProxy) -> CGFloat { padOpen && sideways(geo) ? padWidth(geo) : 0 }

    /// What the ship panel takes from gPad's room on an iPad on its side. The panel is measured down to the screen's edge, gPad stands on the
    /// safe area; with the keyboard up the panel is behind it and takes nothing.
    private func padLift(_ geo: GeometryProxy) -> CGFloat { sideways(geo) ? max(0, cover(geo) - geo.safeAreaInsets.bottom) : 0 }

    private func updateMapInset(_ geo: GeometryProxy) {
        store.map.topInset = topHeight + geo.safeAreaInsets.top
        store.map.bottomInset = cover(geo) + (padOpen && !sideways(geo) ? geo.safeAreaInsets.bottom : 0)
        store.map.rightInset = rightCover(geo)
    }

    private func setPad(_ open: Bool, _ geo: GeometryProxy) {
        guard open != padOpen else { return }
        if open {
            // On its side only the right gets covered: the ship panel stays.
            padShift = sideways(geo) ? CGSize(width: padWidth(geo) / 2, height: 0)
                                     : CGSize(width: 0, height: (geo.size.height / 2 - cover(geo)) / 2)
        }
        if !open, (padShift.width != 0) != sideways(geo) { padShift = .zero }     // turned while it was open: the map has no old spot to go back to
        withAnimation(.snappy(duration: 0.28)) { store.padOpen = open }
        store.map.shift(left: open ? padShift.width : -padShift.width, up: open ? padShift.height : -padShift.height)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                MapContainer(controller: store.map)
                    .ignoresSafeArea()
                if store.measure != nil {
                    MeasureOverlay().ignoresSafeArea().allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    TopStrip(width: geo.size.width, sideways: sideways(geo))
                        .background(GeometryReader { g in
                            Color.clear.onAppear { topHeight = g.size.height }
                                .onChange(of: g.size.height) { _, h in topHeight = h }
                        })
                        .zIndex(1)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            // One above the other where gPad leaves the map narrow.
                            let badges = rightCover(geo) > 0 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                            badges {
                                LivePill()
                                if let why = store.noPosition { NoPositionPill(why: why).transition(.opacity) }
                            }
                            if store.asksTail { WhichHelicopter().transition(.opacity) }
                            // Side by side where the open map is too low for one above the other.
                            let flat = lowPad(geo) || (rightCover(geo) > 0 && store.asksTail && store.noPosition != nil)
                            let narrow = rightCover(geo) > 0
                            MapButtons(flat: flat)
                                .background(alignment: .topLeading) {
                                    // Beside the buttons and behind their Day/Night menu. As a background it takes no room of its own: next to gPad
                                    // the row would be too wide, which moves the whole screen. There it starts below the compass.
                                    if store.showMarks {
                                        SavedTimesPopover().fixedSize()
                                            .offset(x: flat ? (narrow ? 0 : 112.5 + 12) : 56 + (narrow ? 8 : 12),
                                                    y: narrow ? (flat ? 54 + 8 : 20) : 0)
                                            .transition(.opacity)
                                    }
                                }
                                .padding(.top, 8)   // a little more room under the Live button (Sam)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if store.followMe || store.trackUp || store.mapBearing != 0 {
                            OrientationButton()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.trailing, rightCover(geo))
                    .padding(.top, 10)
                    Spacer()
                }

                // Small, down in the corner (Sam)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        CreditsButton()
                    }
                }
                .padding(.trailing, rightCover(geo) + 14)
                .padding(.bottom, cover(geo) + 14)

                // + and − with the pencil under them and the running timer on its right (Sam), just above the ship panel
                VStack {
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: 12) {
                            // In a low window there is no room for + and − above the pad; pinching still zooms.
                            if !lowPad(geo) { ZoomButtons() }
                            if settings.scratchpadOn {
                                HStack(spacing: 12) {
                                    ScratchpadButton(open: padOpen) { setPad(!padOpen, geo) }
                                    if settings.flightTimerOn { LiveAirTime(timer: store.flightTimer) }
                                }
                                .frame(height: MapCell.height)   // keeps its height when the timer comes and goes
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .padding(.bottom, cover(geo) + 16)
                }

                if let p = store.clearCrumbsAt {
                    ClearBreadcrumbsButton(tapped: p).ignoresSafeArea().transition(.opacity)
                }

                if let t = store.stationTap {
                    DirectToButton(tap: t).ignoresSafeArea().transition(.opacity)
                }

                if let w = store.openWind {
                    WindBadge(station: w).ignoresSafeArea().transition(.opacity)
                }

                if padOpen {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        ScratchpadPanel(pad: store.scratchpad, timer: settings.flightTimerOn ? store.flightTimer : nil, tight: sideways(geo), toEdge: padLift(geo) == 0) { setPad(false, geo) }
                            .frame(width: sideways(geo) ? padWidth(geo) : nil,
                                   height: sideways(geo) ? max(0, geo.size.height - topHeight - 8 - padLift(geo)) : geo.size.height / 2)
                    }
                    .padding(.bottom, padLift(geo))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.move(edge: .bottom))
                }

                // After gPad, so its list of stations opens over gPad.
                if let s = store.selected, !padOpen || sideways(geo) {
                    VStack {
                        Spacer()
                        // Swipe up for the true headings, swipe down to put them away. With Always Show True Headings on, they always show.
                        // No swipe closes the panel: only its X does, or picking another ship (Sam).
                        ShipPanel(ship: s, showTrue: showTrue || settings.showTrueHeadings, width: geo.size.width, sideways: sideways(geo))
                            .background(GeometryReader { g in
                                Color.clear.onAppear { sheetHeight = g.size.height }
                                    .onChange(of: g.size.height) { _, h in sheetHeight = h }
                            })
                            .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { v in
                                let h = v.translation.height
                                guard abs(h) > abs(v.translation.width), abs(h) > 40 || abs(v.predictedEndTranslation.height) > 120 else { return }
                                withAnimation(.snappy(duration: 0.28)) { showTrue = h < 0 }
                            })
                            .transition(.move(edge: .bottom))
                    }
                    .ignoresSafeArea(edges: .bottom)
                }

                if let t = store.toast {
                    Text(t)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .liquidGlass(22)
                        .padding(.top, 145)   // below the top menu
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: store.selectedID)
            .animation(.snappy(duration: 0.25), value: store.noPosition)
            .animation(.snappy(duration: 0.2), value: store.clearCrumbsAt)
            .animation(.snappy(duration: 0.2), value: store.stationTap)
            .animation(.snappy(duration: 0.2), value: store.windTap)
            .animation(.snappy(duration: 0.25), value: store.directStation?.code)
            .animation(.snappy(duration: 0.25), value: store.asksTail)
            .onChange(of: store.selectedID == nil) { _, _ in updateMapInset(geo) }
            .onChange(of: store.selectedID) { _, _ in showTrue = false }
            .onChange(of: topHeight) { _, _ in updateMapInset(geo) }
            .onChange(of: padOpen) { _, _ in updateMapInset(geo) }
            .onChange(of: store.padTappedAway) { _, _ in setPad(false, geo) }
            .onChange(of: sheetHeight) { _, _ in updateMapInset(geo) }
            .onChange(of: settings.scratchpadOn) { _, on in if !on { setPad(false, geo) } }
            .onChange(of: geo.size) { _, _ in
                updateMapInset(geo)
                store.map.ownShipMoved()
            }
        }
    }
}

// MARK: - Top menu
// Row 1, glass and always there: tail number | COG °M | COG °T | GS | locate.
// Row 2, glass, always there with a ship selected: ship's name | Direct-To °M | DST | ETE.
// With Direct-To on a pilot station: its code over its place, the same three, and an X under the locate button (Sam).
// Direct-To sits right under COG, so the course being flown and the course to the ship can be compared at a glance.

struct TopStrip: View {
    let width: CGFloat
    var sideways = false     // the same two rows, their columns spread over the width
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }
    private var ink: ReadingInk { ReadingInk(dark: dark) }
    private var size: ReadingSize { ReadingSize(width: width, sideways: sideways) }

    var body: some View {
        VStack(spacing: 0) {
            helicopterRow
                .zIndex(1)   // the ship's row slides out from behind it
            if store.directStation != nil || store.selected != nil {
                targetRow.transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var helicopterRow: some View {
        let f = Fmt(s: settings)
        let me = store.liveMe
        let gs = f.groundSpeed(me?.groundSpeed ?? 0)
        let track = me?.track ?? me?.heading
        return HStack(spacing: size.columnGap) {
            // Tap saves the time and position; hold shows the saved times.
            HStack(spacing: size.gap) {
                if settings.clockOn {
                    Text(settings.clockZulu ? "UTC" : "LCL")
                        .font(.system(size: size.label, weight: .bold))
                        .foregroundStyle(ink.label)
                        .fixedSize()
                }
                Text(settings.clockOn ? f.clock(store.tick) : settings.tailNumber.rawValue)
                    .font(.system(size: 29 * size.k, weight: .heavy).monospacedDigit())
                    .foregroundStyle(ink.value)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(width: size.name, height: size.pillHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { store.saveTime() }
            .onLongPressGesture(minimumDuration: 0.6) { store.showMarks.toggle() }
            LabeledReading(label: "COG", size: size, labelWidth: size.label1) {
                ReadingPill(value: f.deg(mag(track)), cap: .mag, size: size)
            }
            // The same course in true.
            LabeledReading(label: "COG", size: size, labelWidth: size.label2) {
                ReadingPill(value: f.deg(track), cap: .tru, size: size)
            }
            LabeledReading(label: "GS", size: size, labelWidth: size.label3) {
                ReadingPill(value: me?.groundSpeed == nil ? "–" : gs.0, cap: .unit(gs.1), size: size, short: true)
            }
            HStack(spacing: 0) {   // the button has the same space on its left as to the edge on its right (Sam)
                Spacer(minLength: max(0, size.margin - size.columnGap))
                locateButton
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.bottom, size.barSpace)     // nothing on top, because the status bar's own space sits above it
        .background { PanelGlass(shape: Rectangle()).ignoresSafeArea(edges: .top) }   // up behind the status bar
    }

    /// The icon's colours are the first version's and the prototype's (#E9ECEF at night, #1B2230 by day),
    /// on a glass button as tall as the pills. It is 2 pt wider than it is high: the glass lights its top and bottom edges only,
    /// which made a true square look too tall (Sam).
    /// While following, the whole button is Liquid Glass in the AIS blue, mostly solid, with a white icon (Sam): a light blue tint was too hard to see at night (pilots, by way of Sam).
    private var locateButton: some View {
        let on = store.followMe
        return GlassIconButton(name: "Follow Helicopter", size: size, extraWidth: 2,
                               tint: on ? SH.ais : nil,
                               action: { store.locateTapped() }) {
            CrosshairGlyph(side: 30 * size.k)
                .foregroundStyle(on ? .white : Color(hex: dark ? "#E9ECEF" : "#1B2230"))
        }
        .frame(width: size.pillHeight)   // the extra width is split over both sides, so the space beside it stays even
    }

    /// The ship's row, or the pilot station's while Direct-To goes there.
    private var targetRow: some View {
        let f = Fmt(s: settings)
        let me = store.liveMe
        let r = store.target
        let direct = me.flatMap { m in r.map { Nav.bearing(m.coord, $0.coord) } }
        let nm = me.flatMap { m in r.map { Nav.distanceNM(m.coord, $0.coord) } }
        let dist = f.dist(nm ?? 0)
        let hours = me.flatMap { m in m.groundSpeed.flatMap { gs in r.flatMap { Nav.intercept(me: m.coord, gs: gs, ship: $0) } } }?.hours
        let ete = f.ete(hours: hours)
        return HStack(spacing: size.columnGap) {
            targetName
                .foregroundStyle(ink.value)
                .frame(width: size.name, height: size.pillHeight, alignment: .leading)
            LabeledReading(label: "Direct-To", size: size, labelWidth: size.label1, directTo: true) {
                ReadingPill(value: f.deg(mag(direct)), cap: .mag, size: size, outline: settings.mattsMagenta ? SH.magenta : nil)
            }
            LabeledReading(label: "DST", size: size, labelWidth: size.label2) {
                ReadingPill(value: nm == nil ? "–" : dist.0, cap: .unit(dist.1), size: size)
            }
            LabeledReading(label: "ETE", size: size, labelWidth: size.label3) {
                ReadingPill(value: ete.0, cap: .unit(ete.1), size: size, short: true)
            }
            if store.directStation != nil {
                HStack(spacing: 0) {   // in the locate button's column
                    Spacer(minLength: max(0, size.margin - size.columnGap))
                    GlassIconButton(name: "End Direct-To", size: size, round: true, action: { store.goDirect(to: nil) }) {
                        Image(systemName: "xmark").font(.system(size: 18 * size.k, weight: .medium)).foregroundStyle(ink.value)
                    }
                    .frame(width: size.pillHeight)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.vertical, size.barSpace)   // the same above and below the pills (Sam)
        .frame(maxWidth: .infinity)
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous))
        }
        .contentShape(Rectangle())   // nothing to swipe or tap here, so a touch can't put the row away or reach the map under it (Sam)
        .onTapGesture {}
    }

    @ViewBuilder private var targetName: some View {
        if let s = store.directStation {
            VStack(alignment: .leading, spacing: 0) {
                Text(s.code).font(.system(size: 29 * size.k, weight: .heavy))
                Text(s.place).font(.system(size: 14 * size.k, weight: .semibold)).minimumScaleFactor(0.7)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        } else {
            Text(store.selected?.displayName ?? "")
                .font(.system(size: sideways ? 29 : 19 * size.k, weight: .heavy))
                .lineLimit(sideways ? 1 : 2).minimumScaleFactor(sideways ? 0.6 : 0.7)
        }
    }

    /// Magnetic, using the variation at the helicopter. COG is also shown in true; Direct-To is magnetic only.
    private func mag(_ deg: Double?) -> Double? {
        guard let deg, let me = store.liveMe else { return nil }
        return Nav.toMag(deg, at: me.coord)
    }
}

/// Prototype #markpop: 340 pt card under the Live pill (white .97 / night #1E2633 .97, radius 18).
/// "SAVED TIMES" caps header, last 5 rows (time 800 18, coordinates 600 13), "n More in Settings",
/// and a red "Clear Saved Times" button that asks for a second tap.
struct SavedTimesPopover: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var armed = false

    var body: some View {
        let f = Fmt(s: settings)
        let dark = scheme == .dark
        let muted = dark ? Color(hex: "#A9AFB7") : Color(hex: "#5E6875")
        let rule = dark ? Color.white.opacity(0.08) : Color(red: 18/255, green: 28/255, blue: 40/255).opacity(0.08)
        let red = SH.red
        VStack(alignment: .leading, spacing: 0) {
            Text("SAVED TIMES").font(.system(size: 12, weight: .heavy)).tracking(0.84).foregroundStyle(muted)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
            if store.savedTimes.isEmpty {
                Text("None Yet · Tap the \(settings.clockOn ? "Clock" : "Tail Number") to Save a Time").font(.system(size: 14, weight: .semibold)).foregroundStyle(muted)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            } else {
                ForEach(store.savedTimes.prefix(5)) { t in
                    Button {
                        store.showMarks = false
                        store.followMe = false
                        store.map.markToShow = t
                        store.map.show(t.coord)
                        store.map.refreshOverlays()
                    } label: {
                        HStack(spacing: 12) {
                            Text(f.clock(t.time)).font(.system(size: 18, weight: .heavy).monospacedDigit())
                                .foregroundStyle(dark ? Color(hex: "#E9ECEF") : Color(hex: "#1B2230"))
                            Spacer()
                            Text(f.coord(t.coord)).font(.system(size: 13, weight: .semibold)).foregroundStyle(muted).lineLimit(1)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) { rule.frame(height: 1) }
                    }
                    .buttonStyle(.plain)
                }
                if store.savedTimes.count > 5 {
                    Text("\(store.savedTimes.count - 5) More in Settings").font(.system(size: 13, weight: .semibold)).foregroundStyle(muted)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                }
                Button {
                    if armed { store.clearSavedTimes(); store.showMarks = false; store.showToast("Saved Times Cleared") }
                    else {
                        armed = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { armed = false }
                    }
                } label: {
                    Text(armed ? "Tap Again to Clear All" : "Clear Saved Times")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(armed ? .white : SH.redText(dark))
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(armed ? red : .clear)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) { rule.frame(height: 1) }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, store.savedTimes.isEmpty ? 6 : 0)
        .frame(width: 340)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .liquidGlass(22)
    }
}

/// A tap on the helicopter's breadcrumbs shows this, to clear them early (Sam). Beside the finger, never under it, and gone after 5 seconds.
struct ClearBreadcrumbsButton: View {
    let tapped: CGPoint      // on the map
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    static let size = CGSize(width: 214, height: 54)

    /// Above the finger, or below it where the top bars are in the way.
    static func place(_ p: CGPoint, width: CGFloat, top: CGFloat) -> CGPoint {
        let edge = size.width / 2 + 12, above = p.y - 56
        return CGPoint(x: min(max(p.x, edge), width - edge), y: above - size.height / 2 > top + 8 ? above : p.y + 56)
    }

    var body: some View {
        GeometryReader { geo in
            Button { store.clearHeliTrail() } label: {
                Text("Clear Breadcrumbs").font(.system(size: 19, weight: .bold))
                    .foregroundStyle(SH.redText(scheme == .dark))
                    .frame(width: Self.size.width, height: Self.size.height)
                    .liquidGlass(18)
            }
            .buttonStyle(.plain)
            .position(Self.place(tapped, width: geo.size.width - store.map.rightInset, top: store.map.topInset))
        }
        .task(id: tapped) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { store.clearCrumbsAt = nil }
        }
    }
}

/// A tap on a pilot station's circle shows this (Sam). It looks and behaves like Clear Breadcrumbs, and a tap on it takes Direct-To there.
struct DirectToButton: View {
    let tap: StationTap
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            Button { store.goDirect(to: tap.station) } label: {
                Text("Direct-To \(tap.station.code)").font(.system(size: 19, weight: .bold))
                    .foregroundStyle(ReadingInk(dark: scheme == .dark).value)
                    .frame(width: ClearBreadcrumbsButton.size.width, height: ClearBreadcrumbsButton.size.height)
                    .liquidGlass(18)
            }
            .buttonStyle(.plain)
            .position(ClearBreadcrumbsButton.place(tap.at, width: geo.size.width - store.map.rightInset, top: store.map.topInset))
        }
        .task(id: tap) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { store.stationTap = nil }
        }
    }
}

/// A tap on a wind arrow shows the station's readings (Sam). It stays beside the station while the map moves, until its X or a tap on the map.
struct WindBadge: View {
    let station: WindStation
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    static func size(_ s: WindStation) -> CGSize {
        if let a = s.airport { return CGSize(width: 368, height: 252 + CGFloat(a.lines(metarLetters).count) * 15) }
        return CGSize(width: 368, height: s.keeper == nil ? 184 : 296)
    }
    /// A line of the METAR in the box.
    private static let metarLetters = 44

    /// Below the station, or above it where the ship panel is in the way, and always whole on the open part of the map.
    static func place(_ p: CGPoint, size: CGSize, in open: CGRect) -> CGPoint {
        let w = size.width / 2, h = size.height / 2
        let below = p.y + 22 + h, y = below + h <= open.maxY ? below : p.y - 40 - h
        return CGPoint(x: min(max(p.x, open.minX + w), max(open.minX + w, open.maxX - w)), y: min(max(y, open.minY + h), max(open.minY + h, open.maxY - h)))
    }

    var body: some View {
        let _ = store.mapTick
        GeometryReader { geo in
            let m = store.map
            let open = CGRect(x: 12, y: m.topInset + 8, width: geo.size.width - m.rightInset - 24, height: geo.size.height - m.topInset - m.bottomInset - 24)
            if let p = m.point(station.coord) {
                badge.position(Self.place(p, size: Self.size(station), in: open))
            }
        }
    }

    private var badge: some View {
        let f = Fmt(s: settings), ink = ReadingInk(dark: scheme == .dark)
        return VStack(alignment: .leading, spacing: 9) {
            title(ink)
            wind(f, ink)
            if let a = station.airport { sky(a, ink) }
            VStack(alignment: .leading, spacing: 1) {
                Text(source(f))
                Text(station.kind == .airport ? "NOAA Aviation Weather Center" : "Environment Canada")
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(ink.label).lineLimit(1).minimumScaleFactor(0.6)
            if let k = station.keeper {
                Rectangle().fill(ink.muted.opacity(0.35)).frame(height: 1)
                keeper(k, f, ink)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: Self.size(station).width, height: Self.size(station).height)
        .liquidGlass(22)
        .contentShape(Rectangle())
    }

    private func title(_ ink: ReadingInk) -> some View {
        HStack(spacing: 8) {
            StationMark(kind: station.kind).fill(ink.value).frame(width: 27, height: 36).padding(.trailing, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(station.name).font(.system(size: 20, weight: .bold)).foregroundStyle(ink.value).lineLimit(1).minimumScaleFactor(0.5)
                Text(station.kind == .airport ? "Airport · \(station.id)" : station.kind.title).font(.system(size: 13, weight: .medium)).foregroundStyle(ink.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Self.age(station.age(at: store.tick))).font(.system(size: 18, weight: .heavy).monospacedDigit())
                .foregroundStyle(station.isOld(at: store.tick) ? Self.old : ink.value).fixedSize()
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(ink.value.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button { store.windTap = nil } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.value)
                    .frame(width: 34, height: 34).background(ink.value.opacity(0.1), in: Circle())
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    /// Where it blows from in magnetic, with true in brackets under it; the arrow on the map stays true (Sam, 136). Then the speeds. Never cut short: all the numbers get smaller together when they don't fit (134).
    private func wind(_ f: Fmt, _ ink: ReadingInk) -> some View {
        ViewThatFits(in: .horizontal) {
            readings(27, f, ink)
            readings(23, f, ink)
            readings(19, f, ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func readings(_ size: CGFloat, _ f: Fmt, _ ink: ReadingInk) -> some View {
        let speed = f.groundSpeed(station.speed), gust = station.gust.map { f.groundSpeed($0) }
        let buoy = station.kind == .buoy, magnetic = station.from.map { Nav.toMag($0, at: station.coord) }
        return HStack(alignment: .top, spacing: 0) {
            reading("WIND FROM", station.airport?.variable == true ? "VRB" : f.deg(magnetic), magnetic == nil ? "" : "M", station.from.map { "(\(f.deg($0)) T)" }, ink, size: size).fixedSize()
            gap(buoy)
            reading("SPEED", speed.0, speed.1.uppercased(), nil, ink, size: size).fixedSize()
            gap(buoy)
            reading("GUST", gust?.0 ?? "–", gust?.1.uppercased() ?? "", nil, ink, size: size).fixedSize()
            if buoy {
                gap(buoy)
                reading("WAVES", station.waves.map { String(format: "%.1f", $0) } ?? "–", station.waves == nil ? "" : "m", nil, ink, size: size).fixedSize()
            }
        }
    }

    /// An airport's ceiling, visibility and altimeter, and the METAR they come from as it was sent (Sam).
    @ViewBuilder private func sky(_ a: AirportReport, _ ink: ReadingInk) -> some View {
        let ceiling: (String, String) = switch a.ceiling {
        case .feet(let h): (h.formatted(.number.locale(Locale(identifier: "en_CA"))), "FT")
        case .clear: ("None", "")
        case .notReported: ("–", "")
        }
        HStack(alignment: .top, spacing: 26) {
            reading("CEILING", ceiling.0, ceiling.1, nil, ink).fixedSize()
            reading("VISIBILITY", a.visibility ?? "–", a.visibility == nil ? "" : "SM", nil, ink)
            reading("ALTIMETER", a.altimeter ?? "–", "", nil, ink).fixedSize()
        }
        Text(a.lines(Self.metarLetters).joined(separator: "\n")).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(ink.label)
            .minimumScaleFactor(0.7)
    }

    /// Four readings fill the box, three stand together at its left.
    private func gap(_ fill: Bool) -> some View { Spacer(minLength: 8).frame(maxWidth: fill ? .infinity : 26) }

    private func source(_ f: Fmt) -> String {
        if station.byKeeper {
            let k = station.keeper
            return "Wind by the Keeper at \(f.clock(station.measured))" + (k?.windFrom.map { " · \($0)" } ?? "") + (k?.estimated == true ? ", Estimated" : "")
        }
        return "Measured \(f.clock(station.measured))" + (station.published.map { " · Published \(f.clock($0))" } ?? "")
    }

    /// Older than the wind reading, so it has its own time and age.
    private func keeper(_ k: KeeperReport, _ f: Fmt, _ ink: ReadingInk) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("Keeper's Report \(f.clock(k.time))").foregroundStyle(ink.label)
                Text("· \(Self.age(k.age(at: store.tick))) Ago").foregroundStyle(k.age(at: store.tick) > WindStation.oldAfter ? Self.old : ink.label)
            }
            .font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(alignment: .top, spacing: 6) {
                reading("VISIBILITY", k.visibility, "MI", k.weather, ink).frame(maxWidth: .infinity, alignment: .leading)
                reading("SEA", k.seaFeet.map(String.init) ?? "–", k.seaFeet == nil ? "" : "FT", k.sea, ink).frame(maxWidth: .infinity, alignment: .leading)
                reading("SWELL", k.swellFrom ?? "–", "", k.swell, ink).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static let old = Color(hex: "#D9480F")

    /// In minutes up to two hours: "1 h" could be 60 minutes or 119.
    static func age(_ a: TimeInterval) -> String {
        let m = Int(a / 60)
        return m < 120 ? "\(m) m" : "\(m / 60) h"
    }

    private func label(_ s: String, _ ink: ReadingInk) -> some View {
        Text(s).font(.system(size: 11, weight: .bold)).foregroundStyle(ink.label)
    }

    private func reading(_ name: String, _ value: String, _ unit: String, _ below: String?, _ ink: ReadingInk, size: CGFloat = 27) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label(name, ink)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: size, weight: .heavy).monospacedDigit()).foregroundStyle(ink.value)
                Text(unit).font(.system(size: 12, weight: .bold)).foregroundStyle(ink.label)
            }
            if let below { Text(below).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.label).lineLimit(2) }     // "Light Freezing Drizzle, Fog"
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// What kind of station it is, left of its name (Sam): a lighthouse, a buoy, an airport as on aviation charts, or a windsock for a station on land.
/// Drawn 24 by 32 units.
struct StationMark: Shape {
    let kind: WindStation.Kind

    func path(in rect: CGRect) -> Path {
        var p = Path()
        func area(_ points: [(CGFloat, CGFloat)]) { p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath() }
        func stroke(_ l: Path) { p.addPath(l.strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round))) }
        func line(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) {
            var l = Path()
            l.move(to: CGPoint(x: a.0, y: a.1)); l.addLine(to: CGPoint(x: b.0, y: b.1))
            stroke(l)
        }
        switch kind {
        case .lighthouse:
            area([(8.4, 5.4), (12, 1.4), (15.6, 5.4)])
            area([(9.8, 6.4), (14.2, 6.4), (14.2, 9.6), (9.8, 9.6)])
            area([(8.2, 10.6), (15.8, 10.6), (15.8, 12.4), (8.2, 12.4)])
            area([(9.2, 13.4), (14.8, 13.4), (15.3, 18.4), (8.7, 18.4)])
            area([(8.5, 20.2), (15.5, 20.2), (16.4, 30.4), (7.6, 30.4)])
            line((6.2, 6.9), (2.8, 5.3)); line((6.2, 9.1), (2.8, 10.7))
            line((17.8, 6.9), (21.2, 5.3)); line((17.8, 9.1), (21.2, 10.7))
        case .buoy:
            area([(10.4, 3.4), (13.6, 3.4), (13.6, 7.2), (10.4, 7.2)])
            line((8.8, 8.6), (15.2, 8.6)); line((9.8, 8.6), (7.6, 18.4)); line((14.2, 8.6), (16.4, 18.4)); line((9, 13.4), (15, 13.4))
            p.addRoundedRect(in: CGRect(x: 4.2, y: 18.6, width: 15.6, height: 6), cornerSize: CGSize(width: 2.4, height: 2.4))
            var wave = Path()
            wave.move(to: CGPoint(x: 2.4, y: 28.6))
            for i in 0..<4 {
                let x = 2.4 + 4.8 * CGFloat(i)
                wave.addQuadCurve(to: CGPoint(x: x + 4.8, y: 28.6), control: CGPoint(x: x + 2.4, y: i % 2 == 0 ? 26 : 31.2))
            }
            stroke(wave)
        case .airport:
            // The runway is left open in the circle: its corners run the other way round.
            let c = CGPoint(x: 12, y: 16)
            p.addArc(center: c, radius: 8, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
            p.closeSubpath()
            let turn = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: 40 * .pi / 180)
            p.addLines([(-1.5, -5.7), (-1.5, 5.7), (1.5, 5.7), (1.5, -5.7)].map { CGPoint(x: $0.0, y: $0.1).applying(turn) })
            p.closeSubpath()
            area([(10.6, 5), (13.4, 5), (13.4, 8.2), (10.6, 8.2)]); area([(10.6, 23.8), (13.4, 23.8), (13.4, 27), (10.6, 27)])
            area([(1, 14.6), (4.2, 14.6), (4.2, 17.4), (1, 17.4)]); area([(19.8, 14.6), (23, 14.6), (23, 17.4), (19.8, 17.4)])
        case .land:
            line((4.4, 6.6), (4.4, 25.6)); line((1.9, 25.8), (6.9, 25.8))
            area([(6.4, 7.2), (11, 8.2), (11, 15.4), (6.4, 16.4)])
            area([(12.4, 8.5), (16.4, 9.4), (16.4, 14.2), (12.4, 15.1)])
            area([(17.8, 9.7), (21.8, 10.5), (21.8, 13.1), (17.8, 13.9)])
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 32)).offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

// MARK: - Map controls, copied from the prototype (Liquid Glass look, 24-unit SVG icons)

/// Opens the ship list, and shows where live ships come from (Sam, 2026-12-22):
/// blue "Live AIS" = hunter connected, green "Live CELL" = internet only, red "Not Connected" = neither.
/// The dot flashes only while ships are live.
struct LivePill: View {
    var action: (() -> Void)?      // in place of the ship list's page, for the iPhone's card
    @Environment(AppStore.self) private var store

    private func color(_ link: LinkState) -> Color {
        switch link {
        case .hunter: SH.ais
        case .cell: SH.cell
        case .connecting: Color(hex: "#9AA1AB")
        case .none: Color(hex: "#FF3B30")
        }
    }

    var body: some View {
        let link = store.link
        let text = link.label(ships: store.liveCount)
        Button { if let action { action() } else { store.screen = .ships } } label: {
            HStack(spacing: 8) {
                LiveDot(color: color(link), flashing: link == .hunter || link == .cell)
                    .id(link)   // a fresh dot per state, so the flash restarts or stops cleanly
                Text(text).font(.system(size: 16, weight: .bold).monospacedDigit())
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .liquidGlass(30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint("Shows the ship list")
    }
}

/// Beside the Live pill while the helicopter's position is missing: "No GPS", or "Location Off" or "Precise Location Off", which open
/// the app's page in the device's Settings (Sam). The numbers that need the position are dashes then.
struct NoPositionPill: View {
    let why: AppStore.NoPosition
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch why {
        case .noGPS: pill("No GPS")
        case .locationOff: settings("Location Off")
        case .notPrecise: settings("Precise Location Off")
        }
    }

    private func settings(_ text: String) -> some View {
        Button { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } label: { pill(text) }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Settings")
    }

    private func pill(_ text: String) -> some View {
        HStack(spacing: 8) {
            LiveDot(color: Color(hex: "#FF3B30"), flashing: false)
            Text(text).font(.system(size: 16, weight: .bold))
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .liquidGlass(30)
    }
}

/// With the spare hunter, which can be in either helicopter (Sam): one low row under the Live button, so the map stays free.
/// Left alone or closed, the helicopter stays as it is.
struct WhichHelicopter: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // On the iPhone the question stands above its answers: in one row they don't fit.
        let rows = Device.phone ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        rows {
            Text("Which Helicopter?").font(.system(size: 16, weight: .bold)).fixedSize().padding(.trailing, 4).padding(.top, Device.phone ? 8 : 0)
            answers
        }
        .padding(.leading, 18).padding(.trailing, 4).padding(.vertical, 5)
        .liquidGlass(27)
        .animation(.easeOut(duration: 0.15), value: store.tailJustPicked)
        .task(id: store.tailJustPicked) {
            guard store.tailJustPicked != nil else { return }
            do { try await Task.sleep(for: .seconds(0.8)) } catch { return }     // tapped the other one: its own 0.8 seconds
            store.tailJustPicked = nil
        }
        .onDisappear { store.tailJustPicked = nil }
    }

    private var answers: some View {
        HStack(spacing: 8) {
            ForEach(TailNumber.allCases) { t in
                // Both plain; the tapped one turns blue, then the row closes (Sam).
                let on = store.tailJustPicked == t
                Button { store.pick(tail: t); store.tailJustPicked = t } label: {
                    Text(t.rawValue).font(.system(size: 17, weight: .heavy)).fixedSize()
                        .foregroundStyle(on || scheme == .dark ? .white : Color(hex: "#1B2230"))
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(on ? SH.ais : scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Button { store.askTailLater() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(scheme == .dark ? Color(hex: "#A9AFB7") : Color(hex: "#5E6875"))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not Now")
        }
    }
}

/// Prototype fpulse: a ring grows around the dot and fades, every 1.6 s.
private struct LiveDot: View {
    let color: Color
    let flashing: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            if flashing, Device.phone {
                // By the clock: on the iPhone the ring only faded at its full size and never grew out of the dot (Sam). The same flash as the iPad's.
                TimelineView(.animation) { now in
                    let part = Self.grown(now.date)
                    Circle().fill(color).frame(width: 28, height: 28)
                        .scaleEffect((12 + 16 * part) / 28).opacity(0.6 * (1 - part))
                }
            } else if flashing {
                Circle().fill(color.opacity(pulse ? 0 : 0.6))
                    .frame(width: pulse ? 28 : 12, height: pulse ? 28 : 12)
                    .onAppear { withAnimation(.easeOut(duration: 1.12).delay(0.48).repeatForever(autoreverses: false)) { pulse = true } }
            }
            Circle().fill(color).frame(width: 12, height: 12)
        }
        .frame(width: 12, height: 12)
    }

    /// How far the ring has grown, 0 to 1: still for 0.48 s, then 1.12 s easing out.
    private static func grown(_ now: Date) -> Double {
        let t = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)
        return UnitCurve.easeOut.value(at: max(0, (t - 0.48) / 1.12))
    }
}

/// Prototype #orfab: 60 pt round glass button. Track up = red/grey needle pointing north;
/// North up = red triangle over "N", only while north really is at the top: a map turned by hand shows the needle too.
struct OrientationButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var needle = 0.0     // counts on past 360, so the needle never spins the long way round when the map passes north

    var body: some View {
        Button { store.toggleOrientation() } label: {
            ZStack {
                if store.trackUp || store.mapTurned {
                    Canvas { ctx, size in
                        let k = size.width / 22, c = CGPoint(x: size.width / 2, y: size.height / 2)
                        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: c.x + x * k, y: c.y + y * k) }
                        var tip = Path(); tip.move(to: pt(0, -10)); tip.addLine(to: pt(4, 0)); tip.addLine(to: pt(-4, 0)); tip.closeSubpath()
                        var tail = Path(); tail.move(to: pt(0, 10)); tail.addLine(to: pt(4, 0)); tail.addLine(to: pt(-4, 0)); tail.closeSubpath()
                        ctx.fill(tip, with: .color(Color(hex: "#FF3B30"))); ctx.fill(tail, with: .color(Color(hex: "#C9CED6")))
                    }
                    .frame(width: 40, height: 40)
                    .rotationEffect(.degrees(needle))
                    .animation(.linear(duration: 0.8), value: needle)
                } else {
                    Canvas { ctx, size in
                        let k = size.width / 24, c = CGPoint(x: size.width / 2, y: size.height / 2)
                        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: c.x + x * k, y: c.y + y * k) }
                        var tri = Path(); tri.move(to: pt(0, -11)); tri.addLine(to: pt(4.5, -3)); tri.addLine(to: pt(-4.5, -3)); tri.closeSubpath()
                        ctx.fill(tri, with: .color(Color(hex: "#FF3B30")))
                        let n = ctx.resolve(Text("N").font(.system(size: 11 * k, weight: .heavy)).foregroundStyle(.foreground))
                        ctx.draw(n, at: pt(0, 9), anchor: UnitPoint(x: 0.5, y: 0.78))
                    }
                    .frame(width: 30, height: 30)
                }
            }
            .foregroundStyle(scheme == .dark ? Color(hex: "#E9ECEF") : Color(hex: "#1B2230"))
            .frame(width: 60, height: 60)
            .liquidGlass(30)
            .contentShape(Rectangle().inset(by: -14))
        }
        .buttonStyle(.plain)
        .onAppear {     // already pointing the right way when it appears
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { needle = -store.mapBearing }
        }
        .onChange(of: store.mapBearing) { _, b in needle += Nav.norm(-b - needle + 180) - 180 }
        .accessibilityLabel(store.trackUp ? "Track Up. Tap for North Up" : store.mapTurned ? "Map Turned. Tap for North Up" : "North Up. Tap for Track Up")
    }
}

/// Pencil button on the left under + and − (Sam, 2026-12-31), in their size and shape: opens and closes gPad.
/// Rides above the ship panel and the pad. Blue while the pad is open.
struct ScratchpadButton: View {
    let open: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Icon24(.pencil)
                .foregroundStyle(open ? (scheme == .dark ? SH.blueNight : Color(hex: "#007AFF"))
                                      : (scheme == .dark ? .white : Color(hex: "#1C1C1E")))
                .frame(width: 56, height: MapCell.height)
                .liquidGlass(18)
                .contentShape(Rectangle().inset(by: -6))   // half the way to −, so neither takes the other's taps
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "Close gPad" : "gPad")
    }
}

/// The air time beside the pencil, on the same glass as the Live badge and without a label. A tap pauses it and the next one starts it
/// again, like Timer in gPad. Paused it stays, fainter; at 0 it isn't there (Sam). Small and as high as the Live badge (Sam: "Very subtle").
struct LiveAirTime: View {
    let timer: FlightTimer

    var body: some View {
        let start = timer.airStart
        // Paused, once a minute is enough: a new day begins at 0.
        TimelineView(.periodic(from: start ?? .now, by: start == nil ? 60 : 1)) { t in
            if timer.showsOnMap(at: t.date) {
                let air = timer.airTime(at: t.date)
                Button { timer.tapAir() } label: {
                    Text(air.time + air.seconds)
                        .font(.system(size: 24, weight: .semibold).monospacedDigit())
                        .opacity(start == nil ? 0.5 : 1)
                        .fixedSize()
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .liquidGlass(30)
                        .contentShape(Rectangle().inset(by: -6))   // easier to hit than it looks
                }
                .buttonStyle(.plain)
                .clearsTimer(timer, shape: Capsule())
                .accessibilityLabel("Timer")
                .accessibilityHint(start == nil ? "Starts it" : "Pauses it")
            }
        }
    }
}

/// One 56×54 button of the map's left side.
struct MapCell<L: View>: View {
    let action: () -> Void
    @ViewBuilder let label: L
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            label.foregroundStyle(scheme == .dark ? .white : Color(hex: "#1C1C1E"))
                .frame(width: 56, height: MapCell<EmptyView>.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
extension MapCell where L == EmptyView { static var height: CGFloat { 54 } }

/// The hairline between two of them.
private struct MapCellLine: View {
    var upright = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(scheme == .dark ? Color(red: 235/255, green: 235/255, blue: 245/255).opacity(0.14) : Color(red: 60/255, green: 60/255, blue: 67/255).opacity(0.22))
            .frame(width: upright ? 0.5 : 56, height: upright ? MapCell.height : 0.5)
    }
}

/// Settings with the map style under it (Sam keeps that order), below the Live button. The course line has no button: pilots switched it off by accident (Sam).
struct MapButtons: View {
    var flat = false
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let group = flat ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        group {
            MapCell { store.showStyleMenu = false; store.screen = .settings } label: { Icon24(.gear) }
            MapCellLine(upright: flat)
            MapCell { store.showStyleMenu.toggle() } label: { Icon24(.map) }
            if Device.phone {
                MapCellLine(upright: flat)
                helicopterCell
            }
        }
        .liquidGlass(18)
        .overlay(alignment: .topLeading) {
            if store.showStyleMenu {
                // Opens to the right of the buttons (12 pt gap), its top level with theirs. A plain offset: on the iPad an alignment guide
                // in here had no effect, and the menu hung off the left of the screen (Sam, build 44).
                StyleMenu { store.showStyleMenu = false }
                    .fixedSize()
                    .offset(x: (flat ? 112.5 : 56) + 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
            }
        }
        .animation(.snappy(duration: 0.2), value: store.showStyleMenu)   // a tap on the map closes it too
    }

    /// Turns the iPhone's flight view on and off (Sam). Blue while it's on.
    private var helicopterCell: some View {
        let on = store.flying
        return Button { store.showStyleMenu = false; store.toggleFlightView() } label: {
            HelicopterGlyph()
                .foregroundStyle(on || scheme == .dark ? .white : Color(hex: "#1C1C1E"))
                .frame(width: 56, height: MapCell.height)
                .background(on ? SH.ais : .clear, in: UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Flight View")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ZoomButtons: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            MapCell { store.map.zoom(by: 1) } label: { Icon24(.plus) }
            MapCellLine()
            MapCell { store.map.zoom(by: -1) } label: { Icon24(.minus) }
        }
        .liquidGlass(18)
    }
}

/// Prototype #stylemenu: glass card (radius 24, padding 14) with Day and Night chart thumbnails (76 pt, radius 16);
/// the chosen one has a 3 pt orange (#FF6B1A) ring and a heavier label.
struct StyleMenu: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    let done: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            item(.day, "Day", "ThumbDay")
            item(.night, "Night", "ThumbNight")
        }
        .padding(14)
        .liquidGlass(24)
    }

    private func item(_ a: Appearance, _ title: String, _ img: String) -> some View {
        let on = settings.appearance == a
        return Button {
            settings.appearance = a
            done()
        } label: {
            VStack(spacing: 7) {
                Image(img).resizable().scaledToFill()
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(hex: "#FF6B1A"), lineWidth: on ? 3 : 0).padding(-1.5))
                Text(title).font(.system(size: 14, weight: on ? .heavy : .semibold))
                    .foregroundStyle(scheme == .dark ? Color(hex: "#F2F3F5") : Color(hex: "#0B2545"))
            }
        }
        .buttonStyle(.plain)
    }
}

/// The prototype's 24×24 SVG icons, drawn at 26 pt.
struct Icon24: View {
    enum Kind { case gear, map, plus, minus, pencil }
    let kind: Kind
    init(_ k: Kind) { kind = k }

    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 24
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            func stroke(_ p: Path, _ w: Double) {
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round))
            }
            switch kind {
            case .gear:
                // 8 teeth: 32 points alternating R 10.2 / r 7.6, hole r 3.4 (even-odd)
                var p = Path()
                for i in 0..<32 {
                    let a = Double(i) / 32 * 2 * .pi - .pi / 2, rr = (i % 4 < 2) ? 10.2 : 7.6
                    let q = pt(12 + rr * cos(a), 12 + rr * sin(a))
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                p.closeSubpath()
                p.addEllipse(in: CGRect(x: (12 - 3.4) * k, y: (12 - 3.4) * k, width: 6.8 * k, height: 6.8 * k))
                ctx.fill(p, with: .foreground, style: FillStyle(eoFill: true))
            case .map:
                var p = Path()
                p.move(to: pt(9, 3.8)); p.addLine(to: pt(3.2, 6.2)); p.addLine(to: pt(3.2, 20.2)); p.addLine(to: pt(9, 17.8))
                p.addLine(to: pt(15, 20.2)); p.addLine(to: pt(20.8, 17.8)); p.addLine(to: pt(20.8, 3.8)); p.addLine(to: pt(15, 6.2)); p.closeSubpath()
                var fillCtx = ctx; fillCtx.opacity = 0.14; fillCtx.fill(p, with: .foreground)
                stroke(p, 1.9)
                var f = Path(); f.move(to: pt(9, 3.8)); f.addLine(to: pt(9, 17.8)); f.move(to: pt(15, 6.2)); f.addLine(to: pt(15, 20.2))
                stroke(f, 1.9)
            case .plus:
                var p = Path(); p.move(to: pt(12, 5)); p.addLine(to: pt(12, 19)); p.move(to: pt(5, 12)); p.addLine(to: pt(19, 12))
                stroke(p, 2)
            case .minus:
                var p = Path(); p.move(to: pt(5, 12)); p.addLine(to: pt(19, 12))
                stroke(p, 2)
            case .pencil:
                var p = Path()
                p.move(to: pt(4, 20)); p.addLine(to: pt(5.1, 15.4)); p.addLine(to: pt(16.2, 4.3))
                p.addQuadCurve(to: pt(19.2, 4.3), control: pt(17.7, 2.8)); p.addLine(to: pt(19.7, 4.8))
                p.addQuadCurve(to: pt(19.7, 7.8), control: pt(21.2, 6.3)); p.addLine(to: pt(8.6, 18.9)); p.closeSubpath()
                p.move(to: pt(14, 6.5)); p.addLine(to: pt(17.5, 10))
                stroke(p, 2)
            }
        }
        .frame(width: 26, height: 26)
    }
}

/// The locate icon: the prototype's ring with four lines, reaching clearly into the ring as well as out of it
/// (Sam picked this one, 2026-12-25). In a 24 grid: ring radius 6.5, stroke 2.2.
struct CrosshairGlyph: View {
    let side: CGFloat
    var body: some View {
        Crosshair()
            .stroke(style: StrokeStyle(lineWidth: 2.2 * side / 24, lineCap: .round))
            .frame(width: side, height: side)
    }
}

private struct Crosshair: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path(ellipseIn: CGRect(x: c.x - 6.5 * k, y: c.y - 6.5 * k, width: 13 * k, height: 13 * k))
        let ways: [(CGFloat, CGFloat)] = [(0, -1), (0, 1), (-1, 0), (1, 0)]
        for (dx, dy) in ways {
            p.move(to: CGPoint(x: c.x + dx * 3.7 * k, y: c.y + dy * 3.7 * k))
            p.addLine(to: CGPoint(x: c.x + dx * 9.5 * k, y: c.y + dy * 9.5 * k))
        }
        return p
    }
}

/// The credits of the map and the ships, behind one small button (Sam). The licences allow that: Open Waters asks for a Data Sources page
/// that opens from the map. OpenStreetMap wants its name on the map when the app opens; after five seconds it may go.
struct CreditsButton: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var opening = true

    var body: some View {
        HStack(spacing: 8) {
            if opening {
                Text("© OpenStreetMap" + (settings.cellOn ? " · Open Waters" : ""))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .liquidGlass(15)
                    .transition(.opacity)
            }
            Button { store.showDataSources = true } label: {
                Image(systemName: "info").font(.system(size: 11, weight: .bold))
                    .frame(width: 22, height: 22)
                    .liquidGlass(11)
                    .contentShape(Rectangle().inset(by: -11))   // small to look at (Sam), still 44 points to tap
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Data Sources")
        }
        .foregroundStyle(scheme == .dark ? .white : Color(hex: "#1C1C1E"))
        .animation(.easeOut(duration: 0.4), value: opening)
        .task(id: store.loading) {       // its 5 seconds start once the loading screen is gone
            guard !store.loading else { return }
            try? await Task.sleep(for: .seconds(5))
            opening = false
        }
    }
}

/// "Data sources": every source behind the CELL ships on screen, each with its licence link.
struct DataSourcesView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// The credit line without its URL, e.g. "AISHub (https://...)" -> "AISHub".
    static func name(_ credit: String) -> String {
        guard let u = url(credit) else { return credit }
        return credit.replacingOccurrences(of: u.absoluteString, with: "")
            .replacingOccurrences(of: "()", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—:")))
    }

    static func url(_ credit: String) -> URL? {
        let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return d?.firstMatch(in: credit, range: NSRange(credit.startIndex..., in: credit))?.url
    }

    var body: some View {
        NavigationStack {
            List {
                if settings.cellOn && !store.cellCredits.isEmpty {
                    Section {
                        ForEach(store.cellCredits, id: \.self) { c in
                            if let u = Self.url(c) { row(Self.name(c), u) } else { Text(c) }
                        }
                    } header: { Text("CELL Ships On Screen") } footer: {
                        Text("Internet AIS positions come from Open Waters, which gathers them from these sources. Tap a source to see its licence.")
                    }
                }
                Section {
                    ForEach(Chart.sources, id: \.name) { row($0.name, $0.url) }
                } header: { Text("Map") } footer: { Text(Chart.credits) }
            }
            .navigationTitle("Data Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ name: String, _ url: URL) -> some View {
        Link(destination: url) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.semibold))
                Text(url.absoluteString).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}


/// Two-finger measure, drawn like the prototype's `.meas`: white-cased navy line with a crosshair
/// and circle at each end, and one label along the line, never upside down:
/// "← 321°T 305°M | 5.9 nm | 0:36 @10 kn | 140°T 125°M →". Each arrow points at the end its
/// bearing goes to. Settings › Bigger Map Text puts the distance and time on a line above the bearings. Time uses the selected ship's speed while it moves, else Settings › Units › Default Measuring Tool Speed (10 kn to start with).
struct MeasureOverlay: View {
    struct Layout { var lineAng, ang, v, bl, br, d: Double; var mid: CGPoint; var spText, hm: String }

    static func layout(_ m: Measure, _ A: CGPoint, _ B: CGPoint, sog: Double?, standard: Double, unit: SpeedUnit, big: Bool) -> Layout {
        let lineAng = atan2(B.y - A.y, B.x - A.x) * 180 / .pi
        var ang = lineAng
        var La = m.a, Ra = m.b
        if ang > 90 || ang < -90 { ang += 180; La = m.b; Ra = m.a }   // never upside down
        let nr = (ang - 90) * .pi / 180                               // label sits beside the line
        let gap: CGFloat = big ? 40 : 20                              // two lines when it's big: clear of the crosshairs
        let mid = CGPoint(x: (A.x + B.x) / 2 + cos(nr) * gap, y: (A.y + B.y) / 2 + sin(nr) * gap)
        let d = Nav.distanceNM(m.a, m.b)
        let sp = (sog ?? 0) > 0.5 ? sog! : standard
        let spv = sp * unit.factor
        let spText = abs(sp - sp.rounded()) < 0.05 ? String(format: "%.0f", spv) : String(format: "%.1f", spv)
        let mins = Int((d / sp * 60).rounded())
        return Layout(lineAng: lineAng, ang: ang, v: Nav.magvar(m.a), bl: Nav.bearing(Ra, La), br: Nav.bearing(La, Ra), d: d,
                      mid: mid, spText: spText, hm: String(format: "%d:%02d", mins / 60, mins % 60))
    }

    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = store.mapTick
        let dark = scheme == .dark
        if let m = store.measure, let A = store.map.point(m.a), let B = store.map.point(m.b) {
            let f = Fmt(s: settings)
            let big = settings.bigMapText
            let size: CGFloat = big ? 19 : 13
            let small = Font.system(size: big ? 15 : 10, weight: .bold)
            let g = Self.layout(m, A, B, sog: store.selected?.report?.sog, standard: Double(settings.measureSpeed), unit: settings.speedUnit, big: big)
            let lineAng = g.lineAng, ang = g.ang, mid = g.mid, v = g.v, bl = g.bl, br = g.br
            let dist = f.dist(g.d), spText = g.spText, hm = g.hm
            let ink = dark ? Color(hex: "#E9ECEF") : Color(hex: "#121C28")
            let mag = dark ? Color(hex: "#FF9A5C") : Color(hex: "#C2410C")
            let muted = dark ? Color(hex: "#9AA4AF") : Color(hex: "#6E737A")
            let sep = Rectangle().fill(dark ? Color.white.opacity(0.2) : Color(red: 18/255, green: 28/255, blue: 40/255).opacity(0.18)).frame(width: 1, height: big ? 16 : 11)
            let left = Text("←\u{200A}" + f.deg(bl) + "T ") + Text(f.deg(bl - v) + "M").foregroundColor(mag)
            let far = Text(dist.0) + Text(dist.1).font(small).foregroundColor(muted)
            let time = Text(hm) + Text("@" + spText + settings.speedUnit.label).font(small).foregroundColor(muted)
            let right = Text(f.deg(br) + "T ") + Text(f.deg(br - v) + "M").foregroundColor(mag) + Text("\u{200A}→")

            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    var p = Path(); p.move(to: A); p.addLine(to: B)
                    for e in [A, B] {
                        let r = lineAng * .pi / 180
                        func rot(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
                            CGPoint(x: e.x + dx * cos(r) - dy * sin(r), y: e.y + dx * sin(r) + dy * cos(r))
                        }
                        p.move(to: rot(-14, 0)); p.addLine(to: rot(14, 0))
                        p.move(to: rot(0, -14)); p.addLine(to: rot(0, 14))
                        p.addEllipse(in: CGRect(x: e.x - 9, y: e.y - 9, width: 18, height: 18))
                    }
                    let style = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round) }
                    ctx.stroke(p, with: .color(dark ? Color(hex: "#0B1015") : .white), style: style(7))
                    ctx.stroke(p, with: .color(dark ? Color(hex: "#E9ECEF") : Color(hex: "#0B2545")), style: style(3))
                }
                Group {
                    if big {   // on one line it would run off the screen
                        VStack(spacing: 0) {
                            HStack(spacing: 7) { far; sep; time }
                            HStack(spacing: 7) { left; sep; right }
                        }
                    } else {
                        HStack(spacing: 4) { left; sep; far; sep; time; sep; right }
                    }
                }
                .font(.system(size: size, weight: .heavy).monospacedDigit())
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, big ? 9 : 6).padding(.vertical, big ? 2 : 1)
                .background(dark ? Color(hex: "#1C232C") : .white, in: RoundedRectangle(cornerRadius: 7))
                .shadow(color: .black.opacity(dark ? 0.6 : 0.25), radius: dark ? 5 : 4, y: 2)
                .rotationEffect(.degrees(ang))
                .position(mid)
            }
        }
    }
}

/// Switches for what the map shows. Modifiers of their own, these and the breadcrumbs': one long .onChange chain on RootView is slow for the compiler.
private struct MapSettings: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    func body(content: Content) -> some View {
        content
            .onChange(of: settings.showLanes) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showRupertRoutes) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showCorridor) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showSeamarks) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showPilotStations) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showAirspace) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.waypoints) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.showShipNames) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.bigShipNames) { _, _ in store.map.shipNameSizeChanged() }
            .onChange(of: settings.bigMapText) { _, _ in store.map.mapTextSizeChanged() }
            .onChange(of: settings.showDepth) { _, _ in store.map.applyLayerToggles() }
            .onChange(of: settings.hiddenTypes) { _, _ in store.map.refreshShips() }
            .onChange(of: settings.shipVectorMin) { _, _ in store.map.refreshShips() }
            .onChange(of: settings.shipVectorOn) { _, _ in store.map.refreshShips() }
            .onChange(of: settings.selectedVectorOn) { _, _ in store.map.refreshShips() }
            .onChange(of: settings.selectedVectorMin) { _, _ in store.map.refreshShips() }
    }
}

/// The flight log on all devices.
private struct LogSettings: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    func body(content: Content) -> some View {
        content
            .onChange(of: settings.logCloudOn) { _, _ in store.logCloud.apply() }
            .onChange(of: settings.flightTimerOn) { _, _ in store.logCloud.apply() }
    }
}

/// Settings › Weather.
private struct WeatherSettings: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    func body(content: Content) -> some View {
        content
            .onChange(of: settings.weatherKinds) { _, _ in store.weatherChanged() }
            .onChange(of: settings.weatherColours) { _, _ in store.map.refreshWind() }
            .onChange(of: settings.speedUnit) { _, _ in store.map.refreshWind() }
    }
}

/// Breadcrumb trail switches.
private struct TrailSettings: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    func body(content: Content) -> some View {
        content
            .onChange(of: settings.shipTrailOn) { _, _ in store.shipTrailChanged() }
            .onChange(of: settings.heliTrailOn) { _, _ in store.heliTrailChanged() }
            .onChange(of: settings.heliTrailHours) { _, _ in store.clearOldBreadcrumbs(); store.map.refreshTrails() }
            .onChange(of: settings.glutenFree) { _, _ in store.map.refreshTrails() }     // the helicopter's as a dashed line
            .onChange(of: settings.trailHours) { _, _ in store.shipTrailChanged() }
    }
}
