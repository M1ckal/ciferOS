import Foundation
import CiferKit

/// The desktop, tried from the inside and judged from the outside.
extension Attack {
    /// A command inside the desktop. Possible only on machines started by the tests.
    func sh(_ d: Desktop, _ run: String, _ wait: Double = 60) async -> String {
        ((try? await d.ask("shell", ["run": run, "wait": wait], within: wait + 10))?["out"] as? String ?? "no answer").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func browser(_ d: Desktop, _ args: String) async -> Any {
        let s = await sh(d, "/usr/bin/python3 /tmp/browser.py \(args) 2>&1", 90)
        return (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed)) ?? s
    }
    func fresh(_ net: Gateway?, _ driver: String) async throws -> Desktop {
        let d = try Desktop(files, size: CGSize(width: 1440, height: 860), cpus: 6, memory: 4 << 30, testing: true)
        try await d.start()
        d.gateway = net
        _ = await sh(d, "echo \(Data(driver.utf8).base64EncodedString()) | base64 -d > /tmp/browser.py")
        return d
    }

    func desktop(guest: URL, idle: Double) async throws -> Bool {
        print("Desktop, through a private Tor network")
        let driver = try String(contentsOf: guest.appendingPathComponent("browser.py"), encoding: .utf8)
        let net = try await internet(), g = try Gateway(files, network: .cable(net.cable.left), testnet: true)
        async let first = fresh(g, driver)
        try await g.start()
        try await g.connect(.direct, testnet: net.client)
        let tor = try await g.tor(), t0 = Date()
        while !(try await tor.ask("GETINFO status/bootstrap-phase").joined().contains("PROGRESS=100")), Date().timeIntervalSince(t0) < 45 { try await Task.sleep(for: .milliseconds(200)) }
        let a = try await first

        // 1. What the hypervisor says.
        let h = a.machine.hardware
        check("no network card, no writable disk, no shared folder", h.networkCards == 0 && h.writableDisks == 0 && h.sharedFolders == 0)
        check("no microphone, no camera, no shared clipboard", h.microphones == 0 && h.cameras == 0 && h.clipboards == 0)

        // 2. The leak test people can run themselves.
        var leaks: [LeakCheck] = []
        for _ in 0..<4 where leaks.last?.ok != true { leaks = try await a.leakTest(page: "http://web.test/") }
        check("the leak test finds nothing", leaks.count == 8 && leaks.allSatisfy(\.ok), leaks.filter { !$0.ok }.map(\.text).joined(separator: "; "))

        // 3. Nobody inside becomes root. Root would find no network card either.
        let root = await sh(a, "grep -l '^S' /proc/[0-9]*/status >/dev/null; find / -xdev -perm /6000 -type f 2>/dev/null | wc -l; cat /proc/sys/kernel/modules_disabled; id -u")
        check("nothing in it can become root, no driver can be added", root == "0\n1\n1000", root.replacingOccurrences(of: "\n", with: " "))

        // 4. The browser.
        let up = await browser(a, "start /tmp/http.log")
        check("the browser starts", up as? String == "up", "\(up)")
        let prefs = await browser(a, "prefs") as? [String: Any] ?? [:]
        check("its way to Tor is locked", (prefs["proxy"] as? [Any])?.map { "\($0)" } == ["1", "127.0.0.1", "9150", "1"] && prefs["locked"] as? Bool == true, "\(prefs["proxy"] ?? prefs)")
        check("its sandbox is on, only two add-ons", (prefs["sandbox"] as? Int ?? 0) >= 4 && (prefs["addons"] as? [String])?.sorted() == ["circuits@ciferos", "uBlock0@raymondhill.net"], "\(prefs["addons"] ?? "")")
        // Two sites side by side, and what Tor itself says about the circuits that carried them.
        let ear = try await Ear(g)
        for s in ["a", "b", "a"] { _ = await browser(a, "visit http://\(s).web.test/cgi-bin/visit") }
        let ways = await browser(a, "isolation http://a.web.test/ http://b.web.test/ http://a.web.test/2") as? [[Any]] ?? []
        let labels = ways.map { $0.count > 4 ? "\($0[3])" : "?" }, circuits = try await tor.ask("GETINFO circuit-status")
        func carried(_ label: String) -> Set<String> { Set(circuits.filter { $0.contains("SOCKS_USERNAME=\"\(label)\"") }.compactMap { $0.split(separator: " ").first.map(String.init) }) }
        let one = labels.count == 3 ? carried(labels[0]) : [], two = labels.count == 3 ? carried(labels[1]) : []
        check("two sites never share a circuit, Tor says so itself", !one.isEmpty && !two.isEmpty && one.isDisjoint(with: two) && labels[0] == labels[2], "circuits \(one.sorted().joined(separator: "+")) and \(two.sorted().joined(separator: "+"))")
        let heard = await ear.stop() + circuits
        check("Tor's talk with the Mac names no site", heard.count > 8 && !heard.contains { $0.contains("web.test") }, "\(heard.count) lines" + (heard.first { $0.contains("web.test") }.map { ", like: " + $0.suffix(120) } ?? ""))

        var title = ""
        for _ in 0..<4 where !title.contains("met") && !title.contains("Welcome") { title = await browser(a, "visit http://web.test/cgi-bin/visit") as? String ?? "" }
        check("a site it has never met", title == "We have never met.", title)
        let p = await browser(a, "probe") as? [String: Any] ?? [:]
        check("sites see UTC, English and no real hardware", (p["zone"] as? String == "UTC" || p["zone"] as? String == "Atlantic/Reykjavik") && p["offset"] as? Int == 0 && (p["languages"] as? [String])?.first == "en-US" && p["webgl"] as? Bool == false,
              "zone \(p["zone"] ?? "?"), cores \(p["cores"] ?? "?"), screen \((p["screen"] as? [Int] ?? []).map(String.init).joined(separator: "x")), \(p["agent"] ?? "?")")
        let fonts = p["fonts"] as? [String] ?? []
        check("sites cannot tell ciferOS by its typeface", fonts.contains("Noto Sans") && Set(fonts).isDisjoint(with: ["Geist", "Carlito", "Caladea", "Liberation Sans", "Liberation Serif", "Liberation Mono", "OpenSymbol"]), "they find \(fonts.joined(separator: ", "))")
        check("no WebRTC, no WebGPU, no canvas reading", p["webrtc"] as? String == "undefined" && p["gpu"] as? String == "undefined" && p["canvasHonest"] as? Bool == false, "webrtc \(p["webrtc"] ?? "?"), webgpu \(p["gpu"] ?? "?"), canvas \(p["canvasHonest"] as? Bool == false ? "scrambled" : "readable")")
        let film = try Data(contentsOf: guest.appendingPathComponent("film.mp4")).base64EncodedString(), films = await browser(a, "films \(film)") as? [String: Any] ?? [:]
        let said = films["said"] as? [String] ?? [], frames = films["frames"] as? [Int] ?? [], card = films["card"] as? [String] ?? [], moves = films["moves"] as? Bool ?? false
        check("two films play at once, with sound", said == ["plays", "plays"] && frames.count == 2 && frames.allSatisfy { $0 > 12 } && card == ["RUNNING", "RUNNING"] && moves, "\(said), frames \(frames), card \(card), \(moves ? "it moves" : "it stands still")")
        let again = await browser(a, "visit http://web.test/cgi-bin/visit") as? String ?? ""
        check("the site knows it the second time", again.hasPrefix("Welcome back"), again)

        // 5. Left alone, it talks to nobody.
        let before = Set(try await Self.namesAsked(net).map { $0.split(separator: " ").last.map(String.init) ?? $0 })
        check("the far end keeps an honest list of names", before.contains("web.test"), before.sorted().joined(separator: ", "))
        let quiet = a.switchboard.traffic
        try await Task.sleep(for: .seconds(idle))
        let after = Set(try await Self.namesAsked(net).map { $0.split(separator: " ").last.map(String.init) ?? $0 })
        check("left alone, the browser talks to nobody", after == before && after.allSatisfy { $0.hasSuffix("web.test") }, "\(Int(idle)) s, names seen: \(after.sorted().joined(separator: ", ")), \(a.switchboard.traffic.down + a.switchboard.traffic.up - quiet.down - quiet.up) bytes")

        check("the sound card rests when it is quiet", await sh(a, "cat /proc/asound/card0/pcm0p/sub0/status") == "closed")

        let tried = await sh(a, "cat /tmp/http.log* | grep -oE 'uri=[a-z]+://[^/ ]+' | sort | uniq -c | sort -rn | head -12")
        print("        it wanted to reach:", tried.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", "))

