import SwiftUI
import Combine
import Virtualization
import CiferKit

/// The desktop's own screen, with the Mac's bar above it and the Mac's dock on top of it.
/// Both are drawn here, outside the machine: nothing running in the desktop can draw over or imitate them.
struct DeskView: View {
    static let bar: CGFloat = 40
    @Environment(Computer.self) private var c
    @State private var atEdge = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar().frame(height: Self.bar).zIndex(2)
            ZStack {
                if let d = c.desktop { Screen(desktop: d, focus: c.phase == .on && !c.palette && !c.choosingWay && c.panel != .vault && c.keeper.sheet == nil && c.crossing.sheet == nil,
                                                  covered: c.phase == .leaving || c.choosingWay) }
                if c.line == .cut { CutFrame().transition(.opacity).zIndex(1) }
                VStack { Spacer(); Dock().offset(y: hideDock ? 110 : 0).padding(.bottom, 14) }
                    .animation(.cifer(0.45), value: hideDock).zIndex(2)
                if hideDock || atEdge { VStack { Spacer(); Color.clear.frame(height: 6).contentShape(Rectangle()).onHover { atEdge = $0 } }.zIndex(2) }
                HStack(spacing: 0) {
                    Spacer()
                    if let p = c.panel {
                        Group { switch p { case .proof: ProofPanel(); case .vault: VaultPanel() } }
                            .frame(width: 408).padding(12)
                            .transition(.opacity.combined(with: .offset(x: 46)))
                    }
                }
                .zIndex(3)
                if let t = c.trouble { VStack { TroubleCard(trouble: t).padding(.top, 22); Spacer() }.transition(.opacity.combined(with: .offset(y: -16))).zIndex(4) }
                else if let n = c.note { VStack { NoteView(note: n).padding(.top, 18); Spacer() }.transition(.opacity.combined(with: .offset(y: -16))).zIndex(4) }
                else if let m = c.crossing.moving, !m.out, m.slow { VStack { MovingNote(moving: m).padding(.top, 18); Spacer() }.transition(.opacity.combined(with: .offset(y: -16))).zIndex(4) }
                if c.palette { Palette().transition(.opacity.combined(with: .scale(scale: 0.98))).zIndex(5) }
                if let d = c.crossing.drag { DropSign(drag: d).seen("drop").transition(.opacity).zIndex(6) }
            }
            .clipped()
        }
        .allowsHitTesting(c.phase == .on)
    }

    /// A window that fills the screen gets all of it. The dock comes back when the pointer touches the edge.
    private var hideDock: Bool { !atEdge && (c.fullscreen || c.windows.contains { $0.active && $0.maximized }) }
}

private struct CutFrame: View {
    var body: some View { Rectangle().strokeBorder(Ink.seal.opacity(0.8), lineWidth: 2).allowsHitTesting(false) }
}

private struct NoteView: View {
    let note: Computer.Note
    var body: some View {
        HStack(spacing: 9) {
            if let s = note.symbol { Image(systemName: s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.sealSoft) }
            Text(note.text).geist(14, 520)
        }
        .padding(.horizontal, 17).frame(height: 38)
        .smoked(19, 0.55)
    }
}

/// Apple's view of the machine's display. Keys and clicks go straight into the desktop.
struct Screen: NSViewRepresentable {
    let desktop: Desktop
    var focus: Bool
    var covered: Bool       // another screen lies on top. With a panel next to it people type on in here, but not then

