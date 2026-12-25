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

enum Source: String { case ais, cell }

/// One position report from either feed.
struct Report {
    var coord: CLLocationCoordinate2D
    var cog: Double?      // true, degrees
    var sog: Double       // knots
    var heading: Double?  // true, degrees
    var time: Date
}

let navStatusText: [Int: String] = [
    0: "Under Way, Engine", 1: "At Anchor", 2: "Not Under Command", 3: "Restricted Manoeuvring",
    4: "Constrained by Draught", 5: "Moored", 6: "Aground", 7: "Fishing", 8: "Under Way, Sailing",
    11: "Towing Astern", 12: "Pushing Ahead", 14: "AIS-SART",
]

struct Ship: Identifiable {
    let id: Int  // MMSI
    var name: String?
    var type: ShipType = .unknown
    var aisTypeCode: Int?
    var destination: String?
    var navStatus: Int?
    var length: Double?
    var direct: Report?   // from our receiver
    var cell: Report?     // from the internet feed
    var cellSource: String?  // Open Waters source kind of that report (kept per record, for the credit)

    /// Direct (our receiver) wins while it has heard the ship in the last 3 minutes.
    var source: Source {
        if let d = direct, Date().timeIntervalSince(d.time) < 180 { return .ais }
        if cell != nil { return .cell }
        return .ais
    }
    var report: Report? { source == .ais ? (direct ?? cell) : (cell ?? direct) }
    var age: TimeInterval { report.map { Date().timeIntervalSince($0.time) } ?? .infinity }
    /// Seconds without a signal before a ship is marked as old. Kept in step with Settings › Map by `AppSettings`.
    static var oldAfter: TimeInterval = 600
    var isOld: Bool { age >= Self.oldAfter }
    var isWarn: Bool { age >= 60 && !isOld }
    var displayName: String { (name?.isEmpty == false) ? name! : "MMSI \(id)" }
    var statusText: String? { navStatus.flatMap { navStatusText[$0] } }
    var isParked: Bool {
        if let n = navStatus { return n == 1 || n == 5 }
        return (report?.sog ?? 0) < 0.5
    }
    /// Small craft (marina clutter): pleasure or sailing boats, or anything AIS says is under 30 m long.
    /// A ship with no type and no length counts as big, so it's never held back.
    var isSmallCraft: Bool {
        if type == .pleasure { return true }
        if let l = length, l > 0 { return l < 30 }
        return false
    }
    /// Held back on the map until zoomed in (zoom 13): small craft sitting still, as in a marina.
    /// Big ships at anchor (English Bay) are treated like moving ships, so they're easy to find (Sam).
    var isMarinaClutter: Bool { isParked && isSmallCraft }
}