        // 6. Sealing it, and opening it in a machine that has never seen it.
        _ = await browser(a, "bookmark https://keep.example/ Keep-this"); _ = await browser(a, "password correct-horse")
        _ = await sh(a, "mkdir -p ~/Vault/Plans; echo 'the plan' > ~/Vault/Plans/plan.txt; head -c 3000000 /dev/urandom > ~/Vault/film.bin; sha256sum ~/Vault/film.bin | cut -c1-64 > /tmp/sum; ln -s /etc/passwd ~/Vault/link; echo secret > ~/elsewhere.txt; mkdir -p ~/.local/share/org.gnome.TextEditor/drafts; printf 'Nobody saved: this\\nnote' > ~/.local/share/org.gnome.TextEditor/drafts/0; sleep 6")
        let sum = await sh(a, "cat /tmp/sum")
        let keepable = try await a.keepable()
        check("it says what is worth keeping", keepable.files == 2 && keepable.notes == 1 && keepable.loose == 1 && keepable.sites == 3, "\(keepable.files) files, \(keepable.notes) unsaved note, \(keepable.loose) elsewhere, \(keepable.sites) sites")
        // Pages closed before leaving: tabs, groups, windows. Firefox remembers them all, so that a person can have them back.
        _ = await browser(a, "signin until-you-leave"); _ = await browser(a, "shut http://web.test/cgi-bin/visit")
        let remembered = await sh(a, """
            python3 -c "import sys, re, json; sys.path.insert(0, '/usr/lib/cifer'); import keep; print(*sorted(set(re.findall(r'shut-(\\w+)', json.dumps(keep.unpack_tabs((keep.PROFILE / 'sessionstore-backups/recovery.jsonlz4').read_bytes()))))))"
            """)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cifer-attack-\(getpid())"), shelf = Shelf(folder: folder), key = Phrase().identity
        defer { try? FileManager.default.removeItem(at: folder) }
        func seal(_ parts: Set<Part>, loose: Bool = false) async throws -> Card {
            let card = Card(name: "Test", parts: Array(parts)), w = try SessionWriter(card, to: key.recipient, on: shelf)
            do { try await a.pack(parts, loose: loose) { try w.add($0) } } catch {
                print(await sh(a, "cd /tmp; /usr/lib/cifer/keep.py pack \(parts.map(\.rawValue).joined(separator: " ")) \(loose ? "loose" : "") 2>&1 >/dev/null | tail -12"))
                throw error
            }
            try w.finish()
            return card
        }
        let whole = try await seal(Set(Part.allCases)), filesOnly = try await seal([.files]), tabsOnly = try await seal([.tabs, .bookmarks]), signinsOnly = try await seal([.signins]), everyFile = try await seal([.files], loose: true)
        let raw = try Data(contentsOf: shelf.session(whole.id))
        check("sealed, nothing readable is left", ["the plan", "plan.txt", "web.test", "correct-horse", "Keep-this"].allSatisfy { raw.range(of: Data($0.utf8)) == nil }, "\(raw.count / 1024) KB")
        await a.machine.cutPower()

