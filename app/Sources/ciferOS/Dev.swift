import SwiftUI
import AppKit
import CiferKit
#if CIFER_DEV
import ScreenCaptureKit
#endif

extension View {
    /// Notes which screens are really drawn, so tests can hold that against what the app believes.
    @ViewBuilder func seen(_ name: String?) -> some View {
        #if CIFER_DEV
        onAppear { if let name { Dev.seen.insert(name) } }.onDisappear { if let name { Dev.seen.remove(name) } }
        #else
        self
        #endif
    }
}

/// Test hooks. They work only when the app is compiled with CIFER_DEV. In the app people get, nothing can switch them on.
enum Dev {
    #if CIFER_DEV
    static let allowed = true
    @MainActor static var seen = Set<String>()
    private static let pretend = Double(ProcessInfo.processInfo.environment["CIFEROS_SCALE"] ?? "")
    #else
    static let allowed = false
    private static let pretend: Double? = nil
    #endif
    /// Pixels per point: 2 on a Retina screen. Tests can pretend.
    @MainActor static func sharpness(_ w: NSWindow?) -> Double { pretend ?? Double(w?.backingScaleFactor ?? 1) }

    @MainActor final class World {
        let network: MachineSpec.Network, client: [String], machine: Machine
        init(network: MachineSpec.Network, client: [String], machine: Machine) { self.network = network; self.client = client; self.machine = machine }
    }

    /// With CIFEROS_TESTNET set, the "internet" is a private Tor network inside another machine.
    @MainActor static func world(_ files: SystemFiles) async throws -> World? {
        #if CIFER_DEV
        guard ProcessInfo.processInfo.environment["CIFEROS_TESTNET"] != nil else { return nil }
        if raising == nil { raising = Task { try await raise(files) } }
        return try await raising!.value
        #else
        return nil
        #endif
    }
    /// Like the real one, the test network is there before the app asks for it and stays when a desktop goes.
    #if CIFER_DEV
    @MainActor private static var raising: Task<World, Error>?
    @MainActor private static func raise(_ files: SystemFiles) async throws -> World {
        let cable = TappedCable(record: false)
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
        keep = cable
        // The far end of the private network hands visitors of "app.vault.cifer.network" to the stand-in on this Mac.
        if let port = ProcessInfo.processInfo.environment["CIFEROS_VAULT"].flatMap(UInt16.init) {
            m.accept(8443) { far in if let near = try? Wire.loopback(port) { vaultWires.join(desktop: far, gateway: near) } else { far.close() } }
        }
        return World(network: .cable(cable.left), client: client, machine: m)
    }
    #endif

    /// What a gateway is told about the test network. CIFEROS_BLOCKED plays a network that blocks Tor: only a bridge gets through.
    @MainActor static func directions(_ w: World?, _ way: Settings.Way) -> [String] {
        guard let w else { return [] }
        guard way == .tor, ProcessInfo.processInfo.environment["CIFEROS_BLOCKED"] != nil else { return w.client }
        return w.client.map { $0.replacingOccurrences(of: "orport=5000", with: "orport=5999").replacingOccurrences(of: ":7000 ", with: ":7999 ") }
    }

