import SwiftUI

/// The iPhone's map, upright only (Sam, 2026-12-31). Its helicopter button goes between two screens:
/// on, the iPad's flight screen with its numbers fitted to the iPhone, as a backup in flight;
/// off, for before and after a flight, laid out like Apple Maps: no numbers, a dot for where you are, and a card at the bottom with the search or the ship.
struct PhoneMapScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var topHeight: CGFloat = 0
    @State private var panelHeight: CGFloat = 0
    @State private var showTrue = false     // the flight screen's ship panel, swiped up
    @State private var padShift: CGFloat = 0
    @State private var card = PhoneCard()

    private var padOpen: Bool { store.padOpen }

    /// The log needs more room than the writing: its rows are two lines high here.
    private func padHeight(_ geo: GeometryProxy) -> CGFloat {
        (geo.size.height * (settings.flightTimerOn && settings.padShowsLog ? 0.68 : 0.56)).rounded()
    }

    /// How much of the map's bottom is covered, from the safe area up. The card at its full height covers the map anyway, so the map stays where it was.
    private func cover(_ geo: GeometryProxy) -> CGFloat {
        if padOpen { return padHeight(geo) }
        if store.flying { return store.selected == nil ? 0 : max(0, panelHeight - geo.safeAreaInsets.bottom) }
        return card.cover(ship: store.selected, settings: settings)
    }

    private func updateMapInset(_ geo: GeometryProxy) {
        store.map.topInset = geo.safeAreaInsets.top + (store.flying ? topHeight : 0)
        store.map.bottomInset = cover(geo) == 0 ? 0 : cover(geo) + geo.safeAreaInsets.bottom
        store.map.rightInset = 0
    }

    private func setPad(_ open: Bool, _ geo: GeometryProxy) {
        guard open != padOpen else { return }
        if open { padShift = (padHeight(geo) - cover(geo)) / 2 }
        withAnimation(.snappy(duration: 0.28)) { store.padOpen = open }
        store.map.shift(left: 0, up: open ? padShift : -padShift)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                MapContainer(controller: store.map)
                    .ignoresSafeArea()
                if store.measure != nil {
                    MeasureOverlay().ignoresSafeArea().allowsHitTesting(false)
                }
                controls
                bottomButtons(geo)
                popups
                if padOpen { pad(geo) }
                if store.flying, !padOpen, let s = store.selected { panel(s, geo) }
                if let t = store.toast {
                    Text(t)
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .liquidGlass(22)
                        .padding(.top, store.flying ? 145 : 62)
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.25), value: store.selectedID)
            .animation(.snappy(duration: 0.25), value: store.flying)
            .animation(.snappy(duration: 0.25), value: card.level)
            .animation(.snappy(duration: 0.25), value: store.noPosition)
            .animation(.snappy(duration: 0.2), value: store.clearCrumbsAt)
            .animation(.snappy(duration: 0.2), value: store.stationTap)
            .animation(.snappy(duration: 0.2), value: store.windTap)
            .animation(.snappy(duration: 0.25), value: store.directStation?.code)
            .animation(.snappy(duration: 0.25), value: store.asksTail)
            .onAppear { updateMapInset(geo) }
            .onChange(of: cover(geo)) { _, _ in updateMapInset(geo) }
            .onChange(of: topHeight) { _, _ in updateMapInset(geo) }
            .onChange(of: store.flying) { _, _ in updateMapInset(geo) }
            .onChange(of: geo.size) { _, _ in updateMapInset(geo); store.map.ownShipMoved() }
            .onChange(of: store.selectedID) { _, id in
                showTrue = false
                card.shipLevel = 0      // another ship opens low, so the map stays in view
                if id != nil { card.searching = false }
            }
            .onChange(of: store.padTappedAway) { _, _ in setPad(false, geo) }
            .onChange(of: settings.scratchpadOn) { _, on in if !on { setPad(false, geo) } }
        }
        // Only gPad makes room for the keyboard. The card does so by itself, and the map behind it stays still.
        .ignoresSafeArea(.keyboard, edges: padOpen ? [] : .bottom)
        .sheet(isPresented: Binding(get: { store.phoneCardShows }, set: { _ in })) { PhoneCardView(card: card) }
    }

    // MARK: - Top

    private var controls: some View {
        VStack(spacing: 0) {
            if store.flying {
                PhoneTopBar()
                    .background(GeometryReader { g in
                        Color.clear.onAppear { topHeight = g.size.height }
                            .onChange(of: g.size.height) { _, h in topHeight = h }
                    })
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    // "Precise Location Off" is too long to stand beside it.
                    let below = store.noPosition == .notPrecise
                    HStack(spacing: 8) {
                        LivePill(action: store.flying ? nil : { store.select(nil); card.searchLevel = max(1, card.searchLevel) })
                        if let why = store.noPosition, !below { NoPositionPill(why: why).transition(.opacity) }
                    }
                    if below { NoPositionPill(why: .notPrecise).transition(.opacity) }
                    if store.asksTail { WhichHelicopter().transition(.opacity) }
                    MapButtons()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 12) {
                    if !store.flying { PhoneLocateButton() }
                    // Without the flight view only while the map is turned, as in Apple Maps.
                    if store.flying ? (store.followMe || store.trackUp || store.mapBearing != 0) : store.mapTurned { OrientationButton() }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, store.flying ? 10 : 6)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Bottom

    private func bottomButtons(_ geo: GeometryProxy) -> some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                if settings.scratchpadOn {
                    ScratchpadButton(open: padOpen) { setPad(!padOpen, geo) }
                    if settings.flightTimerOn { LiveAirTime(timer: store.flightTimer).frame(height: MapCell.height) }
                }
                Spacer(minLength: 0)
                CreditsButton()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, cover(geo) + 12)
        }
    }

    private func pad(_ geo: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ScratchpadPanel(pad: store.scratchpad, timer: settings.flightTimerOn ? store.flightTimer : nil, tight: true) { setPad(false, geo) }
                .frame(height: padHeight(geo))
        }
        .transition(.move(edge: .bottom))
    }

    private func panel(_ s: Ship, _ geo: GeometryProxy) -> some View {
        VStack {
            Spacer()
            PhoneShipPanel(ship: s, showTrue: showTrue || settings.showTrueHeadings, bottom: geo.safeAreaInsets.bottom)
                .background(GeometryReader { g in
                    Color.clear.onAppear { panelHeight = g.size.height }
                        .onChange(of: g.size.height) { _, h in panelHeight = h }
                })
                // As on the iPad: up for the true headings and the station, down to put them away, and only the X closes it.
                .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { v in
                    let h = v.translation.height
                    guard abs(h) > abs(v.translation.width), abs(h) > 40 || abs(v.predictedEndTranslation.height) > 120 else { return }
                    withAnimation(.snappy(duration: 0.28)) { showTrue = h < 0 }
                })
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.move(edge: .bottom))
    }

    /// The small buttons and boxes a tap on the map opens, the same as on the iPad.
    @ViewBuilder private var popups: some View {
        if let p = store.clearCrumbsAt { ClearBreadcrumbsButton(tapped: p).ignoresSafeArea().transition(.opacity) }
        if let t = store.stationTap { DirectToButton(tap: t).ignoresSafeArea().transition(.opacity) }
        if let w = store.openWind { WindBadge(station: w).ignoresSafeArea().transition(.opacity) }
    }
}

