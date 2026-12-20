import Foundation

/// Live Open Waters stream. Two wire formats:
/// - RAW (default): wss://ais.openwaters.io/v1/nmea?bbox=s,w,n,e (repeatable). Plain AIS sentences, each
///   with a TAG block `\s:<station>,c:<unix time>,t:<licence>*hh\!AIVDM,...`. About 120 bytes a report
///   instead of ~780, so roughly a sixth of the cellular data (Sam, 2026-12-20, to get near SEAiq's ~7.5 MB/h).
///   Plans include it ("The feeder and plan allowances come with the raw NMEA feed", aiscast docs/limits.md).
///   Boxes are in the URL, so a new area means a reconnect (rare: the area is snapped to a grid).
/// - JSON (fallback if RAW is refused): wss://ais.openwaters.io/v1/stream, described below.
/// Server says `welcome` (with the token's limits), we send
/// `{"type":"subscribe","bbox":[[s,w,n,e],...],"mmsi":[...]}` (boxes and MMSIs are ORed),
/// then every AIS message in those boxes, or from those MMSIs, arrives as an `event` frame.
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
    var isUTCResponse: Bool       // type 11: a ship answering a coast station; no course/speed

    static let positionTypes: Set<String> = ["PositionReport", "StandardClassBPositionReport", "ExtendedClassBPositionReport",
                                             "LongRangeAisBroadcastMessage"]
    var isPosition: Bool { Self.positionTypes.contains(msgType) && !isUTCResponse }
}

/// Counters for Settings → Cellular AIS Source → Diagnostics (like SEAiq's AIS Sharing Diagnostics).
struct CellDiag {
    var connected = false
    var status = "Off"
    var feed = "Raw AIS"
    var host = "ais.openwaters.io"
    var packets = 0                 // frames from the stream
    var reports = 0                 // AIS reports decoded from them
    var errors = 0                  // dropped or refused connections, bad sentences
    var lastError: String?
    var streamBytes = 0             // stream payload bytes (all connections this session)
    var snapshotBytes = 0           // /v1/vessels snapshot bytes (as decoded; the wire may be gzip-smaller)
    var firstConnect: Date?         // for MB per hour
    var connectedAt: Date?
    var lastData: Date?
    var lastReport: Date?
    var rawLines: [String] = []     // newest last, at most 40
    var totalBytes: Int { streamBytes + snapshotBytes }
}

final class CellStream: NSObject, URLSessionWebSocketDelegate {
    enum State: Equatable { case off, connecting, live, failed(String) }

    private(set) var diag = CellDiag()
    func addSnapshotBytes(_ n: Int) { diag.snapshotBytes += n }
    private func note(error e: String) { diag.errors += 1; diag.lastError = e }
    private func keep(line: String) {
        diag.rawLines.append(line)
        if diag.rawLines.count > 40 { diag.rawLines.removeFirst(diag.rawLines.count - 40) }
    }

    var onEvent: ((CellEvent) -> Void)?
    var onState: ((State) -> Void)?
    /// The token's limits from the welcome frame: streams allowed at once (0 = unlimited) and square degrees.
    /// Open Waters doesn't say how many streams are open on other devices, only refuses one over the limit.
    var onLimits: ((_ streams: Int, _ area: Double) -> Void)?

    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    private var task: URLSessionWebSocketTask?
    private var token = ""
    private var boxes: [[Double]] = []
    private var mmsi: [Int] = []
    private var sent = ""
    private var welcomed = false
    private var running = false
    private var backoff: Double = 1
    private(set) var raw = true          // RAW NMEA feed; false after it's refused, for the rest of the session
    private var rawHeard = false
    private var rawFailures = 0
    private let decoder = AISDecoder()
    private var ping: Timer?
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private let isoPlain = ISO8601DateFormatter()

    func start(token: String) {
        stop()
        self.token = token
        running = true
        backoff = 1
        raw = true; rawFailures = 0
        connect()   // waits for the first area when nothing is known yet
    }

    func stop() {
        running = false
        ping?.invalidate(); ping = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        welcomed = false; sent = ""
        diag.connected = false; diag.status = "Off"; diag.connectedAt = nil
        onState?(.off)
    }

    /// boxes = [south, west, north, east]
    func subscribe(boxes: [[Double]], mmsi: [Int]) {
        let changed = boxes != self.boxes
        self.boxes = boxes
        self.mmsi = mmsi
        if raw {
            // The raw feed takes its boxes in the URL: reconnect when they change.
            guard running, changed || task == nil else { return }
            task?.cancel(with: .goingAway, reason: nil); task = nil
            connect()
        } else {
            sendSubscription()
        }
    }

