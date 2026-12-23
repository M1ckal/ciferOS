import Foundation
import CiferKit

/// Boots the desktop without a window, takes the steps in the order they are written, and switches it off.
///   ciferctl desk build/work/parts [--size 1440x900] [--net] steps...
/// With --net it gets a private Tor network, without it stays offline. The steps:
///   --open browser, --open browser=http://web.test/    an app, or an address
///   --run "command"                                     in the desktop's shell, prints what it says
///   --windows 5, --wait 2                               waits up to 5 s for a window and lists them all; just waits
///   --shot desk.png                                     a picture of the screen
///   --display 1600x1000x2                               another size and scale
///   --leaktest -, --leaktest http://web.test/           the leak test, without and with a page
///   --asked 3                                           after 3 s, every name that was looked up at the far end
@MainActor
enum Desk {
    static func run(_ args: [String]) async throws {
        let files = SystemFiles(folder: URL(fileURLWithPath: args[0]))
        var o = Options(Array(args.dropFirst()))
        let size = (o.text("--size") ?? "1440x900").split(separator: "x").compactMap { Double($0) }
        let net = o.flag("--net")
        var steps: [(String, String)] = []
        var rest = o.remaining
        while !rest.isEmpty {
            let k = rest.removeFirst()
            guard !rest.isEmpty else { CiferCtl.die("\(k) needs a value") }
            steps.append((k, rest.removeFirst()))
        }
        let t0 = Date()
        let since = { String(format: "%5.2f s", Date().timeIntervalSince(t0)) }
        let desktop = try Desktop(files, size: CGSize(width: size[0], height: size[1]), cpus: 6, memory: 6 << 30, testing: true)
        var limit = rlimit(); getrlimit(RLIMIT_NOFILE, &limit); limit.rlim_cur = min(limit.rlim_max, 8192); setrlimit(RLIMIT_NOFILE, &limit)
        desktop.machine.onStop = { print(since(), "the desktop stopped:", $0.map { "\($0)" } ?? "by itself") }
        async let up: Void = desktop.start()
        var world: Attack.Net?, gateway: Gateway?
        if net {
            let a = Attack(files: files)
            let n = try await a.internet()
            let g = try Gateway(files, network: .cable(n.cable.left), testnet: true)
            try await g.start()
            try await g.connect(.direct, testnet: n.client)
            let tor = try await g.tor()
            for _ in 0..<200 { if try await tor.ask("GETINFO status/bootstrap-phase").joined().contains("PROGRESS=100") { break }; try await Task.sleep(for: .milliseconds(200)) }
            desktop.gateway = g
            world = n; gateway = g
            print(since(), "private Tor network ready")
        }
        try await up
        print(since(), "desktop ready")
        for (k, v) in steps {
            switch k {
            case "--open":
                let p = v.split(separator: "=", maxSplits: 1).map(String.init)
                try await desktop.open(p[0], url: p.count > 1 ? p[1] : nil)
            case "--wait": try await Task.sleep(for: .seconds(Double(v)!))
            case "--windows":
                for _ in 0..<Int(Double(v)! * 20) { if !desktop.windows.isEmpty { break }; try await Task.sleep(for: .milliseconds(50)) }
                print(since(), desktop.windows.map { "\($0.app) “\($0.title)”\($0.active ? " active" : "")" }.joined(separator: ", "))
            case "--run":
                let r = try await desktop.ask("shell", ["run": v, "wait": 60], within: 70)
                print("$ \(v)\n\(r["out"] as? String ?? "")", terminator: "")
            case "--shot":
                let r = try await desktop.ask("shot")
                let png = Data(base64Encoded: r["png"] as? String ?? "") ?? Data()
                try png.write(to: URL(fileURLWithPath: v))
                print(since(), "screenshot \(png.count / 1000) KB")
            case "--display":
                let s = v.split(separator: "x").compactMap { Double($0) }
                try await desktop.display(CGSize(width: s[0], height: s[1]), scale: s.count > 2 ? s[2] : 1)
            case "--leaktest":
                for c in try await desktop.leakTest(page: v == "-" ? nil : v) { print(c.ok ? "  ok    " : "  LEAK  ", c.text) }
            case "--asked":
                try await Task.sleep(for: .seconds(Double(v)!))
                if let world { print(since(), "names looked up:", try await Attack.namesAsked(world)) }
            default: CiferCtl.die("unknown step \(k)")
            }
        }
        print(since(), "traffic", desktop.switchboard.traffic)
        await desktop.machine.cutPower()
        await gateway?.machine.cutPower()
        await world?.machine.cutPower()
    }
}
