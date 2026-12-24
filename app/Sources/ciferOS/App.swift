import SwiftUI
import AppKit

@main
struct Main {
    @MainActor static func main() {
        // macOS gives an app 256 open files. Each of the browser's connections needs two.
        var files = rlimit()
        if getrlimit(RLIMIT_NOFILE, &files) == 0 { files.rlim_cur = min(files.rlim_max, 8192); setrlimit(RLIMIT_NOFILE, &files) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(Dev.allowed ? .accessory : .regular)     // tests come and go without a word in the Dock
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let computer = Computer()
    private(set) var window: NSWindow!
    private var keys: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Type.register()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let size = CGSize(width: min(1520, visible.width * 0.9), height: min(960, visible.height * 0.92))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "ciferOS"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.toolbar = NSToolbar()               // an empty toolbar gives the window's buttons room to breathe
        window.toolbarStyle = .unifiedCompact
        window.backgroundColor = NSColor(srgbRed: 5 / 255, green: 5 / 255, blue: 6 / 255, alpha: 1)
        window.minSize = CGSize(width: 1080, height: 700)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isRestorable = false            // macOS would otherwise save a picture of the window
        window.sharingType = computer.settings.hidden ? .none : .readOnly
        window.delegate = self
        window.registerForDraggedTypes([.fileURL])
        #if CIFER_DEV
        window.contentView = Dev.Eager(rootView: AnyView(Root().environment(computer)))
        #else
        window.contentView = NSHostingView(rootView: Root().environment(computer))
        #endif
        window.center()
        NSApp.mainMenu = Menus.build(self)
        if Dev.allowed { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil); NSApp.activate() }     // tests never take the keyboard
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in self?.take(e) == true ? nil : e }
        #if CIFER_DEV
        Dev.listen(computer)
        #endif
    }

    /// In the desktop, Command C is the desktop's. AppKit would ask the menu bar first, and Edit would take it. It would also
    /// never say when a key pressed with Command is let go, and the desktop would think it is still held.
    private func take(_ e: NSEvent) -> Bool {
        if e.type == .keyDown, shortcut(e) { return true }
        guard window.attachedSheet == nil, e.modifierFlags.contains(.command), computer.phase == .on, let desk = window.firstResponder as? Screen.Holder else { return false }
        if e.type == .keyUp { desk.keyUp(with: e); return true }
        if !menu(e) { desk.keyDown(with: e) }
        return true
    }

    /// Exactly the keys the menus show, Edit aside. AppKit's own search also takes what comes close: without an Edit menu in
    /// its way, Command V would mean "Paste from Mac", and nobody asked for that.
    private func menu(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] where m.title != "Edit" {
            guard let i = m.items.firstIndex(where: { !$0.keyEquivalent.isEmpty && $0.keyEquivalentModifierMask == f && e.means($0.keyEquivalent) }) else { continue }
            m.update()
            if m.items[i].isEnabled { m.performActionForItem(at: i) }
            return true
        }
        return false
    }

    /// Keys that belong to ciferOS whatever has the focus.
    private func shortcut(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if e.keyCode == 51, f == [.command, .option] { computer.vanish(); return true }
        guard window.attachedSheet == nil else { return false }         // macOS is asking where to save a file
        if e.keyCode == 53, f.isEmpty {
            if computer.keeper.sheet != nil { withAnimation(.cifer(0.3)) { computer.keeper.sheet = nil }; return true }
            if computer.crossing.sheet != nil { withAnimation(.cifer(0.3)) { computer.crossing.close() }; return true }
            if computer.palette { withAnimation(.cifer(0.25)) { computer.palette = false }; return true }
            if computer.choosingWay { withAnimation(.cifer(0.3)) { computer.choosingWay = false }; return true }
            if computer.phase == .leaving { if computer.keeper.work == nil { computer.stay() }; return true }
            if computer.panel != nil { withAnimation(.cifer(0.35)) { computer.panel = nil }; return true }
        }
        guard computer.phase == .on, computer.crossing.sheet == nil, f == [.command], e.means("k") else { return false }
        withAnimation(.cifer(0.3)) { computer.palette.toggle() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch computer.phase {
        case .on: computer.askToLeave(); return .terminateCancel
        case .leaving, .starting: return .terminateCancel
        default: return .terminateNow
        }
    }
    func applicationWillTerminate(_ notification: Notification) { Crossing.forgetNow() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if computer.phase == .on { computer.askToLeave(); return false }
        return computer.phase != .leaving && computer.phase != .starting
    }

    @objc func identity() { computer.newIdentity() }
    @objc func cut() { computer.toggleCut() }
    @objc func leave() { computer.askToLeave() }
    /// Asks macOS to leave the window out of every picture of the screen. Off unless chosen: people who work on this Mac from
    /// somewhere else look at such a picture, and would see nothing at all.
    @objc func toggleHidden() {
        computer.settings.hidden.toggle()
        window.sharingType = computer.settings.hidden ? .none : .readOnly
        computer.crossing.panel?.sharingType = window.sharingType
    }
    @objc func vanish() { computer.vanish() }
    @objc func proof() { withAnimation(.cifer(0.45)) { computer.panel = computer.panel == .proof ? nil : .proof } }
    @objc func vault() { withAnimation(.cifer(0.45)) { computer.panel = computer.panel == .vault ? nil : .vault } }
    @objc func pasteIn() { computer.pasteFromMac() }
    @objc func copyOut() { computer.copyToMac() }
    @objc func saveOut() { computer.askToSave() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(cut) { item.title = computer.line == .cut ? "Restore the Line" : "Cut the Line"; return computer.phase == .on && computer.line != .offline }
        if item.action == #selector(identity) { return computer.phase == .on && computer.line == .connected }
        if item.action == #selector(vanish) { return true }
        if item.action == #selector(toggleHidden) { item.state = computer.settings.hidden ? .on : .off; return true }
        return computer.phase == .on
    }
}

