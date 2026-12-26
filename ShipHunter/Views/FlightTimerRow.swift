import SwiftUI

/// The flight timer at the bottom of gPad, under the writing: Up | Down | Air Time | Cooldown (Settings › Display › Flight Timer).
/// The next button to tap is blue. A saved time asks for a second tap before it changes, like Clear.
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
        HStack(spacing: 10) {
            markTile(.up)
            markTile(.down)
            airTime
            cooldown
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
        .task(id: armed) {
            guard armed != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { armed = nil }
        }
    }

    // MARK: - Up and Down

    private func markTile(_ mark: Mark) -> some View {
        let saved = mark == .up ? timer.up : timer.down
        let name = mark == .up ? "Up" : "Down"
        return Button { tap(mark, saved != nil) } label: {
            if let saved {
                let clock = Fmt(s: settings).clock(saved).split(separator: " ", maxSplits: 1).map(String.init)   // "2:05 PM": small PM
                if armed == mark {
                    tile(name, Text("Tap Again").font(.system(size: 27, weight: .heavy)), .warning)
                } else {
                    tile(name, number(clock[0], clock.count > 1 ? " " + clock[1] : ""), .plain)
                }
            } else if mark == .up || timer.flying {
                face(.next) {
                    HStack(spacing: 8) {
                        Image(systemName: mark == .up ? "arrow.up" : "arrow.down").font(.system(size: 25, weight: .heavy))
                        Text(name).font(.system(size: 30, weight: .heavy))
                    }
                }
            } else {
                tile(name, number("–"), .faint)
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(mark == .up || timer.up != nil)   // no down time before an up time
        .accessibilityLabel(saved == nil ? "\(name) Time" : "\(name) \(Fmt(s: settings).clock(saved!))")
        .accessibilityHint(saved == nil ? "Saves the time now" : "Tap twice to change it to the time now")
    }

    private func tap(_ mark: Mark, _ saved: Bool) {
        guard !handResting() else { return }
        if saved && armed != mark { armed = mark; return }
        armed = nil
        if mark == .up { timer.tapUp() } else { timer.tapDown() }
    }

    // MARK: - Air time and cooldown

    @ViewBuilder private var airTime: some View {
        if let up = timer.up, timer.flying {
            TimelineView(.periodic(from: up, by: 1)) { t in airTimeTile(t.date, .plain) }
        } else {
            airTimeTile(.now, timer.up == nil ? .faint : .plain)
        }
    }

    private func airTimeTile(_ now: Date, _ look: Look) -> some View {
        let air = timer.airTime(at: now)
        return tile("Air Time", number(air.time, air.seconds), look)
            .accessibilityElement(children: .combine)
    }

    private var cooldown: some View {
        Button { if !handResting() { timer.tapCooldown() } } label: {
            if let start = timer.cooldownStart {
                TimelineView(.periodic(from: start, by: 1)) { t in
                    let left = timer.cooldownLeft(at: t.date)
                    if left > 0 {
                        tile("Cooldown", number(String(format: "0:%02d", left)), .cooling(Double(left) / Double(FlightTimer.cooldownSeconds)))
                    } else {
                        tile("Cooldown", Text("Done").font(.system(size: 34, weight: .heavy)), .done)
                    }
                }
            } else {
                tile("Cooldown", number("0:\(FlightTimer.cooldownSeconds)"), timer.down == nil ? .button : .next)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(timer.cooldownStart == nil ? "Starts the 30 seconds" : "Back to 30 seconds")
    }

    // MARK: - Drawing

    private func number(_ big: String, _ small: String = "") -> Text {
        Text(big).font(.system(size: 43, weight: .heavy).monospacedDigit())
            + Text(small).font(.system(size: 24, weight: .bold).monospacedDigit())
    }

    private func tile(_ label: String, _ value: Text, _ look: Look) -> some View {
        face(look) {
            VStack(spacing: 0) {
                Text(label.uppercased())
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(onColor(look) ? .white : ink.label)
                value
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(height: 48)
            }
        }
    }

    private func face<C: View>(_ look: Look, @ViewBuilder _ content: () -> C) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let body = content()
            .foregroundStyle(onColor(look) ? .white : ink.value)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: 82)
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