/// Locate at the top right, in the look it has in the flight screen's top bar (Sam).
struct PhoneLocateButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let on = store.followMe, dark = scheme == .dark
        GlassIconButton(name: store.flying ? "Follow Helicopter" : "My Location", size: .phone, extraWidth: 44 / 0.75 - 50,
                        tint: on ? SH.ais : nil, action: { store.locateTapped() }) {
            CrosshairGlyph(side: 27).foregroundStyle(on ? .white : Color(hex: dark ? "#E9ECEF" : "#1B2230"))
        }
    }
}

// MARK: - The flight screen

extension ReadingSize {
    /// Pills of 99 by 38 points with 30 point numbers (Sam), which fill an iPhone 17 Pro. An iPhone narrower than that shrinks them, a wider one leaves more room between them.
    static let phone = ReadingSize(width: 558)
    static func phone(width: CGFloat) -> ReadingSize { ReadingSize(width: 558 * min(1, width / 390)) }
}

/// A label with its pill under it: beside each other, as on the iPad, three don't fit.
struct PhoneReading<Label: View, Pills: View>: View {
    let size: ReadingSize
    @ViewBuilder let label: () -> Label
    @ViewBuilder let pills: () -> Pills
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            label()
                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                .foregroundStyle(ReadingInk(dark: scheme == .dark).label)
                .frame(height: 16).padding(.leading, 4)
            VStack(spacing: size.gap, content: pills)
        }
        .accessibilityElement(children: .combine)
    }
}

