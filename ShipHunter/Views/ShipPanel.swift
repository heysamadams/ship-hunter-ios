import SwiftUI

/// Bottom ship panel: grab bar, then ship icon, name and the X, then the age with its source (AIS/CELL) and the ship's HDG, COG and SOG.
/// Magnetic only, unless `showTrue` is on (a swipe up on the panel, or always with Settings › Display › Show True Headings): then a T pill sits under each M pill.
/// The ship's status, over a smaller line with where it comes from and goes to or the anchorage it's in, can stand between its name and the X (Settings › Selected Ship).
/// Distance, time and the bearing to the ship are in the top menu (`TopStrip`).
struct ShipPanel: View {
    let ship: Ship
    let showTrue: Bool
    let width: CGFloat
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let f = Fmt(s: settings)
        let r = ship.report
        let size = ReadingSize(width: width)
        let ink = ReadingInk(dark: scheme == .dark)
        let _ = store.tick  // redraw every second for the age

        VStack(spacing: 0) {
            Capsule().fill(settings.showTrueHeadings ? .clear : ink.grab)   // true always shows: nothing to swipe
                .frame(width: 40, height: 5)
                .padding(.top, 4).padding(.bottom, 5)   // the pull-down row's grab bar, mirrored

            HStack(spacing: 11 * size.k) {
                ShipBadge(ship: ship, size: size.shipIcon)
                    .overlay(Circle().strokeBorder(.white.opacity(ship.isOld ? 0.45 : 1), lineWidth: 2.5 * size.k))
                    .overlay {
                        if ship.isOld {   // the same dashed ring as on the map and in the ship list
                            Circle().strokeBorder(Color(hex: "#D9480F"), style: StrokeStyle(lineWidth: 2.5 * size.k, dash: [5 * size.k, 4 * size.k]))
                                .frame(width: 48 * size.k, height: 48 * size.k)
                        }
                    }
                Text(ship.displayName)
                    .font(.system(size: 29 * size.k, weight: .heavy)).foregroundStyle(ink.value)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                voyage(size, ink)
                closeButton(size, ink)
            }
            .frame(height: size.shipIcon)
            .padding(.bottom, 14)

            // Four pills of the same width, evenly spaced from edge to edge. They don't follow the top menu's columns (Sam, 2026-12-25).
            HStack(spacing: 0) {
                let age = f.age(ship.age)
                // Where the position comes from, AIS (our receiver) or CELL (the internet), and how old it is; orange once it counts as old.
                ReadingPill(value: age.0, cap: .source(ship.source), size: size, suffix: age.1, tint: ship.isOld ? Color(hex: "#D9480F") : nil)
                Spacer(minLength: size.gap)
                direction("HDG", r?.heading, r, size)
                Spacer(minLength: size.gap)
                direction("COG", r?.cog, r, size)
                Spacer(minLength: size.gap)
                let sp = f.speed(r?.sog ?? 0, decimals: 1)
                LabeledReading(label: "SOG", size: size) {
                    ReadingPill(value: r == nil ? "–" : sp.0, cap: .unit(sp.1), size: size)
                }
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.bottom, 16)   // like the side margins; 132 pt in all, 186 with true
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
    }

    /// Status over a smaller from – to line, against the X. At anchor, the anchorage takes the place of from – to, if it's clear which one it is (Sam).
    /// They take the room they need first; a long name shrinks to fit the rest.
    @ViewBuilder private func voyage(_ size: ReadingSize, _ ink: ReadingInk) -> some View {
        let status = settings.showShipStatus ? ship.statusText : nil
        let voyage = settings.showShipRoute ? Anchorage.of(ship)?.name ?? ship.routeText : nil
        if status != nil || voyage != nil {
            VStack(alignment: .trailing, spacing: 1) {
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
