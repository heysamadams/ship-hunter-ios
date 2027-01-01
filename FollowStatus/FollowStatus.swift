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
                    // As on the Lock Screen, but there's no room for the name beside the camera.
                    Arrival(state: context.state, named: true).padding(.horizontal, 6)
                }
            } compactLeading: {
                // About 60 pt on each side of the camera.
                HStack(spacing: 4) {
                    FillingShip(state: context.state).frame(width: 18, height: 6.5)
                    (context.state.arrived ? Text("0:00") : remaining(context.state, size: 13, timer: true)).font(.system(size: 13, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white).environment(\.locale, english).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: 33, alignment: .leading)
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
            .widgetURL(FollowLink.url)
        }
    }
}

/// Flightradar24's card the way Sam wants it, "really clean": the ship on top with how long ago it was heard, then the station and the arrival
/// on the right, the distance remaining and the speed on the left.
private struct LockScreenCard: View {
    let state: FollowAttributes.ContentState
    let old: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 9) {
                ShipShape().fill(shipColor(state)).frame(width: 30, height: 10)
                Text(state.ship).font(.system(size: 17, weight: .heavy)).minimumScaleFactor(0.6).layoutPriority(1)
                LastHeard(state: state, old: old).frame(minWidth: 80)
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

/// A small clock and how long ago the ship was last heard, "9m ago" as on MarineTraffic (Sam). Orange once that's a while ago.
private struct LastHeard: View {
    let state: FollowAttributes.ContentState
    let old: Bool
    private let font = Font.custom("ShipHunterAgo", fixedSize: 14)

    var body: some View {
        // One text, so that the clock stays beside the time: a text that counts by itself takes all the room it can get.
        // The clock is a letter of our font (◴), as a symbol inside a text came out black on the Lock Screen (Sam's screenshot).
        (Text("◴ ").font(font) + ago.font(font) + Text(state.heard == nil ? "" : " ago").font(font))
            .foregroundStyle(old && !state.arrived ? .orange : .white)
            .environment(\.locale, english)
            .lineLimit(1).minimumScaleFactor(0.7).multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Counts up by itself, also on a locked phone: "9m", whole minutes only (Sam). Only iOS's own formats do that, and they say "9 minutes".
    /// In the first minute it's "0 minutes" or "less than 1 minute", both drawn "<1m".
    /// ShipHunterAgo.otf draws those words as one letter (Sam), so they have to be English. Without the font the full words show.
    private var ago: Text {
        guard let heard = state.heard else { return Text("–") }
        if #available(iOS 18, *) {
            return Text(.currentDate, format: .offset(to: heard, allowedFields: [.day, .hour, .minute], maxFieldCount: 1, sign: .never))
        }
        return Text(heard, style: .relative)
    }
}

/// Where it's going, when it's there, and how long that takes on the right side; the distance remaining above the bar and the speed under it
/// on the left (Sam). With `named`, the ship's name stands across from the station.
private struct Arrival: View {
    let state: FollowAttributes.ContentState
    var named = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if named {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(state.ship).font(.system(size: 17, weight: .heavy)).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    station.layoutPriority(1)
                }
            }
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                if !state.distance.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Distance to Go").font(.system(size: 11.5, weight: .semibold)).opacity(0.75)
                        Text(state.distance)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    if !named { station }
                    Text((state.arrived ? "Arrived " : "Estimated ") + state.clock + (state.half.isEmpty ? "" : " " + state.half))
                }
            }
            .monospacedDigit()
            ArrivalBar(state: state).tint(Color.white).padding(.vertical, 2)      // the bar brings some room of its own
            if !state.arrived {
                HStack(spacing: 10) {
                    if !state.speed.isEmpty { Text(state.speed).fixedSize() }
                    (Text("Arriving in ") + remaining(state, size: 16)).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .monospacedDigit()
            }
        }
        .font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1)
        .environment(\.locale, english)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var station: some View {
        Text((state.arrived ? "" : "→ ") + state.station).font(.system(size: 22, weight: .heavy)).minimumScaleFactor(0.6)
    }
}

/// The words that ShipHunterAgo.otf and its bold one shorten are English.
private let english = Locale(identifier: "en_CA")

/// The time until it's there counts down by itself, also while the app is asleep, and stops at the arrival. Hours and minutes only (Sam): "1h 12m".
/// iOS writes "1 hour, 12 minutes"; ShipHunterAgo-Bold.otf draws that short, and the one for `timer` like a timer without
/// the seconds, "1:12" and "0:49", beside the camera (Sam). iOS 17 can only count with the seconds.
private func remaining(_ state: FollowAttributes.ContentState, size: CGFloat, timer: Bool = false) -> Text {
    guard let end = state.arrival, end > state.start else { return Text("–") }
    if #available(iOS 18, *) {
        return Text(.currentDate, format: .timer(countingDownIn: state.start..<end, maxPrecision: .seconds(60))).font(.custom(timer ? "ShipHunterAgo-Tight" : "ShipHunterAgo-Bold", fixedSize: size))
    }
    return Text(timerInterval: state.start...end, countsDown: true)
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

/// The small ship at the top fills up on the way, as the airplane does in Flightradar24. White on grey: a tanker's red looked like an empty battery (Sam).
private struct FillingShip: View {
    let state: FollowAttributes.ContentState
    private var part: Double {
        if state.arrived { return 1 }
        guard let end = state.arrival, end > state.start else { return 0 }
        return min(1, max(0, Date.now.timeIntervalSince(state.start) / end.timeIntervalSince(state.start)))
    }
    var body: some View {
        ShipShape().fill(.white.opacity(0.35))
            .overlay {
                GeometryReader { g in
                    ShipShape().fill(.white)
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
