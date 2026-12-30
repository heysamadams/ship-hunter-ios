import CoreLocation
import NetworkExtension

/// The Wi-Fi the iPad is on, for Diagnostics. A test (Sam, build 43): the code belongs to one hunter's own radio, so it could tell
/// the helicopters apart later. iOS gives it only with precise location and the Access Wi-Fi Information capability
/// (ShipHunter.entitlements). Whether it also does with a typed-in IP address and no router is what the test is for.
enum HunterWiFi {
    enum Answer: Equatable { case checking, on(name: String, code: String), nothing, needsLocation }

    /// Answers on the main thread. iOS has been seen to take 20 seconds, or never to answer.
    static func ask(_ done: @escaping (Answer) -> Void) {
        NEHotspotNetwork.fetchCurrent { network in
            let answer: Answer
            if let network, let code = tidy(network.bssid) {
                answer = .on(name: network.ssid, code: code)
            } else {
                answer = network == nil && !mayAsk ? .needsLocation : .nothing
            }
            DispatchQueue.main.async { done(answer) }
        }
    }

    private static var mayAsk: Bool {
        let lm = CLLocationManager()
        return (lm.authorizationStatus == .authorizedWhenInUse || lm.authorizationStatus == .authorizedAlways) && lm.accuracyAuthorization == .fullAccuracy
    }

    /// Always six pairs: iOS can leave out a zero in front ("2:c:29:…"). Nil when there is no real code in it.
    static func tidy(_ bssid: String) -> String? {
        let parts = bssid.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6, parts.contains(where: { $0 != 0 }) else { return nil }
        return parts.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
