import Foundation

/// Carries bytes between the desktop and the gateway. It is the only thing that connects them.
///
/// The desktop has no network card. An app inside it can open a wire to the Mac on two ports,
/// and each of those wires is joined here to Tor in the gateway. Nothing is parsed, logged or
/// kept: only the number of bytes is counted, for the traffic meter.
public final class Switchboard: @unchecked Sendable {
    private final class Side {
        let wire: Wire
        var pending = Data()      // bytes waiting to go out of this side
        var finished = false      // the other end of this side will send no more
        var shut = false          // we told this side no more is coming
        init(_ w: Wire) { wire = w }
    }
    private final class Pair {
        let desktop: Side, gateway: Side
        var closed = false
        init(_ d: Wire, _ g: Wire) { desktop = Side(d); gateway = Side(g) }
    }

    private let queue: Int32
    private let lock = NSLock()
    private var pairs: [Int32: Pair] = [:]
    private var isCut = false
    private var up: UInt64 = 0, down: UInt64 = 0
    private var scratch = [UInt8](repeating: 0, count: 128 * 1024)
    private static let highWater = 512 * 1024
    /// Each machine runs in a process of Apple's that may hold 256 open files, and it dies when it needs one more.
    /// A wire needs one, and two while it is being opened. So there are never more than this many, opening or open.
    public static let most = 104
    private var opening = 0

    public init() {
        queue = kqueue()
        let t = Thread { [weak self] in while let self, self.turn() {} }
        t.name = "ciferOS switchboard"
        t.qualityOfService = .userInitiated
        t.start()
    }

    public struct Traffic: Equatable {
        public var up: UInt64 = 0, down: UInt64 = 0, open = 0
        public init() {}
        init(up: UInt64, down: UInt64, open: Int) { self.up = up; self.down = down; self.open = open }
    }
    public var traffic: Traffic {
        lock.lock(); defer { lock.unlock() }
        return Traffic(up: up, down: down, open: pairs.count / 2)
    }

    /// Cuts every wire now and refuses new ones until it is restored.
    public var cut: Bool {
        get { lock.lock(); defer { lock.unlock() }; return isCut }
        set {
            lock.lock(); defer { lock.unlock() }
            isCut = newValue
            if newValue { Array(pairs.values).forEach(drop) }
        }
    }

    /// Takes a wire from the desktop and opens its other half, unless there are too many already or the line is cut.
    @MainActor
    public func carry(_ desktop: Wire, to gateway: () async throws -> Wire) async {
        guard reserve() else { return desktop.close() }
        if connecting < 16 { connecting += 1 } else { await withCheckedContinuation { next.append($0) } }
        let other = try? await gateway()
        if next.isEmpty { connecting -= 1 } else { next.removeFirst().resume() }
        release()
        if let other { join(desktop: desktop, gateway: other) } else { desktop.close() }
    }
    @MainActor private var connecting = 0
    @MainActor private var next: [CheckedContinuation<Void, Never>] = []
    private func reserve() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !isCut, pairs.count / 2 + opening < Self.most else { return false }
        opening += 1
        return true
    }
    private func release() { lock.lock(); opening -= 1; lock.unlock() }

    public func join(desktop: Wire, gateway: Wire) {
        lock.lock(); defer { lock.unlock() }
        guard !isCut, pairs.count < 2 * Self.most else { desktop.close(); gateway.close(); return }
        let p = Pair(desktop, gateway)
        for w in [desktop, gateway] {
            _ = fcntl(w.fd, F_SETFL, fcntl(w.fd, F_GETFL) | O_NONBLOCK)
            pairs[w.fd] = p
            watch(w.fd, EVFILT_READ, EV_ADD | EV_ENABLE)
            watch(w.fd, EVFILT_WRITE, EV_ADD | EV_DISABLE)
        }
    }

    private func watch(_ fd: Int32, _ filter: Int32, _ flags: Int32) {
        var e = kevent(ident: UInt(fd), filter: Int16(filter), flags: UInt16(flags), fflags: 0, data: 0, udata: nil)
        kevent(queue, &e, 1, nil, 0, nil)
    }

    private func turn() -> Bool {
        var events = Array(repeating: Darwin.kevent(), count: 64)
        let n = kevent(queue, nil, 0, &events, 64, nil)
        if n < 0 { return errno == EINTR }
        lock.lock(); defer { lock.unlock() }
        for e in events[0..<Int(n)] {
            let fd = Int32(e.ident)
            guard let p = pairs[fd], !p.closed else { continue }
            let mine = p.desktop.wire.fd == fd ? p.desktop : p.gateway
            let other = mine === p.desktop ? p.gateway : p.desktop
            if Int32(e.filter) == EVFILT_READ { take(p, from: mine, to: other) } else { flush(p, mine, source: other) }
        }
        return true
    }

    private func take(_ p: Pair, from: Side, to: Side) {
        let n = read(from.wire.fd, &scratch, scratch.count)
        if n > 0 {
            if from === p.desktop { up += UInt64(n) } else { down += UInt64(n) }
            to.pending.append(contentsOf: scratch[0..<n])
            flush(p, to, source: from)
        } else if n == 0 {
            from.finished = true
            watch(from.wire.fd, EVFILT_READ, EV_DELETE)
            flush(p, to, source: from)
        } else if errno != EAGAIN && errno != EINTR {
            drop(p)
        }
    }

    private func flush(_ p: Pair, _ side: Side, source: Side) {
        while !side.pending.isEmpty {
            let n = side.pending.withUnsafeBytes { write(side.wire.fd, $0.baseAddress, $0.count) }
            if n > 0 { side.pending.removeFirst(n); continue }
            if errno == EINTR { continue }
            if errno == EAGAIN { break }
            return drop(p)
        }
        if side.pending.isEmpty { side.pending = Data() }
        watch(side.wire.fd, EVFILT_WRITE, side.pending.isEmpty ? EV_DISABLE : EV_ENABLE)
        if !source.finished {
            // A slow reader stops the sender instead of filling the Mac's memory.
            watch(source.wire.fd, EVFILT_READ, side.pending.count > Self.highWater ? EV_DISABLE : EV_ENABLE)
        } else if side.pending.isEmpty && !side.shut {
            side.shut = true
            side.wire.finishWriting()
        }
        if p.desktop.shut && p.gateway.shut { drop(p) }
    }

    private func drop(_ p: Pair) {
        guard !p.closed else { return }
        p.closed = true
        for s in [p.desktop, p.gateway] { pairs[s.wire.fd] = nil; s.wire.close() }
    }
}