extension PhoneReading where Label == Text {
    init(_ label: String, size: ReadingSize, @ViewBuilder pills: @escaping () -> Pills) {
        self.init(size: size, label: { Text(label) }, pills: pills)
    }
}

/// COG magnetic, COG true, GS and locate; under them, with a ship or a pilot station to go to, Direct-To, DST and ETE. No tail number (Sam).
struct PhoneTopBar: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in bar(.phone(width: g.size.width)) }
            .frame(height: store.target == nil ? 64 : 126)
            .background {
                PanelGlass(shape: UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous)).ignoresSafeArea(edges: .top)
            }
            .contentShape(Rectangle())
            .onTapGesture {}     // a touch here never reaches the map under it
    }

    private func bar(_ size: ReadingSize) -> some View {
        let f = Fmt(s: settings), me = store.liveMe
        let gs = f.groundSpeed(me?.groundSpeed ?? 0), track = me?.track ?? me?.heading
        return VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                PhoneReading("COG", size: size) { ReadingPill(value: f.deg(mag(track)), cap: .mag, size: size) }
                Spacer(minLength: 4)
                PhoneReading("COG", size: size) { ReadingPill(value: f.deg(track), cap: .tru, size: size) }
                Spacer(minLength: 4)
                PhoneReading("GS", size: size) { ReadingPill(value: me?.groundSpeed == nil ? "–" : gs.0, cap: .unit(gs.1), size: size) }
                Spacer(minLength: 4)
                PhoneLocateButton()
            }
            if let to = store.target { target(to, f, size).transition(.opacity) }
        }
        .padding(.horizontal, 12)
    }

    private func target(_ r: Report, _ f: Fmt, _ size: ReadingSize) -> some View {
        let me = store.liveMe
        let dist = me.map { f.dist(Nav.distanceNM($0.coord, r.coord)) }
        let ete = f.ete(hours: me.flatMap { m in m.groundSpeed.flatMap { Nav.intercept(me: m.coord, gs: $0, ship: r) } }?.hours)
        return HStack(alignment: .bottom, spacing: 0) {
            PhoneReading(size: size) {
                HStack(spacing: 6) {
                    DirectToIcon(label: 15).accessibilityLabel("Direct-To")
                    if let s = store.directStation { Text(s.code).fontWeight(.heavy).foregroundStyle(ReadingInk(dark: scheme == .dark).value) }
                }
            } pills: {
                ReadingPill(value: f.deg(mag(me.map { Nav.bearing($0.coord, r.coord) })), cap: .mag, size: size, outline: settings.mattsMagenta ? SH.magenta : nil)
            }
            Spacer(minLength: 4)
            PhoneReading("DST", size: size) { ReadingPill(value: dist?.0 ?? "–", cap: .unit(dist?.1 ?? f.dist(0).1), size: size) }
            Spacer(minLength: 4)
            PhoneReading("ETE", size: size) { ReadingPill(value: ete.0, cap: .unit(ete.1), size: size) }
            Spacer(minLength: 4)
            Group {      // in the locate button's column
                if store.directStation != nil { PhoneCloseButton(name: "End Direct-To", side: 38) { store.goDirect(to: nil) } } else { Color.clear }
            }
            .frame(width: 44, height: 38)
        }
    }

    private func mag(_ deg: Double?) -> Double? {
        guard let deg, let me = store.liveMe else { return nil }
        return Nav.toMag(deg, at: me.coord)
    }
}

