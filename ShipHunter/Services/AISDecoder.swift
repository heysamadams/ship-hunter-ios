import Foundation
import CoreLocation

/// Decoded AIS message (only the fields Ship Hunter uses).
enum AISMessage {
    case position(mmsi: Int, coord: CLLocationCoordinate2D, sog: Double?, cog: Double?, heading: Double?, navStatus: Int?)
    case staticData(mmsi: Int, name: String?, shipType: Int?, destination: String?, length: Double?, more: Particulars)
}

/// Turns NMEA 0183 !AIVDM / !AIVDO sentences into AIS messages.
/// Handles multi-sentence messages (type 5) and types 1, 2, 3, 5, 18, 19, 24.
final class AISDecoder {
    private var pending: [String: (total: Int, parts: [String], at: Date)] = [:]

    func decode(line raw: String) -> AISMessage? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Any talker (!AI, !BS, !AB, !SA ...) with VDM or VDO.
        let kind = line.dropFirst(3).prefix(3)
        guard line.hasPrefix("!"), kind == "VDM" || kind == "VDO", Self.checksumOK(line) else { return nil }
        let body = line.split(separator: "*", maxSplits: 1)[0]
        let f = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 7, let total = Int(f[1]), let num = Int(f[2]) else { return nil }
        let seq = f[3], chan = f[4], payload = f[5], fill = Int(f[6]) ?? 0

        if total == 1 { return decodePayload(payload, fill: fill) }

        let key = "\(seq)-\(chan)"
        let now = Date()
        pending = pending.filter { now.timeIntervalSince($0.value.at) < 10 }
        // The first part always starts a new message, and the others only count right after the part before them. When the radio
        // loses one part, what is left must not end up in the next ship's message: that ship would get another's destination.
        var entry = num == 1 ? (total: total, parts: [], at: now) : pending[key] ?? (total: 0, parts: [], at: now)
        pending[key] = nil
        guard total == entry.total, num == entry.parts.count + 1 else { return nil }
        entry.parts.append(payload)
        if num == total { return decodePayload(entry.parts.joined(), fill: fill) }
        pending[key] = entry
        return nil
    }

    static func checksumOK(_ s: String) -> Bool {
        guard let star = s.lastIndex(of: "*") else { return true }   // no checksum: accept
        let data = s[s.index(after: s.startIndex)..<star]
        var x: UInt8 = 0
        for b in data.utf8 { x ^= b }
        let given = s[s.index(after: star)...].prefix(2)
        return UInt8(given, radix: 16) == x
    }

    // MARK: - Payload

    private func decodePayload(_ p: String, fill: Int) -> AISMessage? {
        var bits = [UInt8]()
        bits.reserveCapacity(p.utf8.count * 6)
        for c in p.utf8 {
            var v = Int(c) - 48
            if v > 40 { v -= 8 }
            guard v >= 0 && v < 64 else { return nil }
            for i in (0..<6).reversed() { bits.append(UInt8((v >> i) & 1)) }
        }
        if fill > 0 && fill <= bits.count { bits.removeLast(fill) }
        guard bits.count >= 40 else { return nil }     // too short to be any ship's message, or cut off
        let b = Bits(bits)
        let type = b.u(0, 6)
        let mmsi = b.u(8, 30)
        switch type {
        case 1, 2, 3:
            guard b.count >= 137 else { return nil }
            return .position(mmsi: mmsi, coord: b.coord(lon: 61, lat: 89) ?? CLLocationCoordinate2D(), sog: b.sog(50), cog: b.cog(116),
                             heading: b.heading(128), navStatus: b.u(38, 4)).validated
        case 18:
            guard b.count >= 137 else { return nil }
            return .position(mmsi: mmsi, coord: b.coord(lon: 57, lat: 85) ?? CLLocationCoordinate2D(), sog: b.sog(46), cog: b.cog(112),
                             heading: b.heading(124), navStatus: nil).validated
        case 19:
            guard b.count >= 312 else { return nil }
            return .position(mmsi: mmsi, coord: b.coord(lon: 57, lat: 85) ?? CLLocationCoordinate2D(), sog: b.sog(46), cog: b.cog(112),
                             heading: b.heading(124), navStatus: nil).validated
        case 5:
            guard b.count >= 420 else { return nil }
            let len = Double(b.u(240, 9) + b.u(249, 9))
            return .staticData(mmsi: mmsi, name: b.text(112, 20), shipType: b.u(232, 8), destination: b.text(302, 20), length: len > 0 ? len : nil,
                               more: Particulars(imo: b.u(40, 30), callSign: b.text(70, 7), beam: Double(b.u(258, 6) + b.u(264, 6)), draught: Double(b.u(294, 8)) / 10))
        case 24:
            let part = b.u(38, 2)
            if part == 0, b.count >= 160 {
                return .staticData(mmsi: mmsi, name: b.text(40, 20), shipType: nil, destination: nil, length: nil, more: Particulars())
            } else if part == 1, b.count >= 162 {
                // A ship's own small boat (98…) sends its mother ship's number where the others send their size.
                let boat = mmsi / 10_000_000 == 98
                let len = boat ? 0 : Double(b.u(132, 9) + b.u(141, 9)), beam = boat ? 0 : Double(b.u(150, 6) + b.u(156, 6))
                return .staticData(mmsi: mmsi, name: nil, shipType: b.u(40, 8), destination: nil, length: len > 0 ? len : nil,
                                   more: Particulars(callSign: b.text(90, 7), beam: beam))
            }
            return nil
        default:
            return nil
        }
    }
}

private extension AISMessage {
    /// Drop reports with "not available" positions.
    var validated: AISMessage? {
        if case let .position(_, c, _, _, _, _) = self, c.latitude == 0 && c.longitude == 0 { return nil }
        return self
    }
}

private struct Bits {
    let b: [UInt8]
    init(_ b: [UInt8]) { self.b = b }
    var count: Int { b.count }

    func u(_ start: Int, _ len: Int) -> Int {
        var v = 0
        guard start < b.count else { return 0 }
        for i in start..<min(start + len, b.count) { v = (v << 1) | Int(b[i]) }
        return v
    }
    func s(_ start: Int, _ len: Int) -> Int {
        let v = u(start, len)
        return (v & (1 << (len - 1))) != 0 ? v - (1 << len) : v
    }
    func coord(lon: Int, lat: Int) -> CLLocationCoordinate2D? {
        let lo = Double(s(lon, 28)) / 600000, la = Double(s(lat, 27)) / 600000
        guard abs(lo) <= 180, abs(la) <= 90 else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }
    func sog(_ at: Int) -> Double? { let v = u(at, 10); return v == 1023 ? nil : Double(v) / 10 }
    func cog(_ at: Int) -> Double? { let v = u(at, 12); return v >= 3600 ? nil : Double(v) / 10 }
    func heading(_ at: Int) -> Double? { let v = u(at, 9); return v >= 360 ? nil : Double(v) }
    func text(_ start: Int, _ chars: Int) -> String? {
        let table = Array("@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_ !\"#$%&'()*+,-./0123456789:;<=>?")
        var s = ""
        for i in 0..<chars {
            let at = start + i * 6
            guard at + 6 <= b.count else { break }
            s.append(table[u(at, 6)])
        }
        let t = s.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}
