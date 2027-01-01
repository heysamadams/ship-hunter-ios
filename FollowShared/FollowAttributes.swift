import ActivityKit
import Foundation

/// What the app hands to the status on the Lock Screen and at the top of the iPhone. Part of the app and of the FollowStatus extension that draws it.
struct FollowAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var ship: String
        var color: String          // the ship type's, as "#RRGGBB"
        var station: String        // its code, "TAZ", not the name (Sam)
        var start: Date            // when Follow was tapped: where the bar begins
        var arrival: Date?         // nil while there is no time to tell: the ship lies still, or heads somewhere else
        var clock: String          // the arrival in local time, written as in the app: "3:07"
        var half: String           // and "PM", or nothing with a 24-hour clock
        var source: String         // "AIS" or "CELL", with its color as in the app
        var sourceColor: String
        var heard: Date?           // when the ship was last heard
        var distance: String       // what's left of the way to the station, "6.1 nm", and the ship's speed, "11.8 kn" (Sam)
        var speed: String
        var arrived = false
    }
    var mmsi: Int
}

/// A tap on the status opens the app on the followed ship.
enum FollowLink {
    static let url = URL(string: "shiphunter://follow")!
}