struct PhoneCloseButton: View {
    var name: LocalizedStringKey = "Close"
    var side: CGFloat = 44
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GlassIconButton(name: name, size: ReadingSize(width: 744 * side / 44), round: true, action: action) {
            Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).foregroundStyle(ReadingInk(dark: scheme == .dark).value)
        }
    }
}

/// The flight screen's ship panel: the ship with its age, then HDG, COG and SOG. Swiped up, true headings and the time to a pilot station under them.
struct PhoneShipPanel: View {
    let ship: Ship
    let showTrue: Bool
    let bottom: CGFloat      // the home indicator's space
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = store.tick      // every second, for the age
        let f = Fmt(s: settings), ink = ReadingInk(dark: scheme == .dark), age = f.age(ship.age)
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                PhoneShipBadge(ship: ship, size: 38)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ship.displayName).font(.system(size: 23, weight: .heavy)).foregroundStyle(ink.value).minimumScaleFactor(0.5)
                    if showTrue, let line = ship.phoneLine(settings) {
                        Text(line).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.label).minimumScaleFactor(0.75)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                ReadingPill(value: age.0, cap: .source(ship.source), size: ReadingSize(width: 455), suffix: age.1, tint: ship.isOld ? Color(hex: "#D9480F") : nil)
                PhoneCloseButton { store.select(nil) }
            }
            .frame(height: 44)
            GeometryReader { g in PhoneShipReadings(ship: ship, showTrue: showTrue, size: .phone(width: g.size.width + 24), station: showTrue) }
                .frame(height: showTrue ? 101 : 56)
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, max(12, bottom - 4))
        .background { PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)) }
        .overlay(alignment: .top) { Capsule().fill(settings.showTrueHeadings ? .clear : ink.grab).frame(width: 38, height: 5).padding(.top, 5) }
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

/// HDG, COG and SOG, with the true pills under them when they show. In flight the free place under SOG is the pilot station's.
struct PhoneShipReadings: View {
    let ship: Ship
    let showTrue: Bool
    let size: ReadingSize
    var station = false
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let sp = Fmt(s: settings).speed(ship.report?.sog ?? 0, tenths: true)
        HStack(alignment: .top, spacing: 0) {
            direction("HDG", ship.report?.heading)
            Spacer(minLength: 4)
            direction("COG", ship.report?.cog)
            Spacer(minLength: 4)
            PhoneReading("SOG", size: size) {
                ReadingPill(value: ship.report == nil ? "–" : sp.0, cap: .unit(sp.1), size: size)
                if station { PhoneStationMenu(ship: ship, size: size, withTime: true) }
            }
        }
    }

    private func direction(_ label: String, _ deg: Double?) -> some View {
        let f = Fmt(s: settings), mag = deg.flatMap { d in ship.report.map { Nav.toMag(d, at: $0.coord) } }
        return PhoneReading(label, size: size) {
            ReadingPill(value: f.deg(mag), cap: .mag, size: size)
            if showTrue { ReadingPill(value: f.deg(deg), cap: .tru, size: size).transition(.opacity) }
        }
    }
}

/// Picks the pilot station the ship is going to, nearest first, in iOS's own menu. In flight the button also shows the time to it.
struct PhoneStationMenu: View {
    let ship: Ship
    let size: ReadingSize
    var withTime = false
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    /// No button where there are no stations.
    static func shows(_ ship: Ship, _ store: AppStore) -> Bool { store.pickedStation(for: ship.id) != nil || !StationAhead.around(ship).isEmpty }
    static func hours(_ ship: Ship, _ station: PilotStation?) -> Double? {
        station.flatMap { s in ship.report.flatMap { StationAhead.to(s, from: $0.coord) } }?.hours(for: ship)
    }

