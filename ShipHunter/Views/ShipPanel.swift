import SwiftUI

/// Bottom ship panel: grab bar, then ship icon, name, age and the X, then the AIS/CELL pill and the ship's HDG, COG and SOG.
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
                ShipBadge(ship: ship, size: 40 * size.k)
                    .overlay(Circle().strokeBorder(.white.opacity(ship.isOld ? 0.45 : 1), lineWidth: 2.5 * size.k))
                    .overlay {
                        if ship.isOld {   // the same dashed ring as on the map and in the ship list
                            Circle().strokeBorder(Color(hex: "#D9480F"), style: StrokeStyle(lineWidth: 2.5 * size.k, dash: [5 * size.k, 4 * size.k]))
                                .frame(width: 47 * size.k, height: 47 * size.k)
                        }
                    }
                Text(ship.displayName)
                    .font(.system(size: 34 * size.k, weight: .heavy)).foregroundStyle(ink.value)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(f.ago(ship.age) + (ship.isOld ? " · Old" : ""))
                    .font(.system(size: 22 * size.k, weight: ship.isOld ? .bold : .semibold).monospacedDigit())
                    .foregroundStyle(ship.isOld ? Color(hex: "#D9480F") : ink.muted)
                    .fixedSize()
                closeButton(size, ink)
            }
            .frame(height: 42 * size.k)
            .padding(.bottom, 14)   // the same space above the pills as in the pull-down row

            // Same columns as the top menu: HDG under DCT, COG under DST, SOG under ETE.
            HStack(spacing: size.columnGap) {
                SourcePill(source: ship.source, size: size)
                    .frame(width: size.name, alignment: .leading)
                direction("HDG", r?.heading, r, size, size.label1)
                direction("COG", r?.cog, r, size, size.label2)
                let sp = f.speed(r?.sog ?? 0, decimals: 1)
                LabeledReading(label: "SOG", size: size, labelWidth: size.label3) {
                    ReadingPill(value: r == nil ? "–" : sp.0, cap: .unit(sp.1), size: size, short: true)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.bottom, 16)   // clear of the Home bar; 128 pt in all, like the top menu
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
    }

    /// Closes the panel and deselects the ship, like a tap on the open map.
    private func closeButton(_ size: ReadingSize, _ ink: ReadingInk) -> some View {
        Button { store.select(nil) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16 * size.k, weight: .bold))
                .foregroundStyle(ink.value)
                .frame(width: 36 * size.k, height: 36 * size.k)
                .background(scheme == .dark ? Color.white.opacity(0.14) : Color(hex: "#0B2545").opacity(0.09), in: Circle())
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    private func direction(_ label: String, _ deg: Double?, _ r: Report?, _ size: ReadingSize, _ labelWidth: CGFloat) -> some View {
        let f = Fmt(s: settings)
        let mag = deg.flatMap { d in r.map { Nav.toMag(d, at: $0.coord) } }
        return LabeledReading(label: label, size: size, labelWidth: labelWidth) {
            ReadingPill(value: f.deg(mag), cap: .mag, size: size)
            if showTrue {
                ReadingPill(value: f.deg(deg), cap: .tru, size: size).transition(.opacity)
            }
        }
    }
}

/// Where the ship's position comes from: AIS (our receiver, blue) or CELL (the internet, green). Same height and rim as the readings.
private struct SourcePill: View {
    let source: Source
    let size: ReadingSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        let colors = source == .ais ? ["#3D98FF", "#0A7CFF", "#0867D6"] : ["#49BC68", "#2FA84F", "#268B41"]
        Text(source == .ais ? "AIS" : "CELL")
            .font(.system(size: 21 * size.k, weight: .heavy)).tracking(0.4)
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(width: 84 * size.k, height: size.pillHeight)
            .background(LinearGradient(stops: [.init(color: Color(hex: colors[0]), location: 0), .init(color: Color(hex: colors[1]), location: 0.55),
                                               .init(color: Color(hex: colors[2]), location: 1)], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay { PillRim(shape: shape) }
    }
}
