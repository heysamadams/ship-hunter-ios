import Foundation
import CoreLocation

enum ShipType: String, CaseIterable, Identifiable, Codable {
    case roro, cargo, container, tanker, passenger, fishing, tug, pleasure, offshore, military, unknown
    var id: String { rawValue }
    var title: String {
        switch self {
        case .roro: "Ro-Ro"
        case .cargo: "Dry Cargo"
        case .container: "Container"
        case .tanker: "Tankers"
        case .passenger: "Passenger"
        case .fishing: "Fishing"
        case .tug: "Service"
        case .pleasure: "Pleasure Craft"
        case .offshore: "Offshore"
        case .military: "Military"
        case .unknown: "Unspecified"
        }
    }
    /// AIS ship-and-cargo type code -> our category (same mapping as the prototype).
    /// AIS codes can't tell container / Ro-Ro from dry cargo, so those come out as cargo.
    init(aisCode t: Int?) {
        let t = t ?? 0
        switch t {
        case 30: self = .fishing
        case 31, 32, 50, 51, 52, 53, 54, 58: self = .tug
        case 33, 34: self = .offshore
        case 35, 55: self = .military
        case 36, 37: self = .pleasure
        case 60..<70: self = .passenger
        case 70..<80: self = .cargo
        case 80..<90: self = .tanker
        default: self = .unknown
        }
    }
    /// Map colour (same as the prototype's TYPES)
    var hex: String {
        switch self {
        case .roro: "#1E7F8C"
        case .cargo: "#3E9E43"
        case .container: "#E09A0E"
        case .tanker: "#E0322B"
        case .passenger: "#2346E0"
        case .fishing: "#E07A5F"
        case .tug: "#16A9BD"
        case .pleasure: "#C03BC4"
        case .offshore: "#0F9488"
        case .military: "#8E1B12"
        case .unknown: "#7C8590"
        }
    }
}

/// Where a position comes from: our own receiver, or the internet.
enum Source: String {
    case ais, cell
    /// Blue for AIS and green for CELL, the same everywhere in the app.
    var hex: String { self == .ais ? "#0A7CFF" : "#2FA84F" }
}

/// One position report from either feed.
struct Report {
    var coord: CLLocationCoordinate2D
    var cog: Double?      // true, degrees
    var sog: Double       // knots
    var heading: Double?  // true, degrees
    var time: Date
}

/// What a ship says it is doing, in short words that fit beside its name.
let navStatusText: [Int: String] = [
    0: "Underway", 1: "At Anchor", 2: "Not Under Command", 3: "Restricted", 4: "Deep Draught", 5: "Moored", 6: "Aground",
    7: "Fishing", 8: "Sailing", 11: "Towing", 12: "Pushing", 14: "AIS-SART",
]

/// What else a ship says about itself, for the iPhone's ship card. Nil is unknown.
struct Particulars: Equatable {
    var imo: Int?
    var callSign: String?
    var beam: Double?       // metres
    var draught: Double?    // metres

    init(imo: Int? = nil, callSign: String? = nil, beam: Double? = nil, draught: Double? = nil) {
        // 0 and blanks are how AIS says "not available"; some crews type NONE or NIL.
        self.imo = imo.flatMap { $0 > 0 ? $0 : nil }
        let sign = callSign?.trimmingCharacters(in: .whitespaces) ?? ""
        self.callSign = sign.isEmpty || ["NONE", "NIL", "N/A", "0"].contains(sign.uppercased()) ? nil : sign
        self.beam = beam.flatMap { $0 > 0 ? $0 : nil }
        self.draught = draught.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Takes over what a newer message knows, and keeps the rest.
    mutating func update(_ new: Particulars) {
        imo = new.imo ?? imo; callSign = new.callSign ?? callSign; beam = new.beam ?? beam; draught = new.draught ?? draught
    }
    /// Only fills what is missing.
    mutating func fill(_ other: Particulars) { var o = other; o.update(self); self = o }
}

struct Ship: Identifiable {
    let id: Int  // MMSI
    var name: String?
    var type: ShipType = .unknown
    var aisTypeCode: Int?
    var destination: String?
    var navStatus: Int?
    var length: Double?
    var more = Particulars()
    var direct: Report? { didSet { keepRecent() } }  // from our receiver
    var cell: Report? { didSet { keepRecent() } }    // from the internet feed
    /// Its reports of the last fifteen minutes, about one a minute, to steady the time to a station.
    private(set) var recent: [Report] = []
    var cellSource: String?  // Open Waters source kind of that report (kept per record, for the credit)
    var nameSource: String?  // the same for a name that came from the internet; nil once the ship itself told us
    /// When the map moved away and the CELL area with it. The ship is then held at its last known position until it's heard again (Sam).
    var heldSince: Date?
    var held: Bool { heldSince != nil }
    /// How long a held ship stays: 5 minutes, big ships at anchor too (Sam).
    static let holdFor: TimeInterval = 300

