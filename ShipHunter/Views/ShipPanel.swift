import SwiftUI

/// Bottom ship panel: grab bar, then ship icon, name and the X, then the age with its source (AIS/CELL) and the ship's HDG, COG and SOG.
/// Magnetic only, unless `showTrue` is on (a swipe up on the panel, or always with Settings › Selected Ship › Always Show True Headings): then a T pill sits under each M pill.
/// With them, under SOG, comes the Station button: pick a pilot station, and how long until the ship is there takes its place (Sam).
/// The ship's status, over a smaller line with where it comes from and goes to or the anchorage it's in, can stand between its name and the X (Settings › Selected Ship).
/// Distance, time and the bearing to the ship are in the top menu (`TopStrip`).
/// With the iPad on its side everything is on one line, so the panel takes less of the map's height (Sam, 2026-12-28).
struct ShipPanel: View {
    let ship: Ship
    let showTrue: Bool
    let width: CGFloat
    var sideways = false
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let f = Fmt(s: settings)
        let size = ReadingSize(width: width)
        let ink = ReadingInk(dark: scheme == .dark)
        let _ = store.tick  // redraw every second for the age

        VStack(spacing: 0) {
            Capsule().fill(settings.showTrueHeadings ? .clear : ink.grab)   // true always shows: nothing to swipe
                .frame(width: 40, height: 5)
                .padding(.top, 4).padding(.bottom, 5)   // the pull-down row's grab bar, mirrored

            if sideways {
                HStack(alignment: .top, spacing: 20) {
                    HStack(spacing: 11) {
                        badge(size)
                        VStack(alignment: .leading, spacing: 2) {
                            name(size, ink)
                            voyage(size, ink, .leading)
                        }
                    }
                    .frame(minHeight: size.pillHeight)
                    age(f, size)
                    direction("HDG", ship.report?.heading, ship.report, size)
                    direction("COG", ship.report?.cog, ship.report, size)
                    speed(f, size, ink)
                    closeButton(size, ink)
                        .frame(height: size.pillHeight)
                }
            } else {
                HStack(spacing: 11 * size.k) {
                    badge(size)
                    name(size, ink)
                    voyage(size, ink, .trailing)
                    closeButton(size, ink)
                }
                .frame(height: size.shipIcon)
                .padding(.bottom, 14 - 4 * size.k)

                // Four pills of the same width, evenly spaced from edge to edge. They don't follow the top menu's columns (Sam, 2026-12-25).
                HStack(alignment: .top, spacing: 0) {
                    age(f, size)
                    Spacer(minLength: size.gap)
                    direction("HDG", ship.report?.heading, ship.report, size)
                    Spacer(minLength: size.gap)
                    direction("COG", ship.report?.cog, ship.report, size)
                    Spacer(minLength: size.gap)
                    speed(f, size, ink)
                }
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.bottom, bottom(size))   // 132 pt in all, 186 with true, as with the smaller pills before (Sam)
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
        .onTapGesture { store.showStations = false }
        .overlay(alignment: .bottomTrailing) {
            if store.showStations && stationShows {   // right above the button
                StationList(ahead: stations, picked: picked?.code) { code in
                    store.pickStation(code, for: ship.id)
                    store.showStations = false
                }
                .fixedSize()
                .padding(.trailing, size.margin + (sideways ? 44 + 20 : 0))   // on its side the X stands beside the button
                .padding(.bottom, bottom(size) + size.pillHeight + size.gap)
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .bottomTrailing)))
            }
        }
        .animation(.snappy(duration: 0.2), value: store.showStations)
        .animation(.snappy(duration: 0.28), value: picked?.code)
        .onChange(of: showTrue) { _, _ in store.showStations = false }
        .onDisappear { store.showStations = false }
    }

    private func badge(_ size: ReadingSize) -> some View {
        ShipBadge(ship: ship, size: size.shipIcon)
            .overlay(Circle().strokeBorder(.white.opacity(ship.isOld ? 0.45 : 1), lineWidth: 2.5 * size.k))
            .overlay {
                if ship.isOld {   // the same dashed ring as on the map and in the ship list
                    Circle().strokeBorder(Color(hex: "#D9480F"), style: StrokeStyle(lineWidth: 2.5 * size.k, dash: [5 * size.k, 4 * size.k]))
                        .frame(width: 48 * size.k, height: 48 * size.k)
                }
            }
    }

    private func name(_ size: ReadingSize, _ ink: ReadingInk) -> some View {
        Text(ship.displayName)
            .font(.system(size: 29 * size.k, weight: .heavy)).foregroundStyle(ink.value)
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Where the position comes from, AIS (our receiver) or CELL (the internet), and how old it is; orange once it counts as old.
    private func age(_ f: Fmt, _ size: ReadingSize) -> some View {
        let age = f.age(ship.age)
        return ReadingPill(value: age.0, cap: .source(ship.source), size: size, suffix: age.1, tint: ship.isOld ? Color(hex: "#D9480F") : nil)
    }

    private func speed(_ f: Fmt, _ size: ReadingSize, _ ink: ReadingInk) -> some View {
        let sp = f.speed(ship.report?.sog ?? 0, tenths: true)
        return VStack(alignment: .trailing, spacing: size.gap) {
            LabeledReading(label: "SOG", size: size) {
                ReadingPill(value: ship.report == nil ? "–" : sp.0, cap: .unit(sp.1), size: size)
            }
            if stationShows { station(f, size, ink).transition(.opacity) }
        }
    }

    /// Two rows of pills take a little of the space under them, so the panel keeps its height.
    private func bottom(_ size: ReadingSize) -> CGFloat { showTrue ? 16 - 2 * size.k : 16 }

    private var stations: [StationAhead] { StationAhead.around(ship) }
    private var picked: PilotStation? { store.pickedStation(for: ship.id) }
    /// Only beside the T pills, where it takes no extra room (Sam). No button where there are no stations.
    private var stationShows: Bool { showTrue && (picked != nil || !stations.isEmpty) }

    /// The Station button, or once a station is picked, its code with the same arrows, and how long until the ship is there. A tap on that opens the list again.
    @ViewBuilder private func station(_ f: Fmt, _ size: ReadingSize, _ ink: ReadingInk) -> some View {
        if let picked {
            let time = f.toStation(hours: ship.report.flatMap { StationAhead.to(picked, from: $0.coord) }?.hours(for: ship))
            Button { store.showStations.toggle() } label: {
                LabeledReading(label: picked.code, size: size, opensList: true) {
                    ReadingPill(value: time.0, cap: .unit(time.1), size: size)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the Pilot Station")
        } else {
            GlassIconButton(name: "Station", size: size, extraWidth: 83, action: { store.showStations.toggle() }) {
                HStack(spacing: 6 * size.k) {
                    Text("Station").font(.system(size: 20 * size.k, weight: .bold))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 14 * size.k, weight: .bold))
                }
                .foregroundStyle(ink.value)
            }
        }
    }

    /// Status over a smaller from – to line, against the X, or under the name with the iPad on its side. At anchor, the anchorage takes the place of from – to, if it's clear which one it is (Sam).
    /// They take the room they need first; a long name shrinks to fit the rest.
    @ViewBuilder private func voyage(_ size: ReadingSize, _ ink: ReadingInk, _ side: HorizontalAlignment) -> some View {
        let status = settings.showShipStatus ? ship.statusText : nil
        let voyage = settings.showShipRoute ? Anchorage.of(ship)?.name ?? ship.routeText : nil
        if status != nil || voyage != nil {
            VStack(alignment: side, spacing: 1) {
                if let status { Text(status).font(.system(size: 17 * size.k, weight: .bold)) }
                if let voyage { Text(voyage).font(.system(size: 14 * size.k, weight: .semibold)) }
            }
            .foregroundStyle(ink.label)
            .lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    /// Closes the panel and deselects the ship. Only this, or picking another ship, does (Sam). Round, like Apple's standard close button (Sam).
    private func closeButton(_ size: ReadingSize, _ ink: ReadingInk) -> some View {
        GlassIconButton(name: "Close", size: size, round: true, action: { store.select(nil) }) {
            Image(systemName: "xmark")
                .font(.system(size: 18 * size.k, weight: .medium))
                .foregroundStyle(ink.value)
        }
    }

    private func direction(_ label: String, _ deg: Double?, _ r: Report?, _ size: ReadingSize) -> some View {
        let f = Fmt(s: settings)
        let mag = deg.flatMap { d in r.map { Nav.toMag(d, at: $0.coord) } }
        return LabeledReading(label: label, size: size) {
            ReadingPill(value: f.deg(mag), cap: .mag, size: size)
            if showTrue {
                ReadingPill(value: f.deg(deg), cap: .tru, size: size).transition(.opacity)
            }
        }
    }
}
