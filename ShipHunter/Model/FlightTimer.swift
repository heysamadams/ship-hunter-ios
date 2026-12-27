import Foundation
import Observation

/// The buttons at the bottom of gPad: an up and a down arrow, Air Time, which Sam starts and stops, and a 30 second cooldown (Sam, 2026-12-26).
/// Everything they tap goes into the flight log. It keeps the moments that were tapped and never counts itself, so it stays right
/// while gPad is closed, the iPad sleeps or the app is restarted. Import and Restore Default Settings leave it alone.
@MainActor @Observable
final class FlightTimer {
    static let cooldownSeconds = 30

    let log: FlightLog
    private(set) var cooldownStart: Date?
    @ObservationIgnored private let demo: Bool

    /// Demo Flight has a log of its own that is gone when it's switched off, so made-up flights never end up in the real one.
    init(settings: AppSettings, log: FlightLog? = nil) {
        demo = settings.demoMode
        self.log = log ?? FlightLog(settings: settings, file: demo ? nil : FlightLog.savedFile)
        if !demo { cooldownStart = UserDefaults.standard.object(forKey: "flightCooldown") as? Date }
    }

    // MARK: - What the row shows

    /// The button that comes next is blue. On the ground with the engine running there is none: the next leg or the cooldown can follow.
    enum Next { case up, air, down, none }
    func next(at now: Date) -> Next {
        guard let leg = log.current(at: now).last else { return .up }
        if leg.down != nil { return log.timing(at: now) != nil ? .air : leg.shutdown != nil ? .up : .none }
        return leg.airStart == nil && leg.air == nil ? .air : .down
    }

    /// In the air an Up is saved already, so changing it takes a second tap. On the ground one tap is enough.
    func upAsks(at now: Date) -> Bool { log.open(at: now) != nil && log.current(at: now).first?.up != nil }
    /// So does a Down right after a Down, with nothing in between.
    func downAsks(at now: Date) -> Bool { log.open(at: now) == nil }
    /// Not before the first Up, and not after a shutdown: then an Up comes first.
    func canLand(at now: Date) -> Bool { log.current(at: now).last.map { $0.down == nil || $0.shutdown == nil } ?? false }

    /// "0:41" and ":20" while it runs, then only "0:42": the time it was started and stopped, one taken from the other, as in the log.
    func airTime(at now: Date) -> (time: String, seconds: String) {
        if let l = log.timing(at: now), let start = l.airStart {
            let s = max(0, Int(now.timeIntervalSince(start) + 0.05))
            return (FlightLog.hm((l.air ?? 0) + s / 60), String(format: ":%02d", s % 60))
        }
        return (FlightLog.hm(log.current(at: now).last?.air ?? 0), "")
    }

    // MARK: - Taps

    func tapUp(at now: Date = .now) { newLeg(at: now) { log.up(at: now) } }
    func tapDown(at now: Date = .now) {
        guard canLand(at: now) else { return }
        log.down(at: now)
        if let c = cooldownStart, now.timeIntervalSince(c) > FlightLog.sameLanding { cooldownStart = nil; save() }   // tapped by mistake in the air
    }
    func tapAir(at now: Date = .now) { newLeg(at: now) { log.air(at: now) } }

    /// The cooldown is back at 30 seconds when the next leg begins.
    private func newLeg(at now: Date, _ tap: () -> Void) {
        let before = log.open(at: now)?.id
        tap()
        if let id = log.open(at: now)?.id, id != before { cooldownStart = nil; save() }
    }

    /// Starts the cooldown, which means shutting down. While it runs, or once it's done, a tap puts it back to 30 seconds and takes the shutdown back.
    func tapCooldown(at now: Date = .now) {
        if cooldownStart == nil { cooldownStart = now; log.shutDown(at: now) } else { cooldownStart = nil; log.undoShutdown() }
        save()
    }

    /// Whole seconds left of the cooldown, 0 when it's done.
    func cooldownLeft(at now: Date) -> Int {
        guard let start = cooldownStart else { return Self.cooldownSeconds }
        // The 0.05: the screen redraws right on the second, which can come out a hair early.
        let left = Double(Self.cooldownSeconds) - now.timeIntervalSince(start) - 0.05
        return min(Self.cooldownSeconds, max(0, Int(left.rounded(.up))))
    }

    private func save() { if !demo { UserDefaults.standard.set(cooldownStart, forKey: "flightCooldown") } }
}
