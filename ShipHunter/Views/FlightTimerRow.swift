import SwiftUI

/// The row at the bottom of gPad, under the flight log: local time | up arrow | down arrow | Timer | Cooldown, and nothing else
/// (Sam, 2026-12-26; Settings › gPad › Flight Timer and Log). The next one to tap is blue.
struct FlightTimerRow: View {
    let timer: FlightTimer
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    private enum Look { case plain, faint, button, next, cooling(Double), done }

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }

    var body: some View {
        let now = Date.now, next = timer.next(at: now)
        HStack(spacing: Device.phone ? 6 : 10) {
            localTime.frame(width: Device.phone ? 68 : nil)
            arrow("Up", "arrow.up", can: timer.canLift(at: now), next: next == .up) { timer.tapUp() }
            arrow("Down", "arrow.down", can: timer.canLand(at: now), next: next == .down) { timer.tapDown() }
            airTime(next == .air)
            cooldown
        }
        .padding(.horizontal, Device.phone ? 12 : 16).padding(.top, Device.phone ? 8 : 12).padding(.bottom, 8)
    }

    private var localTime: some View {
        TimelineView(.everyMinute) { t in
            let clock = Fmt(s: settings).local(t.date)
            tile(Text(Device.phone ? "LOCAL" : "LOCAL TIME"), number(clock.time, clock.half), .plain)
                .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Up and Down

    /// Faint while it can't be tapped: Up before there is a Down (Sam), Down before the first Up.
    private func arrow(_ name: String, _ symbol: String, can: Bool, next: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            face(!can ? .faint : next ? .next : .button, maxWidth: Device.phone ? 50 : 104) {
                Image(systemName: symbol).font(.system(size: Device.phone ? 24 : 30, weight: .bold))
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(can)
        .accessibilityLabel(name)
        .accessibilityHint("Logs the time now")
    }

    // MARK: - Timer and cooldown

    /// The Timer (Sam: "just rename the airtime timer to timer"): its time goes into the Air column of the log. Started by its own tap, never by Up. A tap or a Down pauses it, and it goes on from there (Sam).
    private func airTime(_ next: Bool) -> some View {
        Button { timer.tapAir() } label: {
            if let start = timer.log.timing(at: .now)?.airStart {
                TimelineView(.periodic(from: start, by: 1)) { t in airTile(t.date, "pause.fill", SH.red, next) }
            } else {
                airTile(.now, "play.fill", SH.green, next)
            }
        }
        .buttonStyle(.plain)
        .clearsTimer(timer, shape: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHint(timer.log.timing(at: .now) == nil ? "Starts it" : "Pauses it")
    }

    private func airTile(_ now: Date, _ symbol: String, _ color: Color, _ next: Bool) -> some View {
        let air = timer.airTime(at: now)
        let icon = Text(Image(systemName: symbol)).foregroundStyle(next ? .white : color)
        return tile(icon + Text(" TIMER"), number(air.time, air.seconds), next ? .next : .button)
    }

    /// Starting it means shutting down (Sam).
    private var cooldown: some View {
        Button { timer.tapCooldown() } label: {
            if let start = timer.cooldownStart {
                TimelineView(.periodic(from: start, by: 1)) { t in
                    let left = timer.cooldownLeft(at: t.date)
                    if left > 0 {
                        tile(Text("COOLDOWN"), number(String(format: "0:%02d", left)), .cooling(Double(left) / Double(FlightTimer.cooldownSeconds)))
                    } else {
                        tile(Text("COOLDOWN"), Text("Done").font(.system(size: Device.phone ? 21 : 27, weight: .heavy)), .done)
                    }
                }
            } else {
                tile(Text("COOLDOWN"), number("0:\(FlightTimer.cooldownSeconds)"), .button)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(timer.cooldownStart == nil ? "Starts the 30 seconds and logs the shutdown" : "Back to 30 seconds, and not shut down")
    }

    // MARK: - Drawing

    private func number(_ big: String, _ small: String = "") -> Text {
        Text(big).font(.system(size: Device.phone ? 24 : 33, weight: .heavy).monospacedDigit())
            + Text(small).font(.system(size: Device.phone ? 13 : 18, weight: .bold).monospacedDigit())
    }

    private func tile(_ label: Text, _ value: Text, _ look: Look) -> some View {
        face(look) {
            VStack(spacing: 0) {
                label
                    .font(.system(size: Device.phone ? 11 : 14, weight: .bold))
                    .foregroundStyle(onColor(look) ? .white : ink.label)
                value
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(height: Device.phone ? 28 : 36)
            }
        }
    }

    private func face<C: View>(_ look: Look, maxWidth: CGFloat = .infinity, @ViewBuilder _ content: () -> C) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let body = content()
            .foregroundStyle(onColor(look) ? .white : ink.value)
            .padding(.horizontal, 4)
            .frame(maxWidth: maxWidth).frame(height: Device.phone ? 52 : 60)
        return Group {
            switch look {
            case .plain: body
            case .faint: body.opacity(0.4)
            case .button: body.modifier(PillBody(shape: shape, isButton: true))
            case .next: body.modifier(PillBody(shape: shape, tint: SH.ais, isButton: true))
            case .done: body.modifier(PillBody(shape: shape, tint: SH.cell, isButton: true))
            case .cooling(let part):
                body
                    .background {
                        SH.orange.scaleEffect(x: part, anchor: .leading)
                            .animation(.linear(duration: 1), value: part)
                            .background(SH.magBadge.opacity(0.55))
                            .clipShape(shape)
                    }
                    .modifier(PillBody(shape: shape, isButton: true))
            }
        }
        .contentShape(shape)
    }

    /// White lettering on a coloured tile.
    private func onColor(_ look: Look) -> Bool {
        switch look {
        case .plain, .faint, .button: false
        case .next, .cooling, .done: true
        }
    }
}

extension View {
    /// Hold the Timer between flights to put it back to 0 (Sam). iOS's own menu, so a tap stays a tap and nothing is cleared by brushing it.
    func clearsTimer(_ timer: FlightTimer, shape: some Shape) -> some View {
        contentShape(.contextMenuPreview, shape)
            .contextMenu {
                if timer.canClear() {
                    Button(role: .destructive) { timer.clear() } label: { Label("Clear Timer", systemImage: "arrow.counterclockwise") }
                }
            }
    }
}
