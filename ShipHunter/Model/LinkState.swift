import Foundation

/// Where live ships are coming from right now, for the button at the top left of the map (Sam, 2026-12-22):
/// the hunter when it's connected, otherwise the internet, otherwise nothing.
enum LinkState: Equatable {
    case hunter        // our receiver is connected
    case cell          // hunter not connected, internet AIS is
    case connecting    // the app just opened, neither has answered yet
    case none

    /// How long each source may be quiet before it stops counting as connected.
    static let udpQuiet: TimeInterval = 60     // UDP has no connection, only messages arriving
    static let cellGrace: TimeInterval = 5     // the stream reconnects for a moment when the map moves
    static let startup: TimeInterval = 10

    static func current(now: Date, started: Date,
                        receiverConnected: Bool, udp: Bool, lastReceiverData: Date?,
                        cellOn: Bool, cellLastUp: Date?) -> LinkState {
        if receiverConnected && (!udp || within(lastReceiverData, udpQuiet)) { return .hunter }
        if cellUp(now: now, cellOn: cellOn, cellLastUp: cellLastUp) { return .cell }
        return within(started, startup) ? .connecting : .none

        func within(_ d: Date?, _ limit: TimeInterval) -> Bool { d.map { now.timeIntervalSince($0) < limit } ?? false }
    }

    static func cellUp(now: Date, cellOn: Bool, cellLastUp: Date?) -> Bool {
        cellOn && (cellLastUp.map { now.timeIntervalSince($0) < cellGrace } ?? false)
    }

    func label(ships n: Int) -> String {
        let count = "\(n) \(n == 1 ? "Ship" : "Ships")"
        switch self {
        case .hunter: return "Live AIS · \(count)"
        case .cell: return "Live CELL · \(count)"
        case .connecting: return "Connecting…"
        case .none: return "Not Connected"
        }
    }
}
