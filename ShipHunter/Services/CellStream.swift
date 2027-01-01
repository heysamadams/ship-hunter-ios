import Foundation

/// Live Open Waters raw AIS feed: wss://ais.openwaters.io/v1/nmea?bbox=s,w,n,e (repeatable), compressed
/// (permessage-deflate, see DeflateSocket). Plain AIS sentences, each with a TAG block
/// `\s:<station>,c:<unix time>,t:<licence>*hh\!AIVDM,...`. Plans include it ("The feeder and plan allowances
/// come with the raw NMEA feed", aiscast docs/limits.md). Boxes are in the URL, so a new area means a
/// reconnect (rare: the area is snapped to a grid). Raw only, no JSON fallback (Sam, 2026-12-21).
/// One socket per iPad (Sam's plan allows 10 streams, 2,500 square degrees).
struct CellEvent {
    var mmsi: Int
    var time: Date
    var sourceKind: String        // "aishub", "udp", "station", ... (before the colon of `source`)
    var attribution: String?
    var msgType: String
    var lat: Double?
    var lon: Double?
    var cog: Double?
    var sog: Double?
    var heading: Double?
    var navStatus: Int?
    var name: String?
    var shipType: Int?
    var destination: String?
    var length: Double? = nil      // metres, from the static message (type 5 / 24B)
    var more = Particulars()
    var isUTCResponse: Bool       // type 11: a ship answering a coast station; no course/speed

    static let positionTypes: Set<String> = ["PositionReport", "StandardClassBPositionReport", "ExtendedClassBPositionReport",
                                             "LongRangeAisBroadcastMessage"]
    var isPosition: Bool { Self.positionTypes.contains(msgType) && !isUTCResponse }
}

/// Counters for Settings → AIS Connections → Cellular AIS Connection → Diagnostics (like SEAiq's AIS Sharing Diagnostics).
struct CellDiag {
    var connected = false
    var status = "Off"
    var feed = "Raw AIS"
    var host = "ais.openwaters.io"
    var packets = 0                 // frames from the stream
    var reports = 0                 // AIS reports decoded from them
    var errors = 0                  // dropped or refused connections, bad sentences
    var lastError: String?
    var lastErrorLine: String?
    var compressed = false          // permessage-deflate agreed with the server
    var streamBytes = 0             // stream bytes on the wire, compressed (all connections this session)
    var decodedBytes = 0            // the same messages after decompression
    var snapshotBytes = 0           // /v1/vessels snapshot bytes on the wire (gzip)
    var firstConnect: Date?         // for MB per hour
    var connectedAt: Date?
    var lastData: Date?
    var lastReport: Date?
    var rawLines: [String] = []     // newest last, at most 40
    var totalBytes: Int { streamBytes + snapshotBytes }
}

final class CellStream {
    enum State: Equatable { case off, connecting, live, failed(String) }

    private(set) var diag = CellDiag()
    func addSnapshotBytes(_ n: Int) { diag.snapshotBytes += n }
    private func note(error e: String, line: String? = nil) {
        diag.errors += 1; diag.lastError = e
        if let line { diag.lastErrorLine = line }
    }
    private func keep(line: String) {
        diag.rawLines.append(line)
        if diag.rawLines.count > 40 { diag.rawLines.removeFirst(diag.rawLines.count - 40) }
    }

    var onEvent: ((CellEvent) -> Void)?
    var onState: ((State) -> Void)?
    /// The token's limits from the welcome frame: streams allowed at once (0 = unlimited) and square degrees.
    /// Open Waters doesn't say how many streams are open on other devices, only refuses one over the limit.
    var onLimits: ((_ streams: Int, _ area: Double) -> Void)?

    private var sock: DeflateSocket?
    private var token = ""
    private var boxes: [[Double]] = []
    private var mmsi: [Int] = []
    private var running = false
    private var backoff: Double = 1
    private var rawHeard = false
    private var deflate = true           // ask for compression; off for the session if inflating ever fails
    private let decoder = AISDecoder()
    private var ping: Timer?
    private var lastHeard = Date()
    private var opened = false

    /// The internet feed is really there: the stream is open and the server answered in the last 25 s
    /// (it's pinged every 10 s, so this also holds where no ships are around).
    var isUp: Bool { sock != nil && opened && Date().timeIntervalSince(lastHeard) < 25 }

    func start(token: String) {
        stop()
        self.token = token
        running = true
        backoff = 1
        connect()   // waits for the first area when nothing is known yet
    }

    func stop() {
        running = false
        ping?.invalidate(); ping = nil
        sock?.cancel(); sock = nil
        diag.connected = false; diag.status = "Off"; diag.connectedAt = nil
        onState?(.off)
    }

    /// boxes = [south, west, north, east]
    func subscribe(boxes: [[Double]], mmsi: [Int]) {
        let changed = boxes != self.boxes
        self.boxes = boxes
        self.mmsi = mmsi
        // The raw feed takes its boxes in the URL: reconnect when they change.
        guard running, changed || sock == nil else { return }
        sock?.cancel(); sock = nil
        connect()
    }

