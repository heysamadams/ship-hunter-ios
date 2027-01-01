import Foundation
import Observation

/// One line of the flight log: a landing, or the leg being flown while it has no down time yet.
struct Leg: Codable, Identifiable, Equatable {
    var id = UUID()
    /// When the line was made, by whichever button came first.
    var made: Date
    /// Only on the first leg of a start: staying running from one landing to the next has no up (Sam).
    var up: Date?
    var down: Date?
    /// Minutes in the air, from the Timer button. nil: not timed.
    var air: Int?
    /// Set while the Timer runs.
    var airStart: Date?
    /// What the Timer showed beyond the log's whole minutes when it was paused here. It goes on from there.
    var airSeconds: Int?
    /// The cooldown was started after this landing: the end of the start (Sam).
    var shutdown: Date?
    var hoists = 0
    /// nil until it's corrected: a Down is one landing.
    var landingsSet: Int?
    /// None without a Down.
    var landings: Int { down == nil ? 0 : landingsSet ?? 1 }
    var tail: String?
    // Where it landed
    var lat: Double?
    var lon: Double?
    var place: String?
    var onShip = false
    var nearby: [String] = []
    /// Where the Up was tapped (Sam). nil without GPS, and in logs from before build 40.
    var upSpot: Spot?
    /// When this line was last changed, on whichever device. nil in logs from before they were shared: any change is newer.
    var changed: Date?

    /// A place in the log, by name or only by its coordinates.
    struct Spot: Codable, Equatable {
        var lat: Double?
        var lon: Double?
        var place: String?
        var onShip = false
        var nearby: [String] = []
    }

    /// Where it landed, or where it lifted off.
    subscript(mark: FlightLog.Mark) -> Spot {
        get { mark == .up ? upSpot ?? Spot() : Spot(lat: lat, lon: lon, place: place, onShip: onShip, nearby: nearby) }
        set {
            if mark == .up { upSpot = newValue } else {
                lat = newValue.lat; lon = newValue.lon; place = newValue.place; onShip = newValue.onShip; nearby = newValue.nearby
            }
        }
    }

    /// The last thing that happened on this leg.
    var last: Date { [made, up, down, airStart, shutdown].compactMap { $0 }.max()! }
}

/// The flight log in gPad, the way Sam keeps it (2026-12-26): one Up per start and a Down for every landing. Staying running, only the next Down is
/// logged. The cooldown means the last Down was the shutdown, and so does a new Up. Flight time is from the Up to the last Down of a start,
/// air time only what the Timer counted: it rolls on through the day, a Down pauses it, and each leg gets the minutes since the one before.
/// Kept on the device, not in a settings file, and shared with Sam's other devices by `LogCloud`.
@MainActor @Observable
final class FlightLog {
    /// The legs of one engine start, from the Up to the shutdown.
    struct Start: Identifiable {
        var legs: [Leg]
        var id: UUID { legs[0].id }
        var up: Date? { legs[0].up }
        var first: Date { legs[0].up ?? min(legs[0].made, legs[0].down ?? legs[0].made) }
    }
    /// Flight is in tenths of an hour, those of each start added up. Air is in minutes, those of each leg, and is turned into tenths once (Sam).
    struct Totals: Equatable { var starts = 0, landings = 0, hoists = 0, air = 0, flight = 0 }

    private(set) var legs: [Leg] = []
    private(set) var named: [LandingPlace.Named] = []
    /// When the Timer was put back to 0 by hand. It counts only the legs made after that; the lines keep their minutes.
    private(set) var cleared: Date?
    @ObservationIgnored let settings: AppSettings
    /// Where the helicopter is now; nil without GPS.
    @ObservationIgnored var here: () -> LandingPlace? = { nil }
    @ObservationIgnored private let file: URL?      // nil: never saved, for tests

    /// A leg still without a Down after this long was forgotten, and so was a Timer that never stopped.
    static let forgotten = 12.0 * 3600
    /// Nobody stays running on the ground this long: what comes after is another start, even if its Up was forgotten.
    static let apart = 6.0 * 3600
    /// The Down and the Cooldown of one landing come within this of each other.
    static let sameLanding = 120.0
    /// A finger that bounces isn't another landing.
    static let bounce = 1.0