        let b = try await fresh(g, driver)
        check("a new desktop knows nothing", await sh(b, "find ~/Vault -type f | wc -l; ls ~/elsewhere.txt 2>&1 | grep -c 'No such'") == "0\n1")
        let r = try SessionReader(shelf.session(whole.id), [key]), got = try await b.unpack { try r.next() }
        check("the session unpacks", got.refused == 0 && got.files > 5, "\(got.files) files, \(got.refused) refused")
        check("files are back, byte for byte", await sh(b, "cat ~/Vault/Plans/plan.txt; sha256sum ~/Vault/film.bin | cut -c1-64; ls ~/Vault | wc -l; ls ~/elsewhere.txt 2>&1 | grep -c 'No such'") == "the plan\n\(sum)\n3\n1")
        let closed = await sh(b, "cd ~/.mozilla/firefox/cifer; grep -c web.test sessionstore.jsonlz4; grep -rl shut- . | wc -l")
        check("what was closed stays behind, though everything was ticked", remembered == "group last saved tab window" && closed == "1\n0", "Firefox still knew: \(remembered)")
        _ = await browser(b, "start")
        try await Task.sleep(for: .seconds(1))
        let tabs = await browser(b, "tabs") as? [String] ?? []
        // The first browser was told to go there without encryption. That permission must not travel with the session.
        check("open tabs are back, and want encryption again", tabs.contains { $0.hasPrefix("https://web.test/cgi-bin/visit") }, tabs.joined(separator: ", "))
        let known = await browser(b, "visit http://web.test/cgi-bin/visit") as? String ?? ""
        check("still signed in", known == again && known.hasPrefix("Welcome back"), known)
        check("also where that ends with the browser", (await browser(b, "signins") as? [String]) == ["until-you-leave"])
        check("saved passwords are back", (await browser(b, "passwords") as? [String]) == ["correct-horse"])
        let marks = await browser(b, "bookmarks") as? [String: Any] ?? [:]
        check("bookmarks are back", (marks["names"] as? [String])?.contains("Keep-this") == true)
        await b.machine.cutPower()

