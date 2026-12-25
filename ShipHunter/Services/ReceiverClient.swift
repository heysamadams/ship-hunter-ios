import Foundation
import Network

/// Connects to the Ship Hunter receiver (Pico + dAISy) and hands each NMEA line to `onLine`.
/// TCP (default): client to host:port, reconnects every 3 s while on.
/// UDP: listens on the port for the Pico's broadcast. Receiving broadcast on iOS needs
/// Apple's com.apple.developer.networking.multicast entitlement, so TCP is the default.
final class ReceiverClient {
    enum State: Equatable { case off, connecting, connected, failed(String) }

    var onLine: ((String) -> Void)?
    var onState: ((State) -> Void)?
    /// Bytes as they arrive (for Diagnostics).
    var onBytes: ((Int) -> Void)?

    private let queue = DispatchQueue(label: "receiver")
    private var connection: NWConnection?
    private var listener: NWListener?
    private var buffer = Data()
    private var wanted: (proto: RxProtocol, host: String, port: Int)?
    private var retry: DispatchWorkItem?
    private var browser: NWBrowser?

    /// iOS only lists an app under Settings > Privacy > Local Network (and only asks the
    /// person) after the app really touches the local network. A TCP attempt to 192.168.4.1
    /// while on another Wi-Fi, or with no Wi-Fi, doesn't count, so the app never showed up.
    /// A short Bonjour browse always counts, so iOS asks on first launch.
    private func askForLocalNetworkLocked() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_nmea-0183._tcp", domain: nil), using: .tcp)
        browser = b
        b.stateUpdateHandler = { _ in }
        b.browseResultsChangedHandler = { _, _ in }
        b.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.browser?.cancel()
        }
    }

    func start(proto: RxProtocol, host: String, port: Int) {
        queue.async {
            self.stopLocked()
            self.wanted = (proto, host, port)
            self.askForLocalNetworkLocked()
            self.connectLocked()
        }
    }

    func stop() {
        queue.async {
            self.wanted = nil
            self.stopLocked()
            self.report(.off)
        }
    }

    private func stopLocked() {
        retry?.cancel(); retry = nil
        connection?.cancel(); connection = nil
        listener?.cancel(); listener = nil
        buffer.removeAll()
    }

    private func report(_ s: State) {
        DispatchQueue.main.async { self.onState?(s) }
    }

    private func scheduleRetry() {
        guard wanted != nil else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.wanted != nil else { return }
            self.stopLocked()
            self.connectLocked()
        }
        retry = w
        queue.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func connectLocked() {
        guard let w = wanted, let port = NWEndpoint.Port(rawValue: UInt16(clamping: w.port)) else { return }
        report(.connecting)
        switch w.proto {
        case .tcp:
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 5
            tcp.enableKeepalive = true
            tcp.keepaliveIdle = 10
            tcp.keepaliveInterval = 5
            tcp.keepaliveCount = 3                 // hunter switched off: noticed in about 25 s
            let params = NWParameters(tls: nil, tcp: tcp)
            // The receiver is on its own Wi-Fi network. Keep it off cellular, but don't *require*
            // Wi-Fi: with a manual Wi-Fi address and the Router left blank (so cellular internet keeps
            // working), iOS treats that Wi-Fi as having no route out and a Wi-Fi-only connection can
            // sit waiting forever. The address's own subnet route still sends it over Wi-Fi.
            params.prohibitedInterfaceTypes = [.cellular]
            let c = NWConnection(host: NWEndpoint.Host(w.host), port: port, using: params)
            connection = c
            c.stateUpdateHandler = { [weak self] st in
                guard let self, self.connection === c else { return }
                switch st {
                case .ready: self.report(.connected); self.receiveTCP(c)
                case .failed(let e): self.lost(c, e.localizedDescription)
                case .waiting(let e):
                    // iOS reports a blocked Local Network permission as "Network is down" (error 50).
                    if c.currentPath?.unsatisfiedReason == .localNetworkDenied {
                        self.lost(c, "Allow Local Network in iPad Settings")
                    } else {
                        // Other waits can clear on their own (iOS still settling a manual Wi-Fi
                        // address): show why, and give it 8 s before starting over.
                        self.report(.failed("Waiting: " + e.localizedDescription))
                        self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                            guard let self, self.connection === c, c.state != .ready else { return }
                            self.lost(c, e.localizedDescription)
                        }
                    }
                default: break
                }
            }
            // Out of the hunter's Wi-Fi: iOS says so right away, long before TCP gives up.
            c.viabilityUpdateHandler = { [weak self] viable in
                if !viable, c.state == .ready { self?.lost(c, "Hunter Wi-Fi lost") }
            }
            c.start(queue: queue)
        case .udp:
            do {
                let params = NWParameters.udp
                params.allowLocalEndpointReuse = true
                let l = try NWListener(using: params, on: port)
                listener = l
                l.newConnectionHandler = { [weak self] c in
                    c.start(queue: self?.queue ?? .main)
                    self?.receiveUDP(c)
                }
                l.stateUpdateHandler = { [weak self] st in
                    switch st {
                    case .ready: self?.report(.connected)
                    case .failed(let e): self?.report(.failed(e.localizedDescription)); self?.scheduleRetry()
                    default: break
                    }
                }
                l.start(queue: queue)
            } catch {
                report(.failed(error.localizedDescription))
                scheduleRetry()
            }
        }
    }

    /// Ends a TCP connection once and tries again. A connection we closed ourselves (restart, stop) is
    /// ignored: its cancelled receive used to count as a drop and restarted the new connection every 3 s.
    private func lost(_ c: NWConnection, _ why: String) {
        guard connection === c else { return }
        connection = nil
        c.cancel()
        report(.failed(why))
        scheduleRetry()
    }

    private func receiveTCP(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, err in
            guard let self, self.connection === c else { return }
            if let data, !data.isEmpty { self.consume(data) }
            if done || err != nil {
                self.lost(c, err?.localizedDescription ?? "Receiver closed the connection")
                return
            }
            self.receiveTCP(c)
        }
    }

    private func receiveUDP(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, err in
            if let data { self?.consume(data + Data([10])) }
            if err == nil { self?.receiveUDP(c) }
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        let n = data.count
        DispatchQueue.main.async { self.onBytes?(n) }
        while let nl = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let lineData = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if let s = String(data: lineData, encoding: .ascii), !s.isEmpty {
                DispatchQueue.main.async { self.onLine?(s) }
            }
        }
        if buffer.count > 65536 { buffer.removeAll() }
    }
}