    final class Holder: VZVirtualMachineView {
        var resized: ((CGSize, Double) -> Void)?, touched: (() -> Void)?
        var heard: String?      // for the tests, whose window is never in front
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { Dev.allowed || super.acceptsFirstMouse(for: e) }
        private var down: Set<UInt16> = []
        override func keyDown(with e: NSEvent) { touched?(); heard = "down"; down.insert(e.keyCode); pass(e) }
        override func keyUp(with e: NSEvent) { heard = (heard ?? "") + " up"; down.remove(e.keyCode); pass(e) }
        override func flagsChanged(with e: NSEvent) {
            if let bit = Self.bits[e.keyCode] { if e.modifierFlags.rawValue & bit != 0 { down.insert(e.keyCode) } else { down.remove(e.keyCode) } }
            pass(e)
        }
        /// Keys that came while the desktop copies what is being typed. They go in afterwards, all of them and in order.
        private var late: [NSEvent]?, turn = 0
        var waiting: Bool { late != nil }
        func hold(_ on: Bool) {
            turn += 1
            guard on else { return play(turn) }
            guard late == nil else { return }
            // The desktop would repeat a key that is down for as long as nobody says that it was let go.
            for code in down where Self.bits[code] == nil { if let e = up(code) { super.keyUp(with: e) } }
            late = []
        }
        /// One at a time. The desktop has room for about ten keys that nobody has read yet, and forgets them all when more come.
        private func play(_ mine: Int) {
            guard mine == turn else { return }
            guard let e = late?.first else { late = nil; return }
            late?.removeFirst()
            give(e)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.play(mine) }
        }
        private func pass(_ e: NSEvent) {
            if late == nil { give(e) } else if e.type == .flagsChanged || !e.isARepeat { late?.append(e) }
        }
        private func give(_ e: NSEvent) {
            if e.type == .keyDown { super.keyDown(with: e) } else if e.type == .keyUp { super.keyUp(with: e) } else { super.flagsChanged(with: e) }
        }
        /// Shift, Control, Option and Command, left and right, and the mark each leaves in an event.
        private static let bits: [UInt16: UInt] = [59: 1, 56: 2, 60: 4, 55: 8, 54: 0x10, 58: 0x20, 61: 0x40, 62: 0x2000]

        /// Whoever takes the keyboard also sees the keys being let go. The desktop would think Command is still held after
        /// Command K, and make a shortcut of the next letter.
        private func letGo() {
            for code in down { if let e = up(code) { pass(e) } }
            down = []
        }
        private func up(_ code: UInt16) -> NSEvent? {
            NSEvent.keyEvent(with: Self.bits[code] == nil ? .keyUp : .flagsChanged, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: window?.windowNumber ?? 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
        }
        override func resignFirstResponder() -> Bool { letGo(); return super.resignFirstResponder() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(left), name: NSWindow.didResignKeyNotification, object: window) }
        }
        @objc private func left() { letGo() }
        override func mouseUp(with e: NSEvent) { touched?(); super.mouseUp(with: e) }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resized?(s, Dev.sharpness(window)) }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if window != nil { resized?(frame.size, Dev.sharpness(window)) } }
    }
    final class Coordinator { var due: Task<Void, Never>?; var size = CGSize.zero, scale = 0.0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Holder {
        let v = Holder()
        v.virtualMachine = desktop.machine.vm
        v.touched = { [weak desktop] in desktop?.touched = Date() }
        desktop.onHold = { [weak v] in v?.hold($0) }
        desktop.keysWait = { [weak v] in v?.waiting ?? false }
        v.capturesSystemKeys = false
        v.automaticallyReconfiguresDisplay = true
        let co = context.coordinator
        v.resized = { [weak desktop] size, scale in
            guard size.width > 200, size != co.size || scale != co.scale else { return }
            let first = co.size == .zero
            co.size = size; co.scale = scale
            co.due?.cancel()
            co.due = Task { @MainActor in
                if !first { try? await Task.sleep(for: .milliseconds(180)) }
                guard !Task.isCancelled else { return }
                let px = CGSize(width: (size.width * scale / 8).rounded(.down) * 8, height: (size.height * scale).rounded(.down))
                await desktop?.fit(px, scale: scale)
            }
        }
        return v
    }
    func updateNSView(_ v: Holder, context: Context) {
        // Otherwise Return would go into the document instead of pressing the button that everybody sees.
        if covered { return DispatchQueue.main.async { if v.window?.firstResponder === v { v.window?.makeFirstResponder(nil) } } }
        guard focus else { return }
        DispatchQueue.main.async { if v.window?.firstResponder !== v { v.window?.makeFirstResponder(v) } }
    }
}

// MARK: - The bar