    /// Tests keep their sealed things in a folder of their own and trust their own stand-in for CIFER Vault.
    #if CIFER_DEV
    static let home: URL? = ProcessInfo.processInfo.environment["CIFEROS_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("ciferOS-dev")
    static let anchors: [SecCertificate] = ProcessInfo.processInfo.environment["CIFEROS_CA"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        .flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }.map { [$0] } ?? []
    #else
    static let home: URL? = nil
    static let anchors: [SecCertificate] = []
    #endif

    /// The page for the leak test. The private network has one of its own.
    #if CIFER_DEV
    static var page: String? { ProcessInfo.processInfo.environment["CIFEROS_TESTNET"] == nil ? nil : "http://web.test/" }
    #else
    static let page: String? = nil
    #endif

    /// Tests never touch the person's own clipboard, and can pretend to have another keyboard: CIFEROS_KEYS=fr,mac,european.
    #if CIFER_DEV
    static var clipboard: NSPasteboard { NSPasteboard(name: .init("network.cifer.os.test.\(getpid())")) }
    static let keys: (layout: String, european: Bool)? = ProcessInfo.processInfo.environment["CIFEROS_KEYS"].map { ($0.replacingOccurrences(of: ",european", with: ""), $0.hasSuffix(",european")) }
    #else
    static var clipboard: NSPasteboard { .general }
    static let keys: (layout: String, european: Bool)? = nil
    #endif

    #if CIFER_DEV
    @MainActor static var keep: TappedCable?
    @MainActor static let vaultWires = Switchboard()

    /// Lines on standard input drive the app: "start", "open browser", "panel proof", "shot /path.png".
    @MainActor static func listen(_ c: Computer) {
        Task { _ = try? await world(SystemFiles(folder: Files.root.appendingPathComponent("System"))) }
        Thread.detachNewThread {
            var driven = false
            while let line = readLine() {
                driven = true
                let w = line.split(separator: " ", maxSplits: 1).map(String.init)
                guard let verb = w.first else { continue }
                let rest = w.count > 1 ? w[1] : ""
                DispatchQueue.main.async { MainActor.assumeIsolated { run(c, verb, rest) } }
            }
            // Whoever gave the orders is gone, and nobody else would close this window.
            if driven { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) } }
        }
    }

    @MainActor private static func run(_ c: Computer, _ verb: String, _ rest: String) {
        switch verb {
        case "route": c.settings.route = .init(rawValue: rest)
        case "start": c.start()
        case "open": let p = rest.split(separator: " ", maxSplits: 1).map(String.init); c.open(p[0], url: p.count > 1 ? p[1] : nil)
        case "panel": withAnimation(.cifer(0.45)) { c.panel = rest == "proof" ? .proof : rest == "vault" ? .vault : nil }
        case "palette": withAnimation(.cifer(0.3)) { c.palette.toggle() }
        case "reconnect": c.reconnect()
        case "ways": withAnimation(.cifer()) { c.choosingWay.toggle() }
        case "bridges": c.settings.bridges = Bridges.read(rest.replacingOccurrences(of: "|", with: "\n")).lines
        case "leaktest": c.leakTest()
        case "cut": c.toggleCut()
        case "identity": c.newIdentity()
        case "leave": c.askToLeave()
        case "stay": c.stay()
        case "forget": c.forget()
        case "again": c.again()
        case "vanish": c.vanish()
        case "sh": Task { let r = try? await c.desktop?.ask("shell", ["run": rest, "wait": 30], within: 40); print(r?["out"] as? String ?? "no answer"); fflush(stdout) }
        case "size": let s = rest.split(separator: "x").compactMap { Double($0) }; NSApp.windows.first?.setContentSize(NSSize(width: s[0], height: s[1]))
        case "shot": Task { await shoot(rest) }
        case "film": Task { await film(rest) }
        case "state": print("state", c.phase, c.line, "gateway", c.gatewayAt ?? -1, "desktop", c.desktopAt ?? -1, "tor", c.torAt ?? -1, c.windows.map(\.app), c.route, c.traffic, "trouble", c.trouble as Any,
                            "checks \(c.checks.filter(\.ok).count)/\(c.checks.count)", "reminder", seen.contains("reminder") ? "shown" : "none", "seen", seen.subtracting(["reminder"]).sorted().joined(separator: "+") + ".")
        case "hide": (NSApp.delegate as? AppDelegate)?.toggleHidden()
        case "sharing": print("sharing", NSApp.windows.contains { $0.sharingType == .none } ? "hidden" : "shown")
        case "clip": clipboard.clearContents(); clipboard.setString(rest, forType: .string)
        case "pastein": c.pasteFromMac()
        case "copyout": c.copyToMac()
        case "clipread": print("clip", clipboard.string(forType: .string) ?? "nothing", clipboard.types?.map(\.rawValue) ?? [])
        case "click": Task { await click(rest) }
        case "keys", "typed":
            let before = typing          // one keyboard has one pair of hands
            typing = Task { await before?.value; await press(rest, whole: verb == "typed") }
        case "order": Task { print("order", rest, "->", await c.order(rest)); fflush(stdout) }
        case "losegateway": Task { await c.loseGateway() }
        case "losedesktop": Task { if let m = c.desktop?.machine { await m.cutPower(); m.onStop?(nil) } }
        case "bridgeline": Task { print("bridgeline", await bridge() ?? "none"); fflush(stdout) }
        case "quit": exit(0)
        default: if !DevVault.run(c, verb, rest), !DevCrossing.run(c, verb, rest) { print("unknown:", verb) }
        }
        fflush(stdout)
    }

    /// The private network's own obfs4 bridge, as its owner would mail it.
    @MainActor private static func bridge() async -> String? {
        guard let w = try? await world(SystemFiles(folder: Files.root.appendingPathComponent("System"))), let wire = try? await w.machine.connect(8003) else { return nil }
        wire.setTimeout(60)
        return try? await Task.detached { try wire.readLine() }.value
    }

    /// Without this the first click on a window that is not in front only brings it to the front, and ours never is.
    final class Eager: NSHostingView<AnyView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    /// "click 640 820": presses whatever lies at that point of the window, counted from the top left. A third word makes it the right button.
    /// The Mac's own pointer stays where it is.
    @MainActor private static var clicks = 100
    @MainActor private static func click(_ at: String) async {
        let n = at.split(separator: " ").compactMap { Double($0) }
        guard n.count >= 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 }), let root = w.contentView else { return print("click: no window") }
        let p = CGPoint(x: n[0], y: root.bounds.height - n[1])
        guard let v = root.hitTest(root.superview?.convert(p, from: nil) ?? p) else { return print("click \(at): nothing there") }
        clicks += 1
        if at.hasSuffix("right") {
            // macOS keeps right clicks from a window that is not in front, and only this kind of event knows its button. It is never posted.
            for t in [CGEventType.rightMouseDown, .rightMouseUp] {
                guard let c = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: p.x, y: NSScreen.screens[0].frame.height - p.y), mouseButton: .right), let e = NSEvent(cgEvent: c) else { return }
                if t == .rightMouseDown { v.rightMouseDown(with: e) } else { v.rightMouseUp(with: e) }
                try? await Task.sleep(for: .milliseconds(80))
            }
        } else {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: clicks, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)!)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        print("click \(at): \(v is Screen.Holder ? "the desktop" : "ciferOS"), the keyboard belongs to \(w.firstResponder is Screen.Holder ? "the desktop" : w.firstResponder is NSText ? "a text field" : "ciferOS")"); fflush(stdout)
    }

    @MainActor private static var typing: Task<Void, Never>?
    /// Key codes of a Mac keyboard, sent to the desktop's screen only: "0 c0 s12" is A, Command A, Shift Q, and "v51" is the panic key.
    /// "d0" only presses A, and "u0" lets go of it.
    /// `whole` takes the way a real key takes: the window is asked first, or macOS's panel on it, then the menu bar, then the desktop.
    @MainActor private static func press(_ codes: String, whole: Bool = false) async {
        func find(_ v: NSView?) -> Screen.Holder? { v.flatMap { v in v as? Screen.Holder ?? v.subviews.lazy.compactMap(find).first } }
        guard let v = NSApp.windows.lazy.compactMap({ find($0.contentView) }).first, let w = v.window else { return print("keys: no screen") }
        let held: [Character: (UInt16, NSEvent.ModifierFlags, UInt)] = ["c": (55, .command, 8), "s": (56, .shift, 2), "o": (58, .option, 32), "v": (55, [.command, .option], 40)]
        let letters: [UInt16: String] = [0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u", 34: "i", 35: "p",
                                         36: "\r", 37: "l", 38: "j", 40: "k", 45: "n", 46: "m", 48: "\t", 49: " ", 51: "\u{7F}", 53: "\u{1B}", 125: "\u{F701}", 126: "\u{F700}"]
        for k in codes.split(separator: " ") {
            let mod = held[k.first!], half = "du".contains(k.first!), code = UInt16(mod == nil && !half ? k : k.dropFirst()) ?? 0, flags = mod.map { NSEvent.ModifierFlags(rawValue: $0.1.rawValue | $0.2) } ?? []
            func event(_ t: NSEvent.EventType, _ c: UInt16, _ f: NSEvent.ModifierFlags) -> NSEvent {
                NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (w.attachedSheet ?? w).windowNumber, context: nil, characters: letters[c] ?? "a", charactersIgnoringModifiers: letters[c] ?? "a", isARepeat: false, keyCode: c)!
            }
            // `whole`: the same door as the real keyboard, so the menu bar and ciferOS's own shortcuts get their say.
            func give(_ e: NSEvent) { if whole { NSApp.sendEvent(e) } else if e.type == .keyDown { v.keyDown(with: e) } else if e.type == .keyUp { v.keyUp(with: e) } else { v.flagsChanged(with: e) } }
            if let mod { give(event(.flagsChanged, mod.0, flags)); try? await Task.sleep(for: .milliseconds(20)) }
            v.heard = nil
            if k.first != "u" { give(event(.keyDown, code, flags)); try? await Task.sleep(for: .milliseconds(25)) }
            if k.first != "d" { give(event(.keyUp, code, flags)); try? await Task.sleep(for: .milliseconds(25)) }
            if whole { print("typed \(k): \(v.heard ?? "not for the desktop")"); fflush(stdout) }
            if let mod { give(event(.flagsChanged, mod.0, [])); try? await Task.sleep(for: .milliseconds(20)) }
        }
    }

    @MainActor private static var stream: SCStream?
    final class Projectionist: NSObject, SCRecordingOutputDelegate {
        func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { print("film done"); fflush(stdout) }
        func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: Error) { print("film failed:", e); fflush(stdout) }
    }
    private static let projectionist = Projectionist()
    /// Films our own window: "film out.mp4", then "film stop".
    @MainActor private static func film(_ path: String) async {
        do {
            if path == "stop" { try await stream?.stopCapture(); stream = nil; return }
            let all = try await SCShareableContent.currentProcess
            guard let mine = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 }),
                  let w = all.windows.first(where: { $0.windowID == CGWindowID(mine.windowNumber) }) else { return print("film: no window") }
            let c = SCStreamConfiguration(), k = Double(ProcessInfo.processInfo.environment["CIFEROS_SHOT"] ?? "") ?? mine.backingScaleFactor
            c.width = Int(w.frame.width * k) & ~1; c.height = Int(w.frame.height * k) & ~1
            c.showsCursor = false; c.ignoreShadowsSingleWindow = true; c.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: nil), r = SCRecordingOutputConfiguration()
            r.outputURL = URL(fileURLWithPath: path); r.outputFileType = .mp4; r.videoCodecType = .h264
            try s.addRecordingOutput(SCRecordingOutput(configuration: r, delegate: projectionist))
            try await s.startCapture(); stream = s
            print("film", path, c.width, c.height)
        } catch { print("film failed:", error) }
        fflush(stdout)
    }

    /// A picture of our own window. macOS lets an app see itself without any permission.
    @MainActor private static func shoot(_ path: String) async {
        do {
            let all = try await SCShareableContent.currentProcess
            guard let mine = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 }),
                  let w = all.windows.first(where: { $0.windowID == CGWindowID(mine.windowNumber) }) else { return print("shot: no window") }
            let c = SCStreamConfiguration()
            let k = Double(ProcessInfo.processInfo.environment["CIFEROS_SHOT"] ?? "") ?? mine.backingScaleFactor
            c.width = Int(w.frame.width * k); c.height = Int(w.frame.height * k)
            c.showsCursor = false; c.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
            try png.write(to: URL(fileURLWithPath: path))
            print("shot", path, image.width, image.height)
        } catch { print("shot failed:", error) }
        fflush(stdout)
    }
    #endif
}