    private func connect() {
        guard running else { return }
        var url = URL(string: "wss://ais.openwaters.io/v1/stream")!
        if raw {
            guard !boxes.isEmpty else { return }
            var c = URLComponents(string: "wss://ais.openwaters.io/v1/nmea")!
            c.queryItems = boxes.map { b in URLQueryItem(name: "bbox", value: b.map { String(format: "%.3f", $0) }.joined(separator: ",")) }
            url = c.url!
            rawHeard = false
        }
        var req = URLRequest(url: url)
        req.setValue(CellFeed.userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let t = session.webSocketTask(with: req)
        t.maximumMessageSize = 4 << 20
        task = t
        welcomed = false; sent = ""
        onState?(.connecting)
        diag.feed = raw ? "Raw AIS" : "Standard Stream"
        diag.status = "Connecting"; diag.connected = false; diag.connectedAt = nil
        if diag.firstConnect == nil { diag.firstConnect = Date() }
        t.resume()
        receive(on: t)
        ping?.invalidate()
        ping = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self, weak t] _ in
            t?.sendPing { err in if err != nil { DispatchQueue.main.async { self?.dropped(t) } } }
        }
    }

    private func receive(on t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.task === t else { return }
                switch result {
                case .success(let msg):
                    self.diag.packets += 1
                    self.diag.lastData = Date()
                    switch msg {
                    case .string(let s): self.diag.streamBytes += s.utf8.count
                    case .data(let d): self.diag.streamBytes += d.count
                    @unknown default: break
                    }
                    if self.raw {
                        switch msg {
                        case .string(let s): self.handleRaw(s)
                        case .data(let d): self.handleRaw(String(decoding: d, as: UTF8.self))
                        @unknown default: break
                        }
                    } else {
                        switch msg {
                        case .string(let s): self.handle(Data(s.utf8))
                        case .data(let d): self.handle(d)
                        @unknown default: break
                        }
                    }
                    self.receive(on: t)
                case .failure:
                    self.dropped(t)
                }
            }
        }
    }

    private func dropped(_ t: URLSessionWebSocketTask?) {
        guard let t, task === t else { return }
        task = nil
        welcomed = false; sent = ""
        guard running else { return }
        let code = (t.response as? HTTPURLResponse)?.statusCode
        note(error: code.map { "Connection refused (HTTP \($0))" } ?? (t.error?.localizedDescription ?? "Connection closed"))
        diag.connected = false; diag.status = "Reconnecting"; diag.connectedAt = nil
        if raw && !rawHeard {
            // Refused before anything arrived. A 401 means the token has no raw feed: use the JSON stream.
            let status = (t.response as? HTTPURLResponse)?.statusCode
            if status == 429 {
                // Every stream on the plan is open elsewhere; keep trying the raw feed.
                onState?(.failed("All streams on your plan are in use on other devices. Close Ship Hunter on one, then this iPad reconnects by itself"))
            } else {
                rawFailures += 1
                if status == 401 || status == 403 || rawFailures >= 3 { raw = false }
                onState?(.failed("Reconnecting…"))
            }
        } else {
            onState?(.failed("Reconnecting…"))
        }
        let wait = backoff
        backoff = min(backoff * 2, 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.running, self.task == nil else { return }
            self.connect()
        }
    }

    private func sendSubscription() {
        guard welcomed, let t = task, !(boxes.isEmpty && mmsi.isEmpty) else { return }
        let sub: [String: Any] = ["type": "subscribe", "bbox": boxes, "mmsi": mmsi]
        guard let d = try? JSONSerialization.data(withJSONObject: sub), let s = String(data: d, encoding: .utf8), s != sent else { return }
        sent = s
        t.send(.string(s)) { _ in }
    }

    private func handle(_ data: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = o["type"] as? String else { return }
        switch type {
        case "welcome":
            welcomed = true
            backoff = 1
            diag.connected = true; diag.status = "Connected"; diag.connectedAt = Date()
            if let lim = o["limits"] as? [String: Any] {
                onLimits?((lim["conns"] as? NSNumber)?.intValue ?? 0, (lim["area"] as? NSNumber)?.doubleValue ?? 0)
            }
            onState?(.live)
            sendSubscription()
        case "error":
            let e = (o["error"] as? String) ?? "Stream error"
            note(error: e)
            if e.range(of: "concurrent", options: .caseInsensitive) != nil {
                // Over the plan's stream limit: every stream is open on other iPads or devices.
                onState?(.failed("All streams on your plan are in use on other devices. Close Ship Hunter on one, then this iPad reconnects by itself"))
            } else if e.range(of: "token", options: .caseInsensitive) != nil {
                onState?(.failed("Open Waters refused the token. Check it in Settings"))
            } else {
                onState?(.failed(e))
            }
        case "event":
            keep(line: String(decoding: data.prefix(300), as: UTF8.self))
            if let ev = parse(o) { diag.reports += 1; diag.lastReport = Date(); onEvent?(ev) }
        default: break
        }
    }

    /// One raw frame: one AIS message, as one or more TAG-blocked sentences joined by CRLF.
    private func handleRaw(_ text: String) {
        if !rawHeard {
            rawHeard = true; rawFailures = 0; backoff = 1; onState?(.live)
            diag.connected = true; diag.status = "Connected"; diag.connectedAt = Date()
        }
        var station = "", time = Date()
        for line in text.split(whereSeparator: { $0 == "\r" || $0 == "\n" }) {
            var sentence = Substring(line)
            if line.hasPrefix("\\"), let end = line.dropFirst().firstIndex(of: "\\") {
                let tag = line[line.index(after: line.startIndex)..<end].split(separator: "*").first ?? ""
                for field in tag.split(separator: ",") {
                    if field.hasPrefix("s:") { station = String(field.dropFirst(2)) }
                    if field.hasPrefix("c:"), let t = Double(field.dropFirst(2)) { time = Date(timeIntervalSince1970: t) }
                }
                sentence = line[line.index(after: end)...]
            }
            keep(line: String(line))
            let text = String(sentence)
            guard let m = decoder.decode(line: text) else {
                if !AISDecoder.checksumOK(text) { note(error: "Bad checksum") }
                continue
            }
            diag.reports += 1; diag.lastReport = Date()
            let kind = String(station.split(separator: ":").first ?? "")
            switch m {
            case let .position(mmsi, coord, sog, cog, heading, nav):
                onEvent?(CellEvent(mmsi: mmsi, time: time, sourceKind: kind, attribution: nil, msgType: "PositionReport",
                                   lat: coord.latitude, lon: coord.longitude, cog: cog, sog: sog, heading: heading,
                                   navStatus: (nav == 15) ? nil : nav, name: nil, shipType: nil, destination: nil, isUTCResponse: false))
            case let .staticData(mmsi, name, type, dest, _):
                onEvent?(CellEvent(mmsi: mmsi, time: time, sourceKind: kind, attribution: nil, msgType: "ShipStaticData",
                                   lat: nil, lon: nil, cog: nil, sog: nil, heading: nil, navStatus: nil,
                                   name: (name?.isEmpty == false) ? name : nil, shipType: (type ?? 0) > 0 ? type : nil,
                                   destination: (dest?.isEmpty == false) ? dest : nil, isUTCResponse: false))
            }
        }
    }

    private func parse(_ o: [String: Any]) -> CellEvent? {
        guard let mmsi = (o["mmsi"] as? NSNumber)?.intValue,
              let ts = o["time"] as? String, let time = iso.date(from: ts) ?? isoPlain.date(from: ts) else { return nil }
        let source = (o["source"] as? String) ?? ""
        let m = (o["message"] as? [String: Any]) ?? [:]
        let msgType = (o["msg_type"] as? String) ?? ""
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        let lr = msgType == "LongRangeAisBroadcastMessage"
        let cog = num(m["Cog"]).flatMap { $0 < (lr ? 511 : 360) ? $0 : nil }
        let sog = num(m["Sog"]).flatMap { $0 < (lr ? 63 : 102.3) ? $0 : nil }
        let hdg = num(m["TrueHeading"]).flatMap { $0 < 360 ? $0 : nil }
        let nav = (m["NavigationalStatus"] as? NSNumber)?.intValue
        let reportA = m["ReportA"] as? [String: Any], reportB = m["ReportB"] as? [String: Any]
        let name = ((m["Name"] as? String) ?? (reportA?["Name"] as? String))?.trimmingCharacters(in: .whitespaces)
        let type = (m["Type"] as? NSNumber)?.intValue ?? (reportB?["ShipType"] as? NSNumber)?.intValue
        let dest = (m["Destination"] as? String)?.trimmingCharacters(in: .whitespaces)
        return CellEvent(mmsi: mmsi, time: time,
                         sourceKind: String(source.split(separator: ":").first ?? ""),
                         attribution: o["attribution"] as? String,
                         msgType: msgType, lat: num(o["lat"]), lon: num(o["lon"]),
                         cog: cog, sog: sog, heading: hdg,
                         navStatus: (nav == 15) ? nil : nav,
                         name: (name?.isEmpty == false) ? name : nil,
                         shipType: (type ?? 0) > 0 ? type : nil,
                         destination: (dest?.isEmpty == false) ? dest : nil,
                         isUTCResponse: msgType == "BaseStationReport" && (m["MessageID"] as? NSNumber)?.intValue == 11)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        dropped(webSocketTask)
    }
}
