import Foundation
import CiferKit

/// The gateway against a private Tor network, judged by what is on the cable and not by what it claims.
@MainActor
final class Attack {
    private(set) var passed = 0, failed = 0
    let files: SystemFiles
    init(files: SystemFiles) { self.files = files }

    func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        if ok { passed += 1 } else { failed += 1 }
        print((ok ? "  ok    " : "  FAIL  ") + what + (detail.isEmpty ? "" : "  (\(detail))"))
    }

    /// Where the private Tor network's eight relays live. See image/testnet/root/init.
    static let relays = ["5.9.12.21", "145.220.7.22", "171.25.193.23", "130.59.31.24", "163.172.40.25", "95.216.88.26", "82.221.139.27", "86.59.21.28"]

    struct Net { let machine: Machine; let cable: TappedCable; let client: [String] }

    func internet() async throws -> Net {
        let cable = TappedCable()
        var spec = MachineSpec(name: "testnet", kernel: files.kernel, initramfs: files.folder.appendingPathComponent("testnet.img"),
                               commandLine: "quiet ipv6.disable=1", cpus: 4, memory: 1 << 30)
        spec.network = .cable(cable.right)
        let m = try Machine(spec)
        try await m.start()
        let w = try await m.reach(8000, within: 30)
        w.setTimeout(50)
        let client = try await Task.detached {
            var l: [String] = []
            while true { let s = try w.readLine(); if s == "." { return l }; l.append(s) }
        }.value
        return Net(machine: m, cable: cable, client: client)
    }

    /// Every name anyone looked up at the end of the private Tor network, with how often.
    static func namesAsked(_ net: Net) async throws -> [String] {
        let w = try await net.machine.connect(8002)
        w.setTimeout(5)
        return await Task.detached { () -> [String] in
            var all = Data()
            while let d = try? w.readSome(), !d.isEmpty { all.append(d) }
            let lines = String(decoding: all, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            // The list ends with a line of its own. Without it the list is broken, not empty.
            return lines.last?.hasPrefix("end ") == true ? Array(lines.dropLast()) : ["the list could not be read"]
        }.value
    }

    /// What the pretend internet has to say about itself.
    func farSide(_ net: Net) async -> String {
        guard let w = try? await net.machine.connect(8001) else { return "no log" }
        w.setTimeout(4)
        return await Task.detached { var all: [String] = []; while let l = try? w.readLine() { all.append(l) }; return all.joined(separator: "\n        ") }.value
    }

    /// Opens a page that takes six seconds to answer, and leaves it open. Then Tor can be asked which circuit it is on.
    static func hold(_ gateway: Gateway, port: UInt32, user: String?, host: String) async -> Wire? {
        guard let w = try? await gateway.machine.connect(port) else { return nil }
        return await Task.detached { () -> Wire? in
            w.setTimeout(20)
            do {
                try w.write(Data([5, 1, user == nil ? 0 : 2]))
                _ = try w.readExactly(2)
                if let user { try w.write(Data([1, UInt8(user.utf8.count)]) + Data(user.utf8) + Data([1, 48])); guard try w.readExactly(2)[1] == 0 else { return nil } }
                try w.write(Data([5, 1, 0, 3, UInt8(host.utf8.count)]) + Data(host.utf8) + Data([0, 80]))
                let r = try w.readExactly(4)
                guard r[1] == 0 else { return nil }
                _ = try w.readExactly(r[3] == 1 ? 6 : 18)
                try w.write("GET /cgi-bin/slow HTTP/1.0\r\nHost: \(host)\r\n\r\n")
                return w
            } catch { return nil }
        }.value
    }

    /// Listens to Tor's control socket exactly as the app does, and keeps every line.
    final class Ear: @unchecked Sendable {
        private let wire: Wire, lock = NSLock()
        private var lines: [String] = []
        init(_ g: Gateway) async throws {
            wire = try await g.machine.connect(Gateway.Port.control)
            try wire.write("AUTHENTICATE\r\nSETEVENTS STATUS_CLIENT BW CIRC\r\n")
            Thread.detachNewThread { [self] in while let l = try? wire.readLine() { lock.withLock { lines.append(l) } } }
        }
        func stop() async -> [String] { wire.hangUp(); return lock.withLock { lines } }
    }

    /// One HTTP request through a SOCKS door of the gateway.
    static func fetch(_ gateway: Gateway, port: UInt32, host: String, path: String = "/", timeout: Double = 12) async -> String? {
        guard let w = try? await gateway.machine.connect(port) else { return nil }
        return await Task.detached { () -> String? in
            w.setTimeout(timeout)
            do {
                try w.write(Data([5, 1, 0]))
                guard try w.readExactly(2) == Data([5, 0]) else { return nil }
                try w.write(Data([5, 1, 0, 3, UInt8(host.utf8.count)]) + Data(host.utf8) + Data([0, 80]))
                let r = try w.readExactly(4)
                guard r[1] == 0 else { return "socks \(r[1])" }
                _ = try w.readExactly(r[3] == 1 ? 6 : 18)
                try w.write("GET \(path) HTTP/1.0\r\nHost: \(host)\r\n\r\n")
                var all = Data()
                while true { let d = try w.readSome(); if d.isEmpty { break }; all.append(d) }
                return String(decoding: all, as: UTF8.self)
            } catch { return nil }
        }.value
    }

    func gateway() async throws -> Bool {
        print("Gateway, against a private Tor network")
        let net = try await internet()
        let t0 = Date()
        let g = try Gateway(files, network: .cable(net.cable.left), testnet: true)
        try await g.start()
        check("gateway is up", true, String(format: "%.2f s after power on", Date().timeIntervalSince(t0)))
        check("it has no writable disk", g.machine.hardware.writableDisks == 0 && g.machine.hardware.readOnlyDisks == 0)

        try await Task.sleep(for: .seconds(3))
        check("it is silent until told to connect", net.cable.frames(fromLeft: true).isEmpty,
              "\(net.cable.frames(fromLeft: true).count) frames in 3 s")

        // The private network needs its first consensus before anyone can join it.
        try await g.connect(.direct, testnet: net.client)
        let tor = try await g.tor()
        var percent = 0
        let start = Date()
        let watch = Task { for await e in tor.events { if case .bootstrap(let p, _) = e { percent = p } } }
        while percent < 100 && Date().timeIntervalSince(start) < 45 { try await Task.sleep(for: .milliseconds(200)) }
        check("Tor is connected", percent == 100, String(format: "%d %%, %.0f s including the test network's own start", percent, Date().timeIntervalSince(start)))
        guard percent == 100 else { return summary() }

        var page: String?
        for _ in 0..<4 where !(page ?? "").contains("through Tor") {
            page = await Self.fetch(g, port: Gateway.Port.browser, host: "web.test")
            if !(page ?? "").contains("through Tor") { try await Task.sleep(for: .seconds(2)) }
        }
        check("a page loads through Tor", (page ?? "").contains("through Tor"), page.map { String($0.prefix(40)).replacingOccurrences(of: "\r\n", with: " ") } ?? "no answer")
        for (name, port) in [("apps", Gateway.Port.apps), ("vault", Gateway.Port.vault)] {
            let p = await Self.fetch(g, port: port, host: "web.test")
            check("the \(name) door works too", (p ?? "").contains("through Tor"), (p ?? "").contains("through Tor") ? "" : "said: \((p ?? "nothing").prefix(80))")
        }

        // Everything the gateway put on the cable, sorted by kind.
        let relays = Set(Self.relays.flatMap { ["tcp \($0):5000", "tcp \($0):7000"] })
        let kinds = Dictionary(grouping: net.cable.frames(fromLeft: true).map(TappedCable.describe), by: { $0 }).mapValues(\.count)
        let strange = kinds.keys.filter { $0 != "arp" && $0 != "dhcp" && !relays.contains($0) }.sorted()
        check("nothing but Tor left the gateway", strange.isEmpty, strange.isEmpty ? "\(kinds.values.reduce(0, +)) frames, all to relays" : strange.joined(separator: ", "))

        // The three doors, and two sites behind the first of them. Tor says which circuit each new stream is on.
        var held: [Wire] = [], on: [String: String] = [:], known = Set<String>()
        func streams() async throws -> [[String]] { try await tor.ask("GETINFO stream-status").map { $0.replacingOccurrences(of: "stream-status=", with: "").split(separator: " ").map(String.init) }.filter { $0.count > 3 } }
        for (door, user, name) in [(Gateway.Port.browser, "one", "a site"), (Gateway.Port.browser, "two", "another"), (Gateway.Port.browser, "one", "the first again"), (Gateway.Port.apps, nil, "apps"), (Gateway.Port.vault, nil, "Vault")] as [(UInt32, String?, String)] {
            known = Set(try await streams().map { $0[0] })
            guard let w = await Self.hold(g, port: door, user: user, host: "web.test") else { on[name] = "refused"; continue }
            held.append(w)
            if let new = try await streams().last(where: { !known.contains($0[0]) && $0[1] == "SUCCEEDED" }) { on[name] = new[2] }
        }
        check("two sites, the other apps and the Vault never share a circuit", on.count == 5 && Set(["a site", "another", "apps", "Vault"].compactMap { on[$0] }).count == 4 && on["a site"] == on["the first again"], on.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))
        held.forEach { $0.close() }
        if failed > 0 { print("    What Tor said:\n        " + (await log(g)) + "\n    What the other end said:\n        " + (await farSide(net))) }

        // The control for the bridge test: without a bridge, anyone on the network can tell that a TLS conversation begins.
        let words = Self.relays.flatMap { Self.firstWords(net.cable.frames(fromLeft: true), to: $0) }
        check("without a bridge, its first words are readable as TLS", !words.isEmpty && words.allSatisfy { Self.isTLS($0) || $0.starts(with: Data("GET ".utf8)) }, "\(words.count) connections, the first begins with " + (words.first.map(Self.hex) ?? "nothing"))

        // Break-in: someone inside the gateway tries to get out without Tor. Whoever takes over Tor itself has its way out, by TCP.
        let before = net.cable.frames(fromLeft: true).count, refusedBefore = await g.packetsRefused()
        let said = try await g.order("breakin")
        try await Task.sleep(for: .milliseconds(300))
        let escaped = net.cable.frames(fromLeft: true).dropFirst(before).map(TappedCable.describe).filter { $0 != "arp" && !relays.contains($0) }
        let refused = await g.packetsRefused() - refusedBefore
        check("nobody in the gateway but Tor gets anything out", said == "ok" && escaped.isEmpty && refused > 0,
              "\(refused) packets stopped, \(escaped.count) escaped")

        // Memory: guards and relay list survive in the Mac's hands, and a new gateway takes them back.
        let memory = try await g.memory()
        check("the gateway hands over its guards", memory.count > 1000, "\(memory.count / 1024) KB")

        // Fail closed.
        let sent = net.cable.frames(fromLeft: true).count
        _ = try await g.order("killtor")
        try await Task.sleep(for: .seconds(2))
        let after = net.cable.frames(fromLeft: true).count
        let page2 = await Self.fetch(g, port: Gateway.Port.browser, host: "web.test", timeout: 5)
        try await Task.sleep(for: .seconds(2))
        let state = try await g.order("status")
        check("if Tor dies, the card is switched off", state.hasPrefix("down"), state)
        check("and nothing gets through", page2 == nil && net.cable.frames(fromLeft: true).count == after, "\(net.cable.frames(fromLeft: true).count - sent) frames while dying")
        watch.cancel()
        await g.machine.cutPower()

        await net.machine.cutPower()
        return summary()
    }

    func summary() -> Bool {
        print(failed == 0 ? "\n\(passed) checks passed" : "\n\(failed) of \(passed + failed) checks FAILED")
        return failed == 0
    }
}
