import Foundation
import Network
import Security

/// One request to one server, over a wire that Tor already carried there.
///
/// The Mac takes no part in it: it never looks the server's name up, never opens a connection to
/// it, and never asks a certificate authority about it. All it sees is a socket file that only
/// this user can open, for as long as one request takes. TLS runs from this app to the server, so
/// neither the gateway nor any relay can read along.
public enum TorLine {
    public struct Answer { public let status: Int, headers: [String: String], body: Data }
    public enum Failure: LocalizedError {
        case unreachable, untrusted, garbled, tooLarge, slow
        public var errorDescription: String? {
            switch self {
            case .unreachable: "The server could not be reached through Tor."
            case .untrusted: "Something on the way pretended to be the server. Nothing was sent."
            case .garbled: "The server's answer made no sense."
            case .tooLarge: "The server's answer was too large."
            case .slow: "The server took too long to answer."
            }
        }
    }

    public struct Request {
        public var method = "GET", path = "/", headers: [(String, String)] = [], body: Data?
        public var limit = 4 << 20, patience = 90.0
        public init(_ method: String, _ path: String, headers: [(String, String)] = [], body: Data? = nil, limit: Int = 4 << 20, patience: Double = 90) {
            self.method = method; self.path = path; self.headers = headers; self.body = body; self.limit = limit; self.patience = patience
        }
    }

    /// `anchors` is empty in the app: the Mac's own list of authorities decides. Tests add their own.
    public static func send(_ r: Request, host: String, over wire: Wire, tls: Bool = true, anchors: [SecCertificate] = [],
                            progress: ((Int, Int) -> Void)? = nil) async throws -> Answer {
        let relay = try Relay(wire)
        defer { relay.close() }
        let trust = Verdict()
        let c = NWConnection(to: .unix(path: relay.path), using: parameters(host, tls: tls, anchors: anchors, verdict: trust))
        let queue = DispatchQueue(label: "ciferOS line")
        defer { c.cancel() }
        let clock = Clock(r.patience) { c.cancel() }
        defer { clock.stop() }
        do {
            try await ready(c, queue)
            var head = "\(r.method) \(r.path) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\nUser-Agent: ciferOS\r\n"
            for (k, v) in r.headers { head += "\(k): \(v)\r\n" }
            if r.body != nil || r.method != "GET" { head += "Content-Length: \(r.body?.count ?? 0)\r\n" }
            try await give(c, Data((head + "\r\n").utf8))
            if let body = r.body {
                var at = 0
                while at < body.count {
                    let end = min(body.count, at + 1 << 17)
                    try await give(c, body.subdata(in: (body.startIndex + at)..<(body.startIndex + end)))
                    at = end
                    progress?(at, body.count)
                    clock.restart()
                }
            }
            return try await answer(c, limit: r.limit, headOnly: r.method == "HEAD", clock: clock, progress: r.body == nil ? progress : nil)
        } catch let f as Failure { throw f } catch {
            throw trust.refused ? Failure.untrusted : clock.fired ? .slow : .unreachable
        }
    }

    // MARK: - TLS

    private final class Verdict: @unchecked Sendable { var refused = false }