#if CIFER_DEV
enum DevVault {
    @MainActor static func run(_ c: Computer, _ verb: String, _ rest: String) -> Bool {
        let k = c.keeper
        switch verb {
        case "keep": k.parts = Set(rest.split(separator: ",").compactMap { Part(rawValue: String($0)) })
        case "place": withAnimation(.cifer()) { k.place = .init(rawValue: rest)! }
        case "loose": withAnimation(.cifer(0.25)) { k.loose = rest == "yes" }
        case "keepable": Task { await k.look(at: c.desktop); print("keepable files \(k.keepable?.files ?? -1) notes \(k.keepable?.notes ?? -1) documents \(k.keepable?.documents ?? -1) loose \(k.keepable?.loose ?? -1)"); fflush(stdout) }
        case "name": k.name = rest
        case "seal": c.sealNow()
        case "sealleave": c.sealAndLeave()
        case "unlock": Task { do { try await k.unlock(to: "test") } catch { print("unlock:", error) } }
        case "connect": k.connect()
        case "room": if case .rooms(let r) = k.link { Task { await k.choose(r[Int(rest)!]) } }
        case "cancel": k.cancelConnecting()
        case "disconnect": k.disconnect()
        case "words": Task { await k.showWords() }
        case "check": withAnimation(.cifer()) { k.sheet = .check([4, 9]) }
        case "written": k.confirmWords(); k.sheet = nil
        case "typewords": withAnimation(.cifer()) { k.sheet = .typeWords }
        case "usewords": Task { do { try await k.use(words: rest); let id = k.wanted; k.sheet = nil; k.wanted = nil; print("usewords taken"); if let id { c.openHere(id) } } catch { print("usewords", error.localizedDescription) }; fflush(stdout) }
        case "startover": k.startOver()
        case "tellwords": print("words", k.phrase?.words.joined(separator: " ") ?? "none")
        case "nosheet": withAnimation(.cifer()) { k.sheet = nil }
        case "restore": c.start(restore: rest == "last" ? k.cards.first?.id : rest)
        case "here": c.openHere(rest == "remote" ? k.remote.first?.id ?? "" : rest.count == 8 ? rest : k.cards.first?.id ?? "")
        case "sessions": NotificationCenter.default.post(name: .init("dev.sessions"), object: nil)
        case "keeper": print("keeper shelf \(k.onShelf) key \(k.hasKey) unlocked \(k.unlocked) cards", k.cards.map { "\($0.id) “\($0.name)” files \($0.files) sites \($0.sites) \($0.place?.roomName ?? "mac")\(k.isHere($0) ? " here" : "")" },
                             "remote", k.remote.map(\.id), "link", k.link, "work", k.work as Any, "problem", k.problem ?? "-", "foreign \(k.foreign) strangers \(k.strangers) phrases \(k.phrases.count) wanted \(k.wanted ?? "-")", "keepable", k.keepable as Any)
        default: return false
        }
        return true
    }
}