    /// The newest position wins. Ours counts as the newest until the internet's is half a minute fresher, so a ship
    /// both can hear doesn't jump back and forth between the two.
    var source: Source {
        guard let c = cell else { return .ais }
        guard let d = direct else { return .cell }
        return c.time.timeIntervalSince(d.time) > 30 ? .cell : .ais
    }
    var report: Report? { source == .ais ? (direct ?? cell) : (cell ?? direct) }
    private mutating func keepRecent() {
        guard let r = report else { return }
        if let last = recent.last, r.time.timeIntervalSince(last.time) < 50 { return }
        recent.removeAll { r.time.timeIntervalSince($0.time) > StationAhead.paceOver }
        recent.append(r)
    }
    var age: TimeInterval { report.map { Date().timeIntervalSince($0.time) } ?? .infinity }
    /// Seconds without a signal before a ship is marked as old. Kept in step with Settings › Ships by `AppSettings`.
    static var oldAfter: TimeInterval = 600
    /// Goes by the last report alone, for a held ship too (Sam).
    var isOld: Bool { age >= Self.oldAfter }
    var isWarn: Bool { age >= 60 && !isOld }
    var displayName: String { (name?.isEmpty == false) ? name! : "MMSI \(id)" }
    /// What the ship itself reports. Ships that report nothing (most small boats), and ones clearly moving with an old
    /// "At Anchor" still set, go by their speed.
    var statusText: String {
        let sog = report?.sog ?? 0
        if let n = navStatus, let t = navStatusText[n], !([1, 5, 6].contains(n) && sog >= 3) { return t }
        return sog >= 0.5 ? "Underway" : "Stopped"
    }
    /// Where the ship comes from and goes to, as its crew typed it: AIS has one box for it. "KR PUS>CA VAN" becomes "KR PUS – CA VAN",
    /// one port stays just that port, and there is never a guess at the other one. An arrow both ways (ferries) stays one, as it doesn't say
    /// which way. Ports typed with a dash or "to" between them read well already; the dash can be part of a name too.
    var routeText: String? { routeText(" – ") }
    func routeText(_ arrow: String) -> String? {
        guard let r = route else { return nil }
        return r.from.isEmpty ? r.to : (r.from + [r.to.isEmpty ? "?" : r.to]).joined(separator: r.bothWays ? " ↔ " : arrow)
    }
    /// The ports of that, for a list. `to` is empty when the crew left it open.
    var route: (from: [String], to: String, bothWays: Bool)? {
        guard let typed = destination, typed.filter(\.isLetter).count > 1 else { return nil }
        let arrow = #/[-=<>]*>[-=<>]*/#
        // "=" marks a name that isn't a port code; "?? ???" and "XX XXX" stand for a port the crew doesn't know, or one without a code (IMO SN/Circ.244).
        let ports = typed.replacing(arrow, with: ">").split(separator: ">", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " =")) }
            .map { $0.contains(where: \.isLetter) && $0 != "XX XXX" ? $0 : "" }
        let from = ports.dropLast().filter { !$0.isEmpty }, to = ports.last ?? ""
        if from.isEmpty && to.isEmpty { return nil }
        let bothWays = typed.matches(of: arrow).contains { $0.output.contains("<") }
        return (Array(from), to, !from.isEmpty && bothWays)
    }
    /// The ship list's word for a ship that isn't moving: the crew's own, unless that says it's under way.
    var stoppedText: String { ["Underway", "Sailing"].contains(statusText) ? "Stopped" : statusText }
    var isParked: Bool {
        if let n = navStatus { return n == 1 || n == 5 }
        return (report?.sog ?? 0) < 0.5
    }
    /// How long the ship stays on the map after it was last heard, at least. A big ship at anchor gets 30 minutes (Sam): it reports only
    /// every 3 minutes, hills block many of those, and its last position is still good.
    var staysFor: TimeInterval {
        let sog = report?.sog ?? 0
        return !isSmallCraft && (sog < 0.5 || (isParked && sog < 3)) ? 1800 : 0
    }
    /// Small craft (marina clutter): pleasure or sailing boats, or anything AIS says is under 30 m long.
    /// A ship with no type and no length counts as big, so it's never held back.
    var isSmallCraft: Bool {
        if type == .pleasure { return true }
        if let l = length, l > 0 { return l < 30 }
        return false
    }
    /// Held back on the map until zoomed in (zoom 12): small craft sitting still, as in a marina.
    /// Big ships at anchor (English Bay) are treated like moving ships, so they're easy to find (Sam).
    var isMarinaClutter: Bool { isParked && isSmallCraft }
}