    private func connect() {
        guard running else { return }
        guard !boxes.isEmpty else { return }
        var c = URLComponents(string: "wss://ais.openwaters.io/v1/nmea")!
        c.queryItems = boxes.map { b in URLQueryItem(name: "bbox", value: b.map { String(format: "%.3f", $0) }.joined(separator: ",")) }
        let url = c.url!
        rawHeard = false
        opened = false
        var headers = ["User-Agent": CellFeed.userAgent]
        if !token.isEmpty { headers["Authorization"] = "Bearer \(token)" }
        let s = DeflateSocket(url: url, headers: headers, deflate: deflate)
        sock = s
        s.onWireBytes = { [weak self, weak s] n in
            guard let self, let s, self.sock === s else { return }
            self.diag.streamBytes += n
            self.lastHeard = Date()   // any answer counts, pongs too
        }
        s.onEvent = { [weak self, weak s] ev in
            guard let self, let s, self.sock === s else { return }
            switch ev {
            case .open(let compressed):
                self.diag.compressed = compressed
                self.opened = true
                self.lastHeard = Date()
            case .text(let text):
                self.lastHeard = Date()
                self.diag.packets += 1
                self.diag.lastData = Date()
                self.diag.decodedBytes += text.utf8.count
                self.handleRaw(text)
            case .closed(let status, let reason):
                self.dropped(s, status: status, reason: reason)
            }
        }
        onState?(.connecting)
        diag.feed = "Raw AIS"
        diag.status = "Connecting"; diag.connected = false; diag.connectedAt = nil
        if diag.firstConnect == nil { diag.firstConnect = Date() }
        lastHeard = Date()
        s.start()
        ping?.invalidate()
        ping = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self, weak s] _ in
            guard let self, let s, self.sock === s else { return }
            // Nothing for 30 s, not even an answer to our pings: treat the link as dead.
            if Date().timeIntervalSince(self.lastHeard) > 30 {
                s.cancel()
                self.dropped(s, status: nil, reason: "No data for 30 s")
            } else {
                s.ping()
            }
        }
    }

    private func dropped(_ s: DeflateSocket, status: Int?, reason: String) {
        guard sock === s else { return }
        sock = nil
        guard running else { return }
        note(error: status.map { "Connection refused (HTTP \($0))" } ?? reason)
        if reason == "Decompression failed" { deflate = false }
        diag.connected = false; diag.status = "Reconnecting"; diag.connectedAt = nil
        if status == 429 {
            // Every stream on the plan is open elsewhere; keeps trying.
            onState?(.failed("All streams on your plan are in use on other devices. Close Ship Hunter on one, then this \(Device.name) reconnects by itself"))
        } else if status == 401 || status == 403 {
            onState?(.failed("Open Waters refused the token. Check it in Settings"))
        } else {
            onState?(.failed("Reconnecting…"))
        }
        let wait = backoff
        backoff = min(backoff * 2, 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.running, self.sock == nil else { return }
            self.connect()
        }
    }

    /// One raw frame: one AIS message, as one or more TAG-blocked sentences joined by CRLF.
    private func handleRaw(_ text: String) {
        if !rawHeard {
            rawHeard = true; backoff = 1; onState?(.live)
            diag.connected = true; diag.status = "Connected"; diag.connectedAt = Date()
        }
        var station = "", time = Date()
        // Split with isNewline: in Swift "\r\n" is ONE Character, so testing for "\r" or "\n" never split
        // the two parts of a multi-sentence message (ship names, type 5), and both failed the checksum.
        for line in text.split(whereSeparator: \.isNewline) {
            var sentence = Substring(line)
            if line.hasPrefix("\\"), let end = line.dropFirst().firstIndex(of: "\\") {
                let tag = line[line.index(after: line.startIndex)..<end].split(separator: "*").first ?? ""
                for field in tag.split(separator: ",") {
                    if field.hasPrefix("s:") { station = String(field.dropFirst(2)) }
                    if field.hasPrefix("c:"), let t = Double(field.dropFirst(2)) { time = min(Date(timeIntervalSince1970: t), Date()) }   // a station's clock can be ahead: never from the future
                }
                sentence = line[line.index(after: end)...]
            }
            keep(line: String(line))
            let text = String(sentence)
            guard let m = decoder.decode(line: text) else {
                if !AISDecoder.checksumOK(text) { note(error: "Bad checksum", line: String(line)) }
                continue
            }
            diag.reports += 1; diag.lastReport = Date()
            let kind = String(station.split(separator: ":").first ?? "")
            switch m {
            case let .position(mmsi, coord, sog, cog, heading, nav):
                // Class A (types 1-3) always carries a nav status field; Class B (18/19) doesn't.
                onEvent?(CellEvent(mmsi: mmsi, time: time, sourceKind: kind, attribution: nil,
                                   msgType: nav != nil ? "PositionReport" : "StandardClassBPositionReport",
                                   lat: coord.latitude, lon: coord.longitude, cog: cog, sog: sog, heading: heading,
                                   navStatus: (nav == 15) ? nil : nav, name: nil, shipType: nil, destination: nil, isUTCResponse: false))
            case let .staticData(mmsi, name, type, dest, len, more):
                onEvent?(CellEvent(mmsi: mmsi, time: time, sourceKind: kind, attribution: nil, msgType: "ShipStaticData",
                                   lat: nil, lon: nil, cog: nil, sog: nil, heading: nil, navStatus: nil,
                                   name: (name?.isEmpty == false) ? name : nil, shipType: (type ?? 0) > 0 ? type : nil,
                                   destination: (dest?.isEmpty == false) ? dest : nil, length: len, more: more, isUTCResponse: false))
            }
        }
    }
}