        // 7. Only what was ticked.
        let d = try await fresh(nil, driver)
        let list = "zstd -dc /tmp/s 2>/dev/null | tar tf - | sort"
        func inside(_ c: Card) async throws -> [String] {
            let r = try SessionReader(shelf.session(c.id), [key])
            var all = Data(); while let x = try r.next() { all += x }
            _ = await sh(d, "rm -f /tmp/s")
            for i in stride(from: 0, to: all.count, by: 90_000) { _ = await sh(d, "echo \(all[(all.startIndex + i)..<min(all.endIndex, all.startIndex + i + 90_000)].base64EncodedString()) | base64 -d >> /tmp/s") }
            return await sh(d, list).split(separator: "\n").map(String.init)
        }
        let only = try SessionReader(shelf.session(filesOnly.id), [key]), n = try await d.unpack { try only.next() }
        check("only files, when only files were ticked", n.files == 3, "\(n.files)")
        let every = try await inside(everyFile)
        check("files outside the Vault folder only when they were ticked", Set(every) == ["Vault/elsewhere.txt", "Vault/film.bin", "Vault/Plans/plan.txt", "Vault/Unsaved notes/Nobody saved this.txt", "about.json"], every.joined(separator: " "))
        let few = try await inside(tabsOnly)
        check("tabs and bookmarks bring no cookies or passwords", few == ["about.json", "browser/places.sqlite", "browser/sessionstore.jsonlz4"], few.joined(separator: " "))
        let deep = await sh(d, """
            mkdir -p /tmp/x && zstd -dc /tmp/s 2>/dev/null | tar xf - -C /tmp/x; python3 - <<'P'
            import sys, sqlite3; sys.path.insert(0, '/usr/lib/cifer'); import keep
            raw = open('/tmp/x/browser/sessionstore.jsonlz4','rb').read(); s = keep.unpack_tabs(raw)
            places = open('/tmp/x/browser/places.sqlite','rb').read()
            print('cookies' in s, len(s['windows'][0]['tabs']) > 0, b'web.test' in places, b'keep.example' in places)
            P
            """.replacingOccurrences(of: "\n            ", with: "\n"))
        check("tabs without their cookies, bookmarks without the history", deep == "False True False True", deep)

