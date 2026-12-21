import Foundation
import Network
import Compression

/// A small WebSocket client (RFC 6455) with permessage-deflate (RFC 7692), over Network.framework.
///
/// Why not URLSessionWebSocketTask: it doesn't offer permessage-deflate, so every AIS message arrived
/// uncompressed. Open Waters compresses with context takeover (each message against the ones before it),
/// which makes the feed several times smaller on cellular (measured 4.5x on /v1/stream, 2026-12-21).
///
/// Events arrive on the main queue. Frames from the client are masked, as the server requires.
final class DeflateSocket {
    enum Event {
        case open(compressed: Bool)
        case text(String)
        /// status: the HTTP status when the upgrade was refused (401, 429 ...), nil once it was open.
        case closed(status: Int?, reason: String)
    }

    var onEvent: ((Event) -> Void)?
    /// Bytes on the wire (handshake and frames, before inflating; TLS overhead not counted).
    var onWireBytes: ((Int) -> Void)?

    private let url: URL
    private let headers: [String: String]
    private let askDeflate: Bool
    private let queue = DispatchQueue(label: "cellsocket")
    private var conn: NWConnection?
    private var buf = Data()
    private var open = false
    private var done = false
    private var key = ""
    private var inflater: Inflater?
    private var fragment = Data()
    private var fragmentOp: UInt8 = 0
    private var fragmentCompressed = false

    init(url: URL, headers: [String: String], deflate: Bool) {
        self.url = url
        self.headers = headers
        self.askDeflate = deflate
    }

