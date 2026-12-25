import Foundation

/// A window inside the desktop, as the desktop describes it. Text in here is untrusted.
public struct DesktopWindow: Equatable, Identifiable {
    public let id: Int
    public let app: String, title: String
    public let minimized: Bool, maximized: Bool, active: Bool, fullscreen: Bool
}

/// What could be kept if the desktop were sealed now.
public struct Keepable: Equatable {
    public var files = 0, bytes = 0, sites = 0
    /// Text that was typed and never saved. It is kept with the files.
    public var notes = 0
    /// The same in Writer and Calc: new documents, and changes since the last time they were saved.
    public var documents = 0
    /// Files outside the Vault folder, such as downloads.
    public var loose = 0, looseBytes = 0
    public init() {}
}

/// One finding of the leak test that runs inside the desktop.
public struct LeakCheck: Equatable, Identifiable {
    public let id: String, ok: Bool, text: String
}

/// The parts of a session a person can choose to keep.
public enum Part: String, CaseIterable, Codable { case files, signins, bookmarks, tabs }

public enum DesktopError: LocalizedError {
    case refused(String), silent
    public var errorDescription: String? {
        switch self { case .refused(let why): return why; case .silent: return "The desktop did not answer." }
    }
}

/// The machine people work in. It has a screen, a keyboard, a pointer and a speaker.
/// It has no network card and no disk it could write to.
@MainActor
public final class Desktop {
    enum Port { static let agent: UInt32 = 7000, clock: UInt32 = 7001 }

    public let machine: Machine
    public let switchboard = Switchboard()
    public private(set) var windows: [DesktopWindow] = []
    public var onWindows: (([DesktopWindow]) -> Void)?
    public var onLeakCheck: ((LeakCheck) -> Void)?
    /// Where the wires to Tor end. Until this is set, or when it is gone, they lead nowhere.
    public weak var gateway: Gateway?

    /// When somebody last typed or clicked in here.
    public var touched = Date.distantPast
    /// Says when the keys have to wait, and when they may go on.
    public var onHold: ((Bool) -> Void)?
    /// Whether some of them still wait to go in.
    public var keysWait: (() -> Bool)?

