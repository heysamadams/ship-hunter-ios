import SwiftUI

/// The row at the bottom of gPad, under the writing and the flight log: local time | up arrow | down arrow | Air Time | Cooldown, and nothing else
/// (Sam, 2026-12-26; Settings › Display › Flight Timer and Log). The next one to tap is blue. An Up that would change the saved one asks for a second tap,
/// like Clear. A Down never does (Sam).
struct FlightTimerRow: View {
    let timer: FlightTimer
    /// True while a hand that writes may be resting on the row: taps don't count then.
    let handResting: () -> Bool
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var armed: Mark?

    private enum Mark { case up, down }
    private enum Look { case plain, faint, button, next, warning, cooling(Double), done }

    private var ink: ReadingInk { ReadingInk(dark: scheme == .dark) }

    var body: some View {
        let now = Date.now, next = timer.next(at: now)
        HStack(spacing: 10) {
            localTime
            arrow(.up, asks: timer.upAsks(at: now), next == .up ? .next : .button)
            arrow(.down, asks: false, !timer.canLand(at: now) ? .faint : next == .down ? .next : .button)
                .allowsHitTesting(timer.canLand(at: now))
            airTime(next == .air)
            cooldown
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
        .task(id: armed) {
            guard armed != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { armed = nil }
        }
    }

    private var localTime: some View {
        TimelineView(.everyMinute) { t in
            let clock = Fmt(s: settings).local(t.date)
            tile(Text("LOCAL TIME"), number(clock.time, clock.half), .plain)
                .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Up and Down

    private func arrow(_ mark: Mark, asks: Bool, _ look: Look) -> some View {
        Button { tap(mark, asks: asks) } label: {
            face(armed == mark ? .warning : look, maxWidth: 104) {
                if armed == mark {
                    Text("Tap\nAgain").font(.system(size: 24, weight: .heavy)).multilineTextAlignment(.center)
                } else {
                    Image(systemName: mark == .up ? "arrow.up" : "arrow.down").font(.system(size: 42, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mark == .up ? "Up" : "Down")
        .accessibilityHint(asks ? "Tap twice to log the time now" : "Logs the time now")
    }

    private func tap(_ mark: Mark, asks: Bool) {
        guard !handResting() else { return }
        if asks && armed != mark { armed = mark; return }
        armed = nil
        if mark == .up { timer.tapUp() } else { timer.tapDown() }
    }

    // MARK: - Air time and cooldown

    /// Started by its own tap, never by Up. A tap or a Down pauses it, and it goes on from there (Sam).
    private func airTime(_ next: Bool) -> some View {
        Button { if !handResting() { timer.tapAir() } } label: {
            if let start = timer.log.timing(at: .now)?.airStart {
                TimelineView(.periodic(from: start, by: 1)) { t in airTile(t.date, "pause.fill", SH.red, next) }
            } else {
                airTile(.now, "play.fill", SH.green, next)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(timer.log.timing(at: .now) == nil ? "Starts it" : "Pauses it")
    }

    private func airTile(_ now: Date, _ symbol: String, _ color: Color, _ next: Bool) -> some View {
        let air = timer.airTime(at: now)
        let icon = Text(Image(systemName: symbol)).foregroundStyle(next ? .white : color)
        return tile(icon + Text(" AIR TIME"), number(air.time, air.seconds), next ? .next : .button)
    }

    /// Starting it means shutting down (Sam).
    private var cooldown: some View {
        Button { if !handResting() { timer.tapCooldown() } } label: {
            if let start = timer.cooldownStart {
                TimelineView(.periodic(from: start, by: 1)) { t in
                    let left = timer.cooldownLeft(at: t.date)
                    if left > 0 {
                        tile(Text("COOLDOWN"), number(String(format: "0:%02d", left)), .cooling(Double(left) / Double(FlightTimer.cooldownSeconds)))
                    } else {
                        tile(Text("COOLDOWN"), Text("Done").font(.system(size: 34, weight: .heavy)), .done)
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
        Text(big).font(.system(size: 43, weight: .heavy).monospacedDigit())
            + Text(small).font(.system(size: 24, weight: .bold).monospacedDigit())
    }

    private func tile(_ label: Text, _ value: Text, _ look: Look) -> some View {
        face(look) {
            VStack(spacing: 0) {
                label
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(onColor(look) ? .white : ink.label)
                value
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(height: 48)
            }
        }
    }

    private func face<C: View>(_ look: Look, maxWidth: CGFloat = .infinity, @ViewBuilder _ content: () -> C) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let body = content()
            .foregroundStyle(onColor(look) ? .white : ink.value)
            .padding(.horizontal, 4)
            .frame(maxWidth: maxWidth).frame(height: 82)
        return Group {
            switch look {
            case .plain: body
            case .faint: body.opacity(0.4)
            case .button: body.modifier(PillBody(shape: shape, isButton: true))
            case .next: body.modifier(PillBody(shape: shape, tint: SH.ais, isButton: true))
            case .warning: body.modifier(PillBody(shape: shape, tint: SH.red, isButton: true))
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
        case .next, .warning, .cooling, .done: true
        }
    }
}
