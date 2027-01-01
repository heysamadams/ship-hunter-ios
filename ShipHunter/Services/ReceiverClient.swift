import Foundation
import Network

/// Connects to the Ship Hunter receiver (Pico + dAISy) and hands each NMEA line to `onLine`.
/// TCP (default): plain BSD socket client to host:port (works with a manual Wi-Fi address and no router), reconnects every 3 s while on.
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
    /// TCP socket (BSD). `sockGen` changes on every stop/restart so a finished socket thread
    /// can tell it's stale; `sockFD` is shared with that thread, guarded by `sockLock`.
    private var sockGen = 0
    private var sockFD: Int32 = -1
    private let sockLock = NSLock()
    /// The hunter says "$PSHOK" every 2 s, also with no ships around. Once it has, this long without anything means it
    /// has stopped: hang up and try again. On purpose longer than the 25 s after which keepalive (below) gives up on a lost Wi-Fi:
    /// a weak Wi-Fi is never cut any sooner because of this, it only catches a hunter that still answers but sends nothing.
    /// Hunters that never say it may be quiet for as long as they like.
    private static let silence = 30
    private static let alive = Data("$PSHOK".utf8)
    /// It went silent: a new connection only counts once something arrives, because a stuck hunter can still pick up.
    private var wentSilent = false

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
            if let w = self.wanted, w != (proto, host, port) { self.wentSilent = false }    // another hunter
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
        sockGen &+= 1
        closeSocket()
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
            // Plain BSD socket, like SEAiq. Network.framework waits for iOS to call the Wi-Fi
            // "ready", and with a manual address and the Router left blank (to keep cellular
            // internet) iOS never does: Settings just spins. The kernel still has the 192.168.4.x
            // route on Wi-Fi, so a plain socket connects straight away.
            sockGen &+= 1
            let gen = sockGen, host = w.host, tcpPort = UInt16(clamping: w.port), mustHear = wentSilent
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.runSocket(host: host, port: tcpPort, gen: gen, mustHear: mustHear)
            }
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

    private func closeSocket() {
        sockLock.lock()
        let fd = sockFD
        sockFD = -1
        sockLock.unlock()
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }   // shutdown wakes a blocked recv
    }

    /// Runs on a background thread: connect (5 s timeout), then read until the socket ends.
    private func runSocket(host: String, port: UInt16, gen: Int, mustHear: Bool) {
        func finish(_ why: String, silent: Bool = false) {
            queue.async {
                guard self.sockGen == gen else { return }   // we closed it ourselves (restart, stop)
                if silent { self.wentSilent = true }
                self.closeSocket()
                self.report(.failed(why))
                self.scheduleRetry()
            }
        }
        func errText(_ e: Int32) -> String {
            switch e {
            case EHOSTUNREACH, ENETUNREACH:
                return "No route to receiver. Join the Ship Hunter Wi-Fi and allow Local Network in \(Device.name) Settings"
            case ETIMEDOUT: return "Receiver not answering"
            case ECONNREFUSED: return "Receiver refused the connection"
            default: return String(cString: strerror(e))
            }
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &addr.sin_addr) != 1 {
            // A name instead of an address: look it up (IPv4).
            var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var res: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &res) == 0, let r = res, let sa = r.pointee.ai_addr else {
                finish("Can't find receiver \(host)"); return
            }
            sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { addr.sin_addr = $0.pointee.sin_addr }
            freeaddrinfo(r)
        }

        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { finish(errText(errno)); return }
        sockLock.lock()
        let stale = gen != sockGen
        if !stale { sockFD = fd }
        sockLock.unlock()
        if stale { close(fd); return }

        var on: Int32 = 1
        let isz = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, isz)
        setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, isz)
        var idle: Int32 = 10, intvl: Int32 = 5, cnt: Int32 = 3      // hunter switched off: noticed in about 25 s
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &idle, isz)
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &intvl, isz)
        setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &cnt, isz)

        // Non-blocking connect with a 5 s timeout.
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if rc != 0 {
            guard errno == EINPROGRESS else { finish(errText(errno)); return }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let n = poll(&pfd, 1, 5000)
            if n == 0 { finish("Receiver not answering"); return }
            if n < 0 { finish(errText(errno)); return }
            var soErr: Int32 = 0
            var len = isz
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
            if soErr != 0 { finish(errText(soErr)); return }
        }
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)

        func connected() { queue.async { if self.sockGen == gen { self.wentSilent = false; self.report(.connected) } } }
        func giveUp(after seconds: Int) {     // 0 = never
            var t = timeval(tv_sec: seconds, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        }
        var waiting = mustHear, saysAlive = false, tail = Data()
        if waiting { giveUp(after: Self.silence) } else { connected() }

        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if n > 0 {
                let d = Data(buf[0..<n])
                if waiting { waiting = false; giveUp(after: 0); connected() }
                if !saysAlive {
                    tail.append(d)
                    if tail.range(of: Self.alive) != nil { saysAlive = true; giveUp(after: Self.silence) }
                    tail = Data(tail.suffix(Self.alive.count - 1))    // it can arrive in two parts
                }
                queue.async { if self.sockGen == gen { self.consume(d) } }
            } else if n == 0 {
                finish("Receiver closed the connection"); return
            } else {
                if errno == EINTR { continue }
                if errno == EAGAIN { finish("Hunter stopped sending", silent: true); return }
                finish(errno == ETIMEDOUT ? "Hunter Wi-Fi lost" : errText(errno)); return
            }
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
