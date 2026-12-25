import Foundation
import Virtualization

public enum WireError: LocalizedError {
    case closed, tooLong, system(Int32)
    public var errorDescription: String? {
        if case .system(EAGAIN) = self { return "It took too long, so ciferOS gave up." }
        return "The connection to the machine broke off."
    }
}

/// One end of a byte stream: a socket into a machine, or any other connected descriptor.
/// It owns a private copy of the descriptor and closes it exactly once.
public final class Wire: @unchecked Sendable {
    public let fd: Int32
    private let lock = NSLock()
    private var open = true

    init(_ connection: VZVirtioSocketConnection) throws {
        let copy = dup(connection.fileDescriptor)
        connection.close()
        guard copy >= 0 else { throw WireError.system(errno) }
        fd = copy
        prepare()
    }

    public init(owning fd: Int32) { self.fd = fd; prepare() }

    private func prepare() {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        // Virtualization hands out non-blocking sockets. Every reader here has its own thread or timeout.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { close() }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        guard open else { return }
        open = false
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }

    /// Wakes any blocked reader without giving the descriptor number back yet.
    public func hangUp() {
        lock.lock(); defer { lock.unlock() }
        if open { shutdown(fd, SHUT_RDWR) }
    }

    public func finishWriting() { shutdown(fd, SHUT_WR) }

    public func setTimeout(_ seconds: Double) {
        var t = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1e6))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Returns 0 at the end of the stream.
    public func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        while true {
            let n = Darwin.read(fd, buffer.baseAddress, buffer.count)
            if n >= 0 { return n }
            if errno != EINTR { throw WireError.system(errno) }
        }
    }

    public func readSome(_ max: Int = 65536) throws -> Data {
        var d = Data(count: max)
        let n = try d.withUnsafeMutableBytes { try read(into: $0) }
        return d.prefix(n)
    }

    public func readExactly(_ count: Int) throws -> Data {
        var d = Data(count: count), got = 0
        while got < count {
            let n = try d.withUnsafeMutableBytes { try read(into: UnsafeMutableRawBufferPointer(rebasing: $0[got...])) }
            if n == 0 { throw WireError.closed }
            got += n
        }
        return d
    }

    /// One line without its ending. Reads byte by byte so nothing after the line is lost.
    public func readLine(max: Int = 1 << 20) throws -> String {
        var line = Data(), byte = [UInt8](repeating: 0, count: 1)
        while true {
            let n = try byte.withUnsafeMutableBytes { try read(into: $0) }
            if n == 0 { if line.isEmpty { throw WireError.closed }; break }
            if byte[0] == 10 { break }
            line.append(byte[0])
            if line.count > max { throw WireError.tooLong }
        }
        if line.last == 13 { line.removeLast() }
        return String(decoding: line, as: UTF8.self)
    }

    public func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n > 0 { sent += n } else if errno != EINTR { throw WireError.system(errno) }
            }
        }
    }

    public func write(_ text: String) throws { try write(Data(text.utf8)) }
}
