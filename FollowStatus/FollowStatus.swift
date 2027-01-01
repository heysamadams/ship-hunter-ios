import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FollowStatusBundle: WidgetBundle {
    var body: some Widget { FollowStatus() }
}

/// The followed ship on the Lock Screen and in the Dynamic Island (Sam): the time remaining and the estimated arrival, and little else.
/// It can't load anything by itself. The time and the bar run on their own between the app's updates.
struct FollowStatus: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FollowAttributes.self) { context in
            LockScreenCard(state: context.state, old: context.isStale)
            .activityBackgroundTint(.clear)          // the Lock Screen's own glass shows
            .activitySystemActionForegroundColor(.white)
            .widgetURL(FollowLink.url)
        } dynamicIsland: { context in
            // Its background is always black, Apple's rule.
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ShipShape().fill(shipColor(context.state)).frame(width: 40, height: 14).padding(.leading, 6).padding(.top, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LastHeard(state: context.state, old: context.isStale).padding(.trailing, 6).padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // As on the Lock Screen. There's no room for the name beside the camera.
                    Arrival(state: context.state).padding(.horizontal, 6)
                }
            } compactLeading: {
                // About 60 pt on each side of the camera.
                HStack(spacing: 4) {
                    FillingShip(state: context.state).frame(width: 18, height: 6.5)
                    Remaining(state: context.state).font(.system(size: 13, weight: .bold)).foregroundStyle(shipColor(context.state))
                        .frame(maxWidth: 37, alignment: .leading)
                }
            } compactTrailing: {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if !context.state.arrived { Text("ETA").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(.white.opacity(0.65)) }
                    Text(context.state.arrived ? context.state.station : context.state.clock).font(.system(size: 14, weight: .bold)).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.8)
            } minimal: {
                FillingShip(state: context.state).frame(width: 22, height: 8)
            }
            .keylineTint(shipColor(context.state))
            .widgetURL(FollowLink.url)
        }
    }
}

/// Flightradar24's card the way Sam wants it, "really clean", and the same as the held Dynamic Island: the ship's symbol on top with AIS or CELL and
/// how long ago it was heard, then its name across from the station, and under that the arrival on the right, the distance remaining and the speed on the left.
private struct LockScreenCard: View {
    let state: FollowAttributes.ContentState
    let old: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 9) {
                ShipShape().fill(shipColor(state)).frame(width: 40, height: 14)
                Spacer(minLength: 0)
                LastHeard(state: state, old: old)
            }
            .lineLimit(1)
            .padding(.horizontal, 13).frame(height: 34)
            .background(.black.opacity(0.28), in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous))

            Arrival(state: state)
            .padding(.horizontal, 13).padding(.top, 7).padding(.bottom, 8)
            .background(.black.opacity(0.28), in: UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 22, bottomTrailingRadius: 22, topTrailingRadius: 6, style: .continuous))
        }
        .foregroundStyle(.white)
        .padding(4)
    }
}