@MainActor
enum Menus {
    static func build(_ d: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let top = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            top.submenu = m
            bar.addItem(top)
        }
        func item(_ t: String, _ s: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, _ target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        menu("ciferOS", [item("About ciferOS", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
                         item("Hide ciferOS", #selector(NSApplication.hide(_:)), "h"), item("Quit ciferOS", #selector(NSApplication.terminate(_:)), "q")])
        menu("Edit", [item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
                      item("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("Desktop", [item("Paste from Mac", #selector(AppDelegate.pasteIn), "v", [.command, .shift], d), item("Copy to Mac", #selector(AppDelegate.copyOut), "c", [.command, .shift], d),
                         item("Save File to Mac…", #selector(AppDelegate.saveOut), "", [], d), .separator(),
                         item("New Identity", #selector(AppDelegate.identity), "u", [.command, .shift], d), item("Cut the Line", #selector(AppDelegate.cut), "x", [.command, .shift], d), .separator(),
                         item("Leave…", #selector(AppDelegate.leave), "", [], d), item("Vanish", #selector(AppDelegate.vanish), "\u{8}", [.command, .option], d)])
        menu("View", [item("Proof", #selector(AppDelegate.proof), "1", [.command, .shift], d), item("Vault", #selector(AppDelegate.vault), "2", [.command, .shift], d), .separator(),
                      item("Hide from Screenshots and Screen Sharing", #selector(AppDelegate.toggleHidden), "", [], d),
                      item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:))), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        return bar
    }
}

struct Root: View {
    @Environment(Computer.self) private var c
    var body: some View {
        let _ = c.turn
        ZStack {
            // The order is spelled out because SwiftUI puts a view that is leaving behind all others, where nobody sees it go.
            Ink.night
            switch c.phase {
            case .launch: LaunchView().seen("launch").transition(.opacity).zIndex(1)
            // The desktop is there from the start, behind the boot screen, so its first picture is painted before anyone looks.
            case .starting, .on, .leaving: DeskView().seen("desk").transition(.asymmetric(insertion: .opacity.animation(.linear(duration: 0.05).delay(0.75)), removal: .opacity)).zIndex(2)
            case .gone: GoneView().seen("gone").transition(.opacity).zIndex(3)
            case .broken(let why): BrokenView(why: why).seen("broken").transition(.opacity).zIndex(3)
            }
            if c.phase == .starting { BootView().background(Ink.night).seen("starting").transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 1.06)))).zIndex(4) }
            if c.phase == .leaving { LeaveView().seen("leave").transition(.opacity).zIndex(5) }
            if c.choosingWay, c.phase == .on { WaySheet().seen("ways").transition(.opacity).zIndex(6) }
            if let s = c.crossing.sheet, c.phase == .on { SaveSheet(sheet: s).seen("save").transition(.opacity).zIndex(6) }
            if let s = c.keeper.sheet { WordsSheet(sheet: s).seen("words").transition(.opacity).zIndex(7) }
        }
        .ignoresSafeArea()
        .foregroundStyle(Ink.paper)
        .preferredColorScheme(.dark)
        .tint(Ink.seal)
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.size, initial: true) { _, s in
                c.screen = CGSize(width: s.width, height: s.height - DeskView.bar)
                c.scale = Dev.sharpness(NSApp.windows.first)
            }
        }.ignoresSafeArea())      // the whole window, title bar included: our own bar is drawn over it
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeBackingPropertiesNotification)) { n in
            if let w = n.object as? NSWindow, w == NSApp.windows.first { c.scale = Dev.sharpness(w) }      // carried over to another screen
        }
    }
}