        let known2 = try await inside(signinsOnly), alone = await sh(d, "mkdir -p /tmp/y && zstd -dc /tmp/s 2>/dev/null | tar xf - -C /tmp/y; python3 -c \"import sys; sys.path.insert(0, '/usr/lib/cifer'); import keep; s = keep.unpack_tabs(open('/tmp/y/browser/sessionstore.jsonlz4','rb').read()); print([c['name'] for c in s['cookies']], s['windows'])\"")
        check("sign-ins alone bring no tabs", known2.contains("browser/cookies.sqlite") && !known2.contains("browser/places.sqlite") && alone == "['until-you-leave'] [{'tabs': []}]", alone)

        // 8. A session made by an enemy.
        let evil = await sh(d, """
            cd /tmp && rm -rf e && mkdir -p e && cd e && python3 - <<'P'
            import io, tarfile
            t = tarfile.open('/tmp/evil.tar', 'w', format=tarfile.PAX_FORMAT)
            def add(n, data=b'evil', **k):
                i = tarfile.TarInfo(n); i.size = len(data)
                for a, v in k.items(): setattr(i, a, v)
                if i.type != tarfile.REGTYPE: i.size = 0
                t.addfile(i, io.BytesIO(data))
            for n in ('browser/user.js', 'browser/prefs.js', 'browser/extensions/evil@x.xpi', 'browser/extensions.json', 'browser/chrome/userChrome.css', 'browser/handlers.json', 'browser/cert_override.txt',
                      'browser/../../../.bashrc', 'Vault/../.bashrc', 'Vault/../../../tmp/evil1', '/tmp/evil2', '../evil3', 'browser/storage/default/moz-extension+++x/idb/1.sqlite',
                      'browser/storage/default/../../user.js', 'etc/passwd', '.config/autostart/x.desktop', 'browser/pkcs11.txt', 'browser/cert9.db', 'browser/permissions.sqlite', 'browser/content-prefs.sqlite', 'browser/xulstore.json', 'browser/reopen/x'): add(n)
            add('Vault/link', type=tarfile.SYMTYPE, linkname='/tmp'); add('Vault/link/evil4'); add('Vault/hard', type=tarfile.LNKTYPE, linkname='/etc/hostname'); add('Vault/dev', type=tarfile.CHRTYPE, devmajor=1, devminor=1); add('Vault/pipe', type=tarfile.FIFOTYPE)
            add('Vault/good.txt', b'good', mode=0o4777, uid=0, gid=0)
            t.close()
            P
            zstd -qf /tmp/evil.tar -o /tmp/evil.zst; mkdir -p ~/.mozilla; md5sum ~/.bashrc; base64 -w0 /tmp/evil.zst
            """.replacingOccurrences(of: "\n            ", with: "\n"))
        let lines = evil.split(separator: "\n").map(String.init)
        if let packed = lines.last.flatMap({ Data(base64Encoded: $0) }) {
            var sent = false
            let n = try await d.unpack { if sent { return nil }; sent = true; return packed }
            let left = await sh(d, "md5sum ~/.bashrc; find ~/.mozilla/firefox/cifer -type f | wc -l; ls /tmp/evil1 /tmp/evil2 /tmp/evil3 /tmp/evil4 ~/evil* 2>/dev/null | wc -l; find ~/Vault -type l -o -type p -o -type c | wc -l; stat -c '%a %U' ~/Vault/good.txt")
            check("a hostile session gets nothing in but files", left == "\(lines[0])\n0\n0\n0\n600 cifer", left.replacingOccurrences(of: "\n", with: " | ") + ", \(n.refused) refused")
        } else { check("a hostile session gets nothing in but files", false, evil) }
        await d.machine.cutPower()
        await g.machine.cutPower(); await net.machine.cutPower()
        return summary()
    }
}
