import Foundation

/// Where the system's files are. The app ships them inside itself; the tests point elsewhere.
public struct SystemFiles {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }
    public var kernel: URL { folder.appendingPathComponent("kernel") }
    public var gateway: URL { folder.appendingPathComponent("gateway.img") }
    public var desktop: URL { folder.appendingPathComponent("desktop.img") }
    /// Debian, exactly as Debian signs it, minus what is never used.
    public var debian: URL { folder.appendingPathComponent("debian.squashfs") }
    /// Everything ciferOS adds to it: a few scripts, the browser's settings, two fonts, one picture.
    public var cifer: URL { folder.appendingPathComponent("cifer.squashfs") }
}

/// How the gateway reaches Tor. It does nothing at all until it is given one of these.
public enum Route: Equatable, Codable {
    case direct
    case bridges([String])
}

/// Bridge lines the way people get them: in a mail, on a website, from a friend.
public enum Bridges {
    private static let letters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.:/_=,+?%~&@ []-".unicodeScalars)

    /// The lines without their decoration, and the first one that cannot be a bridge.
    public static func read(_ text: String) -> (lines: [String], strange: String?) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { l in ["bridge ", "vanilla "].reduce(l) { $0.lowercased().hasPrefix($1) ? $0.dropFirst($1.count).trimmingCharacters(in: .whitespaces) : $0 } }
        return (lines, lines.first { l in
            !l.unicodeScalars.allSatisfy(letters.contains) ||
                l.wholeMatch(of: #/((obfs4|snowflake|webtunnel|meek_lite) )?(\d{1,3}(\.\d{1,3}){3}|\[[0-9a-fA-F:]+\]):\d{1,5}( [0-9A-Fa-f]{40})?( .*)?/#) == nil
        })
    }
}

/// The machine between your apps and the world. 256 MB of memory, no disk, no screen.
@MainActor
public final class Gateway {
    public enum Port { public static let apps: UInt32 = 9050, browser: UInt32 = 9150, vault: UInt32 = 9250;
                       public static let control: UInt32 = 9051; static let orders: UInt32 = 9000, memoryIn: UInt32 = 9001, memoryOut: UInt32 = 9002 }
    public struct Refused: Error { public let order: String }

    public let machine: Machine
    private var orders: Wire?

    static let hardening = "quiet loglevel=1 ipv6.disable=1 init_on_alloc=1 init_on_free=1 slab_nomerge page_alloc.shuffle=1 randomize_kstack_offset=on panic=-1"

    public init(_ files: SystemFiles, network: MachineSpec.Network = .nat, testnet: Bool = false, console: FileHandle? = nil) throws {
        var spec = MachineSpec(name: "gateway", kernel: files.kernel, initramfs: files.gateway,
                               commandLine: Self.hardening + (console == nil ? "" : " console=hvc0") + (testnet ? " cifer.testnet=1" : ""),
                               cpus: 1, memory: 256 << 20)
        spec.network = network
        spec.console = console
        machine = try Machine(spec)
    }

    public func start() async throws {
        try await machine.start()
        let w = try await machine.reach(Port.orders, within: 10)
        w.setTimeout(5)
        orders = w
    }

    /// Sends one order and returns the answer's first line.
    @discardableResult
    public func order(_ line: String) async throws -> String {
        guard let orders else { throw WireError.closed }
        return try await Task.detached {
            try orders.write(line + "\n")
            return try orders.readLine()
        }.value
    }

    private func must(_ line: String) async throws {
        let a = try await order(line)
        guard a == "ok" else { throw Refused(order: line.split(separator: " ").first.map(String.init) ?? line) }
    }

    /// Switches the network card on and starts Tor. `memory` is what an earlier gateway remembered.
    public func connect(_ route: Route, memory: Data? = nil, testnet: [String] = []) async throws {
        if let memory, !memory.isEmpty {
            let w = try await machine.connect(Port.memoryIn)
            w.setTimeout(10)
            _ = try? await Task.detached { try w.write(memory); w.finishWriting(); return try w.readLine() }.value
        }
        switch route {
        case .direct: try await must("route direct")
        case .bridges(let lines):
            try await must("route bridge")
            for l in lines { try await must("bridge " + l) }
        }
        for l in testnet { try await must("testnet " + l) }
        try await must("go")
    }

    public func tor(within seconds: Double = 15) async throws -> TorControl {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            let state = try await order("status")
            if state == "running", let w = try? await machine.connect(Port.control) {
                let t = TorControl(w)
                if (try? await t.begin()) != nil { return t }
                t.close()
            }
            if state.hasPrefix("down") || Date() > deadline { throw Refused(order: state) }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    /// The entry guards and public relay list, for the next start.
    public func memory() async throws -> Data {
        let w = try await machine.connect(Port.memoryOut)
        w.setTimeout(20)
        return try await Task.detached {
            var all = Data()
            while true {
                let d = try w.readSome(1 << 20)
                if d.isEmpty { return all }
                all.append(d)
                if all.count > 64 << 20 { throw WireError.tooLong }
            }
        }.value
    }

    /// Stops Tor for good and returns what it wants to remember. Tor writes its guards down when it stops,
    /// so this is the only moment that memory is sure to be complete.
    public func rest() async throws -> Data {
        try await must("rest")
        return try await memory()
    }

    /// Machines stand still while the Mac sleeps, and Tor needs the right time.
    public func setClock() async { _ = try? await order("time \(Int(Date().timeIntervalSince1970.rounded()))") }

    public func packetsRefused() async -> Int { Int((try? await order("refused")) ?? "") ?? 0 }
}
