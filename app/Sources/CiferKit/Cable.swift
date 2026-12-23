import Foundation

/// A virtual Ethernet cable between two machines that keeps a copy of every frame. Used by the tests
/// to prove what the gateway sends, on the wire itself, instead of asking the gateway.
public final class TappedCable: @unchecked Sendable {
    public let left: FileHandle, right: FileHandle
    private let lock = NSLock()
    private var log: [(fromLeft: Bool, frame: Data)] = []
    private var fds: [Int32] = []
    private let recording: Bool

    /// Tests record every frame. The app's own development runs do not need to.
    public init(record: Bool = true) {
        recording = record
        func pair() -> (Int32, Int32) {
            var p: [Int32] = [0, 0]
            precondition(socketpair(AF_UNIX, SOCK_DGRAM, 0, &p) == 0)
            for fd in p {
                var send = 1 << 20, receive = 4 << 20
                setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &send, socklen_t(MemoryLayout<Int>.size))
                setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &receive, socklen_t(MemoryLayout<Int>.size))
            }
            return (p[0], p[1])
        }
        let a = pair(), b = pair()
        left = FileHandle(fileDescriptor: a.0, closeOnDealloc: true)
        right = FileHandle(fileDescriptor: b.0, closeOnDealloc: true)
        fds = [a.1, b.1]
        for (from, to, isLeft) in [(a.1, b.1, true), (b.1, a.1, false)] {
            Thread.detachNewThread { [weak self] in
                var buffer = [UInt8](repeating: 0, count: 65536)
                while true {
                    let n = read(from, &buffer, buffer.count)
                    if n <= 0 { if n < 0 && errno == EINTR { continue }; return }
                    self?.keep(isLeft, Data(buffer[0..<n]))
                    _ = write(to, buffer, n)
                }
            }
        }
    }

    private func keep(_ left: Bool, _ frame: Data) { guard recording else { return }; lock.lock(); log.append((left, frame)); lock.unlock() }

    public func frames(fromLeft: Bool) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        return log.filter { $0.fromLeft == fromLeft }.map(\.frame)
    }

    /// A short description of a frame: "arp", "dhcp", "tcp 198.51.100.21:5000", "udp 1.1.1.1:53", "ipv6"...
    public static func describe(_ f: Data) -> String {
        let b = [UInt8](f)
        guard b.count >= 14 else { return "runt" }
        switch (b[12], b[13]) {
        case (0x08, 0x06): return "arp"
        case (0x86, 0xdd): return "ipv6"
        case (0x08, 0x00):
            guard b.count >= 34 else { return "runt" }
            let h = 14 + Int(b[14] & 15) * 4, to = b[30...33].map(String.init).joined(separator: ".")
            guard b.count >= h + 4 else { return "ip \(b[23]) \(to)" }
            let port = Int(b[h + 2]) << 8 | Int(b[h + 3])
            switch b[23] {
            case 1: return "icmp \(to)"
            case 6: return "tcp \(to):\(port)"
            case 17: return port == 67 ? "dhcp" : "udp \(to):\(port)"
            default: return "ip \(b[23]) \(to)"
            }
        default: return "ether \(b[12]) \(b[13])"
        }
    }
}
