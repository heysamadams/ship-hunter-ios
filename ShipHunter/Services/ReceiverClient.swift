import Foundation
import Network

/// Connects to the Ship Hunter receiver (Pico + dAISy) and hands each NMEA line to `onLine`.
/// UDP (default): signs in to the hunter and gets its own copy of every sentence, see `HunterSignIn`. The hunter never waits
/// for an iPad this way, so one lost iPad can't hold up the others. A hunter that doesn't answer the sign-in (an older
/// program, or the Raspberry Pi) is used over TCP, and the app goes back to UDP by itself as soon as it's answered.
/// TCP: plain BSD socket client to host:port (works with a manual Wi-Fi address and no router), reconnects every 3 s while on.
final class ReceiverClient {
    enum State: Equatable {
        case off, connecting, connected(RxProtocol), failed(String)
        var isConnected: Bool { if case .connected = self { true } else { false } }
    }

    var onLine: ((String) -> Void)?
    var onState: ((State) -> Void)?
    /// Bytes as they arrive (for Diagnostics).
    var onBytes: ((Int) -> Void)?

    private let queue = DispatchQueue(label: "receiver")
    private var signIn: HunterSignIn?
    private var signedIn = false
    private var buffer = Data()
    private var wanted: (proto: RxProtocol, host: String, port: Int)?
    private var retry: DispatchWorkItem?
    private var browser: NWBrowser?
    /// TCP socket (BSD). `sockGen` changes on every stop/restart so a finished socket thread
    /// can tell it's stale; `sockFD` is shared with that thread, guarded by `sockLock`.
    private var sockGen = 0
    private var sockFD: Int32 = -1
    private let sockLock = NSLock()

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
        signIn?.stop(); signIn = nil
        signedIn = false
        hangUpTCPLocked()
    }

    private func hangUpTCPLocked() {
        sockGen &+= 1
        closeSocket()
        buffer.removeAll()
    }

    private func report(_ s: State) {
        DispatchQueue.main.async { self.onState?(s) }
    }

    /// Tries TCP again in 3 s. A running UDP sign-in carries on by itself.
    private func scheduleRetry() {
        guard wanted != nil else { return }
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.wanted != nil, !self.signedIn else { return }
            self.hangUpTCPLocked()
            self.connectTCPLocked()
        }
        retry = w
        queue.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func connectLocked() {
        guard let w = wanted else { return }
        report(.connecting)
        guard w.proto == .udp else { connectTCPLocked(); return }
        let s = HunterSignIn(host: w.host, port: UInt16(clamping: w.port)) { [weak self] from, event in
            self?.queue.async { [weak self] in
                guard let self, self.signIn === from else { return }    // stopped or restarted meanwhile
                self.signInLocked(event)
            }
        }
        signIn = s
        s.start()
        scheduleRetry()     // no answer in 3 s: try TCP as well
    }

    private func signInLocked(_ event: HunterSignIn.Event) {
        switch event {
        case .answered:
            signedIn = true
            retry?.cancel(); retry = nil
            hangUpTCPLocked()
            report(.connected(.udp))
        case .lost:
            signedIn = false
            report(.failed("Receiver not answering"))
            scheduleRetry()
        case .data(let d):
            consume(d)
        }
    }

    private func connectTCPLocked() {
        guard let w = wanted else { return }
        if w.proto == .tcp { report(.connecting) }
        // Plain BSD socket, like SEAiq. Network.framework waits for iOS to call the Wi-Fi
        // "ready", and with a manual address and the Router left blank (to keep cellular
        // internet) iOS never does: Settings just spins. The kernel still has the 192.168.4.x
        // route on Wi-Fi, so a plain socket connects straight away.
        sockGen &+= 1
        let gen = sockGen, host = w.host, tcpPort = UInt16(clamping: w.port)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runSocket(host: host, port: tcpPort, gen: gen)
        }
    }

    /// The IPv4 address for a host, or nil if a name can't be found.
    static func address(_ host: String, _ port: UInt16) -> sockaddr_in? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &addr.sin_addr) != 1 {
            // A name instead of an address: look it up (IPv4).
            var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var res: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &res) == 0, let r = res, let sa = r.pointee.ai_addr else { return nil }
            sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { addr.sin_addr = $0.pointee.sin_addr }
            freeaddrinfo(r)
        }
        return addr
    }

    private func closeSocket() {
        sockLock.lock()
        let fd = sockFD
        sockFD = -1
        sockLock.unlock()
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }   // shutdown wakes a blocked recv
    }

    /// Runs on a background thread: connect (5 s timeout), then read until the socket ends.
    private func runSocket(host: String, port: UInt16, gen: Int) {
        func finish(_ why: String) {
            queue.async {
                guard self.sockGen == gen else { return }   // we closed it ourselves (restart, stop)
                self.closeSocket()
                self.report(.failed(why))
                self.scheduleRetry()
            }
        }
        func errText(_ e: Int32) -> String {
            switch e {
            case EHOSTUNREACH, ENETUNREACH:
                return "No route to receiver. Join the Ship Hunter Wi-Fi and allow Local Network in iPad Settings"
            case ETIMEDOUT: return "Receiver not answering"
            case ECONNREFUSED: return "Receiver refused the connection"
            default: return String(cString: strerror(e))
            }
        }

        guard var addr = Self.address(host, port) else { finish("Can't find receiver \(host)"); return }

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

        queue.async { if self.sockGen == gen { self.report(.connected(.tcp)) } }

        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if n > 0 {
                let d = Data(buf[0..<n])
                queue.async { if self.sockGen == gen { self.consume(d) } }
            } else if n == 0 {
                finish("Receiver closed the connection"); return
            } else {
                if errno == EINTR { continue }
                finish(errno == ETIMEDOUT ? "Hunter Wi-Fi lost" : errText(errno)); return
            }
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
