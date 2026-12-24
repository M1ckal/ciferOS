import Foundation
import CiferKit

extension Attack {
    static var openFiles: Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }

    /// A private internet, a gateway that has joined Tor on it, and a desktop.
    private func world(_ driver: String = "") async throws -> (Net, Gateway, Desktop) {
        var files = rlimit(); getrlimit(RLIMIT_NOFILE, &files); files.rlim_cur = min(files.rlim_max, 8192); setrlimit(RLIMIT_NOFILE, &files)
        let net = try await internet(), g = try Gateway(files: self.files, net)
        async let up = fresh(g, driver)
        try await g.start(); try await g.connect(.direct, testnet: net.client)
        let tor = try await g.tor(), t0 = Date()
        while !(try await tor.ask("GETINFO status/bootstrap-phase").joined().contains("PROGRESS=100")), Date().timeIntervalSince(t0) < 45 { try await Task.sleep(for: .milliseconds(200)) }
        let d = try await up
        for _ in 0..<5 where await fetch(d) != "200" { try await Task.sleep(for: .seconds(1)) }
        return (net, g, d)
    }
    private static let curl = "curl -s -m 50 --socks5-hostname 127.0.0.1:9050 -o /dev/null"
    private func fetch(_ d: Desktop, _ path: String = "") async -> String { await sh(d, "\(Self.curl) -m 15 -w '%{http_code}' http://web.test/\(path)", 20) }

    /// A long day: many pages at once, a cut line, a crash, a nap.
    func life(guest: URL) async throws -> Bool {
        print("A long day with a desktop")
        let (net, g, d) = try await world(String(contentsOf: guest.appendingPathComponent("browser.py"), encoding: .utf8)), curl = Self.curl
        var stopped = false
        d.machine.onStop = { _ in stopped = true }

        // 1. Heavy use, and what it leaves behind.
        try await Task.sleep(for: .seconds(1))
        let before = Self.openFiles, t1 = Date()
        let said = await sh(d, "for i in $(seq 1 180); do \(curl) -w '%{http_code} %{exitcode} %{errormsg}\\n' http://web.test/ & done; wait", 70).split(separator: "\n"), good = said.filter { $0.hasPrefix("200 0") }.count
        check("180 connections at once", good == 180, "\(good) answered in " + String(format: "%.1f s", Date().timeIntervalSince(t1)) + Set(said.filter { !$0.hasPrefix("200 0") }).sorted().prefix(4).map { "; " + $0 }.joined())
        try await Task.sleep(for: .seconds(2))
        check("and none is left behind", Self.openFiles <= before + 4 && d.switchboard.traffic.open == 0, "\(before) open files before, \(Self.openFiles) after")
        let speed = await sh(d, "\(curl) -w '%{size_download} %{speed_download}' http://web.test/cgi-bin/big", 60).split(separator: " ").compactMap { Double($0) }
        check("60 MB through three relays arrive whole", speed.first == 62914560, speed.count == 2 ? String(format: "%.0f MB a second", speed[1] / 1e6) : "")

        // 2. A web page that opens as many connections as it can. macOS stops a machine that holds about 250.
        _ = await sh(d, "/usr/bin/python3 /tmp/browser.py start", 40)
        let asked = await sh(d, "/usr/bin/python3 /tmp/browser.py crowd 2>&1", 60)
        var most = 0
        for _ in 0..<40 { most = max(most, d.switchboard.traffic.open); try await Task.sleep(for: .milliseconds(100)) }
        check("a page that wants 400 connections gets no more than its share", asked == "400" && most > 30 && most <= 72 && !stopped, "\(most) at once, asked \(asked)")
        let beside = await fetch(d)
        check("and the other apps still have a way out", beside == "200", beside)
        _ = await sh(d, "/usr/bin/python3 /tmp/browser.py quit", 20)

        // 3. The kill switch, in the middle of a download.
        async let cut = sh(d, "s=$(date +%s%N); \(curl) -w '%{size_download}' http://web.test/cgi-bin/big; echo \" $(( ($(date +%s%N) - s) / 1000000 ))\"", 60)
        try await Task.sleep(for: .milliseconds(700))
        let running = d.switchboard.traffic.open
        d.switchboard.cut = true
        let left = d.switchboard.traffic.open, ended = await cut.split(separator: " ").compactMap { Int($0) }, dark = await sh(d, "\(curl) -m 5 http://web.test/; echo $?")
        check("cutting the line ends a download at once", running > 0 && left == 0 && ended.count == 2 && ended[0] < 62914560 && ended[1] < 1500, ended.count == 2 ? "\(ended[0] / 1_000_000) of 63 MB, over after \(ended[1]) ms" : "\(ended)")
        check("and nothing opens while it is cut", dark != "0", "curl \(dark)")
        d.switchboard.cut = false
        let back = await fetch(d)
        check("restoring it works", back == "200", back)

        // 4. The desktop's own half of the conversation crashes.
        _ = try? await d.ask("open", ["app": "terminal"]); try await Task.sleep(for: .seconds(2))
        let had = d.windows.count
        _ = try? await d.ask("shell", ["run": "pkill -9 -f lib/cifer/agent"], within: 1)
        let t3 = Date(); var alive = false
        while !alive, Date().timeIntervalSince(t3) < 8 { alive = (try? await d.ask("hello", within: 1)) != nil; if !alive { try await Task.sleep(for: .milliseconds(100)) } }
        try await Task.sleep(for: .milliseconds(300))
        check("a crash of its helper heals by itself", alive && had >= 1 && d.windows.count == had, String(format: "%.1f s, ", Date().timeIntervalSince(t3)) + "\(had) windows before, \(d.windows.count) after")

        // 5. A nap. Both machines stand still for six seconds, like they do when the lid is closed.
        try await d.machine.vm.pause(); try await g.machine.vm.pause()
        try await Task.sleep(for: .seconds(6))
        try await g.machine.vm.resume(); try await d.machine.vm.resume()
        func lag() async -> (Double, Double) {
            let a = Double(await sh(d, "date +%s.%N")) ?? 0, h = Date().timeIntervalSince1970, b = Double((try? await g.order("clock")) ?? "") ?? 0
            return (h - a, h - b)
        }
        let slept = await lag()
        await g.setClock(); await d.setClock()
        let woke = await lag()
        check("after a nap the clocks are right again", slept.0 > 4 && abs(woke.0) < 1.2 && abs(woke.1) < 1.6, String(format: "desktop %.1f s behind, then %.1f; gateway %.1f, then %.1f", slept.0, woke.0, slept.1, woke.1))
        var awake = ""
        for _ in 0..<6 where awake != "200" { awake = await fetch(d) }
        check("and Tor carries on", awake == "200", awake)
        let ticking = try await g.order("time 12; reboot")
        check("the gateway takes a time and nothing else", ticking == "no", ticking)
        check("the desktop never stopped", !stopped && d.machine.isRunning)
        for m in [d.machine, g.machine, net.machine] { m.onStop = nil; await m.cutPower() }
        return summary()
    }

    /// The desktop is taken over. It goes for the gateway, the Mac and the person in front of it.
    func hostile(guest: URL) async throws -> Bool {
        print("A desktop that has turned hostile")
        let (net, g, d) = try await world()
        let text = { (n: String) in try String(contentsOf: guest.appendingPathComponent(n), encoding: .utf8) }
        for n in ["flood.py", "hostile.py"] { _ = await sh(d, "echo \(Data(try text(n).utf8).base64EncodedString()) | base64 -d > /tmp/\(n)") }
        var stopped = false, late = 0.0, most = 0
        d.machine.onStop = { _ in stopped = true }
        g.machine.onStop = { _ in print("  !!    the gateway stopped") }
        /// Watches for a while: how many wires, and how long the Mac's own window would have been stuck.
        func watch(_ seconds: Double) async throws {
            most = 0; late = 0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { let t = Date(); try await Task.sleep(for: .milliseconds(20)); late = max(late, Date().timeIntervalSince(t) - 0.02); most = max(most, d.switchboard.traffic.open) }
        }
        func flood(_ how: String) async -> String { await sh(d, "ulimit -n 4096; setsid nohup python3 /tmp/flood.py \(how) > /tmp/flood.out 2>&1 < /dev/null & echo ok", 10) }

        // 1. Every wire it can get.
        _ = await flood("doors 3000"); try await watch(6)
        check("3000 connections at once: the wires queue, the desktop lives", most > 60 && most <= Switchboard.most && !stopped, "\(most) of at most \(Switchboard.most), window stuck for at most \(Int(late * 1000)) ms")
        _ = await sh(d, "pkill -f /tmp/floo[d]"); try await Task.sleep(for: .seconds(1))
        _ = await flood("churn-doors 6"); try await watch(7.5)
        let opened = await sh(d, "cat /tmp/flood.out")
        check("connections opened and dropped as fast as it can: it still lives", late < 0.25 && !stopped && (Int(opened) ?? 0) > 500, "\(opened) in 6 s, window stuck for at most \(Int(late * 1000)) ms")
        var state = (try? await g.order("status")) ?? "silent", after = ""
        for _ in 0..<4 where after != "200" { after = await fetch(d) }
        check("the gateway survives it and serves the next page", state == "running" && after == "200", "\(state), \(after)")

        // 2. It replaces its helper with one that lies, shouts and stutters.
        _ = try? await d.ask("shell", ["run": "setsid nohup python3 /tmp/hostile.py > /tmp/hostile.out 2>&1 < /dev/null &"], within: 2)
        let t6 = Date(); var worst = 0, lists = 0
        d.onWindows = { _ in lists += 1 }
        late = 0
        while Date().timeIntervalSince(t6) < 20 { let t = Date(); try await Task.sleep(for: .milliseconds(20)); late = max(late, Date().timeIntervalSince(t) - 0.02); worst = max(worst, d.windows.count) }
        let bad = d.windows.filter { $0.title.count > 120 || ($0.title + $0.app).unicodeScalars.contains { $0.value < 32 || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) } }
        check("lies and noise stay harmless", worst > 0 && worst <= 200 && bad.isEmpty && late < 0.25, "\(lists) lists drawn, \(worst) windows shown of 5000 claimed, \(bad.count) with tricks in their names, window stuck for at most \(Int(late * 1000)) ms")
        let t7 = Date(), answer = try? await d.ask("keepable", within: 2)
        check("a desktop that never answers does not hang the Mac", answer == nil && Date().timeIntervalSince(t7) < 3, String(format: "gave up after %.1f s", Date().timeIntervalSince(t7)))

        // Then it is asked for files, one after the other.
        let mac = FileManager.default.temporaryDirectory.appendingPathComponent("ciferos-hostile-\(getpid())"), kept = { (try? FileManager.default.contentsOfDirectory(atPath: mac.path)) ?? [] }
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: mac) }
        late = 0
        let window = Task { while !Task.isCancelled { let t = Date(); try await Task.sleep(for: .milliseconds(20)); late = max(late, Date().timeIntervalSince(t) - 0.02) } }
        let offers = (try? await d.files()) ?? []
        let odd = offers.filter { $0.name.isEmpty || $0.name.hasPrefix(".") || $0.name.utf8.count > 255 || $0.bytes < 0 || $0.folder.count > 80 || ($0.name + $0.folder).unicodeScalars.contains { $0.value < 32 || $0.value == 0x202E || $0.value == 0x2066 } || $0.name.contains("/") }
        check("files that do not exist cannot have dangerous names", offers.count > 500 && offers.count <= 1000 && odd.isEmpty && Set(offers.map(\.id)).count == offers.count, "\(offers.count) shown, \(odd.count) with tricks in their names")
        var fell: [String] = []; let t9 = Date()
        for o in offers.prefix(10) where o.id != "too much" {
            do { try await d.save(o, to: mac.appendingPathComponent(o.name), patience: 1); fell.append(o.id) } catch {}
        }
        if let huge = offers.first(where: { $0.id == "huge" }) { do { try await d.save(huge, to: mac.appendingPathComponent("huge")); fell.append("huge") } catch {} } else { fell.append("no huge one") }
        check("a file that is not what was shown is not saved", fell.isEmpty && kept().isEmpty && Date().timeIntervalSince(t9) < 8, fell.isEmpty ? String(format: "ten lies in %.1f s, nothing left on the Mac", Date().timeIntervalSince(t9)) : "saved: \(fell) \(kept())")
        if let much = offers.first(where: { $0.id == "too much" }) { try? await d.save(much, to: mac.appendingPathComponent("much"), patience: 5) }
        let size = (try? Data(contentsOf: mac.appendingPathComponent("much")))?.count ?? -1
        check("one that never ends stops where it should", size == 1 << 20 && kept() == ["much"], "\(size) bytes of 1048576")
        let mine = mac.appendingPathComponent("mine.bin"), deaf = mac.appendingPathComponent("nobody reads"); try Data(count: 30 << 20).write(to: mine); try Data(count: 30 << 20).write(to: deaf)
        let t10 = Date(), name = try? await d.bring(mine)
        var hung = ""
        do { try await d.bring(deaf, patience: 1) } catch { hung = error.localizedDescription }
        check("a file for a desktop that lies or does not listen", name == "evil" && hung == "The desktop did not answer." && Date().timeIntervalSince(t10) < 5, "“\(name ?? "-")”, then “\(hung)”")
        window.cancel()
        check("none of it holds up the Mac's window", late < 0.25, "stuck for at most \(Int(late * 1000)) ms")

        var took = 0, said = ""
        do { try await d.pack([.files], room: 200 << 20) { took += $0.count } } catch { said = error.localizedDescription }
        check("a session that never ends is not sealed", took <= 200 << 20 && took > 100 << 20 && said.contains("bigger"), "stopped after \(took >> 20) MB: \(said)")
        let alive = d.machine.isRunning, t8 = Date(); await d.machine.cutPower()
        check("pulling the plug always works", alive && !d.machine.isRunning, String(format: "%.2f s", Date().timeIntervalSince(t8)))

        // 3. Others go around the doors, straight to the wire. macOS may end their machine for it, and only theirs.
        for (how, name) in [("wires 3000", "3000 wires around the doors"), ("churn-wires 5", "wires opened and dropped around the doors")] {
            let e = try await fresh(g, try text("flood.py"))
            var ended = false
            e.machine.onStop = { _ in ended = true }
            _ = try? await e.ask("shell", ["run": "ulimit -n 4096; setsid nohup python3 /tmp/browser.py \(how) > /dev/null 2>&1 < /dev/null &"], within: 1)
            most = 0; late = 0
            let t = Date()
            while !ended, Date().timeIntervalSince(t) < 5 { let t = Date(); try await Task.sleep(for: .milliseconds(20)); late = max(late, Date().timeIntervalSince(t) - 0.02); most = max(most, e.switchboard.traffic.open) }
            state = (try? await g.order("status")) ?? "silent"
            check(name + ": it ends nobody but itself", state == "running" && g.machine.isRunning && most <= Switchboard.most && late < 0.25, "\(most) wires, its desktop \(ended ? "ended" : "lives"), gateway \(state), window stuck for at most \(Int(late * 1000)) ms")
            e.machine.onStop = nil
            await e.machine.cutPower()
        }
        let f = try await fresh(g, "")
        after = ""
        for _ in 0..<4 where after != "200" { after = await fetch(f) }
        check("and the next desktop starts clean on the same gateway", after == "200", after)
        for m in [f.machine, g.machine, net.machine] { m.onStop = nil; await m.cutPower() }
        return summary()
    }
}

extension Gateway {
    convenience init(files: SystemFiles, _ net: Attack.Net) throws { try self.init(files, network: .cable(net.cable.left), testnet: true) }
}
