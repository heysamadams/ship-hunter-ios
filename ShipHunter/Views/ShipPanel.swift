import SwiftUI

/// Bottom ship panel: grab bar, then ship icon, name, AIS/CELL tag and age, then the ship's HDG, COG and SOG.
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
                .padding(.top, 6).padding(.bottom, 4)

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
                HStack(spacing: 10 * size.k) {
                    Text(ship.source == .ais ? "AIS" : "CELL")
                        .font(.system(size: 15 * size.k, weight: .heavy)).tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10 * size.k).padding(.vertical, 4 * size.k)
                        .background(ship.source == .ais ? Color(hex: "#0A7CFF") : Color(hex: "#2FA84F"), in: Capsule())
                    Text(f.ago(ship.age) + (ship.isOld ? " · Old" : ""))
                        .font(.system(size: 22 * size.k, weight: ship.isOld ? .bold : .semibold).monospacedDigit())
                        .foregroundStyle(ship.isOld ? Color(hex: "#D9480F") : ink.muted)
                }
                .fixedSize()
            }
            .frame(height: 42 * size.k)
            .padding(.bottom, 7 * size.k)

            // Same columns as the top menu: HDG under DCT, COG under DST, SOG under ETE.
            HStack(spacing: size.gap) {
                Color.clear.frame(width: size.name, height: 1)
                direction("HDG", r?.heading, r, size, size.label1)
                direction("COG", r?.cog, r, size, size.label2, centred: true)
                let sp = f.speed(r?.sog ?? 0, decimals: 1)
                LabeledReading(label: "SOG", size: size, labelWidth: size.label3, centred: true) {
                    ReadingPill(value: r == nil ? "–" : sp.0, cap: .unit(sp.1), size: size, short: true)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, size.margin)
        .padding(.bottom, 16)   // clear of the Home bar; 122 pt in all, like the top menu
        .background {
            PanelGlass(shape: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
    }

    private func direction(_ label: String, _ deg: Double?, _ r: Report?, _ size: ReadingSize, _ labelWidth: CGFloat, centred: Bool = false) -> some View {
        let f = Fmt(s: settings)
        let mag = deg.flatMap { d in r.map { Nav.toMag(d, at: $0.coord) } }
        return LabeledReading(label: label, size: size, labelWidth: labelWidth, centred: centred) {
            ReadingPill(value: f.deg(mag), cap: .mag, size: size)
            if showTrue {
                ReadingPill(value: f.deg(deg), cap: .tru, size: size).transition(.opacity)
            }
        }
    }
}
