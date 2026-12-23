import Foundation
import CiferKit

/// On a network that blocks or watches Tor, people type in a bridge. Then that bridge is the only address the network may see.
extension Attack {
    static let bridge = "203.0.113.9"

    /// The first bytes each new connection to an address sent.
    static func firstWords(_ frames: [Data], to address: String) -> [Data] {
        var seen = Set<Int>()
        return frames.filter { TappedCable.describe($0).hasPrefix("tcp \(address):") }.compactMap { f in
            let b = [UInt8](f), ip = 14 + Int(b[14] & 15) * 4, start = ip + Int(b[ip + 12] >> 4) * 4, end = 14 + Int(b[16]) << 8 + Int(b[17])
            guard end > start, end <= b.count, seen.insert(Int(b[ip]) << 8 | Int(b[ip + 1])).inserted else { return nil }
            return Data(b[start..<end])
        }
    }
    static func isTLS(_ d: Data) -> Bool { d.count > 5 && d[d.startIndex] == 0x16 && d[d.startIndex + 1] == 0x03 }
    static func hex(_ d: Data) -> String { d.prefix(6).map { String(format: "%02x", $0) }.joined(separator: " ") }

    func throughBridge() async throws -> Bool {
        print("Through a bridge, on a network that watches")
        let net = try await internet()
        let w = try await net.machine.connect(8003)
        w.setTimeout(60)
        let typed = try await Task.detached { try w.readLine() }.value, read = Bridges.read(typed)
        check("the bridge's line can be pasted as it is", read.strange == nil && read.lines.count == 1, String(typed.prefix(46)) + "…")

        /// A new gateway on the same cable, and what it put on it.
        func gateway(_ line: String) async throws -> (Gateway, () -> [Data]) {
            let before = net.cable.frames(fromLeft: true).count
            let g = try Gateway(files, network: .cable(net.cable.left), testnet: true)
            try await g.start()
            try await g.connect(.bridges([line]), testnet: net.client)
            return (g, { Array(net.cable.frames(fromLeft: true).dropFirst(before)) })
        }
        func kinds(_ f: [Data]) -> Set<String> { Set(f.map(TappedCable.describe)).subtracting(["arp", "dhcp"]) }

        let t0 = Date(), (g, sent) = try await gateway(read.lines[0]), tor = try await g.tor()
        var there = false
        while !there, Date().timeIntervalSince(t0) < 45 { there = try await tor.ask("GETINFO status/bootstrap-phase").joined().contains("PROGRESS=100"); try await Task.sleep(for: .milliseconds(200)) }
        check("Tor connects through an obfs4 bridge", there, String(format: "%.1f s", Date().timeIntervalSince(t0)))
        var page = ""
        for _ in 0..<4 where !page.contains("through Tor") { page = await Self.fetch(g, port: Gateway.Port.browser, host: "web.test") ?? "" }
        check("a page loads through it", page.contains("through Tor"))
        let seen = kinds(sent()), words = Self.firstWords(sent(), to: Self.bridge)
        if failed > 0 { print("    What Tor said:\n        " + (await log(g)) + "\n    What the other end said:\n        " + (await farSide(net))) }
        check("the network sees one address and nothing else", seen == ["tcp \(Self.bridge):9443"], "\(sent().count) frames, all to \(seen.sorted().joined(separator: ", "))")
        check("and what it sees looks like noise", !words.isEmpty && !words.contains(where: Self.isTLS), "begins with " + (words.first.map(Self.hex) ?? "nothing"))
        let said = try await g.order("breakin")
        check("a break-in behind the bridge gets out no better", said == "ok" && kinds(sent()) == seen, "\(await g.packetsRefused()) packets stopped")
        await g.machine.cutPower()

        let (h, sentH) = try await gateway(read.lines[0].replacingOccurrences(of: ":9443", with: ":9444"))
        try await Task.sleep(for: .seconds(9))
        check("a bridge that does not answer is never gone around", kinds(sentH()) == ["tcp \(Self.bridge):9444"], kinds(sentH()).sorted().joined(separator: ", "))
        await h.machine.cutPower()

        // Snowflake and WebTunnel need the outside world. Here it is enough that their programs start, ask for the one name in their line and go there.
        let f = "2B280B23E1107BB62ABFC40DDCC8824814F80A72"
        for (name, line) in [("Snowflake", "snowflake 192.0.2.3:80 \(f) fingerprint=\(f) url=https://web.test/ ice=stun:web.test:3478"), ("WebTunnel", "webtunnel 192.0.2.4:80 \(f) url=https://web.test/path ver=0.0.1")] {
            let (s, sentS) = try await gateway(line)
            let goal = "tcp 203.0.113.5:443", t = Date()
            while !kinds(sentS()).contains(goal), Date().timeIntervalSince(t) < 12 { try await Task.sleep(for: .milliseconds(200)) }
            let k = kinds(sentS())
            check("\(name) goes where its line says and nowhere else", k.contains(goal) && k.isSubset(of: [goal, "udp 198.51.100.1:53", "udp 203.0.113.5:3478"]), k.sorted().joined(separator: ", "))
            await s.machine.cutPower()
        }
        await net.machine.cutPower()
        return summary()
    }
}