struct TopBar: View {
    @Environment(Computer.self) private var c
    @State private var now = Date()
    @State private var wide = true
    private let clock = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            HStack(spacing: 4) {
                Spacer().frame(width: 78)
                Button { toggle(.proof) } label: {
                    HStack(spacing: 9) {
                        Ring(size: 17, a: parts.0, b: parts.1, c: parts.2, color: c.line == .cut || failed ? Ink.muted : Ink.seal, track: 0.14)
                        Text(status).geist(13, 560).foregroundStyle(Ink.paper).contentTransition(.numericText())
                    }
                }
                .buttonStyle(BarButton()).help("What this desktop can reach")
                Spacer()
                if wide, c.line == .connected || c.line == .cut { rate.padding(.trailing, 6) }     // the Proof panel shows it too
                icon("doc.on.clipboard", "Paste text from the Mac, once  ⇧⌘V") { c.pasteFromMac() }
                icon("scissors", c.line == .cut ? "Restore the line  ⇧⌘X" : "Cut the line  ⇧⌘X", on: c.line == .cut) { c.toggleCut() }.disabled(c.line == .offline)
                Button { toggle(.vault) } label: { HStack(spacing: 6) { Image(systemName: "lock.square").font(.system(size: 13, weight: .medium)); Text("Vault") } }
                    .buttonStyle(BarButton(on: c.panel == .vault)).help("What to keep  ⇧⌘2")
                Text(now, format: .dateTime.hour().minute()).geist(13, 520).monospacedDigit().foregroundStyle(Ink.sub).padding(.horizontal, 8)
                Button("Leave") { c.askToLeave() }.buttonStyle(BarButton()).help("Keep something, or nothing")
                HoldToVanish()
            }
            .padding(.trailing, 10)
            RouteLine().onTapGesture { toggle(.proof) }
        }
        .frame(height: DeskView.bar)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 1250 } action: { wide = $0 }      // below that, the route needs the room
        .background(Ink.night)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line(0.07)).frame(height: 1) }
        .background(WindowDrag())
        .onReceive(clock) { now = $0 }
    }

    private func toggle(_ p: Computer.Panel) { withAnimation(.cifer(0.45)) { c.panel = c.panel == p ? nil : p } }
    private func icon(_ s: String, _ help: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: s).font(.system(size: 13, weight: .medium)) }.buttonStyle(BarButton(on: on)).help(help).accessibilityLabel(help)
    }
    private var failed: Bool { if case .failed = c.line { return true }; return false }
    private var parts: (Double, Double, Double) {
        switch c.line { case .connecting(let p, _): (1, 1, Double(p) / 100); case .offline: (1, 1, 0); default: (1, 1, 1) }
    }
    private var status: String {
        switch c.line {
        case .offline: "Offline"
        case .connecting(let p, _): "Joining Tor  \(p) %"
        case .connected: "Through Tor"
        case .cut: "Line cut"
        case .failed: "Not connected"
        }
    }
    private var rate: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
            Text(Amount.rate(c.down)).mono(11.5, 500)
            Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold)).padding(.leading, 5)
            Text(Amount.rate(c.up)).mono(11.5, 500)
        }
        .foregroundStyle(Ink.muted).monospacedDigit()
    }
}

/// Lets people move the window by its bar.
private struct WindowDrag: NSViewRepresentable {
    final class V: NSView {
        override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) } }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

/// Press and hold. A slip of the hand should not end a session, a second of intent should.
private struct HoldToVanish: View {
    @Environment(Computer.self) private var c
    @State private var held = 0.0
    @State private var task: Task<Void, Never>?
    var body: some View {
        ZStack {
            Circle().stroke(Ink.line(0.18), lineWidth: 2)
            Circle().trim(from: 0, to: held).stroke(Ink.seal, style: .init(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: "power").font(.system(size: 9.5, weight: .bold)).foregroundStyle(held > 0 ? Ink.seal : Ink.sub)
        }
        .frame(width: 21, height: 21).padding(.leading, 3)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
            guard task == nil else { return }
            withAnimation(.linear(duration: 0.8)) { held = 1 }
            task = Task { try? await Task.sleep(for: .milliseconds(800)); if !Task.isCancelled { c.vanish() } }
        }.onEnded { _ in task?.cancel(); task = nil; withAnimation(.cifer(0.3)) { held = 0 } })
        .help("Hold to vanish: everything off, at once  ⌥⌘⌫")
        .accessibilityLabel("Vanish").accessibilityAddTraits(.isButton).accessibilityAction { c.vanish() }
    }
}