    static let savedFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("flight-log.json")
    /// The log as it's written, here and in iCloud.
    struct Saved: Codable { var legs: [Leg] = []; var named: [LandingPlace.Named] = []; var cleared: Date?; var gone: [Gone]? }
    /// A line that was deleted, so another device that still has it doesn't bring it back.
    struct Gone: Codable, Equatable { var id: UUID, made: Date, at: Date }
    private(set) var gone: [Gone] = []
    /// The lines as they were last saved, to see which ones changed since.
    @ObservationIgnored private var before: [UUID: Leg] = [:]
    /// After every change made here, and after one that came in from another device.
    @ObservationIgnored var onSave: () -> Void = {}

    init(settings: AppSettings, file: URL?) {
        self.settings = settings
        self.file = file
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            legs = s.legs; named = s.named; cleared = s.cleared; gone = s.gone ?? []
            remember()
        } else {
            // Never write over a log that can't be read.
            let aside = file.deletingPathExtension().lastPathComponent + "-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"
            try? FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(aside))
        }
    }

    private func save() {
        stamp(at: .now)
        write()
        onSave()
    }

    private func remember() { before = Dictionary(legs.map { ($0.id, $0) }, uniquingKeysWith: { $1 }) }

    /// Notes when each line changed, and which ones are gone.
    private func stamp(at now: Date) {
        func after(_ old: Leg) -> Date { max(now, (old.changed ?? .distantPast) + 0.001) }     // also when the clock was set back
        for i in legs.indices {
            guard let old = before[legs[i].id] else { legs[i].changed = now; continue }
            legs[i].changed = old.changed
            if legs[i] != old { legs[i].changed = after(old) }
        }
        let here = Set(legs.map(\.id))
        for old in before.values where !here.contains(old.id) { gone.append(Gone(id: old.id, made: old.made, at: after(old))) }
        remember()
    }

    // MARK: - Together with another device

    /// Takes in what another device wrote. Both may have changed while offline: every line of either stays, of a line changed on both the
    /// newest version counts, and a deleted one only comes back if it was changed after that.
    func merge(_ other: Saved) {
        var lost: [UUID: Gone] = [:]
        for g in gone + (other.gone ?? []) where (lost[g.id]?.at ?? .distantPast) < g.at { lost[g.id] = g }
        var all: [UUID: Leg] = [:]
        for l in legs + other.legs { all[l.id] = all[l.id].map { Self.newer($0, l) } ?? l }
        for g in lost.values { if let l = all[g.id], (l.changed ?? .distantPast) <= g.at { all[g.id] = nil } }

        // In their own order while it's the same lines, so nothing moves without a reason.
        var merged = legs.compactMap { all[$0.id] }
        if merged.count != all.count { merged = all.values.sorted { ($0.made, $0.id.uuidString) < ($1.made, $1.id.uuidString) } }
        var places = named
        for n in other.named {
            let near = places.firstIndex { Nav.distanceNM(.init(latitude: $0.lat, longitude: $0.lon), .init(latitude: n.lat, longitude: n.lon)) * 1852 <= LandingPlace.Named.reach }
            if let near { if (n.at ?? .distantPast) > (places[near].at ?? .distantPast) { places[near] = n } } else { places.append(n) }
        }
        let zero = [cleared, other.cleared].compactMap { $0 }.max(), deleted = lost.values.sorted { ($0.at, $0.id.uuidString) < ($1.at, $1.id.uuidString) }
        guard merged != legs || places != named || zero != cleared || deleted.count != gone.count || Set(deleted.map(\.at)) != Set(gone.map(\.at)) else { return }
        legs = merged; named = places; cleared = zero; gone = deleted
        remember()
        write()
        onSave()
    }

    /// The same one on every device, also in the odd case of two different versions with the same time.
    private static func newer(_ a: Leg, _ b: Leg) -> Leg {
        if a == b { return a }
        let x = a.changed ?? .distantPast, y = b.changed ?? .distantPast
        if x != y { return x > y ? a : b }
        return a.last != b.last ? (a.last > b.last ? a : b) : ("\(a)" > "\(b)" ? a : b)
    }

    /// The log in parts, so a change sends only its own month: "2026-12" and so on, and "places" for the typed names and the Timer's reset.
    func parts() -> [String: Saved] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM"
        var out: [String: Saved] = [:]
        for l in legs { out[f.string(from: l.made), default: Saved()].legs.append(l) }
        for g in gone { let m = f.string(from: g.made); out[m, default: Saved()].gone = (out[m]?.gone ?? []) + [g] }
        if !named.isEmpty || cleared != nil { out["places"] = Saved(named: named, cleared: cleared) }
        return out
    }

    private func write() {
        guard let file, let data = try? JSONEncoder().encode(Saved(legs: legs, named: named, cleared: cleared, gone: gone)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: - The buttons

    /// The leg being flown: it has no Down yet.
    func open(at now: Date) -> Leg? { legs.last.flatMap { $0.down == nil && now.timeIntervalSince($0.last) < Self.forgotten ? $0 : nil } }

    /// The leg the Timer is counting for.
    func timing(at now: Date) -> Leg? { legs.last { $0.airStart != nil && now.timeIntervalSince($0.airStart!) < Self.forgotten } }

    /// Lift-off with a new start, or the Up of a leg that began with the Timer. FlightTimer lets no second one through before a Down.
    func up(at now: Date) {
        if open(at: now) == nil { legs.append(Leg(made: now)) }
        legs[legs.count - 1].up = now
        legs[legs.count - 1].tail = settings.tailNumber.rawValue
        legs[legs.count - 1].upSpot = spot()
        save()
    }

    /// A landing, every time it's tapped (Sam). It pauses the Timer, so this leg has its minutes.
    func down(at now: Date) {
        if open(at: now) == nil, let d = legs.last?.down, abs(now.timeIntervalSince(d)) < Self.bounce { return }
        pauseAir(at: now)
        if open(at: now) == nil { legs.append(Leg(made: now)) }
        let i = legs.count - 1
        legs[i].down = now
        legs[i].tail = settings.tailNumber.rawValue      // the hunter may have said which helicopter this is only after lift-off
        if let s = legs[i].shutdown, now.timeIntervalSince(s) > Self.sameLanding { legs[i].shutdown = nil }   // tapped by mistake in the air
        legs[i][.down] = spot() ?? Leg.Spot()
        save()
    }

    private func spot() -> Leg.Spot? {
        here().map { .init(lat: $0.coord.latitude, lon: $0.coord.longitude, place: $0.name, onShip: $0.onShip, nearby: $0.nearby) }
    }

    /// The cooldown was started: this landing ends the start. Its Down can still follow, if the cooldown came first.
    func shutDown(at now: Date) {
        if let l = current(at: now).last { change(l.id) { $0.shutdown = now } }
    }

    func undoShutdown() {
        if let l = legs.last, l.shutdown != nil { change(l.id) { $0.shutdown = nil } }
    }

    /// Starts or pauses the Timer. Starting it after a landing opens the next leg, which is how a leg without an Up begins.
    func air(at now: Date) {
        if let t = timing(at: now), let start = t.airStart {
            if now.timeIntervalSince(start) < 5, t.up == nil, t.down == nil, t.air == nil, t.hoists == 0 {
                legs.removeAll { $0.id == t.id }      // started by mistake: nothing to log
            } else {
                pauseAir(at: now)
            }
        } else {
            for i in legs.indices where legs[i].airStart != nil { legs[i].airStart = nil }   // one that was never stopped
            if open(at: now) == nil { legs.append(Leg(made: now, tail: settings.tailNumber.rawValue)) }
            legs[legs.count - 1].airStart = now
        }
        save()
    }

    private func pauseAir(at now: Date) {
        guard let t = timing(at: now), let i = legs.firstIndex(where: { $0.id == t.id }) else { return }
        let c = counted(t, at: now)
        legs[i].air = (t.air ?? 0) + c.minutes
        legs[i].airSeconds = c.seconds
        legs[i].airStart = nil
    }

    /// Between flights only: in the air the leg's minutes still have to go into the log.
    func canClear(at now: Date) -> Bool { open(at: now) == nil && timing(at: now) == nil && airTotal(at: now) > 0 }

    func clearAir(at now: Date) {
        guard canClear(at: now) else { return }
        cleared = now
        save()
    }

    // MARK: - Correcting a line

    func leg(_ id: UUID?) -> Leg? { legs.first { $0.id == id } }

    private func change(_ id: UUID, _ edit: (inout Leg) -> Void) {
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return }
        edit(&legs[i])
        save()
    }

    func setHoists(_ id: UUID, _ n: Int) { change(id) { $0.hoists = min(99, max(0, n)) } }
    func setLandings(_ id: UUID, _ n: Int) { change(id) { $0.landingsSet = min(99, max(0, n)) } }
    func setAir(_ id: UUID, _ minutes: Int) { change(id) { $0.air = min(24 * 60, max(0, minutes)) } }

    enum Mark { case up, down }

    /// The time moved by whole minutes, or nil where it can't go: no landing before the lift-off or before the landing it follows, and nothing later than now.
    func moved(_ id: UUID, _ mark: Mark, by minutes: Int, now: Date) -> Date? {
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return nil }
        let l = legs[i], step = Double(minutes) * 60
        let before = i > 0 ? legs[i - 1].down : nil
        func ok(_ t: Date, from: Date?, to: Date) -> Date? { Self.minute(t) >= (from.map(Self.minute) ?? Int.min) && Self.minute(t) <= Self.minute(to) ? t : nil }
        switch mark {
        case .up:
            guard let up = l.up else { return isFirst(id) ? likelyUp(i) : nil }      // a forgotten Up: − or + puts it in
            return ok(up + step, from: before, to: min(now, l.down ?? now))
        case .down:
            guard let down = l.down else {
                // A Down that was forgotten: + sets it after the air time, or right after the Up.
                guard minutes > 0, open(at: now)?.id != id else { return nil }
                return ok((l.up ?? l.made) + Double(max(1, l.air ?? 1)) * 60, from: nil, to: now)
            }
            return ok(down + step, from: l.up ?? before, to: now)
        }
    }

    func move(_ id: UUID, _ mark: Mark, by minutes: Int, now: Date = .now) {
        guard let t = moved(id, mark, by: minutes, now: now) else { return }
        change(id) { if mark == .up { $0.up = t } else { $0.down = t } }
    }

    /// The first leg of a start.
    func isFirst(_ id: UUID) -> Bool { starts.contains { $0.id == id } }

    /// Whether this leg could belong to the start before it.
    func canJoin(_ id: UUID) -> Bool {
        guard let i = legs.firstIndex(where: { $0.id == id }), i > 0 else { return false }
        return !Self.farApart(legs[i - 1], legs[i])
    }

    /// Makes this leg the first of a new start, with an Up, or joins it to the start before: then the engine was still running.
    func setNewStart(_ id: UUID, _ on: Bool) {
        guard let i = legs.firstIndex(where: { $0.id == id }), isFirst(id) != on, on || canJoin(id) else { return }
        if !on { legs[i - 1].shutdown = nil }
        let up = likelyUp(i)
        change(id) { $0.up = on ? up : nil }
    }

    /// The best guess at an Up that wasn't tapped: when the Timer was started, else its minutes before the Down.
    private func likelyUp(_ i: Int) -> Date {
        let l = legs[i], up = l.airStart ?? l.down.map { min(l.made, $0 - Double(l.air ?? 0) * 60) } ?? l.made
        return max(up, i > 0 ? legs[i - 1].down ?? .distantPast : .distantPast)
    }

    /// nil: only the coordinates. A name that was typed is used again for the next Up or Down at this spot, unless it was on a ship: those move.
    func setPlace(_ id: UUID, _ name: String?, at mark: Mark = .down, typed: Bool = false) {
        let name = name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        if typed, let name, let l = leg(id)?[mark], !l.onShip, let lat = l.lat, let lon = l.lon {
            named.removeAll { Nav.distanceNM(.init(latitude: $0.lat, longitude: $0.lon), .init(latitude: lat, longitude: lon)) * 1852 <= LandingPlace.Named.reach }
            named.append(.init(name: name, lat: lat, lon: lon, at: .now))
        }
        change(id) { l in
            // The name it had stays one to pick from.
            if let old = l[mark].place, old != name, !l[mark].nearby.contains(old) { l[mark].nearby.insert(old, at: 0) }
            l[mark].place = name
        }
    }

    /// When the first leg of a start goes, the next one takes over its Up and where that was; when the last one goes, the one before is where it shut down.
    func delete(_ id: UUID) {
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return }
        let l = legs[i]
        if let up = l.up, i + 1 < legs.count, !isFirst(legs[i + 1].id) { legs[i + 1].up = up; legs[i + 1].upSpot = l.upSpot }
        if let s = l.shutdown, i > 0, !isFirst(id) { legs[i - 1].shutdown = s }
        legs.remove(at: i)
        save()
    }

    // MARK: - Starts, days and totals

    private static func farApart(_ a: Leg, _ b: Leg) -> Bool { min(b.made, b.down ?? b.made).timeIntervalSince(a.last) > apart }

    var starts: [Start] {
        var out: [Start] = []
        for l in legs {
            if l.up == nil, let last = out.last?.legs.last, last.shutdown == nil, !Self.farApart(last, l) { out[out.count - 1].legs.append(l) }
            else { out.append(Start(legs: [l])) }
        }
        return out
    }

    /// The day where the iPad is, like the times: always local (Sam).
    static func day(_ t: Date) -> Date { Calendar.current.startOfDay(for: t) }

    /// Midnight doesn't end the day while flying, or for three hours after the last landing.
    func today(at now: Date) -> Date {
        guard let s = starts.last, let l = s.legs.last, open(at: now) != nil || now.timeIntervalSince(l.last) < 3 * 3600 else { return Self.day(now) }
        return Self.day(s.first)
    }

    func starts(on day: Date) -> [Start] { starts.filter { Self.day($0.first) == day } }

    /// The nearest day with something in it, before or after this one. Today counts even when it's empty.
    func dayBefore(_ day: Date) -> Date? { starts.map { Self.day($0.first) }.filter { $0 < day }.max() }
    func dayAfter(_ day: Date, now: Date) -> Date? {
        (starts.map { Self.day($0.first) } + [today(at: now)]).filter { $0 > day }.min()
    }

    /// The legs of the start the timer row shows; empty before the first one of the day.
    func current(at now: Date) -> [Leg] {
        guard let s = starts.last, Self.day(s.first) == today(at: now) else { return [] }
        return s.legs
    }

    /// Whole minutes since 1970, so 14:05 to 14:47 is always 0:42, whatever the seconds were.
    private static func minute(_ t: Date) -> Int { Int((t.timeIntervalSince1970 / 60).rounded(.down)) }
    static func minutes(_ a: Date, _ b: Date) -> Int { max(0, minute(b) - minute(a)) }
    /// Flight time in tenths of an hour, by the table in Sam's logbook: 3 to 8 minutes are 0.1, 9 to 14 are 0.2, 57 to 62 are 1.0 and so on.
    static func tenths(_ min: Int) -> Int { (min + 3) / 6 }
    static func hours(_ tenths: Int) -> String { "\(tenths / 10).\(tenths % 10)" }
    static func hm(_ min: Int) -> String { String(format: "%d:%02d", min / 60, min % 60) }

    /// The seconds the Timer was paused with, beyond the whole minutes in the log. A new day begins with none.
    private func seconds(at now: Date) -> Int { rolling(at: now).last { $0.airSeconds != nil }?.airSeconds ?? 0 }

    /// The legs the Timer adds up: the day's, or those since it was cleared.
    private func rolling(at now: Date) -> [Leg] {
        let legs = starts(on: today(at: now)).flatMap(\.legs)
        return cleared.map { c in legs.filter { $0.made > c } } ?? legs
    }

    /// What the Timer adds to this leg by now: whole minutes for the log, and the seconds left over, which count for the next leg.
    /// Those seconds can bring a start a minute or two over its flight time: that waits for the next leg too, as air is never more than flight.
    /// The 0.05: the screen redraws right on the second, which can come out a hair early.
    private func counted(_ l: Leg, at now: Date) -> (minutes: Int, seconds: Int) {
        guard let start = l.airStart else { return (0, seconds(at: now)) }
        let s = seconds(at: now) + max(0, Int(now.timeIntervalSince(start) + 0.05))
        var m = s / 60
        if let of = starts.last(where: { $0.legs.contains { $0.id == l.id } }), let up = of.up {
            let over = of.legs.reduce(m) { $0 + ($1.air ?? 0) } - Self.minutes(up, now)
            if over == 1 || over == 2 { m = max(0, m - over) }
        }
        return (m, s - m * 60)
    }

    /// What the Timer button shows, in seconds: the day's air time since it was cleared, in the log and still running.
    func airTotal(at now: Date) -> Int {
        let logged = rolling(at: now).reduce(0) { $0 + ($1.air ?? 0) } * 60
        guard let t = timing(at: now) else { return logged + seconds(at: now) }
        let c = counted(t, at: now)
        return logged + c.minutes * 60 + c.seconds
    }

    /// Minutes in the air on this leg, with what the Timer has counted so far.
    func airMinutes(_ l: Leg, at now: Date) -> Int? {
        timing(at: now)?.id == l.id ? (l.air ?? 0) + counted(l, at: now).minutes : l.air
    }

    func airMinutes(_ s: Start, at now: Date) -> Int? {
        let m = s.legs.compactMap { airMinutes($0, at: now) }
        return m.isEmpty ? nil : m.reduce(0, +)
    }

    /// From the Up to the last Down, or to now in the air. nil without an Up.
    func flightMinutes(_ s: Start, at now: Date) -> Int? {
        guard let up = s.up else { return nil }
        if let o = open(at: now), o.id == s.legs.last?.id { return Self.minutes(up, now) }
        return s.legs.compactMap(\.down).max().map { Self.minutes(up, $0) }
    }

    func totals(on day: Date, at now: Date) -> Totals {
        var t = Totals()
        for s in starts(on: day) {
            if s.up != nil { t.starts += 1 }
            t.landings += s.legs.reduce(0) { $0 + $1.landings }
            t.hoists += s.legs.reduce(0) { $0 + $1.hoists }
            t.air += airMinutes(s, at: now) ?? 0
            t.flight += flightMinutes(s, at: now).map(Self.tenths) ?? 0
        }
        return t
    }

    // MARK: - Share

    /// The day as a table for Numbers or Excel, with the log's own columns: a line for each landing, and the totals under them.
    func csv(for day: Date, at now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        func text(_ t: Date?, _ format: String) -> String { f.dateFormat = format; return t.map(f.string) ?? "" }
        func cell(_ s: String) -> String { s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func degrees(_ d: Double?) -> String { d.map { String(format: "%.5f", $0) } ?? "" }
        var lines = [["Date", "Tail Number", "Up", "Down", "Flt", "Air", "Landings", "Hoists", "Starts", "Location", "Latitude", "Longitude",
                      "Up Location", "Up Latitude", "Up Longitude"]]
        for s in starts(on: day) {
            for l in s.legs {
                let lift = l.up == nil ? Leg.Spot() : l[.up]
                let spots: [String] = [l.place ?? "", degrees(l.lat), degrees(l.lon), lift.place ?? "", degrees(lift.lat), degrees(lift.lon)]
                lines.append([text(l.up ?? l.down ?? l.made, "yyyy-MM-dd"), l.tail ?? "", text(l.up, "HH:mm"), text(l.down, "HH:mm"),
                              l.id == s.legs.last?.id ? flightMinutes(s, at: now).map(Self.tenths).map(Self.hours) ?? "" : "", airMinutes(l, at: now).map(Self.hm) ?? "",
                              l.down == nil ? "" : "\(l.landings)", "\(l.hoists)", l.up == nil ? "" : "1"] + spots)
            }
        }
        let t = totals(on: day, at: now)
        lines.append(["Total", "", "", "", Self.hours(t.flight), Self.hours(Self.tenths(t.air)), "\(t.landings)", "\(t.hoists)", "\(t.starts)", "", "", "", "", "", ""])
        return lines.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func fileName(_ day: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "Flight Log \(f.string(from: day)).csv"
    }
}