    func start() {
        guard let host = url.host else { return finish(nil, "Bad address") }
        let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 443))!
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 15
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: .init(), tcp: tcp))
        conn = c
        c.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready: self.handshake()
            case .failed(let e): self.finish(nil, e.localizedDescription)
            case .waiting(let e): self.finish(nil, e.localizedDescription)
            default: break
            }
        }
        c.start(queue: queue)
    }

    func cancel() {
        queue.async {
            guard !self.done else { return }
            self.done = true
            if self.open { self.sendFrame(op: 0x8, Data([0x03, 0xE9])) }   // 1001 going away
            self.conn?.cancel()
        }
    }

    func send(text: String) { queue.async { if self.open { self.sendFrame(op: 0x1, Data(text.utf8)) } } }
    func ping() { queue.async { if self.open { self.sendFrame(op: 0x9, Data()) } } }

    // MARK: - Handshake

    private func handshake() {
        var k = [UInt8](repeating: 0, count: 16)
        for i in k.indices { k[i] = UInt8.random(in: 0...255) }
        key = Data(k).base64EncodedString()
        var path = url.path.isEmpty ? "/" : url.path
        if let q = url.query { path += "?" + q }
        var req = "GET \(path) HTTP/1.1\r\nHost: \(url.host ?? "")\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        req += "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n"
        if askDeflate { req += "Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits\r\n" }
        for (h, v) in headers { req += "\(h): \(v)\r\n" }
        req += "\r\n"
        conn?.send(content: Data(req.utf8), completion: .contentProcessed { _ in })
        receive()
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, err in
            guard let self, !self.done else { return }
            if let data, !data.isEmpty {
                let n = data.count
                DispatchQueue.main.async { self.onWireBytes?(n) }
                self.buf.append(data)
                if !self.open { self.readResponse() }
                if self.open { self.readFrames() }
            }
            if self.done { return }
            if complete || err != nil { return self.finish(nil, err?.localizedDescription ?? "Server closed the connection") }
            self.receive()
        }
    }

    private func readResponse() {
        guard let end = buf.range(of: Data("\r\n\r\n".utf8)) else {
            if buf.count > 16384 { finish(nil, "Bad response from server") }
            return
        }
        let head = String(decoding: buf[buf.startIndex..<end.lowerBound], as: UTF8.self)
        buf.removeSubrange(buf.startIndex..<end.upperBound)
        let lines = head.components(separatedBy: "\r\n")
        let status = lines.first.flatMap { l -> Int? in
            let parts = l.split(separator: " ")
            return parts.count > 1 ? Int(parts[1]) : nil
        } ?? 0
        guard status == 101 else {
            // The body (if any) says why; it's short plain text.
            return finish(status, String(decoding: buf.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let ext = lines.first { $0.lowercased().hasPrefix("sec-websocket-extensions:") }?.lowercased() ?? ""
        if ext.contains("permessage-deflate") {
            inflater = Inflater()
            if inflater?.ready != true { return finish(nil, "Couldn't start decompression") }
        }
        open = true
        let compressed = inflater != nil
        DispatchQueue.main.async { self.onEvent?(.open(compressed: compressed)) }
    }

    // MARK: - Frames

    private func readFrames() {
        while !done {
            guard buf.count >= 2 else { return }
            let b = [UInt8](buf.prefix(14))
            let fin = b[0] & 0x80 != 0, rsv1 = b[0] & 0x40 != 0, op = b[0] & 0x0F
            var len = Int(b[1] & 0x7F), off = 2
            if len == 126 {
                guard b.count >= 4 else { return }
                len = Int(b[2]) << 8 | Int(b[3]); off = 4
            } else if len == 127 {
                guard b.count >= 10 else { return }
                len = 0
                for i in 2..<10 { len = len << 8 | Int(b[i]) }
                off = 10
            }
            if b[1] & 0x80 != 0 { off += 4 }   // servers don't mask, but skip a mask key if one is there
            guard len < 16 << 20 else { return finish(nil, "Frame too large") }
            guard buf.count >= off + len else { return }
            let payload = Data(buf[(buf.startIndex + off)..<(buf.startIndex + off + len)])
            buf.removeSubrange(buf.startIndex..<(buf.startIndex + off + len))
            buf = Data(buf)   // keep indices starting at 0

            switch op {
            case 0x9: sendFrame(op: 0xA, payload)                       // ping → pong
            case 0xA: break                                               // pong
            case 0x8:
                let reason = payload.count > 2 ? String(decoding: payload.dropFirst(2), as: UTF8.self) : "Server closed the stream"
                return finish(nil, reason)
            case 0x1, 0x2:
                fragment = payload; fragmentOp = op; fragmentCompressed = rsv1
                if fin { deliver() }
            case 0x0:
                fragment.append(payload)
                if fin { deliver() }
            default: break
            }
        }
    }

    private func deliver() {
        var msg = fragment
        fragment = Data()
        if fragmentCompressed {
            guard let inf = inflater, let out = inf.inflate(msg) else { return finish(nil, "Decompression failed") }
            msg = out
        }
        guard fragmentOp == 0x1 || fragmentOp == 0x2 else { return }
        let s = String(decoding: msg, as: UTF8.self)
        DispatchQueue.main.async { self.onEvent?(.text(s)) }
    }

    private func sendFrame(op: UInt8, _ payload: Data) {
        var f = Data([0x80 | op])
        let n = payload.count
        if n < 126 { f.append(0x80 | UInt8(n)) }
        else if n < 65536 { f.append(0x80 | 126); f.append(UInt8(n >> 8)); f.append(UInt8(n & 0xFF)) }
        else { f.append(0x80 | 127); for i in (0..<8).reversed() { f.append(UInt8((n >> (i * 8)) & 0xFF)) } }
        var mask = [UInt8](repeating: 0, count: 4)
        for i in 0..<4 { mask[i] = UInt8.random(in: 0...255) }
        f.append(contentsOf: mask)
        var i = 0
        for byte in payload { f.append(byte ^ mask[i & 3]); i += 1 }
        conn?.send(content: f, completion: .contentProcessed { _ in })
    }

    private func finish(_ status: Int?, _ reason: String) {
        guard !done else { return }
        done = true
        conn?.cancel()
        DispatchQueue.main.async { self.onEvent?(.closed(status: status, reason: reason)) }
    }
}

/// Raw DEFLATE (RFC 1951) inflater that keeps its window between messages, for permessage-deflate with
/// context takeover. Apple's COMPRESSION_ZLIB is raw deflate without the zlib header, as RFC 7692 needs.
private final class Inflater {
    private let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    private let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
    private(set) var ready = false

    init() {
        ready = compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
    }

    deinit {
        if ready { compression_stream_destroy(stream) }
        stream.deallocate()
        dst.deallocate()
    }

    /// One message: its compressed bytes, with the 00 00 FF FF tail that the sender stripped put back.
    func inflate(_ input: Data) -> Data? {
        guard ready else { return nil }
        var src = input
        src.append(contentsOf: [0x00, 0x00, 0xFF, 0xFF])
        var out = Data()
        let ok: Bool = src.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = raw.count
            while true {
                stream.pointee.dst_ptr = dst
                stream.pointee.dst_size = 65536
                let st = compression_stream_process(stream, 0)
                if st == COMPRESSION_STATUS_ERROR { return false }
                let got = 65536 - stream.pointee.dst_size
                if got > 0 { out.append(dst, count: got) }
                if st == COMPRESSION_STATUS_END { return true }
                // Done when all input is used and the output buffer wasn't filled.
                if stream.pointee.src_size == 0 && stream.pointee.dst_size > 0 { return true }
            }
        }
        return ok ? out : nil
    }
}
