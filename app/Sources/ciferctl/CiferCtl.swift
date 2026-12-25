import Foundation
import CiferKit

// The build's own tool. It is not in the app.
//   ciferctl vm --kernel K --initrd I [--cmdline C] [--memory MB] [--cpus N] [--nat] [--disk path] [--share tag=path[:ro]]
//   ciferctl desk ...                                     the desktop without the app, see Desk.swift
//   ciferctl words, key, open, seal, session ...          sealing by hand, see Seal.swift
//   ciferctl attack-gateway, attack-bridge, attack-memory, attack-nat <folder with the system files>
//   ciferctl attack-desktop, attack-life, attack-hostile, attack-office <folder with the system files> <tests/guest>
@main
struct CiferCtl {
    @MainActor static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        var args = Array(CommandLine.arguments.dropFirst())
        guard let verb = args.first else { die("usage: ciferctl vm, desk, words, key, open, seal, session or attack-..., see app/Sources/ciferctl/CiferCtl.swift") }
        args.removeFirst()
        do {
            switch verb {
            case "vm": try await runMachine(args)
            case "words", "key", "open", "seal", "session": try Seal.run(verb, args)
            case "desk": try await Desk.run(args); exit(0)
            case "attack-gateway":
                guard let folder = args.first else { die("usage: ciferctl attack-gateway <folder with the system files>") }
                exit(try await Attack(files: SystemFiles(folder: URL(fileURLWithPath: folder))).gateway() ? 0 : 1)
            case "attack-life", "attack-hostile", "attack-office":
                guard args.count == 2 else { die("usage: ciferctl \(verb) <folder with the system files> <tests/guest>") }
                let a = Attack(files: SystemFiles(folder: URL(fileURLWithPath: args[0]))), guest = URL(fileURLWithPath: args[1])
                let fine = verb == "attack-life" ? try await a.life(guest: guest) : verb == "attack-office" ? try await a.office(guest: guest) : try await a.hostile(guest: guest)
                exit(fine ? 0 : 1)
            case "attack-bridge":
                guard let folder = args.first else { die("usage: ciferctl attack-bridge <folder with the system files>") }
                exit(try await Attack(files: SystemFiles(folder: URL(fileURLWithPath: folder))).throughBridge() ? 0 : 1)
            case "attack-nat":
                guard let folder = args.first else { die("usage: ciferctl attack-nat <folder with the system files>") }
                exit(try await Attack(files: SystemFiles(folder: URL(fileURLWithPath: folder))).realCard() ? 0 : 1)
            case "attack-memory":
                guard let folder = args.first else { die("usage: ciferctl attack-memory <folder with the system files>") }
                exit(try await Attack(files: SystemFiles(folder: URL(fileURLWithPath: folder))).memory() ? 0 : 1)
            case "attack-desktop":
                guard args.count >= 2 else { die("usage: ciferctl attack-desktop <folder with the system files> <tests/guest> [seconds to leave the browser alone]") }
                exit(try await Attack(files: SystemFiles(folder: URL(fileURLWithPath: args[0]))).desktop(guest: URL(fileURLWithPath: args[1]), idle: Double(args.count > 2 ? args[2] : "20") ?? 20) ? 0 : 1)
            default: die("unknown command: \(verb)")
            }
        } catch { die("\(error)") }
    }

    static func die(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    /// Boots one machine with its console on this terminal and waits for it to power off.
    @MainActor static func runMachine(_ args: [String]) async throws {
        var o = Options(args)
        var spec = MachineSpec(name: "build", kernel: o.file("--kernel"), initramfs: o.file("--initrd"),
                               commandLine: o.text("--cmdline") ?? "console=hvc0",
                               cpus: Int(o.text("--cpus") ?? "") ?? 4,
                               memory: UInt64(o.text("--memory") ?? "2048")! << 20)
        if o.flag("--nat") { spec.network = .nat }
        while let d = o.text("--disk") { spec.readOnlyDisks.append(URL(fileURLWithPath: d)) }
        while let s = o.text("--share") {
            let ro = s.hasSuffix(":ro")
            let body = ro ? String(s.dropLast(3)) : s
            let cut = body.firstIndex(of: "=")!
            spec.shares.append(.init(tag: String(body[..<cut]), url: URL(fileURLWithPath: String(body[body.index(after: cut)...])), readOnly: ro))
        }
        spec.console = .standardOutput
        if let rest = o.leftover { die("unexpected argument: \(rest)") }
        let machine = try Machine(spec)
        let ended = AsyncStream<Error?> { c in machine.onStop = { c.yield($0); c.finish() } }
        try await machine.start()
        for await error in ended { if let error { throw error } }
    }
}

struct Options {
    private var args: [String]
    init(_ args: [String]) { self.args = args }
    var leftover: String? { args.first }
    var remaining: [String] { args }
    mutating func flag(_ name: String) -> Bool {
        guard let i = args.firstIndex(of: name) else { return false }
        args.remove(at: i)
        return true
    }
    mutating func text(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        let v = args[i + 1]
        args.removeSubrange(i...(i + 1))
        return v
    }
    mutating func file(_ name: String) -> URL {
        guard let p = text(name) else { CiferCtl.die("missing \(name)") }
        return URL(fileURLWithPath: p)
    }
}
