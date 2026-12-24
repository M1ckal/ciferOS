import SwiftUI
import CiferKit

/// The whole computer as the person sees it: off, starting, on, being left, gone.
@MainActor @Observable
final class Computer {
    enum Phase: Equatable { case launch, starting, on, leaving, gone, broken(String) }
    enum Line: Equatable { case offline, connecting(Int, String), connected, cut, failed(String) }
    enum Panel { case proof, vault }

    // What the interface draws.
    private(set) var phase = Phase.launch
    private(set) var line = Line.offline
    private(set) var gatewayAt: Double?
    private(set) var desktopAt: Double?
    private(set) var torAt: Double?
    private(set) var windows: [DesktopWindow] = []
    private(set) var opening: Set<String> = []
    private(set) var route: [TorControl.Hop] = []
    private(set) var hardware: Hardware?
    private(set) var gatewayHardware: Hardware?
    private(set) var down = 0.0
    private(set) var up = 0.0
    private(set) var history = [Double](repeating: 0, count: 60)
    private(set) var traffic = Switchboard.Traffic()
    private(set) var checks: [LeakCheck] = []
    private(set) var testing = false
    private(set) var memory: UInt64 = 0
    private(set) var note: Note?
    var panel: Panel?
    var palette = false
    let settings = Settings()
    let keeper = Keeper()
    let crossing = Crossing()

    struct Note: Equatable, Identifiable { let id = UUID(); let text: String; var symbol: String? }

    // The machines.
    private(set) var desktop: Desktop?
    private var gateway: Gateway?
    private var tor: TorControl?
    private var ticking: Task<Void, Never>?
    private var world: Dev.World?
    /// The size of the screen the desktop will get, kept up to date by the window.
    var screen = CGSize(width: 1440, height: 860)
    var scale = 1.0
    private var pixels: CGSize { CGSize(width: (screen.width * scale / 8).rounded(.down) * 8, height: (screen.height * scale).rounded(.down)) }

    var fullscreen: Bool { windows.contains { $0.fullscreen && $0.active } }

    // MARK: - On

    /// The launch screen asks how to connect before the very first start.
    var askRoute = false
    func startAsking() { if settings.route == nil { withAnimation(.cifer()) { askRoute = true } } else { start() } }