    var body: some View {
        let picked = store.pickedStation(for: ship.id), ahead = StationAhead.around(ship)
        if picked != nil || !ahead.isEmpty {
            Menu {
                Picker("Pilot Station, Nearest First", selection: Binding(get: { picked?.code }, set: { store.pickStation($0, for: ship.id) })) {
                    ForEach(ahead, id: \.station.code) { a in Text(a.station.code + " · " + a.station.place).tag(String?.some(a.station.code)) }
                    Text("None").tag(String?.none)
                }
                .pickerStyle(.inline)
            } label: {
                face(picked)
                    .foregroundStyle(ReadingInk(dark: scheme == .dark).value)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 6)
                    .frame(width: size.pillWidth, height: size.pillHeight)
                    .modifier(PillBody(shape: RoundedRectangle(cornerRadius: size.radius, style: .continuous), isButton: true))
            }
            .menuOrder(.fixed)
            .accessibilityLabel(picked.map { "Pilot Station \($0.code)" } ?? "Pilot Station")
        }
    }

    @ViewBuilder private func face(_ picked: PilotStation?) -> some View {
        if let picked, withTime {
            let t = Fmt(s: settings).toStation(hours: Self.hours(ship, picked))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(picked.code).font(.system(size: 13, weight: .bold))
                Text(t.0).font(.system(size: 22, weight: .heavy).monospacedDigit())
                if !t.1.isEmpty { Text(t.1).font(.system(size: 12, weight: .bold)) }
            }
        } else {
            HStack(spacing: 5) {
                Text(picked?.code ?? (withTime ? "Station" : "Pick")).font(.system(size: picked == nil ? 16 : 21, weight: picked == nil ? .bold : .heavy))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
            }
        }
    }
}

/// The ship's mark as on the map, with its white edge, or the dashed ring of an old signal.
struct PhoneShipBadge: View {
    let ship: Ship
    let size: CGFloat

    var body: some View {
        ShipBadge(ship: ship, size: size)
            .overlay(Circle().strokeBorder(.white.opacity(ship.isOld ? 0.45 : 1), lineWidth: 2))
            .overlay {
                if ship.isOld { Circle().strokeBorder(Color(hex: "#D9480F"), style: StrokeStyle(lineWidth: 2, dash: [4, 3])).frame(width: size + 5, height: size + 5) }
            }
    }
}

extension Ship {
    /// "Underway · KR PUS → CA VAN", as far as Settings › Selected Ship asks for it. At anchor the anchorage stands in for the route, as on the iPad.
    func phoneLine(_ settings: AppSettings) -> String? {
        let parts = [settings.showShipStatus ? statusText : nil, settings.showShipRoute ? Anchorage.of(self)?.name ?? routeText(" → ") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The helicopter button's icon, the one of TalonTrac's Aircraft tab (Sam). Its rotor goes behind the cabin.
struct HelicopterGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let k: CGFloat = 33 / 26
            ctx.translateBy(x: size.width / 2 + 2.5, y: size.height / 2 + 2.5)
            ctx.rotate(by: .degrees(-45))
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: -13, y: -12.4)
            let style = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
            func line(_ p: inout Path, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) { p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1)) }
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

            var cabin = Path()
            cabin.move(to: at(13, 1.8))
            cabin.addCurve(to: at(15.1, 7.4), control1: at(14.4, 1.8), control2: at(15.1, 4.2))
            cabin.addCurve(to: at(13.5, 15.2), control1: at(15.1, 10.6), control2: at(14.2, 13.2))
            cabin.addLine(to: at(13, 15.8)); cabin.addLine(to: at(12.5, 15.2))
            cabin.addCurve(to: at(10.9, 7.4), control1: at(11.8, 13.2), control2: at(10.9, 10.6))
            cabin.addCurve(to: at(13, 1.8), control1: at(10.9, 4.2), control2: at(11.6, 1.8))
            cabin.closeSubpath()
            ctx.stroke(cabin, with: .foreground, style: style)

            var tail = Path()
            line(&tail, (13, 15.8), (13, 23.4)); line(&tail, (10.2, 20.8), (15.8, 20.8)); line(&tail, (10.2, 19.4), (10.2, 22.2)); line(&tail, (15.8, 19.4), (15.8, 22.2))
            ctx.stroke(tail, with: .foreground, style: style)

            var rotor = Path()
            line(&rotor, (4.6, -0.3), (21.4, 16.5)); line(&rotor, (21.4, -0.3), (4.6, 16.5))
            ctx.clip(to: cabin, options: .inverse)
            ctx.clip(to: cabin.strokedPath(StrokeStyle(lineWidth: 2.4)), options: .inverse)
            ctx.stroke(rotor, with: .foreground, style: style)
        }
        .frame(width: 46, height: 46)
    }
}
