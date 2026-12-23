import Foundation
import CiferKit

/// The network card the app really uses: macOS's own shared network. All other checks run on a cable of their own.
/// Tor is told to keep its network off (it then opens no door either), so nothing here speaks to Tor.
/// One plain connection goes to 1.1.1.1.
extension Attack {
    func realCard() async throws -> Bool {
        print("The real network card, without Tor")
        let g = try Gateway(files, network: .nat, testnet: true)
        try await g.start()
        let quiet = try await g.order("status"), early = try await g.order("reach 1.1.1.1 443")
        check("it is off until the Mac says so", quiet == "waiting" && early == "no")
        let began = Date()
        try await g.connect(.direct, testnet: ["DisableNetwork 1"])
        var lease = ""
        while !lease.hasPrefix("bound"), Date().timeIntervalSince(began) < 16 { try await Task.sleep(for: .milliseconds(100)); lease = try await g.order("lease") }
        let parts = lease.split(separator: " ")
        check("macOS gives the gateway an address", parts.count == 3, String(format: "%.1f s, for %d minutes", Date().timeIntervalSince(began), (parts.last.flatMap { Int($0) } ?? 0) / 60))
        try await Task.sleep(for: .seconds(2))
        let notices = await log(g)
        check("Tor runs and keeps silent", notices.contains("DisableNetwork is set"))
        await g.setClock()                                  // what the app does when the Mac wakes up
        try await Task.sleep(for: .seconds(1))
        let again = try await g.order("lease")
        check("the address is renewed after the Mac slept", again == "renew " + parts.dropFirst().joined(separator: " "), again)
        let out = try await g.order("reach 1.1.1.1 443")
        check("the way out works", out == "ok", "1.1.1.1, port 443")
        for (who, address) in [("the Mac itself", "192.168.64.1 22"), ("a router at home", "192.168.1.1 80"), ("an office network", "10.0.0.1 445")] {
            let before = await g.packetsRefused(), said = try await g.order("reach " + address), after = await g.packetsRefused()
            check("not to \(who)", said == "no" && after > before)
        }
        let before = await g.packetsRefused(), said = try await g.order("breakin"), after = await g.packetsRefused()
        check("and nobody but Tor gets anything out", said == "ok" && after > before, "\(after - before) packets stopped")
        await g.machine.cutPower()
        return summary()
    }
}