/// A file that hangs over the window without a hand, and answers to the panel that no program may press. What comes before and after is the app's own.
@MainActor enum DevCrossing {
    @MainActor final class Hand: NSObject, NSDraggingInfo {
        let draggingPasteboard = NSPasteboard(name: .init("network.cifer.os.test.drag.\(getpid())")), draggingDestinationWindow: NSWindow?
        init(_ files: [URL], over w: NSWindow) { draggingDestinationWindow = w; super.init(); draggingPasteboard.clearContents(); draggingPasteboard.writeObjects(files as [NSURL]) }
        let draggingSourceOperationMask: NSDragOperation = [.copy, .generic, .move], draggingLocation = NSPoint(x: 200, y: 200), draggedImageLocation = NSPoint.zero, draggedImage: NSImage? = nil
        let draggingSource: Any? = nil, draggingSequenceNumber = 1, springLoadingHighlight = NSSpringLoadingHighlight.none
        var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    }
    private static var hand: Hand?

    static func run(_ c: Computer, _ verb: String, _ rest: String) -> Bool {
        let x = c.crossing
        guard let me = NSApp.delegate as? AppDelegate, let w = me.window else { return false }
        let door = w as AnyObject           // macOS speaks to the window, and the window has to pass it on
        switch verb {
        case "drag":        // drag /one|/two
            hand = Hand(rest.split(separator: "|").map { URL(fileURLWithPath: String($0)) }, over: w)
            print("drag", (w.value(forKey: "registeredDraggedTypes") as? [NSPasteboard.PasteboardType])?.contains(.fileURL) != true ? "not seen" : door.draggingEntered?(hand!) == .copy ? "welcome" : "refused")
        case "dragaway": door.draggingExited?(hand); hand = nil
        case "drop": if let h = hand { print("drop", door.draggingUpdated?(h) != [] && door.prepareForDragOperation?(h) == true && door.performDragOperation?(h) == true ? "taken" : "refused"); door.draggingEnded?(h); h.draggingPasteboard.releaseGlobally(); hand = nil }
        case "save": me.saveOut()
        case "pick": if let f = x.files?.first(where: { $0.name == rest }) { x.warn(of: f) } else { print("pick: not there") }
        case "where": c.askWhere()
        case "nowhere": x.panel?.cancel(nil)
        case "saveto": c.save(to: URL(fileURLWithPath: rest))
        case "stopfile": x.cancel()
        case "nosave": withAnimation(.cifer(0.35)) { x.close() }
        case "crossing":
            let sheet: String = switch x.sheet { case .choose: "choose"; case .warn(let f): "warn \(f.name) in \(f.folder) \(f.bytes)"; case nil: "none" }
            print("crossing sheet", sheet, "| files", x.files.map { $0.map(\.name).joined(separator: "/") } ?? "-", "| moving", x.moving.map { "\($0.name) \($0.out ? "out" : "in")" } ?? "none",
                  "| panel", x.panel.map { "\($0.nameFieldStringValue) \($0.directoryURL?.lastPathComponent ?? "-") sheet \(w.attachedSheet === $0)" } ?? "none", "| problem", x.problem ?? "none",
                  "| note", c.note?.text ?? "none", "| keyboard", w.firstResponder is Screen.Holder ? "desktop" : "ciferOS", "| saved \(x.saved) | shared folders \(c.hardware?.sharedFolders ?? -1)")
        default: return false
        }
        return true
    }
}
#endif
