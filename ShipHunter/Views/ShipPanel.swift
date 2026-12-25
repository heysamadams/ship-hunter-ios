import SwiftUI

/// Bottom ship panel: grab bar, then ship icon, name and the X, then the age with its source (AIS/CELL) and the ship's HDG, COG and SOG.
/// Magnetic only, unless `showTrue` is on (swipe up on the panel): then a T pill sits under each M pill.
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
            Capsule().fill(ink.grab)
                .frame(width: 40, height: 5)
                .padding(.top, 4).padding(.bottom, 5)   // the pull-down row's grab bar, mirrored

            HStack(spacing: 11 * size.k) {
                ShipBadge(ship: ship, size: size.pillHeight)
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
                closeButton(size, ink)
            }
            .frame(height: size.pillHeight)
            .padding(.bottom, 14)   // the same space above the pills as in the pull-down row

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
        .padding(.bottom, 16)   // like the side margins; 128 pt in all
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
    }

    /// Closes the panel and deselects the ship, like a tap on the open map. Same shape and size as the locate button in the top bar.
    private func closeButton(_ size: ReadingSize, _ ink: ReadingInk) -> some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        return Button { store.select(nil) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 18 * size.k, weight: .bold))
                .foregroundStyle(ink.value)
                .frame(width: size.pillHeight, height: size.pillHeight)
                .background { PillGlass(shape: shape) }
                .overlay { PillRim(shape: shape) }
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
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