/// AIS or CELL in the app's colors, and how long ago the ship was last heard, as on the app's pill (Sam). Orange once that's a while ago.
private struct LastHeard: View {
    let state: FollowAttributes.ContentState
    let old: Bool
    var body: some View {
        HStack(spacing: 4) {
            Text(state.source).font(.system(size: 11, weight: .heavy))
                .padding(.horizontal, 5).frame(height: 17)
                .background(hexColor(state.sourceColor), in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .fixedSize()
            // A width of its own: a text that counts by itself takes all the room it can get, and pushed the pill over to the ship (Sam's screenshot).
            ago.font(.custom("ShipHunterAgo", fixedSize: 14)).environment(\.locale, Locale(identifier: "en_CA")).foregroundStyle(old && !state.arrived ? .orange : .white)
                .multilineTextAlignment(.trailing).minimumScaleFactor(0.7)
                .frame(width: Self.width, alignment: .trailing)
        }
        .foregroundStyle(.white).lineLimit(1)
    }

    /// Room for "59 m". iOS 17 shows minutes and seconds.
    private static var width: CGFloat { if #available(iOS 18, *) { 36 } else { 64 } }

    /// Counts up by itself, also on a locked phone: "42 s", then "3 m". Only iOS's own formats do that, and they say "42 seconds" and "3 minutes".
    /// The dimmed always-on screen leaves the seconds out: "less than 1 minute", drawn "< 1 m".
    /// ShipHunterAgo.otf draws those words as one letter (Sam), so they have to be English. Without the font the full words show.
    private var ago: Text {
        guard let heard = state.heard else { return Text("–") }
        if #available(iOS 18, *) {
            return Text(.currentDate, format: .offset(to: heard, allowedFields: [.day, .hour, .minute, .second], maxFieldCount: 1, sign: .never))
        }
        return Text(heard, style: .relative)
    }
}

/// Where it's going, when it's there, and how long that takes on the right side; the distance remaining and the speed on the left.
/// The distance stands right above the bar and the speed under it (Sam).
private struct Arrival: View {
    let state: FollowAttributes.ContentState

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(state.ship).font(.system(size: 17, weight: .heavy)).minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                Text((state.arrived ? "" : "→ ") + state.station).font(.system(size: 22, weight: .heavy)).minimumScaleFactor(0.6).layoutPriority(1)
            }
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                if !state.distance.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Distance to Go").font(.system(size: 11.5, weight: .semibold)).opacity(0.75)
                        Text(state.distance)
                    }
                }
                Spacer(minLength: 0)
                Text((state.arrived ? "Arrived " : "Estimated ") + state.clock + (state.half.isEmpty ? "" : " " + state.half))
            }
            .monospacedDigit()
            ArrivalBar(state: state).tint(Color.white).padding(.vertical, 2)      // the bar brings some room of its own
            if !state.arrived {
                HStack(spacing: 10) {
                    if !state.speed.isEmpty { Text("Speed " + state.speed).fixedSize() }
                    (Text("Arriving in ") + remaining).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .monospacedDigit()
            }
        }
        .font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Counts down by itself.
    private var remaining: Text {
        guard let end = state.arrival, end > state.start else { return Text("–") }
        return Text(timerInterval: state.start...end, countsDown: true)
    }
}

/// The bar of a held Dynamic Island and of the Lock Screen: plain, not the ship's color (Sam). Runs by itself.
private struct ArrivalBar: View {
    let state: FollowAttributes.ContentState
    var body: some View { bar.progressViewStyle(.linear) }

    @ViewBuilder private var bar: some View {
        if let end = state.arrival, end > state.start, !state.arrived {
            ProgressView(timerInterval: state.start...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
        } else {
            ProgressView(value: state.arrived ? 1 : 0)
        }
    }
}

/// Counts down by itself, also while the app is asleep.
private struct Remaining: View {
    let state: FollowAttributes.ContentState
    var body: some View {
        if state.arrived {
            Text("0:00").monospacedDigit()
        } else if let end = state.arrival, end > state.start {
            Text(timerInterval: state.start...end, countsDown: true).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        } else {
            Text("–")
        }
    }
}

/// The small ship at the top fills up on the way, as the airplane does in Flightradar24.
private struct FillingShip: View {
    let state: FollowAttributes.ContentState
    private var part: Double {
        if state.arrived { return 1 }
        guard let end = state.arrival, end > state.start else { return 0 }
        return min(1, max(0, Date.now.timeIntervalSince(state.start) / end.timeIntervalSince(state.start)))
    }
    var body: some View {
        ShipShape().fill(shipColor(state).opacity(0.35))
            .overlay {
                GeometryReader { g in
                    ShipShape().fill(shipColor(state))
                        .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * part) }
                }
            }
            .accessibilityLabel(state.ship)
    }
}

/// A ship from above, bow to the right.
private struct ShipShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.06, 0))
        path.addLine(to: p(0.82, 0))
        path.addLine(to: p(1, 0.5))
        path.addLine(to: p(0.82, 1))
        path.addLine(to: p(0.06, 1))
        path.addQuadCurve(to: p(0.06, 0), control: p(-0.04, 0.5))
        path.closeSubpath()
        return path
    }
}

/// The ship type's color, a little lighter so the dark ones show on black.
private func shipColor(_ s: FollowAttributes.ContentState) -> Color { hexColor(s.color, lighter: 0.25) }

private func hexColor(_ hex: String, lighter: Double = 0) -> Color {
    let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x7C8590
    func part(_ shift: UInt32) -> Double { let c = Double((v >> shift) & 255) / 255; return c + (1 - c) * lighter }
    return Color(red: part(16), green: part(8), blue: part(0))
}