    private var wanted: (CGSize, Double)?, fitted: (CGSize, Double)?, fitting = false
    private var agent: Wire?
    private var next = 1
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]

    static let hardening = "quiet loglevel=1 ipv6.disable=1 init_on_alloc=1 slab_nomerge page_alloc.shuffle=1 randomize_kstack_offset=on "
        + "vsyscall=none panic=-1 systemd.show_status=0 systemd.condition_needs_update=0 vt.global_cursor_default=0 udev.log_level=3"

    public init(_ files: SystemFiles, size: CGSize, cpus: Int, memory: UInt64, keys: String = "us,mac", european: Bool = false,
                testing: Bool = false, console: FileHandle? = nil) throws {
        var spec = MachineSpec(name: "desktop", kernel: files.kernel, initramfs: files.desktop,
                               commandLine: Self.hardening + " cifer.keys=\(keys)" + (european ? " cifer_iso" : "") + (testing ? " cifer.test=1" : "") + (console == nil ? "" : " console=hvc0"),
                               cpus: cpus, memory: memory)
        spec.readOnlyDisks = [files.debian, files.cifer]
        spec.display = size
        spec.speaker = true
        spec.console = console
        machine = try Machine(spec)
    }

    /// Powers on and returns when the desktop is ready for its first window.
    public func start(within seconds: Double = 40) async throws {
        try await machine.start()
        // The only two ports that exist on the Mac's side. Both end in the gateway.
        for port in [Gateway.Port.browser, Gateway.Port.apps] {
            machine.accept(port) { [weak self] wire in
                Task { @MainActor in
                    guard let self, let g = self.gateway else { return wire.close() }
                    await self.switchboard.carry(wire) { try await g.machine.connect(port) }
                }
            }
        }
        let w = try await machine.reach(Port.agent, within: seconds)
        agent = w
        listen(to: w)
        let hello = try await ask("hello")
        take(windows: hello["windows"])
    }

    // MARK: - Conversation

    /// Reads what the desktop says, one line at a time, on a thread of its own. A desktop that talks nonsense or never
    /// ends its line is hung up on, and one that shouts is slowed down to two hundred messages a second.
    private func listen(to wire: Wire) {
        let thread = Thread { [weak self] in
            var line = Data(), credit = 200.0, seen = ContinuousClock.now
            reading: while let some = try? wire.readSome(1 << 18), !some.isEmpty {
                var rest = some[...]
                while let cut = rest.firstIndex(of: 10) {
                    line.append(rest[..<cut])
                    rest = rest[(cut + 1)...]
                    guard let m = Outside.object(line) else { break reading }
                    line = Data()
                    let now = ContinuousClock.now
                    credit = min(200, credit + 200 * ((now - seen) / .seconds(1))) - 1
                    seen = now
                    if credit < 0 { Thread.sleep(forTimeInterval: -credit / 200) }
                    DispatchQueue.main.sync { MainActor.assumeIsolated { self?.receive(m) } }
                    if self == nil { break reading }
                }
                line.append(rest)
                if line.count > 16 << 20 { break }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hungUp() } }
        }
        thread.name = "ciferOS desktop agent"
        thread.start()
    }

    private func receive(_ m: [String: Any]) {
        if let id = m["id"] as? Int {
            guard let c = waiting.removeValue(forKey: id) else { return }
            if let e = m["error"] as? String { c.resume(throwing: DesktopError.refused(Clean.text(e, max: 160))) } else { c.resume(returning: m) }
        } else if m["event"] as? String == "windows" {
            take(windows: m["windows"])
        } else if m["event"] as? String == "leak", let c = Self.leakCheck(m["check"]) {
            onLeakCheck?(c)
        }
    }

    private func hungUp() {
        agent = nil
        let left = waiting
        waiting = [:]
        left.values.forEach { $0.resume(throwing: DesktopError.silent) }
        // The desktop starts its half again after a crash. This half calls back, but never in a hurry:
        // a desktop that hangs up on purpose must not keep the Mac busy.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.agent == nil, self.machine.isRunning, let w = try? await self.machine.reach(Port.agent, within: 20) else { return }
            self.agent = w
            self.listen(to: w)
            if let hello = try? await self.ask("hello") { self.take(windows: hello["windows"]) }
        }
    }

    /// Machines stand still while the Mac sleeps. Websites check the time, so the desktop needs the right one.
    public func setClock() async {
        guard let w = try? await machine.connect(Port.clock) else { return }
        await Task.detached { w.setTimeout(5); try? w.write(String(format: "%.3f\n", Date().timeIntervalSince1970)); _ = try? w.readLine() }.value
    }

    /// Asks for one thing and waits for the answer, but not for ever: a desktop that hangs must not hang the Mac's side.
    @discardableResult
    public func ask(_ what: String, _ fields: [String: Any] = [:], within seconds: Double = 30) async throws -> [String: Any] {
        guard let agent else { throw DesktopError.silent }
        let id = next
        next += 1
        var m = fields
        m["do"] = what
        m["id"] = id
        let raw = try JSONSerialization.data(withJSONObject: m) + Data([10])
        return try await withCheckedThrowingContinuation { c in
            waiting[id] = c
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                MainActor.assumeIsolated { self?.waiting.removeValue(forKey: id)?.resume(throwing: DesktopError.silent) }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do { try agent.write(raw) } catch {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.waiting.removeValue(forKey: id)?.resume(throwing: DesktopError.silent) } }
                }
            }
        }
    }

    private func take(windows raw: Any?) {
        // One by one: the desktop may send millions, and this is the thread that draws the Mac's window.
        let list = (raw as? [Any] ?? []).prefix(200).compactMap { w -> DesktopWindow? in
            guard let w = w as? [String: Any], let key = w["key"] as? Int else { return nil }
            return DesktopWindow(id: key, app: Clean.text(w["app"] as? String ?? "", max: 80), title: Clean.text(w["title"] as? String ?? "", max: 120),
                                 minimized: w["minimized"] as? Bool ?? false, maximized: w["maximized"] as? Bool ?? false,
                                 active: w["active"] as? Bool ?? false, fullscreen: w["fullscreen"] as? Bool ?? false)
        }
        guard list != windows else { return }
        windows = list
        onWindows?(list)
    }

    static func leakCheck(_ raw: Any?) -> LeakCheck? {
        guard let c = raw as? [String: Any], let key = c["key"] as? String, let ok = c["ok"] as? Bool else { return nil }
        return LeakCheck(id: Clean.text(key, max: 20), ok: ok, text: Clean.text(c["text"] as? String ?? "", max: 160))
    }

    // MARK: - What the Mac can ask for

    public func open(_ app: String, url: String? = nil) async throws { try await ask("open", url.map { ["app": app, "url": $0] } ?? ["app": app]) }
    public func window(_ id: Int, _ act: String) async throws { try await ask("window", ["key": id, "act": act]) }
    public func paste(_ text: String) async throws { await afterKeys(); try await ask("paste", ["text": text]) }
    public func copy() async throws -> String { await afterKeys(); return try await ask("copy")["text"] as? String ?? "" }
    /// A Command C may be among the keys that wait. What it copies is what the person means.
    private func afterKeys() async {
        guard keysWait?() == true else { return }
        while keysWait?() == true { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(100))
    }
    public func newBrowser(open: Bool) async throws { try await ask("identity", ["open": open]) }
    public func display(_ size: CGSize, scale: Double) async throws {
        try await ask("display", ["width": Int(size.width), "height": Int(size.height), "scale": scale])
    }
    /// Windows change size faster than the desktop can follow. It gets one size at a time, and in the end the latest.
    public func fit(_ size: CGSize, scale: Double) async {
        wanted = (size, scale)
        guard !fitting else { return }
        fitting = true
        while let w = wanted {
            wanted = nil
            if fitted?.0 != w.0 || fitted?.1 != w.1, (try? await display(w.0, scale: w.1)) != nil { fitted = w }
        }
        fitting = false
    }

    public func leakTest(page: String?) async throws -> [LeakCheck] {
        let r = try await ask("leaktest", page.map { ["page": $0] } ?? [:], within: 120)
        return (r["checks"] as? [Any] ?? []).prefix(40).compactMap(Self.leakCheck)
    }

    public func keepable() async throws -> Keepable {
        let r = try await ask("keepable")
        var k = Keepable()
        let count = { (v: Any?) in max(0, v as? Int ?? 0) }
        k.files = count(r["files"])
        k.bytes = count(r["bytes"])
        k.sites = count(r["sites"])
        k.notes = count(r["notes"])
        k.documents = count(r["documents"])
        k.loose = count(r["loose"])
        k.looseBytes = count(r["looseBytes"])
        return k
    }

    /// The session as one stream of bytes. The Mac does not look inside: it seals what it is given,
    /// up to `room`. No honest session is bigger than the memory the desktop lives in.
    public func pack(_ parts: Set<Part>, loose: Bool = false, room: Int = .max, to sink: @escaping (Data) throws -> Void) async throws {
        let most = min(room, Int(machine.spec.memory))
        let w = try await machine.connect(Port.agent)
        w.setTimeout(60)
        let order = try JSONSerialization.data(withJSONObject: ["do": "pack", "what": parts.map(\.rawValue).sorted() + (loose ? ["loose"] : [])]) + Data([10])
        // To copy what nobody saved, all that is typed in a cell has to be marked for a moment, and the next key would replace
        // it. So the keys wait for the first bytes, which come right after that. Not for long, if a program hangs.
        onHold?(true)
        let patience = Task { try await Task.sleep(for: .seconds(5)); onHold?(false) }
        defer { patience.cancel(); onHold?(false) }
        let free = { @Sendable in _ = Task { @MainActor in patience.cancel(); self.onHold?(false) } }
        let got = try await Task.detached { () -> Int in
            defer { w.close() }
            try w.write(order)
            guard try w.readLine(max: 200) == "{\"ok\":true}" else { throw DesktopError.silent }
            var n = 0
            while true {
                let d = try w.readSome(1 << 20)
                if d.isEmpty { return n }
                if n == 0 { free() }
                n += d.count
                if n > most { throw DesktopError.refused("This session is bigger than the space there is for it.") }
                try sink(d)
            }
        }.value
        // Half a session must never be sealed as if it were a whole one.
        let end = try await ask("packed")
        if end["silent"] as? Bool == true { throw DesktopError.refused("Something in Documents or Spreadsheets is not saved and cannot be copied. If you are in the middle of a formula, finish it first. Or save it there, or seal again to go without it.") }
        if let folder = end["long"] as? String { throw DesktopError.refused("The path of a file in “\(Clean.text(folder, max: 120))” is too long to be sealed. Move or rename a folder in there, then seal again.") }
        if end["huge"] as? Bool == true { throw DesktopError.refused("This is too much to open again in a new desktop. Delete something big first" + (loose ? ", or leave out the files outside the Vault folder." : ".")) }
        guard end["whole"] as? Bool == true, end["sent"] as? Int == got, got > 0 else { throw DesktopError.refused("The desktop did not hand over the whole session.") }
    }

    public struct Unpacked { public let files: Int, bytes: Int, refused: Int, tabs: Bool }

    /// Gives a fresh desktop the bytes an earlier one packed. `source` returns nil at the end.
    public func unpack(from source: @escaping () throws -> Data?) async throws -> Unpacked {
        let w = try await machine.connect(Port.agent)
        w.setTimeout(120)
        return try await Task.detached {
            defer { w.close() }
            try w.write("{\"do\":\"unpack\"}\n")
            while let d = try source() { try w.write(d) }
            w.finishWriting()
            let answer = try Outside.object(Data(w.readLine(max: 2000).utf8)) ?? [:]
            if let e = answer["error"] as? String { throw DesktopError.refused(Clean.text(e, max: 160)) }
            return Unpacked(files: answer["files"] as? Int ?? 0, bytes: answer["bytes"] as? Int ?? 0, refused: answer["refused"] as? Int ?? 0, tabs: answer["tabs"] as? Bool ?? false)
        }.value
    }
}