/// You, three countries, the web. A light runs along the line when something moves.
struct RouteLine: View {
    @Environment(Computer.self) private var c
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        if c.line == .connected, !c.route.isEmpty {
            HStack(spacing: 7) {
                Text("You")
                ForEach(Array(c.route.enumerated()), id: \.offset) { _, h in
                    segment
                    Text(h.country ?? h.nickname.prefix(8).description).foregroundStyle(Ink.paper)
                }
                segment
                Text("Web")
            }
            .mono(11, 500).foregroundStyle(Ink.muted)
            .contentShape(Rectangle())
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Route: " + c.route.compactMap { $0.country.map(Amount.country) }.joined(separator: ", "))
        }
    }
    private var segment: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || c.down + c.up < 1)) { t in
            Canvas { g, s in
                let y = s.height / 2
                g.stroke(Path { $0.move(to: .init(x: 0, y: y)); $0.addLine(to: .init(x: s.width, y: y)) }, with: .color(Ink.line(0.22)), lineWidth: 1)
                guard c.down + c.up >= 1 else { return }
                let x = (t.date.timeIntervalSinceReferenceDate * 1.4).truncatingRemainder(dividingBy: 1) * (s.width + 14) - 14
                g.stroke(Path { $0.move(to: .init(x: x, y: y)); $0.addLine(to: .init(x: x + 14, y: y)) },
                         with: .linearGradient(Gradient(colors: [.clear, Ink.seal]), startPoint: .init(x: x, y: y), endPoint: .init(x: x + 14, y: y)), lineWidth: 1.5)
            }
        }
        .frame(width: 34, height: 12)
    }
}

enum Amount {
    static func rate(_ b: Double) -> String {
        b < 1000 ? String(format: "%3.0f B", b) : b < 1e6 ? String(format: "%3.0f KB", b / 1e3) : String(format: "%.1f MB", b / 1e6)
    }
    static func bytes(_ b: Int) -> String {
        b < 1000 ? "\(b) bytes" : b < 1_000_000 ? "\(b / 1000) KB" : b < 1_000_000_000 ? String(format: "%.1f MB", Double(b) / 1e6) : String(format: "%.2f GB", Double(b) / 1e9)
    }
    static func country(_ code: String) -> String { Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code }
}

// MARK: - The dock

struct AppItem: Identifiable, Equatable {
    let id: String, name: String, symbol: String
    static let all = [
        AppItem(id: "browser", name: "Browser", symbol: "globe"),
        AppItem(id: "files", name: "Files", symbol: "folder"),
        AppItem(id: "notes", name: "Notes", symbol: "text.alignleft"),
        AppItem(id: "documents", name: "Documents", symbol: "doc.richtext"),
        AppItem(id: "sheets", name: "Spreadsheets", symbol: "tablecells"),
        AppItem(id: "passwords", name: "Passwords", symbol: "key"),
        AppItem(id: "redact", name: "Redact", symbol: "rectangle.dashed"),
        AppItem(id: "cleaner", name: "Clean files", symbol: "sparkles"),
        AppItem(id: "terminal", name: "Terminal", symbol: "chevron.right"),
    ]
    var what: String {
        switch id {
        case "browser": "Every site gets its own route"
        case "files": "Everything is in memory"
        case "notes": "Write something down"
        case "documents": "Word files. Never online"
        case "sheets": "Excel files. Never online"
        case "passwords": "A KeePass safe for this desktop"
        case "redact": "Black out parts of a picture"
        case "cleaner": "Remove hidden data from files"
        default: "Goes through Tor too"
        }
    }
}

