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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ShipShape().fill(shipColor(context.state)).frame(width: 34, height: 12)
                    Text(context.state.ship).minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    Text("→ " + context.state.station).fontWeight(.bold).foregroundStyle(.secondary).fixedSize()
                }
                .font(.system(size: 18, weight: .heavy)).lineLimit(1)
                Times(state: context.state, old: context.isStale)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            .activityBackgroundTint(.clear)          // the Lock Screen's own glass shows
            .activitySystemActionForegroundColor(.primary)
            .widgetURL(FollowLink.url)
        } dynamicIsland: { context in
            // Its background is always black, Apple's rule.
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ShipShape().fill(shipColor(context.state)).frame(width: 40, height: 14).padding(.leading, 6).padding(.top, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.station).font(.system(size: 17, weight: .heavy)).padding(.trailing, 6).padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Times(state: context.state, old: context.isStale).padding(.horizontal, 6)
                }
            } compactLeading: {
                HStack(spacing: 5) {
                    FillingShip(state: context.state).frame(width: 22, height: 8)
                    Remaining(state: context.state).font(.system(size: 14, weight: .bold)).foregroundStyle(shipColor(context.state))
                        .frame(maxWidth: 46, alignment: .leading)
                }
            } compactTrailing: {
                Text(context.state.arrived ? context.state.station : context.state.clock).font(.system(size: 15, weight: .bold)).monospacedDigit()
            } minimal: {
                FillingShip(state: context.state).frame(width: 22, height: 8)
            }
            .keylineTint(shipColor(context.state))
            .widgetURL(FollowLink.url)
        }
    }
}

/// Time Remaining on the left, Estimated on the right as in Flightradar24 (Sam), and a plain bar under them.
private struct Times: View {
    let state: FollowAttributes.ContentState
    let old: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    label(state.arrived ? "Arrived" : "Time Remaining")
                    Remaining(state: state).font(.system(size: 32, weight: .heavy))
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 0) {
                    label(state.arrived ? "At " + state.station : "Estimated")
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(state.clock).font(.system(size: 32, weight: .heavy)).monospacedDigit()
                        if !state.half.isEmpty { Text(state.half).font(.system(size: 16, weight: .bold)) }
                    }
                }
                .fixedSize()
            }
            .lineLimit(1)
            if old && !state.arrived {
                // No news for a while: no bar that seems to know better.
                label("Ship Last Heard " + state.heard)
            } else {
                bar.progressViewStyle(.linear).tint(Color.primary)      // plain, not the ship's color (Sam)
            }
        }
    }

    private func label(_ t: String) -> some View { Text(t).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary) }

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
private func shipColor(_ s: FollowAttributes.ContentState) -> Color {
    let v = UInt32(s.color.dropFirst(), radix: 16) ?? 0x7C8590
    func part(_ shift: UInt32) -> Double { let c = Double((v >> shift) & 255) / 255; return c + (1 - c) * 0.25 }
    return Color(red: part(16), green: part(8), blue: part(0))
}
