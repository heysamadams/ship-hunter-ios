import Foundation

/// Gets ships from the Ship Hunter over UDP without Apple's multicast permission.
/// iOS holds back broadcasts from apps without that permission, but not UDP sent to this iPad alone (Apple TN3179).
/// So the app says hello to the hunter every 2 seconds, and the hunter sends its own copy of every sentence back.
/// The hunter answers each hello, also when no ships are around, so a quiet area can be told from a lost hunter.
/// Plain BSD socket for the same reason as TCP in `ReceiverClient`: with a manual Wi-Fi address and no router,
/// iOS never calls the Wi-Fi ready and Network.framework would keep waiting.
final class HunterSignIn {
    enum Event {
        case answered           // signed in
        case lost               // nothing from the hunter for `lostAfter`; it keeps trying
        case data(Data)         // one sentence
    }

    private static let hello = Array("SHIPHUNTER HELLO".utf8)
    private static let bye = Array("SHIPHUNTER BYE".utf8)
    private static let ok = Array("SHIPHUNTER OK".utf8)
    private static let helloEvery: TimeInterval = 2
    private static let helloEverySigningIn: TimeInterval = 0.5
    private static let lostAfter: TimeInterval = 7          // three missed answers
    private static let newSocketAfter: TimeInterval = 4     // while signing in: picks up a new Wi-Fi address

    private let host: String
    private let port: UInt16
    private let onEvent: (HunterSignIn, Event) -> Void      // called on the sign-in's own thread
    private let lock = NSLock()
    private var stopped = false

    init(host: String, port: UInt16, onEvent: @escaping (HunterSignIn, Event) -> Void) {
        self.host = host
        self.port = port
        self.onEvent = onEvent
    }

    func start() {
        let t = Thread { [self] in run() }
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Signs out, so the hunter stops sending right away. Takes effect within 0.2 s.
    func stop() {
        lock.lock(); stopped = true; lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    private func run() {
        var fd: Int32 = -1
        var signedIn = false
        var opened: TimeInterval = 0, nextHello: TimeInterval = 0, lastHeard: TimeInterval = 0
        var buf = [UInt8](repeating: 0, count: 2048)

        func hangUp() {
            guard fd >= 0 else { return }
            _ = send(fd, Self.bye, Self.bye.count, 0)
            close(fd)
            fd = -1
        }

        while !isStopped {
            var now = ProcessInfo.processInfo.systemUptime
            var broken = false
            if fd < 0 {
                fd = openSocket()
                opened = now
                nextHello = now
                broken = fd < 0             // not on the Wi-Fi
            }
            if !broken, now >= nextHello {
                nextHello = now + (signedIn ? Self.helloEvery : Self.helloEverySigningIn)
                if send(fd, Self.hello, Self.hello.count, 0) < 0 { broken = !Self.harmless(errno) }
            }

            if !broken {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&p, 1, 200)
            }
            while !broken, !isStopped {
                let n = recv(fd, &buf, buf.count, 0)
                if n < 0 { broken = !Self.harmless(errno) }
                guard n > 0 else { break }
                lastHeard = ProcessInfo.processInfo.systemUptime
                if buf[0..<n].starts(with: Self.ok) {
                    if !signedIn { signedIn = true; nextHello = lastHeard + Self.helloEvery; onEvent(self, .answered) }
                } else if signedIn {
                    onEvent(self, .data(Data(buf[0..<n])))
                }
            }

            if broken {                     // left the Wi-Fi, or the iPad's address changed: start a new socket
                hangUp()
                Thread.sleep(forTimeInterval: 0.5)
            }
            now = ProcessInfo.processInfo.systemUptime
            if signedIn, now - lastHeard > Self.lostAfter {
                signedIn = false
                hangUp()
                onEvent(self, .lost)
            } else if !signedIn, now - opened > Self.newSocketAfter {
                hangUp()
            }
        }
        hangUp()
    }

    /// Nothing waiting, a full send queue, or a hunter without sign-in saying no: the next hello makes up for it.
    private static func harmless(_ e: Int32) -> Bool { [EAGAIN, EINTR, ENOBUFS, ECONNREFUSED].contains(e) }

    /// A UDP socket that only exchanges messages with the hunter, or -1.
    private func openSocket() -> Int32 {
        guard var addr = ReceiverClient.address(host, port) else { return -1 }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return -1 }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard rc == 0 else { close(fd); return -1 }
        return fd
    }
}