struct Dock: View {
    @Environment(Computer.self) private var c
    @State private var over: String?
    var body: some View {
        HStack(alignment: .bottom, spacing: 9) {
            ForEach(AppItem.all) { a in
                if a.id == "redact" { divider }
                DockIcon(item: a, over: $over)
            }
            divider
            VaultIcon(over: $over)
        }
        .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 12)
        .smoked(24, 0.40)
        .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
    }
    private var divider: some View { Rectangle().fill(Ink.line(0.13)).frame(width: 1, height: 34).padding(.horizontal, 3).padding(.bottom, 8) }
}

private struct Tile<Glyph: View>: View {
    var lit = false
    @ViewBuilder var glyph: Glyph
    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: lit ? 0.17 : 0.135), Color(white: 0.062)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)))
            .overlay(glyph)
            .frame(width: 50, height: 50)
    }
}

private struct DockLabel: View {
    let text: String, detail: String
    var body: some View {
        VStack(spacing: 1) {
            Text(text).geist(13, 580)
            Text(detail).geist(11.5, 400).foregroundStyle(Ink.sub)
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.surface2.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Ink.line(0.14)))
        .fixedSize().shadow(color: .black.opacity(0.5), radius: 12, y: 5)
        .offset(y: -62).transition(.opacity.combined(with: .offset(y: 5))).allowsHitTesting(false)
    }
}

private struct DockIcon: View {
    @Environment(Computer.self) private var c
    let item: AppItem
    @Binding var over: String?
    private var mine: [DesktopWindow] { c.windows.filter { $0.app == item.id } }
    private var active: Bool { mine.contains(where: \.active) }

    var body: some View {
        Button(action: press) {
            VStack(spacing: 5) {
                Tile(lit: over == item.id) { Image(systemName: item.symbol).font(.system(size: 20, weight: .regular)).foregroundStyle(Ink.paper) }
                    .phaseAnimator(c.opening.contains(item.id) ? [0.0, -7.0] : [0.0]) { v, y in v.offset(y: y) } animation: { _ in .easeInOut(duration: 0.32) }
                Capsule().fill(active ? Ink.seal : Ink.sub).frame(width: active ? 13 : 4, height: 4).opacity(mine.isEmpty ? 0 : 1)
            }
            .scaleEffect(over == item.id ? 1.09 : 1, anchor: .bottom)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { if over == item.id { DockLabel(text: item.name, detail: mine.first(where: \.active)?.title.nilIfEmpty ?? item.what) } }
        .onHover { h in withAnimation(.cifer(0.22)) { if h { over = item.id } else if over == item.id { over = nil } } }
        .contextMenu {
            Button("New window") { c.newWindow(item.id) }
            if !mine.isEmpty {
                Divider()
                ForEach(mine) { w in Button(w.title.isEmpty ? item.name : w.title) { c.window(w.id, "focus") } }
                Divider()
                Button(mine.count == 1 ? "Close" : "Close all") { mine.forEach { c.window($0.id, "close") } }
            }
        }
        .accessibilityLabel(item.name).accessibilityValue(mine.isEmpty ? "Not open" : "\(mine.count) open")
    }

    private func press() {
        if let w = mine.first(where: { $0.active }) {
            if mine.count == 1 { c.window(w.id, "minimize") } else if let next = mine.first(where: { !$0.active }) { c.window(next.id, "focus") }
        } else { c.open(item.id) }
    }
}

private struct VaultIcon: View {
    @Environment(Computer.self) private var c
    @Binding var over: String?
    var body: some View {
        Button { withAnimation(.cifer(0.45)) { c.panel = c.panel == .vault ? nil : .vault } } label: {
            VStack(spacing: 5) {
                Tile(lit: over == "vault") { Ring(size: 27).rotationEffect(.degrees(over == "vault" ? 120 : 0)).animation(.cifer(0.64), value: over) }
                Color.clear.frame(width: 4, height: 4)
            }
            .scaleEffect(over == "vault" ? 1.09 : 1, anchor: .bottom)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { if over == "vault" { DockLabel(text: "Vault", detail: "The only thing that is kept") } }
        .onHover { h in withAnimation(.cifer(0.22)) { if h { over = "vault" } else if over == "vault" { over = nil } } }
        .accessibilityLabel("Vault")
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