    /// Starts a new computer. `restore` names a session that was sealed earlier.
    func start(restore: String? = nil) {
        guard phase == .launch || phase == .gone || isBroken, let route = settings.route else { return }
        show(.starting, 0.6) { reset() }
        let began = Date()
        Task { [self] in
            do {
                let files = SystemFiles(folder: Files.root.appendingPathComponent("System"))
                memory = min(max(ProcessInfo.processInfo.physicalMemory / 4, 3 << 30), 8 << 30)
                let size = pixels
                let d = try Desktop(files, size: size, cpus: max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)),
                                    memory: memory, keys: Keyboard.current, european: Keyboard.isEuropean, testing: Dev.allowed)
                d.onWindows = { [weak me = self] w in me?.take(w) }
                d.onLeakCheck = { [weak me = self] c in withAnimation(.cifer(0.3)) { me?.checks.append(c) } }
                d.machine.onStop = { [weak me = self] _ in me?.lost() }
                desktop = d
                hardware = d.machine.hardware

                // Side by side: a gateway in trouble must not keep the desktop from opening.
                if route != .offline {
                    line = .connecting(0, "Starting the gateway")
                    Task {
                        do { try await raiseGateway(for: d, files, route, began) }
                        catch { if desktop === d, line != .cut { withAnimation(.cifer()) { line = .failed(Self.explain(error)) } } }
                    }
                }
                try await d.start()
                if scale != 1 || pixels != size { await d.fit(pixels, scale: scale) }     // the window may have changed size meanwhile
                withAnimation(.cifer(0.5)) { desktopAt = Date().timeIntervalSince(began) }
                var opened = false, tabs = false
                if let restore {
                    // A session that does not open is no reason to lose the desktop: the panel says what happened.
                    do { tabs = try await keeper.open(restore, into: d, online: whenConnected); opened = true } catch { keeper.problem = Self.explain(error) }
                }
                tick()
                try await Task.sleep(for: .milliseconds(520))
                show(.on, 0.8) { if restore != nil, !opened { panel = .vault } }
                if tabs { open("browser") }
                say(opened ? "Welcome back. Your session is open." : "Press ⌘K for anything.", opened ? "checkmark" : nil)
            } catch {
                await stop()
                show(.broken(Self.explain(error)))
            }
        }
    }

    private func raiseGateway(for d: Desktop, _ files: SystemFiles, _ way: Settings.Way, _ began: Date) async throws {
        world = try await Dev.world(files)
        guard desktop === d else { return }
        let g = try Gateway(files, network: world?.network ?? .nat, testnet: world != nil)
        gateway = g
        d.gateway = g
        gatewayHardware = g.machine.hardware
        try await g.start()
        guard gateway === g else { return }
        withAnimation(.cifer(0.5)) { gatewayAt = Date().timeIntervalSince(began) }
        connect(g, way, began)
    }

    /// The person stops waiting for Tor: the desktop opens without the session it was going to bring.
    private var impatient = false
    func stopWaiting() { impatient = true }

    /// Waits for Tor, which can take half a minute, but not for ever.
    private func whenConnected() async throws {
        impatient = false
        for _ in 0..<900 {
            if impatient { throw Keeper.Trouble.later }
            if line == .connected { return }
            if line == .offline { throw Keeper.Trouble.notConnected }
            if case .failed(let why) = line { throw DesktopError.refused(why) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw TorLine.Failure.slow
    }

    var isBroken: Bool { if case .broken = phase { return true }; return false }

    private func reset() {
        line = .offline; gatewayAt = nil; desktopAt = nil; torAt = nil
        windows = []; opening = []; route = []; checks = []; testing = false
        down = 0; up = 0; history = [Double](repeating: 0, count: 60); traffic = Switchboard.Traffic()
        panel = nil; palette = false; note = nil; stalled = false; hushed = false; choosingWay = false; closing = false; crossing.saved = false
    }

    static func explain(_ e: Error) -> String {
        if let r = e as? Gateway.Refused {
            if r.order.contains("no address") { return "macOS gave the gateway no network address. A firewall or a VPN on this Mac can be the reason." }
            if r.order.contains("no network card") { return "The gateway found no network card." }
            return "Tor did not start."
        }
        let n = e as NSError
        if n.domain == "VZErrorDomain", n.code == 1 || n.code == 2 { return "This Mac did not allow a new machine. \(n.localizedDescription)" }
        return n.localizedDescription
    }

    // MARK: - The line

    private func connect(_ g: Gateway, _ choice: Settings.Way, _ began: Date) {
        withAnimation(.cifer()) { line = .connecting(0, "Starting Tor") }
        watch(g)
        Task {
            do {
                try await g.connect(choice == .bridge ? .bridges(settings.bridges) : .direct, memory: await keeper.gatewayMemory(), testnet: Dev.directions(world, choice))
                let t = try await g.tor()
                tor = t
                for await e in t.events {
                    guard gateway === g else { break }
                    await hear(e, began)
                }
            } catch {
                if gateway === g, line != .cut { withAnimation(.cifer()) { line = .failed(Self.explain(error)) } }
            }
        }
    }

    /// Twenty seconds without a step forward is not slow, it is stuck. Often the network blocks Tor.
    private func watch(_ g: Gateway) {
        stalled = false; hushed = false
        Task {
            var last = -1, since = Date()
            while gateway === g, torAt == nil {
                try? await Task.sleep(for: .seconds(1))
                guard case .connecting(let p, _) = line else { since = Date(); continue }
                if p != last { last = p; since = Date() }
                let stuck = Date().timeIntervalSince(since) > 20
                if stuck != stalled { withAnimation(.cifer()) { stalled = stuck } }
            }
            if gateway === g, stalled { withAnimation(.cifer()) { stalled = false } }
        }
    }

    // What the person sees when the network does not work, and what they can do about it.
    enum Trouble: Equatable { case blocked, stopped(String) }
    private(set) var stalled = false
    private var hushed = false
    var choosingWay = false
    var trouble: Trouble? {
        guard phase == .on, !hushed, !choosingWay else { return nil }
        if case .failed(let why) = line { return .stopped(why) }
        return stalled ? .blocked : nil
    }
    func hush() { withAnimation(.cifer(0.3)) { hushed = true } }

    /// A new gateway for the desktop that is already open. The old one is switched off first, and the desktop keeps everything it has.
    func reconnect() {
        guard phase == .on, let desktop, let way = settings.route else { return }
        let began = Date()
        withAnimation(.cifer()) { choosingWay = false; stalled = false; hushed = false; line = way == .offline ? .offline : .connecting(0, "Starting a new gateway"); route = [] }
        Task {
            await restGateway()
            desktop.switchboard.cut = false
            gatewayAt = nil; torAt = nil; gatewayHardware = nil
            guard way != .offline, gateway == nil, self.desktop === desktop else { return }
            do { try await raiseGateway(for: desktop, SystemFiles(folder: Files.root.appendingPathComponent("System")), way, began) }
            catch { withAnimation(.cifer()) { line = .failed(Self.explain(error)) } }
        }
    }

    private func hear(_ e: TorControl.Event, _ began: Date) async {
        switch e {
        case .bootstrap(let p, let what):
            if p >= 100 {
                if line != .cut { withAnimation(.cifer(0.6)) { line = .connected }; bridgeToVault() }
                if torAt == nil { torAt = Date().timeIntervalSince(began); await drawRoute(); remember() }
            } else if line != .cut { withAnimation(.cifer(0.4)) { line = .connecting(p, what) } }
        case .circuit(_, let built, let path):
            if built, path.count == 3, route.isEmpty || !recentRoute { await show(path) }
        case .bandwidth: break
        case .closed:
            guard line != .offline else { break }
            keeper.dial = nil
            if phase == .on || phase == .starting { withAnimation(.cifer()) { line = .failed("Tor stopped. Nothing can leave until you reconnect.") } }
        }
    }

    /// The keeper reaches CIFER Vault through the gateway's third door, and has no other way.
    private func bridgeToVault() {
        keeper.dial = { [weak gateway] in
            guard let gateway else { throw TorLine.Failure.unreachable }
            return try await gateway.dial(String(Vault.production.dropFirst("https://".count)))
        }
    }

    private var routeSince = Date.distantPast
    private var recentRoute: Bool { Date().timeIntervalSince(routeSince) < 20 }

    private func show(_ path: [String]) async {
        guard let tor else { return }
        let hops = await tor.hops(path)
        guard !hops.isEmpty else { return }
        withAnimation(.cifer(0.7)) { route = hops; routeSince = Date() }
    }

    /// Picks a circuit that is ready and shows the countries on its way.
    private func drawRoute() async {
        guard let tor, let lines = try? await tor.ask("GETINFO circuit-status") else { return }
        for l in lines.reversed() {
            let f = l.split(separator: " ")
            if f.count > 2, f[1] == "BUILT" {
                let path = f[2].split(separator: ",").map(String.init)
                if path.count == 3 { return await show(path) }
            }
        }
    }

    /// Entry guards are chosen once and kept: changing them at every start would make tracing easier.
    /// Tor writes them down half a minute after it found them, and again when it stops.
    private func remember() {
        guard let g = gateway else { return }
        Task {
            var pause = 40.0
            while gateway === g {
                try? await Task.sleep(for: .seconds(pause)); pause = 600
                if gateway === g, torAt != nil, let m = try? await g.memory() { keeper.keepGatewayMemory(m) }
            }
        }
    }
    /// The gateway's last minute: every wire is closed, Tor stops and its guards are kept, the power goes.
    private func restGateway() async {
        guard let g = gateway else { return }
        let knew = torAt != nil
        gateway = nil; keeper.dial = nil
        desktop?.switchboard.cut = true
        tor?.close(); tor = nil
        if knew, let m = try? await g.rest() { keeper.keepGatewayMemory(m) }
        await g.machine.cutPower()
    }

    func newIdentity() {
        guard line == .connected, let tor, let desktop else { return }
        Task {
            let had = windows.contains { $0.app == "browser" }
            desktop.switchboard.cut = true                  // every old connection ends, whichever app opened it
            try? await tor.newIdentity()
            try? await desktop.newBrowser(open: had)
            if line != .cut { desktop.switchboard.cut = false }
            withAnimation(.cifer()) { route = [] }
            routeSince = .distantPast
            say("New identity. New routes and an empty browser.", "arrow.triangle.2.circlepath")
            try? await Task.sleep(for: .seconds(1))
            await drawRoute()
        }
    }

    func toggleCut() {
        guard let desktop else { return }
        let cut = line != .cut
        desktop.switchboard.cut = cut
        if cut { keeper.dial = nil } else if torAt != nil { bridgeToVault() }
        withAnimation(.cifer(0.4)) { line = cut ? .cut : torAt != nil ? .connected : .connecting(0, "Starting Tor") }
    }

    // MARK: - Inside

    private func take(_ w: [DesktopWindow]) {
        withAnimation(.cifer(0.35)) {
            windows = w
            opening.subtract(w.map(\.app))
        }
    }

    func open(_ app: String, url: String? = nil) {
        guard let desktop else { return }
        if url == nil, let w = windows.last(where: { $0.app == app }) {
            Task { try? await desktop.window(w.id, "focus") }
        } else {
            withAnimation(.cifer(0.3)) { _ = opening.insert(app) }
            Task {
                do { try await desktop.open(app, url: url) } catch { say(Self.explain(error)) }
                try? await Task.sleep(for: .seconds(6))
                opening.remove(app)
            }
        }
    }

    func newWindow(_ app: String) { Task { try? await desktop?.open(app) } }
    func window(_ id: Int, _ act: String) { Task { try? await desktop?.window(id, act) } }

    func pasteFromMac() {
        guard let desktop, let text = Dev.clipboard.string(forType: .string), !text.isEmpty else { return say("There is no text on the Mac's clipboard.") }
        Task {
            try? await desktop.paste(text)
            say("Ready to paste, once.", "doc.on.clipboard")
        }
    }

    func copyToMac() {
        guard let desktop else { return }
        Task {
            guard let text = try? await desktop.copy(), !text.isEmpty else { return say("Nothing was copied in the desktop.") }
            // Stays on this Mac instead of travelling to your other devices, and asks clipboard managers not to keep it.
            let board = Dev.clipboard
            board.prepareForNewContents(with: .currentHostOnly)
            board.setString(text, forType: .string)
            board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            say("Copied to your Mac.", "arrow.up.doc.on.clipboard")
        }
    }

    func leakTest() {
        guard let desktop, !testing else { return }
        withAnimation(.cifer()) { checks = []; testing = true }
        let page = line == .connected ? Dev.page ?? "https://check.torproject.org/api/ip" : nil
        Task {
            _ = try? await desktop.leakTest(page: page)
            withAnimation(.cifer()) { testing = false }
        }
    }

    func say(_ text: String, _ symbol: String? = nil) {
        let n = Note(text: text, symbol: symbol)
        withAnimation(.cifer(0.4)) { note = n }
        Task {
            try? await Task.sleep(for: .seconds(3.2))
            if note == n { withAnimation(.cifer(0.4)) { note = nil } }
        }
    }

    private func tick() {
        ticking = Task {
            // Keeps macOS from slowing the wires down when the window is hidden. The Mac may still sleep.
            let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "A desktop is open")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            var last = desktop?.switchboard.traffic ?? traffic, before = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // A second that took longer than that: the Mac slept, or its clock was changed.
                if abs(Date().timeIntervalSince(before) - 1) > 4 { await gateway?.setClock(); await desktop?.setClock() }
                before = Date()
                guard let now = desktop?.switchboard.traffic else { return }
                down = Double(now.down - last.down); up = Double(now.up - last.up)
                last = now
                traffic = now
                history.removeFirst(); history.append(down + up)
            }
        }
    }

    // MARK: - Off

    func askToLeave() {
        guard phase == .on else { return }
        if crossing.moving != nil { return say("One moment. A file is still on its way.") }
        show(.leaving) { panel = nil; palette = false; crossing.close() }
        Task { await keeper.look(at: desktop) }
    }

    func stay() { if !closing { show(.on, 0.4) } }

    // MARK: - Keeping

    func sealNow() {
        guard let desktop else { return }
        Task { if await keeper.seal(desktop) { say("Sealed.", "lock.fill") } }
    }

    func sealAndLeave() {
        guard let desktop else { return }
        Task { if await keeper.seal(desktop, then: { withAnimation(.cifer(0.3)) { self.closing = true } }) { forget(sealed: true) } }
    }

    func openHere(_ id: String) {
        guard let desktop else { return }
        Task {
            do {
                if try await keeper.open(id, into: desktop, online: whenConnected) { open("browser") }
                say("Your session is open.", "checkmark")
            } catch Strongbox.Failure.cancelled {} catch Age.Failure.wrongKey { keeper.askForWords(of: id) } catch { withAnimation(.cifer(0.3)) { keeper.problem = Self.explain(error) } }
        }
    }

    /// Turns everything off. What was not sealed before this call does not exist after it.
    func forget(sealed: Bool = false) {
        // Asked now, because stopping makes the keeper forget which session this desktop has.
        let rest: Left = sealed ? .sealed : keeper.current == nil ? .nothing : .earlier
        withAnimation(.cifer(0.3)) { closing = true }
        Task {
            await restGateway()
            await stop()
            show(.gone, 0.9) { left = rest }
        }
    }
    /// What there still is when the desktop is gone. `earlier` is a session that was sealed, or opened, before the rest was forgotten.
    enum Left { case nothing, earlier, sealed }
    private(set) var left = Left.nothing
    /// The question is answered and the machines are on their way out.
    private(set) var closing = false

    func again() { show(.launch, 0.6) }

    /// Every change of screen goes through here. SwiftUI can redraw because of an earlier change in the very same
    /// moment, still see the old screen, and never hear of the new one. The second change makes it look again.
    private func show(_ next: Phase, _ seconds: Double = 0.5, with others: () -> Void = {}) {
        withAnimation(.cifer(seconds)) { phase = next; others() }
        withAnimation(.cifer(seconds)) { turn += 1 }
    }
    private(set) var turn = 0

    private func stop() async {
        await crossing.end()
        ticking?.cancel()
        tor?.close()
        let machines = [desktop?.machine, gateway?.machine].compactMap { $0 }
        machines.forEach { $0.onStop = nil }
        await withTaskGroup(of: Void.self) { g in for m in machines { g.addTask { await m.cutPower() } } }
        desktop = nil; gateway = nil; tor = nil; world = nil
        windows = []
        let phrase = keeper.wordsWritten ? nil : keeper.phrase
        keeper.lock()
        keeper.remind(phrase)
    }

    /// The desktop powered off by itself.
    private func lost() {
        guard phase == .on || phase == .starting || phase == .leaving else { return }
        Task { await stop(); show(.broken("The desktop switched off by itself. What you had not kept is gone.")) }
    }

    #if CIFER_DEV
    func order(_ s: String) async -> String { (try? await gateway?.order(s)) ?? "no answer" }
    func loseGateway() async { await gateway?.machine.cutPower() }
    #endif

    /// The panic key. The screen goes first, then the power, then the app.
    func vanish() {
        NSApp.windows.forEach { $0.orderOut(nil) }
        Task { await stop(); await Crossing.forgetBeforeTheEnd(); exit(0) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { exit(0) }
    }
}

/// The little this app remembers about you: how to reach the network, and whether to hide the window. No history, no names, no dates.
@MainActor @Observable
final class Settings {
    enum Way: String, Codable, CaseIterable { case tor, bridge, offline }
    var route: Way? { didSet { save() } }
    var bridges: [String] { didSet { save() } }
    var hidden: Bool { didSet { save() } }
    private static var url: URL { Keeper.folder.appendingPathComponent("route.json") }
    private struct Stored: Codable { var route: Way?; var bridges: [String]; var hidden: Bool? }

    init() {
        let s = (try? Data(contentsOf: Self.url)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        route = s?.route
        bridges = s?.bridges ?? []
        hidden = s?.hidden ?? false
    }
    private func save() {
        if let d = try? JSONEncoder().encode(Stored(route: route, bridges: bridges, hidden: hidden ? true : nil)) { try? Keeper.write(d, Self.url) }
    }
}