    private static func parameters(_ host: String, tls: Bool, anchors: [SecCertificate], verdict: Verdict) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        guard tls else { return NWParameters(tls: nil, tcp: tcp) }
        let o = NWProtocolTLS.Options(), s = o.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(s, .TLSv13)
        sec_protocol_options_set_tls_server_name(s, host)
        sec_protocol_options_add_tls_application_protocol(s, "http/1.1")
        sec_protocol_options_set_tls_resumption_enabled(s, false)
        sec_protocol_options_set_verify_block(s, { _, trust, done in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(t, SecPolicyCreateSSL(true, host as CFString))
            // Without this line macOS could contact the certificate's issuer directly, outside Tor.
            SecTrustSetNetworkFetchAllowed(t, false)
            if !anchors.isEmpty { SecTrustSetAnchorCertificates(t, anchors as CFArray); SecTrustSetAnchorCertificatesOnly(t, true) }
            let ok = SecTrustEvaluateWithError(t, nil)
            verdict.refused = !ok
            done(ok)
        }, DispatchQueue(label: "ciferOS trust"))
        return NWParameters(tls: o, tcp: tcp)
    }

    private static func ready(_ c: NWConnection, _ q: DispatchQueue) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            let once = Once(k)      // the connection reports several states, a continuation takes one
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: once.finish(nil)
                case .waiting(let e), .failed(let e): once.finish(e)
                case .cancelled: once.finish(Failure.unreachable)
                default: break
                }
            }
            c.start(queue: q)
        }
    }
    /// Used only on the connection's own queue.
    private final class Once: @unchecked Sendable {
        private var k: CheckedContinuation<Void, Error>?
        init(_ k: CheckedContinuation<Void, Error>) { self.k = k }
        func finish(_ e: Error?) { if let e { k?.resume(throwing: e) } else { k?.resume() }; k = nil }
    }

    // MARK: - HTTP, as little of it as possible

    private static func give(_ c: NWConnection, _ d: Data) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
        }
    }

    private static func take(_ c: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { k in
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { d, _, end, e in
                if let d, !d.isEmpty { k.resume(returning: d) } else if end { k.resume(returning: nil) } else { k.resume(throwing: e ?? .posix(.ECONNRESET)) }
            }
        }
    }

    private static func answer(_ c: NWConnection, limit: Int, headOnly: Bool, clock: Clock, progress: ((Int, Int) -> Void)?) async throws -> Answer {
        var got = Data()
        func more() async throws -> Bool { guard let d = try await take(c) else { return false }; got.append(d); clock.restart(); return true }
        let gap = Data("\r\n\r\n".utf8)
        while got.range(of: gap) == nil { guard got.count < 1 << 16, try await more() else { throw Failure.garbled } }
        let cut = got.range(of: gap)!
        let lines = String(decoding: got[..<cut.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let status = Int(first[1]), (200..<600).contains(status) else { throw Failure.garbled }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { throw Failure.garbled }
            headers[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        got = Data(got[cut.upperBound...])
        if headOnly || status == 204 || status == 304 { return Answer(status: status, headers: headers, body: Data()) }

        if headers["transfer-encoding"]?.lowercased() == "chunked" {
            var body = Data()
            while true {
                while got.range(of: Data("\r\n".utf8)) == nil { guard got.count < 1 << 20, try await more() else { throw Failure.garbled } }
                let end = got.range(of: Data("\r\n".utf8))!
                let size = String(decoding: got[..<end.lowerBound], as: UTF8.self).split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                guard let n = Int(size, radix: 16), n >= 0 else { throw Failure.garbled }
                guard body.count + n <= limit else { throw Failure.tooLarge }
                got = Data(got[end.upperBound...])
                if n == 0 { return Answer(status: status, headers: headers, body: body) }
                while got.count < n + 2 { guard try await more() else { throw Failure.garbled } }
                body.append(got.prefix(n))
                got = Data(got.dropFirst(n + 2))
                progress?(body.count, body.count)
            }
        }
        if let l = headers["content-length"] {
            guard let n = Int(l), n >= 0 else { throw Failure.garbled }
            guard n <= limit else { throw Failure.tooLarge }
            while got.count < n { guard try await more() else { throw Failure.garbled }; progress?(min(got.count, n), n) }
            return Answer(status: status, headers: headers, body: got.prefix(n))
        }
        while try await more() { guard got.count <= limit else { throw Failure.tooLarge } }
        return Answer(status: status, headers: headers, body: got)
    }

    /// Fires when nothing has moved for a while.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock(), seconds: Double, bell: () -> Void
        private var due: Date, on = true
        private(set) var fired = false
        init(_ s: Double, _ bell: @escaping () -> Void) {
            seconds = s; self.bell = bell; due = Date().addingTimeInterval(s)
            Task.detached { [weak self] in
                while let self, self.look() { try? await Task.sleep(for: .milliseconds(500)) }
            }
        }
        private func look() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard on else { return false }
            if Date() > due { on = false; fired = true; bell(); return false }
            return true
        }
        func restart() { lock.lock(); due = Date().addingTimeInterval(seconds); lock.unlock() }
        func stop() { lock.lock(); on = false; lock.unlock() }
    }

    /// A socket file that leads into a wire. Network.framework cannot speak TLS over a socket it
    /// is handed, but it can open a file. It exists for a moment, in this user's private folder.
    final class Relay: @unchecked Sendable {
        let path: String
        private let wire: Wire, listener: Int32
        private let folder: URL
        init(_ wire: Wire) throws {
            self.wire = wire
            wire.setTimeout(0)
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString.prefix(8).lowercased())
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            path = folder.appendingPathComponent("s").path
            listener = socket(AF_UNIX, SOCK_STREAM, 0)
            var a = sockaddr_un()
            a.sun_family = sa_family_t(AF_UNIX)
            guard listener >= 0, path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { throw WireError.system(errno) }
            withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
            let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            guard bound == 0, listen(listener, 1) == 0 else { let e = errno; Darwin.close(listener); throw WireError.system(e) }
            Thread.detachNewThread { [self] in
                let fd = accept(listener, nil, nil)
                try? FileManager.default.removeItem(at: folder)
                guard fd >= 0 else { return }
                let near = Wire(owning: fd)
                Thread.detachNewThread { Self.pump(near, wire) }
                Self.pump(wire, near)
            }
        }
        private static func pump(_ from: Wire, _ to: Wire) {
            var buffer = [UInt8](repeating: 0, count: 1 << 17)
            while let n = try? buffer.withUnsafeMutableBytes({ try from.read(into: $0) }), n > 0 {
                guard (try? to.write(Data(buffer.prefix(n)))) != nil else { break }
            }
            to.finishWriting()
            from.hangUp()
        }
        func close() {
            shutdown(listener, SHUT_RDWR); Darwin.close(listener)
            wire.hangUp()
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

extension Wire {
    /// Asks a Tor door for a connection. The name goes to Tor as a name: it is looked up at the far end.
    /// `lane` keeps circuits apart: two different lanes never share one.
    public func socks(to host: String, port: UInt16, lane: String) throws {
        setTimeout(60)
        let user = Data(lane.utf8.prefix(255))
        try write(Data([5, 1, 2]))
        guard try readExactly(2) == Data([5, 2]) else { throw WireError.closed }
        try write(Data([1, UInt8(user.count)]) + user + Data([1, 48]))
        guard try readExactly(2).last == 0 else { throw WireError.closed }
        try write(Data([5, 1, 0, 3, UInt8(host.utf8.count)]) + Data(host.utf8) + Data([UInt8(port >> 8), UInt8(port & 255)]))
        let r = try readExactly(4)
        guard r[1] == 0 else { throw WireError.system(Int32(r[1])) }
        switch r[3] { case 1: _ = try readExactly(6); case 4: _ = try readExactly(18); case 3: _ = try readExactly(Int(readExactly(1)[0]) + 2); default: throw WireError.closed }
        setTimeout(0)
    }

    /// Only for tests: a plain connection to this Mac itself.
    public static func loopback(_ port: UInt16) throws -> Wire {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { let e = errno; Darwin.close(fd); throw WireError.system(e) }
        return Wire(owning: fd)
    }
}

extension Gateway {
    /// A wire to a server on the open internet, through Tor's third door, which only the Mac can use.
    public func dial(_ host: String, port: UInt16 = 443) async throws -> Wire {
        let w = try await machine.connect(Port.vault)
        return try await Task.detached { do { try w.socks(to: host, port: port, lane: "vault"); return w } catch { w.close(); throw TorLine.Failure.unreachable } }.value
    }
}
