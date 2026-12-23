import Foundation
import CiferKit

/// What the gateway remembers between two starts, and what happens when that memory is old, foreign or broken.
extension Attack {
    func bring(_ net: Net, _ memory: Data?, limit: Double) async throws -> (Gateway, TorControl, Double?) {
        let g = try Gateway(files, network: .cable(net.cable.left), testnet: true)
        try await g.start()
        let t0 = Date()
        try await g.connect(.direct, memory: memory, testnet: net.client)
        let tor = try await g.tor()
        while Date().timeIntervalSince(t0) < limit {
            if try await tor.ask("GETINFO status/bootstrap-phase").joined().contains("PROGRESS=100") { return (g, tor, Date().timeIntervalSince(t0)) }
            try await Task.sleep(for: .milliseconds(100))
        }
        return (g, tor, nil)
    }
    func log(_ g: Gateway) async -> String {
        guard let w = try? await g.machine.connect(9000) else { return "no log" }
        w.setTimeout(3)
        return await Task.detached {
            try? w.write("log\n")
            var all: [String] = []
            while let l = try? w.readLine(), l != "." { all.append(l) }
            return all.suffix(14).joined(separator: "\n        ")
        }.value
    }
    /// How long it took, or what Tor had to say about it.
    private func told(_ g: Gateway, _ seconds: Double?) async -> String {
        if let seconds { return String(format: "%.1f s", seconds) }
        return "stuck\n        " + (await log(g))
    }
    private func guards(_ t: TorControl) async throws -> [String] {
        try await t.ask("GETINFO entry-guards").filter { $0.hasPrefix("$") && $0.contains(" up") }.map { String($0.prefix(41)) }.sorted()
    }

    func memory() async throws -> Bool {
        print("The gateway's memory")
        async let other = internet()
        let net = try await internet()
        let (a, torA, first) = try await bring(net, nil, limit: 45)
        check("the first start connects", first != nil, first.map { String(format: "%.1f s, with a network that is starting too", $0) } ?? "")
        // A person who leaves right after connecting must keep the guards too.
        let before = try await guards(torA), t1 = Date()
        let kept = try await a.rest()
        check("it rests quickly", Date().timeIntervalSince(t1) < 1, String(format: "%.2f s", Date().timeIntervalSince(t1)))
        await a.machine.cutPower()

        let (b, torB, second) = try await bring(net, kept, limit: 30)
        let after = try await guards(torB)
        check("the second start remembers", second != nil, await told(b, second))
        check("and enters Tor by the same guards", !before.isEmpty && Set(before).isSubset(of: Set(after)), "\(before.count) before, \(after.count) after, \(Set(before).intersection(after).count) the same")
        await b.machine.cutPower()

        // A file cut in half, and plain noise.
        let (c, _, half) = try await bring(net, kept.prefix(kept.count / 2), limit: 30)
        check("a memory cut in half does no harm", half != nil, await told(c, half))
        await c.machine.cutPower()
        var noise = Data(count: 200_000); noise.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        let (d, _, loud) = try await bring(net, noise, limit: 30)
        check("noise instead of a memory does no harm", loud != nil, await told(d, loud))
        await d.machine.cutPower()

        // Guards that no longer exist: another network, already running, that has never heard of them.
        let far = try await other
        let (e, _, moved) = try await bring(far, kept, limit: 40)
        check("guards that no longer exist are replaced", moved != nil, await told(e, moved))
        await e.machine.cutPower(); await net.machine.cutPower(); await far.machine.cutPower()
        return summary()
    }
}
