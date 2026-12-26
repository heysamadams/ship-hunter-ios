import Foundation
import Observation

/// gPad's flight timer: the up and down time, the air time between them, and a 30 second cooldown (Sam, 2026-12-25).
/// It keeps the moments that were tapped and never counts itself, so it stays right while gPad is closed,
/// the iPad sleeps or the app is restarted. Not a setting: Import and Restore Default Settings leave it alone.
@MainActor @Observable
final class FlightTimer {
    static let cooldownSeconds = 30

    private(set) var up: Date?
    private(set) var down: Date?
    private(set) var cooldownStart: Date?
    @ObservationIgnored private let d = UserDefaults.standard

    init() {
        up = d.object(forKey: "flightUp") as? Date
        down = d.object(forKey: "flightDown") as? Date
        cooldownStart = d.object(forKey: "flightCooldown") as? Date
    }

    var flying: Bool { up != nil && down == nil }

    /// Lift-off. A saved up time is replaced and a new flight begins.
    func tapUp(at now: Date = .now) {
        up = now
        down = nil
        cooldownStart = nil
        save()
    }

    /// Landing. A saved down time is replaced, for a tap that came too early.
    func tapDown(at now: Date = .now) {
        guard up != nil else { return }
        down = now
        save()
    }

    /// Starts the cooldown. While it runs, or once it's done, a tap puts it back to 30 seconds.
    func tapCooldown(at now: Date = .now) {
        cooldownStart = cooldownStart == nil ? now : nil
        save()
    }

    /// Whole seconds left of the cooldown, 0 when it's done.
    func cooldownLeft(at now: Date) -> Int {
        guard let start = cooldownStart else { return Self.cooldownSeconds }
        // The 0.05: the screen redraws right on the second, which can come out a hair early.
        let left = Double(Self.cooldownSeconds) - now.timeIntervalSince(start) - 0.05
        return min(Self.cooldownSeconds, max(0, Int(left.rounded(.up))))
    }

    /// "0:41" and ":20" while flying. After landing only "0:42": the two times as they show, one taken from the other,
    /// so 14:05 to 14:47 is always 0:42, whatever the seconds were.
    func airTime(at now: Date) -> (time: String, seconds: String) {
        guard let up else { return ("0:00", "") }
        if let down {
            let min = max(0, Int((down.timeIntervalSince1970 / 60).rounded(.down) - (up.timeIntervalSince1970 / 60).rounded(.down)))
            return (Self.hm(min), "")
        }
        let s = max(0, Int(now.timeIntervalSince(up) + 0.05))
        return (Self.hm(s / 60), String(format: ":%02d", s % 60))
    }

    private static func hm(_ min: Int) -> String { String(format: "%d:%02d", min / 60, min % 60) }

    private func save() {
        d.set(up, forKey: "flightUp")
        d.set(down, forKey: "flightDown")
        d.set(cooldownStart, forKey: "flightCooldown")
    }
}
