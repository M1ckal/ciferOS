import Foundation

/// Speaks to Tor's control socket inside the gateway. Only the Mac can reach it.
///
/// It asks for progress, bandwidth and circuits. It never subscribes to STREAM events, the ones that would
/// name the sites being visited. Circuits carry a label for the site they serve, and the browser makes
/// those up at random, so no name comes along with them either.
public final class TorControl: @unchecked Sendable {
    public enum Event {
        case bootstrap(percent: Int, summary: String)
        case bandwidth(down: Int, up: Int)
        case circuit(id: String, built: Bool, path: [String])
        case closed
    }
    public struct Refused: Error { public let reply: String }

    private let wire: Wire
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<[String], Error>] = []
    private var ended = false
    public let events: AsyncStream<Event>
    private let sink: AsyncStream<Event>.Continuation

    public init(_ wire: Wire) {
        self.wire = wire
        (events, sink) = AsyncStream.makeStream()
        Thread.detachNewThread { [self] in readLoop() }
    }

    public func close() { wire.hangUp() }

    public func begin() async throws {
        _ = try await ask("AUTHENTICATE")
        _ = try await ask("SETEVENTS STATUS_CLIENT BW CIRC")
        if let line = try await ask("GETINFO status/bootstrap-phase").first, let e = Self.bootstrap(line) { sink.yield(e) }
    }

    /// Sends one command and returns the lines of its answer without their codes.
    public func ask(_ command: String) async throws -> [String] {
        try await withCheckedThrowingContinuation { c in
            lock.lock()
            if ended { lock.unlock(); return c.resume(throwing: WireError.closed) }
            waiting.append(c)
            do { try wire.write(command + "\r\n") } catch {
                waiting.removeLast(); lock.unlock()
                return c.resume(throwing: error)
            }
            lock.unlock()
        }
    }

    /// Fresh circuits for everything from now on.
    public func newIdentity() async throws { _ = try await ask("SIGNAL NEWNYM") }

    public struct Hop: Equatable, Hashable { public let nickname: String; public let country: String? }

    /// Where a circuit goes, by country. Relay lists are public; the sites behind them are not asked for.
    public func hops(_ path: [String]) async -> [Hop] {
        var out: [Hop] = []
        for step in path {
            let id = step.split(whereSeparator: { $0 == "~" || $0 == "=" }).first.map(String.init) ?? step
            let name = step.split(whereSeparator: { $0 == "~" || $0 == "=" }).dropFirst().first.map(String.init) ?? "relay"
            var country: String?
            if let r = try? await ask("GETINFO ns/id/" + id.replacingOccurrences(of: "$", with: "")),
               let line = r.first(where: { $0.hasPrefix("r ") }) {
                let f = line.split(separator: " ")
                if f.count > 6, let c = try? await ask("GETINFO ip-to-country/\(f[6])").first?.split(separator: "=").last, c != "??" {
                    country = String(c).uppercased()
                }
            }
            out.append(Hop(nickname: name, country: country))
        }
        return out
    }

    private func readLoop() {
        var reply: [String] = []
        do {
            while true {
                let line = try wire.readLine()
                guard line.count >= 4 else { continue }
                let code = line.prefix(3), mark = line[line.index(line.startIndex, offsetBy: 3)]
                let text = String(line.dropFirst(4))
                if code == "650" { if let e = Self.event(text) { sink.yield(e) }; continue }
                if mark == "+" {
                    while true { let l = try wire.readLine(); if l == "." { break }; reply.append(l) }
                    continue
                }
                if mark == "-" { reply.append(text); continue }
                if text != "OK" { reply.append(text) }
                lock.lock()
                let c = waiting.isEmpty ? nil : waiting.removeFirst()
                lock.unlock()
                if code.first == "2" { c?.resume(returning: reply) } else { c?.resume(throwing: Refused(reply: text)) }
                reply = []
            }
        } catch {
            lock.lock()
            ended = true
            let left = waiting; waiting = []
            lock.unlock()
            left.forEach { $0.resume(throwing: WireError.closed) }
            sink.yield(.closed)
            sink.finish()
        }
    }

    static func field(_ name: String, in s: String) -> String? {
        guard let r = s.range(of: name + "=") else { return nil }
        let rest = s[r.upperBound...]
        if rest.first == "\"" { return rest.dropFirst().split(separator: "\"", omittingEmptySubsequences: false).first.map(String.init) }
        return rest.split(separator: " ").first.map(String.init)
    }

    static func bootstrap(_ s: String) -> Event? {
        guard s.contains("BOOTSTRAP"), let p = field("PROGRESS", in: s).flatMap(Int.init) else { return nil }
        return .bootstrap(percent: p, summary: field("SUMMARY", in: s) ?? "")
    }

    static func event(_ s: String) -> Event? {
        let f = s.split(separator: " ").map(String.init)
        switch f.first {
        case "STATUS_CLIENT": return bootstrap(s)
        case "BW": return f.count >= 3 ? .bandwidth(down: Int(f[1]) ?? 0, up: Int(f[2]) ?? 0) : nil
        case "CIRC":
            guard f.count >= 3 else { return nil }
            if f[2] == "CLOSED" || f[2] == "FAILED" { return .circuit(id: f[1], built: false, path: []) }
            // Only finished, three-hop circuits that carry ordinary traffic.
            guard f[2] == "BUILT", f.count > 3, f[3].hasPrefix("$"), s.contains("PURPOSE=GENERAL") || s.contains("PURPOSE=CONFLUX_LINKED"),
                  !s.contains("ONEHOP_TUNNEL") else { return nil }
            return .circuit(id: f[1], built: true, path: f[3].split(separator: ",").map(String.init))
        default: return nil
        }
    }
}