/// JSON that somebody else wrote. Apple's reader goes one level deeper into its own stack for every bracket, and a few
/// hundred of them crash the thread it runs on. So the depth is counted first. A zero byte would mean another encoding,
/// in which counting brackets this way could be fooled.
public enum Outside {
    public static func isShallow(_ d: Data) -> Bool {
        d.withUnsafeBytes { raw in
            var depth = 0, inText = false, escaped = false
            for b in raw {
                if b == 0 { return false }
                if escaped { escaped = false; continue }
                if inText { if b == 92 { escaped = true } else if b == 34 { inText = false }; continue }
                if b == 34 { inText = true } else if b == 91 || b == 123 { depth += 1; if depth > 24 { return false } } else if b == 93 || b == 125 { depth -= 1 }
            }
            return true
        }
    }
    public static func object(_ d: Data) -> [String: Any]? { isShallow(d) ? (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] : nil }
}

/// Text that came out of the desktop, made safe to draw next to the Mac's own words:
/// no control characters, no invisible marks and nothing that flips the reading direction.
public enum Clean {
    public static func text(_ s: String, max: Int) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars.prefix(max * 16) {        // it may be a book, and nobody would see the rest
            switch u.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: out.append(" ")
            default: out.append(u)
            }
        }
        let one = String(out).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return one.count > max ? String(one.prefix(max - 1)) + "…" : one
    }

    /// What a file from the other side may be called on this one: a name and never a path, nothing hidden, nothing that makes
    /// one kind of file look like another, and short enough for every disk. Its ending stays, whatever else has to go.
    public static func fileName(_ s: String) -> String {
        let end = String(String.UnicodeScalarView(s.unicodeScalars.suffix(2000)))       // no real name is longer, and it stands at the end
        let last = end.precomposedStringWithCanonicalMapping.split(separator: "/").last.map(String.init) ?? ""
        let name = String(text(last.replacingOccurrences(of: ":", with: "-"), max: 255).drop { $0 == "." || $0 == " " })
        guard !name.isEmpty else { return "File" }
        let dot = name.lastIndex(of: ".").flatMap { name[$0...].utf8.count <= 20 ? $0 : nil } ?? name.endIndex
        var stem = String(name[..<dot])
        while stem.utf8.count + name[dot...].utf8.count > 200 { stem.removeLast() }
        return (stem.isEmpty ? "File" : stem) + name[dot...]
    }
}
