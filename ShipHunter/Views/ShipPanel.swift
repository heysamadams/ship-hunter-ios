import SwiftUI

/// Bottom ship panel, the prototype's "style B":
/// header = badge | name, status · destination, source chip + age | Follow | X
/// left  = T line and M line (HDG, COG)
/// right = 2x2 boxes: Ship Speed | Distance, Intercept Heading (°M) | Time to Target
struct ShipPanel: View {
    let ship: Ship
    @Environment(AppStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let f = Fmt(s: settings)
        let r = ship.report
        let me = store.me
        let dist = me.flatMap { m in r.map { Nav.distanceNM(m.coord, $0.coord) } }
        let ic = (me != nil && r != nil) ? Nav.intercept(me: me!.coord, gs: me!.groundSpeed, ship: r!) : nil
        let at = r?.coord ?? me?.coord
        let _ = store.tick  // redraw every second for the age

        let following = store.followShipID == ship.id
        let ink = scheme == .dark ? Color(hex: "#F2F3F5") : Color(hex: "#0B2545")
        let muted = scheme == .dark ? Color(hex: "#A9AFB7") : Color(hex: "#5E6875")

        VStack(spacing: 0) {
            // Apple Maps-style grab bar (prototype .a2 .phandle::before)
            Capsule().fill(scheme == .dark ? Color(red: 235/255, green: 235/255, blue: 245/255).opacity(0.3) : Color(red: 60/255, green: 60/255, blue: 67/255).opacity(0.3))
                .frame(width: 40, height: 5)
                .padding(.top, 10).padding(.bottom, 9)

            // Header: badge | name + status · destination | chip + age | Follow | X
            HStack(alignment: .center, spacing: 10) {
                ShipBadge(ship: ship, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ship.displayName)
                        .font(.system(size: 22, weight: .heavy)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    let sub = Text(ship.statusText ?? "").foregroundStyle(ink)
                        + Text(ship.statusText != nil && ship.destination != nil ? " · " : "")
                        + Text(ship.destination.map { "To \($0)" } ?? "")
                    if ship.statusText != nil || ship.destination != nil {
                        sub.font(.system(size: 15, weight: .semibold)).foregroundStyle(muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    Text(ship.source == .ais ? "AIS" : "CELL")
                        .font(.system(size: 9.5, weight: .heavy)).tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(ship.source == .ais ? Color(hex: "#0A7CFF") : Color(hex: "#2FA84F"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(f.ago(ship.age) + (ship.isOld ? " · old" : ""))
                        .font(.system(size: 13, weight: ship.isOld ? .bold : .semibold))
                        .foregroundStyle(ship.isOld ? Color(hex: "#D9480F") : muted)
                }
                .fixedSize()
                Button { store.toggleFollowShip() } label: {
                    Text(following ? "Following" : "Follow")
                        .font(.system(size: 13.5, weight: .heavy))
                        .foregroundStyle(following ? (scheme == .dark ? Color.black : .white) : ink)
                        .padding(.horizontal, 13).padding(.vertical, 6)
                        .background(following ? ink : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(ink, lineWidth: 1.5))
                        .contentShape(Rectangle().inset(by: -8))
                }
                .buttonStyle(.plain)
                Button { store.select(nil) } label: {
                    Canvas { ctx, size in
                        let k = size.width / 14
                        var p = Path()
                        p.move(to: CGPoint(x: 3 * k, y: 3 * k)); p.addLine(to: CGPoint(x: 11 * k, y: 11 * k))
                        p.move(to: CGPoint(x: 11 * k, y: 3 * k)); p.addLine(to: CGPoint(x: 3 * k, y: 11 * k))
                        ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.4 * k, lineCap: .round))
                    }
                    .frame(width: 13, height: 13)
                    .foregroundStyle(ink)
                    .frame(width: 32, height: 32)
                    .background(scheme == .dark ? Color.white.opacity(0.1) : Color(red: 18/255, green: 28/255, blue: 40/255).opacity(0.07), in: Circle())
                    .contentShape(Rectangle().inset(by: -8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            // Body: T/M lines left (1 fr), 2x2 boxes right (1.15 fr), 16 pt apart
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    tmLine(badge: "T", hdg: f.deg(r?.heading), cog: f.deg(r?.cog), mag: false)
                    tmLine(badge: "M",
                           hdg: (r?.heading).flatMap { h in at.map { f.deg(Nav.toMag(h, at: $0)) } } ?? "–",
                           cog: (r?.cog).flatMap { c in at.map { f.deg(Nav.toMag(c, at: $0)) } } ?? "–", mag: true)
                }
                .containerRelativeFrame(.horizontal) { w, _ in (w - 44 - 16) / 2.15 }
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        let sp = f.speed(r?.sog ?? 0)
                        box("SHIP SPEED", r == nil ? "–" : sp.0, sp.1)
                        let d = f.dist(dist ?? 0)
                        box("DISTANCE", dist == nil ? "–" : d.0, d.1)
                    }
                    HStack(spacing: 8) {
                        let icm = ic.flatMap { c in me.map { f.deg(Nav.toMag(c.course, at: $0.coord)) } } ?? "–"
                        box("INTERCEPT HEADING", icm, ic == nil ? "" : "M")
                        let t = f.time(hours: ic?.hours)
                        box("TIME TO TARGET", t.0, t.1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 12)
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
            if #available(iOS 26.0, *) {
                // Apple's Liquid Glass, tinted toward the prototype's card (white by day, dark slate at night)
                Color.clear
                    .glassEffect(.regular.tint(scheme == .dark ? Color(red: 30/255, green: 33/255, blue: 38/255).opacity(0.55) : Color.white.opacity(0.35)), in: shape)
                    .ignoresSafeArea(edges: .bottom)
            } else if scheme == .dark {
                // prototype night card: rgba(30,33,38,.74) over an 18 px blur, 1 px white .08 top edge
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color(red: 30/255, green: 33/255, blue: 38/255).opacity(0.74)))
                    .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 15, y: 10)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                LiquidGlassFill(shape: shape)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .safeAreaPadding(.bottom)
    }

    private var tile: Color { scheme == .dark ? Color.white.opacity(0.08) : SH.tileDay }
    private var magTile: Color { scheme == .dark ? SH.orange.opacity(0.18) : SH.magTileDay }

    // Prototype .pb .lines .line: badge 22 pt, radius 6, 800 13 white on navy #0B2545 (T) or #C2410C (M);
    // labels 600 14 muted; values 800 30 (M values in #C2410C); gap 8, 10 after each value.
    private func tmLine(badge: String, hdg: String, cog: String, mag: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(badge).font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(mag ? SH.magBadge : SH.trueBadge, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            pair("HDG", hdg, mag).padding(.trailing, 10)
            pair("COG", cog, mag)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scheme == .dark ? Color.white.opacity(0.07) : (mag ? SH.magTileDay : SH.tileDay),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func pair(_ label: String, _ value: String, _ mag: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 30, weight: .heavy).monospacedDigit()).foregroundStyle(mag ? (scheme == .dark ? SH.magTextNight : SH.magBadge) : .primary)
        }
    }

    // Prototype .pb .hero>div: #F6F5F2 tile, radius 12, label 600 12 caps (#6E737A), value 800 32, unit 14 muted.
    private func box(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 12, weight: .semibold)).tracking(0.7)
                .foregroundStyle(Color(hex: "#6E737A")).lineLimit(1).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 32, weight: .heavy).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 12).padding(.top, 5).padding(.bottom, 6)
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(scheme == .dark ? Color.white.opacity(0.07) : SH.tileDay, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
