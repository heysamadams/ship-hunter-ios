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

    private let queue = DispatchQueue(label: "receiver")
    private var connection: NWConnection?
    private var udpSource: DispatchSourceRead?
    private var udpHeard = false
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
        udpSource?.cancel(); udpSource = nil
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
            let params = NWParameters(tls: nil, tcp: tcp)
            params.requiredInterfaceType = .wifi   // the receiver is on its own Wi-Fi network
            let c = NWConnection(host: NWEndpoint.Host(w.host), port: port, using: params)
            connection = c
            c.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                switch st {
                case .ready: self.report(.connected); self.receiveTCP(c)
                case .failed(let e): self.report(.failed(e.localizedDescription)); self.scheduleRetry()
                case .waiting(let e):
                    // iOS reports a blocked Local Network permission as "Network is down" (error 50).
                    let denied = c.currentPath?.unsatisfiedReason == .localNetworkDenied
                    self.report(.failed(denied ? "Allow Local Network in iPad Settings" : e.localizedDescription))
                    self.scheduleRetry()
                default: break
                }
            }
            c.start(queue: queue)
        case .udp:
            // The Pico broadcasts each sentence to 192.168.4.255:10110. iOS only delivers
            // broadcast packets to apps with Apple's multicast entitlement, and Network.framework
            // listeners don't receive broadcasts, so this uses a plain BSD socket.
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { report(.failed("Can't open UDP socket")); scheduleRetry(); return }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(w.port).bigEndian)
            addr.sin_addr = in_addr(s_addr: INADDR_ANY)
            let ok = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
            guard ok else {
                close(fd)
                report(.failed("Port \(w.port) is busy (\(String(cString: strerror(errno))))"))
                scheduleRetry(); return
            }
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            src.setEventHandler { [weak self] in
                var buf = [UInt8](repeating: 0, count: 2048)
                let n = recv(fd, &buf, buf.count, 0)
                guard let self, n > 0 else { return }
                if !self.udpHeard { self.udpHeard = true; self.report(.connected) }
                self.consume(Data(buf[0..<n]) + Data([10]))
            }
            src.setCancelHandler { close(fd) }
            udpSource = src
            udpHeard = false
            src.resume()
            report(.connecting)   // shows Connected once the first packet arrives
        }
    }

    private func receiveTCP(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, err in
            guard let self else { return }
            if let data, !data.isEmpty { self.consume(data) }
            if done || err != nil {
                self.report(.failed(err?.localizedDescription ?? "Receiver closed the connection"))
                self.scheduleRetry()
                return
            }
            self.receiveTCP(c)
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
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
