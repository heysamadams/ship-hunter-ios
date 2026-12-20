import Foundation

/// Live Open Waters stream: wss://ais.openwaters.io/v1/stream (aiscast protocol).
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

final class CellStream: NSObject, URLSessionWebSocketDelegate {
    enum State: Equatable { case off, connecting, live, failed(String) }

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
        connect()
    }

    func stop() {
        running = false
        ping?.invalidate(); ping = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        welcomed = false; sent = ""
        onState?(.off)
    }

    /// boxes = [south, west, north, east]
    func subscribe(boxes: [[Double]], mmsi: [Int]) {
        self.boxes = boxes
        self.mmsi = mmsi
        sendSubscription()
    }

    private func connect() {
        guard running else { return }
        var req = URLRequest(url: URL(string: "wss://ais.openwaters.io/v1/stream")!)
        req.setValue(CellFeed.userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let t = session.webSocketTask(with: req)
        t.maximumMessageSize = 4 << 20
        task = t
        welcomed = false; sent = ""
        onState?(.connecting)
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
                    switch msg {
                    case .string(let s): self.handle(Data(s.utf8))
                    case .data(let d): self.handle(d)
                    @unknown default: break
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
        onState?(.failed("Reconnecting…"))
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
            if let lim = o["limits"] as? [String: Any] {
                onLimits?((lim["conns"] as? NSNumber)?.intValue ?? 0, (lim["area"] as? NSNumber)?.doubleValue ?? 0)
            }
            onState?(.live)
            sendSubscription()
        case "error":
            let e = (o["error"] as? String) ?? "Stream error"
            if e.range(of: "concurrent", options: .caseInsensitive) != nil {
                // Over the plan's stream limit: every stream is open on other iPads or devices.
                onState?(.failed("All streams on your plan are in use on other devices. Close Ship Hunter on one, then this iPad reconnects by itself"))
            } else if e.range(of: "token", options: .caseInsensitive) != nil {
                onState?(.failed("Open Waters refused the token. Check it in Settings"))
            } else {
                onState?(.failed(e))
            }
        case "event":
            if let ev = parse(o) { onEvent?(ev) }
        default: break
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
